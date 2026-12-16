//! Single-layer grouped-query attention KV cache with zero per-token allocation.

// One layer and one sequence per cache. Keys and values are packed as
// [token, KV head, channel]. Each query may share a KV head with its group.
// Appending and attending into caller buffers allocate no per-token arrays.

/// # KV Cache
///
/// Single-layer KV cache storing `[capacity, heads, dim]` tensors for grouped-query attention.
///
/// ## Fields
/// - `keys: Tensor` — 3D key tensor `[capacity, heads, key_dim]`
/// - `values: Tensor` — 3D value tensor `[capacity, heads, value_dim]`
/// - `scores: f64_buf` — scratch buffer of length `capacity` for attention weights
/// - `capacity: int` — maximum token sequence length (`0` indicates invalid cache)
/// - `length: int` — current active token prefix length
/// - `heads: int` — number of KV heads
/// - `key_dim: int` — channel width per key head
/// - `value_dim: int` — channel width per value head
struct KVCache {
  pub readonly keys: Tensor, pub readonly values: Tensor, pub readonly scores: f64_buf,
  pub readonly capacity: int, pub length: int, pub readonly heads: int, pub readonly key_dim: int, pub readonly value_dim: int
}

/// Allocates a KV cache for up to `capacity` tokens with `heads` KV heads.
///
/// ## Params
/// - `capacity: int` — maximum number of tokens (`>= 1`)
/// - `heads: int` — number of KV heads (`>= 1`)
/// - `key_dim: int` — per-head key width (`>= 1`)
/// - `value_dim: int` — per-head value width (`>= 1`)
///
/// ## Returns
/// - `KVCache` — allocated KV cache ready for use
///
/// ## Errors
/// - `KVCache { capacity: 0, ... }` — invalid dimensions or capacity overflow
pub fn kv_cache(capacity: int, heads: int, key_dim: int, value_dim: int) -> KVCache {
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

/// Validates that `t` matches a contiguous 3D `[capacity, heads, width]` KV buffer layout.
///
/// ## Params
/// - `t: Tensor` — candidate tensor
/// - `capacity: int` — expected token dimension
/// - `heads: int` — expected head count
/// - `width: int` — expected per-head channel width
///
/// ## Returns
/// - `int` — `1` if layout matches, `0` otherwise
pub fn kv_layout(t: Tensor, capacity: int, heads: int, width: int) -> int {
  return len(t.shape)==3 && t.shape[0]==capacity && t.shape[1]==heads && t.shape[2]==width &&
         !t.offset && t.count==len(t.data) && is_contiguous(t)
}

/// Validates `KVCache` invariants, tensor layouts, and non-aliasing backing buffers.
///
/// ## Params
/// - `c: KVCache` — cache instance to verify
///
/// ## Returns
/// - `int` — `1` if valid, `0` otherwise
pub fn kv_valid(c: KVCache) -> int {
  return c.capacity>0 && c.length>=0 && c.length<=c.capacity &&
    len(c.scores)==c.capacity && kv_layout(c.keys,c.capacity,c.heads,c.key_dim) &&
    kv_layout(c.values,c.capacity,c.heads,c.value_dim) &&
    c.keys.data!=c.values.data && c.keys.data!=c.scores && c.values.data!=c.scores
}

/// Checks whether buffer `v` aliases internal `KVCache` storage (`keys`, `values`, or `scores`).
///
/// ## Params
/// - `c: KVCache` — cache instance
/// - `v: f64_buf` — caller buffer to test for aliasing
///
/// ## Returns
/// - `int` — `1` if aliased, `0` if disjoint
pub fn kv_private(c: KVCache, v: f64_buf) -> int {
  return v==c.scores || v==c.keys.data || v==c.values.data
}

/// Appends one finite key/value token step across all KV heads.
///
/// ## Params
/// - `c: KVCache` — mutable target cache
/// - `key: f64_buf` — flattened key slice of length `c.heads * c.key_dim`
/// - `value: f64_buf` — flattened value slice of length `c.heads * c.value_dim`
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — full cache, invalid lengths, non-finite inputs, or buffer aliasing
pub fn kv_push(mut c: KVCache, key: f64_buf, value: f64_buf) -> int {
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

/// Shrinks active prefix length of `c` to `keep` tokens and zeros freed slots.
///
/// ## Params
/// - `c: KVCache` — mutable target cache
/// - `keep: int` — new active length (`0 <= keep <= c.length`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid cache or out-of-range `keep`
pub fn kv_truncate(mut c: KVCache, keep: int) -> int {
  if !kv_valid(c) || keep<0 || keep>c.length {return 0}
  let start=keep*c.heads
  let end=c.length*c.heads
  for i in irange(start*c.key_dim,end*c.key_dim) {c.keys.data[i]=0.0}
  for j in irange(start*c.value_dim,end*c.value_dim) {c.values.data[j]=0.0}
  buf_fill(c.scores,0.0)
  c.length=keep
  return 1
}

/// Clears all cached tokens in `c` (`keep = 0`) without reallocating backing buffers.
///
/// ## Params
/// - `c: KVCache` — mutable target cache
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid cache
pub fn kv_reset(mut c: KVCache) -> int {return kv_truncate(c,0)}

// inv_sqrt(d) is shared by all heads. Scores are normalized in place
// over the live prefix only. Slots beyond length cannot affect a result.

/// Computes scaled softmax attention weights for one query head over `0..c.length` in `c.scores`.
///
/// ## Params
/// - `c: KVCache` — mutable cache whose `scores` scratch buffer receives weights
/// - `query: f64_buf` — flattened query vector buffer
/// - `q_start: int` — starting element offset of this query head
/// - `kv_head: int` — KV head index in `0..c.heads`
/// - `scale: float` — attention scale factor (typically `1 / sqrt(key_dim)`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — non-finite intermediate attention score
pub fn kv_scores(mut c: KVCache, query: f64_buf, q_start: int, kv_head: int, scale: float) -> int {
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

/// Computes the required output buffer length for `query` against `c`.
///
/// ## Params
/// - `c: KVCache` — target cache
/// - `query: f64_buf` — query vector across all query heads
///
/// ## Returns
/// - `int` — required `out` element count
///
/// ## Errors
/// - `0` — invalid cache, invalid query head count, or aliased query buffer
pub fn kv_output_size(c: KVCache, query: f64_buf) -> int {
  if !kv_valid(c) || !len(query) || len(query)%c.key_dim || kv_private(c,query) {return 0}
  let n=len(query)/c.key_dim
  if n%c.heads || n>33554432/c.value_dim {return 0}
  return n*c.value_dim
}

/// Runs grouped-query attention over live cache tokens writing results into `out`.
///
/// ## Params
/// - `c: KVCache` — mutable cache with at least one token
/// - `query: f64_buf` — flattened query heads buffer
/// - `out: f64_buf` — non-aliasing output buffer of length `kv_output_size(c, query)`
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty/invalid cache, mismatched buffer lengths, aliasing, or non-finite output
pub fn kv_attention_into(mut c: KVCache, query: f64_buf, mut out: f64_buf) -> int {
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

/// Allocates and returns grouped-query attention output for `query` against `c`.
///
/// ## Params
/// - `c: KVCache` — mutable cache
/// - `query: f64_buf` — flattened query heads buffer
///
/// ## Returns
/// - `f64_buf` — newly allocated attention output buffer
///
/// ## Errors
/// - `f64_buf(0)` — invalid inputs or attention failure
pub fn kv_attention(mut c: KVCache, query: f64_buf) -> f64_buf {
  mut out=f64_buf(kv_output_size(c,query))
  if !kv_attention_into(c,query,out) {return f64_buf(0)}
  return out
}

/// Appends `(key, value)` and runs attention into `out`, rolling back `c.length` on failure.
///
/// ## Params
/// - `c: KVCache` — mutable cache
/// - `query: f64_buf` — flattened query heads buffer
/// - `key: f64_buf` — new token key vector
/// - `value: f64_buf` — new token value vector
/// - `out: f64_buf` — non-aliasing output buffer
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — push or attention failure (cache length restored)
pub fn kv_step_into(mut c: KVCache, query: f64_buf, key: f64_buf, value: f64_buf, mut out: f64_buf) -> int {
  let previous=c.length
  if !kv_push(c,key,value) {return 0}
  if kv_attention_into(c,query,out) {return 1}
  kv_truncate(c,previous)
  return 0
}
