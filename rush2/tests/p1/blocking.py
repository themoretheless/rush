"""macOS arm64: fail each setsockopt on an actual loopback socket."""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    work = pathlib.Path(tmp)
    lib = work / 'std'
    shutil.copytree('std', lib)
    with (lib / 'net.rush').open('a') as net:
        net.write("""
@trusted("tests/p1/blocking.py") extern fn fcntl(fd: int, cmd: int) -> int uses none
impl Socket {
    pub fn test_flags(self) -> int { fcntl(self.fd.n, 3) } // F_GETFL
    pub fn test_blocking(self) -> bool { self.blocking }
}
""")
    src = work / 'blocking.rush'
    src.write_text("""
fn main() ! Error {
    let l = net.listen("127.0.0.1:0")?
    let a = net.connect("127.0.0.1", l.port())?
    mut b = l.accept()?
    for blocking in [false, true] {
        if blocking { b.set_blocking(50)? }
        let flags = b.test_flags()
        assert flags >= 0 && ((flags & 4) == 0) == blocking // O_NONBLOCK
        for ms in [37, 41] {
            match b.set_blocking(ms) {
                Err(e) => { assert e.kind == Denied }
                Ok(_) => { assert false }
            }
            assert b.test_flags() == flags
            assert b.test_blocking() == blocking
        }
        a.write(b"x")?
        mut buf = [u8(0); 1]
        assert b.read(mut buf)? == 1 && buf[0] == 120
    }
    print("ok blocking socket flags and state after receive and send failures")
}
""")
    hook = work / 'timeout.dylib'
    subprocess.run(['clang', '-dynamiclib', 'tests/p1/blocking.c', '-o', hook], check=True)
    exe = work / 'blocking'
    subprocess.run([sys.argv[1], '--std', lib, 'build', src, '-o', exe], check=True)
    subprocess.run([exe], env=dict(os.environ, DYLD_INSERT_LIBRARIES=str(hook)), timeout=10, check=True)
