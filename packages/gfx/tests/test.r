// Test suite for `gfx` package (extracted from std_checks.r & structures.r). Returns 0 on success.

fn almost(a:float,b:float) -> int {return abs(a-b)<0.000000000001}
fn near_f64(a:float,b:float) -> int {return abs(a-b)<0.000000000001}
fn same3(a:Vec3,b:Vec3) -> int {return length3(a-b)<0.000000000001}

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
  mut scratch=f64_buf(len(box.positions))
  mut clip=clip_scratch3()
  mut short_a=array(5,vec3(0,0,0))
  mut short_b=array(5,vec3(0,0,0))
  if draw_mesh3_with_clip(frame,cam,box,near,red,sun,scratch,ClipScratch3{a:short_a,b:clip_vertices3()}) {return 42}
  if draw_mesh3_with_clip(frame,cam,box,near,red,sun,scratch,ClipScratch3{a:clip_vertices3(),b:short_b}) {return 43}
  mut ref_frame=frame3(canvas(65,65))
  clear3(frame,0); clear3(ref_frame,0)
  let d1=draw_mesh3_into(ref_frame,cam,box,near,red,sun,scratch)
  let d2=draw_mesh3_with_clip(frame,cam,box,near,red,sun,scratch,clip)
  if d1!=d2 || d2<=0 {return 45}
  for i in irange(0,len(frame.color.pixels)) {
    if frame.color.pixels[i]!=ref_frame.color.pixels[i] {return 46}
  }
  return 0
}

fn ray_checks() -> int {
  let cam=look_at(vec3(0,0,0),vec3(0,0,-1),vec3(0,1,0),radians(90),1,10)
  let c=canvas(65,65)
  let r=ray3(c,cam,32.0,32.0)
  if !r.valid || !same3(r.origin,vec3(0,0,0)) || !same3(r.dir,vec3(0,0,-1)) {return 75}
  let hit=ray_triangle3(r,vec3(-1,-1,-3),vec3(1,-1,-3),vec3(0,1,-3))
  if !near_f64(hit,3.0) {return 76}
  if ray_triangle3(r,vec3(2,2,-3),vec3(3,2,-3),vec3(2,3,-3))>=0.0 {return 77}
  return 0
}

fn compressed_png_checks() -> int {
  mut c = canvas(64, 64)
  clear(c, rgb(18, 24, 38))
  fill_rect(c, vec2(8, 8), vec2(48, 48), rgb(240, 120, 40))
  fill_circle(c, vec2(32, 32), 14, rgb(40, 200, 180))
  let raw_png = png_bytes(c)
  // Both invalid dimensions and a failed open must report failure.
  if save_png_compressed(canvas(0, 1), "") != 0 || save_png_compressed(c, "") != 0 { return 86 }
  let cmp_png = png_bytes_compressed(c)
  if len(cmp_png) <= 57 { return 80 }
  if cmp_png[0] != 137 || cmp_png[1] != 80 || cmp_png[2] != 78 || cmp_png[3] != 71 { return 81 }
  // Must use zlib CMF=0x78, FLG=0x9C and be at least 4x smaller than stored PNG
  if cmp_png[41] != 120 || cmp_png[42] != 156 { return 82 }
  if len(cmp_png) * 4 >= len(raw_png) { return 83 }
  // Check IHDR, IDAT, IEND chunk CRCs
  if u8_crc32(cmp_png, 12, 17, 0) != ((cmp_png[29] << 24) + (cmp_png[30] << 16) + (cmp_png[31] << 8) + cmp_png[32]) { return 84 }
  let idat_n = (cmp_png[33] << 24) + (cmp_png[34] << 16) + (cmp_png[35] << 8) + cmp_png[36]
  if u8_crc32(cmp_png, 37, idat_n + 4, 0) != ((cmp_png[41 + idat_n] << 24) + (cmp_png[42 + idat_n] << 16) + (cmp_png[43 + idat_n] << 8) + cmp_png[44 + idat_n]) { return 85 }
  return 0
}

fn run_all() -> int {
  mut rc = check_image()
  if rc != 0 { return rc }
  rc = transforms()
  if rc != 0 { return rc }
  rc = mesh_checks()
  if rc != 0 { return rc }
  rc = ray_checks()
  if rc != 0 { return rc }
  rc = compressed_png_checks()
  if rc != 0 { return rc }
  return 0
}

run_all()
