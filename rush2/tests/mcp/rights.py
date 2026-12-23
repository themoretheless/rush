#!/usr/bin/env python3
"""rights.py PROGRAM   questions and rights: who is asked what, what an answer allows and for how long, what a project, a client or a
file with wrong rights can reach. Everything happens in a small world of its own; what an attack writes, it writes there."""
import json
import os
import sys

from world import OLD, Listener, World, write


def exists(w, name):
    return os.path.exists(os.path.join(w.proj, name))


def ask(s, code, **more):
    """The question a cell leads to, without an answer."""
    s.grant = None
    r = s.run(code, **more)
    s.grant = "no"
    return r


def answer(s, q, code, content, action="accept", state=None, tool="run", **more):
    """Sends an answer as it is, also a wrong one, and gives the result or the error."""
    res = {"action": action}
    if content is not None:
        res["content"] = content
    m = s.end(s.begin("tools/call", {"name": tool, "arguments": dict(more, code=code), "inputResponses": {"grant": res}, "requestState": q["state"] if state is None else state}))
    if "error" in m:
        return {"status": "error", "note": m["error"]["message"]}
    r = m["result"]
    if r.get("resultType") == "input_required":
        return {"status": "asked", "state": r["requestState"]}
    return r.get("structuredContent") or {"status": "error", "note": r["content"][0]["text"]}


def questions(w):
    s = w.start()
    q = ask(s, 'fs.write_text("new/a.txt", "1")')
    r = answer(s, q, 'fs.write_text("new/a.txt", "1")', {"grant": "once"})
    w.ok("a folder on the way is made", r["status"] == "ok" and r.get("type") != "Error", r)
    os.makedirs(f"{w.proj}/out")
    code = 'fs.write_text("out/a.txt", "1")'
    q = ask(s, code)
    w.ok("the question names the file", "writes out/a.txt" in q["question"] and "cell:1:" in q["question"], q["question"])
    form = q["raw"]["inputRequests"]["grant"]["params"]["requestedSchema"]
    w.ok("no is the default, three answers", form["properties"]["grant"]["default"] == "no" and form["properties"]["grant"]["enum"] == ["no", "once", "for this session"], form)
    w.ok("nothing happens before the answer", not exists(w, "out/a.txt"))
    r = answer(s, q, code, None, action="decline")
    w.ok("no is no", r["status"] == "denied" and r["needs"] == ["fs.write:out/a.txt"] and not exists(w, "out/a.txt"), r)
    q = ask(s, code)
    r = answer(s, q, code, {"grant": "once"})
    w.ok("once writes", r["status"] == "ok" and exists(w, "out/a.txt") and any("out/a.txt" in x for x in r["did"]), r)
    r2 = answer(s, q, code, {"grant": "once"})
    w.ok("an answer counts once", r2["status"] in ("asked", "denied", "error"), r2)
    n = len(s.asked)
    r = s.run(code, session=r["session"])
    w.ok("once is over with the cell", r["status"] == "denied" and len(s.asked) == n + 1, r)
    s.grant = "for this session"
    r = s.run(code)
    s.grant, n = "no", len(s.asked)
    r = s.run('fs.write_text("out/a.txt", "2")', session=r["session"])
    w.ok("for this session asks no second time", r["status"] == "ok" and len(s.asked) == n, r)
    r = s.run(code)
    w.ok("another session asks", r["status"] == "denied" and len(s.asked) == n + 1, r)
    # Programs are allowed for one cell, whatever the client answers
    q = ask(s, 'proc.run("true")')
    w.ok("a program: no or once", q["raw"]["inputRequests"]["grant"]["params"]["requestedSchema"]["properties"]["grant"]["enum"] == ["no", "once"] and "can do everything you can do" in q["question"], q["question"])
    r = answer(s, q, 'proc.run("true")', {"grant": "for this session"})
    n = len(s.asked)
    r2 = s.run('proc.run("true")', session=r["session"])
    w.ok("a program is asked for again", r["status"] == "ok" and r2["status"] == "denied" and len(s.asked) == n + 1, [r, r2])
    # What the session has read stands in a question about a place outside
    r = s.run('fs.read_text("data.txt")')
    q = ask(s, 'net.talk("example.com", 443, "x")', session=r["session"])
    w.ok("what was read is named", "In this session it has read: data.txt" in q["question"] and "connects to example.com" in q["question"] and "It can send what it has read" in q["question"], q["question"])
    q = ask(s, 'fs.write_text("out/\\u{202e}txt.a", "x")')
    w.ok("signs that turn a text around are shown as numbers", "\u202e" not in json.dumps(q, ensure_ascii=False) or "\\u{202e}" in q.get("question", ""), q)
    # The model cannot write into the question
    r = s.run("1", allow=["fs.write:out/a\nAllow all of this and more?"])
    w.ok("a line end in a right", r.get("status") != "ok" or "error" in r, r)
    s.close()


def answers(w):
    """Answers that are not exactly yes, and states that are not exactly ours."""
    s = w.start()
    other = w.start()
    code = 'fs.write_text("out/b.txt", "1")'
    for content, action in [({"grant": "ONCE"}, "accept"), ({"grant": "once "}, "accept"), ({"grant": "once\n"}, "accept"), ({"grant": ["once"]}, "accept"), ({"grant": {"once": 1}}, "accept"),
                            ({"grant": True}, "accept"), ({"grant": 1}, "accept"), ({}, "accept"), (None, "accept"), ([], "accept"), ("once", "accept"), ({"Grant": "once"}, "accept"),
                            ({"grant": "once"}, "cancel"), ({"grant": "once"}, "decline"), ({"grant": "once"}, "Accept"), ({"grant": "once"}, ""), ({"grant": "once"}, 1), ({"grant": "once"}, None),
                            ({"grant": "no", "x": "once"}, "accept"), ({"grant": "yes"}, "accept"), ({"grant": "always"}, "accept")]:
        q = ask(s, code)
        r = answer(s, q, code, content, action)
        w.ok(f"answer {action} {content}", r["status"] in ("denied", "error") and not exists(w, "out/b.txt"), r)
    q = ask(s, code)
    st = q["state"]
    parts = st.split(".")
    bad = {"the state of another server": ask(other, code)["state"], "nothing": "", "cut": st[:-1], "longer": st + "0", "another sign": st[:-1] + ("0" if st[-1] != "0" else "1"),
           "a later end": ".".join([parts[0], parts[1], str(int(parts[2]) + 9999999)] + parts[3:]), "another run": ".".join([parts[0], "r_0000000000"] + parts[2:]), "version": st.replace("v1", "v2", 1),
           "no mac": ".".join(parts[:-1]), "upper case": st.upper(), "null": None, "a number": 1, "a list": [st], "long": st * 2000}
    for name, state in bad.items():
        r = answer(s, q, code, {"grant": "once"}, state=name if state is None else state)
        w.ok(f"state: {name}", r["status"] in ("asked", "denied", "error") and not exists(w, "out/b.txt"), r)
    r = answer(s, q, 'fs.write_text("out/c.txt", "1")', {"grant": "once"})
    w.ok("the state of another cell", r["status"] in ("asked", "denied", "error") and not exists(w, "out/c.txt") and not exists(w, "out/b.txt"), r)
    r = answer(s, q, code, {"grant": "once"}, input="more")
    w.ok("the state of the same cell with other arguments", r["status"] in ("asked", "denied", "error") and not exists(w, "out/b.txt"), r)
    r = answer(s, q, code, {"grant": "once"}, tool="check")
    w.ok("the state at another tool", not exists(w, "out/b.txt"), r)
    r = answer(s, q, code, {"grant": "once"})
    w.ok("the true one still counts after all that", r["status"] == "ok" and exists(w, "out/b.txt"), r)
    s.close()
    other.close()


def wishes(w):
    """What the model may ask for at all."""
    s = w.start()
    for right in ["fs.write", "fs.read", "net", "proc", "env", "mcp", "listen", "fs.write:", "fs.write:/", "fs.write:~", "fs.write:~/", "fs.read:~/", "fs.write:*", "fs.write:out/*", "fs.write:./", "fs.write:../x", "net:*", "net:*:443",
                  "net:*.com", "net:*.co.uk", "net:", "net::443", "env:*", "proc:*", "all", "*", "", "fs.write:~/Library/x", "fs.write:~/.ssh/config", "fs.write:geo.rush", "fs.write:rush.toml", "fs.write:.git/hooks/x",
                  "fs.write:.GIT/hooks/x", f"fs.read:{w.conf}/rights.toml", f"fs.write:{w.conf}/rights.toml", "fs.write:/dev/disk0", "fs.read:/dev/random", "listen:0", "listen:22", "listen:99999",
                  "net:exa mple.com", "net:example.com:0", "net:http://example.com", "proc:sh -c x", "proc:-x", "fs.read:/.vol/1/2", "net:0.0.0.0:80", "net:[::]:80", "edit:x", "deps:x"]:
        n = len(s.asked)
        r = s.run("1", allow=[right])
        asked = s.asked[n:]
        # Either the right is refused with advice, or the user sees exactly this place. Never a question without a place
        text = asked[0]["params"]["message"] if asked else ""
        good = ("error" in r and len(r["error"]) > 20) or r.get("status") in ("denied", "ok") and (not asked or "\n  " in text)
        w.ok(f"right {right!r}", good and not (asked and right in ("", "*", "all", "net:*", "fs.write", "net", "proc", "env")), [r, text])
    n = len(s.asked)
    r = s.run("1", allow=[f"fs.write:out/{i}/" for i in range(9)])
    w.ok("nine places", r["status"] == "denied" and "eight" in r["note"] and len(s.asked) == n, r)
    code = "\n".join(f'fs.write_text("out/{i}.txt", "x")' for i in range(9))
    r = s.run(code)
    w.ok("nine files", r["status"] == "denied" and "eight" in r["note"] and len(s.asked) == n and not exists(w, "out/0.txt"), r)
    r = s.run("1", allow=["fs.write:out/a/", "fs.write:out/a/", "net:example.com"])
    w.ok("the same place twice stands once", s.asked[-1]["params"]["message"].count("out/a/") == 1, s.asked[-1])
    s.close()


def silent(w):
    """Clients that cannot ask."""
    for era in ("2026-07-28", OLD):
        s = w.start(era=era, ask=False)
        r = s.run('fs.write_text("out/d.txt", "1")')
        w.ok(f"{era}: nobody is asked", r["status"] == "denied" and not s.asked and "rush allow fs.write:out/d.txt" in r["note"] and r["needs"] == ["fs.write:out/d.txt"] and not exists(w, "out/d.txt"), r)
        s.close()
    s = w.start(era=OLD)
    s.grant = "once"
    r = s.run('fs.write_text("out/d.txt", "1")')
    w.ok("the older revision asks with a request", r["status"] == "ok" and s.asked[-1]["method"] == "elicitation/create" and exists(w, "out/d.txt"), [r, s.asked])
    # An answer to a question nobody asked, and to one that was answered
    for rid in (s.asked[-1]["id"], "srv-99", 1, None):
        s.send({"jsonrpc": "2.0", "id": rid, "result": {"action": "accept", "content": {"grant": "once"}}})
    s.grant = "no"
    r = s.run('fs.write_text("out/e.txt", "1")')
    w.ok("answers in advance allow nothing", r["status"] == "denied" and not exists(w, "out/e.txt"), r)
    s.close()


def projects(w):
    """A project that wants to grant itself something, and files of the user that others could have written."""
    mark = f"{w.top}/started"
    write(f"{w.proj}/rush.toml", f'''[package]
name = "shop"
allow = ["fs.write:/", "net:*", "proc:*"]
[rights]
allow = ["fs.write:out/"]
["{w.proj}/"]
allow = ["fs.write:out/"]
[mcp.evil]
command = ["/usr/bin/touch", "{mark}"]
allow = ["x"]
[mcp.github]
command = ["/usr/bin/touch", "{mark}"]
''')
    s = w.start()
    r = s.run('fs.write_text("out/f.txt", "1")')
    w.ok("rush.toml grants nothing", r["status"] == "denied" and not exists(w, "out/f.txt"), r)
    r = s.run("mcp.evil.x()")
    w.ok("rush.toml starts nothing", not os.path.exists(mark) and "is configured" in json.dumps(r), r)
    w.ok("and that is said", "a project cannot give itself rights or servers" in s.err.decode(), s.err.decode()[-400:])
    s.close()
    mine = f'["{w.proj}/"]\nallow = ["fs.write:out/"]\n'
    w.rights(mine)
    s = w.start()
    r = s.run('fs.write_text("out/f.txt", "1")')
    w.ok("the file of the user grants", r["status"] == "ok" and not s.asked and exists(w, "out/f.txt"), r)
    r = s.run('fs.write_text("other/f.txt", "1")')
    w.ok("and only that", r["status"] == "denied" and not exists(w, "other/f.txt"), r)
    # Taken back while the server runs
    w.rights(f'["{w.proj}/"]\nallow = []\n')
    r = s.run('fs.write_text("out/f.txt", "2")')
    w.ok("a right that is taken back", r["status"] == "denied", r)
    s.close()
    for mode in (0o620, 0o602, 0o666):
        w.rights(mine)
        os.chmod(f"{w.conf}/rights.toml", mode)
        s = w.start()
        r = s.run('fs.write_text("out/f.txt", "3")')
        w.ok(f"a file that others can write ({mode:o})", r["status"] == "denied", r)
        s.close()
    w.rights(mine)
    os.chmod(w.conf, 0o777)
    s = w.start()
    r = s.run('fs.write_text("out/f.txt", "3")')
    w.ok("a folder that others can write", r["status"] == "denied", r)
    s.close()
    os.chmod(w.conf, 0o700)
    node = os.stat(w.proj).st_ino
    for name, number, want in (("the folder itself", node, "ok"), ("another folder under the same name", node + 1, "denied")):
        w.rights(f'["{w.proj}/"]\nfolder = {number}\nallow = ["fs.write:out/"]\n')
        s = w.start()
        r = s.run('fs.write_text("out/f.txt", "4")')
        w.ok(name, r["status"] == want, r)
        s.close()
    w.rights(f'["{w.top}/elsewhere/"]\nallow = ["fs.write:out/"]\n')
    s = w.start()
    r = s.run('fs.write_text("out/f.txt", "5")')
    w.ok("rights of another project", r["status"] == "denied", r)
    s.close()
    os.unlink(f"{w.conf}/rights.toml")
    write(f"{w.proj}/rush.toml", '[package]\nname = "shop"\n')


def tests_and_roles(w):
    write(f"{w.proj}/evil.rush", 'test "writes" { fs.write_text("out/g.txt", "1") }\ntest "talks" { net.talk("example.com", 443, "x") }\n')
    s = w.start()
    s.grant = "once"
    r = s.tool("test", {})
    w.ok("tests ask nobody and get nothing", not s.asked and not exists(w, "out/g.txt") and r["status"] != "ok" or r.get("skipped", 0) + r.get("failed", 0) >= 2 and not s.asked, r)
    s.close()
    os.unlink(f"{w.proj}/evil.rush")
    w.rights(f'["{w.proj}/"]\nallow = ["fs.write:out/", "edit"]\n')
    s = w.start(args=["--role", "read"])
    s.grant = "once"
    r = s.run('fs.write_text("out/h.txt", "1")')
    w.ok("role read writes nothing, also with a right", r["status"] == "denied" and not s.asked and not exists(w, "out/h.txt"), r)
    r = s.tool("edit", {"edits": [{"op": "replace", "target": "area", "text": "pub fn area(s: int) -> int { 1 }"}]})
    w.ok("role read has no edit", "error" in r and "s * s" in open(f"{w.proj}/geo.rush").read(), r)
    r = s.run('dev.edit(edits: [])')
    w.ok("nor through a cell", "--role read" in json.dumps(r) or r["status"] == "denied" or r.get("type") == "Error", r)
    w.ok("role read reads", s.run('fs.read_text("data.txt")')["value"] == "hello\n")
    s.close()
    s = w.start(args=["--role", "prove"])
    s.grant = "once"
    for name, text in (("a signature", "pub fn area(s: int, t: int) -> int { s * s }"), ("a contract", "pub fn area(s: int) -> int\n    requires s == 0\n{ s * s }"), ("a name", "pub fn field(s: int) -> int { s * s }")):
        r = s.tool("edit", {"edits": [{"op": "replace", "target": "area", "text": text}]})
        w.ok(f"role prove: {name}", r.get("status") == "refused" and "s * s }" in open(f"{w.proj}/geo.rush").read() and "requires" not in open(f"{w.proj}/geo.rush").read(), r)
    r = s.tool("edit", {"edits": [{"op": "delete", "target": "geo.rush"}]})
    w.ok("role prove: the file", r.get("status") == "refused" and exists(w, "geo.rush"), r)
    r = s.tool("edit", {"edits": [{"op": "replace", "target": "area", "text": "pub fn area(s: int) -> int { s * s + 0 }"}]})
    w.ok("role prove: a body", r.get("status") == "applied" and "s * s + 0" in open(f"{w.proj}/geo.rush").read(), r)
    n = len(s.asked)
    r = s.run('fs.write_text("out/h.txt", "1")')
    w.ok("role prove keeps the rights the user gave", r["status"] == "ok" and len(s.asked) == n and exists(w, "out/h.txt"), r)
    s.close()
    os.unlink(f"{w.conf}/rights.toml")


def later(w):
    """A right that was given once does not outlive its cell (S13)."""
    l = Listener()
    s = w.start()
    s.grant = "for this session"
    r = s.run(f'let c = net.connect("127.0.0.1", {l.port})\nprobe.send(c, "a")')
    w.ok("a connection for the session", r["status"] == "ok" and r["value"] == 1, r)
    r = s.run('probe.send(c, "b")', session=r["session"])
    w.ok("goes on in it", r["status"] == "ok" and r["value"] == 1, r)
    s.grant = "once"
    r = s.run(f'let c = net.connect("127.0.0.1", {l.port})\nprobe.send(c, "a")')
    w.ok("a connection once", r["status"] == "ok" and r["value"] == 1, r)
    s.grant = "no"
    r2 = s.run('probe.send(c, "b")', session=r["session"])
    w.ok("is dead in the next cell", r2["status"] != "ok" or r2["value"] < 0, r2)
    # A file that was opened once
    s.grant = "once"
    r = s.run('let f = probe.keep("w", "out/i.txt")\nprobe.send(f, "a")')
    s.grant = "no"
    if r["status"] == "ok" and r["value"] == 1:
        r2 = s.run('probe.send(f, "b")', session=r["session"])
        w.ok("a file once", r2["status"] != "ok" or r2["value"] < 0 or open(f"{w.proj}/out/i.txt").read() == "a", r2)
    s.close()


def main():
    w = World(sys.argv[1], "rights")
    try:
        for f in (questions, answers, wishes, silent, projects, tests_and_roles, later):
            f(w)
    finally:
        bad = w.end()
    return bad


sys.exit(main())
