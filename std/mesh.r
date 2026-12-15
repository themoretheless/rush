
// CPU indexed triangles. Mesh buffers are borrowed. Validate all indices
// before drawing because the caller can edit those buffers after creation.
readonly struct Mesh3 {positions:f64_buf, indices:i64_buf, vertices:int, triangles:int}
readonly struct Bounds3 {min:Vec3,max:Vec3,valid:int}
readonly struct Frame3 {color:Canvas,depth:f64_buf}
readonly struct Light3 {toward:Vec3,ambient:float}
fn mesh_valid(m:Mesh3) -> int {
  if !len(m.positions) || len(m.positions)%3 || !len(m.indices) || len(m.indices)%3 {return 0}
  if m.vertices!=len(m.positions)/3 || m.triangles!=len(m.indices)/3 {return 0}
  for i in irange(0,len(m.positions)) {if !finite(m.positions[i]) {return 0}}
  for j in irange(0,len(m.indices)) {if m.indices[j]<0 || m.indices[j]>=m.vertices {return 0}}
  return 1
}
fn mesh3(mut positions:f64_buf,mut indices:i64_buf) -> Mesh3 {
  let nv=len(positions)/3; let nt=len(indices)/3
  mut m=Mesh3{positions:positions,indices:indices,vertices:nv,triangles:nt}
  if !mesh_valid(m) {return Mesh3{positions:m.positions,indices:m.indices,vertices:0,triangles:0}}
  return m
}
fn mesh_tensor3(mut t:Tensor,mut indices:i64_buf) -> Mesh3 {
  if len(t.shape)!=2 || t.shape[1]!=3 {return mesh3(f64_buf(0),indices)}
  return mesh3(tensor_matrix(t).data,indices)
}
fn bounds3(m:Mesh3) -> Bounds3 {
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
fn quad_indices(mut ids:i64_buf,p:int,a:int,b:int,c:int,d:int) -> int {
  if p<0 || p>len(ids)-6 {return 0}
  ids[p]=a;ids[p+1]=b;ids[p+2]=c
  ids[p+3]=a;ids[p+4]=c;ids[p+5]=d
  return 1
}
fn box3(size:Vec3) -> Mesh3 {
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
fn frame3(mut c:Canvas) -> Frame3 {
  if canvas_valid(c) && c.height<=33554432/c.width {
    mut depth=f64_buf(c.width*c.height)
    buf_fill(depth,2.0)
    return Frame3{color:c,depth:depth}
  } else {
    return Frame3{color:c,depth:f64_buf(0)}
  }
}
fn frame_valid(f:Frame3) -> int {
  return canvas_valid(f.color) && len(f.depth)==f.color.width*f.color.height
}
fn clear3(mut f:Frame3,color:int) -> int {
  if !frame_valid(f) || !clear(f.color,color) {return 0}
  buf_fill(f.depth,2.0)
  return 1
}
fn light3(toward:Vec3,ambient:float) -> Light3 {
  return Light3{toward:unit3(toward),ambient:clamp(ambient,0,1)}
}

// Two reusable scratch polygons per draw. Clipping a triangle against
// parallel near/far planes produces at most five points. Clip before divide.
fn clip_vertices3() -> Vec3[] {
  mut v=array(6,vec3(0,0,0))
  for i in irange(0,6) {v[i]=vec3(0,0,0)}
  return v
}
fn clip_plane3(src:Vec3[],n:int,mut dst:Vec3[],z:float,near:int) -> int {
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
fn smallest3(a:float,b:float,c:float) -> float {
  let ab=if a<b {a} else {b}
  return if ab<c {ab} else {c}
}
fn largest3(a:float,b:float,c:float) -> float {
  let ab=if a>b {a} else {b}
  return if ab>c {ab} else {c}
}
fn raster3(mut f:Frame3,a:Vec3,b:Vec3,c:Vec3,color:int) -> int {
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
  mut count=0
  for y in irange(ymin,ymax) {
    let dy=float(y)-c.y
    let start=y*width
    for x in irange(xmin,xmax) {
      let dx=float(x)-c.x
      let u=ux*dx+uy*dy
      let v=vx*dx+vy*dy
      if u>= -0.000000000001 && v>= -0.000000000001 && u+v<=1.000000000001 {
        let z=c.z+u*dz0+v*dz1
        let pos=start+x
        if z<depth[pos] {
          depth[pos]=clamp(z,0,1)
          u8_put_le(pixels,pos*4,4,color)
          count+=1
        }
      }
    }
  }
  return count
}
fn shade3(a:Vec3,b:Vec3,c:Vec3,toward:Vec3,ambient:float,color:int) -> int {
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
fn draw_mesh3_into(mut f:Frame3,camera:Camera3,m:Mesh3,t:Transform3,color:int,light:Light3,mut scratch:f64_buf) -> int {
  if !frame_valid(f) || !camera.valid || !t.valid || !mesh_valid(m) || ((color>>24)&255)!=255 {return 0}
  if !finite3(light.toward) || !(light.ambient>=0.0 && light.ambient<=1.0) {return 0}
  if scratch==m.positions || scratch==f.depth || m.positions==f.depth {return 0}
  let view=camera_transform3(camera)
  let model_view=compose3(view,t)
  if !transform_points3_into(model_view,m.positions,scratch) {return 0}
  let toward=transform_direction3(view,light.toward)
  mut a=clip_vertices3()
  mut b=clip_vertices3()
  if len(a)!=6 || len(b)!=6 {return 0}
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
fn draw_mesh3(mut f:Frame3,camera:Camera3,m:Mesh3,t:Transform3,color:int,light:Light3) -> int {
  mut tmp=f64_buf(len(m.positions))
  return draw_mesh3_into(f,camera,m,t,color,light,tmp)
}
