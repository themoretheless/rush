struct Label { buf:u8_buf,n:int }
struct Example { head:Label, value:int, tail:Label, items:i64_buf, f:f64_buf, scale:float }
fn check_pattern() -> int {
  let uid=io_serial()
  if !uid || io_serial()==uid {return 8}
  mut a=Label{buf:u8_buf(5),n:4}
  a.buf[2]=123
  mut tail_buf=u8_buf(5)
  tail_buf[2]=123
  mut vars=Example{head:a,value:13,tail:Label{buf:tail_buf,n:4},items:i64_buf(3),f:f64_buf(7),scale: -2.25}
  vars.items[2]=42;vars.f[6]=0.125
  let pat=io_template(vars)
  if len(pat)!=1 {return 1}
  vars.head.buf[2]=42;vars.value=7;vars.items[2]=99
  for i in irange(0,200) {
    let old=io_region(7)
    if i%3 {mut align=u8_buf(i);align[0]=1}
    mut h=io_instance(pat)
    if h.value!=13 || h.scale!= -2.25 || h.head.n!=4 || h.items[2]!=42 || h.f[6]!=0.125 || len(h.head.buf)!=5 || h.head.buf[2]!=123 {return 2}
    h.value=23;h.head.buf[2]=17;h.items[2]=1234
    if h.tail.buf[2]!=123 {return 3}
    let next=io_instance(pat)
    if next.value!=13 || next.head.buf[2]!=123 || next.items[2]!=42 || h.items[2]!=1234 {return 4}
    if io_used(7)<=i {return 7}
    io_region(old)
    if io_reset(7)!=0 || io_used(7) {return 5}
  }
  if io_rewind(0)!= -22 || io_rewind(7)!= -22 {return 9}
  let prev=io_region(7)
  for i in irange(0,50) {
    if io_used(7) || io_rewind(6)!= -22 {return 10}
    mut h=io_instance(pat)
    mut b=u8_buf(2048)
    if h.value!=13 || b[234] || io_used(7)<2048 {return 11}
    h.value=4;b[234]=1
    if io_rewind(7)!=0 {return 12}
  }
  if io_region(prev)!=7 || io_reset(7)!=0 {return 13}
  let big=io_template(Label{buf:u8_buf(65537),n:123})
  if len(big) || io_instance(big).n!=123 {return 6}
  return 1337
}
check_pattern()
