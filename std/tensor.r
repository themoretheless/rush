//! Strided multi-dimensional binary64 `Tensor` views and zero-copy shape transformations.

// Positive-rank f64 views. Indices, offsets and strides count elements.
// Construction copies the shape and borrows data. Only pack_tensor copies it.

/// # Strided Tensor (`Tensor`)
///
/// Strided multi-dimensional view (rank 1..8) over a borrowed `f64_buf`.
///
/// ## Fields
/// - `data: f64_buf` — underlying element storage
/// - `shape: i64_buf` — extent along each axis
/// - `stride: i64_buf` — signed element stride along each axis
/// - `offset: int` — starting element offset inside `data`
/// - `count: int` — total number of addressable elements (`0` indicates invalid tensor)
readonly struct Tensor {pub data: f64_buf, pub shape: i64_buf, pub stride: i64_buf, pub offset: int, pub count: int}

/// Returns an empty invalid `Tensor` sentinel (`count == 0`).
///
/// ## Returns
/// - `Tensor` — zero-count sentinel tensor
pub fn invalid_tensor() -> Tensor {
  return Tensor{data:f64_buf(0),shape:i64_buf(0),stride:i64_buf(0),offset:0,count:0}
}

/// Validates a tensor `shape` (rank 1..8) and computes total element count.
///
/// ## Params
/// - `shape: i64_buf` — axis extents
///
/// ## Returns
/// - `int` — product of dimensions
///
/// ## Errors
/// - `0` — rank is `0` or `> 8`, non-positive axis size, or element count overflow
pub fn shape_count(shape: i64_buf) -> int {
  if !len(shape) || len(shape)>8 {return 0}
  mut n=1
  for i in irange(0,len(shape)) {
    let d=shape[i]
    if d<1 || d>33554432/n {return 0}
    n*=d
  }
  return n
}

/// Validates `t`'s shape, signed strides, offset, and backing buffer bounds.
///
/// ## Params
/// - `t: Tensor` — candidate tensor view
///
/// ## Returns
/// - `int` — `1` if all bounds and invariants hold, `0` otherwise
pub fn tensor_valid(t: Tensor) -> int {
  let n=shape_count(t.shape)
  if !n || t.count!=n || len(t.shape)!=len(t.stride) || t.offset<0 || t.offset>=len(t.data) {return 0}
  mut hi=len(t.data)-t.offset-1
  mut lo=t.offset
  for i in irange(0,len(t.shape)) {
    let step=t.stride[i]
    if !step || step>33554432 || step< -33554432 {return 0}
    let span=t.shape[i]-1
    if step>0 {
      if span>hi/step {return 0}
      hi-=step*span
    } else {
      let mag= -step
      if span>lo/mag {return 0}
      lo-=mag*span
    }
  }
  return 1
}

/// Creates a row-major `Tensor` view borrowing `data` at element `offset`.
///
/// ## Params
/// - `data: f64_buf` — backing element buffer
/// - `shape: i64_buf` — target axis extents (copied)
/// - `offset: int` — starting element index inside `data`
///
/// ## Returns
/// - `Tensor` — strided row-major view
///
/// ## Errors
/// - `invalid_tensor()` — invalid shape or insufficient buffer tail from `offset`
pub fn tensor_view(mut data: f64_buf, shape: i64_buf, offset: int) -> Tensor {
  let n=shape_count(shape)
  if !n || offset<0 || offset>len(data)-n {return invalid_tensor()}
  let rank=len(shape)
  mut dims=i64_buf(rank)
  mut strides=i64_buf(rank)
  if len(strides)!=rank || buf_copy(dims,0,shape,0,rank)!=rank {return invalid_tensor()}
  mut size=1
  mut i=rank
  while i {
    i-=1
    strides[i]=size
    size*=dims[i]
  }
  return Tensor{data:data,shape:dims,stride:strides,offset:offset,count:n}
}

/// Wraps an entire `f64_buf` `data` as a contiguous `Tensor` with matching `shape`.
///
/// ## Params
/// - `data: f64_buf` — backing element buffer (`len(data) == shape_count(shape)`)
/// - `shape: i64_buf` — axis extents
///
/// ## Returns
/// - `Tensor` — contiguous tensor view
///
/// ## Errors
/// - `invalid_tensor()` — shape invalid or buffer length mismatch
pub fn tensor(mut data: f64_buf, shape: i64_buf) -> Tensor {
  if len(data)!=shape_count(shape) {return invalid_tensor()}
  return tensor_view(data,shape,0)
}

/// Convenience constructor for a 2D `a x b` tensor borrowing `data`.
///
/// ## Params
/// - `data: f64_buf` — backing buffer of length `a * b`
/// - `a: int` — outer extent
/// - `b: int` — inner extent
///
/// ## Returns
/// - `Tensor` — rank-2 tensor view (or `invalid_tensor()` on mismatch)
pub fn tensor2(mut data: f64_buf, a: int, b: int) -> Tensor {
  mut shape=i64_buf(2)
  shape[0]=a;shape[1]=b
  return tensor(data,shape)
}

/// Convenience constructor for a 3D `a x b x c` tensor borrowing `data`.
///
/// ## Params
/// - `data: f64_buf` — backing buffer of length `a * b * c`
/// - `a: int` — axis 0 extent
/// - `b: int` — axis 1 extent
/// - `c: int` — axis 2 extent
///
/// ## Returns
/// - `Tensor` — rank-3 tensor view (or `invalid_tensor()` on mismatch)
pub fn tensor3(mut data: f64_buf, a: int, b: int, c: int) -> Tensor {
  mut shape=i64_buf(3)
  shape[0]=a;shape[1]=b;shape[2]=c
  return tensor(data,shape)
}

/// Convenience constructor for a 4D `a x b x c x d` tensor borrowing `data`.
///
/// ## Params
/// - `data: f64_buf` — backing buffer of length `a * b * c * d`
/// - `a: int` — axis 0 extent
/// - `b: int` — axis 1 extent
/// - `c: int` — axis 2 extent
/// - `d: int` — axis 3 extent
///
/// ## Returns
/// - `Tensor` — rank-4 tensor view (or `invalid_tensor()` on mismatch)
pub fn tensor4(mut data: f64_buf, a: int, b: int, c: int, d: int) -> Tensor {
  mut shape=i64_buf(4)
  shape[0]=a;shape[1]=b;shape[2]=c;shape[3]=d
  return tensor(data,shape)
}

/// Computes linear buffer offset into `t.data` for multi-dimensional `indices`.
///
/// ## Params
/// - `t: Tensor` — target tensor
/// - `indices: i64_buf` — coordinate tuple with length matching `len(t.shape)`
///
/// ## Returns
/// - `int` — element offset in `t.data`
///
/// ## Errors
/// - `-1` — invalid tensor, wrong rank, or out-of-bounds index
pub fn tensor_offset(t: Tensor, indices: i64_buf) -> int {
  if !tensor_valid(t) || len(indices)!=len(t.shape) {return -1}
  mut pos=t.offset
  for i in irange(0,len(indices)) {
    let k=indices[i]
    if k<0 || k>=t.shape[i] {return -1}
    pos+=k*t.stride[i]
  }
  return pos
}

/// Checks whether `t` has standard dense row-major strides.
///
/// ## Params
/// - `t: Tensor` — target tensor
///
/// ## Returns
/// - `int` — `1` if valid and row-major contiguous, `0` otherwise
pub fn is_contiguous(t: Tensor) -> int {
  if !tensor_valid(t) {return 0}
  mut n=1
  mut i=len(t.shape)
  while i {
    i-=1
    if t.shape[i]!=1 && t.stride[i]!=n {return 0}
    n*=t.shape[i]
  }
  return 1
}

/// Returns a zero-copy view of contiguous tensor `t` with a new `shape`.
///
/// ## Params
/// - `t: Tensor` — contiguous source tensor
/// - `shape: i64_buf` — target shape with equal total element count
///
/// ## Returns
/// - `Tensor` — reshaped view sharing `t.data`
///
/// ## Errors
/// - `invalid_tensor()` — non-contiguous source or mismatched element count
pub fn reshape(mut t: Tensor, shape: i64_buf) -> Tensor {
  if !is_contiguous(t) || shape_count(shape)!=t.count {return invalid_tensor()}
  return tensor_view(t.data,shape,t.offset)
}

/// Clones `t`'s shape and stride metadata while sharing the underlying `data` buffer.
///
/// ## Params
/// - `t: Tensor` — valid source tensor
///
/// ## Returns
/// - `Tensor` — independent view descriptor sharing `t.data`
///
/// ## Errors
/// - `invalid_tensor()` — invalid source tensor
pub fn copy_layout(mut t: Tensor) -> Tensor {
  if !tensor_valid(t) {return invalid_tensor()}
  let n=len(t.shape)
  mut dims=i64_buf(n)
  mut strides=i64_buf(n)
  if len(dims)!=n || len(strides)!=n || buf_copy(dims,0,t.shape,0,n)!=n || buf_copy(strides,0,t.stride,0,n)!=n {return invalid_tensor()}
  return Tensor{data:t.data,shape:dims,stride:strides,offset:t.offset,count:t.count}
}

/// Returns a zero-copy transposed view with axes `a` and `b` swapped.
///
/// ## Params
/// - `t: Tensor` — source tensor
/// - `a: int` — first axis index
/// - `b: int` — second axis index
///
/// ## Returns
/// - `Tensor` — view with swapped shapes and strides
///
/// ## Errors
/// - `invalid_tensor()` — axis index out of bounds or invalid tensor
pub fn swap_axes(mut t: Tensor, a: int, b: int) -> Tensor {
  if a<0 || b<0 || a>=len(t.shape) || b>=len(t.shape) {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.shape[a]=t.shape[b];out.shape[b]=t.shape[a]
  out.stride[a]=t.stride[b];out.stride[b]=t.stride[a]
  return out
}

/// Returns a zero-copy slice along `axis` restricted to half-open range `[first, limit)`.
///
/// ## Params
/// - `t: Tensor` — source tensor
/// - `axis: int` — axis index to slice
/// - `first: int` — inclusive start coordinate
/// - `limit: int` — exclusive end coordinate (`first < limit <= t.shape[axis]`)
///
/// ## Returns
/// - `Tensor` — sliced view sharing `t.data`
///
/// ## Errors
/// - `invalid_tensor()` — invalid axis or range
pub fn slice_axis(mut t: Tensor, axis: int, first: int, limit: int) -> Tensor {
  if axis<0 || axis>=len(t.shape) || first<0 || first>=limit || limit>t.shape[axis] {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.shape[axis]=limit-first
  let new_off=out.offset+first*t.stride[axis]
  let new_cnt=t.count/t.shape[axis]*(limit-first)
  return Tensor{..out,offset:new_off,count:new_cnt}
}

/// Returns a zero-copy view with `axis` reversed using a negative stride.
///
/// ## Params
/// - `t: Tensor` — source tensor
/// - `axis: int` — axis index to flip
///
/// ## Returns
/// - `Tensor` — reversed view sharing `t.data`
///
/// ## Errors
/// - `invalid_tensor()` — invalid axis or tensor
pub fn reverse_axis(mut t: Tensor, axis: int) -> Tensor {
  if axis<0 || axis>=len(t.shape) {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.stride[axis]= -t.stride[axis]
  let new_off=out.offset+(t.shape[axis]-1)*t.stride[axis]
  return Tensor{..out,offset:new_off}
}

/// Materializes a fresh contiguous `Tensor` copy from any valid strided view `t`.
///
/// ## Params
/// - `t: Tensor` — source tensor view (possibly strided or offset)
///
/// ## Returns
/// - `Tensor` — newly allocated contiguous copy
///
/// ## Errors
/// - `invalid_tensor()` — invalid source tensor
pub fn pack_tensor(t: Tensor) -> Tensor {
  if !tensor_valid(t) {return invalid_tensor()}
  mut dst=f64_buf(t.count)
  if len(dst)!=t.count {return invalid_tensor()}
  if is_contiguous(t) {
    if buf_copy(dst,0,t.data,t.offset,t.count)!=t.count {return invalid_tensor()}
  } else {
    for j in irange(0,t.count) {
      mut idx=j
      mut pos=t.offset
      mut i=len(t.shape)
      while i {
        i-=1
        pos+=idx%t.shape[i]*t.stride[i]
        idx/=t.shape[i]
      }
      dst[j]=t.data[pos]
    }
  }
  return tensor(dst,t.shape)
}

/// Converts a rank-2 tensor `t` into a `Matrix`, packing non-contiguous data if needed.
///
/// ## Params
/// - `t: Tensor` — rank-2 tensor view
///
/// ## Returns
/// - `Matrix` — `shape[0] x shape[1]` dense matrix
///
/// ## Errors
/// - `Matrix { rows: 0, cols: 0, ... }` — tensor is invalid or rank != 2
pub fn tensor_matrix(mut t: Tensor) -> Matrix {
  if len(t.shape)!=2 || !tensor_valid(t) {return matrix(0,0,f64_buf(0))}
  if !t.offset && t.count==len(t.data) && is_contiguous(t) {
    return matrix(t.shape[0],t.shape[1],t.data)
  }
  return matrix(t.shape[0],t.shape[1],pack_tensor(t).data)
}
