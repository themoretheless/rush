//! 3D perspective camera, projection, clipped 3D wireframe lines, and ray picking.

// Right-handed world, Y up. The camera looks in the direction target-eye.
// In view space positive distance means along the viewing direction.

/// # Perspective Camera (`Camera3`)
///
/// Right-handed Y-up perspective camera parameters and validity flag.
///
/// ## Fields
/// - `eye: Vec3` — camera world position
/// - `forward: Vec3` — unit view direction vector
/// - `right: Vec3` — unit camera +X axis
/// - `up: Vec3` — unit camera +Y axis
/// - `focal: float` — perspective scale `1 / tan(fov_y / 2)`
/// - `near: float` — positive near clipping distance
/// - `far: float` — far clipping distance (`> near`)
/// - `valid: int` — `1` if orthonormal and valid frustum, `0` otherwise
readonly struct Camera3 {
  pub eye: Vec3, pub forward: Vec3, pub right: Vec3, pub up: Vec3,
  pub focal: float, pub near: float, pub far: float, pub valid: int
}

/// # Projected Screen Point (`Projected3`)
///
/// Result of projecting a 3D world point into 2D canvas coordinates and normalized depth.
///
/// ## Fields
/// - `xy: Vec2` — 2D canvas pixel coordinates
/// - `depth: float` — normalized depth in `[0, 1]`
/// - `visible: int` — `1` if inside viewport and frustum depth bounds, `0` otherwise
readonly struct Projected3 {pub xy: Vec2, pub depth: float, pub visible: int}

/// # 3D Picking Ray (`Ray3`)
///
/// 3D ray with origin, unit direction vector, and validity flag.
///
/// ## Fields
/// - `origin: Vec3` — ray origin in world space
/// - `dir: Vec3` — normalized direction vector
/// - `valid: int` — `1` if well-formed, `0` otherwise
readonly struct Ray3 {pub origin: Vec3, pub dir: Vec3, pub valid: int}

/// Builds a perspective camera at `eye` looking toward `target`.
///
/// ## Params
/// - `eye: Vec3` — world eye position
/// - `target: Vec3` — world look-at target
/// - `up: Vec3` — world up hint vector
/// - `fov_y: float` — vertical field of view in radians `(0, pi)`
/// - `near: float` — near plane distance (`> 0`)
/// - `far: float` — far plane distance (`> near`)
///
/// ## Returns
/// - `Camera3` — constructed camera (check `.valid`)
pub fn look_at(eye: Vec3, target: Vec3, up: Vec3, fov_y: float, near: float, far: float) -> Camera3 {
  let f=unit3(sub3(target,eye))
  let r=unit3(cross(f,up))
  let u=cross(r,f)
  let valid=fov_y>0.0 && fov_y<pi() && near>0.0 && far>near && dot3(u,u)>0.999999
  let focus=if valid {1.0/tan(fov_y*0.5)} else {0.0}
  return Camera3{eye:vec3(eye.x,eye.y,eye.z),forward:f,right:r,up:u,
                 focal:focus,near:near,far:far,valid:valid}
}

/// Rotates a 3D vector around the Y axis by `angle` radians.
///
/// ## Params
/// - `v: Vec3` — input 3D vector
/// - `angle: float` — rotation angle in radians
///
/// ## Returns
/// - `Vec3` — rotated vector
pub fn rotate_y(v: Vec3, angle: float) -> Vec3 {
  let s=sin(angle)
  let c=cos(angle)
  return vec3(v.x*c+v.z*s,v.y,v.z*c-v.x*s)
}

/// Transforms world point `p` into camera view space (`z` along view forward).
///
/// ## Params
/// - `camera: Camera3` — active camera
/// - `p: Vec3` — world-space point
///
/// ## Returns
/// - `Vec3` — view-space coordinates `(right, up, forward)`
pub fn view3(camera: Camera3, p: Vec3) -> Vec3 {
  let v=sub3(p,camera.eye)
  return vec3(dot3(v,camera.right),dot3(v,camera.up),dot3(v,camera.forward))
}

/// Maps view-space point `v` (`v.z > 0`) onto 2D pixel coordinates on canvas `c`.
///
/// ## Params
/// - `c: Canvas` — target canvas
/// - `camera: Camera3` — active camera
/// - `v: Vec3` — view-space point in front of camera
///
/// ## Returns
/// - `Vec2` — screen pixel coordinates
pub fn screen3(c: Canvas, camera: Camera3, v: Vec3) -> Vec2 {
  let scale=0.5*float(c.height)*camera.focal/v.z
  return vec2(0.5*float(c.width-1)+v.x*scale,0.5*float(c.height-1)-v.y*scale)
}

/// Projects world point `p` into canvas coordinates, depth `[0, 1]`, and visibility flag.
///
/// ## Params
/// - `c: Canvas` — target canvas
/// - `camera: Camera3` — valid camera
/// - `p: Vec3` — world-space point
///
/// ## Returns
/// - `Projected3` — screen point, normalized depth, and `visible` (`1` iff inside viewport and `[near, far]`)
pub fn project3(c: Canvas, camera: Camera3, p: Vec3) -> Projected3 {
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

/// Draws a 3D world-space segment from `a` to `b` clipped against `[near, far]` and canvas `c`.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `camera: Camera3` — valid camera
/// - `a: Vec3` — world-space start endpoint
/// - `b: Vec3` — world-space end endpoint
/// - `color: int` — packed RGBA8 color
///
/// ## Returns
/// - `int` — `1` if visible segment drawn, `0` if clipped or invalid
pub fn line3(mut c: Canvas, camera: Camera3, a: Vec3, b: Vec3, color: int) -> int {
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

/// Casts a world-space picking ray through canvas pixel `(sx, sy)`.
///
/// ## Params
/// - `c: Canvas` — viewport canvas
/// - `camera: Camera3` — valid camera
/// - `sx: float` — pixel X coordinate
/// - `sy: float` — pixel Y coordinate
///
/// ## Returns
/// - `Ray3` — normalized world-space ray
///
/// ## Errors
/// - `Ray3 { valid: 0, ... }` — invalid camera, canvas, or non-finite pixel coordinates
pub fn ray3(c: Canvas, camera: Camera3, sx: float, sy: float) -> Ray3 {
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

/// Computes Moller-Trumbore ray-triangle hit distance.
///
/// ## Params
/// - `ray: Ray3` — valid picking ray
/// - `a: Vec3` — triangle vertex A
/// - `b: Vec3` — triangle vertex B
/// - `c: Vec3` — triangle vertex C
///
/// ## Returns
/// - `float` — non-negative hit distance `t` along `ray.dir`
///
/// ## Errors
/// - `-1.0` — invalid ray, parallel ray, or ray misses triangle
pub fn ray_triangle3(ray: Ray3, a: Vec3, b: Vec3, c: Vec3) -> float {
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
