#!/usr/bin/env python3
"""programs.py [--rush FILE | --with COMMAND] [NAME...]: runs tests/sys/run/*.rush and compares what they print with NAME.out.

Each program runs in a new empty folder. Lines at its beginning say how:
  // rights: allow fs.read:data/     what it may do (docs/system.md, section 3), one line for each; without one: everything
  // server                          its files, connections and programs are opened by a server (section 4), here server.py
  // args: a "b c"                   its arguments
  // input: text\\n                   its standard input, with escapes of Python; without this line it is empty
Standard error stands behind the output. $ROOT is the folder, $TIME the time of a line of a log. UPDATE=1 writes the results instead of comparing them. COMMAND is what runs a file, by default the
reference model (onmodel.py); it gets --rights TEXT or --channel N, the file and the arguments. --rush: the compiler that translates them, with the library of
this tree; it gets the rights as --allow.
"""
import difflib
import glob
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)


RUSH = []


def run(command, path):
    head = re.findall(r"^// (rights|args|input|server)(?:: (.*))?$", open(path).read().split("\nfn ")[0], re.M)
    root = os.path.realpath(tempfile.mkdtemp(prefix="rush-sys-"))
    env = dict(os.environ, SYS_TEST="value", TMPDIR=root + "/tmp")
    os.mkdir(root + "/tmp"), os.mkdir(root + "/work")
    args = shlex.split(" ".join(v for k, v in head if k == "args"))
    given = "".join(v for k, v in head if k == "input").encode().decode("unicode_escape").encode()
    rights = [v.replace("$ROOT", root) for k, v in head if k == "rights"]
    argv = list(command)
    try:
        if ("server", "") in head:
            import server
            out = server.run(argv, path, args, rights, root, given, env)
        else:
            if RUSH and rights:
                argv += ["--std", os.path.join(HERE, "../../std")]
                for r in [r[6:] for r in rights if r.startswith("allow ")]:
                    argv += ["--only-allow", r]
                env["HOME"] = root + "/home"
            elif RUSH:                                            # an executable may do everything
                p = subprocess.run([RUSH[0], "build"] + argv[2:] + ["--std", os.path.join(HERE, "../../std"), "-o", root + "/program", path], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=120)
                if p.returncode:
                    return p.stdout.decode("utf-8", "replace")
                argv, path = [root + "/program"], None
            elif rights:
                argv += ["--rights", "\n".join(["home " + root + "/home", "root " + root + "/work", "conf " + root + "/conf"] + rights)]
            p = subprocess.run(argv + ([path] if path else []) + args, input=given, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=root + "/work", env=env, timeout=120)
            out = p.stdout + p.stderr + (b"" if p.returncode == 0 else b"status %d\n" % p.returncode)
    except subprocess.TimeoutExpired as e:
        out = (e.output or b"") + b"took more than two minutes\n"
    finally:
        shutil.rmtree(root, ignore_errors=True)
    text = out.decode("utf-8", "replace").replace(root, "$ROOT")
    return re.sub(r'"time":"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z"', '"time":"$TIME"', text)


def main():
    argv = sys.argv[1:]
    command = [sys.executable, os.path.join(HERE, "onmodel.py")]
    if argv and argv[0] == "--with":
        command = shlex.split(argv[1])
        argv = argv[2:]
    if argv and argv[0] == "--rush":
        RUSH.append(os.path.abspath(argv[1]))
        command = [os.path.abspath(argv[1]), "run"] + os.environ.get("RUSH_HOW", "").split()
        argv = argv[2:]
    names = argv or sorted(os.path.basename(p)[:-5] for p in glob.glob(HERE + "/run/*.rush"))
    failed = []
    for n in names:
        path = "%s/run/%s.rush" % (HERE, n)
        at = time.time()
        got = run(command, path)
        if os.environ.get("UPDATE"):
            open(path[:-5] + ".out", "w").write(got)
            print("%-12s written, %.1f s" % (n, time.time() - at))
            continue
        want = open(path[:-5] + ".out").read() if os.path.exists(path[:-5] + ".out") else ""
        if not want.strip() or got != want:
            failed.append(n)
            print("%s: %s" % (n, "differs" if want.strip() else "nothing is expected"))
            print("".join(list(difflib.unified_diff(want.splitlines(True), got.splitlines(True), "expected", "got"))[:40]))
    print("programs: %d ran, %d failed" % (len(names), len(failed)))
    return 1 if failed or not names else 0


sys.exit(main()) if __name__ == "__main__" else None
