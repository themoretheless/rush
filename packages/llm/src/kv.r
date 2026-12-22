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

// A step that failed or was cancelled midway leaves zeros, not the heads that
// were ready. Returns 0 for the caller to pass on.
fn kv_discard(mut out: f64_buf) -> int {
  buf_fill(out,0.0)
  return 0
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
    if !kv_scores(c,query,h*c.key_dim,selected,scale) {return kv_discard(out)}
    let dst=h*width
    for i in irange(0,c.length) {
      let start=(i*c.heads+selected)*width
      let weight=c.scores[i]
      for j in irange(0,width) {out[dst+j]=out[dst+j]+weight*values[start+j]}
    }
    for k in irange(0,width) {if !finite(out[dst+k]) {return kv_discard(out)}}
  }
  return 1
}

/// Runs grouped-query attention into `out`, checking `ct` before each query head.
/// Returns `1` on success, `0` on invalid input, non-finite output, or cancellation.
pub fn kv_attention_into_ct(mut c: KVCache, query: f64_buf, mut out: f64_buf, ct: CancelToken) -> int {
  if cancel_check(ct) != 0 { return 0 }
  let size = kv_output_size(c, query)
  if !size || !c.length || len(out) != size || query == out || kv_private(c, out) { return 0 }
  let heads = size / c.value_dim
  let group = heads / c.heads
  let scale = 1.0 / sqrt(float(c.key_dim))
  let values = c.values.data
  let width = c.value_dim
  buf_fill(out, 0.0)
  for h in irange(0, heads) {
    if cancel_check(ct) != 0 { return kv_discard(out) }
    let selected = h / group
    if !kv_scores(c, query, h * c.key_dim, selected, scale) { return kv_discard(out) }
    let dst = h * width
    for i in irange(0, c.length) {
      let start = (i * c.heads + selected) * width
      let weight = c.scores[i]
      for j in irange(0, width) { out[dst + j] = out[dst + j] + weight * values[start + j] }
    }
    for k in irange(0, width) { if !finite(out[dst + k]) { return kv_discard(out) } }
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
  return kv_discard(out)
}

/// Appends `(key, value)` and runs attention unless `ct` (`CancelToken`) is cancelled.
/// Returns `1` on success, `0` on failure or cancellation (restoring cache length).
pub fn kv_step_into_ct(mut c: KVCache, query: f64_buf, key: f64_buf, value: f64_buf, mut out: f64_buf, ct: CancelToken) -> int {
  if cancel_check(ct) != 0 { return 0 }
  let previous = c.length
  if !kv_push(c, key, value) { return 0 }
  if kv_attention_into_ct(c, query, out, ct) {
    if cancel_check(ct) != 0 {
      kv_truncate(c, previous)
      return kv_discard(out)
    }
    return 1
  }
  kv_truncate(c, previous)
  return kv_discard(out)
}

/// Evicts `drop_tokens` oldest non-sink tokens starting at `sink_tokens`, shifting later keys and values left.
///
/// ## Params
/// - `c: KVCache` — mutable target cache
/// - `drop_tokens: int` — positive number of tokens to evict
/// - `sink_tokens: int` — number of initial attention-sink tokens to preserve (`>= 0`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid cache or `sink_tokens + drop_tokens > c.length`
pub fn kv_evict_prefix(mut c: KVCache, drop_tokens: int, sink_tokens: int) -> int {
  if !kv_valid(c) || sink_tokens<0 || drop_tokens<1 || sink_tokens+drop_tokens>c.length {return 0}
  let move_tokens=c.length-sink_tokens-drop_tokens
  if move_tokens>0 {
    let k_row=c.heads*c.key_dim
    let v_row=c.heads*c.value_dim
    let k_cnt=move_tokens*k_row
    let v_cnt=move_tokens*v_row
    if buf_copy(c.keys.data,sink_tokens*k_row,c.keys.data,(sink_tokens+drop_tokens)*k_row,k_cnt)!=k_cnt ||
       buf_copy(c.values.data,sink_tokens*v_row,c.values.data,(sink_tokens+drop_tokens)*v_row,v_cnt)!=v_cnt {return 0}
  }
  return kv_truncate(c,c.length-drop_tokens)
}

/// Appends `(key, value)` to `c`, evicting one oldest non-sink token if the cache is already at capacity.
///
/// ## Params
/// - `c: KVCache` — mutable target cache
/// - `key: f64_buf` — flattened key slice of length `c.heads * c.key_dim`
/// - `value: f64_buf` — flattened value slice of length `c.heads * c.value_dim`
/// - `sink_tokens: int` — initial attention-sink tokens to preserve (`0 <= sink_tokens < c.capacity`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid cache, invalid `sink_tokens`, length/aliasing error, or non-finite inputs (cache preserved)
pub fn kv_push_sliding(mut c: KVCache, key: f64_buf, value: f64_buf, sink_tokens: int) -> int {
  if !kv_valid(c) || sink_tokens<0 || sink_tokens>=c.capacity ||
     len(key)!=c.heads*c.key_dim || len(value)!=c.heads*c.value_dim ||
     kv_private(c,key) || kv_private(c,value) {return 0}
  for i in irange(0,len(key)) {if !finite(key[i]) {return 0}}
  for j in irange(0,len(value)) {if !finite(value[j]) {return 0}}
  if c.length==c.capacity {
    if !kv_evict_prefix(c,1,sink_tokens) {return 0}
  }
  return kv_push(c,key,value)
}

/// Runs causal batched prefill across `seq` rows of `queries`, `keys`, and `values`, writing outputs into `out`.
///
/// ## Params
/// - `c: KVCache` — mutable KV cache with at least `queries.rows` free slots
/// - `queries: Matrix` — `[seq, n_heads * key_dim]` query matrix
/// - `keys: Matrix` — `[seq, c.heads * key_dim]` key matrix
/// - `values: Matrix` — `[seq, c.heads * value_dim]` value matrix
/// - `out: Matrix` — non-aliasing `[seq, n_heads * value_dim]` output matrix
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — shape/capacity mismatch, aliasing, or non-finite values (`c.length` restored)
pub fn kv_prefill_into(mut c: KVCache, queries: Matrix, keys: Matrix, values: Matrix, mut out: Matrix) -> int {
  if !kv_valid(c) || !matrix_valid(queries) || !matrix_valid(keys) ||
     !matrix_valid(values) || !matrix_valid(out) {return 0}
  let seq=queries.rows
  if keys.rows!=seq || values.rows!=seq || out.rows!=seq || c.length+seq>c.capacity {return 0}
  let k_stride=c.heads*c.key_dim
  let v_stride=c.heads*c.value_dim
  let q_stride=queries.cols
  if keys.cols!=k_stride || values.cols!=v_stride || !q_stride || q_stride%c.key_dim {return 0}
  let q_heads=q_stride/c.key_dim
  if q_heads%c.heads || q_heads>33554432/c.value_dim {return 0}
  let o_stride=q_heads*c.value_dim
  if out.cols!=o_stride {return 0}
  if kv_private(c,queries.data) || kv_private(c,keys.data) ||
     kv_private(c,values.data) || kv_private(c,out.data) ||
     out.data==queries.data || out.data==keys.data || out.data==values.data {return 0}
  let prev=c.length
  mut q_row=f64_buf(q_stride)
  mut k_row=f64_buf(k_stride)
  mut v_row=f64_buf(v_stride)
  mut o_row=f64_buf(o_stride)
  if len(q_row)!=q_stride || len(k_row)!=k_stride || len(v_row)!=v_stride || len(o_row)!=o_stride {return 0}
  for t in irange(0,seq) {
    if buf_copy(q_row,0,queries.data,t*q_stride,q_stride)!=q_stride ||
       buf_copy(k_row,0,keys.data,t*k_stride,k_stride)!=k_stride ||
       buf_copy(v_row,0,values.data,t*v_stride,v_stride)!=v_stride ||
       !kv_step_into(c,q_row,k_row,v_row,o_row) ||
       buf_copy(out.data,t*o_stride,o_row,0,o_stride)!=o_stride {
      kv_truncate(c,prev)
      return 0
    }
  }
  return 1
}

/// # Transformer Layer Weights
///
/// Weight bundle for one pre-norm GQA + NeoX-RoPE + SwiGLU decoder layer.
///
/// ## Fields
/// - `norm_attn: f64_buf` — pre-attention RMSNorm scale (`[dim]`)
/// - `wq: Matrix` — query projection (`[n_heads * head_dim, dim]`)
/// - `wk: Matrix` — key projection (`[n_kv_heads * head_dim, dim]`)
/// - `wv: Matrix` — value projection (`[n_kv_heads * head_dim, dim]`)
/// - `wo: Matrix` — attention output projection (`[dim, n_heads * head_dim]`)
/// - `norm_ffn: f64_buf` — pre-FFN RMSNorm scale (`[dim]`)
/// - `w_gate: Matrix` — SwiGLU gate projection (`[hidden_dim, dim]`)
/// - `w_up: Matrix` — SwiGLU up projection (`[hidden_dim, dim]`)
/// - `w_down: Matrix` — SwiGLU down projection (`[dim, hidden_dim]`)
readonly struct TransformerWeights {
  pub norm_attn: f64_buf, pub wq: Matrix, pub wk: Matrix, pub wv: Matrix, pub wo: Matrix,
  pub norm_ffn: f64_buf, pub w_gate: Matrix, pub w_up: Matrix, pub w_down: Matrix
}

/// # Transformer Layer Scratch
///
/// Pre-allocated activation scratch buffers shared across decoding steps to avoid per-token allocations.
///
/// ## Fields
/// - `xb: f64_buf` — normalized hidden state (`[dim]`)
/// - `q: f64_buf` — query projection buffer (`[n_heads * head_dim]`)
/// - `k: f64_buf` — key projection buffer (`[n_kv_heads * head_dim]`)
/// - `v: f64_buf` — value projection buffer (`[n_kv_heads * head_dim]`)
/// - `attn_out: f64_buf` — attention output buffer (`[n_heads * head_dim]`)
/// - `proj: f64_buf` — residual projection buffer (`[dim]`)
/// - `gate: f64_buf` — FFN gate activation buffer (`[hidden_dim]`)
/// - `up: f64_buf` — FFN up activation buffer (`[hidden_dim]`)
struct TransformerScratch {
  pub readonly xb: f64_buf, pub readonly q: f64_buf, pub readonly k: f64_buf, pub readonly v: f64_buf,
  pub readonly attn_out: f64_buf, pub readonly proj: f64_buf, pub readonly gate: f64_buf, pub readonly up: f64_buf
}

/// Allocates reusable scratch buffers for one transformer layer decode step.
///
/// ## Params
/// - `dim: int` — model hidden width (`>= 1`)
/// - `n_heads: int` — query head count (`>= 1`, divisible by `n_kv_heads`)
/// - `n_kv_heads: int` — KV head count (`>= 1`)
/// - `head_dim: int` — even per-head channel width (`>= 2`)
/// - `hidden_dim: int` — FFN intermediate width (`>= 1`)
///
/// ## Returns
/// - `TransformerScratch` — allocated scratch bundle (zero-length buffers on invalid arguments)
pub fn transformer_scratch(dim: int, n_heads: int, n_kv_heads: int, head_dim: int, hidden_dim: int) -> TransformerScratch {
  if dim<1 || n_heads<1 || n_kv_heads<1 || head_dim<2 || head_dim%2 ||
     hidden_dim<1 || n_heads%n_kv_heads ||
     n_heads>33554432/head_dim || n_kv_heads>33554432/head_dim {
    return TransformerScratch{
      xb:f64_buf(0),q:f64_buf(0),k:f64_buf(0),v:f64_buf(0),
      attn_out:f64_buf(0),proj:f64_buf(0),gate:f64_buf(0),up:f64_buf(0)
    }
  }
  let q_dim=n_heads*head_dim
  let kv_dim=n_kv_heads*head_dim
  return TransformerScratch{
    xb:f64_buf(dim),q:f64_buf(q_dim),k:f64_buf(kv_dim),v:f64_buf(kv_dim),
    attn_out:f64_buf(q_dim),proj:f64_buf(dim),gate:f64_buf(hidden_dim),up:f64_buf(hidden_dim)
  }
}

/// Executes one pre-norm decoder layer step in place on `x` using `w`, updating `kv` at position `pos`.
///
/// ## Params
/// - `x: f64_buf` — mutable hidden activation vector of length `dim`
/// - `w: TransformerWeights` — immutable layer weight bundle
/// - `kv: KVCache` — mutable layer KV cache
/// - `sc: TransformerScratch` — pre-allocated layer scratch buffers
/// - `pos: int` — non-negative token sequence position for NeoX RoPE
/// - `rope_base: float` — positive finite RoPE base frequency
/// - `eps: float` — non-negative RMSNorm epsilon
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — shape mismatch, aliasing, invalid parameters, or non-finite values
pub fn transformer_layer_into(mut x: f64_buf, w: TransformerWeights, mut kv: KVCache, mut sc: TransformerScratch, pos: int, rope_base: float, eps: float) -> int {
  let dim=len(x)
  if !dim || !kv_valid(kv) || kv.key_dim!=kv.value_dim || kv.key_dim<2 || kv.key_dim%2 {return 0}
  let head_dim=kv.key_dim
  let n_kv_heads=kv.heads
  if !matrix_valid(w.wq) || w.wq.cols!=dim || w.wq.rows<head_dim || w.wq.rows%head_dim {return 0}
  let n_heads=w.wq.rows/head_dim
  if n_heads%n_kv_heads {return 0}
  let q_dim=n_heads*head_dim
  let kv_dim=n_kv_heads*head_dim
  if len(w.norm_attn)!=dim || len(w.norm_ffn)!=dim ||
     !matrix_valid(w.wk) || w.wk.rows!=kv_dim || w.wk.cols!=dim ||
     !matrix_valid(w.wv) || w.wv.rows!=kv_dim || w.wv.cols!=dim ||
     !matrix_valid(w.wo) || w.wo.rows!=dim || w.wo.cols!=q_dim ||
     !matrix_valid(w.w_gate) || w.w_gate.cols!=dim ||
     !matrix_valid(w.w_up) || w.w_up.rows!=w.w_gate.rows || w.w_up.cols!=dim ||
     !matrix_valid(w.w_down) || w.w_down.rows!=dim || w.w_down.cols!=w.w_gate.rows {return 0}
  let hidden_dim=w.w_gate.rows
  mut xb=sc.xb
  mut q=sc.q
  mut k=sc.k
  mut v=sc.v
  mut attn_out=sc.attn_out
  mut proj=sc.proj
  mut gate=sc.gate
  mut up=sc.up
  if len(xb)!=dim || len(q)!=q_dim || len(k)!=kv_dim || len(v)!=kv_dim ||
     len(attn_out)!=q_dim || len(proj)!=dim || len(gate)!=hidden_dim || len(up)!=hidden_dim ||
     x==xb || x==proj || xb==proj || gate==up || q==k || k==v || q==v {return 0}
  if !rms_norm_into(x,w.norm_attn,eps,xb) {return 0}
  if !matvec_into(w.wq,xb,q) || !matvec_into(w.wk,xb,k) || !matvec_into(w.wv,xb,v) {return 0}
  if !rope_neox_into(q,n_heads,head_dim,pos,rope_base) ||
     !rope_neox_into(k,n_kv_heads,head_dim,pos,rope_base) {return 0}
  if !kv_step_into(kv,q,k,v,attn_out) {return 0}
  if !matvec_into(w.wo,attn_out,proj) || !vec_add_into(x,proj,x) {return 0}
  if !rms_norm_into(x,w.norm_ffn,eps,xb) {return 0}
  if !matvec_into(w.w_gate,xb,gate) || !matvec_into(w.w_up,xb,up) {return 0}
  if !swiglu_into(gate,up,gate) {return 0}
  if !matvec_into(w.w_down,gate,proj) || !vec_add_into(x,proj,x) {return 0}
  return 1
}

/// # Float32 KV Cache (Online Softmax GQA)
struct KVCacheF32 { pub capacity: int, pub used: int, pub heads: int, pub head_dim: int, pub keys: f32_buf, pub values: f32_buf }

/// Allocates a float32 KV cache for `capacity` tokens with `heads` KV heads of width `head_dim`.
pub fn kv_f32_cache(capacity: int, heads: int, head_dim: int) -> KVCacheF32 {
  if capacity<1 || heads<1 || head_dim<1 || capacity>33554432/heads || capacity*heads>33554432/head_dim {
    return KVCacheF32{capacity:0,used:0,heads:0,head_dim:0,keys:f32_buf(0),values:f32_buf(0)}
  }
  let total=capacity*heads*head_dim
  return KVCacheF32{capacity:capacity,used:0,heads:heads,head_dim:head_dim,keys:f32_buf(total),values:f32_buf(total)}
}

/// Resets the float32 KV cache position to zero without freeing storage.
pub fn kv_f32_reset(mut c: KVCacheF32) -> int {
  c.used=0
  return 1
}

/// Appends one `[heads * head_dim]` key/value token slice to `c`.
pub fn kv_f32_push(mut c: KVCacheF32, key: readonly f32_buf, value: readonly f32_buf) -> int {
  if c.capacity<1 || c.heads<1 || c.head_dim<1 || c.used<0 || c.used>=c.capacity {return 0}
  let stride=c.heads*c.head_dim
  if len(c.keys)<c.capacity*stride || len(c.values)<c.capacity*stride || len(key)!=stride || len(value)!=stride {return 0}
  let base=c.used*stride
  if buf_copy(c.keys,base,key,0,stride)!=stride || buf_copy(c.values,base,value,0,stride)!=stride {return 0}
  c.used+=1
  return 1
}

/// Computes single-pass online-softmax grouped-query attention in `f32_buf` (0 heap allocations).
pub fn kv_f32_attention_into(c: KVCacheF32, query: readonly f32_buf, n_heads: int, mut out: f32_buf) -> int {
  let d=c.head_dim
  let kv_heads=c.heads
  if c.capacity<1 || c.used<1 || n_heads<1 || kv_heads<1 || n_heads%kv_heads!=0 || len(query)!=n_heads*d || len(out)!=n_heads*d || query==out {return 0}
  let gqa=n_heads/kv_heads
  let kv_stride=kv_heads*d
  let scale=1.0/sqrt(float(d))
  for kv_h in 0..kv_heads {
    let q_base=kv_h*gqa
    let kv_off0=kv_h*d
    let k0=c.keys[kv_off0..kv_off0+d]
    for g in 0..gqa {
      let h=q_base+g
      let q_h=query[h*d..(h+1)*d]
      mut out_h=out[h*d..(h+1)*d]
      buf_copy(out_h,0,c.values,kv_off0,d)
      mut m=f32_dot(q_h,k0)*scale
      mut l=1.0
      for t in 1..c.used {
        let off=t*kv_stride+kv_off0
        let kt=c.keys[off..off+d]
        let vt=c.values[off..off+d]
        let sc=f32_dot(q_h,kt)*scale
        if sc>m {
          let rescale=exp(m-sc)
          for i in 0..d {out_h[i]=out_h[i]*rescale}
          l=l*rescale+1.0
          m=sc
          f32_axpy(out_h,vt,1.0)
        } else {
          let w=exp(sc-m)
          l=l+w
          f32_axpy(out_h,vt,w)
        }
      }
      let inv_l=1.0/l
      for i in 0..d {out_h[i]=out_h[i]*inv_l}
    }
  }
  return 1
}

/// # Quantized Matrix Weight (`0=F32`, `8=Q8_0`, `2=Q4_0`)
readonly struct QuantWeight { pub qtype: int, pub rows: int, pub cols: int, pub f32_data: readonly f32_buf, pub q_data: readonly u8_buf }

/// Wraps an `f32_buf` matrix `[rows, cols]` as a `QuantWeight`.
pub fn qw_f32(w: readonly f32_buf, rows: int, cols: int) -> QuantWeight {
  return QuantWeight{qtype:0,rows:rows,cols:cols,f32_data:w,q_data:u8_buf(0)}
}

/// Wraps a GGML `Q8_0` byte buffer `[rows, cols]` as a `QuantWeight`.
pub fn qw_q8_0(w: readonly u8_buf, rows: int, cols: int) -> QuantWeight {
  return QuantWeight{qtype:8,rows:rows,cols:cols,f32_data:f32_buf(0),q_data:w}
}

/// Wraps a GGML `Q4_0` byte buffer `[rows, cols]` as a `QuantWeight`.
pub fn qw_q4_0(w: readonly u8_buf, rows: int, cols: int) -> QuantWeight {
  return QuantWeight{qtype:2,rows:rows,cols:cols,f32_data:f32_buf(0),q_data:w}
}

/// # Float32 / Quantized Transformer Layer Weights
readonly struct TransformerWeightsF32 { pub dim: int, pub n_heads: int, pub n_kv_heads: int, pub head_dim: int, pub hidden_dim: int, pub norm_attn: readonly f32_buf, pub norm_ffn: readonly f32_buf, pub wq: QuantWeight, pub wk: QuantWeight, pub wv: QuantWeight, pub wo: QuantWeight, pub w_gate: QuantWeight, pub w_up: QuantWeight, pub w_down: QuantWeight }

/// # Float32 Transformer Layer Scratch Buffers
struct TransformerScratchF32 { pub readonly xb: f32_buf, pub readonly q: f32_buf, pub readonly k: f32_buf, pub readonly v: f32_buf, pub readonly attn_out: f32_buf, pub readonly proj: f32_buf, pub readonly gate: f32_buf, pub readonly up: f32_buf }

/// Allocates reusable `f32_buf` scratch space for `transformer_layer_f32_into`.
pub fn transformer_scratch_f32(dim: int, n_heads: int, n_kv_heads: int, head_dim: int, hidden_dim: int) -> TransformerScratchF32 {
  if dim<1 || n_heads<1 || n_kv_heads<1 || head_dim<2 || head_dim%2!=0 || hidden_dim<1 || n_heads%n_kv_heads!=0 || n_heads>33554432/head_dim || n_kv_heads>33554432/head_dim {
    return TransformerScratchF32{xb:f32_buf(0),q:f32_buf(0),k:f32_buf(0),v:f32_buf(0),attn_out:f32_buf(0),proj:f32_buf(0),gate:f32_buf(0),up:f32_buf(0)}
  }
  let q_dim=n_heads*head_dim
  let kv_dim=n_kv_heads*head_dim
  return TransformerScratchF32{xb:f32_buf(dim),q:f32_buf(q_dim),k:f32_buf(kv_dim),v:f32_buf(kv_dim),attn_out:f32_buf(q_dim),proj:f32_buf(dim),gate:f32_buf(hidden_dim),up:f32_buf(hidden_dim)}
}

fn _tqw_proj(w: QuantWeight, x: readonly f32_buf, mut out: f32_buf) -> int {
  return linear_q_f32(w.f32_data,w.q_data,w.qtype,x,out,w.rows,w.cols)
}

/// Runs one `f32`/quantized pre-norm GQA + RoPE + SwiGLU decoder layer step in place on `x`.
pub fn transformer_layer_f32_into(mut x: f32_buf, w: TransformerWeightsF32, mut kv: KVCacheF32, mut sc: TransformerScratchF32, pos: int, rope_base: float, eps: float) -> int {
  let dim=w.dim
  let n_heads=w.n_heads
  let n_kv=w.n_kv_heads
  let hd=w.head_dim
  let q_dim=n_heads*hd
  let kv_dim=n_kv*hd
  if dim<1 || len(x)!=dim || pos<0 || rope_base<=0.0 || eps<=0.0 || kv.heads!=n_kv || kv.head_dim!=hd {return 0}
  if len(sc.xb)!=dim || len(sc.q)!=q_dim || len(sc.k)!=kv_dim || len(sc.v)!=kv_dim || len(sc.attn_out)!=q_dim || len(sc.proj)!=dim || len(sc.gate)!=w.hidden_dim || len(sc.up)!=w.hidden_dim {return 0}
  if !f32_rms_norm(x,w.norm_attn,eps,sc.xb) {return 0}
  if !_tqw_proj(w.wq,sc.xb,sc.q) || !_tqw_proj(w.wk,sc.xb,sc.k) || !_tqw_proj(w.wv,sc.xb,sc.v) {return 0}
  if !f32_rope(sc.q,n_heads,hd,pos,rope_base,1) || !f32_rope(sc.k,n_kv,hd,pos,rope_base,1) {return 0}
  if !kv_f32_push(kv,sc.k,sc.v) {return 0}
  if !kv_f32_attention_into(kv,sc.q,n_heads,sc.attn_out) {kv.used-=1; return 0}
  if !_tqw_proj(w.wo,sc.attn_out,sc.proj) || !f32_axpy(x,sc.proj,1.0) {kv.used-=1; return 0}
  if !f32_rms_norm(x,w.norm_ffn,eps,sc.xb) {kv.used-=1; return 0}
  if !_tqw_proj(w.w_gate,sc.xb,sc.gate) || !_tqw_proj(w.w_up,sc.xb,sc.up) {kv.used-=1; return 0}
  if !f32_swiglu(sc.gate,sc.up,sc.gate) {kv.used-=1; return 0}
  if !_tqw_proj(w.w_down,sc.gate,sc.proj) || !f32_axpy(x,sc.proj,1.0) {kv.used-=1; return 0}
  return 1
}
