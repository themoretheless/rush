//! 3D unit quaternions (`Quat`) and column-basis affine transforms (`Transform3`).

// Affine transforms multiply column vectors. x, y, z are basis columns,
// origin is the translation. compose3(a,b) applies b and then a.

/// # Unit Quaternion (`Quat`)
///
/// Unit quaternion representing a 3D rotation.
///
/// ## Fields
/// - `x: float` — vector part X
/// - `y: float` — vector part Y
/// - `z: float` — vector part Z
/// - `w: float` — scalar part W
readonly struct Quat {pub x: float, pub y: float, pub z: float, pub w: float}

/// # 3D Affine Transform (`Transform3`)
///
/// 3D affine transformation stored as three basis column vectors plus translation origin.
///
/// ## Fields
/// - `x: Vec3` — local +X basis column
/// - `y: Vec3` — local +Y basis column
/// - `z: Vec3` — local +Z basis column
/// - `origin: Vec3` — world translation origin
/// - `valid: int` — `1` if all components are finite, `0` if invalid sentinel
readonly struct Transform3 {pub x: Vec3, pub y: Vec3, pub z: Vec3, pub origin: Vec3, pub valid: int}

/// Checks whether all three components of `p` are finite.
///
/// ## Params
/// - `p: Vec3` — 3D vector to validate
///
/// ## Returns
/// - `int` — `1` if finite, `0` otherwise
pub fn finite3(p: Vec3) -> int {return finite(p.x) && finite(p.y) && finite(p.z)}

/// Constructs a normalized unit quaternion from `(x, y, z, w)`.
///
/// ## Params
/// - `x: float` — X component
/// - `y: float` — Y component
/// - `z: float` — Z component
/// - `w: float` — W component
///
/// ## Returns
/// - `Quat` — normalized unit quaternion
///
/// ## Errors
/// - `Quat { x: 0.0, y: 0.0, z: 0.0, w: 0.0 }` — zero or non-finite norm
pub fn quat(x: float, y: float, z: float, w: float) -> Quat {
  let n=hypot(hypot(x,y),hypot(z,w))
  if !finite(n) || !n {return Quat{x:0.0,y:0.0,z:0.0,w:0.0}}
  return Quat{x:x/n,y:y/n,z:z/n,w:w/n}
}

/// Checks whether quaternion `q` has unit norm within tolerance `1e-12`.
///
/// ## Params
/// - `q: Quat` — candidate quaternion
///
/// ## Returns
/// - `int` — `1` if valid unit quaternion, `0` otherwise
pub fn quat_valid(q: Quat) -> int {
  let n=q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w
  return abs(n-1.0)<0.000000000001
}

/// Builds a rotation quaternion around `axis` by `angle` radians.
///
/// ## Params
/// - `axis: Vec3` — non-zero rotation axis vector
/// - `angle: float` — finite rotation angle in radians
///
/// ## Returns
/// - `Quat` — unit rotation quaternion
///
/// ## Errors
/// - `Quat { x: 0.0, y: 0.0, z: 0.0, w: 0.0 }` — zero/non-finite axis or angle
pub fn axis_angle(axis: Vec3, angle: float) -> Quat {
  let n=length3(axis)
  if !finite(n) || !n || !finite(angle) {return quat(0,0,0,0)}
  let a=axis/n*sin(angle*0.5)
  return quat(a.x,a.y,a.z,cos(angle*0.5))
}

/// Multiplies two unit quaternions (`a` applied after `b`).
///
/// ## Params
/// - `a: Quat` — outer rotation quaternion
/// - `b: Quat` — inner rotation quaternion
///
/// ## Returns
/// - `Quat` — composed unit rotation quaternion
///
/// ## Errors
/// - `Quat { x: 0.0, y: 0.0, z: 0.0, w: 0.0 }` — either input quaternion is invalid
pub fn quat_mul(a: Quat, b: Quat) -> Quat {
  if !quat_valid(a) || !quat_valid(b) {return quat(0,0,0,0)}
  return quat(a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
              a.w*b.y+a.y*b.w+a.z*b.x-a.x*b.z,
              a.w*b.z+a.z*b.w+a.x*b.y-a.y*b.x,
              a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z)
}

/// Rotates 3D vector `v` by unit quaternion `q`.
///
/// ## Params
/// - `q: Quat` — valid unit rotation quaternion
/// - `v: Vec3` — vector to rotate
///
/// ## Returns
/// - `Vec3` — rotated vector
///
/// ## Errors
/// - `vec3(0, 0, 0)` — invalid quaternion `q`
pub fn rotate3(q: Quat, v: Vec3) -> Vec3 {
  if !quat_valid(q) {return vec3(0,0,0)}
  let axis=vec3(q.x,q.y,q.z)
  let t=2*cross(axis,v)
  return v+q.w*t+cross(axis,t)
}

/// Builds a `Transform3` directly from basis column vectors and `origin`.
///
/// ## Params
/// - `x: Vec3` — X basis column
/// - `y: Vec3` — Y basis column
/// - `z: Vec3` — Z basis column
/// - `origin: Vec3` — translation offset
///
/// ## Returns
/// - `Transform3` — transform marked `valid = 1` iff all components are finite
pub fn basis3(x: Vec3, y: Vec3, z: Vec3, origin: Vec3) -> Transform3 {
  let ok=finite3(x) && finite3(y) && finite3(z) && finite3(origin)
  return Transform3{x:x,y:y,z:z,origin:origin,valid:ok}
}

/// Returns the 3D identity transform.
///
/// ## Returns
/// - `Transform3` — unit basis with zero translation
pub fn identity3() -> Transform3 {
  return basis3(vec3(1,0,0),vec3(0,1,0),vec3(0,0,1),vec3(0,0,0))
}

/// Returns an invalid `Transform3` sentinel (`valid == 0`).
///
/// ## Returns
/// - `Transform3` — invalid transform sentinel
pub fn invalid_transform3() -> Transform3 {
  return Transform3{..identity3(),valid:0}
}

/// Constructs a TRS `Transform3` from `position`, `rotation` quaternion, and non-uniform `scale`.
///
/// ## Params
/// - `position: Vec3` — world translation
/// - `rotation: Quat` — valid unit orientation quaternion
/// - `scale: Vec3` — per-axis scale factors
///
/// ## Returns
/// - `Transform3` — affine TRS transform
///
/// ## Errors
/// - `invalid_transform3()` — invalid quaternion `rotation`
pub fn transform3(position: Vec3, rotation: Quat, scale: Vec3) -> Transform3 {
  if !quat_valid(rotation) {return invalid_transform3()}
  return basis3(rotate3(rotation,vec3(scale.x,0,0)),rotate3(rotation,vec3(0,scale.y,0)),
                rotate3(rotation,vec3(0,0,scale.z)),vec3(position.x,position.y,position.z))
}

/// Transforms direction vector `v` by the linear 3x3 part of `t` (ignoring translation).
///
/// ## Params
/// - `t: Transform3` — affine transform
/// - `v: Vec3` — direction vector
///
/// ## Returns
/// - `Vec3` — linearly transformed direction vector
pub fn transform_direction3(t: Transform3, v: Vec3) -> Vec3 {
  return vec3(t.x.x*v.x+t.y.x*v.y+t.z.x*v.z,
              t.x.y*v.x+t.y.y*v.y+t.z.y*v.z,
              t.x.z*v.x+t.y.z*v.y+t.z.z*v.z)
}

/// Applies full affine transform `t` to point `p`.
///
/// ## Params
/// - `t: Transform3` — affine transform
/// - `p: Vec3` — 3D point
///
/// ## Returns
/// - `Vec3` — transformed point `linear(p) + t.origin`
pub fn transform_point3(t: Transform3, p: Vec3) -> Vec3 {
  return transform_direction3(t,p)+t.origin
}

/// Composes transforms `a` and `b` (`a * b`, applying `b` first then `a`).
///
/// ## Params
/// - `a: Transform3` — outer transform
/// - `b: Transform3` — inner transform
///
/// ## Returns
/// - `Transform3` — composed affine transform
///
/// ## Errors
/// - `invalid_transform3()` — either `a` or `b` is invalid
pub fn compose3(a: Transform3, b: Transform3) -> Transform3 {
  if !a.valid || !b.valid {return invalid_transform3()}
  return basis3(transform_direction3(a,b.x),transform_direction3(a,b.y),
                transform_direction3(a,b.z),transform_point3(a,b.origin))
}

/// Computes the inverse of affine transform `t`.
///
/// ## Params
/// - `t: Transform3` — invertible affine transform
///
/// ## Returns
/// - `Transform3` — inverse affine transform
///
/// ## Errors
/// - `invalid_transform3()` — invalid or singular transform (`det == 0`)
pub fn inverse3(t: Transform3) -> Transform3 {
  let yz=cross(t.y,t.z)
  let det=dot3(t.x,yz)
  if !t.valid || !finite(det) || !det {return invalid_transform3()}
  let a=yz/det
  let b=cross(t.z,t.x)/det
  let c=cross(t.x,t.y)/det
  let pos=vec3(-dot3(a,t.origin),-dot3(b,t.origin),-dot3(c,t.origin))
  return basis3(vec3(a.x,b.x,c.x),vec3(a.y,b.y,c.y),vec3(a.z,b.z,c.z),pos)
}

/// Transforms and re-normalizes a surface normal vector using the inverse transpose of `t`.
///
/// ## Params
/// - `t: Transform3` — affine model transform
/// - `normal: Vec3` — surface normal vector
///
/// ## Returns
/// - `Vec3` — unit transformed normal vector
///
/// ## Errors
/// - `vec3(0, 0, 0)` — `t` is invalid or singular
pub fn transform_normal3(t: Transform3, normal: Vec3) -> Vec3 {
  let inv=inverse3(t)
  if !inv.valid {return vec3(0,0,0)}
  return unit3(vec3(dot3(inv.x,normal),dot3(inv.y,normal),dot3(inv.z,normal)))
}

/// Builds the world-to-view rigid transform for `camera`.
///
/// ## Params
/// - `camera: Camera3` — valid 3D camera
///
/// ## Returns
/// - `Transform3` — rigid world-to-view transform
///
/// ## Errors
/// - `invalid_transform3()` — `camera.valid == 0`
pub fn camera_transform3(camera: Camera3) -> Transform3 {
  if !camera.valid {return invalid_transform3()}
  let x=camera.right
  let y=camera.up
  let z=camera.forward
  let pos=vec3(-dot3(x,camera.eye),-dot3(y,camera.eye),-dot3(z,camera.eye))
  return basis3(vec3(x.x,y.x,z.x),vec3(x.y,y.y,z.y),vec3(x.z,y.z,z.z),pos)
}

// Packed xyz triples. Read a complete triple before writing, so src==out
// is valid. Hoist all twelve coefficients out of the inner loop.

/// Transforms packed `[x, y, z, ...]` triples from `src` into `out` (in-place allowed).
///
/// ## Params
/// - `t: Transform3` — valid affine transform
/// - `src: f64_buf` — non-empty packed vertex buffer (`len % 3 == 0`)
/// - `out: f64_buf` — destination buffer (`len == len(src)`, may equal `src`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid transform, empty buffer, length mismatch, or length not divisible by `3`
pub fn transform_points3_into(t: Transform3, src: f64_buf, mut out: f64_buf) -> int {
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
