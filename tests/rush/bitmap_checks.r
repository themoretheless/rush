fn test_masks() -> int {
  mut a=i64_buf(200)
  mut b=i64_buf(4)
  mut c=i64_buf(200)
  mut r=i64_buf(200)
  for f in irange(0,2) {
    for i in irange(0,200) {
      let x=(i*7)%17-8
      a[i]=if f {io_bits(float(x))} else {x}
    }
    for n in irange(0,196) {
      for op in irange(1,7) {
        let rhs=(n%21)-10
        let y=if f {io_bits(float(rhs))} else {rhs}
        let words=(n+63)>>6
        buf_fill(b,-1)
        let m=io_mask64(a,n%5,n,y,op+8*f,b)
        mut k=0
        for j in irange(0,n) {
          let x=((j+n%5)*7)%17-8
          let test=(op>>(1+(x>rhs)-(x<rhs)))&1
          if ((b[j>>6]>>(j&63))&1)!=test {return 10+op+8*f}
          if test {r[k]=a[j+n%5];k+=1}
        }
        if m!=k || (words && (n&63) && (b[words-1]>>(n&63))) || (words<4 && b[words]!= -1) {return 30}
        if io_compact64(a,n%5,n,b,c)!=k {return 31}
        for t in irange(0,k) {if c[t]!=r[t] {return 32}}
      }
    }
  }
  buf_fill(b,-1)
  if io_compact64(a,0,137,b,c)!=137 || io_compact64(a,0,130,b,i64_buf(129))!= -34 {return 40}
  if io_mask64(a,0,2,1,0,b)!= -22 || io_mask64(a,-1,2,0,2,b)!= -22 || io_mask64(a,0, -1,1,2,b)!= -22 || io_mask64(a,0,200,1,2,i64_buf(3))!= -22 || io_mask64(a,0,12,1,2,a)!= -22 {return 41}
  if io_compact64(a,0,12,b,a)!= -22 || io_compact64(a,0,12,b,b)!= -22 || io_compact64(a,0,201,b,c)!= -22 || io_compact64(a,0,65,i64_buf(1),c)!= -22 || io_compact64(a,1, -1,b,c)!= -22 {return 42}
  a[0]=9223372036854775807
  a[1]= -9223372036854775807-1
  if io_mask64(a,0,2,a[1],4,b)!=1 || b[0]!=1 {return 43}
  a[0]=io_bits(-0.0)
  a[1]=9223372036854775807
  if io_mask64(a,0,2,0,10,b)!=1 || b[0]!=1 || io_mask64(a,0,2,0,13,b)!=1 || b[0]!=2 {return 44}
  return 1337
}
test_masks()
