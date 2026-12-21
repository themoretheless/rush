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
  let step=pow(base,-2.0/float(n))
  mut inv_freq=1.0
  for i in irange(0,half) {
    let a=x[2*i]
    let b=x[2*i+1]
    if !finite(a) || !finite(b) {return 0}
    let angle=float(pos)*inv_freq
    let c=cos(angle)
    let s=sin(angle)
    x[2*i]=a*c-b*s
    x[2*i+1]=a*s+b*c
    inv_freq*=step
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

/// Evaluates exact Gaussian Error Linear Unit `0.5 * x * (1 + erf(x / sqrt(2)))`.
///
/// ## Params
/// - `x: float` — scalar input
///
/// ## Returns
/// - `float` — activated value
pub fn gelu(x: float) -> float {
  return 0.5*x*(1.0+erf(x/sqrt(2.0)))
}

/// Evaluates the tanh GELU approximation `0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))`.
///
/// ## Params
/// - `x: float` — scalar input
///
/// ## Returns
/// - `float` — activated value
pub fn gelu_tanh(x: float) -> float {
  let k=sqrt(2.0/pi())
  return 0.5*x*(1.0+tanh(k*(x+0.044715*x*x*x)))
}

/// Applies LayerNorm `((x - mean) / sqrt(var + epsilon)) * weight + bias` into `out` (in-place allowed).
///
/// ## Params
/// - `x: f64_buf` — finite input vector
/// - `weight: f64_buf` — finite per-channel gain weights (`len == len(x)`)
/// - `bias: f64_buf` — finite per-channel bias terms (`len == len(x)`)
/// - `epsilon: float` — non-negative finite stability constant
/// - `out: f64_buf` — destination buffer (`len == len(x)`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty/mismatched buffers, invalid `epsilon`, zero variance with `epsilon == 0`, or non-finite values
pub fn layer_norm_into(x: f64_buf, weight: f64_buf, bias: f64_buf, epsilon: float, mut out: f64_buf) -> int {
  let n=len(x)
  if !n || len(weight)!=n || len(bias)!=n || len(out)!=n || !finite(epsilon) || epsilon<0.0 {return 0}
  mut sum=0.0
  for i in irange(0,n) {
    let xi=x[i]
    if !finite(xi) || !finite(weight[i]) || !finite(bias[i]) {return 0}
    sum+=xi
  }
  let mean=sum/float(n)
  mut var_sum=0.0
  for j in irange(0,n) {
    let d=x[j]-mean
    var_sum+=d*d
  }
  let denom=sqrt(var_sum/float(n)+epsilon)
  if !finite(denom) || denom==0.0 {return 0}
  for k in irange(0,n) {
    let y=((x[k]-mean)/denom)*weight[k]+bias[k]
    if !finite(y) {return 0}
    out[k]=y
  }
  return 1
}

/// Allocates and returns LayerNorm output for `x`.
///
/// ## Params
/// - `x: f64_buf` — finite input vector
/// - `weight: f64_buf` — finite gain weights
/// - `bias: f64_buf` — finite bias terms
/// - `epsilon: float` — non-negative finite stability constant
///
/// ## Returns
/// - `f64_buf` — normalized output buffer
///
/// ## Errors
/// - `f64_buf(0)` — normalization validation failure
pub fn layer_norm(x: f64_buf, weight: f64_buf, bias: f64_buf, epsilon: float) -> f64_buf {
  mut out=f64_buf(len(x))
  if !layer_norm_into(x,weight,bias,epsilon,out) {return f64_buf(0)}
  return out
}

/// Copies embedding row `token_id` from `[vocab, dim]` `table` into `out`.
///
/// ## Params
/// - `table: Matrix` — valid `[vocab, dim]` embedding matrix
/// - `token_id: int` — zero-based token index in `0..table.rows`
/// - `out: f64_buf` — non-aliasing destination vector (`len == table.cols`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid matrix, out-of-range `token_id`, length mismatch, aliasing, or non-finite row values
pub fn embedding_lookup_into(table: Matrix, token_id: int, mut out: f64_buf) -> int {
  if !matrix_valid(table) || token_id<0 || token_id>=table.rows ||
     len(out)!=table.cols || out==table.data {return 0}
  let start=token_id*table.cols
  for i in irange(0,table.cols) {
    let v=table.data[start+i]
    if !finite(v) {return 0}
    out[i]=v
  }
  return 1
}

/// Computes element-wise vector sum `a + b` into `out` (in-place allowed).
///
/// ## Params
/// - `a: f64_buf` — first operand vector
/// - `b: f64_buf` — second operand vector (`len == len(a)`)
/// - `out: f64_buf` — destination vector (`len == len(a)`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty/mismatched buffers or non-finite result
pub fn vec_add_into(a: f64_buf, b: f64_buf, mut out: f64_buf) -> int {
  let n=len(a)
  if !n || len(b)!=n || len(out)!=n {return 0}
  for i in irange(0,n) {
    let v=a[i]+b[i]
    if !finite(v) {return 0}
    out[i]=v
  }
  return 1
}

/// Applies NeoX split-half RoPE `(i, i + head_dim/2)` in place across `n_heads` heads.
///
/// ## Params
/// - `x: f64_buf` — flattened buffer of length `n_heads * head_dim`
/// - `n_heads: int` — number of heads (`>= 1`)
/// - `head_dim: int` — even per-head channel width (`>= 2`)
/// - `pos: int` — non-negative sequence position index
/// - `base: float` — positive finite frequency base (e.g. `10000.0`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid shape/position/base or non-finite values (`x` left unmodified)
pub fn rope_neox_into(mut x: f64_buf, n_heads: int, head_dim: int, pos: int, base: float) -> int {
  if n_heads<1 || head_dim<2 || head_dim%2 || len(x)!=n_heads*head_dim ||
     pos<0 || !finite(base) || base<=0.0 {return 0}
  for idx in irange(0,len(x)) {if !finite(x[idx]) {return 0}}
  let half=head_dim/2
  let inv_step=pow(base,-2.0/float(head_dim))
  mut angle=float(pos)
  for i in irange(0,half) {
    let c=cos(angle)
    let s=sin(angle)
    for h in irange(0,n_heads) {
      let o=h*head_dim
      let a=x[o+i]
      let b=x[o+i+half]
      x[o+i]=a*c-b*s
      x[o+i+half]=a*s+b*c
    }
    angle=angle*inv_step
  }
  return 1
}

/// Applies interleaved pair RoPE `(2*i, 2*i + 1)` in place across `n_heads` heads.
///
/// ## Params
/// - `x: f64_buf` — flattened buffer of length `n_heads * head_dim`
/// - `n_heads: int` — number of heads (`>= 1`)
/// - `head_dim: int` — even per-head channel width (`>= 2`)
/// - `pos: int` — non-negative sequence position index
/// - `base: float` — positive finite frequency base (e.g. `10000.0`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid shape/position/base or non-finite values (`x` left unmodified)
pub fn rope_heads_into(mut x: f64_buf, n_heads: int, head_dim: int, pos: int, base: float) -> int {
  if n_heads<1 || head_dim<2 || head_dim%2 || len(x)!=n_heads*head_dim ||
     pos<0 || !finite(base) || base<=0.0 {return 0}
  for idx in irange(0,len(x)) {if !finite(x[idx]) {return 0}}
  let half=head_dim/2
  let inv_step=pow(base,-2.0/float(head_dim))
  mut angle=float(pos)
  for i in irange(0,half) {
    let c=cos(angle)
    let s=sin(angle)
    for h in irange(0,n_heads) {
      let o=h*head_dim
      let a=x[o+2*i]
      let b=x[o+2*i+1]
      x[o+2*i]=a*c-b*s
      x[o+2*i+1]=a*s+b*c
    }
    angle=angle*inv_step
  }
  return 1
}

/// # LLM Sampling PRNG
///
/// Deterministic 48-bit linear congruential generator for reproducible token sampling.
///
/// ## Fields
/// - `state: int` — internal 48-bit LCG state
struct LlmRng {pub state: int}

/// Initializes a deterministic 48-bit sampling PRNG from `seed`.
///
/// ## Params
/// - `seed: int` — initial integer seed
///
/// ## Returns
/// - `LlmRng` — initialized generator state
pub fn llm_rng(seed: int) -> LlmRng {
  return LlmRng{state:(seed^25214903917)&281474976710655}
}

/// Advances `rng` and returns a pseudo-random uniform scalar in `[0.0, 1.0)`.
///
/// ## Params
/// - `rng: LlmRng` — mutable generator state
///
/// ## Returns
/// - `float` — uniform variate in `[0.0, 1.0)`
pub fn llm_rng_next(mut rng: LlmRng) -> float {
  rng.state=(rng.state*25214903917+11)&281474976710655
  return float((rng.state>>16)&2147483647)/2147483648.0
}

/// Applies Ctrl-style repetition penalty in place across unique token IDs in `recent_tokens`.
///
/// ## Params
/// - `logits: f64_buf` — mutable vocabulary score vector
/// - `recent_tokens: i64_buf` — previously generated token IDs (duplicates ignored)
/// - `penalty: float` — positive finite factor (`> 1.0` discourages repeats, `1.0` is a no-op)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — empty logits, invalid `penalty`, out-of-range token ID, or non-finite logit
pub fn apply_repetition_penalty_into(mut logits: f64_buf, recent_tokens: i64_buf, penalty: float) -> int {
  let n=len(logits)
  if !n || !finite(penalty) || penalty<=0.0 {return 0}
  if penalty==1.0 {return 1}
  let m=len(recent_tokens)
  if m==0 {return 1}
  mut seen=u8_buf((n+7)/8)
  let inv_pen=1.0/penalty
  for i in irange(0,m) {
    let tok=recent_tokens[i]
    if tok<0 || tok>=n {return 0}
    let byte_i=tok>>3
    let bit=1<<(tok&7)
    if (seen[byte_i]&bit)==0 {
      seen[byte_i]=seen[byte_i]+bit
      let v=logits[tok]
      if !finite(v) {return 0}
      logits[tok]=if v>0.0 {v*inv_pen} else {v*penalty}
    }
  }
  return 1
}

/// Samples a token ID from `logits` using temperature, `min_p`, `top_k`, and nucleus `top_p`.
///
/// ## Params
/// - `logits: f64_buf` — finite vocabulary score vector
/// - `temperature: float` — non-negative scaling (`0.0` picks greedy `argmax`)
/// - `top_k: int` — maximum candidate count (`0` disables top-k cutoff)
/// - `top_p: float` — cumulative probability threshold in `(0.0, 1.0]`
/// - `min_p: float` — minimum relative probability floor vs peak in `[0.0, 1.0]`
/// - `rng: LlmRng` — mutable deterministic PRNG
///
/// ## Returns
/// - `int` — sampled zero-based token ID
///
/// ## Errors
/// - `-1` — empty/non-finite logits or out-of-range sampling hyperparameters
pub fn sample_token(logits: f64_buf, temperature: float, top_k: int, top_p: float, min_p: float, mut rng: LlmRng) -> int {
  let n=len(logits)
  if !n || !finite(temperature) || temperature<0.0 || top_k<0 ||
     !finite(top_p) || top_p<=0.0 || top_p>1.0 ||
     !finite(min_p) || min_p<0.0 || min_p>1.0 {return -1}
  if temperature==0.0 {return argmax(logits)}
  mut probs=f64_buf(n)
  for i in irange(0,n) {
    let v=logits[i]
    if !finite(v) {return -1}
    probs[i]=v/temperature
  }
  if !softmax_into(probs,probs) {return -1}
  let best=argmax(probs)
  if best<0 {return -1}
  let floor_p=min_p*probs[best]
  if top_k==1 {let _u=llm_rng_next(rng);return best}
  if top_k>1 && top_k<n {
    mut cand=i64_buf(top_k)
    mut cnt=0
    for i in irange(0,n) {
      let pi=probs[i]
      if pi>=floor_p {
        if cnt<top_k {
          cand[cnt]=i;cnt+=1
          if cnt==top_k {
            mut start=cnt/2
            while start {
              start-=1
              mut cur=start
              while cur*2+1<cnt {
                let l=cur*2+1
                let r=l+1
                mut w=l
                if r<cnt {
                  let ir=cand[r];let il=cand[l]
                  if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
                }
                let ic=cand[cur];let iw=cand[w]
                if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {
                  cand[cur]=iw;cand[w]=ic;cur=w
                } else {break}
              }
            }
          }
        } else {
          let root=cand[0];let pr=probs[root]
          if pi>pr || (pi==pr && i<root) {
            cand[0]=i
            mut cur=0
            while cur*2+1<top_k {
              let l=cur*2+1
              let r=l+1
              mut w=l
              if r<top_k {
                let ir=cand[r];let il=cand[l]
                if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
              }
              let ic=cand[cur];let iw=cand[w]
              if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {
                cand[cur]=iw;cand[w]=ic;cur=w
              } else {break}
            }
          }
        }
      }
    }
    if !cnt {cand[0]=best;cnt=1}
    if cnt>1 {
      if cnt<top_k {
        mut start=cnt/2
        while start {
          start-=1
          mut cur=start
          while cur*2+1<cnt {
            let l=cur*2+1
            let r=l+1
            mut w=l
            if r<cnt {
              let ir=cand[r];let il=cand[l]
              if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
            }
            let ic=cand[cur];let iw=cand[w]
            if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {
              cand[cur]=iw;cand[w]=ic;cur=w
            } else {break}
          }
        }
      }
      mut end=cnt-1
      while end>0 {
        let top=cand[0];cand[0]=cand[end];cand[end]=top
        mut cur=0
        while cur*2+1<end {
          let l=cur*2+1
          let r=l+1
          mut w=l
          if r<end {
            let ir=cand[r];let il=cand[l]
            if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
          }
          let ic=cand[cur];let iw=cand[w]
          if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {
            cand[cur]=iw;cand[w]=ic;cur=w
          } else {break}
        }
        end-=1
      }
    }
    mut cum=0.0
    mut keep=1
    for j in irange(0,cnt) {
      cum+=probs[cand[j]]
      keep=j+1
      if cum>=top_p {break}
    }
    let target=llm_rng_next(rng)*cum
    mut acc=0.0
    for j in irange(0,keep) {
      acc+=probs[cand[j]]
      if acc>target {return cand[j]}
    }
    return cand[keep-1]
  }
  mut cand=i64_buf(n)
  mut cnt=0
  for i in irange(0,n) {
    if probs[i]>=floor_p {cand[cnt]=i;cnt+=1}
  }
  if !cnt {cand[0]=best;cnt=1}
  // Build max-heap (tie-break toward lower token ID) and extract lazily until top_p
  mut start=cnt/2
  while start {
    start-=1
    mut cur=start
    while cur*2+1<cnt {
      let l=cur*2+1
      let r=l+1
      mut w=l
      if r<cnt {
        let ir=cand[r];let il=cand[l]
        if probs[ir]>probs[il] || (probs[ir]==probs[il] && ir<il) {w=r}
      }
      let ic=cand[cur];let iw=cand[w]
      if probs[iw]>probs[ic] || (probs[iw]==probs[ic] && iw<ic) {
        cand[cur]=iw;cand[w]=ic;cur=w
      } else {break}
    }
  }
  mut cum=0.0
  mut keep=0
  mut end=cnt-1
  while keep<cnt {
    let top=cand[0];cand[0]=cand[end];cand[end]=top
    cum+=probs[top]
    keep+=1
    if cum>=top_p || end==0 {break}
    mut cur=0
    while cur*2+1<end {
      let l=cur*2+1
      let r=l+1
      mut w=l
      if r<end {
        let ir=cand[r];let il=cand[l]
        if probs[ir]>probs[il] || (probs[ir]==probs[il] && ir<il) {w=r}
      }
      let ic=cand[cur];let iw=cand[w]
      if probs[iw]>probs[ic] || (probs[iw]==probs[ic] && iw<ic) {
        cand[cur]=iw;cand[w]=ic;cur=w
      } else {break}
    }
    end-=1
  }
  let target=llm_rng_next(rng)*cum
  mut acc=0.0
  for j in irange(0,keep) {
    let idx=cand[cnt-1-j]
    acc+=probs[idx]
    if acc>target {return idx}
  }
  return cand[cnt-keep]
}

/// Returns the index of the maximum finite element in an `f32_buf`, or `-1` on invalid input.
pub fn f32_argmax(scores: readonly f32_buf) -> int {
  if !len(scores) {return -1}
  mut winner=0
  for i in 0..len(scores) {
    if !finite(scores[i]) {return -1}
    if scores[i]>scores[winner] {winner=i}
  }
  return winner
}

/// Linear projection `out = W * x` dispatching on GGML type (`0=F32`, `8=Q8_0`, `2=Q4_0`).
pub fn linear_q_f32(w_f32: readonly f32_buf, w_bytes: readonly u8_buf, qtype: int, x: readonly f32_buf, mut out: f32_buf, rows: int, cols: int) -> int {
  if qtype==0 {return f32_matvec(w_f32,x,out,rows,cols)}
  if qtype==8 {return q8_0_matvec(w_bytes,x,out,rows,cols)}
  if qtype==2 {return q4_0_matvec(w_bytes,x,out,rows,cols)}
  return 0
}

/// Samples a token ID from `f32_buf` logits using temperature, `min_p`, `top_k`, and `top_p`.
pub fn f32_sample_token(logits: readonly f32_buf, temperature: float, top_k: int, top_p: float, min_p: float, mut rng: LlmRng) -> int {
  let n=len(logits)
  if !n || !finite(temperature) || temperature<0.0 || top_k<0 || !finite(top_p) || top_p<=0.0 || top_p>1.0 || !finite(min_p) || min_p<0.0 || min_p>1.0 {return -1}
  if temperature==0.0 {return f32_argmax(logits)}
  mut probs=f32_buf(n)
  for i in 0..n {
    let v=logits[i]
    if !finite(v) {return -1}
    probs[i]=v/temperature
  }
  if !f32_softmax(probs,probs) {return -1}
  let best=f32_argmax(probs)
  if best<0 {return -1}
  let floor_p=min_p*probs[best]
  if top_k==1 {let _u=llm_rng_next(rng);return best}
  if top_k>1 && top_k<n {
    mut cand=i64_buf(top_k)
    mut cnt=0
    for i in 0..n {
      let pi=probs[i]
      if pi>=floor_p {
        if cnt<top_k {
          cand[cnt]=i;cnt+=1
          if cnt==top_k {
            mut start=cnt/2
            while start {
              start-=1
              mut cur=start
              while cur*2+1<cnt {
                let l=cur*2+1
                let r=l+1
                mut w=l
                if r<cnt {
                  let ir=cand[r];let il=cand[l]
                  if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
                }
                let ic=cand[cur];let iw=cand[w]
                if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
              }
            }
          }
        } else {
          let root=cand[0];let pr=probs[root]
          if pi>pr || (pi==pr && i<root) {
            cand[0]=i
            mut cur=0
            while cur*2+1<top_k {
              let l=cur*2+1
              let r=l+1
              mut w=l
              if r<top_k {
                let ir=cand[r];let il=cand[l]
                if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
              }
              let ic=cand[cur];let iw=cand[w]
              if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
            }
          }
        }
      }
    }
    if !cnt {cand[0]=best;cnt=1}
    if cnt>1 {
      if cnt<top_k {
        mut start=cnt/2
        while start {
          start-=1
          mut cur=start
          while cur*2+1<cnt {
            let l=cur*2+1
            let r=l+1
            mut w=l
            if r<cnt {
              let ir=cand[r];let il=cand[l]
              if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
            }
            let ic=cand[cur];let iw=cand[w]
            if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
          }
        }
      }
      mut end=cnt-1
      while end>0 {
        let top=cand[0];cand[0]=cand[end];cand[end]=top
        mut cur=0
        while cur*2+1<end {
          let l=cur*2+1
          let r=l+1
          mut w=l
          if r<end {
            let ir=cand[r];let il=cand[l]
            if probs[ir]<probs[il] || (probs[ir]==probs[il] && ir>il) {w=r}
          }
          let ic=cand[cur];let iw=cand[w]
          if probs[iw]<probs[ic] || (probs[iw]==probs[ic] && iw>ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
        }
        end-=1
      }
    }
    mut cum=0.0
    mut keep=1
    for j in 0..cnt {
      cum+=probs[cand[j]]
      keep=j+1
      if cum>=top_p {break}
    }
    let target=llm_rng_next(rng)*cum
    mut acc=0.0
    for j in 0..keep {
      acc+=probs[cand[j]]
      if acc>target {return cand[j]}
    }
    return cand[keep-1]
  }
  mut cand=i64_buf(n)
  mut cnt=0
  for i in 0..n {
    if probs[i]>=floor_p {cand[cnt]=i;cnt+=1}
  }
  if !cnt {cand[0]=best;cnt=1}
  mut start=cnt/2
  while start {
    start-=1
    mut cur=start
    while cur*2+1<cnt {
      let l=cur*2+1
      let r=l+1
      mut w=l
      if r<cnt {
        let ir=cand[r];let il=cand[l]
        if probs[ir]>probs[il] || (probs[ir]==probs[il] && ir<il) {w=r}
      }
      let ic=cand[cur];let iw=cand[w]
      if probs[iw]>probs[ic] || (probs[iw]==probs[ic] && iw<ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
    }
  }
  mut cum=0.0
  mut keep=0
  mut end=cnt-1
  while keep<cnt {
    let top=cand[0];cand[0]=cand[end];cand[end]=top
    cum+=probs[top]
    keep+=1
    if cum>=top_p || end==0 {break}
    mut cur=0
    while cur*2+1<end {
      let l=cur*2+1
      let r=l+1
      mut w=l
      if r<end {
        let ir=cand[r];let il=cand[l]
        if probs[ir]>probs[il] || (probs[ir]==probs[il] && ir<il) {w=r}
      }
      let ic=cand[cur];let iw=cand[w]
      if probs[iw]>probs[ic] || (probs[iw]==probs[ic] && iw<ic) {cand[cur]=iw;cand[w]=ic;cur=w} else {break}
    }
    end-=1
  }
  let target=llm_rng_next(rng)*cum
  mut acc=0.0
  for j in 0..keep {
    let idx=cand[cnt-1-j]
    acc+=probs[idx]
    if acc>target {return idx}
  }
  return cand[cnt-keep]
}
