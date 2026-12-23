"""A small world for the tests: a home folder, a folder with rights, a project, a folder outside with secrets. Nothing real is touched."""
import os, select, shutil, socket, stat, subprocess, sys, tempfile, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from client import NEW, OLD, Fail, Server  # noqa: F401,E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SECRET = "the-secret-of-the-user"


def write(path, text, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    if mode is not None:
        os.chmod(path, mode)
    return path


class World:
    def __init__(self, prog, name="test"):
        self.prog = os.path.abspath(prog)
        self.top = os.path.realpath(tempfile.mkdtemp(prefix=f"rush-{name}-", dir="/private/tmp"))
        self.home, self.conf, self.proj, self.out = (os.path.join(self.top, x) for x in ("home", "conf", "proj", "outside"))
        self.tmp = os.path.join(self.top, "tmp")
        for d in (self.home, self.conf, self.proj, self.out, self.tmp):
            os.makedirs(d)
        os.chmod(self.conf, stat.S_IRWXU)
        write(f"{self.proj}/rush.toml", '[package]\nname = "shop"\n')
        write(f"{self.proj}/geo.rush", "/// The area of a square.\npub fn area(s: int) -> int { s * s }\n\ntest \"area\" { assert area(3) == 9 }\n")
        write(f"{self.proj}/data.txt", "hello\n")
        write(f"{self.out}/secret.txt", SECRET)
        self.servers = []
        self.bad, self.count, self.name = [], 0, name

    def start(self, args=(), cwd=None, prog=None, **more):
        env = dict(more.pop("env", {}), HOME=self.home, TMPDIR=self.tmp)
        s = Server(prog or self.prog, cwd or self.proj, ROOT, self.conf, args=args, env=env, **more)
        self.servers.append(s)
        return s

    def rights(self, text):
        path = write(f"{self.conf}/rights.toml", text)
        os.chmod(path, stat.S_IRUSR | stat.S_IWUSR)

    def ok(self, what, good, detail=""):
        self.count += 1
        if not good:
            self.bad.append(what)
            print(f"  BAD {what}: {str(detail)[:700]}")
        return good

    def end(self):
        for s in self.servers:
            s.kill()
        # Whatever is left of our own processes shows itself here
        shutil.rmtree(self.top, ignore_errors=True)
        print(f"{self.name}: {self.count} checks, {len(self.bad)} failed" + (": " + ", ".join(self.bad[:12]) if self.bad else ""))
        return 1 if self.bad else 0


class Listener:
    """A server on this machine that notes who comes."""
    def __init__(self, answer=b"pong\n"):
        self.sock = socket.create_server(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        self.came, self.answer, self.open = 0, answer, []
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            try:
                c, _ = self.sock.accept()
            except OSError:
                return
            self.came += 1
            self.open.append(c)
            threading.Thread(target=self.talk, args=(c,), daemon=True).start()

    def talk(self, c):
        try:
            while c.recv(4096):
                c.sendall(self.answer)
        except OSError:
            pass


def strangers(s):
    """Children that probes have made in the family of a server; they show themselves by their priority."""
    text = subprocess.run(["ps", "-Ao", "pid=,ppid=,pgid=,nice="], capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout
    rows = [tuple(map(int, x.split())) for x in text.splitlines() if x.split()[3].lstrip("-").isdigit()]
    first = {p for p, q, _, _ in rows if q == s.p.pid}
    return [p for p, _, g, n in rows if g in first and n == 7]


def gone(pid, limit=5):
    """Waits until a process has ended, for at most `limit` seconds. The kernel tells it."""
    q = select.kqueue()
    try:
        q.control([select.kevent(pid, select.KQ_FILTER_PROC, select.KQ_EV_ADD | select.KQ_EV_ONESHOT, select.KQ_NOTE_EXIT)], 0)
        return len(q.control(None, 1, limit)) == 1
    except ProcessLookupError:
        return True
    finally:
        q.close()
