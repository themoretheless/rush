use llm
use gfx3d

fn near_f64(a:float,b:float) -> int {return abs(a-b)<0.000000000001}
fn same3(a:Vec3,b:Vec3) -> int {return length3(a-b)<0.000000000001}

readonly struct PointR { x:int, y:int }
struct MixedCfg { pub readonly id:int, readonly secret:int, pub val:int, pub:int }
fn make_mixed(id:int,sec:int,val:int,p:int) -> MixedCfg {
  return MixedCfg{id:id,secret:sec,val:val,pub:p}
}
fn sum_ro(b: readonly f64_buf) -> float {
  return buf_iter(b) | sum()
}
fn readonly_checks() -> int {
  let p1=PointR{x:3,y:4}
  let p2=PointR{..p1}
  let p3=PointR{..p1,y:99}
  if p1.x!=3 || p1.y!=4 || p2.x!=3 || p2.y!=4 || p3.x!=3 || p3.y!=99 {return 160}
  let v1=vec3(1,2,3)
  let v2=Vec3{..v1,z:9.0}
  if !near_f64(v1.z,3.0) || !near_f64(v2.x,1.0) || !near_f64(v2.z,9.0) {return 161}
  mut mb=f64_buf(4)
  mut mat=matrix(2,2,mb)
  mat.data[0]=7.5
  let mat2=Matrix{..mat,}
  if !near_f64(mat2.data[0],7.5) || mat2.rows!=2 {return 162}
  mut mx=make_mixed(10,77,5,11)
  mx.val=8
  mx.pub=22
  if mx.id!=10 || mx.secret!=77 || mx.val!=8 || mx.pub!=22 {return 163}
  let mx2=MixedCfg{..mx,id:20}
  if mx2.id!=20 || mx2.secret!=77 || mx2.val!=8 || mx2.pub!=22 {return 164}
  let ro_x=10
  mut rw_x=ro_x
  rw_x+=5
  let mut rw_y=1
  rw_y=rw_x+ro_x
  if rw_y!=25 {return 165}
  mut fb=f64_buf(3); fb[0]=1.5; fb[1]=2.5; fb[2]=3.0
  if !near_f64(sum_ro(fb),7.0) {return 166}
  let cf: readonly f64_buf = fb
  if !near_f64(cf[0],1.5) || len(cf)!=3 || !near_f64(buf_iter(cf) | sum(),7.0) || !near_f64(sum_ro(cf),7.0) {return 166}
  mut va=array(2,vec3(1,2,3)); va[1]=vec3(4,5,6)
  let ca: readonly Vec3[] = va
  if len(ca)!=2 || !near_f64(ca[1].z,6.0) {return 167}
  // Scientific notation, numeric underscores, hex/binary ints, struct shorthand, buffer literals
  if 1_000_000!=1000000 || 0xFF_01!=65281 || 0b1010_0101!=165 {return 168}
  if !near_f64(1e-5,0.00001) || !near_f64(1.5e2,150.0) || !near_f64(2.5E+3,2500.0) || !near_f64(1_000.25e-2,10.0025) {return 169}
  let x=7; let y=11
  let ps=PointR{x,y}
  let ps2=PointR{..ps,y}
  if ps.x!=7 || ps.y!=11 || ps2.x!=7 || ps2.y!=11 {return 180}
  let fb_lit=f64_buf[1,2.5,3e0]
  mut ib_lit=i64_buf[10,20,30,]
  let ub_lit=u8_buf[0x41,0x42]
  let empty_lit=f64_buf[]
  if len(fb_lit)!=3 || !near_f64(sum_ro(fb_lit),6.5) || len(empty_lit)!=0 {return 181}
  if len(ib_lit)!=3 || ib_lit[2]!=30 || len(ub_lit)!=2 || ub_lit[0]!=65 || ub_lit[1]!=66 {return 182}
  let m_lit=matrix(1,2,f64_buf[3.0,4.0])
  if !matrix_valid(m_lit) || !near_f64(m_lit.data[1],4.0) {return 183}
  return 0
}
fn tensors() -> int {
  mut x=f64_buf(24)
  for i in irange(0,24) {x[i]=i}
  mut t=tensor3(x,2,3,4)
  if !is_contiguous(t) || t.stride[0]!=12 || t.stride[1]!=4 || t.stride[2]!=1 {return 1}
  mut s=slice_axis(swap_axes(t,0,1),0,1,3)
  if !tensor_valid(s) || s.offset!=4 || is_contiguous(s) || s.count!=16 {return 2}
  mut j=i64_buf(3)
  j[1]=1;j[2]=2
  let k=tensor_offset(s,j)
  if k!=18 || t.shape[0]!=2 || t.offset || t.data[k]!=18.0 {return 3}
  s.data[k]=43.0
  mut packed=pack_tensor(s)
  if x[18]!=43.0 || packed.data[6]!=43.0 || packed.data[8]!=8.0 || !is_contiguous(packed) {return 4}
  packed.data[6]=99.0
  if x[18]!=43.0 || tensor_offset(t,i64_buf(4))>=0 {return 5}
  j[1]=2
  if tensor_offset(s,j)!= -1 || swap_axes(s,2,3).count || slice_axis(t,1,-1,1).count {return 6}
  mut dims=i64_buf(2)
  dims[0]=4;dims[1]=4
  mut v=reshape(packed,dims)
  if v.data!=packed.data || reshape(s,dims).count || reshape(t,dims).count {return 7}
  dims[1]=0
  if v.shape[1]!=4 || tensor(x,dims).count || tensor2(x,9223372036854775807,4).count {return 8}
  let m=tensor_matrix(swap_axes(v,0,1))
  if m.rows!=4 || m.cols!=4 || m.data[9]!=99.0 || tensor_matrix(v).data!=v.data {return 9}
  mut b=tensor4(x,1,2,3,4)
  if !tensor_valid(b) || tensor3(x,1,1,1).count || tensor_view(x,dims,0).count {return 10}
  b.stride[2]=99999
  if tensor_valid(b) || pack_tensor(b).count {return 11}
  mut r=reverse_axis(t,2)
  if !tensor_valid(r) || r.offset!=3 || r.stride[2]!= -1 || is_contiguous(r) {return 12}
  mut rj=i64_buf(3)
  rj[0]=1;rj[1]=2;rj[2]=0
  if tensor_offset(r,rj)!=23 || !is_contiguous(reverse_axis(r,2)) {return 13}
  let rs=slice_axis(r,2,1,3)
  let rpack=pack_tensor(rs)
  if !tensor_valid(rs) || rs.offset!=2 || rpack.count!=12 || rpack.data[0]!=2.0 || rpack.data[1]!=1.0 {return 14}
  let rm=tensor_matrix(reverse_axis(v,0))
  if rm.rows!=4 || rm.cols!=4 || rm.data[0]!=v.data[12] || reverse_axis(t,-1).count || reverse_axis(t,3).count {return 15}
  r.stride[2]= -10
  if tensor_valid(r) || pack_tensor(r).count {return 16}
  return 0
}
fn transforms() -> int {
  let q=axis_angle(vec3(0,3,0),radians(90))
  let v=vec3(1,2,3)
  if !same3(rotate3(q,v),rotate_y(v,radians(90))) {return 20}
  if quat_valid(axis_angle(vec3(0,0,0),1)) || quat_valid(quat(0,0,0,0)) {return 21}
  let t=transform3(vec3(3,0,1),q,vec3(2,3,4))
  let p=transform_point3(t,v)
  if !same3(p,vec3(15,6,-1)) || !same3(transform_point3(inverse3(t),p),v) {return 22}
  let axis=axis_angle(vec3(1,0,0),radians(45))
  if !same3(rotate3(quat_mul(axis,q),v),rotate3(axis,rotate3(q,v))) {return 23}
  let second=transform3(vec3(0,1,0),axis,vec3(-2,4,1))
  let total=compose3(second,t)
  if !same3(transform_point3(total,v),transform_point3(second,p)) {return 24}
  let n=transform_normal3(total,vec3(1,2,3))
  if !near_f64(length3(n),1) || !near_f64(dot3(n,transform_direction3(total,vec3(2,-1,0))),0) {return 25}
  let flat=transform3(v,q,vec3(0,1,1))
  if inverse3(flat).valid || !same3(transform_normal3(flat,v),vec3(0,0,0)) {return 26}
  mut xyz=f64_buf(300000)
  for i in irange(0,100000) {
    xyz[i*3]=1;xyz[i*3+1]=2;xyz[i*3+2]=3
  }
  if !transform_points3_into(t,xyz,xyz) || transform_points3_into(t,xyz,f64_buf(7)) {return 27}
  for j in irange(0,100000) {
    let k=j*3
    if !near_f64(xyz[k],15) || !near_f64(xyz[k+1],6) || !near_f64(xyz[k+2],-1) {return 28}
  }
  return 0
}
fn mesh_checks() -> int {
  let m=box3(vec3(2,4,6))
  let b=bounds3(m)
  if !b.valid || m.vertices!=8 || m.triangles!=12 || !same3(b.min,vec3(-1,-2,-3)) {return 30}
  let cam=look_at(vec3(0,0,0),vec3(0,0,-1),vec3(0,1,0),radians(90),1,7)
  let sun=light3(vec3(0,0,1),1)
  let red=rgb(255,0,0)
  let blue=rgb(0,0,255)
  mut box=box3(vec3(2,2,2))
  mut frame=frame3(canvas(65,65))
  let near=transform3(vec3(0,0,-4),quat(0,0,0,1),vec3(1,1,1))
  let far=transform3(vec3(0,0,-6),quat(0,0,0,1),vec3(1,1,1))
  if !draw_mesh3(frame,cam,box,near,red,sun) || !near_f64(frame.depth[2112],7.0/9.0) {return 31}
  draw_mesh3(frame,cam,box,far,blue,sun)
  if pixel(frame.color,32,32)!=red || pixel(frame.color,0,0)!=0 {return 32}
  if !clear3(frame,0) || frame.depth[2112]!=2.0 {return 33}
  draw_mesh3(frame,cam,box,far,blue,sun)
  if pixel(frame.color,32,32)!=blue {return 34}
  draw_mesh3(frame,cam,box,near,red,sun)
  if pixel(frame.color,32,32)!=red || !near_f64(frame.depth[2112],7.0/9.0) {return 35}
  mut vertices=f64_buf(9)
  vertices[0]= -1;vertices[1]= -1;vertices[2]= -2
  vertices[3]=1;vertices[4]= -1;vertices[5]= -2
  vertices[7]=1;vertices[8]=0
  mut ids=i64_buf(3)
  ids[1]=1;ids[2]=2
  let tri=mesh_tensor3(tensor2(vertices,3,3),ids)
  clear3(frame,0)
  if !draw_mesh3(frame,cam,tri,identity3(),blue,sun) || pixel(frame.color,32,40)!=blue {return 36}
  if pixel(frame.color,32,25)!=0 {return 37}
  for i in irange(0,len(frame.depth)) {
    let z=frame.depth[i]
    if z!=2.0 && !(z>=0.0 && z<=1.0) {return 38}
  }
  ids[0]=3
  if mesh_valid(tri) || draw_mesh3(frame,cam,tri,identity3(),red,sun) {return 39}
  ids[0]=0;vertices[0]=log(-1)
  if mesh_valid(tri) || mesh_valid(box3(vec3(1,0,1))) {return 40}
  if draw_mesh3_into(frame,cam,box,near,red,sun,box.positions) {return 41}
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
  // Sliding window with attention sink preservation + failure preservation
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
  // Batched causal prefill parity against token-by-token kv_step_into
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
  return 0
}
fn math_ray_llm_checks() -> int {
  mut ad=f64_buf(4)
  ad[0]=0.0;ad[1]=2.0;ad[2]=1.0;ad[3]=3.0
  let am=matrix(2,2,ad)
  mut rhs=f64_buf(2)
  rhs[0]=4.0;rhs[1]=7.0
  mut sol=solve(am,rhs)
  if len(sol)!=2 || !near_f64(sol[0],1.0) || !near_f64(sol[1],2.0) {return 70}
  mut mv=f64_buf(2)
  if !matvec_into(am,sol,mv) || !near_f64(mv[0],4.0) || !near_f64(mv[1],7.0) {return 71}
  if matvec_into(am,sol,sol) || matvec_into(am,sol,ad) {return 72}
  mut mo=matrix(2,2,f64_buf(4))
  if !matmul_into(am,am,mo) || !near_f64(mo.data[0],2.0) || !near_f64(mo.data[3],11.0) {return 73}
  mut ra=matrix(3,5,f64_buf(15))
  mut rb=matrix(5,11,f64_buf(55))
  mut rc=matrix(3,11,f64_buf(33))
  for i in irange(0,15) {ra.data[i]=float(i+1)}
  for i in irange(0,55) {rb.data[i]=float(i%7+1)}
  if !matmul_into(ra,rb,rc) || matmul_into(ra,rb,ra) {return 82}
  mut chk=0.0
  for k in irange(0,5) {chk+=ra.data[2*5+k]*rb.data[k*11+10]}
  if !near_f64(rc.data[2*11+10],chk) {return 83}
  mut sing=f64_buf(4)
  sing[0]=1.0;sing[1]=2.0;sing[2]=2.0;sing[3]=4.0
  if len(solve(matrix(2,2,sing),rhs)) {return 74}
  let cam=look_at(vec3(0,0,0),vec3(0,0,-1),vec3(0,1,0),radians(90),1,10)
  let c=canvas(65,65)
  let r=ray3(c,cam,32.0,32.0)
  if !r.valid || !same3(r.origin,vec3(0,0,0)) || !same3(r.dir,vec3(0,0,-1)) {return 75}
  let hit=ray_triangle3(r,vec3(-1,-1,-3),vec3(1,-1,-3),vec3(0,1,-3))
  if !near_f64(hit,3.0) {return 76}
  if ray_triangle3(r,vec3(2,2,-3),vec3(3,2,-3),vec3(2,3,-3))>=0.0 {return 77}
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
fn pipeline_checks() -> int {
  if (range_iter(0,100) | skip(10) | take(5) | sum())!=60 {return 90}
  if (range_iter(0,100) | skip(10) | take(5) | map(x => x*2) | filter(y => y%4==0) | par_sum())!=72 {return 91}
  if (range_iter(0,10) | skip(20) | sum())!=0 {return 92}
  if (range_iter(0,10) | take(0) | count())!=0 {return 93}
  if (range_iter(0,10) | skip(-5) | take(3) | sum())!=3 {return 94}
  if (range_iter(0,1000000) | filter(x => x*x>500) | first())!=23 {return 95}
  if (range_iter(0,1000000) | filter(x => x==42) | any())!=1 {return 96}
  if (range_iter(0,100) | filter(x => x>200) | any())!=0 {return 97}
  let flt=range_iter(0,100) | map(x => float(x)*0.5) | filter(y => y>3.2) | first()
  if !near_f64(flt,3.5) {return 98}
  if (range_iter(-10,10) | map(x => x*x-4*x) | min())!= -4 {return 99}
  if (range_iter(-10,10) | filter(x => x<0) | max())!= -1 {return 100}
  let fmin=range_iter(0,10) | map(x => float(x)* -0.5) | min()
  let fmax=range_iter(0,10) | map(x => float(x)* -0.5) | max()
  if !near_f64(fmin,-4.5) || !near_f64(fmax,0.0) {return 101}
  mut ib=i64_buf(6)
  for i in irange(0,6) {ib[i]=i*3+1}
  let bias=2
  if (buf_iter(ib) | skip(1) | take(4) | map(x => x+bias) | filter(x => x%2==0) | sum())!=18 {return 102}
  mut fb=f64_buf(5)
  for i in irange(0,5) {fb[i]=float(i)*0.5-1.0}
  if !near_f64(buf_iter(fb) | filter(x => x>=0.0) | sum(),1.5) {return 103}
  if !near_f64(buf_iter(fb) | min(),-1.0) || !near_f64(buf_iter(fb) | max(),1.0) {return 104}
  mut ub=u8_buf(4)
  ub[0]=10;ub[1]=200;ub[2]=55;ub[3]=250
  if (buf_iter(ub) | filter(x => x>50) | par_sum())!=505 {return 105}
  if (buf_iter(ub) | filter(x => x>100) | first())!=200 || !(buf_iter(ub) | filter(x => x==55) | any()) {return 106}
  if !(range_iter(0,1000000) | take(10) | all(x => x<10)) {return 107}
  if (range_iter(0,1000000) | all(x => x<50)) {return 108}
  if !(range_iter(0,5) | filter(x => x>10) | all(x => x==0)) {return 109}
  if !(buf_iter(fb) | filter(x => x>=0.0) | all(x => x<=1.0)) {return 110}
  mut out_i=i64_buf(3)
  let nw_i=range_iter(1,10) | filter(x => x%2==0) | map(x => x*10) | collect_into(out_i)
  if nw_i!=3 || out_i[0]!=20 || out_i[1]!=40 || out_i[2]!=60 {return 111}
  mut out_f=f64_buf(4)
  let nw_f=buf_iter(fb) | map(x => x+1.0) | filter(x => x>1.0) | collect_into(out_f)
  if nw_f!=2 || !near_f64(out_f[0],1.5) || !near_f64(out_f[1],2.0) {return 112}
  mut out_u=u8_buf(2)
  let nw_u=buf_iter(ub) | filter(x => x>100) | collect_into(out_u)
  if nw_u!=2 || out_u[0]!=200 || out_u[1]!=250 {return 113}
  if (range_iter(0,10000) | par(4,256) | map(x => x*2) | sum())!=99990000 {return 114}
  mut big=f64_buf(1000)
  for i in irange(0,1000) {big[i]=float(i)}
  if !near_f64(buf_iter(big) | par(1,64) | par_sum(),499500.0) {return 115}
  if (buf_iter(big) | par(4,128) | filter(x => x>=500.0) | par_count())!=500 {return 116}
  mut tok=cancel_token(100)
  if tok.cancel_check() || !tok.cancel_charge(60) || tok.cancel_used()!=60 || tok.cancel_budget()!=100 {return 117}
  if !tok.cancel_set_budget(150) || tok.cancel_budget()!=150 || !tok.cancel_charge(50) || tok.cancel_check() || tok.cancel_charge(50) || !tok.cancel_check() {return 118}
  mut tok2=cancel_token(0)
  if !tok2.cancel_charge(999) || !tok2.cancel_trigger() || !tok2.cancel_check() {return 119}
  mut q0=pipe_queue(4,0)
  mut tmp=f64_buf(4)
  if q0.pipe_cap()!=4 || q0.pipe_limit()!=4 || !q0.pipe_set_limit(2) || q0.pipe_limit()!=2 || q0.pipe_set_limit(5) {return 120}
  if !q0.pipe_push(1.0) || !q0.pipe_push(2.0) || q0.pipe_push(3.0) || q0.pipe_len()!=2 {return 121}
  if !q0.pipe_set_limit(3) || !q0.pipe_push(3.0) || q0.pipe_push(4.0) {return 122}
  if !q0.pipe_pop_into(tmp,0) || !q0.pipe_pop_into(tmp,1) || !q0.pipe_pop_into(tmp,2) || q0.pipe_pop_into(tmp,0) {return 123}
  if !near_f64(tmp[0],1.0) || !near_f64(tmp[1],2.0) || !near_f64(tmp[2],3.0) {return 124}
  mut q1=pipe_queue(2,1)
  if !q1.pipe_push(10.0) || !q1.pipe_push(20.0) || !q1.pipe_push(30.0) || q1.pipe_dropped()!=1 {return 125}
  if !q1.pipe_set_policy(2) || q1.pipe_policy()!=2 || !q1.pipe_push(40.0) || q1.pipe_dropped()!=2 {return 126}
  if !q1.pipe_pop_into(tmp,0) || !q1.pipe_pop_into(tmp,1) || !near_f64(tmp[0],20.0) || !near_f64(tmp[1],40.0) {return 127}
  mut q2=pipe_queue(3,2)
  q2.pipe_push(10.0);q2.pipe_push(20.0);q2.pipe_push(30.0);q2.pipe_push(40.0)
  if q2.pipe_dropped()!=1 || q2.pipe_pushed()!=4 || q2.pipe_len()!=3 {return 128}
  if !q2.pipe_pop_into(tmp,0) || !q2.pipe_pop_into(tmp,1) || !q2.pipe_pop_into(tmp,2) {return 129}
  if !near_f64(tmp[0],20.0) || !near_f64(tmp[1],30.0) || !near_f64(tmp[2],40.0) || q2.pipe_popped()!=3 {return 130}
  let ch=chan(5)
  if ch.chan_cap()!=8 || ch.chan_limit()!=8 || ch.chan_len()!=0 {return 131}
  if !ch.chan_set_limit(2) || ch.chan_limit()!=2 || ch.chan_set_limit(9) || ch.chan_set_limit(0) {return 132}
  ch.send(11);ch.send(22)
  if ch.chan_len()!=2 || ch.recv()!=11 || ch.chan_len()!=1 || ch.try_recv()!=22 || ch.try_recv()!= -1 {return 133}
  ch.close()
  if !near_f64(vec3(3.0,4.0,0.0).unit3().length3(),1.0) || tmp.len()!=4 {return 134}
  let tr=tensor2(tmp,2,2).swap_axes(0,1).reverse_axis(1)
  if !tensor_valid(tr) || tr.stride[1]!= -2 {return 135}
  mut root=cancel_token(100)
  mut c1=cancel_child(root,80)
  mut c2=cancel_child(c1,50)
  if !c2.cancel_charge(40) || root.cancel_used()!=40 || c1.cancel_used()!=40 || c2.cancel_used()!=40 {return 136}
  if c2.cancel_charge(20) || c2.cancel_used()!=40 || c1.cancel_used()!=40 || !c2.cancel_check() {return 137}
  mut r2=cancel_token(0)
  mut ch1=cancel_child(r2,0)
  mut ch2=cancel_child(ch1,0)
  if ch2.cancel_check() || !ch2.cancel_trigger() || !ch2.cancel_check() || r2.cancel_check() || ch1.cancel_check() {return 138}
  mut sub1=cancel_child(r2,0)
  let sub2=cancel_child(sub1,0)
  if q2.pipe_push_ct(50.0,sub2)!=1 || !r2.cancel_trigger() || !sub1.cancel_check() || !sub2.cancel_check() {return 139}
  if q2.pipe_push_ct(60.0,sub2)!=0 {return 140}
  if (range_iter(0,100000) | cancel(sub2) | sum())!=0 {return 141}
  if (buf_iter(big) | cancel(sub2) | par(4,128) | par_sum())!=0.0 {return 142}
  mut ok_ct=cancel_token(0)
  let ok_child=cancel_child(ok_ct,0)
  if (range_iter(1,11) | cancel(ok_child) | sum())!=55 {return 143}
  let cch=chan(2)
  if cch.send_ct(10,ok_child)!=0 || cch.send_ct(20,ok_child)!=0 {return 144}
  if cch.send_ct(30,sub2)!= -2 {return 145}
  if num_threads()>=2 {
    let p=spawn {cch.send_ct(30,ok_child)}
    ok_ct.cancel_trigger()
    if (await p)!= -2 {return 146}
  } else {
    ok_ct.cancel_trigger()
  }
  let fresh=cancel_token(0)
  if cch.recv_ct(fresh)!=10 || cch.recv_ct(fresh)!=20 || cch.recv_ct(ok_child)!= -2 {return 147}
  cch.close()
  if (range_iter(1,6) | fold(1,(acc,x) => acc*x))!=120 {return 148}
  if (range_iter(0,10) | filter(x => x%2==1) | fold(0,(acc,x) => acc*10+x))!=13579 {return 149}
  let fsum=buf_iter(fb) | map(x => x*x) | fold(0.0,(acc,x) => acc+x)
  if !near_f64(fsum,2.5) {return 150}
  if (range_iter(1,100) | cancel(sub2) | fold(7,(acc,x) => acc+x))!=7 {return 151}
  if !cancel_timeout(0).cancel_check() {return 152}
  let tch=chan(2)
  let t0=clock_ns()
  let tct=cancel_timeout(5)
  if tch.recv_ct(tct)!= -2 || clock_ns()-t0<4000000 || !tct.cancel_check() {return 153}
  mut tp=cancel_token(0)
  let tc=cancel_after(tp,5000)
  if tc.cancel_check() {return 154}
  tp.cancel_trigger()
  if !tc.cancel_check() || tch.recv_ct(tc)!= -2 {return 155}
  tch.close()
  return 0
}
struct StepIter { cur: int, stop: int }
impl StepIter {
  fn has_next(self) -> int { if self.cur < self.stop { return 1 }; return 0 }
  fn next(mut self) -> int { let v = self.cur; self.cur += 1; return v }
}
fn loop_label_checks() -> int {
  // 1. while: continue, continue outer, break, break outer
  mut ws = 0
  mut wi = 0
  w_outer: while wi < 5 {
    wi += 1
    if wi == 2 { continue }
    mut wj = 0
    while wj < 5 {
      wj += 1
      if wj == 1 { continue }
      if wi == 3 && wj == 3 { continue w_outer }
      if wi == 4 && wj == 2 { break w_outer }
      ws += wi * 10 + wj
    }
    ws += 1000
  }
  // wi=1: wj=2,3,4,5 => 12+13+14+15=54, +1000 => 1054
  // wi=2: continue => 0
  // wi=3: wj=2 => 32; wj=3 => continue w_outer (skips +1000)
  // wi=4: wj=2 => break w_outer
  // Total = 1054 + 32 = 1086
  if ws != 1086 { return 160 }

  // 2. for irange + buffer + array + 3-level nesting
  mut fs = 0
  l1: for i in irange(0, 5) {
    mut j = 0
    l2: while j < 4 {
      j += 1
      if j == 2 { continue }
      for k in i64_buf[10, 20, 30, 40] {
        if k == 20 { continue }
        if i == 1 && j == 3 && k == 30 { continue l1 }
        if i == 2 && j == 1 && k == 30 { break l2 }
        if i == 3 && j == 1 && k == 10 { break l1 }
        fs += i * 100 + j * 10 + k
      }
      fs += 1
    }
    fs += 5
  }
  // i=0: j=1 -> k=10,30,40 => (10+10)+(10+30)+(10+40)+1 = 111
  //      j=2 -> continue
  //      j=3 -> (30+10)+(30+30)+(30+40)+1 = 171
  //      j=4 -> (40+10)+(40+30)+(40+40)+1 = 201
  //      +5 => 488
  // i=1: j=1 -> (120+140+150)+1 = 411
  //      j=3 -> k=10 => 130+10=140; k=30 => continue l1 (skips +1, +5) => +551
  // i=2: j=1 -> k=10 => 210+10=220; k=30 => break l2 (skips +1, still executes +5!) => +225
  // i=3: j=1 -> k=10 => break l1
  // Total = 488 + 551 + 225 = 1264
  if fs != 1264 { return 161 }

  // 3. Array T[] for-loop continue/break outer + f64_buf
  mut arr = array(4, 1)
  arr[0] = 2; arr[1] = 3; arr[2] = 4; arr[3] = 5
  mut asum = 0
  arr_outer: for x in arr {
    if x == 3 { continue }
    for y in f64_buf[1.0, 2.0, 3.0] {
      if int(y) == 2 { continue }
      if x == 4 && int(y) == 3 { break arr_outer }
      asum += x * 10 + int(y)
    }
  }
  // x=2: y=1,3 => 21+23=44; x=3 skipped; x=4: y=1 => 41, y=3 => break arr_outer
  if asum != 85 { return 162 }

  // 4. Custom Iterator continue + break
  mut cs = 0
  for v in (StepIter { cur: 1, stop: 7 }) {
    if v == 2 || v == 4 { continue }
    if v == 6 { break }
    cs += v
  }
  // 1 + 3 + 5 = 9
  if cs != 9 { return 163 }

  // 5. Inner label shadows outer label of same name + newline disambiguation
  mut sh = 0
  mut a = 0
  dup: while a < 3 {
    a += 1
    mut b = 0
    dup: while b < 3 {
      b += 1
      if b == 2 { continue dup }
      if a == 2 && b == 3 { break dup }
      sh += a * 10 + b
    }
    if a == 3 {
      break
      sh += 9999
    }
    sh += 100
  }
  // a=1: b=1 (11), b=2 (continue inner dup), b=3 (13), +100 => 124
  // a=2: b=1 (21), b=2 (continue inner), b=3 (break inner dup), +100 => 121
  // a=3: b=1 (31), b=2 (continue inner), b=3 (33), then break outer before +100 => 64
  // Total = 124 + 121 + 64 = 309
  if sh != 309 { return 164 }

  return 0
}
fn ergo_checks() -> int {
  // 6. loop + labeled loop + range a..b / a..=b
  mut ls = 0
  mut li = 0
  l_out: loop {
    li += 1
    if li == 2 { continue l_out }
    mut lj = 0
    loop {
      lj += 1
      if lj == 2 { continue }
      if li == 3 && lj == 3 { break l_out }
      if lj > 3 { break }
      ls += li * 10 + lj
    }
    ls += 100
  }
  if ls != 155 { return 165 }

  mut rsum = 0
  for i in 0..5 { rsum += i }
  if rsum != 10 { return 166 }
  mut risum = 0
  for i in 0..=5 { risum += i }
  if risum != 15 { return 167 }
  mut expr_rng = 0
  let lo = 1
  let hi = 3
  r_out: for a in lo + 1..hi * 2 {
    for b in a..=6 {
      if b == 3 { continue }
      if a == 5 && b == 6 { break r_out }
      expr_rng += a * 10 + b
    }
  }
  if expr_rng != (97 + 105 + 135 + 55) { return 168 }
  mut empty_cnt = 0
  for x in 5..5 { empty_cnt += 1 }
  for x in 6..=5 { empty_cnt += 1 }
  for x in 5..=5 { empty_cnt += x }
  if empty_cnt != 5 { return 169 }

  // 7. str == / != / + / +=
  let s1 = "ru"
  let s2 = "sh"
  let s3 = s1 + s2
  if s3 != "rush" || !(s3 == "rush") || s3 == "other" || len(s3) != 4 { return 170 }
  let empty = ""
  if (empty + s3) != "rush" || (s3 + empty) != "rush" { return 171 }
  mut s_acc = "a"
  s_acc += "b" + "c"
  s_acc = s_acc + "-0.5"
  if s_acc != "abc-0.5" { return 172 }

  // 8. Bitwise unary ~ and &=, |=, ^=, <<=, >>=
  if ~0 != -1 || ~(-1) != 0 || ((~0x0F) & 0xFF) != 0xF0 { return 173 }
  mut bv = 0b1010_0101
  bv &= 0b1111_0011    // 0xA1 (161)
  bv |= 0b0000_1100    // 0xAD (173)
  bv ^= 0b1111_1111    // 0x52 (82)
  bv <<= 2             // 0x148 (328)
  bv >>= 1             // 0xA4 (164)
  if bv != 0xA4 { return 174 }
  mut bb = i64_buf[0xFF, 0x10]
  bb[0] &= 0x0F; bb[0] |= 0x20; bb[0] ^= 0x03; bb[1] <<= 3; bb[1] >>= 2
  if bb[0] != 0x2C || bb[1] != 0x20 { return 175 }
  mut sb = StepIter { cur: 0x12, stop: 5 }
  sb.cur |= 0x04; sb.cur &= 0x07; sb.cur ^= 0x03; sb.cur <<= 4; sb.cur >>= 1
  if sb.cur != 0x28 { return 176 }

  return 0
}
fn slice_checks() -> int {
  // 9. Zero-copy buffer slices buf[start..end] / ..= / ..end / start.. / ..
  mut ib = i64_buf[10, 20, 30, 40, 50, 60]
  mut s_mid = ib[1..4]        // [20, 30, 40]
  let s_inc = ib[1..=3]       // [20, 30, 40]
  let s_head = ib[..2]        // [10, 20]
  let s_tail = ib[4..]        // [50, 60]
  let s_all = ib[..]          // len 6
  let s_chain = ib[1..5][1..3]// [30, 40]
  let s_oob = ib[-5..100]     // len 6
  let s_empty = ib[4..2]      // len 0
  if len(s_mid) != 3 || s_mid[0] != 20 || s_mid[2] != 40 { return 177 }
  if len(s_inc) != 3 || s_inc[2] != 40 || len(s_head) != 2 || s_head[1] != 20 { return 178 }
  if len(s_tail) != 2 || s_tail[0] != 50 || len(s_all) != 6 { return 179 }
  if len(s_chain) != 2 || s_chain[0] != 30 || s_chain[1] != 40 { return 180 }
  if len(s_oob) != 6 || len(s_empty) != 0 { return 181 }
  // Mutating zero-copy slice mutates underlying buffer in place
  s_mid[1] = 999
  if ib[2] != 999 || s_chain[0] != 999 { return 182 }
  // For-loop over slice & f64_buf / u8_buf slices
  mut sl_sum = 0
  for x in ib[3..=5] { sl_sum += x }
  if sl_sum != (40 + 50 + 60) { return 183 }
  let fb = f64_buf[1.0, 2.0, 3.0, 4.0]
  let fs_sub = fb[1..3]
  let ub = u8_buf[65, 66, 67, 68]
  let us_sub = ub[1..=2]
  if len(fs_sub) != 2 || !near_f64(fs_sub[0] * fs_sub[0] + fs_sub[1] * fs_sub[1], 13.0) { return 184 }
  if len(us_sub) != 2 || us_sub[0] != 66 || us_sub[1] != 67 { return 185 }

  return 0
}
struct F32Box { b: f32_buf }
fn f32_checks() -> int {
  // 1. f32_buf(n), f32_buf[...], read/write, compound ops, OOB, buf_fill, buf_copy, .len()
  let z = f32_buf(4)
  if len(z) != 4 || z.len() != 4 || z[0] != 0.0 || z[3] != 0.0 || z[99] != 0.0 { return 190 }
  mut b = f32_buf[1.0, 2.5, -3.25, 4]
  if len(b) != 4 || b[0] != 1.0 || b[1] != 2.5 || b[2] != -3.25 || b[3] != 4.0 { return 191 }
  let ret_val = (b[0] = 3.5)
  if ret_val != 3.5 || b[0] != 3.5 { return 192 }
  b[1] += 1.5; b[1] -= 0.5; b[1] *= 2.0; b[1] /= 3.5
  if b[1] != 2.0 { return 193 }
  let i = 2
  b[i] += 1
  if b[2] != -2.25 { return 194 }

  mut bx = F32Box { b: f32_buf[0.5, 1.5] }
  bx.b[1] += 2.5
  if bx.b[1] != 4.0 { return 195 }

  mut fl = f32_buf(7)
  if buf_fill(fl, 1.25) != 7 || fl[0] != 1.25 || fl[6] != 1.25 { return 196 }
  mut cp = f32_buf(7)
  if buf_copy(cp, 1, fl, 0, 5) != 5 || cp[0] != 0.0 || cp[1] != 1.25 || cp[5] != 1.25 || cp[6] != 0.0 { return 197 }

  // 2. for x in f32_buf + zero-copy slices + buf_iter + collect_into
  mut fsum = 0.0
  for x in b { fsum += x }
  // 3.5 + 2.0 - 2.25 + 4.0 = 7.25
  if fsum != 7.25 { return 198 }

  mut sl = b[1..=2]
  if len(sl) != 2 || sl[0] != 2.0 || sl[1] != -2.25 { return 199 }
  sl[0] = 8.5
  if b[1] != 8.5 { return 200 }

  let psum = buf_iter(b) | map(x => x * 2.0) | sum()
  // (3.5 + 8.5 - 2.25 + 4.0) * 2 = 13.75 * 2 = 27.5
  if psum != 27.5 { return 201 }
  mut dst = f32_buf(4)
  buf_iter(b) | map(x => x + 0.5) | collect_into(dst)
  if dst[0] != 4.0 || dst[1] != 9.0 || dst[2] != -1.75 || dst[3] != 4.5 { return 202 }

  // 3. NEON f32_dot (small + >16 elements for 8-wide + 4-wide + tail)
  if f32_dot(f32_buf[1.5, -2.0, 4.0], f32_buf[2.0, 3.0, 0.25]) != -2.0 { return 203 }
  mut da = f32_buf(19)
  mut db = f32_buf(19)
  for k in 0..19 { da[k] = 0.5; db[k] = float(k + 1) }
  // 0.5 * sum(1..19) = 0.5 * 190 = 95.0
  if f32_dot(da, db) != 95.0 { return 204 }

  // 4. NEON f32_matmul (2x3 * 3x2 and 5x7 * 7x9 exercising 8-wide + 4-wide + tail)
  let ma = f32_buf[1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
  let mb = f32_buf[0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
  mut mc = f32_buf(4)
  if f32_matmul(ma, mb, mc, 2, 3, 2) != 1 { return 205 }
  // row0: [1*.5+2*1.5+3*2.5 = 11.0, 1*1+2*2+3*3 = 14.0]
  // row1: [4*.5+5*1.5+6*2.5 = 24.5, 4*1+5*2+6*3 = 32.0]
  if mc[0] != 11.0 || mc[1] != 14.0 || mc[2] != 24.5 || mc[3] != 32.0 { return 206 }
  if f32_matmul(ma, mb, mc, 2, 3, 3) != 0 { return 207 }
  mut md = f32_buf[1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
  if f32_matmul(md, mb, md, 2, 3, 2) != 0 { return 207 }

  mut ba = f32_buf(5 * 7)
  mut bb = f32_buf(7 * 9)
  mut bc = f32_buf(5 * 9)
  buf_fill(ba, 0.5)
  for r in 0..7 {
    for c in 0..9 {
      bb[r * 9 + c] = float((r + 1) + c)
    }
  }
  if f32_matmul(ba, bb, bc, 5, 7, 9) != 1 { return 208 }
  // sum_{r=0..6} 0.5 * ((r+1)+c) = 0.5 * (28 + 7*c) = 14.0 + 3.5*c
  if bc[0] != 14.0 || bc[8] != 42.0 || bc[4 * 9 + 5] != 31.5 { return 209 }

  // 5. assert / assert_eq
  assert(mc[0] == 11.0)
  assert(bc[8] == 42.0, "matmul edge mismatch")
  assert_eq(2 + 3, 5)
  assert_eq(1.5 + 2.0, 3.5)
  assert_eq(4, 4.0)
  assert_eq("ru" + "sh", "rush")

  // 6. f32_matmul overlapping vs disjoint zero-copy slices & empty f32_buf fill
  mut ov = f32_buf[1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
  if f32_matmul(ov[0..4], bb[0..4], ov[2..6], 2, 2, 2) != 0 { return 210 }
  if ov[2] != 3.0 || ov[3] != 4.0 { return 211 }
  mut disj = ov[4..8]
  if f32_matmul(ov[0..4], bb[0..4], disj, 2, 2, 2) != 1 { return 212 }
  if buf_fill(f32_buf(0), 1.0) != 0 { return 213 }

  return 0
}
fn def_add3(a: int, b: int = 10, c: int = 2 + 3) -> int { return a + b + c }
fn def_untyped(a, b = 4, c = 2.5) -> float { return float(a + b) + c }
fn def_sum_down(n: int, acc: int = 0) -> int {
  if n <= 0 { return acc }
  return def_sum_down(n - 1, acc + n)
}
fn def_inner(x: int = 7) -> int { return x * 2 }
fn def_outer(a: int = def_inner(), s: str = "ok") -> int { return a + len(s) }
fn def_pipe(x: int, mul: int = 3, bias: int = 1) -> int { return x * mul + bias }
fn def_wrap<T>(x: T, add: int = 5) -> int { return add }
async fn def_async(x: int, bonus: int = 12) -> int { return x + bonus }
struct DefAcc { v: int }
impl DefAcc {
  fn bump(mut self, d: int = 4, mult: int = 1) -> int {
    self.v = (self.v + d) * mult
    return self.v
  }
}
struct DefBox<T> { val: T }
impl<T> DefBox<T> {
  fn pick(self, alt: int = 9) -> int { return alt }
}
fn default_args_checks() -> int {
  assert_eq(def_add3(1), 16)
  assert_eq(def_add3(1, 20), 26)
  assert_eq(def_add3(1, 20, 30), 51)
  assert_eq(def_untyped(1), 7.5)
  assert_eq(def_untyped(1, 2, 1.5), 4.5)
  assert_eq(def_sum_down(5), 15)
  assert_eq(def_outer(), 16)
  assert_eq(def_outer(5), 7)
  assert_eq(def_outer(5, "rush"), 9)
  assert_eq(10 | def_pipe, 31)
  assert_eq(10 | def_pipe(), 31)
  assert_eq(10 | def_pipe(4), 41)
  assert_eq(10 | def_pipe(4, 2), 42)
  assert_eq(def_wrap(123), 5)
  assert_eq(def_wrap("hi", 8), 8)
  assert_eq(await def_async(8), 20)
  assert_eq(await def_async(8, 2), 10)
  mut acc = DefAcc { v: 2 }
  assert_eq(acc.bump(), 6)
  assert_eq(acc.bump(4, 2), 20)
  let bx = DefBox<int> { val: 1 }
  assert_eq(bx.pick(), 9)
  assert_eq(bx.pick(3), 3)
  let x = 999
  assert_eq(def_inner() + x, 1013)
  return 0
}
fn sum_range_arg(r: Range) -> int {
  mut acc = 0
  for i in r { acc += i }
  return acc
}
struct RangeHolder { pub span: Range }
fn range_core_checks() -> int {
  let r: Range = 1..10
  assert_eq(r.start, 1)
  assert_eq(r.end, 10)
  assert_eq(r.step, 1)
  assert_eq(r.len(), 9)
  assert_eq(len(r), 9)
  assert_eq(r.is_empty(), 0)
  assert_eq(r.contains(1), 1)
  assert_eq(r.contains(9), 1)
  assert_eq(r.contains(10), 0)
  assert_eq(r.contains(0), 0)

  let ri = 2..=6
  assert_eq(ri.len(), 5)
  assert_eq(ri.contains(6), 1)
  assert_eq(ri.contains(7), 0)
  assert_eq((10..5).len(), 0)
  assert_eq((10..5).is_empty(), 1)
  assert_eq((10..=10).len(), 1)

  assert_eq((..10).contains(-50), 1)
  assert_eq((..10).contains(10), 0)
  assert_eq((..=10).contains(10), 1)
  assert_eq((10..).contains(99), 1)
  assert_eq((10..).contains(9), 0)
  assert_eq((..).contains(0), 1)
  assert_eq((..).contains(-123), 1)

  // .step(k) and .rev() combinations
  let sr = (0..10).step(2).rev()
  assert_eq(sr.start, 8)
  assert_eq(sr.end, 0)
  assert_eq(sr.step, -2)
  assert_eq(sr.len(), 5)
  assert_eq(sr.contains(8), 1)
  assert_eq(sr.contains(0), 1)
  assert_eq(sr.contains(9), 0)

  let rs = (0..10).rev().step(2)
  assert_eq(rs.start, 9)
  assert_eq(rs.end, 0)
  assert_eq(rs.step, -2)
  assert_eq(rs.len(), 5)
  assert_eq(rs.contains(9), 1)
  assert_eq(rs.contains(1), 1)
  assert_eq(rs.contains(8), 0)

  assert_eq((0..10).step(0).is_empty(), 1)
  assert_eq((0..10).step(-2).is_empty(), 1)
  assert_eq(sum_range_arg((1..=5).step(2)), 9)

  let rh = RangeHolder { span: 3..8 }
  assert_eq(sum_range_arg(rh.span), 25)
  mut rarr = array(2, 0..3)
  rarr[1] = 4..7
  assert_eq(sum_range_arg(rarr[0]) + sum_range_arg(rarr[1]), 3 + 15)
  let tr = spawn { sum_range_arg(r) }
  assert_eq(await tr, 45)
  assert_eq((dbg(2..5)).len(), 3)
  assert_eq(type_name(r), "Range")
  return 0
}
fn range_slice_checks() -> int {
  mut ib = i64_buf[10, 20, 30, 40, 50]
  assert_eq(ib[^1], 50)
  assert_eq(ib[^5], 10)
  assert_eq(ib[^0], 0)
  assert_eq(ib[^6], 0)
  ib[^1] = 55
  ib[^2] += 5
  assert_eq(ib[4], 55)
  assert_eq(ib[3], 45)
  ib[^1] = 50
  ib[^2] = 40

  assert_eq(len(ib[..]), 5)
  assert_eq(len(ib[..3]), 3)
  assert_eq(len(ib[2..]), 3)
  assert_eq(ib[1..^1][0], 20)
  assert_eq(ib[1..^1][^1], 40)
  assert_eq(len(ib[1..^1]), 3)
  assert_eq(ib[^3..^1][0] + ib[^3..^1][1], 70)
  assert_eq(ib[^2..][0] + ib[^2..][1], 90)
  assert_eq(len(ib[..^1]), 4)

  // Zero-copy check on step == 1 slice
  mut sub_zc = ib[1..4]
  sub_zc[0] = 200
  assert_eq(ib[1], 200)
  ib[1] = 20

  // Reversed / stepped slice (allocating)
  let rev_ib = ib[(..).rev()]
  assert_eq(len(rev_ib), 5)
  assert_eq(rev_ib[0], 50)
  assert_eq(rev_ib[^1], 10)

  let st_ib = ib[(..).step(2)]
  assert_eq(len(st_ib), 3)
  assert_eq(st_ib[0] + st_ib[1] + st_ib[2], 90)

  let st_rev_ib = ib[(..).step(2).rev()]
  assert_eq(st_rev_ib[0], 50)
  assert_eq(st_rev_ib[1], 30)
  assert_eq(st_rev_ib[2], 10)

  let rev_st_ib = ib[(..).rev().step(2)]
  assert_eq(len(rev_st_ib), 3)
  assert_eq(rev_st_ib[0], 50)
  assert_eq(rev_st_ib[2], 10)

  // f64_buf, f32_buf, u8_buf
  mut fb = f64_buf[1.0, 2.0, 3.0, 4.0]
  fb[^1] = 4.5
  assert_eq(fb[^1], 4.5)
  assert_eq(fb[(..).rev()][0], 4.5)

  mut f32b = f32_buf[2.0, 4.0, 6.0, 8.0]
  f32b[^2] = 7.0
  assert_eq(f32b[^2], 7.0)
  let f32r = f32b[(1..=3).rev()]
  assert_eq(len(f32r), 3)
  assert_eq(f32r[0] + f32r[2], 12.0)

  mut ub = u8_buf(4)
  u8_write_str(ub, 0, "abcd")
  ub[^1] = 90
  assert_eq(ub[^1], 90)
  assert_eq(ub[(..).rev()][0], 90)
  assert_eq(ub[(..).rev()][3], 97)

  // str indexing & slicing
  let s = "abcdef"
  assert_eq(s[0], 97)
  assert_eq(s[^1], 102)
  assert_eq(s[1..4], "bcd")
  assert_eq(s[..3], "abc")
  assert_eq(s[3..], "def")
  assert_eq(s[1..^1], "bcde")
  assert_eq(s[(..).rev()], "fedcba")
  assert_eq(s[(..).step(2)], "ace")
  assert_eq(s[(..).step(2).rev()], "eca")

  // Array slicing & sentinel safety
  mut arr = array(4, 0)
  arr[0] = 11; arr[1] = 22; arr[2] = 33; arr[3] = 44
  assert_eq(arr[^1], 44)
  arr[^1] = 45
  assert_eq(arr[3], 45)
  let ar_sl = arr[(..).rev()]
  assert_eq(ar_sl[0] + ar_sl[3], 56)
  let empty_ar = arr[5..5]
  assert_eq(len(empty_ar), 0)
  assert_eq(empty_ar[0], 0)
  return 0
}
fn classify_num(n: int) -> int {
  return match n {
    ..0 => -10,
    0 => 0,
    1 | 2 | 5..=7 => 100,
    10..20 => 200,
    20..=30 => 300,
    31.. => 999,
    _ => -1,
  }
}
fn range_loop_pipe_match_checks() -> int {
  mut s1 = 0
  for i in 1..5 { s1 += i }
  assert_eq(s1, 10)
  mut s2 = 0
  for i in 1..=5 { s2 += i }
  assert_eq(s2, 15)
  mut s3 = 0
  for i in 10.. {
    s3 += i
    if i == 12 { break }
  }
  assert_eq(s3, 33)

  let dyn_r = (0..10).step(2).rev()
  mut s4 = 0
  for i in dyn_r {
    if i == 4 { continue }
    s4 += i
  }
  assert_eq(s4, 16)

  mut s5 = 0
  for i in (0..).step(3) {
    if i > 10 { break }
    s5 += i
  }
  assert_eq(s5, 18)

  // Lazy pipelines directly on Range
  assert_eq((0..10 | sum()), 45)
  assert_eq((0..=10 | sum()), 55)
  assert_eq(((0..10).step(2) | map(x => x * x) | sum()), 120)
  assert_eq(((0..100).rev() | filter(x => x % 2 == 0) | par_sum()), 2450)
  assert_eq((dyn_r | skip(1) | take(3) | fold(0, (a, x) => a + x)), 12)
  assert_eq((dyn_r | count()), 5)
  assert_eq((dyn_r | min()), 0)
  assert_eq((dyn_r | max()), 8)

  // Integer & range match patterns
  assert_eq(classify_num(-5), -10)
  assert_eq(classify_num(0), 0)
  assert_eq(classify_num(6), 100)
  assert_eq(classify_num(15), 200)
  assert_eq(classify_num(30), 300)
  assert_eq(classify_num(42), 999)
  assert_eq(classify_num(8), -1)

  let bound_m = match 17 {
    0..10 => 1,
    k => k * 2,
  }
  assert_eq(bound_m, 34)

  let flt_m = match 5 {
    0..=10 => 2.5,
    _ => 0.0,
  }
  assert_eq(flt_m, 2.5)
  return 0
}
fn llm_accel_views_and_matvec() -> int {
  mut raw = u8_buf(32)
  mut fv = u8_as_f32(raw, 0, 4)
  fv[0] = 1.5; fv[1] = -2.0; fv[2] = 3.25; fv[3] = 4.0
  let rfv = u8_as_f32(raw, 4, 2)
  assert_eq(len(rfv), 2)
  assert_eq(rfv[0], -2.0)
  assert_eq(rfv[1], 3.25)
  assert_eq(len(u8_as_f32(raw, 24, 4)), 0)

  mut dv = u8_as_f64(raw, 16, 2)
  dv[0] = 6.5; dv[1] = -1.25
  assert_eq(u8_as_f64(raw, 16, 2)[1], -1.25)
  mut iv = u8_as_i64(raw, 16, 2)
  iv[1] = 987654321
  assert_eq(u8_as_i64(raw, 16, 2)[1], 987654321)

  // Small f32_matvec + overlap rejection
  let w = f32_buf[1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
  let x = f32_buf[1.0, 0.5, -1.0]
  mut out = f32_buf(2)
  assert_eq(f32_matvec(w, x, out, 2, 3), 1)
  assert_eq(out[0], -1.0)
  assert_eq(out[1], 0.5)
  assert_eq(f32_matvec(out, x, out, 1, 2), 0)

  // Disjoint slice of same backing buffer is allowed
  mut same = f32_buf[2.0, 3.0, 1.0, 4.0, 0.0, 0.0]
  let sw = same[0..4]
  let sx = same[2..4]
  mut so = same[4..6]
  assert_eq(f32_matvec(sw, sx, so, 2, 2), 1)
  assert_eq(so[0], 14.0)
  assert_eq(so[1], 17.0)

  // Large parallel f32_matvec (64 x 512) and parallel f32_matmul (16 x 64 x 64)
  mut bw = f32_buf(64 * 512)
  mut bx = f32_buf(512)
  buf_fill(bw, 0.5)
  buf_fill(bx, 1.0)
  bw[512 + 3] = 2.5
  mut bo = f32_buf(64)
  assert_eq(f32_matvec(bw, bx, bo, 64, 512), 1)
  assert_eq(bo[0], 256.0)
  assert_eq(bo[1], 258.0)

  mut ma = f32_buf(16 * 64)
  mut mb = f32_buf(64 * 64)
  mut mc = f32_buf(16 * 64)
  buf_fill(ma, 1.0)
  buf_fill(mb, 0.25)
  assert_eq(f32_matmul(ma, mb, mc, 16, 64, 64), 1)
  assert_eq(mc[0], 16.0)
  assert_eq(mc[16 * 64 - 1], 16.0)
  return 0
}
fn llm_accel_ops_and_quant() -> int {
  // Q8_0 (34B per 32-elem block): scale 0x3C00 = 1.0, 0x3800 = 0.5
  mut q8 = u8_buf(32 * (512 / 32) * 34)
  mut q8x = f32_buf(512)
  buf_fill(q8x, 1.0)
  for r in 0..32 {
    let rb = r * 16 * 34
    for b in 0..16 {
      let boff = rb + b * 34
      let sc = if r == 0 { 0x3C00 } else { 0x3800 }
      u8_put_le(q8, boff, 2, sc)
      for j in 0..32 {
        q8[boff + 2 + j] = if b == 0 && j == 0 { 2 } else { 1 }
      }
    }
  }
  mut q8o = f32_buf(32)
  assert_eq(q8_0_matvec(q8, q8x, q8o, 32, 512), 1)
  assert_eq(q8o[0], 513.0)
  assert_eq(q8o[1], 256.5)

  // Q4_0 (18B per 32-elem block): byte = ((hi + 8) << 4) | (lo + 8)
  // Set lo=1 (nibble 9) for 0..15 and hi=2 (nibble 10) for 16..31 -> 0xA9, block sum = 16*1 + 16*2 = 48
  mut q4 = u8_buf(32 * (512 / 32) * 18)
  for r in 0..32 {
    let rb = r * 16 * 18
    for b in 0..16 {
      let boff = rb + b * 18
      let sc = if r == 0 { 0x3C00 } else { 0x3800 }
      u8_put_le(q4, boff, 2, sc)
      for j in 0..16 {
        q4[boff + 2 + j] = 0xA9
      }
    }
  }
  mut q4o = f32_buf(32)
  assert_eq(q4_0_matvec(q4, q8x, q4o, 32, 512), 1)
  assert_eq(q4o[0], 768.0)
  assert_eq(q4o[1], 384.0)

  // Hot NEON f32 primitives
  let rx = f32_buf[3.0, 4.0, 0.0, 0.0, 3.0, 4.0, 0.0, 0.0, 0.0]
  let rw = f32_buf[2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0]
  mut ro = f32_buf(9)
  // sqsum = 2*(9+16)=50, mean=50/9, wait use len=8 for exact rms: sqsum=50 -> wait len=2: [3.0, 4.0] -> mean=12.5? Use [1,1,1,1] -> rms=1!
  let rx4 = f32_buf[2.0, -2.0, 2.0, -2.0, 2.0]
  let rw4 = f32_buf[0.5, 0.5, 0.5, 0.5, 0.5]
  mut ro4 = f32_buf(5)
  assert_eq(f32_rms_norm(rx4, rw4, 0.0, ro4), 1)
  assert_eq(ro4[0], 0.5)
  assert_eq(ro4[1], -0.5)
  assert_eq(ro4[4], 0.5)
  let unused_rx = len(rx) + len(rw) + len(ro)
  assert(unused_rx > 0)

  mut sm_in = f32_buf[1.0, 1.0, 1.0, 1.0]
  assert_eq(f32_softmax(sm_in, sm_in), 1)
  assert(abs(sm_in[0] - 0.25) < 0.0001)
  assert(abs(sm_in[3] - 0.25) < 0.0001)

  let sg_g = f32_buf[0.0, 2.0]
  let sg_u = f32_buf[5.0, 3.0]
  mut sg_o = f32_buf(2)
  assert_eq(f32_swiglu(sg_g, sg_u, sg_o), 1)
  assert(abs(sg_o[0] - 0.0) < 0.0001)
  assert(abs(sg_o[1] - 5.284782) < 0.001)

  mut dst_a = f32_buf[1.0, 2.0, 3.0, 4.0, 5.0]
  let src_a = f32_buf[2.0, 2.0, 2.0, 2.0, 2.0]
  assert_eq(f32_axpy(dst_a, src_a, 0.5), 1)
  assert_eq(dst_a[0], 2.0)
  assert_eq(dst_a[4], 6.0)

  mut rp0 = f32_buf[1.0, 0.0, 0.0, 1.0]
  assert_eq(f32_rope(rp0, 1, 4, 0, 10000.0, 0), 1)
  assert(abs(rp0[0] - 1.0) < 0.0001 && abs(rp0[3] - 1.0) < 0.0001)
  mut rp1 = f32_buf[1.0, 0.0, 0.0, 1.0]
  assert_eq(f32_rope(rp1, 1, 4, 1, 10000.0, 1), 1)
  // neox=1 pair 0 is indices (0, 2): cos(1)*1 - sin(1)*0 = cos(1), sin(1)*1 + cos(1)*0 = sin(1)
  assert(abs(rp1[0] - cos(1.0)) < 0.0001)
  assert(abs(rp1[2] - sin(1.0)) < 0.0001)
  return 0
}
fn structure_checks() -> int {
  let a=tensors()
  if a {return a}
  let b=transforms()
  if b {return b}
  let c=mesh_checks()
  if c {return c}
  let d=cache_checks()
  if d {return d}
  let e=math_ray_llm_checks()
  if e {return e}
  let f=pipeline_checks()
  if f {return f}
  let g=readonly_checks()
  if g {return g}
  let h=loop_label_checks()
  if h {return h}
  let k=ergo_checks()
  if k {return k}
  let m=slice_checks()
  if m {return m}
  let n=f32_checks()
  if n {return n}
  let p=default_args_checks()
  if p {return p}
  let q=range_core_checks()
  if q {return q}
  let r=range_slice_checks()
  if r {return r}
  let s=range_loop_pipe_match_checks()
  if s {return s}
  let t=llm_accel_views_and_matvec()
  if t {return t}
  let u=llm_accel_ops_and_quant()
  if u {return u}
  return 1337
}
structure_checks()
