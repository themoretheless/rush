// Right-handed world, Y up. The camera looks in the direction target-eye.
// In view space positive distance means along the viewing direction.
readonly struct Camera3 {
  eye:Vec3, forward:Vec3, right:Vec3, up:Vec3,
  focal:float, near:float, far:float, valid:int
}
readonly struct Projected3 {xy:Vec2, depth:float, visible:int}
readonly struct Ray3 {origin:Vec3, dir:Vec3, valid:int}

fn look_at(eye:Vec3,target:Vec3,up:Vec3,fov_y:float,near:float,far:float) -> Camera3 {
  let f=unit3(sub3(target,eye))
  let r=unit3(cross(f,up))
  let u=cross(r,f)
  let valid=fov_y>0.0 && fov_y<pi() && near>0.0 && far>near && dot3(u,u)>0.999999
  let focus=if valid {1.0/tan(fov_y*0.5)} else {0.0}
  return Camera3{eye:vec3(eye.x,eye.y,eye.z),forward:f,right:r,up:u,
                 focal:focus,near:near,far:far,valid:valid}
}
fn rotate_y(v:Vec3,angle:float) -> Vec3 {
  let s=sin(angle)
  let c=cos(angle)
  return vec3(v.x*c+v.z*s,v.y,v.z*c-v.x*s)
}
fn view3(camera:Camera3,p:Vec3) -> Vec3 {
  let v=sub3(p,camera.eye)
  return vec3(dot3(v,camera.right),dot3(v,camera.up),dot3(v,camera.forward))
}
fn screen3(c:Canvas,camera:Camera3,v:Vec3) -> Vec2 {
  let scale=0.5*float(c.height)*camera.focal/v.z
  return vec2(0.5*float(c.width-1)+v.x*scale,0.5*float(c.height-1)-v.y*scale)
}
fn project3(c:Canvas,camera:Camera3,p:Vec3) -> Projected3 {
  let v=view3(camera,p)
  if !camera.valid || !canvas_valid(c) || !(v.z>=camera.near && v.z<=camera.far) {
    return Projected3{xy:vec2(0,0),depth:0.0,visible:0}
  }
  let q=screen3(c,camera,v)
  let inside=q.x>=0.0 && q.x<=float(c.width-1) && q.y>=0.0 && q.y<=float(c.height-1)
  let depth=(1.0-camera.near/v.z)/(1.0-camera.near/camera.far)
  return Projected3{xy:q,depth:depth,visible:inside}
}

// Intersect with the depth interval before dividing by z. The screen
// space line handles the remaining four boundaries of the viewport.
fn line3(mut c:Canvas,camera:Camera3,a:Vec3,b:Vec3,color:int) -> int {
  if !camera.valid || !canvas_valid(c) {return 0}
  let x=view3(camera,a)
  let y=view3(camera,b)
  mut first=if x.z<=y.z {x} else {y}
  mut last=if x.z<=y.z {y} else {x}
  if last.z<camera.near || first.z>camera.far {return 0}
  if first.z<camera.near {
    let start=(camera.near-first.z)/(last.z-first.z)
    first=vec3(lerp(first.x,last.x,start),lerp(first.y,last.y,start),camera.near)
  }
  if last.z>camera.far {
    let end=(camera.far-first.z)/(last.z-first.z)
    last=vec3(lerp(first.x,last.x,end),lerp(first.y,last.y,end),camera.far)
  }
  return line(c,screen3(c,camera,first),screen3(c,camera,last),color)
}
fn ray3(c:Canvas,camera:Camera3,sx:float,sy:float) -> Ray3 {
  if !camera.valid || !canvas_valid(c) || !finite(sx) || !finite(sy) {
    return Ray3{origin:vec3(0,0,0),dir:vec3(0,0,0),valid:0}
  }
  let inv=1.0/(0.5*float(c.height)*camera.focal)
  let vx=(sx-0.5*float(c.width-1))*inv
  let vy=(0.5*float(c.height-1)-sy)*inv
  let dir=unit3(camera.forward+camera.right*vx+camera.up*vy)
  if dot3(dir,dir)<0.5 {return Ray3{origin:vec3(0,0,0),dir:vec3(0,0,0),valid:0}}
  return Ray3{origin:vec3(camera.eye.x,camera.eye.y,camera.eye.z),dir:dir,valid:1}
}
fn ray_triangle3(ray:Ray3,a:Vec3,b:Vec3,c:Vec3) -> float {
  if !ray.valid {return -1.0}
  let e1=sub3(b,a)
  let e2=sub3(c,a)
  let h=cross(ray.dir,e2)
  let det=dot3(e1,h)
  if abs(det)<=0.000000000001 {return -1.0}
  let inv=1.0/det
  let s=sub3(ray.origin,a)
  let u=inv*dot3(s,h)
  if u<0.0 || u>1.0 {return -1.0}
  let q=cross(s,e1)
  let v=inv*dot3(ray.dir,q)
  if v<0.0 || u+v>1.0 {return -1.0}
  let t=inv*dot3(e2,q)
  if t<0.0 || !finite(t) {return -1.0}
  return t
}
