
// One layer and one sequence per cache. Keys and values are packed as
// [token, KV head, channel]. Each query may share a KV head with its group.
// Appending and attending into caller buffers allocate no per-token arrays.
struct KVCache {
  readonly keys:Tensor, readonly values:Tensor, readonly scores:f64_buf,
  readonly capacity:int, length:int, readonly heads:int, readonly key_dim:int, readonly value_dim:int
}
fn kv_cache(capacity:int,heads:int,key_dim:int,value_dim:int) -> KVCache {
  if capacity<1 || heads<1 || key_dim<1 || value_dim<1 || heads>33554432/capacity {
    return KVCache{keys:invalid_tensor(),values:invalid_tensor(),scores:f64_buf(0),
                   capacity:0,length:0,heads:heads,key_dim:key_dim,value_dim:value_dim}
  }
  let rows=capacity*heads
  if key_dim>33554432/rows || value_dim>33554432/rows {
    return KVCache{keys:invalid_tensor(),values:invalid_tensor(),scores:f64_buf(0),
                   capacity:0,length:0,heads:heads,key_dim:key_dim,value_dim:value_dim}
  }
  mut keys=tensor3(f64_buf(rows*key_dim),capacity,heads,key_dim)
  mut values=tensor3(f64_buf(rows*value_dim),capacity,heads,value_dim)
  mut scores=f64_buf(capacity)
  let cap=if keys.count && values.count && len(scores)==capacity {capacity} else {0}
  return KVCache{keys:keys,values:values,scores:scores,
                 capacity:cap,length:0,heads:heads,key_dim:key_dim,value_dim:value_dim}
}
fn kv_layout(t:Tensor,capacity:int,heads:int,width:int) -> int {
  return len(t.shape)==3 && t.shape[0]==capacity && t.shape[1]==heads && t.shape[2]==width &&
         !t.offset && t.count==len(t.data) && is_contiguous(t)
}
fn kv_valid(c:KVCache) -> int {
  return c.capacity>0 && c.length>=0 && c.length<=c.capacity &&
    len(c.scores)==c.capacity && kv_layout(c.keys,c.capacity,c.heads,c.key_dim) &&
    kv_layout(c.values,c.capacity,c.heads,c.value_dim) &&
    c.keys.data!=c.values.data && c.keys.data!=c.scores && c.values.data!=c.scores
}
fn kv_private(c:KVCache,v:f64_buf) -> int {
  return v==c.scores || v==c.keys.data || v==c.values.data
}
fn kv_push(mut c:KVCache,key:f64_buf,value:f64_buf) -> int {
  if !kv_valid(c) || c.length==c.capacity || len(key)!=c.heads*c.key_dim ||
     len(value)!=c.heads*c.value_dim || kv_private(c,key) || kv_private(c,value) {return 0}
  for i in irange(0,len(key)) {if !finite(key[i]) {return 0}}
  for j in irange(0,len(value)) {if !finite(value[j]) {return 0}}
  let offset=c.length*c.heads
  if buf_copy(c.keys.data,offset*c.key_dim,key,0,len(key))!=len(key) ||
     buf_copy(c.values.data,offset*c.value_dim,value,0,len(value))!=len(value) {return 0}
  c.length+=1
  return 1
}
fn kv_truncate(mut c:KVCache,keep:int) -> int {
  if !kv_valid(c) || keep<0 || keep>c.length {return 0}
  let start=keep*c.heads
  let end=c.length*c.heads
  for i in irange(start*c.key_dim,end*c.key_dim) {c.keys.data[i]=0.0}
  for j in irange(start*c.value_dim,end*c.value_dim) {c.values.data[j]=0.0}
  buf_fill(c.scores,0.0)
  c.length=keep
  return 1
}
fn kv_reset(mut c:KVCache) -> int {return kv_truncate(c,0)}

// inv_sqrt(d) is shared by all heads. Scores are normalized in place
// over the live prefix only. Slots beyond length cannot affect a result.
fn kv_scores(mut c:KVCache,query:f64_buf,q_start:int,kv_head:int,scale:float) -> int {
  mut scores=c.scores
  mut maximum=0.0
  let width=c.key_dim
  let keys=c.keys.data
  for i in irange(0,c.length) {
    let start=(i*c.heads+kv_head)*width
    mut dot=0.0
    for j in irange(0,width) {dot+=keys[start+j]*query[q_start+j]}
    let score=dot*scale
    if !finite(score) {return 0}
    if !i || score>maximum {maximum=score}
    scores[i]=score
  }
  mut sum=0.0
  for k in irange(0,c.length) {
    let x=exp(scores[k]-maximum)
    scores[k]=x
    sum+=x
  }
  for t in irange(0,c.length) {scores[t]=scores[t]/sum}
  return 1
}
fn kv_output_size(c:KVCache,query:f64_buf) -> int {
  if !kv_valid(c) || !len(query) || len(query)%c.key_dim || kv_private(c,query) {return 0}
  let n=len(query)/c.key_dim
  if n%c.heads || n>33554432/c.value_dim {return 0}
  return n*c.value_dim
}
fn kv_attention_into(mut c:KVCache,query:f64_buf,mut out:f64_buf) -> int {
  let size=kv_output_size(c,query)
  if !size || !c.length || len(out)!=size || query==out || kv_private(c,out) {return 0}
  let heads=size/c.value_dim
  let group=heads/c.heads
  let scale=1.0/sqrt(float(c.key_dim))
  let values=c.values.data
  let width=c.value_dim
  buf_fill(out,0.0)
  for h in irange(0,heads) {
    let selected=h/group
    if !kv_scores(c,query,h*c.key_dim,selected,scale) {return 0}
    let dst=h*width
    for i in irange(0,c.length) {
      let start=(i*c.heads+selected)*width
      let weight=c.scores[i]
      for j in irange(0,width) {out[dst+j]=out[dst+j]+weight*values[start+j]}
    }
    for k in irange(0,width) {if !finite(out[dst+k]) {return 0}}
  }
  return 1
}
fn kv_attention(mut c:KVCache,query:f64_buf) -> f64_buf {
  mut out=f64_buf(kv_output_size(c,query))
  if !kv_attention_into(c,query,out) {return f64_buf(0)}
  return out
}
fn kv_step_into(mut c:KVCache,query:f64_buf,key:f64_buf,value:f64_buf,mut out:f64_buf) -> int {
  let previous=c.length
  if !kv_push(c,key,value) {return 0}
  if kv_attention_into(c,query,out) {return 1}
  kv_truncate(c,previous)
  return 0
}
