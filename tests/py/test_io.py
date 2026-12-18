"""Darwin ARM64 JIT regression tests for --io, nested functions and l-values."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def evaluate(program, *args, enabled=True, status=False, reject=False, expected=None):
    cmd = [sys.argv[1]]
    if enabled:
        cmd.append("--io")
    if status:
        cmd.append("--status")
    p = subprocess.run([*cmd, "-e", program, "--", *args], capture_output=True, timeout=10)
    if reject:
        assert p.returncode == 1 and b"compile/runtime error" in p.stderr, p
    elif status:
        assert p.returncode == expected and not p.stdout, p
    else:
        assert p.returncode == 0 and p.stdout == f"{expected}\n".encode(), p


# Host tooling primitives are opt-in, length checked and report incomplete input.
for expr in ("io_run(u8_buf(1),1,-1,-1)", "io_tokens(u8_buf(1),0,i64_buf(1))"):
    evaluate(expr, enabled=False, reject=True)
evaluate('mut a=u8_buf(13); u8_write_str(a,0,"/usr/bin/true"); io_run(a,13,-1,-1)',expected=-22)
evaluate('mut a=u8_buf(14); u8_write_str(a,0,"/usr/bin/true"); io_run(a,14,-1,-1)',expected=0)
evaluate('io_tokens(u8_buf(1),2,i64_buf(1))',expected=-1)
evaluate('mut a=u8_buf(5);u8_write_str(a,0,"a + b");mut t=i64_buf(1);t[0]=7;io_tokens(a,5,t)*10+t[0]',expected=47)
evaluate('mut a=u8_buf(5);u8_write_str(a,0,"a + b");mut t=i64_buf(4);io_tokens(a,5,t);(t[2]>>32)*10+(t[2]&127)',expected=43)

# A failure in a nested expression must not be reported at the next
# compiled function. Diagnostic offsets count bytes including UTF-8.
bad_source = ('// тест\nfn normal(x:int) -> int {return x+1}\n'
              'fn wrong() -> int {return missing+normal(7)}\n'
              'fn caller() -> int {return wrong()+normal(2)}\ncaller()')
for flags in ([], ["--emit-asm"]):
    result = subprocess.run([sys.argv[1], "--io", *flags, "-e", bad_source],
                            capture_output=True, timeout=10)
    offset = bad_source.encode().index(b"missing")
    assert result.returncode == 1 and f"source byte {offset}\n".encode() in result.stderr, result

for bad in ("io_argc(1)", "io_read(0,1,0,1)", 'io_open("x","w")',
            "io_close(1.0)", "io_open(3,1)", "io_read(0,i64_buf(1),0,1)",
            "io_format(u8_buf(80),0,2)", "io_bits(2)"):
    evaluate(bad,reject=True)
evaluate("io_argc()",enabled=False,reject=True)
evaluate("io_argc()*10+len(io_arg(1))+len(io_arg(2))", "--status","ёж",expected=24)
evaluate("9",status=True,expected=9)
evaluate("-1",status=True,expected=1)
evaluate('io_bits(io_parse("2.5")) == io_bits(2.5)',expected=1)
evaluate('io_bits32(io_float32(1065353216))',expected=1065353216)
evaluate("io_mulhi(-1,-1) + io_umod(-1,10)",expected=3)
evaluate("io_ln(1.0)",expected=0)
import hashlib, hmac
for data in (b"",b"abc",b"A"*1025):
    code = 'mut b=u8_buf(1100);mut key=u8_buf(3);mut out=u8_buf(32);u8_write_str(key,0,"key");u8_write_str(b,0,"'+data.decode()+'");'
    for call,result in [(f'io_sha256(b,0,{len(data)},out)',hashlib.sha256(data).digest()),(f'io_hmac256(key,3,b,{len(data)},out)',hmac.digest(b'key',data,'sha256'))]:
        check=' && '.join(f'out[{i}]=={x}' for i,x in enumerate(result))
        evaluate(code+call+'==0 && '+check,expected=1)
for call in ('io_sha256(b,0,33,b)','io_sha256(b,0,65,d)','io_sha256(b,-1,1,d)','io_sha256(b,3,1,u8_buf(31))','io_hmac256(b,-1,b,1,d)','io_hmac256(b,1,b,7,b)','io_hmac256(b,8,b,72,d)'):
    evaluate('mut b=u8_buf(64);mut d=u8_buf(32);'+call,expected=-22)
evaluate("io_write(1,u8_buf(32),-1,3)",expected=-22)
evaluate("io_read(0,u8_buf(32),25,8)",expected=-22)
evaluate("io_close(4294967296)",expected=-22)
evaluate("io_open(io_string(u8_buf(4),0,2),0)",expected=-22)
evaluate("io_now_ms() > 1700000000000",expected=1)
evaluate('io_tls_make(0,"a","b")',enabled=False,reject=True)
evaluate('io_tls_make(2,0,"")',reject=True)
evaluate('io_tls_step(1,0,i64_buf(1),0,1)',reject=True)
evaluate('io_tls_make(5,"","")',expected=-22)
evaluate('io_tls_start(1,0,"name")',expected=-22)
evaluate('io_tls_step(123456,1,u8_buf(4),1,4)',expected=-22)
evaluate('io_tls_free(-1)',expected=-22)
# Optional dependency. Without OpenSSL the context creation must fail closed.
evaluate('let c=io_tls_make(2,"",""); c == -2 || (c>0 && io_tls_free(c)==0 && io_tls_free(c)== -22)',expected=1)
evaluate('mut b=u8_buf(12); u8_write_str(b,3,"123456789"); u8_crc32c(b,3,9,0)',enabled=False,expected=3808858755)
evaluate('mut b=u8_buf(12); u8_write_str(b,3,"123456789"); u8_crc32(b,3,9,0)',enabled=False,expected=3421780262)
evaluate("u8_crc32c(u8_buf(12),3,-1,0)",expected=-1)
evaluate("u8_crc32(u8_buf(12),2,11,0)",expected=-1)
evaluate("u8_crc32c(1,2,3,4)",reject=True)
evaluate("io_cpu_ns()>0",expected=1)
evaluate("io_ticks() > 0",expected=1)
evaluate('mut b = u8_buf(32); io_shortest(b,0,0.1) == 3 && u8_eq(b,0,3,"0.1")',expected=1)
evaluate("io_shortest(u8_buf(32),1,1.0)",expected=-22)
evaluate('mut b = u8_buf(32); io_short32(b,0,io_float32(io_bits32(0.1))) == 3 && u8_eq(b,0,3,"0.1")',expected=1)
evaluate("io_isatty(-1)",expected=0)
evaluate("io_ln32(1.0)",expected=0)
evaluate("int(io_asin(1.0)*10000.0)",expected=15707)
for args, result in [("a,0,b,1,3",0),("a,0,b,1,4",-1),("b,1,a,0,4",1),
                     ("a,4,b,5,0",0),("a,5,b,1,0",-2),("a,0,b,1,-1",-2),
                     ("a,-2,b,0,3",-2),("a,0,b,2,4",-2),("a,0,b,0,5",-2)]:
    evaluate(f"mut a=u8_buf(4);mut b=u8_buf(5);a[3]=127;b[4]=255;io_compare({args})",expected=result)
evaluate("io_compare(u8_buf(2),0,i64_buf(1),0,1)",reject=True)
evaluate("mut a=u8_buf(68); for i in irange(0,17) { a[4*i+2] = 128; a[4*i+3] = 63 }; int(io_dot32(a,0,0,17))",expected=17)
evaluate("io_bits32(io_ln1p32(1.0))==1060205080",expected=1)
evaluate("io_dot32(u8_buf(16),0,1,4)",expected=0)
evaluate("io_dot32(u8_buf(16),0,0,-1)",expected=0)
with tempfile.TemporaryDirectory() as root:
    filename = Path(root)/"name with spaces"
    other = Path(root)/"moved"
    evaluate("""
fn check(path: str) -> int {
  let fd = io_open(path,1)
  if fd < 0 || io_open(path,1) >= 0 { return -1 }
  mut b = u8_buf(64)
  let n = u8_write_str(b,5,"abcde")
  if io_write(fd,b,5,n) != n || io_sync(fd) != 0 { return -2 }
  if io_seek(fd,0,2) != n || io_seek(fd,0,0) != 0 {return -3}
  if io_pread(fd,b,24,3,2)!=3 || !u8_eq(b,24,3,"cde") || io_seek(fd,0,1)!=0 {return -8}
  if io_pread(fd,b,24,1,-1)!=-22 || io_pread(fd,b,64,1,1)!=-22 {return -9}
  if io_read(fd,b,32,16) != n || !u8_eq(b,32,5,"abcde") {return -4}
  if io_truncate(fd,3) != 0 || io_close(fd) != 0 {return -5}
  if io_open(path,2) >= 0 {return -6}
  if io_rename(path,io_arg(1)) != 0 {return -7}
  return 1337
}
check(io_arg(0))
""", filename, other, expected=1337)
    assert not filename.exists() and other.read_bytes() == b"abc"
    assert other.stat().st_mode & 0o077 == 0
    filename.symlink_to(other)
    evaluate("io_open(io_arg(0),1) < 0",filename,expected=1)
    evaluate("io_mkdir(io_arg(0))",Path(root)/"new",expected=0)
    assert (Path(root)/"new").is_dir()

evaluate("""
struct State { n: int, b: u8_buf, f: float }
struct Outer { inner: State }
fn put(mut a: Outer, i: int) -> int {
  a.inner.n = 10
  a.inner.n += 2
  a.inner.n -= 4
  a.inner.f = 3.75
  a.inner.b[i+1] = 3
  a.inner.b[i+1] *= 5
  a.inner.b[-1] = 88
  return a.inner.n + int(a.inner.f) + a.inner.b[2]
}
mut s=State { n:0,b:u8_buf(8),f:0.0 }
put(Outer {inner:s},1)
""",expected=26)
evaluate("struct S {x:int}; mut s=S {x:1}; s.x=u8_buf(1)",reject=True)
body = "\n".join(f"if x == {i} {{ return {i+1} }}" for i in range(100))
evaluate("fn f(x) {"+body+"; return -1 }; f(89)",expected=90)
evaluate("fn f(x) {"+body+";"+body+"; return -1 }; f(89)",reject=True)
code = "\n".join(f"fn f{i}(x) {{ return f{i+1}(x)+1 }}" for i in range(180))
evaluate(code+"\nfn f180(x) { return x }\nf0(22)",expected=202)
types = "\n".join(f"struct T{i} {{ n:int }}" for i in range(80))
evaluate(types+"\nfn high(a,b,c,d,e,f,g,h) { return a.n + int(g) + h.n }\nhigh(T78 {n:11},2,3,4,5,6,7.75,T79 {n:4})",expected=22)
evaluate("fn f(a,b) { return a+b } f(2)",reject=True)
evaluate("fn f(a) { return a } f(1,2)",reject=True)
evaluate("fn f(a,b,c,d,e,f,g,h,i) { return a } f(1,2,3,4,5,6,7,8,9)",reject=True)
for low,n in [(0,1),(1,0),(1,-1),(-1,4),(1,3),(1,2048),(2048,1)]:
    evaluate(f"io_lease({low},{n})",expected=-22)
evaluate("io_used(0)",expected=-22)
evaluate("io_used(2048)",expected=-22)
evaluate("io_region(34);let x=u8_buf(23);let a=io_used(34);let y=u8_buf(3500000);let z=u8_buf(1200000);let b=io_used(34);io_region(0);io_reset(34);a>=23 && b>=4700023 && b<4701024 && io_used(34)==0",expected=1)
evaluate("io_lease(2047,2)",expected=-28)
evaluate("let a=io_lease(2044,4);io_lease(2044,1)",expected=-28)
evaluate("let a=io_lease(2044,4);io_release(a+1)",expected=-22)
evaluate("let a=io_lease(2044,4);io_region(a+3);io_release(a)",expected=-22)
evaluate("io_region(2046);io_region(0);io_lease(2044,4)",expected=-28)
evaluate("io_region(2046);io_region(0);io_reset(2046);io_lease(2044,4)",expected=2044)
evaluate("let a=io_lease(1024,4);io_release(a);io_release(a)",expected=-22)
evaluate("let a=io_lease(1024,2);io_region(a);mut x=u8_buf(8192);x[4]=42;io_region(0);let b=io_lease(1024,4);io_region(b+2);let y=u8_buf(4500000);io_region(0);io_reset(b);io_release(b);io_lease(1024,4)-b+x[4]",expected=42)
evaluate("io_region(1)",enabled=False,reject=True)
evaluate("io_reset(0)",expected=-22)
evaluate("io_region(2048)",expected=-22)
evaluate("io_region(2047);let b=u8_buf(64);io_region(0);io_reset(2047)",expected=0)
evaluate("io_region(7); mut b = u8_buf(1024); b[7] = 13; io_region(0); io_reset(7)",expected=0)
evaluate('io_realpath(".")',enabled=False,reject=True)
evaluate('len(io_realpath("."))',expected=len(os.fsencode(os.path.realpath("."))))
evaluate('len(io_realpath(""))',expected=0)
evaluate('len(io_realpath("test.nonexistent.abc"))',expected=0)
evaluate("io_region(1); io_reset(1)",expected=-22)
evaluate("""
struct T { x: int, b: u8_buf }
fn region_check() -> int {
  if io_region(1) != 0 { return -1 }
  mut x = T { x:31,b:u8_buf(2500000) }
  x.b[172] = 77
  for i in irange(0,100) {
    if io_region(2) != 1 { return -2 }
    mut t = T { x:9,b:u8_buf(2000000) }
    if t.b[42] != 0 { return -3 }
    t.b[42] = 7
    if io_region(1) != 2 || io_reset(2) != 0 { return -4 }
    if x.x != 31 || x.b[172] != 77 { return -5 }
  }
  return 1337
}
region_check()
""",expected=1337)
print("I/O, typed fields, control flow and deep calls passed")

with tempfile.TemporaryDirectory() as folder:
    evaluate("io_listdir(io_arg(0),u8_buf(8))",folder,expected=0)
    f=Path(folder)/"abc"
    f.write_bytes(b"data")
    evaluate("io_listdir(io_arg(0),u8_buf(4))",folder,expected=-34)
    evaluate('mut b=u8_buf(5); io_listdir(io_arg(0),b)==5 && b[0]==8 && u8_eq(b,1,3,"abc") && b[4]==0',folder,expected=1)
    evaluate("io_stat(io_arg(0),0)",f,expected=4)
    evaluate("io_stat(io_arg(0),1)&61440",folder,expected=16384)
    evaluate("io_stat(io_arg(0),2)>1000000000",folder,expected=1)
    evaluate("io_stat(io_arg(0),3)>0",f,expected=1)
    evaluate("io_stat(io_arg(0),0)",Path(folder)/'none',expected=-2)
    evaluate("io_listdir(io_arg(0),i64_buf(64))",folder,reject=True)

os.environ['RUSH_IO_TEST_VALUE']='abc'
evaluate('len(io_env("RUSH_IO_TEST_VALUE"))',expected=3)
evaluate('len(io_env("RUSH_IO_TEST_MISSING"))',expected=0)
evaluate('len(io_env("RUSH_IO_TEST_VALUE"))',enabled=False,reject=True)
with tempfile.TemporaryDirectory() as folder:
    path=Path(folder)/"LOCK"
    evaluate("io_open(io_arg(0),6)",path,expected=-2)
    assert not path.exists()
    path.touch()
    evaluate('let p=io_arg(0); let fd=io_open(p,6); fd>=0 && io_open(p,6)<0 && !io_close(fd)',path,expected=1)

for flag,value in [(0,25),(1,-25),(2,75)]:
    evaluate('fn choose(f:float,b:int)->int { let x=if b==1 { -f } else if b==2 { f*3.0 } else { f }; return int(x*10.0) }; choose(2.5,'+str(flag)+')',expected=value)
evaluate('struct P { x:int }; let a=P{x:5}; let b=P{x:9}; let p=if 1 { a } else { b }; p.x',expected=5)
evaluate('let s=if 0 { "x" } else { "abc" }; len(s)',expected=3)
evaluate('let x=if 0 { 5 } else { 3.5 }; int(x)',reject=True)
evaluate('let x=if 1 { "x" } else { u8_buf(2) }; len(x)',reject=True)
evaluate('struct P { v:float }; mut x=P{v:3.25}; x.v+=0.75; x.v*=2.0; x.v-=0.5; x.v/=3.0; int(x.v*10.0)',expected=25)
evaluate('struct P { v:float }; mut x=P{v:1.5}; x.v%=2.0; 0',reject=True)

evaluate("len(io_source())",expected=0)
evaluate("io_source()",enabled=False,reject=True)
with tempfile.TemporaryDirectory() as folder:
    source=Path(folder)/'source поведение.r'
    source.write_text('len(io_source())')
    reply=subprocess.run([sys.argv[1],"--io",source],capture_output=True,check=True,timeout=10)
    assert int(reply.stdout)==len(os.fsencode(source))

# Process I/O is explicit and a child cannot inherit the interpreter's
# environment. Exercise both normal exit and forced reaping of a busy child.
for expr in ('io_spawn(u8_buf(3),3,1)', 'io_poll(u8_buf(8),1,1)',
             'io_reap(0,1)', 'io_random(u8_buf(4),1,3)'):
    evaluate(expr,enabled=False,reject=True)
for expr in ('io_spawn(u8_buf(3),4,1)', 'io_spawn(u8_buf(3),3,1)',
             'io_spawn(u8_buf(3),3,-1)','io_poll(u8_buf(8),2,0)',
             'io_reap(0,1)','io_reap(-1,1)','io_random(u8_buf(4),1,4)'):
    evaluate(expr,expected=-22)
evaluate('mut v=u8_buf(3);u8_write_str(v,0,"abc");io_spawn(v,3,1)',expected=-22)
evaluate('mut v=u8_buf(9);u8_write_str(v,0,"/bin/cat");io_spawn(v,9,2)',expected=-22)
evaluate('mut v=u8_buf(33);v[0]=91;io_random(v,1,32);v[0]',expected=91)
evaluate("""
mut buf=u8_buf(128)
u8_write_str(buf,0,"/usr/bin/env")
u8_write_str(buf,13,"RUSH_TEST=only")
let proc=io_spawn(buf,28,1)
let fd=proc&4294967295
mut p=u8_buf(8)
for i in irange(0,4) { p[i]=fd>>(8*i) }
p[4]=1
let ready=io_poll(p,1,3000)
let n=io_read(fd,buf,0,128)
io_close(fd)
io_reap(proc>>32,1)
ready==1 && n==15 && u8_eq(buf,0,14,"RUSH_TEST=only") && buf[14]==10
""",expected=1)
evaluate("""
mut buf=u8_buf(16)
u8_write_str(buf,0,"/bin/cat")
let proc=io_spawn(buf,9,1)
let fd=proc&4294967295
let waiting=io_reap(proc>>32,0)
let n=io_write(fd,buf,0,8)
mut p=u8_buf(8)
for i in irange(0,4) { p[i]=fd>>(8*i) }
p[4]=1
let ready=io_poll(p,1,3000)
let read=io_read(fd,buf,8,8)
let status=io_reap(proc>>32,1)
io_close(fd)
waiting == -35 && n==8 && ready==1 && read==8 && u8_eq(buf,8,8,"/bin/cat") && status==9
""",expected=1)

# Arrays of struct references support indexing from local and struct
# fields. Unlike primitive buffers, their OOB read result is the seed.
record="struct Item {x:int} struct Store {slots:Item[]} "
evaluate(record+"""
fn make(n:int)->Item[] {return array(n, Item{x:9})}
fn read(a:Item[], i:int)->int {return a[i].x}
mut s=Store{slots:make(6)}
s.slots[1]=Item{x:50}
s.slots[7]=Item{x:111}
mut el=s.slots[1]
el.x+=1
read(s.slots,1)+read(s.slots,-1)+read(s.slots,8)+len(s.slots)
""",enabled=False,expected=75)
evaluate(record+'let a=array(0,Item{x:10});a[0].x',expected=10)
evaluate(record+'mut a=array(65,Item{x:8});for i in irange(0,65){a[i]=Item{x:i}}; a[64].x+a[1].x+a[-1].x',expected=73)
for invalid in ('a[0]=1','a[0]+=1','a[0]=Store{slots:a}','buf_fill(a,3)',
                'buf_copy(a,1,a,0,1)','a.x','array(2,i64_buf(1))','array(2,a)','Store{slots:1}',
                'mut s=Store{slots:a};s.slots[1]=3','mut b=i64_buf(3);b[0]=a'):
    evaluate(record+'mut a=array(4,Item{x:2});'+invalid,reject=True)
evaluate("io_region(255);let a=u8_buf(7);io_region(0);io_reset(255)",expected=0)
for expr in ('io_listen("127.0.0.1",0,4)','io_dial("127.0.0.1",1)','io_accept(0)','io_socket(0,1)','io_shutdown(0,0)'):
    evaluate(expr,enabled=False,reject=True)
for expr in ('io_listen("127.0.0.1",65536,1)','io_listen("127.0.0.1",1,0)',
             'io_dial("",1)','io_dial("localhost",-1)','io_accept(-1)','io_socket(1,10)','io_shutdown(2,3)'):
    evaluate(expr,expected=-22)
for host in ("127.0.0.1","::1"):
    evaluate("""
let host=io_arg(0)
let server=io_listen(host,0,4)
let port=io_socket(server,1)
let client=io_dial(host,port)
mut poll=u8_buf(8)
for i in irange(0,4) {poll[i]=server>>(8*i)}
poll[4]=1
let ready=io_poll(poll,1,2000)
let fd=io_accept(server)
let ok=io_socket(client,0)
mut buf=u8_buf(64)
u8_write_str(buf,0,"ping")
let n=io_write(client,buf,0,4)
io_shutdown(client,1)
for j in irange(0,4) {poll[j]=fd>>(8*j)}
let response=io_poll(poll,1,2000)
let size=io_read(fd,buf,4,16)
io_close(client)
io_close(fd)
io_close(server)
server>=0 && port>0 && ready==1 && fd>=0 && ok==0 && response==1 && n==4 && size==4 && u8_eq(buf,4,4,"ping")
""",host,expected=1)

# Region-owned private mappings support arbitrary file slices. The fd can
# close immediately. A write to the returned view must never alter the file.
with tempfile.TemporaryDirectory() as root:
    filename = Path(root)/"mapped"
    filename.write_bytes(bytes(range(256))*256)
    evaluate("""
let fd=io_open(io_arg(0),0)
let x=io_map(fd,0,65536)
mut count=0
for i in irange(0,2500) {
  io_region(17)
  mut a=io_map(fd,i+1,32769)
  if len(a)==32769 && a[32768]==((i+1)&255) {count+=1}
  a[0]=42
  io_region(0)
  io_reset(17)
}
let failure=len(io_map(fd,-1,1))+len(io_map(fd,65536,1))+len(io_map(fd,1,-1))+len(io_map(-1,0,1))
io_close(fd)
count==2500 && x[137]==137 && failure==0
""",filename,expected=1)
    assert filename.read_bytes() == bytes(range(256))*256
    evaluate('io_rmdir(io_arg(0))<0',root,expected=1)
    filename.unlink()
    evaluate('io_rmdir(io_arg(0))',root,expected=0)
for bad in ['io_map(0,1,2)','io_zstd(1,u8_buf(1),0,1,u8_buf(1))','io_rmdir("/x")']:
    evaluate(bad,enabled=False,reject=True)
evaluate("""
mut x=u8_buf(2000)
mut y=u8_buf(3000)
mut z=u8_buf(2000)
u8_write_str(x,1,"hello")
let n=io_zstd(2,x,1,1999,y)
n== -2 || (n>0 && n<100 && io_zstd(0,y,0,n,z)==1999 &&
io_zstd(1,y,0,n,z)==1999 && u8_eq(z,0,5,"hello") && io_zstd(1,y,1,n,z)== -22 &&
io_zstd(1,y,0,n,u8_buf(1))== -22 && io_zstd(1,y,-1,n,z)== -22 && io_zstd(2,y,0,n,y)== -22)
""",expected=1)

for size,mask in [(2,65535),(4,4294967295),(8,-1)]:
    evaluate(f"""mut b=u8_buf(10)
    u8_put_le(b,1,{size},-1)=={size+1} && u8_le(b,1,{size})=={mask} &&
    b[0]==0 && b[{size+1}]==0 && u8_le(b,10,{size})== -1 &&
    u8_put_le(b,-1,{size},4)== -1 && u8_put_le(b,9,{size},4)== -1 && b[9]==0
    """,enabled=False,expected=1)
evaluate('u8_le(u8_buf(8),0,3)',enabled=False,expected=-1)
evaluate('u8_le(i64_buf(8),0,4)',enabled=False,reject=True)
evaluate('u8_put_le(u8_buf(8),0,4,"x")',enabled=False,reject=True)

# RFC 8439 §2.8.2, plus authentication failure, zero length and range checks.
def bytes_expr(name, data):
    return f'mut {name}=u8_buf({len(data)});'+''.join(f'{name}[{i}]={v};' for i,v in enumerate(data))

plaintext=b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
ciphertext=bytes.fromhex(
    'd31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee'
    '62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b6'
    '7ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585'
    '808b4831d7bc3ff4def08e4b7a9de576d26586cec64b6116'
    '1ae10b594f09e26a7e902ecbd0600691')
prefix=(bytes_expr('k',bytes(range(128,160)))+bytes_expr('iv',bytes.fromhex('070000004041424344454647'))+
        bytes_expr('a',bytes.fromhex('50515253c0c1c2c3c4c5c6c7'))+bytes_expr('msg',b'!'+plaintext)+
        'mut enc=u8_buf(130);mut dec=u8_buf(114);')
test=prefix+'let n=io_aead(0,k,iv,a,msg,1,114,enc);let ok=n==130 && '+ ' && '.join(
    f'enc[{i}]=={x}' for i,x in enumerate(ciphertext))
test+=' && io_aead(1,k,iv,a,enc,0,130,dec)==114 && '+ ' && '.join(f'dec[{i}]=={x}' for i,x in enumerate(plaintext))
test+=';enc[129]+=1;n== -2 || (ok && io_aead(1,k,iv,a,enc,0,130,dec)== -5)'
evaluate(test,expected=1)
evaluate(prefix+'''let z=u8_buf(0);let t=io_aead(0,k,iv,z,z,0,0,enc)
t== -2 || (t==16 && io_aead(1,k,iv,z,enc,0,t,u8_buf(0))==0)''', expected=1)
for args in ('1,k,iv,a,msg,0,15,dec','0,k,k,a,msg,0,0,enc','0,iv,iv,a,msg,0,0,enc','0,k,iv,a,msg,2,114,enc',
             '0,k,iv,a,msg,-1,114,enc','0,k,iv,a,msg,0,114,dec','0,k,iv,a,msg,0,2,msg','2,k,iv,a,msg,0,2,dec'):
    evaluate(prefix+'io_aead('+args+')',expected=-22)
evaluate(prefix+'io_aead(0,k,iv,a,msg,0,2,0)',reject=True)
evaluate(prefix+'io_aead(0,k,iv,a,msg,0,2,enc)',enabled=False,reject=True)
import gzip
gz=gzip.compress(b'factor'*40,mtime=0)
evaluate(bytes_expr('b',b'.'+gz+b'!')+f'''
mut plain=u8_buf(240);mut v=u8_buf(300)
let n=io_gzip(1,b,1,{len(gz)},plain)
let m=io_gzip(10,plain,0,n,v)
n==240 && u8_eq(plain,234,6,"factor") && m>0 && m<100 &&
io_gzip(1,v,0,m,plain)==240 && io_gzip(1,v,0,m+1,plain)== -22 &&
io_gzip(1,v,0,m-1,plain)== -22 && io_gzip(1,v,0,m,u8_buf(239))== -22 &&
io_gzip(1,b,1,{len(gz)},b)== -22 && io_gzip(1,b,-1,4,plain)== -22
''',expected=1)
evaluate('io_gzip(1,u8_buf(1),0,1,u8_buf(4))',enabled=False,reject=True)

RUSH_TESTS = Path(__file__).resolve().parents[1] / "rush"
evaluate((RUSH_TESTS / "bitmap_checks.r").read_text(), expected=1337)
evaluate((RUSH_TESTS / "scatter_checks.r").read_text(), expected=1337)
evaluate("io_scatter32(u8_buf(0),0,0,i64_buf(0),0,0)", reject=True)
evaluate("io_instance(i64_buf(4))", reject=True)
evaluate("io_template(13)", reject=True)
evaluate("struct X { p:str } let x=io_template(X{p:\"s\"}) len(x)", reject=True)
evaluate((RUSH_TESTS / "template_checks.r").read_text(), expected=1337)
evaluate((RUSH_TESTS / "gather_checks.r").read_text(), expected=1337)
evaluate((RUSH_TESTS / "vector_checks.r").read_text(), expected=1337)
evaluate('io_mask64(i64_buf(1),0,1,1,2,i64_buf(1))', enabled=False, reject=True)
evaluate('io_mask64(i64_buf(1),0,1,1,2,u8_buf(1))', reject=True)
evaluate('io_compact64(i64_buf(1),0,1,u8_buf(1),i64_buf(1))', reject=True)
