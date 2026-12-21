//! Software 3D indexed triangle mesh, bounding boxes, clipping, and depth-buffered rasterization.

// CPU indexed triangles. Mesh buffers are borrowed. Validate all indices
// before drawing because the caller can edit those buffers after creation.

/// # Indexed Triangle Mesh (`Mesh3`)
///
/// Indexed triangle mesh in 3D borrowing packed vertex positions and triangle index buffers.
///
/// ## Fields
/// - `positions: f64_buf` — packed `[x, y, z, ...]` vertex buffer (`3 * vertices`)
/// - `indices: i64_buf` — triangle vertex index triples (`3 * triangles`)
/// - `vertices: int` — vertex count (`0` indicates invalid mesh)
/// - `triangles: int` — triangle count
readonly struct Mesh3 {pub positions: f64_buf, pub indices: i64_buf, pub vertices: int, pub triangles: int}

/// # 3D Bounding Box (`Bounds3`)
///
/// Axis-aligned 3D bounding box (`min`, `max`) with validity flag.
///
/// ## Fields
/// - `min: Vec3` — minimum corner coordinates
/// - `max: Vec3` — maximum corner coordinates
/// - `valid: int` — `1` if computed from a valid mesh, `0` otherwise
readonly struct Bounds3 {pub min: Vec3, pub max: Vec3, pub valid: int}

/// # Software 3D Render Target (`Frame3`)
///
/// Software 3D render target pairing an RGBA `Canvas` with a binary64 depth buffer.
///
/// ## Fields
/// - `color: Canvas` — RGBA8 color buffer
/// - `depth: f64_buf` — per-pixel depth buffer of length `color.width * color.height`
readonly struct Frame3 {pub color: Canvas, pub depth: f64_buf}

/// # Directional Light (`Light3`)
///
/// Directional light vector (`toward`) and `[0, 1]` ambient intensity.
///
/// ## Fields
/// - `toward: Vec3` — normalized vector pointing toward light source
/// - `ambient: float` — clamped ambient factor in `[0, 1]`
readonly struct Light3 {pub toward: Vec3, pub ambient: float}

/// Validates vertex/index buffer lengths, finiteness, and index bounds on `m`.
///
/// ## Params
/// - `m: Mesh3` — candidate triangle mesh
///
/// ## Returns
/// - `int` — `1` if mesh buffers and indices are valid, `0` otherwise
pub fn mesh_valid(m: Mesh3) -> int {
  if !len(m.positions) || len(m.positions)%3 || !len(m.indices) || len(m.indices)%3 {return 0}
  if m.vertices!=len(m.positions)/3 || m.triangles!=len(m.indices)/3 {return 0}
  for i in irange(0,len(m.positions)) {if !finite(m.positions[i]) {return 0}}
  for j in irange(0,len(m.indices)) {if m.indices[j]<0 || m.indices[j]>=m.vertices {return 0}}
  return 1
}

/// Builds a `Mesh3` borrowing `positions` (`3*V`) and `indices` (`3*T`).
///
/// ## Params
/// - `positions: f64_buf` — packed XYZ vertex positions
/// - `indices: i64_buf` — triangle vertex indices
///
/// ## Returns
/// - `Mesh3` — validated mesh handle
///
/// ## Errors
/// - `Mesh3 { vertices: 0, triangles: 0, ... }` — invalid buffer shapes, non-finite coordinates, or out-of-bounds indices
pub fn mesh3(mut positions: f64_buf, mut indices: i64_buf) -> Mesh3 {
  let nv=len(positions)/3; let nt=len(indices)/3
  mut m=Mesh3{positions:positions,indices:indices,vertices:nv,triangles:nt}
  if !mesh_valid(m) {return Mesh3{positions:m.positions,indices:m.indices,vertices:0,triangles:0}}
  return m
}

/// Builds a `Mesh3` from an `N x 3` vertex position tensor `t` and triangle `indices`.
///
/// ## Params
/// - `t: Tensor` — rank-2 `[N, 3]` position tensor
/// - `indices: i64_buf` — triangle vertex indices
///
/// ## Returns
/// - `Mesh3` — constructed mesh (empty invalid mesh if tensor shape is wrong)
pub fn mesh_tensor3(mut t: Tensor, mut indices: i64_buf) -> Mesh3 {
  if len(t.shape)!=2 || t.shape[1]!=3 {return mesh3(f64_buf(0),indices)}
  return mesh3(tensor_matrix(t).data,indices)
}

/// Computes the axis-aligned bounding box of `m`.
///
/// ## Params
/// - `m: Mesh3` — input triangle mesh
///
/// ## Returns
/// - `Bounds3` — bounding box enclosing all vertices
///
/// ## Errors
/// - `Bounds3 { valid: 0, ... }` — `m` is invalid
pub fn bounds3(m: Mesh3) -> Bounds3 {
  if !mesh_valid(m) {return Bounds3{min:vec3(0,0,0),max:vec3(0,0,0),valid:0}}
  let p=m.positions
  mut minx=p[0];mut miny=p[1];mut minz=p[2]
  mut maxx=p[0];mut maxy=p[1];mut maxz=p[2]
  for i in irange(1,m.vertices) {
    let j=3*i
    if p[j]<minx {minx=p[j]}
    if p[j]>maxx {maxx=p[j]}
    if p[j+1]<miny {miny=p[j+1]}
    if p[j+1]>maxy {maxy=p[j+1]}
    if p[j+2]<minz {minz=p[j+2]}
    if p[j+2]>maxz {maxz=p[j+2]}
  }
  return Bounds3{min:vec3(minx,miny,minz),max:vec3(maxx,maxy,maxz),valid:1}
}

/// Writes two triangle index triples `(a, b, c)` and `(a, c, d)` at `ids[p..p+6]`.
///
/// ## Params
/// - `ids: i64_buf` — destination index buffer
/// - `p: int` — starting index offset in `ids`
/// - `a: int` — first quad vertex index
/// - `b: int` — second quad vertex index
/// - `c: int` — third quad vertex index
/// - `d: int` — fourth quad vertex index
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — `p` out of bounds for writing 6 indices
pub fn quad_indices(mut ids: i64_buf, p: int, a: int, b: int, c: int, d: int) -> int {
  if p<0 || p>len(ids)-6 {return 0}
  ids[p]=a;ids[p+1]=b;ids[p+2]=c
  ids[p+3]=a;ids[p+4]=c;ids[p+5]=d
  return 1
}

/// Generates a centered axis-aligned box `Mesh3` of dimensions `size`.
///
/// ## Params
/// - `size: Vec3` — strictly positive finite width, height, and depth
///
/// ## Returns
/// - `Mesh3` — 8-vertex, 12-triangle box mesh
///
/// ## Errors
/// - `Mesh3 { vertices: 0, triangles: 0, ... }` — non-finite or non-positive dimension
pub fn box3(size: Vec3) -> Mesh3 {
  if !finite3(size) || size.x<=0.0 || size.y<=0.0 || size.z<=0.0 {return mesh3(f64_buf(0),i64_buf(0))}
  mut p=f64_buf(24)
  mut ids=i64_buf(36)
  for i in irange(0,8) {
    p[3*i]=size.x*(float(i&1)-0.5)
    p[3*i+1]=size.y*(float((i>>1)&1)-0.5)
    p[3*i+2]=size.z*(float((i>>2)&1)-0.5)
  }
  quad_indices(ids,0,0,2,3,1)
  quad_indices(ids,6,4,5,7,6)
  quad_indices(ids,12,0,4,6,2)
  quad_indices(ids,18,1,3,7,5)
  quad_indices(ids,24,0,1,5,4)
  quad_indices(ids,30,2,6,7,3)
  return mesh3(p,ids)
}

/// Creates a `Frame3` wrapping canvas `c` with a cleared depth buffer (`2.0`).
///
/// ## Params
/// - `c: Canvas` — target RGBA canvas
///
/// ## Returns
/// - `Frame3` — render target with depth initialized to `2.0` (empty depth if `c` is invalid)
pub fn frame3(mut c: Canvas) -> Frame3 {
  if canvas_valid(c) && c.height<=33554432/c.width {
    mut depth=f64_buf(c.width*c.height)
    buf_fill(depth,2.0)
    return Frame3{color:c,depth:depth}
  } else {
    return Frame3{color:c,depth:f64_buf(0)}
  }
}

/// Checks whether `f.color` is valid and `f.depth` matches its pixel count.
///
/// ## Params
/// - `f: Frame3` — render target to validate
///
/// ## Returns
/// - `int` — `1` if valid, `0` otherwise
pub fn frame_valid(f: Frame3) -> int {
  return canvas_valid(f.color) && len(f.depth)==f.color.width*f.color.height
}

/// Clears `f.color` with `color` and resets `f.depth` to `2.0`.
///
/// ## Params
/// - `f: Frame3` — mutable render target
/// - `color: int` — packed RGBA8 clear color
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid frame or canvas clear failure
pub fn clear3(mut f: Frame3, color: int) -> int {
  if !frame_valid(f) || !clear(f.color,color) {return 0}
  buf_fill(f.depth,2.0)
  return 1
}

/// Constructs a normalized directional `Light3` with clamped `[0, 1]` ambient term.
///
/// ## Params
/// - `toward: Vec3` — direction vector pointing toward light
/// - `ambient: float` — ambient intensity clamped to `[0, 1]`
///
/// ## Returns
/// - `Light3` — normalized directional light configuration
pub fn light3(toward: Vec3, ambient: float) -> Light3 {
  return Light3{toward:unit3(toward),ambient:clamp(ambient,0,1)}
}

// Two reusable scratch polygons per draw. Clipping a triangle against
// parallel near/far planes produces at most five points. Clip before divide.

/// Allocates a 6-vertex scratch polygon array for near/far plane triangle clipping.
///
/// ## Returns
/// - `Vec3[]` — 6-element zero-initialized scratch array
pub fn clip_vertices3() -> Vec3[] {
  mut v=array(6,vec3(0,0,0))
  for i in irange(0,6) {v[i]=vec3(0,0,0)}
  return v
}

/// Sutherland-Hodgman clips polygon `src[0..n)` against plane `z`.
///
/// ## Params
/// - `src: Vec3[]` — input polygon vertices
/// - `n: int` — active vertex count (`>= 3`)
/// - `dst: Vec3[]` — destination polygon buffer (`len >= n + 1`)
/// - `z: float` — clipping plane Z coordinate
/// - `near: int` — `1` keeps `z >= plane` (near), `0` keeps `z <= plane` (far)
///
/// ## Returns
/// - `int` — output clipped vertex count
///
/// ## Errors
/// - `0` — invalid input count, insufficient destination capacity, or fully clipped polygon
pub fn clip_plane3(src: Vec3[], n: int, mut dst: Vec3[], z: float, near: int) -> int {
  if n<3 || n>len(src) || len(dst)<n+1 {return 0}
  mut previous=src[n-1]
  mut inside=if near {previous.z>=z} else {previous.z<=z}
  mut k=0
  for i in irange(0,n) {
    let p=src[i]
    let keep=if near {p.z>=z} else {p.z<=z}
    if keep!=inside {
      if k>=len(dst) {return 0}
      let t=(z-previous.z)/(p.z-previous.z)
      dst[k]=vec3(lerp(previous.x,p.x,t),lerp(previous.y,p.y,t),z)
      k+=1
    }
    if keep {
      if k>=len(dst) {return 0}
      dst[k]=p
      k+=1
    }
    previous=p
    inside=keep
  }
  return k
}

/// Returns the minimum of three floats `a`, `b`, and `c`.
///
/// ## Params
/// - `a: float` — first value
/// - `b: float` — second value
/// - `c: float` — third value
///
/// ## Returns
/// - `float` — minimum value
pub fn smallest3(a: float, b: float, c: float) -> float {
  let ab=if a<b {a} else {b}
  return if ab<c {ab} else {c}
}

/// Returns the maximum of three floats `a`, `b`, and `c`.
///
/// ## Params
/// - `a: float` — first value
/// - `b: float` — second value
/// - `c: float` — third value
///
/// ## Returns
/// - `float` — maximum value
pub fn largest3(a: float, b: float, c: float) -> float {
  let ab=if a>b {a} else {b}
  return if ab>c {ab} else {c}
}

/// Rasterizes a screen-space triangle `(a, b, c)` into `f` with depth testing.
///
/// ## Params
/// - `f: Frame3` — mutable render target
/// - `a: Vec3` — first screen-space vertex (`x, y` pixels, `z` normalized depth)
/// - `b: Vec3` — second screen-space vertex
/// - `c: Vec3` — third screen-space vertex
/// - `color: int` — packed RGBA8 shade color
///
/// ## Returns
/// - `int` — number of pixels passing the depth test and written
pub fn raster3(mut f: Frame3, a: Vec3, b: Vec3, c: Vec3, color: int) -> int {
  let width=f.color.width
  let height=f.color.height
  let xmin=int(clamp(ceil(smallest3(a.x,b.x,c.x)),0,width))
  let xmax=int(clamp(floor(largest3(a.x,b.x,c.x))+1,0,width))
  let ymin=int(clamp(ceil(smallest3(a.y,b.y,c.y)),0,height))
  let ymax=int(clamp(floor(largest3(a.y,b.y,c.y))+1,0,height))
  if xmin>=xmax || ymin>=ymax {return 0}
  let det=(b.y-c.y)*(a.x-c.x)+(c.x-b.x)*(a.y-c.y)
  if !finite(det) || abs(det)<0.000000000001 {return 0}
  let ux=(b.y-c.y)/det
  let uy=(c.x-b.x)/det
  let vx=(c.y-a.y)/det
  let vy=(a.x-c.x)/det
  let dz0=a.z-c.z
  let dz1=b.z-c.z
  mut depth=f.depth
  mut pixels=f.color.pixels
  let cr=color&255
  let cg=(color>>8)&255
  let cb=(color>>16)&255
  let ca=(color>>24)&255
  mut count=0
  for y in irange(ymin,ymax) {
    let dy=float(y)-c.y
    let uy_dy=uy*dy
    let vy_dy=vy*dy
    let start=y*width
    for x in irange(xmin,xmax) {
      let dx=float(x)-c.x
      let u=ux*dx+uy_dy
      let v=vx*dx+vy_dy
      if u>= -0.000000000001 && v>= -0.000000000001 && u+v<=1.000000000001 {
        let z=c.z+u*dz0+v*dz1
        let pos=start+x
        if z<depth[pos] {
          let zc=if z<0.0 {0.0} else if z>1.0 {1.0} else {z}
          depth[pos]=zc
          let off=pos*4
          pixels[off]=cr
          pixels[off+1]=cg
          pixels[off+2]=cb
          pixels[off+3]=ca
          count+=1
        }
      }
    }
  }
  return count
}

/// Computes flat Lambert + ambient shaded RGBA color for triangle `(a, b, c)`.
///
/// ## Params
/// - `a: Vec3` — triangle vertex A in view space
/// - `b: Vec3` — triangle vertex B in view space
/// - `c: Vec3` — triangle vertex C in view space
/// - `toward: Vec3` — view-space light direction
/// - `ambient: float` — ambient floor in `[0, 1]`
/// - `color: int` — base packed RGBA8 color
///
/// ## Returns
/// - `int` — shaded opaque RGBA8 color
///
/// ## Errors
/// - `0` — degenerate triangle normal (`size == 0` or non-finite)
pub fn shade3(a: Vec3, b: Vec3, c: Vec3, toward: Vec3, ambient: float, color: int) -> int {
  let x=b.x-a.x;let y=b.y-a.y;let z=b.z-a.z
  let u=c.x-a.x;let v=c.y-a.y;let w=c.z-a.z
  // The camera's positive-depth axis flips the handedness of the basis.
  let nx=v*z-w*y
  let ny=w*x-u*z
  let nz=u*y-v*x
  let size=hypot(hypot(nx,ny),nz)
  if !finite(size) || !size {return 0}
  let diffuse=clamp((nx*toward.x+ny*toward.y+nz*toward.z)/size,0,1)
  let k=ambient+(1.0-ambient)*diffuse
  return rgb(int(float(color&255)*k+0.5),int(float((color>>8)&255)*k+0.5),
             int(float((color>>16)&255)*k+0.5))
}

/// # Triangle Clip Scratch Buffers (`ClipScratch3`)
///
/// Reusable pair of 6-vertex scratch polygons for zero-allocation near/far clipping in `draw_mesh3_with_clip`.
///
/// ## Fields
/// - `a: Vec3[]` — first scratch polygon (`len >= 6`)
/// - `b: Vec3[]` — second scratch polygon (`len >= 6`, distinct from `a`)
readonly struct ClipScratch3 {pub a: Vec3[], pub b: Vec3[]}

/// Allocates a reusable pair of 6-vertex clip scratch polygons.
///
/// ## Returns
/// - `ClipScratch3` — pair of distinct 6-element polygon buffers
pub fn clip_scratch3() -> ClipScratch3 {
  return ClipScratch3{a:clip_vertices3(),b:clip_vertices3()}
}

/// Transforms, clips, shades, and rasterizes mesh `m` using caller-supplied vertex and clip buffers.
///
/// ## Params
/// - `f: Frame3` — mutable render target
/// - `camera: Camera3` — valid perspective camera
/// - `m: Mesh3` — valid triangle mesh
/// - `t: Transform3` — model-to-world transform
/// - `color: int` — opaque base RGBA8 color (`alpha == 255`)
/// - `light: Light3` — finite directional light
/// - `scratch: f64_buf` — non-aliasing vertex buffer (`len == len(m.positions)`)
/// - `clip: ClipScratch3` — pair of distinct scratch polygons (`len >= 6` each)
///
/// ## Returns
/// - `int` — total pixels drawn
///
/// ## Errors
/// - `0` — invalid target/camera/transform/mesh/light, non-opaque alpha, short clip buffer, or aliasing
pub fn draw_mesh3_with_clip(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3, mut scratch: f64_buf, mut clip: ClipScratch3) -> int {
  if !frame_valid(f) || !camera.valid || !t.valid || !mesh_valid(m) || ((color>>24)&255)!=255 {return 0}
  if !finite3(light.toward) || !(light.ambient>=0.0 && light.ambient<=1.0) {return 0}
  if scratch==m.positions || scratch==f.depth || m.positions==f.depth {return 0}
  if len(clip.a)<6 || len(clip.b)<6 || clip.a==clip.b {return 0}
  let view=camera_transform3(camera)
  let model_view=compose3(view,t)
  if !transform_points3_into(model_view,m.positions,scratch) {return 0}
  let toward=transform_direction3(view,light.toward)
  mut a=clip.a
  mut b=clip.b
  let half_x=float(f.color.width-1)*0.5
  let half_y=float(f.color.height-1)*0.5
  let focal=float(f.color.height)*0.5*camera.focal
  let factor=1.0/(1.0-camera.near/camera.far)
  mut drawn=0
  for i in irange(0,m.triangles) {
    for k in irange(0,3) {
      let j=m.indices[i*3+k]*3
      a[k]=vec3(scratch[j],scratch[j+1],scratch[j+2])
    }
    let ink=shade3(a[0],a[1],a[2],toward,light.ambient,color)
    if ink {
      let inside=clip_plane3(a,3,b,camera.near,1)
      let n=clip_plane3(b,inside,a,camera.far,0)
      if n>=3 {
        mut good=1
        for j in irange(0,n) {
          let p=a[j]
          let scale=focal/p.z
          let q=vec3(half_x+p.x*scale,half_y-p.y*scale,(1.0-camera.near/p.z)*factor)
          a[j]=q
          if !finite3(q) {good=0}
        }
        if good {
          for k in irange(1,n-1) {drawn+=raster3(f,a[0],a[k],a[k+1],ink)}
        }
      }
    }
  }
  return drawn
}

/// Transforms, clips, shades, and rasterizes mesh `m` using caller-supplied `scratch` buffer.
///
/// ## Params
/// - `f: Frame3` — mutable render target
/// - `camera: Camera3` — valid perspective camera
/// - `m: Mesh3` — valid triangle mesh
/// - `t: Transform3` — model-to-world transform
/// - `color: int` — opaque base RGBA8 color (`alpha == 255`)
/// - `light: Light3` — finite directional light
/// - `scratch: f64_buf` — non-aliasing vertex buffer (`len == len(m.positions)`)
///
/// ## Returns
/// - `int` — total pixels drawn
///
/// ## Errors
/// - `0` — invalid target/camera/transform/mesh/light, non-opaque alpha, or buffer aliasing
pub fn draw_mesh3_into(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3, mut scratch: f64_buf) -> int {
  mut clip=clip_scratch3()
  return draw_mesh3_with_clip(f,camera,m,t,color,light,scratch,clip)
}

/// Transforms, shades, clips, and rasterizes mesh `m` into `f` using a temporary vertex buffer.
///
/// ## Params
/// - `f: Frame3` — mutable render target
/// - `camera: Camera3` — valid perspective camera
/// - `m: Mesh3` — valid triangle mesh
/// - `t: Transform3` — model-to-world transform
/// - `color: int` — opaque base RGBA8 color (`alpha == 255`)
/// - `light: Light3` — finite directional light
///
/// ## Returns
/// - `int` — total pixels drawn
pub fn draw_mesh3(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3) -> int {
  mut tmp=f64_buf(len(m.positions))
  return draw_mesh3_into(f,camera,m,t,color,light,tmp)
}
