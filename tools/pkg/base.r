// Byte-oriented I/O for the native Rush project tool. Never invoke a shell.
// All temporary paths are created exclusively inside their destination.
struct Bytes {data:u8_buf,n:int,bad:int}
fn bytes(n:int) -> Bytes {
  mut b=u8_buf(n)
  let bad=len(b)!=n
  return Bytes{data:b,n:0,bad:bad}
}
fn reserve(mut b:Bytes,n:int) -> int {
  if b.bad || n<0 || b.n>67108864-n {b.bad=1;return 0}
  if b.n+n<=len(b.data) {return 1}
  mut size=2*len(b.data)
  if size<64 {size=64}
  if size<b.n+n {size=b.n+n}
  if size>67108864 {size=67108864}
  mut d=u8_buf(size)
  if len(d)!=size || buf_copy(d,0,b.data,0,b.n)!=b.n {b.bad=1;return 0}
  b.data=d
  return 1
}
fn byte(mut b:Bytes,x:int) -> int {
  if reserve(b,1) {b.data[b.n]=x;b.n+=1}
  return b.n
}
fn add(mut b:Bytes,s:str) -> int {
  if reserve(b,len(s)) {
    if u8_write_str(b.data,b.n,s)!=len(s) {b.bad=1}
    b.n+=len(s)
  }
  return b.n
}
fn span(mut b:Bytes,s:Bytes,start:int,end:int) -> int {
  if s.bad || start<0 || end>s.n || !reserve(b,end-start) {b.bad=1;return 0}
  if buf_copy(b.data,b.n,s.data,start,end-start)!=end-start {b.bad=1}
  b.n+=end-start
  return b.n
}
fn data(s:str) -> Bytes {mut b=bytes(len(s));add(b,s);return b}
fn string(b:Bytes) -> str {
  if b.bad {return ""}
  return io_string(b.data,0,b.n)
}
fn same(a:str,b:str) -> int {
  if len(a)!=len(b) {return 0}
  if !len(a) {return 1}
  let x=data(a)
  return !x.bad && u8_eq(x.data,0,x.n,b)
}
fn cat(a:str,b:str) -> str {
  mut out=bytes(len(a)+len(b))
  add(out,a);add(out,b)
  return string(out)
}
fn join(a:str,b:str,c:str) -> str {
  mut out=bytes(len(a)+len(b)+len(c))
  add(out,a);add(out,b);add(out,c)
  return string(out)
}
fn path(a:str,b:str) -> str {
  if same(a,"/") {return cat(a,b)}
  return join(a,"/",b)
}
fn number(n:int) -> str {
  mut b=u8_buf(24)
  let size=u8_write_int(b,0,n)
  return io_string(b,0,size)
}
fn last_slash(x:Bytes) -> int {
  mut i=x.n-1
  while i>=0 {
    if x.data[i]==47 {return i}
    i-=1
  }
  return -1
}
fn parent(p:str) -> str {
  let b=data(p)
  let i=last_slash(b)
  if i<0 {return "."}
  if !i {return "/"}
  return io_string(b.data,0,i)
}
fn basename(p:str) -> str {
  let b=data(p)
  let i=last_slash(b)+1
  return io_string(b.data,i,b.n-i)
}
fn write(fd:int,b:Bytes) -> int {
  if b.bad {return 0}
  mut i=0
  while i<b.n {
    let n=io_write(fd,b.data,i,b.n-i)
    if n<=0 {return 0}
    i+=n
  }
  return 1
}
fn line(fd:int,s:str) -> int {
  mut b=bytes(len(s)+1)
  add(b,s);byte(b,10)
  return write(fd,b)
}
fn fail(s:str) -> int {line(2,cat("rush: ",s));return 1}
fn dir(p:str) -> int {return (io_stat(p,1)&61440)==16384}
fn ensure(p:str) -> int {return dir(p) || io_mkdir(p)==0 || dir(p)}
fn regular(p:str) -> int {return (io_stat(p,1)&61440)==32768}
fn read_file(p:str) -> Bytes {
  let size=io_stat(p,0)
  if size<0 || size>16777216 || !regular(p) {mut err=bytes(0);err.bad=1;return err}
  mut b=bytes(size+1)
  if b.bad {return b}
  let fd=io_open(p,0)
  if fd<0 {b.bad=1;return b}
  while b.n<=size {
    let n=io_read(fd,b.data,b.n,size+1-b.n)
    if n<0 {b.bad=1;break}
    if !n {break}
    b.n+=n
  }
  if io_close(fd)<0 || b.n!=size {b.bad=1}
  return b
}
fn create(p:str,b:Bytes) -> int {
  if b.bad {return 0}
  let fd=io_open(p,2)
  if fd<0 {return 0}
  let ok=write(fd,b) && !io_sync(fd)
  let done=io_close(fd)
  if ok && !done {return 1}
  io_unlink(p)
  return 0
}
fn temporary(p:str) -> str {
  return join(p,".tmp-",join(number(io_ticks()),"-",number(io_serial())))
}
fn replace(p:str,b:Bytes) -> int {
  if io_stat(p,1)!= -2 && !regular(p) {return 0}
  let tmp=temporary(p)
  if !create(tmp,b) {return 0}
  if !io_rename(tmp,p) {return 1}
  io_unlink(tmp)
  return 0
}
fn hash(b:Bytes) -> str {
  mut d=u8_buf(32)
  if b.bad || io_sha256(b.data,0,b.n,d) {return ""}
  let hex=data("0123456789abcdef")
  mut out=bytes(64)
  for i in irange(0,32) {
    byte(out,hex.data[d[i]>>4])
    byte(out,hex.data[d[i]&15])
  }
  return string(out)
}
fn arg(mut b:Bytes,s:str) -> int {add(b,s);return byte(b,0)}
fn execute(b:Bytes,out:int,err:int) -> int {
  if b.bad || b.n>262144 {return fail("argument list too large")}
  let code=io_run(b.data,b.n,out,err)
  if code<0 {return fail(cat("cannot start process, errno ",number(-code)))}
  return code
}
fn tool(name:str) -> str {return path(parent(io_source()),name)}
fn forward(start:int) -> int {
  mut b=bytes(128)
  arg(b,tool("rush-asm"))
  for i in irange(start,io_argc()) {arg(b,io_arg(i))}
  return execute(b,-1,-1)
}
fn std_name(s:str) -> int {
  return same(s,"math") || same(s,"gfx2d") || same(s,"gfx3d") || same(s,"llm")
}
fn digit(c:int) -> int {return c>=48 && c<=57}
fn letter(c:int) -> int {return (c>=65 && c<=90) || (c>=97 && c<=122) || c==95}
fn valid_name(s:str) -> int {
  if !len(s) || len(s)>64 || std_name(s) {return 0}
  let b=data(s)
  if !letter(b.data[0]) {return 0}
  for i in irange(1,b.n) {if !letter(b.data[i]) && !digit(b.data[i]) {return 0}}
  return 1
}
