// Exercise dependency resolution, duplicate imports and integer promotion.
use llm
use gfx3d
use math
use gfx2d
use json
use collections

fn almost(a:float,b:float) -> int {return abs(a-b)<0.000000000001}
fn mixed8(a:float,b:float,c:float,d:float,e:float,f:float,g:float,h:float) -> float {
  return a+b+c+d+e+f+g+h
}
fn check_math() -> int {
  if mixed8(1,2.5,-1,3.75,4,0,6.25,7)!=23.5 {return 1}
  if !almost(radians(180),pi()) || !almost(degrees(pi()/2.0),90) {return 2}
  let u=unit2(vec2(3,4))
  if !almost(length2(u),1) || !almost(dot2(u,vec2(5,0)),3) {return 3}
  let t=rotate2(vec2(0,2),radians(90))
  if !almost(t.x,-2) || !almost(t.y,0) {return 4}
  if dot2(sub2(scale2(vec2(1,2),2),vec2(0,4)),vec2(3,2))!=6.0 {return 5}
  if length3(vec3(2,3,6))!=7.0 || length3(unit3(vec3(0,0,0)))!=0.0 {return 6}
  let n=cross(vec3(1,0,0),vec3(0,1,0))
  if n.z!=1.0 || dot3(n,vec3(4,5,0))!=0.0 {return 7}
  if !almost(rotate_y(n,pi()/2.0).x,1) || add3(n,scale3(n,3)).z!=4.0 {return 8}
  if vec4(1,2,3,4).w!=4.0 || finite(exp(1000)) || finite(log(-1)) {return 9}
  mut data=f64_buf(6)
  for i in irange(0,6) {data[i]=float(i+1)}
  let m=matrix(2,3,data)
  let p=matmul(m,transpose(m))
  if p.rows!=2 || p.cols!=2 || p.data[0]!=14.0 || p.data[1]!=32.0 || p.data[3]!=77.0 {return 10}
  mut v=f64_buf(3)
  buf_fill(v,1.0)
  let y=matvec(m,v)
  if len(y)!=2 || y[0]!=6.0 || y[1]!=15.0 || matrix_valid(matmul(m,m)) {return 11}
  if matrix_valid(matrix(1,2,data)) || len(matvec(m,data)) || matrix_valid(matrix(0,0,f64_buf(0))) {return 12}
  let a=vec3(2,3,6)
  let b=a*2+vec3(1,2,3)
  if b.x!=5.0 || b.y!=8.0 || b.z!=15.0 || a.z!=6.0 {return 13}
  let h=0.5*(b-a)-2*a
  if h.x!= -2.5 || h.y!= -3.5 || h.z!= -7.5 {return 14}
  mut d=vec2(2,4)
  let old=d
  d+=vec2(2,6)
  d*=1.5
  d-=vec2(2,1)
  d/=2
  if d.x!=2.0 || d.y!=7.0 || old.x!=2.0 || old.y!=4.0 {return 15}
  let e=vec4(1,2,3,4)
  let f= -(e + e*1.5 - vec4(1,2,3,4))/0.5
  if f.x!= -3.0 || f.y!= -6.0 || f.z!= -9.0 || f.w!= -12.0 {return 16}
  if (-a/2).z!= -3.0 || (a*0.5).y!=1.5 || (2*e).w!=8.0 {return 17}
  return 0
}

fn check_image() -> int {
  mut c=canvas(65,33)
  let black=rgb(0,0,0)
  let red=rgb(255,0,0)
  if !clear(c,black) || pixel(c,64,32)!=black || pixel(c,65,32)!=0 {return 20}
  if !line(c,vec2(-100000,8),vec2(100000,8),red) {return 21}
  for i in irange(0,65) {if pixel(c,i,8)!=red || pixel(c,i,9)!=black {return 22}}
  if line(c,vec2(-1,4),vec2(-1,12),red) || put_pixel(c,0,-1,red) {return 23}
  if !fill_rect(c,vec2(-2,-2),vec2(4,4),red) || pixel(c,1,1)!=red || pixel(c,2,1)!=black {return 24}
  if !fill_circle(c,vec2(4,4),1,red) || pixel(c,4,3)!=red || pixel(c,3,3)!=black {return 25}
  put_pixel(c,4,4,rgba(0,0,255,128))
  if pixel(c,4,4)!=rgb(127,0,128) || rgba(-7,0,300,255)!=rgb(0,0,255) {return 26}
  if fill_circle(c,vec2(0,0),-1,red) || canvas_valid(canvas(0,42)) || len(png_bytes(canvas(8193,2))) {return 27}
  let origin=vec3(0,0,0)
  let up=vec3(0,1,0)
  let cam=look_at(origin,vec3(0,0,-1),up,radians(90),1,9)
  if !cam.valid || look_at(origin,origin,up,1,1,9).valid || look_at(origin,up,up,1,1,9).valid {return 28}
  let center=project3(c,cam,vec3(0,0,-1))
  if !center.visible || center.xy.x!=32.0 || center.xy.y!=16.0 || center.depth!=0.0 {return 29}
  if !almost(project3(c,cam,vec3(0,0,-9)).depth,1.0) || project3(c,cam,up).visible {return 30}
  if project3(c,cam,vec3(-45,0,-2)).visible || project3(c,cam,vec3(0,0,1)).visible {return 31}
  if !line3(c,cam,vec3(0,0,2),vec3(0,0,-12),red) || pixel(c,32,16)!=red {return 32}
  if line3(c,cam,vec3(0,0,-10),vec3(1,0,-12),red) || line3(c,cam,origin,up,red) {return 33}
  return 0
}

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
fn check_columnar() -> int {
  mut o_id=i64_buf(6)
  mut o_tot=f64_buf(6)
  mut o_uids=i64_buf(6)
  mut u_mail=i64_buf(3)
  o_id[0]=10;o_id[1]=20;o_id[2]=30;o_id[3]=40;o_id[4]=50;o_id[5]=60
  o_tot[0]=1.5;o_tot[1]=5.5;o_tot[2]=2.5;o_tot[3]=6.5;o_tot[4]=7.5;o_tot[5]=3.5
  o_uids[0]=1;o_uids[1]=2;o_uids[2]=0;o_uids[3]=1;o_uids[4]=2;o_uids[5]=0
  u_mail[0]=101;u_mail[1]=202;u_mail[2]=303

  mut sel=i64_buf(6)
  if f64_filter_gt(o_tot,2.0,i64_buf(5))!= -1 {return 60}
  let m=f64_filter_gt(o_tot,2.0,sel)
  if m!=5 || sel[0]!=1 || sel[1]!=2 || sel[2]!=3 || sel[3]!=4 || sel[4]!=5 {return 61}

  mut g1=i64_buf(5)
  mut g2=i64_buf(5)
  if buf_gather(g1,o_id,sel,5)!=5 || g1[0]!=20 || g1[4]!=60 {return 62}
  if buf_gather2(g2,u_mail,o_uids,sel,5)!=5 || g2[0]!=303 || g2[4]!=101 {return 63}

  mut sums=f64_buf(3)
  if f64_scatter_add(sums,o_uids,o_tot,6)!=6 || !almost(sums[0],6.0) || !almost(sums[1],8.0) || !almost(sums[2],13.0) {return 64}

  mut e0=i64_buf(0)
  mut t0=f64_buf(0)
  if buf_gather_join3(e0,t0,i64_buf(0),o_id,o_tot,u_mail,o_uids,sel)!=0 {return 65}

  mut o1=i64_buf(1)
  mut t1=f64_buf(1)
  mut m1=i64_buf(1)
  if buf_gather_join3(o1,t1,m1,o_id,o_tot,u_mail,o_uids,sel)!=1 || o1[0]!=20 || !almost(t1[0],5.5) || m1[0]!=303 {return 66}

  mut o5=i64_buf(5)
  mut t5=f64_buf(5)
  mut m5=i64_buf(5)
  if buf_gather_join3(o5,t5,m5,o_id,o_tot,u_mail,o_uids,sel)!=5 {return 67}
  for k in irange(0,5) {
    if o5[k]!=g1[k] || m5[k]!=g2[k] || !almost(t5[k],o_tot[sel[k]]) {return 68}
  }

  if buf_gather_join3(o5,f64_buf(4),m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 69}
  if buf_gather_join3(o5,t5,i64_buf(4),o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 70}
  if buf_gather_join3(o5,t5,m5,o_id,o_tot,u_mail,o_uids,i64_buf(4))!= -1 {return 71}
  if buf_gather_join3(sel,t5,m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 72}
  if buf_gather_join3(o5,sel,m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 73}
  if buf_gather_join3(o5,t5,sel,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 74}

  sel[4]=6
  if buf_gather_join3(o5,t5,m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 75}
  sel[4]= -1
  if buf_gather_join3(o5,t5,m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 76}
  sel[4]=5
  o_uids[5]=3
  if buf_gather_join3(o5,t5,m5,o_id,o_tot,u_mail,o_uids,sel)!= -1 {return 77}
  o_uids[5]=0

  mut ht_bytes=u8_buf(16)
  mut ht_off=i64_buf(3)
  mut ht_len=i64_buf(3)
  mut ht_row=i64_buf(4)
  mut ht_hash=i64_buf(4)
  buf_fill(ht_row,-1)
  ht_off[0]=0; ht_len[0]=u8_write_str(ht_bytes,0,"alpha")
  ht_off[1]=5; ht_len[1]=u8_write_str(ht_bytes,5,"d-3333")
  ht_off[2]=11; ht_len[2]=u8_write_str(ht_bytes,11,"gamma")
  let ha=str_hash("alpha")
  let s0=ha&3
  let s1=(s0+1)&3
  ht_row[s0]=2; ht_hash[s0]=ha
  ht_row[s1]=0; ht_hash[s1]=ha
  let hb=str_hash("d-3333")
  let sb=hb&3
  if sb!=s0 && sb!=s1 { ht_row[sb]=1; ht_hash[sb]=hb }
  if u8_ht_lookup(ht_row,ht_hash,ht_bytes,ht_off,ht_len,"alpha",3)!=0 {return 78}
  if u8_ht_lookup(ht_row,ht_hash,ht_bytes,ht_off,ht_len,"delta",3)!= -1 {return 79}
  if u8_ht_lookup(ht_row,ht_hash,ht_bytes,ht_off,ht_len,"alpha",2)!= -1 {return 80}
  if u8_ht_lookup(i64_buf(3),ht_hash,ht_bytes,ht_off,ht_len,"alpha",3)!= -1 {return 81}
  return 0
}
fn check_builders() -> int {
  let jarr = json_arr() | json_push_int(1) | json_push_str("x") | json_push_bool(0) | json_push_raw("null") | json_build()
  if !str_eq(jarr, "[1," + json_str("x") + ",false,null]") { return 82 }

  let jobj = json_obj()
    | json_field_str("name", "rush")
    | json_field_int("ver", 2)
    | json_field_bool("ok", 1)
    | json_field_str("long_field", "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    | json_field_raw("arr", jarr)
    | json_build()
  if json_has_key(jobj, "ok") != 1 || json_get_int(jobj, "ver") != 2 { return 83 }
  if !str_eq(json_get_str(jobj, "name"), "rush") { return 84 }

  let vb = vec_builder(0) | vec_add(10) | vec_add(20) | vec_add(30)
  let vc = vec_builder_cap(4, 0) | vec_add(7)
  if vb.len() != 3 || vb.get(2) != 30 || vc.len() != 1 || vc.get(0) != 7 { return 85 }

  let mb = map_builder("", 0) | map_put("a", 1) | map_put("b", 2)
  if mb.len() != 2 || mb.get("b") != 2 { return 86 }

  let sb = set_builder(0) | set_add(5) | set_add(6) | set_add(5)
  if sb.len() != 2 || sb.contains(6) != 1 { return 87 }

  mut pq = pipe_builder(8) | pipe_with_policy(2) | pipe_with_limit(3) | pipe_build()
  if pipe_cap(pq) != 8 || pipe_limit(pq) != 3 || pipe_policy(pq) != 2 { return 88 }
  pipe_push(pq, 1.0); pipe_push(pq, 2.0); pipe_push(pq, 3.0); pipe_push(pq, 4.0)
  if pipe_len(pq) != 3 || pipe_dropped(pq) != 1 { return 89 }

  mut ct = cancel_builder() | cancel_with_budget(100) | cancel_with_timeout(5000) | cancel_build()
  if cancel_check(ct) != 0 || cancel_budget(ct) != 100 { return 90 }
  if cancel_charge(ct, 60) != 1 || cancel_used(ct) != 60 { return 91 }
  if cancel_charge(ct, 50) != 0 || cancel_check(ct) != 1 { return 92 }

  return 0
}

fn run_checks() -> int {
  let a=check_math()
  if a {return a}
  let b=check_image()
  if b {return b}
  let c=check_llm()
  if c {return c}
  let d=check_columnar()
  if d {return d}
  let e=check_builders()
  if e {return e}
  return 1337
}
run_checks()
