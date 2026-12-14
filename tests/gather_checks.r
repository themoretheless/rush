fn check_gather() -> int {
  let raw=u8_buf(512)
  let slots=i64_buf(132)
  let ids=i64_buf(65)
  let out=u8_buf(8384)
  let x=i64_buf(130)
  let y=i64_buf(130)
  for i in irange(0,512) {raw[i]=(i*61+3)&255}
  slots[0]=2;slots[1]=2
  for i in irange(0,130) {slots[i+2]=((i+2)<<32)+i}
  if io_ramp64(ids,1,64,63,-1,0)!=64 || ids[1]!=63 || ids[64]!=0 {return 1}
  for n in irange(0,65) {
    let size=io_gather8(raw,slots,ids,1,n,out,x,y)
    mut off=0
    for j in irange(0,2+n*2) {
      let i=if j<2 {j} else {2+2*ids[j/2]+(j&1)}
      if size<0 && n==64 {break}
      if x[j]!=off || y[j]!=i || io_compare(out,off,raw,i+2,i)!=0 {return 2}
      off+=i
    }
    if n==64 {if size!= -22 {return 3}} else {if size!=off {return 4}}
  }
  if io_gather8(raw,slots,ids,1,1,out,x,x)!= -22 || io_gather8(raw,slots,ids,-1,1,out,x,y)!= -22 || io_gather8(raw,slots,ids,0,8,raw,x,y)!= -22 {return 5}
  slots[0]=(20<<32)+2
  ids[1]=19
  if io_gather8(raw,slots,ids,1,1,out,x,y)!= -22 {return 18}
  ids[1]=20
  if io_gather8(raw,slots,ids,1,1,out,x,y)!=6 || y[2]!=2 || y[3]!=3 {return 19}
  ids[1]=84
  if io_gather8(raw,slots,ids,1,1,out,x,y)!= -22 {return 20}
  slots[0]= -1
  if io_gather8(raw,slots,ids,0,1,out,x,y)!= -22 {return 6}
  for n in irange(1,65) {
    if io_ramp64(ids,0,65,2,4,n)!=65 {return 7}
    for k in irange(0,65) {if ids[k]!=2+4*(k%n) {return 8}}
  }
  let list=i64_buf(129)
  mut total=5
  for j in irange(0,len(list)) {list[j]=(j<<32)+j;total+=j}
  if io_concat8(out,5,raw,list)!=total || io_concat8(out,256,raw,list)!= -22 {return 9}
  if io_concat8(out,-1,raw,list)!= -22 || io_concat8(out,0,out,list)!= -22 {return 10}
  if io_concat8(out,0,raw,list)!=total-5 {return 11}
  mut pos=0
  for j in irange(0,len(list)) {
    if io_compare(out,pos,raw,j,j)!=0 {return 12}
    pos+=j
  }
  let b=u8_buf(161)
  let needle=u8_buf(3)
  needle[0]=97;needle[1]=57;needle[2]=95
  if io_token8(b,-1,1,needle)!= -22 || io_token8(b,0,-1,needle)!= -22 || io_token8(b,0,0,u8_buf(0))!= -22 {return 12}
  for n in irange(0,157) {
    buf_fill(b,112)
    if io_token8(b,5,n,needle)!=0 {return 13}
    if n>=4 {
      b[n+1]=32;b[n+2]=65;b[n+3]=57;b[n+4]=95
      if !io_token8(b,5,n,needle) || io_token8(b,5,n-1,needle) {return 14}
      b[n+1]=9
      if !io_token8(b,5,n,needle) {return 15}
      b[n+1]=46
      if io_token8(b,5,n,needle) {return 16}
      b[n+1]=197
      if io_token8(b,5,n,needle)!= -1 {return 17}
    }
  }
  let words=i64_buf(4)
  let phrase=u8_buf(25)
  u8_write_str(phrase,1," Abc  A bb toolongg ")
  phrase[6]=9;phrase[20]=13
  if io_words8(phrase,1,21,words)!=4 || words[0]!=23159395 || words[1]!=353 || words[2]!=90722 || words[3]!=256 {return 30}
  if io_words8(phrase,1,21,i64_buf(3))!= -22 || io_words8(phrase,6,20,words)!= -22 {return 31}
  phrase[8]=240
  if io_words8(phrase,1,21,words)!= -1 || io_words8(phrase,25,0,words) {return 32}
  return 1337
}
check_gather()
