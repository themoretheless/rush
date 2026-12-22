// Test suite for `llm` package (extracted from std_checks.r & structures.r). Returns 0 on success.

fn almost(a:float,b:float) -> int {return abs(a-b)<0.000000000001}
fn near_f64(a:float,b:float) -> int {return abs(a-b)<0.000000000001}

fn check_llm() -> int {
  mut x=f64_buf(4)
  x[0]=10000.0;x[1]=9999.0;x[2]= -10000.0;x[3]=10000.0
  let ids=top_tokens(x,3)
  if len(ids)!=3 || ids[0]!=0 || ids[1]!=3 || ids[2]!=1 || argmax(x)!=0 {return 40}
  let y=softmax(x)
  if !almost(y[0],1.0/(2.0+exp(-1))) || !almost(y[0]+y[1]+y[2]+y[3],1) || x[0]!=10000.0 {return 41}
  if !softmax_into(x,x) || !almost(x[1],y[1]) || softmax_into(x,f64_buf(3)) {return 42}
  if len(softmax(f64_buf(0))) || len(top_tokens(x,5)) || argmax(f64_buf(0))!= -1 {return 43}
  if !almost(silu(-1), -1.0/(1.0+exp(1))) || !almost(silu(1000),1000) {return 44}
  mut a=f64_buf(2)
  mut weights=f64_buf(2)
  buf_fill(weights,1.0)
  if len(rms_norm(a,weights,0)) || len(rms_norm(a,weights,-1)) {return 45}
  a[0]=3.0;a[1]=4.0
  if !almost(rms_norm(a,weights,0)[0],3.0/sqrt(12.5)) {return 46}
  a[0]=exp(600);a[1]= -exp(600)
  if !almost(rms_norm(a,weights,0)[1],-1.0) {return 47}
  mut k=f64_buf(6)
  k[0]=1.0;k[3]=1.0;k[4]=exp(1000)
  mut v=f64_buf(3)
  v[0]=2.0;v[1]=4.0;v[2]=log(-1)
  mut q=f64_buf(2)
  q[0]=sqrt(2)
  let keys=matrix(3,2,k)
  let values=matrix(3,1,v)
  let result=attention(q,keys,values,2)
  if len(result)!=1 || !almost(result[0],2.0+2.0/(exp(1)+1.0)) {return 48}
  if len(attention(q,keys,values,3)) || len(attention(q,keys,values,0)) || len(attention(v,keys,values,1)) {return 49}
  if argmax(k)!= -1 || len(softmax(v)) || len(top_tokens(v,2)) {return 50}
  if !almost(gelu(0.0),0.0) || !almost(gelu_tanh(0.0),0.0) {return 51}
  if abs(gelu(1.0)-0.8413447460685429)>0.000000000001 || abs(gelu_tanh(1.0)-gelu(1.0))>0.0005 {return 52}
  mut lnx=f64_buf(4); lnx[0]=1.0; lnx[1]=2.0; lnx[2]=3.0; lnx[3]=4.0
  mut lnw=f64_buf(4); buf_fill(lnw,2.0)
  mut lnb=f64_buf(4); buf_fill(lnb,1.0)
  let lny=layer_norm(lnx,lnw,lnb,0.0)
  if len(lny)!=4 || !almost(lny[0],1.0-3.0/sqrt(1.25)) || !almost(lny[3],1.0+3.0/sqrt(1.25)) {return 53}
  if !layer_norm_into(lnx,lnw,lnb,0.0,lnx) || !almost(lnx[1],lny[1]) {return 54}
  mut ln_const=f64_buf(2); buf_fill(ln_const,5.0)
  if len(layer_norm(ln_const,f64_buf(2),f64_buf(2),0.0)) || layer_norm_into(lnx,lnw,lnb,-1.0,lnx) {return 55}
  mut emb_d=f64_buf(6); emb_d[0]=1.0; emb_d[1]=2.0; emb_d[2]=3.0; emb_d[3]=4.0; emb_d[4]=5.0; emb_d[5]=6.0
  let emb_m=matrix(3,2,emb_d)
  mut row=f64_buf(2)
  if !embedding_lookup_into(emb_m,1,row) || row[0]!=3.0 || row[1]!=4.0 {return 56}
  if embedding_lookup_into(emb_m,3,row) || embedding_lookup_into(emb_m,-1,row) || !vec_add_into(row,row,row) || row[0]!=6.0 {return 57}
  mut rx=f64_buf(4); rx[0]=1.0; rx[1]=2.0; rx[2]=3.0; rx[3]=4.0
  if !rope_neox_into(rx,1,4,1,10000.0) || !almost(rx[0],1.0*cos(1.0)-3.0*sin(1.0)) || !almost(rx[2],1.0*sin(1.0)+3.0*cos(1.0)) {return 58}
  mut rh=f64_buf(4); rh[0]=1.0; rh[1]=0.0; rh[2]=1.0; rh[3]=0.0
  if !rope_heads_into(rh,2,2,1,10000.0) || !almost(rh[0],cos(1.0)) || !almost(rh[3],sin(1.0)) {return 59}
  rx[1]=log(-1)
  if rope_neox_into(rx,1,4,1,10000.0) || !almost(rx[0],1.0*cos(1.0)-3.0*sin(1.0)) {return 160}
  mut sl=f64_buf(4); sl[0]=2.0; sl[1]= -2.0; sl[2]=4.0; sl[3]=1.0
  mut hist=i64_buf(3); hist[0]=2; hist[1]=1; hist[2]=2
  if !apply_repetition_penalty_into(sl,hist,2.0) || sl[2]!=2.0 || sl[1]!= -4.0 || sl[0]!=2.0 {return 161}
  mut rng=llm_rng(7)
  if sample_token(sl,0.0,0,1.0,0.0,rng)!=0 {return 162}
  if sample_token(sl,1.0,1,1.0,0.0,rng)!=0 || sample_token(sl,1.0,0,0.1,0.9,rng)!=0 {return 163}
  let s_res=sample_token(sl,0.7,3,0.9,0.05,rng)
  if s_res<0 || s_res>=4 || sample_token(sl,-1.0,0,1.0,0.0,rng)!= -1 || sample_token(sl,1.0,0,0.0,0.0,rng)!= -1 {return 164}
  return 0
}

fn cache_checks() -> int {
  mut c=kv_cache(2,2,2,1)
  mut other=kv_cache(2,2,2,1)
  if !kv_valid(c) || kv_valid(kv_cache(0,4,2,2)) || kv_valid(kv_cache(4,4,9999999999,2)) {return 50}
  let q=f64_buf(8)
  mut k=f64_buf(4)
  mut v=f64_buf(2)
  mut out=f64_buf(4)
  v[0]=11;v[1]=23
  if len(kv_attention(c,q)) || !kv_step_into(c,q,k,v,out) {return 51}
  if out[0]!=11.0 || out[1]!=11.0 || out[2]!=23.0 || out[3]!=23.0 {return 52}
  v[0]=99
  if c.values.data[0]!=11.0 || other.length || c.length!=1 {return 53}
  if kv_step_into(c,f64_buf(6),k,v,out) || c.length!=1 || c.values.data[2]!=0.0 {return 54}
  k[1]=exp(900)
  if kv_push(c,k,v) || c.length!=1 || kv_attention_into(c,q,c.values.data) {return 55}
  k[1]=0;v[1]=17
  if !kv_push(c,k,v) || kv_push(c,k,v) || kv_truncate(c,3) {return 56}
  if !kv_attention_into(c,q,out) || out[0]!=55.0 || out[3]!=20.0 {return 57}
  if !kv_truncate(c,1) || c.values.data[2]!=0.0 || !kv_step_into(other,q,k,v,out) {return 58}
  if !kv_reset(c) || c.length || c.values.data[0]!=0.0 || other.length!=1 {return 59}
  if !kv_step_into(c,q,k,v,out) || out[0]!=99.0 || len(kv_attention(c,f64_buf(0))) {return 60}
  mut sw=kv_cache(3,1,2,2)
  mut sk=f64_buf(2); mut sv=f64_buf(2); mut sq=f64_buf(2); mut sout=f64_buf(2)
  for step in irange(0,4) {
    sk[0]=float(step+1); sk[1]=0.5
    sv[0]=float((step+1)*10); sv[1]=float(step+1)
    if !kv_push_sliding(sw,sk,sv,1) {return 170}
  }
  if sw.length!=3 || sw.values.data[0]!=10.0 || sw.values.data[2]!=30.0 || sw.values.data[4]!=40.0 {return 171}
  sk[0]=exp(900)
  if kv_push_sliding(sw,sk,sv,1) || sw.length!=3 || sw.values.data[0]!=10.0 {return 172}
  if kv_push_sliding(sw,f64_buf(2),f64_buf(2),3) || kv_evict_prefix(sw,1,3) {return 173}
  mut pf=kv_cache(4,1,2,2)
  mut ref_kv=kv_cache(4,1,2,2)
  mut pq=matrix(3,4,f64_buf(12))
  mut pk=matrix(3,2,f64_buf(6))
  mut pv=matrix(3,2,f64_buf(6))
  mut po=matrix(3,4,f64_buf(12))
  for i in irange(0,12) {pq.data[i]=float(i+1)*0.25}
  for i in irange(0,6) {pk.data[i]=float(i+2)*0.3; pv.data[i]=float(i+1)*1.5}
  if !kv_prefill_into(pf,pq,pk,pv,po) || pf.length!=3 {return 174}
  mut rq=f64_buf(4); mut rk=f64_buf(2); mut rv=f64_buf(2); mut ro=f64_buf(4)
  for t in irange(0,3) {
    buf_copy(rq,0,pq.data,t*4,4)
    buf_copy(rk,0,pk.data,t*2,2)
    buf_copy(rv,0,pv.data,t*2,2)
    if !kv_step_into(ref_kv,rq,rk,rv,ro) {return 175}
    for d in irange(0,4) {
      if !near_f64(po.data[t*4+d],ro[d]) {return 176}
    }
  }
  mut bad_pv=matrix(3,2,f64_buf(6))
  bad_pv.data[5]=log(-1)
  if kv_prefill_into(ref_kv,pq,pk,bad_pv,po) || ref_kv.length!=3 {return 177}
  mut ct_kv = kv_cache(2, 2, 2, 1)
  mut ct_out = f64_buf(4)
  mut ct_ref_kv = kv_cache(2, 2, 2, 1)
  mut ct_ref_out = f64_buf(4)
  let ct_ok = cancel_token(0)
  if !kv_step_into(ct_ref_kv, q, k, v, ct_ref_out) { return 200 }
  if !kv_step_into_ct(ct_kv, q, k, v, ct_out, ct_ok) || ct_kv.length != 1 { return 201 }
  for d in irange(0, 4) {
    if !almost(ct_out[d], ct_ref_out[d]) { return 202 }
  }
  mut ct_dead = cancel_token(0)
  cancel_trigger(ct_dead)
  if kv_step_into_ct(ct_kv, q, k, v, ct_out, ct_dead) || ct_kv.length != 1 { return 203 }
  mut ct_root = cancel_token(0)
  let ct_ch = cancel_child(ct_root, 0)
  cancel_trigger(ct_root)
  if kv_step_into_ct(ct_kv, q, k, v, ct_out, ct_ch) || ct_kv.length != 1 { return 204 }
  if kv_step_into_ct(ct_kv, f64_buf(6), k, v, ct_out, ct_ok) || ct_kv.length != 1 { return 205 }
  if !kv_step_into_ct(ct_kv, q, k, v, ct_out, ct_ok) || ct_kv.length != 2 { return 206 }
  if kv_step_into_ct(ct_kv, q, k, v, ct_out, ct_ok) || ct_kv.length != 2 { return 207 }
  // The first query head is computed, the second overflows
  mut half_kv = kv_cache(2, 2, 2, 1)
  mut half_q = f64_buf(len(q))
  for d in irange(len(q) / 2, len(q)) { half_q[d] = exp(700) }
  mut half_k = f64_buf(len(k)); mut half_v = f64_buf(len(v))
  for d in irange(0, len(k)) { half_k[d] = exp(100) }
  for d in irange(0, len(v)) { half_v[d] = 7.0 }
  buf_fill(ct_out, 3.0)
  if kv_step_into_ct(half_kv, half_q, half_k, half_v, ct_out, ct_ok) || half_kv.length != 0 { return 215 }
  for d in irange(0, 4) { if ct_out[d] != 0.0 { return 216 } }
  buf_fill(ct_out, 3.0)
  if kv_step_into(half_kv, half_q, half_k, half_v, ct_out) || ct_out[0] != 0.0 { return 217 }
  mut ct_attn_ref = f64_buf(4)
  if !kv_attention_into(ct_kv, q, ct_attn_ref) { return 208 }
  if !kv_attention_into_ct(ct_kv, q, ct_out, ct_ok) { return 209 }
  for d in irange(0, 4) {
    if !almost(ct_out[d], ct_attn_ref[d]) { return 210 }
  }
  if kv_attention_into_ct(ct_kv, q, ct_out, ct_dead) || ct_kv.length != 2 { return 211 }
  return 0
}

fn llm_into_checks() -> int {
  mut rx=f64_buf(4)
  rx[0]=1.0;rx[1]=0.0;rx[2]=0.0;rx[3]=1.0
  if !rope_into(rx,1,10000.0) || !near_f64(rx[0],cos(1.0)) || !near_f64(rx[1],sin(1.0)) {return 78}
  if rope_into(f64_buf(3),1,10000.0) || rope_into(rx,-1,10000.0) {return 79}
  mut w=f64_buf(4)
  w[0]=1.0;w[1]=1.0;w[2]=1.0;w[3]=1.0
  mut rn=f64_buf(4)
  if !rms_norm_into(rx,w,0.000001,rn) || !near_f64(rn[0]*rn[0]+rn[1]*rn[1]+rn[2]*rn[2]+rn[3]*rn[3],4.0*2.0/(2.0+0.000004)) {return 80}
  mut sw=f64_buf(4)
  if !swiglu_into(w,w,sw) || !near_f64(sw[0],silu(1.0)) {return 81}
  return 0
}

fn sample_heap_checks() -> int {
  mut l64=f64_buf(5)
  l64[0]=1.0; l64[1]=2.0; l64[2]=2.0; l64[3]=2.0; l64[4]=1.0
  mut r1=llm_rng(19)
  mut ref_rng=llm_rng(19)
  let _u1=llm_rng_next(ref_rng)
  if sample_token(l64,1.0,1,1.0,0.0,r1)!=1 || r1.state!=ref_rng.state {return 180}
  if sample_token(l64,1.0,2,0.01,0.0,r1)!=1 {return 181}
  for step in 0..20 {
    let t=sample_token(l64,1.0,2,1.0,0.0,r1)
    if t!=1 && t!=2 {return 182}
  }
  if sample_token(l64,1.0,0,0.01,0.0,r1)!=1 {return 183}
  for step in 0..20 {
    let t=sample_token(l64,1.0,4,1.0,0.99,r1)
    if t<1 || t>3 {return 184}
  }
  for step in 0..20 {
    let t=sample_token(l64,1.0,10,1.0,0.99,r1)
    if t<1 || t>3 {return 185}
  }

  mut l32=f32_buf(5)
  l32[0]=1.0; l32[1]=2.0; l32[2]=2.0; l32[3]=2.0; l32[4]=1.0
  mut r2=llm_rng(19)
  mut ref_rng2=llm_rng(19)
  let _u2=llm_rng_next(ref_rng2)
  if f32_sample_token(l32,1.0,1,1.0,0.0,r2)!=1 || r2.state!=ref_rng2.state {return 186}
  if f32_sample_token(l32,1.0,2,0.01,0.0,r2)!=1 {return 187}
  for step in 0..20 {
    let t=f32_sample_token(l32,1.0,2,1.0,0.0,r2)
    if t!=1 && t!=2 {return 188}
  }
  if f32_sample_token(l32,1.0,0,0.01,0.0,r2)!=1 {return 189}
  for step in 0..20 {
    let t=f32_sample_token(l32,1.0,4,1.0,0.99,r2)
    if t<1 || t>3 {return 190}
  }
  for step in 0..20 {
    let t=f32_sample_token(l32,1.0,10,1.0,0.99,r2)
    if t<1 || t>3 {return 191}
  }
  return 0
}

fn rope_accuracy_checks() -> int {
  let n_heads = 4
  let head_dim = 64
  let half = head_dim / 2
  let n = n_heads * head_dim
  mut rn = f64_buf(n)
  mut rh = f64_buf(n)
  mut orig = f64_buf(n)
  for i in irange(0, n) {
    let v = float((i * 13 + 5) % 41) * 0.1 - 2.0
    orig[i] = v
    rn[i] = v
    rh[i] = v
  }
  if !rope_neox_into(rn, n_heads, head_dim, 0, 10000.0) { return 192 }
  if !rope_heads_into(rh, n_heads, head_dim, 0, 10000.0) { return 193 }
  for i in irange(0, n) {
    if !almost(rn[i], orig[i]) || !almost(rh[i], orig[i]) { return 194 }
  }
  if !rope_neox_into(rn, n_heads, head_dim, 17, 10000.0) { return 195 }
  if !rope_heads_into(rh, n_heads, head_dim, 17, 10000.0) { return 196 }
  for i in irange(0, half) {
    let ang = 17.0 / pow(10000.0, float(2 * i) / float(head_dim))
    let c = cos(ang)
    let s = sin(ang)
    for h in irange(0, n_heads) {
      let o = h * head_dim
      let na = orig[o + i]; let nb = orig[o + i + half]
      if !almost(rn[o + i], na * c - nb * s) || !almost(rn[o + i + half], na * s + nb * c) { return 197 }
      let ha = orig[o + 2 * i]; let hb = orig[o + 2 * i + 1]
      if !almost(rh[o + 2 * i], ha * c - hb * s) || !almost(rh[o + 2 * i + 1], ha * s + hb * c) { return 198 }
    }
  }
  mut b1 = f64_buf(4); b1[0] = 1.0; b1[1] = 2.0; b1[2] = 3.0; b1[3] = 4.0
  if !rope_neox_into(b1, 1, 4, 2, 1.0) || !almost(b1[0], cos(2.0) - 3.0 * sin(2.0)) || !almost(b1[1], 2.0 * cos(2.0) - 4.0 * sin(2.0)) { return 199 }
  return 0
}

// Cancelled from another thread while the heads are being computed: whatever the
// moment, the cache is as it was and the output holds no partial result.
fn cancel_midway_checks() -> int {
  let heads = 6000
  mut c = kv_cache(33, 1, 16, 16)
  mut k = f64_buf(16); mut v = f64_buf(16)
  for i in irange(0, 16) { k[i] = 0.5; v[i] = 1.0 }
  for i in irange(0, 32) { if !kv_push(c, k, v) { return 240 } }
  mut q = f64_buf(heads * 16)
  buf_fill(q, 0.25)
  mut out = f64_buf(heads * 16)
  mut midway = 0
  for round in irange(0, 200) {
    mut root = cancel_token(0)
    let ct = cancel_child(root, 0)
    buf_fill(out, 3.0)
    let trigger = spawn { io_sleep(1); cancel_trigger(root) }
    let done = kv_step_into_ct(c, q, k, v, out, ct)
    await(trigger)
    if done {
      if c.length != 33 || !almost(out[heads * 16 - 1], 1.0) { return 241 }
      kv_truncate(c, 32)
    } else {
      if c.length != 32 { return 242 }
      let first = out[0]
      if first != 0.0 && first != 3.0 { return 243 }
      for i in irange(0, heads * 16) { if out[i] != first { return 244 } }
      if first == 0.0 { midway += 1 }
      if midway == 3 { return 0 }
    }
  }
  return 245
}

fn run_all() -> int {
  mut rc = check_llm()
  if rc != 0 { return rc }
  rc = cache_checks()
  if rc != 0 { return rc }
  rc = llm_into_checks()
  if rc != 0 { return rc }
  rc = sample_heap_checks()
  if rc != 0 { return rc }
  rc = cancel_midway_checks()
  if rc != 0 { return rc }
  rc = rope_accuracy_checks()
  if rc != 0 { return rc }
  return 0
}

run_all()
