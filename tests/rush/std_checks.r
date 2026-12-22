// Exercise dependency resolution, duplicate imports and integer promotion.
use math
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
  if add3(n,scale3(n,3)).z!=4.0 {return 8}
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
  let pst = pipe_stats(pq)
  if len(pst) != 4 || pst[0] != 4 || pst[1] != 0 || pst[2] != 1 || pst[3] != 3 { return 93 }

  mut ct = cancel_builder() | cancel_with_budget(100) | cancel_with_timeout(5000) | cancel_build()
  if cancel_check(ct) != 0 || cancel_budget(ct) != 100 { return 90 }
  if cancel_charge(ct, 60) != 1 || cancel_used(ct) != 60 { return 91 }
  if cancel_charge(ct, 50) != 0 || cancel_check(ct) != 1 { return 92 }

  return 0
}

fn check_limits() -> int {
  let low = 0 - 9223372036854775807 - 1
  let high = 9223372036854775807
  mut r = rng_seed(1)
  let first = rng_range(r, low, high)
  mut different = 0
  for i in 0..10 { if rng_range(r, low, high) != first { different += 1 } }
  if different == 0 { return 201 }
  for i in 0..200 { let v = rng_range(r, 0 - high, 3); if v < 0 - high || v >= 3 { return 202 } }

  mut t = cancel_token(0)
  if cancel_charge(t, high) != 1 || cancel_charge(t, 1) != 1 || cancel_used(t) != high { return 203 }

  // A container that cannot grow says so and keeps what it holds
  mut v = vec_with_cap(1099511627776, 0)
  if v.push(5) < v.len() || v.cap() >= 1099511627776 { return 204 }
  mut w = vec_new(0)
  w.push(7); w.push(8)
  if w.reserve(1099511627776) != 4 || w.cap() != 4 || w.len() != 2 || w.get(1) != 8 { return 205 }
  if w.push(9) != 3 || w.get(2) != 9 { return 206 }
  mut m = map_new(0, 0)
  m.insert(1, 10); m.insert(2, 20)
  if m.rehash(1099511627776) >= 1099511627776 || m.len() != 2 || m.get(2) != 20 { return 207 }
  if m.insert(3, 30) != 1 || m.get(3) != 30 { return 208 }
  mut wide = map_with_cap(1 << 29, 0, 0)
  if wide.insert(5, 50) != 1 || wide.get(5) != 50 || wide.len() != 1 { return 209 }
  mut ws = set_with_cap(1 << 29, 0)
  if ws.insert(5) != 1 || ws.insert(5) != 0 || ws.contains(5) != 1 { return 210 }
  if ws.rehash(1 << 40) >= 1 << 40 || ws.contains(5) != 1 || ws.insert(6) != 1 { return 211 }
  mut bb = bytes_buf_with_cap(1 << 40)
  if bytes_buf_cap(bb) >= 1 << 40 || bytes_buf_reserve(bb, 4) != 0 || bytes_buf_cap(bb) < 4 { return 212 }
  if bytes_buf_reserve(bb, 1 << 40) != 0 - 1 || bytes_buf_cap(bb) < 4 { return 213 }
  return 0
}

fn run_checks() -> int {
  let a=check_math()
  if a {return a}
  let d=check_columnar()
  if d {return d}
  let e=check_builders()
  if e {return e}
  let l=check_limits()
  if l {return l}
  return 1337
}
run_checks()
