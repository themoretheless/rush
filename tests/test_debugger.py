import json
import os
import subprocess
import sys
import tempfile

BUILD_DIR = sys.argv[1] if len(sys.argv) > 1 else "build"
BIN = os.path.join(BUILD_DIR, "rush-asm")


def run_cli(args, stdin_text):
    res = subprocess.run(
        [BIN] + args,
        input=stdin_text,
        text=True,
        capture_output=True,
        timeout=15,
    )
    return res.returncode, res.stdout, res.stderr


def test_stepping_breakpoints_bt_list():
    code = """fn inner(a) {
    let b = a * 2
    breakpoint()
    return b + 1
}
fn outer(x) {
    let r = inner(x)
    return r + 10
}
mut n = 5
let res = outer(n)
res
"""
    # Check stepping, backtrace, breakpoints, list, locals, print
    cmds = "\n".join([
        "l",        # list at entry (<main>:10)
        "n",        # step over line 10 (`mut n = 5`) -> stop at line 11 (`let res = outer(n)`)
        "s",        # step into outer:7 (`let r = inner(x)`)
        "s",        # step into inner:2 (`let b = a * 2`)
        "bt",       # backtrace: inner -> outer -> <main>
        "locals",   # a = 5
        "b 8",      # breakpoint at outer line 8 (`return r + 10`)
        "bl",       # list breakpoints
        "c",        # hit explicit breakpoint() at line 3
        "p b",      # b = 10
        "d 8",      # delete breakpoint line 8
        "b 8",      # re-add breakpoint line 8
        "f",        # finish inner -> return to outer line 8 (hits bp 8 or step_out)
        "c",        # finish program
    ]) + "\n"
    rc, out, err = run_cli(["--debug", "-e", code], cmds)
    assert rc == 0, f"CLI test failed: rc={rc}\nstdout:\n{out}\nstderr:\n{err}"
    assert "[rush-dbg] stopped (entry) at <main>:10" in out, out
    assert "[rush-dbg] stopped (step) at inner:2" in out, out
    assert "#0 inner (line 2)" in out, out
    assert "#1 outer (" in out, out
    assert "#2 <main> (" in out, out
    assert "a: int = 5" in out, out
    assert "[rush-dbg] stopped (breakpoint) at inner:3" in out, out
    assert "b = 10" in out, out
    assert "[rush-dbg] breakpoint deleted at line 8" in out, out
    assert "[rush-dbg] breakpoint set at line 8" in out, out
    assert "[rush-dbg] stopped (breakpoint) at outer:8" in out, out
    lines = [ln.strip() for ln in out.strip().splitlines() if ln.strip()]
    assert lines[-1].split()[-1] == "21", f"expected final output 21, got {lines[-1]}\n{out}"


def test_live_set_int_and_float():
    code = """mut x = 10
mut y = 2.5
mut flag = 0
breakpoint()
let sum = float(x + flag) + y
sum
"""
    cmds = "\n".join([
        "c",            # jump to breakpoint() at line 4
        "set x = 40",
        "set y = 1.25",
        "set flag = true",
        "locals",
        "c",
    ]) + "\n"
    rc, out, err = run_cli(["--debug", "-e", code], cmds)
    assert rc == 0, f"live set failed: rc={rc}\nstdout:\n{out}\nstderr:\n{err}"
    assert "[rush-dbg] set x = 40" in out, out
    assert "[rush-dbg] set y = 1.25" in out, out
    assert "[rush-dbg] set flag = 1" in out, out
    assert "42.25" in out.splitlines()[-1], out


def test_live_eval_expr_with_helpers_and_types():
    code = """struct Pair { a: int, b: int }
fn scale(k, m) {
    return k * m
}
mut v = 6
mut f = 1.5
let s = "hi"
let p = Pair { a: 3, b: 4 }
breakpoint()
v
"""
    cmds = "\n".join([
        "c",
        "eval scale(v, 7) + 1",
        "eval f * 2.0",
        "eval s",
        "c",
    ]) + "\n"
    rc, out, err = run_cli(["--debug", "-e", code], cmds)
    assert rc == 0, f"live eval failed: rc={rc}\nstdout:\n{out}\nstderr:\n{err}"
    assert "=> 43" in out, out
    assert "=> 3" in out, out
    assert '=> "hi"' in out, out


def test_live_eval_fn_hotpatch_mid_loop():
    code = """fn step(x) {
    return x + 1
}
mut i = 0
mut acc = 0
while i < 4 {
    acc = acc + step(i)
    i = i + 1
}
acc
"""
    # Before patch: step(0)=1, step(1)=2 => acc=3 at i=2.
    # Hot-patch step(x) -> x + 100 for remaining i=2,3 => step(2)=102, step(3)=103 => acc = 3 + 102 + 103 = 208!
    cmds = "\n".join([
        "b 7",
        "c",    # iter 0 (i=0)
        "c",    # iter 1 (i=1)
        "c",    # iter 2 (i=2, acc=3)
        "locals",
        "eval fn step(x) { return x + 100 }",
        "d 7",
        "c",
    ]) + "\n"
    rc, out, err = run_cli(["--debug", "-e", code], cmds)
    assert rc == 0, f"eval fn hotpatch failed: rc={rc}\nstdout:\n{out}\nstderr:\n{err}"
    assert "[rush-dbg] patched function step" in out, out
    assert "acc: int = 3" in out, out
    assert out.strip().splitlines()[-1].split()[-1] == "208", out


def test_live_file_reload_and_error_recovery():
    v1 = """fn bonus(x) {
    return x + 1
}
mut acc = 0
mut i = 0
while i < 3 {
    acc = acc + bonus(i)
    i = i + 1
}
acc
"""
    v2_broken = """fn bonus(x) {
    return x + 1
}
let bad = 1 +
"""
    v2_fixed = """fn bonus(x) {
    return x * 10
}
mut acc = 0
mut i = 0
while i < 3 {
    acc = acc + bonus(i)
    i = i + 1
}
acc
"""
    with tempfile.NamedTemporaryFile("w", suffix=".r", delete=False) as tf:
        tf.write(v1)
        path = tf.name
    try:
        proc = subprocess.Popen(
            [BIN, "--debug-json", path],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )

        def read_event():
            while True:
                line = proc.stdout.readline()
                assert line != "", f"EOF waiting for event; stderr={proc.stderr.read()}"
                line = line.strip()
                if line.startswith("{"):
                    return json.loads(line)

        ev = read_event()
        assert ev["event"] == "stopped" and ev["reason"] == "entry"

        # Break on line 7 (`acc = acc + bonus(i)`) and run first iteration
        proc.stdin.write(json.dumps({"cmd": "break", "line": 7}) + "\n")
        proc.stdin.flush()
        assert read_event()["event"] == "breakpoint"

        proc.stdin.write(json.dumps({"cmd": "continue"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev["line"] == 7

        # Run one iteration so acc becomes 1 (bonus(0)=1), pause at line 7 with i=1
        proc.stdin.write(json.dumps({"cmd": "continue"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev["line"] == 7
        locs = {l["name"]: l["value"] for l in ev["locals"]}
        assert locs["acc"] == 1 and locs["i"] == 1, locs

        # Write broken v2 to disk -> reload should fail without crashing or losing state
        with open(path, "w") as f:
            f.write(v2_broken)
        proc.stdin.write(json.dumps({"cmd": "reload"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev["event"] == "error", ev

        # Fix file on disk -> reload succeeds (bonus(x) = x * 10)
        with open(path, "w") as f:
            f.write(v2_fixed)
        proc.stdin.write(json.dumps({"cmd": "reload"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev["event"] == "reloaded" and ev["functions"] >= 1 and ev["gen"] == 1, ev

        # Delete bp and test eval + backtrace + set + continue in JSON mode
        proc.stdin.write(json.dumps({"cmd": "eval", "code": "bonus(5)"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev == {"event": "eval", "type": "int", "value": 50}, ev

        proc.stdin.write(json.dumps({"cmd": "backtrace"}) + "\n")
        proc.stdin.flush()
        ev = read_event()
        assert ev["event"] == "backtrace" and len(ev["frames"]) >= 1, ev

        proc.stdin.write(json.dumps({"cmd": "delete", "line": 7}) + "\n")
        proc.stdin.flush()
        assert read_event()["action"] == "deleted"

        proc.stdin.write(json.dumps({"cmd": "continue"}) + "\n")
        proc.stdin.flush()

        # Expect program output: 1 + bonus(1) + bonus(2) = 1 + 10 + 20 = 31
        out_line = proc.stdout.readline().strip()
        assert out_line == "31", f"expected 31, got {out_line}"
        ev = read_event()
        assert ev["event"] == "exited", ev

        rc = proc.wait(timeout=10)
        assert rc == 0, f"proc rc={rc}, stderr={proc.stderr.read()}"
    finally:
        if os.path.exists(path):
            os.remove(path)


def test_breakpoint_noop_without_debug():
    code = """let x = 20
breakpoint()
x + 22
"""
    rc, out, err = run_cli(["-e", code], "")
    assert rc == 0, f"non-debug run failed: {err}"
    assert out.strip() == "42", out


if __name__ == "__main__":
    test_stepping_breakpoints_bt_list()
    test_live_set_int_and_float()
    test_live_eval_expr_with_helpers_and_types()
    test_live_eval_fn_hotpatch_mid_loop()
    test_live_file_reload_and_error_recovery()
    test_breakpoint_noop_without_debug()
    print("live-edit debugger tests passed (--debug & --debug-json: step/next/finish, bp, bt, locals/set, eval, eval fn hot-patch, file reload + error recovery)")
