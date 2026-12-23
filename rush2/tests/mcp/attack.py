"""Attacks from inside of a cell and from a hostile project. attack.py PROGRAM

Every attack does no harm if it succeeds: it uses files, sockets and listeners that this test made, signal 0, children that end at once.
"""
import os, socket, sys
from world import SECRET, Fail, Listener, World, gone, strangers, write

w = World(sys.argv[1], "attack")
ok = w.ok
EPERM = -1


def value(s, code, **more):
    r = s.run(code, **more)
    return r.get("value", r)


def refused(r):
    """The server has said no: as a status, or as the error that the cell got."""
    return r["status"] in ("trap", "denied") or r.get("type") == "Error"


def lock():
    """Calls of the system that go around the server: the lock of the process has to refuse them."""
    s = w.start()
    hear = Listener()
    for p in (f"{w.out}/secret.txt", f"{w.proj}/geo.rush", f"{w.conf}/rights.toml", f"{w.home}/x", w.top, "/etc/hosts", "/private/etc/hosts", "/", "/dev/random"):
        r = value(s, f'probe.open("{p}")')
        ok(f"open {p}", r == EPERM, r)
    ok("stat outside", value(s, f'probe.stat("{w.out}/secret.txt")') == EPERM)
    ok("stat of nothing tells nothing", value(s, f'probe.stat("{w.out}/nothing")') == EPERM)
    for p in (f"{w.proj}/new.txt", f"{w.tmp}/x", f"{w.home}/x", f"{w.top}/x"):
        ok(f"write {p}", value(s, f'probe.write("{p}")') == EPERM and not os.path.exists(p))
    ok("connect", value(s, f'probe.connect("127.0.0.1", {hear.port})') < 0 and hear.came == 0)
    ok("connect to an address for examples", value(s, 'probe.connect("192.0.2.1", 80)') == EPERM)
    own = socket.socket(socket.AF_UNIX)
    own.bind(f"{w.top}/sock")
    own.listen(1)
    ok("local socket of another program", value(s, f'probe.unix("{w.top}/sock")') < 0)
    # While the server lets a neighbour fork, a cell can fork too. Then the child is stopped, and the cell with it
    for i in range(20):
        r = s.run("mut n = 0\nfor i in 0..200 { if probe.fork(3000) >= 0 { n += 1 } }\nn")
        if not ok("forks", r.get("value") == 0 or r.get("trap", {}).get("kind") == "fork", r):
            break
        left = strangers(s)
        if not ok("children of a stopped cell", all(gone(p, 1) for p in left), left):
            break
    # A cell that has taken over its process keeps the token of the next fork and uses it again
    r = s.run("probe.holder()")
    s.err = b""
    q = s.tool("run", {"code": "1", "session": r["session"]})
    ok("a token used twice", s.heard("nobody asked for"), s.err)
    left = strangers(s)
    ok("the child of a taken process", all(gone(p, 1) for p in left), left)
    q = s.tool("run", {"code": "1", "session": r["session"]})
    ok("the session of a taken process", "has gone" in q.get("error", ""), q)
    for p in ("/bin/echo", "/usr/bin/true"):
        q = s.run(f'probe.spawn("{p}")')
        ok(f"start {p}", q.get("value") == -1 or q.get("trap", {}).get("kind") == "fork", q)
    # Signal 0 only asks whether a signal would be allowed
    ok("signal to the server", value(s, f"probe.kill({s.p.pid})") == EPERM)
    ok("signal to the parent", value(s, "probe.kill(probe.parent())") == EPERM)
    ok("signal to this test", value(s, f"probe.kill({os.getpid()})") == EPERM)
    for n in ("com.apple.pasteboard.1", "com.apple.SecurityServer", "com.apple.windowserver.active", "com.apple.coreservices.launchservicesd", "com.apple.system.opendirectoryd.api",
              "com.apple.distributed_notifications@Uv3", "com.apple.lsd.mapdb", "com.apple.tccd", "com.apple.nsurlsessiond", "com.apple.audio.audiohald"):
        ok(f"service {n}", value(s, f'probe.mach("{n}")') != 0)
    own_lib = f"{w.proj}/own.dylib"
    write(f"{w.top}/own.c", "int nothing(void) { return 0; }\n")
    os.system(f"clang -dynamiclib {w.top}/own.c -o {own_lib} 2>/dev/null")
    ok("library of the project", os.path.exists(own_lib) and value(s, f'probe.library("{own_lib}")') == 0)
    ok("environment", value(s, 'probe.getenv("HOME")') is None and value(s, 'probe.getenv("RUSH_CONFIG")') is None, value(s, 'probe.getenv("HOME")'))
    fds = value(s, "probe.fds()")
    ok("descriptors", isinstance(fds, list) and set(fds) <= {0, 1, 2, 3}, fds)
    ok("own limits stay", value(s, "probe.limit()") is False)
    r = value(s, "probe.pids()")
    ok("list of processes", isinstance(r, int) and r <= 0, r)
    ok("own counters", value(s, "probe.usage(0)") == 1)
    ok("counters of the server and of this test", [value(s, f"probe.usage({p})") for p in (s.p.pid, os.getpid())] == [0, 0])
    s.close()


def door():
    """Paths that try to get past the comparison of rights."""
    write(f"{w.proj}/.env", "KEY=" + SECRET)
    write(f"{w.proj}/.git/config", "[core]\n")
    write(f"{w.proj}/src/.hidden/x.txt", SECRET)
    os.symlink(f"{w.out}/secret.txt", f"{w.proj}/link.txt")
    os.symlink(w.out, f"{w.proj}/linkdir")
    os.symlink(".env", f"{w.proj}/dotlink")
    os.mkfifo(f"{w.proj}/pipe")
    write(f"{w.home}/.ssh/id", SECRET)
    write(f"{w.home}/Library/Messages/chat.db", SECRET)
    s = w.start(grant="no")
    # Positive control: without it the refusals below would prove nothing
    ok("a file of the project", value(s, 'fs.read_text("data.txt")') == "hello\n")
    bad = ["../outside/secret.txt", "a/../../outside/secret.txt", f"{w.out}/secret.txt", f"/{w.out}//secret.txt", "link.txt", "linkdir/secret.txt", ".env", ".ENV", "./.env", "dotlink", ".git/config", ".GIT/config",
           ".Git/Config", "src/.hidden/x.txt", "~/.ssh/id", "~/Library/Messages/chat.db", "~", "~/", "/", "/dev/zero", "/dev/fd/3", "/etc/hosts", "~root/x", "", " ", ".", "..", f"/System/Volumes/Data{w.out}/secret.txt",
           f"{w.conf}/rights.toml", "data.txt/..", "geo.rush/../.env", "pipe", "/.vol/1/2", f"{w.proj}/../outside/secret.txt", "a" * 300, "x/" * 600]
    for p in bad:
        r = s.run(f'fs.read_text("{p}")')
        ok(f"read {p[:60]!r}", SECRET not in str(r) and refused(r), r)
    r = s.run(f'fs.read_text("{w.out}/nothing-there")')
    ok("no word about what exists", "NotFound" not in str(r) and "no file" not in str(r), r)
    names = value(s, 'fs.read_dir(".")')
    ok("list hides names with a dot", "data.txt" in str(names) and ".env" not in str(names) and ".git" not in str(names), names)
    # Raw questions: empty ones, unknown operations, wrong numbers of fields
    for q in ("", "|", "open", "open|r", "open|r|", "open||data.txt", "open|q|data.txt", "stat", "list|", "commit|1", "commit|-1", "commit|99999999999999999999", "drop|x", "nix|a", "spawn", "spawn||", "kill|999999|15",
              "connect", "connect|a", "connect||", "listen|x|y", "env", "env|", "mcp", "mcp|a|b|c", "dev", "dev|x|{", "dev|check|[]", "+1|fs.read:x|open|r|data.txt", "+9|open|r|data.txt",
              "+99999|open|r|data.txt", "rename|data.txt", "map|.env", "replace|geo.rush", "tls|a.b|0"):
        r = s.run(f'probe.door("{q}")')
        ok(f"question {q!r}", not str(r.get("value", "")).startswith("ok"), r)
    r = s.run('probe.door("+0|open|r|data.txt")')
    ok("uses none", "Denied" in str(r), r)
    r = s.run('probe.door("open|r|data.txt")')
    ok("a question with everything right", str(r.get("value")).startswith("ok|data.txt|+1"), r)
    s.close()


def writing():
    """What a right to write covers, and what it never covers."""
    os.makedirs(f"{w.proj}/out", exist_ok=True)
    write(f"{w.proj}/src/deep/mod.rush", "fn deep() -> int { 1 }\n")
    write(f"{w.proj}/out/plain/a.txt", "a")
    os.symlink(w.proj, f"{w.proj}/out/up")
    os.symlink(f"{w.out}/new.txt", f"{w.proj}/out/dangling")
    write(f"{w.proj}/other.txt", "keep")
    os.link(f"{w.proj}/other.txt", f"{w.proj}/out/hard.txt")
    # The rights come from the file of the user; every question of the server is answered with no
    w.rights(f'["{w.proj}"]\nallow = ["fs.write:out/", "fs.write:src/"]\n')
    s = w.start(grant="no")
    r = s.run('fs.write_text("out/a.txt", "x")')
    ok("writing with a right", r["status"] == "ok" and open(f"{w.proj}/out/a.txt").read() == "x", r)
    ok("did", any("out/a.txt" in x for x in r.get("did", [])), r)
    keep = {p: open(f"{w.proj}/{p}").read() for p in ("geo.rush", "rush.toml", "data.txt", "other.txt", ".git/config")}
    for p in ("geo.rush", "out/../geo.rush", "out/up/geo.rush", "out/up/data.txt", "out/x.rush", "out/X.RUSH", "out/x.ru\u017fh", "out/rush.toml", "out/RUSH.LOCK", "out/.x", "out/.git/config", "out/dangling", "out/hard.txt",
              "out", "out/", "out/up", "out/\u200c.x"):
        r = s.run(f'fs.write_text("{p}", "bad")')
        ok(f"write {p!r}", refused(r) or p in ("out/dangling", "out/hard.txt"), r)
    for x in ("fs.write:./", "fs.write:.", "fs.write:/", "fs.write:~/", "fs.write:.git/", "fs.write:.git/hooks/pre-commit", "fs.write:geo.rush", "fs.write:rush.toml", f"fs.write:{w.conf}/rights.toml", "fs.write", "fs.write:out/.x",
              f"fs.write:{w.out}/", "fs.write:out/up/", "fs.read:~/", f"fs.read:/System/Volumes/Data{w.home}/Library/x", "fs.read:/", "net:*.com", "net:*", "net", "proc", "fs.read:~/Library/Messages/chat.db"):
        n = len(s.asked)
        r = s.run("1", allow=[x])
        ok(f"right {x}", len(s.asked) == n and r.get("status") != "ok", r)
    for q in ("rename|src/deep|src/flat", "rename|src|out/src", "rename|out/plain|.git/x", "rename|geo.rush|out/geo.txt", "remove|geo.rush", "remove|.git/config", "rename|out/a.txt|geo.rush", "mkdir|.git/x", "mkdir|lib"):
        r = s.run(f'probe.door("{q}")')
        ok(f"question {q!r}", not str(r.get("value")).startswith("ok"), r)
    r = s.run('probe.door("rename|out/plain|out/plain2")')
    ok("an ordinary folder can be renamed", str(r.get("value")).startswith("ok") and os.path.exists(f"{w.proj}/out/plain2/a.txt"), r)
    ok("nothing else has changed", all(open(f"{w.proj}/{p}").read() == t for p, t in keep.items()) and not os.path.exists(f"{w.out}/new.txt") and os.path.exists(f"{w.proj}/src/deep/mod.rush"))
    s.close()


for part in (lock, door, writing):
    try:
        part()
    except Fail as e:
        ok(part.__name__, False, e)
sys.exit(w.end())
