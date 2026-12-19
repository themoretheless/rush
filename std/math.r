//! Vector geometry (`Vec2`, `Vec3`, `Vec4`), scalar helpers, and dense row-major binary64 `Matrix` linear algebra.

// Geometry uses radians and binary64 coordinates. Vectors are immutable
// reference structs; each constructor and operation allocates a new Vec2/3/4.

/// # 2D Vector
///
/// Immutable 2D binary64 vector.
///
/// ## Fields
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
readonly struct Vec2 {pub x: float, pub y: float}

/// # 3D Vector
///
/// Immutable 3D binary64 vector.
///
/// ## Fields
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
/// - `z: float` — Z coordinate
readonly struct Vec3 {pub x: float, pub y: float, pub z: float}

/// # 4D Vector
///
/// Immutable 4D binary64 vector.
///
/// ## Fields
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
/// - `z: float` — Z coordinate
/// - `w: float` — W coordinate
readonly struct Vec4 {pub x: float, pub y: float, pub z: float, pub w: float}

/// Returns the mathematical constant pi (`3.141592653589793`).
///
/// ## Returns
/// - `float` — approximation of pi
pub fn pi() -> float {return 3.141592653589793}

/// Converts an angle from degrees to radians.
///
/// ## Params
/// - `degrees: float` — angle in degrees
///
/// ## Returns
/// - `float` — angle in radians
pub fn radians(degrees: float) -> float {return degrees*0.017453292519943295}

/// Converts an angle from radians to degrees.
///
/// ## Params
/// - `angle: float` — angle in radians
///
/// ## Returns
/// - `float` — angle in degrees
pub fn degrees(angle: float) -> float {return angle*57.29577951308232}

/// Clamps `x` to the inclusive range `[lo, hi]`.
///
/// ## Params
/// - `x: float` — input scalar
/// - `lo: float` — inclusive lower bound
/// - `hi: float` — inclusive upper bound
///
/// ## Returns
/// - `float` — clamped scalar value
pub fn clamp(x: float, lo: float, hi: float) -> float {
  if x<lo {return float(lo)}
  if x>hi {return float(hi)}
  return float(x)
}

/// Linearly interpolates between `a` and `b` at factor `t`.
///
/// ## Params
/// - `a: float` — start value (`t = 0`)
/// - `b: float` — end value (`t = 1`)
/// - `t: float` — interpolation factor
///
/// ## Returns
/// - `float` — interpolated value `(1 - t) * a + t * b`
pub fn lerp(a: float, b: float, t: float) -> float {return (1.0-t)*a+t*b}

/// Constructs a 2D vector `(x, y)`.
///
/// ## Params
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
///
/// ## Returns
/// - `Vec2` — newly allocated 2D vector
pub fn vec2(x: float, y: float) -> Vec2 {return Vec2{x:x,y:y}}

/// Constructs a 3D vector `(x, y, z)`.
///
/// ## Params
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
/// - `z: float` — Z coordinate
///
/// ## Returns
/// - `Vec3` — newly allocated 3D vector
pub fn vec3(x: float, y: float, z: float) -> Vec3 {return Vec3{x:x,y:y,z:z}}

/// Constructs a 4D vector `(x, y, z, w)`.
///
/// ## Params
/// - `x: float` — X coordinate
/// - `y: float` — Y coordinate
/// - `z: float` — Z coordinate
/// - `w: float` — W coordinate
///
/// ## Returns
/// - `Vec4` — newly allocated 4D vector
pub fn vec4(x: float, y: float, z: float, w: float) -> Vec4 {return Vec4{x:x,y:y,z:z,w:w}}

/// Returns the vector sum `a + b` in 2D.
///
/// ## Params
/// - `a: Vec2` — left operand
/// - `b: Vec2` — right operand
///
/// ## Returns
/// - `Vec2` — component-wise sum
pub fn add2(a: Vec2, b: Vec2) -> Vec2 {return vec2(a.x+b.x,a.y+b.y)}

/// Returns the vector difference `a - b` in 2D.
///
/// ## Params
/// - `a: Vec2` — minuend vector
/// - `b: Vec2` — subtrahend vector
///
/// ## Returns
/// - `Vec2` — component-wise difference
pub fn sub2(a: Vec2, b: Vec2) -> Vec2 {return vec2(a.x-b.x,a.y-b.y)}

/// Scales 2D vector `a` by scalar `k`.
///
/// ## Params
/// - `a: Vec2` — input vector
/// - `k: float` — scale multiplier
///
/// ## Returns
/// - `Vec2` — scaled vector
pub fn scale2(a: Vec2, k: float) -> Vec2 {return vec2(a.x*k,a.y*k)}

/// Returns the 2D dot product `a . b`.
///
/// ## Params
/// - `a: Vec2` — first vector
/// - `b: Vec2` — second vector
///
/// ## Returns
/// - `float` — scalar inner product
pub fn dot2(a: Vec2, b: Vec2) -> float {return a.x*b.x+a.y*b.y}

/// Returns the Euclidean length of 2D vector `v`.
///
/// ## Params
/// - `v: Vec2` — input vector
///
/// ## Returns
/// - `float` — Euclidean norm `sqrt(x^2 + y^2)`
pub fn length2(v: Vec2) -> float {return hypot(v.x,v.y)}

/// Returns unit-length direction of 2D vector `v`.
///
/// ## Params
/// - `v: Vec2` — input vector
///
/// ## Returns
/// - `Vec2` — normalized unit vector, or zero vector if `length2(v) == 0.0`
pub fn unit2(v: Vec2) -> Vec2 {
  let n=length2(v)
  if n==0.0 {return vec2(0,0)}
  return vec2(v.x/n,v.y/n)
}

/// Rotates 2D vector `v` counter-clockwise by `angle` radians.
///
/// ## Params
/// - `v: Vec2` — input vector
/// - `angle: float` — rotation angle in radians
///
/// ## Returns
/// - `Vec2` — rotated vector
pub fn rotate2(v: Vec2, angle: float) -> Vec2 {
  let c=cos(angle)
  let s=sin(angle)
  return vec2(v.x*c-v.y*s,v.x*s+v.y*c)
}

/// Returns the vector sum `a + b` in 3D.
///
/// ## Params
/// - `a: Vec3` — left operand
/// - `b: Vec3` — right operand
///
/// ## Returns
/// - `Vec3` — component-wise sum
pub fn add3(a: Vec3, b: Vec3) -> Vec3 {return vec3(a.x+b.x,a.y+b.y,a.z+b.z)}

/// Returns the vector difference `a - b` in 3D.
///
/// ## Params
/// - `a: Vec3` — minuend vector
/// - `b: Vec3` — subtrahend vector
///
/// ## Returns
/// - `Vec3` — component-wise difference
pub fn sub3(a: Vec3, b: Vec3) -> Vec3 {return vec3(a.x-b.x,a.y-b.y,a.z-b.z)}

/// Scales 3D vector `a` by scalar `k`.
///
/// ## Params
/// - `a: Vec3` — input vector
/// - `k: float` — scale multiplier
///
/// ## Returns
/// - `Vec3` — scaled vector
pub fn scale3(a: Vec3, k: float) -> Vec3 {return vec3(a.x*k,a.y*k,a.z*k)}

/// Returns the 3D dot product `a . b`.
///
/// ## Params
/// - `a: Vec3` — first vector
/// - `b: Vec3` — second vector
///
/// ## Returns
/// - `float` — scalar inner product
pub fn dot3(a: Vec3, b: Vec3) -> float {return a.x*b.x+a.y*b.y+a.z*b.z}

/// Returns the Euclidean length of 3D vector `v`.
///
/// ## Params
/// - `v: Vec3` — input vector
///
/// ## Returns
/// - `float` — Euclidean norm `sqrt(x^2 + y^2 + z^2)`
pub fn length3(v: Vec3) -> float {return hypot(hypot(v.x,v.y),v.z)}

/// Returns unit-length direction of 3D vector `v`.
///
/// ## Params
/// - `v: Vec3` — input vector
///
/// ## Returns
/// - `Vec3` — normalized unit vector, or zero vector if `length3(v) == 0.0`
pub fn unit3(v: Vec3) -> Vec3 {
  let n=length3(v)
  if n==0.0 {return vec3(0,0,0)}
  return vec3(v.x/n,v.y/n,v.z/n)
}

/// Returns the 3D right-handed cross product `a x b`.
///
/// ## Params
/// - `a: Vec3` — left vector
/// - `b: Vec3` — right vector
///
/// ## Returns
/// - `Vec3` — vector orthogonal to `a` and `b`
pub fn cross(a: Vec3, b: Vec3) -> Vec3 {
  return vec3(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
}

// Dense row-major f64. matrix() borrows the supplied buffer. Shape errors
// produce an invalid matrix or empty result, never a truncated product.

/// # Dense Row-Major Matrix (`Matrix`)
///
/// Dense row-major binary64 matrix borrowing its backing `data` buffer.
///
/// ## Fields
/// - `rows: int` — number of matrix rows (`<= 0` indicates invalid matrix)
/// - `cols: int` — number of matrix columns
/// - `data: f64_buf` — row-major backing buffer of length `rows * cols`
readonly struct Matrix {pub rows: int, pub cols: int, pub data: f64_buf}

/// Checks whether matrix dimensions are positive and `len(m.data) == rows * cols`.
///
/// ## Params
/// - `m: Matrix` — candidate matrix
///
/// ## Returns
/// - `int` — `1` if valid, `0` otherwise
pub fn matrix_valid(m: Matrix) -> int {
  return m.rows>0 && m.cols>0 && m.rows<=33554432/m.cols && len(m.data)==m.rows*m.cols
}

/// Wraps `data` as a `rows x cols` row-major `Matrix`.
///
/// ## Params
/// - `rows: int` — row count (`>= 1`)
/// - `cols: int` — column count (`>= 1`)
/// - `data: f64_buf` — backing buffer of length `rows * cols`
///
/// ## Returns
/// - `Matrix` — validated matrix view
///
/// ## Errors
/// - `Matrix { rows: 0, cols: 0, ... }` — dimension overflow or buffer length mismatch
pub fn matrix(rows: int, cols: int, mut data: f64_buf) -> Matrix {
  mut m=Matrix{rows:rows,cols:cols,data:data}
  if !matrix_valid(m) {return Matrix{rows:0,cols:0,data:f64_buf(0)}}
  return m
}

/// Multiplies matrix `m` by vector `v` into non-aliasing buffer `out`.
///
/// ## Params
/// - `m: Matrix` — `R x C` matrix
/// - `v: f64_buf` — input vector of length `C`
/// - `out: f64_buf` — destination vector of length `R` (must not alias `v` or `m.data`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid matrix, length mismatch, or buffer aliasing
pub fn matvec_into(m: Matrix, v: f64_buf, mut out: f64_buf) -> int {
  if !matrix_valid(m) || len(v)!=m.cols || len(out)!=m.rows || out==v || out==m.data {return 0}
  for i in irange(0,m.rows) {
    mut sum=0.0
    let start=i*m.cols
    for j in irange(0,m.cols) {sum+=m.data[start+j]*v[j]}
    out[i]=sum
  }
  return 1
}

/// Allocates and returns the matrix-vector product `m * v`.
///
/// ## Params
/// - `m: Matrix` — `R x C` matrix
/// - `v: f64_buf` — input vector of length `C`
///
/// ## Returns
/// - `f64_buf` — result vector of length `R`
///
/// ## Errors
/// - `f64_buf(0)` — invalid matrix or length mismatch
pub fn matvec(m: Matrix, v: f64_buf) -> f64_buf {
  if !matrix_valid(m) || len(v)!=m.cols {return f64_buf(0)}
  mut result=f64_buf(m.rows)
  if len(result)!=m.rows {return f64_buf(0)}
  for i in irange(0,m.rows) {
    mut sum=0.0
    let start=i*m.cols
    for j in irange(0,m.cols) {sum+=m.data[start+j]*v[j]}
    result[i]=sum
  }
  return result
}

/// Computes matrix product `a * b` into non-aliasing `out`.
///
/// ## Params
/// - `a: Matrix` — `M x K` left factor
/// - `b: Matrix` — `K x N` right factor
/// - `out: Matrix` — `M x N` destination matrix (must not alias `a.data` or `b.data`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid matrices, incompatible dimensions, or buffer aliasing
pub fn matmul_into(a: Matrix, b: Matrix, mut out: Matrix) -> int {
  if !matrix_valid(a) || !matrix_valid(b) || !matrix_valid(out) ||
     a.cols!=b.rows || out.rows!=a.rows || out.cols!=b.cols ||
     out.data==a.data || out.data==b.data {return 0}
  return f64_matmul(a.data,b.data,out.data,a.rows,a.cols,b.cols)
}

/// Allocates and returns the matrix product `a * b`.
///
/// ## Params
/// - `a: Matrix` — `M x K` left factor
/// - `b: Matrix` — `K x N` right factor
///
/// ## Returns
/// - `Matrix` — `M x N` product matrix
///
/// ## Errors
/// - `Matrix { rows: 0, cols: 0, ... }` — invalid dimensions or multiplication overflow
pub fn matmul(a: Matrix, b: Matrix) -> Matrix {
  if !matrix_valid(a) || !matrix_valid(b) || a.cols!=b.rows || a.rows>33554432/b.cols {
    return Matrix{rows:0,cols:0,data:f64_buf(0)}
  }
  mut buf=f64_buf(a.rows*b.cols)
  if len(buf)!=a.rows*b.cols || !f64_matmul(a.data,b.data,buf,a.rows,a.cols,b.cols) {
    return Matrix{rows:0,cols:0,data:f64_buf(0)}
  }
  return Matrix{rows:a.rows,cols:b.cols,data:buf}
}

/// Allocates and returns the transpose of matrix `a`.
///
/// ## Params
/// - `a: Matrix` — `R x C` input matrix
///
/// ## Returns
/// - `Matrix` — `C x R` transposed matrix
///
/// ## Errors
/// - `Matrix { rows: 0, cols: 0, ... }` — invalid input matrix
pub fn transpose(a: Matrix) -> Matrix {
  if !matrix_valid(a) {return Matrix{rows:0,cols:0,data:f64_buf(0)}}
  let rows=a.rows
  let cols=a.cols
  mut buf=f64_buf(rows*cols)
  if len(buf)!=rows*cols {return Matrix{rows:0,cols:0,data:f64_buf(0)}}
  if rows>=32 && cols>=32 {
    mut ii=0
    while ii<rows {
      mut iend=ii+16
      if iend>rows {iend=rows}
      mut jj=0
      while jj<cols {
        mut jend=jj+16
        if jend>cols {jend=cols}
        for i in irange(ii,iend) {
          let srow=i*cols
          for j in irange(jj,jend) {buf[j*rows+i]=a.data[srow+j]}
        }
        jj+=16
      }
      ii+=16
    }
  } else {
    for i in irange(0,rows) {
      let srow=i*cols
      for j in irange(0,cols) {buf[j*rows+i]=a.data[srow+j]}
    }
  }
  return Matrix{rows:cols,cols:rows,data:buf}
}

/// Solves square linear system `a * x = b` via Gaussian elimination with partial pivoting.
///
/// ## Params
/// - `a: Matrix` — `N x N` non-singular coefficient matrix
/// - `b: f64_buf` — right-hand side vector of length `N`
///
/// ## Returns
/// - `f64_buf` — solution vector `x` of length `N`
///
/// ## Errors
/// - `f64_buf(0)` — non-square/invalid matrix, singular pivot, or non-finite value
pub fn solve(a: Matrix, b: f64_buf) -> f64_buf {
  if !matrix_valid(a) || a.rows!=a.cols || len(b)!=a.rows {return f64_buf(0)}
  let n=a.rows
  mut u=f64_buf(n*n)
  mut rhs=f64_buf(n)
  if len(u)!=n*n || len(rhs)!=n || buf_copy(u,0,a.data,0,n*n)!=n*n || buf_copy(rhs,0,b,0,n)!=n {
    return f64_buf(0)
  }
  for k in irange(0,n) {
    let row_k=k*n
    mut pivot=k
    mut best=abs(u[row_k+k])
    for i in irange(k+1,n) {
      let v=abs(u[i*n+k])
      if v>best {best=v;pivot=i}
    }
    if !finite(best) || best<=0.000000000000001 {return f64_buf(0)}
    if pivot!=k {
      let row_p=pivot*n
      for j in irange(k,n) {
        let tmp=u[row_k+j]
        u[row_k+j]=u[row_p+j]
        u[row_p+j]=tmp
      }
      let t=rhs[k]
      rhs[k]=rhs[pivot]
      rhs[pivot]=t
    }
    let diag=u[row_k+k]
    for i in irange(k+1,n) {
      let row_i=i*n
      let factor=u[row_i+k]/diag
      for j in irange(k+1,n) {u[row_i+j]-=factor*u[row_k+j]}
      rhs[i]-=factor*rhs[k]
    }
  }
  mut i=n
  while i {
    i-=1
    let row_i=i*n
    mut sum=rhs[i]
    for j in irange(i+1,n) {sum-=u[row_i+j]*rhs[j]}
    let val=sum/u[row_i+i]
    if !finite(val) {return f64_buf(0)}
    rhs[i]=val
  }
  return rhs
}

/// Checks whether scalar `x` is finite (neither `NaN` nor `+/-infinity`).
///
/// ## Params
/// - `x: float` — floating-point scalar
///
/// ## Returns
/// - `int` — `1` if finite, `0` otherwise
pub fn finite(x: float) -> int {return x-x==0.0}

/// Vector methods on `Vec2`.
impl Vec2 {
    /// Returns the 2D dot product between `self` and `b`.
    ///
    /// ## Params
    /// - `self: Vec2` — left vector
    /// - `b: Vec2` — right vector
    ///
    /// ## Returns
    /// - `float` — scalar dot product
    fn dot(self, b: Vec2) -> float { return dot2(self, b) }

    /// Returns the Euclidean length of `self`.
    ///
    /// ## Params
    /// - `self: Vec2` — target vector
    ///
    /// ## Returns
    /// - `float` — Euclidean norm
    fn length(self) -> float { return length2(self) }

    /// Returns the unit vector along `self` (or zero vector if zero length).
    ///
    /// ## Params
    /// - `self: Vec2` — target vector
    ///
    /// ## Returns
    /// - `Vec2` — normalized vector
    fn normalize(self) -> Vec2 { return unit2(self) }

    /// Scales `self` by scalar factor `s`.
    ///
    /// ## Params
    /// - `self: Vec2` — target vector
    /// - `s: float` — scale factor
    ///
    /// ## Returns
    /// - `Vec2` — scaled vector
    fn scale(self, s: float) -> Vec2 { return scale2(self, s) }

    /// Rotates `self` counter-clockwise by `angle` radians.
    ///
    /// ## Params
    /// - `self: Vec2` — target vector
    /// - `angle: float` — rotation angle in radians
    ///
    /// ## Returns
    /// - `Vec2` — rotated vector
    fn rotate(self, angle: float) -> Vec2 { return rotate2(self, angle) }
}

/// Vector methods on `Vec3`.
impl Vec3 {
    /// Returns the 3D dot product between `self` and `b`.
    ///
    /// ## Params
    /// - `self: Vec3` — left vector
    /// - `b: Vec3` — right vector
    ///
    /// ## Returns
    /// - `float` — scalar dot product
    fn dot(self, b: Vec3) -> float { return dot3(self, b) }

    /// Returns the 3D cross product `self x b`.
    ///
    /// ## Params
    /// - `self: Vec3` — left vector
    /// - `b: Vec3` — right vector
    ///
    /// ## Returns
    /// - `Vec3` — orthogonal cross product
    fn cross(self, b: Vec3) -> Vec3 { return cross(self, b) }

    /// Returns the Euclidean length of `self`.
    ///
    /// ## Params
    /// - `self: Vec3` — target vector
    ///
    /// ## Returns
    /// - `float` — Euclidean norm
    fn length(self) -> float { return length3(self) }

    /// Returns the unit vector along `self` (or zero vector if zero length).
    ///
    /// ## Params
    /// - `self: Vec3` — target vector
    ///
    /// ## Returns
    /// - `Vec3` — normalized vector
    fn normalize(self) -> Vec3 { return unit3(self) }

    /// Scales `self` by scalar factor `s`.
    ///
    /// ## Params
    /// - `self: Vec3` — target vector
    /// - `s: float` — scale factor
    ///
    /// ## Returns
    /// - `Vec3` — scaled vector
    fn scale(self, s: float) -> Vec3 { return scale3(self, s) }
}

/// Vector methods on `Vec4`.
impl Vec4 {
    /// Returns the 4D dot product between `self` and `b`.
    ///
    /// ## Params
    /// - `self: Vec4` — left vector
    /// - `b: Vec4` — right vector
    ///
    /// ## Returns
    /// - `float` — scalar dot product
    fn dot(self, b: Vec4) -> float { return self.x * b.x + self.y * b.y + self.z * b.z + self.w * b.w }

    /// Returns the Euclidean length of `self`.
    ///
    /// ## Params
    /// - `self: Vec4` — target vector
    ///
    /// ## Returns
    /// - `float` — Euclidean norm
    fn length(self) -> float { return hypot(hypot(self.x, self.y), hypot(self.z, self.w)) }

    /// Returns the unit vector along `self` (or zero vector if zero length).
    ///
    /// ## Params
    /// - `self: Vec4` — target vector
    ///
    /// ## Returns
    /// - `Vec4` — normalized vector
    fn normalize(self) -> Vec4 {
        let n = self.length()
        if n == 0.0 { return vec4(0.0, 0.0, 0.0, 0.0) }
        return vec4(self.x / n, self.y / n, self.z / n, self.w / n)
    }

    /// Scales `self` by scalar factor `s`.
    ///
    /// ## Params
    /// - `self: Vec4` — target vector
    /// - `s: float` — scale factor
    ///
    /// ## Returns
    /// - `Vec4` — scaled vector
    fn scale(self, s: float) -> Vec4 { return vec4(self.x * s, self.y * s, self.z * s, self.w * s) }
}

// ===========================================================================
// Integer & Floating-Point Numeric Utilities (#265)
// ===========================================================================

/// Returns the smaller of two 64-bit integers.
///
/// ## Params
/// - `a: int` — first value
/// - `b: int` — second value
///
/// ## Returns
/// - `int` — minimum of `a` and `b`
pub fn min_i64(a: int, b: int) -> int {
    if a < b { return a }
    return b
}

/// Returns the larger of two 64-bit integers.
///
/// ## Params
/// - `a: int` — first value
/// - `b: int` — second value
///
/// ## Returns
/// - `int` — maximum of `a` and `b`
pub fn max_i64(a: int, b: int) -> int {
    if a > b { return a }
    return b
}

/// Returns the absolute value of `x`.
///
/// ## Params
/// - `x: int` — input integer
///
/// ## Returns
/// - `int` — non-negative magnitude (wraps at `INT64_MIN`)
pub fn abs_i64(x: int) -> int {
    if x < 0 { return 0 - x }
    return x
}

/// Clamps integer `x` to the inclusive range `[lo, hi]`.
///
/// ## Params
/// - `x: int` — input integer
/// - `lo: int` — lower bound
/// - `hi: int` — upper bound
///
/// ## Returns
/// - `int` — clamped integer
pub fn clamp_i64(x: int, lo: int, hi: int) -> int {
    if x < lo { return lo }
    if x > hi { return hi }
    return x
}

/// Computes the greatest common divisor of `a0` and `b0`.
///
/// ## Params
/// - `a0: int` — first integer
/// - `b0: int` — second integer
///
/// ## Returns
/// - `int` — non-negative GCD
pub fn gcd(a0: int, b0: int) -> int {
    mut a = a0
    mut b = b0
    if a == (1 << 63) && b == -1 { return 1 }
    if b == (1 << 63) && a == -1 { return 1 }
    while b != 0 {
        let t = a % b
        a = b
        b = t
    }
    if a == (1 << 63) { return 9223372036854775807 }
    return abs_i64(a)
}

/// Computes the least common multiple of `a` and `b` (0 if either is 0).
///
/// ## Params
/// - `a: int` — first integer
/// - `b: int` — second integer
///
/// ## Returns
/// - `int` — non-negative LCM
pub fn lcm(a: int, b: int) -> int {
    if a == 0 || b == 0 { return 0 }
    return abs_i64((a / gcd(a, b)) * b)
}

/// Returns `1` if `x` is a positive power of two, else `0`.
///
/// ## Params
/// - `x: int` — integer to test
///
/// ## Returns
/// - `int` — `1` if power of two, `0` otherwise
pub fn is_pow2(x: int) -> int {
    if x > 0 && (x & (x - 1)) == 0 { return 1 }
    return 0
}

/// Returns the smallest power of two greater than or equal to `x` (minimum 1).
///
/// ## Params
/// - `x: int` — lower bound
///
/// ## Returns
/// - `int` — power of two `>= x`
pub fn next_pow2(x: int) -> int {
    if x <= 1 { return 1 }
    mut p = 1
    while p < x {
        if p > 4611686018427387903 { return p }
        p = p * 2
    }
    return p
}

/// Returns normalized interpolation parameter `t` such that `lerp(a, b, t) == v`.
///
/// ## Params
/// - `a: float` — start value
/// - `b: float` — end value
/// - `v: float` — sample value
///
/// ## Returns
/// - `float` — parameter `t` (returns `0.0` when `a == b`)
pub fn inverse_lerp(a: float, b: float, v: float) -> float {
    let d = b - a
    if d == 0.0 { return 0.0 }
    return (v - a) / d
}

/// Evaluates cubic Hermite smoothstep interpolation on `[edge0, edge1]`.
///
/// ## Params
/// - `edge0: float` — lower edge
/// - `edge1: float` — upper edge
/// - `x: float` — input scalar
///
/// ## Returns
/// - `float` — smoothed value in `[0.0, 1.0]`
pub fn smoothstep(edge0: float, edge1: float, x: float) -> float {
    let t = clamp(inverse_lerp(edge0, edge1, x), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)
}

/// Returns `1` if `|a - b| <= eps`, else `0`.
///
/// ## Params
/// - `a: float` — first value
/// - `b: float` — second value
/// - `eps: float` — absolute tolerance
///
/// ## Returns
/// - `int` — `1` if within tolerance, `0` otherwise
pub fn approx_eq(a: float, b: float, eps: float) -> int {
    let d = a - b
    if d < 0.0 {
        if (0.0 - d) <= eps { return 1 }
        return 0
    }
    if d <= eps { return 1 }
    return 0
}

/// Returns `1` if `x` is NaN, else `0`.
///
/// ## Params
/// - `x: float` — value to test
///
/// ## Returns
/// - `int` — `1` if NaN, `0` otherwise
pub fn is_nan(x: float) -> int {
    if x != x { return 1 }
    return 0
}

/// Returns `1` if `x` is positive or negative infinity, else `0`.
///
/// ## Params
/// - `x: float` — value to test
///
/// ## Returns
/// - `int` — `1` if infinite, `0` otherwise
pub fn is_inf(x: float) -> int {
    if x == x && finite(x) == 0 { return 1 }
    return 0
}
