struct Words {data:u8_buf,off:int}
fn check_scatter() -> int {
  mut input=Words{data:u8_buf(8*300+5),off:5}
  mut output=Words{data:u8_buf(4*300+11),off:7}
  for n in irange(0,301) {
    buf_fill(output.data,199)
    let k=(n+1)/2
    for i in irange(0,k) {
      u8_put_le(input.data,5+8*i,4,2*i)
      u8_put_le(input.data,9+8*i,4,4294967295-i)
    }
    if io_scatter32(input.data,input.off,k,output.data,output.off,n)!=0 {return 1}
    if output.data[6]!=199 || output.data[7+4*n]!=199 {return 2}
    for j in irange(0,n) {
      let expected=if j%2 {0} else {4294967295-j/2}
      if u8_le(output.data,7+4*j,4)!=expected {return 3}
    }
  }
  if io_scatter32(input.data,5,1,input.data,0,4)!= -22 {return 4}
  if io_scatter32(input.data,5,301,output.data,7,301)!= -22 || io_scatter32(input.data,5,300,output.data,7,299)!= -22 {return 5}
  if io_scatter32(input.data,5,0,output.data,7,302)!= -22 || io_scatter32(input.data,5,0,output.data,0, -1)!= -22 {return 6}
  u8_put_le(input.data,13,4,0)
  if io_scatter32(input.data,5,2,output.data,7,2)!= -22 {return 7}
  u8_put_le(input.data,13,4,2)
  if io_scatter32(input.data,5,2,output.data,7,2)!= -22 {return 8}
  if io_scatter32(input.data,5+0,2,output.data,output.off,3)!=0 {return 9}
  if io_scatter32(input.data, -1,1,output.data,0,4)!= -22 || io_scatter32(input.data,0,0,output.data, -1,2)!= -22 {return 10}
  mut block=u8_buf(300)
  mut direct=u8_buf(300*7)
  mut reference=u8_buf(300*7)
  for t in irange(1,76) {
    let dim=t*4
    let width=(dim+2)/3
    for i in irange(0,width) {
      u8_put_le(input.data,5+i*8,4,i*3)
      let z=float((i*i*71+dim)%2000-1001)/float(1+i*t)
      u8_put_le(input.data,9+i*8,4,io_bits32(z))
    }
    buf_fill(direct,0);buf_fill(reference,0)
    if io_scatter32(input.data,5,width,output.data,7,dim)!=0 {return 11}
    let scale=io_unit8(output.data,7,block,0,dim)
    if io_tile8(block,0,reference,5,7,dim)!=0 {return 12}
    let actual=io_sparse_tile8(input.data,5,width,direct,5,7,dim)
    if actual!=scale || io_compare(direct,0,reference,0,len(reference))!=0 {return 13}
  }
  if io_sparse_tile8(input.data,5,1,direct,7,7,12)!= -1.0 || io_sparse_tile8(input.data,5,5,direct,0,7,12)!= -1.0 {return 14}
  if io_sparse_tile8(input.data,5,1,direct,0,7,304)!= -1.0 || io_sparse_tile8(input.data,5,1,input.data,0,7,8)!= -1.0 {return 15}
  if io_sparse_tile8(input.data,5,0,direct,0,7,8)!=0.0 || io_sparse_tile8(input.data,5,1,direct,0,7,7)!= -1.0 {return 16}
  u8_put_le(input.data,13,4,0)
  if io_sparse_tile8(input.data,5,2,direct,0,7,12)!= -1.0 {return 17}
  u8_put_le(input.data,9,4,2139095040)
  if io_sparse_tile8(input.data,5,1,direct,0,7,12)!=0.0 {return 18}
  return 1337
}
check_scatter()
