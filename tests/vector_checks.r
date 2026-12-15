fn check_vectors() -> int {
  mut a=u8_buf(353)
  mut b=u8_buf(355)
  mut u=u8_buf(94)
  mut v=u8_buf(91)
  for i in irange(0,87) {
    let x=if i%3==0 {-1.5} else {if i%3==1 {0.5} else {-0.5}}
    u8_put_le(a,3+i*4,4,io_bits32(x))
    u8_put_le(b,1+i*4,4,io_bits32(1.0))
  }
  if io_pack_i8(a,3,u,2,87)!=87 || io_pack_i8(b,1,v,1,87)!=87 {return 1}
  mut expected=0
  mut dot=0.0
  for n in irange(0,88) {
    if io_doti8(u,2,v,1,n)!=expected || io_dot32x(a,3,b,1,n)!=dot {return 2}
    if n<87 {
      let k=if n%3==0 {-127} else {if n%3==1 {64} else {-64}}
      if u[n+2]!=(k&255) {return 3}
      expected+=127*k
      dot+=io_float32(u8_le(a,3+n*4,4))
    }
  }
  if io_pack_i8(a,3,a,4,80)!= -22 || io_pack_i8(a,3,v,10,87)!= -22 {return 4}
  if io_pack_i8(a,3,a,3,87)!=87 || io_doti8(a,3,v,1,87)!=expected {return 5}
  if io_doti8(a,0,v,90,2) || io_dot32x(a,3,b,1,88)!=0.0 || io_pack_i8(b,0,v,1,-1)!= -22 {return 6}
  mut big=u8_buf(262150)
  buf_fill(big,128)
  if io_doti8(big,0,big,0,len(big))!=16384*len(big) {return 7}
  mut f=u8_buf(521)
  mut z=u8_buf(131)
  if io_unit8(f,1,z,0,130)!=0.0 || io_unit8(f,2,z,0,130)!= -1.0 {return 8}
  u8_put_le(f,1,4,io_bits32(-3.0));u8_put_le(f,5,4,io_bits32(4.0))
  for i in irange(2,131) {
    let scale=io_unit8(f,1,z,1,i)
    if io_bits32(scale)!=io_bits32(4.0/635.0) || z[1]!=161 || z[2]!=127 || (i>2 && z[i]) {return 9}
  }
  u8_put_le(f,17,4,2139095040)
  if io_unit8(f,1,z,1,130)!=0.0 || z[2]!=0 || io_unit8(f,1,f,2,130)!= -1.0 {return 10}
  mut xs=f64_buf(5)
  xs[0]=2.0;xs[1]=100000000000000000.0;xs[2]=1.0;xs[3]= -100000000000000000.0;xs[4]= -4.0
  if io_neumaier(xs,0,5)!= -1.0 || io_neumaier(xs,1,3)!=1.0 {return 11}
  if io_neumaier(xs,1,5)!=0.0 || io_neumaier(xs,-1,1)!=0.0 || io_neumaier(xs,0,-1)!=0.0 || io_neumaier(xs,5,0)!=0.0 {return 12}
  for dim in irange(1,24) {
    let m=dim*4
    let pitch=36
    mut vectors=u8_buf(m*35+1)
    mut q=u8_buf(m+7)
    mut mat=u8_buf(pitch*m)
    mut weights=f64_buf(pitch)
    mut scores=f64_buf(pitch)
    for i in irange(0,m) {if i%11<4 {q[i+7]=(i*177+128)&255}}
    for i in irange(0,35) {
      weights[i]=float(i-12)*0.015625
      for j in irange(0,m) {vectors[1+i*m+j]=(i*51+j*137+128)&255}
      if io_tile8(vectors,1+i*m,mat,i,pitch,m)!=0 {return 13}
    }
    mut bulk=u8_buf(pitch*m)
    for j in irange(0,8) {
      if io_tile8x4(vectors,1+j*4*m,bulk,j*4,pitch,m)!=0 {return 25}
    }
    for j in irange(32,35) {io_tile8(vectors,1+j*m,bulk,j,pitch,m)}
    if io_compare(bulk,0,mat,0,pitch*m)!=0 {return 26}
    if io_tile8x4(vectors,1,bulk,pitch-3,pitch,m)!= -22 || io_tile8x4(vectors,2+31*m,bulk,0,pitch,m)!= -22 || io_tile8x4(vectors,0,vectors,0,4,m)!= -22 {return 27}
    for n in irange(0,36) {
      buf_fill(scores,1.0)
      if io_matvec8(q,7,mat,pitch,n,m,weights,scores)!=0 {return 14}
      for j in irange(0,n) {
        if scores[j]!=float(io_doti8(q,7,vectors,j*m+1,m))*weights[j] {return 15}
      }
    }
    if io_matvec8(q,8,mat,pitch,35,m,weights,scores)!= -22 || io_matvec8(q,7,mat,pitch,35,m,scores,scores)!= -22 || io_tile8(vectors,1,mat,pitch,pitch,m)!= -22 {return 16}
    if io_matvec8(q,7,mat,pitch,35,m,weights,f64_buf(34))!= -22 || io_tile8(vectors,1,mat,0,pitch,m-1)!= -22 {return 17}
  }
  mut points=f64_buf(263)
  mut packed=u8_buf(1055)
  mut sum=0.0
  for i in irange(0,264) {
    if i {
      let x=if i<5 {0.0} else {float((i*722711)%557-256)/111.57}
      points[i-1]=x
      sum=io_float32(io_bits32(sum+io_float32(io_bits32(x*x))))
    }
    let inv=if sum>0.0 {io_float32(io_bits32(1.0/io_float32(io_bits32(sqrt(sum)))))} else {0.0}
    if io_normalize32(points,packed,3,i)!=i {return 29}
    for j in irange(0,i) {
      if u8_le(packed,3+j*4,4)!=io_bits32(points[j]*inv) {return 30}
    }
  }
  if io_normalize32(points,packed,4,263)!= -22 || io_normalize32(points,packed,-1,0)!= -22 || io_normalize32(points,packed,0,264)!= -22 {return 31}
  mut mask=u8_buf(113)
  mut samples=f64_buf(113)
  mut hits=i64_buf(128)
  mut high=f64_buf(128)
  for i in irange(0,113) {mask[i]=(i%7)!=2;samples[i]=float((i*i*937)%31-16)}
  samples[5]=io_double(9221120237041090560)
  for k in irange(0,129) {
    let n=io_top64(samples,mask,113,hits,high,k)
    mut kept=0
    for i in irange(0,113) {
      let val=samples[i]
      if mask[i] && i!=5 {
        mut rank=0
        for j in irange(0,113) {
          if mask[j] && j!=5 && (samples[j]>val || (samples[j]==val && j<i)) {rank+=1}
        }
        if rank<k {
          mut ok=0
          for j in irange(0,n) {if hits[j]==i && high[j]==val {ok=1}}
          if !ok {return 18}
          kept+=1
        }
      }
    }
    if kept!=n {return 19}
  }
  if io_top64(samples,mask,114,hits,high,3)!= -22 || io_top64(samples,mask,113,hits,samples,1)!= -22 || io_top64(samples,mask,113,hits,high,-1)!= -22 {return 20}
  return 1337
}
check_vectors()
