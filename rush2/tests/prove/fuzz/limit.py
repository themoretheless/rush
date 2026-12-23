"""A limit of memory for this program and for every program it starts: macOS ignores RLIMIT_AS, so a thread looks ten times a second.

    r = limit.run(cmd, seconds, cwd=...)   -> (status, stdout, stderr), status "time" or "memory" when it was ended
Import it first: from then on this program ends itself with status 137 when it takes more than MOST bytes."""
import ctypes
import os
import signal
import subprocess
import threading
import time

MOST = int(os.environ.get("LIMIT_MB", "2048")) << 20
os.environ.setdefault("RUSH_MEMORY_MB", "1024")
_c = ctypes.CDLL(None)
_running = {}


def size(pid):
    if hasattr(_c, "proc_pid_rusage"):
        u = (ctypes.c_uint64 * 40)()
        return u[9] if _c.proc_pid_rusage(pid, 0, u) == 0 else 0
    try: return int(open("/proc/%d/statm" % pid).read().split()[1]) * os.sysconf("SC_PAGE_SIZE")
    except OSError: return 0


def _look():
    while True:
        if size(os.getpid()) > MOST:
            for p in list(_running): _end(p)
            os.write(2, b"this program took too much memory\n")
            os._exit(137)
        for p in list(_running):
            if size(p) > MOST:
                _running[p] = "memory"
                _end(p)
        time.sleep(0.1)


def _end(pid):
    try: os.kill(pid, signal.SIGKILL)
    except OSError: pass


threading.Thread(target=_look, daemon=True).start()


def run(cmd, seconds, cwd=None):
    p = subprocess.Popen(cmd, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    _running[p.pid] = None
    try: out, err = p.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        p.kill()
        out, err = p.communicate()
        _running[p.pid] = "time"
    why = _running.pop(p.pid)
    return why or p.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")
