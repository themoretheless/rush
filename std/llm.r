//! Single-head CPU reference operations for LLM inference in binary64.

// Single-head CPU reference operations, all in f64. Logits must be finite.
// A prefix length masks the remaining keys, including non-finite padding.

/// Finds the index of the maximum finite element in `scores`.
///
/// ## Params
/// - `scores: f64_buf` — input array of finite floating-point scores
///
/// ## Returns
/// - `int` — zero-based index of the largest element (ties pick first)
///
/// ## Errors
/// - `-1` — `scores` is empty or contains a non-finite value
pub fn argmax(scores: f64_buf) -> int {
  if !len(scores) {return -1}
  mut winner=0
  for i in irange(0,len(scores)) {
    if !finite(scores[i]) {return -1}
    if scores[i]>scores[winner] {winner=i}
  }
  return winner
}

/// Computes numerically stable softmax of `scores` into `out` (in-place allowed).
///
/// ## Params
/// - `scores: f64_buf` — finite input logits
/// - `out: f64_buf` — destination buffer with matching length
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — length mismatch, empty buffer, or non-finite logit
pub fn softmax_into(scores: f64_buf, mut out: f64_buf) -> int {
  if len(scores)!=len(out) {return 0}
  let best=argmax(scores)
  if best<0 {return 0}
  let high=scores[best]
  mut sum=0.0
  for i in irange(0,len(scores)) {
    let value=exp(scores[i]-high)
    sum+=value
    out[i]=value
  }
  for j in irange(0,len(out)) {out[j]=out[j]/sum}
  return 1
}

/// Allocates and returns softmax probabilities for `scores`.
///
/// ## Params
/// - `scores: f64_buf` — finite input logits
///
/// ## Returns
/// - `f64_buf` — normalized probability distribution
///
/// ## Errors
/// - `f64_buf(0)` — empty or non-finite input
pub fn softmax(scores: f64_buf) -> f64_buf {
  mut out=f64_buf(len(scores))
  if !softmax_into(scores,out) {return f64_buf(0)}
  return out
}

/// Evaluates the SiLU (Swish) activation `x * sigmoid(x)`.
///
/// ## Params
/// - `x: float` — scalar input
///
/// ## Returns
/// - `float` — activated value
pub fn silu(x: float) -> float {
  if x>=0.0 {return x/(1.0+exp(-x))}
  let e=exp(x)
  return x*e/(1.0+e)
}

/// Applies RMSNorm (`weight * x / rms(x, epsilon)`) writing into `out`.
///
/// ## Params
/// - `x: f64_buf` — finite input activation vector
/// - `weight: f64_buf` — finite per-channel scale weights (`len == len(x)`)
/// - `epsilon: float` — non-negative finite stability constant
/// - `out: f64_buf` — destination buffer (`len == len(x)`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — length mismatch, invalid `epsilon`, zero scale, or non-finite values
pub fn rms_norm_into(x: f64_buf, weight: f64_buf, epsilon: float, mut out: f64_buf) -> int {
  let n=len(x)
  if !n || len(weight)!=n || len(out)!=n || !finite(epsilon) || epsilon<0.0 {return 0}
  let eps=sqrt(epsilon)
  mut scale=eps
  for i in irange(0,n) {
    if !finite(x[i]) || !finite(weight[i]) {return 0}
    let v=abs(x[i])
    if v>scale {scale=v}
  }
  if !scale {return 0}
  mut sum=0.0
  for j in irange(0,n) {
    let y=x[j]/scale
    out[j]=y
    sum+=y*y
  }
  let e=eps/scale
  let root=sqrt(sum/float(n)+e*e)
  for k in irange(0,n) {out[k]=weight[k]*(out[k]/root)}
  return 1
}

/// Allocates and returns the RMSNorm output for `x`.
///
/// ## Params
/// - `x: f64_buf` — finite input vector
/// - `weight: f64_buf` — finite scale weights
/// - `epsilon: float` — non-negative stability constant
///
/// ## Returns
/// - `f64_buf` — normalized output buffer
///
/// ## Errors
/// - `f64_buf(0)` — normalization validation failure
pub fn rms_norm(x: f64_buf, weight: f64_buf, epsilon: float) -> f64_buf {
  let n=len(x)
  mut out=f64_buf(n)
  if !rms_norm_into(x,weight,epsilon,out) {return f64_buf(0)}
  return out
}

/// Applies rotary positional embedding (RoPE) in place at sequence index `pos`.
///
/// ## Params
/// - `x: f64_buf` — even-length mutable vector rotated in consecutive pairs
/// - `pos: int` — non-negative sequence position index
/// - `base: float` — positive finite frequency base (e.g. `10000.0`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty/odd length, negative `pos`, invalid `base`, or non-finite values
pub fn rope_into(mut x: f64_buf, pos: int, base: float) -> int {
  let n=len(x)
  if !n || n%2 || pos<0 || !finite(base) || base<=0.0 {return 0}
  let half=n/2
  for i in irange(0,half) {
    let a=x[2*i]
    let b=x[2*i+1]
    if !finite(a) || !finite(b) {return 0}
    let angle=float(pos)/pow(base,float(2*i)/float(n))
    let c=cos(angle)
    let s=sin(angle)
    x[2*i]=a*c-b*s
    x[2*i+1]=a*s+b*c
  }
  return 1
}

/// Computes `silu(gate) * up` element-wise into `out`.
///
/// ## Params
/// - `gate: f64_buf` — gate projection vector
/// - `up: f64_buf` — up projection vector (`len == len(gate)`)
/// - `out: f64_buf` — destination vector (`len == len(gate)`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty/mismatched buffer lengths or non-finite elements
pub fn swiglu_into(gate: f64_buf, up: f64_buf, mut out: f64_buf) -> int {
  let n=len(gate)
  if !n || len(up)!=n || len(out)!=n {return 0}
  for i in irange(0,n) {
    let g=gate[i]
    let u=up[i]
    if !finite(g) || !finite(u) {return 0}
    out[i]=silu(g)*u
  }
  return 1
}

// Greedy top-k with increasing token ID on ties. Bounded insertion for
// small k, no full sort or allocation proportional to vocabulary size.

/// Selects the top `k` token indices by score in `logits` (ties break toward lower IDs).
///
/// ## Params
/// - `logits: f64_buf` — finite vocabulary score vector
/// - `k: int` — number of top tokens to select (`1 <= k <= len(logits)`)
///
/// ## Returns
/// - `i64_buf` — length-`k` buffer of selected token indices in descending score order
///
/// ## Errors
/// - `i64_buf(0)` — out-of-range `k` or non-finite score
pub fn top_tokens(logits: f64_buf, k: int) -> i64_buf {
  if k<1 || k>len(logits) {return i64_buf(0)}
  mut ids=i64_buf(k)
  if len(ids)!=k {return i64_buf(0)}
  for i in irange(0,len(logits)) {
    let score=logits[i]
    if !finite(score) {return i64_buf(0)}
    mut p=if i<k {i} else {k}
    while p && score>logits[ids[p-1]] {
      if p<k {ids[p]=ids[p-1]}
      p-=1
    }
    if p<k {ids[p]=i}
  }
  return ids
}

// One query at position visible-1. Later positions are never read.
// Keys are [tokens,head_dim], values are [tokens,value_dim].

/// Evaluates single-head scaled dot-product attention over the first `visible` rows.
///
/// ## Params
/// - `query: f64_buf` — query vector of length `keys.cols`
/// - `keys: Matrix` — `[tokens, head_dim]` key matrix
/// - `values: Matrix` — `[tokens, value_dim]` value matrix (`rows == keys.rows`)
/// - `visible: int` — causal prefix token count (`1 <= visible <= keys.rows`)
///
/// ## Returns
/// - `f64_buf` — weighted output vector of length `values.cols`
///
/// ## Errors
/// - `f64_buf(0)` — invalid matrices, shape mismatch, out-of-range `visible`, or non-finite data
pub fn attention(query: f64_buf, keys: Matrix, values: Matrix, visible: int) -> f64_buf {
  if !matrix_valid(keys) || !matrix_valid(values) || keys.rows!=values.rows ||
     len(query)!=keys.cols || visible<1 || visible>keys.rows {return f64_buf(0)}
  mut scores=f64_buf(visible)
  if len(scores)!=visible {return f64_buf(0)}
  let scale=1.0/sqrt(float(keys.cols))
  for i in irange(0,visible) {
    let start=i*keys.cols
    mut score=0.0
    for j in irange(0,keys.cols) {score+=query[j]*keys.data[start+j]}
    scores[i]=score*scale
  }
  if !softmax_into(scores,scores) {return f64_buf(0)}
  mut out=f64_buf(values.cols)
  if len(out)!=values.cols {return f64_buf(0)}
  for t in irange(0,visible) {
    let p=t*values.cols
    for d in irange(0,values.cols) {
      let v=values.data[p+d]
      if !finite(v) {return f64_buf(0)}
      out[d]+=scores[t]*v
    }
  }
  return out
}
