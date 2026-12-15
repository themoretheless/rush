
// Positive-rank f64 views. Indices, offsets and strides count elements.
// Construction copies the shape and borrows data. Only pack_tensor copies it.
readonly struct Tensor {data:f64_buf, shape:i64_buf, stride:i64_buf, offset:int, count:int}

fn invalid_tensor() -> Tensor {
  return Tensor{data:f64_buf(0),shape:i64_buf(0),stride:i64_buf(0),offset:0,count:0}
}
fn shape_count(shape:i64_buf) -> int {
  if !len(shape) || len(shape)>8 {return 0}
  mut n=1
  for i in irange(0,len(shape)) {
    let d=shape[i]
    if d<1 || d>33554432/n {return 0}
    n*=d
  }
  return n
}
fn tensor_valid(t:Tensor) -> int {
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
fn tensor_view(mut data:f64_buf,shape:i64_buf,offset:int) -> Tensor {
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
fn tensor(mut data:f64_buf,shape:i64_buf) -> Tensor {
  if len(data)!=shape_count(shape) {return invalid_tensor()}
  return tensor_view(data,shape,0)
}
fn tensor2(mut data:f64_buf,a:int,b:int) -> Tensor {
  mut shape=i64_buf(2)
  shape[0]=a;shape[1]=b
  return tensor(data,shape)
}
fn tensor3(mut data:f64_buf,a:int,b:int,c:int) -> Tensor {
  mut shape=i64_buf(3)
  shape[0]=a;shape[1]=b;shape[2]=c
  return tensor(data,shape)
}
fn tensor4(mut data:f64_buf,a:int,b:int,c:int,d:int) -> Tensor {
  mut shape=i64_buf(4)
  shape[0]=a;shape[1]=b;shape[2]=c;shape[3]=d
  return tensor(data,shape)
}
fn tensor_offset(t:Tensor,indices:i64_buf) -> int {
  if !tensor_valid(t) || len(indices)!=len(t.shape) {return -1}
  mut pos=t.offset
  for i in irange(0,len(indices)) {
    let k=indices[i]
    if k<0 || k>=t.shape[i] {return -1}
    pos+=k*t.stride[i]
  }
  return pos
}
fn is_contiguous(t:Tensor) -> int {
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
fn reshape(mut t:Tensor,shape:i64_buf) -> Tensor {
  if !is_contiguous(t) || shape_count(shape)!=t.count {return invalid_tensor()}
  return tensor_view(t.data,shape,t.offset)
}
fn copy_layout(mut t:Tensor) -> Tensor {
  if !tensor_valid(t) {return invalid_tensor()}
  let n=len(t.shape)
  mut dims=i64_buf(n)
  mut strides=i64_buf(n)
  if len(dims)!=n || len(strides)!=n || buf_copy(dims,0,t.shape,0,n)!=n || buf_copy(strides,0,t.stride,0,n)!=n {return invalid_tensor()}
  return Tensor{data:t.data,shape:dims,stride:strides,offset:t.offset,count:t.count}
}
fn swap_axes(mut t:Tensor,a:int,b:int) -> Tensor {
  if a<0 || b<0 || a>=len(t.shape) || b>=len(t.shape) {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.shape[a]=t.shape[b];out.shape[b]=t.shape[a]
  out.stride[a]=t.stride[b];out.stride[b]=t.stride[a]
  return out
}
fn slice_axis(mut t:Tensor,axis:int,first:int,limit:int) -> Tensor {
  if axis<0 || axis>=len(t.shape) || first<0 || first>=limit || limit>t.shape[axis] {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.shape[axis]=limit-first
  let new_off=out.offset+first*t.stride[axis]
  let new_cnt=t.count/t.shape[axis]*(limit-first)
  return Tensor{..out,offset:new_off,count:new_cnt}
}
fn reverse_axis(mut t:Tensor,axis:int) -> Tensor {
  if axis<0 || axis>=len(t.shape) {return invalid_tensor()}
  mut out=copy_layout(t)
  if !out.count {return out}
  out.stride[axis]= -t.stride[axis]
  let new_off=out.offset+(t.shape[axis]-1)*t.stride[axis]
  return Tensor{..out,offset:new_off}
}
fn pack_tensor(t:Tensor) -> Tensor {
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
fn tensor_matrix(mut t:Tensor) -> Matrix {
  if len(t.shape)!=2 || !tensor_valid(t) {return matrix(0,0,f64_buf(0))}
  if !t.offset && t.count==len(t.data) && is_contiguous(t) {
    return matrix(t.shape[0],t.shape[1],t.data)
  }
  return matrix(t.shape[0],t.shape[1],pack_tensor(t).data)
}
