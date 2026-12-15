
// Affine transforms multiply column vectors. x, y, z are basis columns,
// origin is the translation. compose3(a,b) applies b and then a.
readonly struct Quat {x:float,y:float,z:float,w:float}
readonly struct Transform3 {x:Vec3,y:Vec3,z:Vec3,origin:Vec3,valid:int}
fn finite3(p:Vec3) -> int {return finite(p.x) && finite(p.y) && finite(p.z)}
fn quat(x:float,y:float,z:float,w:float) -> Quat {
  let n=hypot(hypot(x,y),hypot(z,w))
  if !finite(n) || !n {return Quat{x:0.0,y:0.0,z:0.0,w:0.0}}
  return Quat{x:x/n,y:y/n,z:z/n,w:w/n}
}
fn quat_valid(q:Quat) -> int {
  let n=q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w
  return abs(n-1.0)<0.000000000001
}
fn axis_angle(axis:Vec3,angle:float) -> Quat {
  let n=length3(axis)
  if !finite(n) || !n || !finite(angle) {return quat(0,0,0,0)}
  let a=axis/n*sin(angle*0.5)
  return quat(a.x,a.y,a.z,cos(angle*0.5))
}
fn quat_mul(a:Quat,b:Quat) -> Quat {
  if !quat_valid(a) || !quat_valid(b) {return quat(0,0,0,0)}
  return quat(a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
              a.w*b.y+a.y*b.w+a.z*b.x-a.x*b.z,
              a.w*b.z+a.z*b.w+a.x*b.y-a.y*b.x,
              a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z)
}
fn rotate3(q:Quat,v:Vec3) -> Vec3 {
  if !quat_valid(q) {return vec3(0,0,0)}
  let axis=vec3(q.x,q.y,q.z)
  let t=2*cross(axis,v)
  return v+q.w*t+cross(axis,t)
}
fn basis3(x:Vec3,y:Vec3,z:Vec3,origin:Vec3) -> Transform3 {
  let ok=finite3(x) && finite3(y) && finite3(z) && finite3(origin)
  return Transform3{x:x,y:y,z:z,origin:origin,valid:ok}
}
fn identity3() -> Transform3 {
  return basis3(vec3(1,0,0),vec3(0,1,0),vec3(0,0,1),vec3(0,0,0))
}
fn invalid_transform3() -> Transform3 {
  return Transform3{..identity3(),valid:0}
}
fn transform3(position:Vec3,rotation:Quat,scale:Vec3) -> Transform3 {
  if !quat_valid(rotation) {return invalid_transform3()}
  return basis3(rotate3(rotation,vec3(scale.x,0,0)),rotate3(rotation,vec3(0,scale.y,0)),
                rotate3(rotation,vec3(0,0,scale.z)),vec3(position.x,position.y,position.z))
}
fn transform_direction3(t:Transform3,v:Vec3) -> Vec3 {
  return vec3(t.x.x*v.x+t.y.x*v.y+t.z.x*v.z,
              t.x.y*v.x+t.y.y*v.y+t.z.y*v.z,
              t.x.z*v.x+t.y.z*v.y+t.z.z*v.z)
}
fn transform_point3(t:Transform3,p:Vec3) -> Vec3 {
  return transform_direction3(t,p)+t.origin
}
fn compose3(a:Transform3,b:Transform3) -> Transform3 {
  if !a.valid || !b.valid {return invalid_transform3()}
  return basis3(transform_direction3(a,b.x),transform_direction3(a,b.y),
                transform_direction3(a,b.z),transform_point3(a,b.origin))
}
fn inverse3(t:Transform3) -> Transform3 {
  let yz=cross(t.y,t.z)
  let det=dot3(t.x,yz)
  if !t.valid || !finite(det) || !det {return invalid_transform3()}
  let a=yz/det
  let b=cross(t.z,t.x)/det
  let c=cross(t.x,t.y)/det
  let pos=vec3(-dot3(a,t.origin),-dot3(b,t.origin),-dot3(c,t.origin))
  return basis3(vec3(a.x,b.x,c.x),vec3(a.y,b.y,c.y),vec3(a.z,b.z,c.z),pos)
}
fn transform_normal3(t:Transform3,normal:Vec3) -> Vec3 {
  let inv=inverse3(t)
  if !inv.valid {return vec3(0,0,0)}
  return unit3(vec3(dot3(inv.x,normal),dot3(inv.y,normal),dot3(inv.z,normal)))
}
fn camera_transform3(camera:Camera3) -> Transform3 {
  if !camera.valid {return invalid_transform3()}
  let x=camera.right
  let y=camera.up
  let z=camera.forward
  let pos=vec3(-dot3(x,camera.eye),-dot3(y,camera.eye),-dot3(z,camera.eye))
  return basis3(vec3(x.x,y.x,z.x),vec3(x.y,y.y,z.y),vec3(x.z,y.z,z.z),pos)
}

// Packed xyz triples. Read a complete triple before writing, so src==out
// is valid. Hoist all twelve coefficients out of the inner loop.
fn transform_points3_into(t:Transform3,src:f64_buf,mut out:f64_buf) -> int {
  if !t.valid || !len(src) || len(src)!=len(out) || len(src)%3 {return 0}
  let xx=t.x.x;let xy=t.x.y;let xz=t.x.z
  let yx=t.y.x;let yy=t.y.y;let yz=t.y.z
  let zx=t.z.x;let zy=t.z.y;let zz=t.z.z
  let ox=t.origin.x;let oy=t.origin.y;let oz=t.origin.z
  for i in irange(0,len(src)/3) {
    let p=i*3
    let a=src[p]
    let b=src[p+1]
    let c=src[p+2]
    out[p]=ox+a*xx+b*yx+c*zx
    out[p+1]=oy+a*xy+b*yy+c*zy
    out[p+2]=oz+a*xz+b*yz+c*zz
  }
  return 1
}
