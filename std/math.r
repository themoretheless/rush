// Geometry uses radians and binary64 coordinates. Vectors are immutable
// reference structs; each constructor and operation allocates a new Vec2/3/4.
readonly struct Vec2 {x:float,y:float}
readonly struct Vec3 {x:float,y:float,z:float}
readonly struct Vec4 {x:float,y:float,z:float,w:float}

fn pi() -> float {return 3.141592653589793}
fn radians(degrees:float) -> float {return degrees*0.017453292519943295}
fn degrees(angle:float) -> float {return angle*57.29577951308232}
fn clamp(x:float,lo:float,hi:float) -> float {
  if x<lo {return float(lo)}
  if x>hi {return float(hi)}
  return float(x)
}
fn lerp(a:float,b:float,t:float) -> float {return (1.0-t)*a+t*b}

fn vec2(x:float,y:float) -> Vec2 {return Vec2{x:x,y:y}}
fn vec3(x:float,y:float,z:float) -> Vec3 {return Vec3{x:x,y:y,z:z}}
fn vec4(x:float,y:float,z:float,w:float) -> Vec4 {return Vec4{x:x,y:y,z:z,w:w}}
fn add2(a:Vec2,b:Vec2) -> Vec2 {return vec2(a.x+b.x,a.y+b.y)}
fn sub2(a:Vec2,b:Vec2) -> Vec2 {return vec2(a.x-b.x,a.y-b.y)}
fn scale2(a:Vec2,k:float) -> Vec2 {return vec2(a.x*k,a.y*k)}
fn dot2(a:Vec2,b:Vec2) -> float {return a.x*b.x+a.y*b.y}
fn length2(v:Vec2) -> float {return hypot(v.x,v.y)}
fn unit2(v:Vec2) -> Vec2 {
  let n=length2(v)
  if n==0.0 {return vec2(0,0)}
  return vec2(v.x/n,v.y/n)
}
fn rotate2(v:Vec2,angle:float) -> Vec2 {
  let c=cos(angle)
  let s=sin(angle)
  return vec2(v.x*c-v.y*s,v.x*s+v.y*c)
}
fn add3(a:Vec3,b:Vec3) -> Vec3 {return vec3(a.x+b.x,a.y+b.y,a.z+b.z)}
fn sub3(a:Vec3,b:Vec3) -> Vec3 {return vec3(a.x-b.x,a.y-b.y,a.z-b.z)}
fn scale3(a:Vec3,k:float) -> Vec3 {return vec3(a.x*k,a.y*k,a.z*k)}
fn dot3(a:Vec3,b:Vec3) -> float {return a.x*b.x+a.y*b.y+a.z*b.z}
fn length3(v:Vec3) -> float {return hypot(hypot(v.x,v.y),v.z)}
fn unit3(v:Vec3) -> Vec3 {
  let n=length3(v)
  if n==0.0 {return vec3(0,0,0)}
  return vec3(v.x/n,v.y/n,v.z/n)
}
fn cross(a:Vec3,b:Vec3) -> Vec3 {
  return vec3(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
}

// Dense row-major f64. matrix() borrows the supplied buffer. Shape errors
// produce an invalid matrix or empty result, never a truncated product.
readonly struct Matrix {rows:int,cols:int,data:f64_buf}
fn matrix_valid(m:Matrix) -> int {
  return m.rows>0 && m.cols>0 && m.rows<=33554432/m.cols && len(m.data)==m.rows*m.cols
}
fn matrix(rows:int,cols:int,mut data:f64_buf) -> Matrix {
  mut m=Matrix{rows:rows,cols:cols,data:data}
  if !matrix_valid(m) {return Matrix{rows:0,cols:0,data:f64_buf(0)}}
  return m
}
fn matvec_into(m:Matrix,v:f64_buf,mut out:f64_buf) -> int {
  if !matrix_valid(m) || len(v)!=m.cols || len(out)!=m.rows || out==v || out==m.data {return 0}
  for i in irange(0,m.rows) {
    mut sum=0.0
    let start=i*m.cols
    for j in irange(0,m.cols) {sum+=m.data[start+j]*v[j]}
    out[i]=sum
  }
  return 1
}
fn matvec(m:Matrix,v:f64_buf) -> f64_buf {
  if !matrix_valid(m) || len(v)!=m.cols {return f64_buf(0)}
  mut result=f64_buf(m.rows)
  if !matvec_into(m,v,result) {return f64_buf(0)}
  return result
}
fn matmul_into(a:Matrix,b:Matrix,mut out:Matrix) -> int {
  if !matrix_valid(a) || !matrix_valid(b) || !matrix_valid(out) ||
     a.cols!=b.rows || out.rows!=a.rows || out.cols!=b.cols ||
     out.data==a.data || out.data==b.data {return 0}
  return f64_matmul(a.data,b.data,out.data,a.rows,a.cols,b.cols)
}
fn matmul(a:Matrix,b:Matrix) -> Matrix {
  if !matrix_valid(a) || !matrix_valid(b) || a.cols!=b.rows || a.rows>33554432/b.cols {
    return matrix(0,0,f64_buf(0))
  }
  mut out=matrix(a.rows,b.cols,f64_buf(a.rows*b.cols))
  if !matmul_into(a,b,out) {return matrix(0,0,f64_buf(0))}
  return out
}
fn transpose(a:Matrix) -> Matrix {
  if !matrix_valid(a) {return matrix(0,0,f64_buf(0))}
  mut out=matrix(a.cols,a.rows,f64_buf(len(a.data)))
  if !matrix_valid(out) {return out}
  for i in irange(0,a.rows) {
    for j in irange(0,a.cols) {out.data[j*a.rows+i]=a.data[i*a.cols+j]}
  }
  return out
}
fn solve(a:Matrix,b:f64_buf) -> f64_buf {
  if !matrix_valid(a) || a.rows!=a.cols || len(b)!=a.rows {return f64_buf(0)}
  let n=a.rows
  mut u=f64_buf(n*n)
  mut rhs=f64_buf(n)
  if len(u)!=n*n || len(rhs)!=n || buf_copy(u,0,a.data,0,n*n)!=n*n || buf_copy(rhs,0,b,0,n)!=n {
    return f64_buf(0)
  }
  for k in irange(0,n) {
    mut pivot=k
    mut best=abs(u[k*n+k])
    for i in irange(k+1,n) {
      let v=abs(u[i*n+k])
      if v>best {best=v;pivot=i}
    }
    if !finite(best) || best<=0.000000000000001 {return f64_buf(0)}
    if pivot!=k {
      for j in irange(k,n) {
        let tmp=u[k*n+j]
        u[k*n+j]=u[pivot*n+j]
        u[pivot*n+j]=tmp
      }
      let t=rhs[k]
      rhs[k]=rhs[pivot]
      rhs[pivot]=t
    }
    let diag=u[k*n+k]
    for i in irange(k+1,n) {
      let factor=u[i*n+k]/diag
      u[i*n+k]=0.0
      for j in irange(k+1,n) {u[i*n+j]-=factor*u[k*n+j]}
      rhs[i]-=factor*rhs[k]
    }
  }
  mut x=f64_buf(n)
  if len(x)!=n {return f64_buf(0)}
  mut i=n
  while i {
    i-=1
    mut sum=rhs[i]
    for j in irange(i+1,n) {sum-=u[i*n+j]*x[j]}
    let val=sum/u[i*n+i]
    if !finite(val) {return f64_buf(0)}
    x[i]=val
  }
  return x
}
fn finite(x:float) -> int {return x-x==0.0}
