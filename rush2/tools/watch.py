#!/usr/bin/env python3
"""watch.py FOLDER [GB=6] [TOTAL=40]   ends processes of this folder that take too much memory: one of them more than GB, or all together more than
TOTAL (then the largest). Runs by itself for 12 hours, three times a second. A process belongs to the folder when its program lies in it or its working
directory does. The machine has restarted twice because a test took memory without end."""
import ctypes, os, signal, sys, time
folder, one, total = os.path.realpath(sys.argv[1]), float(sys.argv[2]) if len(sys.argv) > 2 else 6, float(sys.argv[3]) if len(sys.argv) > 3 else 40
C = ctypes.CDLL(None, use_errno=True); me = os.getpid(); uid = os.getuid()
def pids():
    a = (ctypes.c_int * 20000)(); n = C.proc_listallpids(a, ctypes.sizeof(a)); return [p for p in a[:max(n, 0)] if p > 1 and p != me]
def footprint(p):
    u = (ctypes.c_uint64 * 40)(); return u[9] / 2**30 if C.proc_pid_rusage(p, 0, u) == 0 else 0
def places(p):
    b = ctypes.create_string_buffer(4096); n = C.proc_pidpath(p, b, 4096); yield b.value.decode(errors='replace') if n > 0 else ''
    v = ctypes.create_string_buffer(2352); n = C.proc_pidinfo(p, 9, ctypes.c_uint64(0), v, 2352)       # PROC_PIDVNODEPATHINFO: 152 bytes, then the path
    yield v.raw[152:152 + 1024].split(b'\0')[0].decode(errors='replace') if n > 0 else ''
def ours(p): return any(os.path.realpath(x).startswith(folder) for x in places(p) if x)
end = time.time() + 12 * 3600
while time.time() < end and os.path.isdir(folder):
    big = [(footprint(p), p) for p in pids()]; big = sorted(((g, p) for g, p in big if g > 0.3 and ours(p)), reverse=True)
    kill = [x for x in big if x[0] > one] or (big[:1] if sum(g for g, _ in big) > total else [])
    for g, p in kill:
        name = next(places(p))
        try: os.kill(p, signal.SIGKILL); print(time.strftime('%H:%M:%S'), 'ended', p, '%.1f GB' % g, name, flush=True)
        except OSError: pass
    time.sleep(0.3)
