#!/usr/bin/env python3
"""Conformance tests of the Rush 2 language: runs tests/lang/SECTION/NAME.rush and compares with what each file promises.

  python3 tests/lang/run.py [options] [SELECTION ...]

SELECTION is a section (values), a test (values/let_list), a piece of a name (list), or the number of a chapter or
section of the specification with an `s` in front (s3, s3.4). Without one all tests run.

  --cmd 'CMD {}'      how a program is run ({} = file). Default: $RUSHC --interp {}, RUSHC = compiler/rushc or $RUSHC
  --test-cmd, --check-cmd, --fmt-cmd   the same for `mode: test`, for notes, and for the canonical text of repairs
  --model             use the reference model in tests/lang/tools/model instead of a compiler
  -j N  --time S      processes (at most 6), seconds for one program (10, 60 for the model)
  -v                  every difference in full     --list  names and rules only     --short  one line
  --spec              table by section of the specification instead of by folder

A test says what it expects in comments at its top:

  //! spec: 3.4 rule X                      where the rule stands
  //! expect:                               exact standard output, one comment per line
  //! | text
  //! trap: index at 12: outside 0..3       kind, line, piece of the message; the output before it still counts
                                            (`12?`: the line is advice, the specification does not fix it)
  //! error: E0401 at 7:5: xs               family (E0 = any), line and piece of the message are binding, the column is advice
                                            (`7:5?`: the line too)
  //! fixed: 7: mut x = 1                   accepted after a safe repair; the canonical text of line 7 (`7?:` one of several)
  //! note: N1 at 7                         a note that the specification promises
  //! status: 1   //! stderr: piece         otherwise 0, 101 after a trap, not 0 after an error
  //! allow: net:127.0.0.1:18423            a right that the program gets: --allow in front of the file; without this line it gets none
  //! refused: --allow proc:echo            status 1 (or that of `status:`), no output, and this piece in the message
  //! nonote: N1                            no note of this family appears
  //! mode: test                            run its tests (`//! failed: NAME`), not main; `check`: only the messages
  //! open: Q7                              the specification does not decide this yet (spec/critique): shown apart
"""
import concurrent.futures
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(os.path.dirname(HERE))
MODEL = os.path.join(HERE, "tools", "model")


class Test:
    def __init__(self, path):
        self.path = path
        rel = os.path.relpath(path, HERE)
        self.name = re.sub(r"(/main)?\.(rush|r)$", "", rel)
        self.section = self.name.split("/")[0]
        self.file = os.path.basename(path)
        self.lines = open(path, encoding="utf-8").read().split("\n")
        self.spec, self.mode, self.open, self.status = "", "run", None, None
        self.expect, self.errors, self.fixed, self.notes, self.stderr, self.failed = None, [], [], [], [], []
        self.trap, self.allow, self.refused, self.nonote = None, [], None, []
        for i, l in enumerate(self.lines):
            if not l.startswith("//!"):
                break
            t = l[4:] if l.startswith("//! ") else l[3:]
            if t.startswith("|"):
                if self.expect is None:
                    self.bad(i, "a line of output without `expect:`")
                self.expect.append(t[2:] if t.startswith("| ") else t[1:])
                continue
            k, _, v = t.partition(":")
            v = v.strip()
            if k == "expect":
                self.expect = [v] if v else []
            elif k == "spec":
                self.spec = v
            elif k == "mode":
                self.mode = v
            elif k == "open":
                self.open = v
            elif k == "status":
                self.status = int(v)
            elif k == "stderr":
                self.stderr.append(v)
            elif k == "allow":
                self.allow.append(v)
            elif k == "refused":
                self.refused = v
            elif k == "nonote":
                self.nonote.append(v)
            elif k == "failed":
                self.failed.append(v)
            elif k == "trap":
                m = re.fullmatch(r"(\w+) at (\d+)(\??)(?::\s*(.*))?", v)
                self.trap = (m.group(1), int(m.group(2)), m.group(4) or "", m.group(3)) if m else self.bad(i, v)
            elif k in ("error", "note"):
                m = re.fullmatch(r"([EN]\d*) at (?:([\w/]+\.rush):)?(\d+)(?::(\d+))?(\??)(?::\s*(.*))?", v)
                if not m:
                    self.bad(i, v)
                (self.errors if k == "error" else self.notes).append(
                    (m.group(1), m.group(2), int(m.group(3)), int(m.group(4) or 0), m.group(6) or "", m.group(5)))
            elif k == "fixed":
                m = re.fullmatch(r"(\d+)(\??):(?: (.*))?", v)
                self.fixed.append((int(m.group(1)), m.group(3) or "", m.group(2))) if m else self.bad(i, v)
            else:
                self.bad(i, "unknown word %s" % k)
        else:
            self.bad(0, "no program")
        if self.expect is None and not (self.trap or self.errors or self.mode != "run" or self.status is not None or self.refused is not None):
            self.bad(0, "nothing is expected")

    def bad(self, i, msg):
        raise SystemExit("%s:%d: %s" % (self.path, i + 1, msg))


def tests():
    out = []
    for d, ds, fs in os.walk(HERE):
        ds.sort()
        if d == HERE and "tools" in ds:
            ds.remove("tools")
        main = next((m for m in ("main.rush", "main.r") if m in fs), None)
        if d != HERE and main:
            out.append(Test(os.path.join(d, main)))
            ds.clear()
            continue
        if d != HERE:
            out += [Test(os.path.join(d, f)) for f in sorted(fs) if f.endswith((".rush", ".r"))]
    return sorted(out, key=lambda t: t.name)


def chosen(t, sel, sections):
    for s in sel:
        s = re.sub(r"^(?:.*/)?tests/lang/", "", s)
        s = re.sub(r"(/main)?\.(rush|r)$", "", s).rstrip("/")
        m = re.fullmatch(r"s(\d[\d.]*)", s)
        if m and any(x == m.group(1) or x.startswith(m.group(1) + ".") for x in re.findall(r"\d+(?:\.\d+)*", t.spec.split(" ")[0] if t.spec else "")):
            return True
        if not m and (s == t.section or s == t.name or "/" not in s and s not in sections and s in t.name.split("/", 1)[1]):
            return True
    return not sel


# ---- running -------------------------------------------------------------------------------------------------

def run(cmd, path, limit):
    args = [path if a == "{}" else a.replace("{}", path) for a in shlex.split(cmd)]
    env = dict(os.environ, LC_ALL="C.UTF-8", TERM="dumb", NO_COLOR="1")
    env.setdefault("RUSH_MEMORY_MB", "1024")                      # a wrong program must not take the memory of the machine
    try:
        p = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=limit, env=env)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        return "time", (e.stdout or b"").decode("utf-8", "replace"), (e.stderr or b"").decode("utf-8", "replace")
    except OSError as e:
        raise SystemExit("cannot start %s: %s" % (args[0], e))


def diags(text):
    """[(code, file, line, column, text)] of messages as text or as JSON; the place may stand up to three lines below."""
    out = []

    def tree(x):
        if isinstance(x, dict):
            if isinstance(x.get("code"), str) and isinstance(x.get("at"), str):
                m = re.search(r"([\w/.-]+\.rush)?:?(\d+):(\d+)", x["at"])
                if m:
                    out.append((x["code"], m.group(1), int(m.group(2)), int(m.group(3)), str(x.get("msg", ""))))
            for y in x.values():
                tree(y)
        elif isinstance(x, list):
            for y in x:
                tree(y)
    ls = text.split("\n")

    def whole(i):                                        # reasons and repairs belong to the message
        i += 1
        while i < len(ls) and not re.match(r"(error|note|warning|trap)\b", ls[i]):
            i += 1
        return i
    for i, l in enumerate(ls):
        if l[:1] in "{[" and l[-1:] in "}]" and '"code"' in l:
            try:
                tree(json.loads(l))
                continue
            except ValueError:
                pass
        m = re.search(r"\b([EN]\d{1,4})\b", l)
        if not m:
            continue
        for j in range(i, min(i + 4, len(ls))):
            if j > i and re.search(r"\b[EN]\d{1,4}\b", ls[j]):
                break
            p = re.search(r"([\w/.-]+\.rush):(\d+):(\d+)", ls[j])
            if p:
                out.append((m.group(1), p.group(1), int(p.group(2)), int(p.group(3)), "\n".join(ls[i:whole(i)])))
                break
    return out


def same_code(have, want):
    """E0401 against E0401; a family (E04) against every code of it; E0 against all errors."""
    n = lambda s: re.sub(r"^E(\d{3})$", r"E0\1", s)
    a, b = n(have), n(want)
    return a == b if len(b) == 5 else a.startswith(b)


def show(xs, n=12):
    xs = ["    | " + x for x in xs]
    return xs[:n] + (["    … %d more lines" % (len(xs) - n)] if len(xs) > n else [])


def judge(t, o):
    """(verdict, text): ok, bad, open (differs, but the specification is silent), none (the model cannot tell)."""
    limit = o["time"]
    path, tmp = t.path, None
    cmd = o["test"] if t.mode == "test" else o["check"] if t.mode == "check" else o["cmd"]
    if t.allow and not o["model"]:
        cmd = cmd.replace("{}", " ".join("--allow " + shlex.quote(a) for a in t.allow) + " {}")
    if o["model"]:
        if t.allow or t.refused is not None:
            return "none", "the model has no rights"
        if t.mode == "check" and not t.errors:
            return "none", "only messages are expected"
        if t.name in o["blind"] and o["blind"][t.name][0] != "?":
            return "none", o["blind"][t.name]
        if t.mode == "test":
            cmd += " --test"
        cmd += " --asks"
        if t.fixed:                                    # the model reads the canonical text
            ls = list(t.lines)
            for i, new, _ in t.fixed:
                ls[i - 1] = new
            tmp = tempfile.NamedTemporaryFile("w", suffix="_" + t.file, delete=False, encoding="utf-8")
            tmp.write("\n".join(ls))
            tmp.close()
            path = tmp.name
    st, out, err = run(cmd, path, limit)
    if tmp:
        os.unlink(tmp.name)
    why = []
    if o["model"]:
        asks = [l for l in err.split("\n") if l.startswith("ask ") or "does not decide" in l]
        err = "\n".join(l for l in err.split("\n") if not l.startswith("ask "))
        if st == 3:
            why.append("the model: " + "; ".join(asks[-1:]))
            return ("open" if t.open else "bad"), "\n".join(why)
        calm = o["blind"].get(t.name, "")
        if calm[:1] == "?":                            # a question of the model that does not touch the result
            asks = [a for a in asks if calm[1:].strip() not in a]
        if asks and not t.open and not t.errors:
            why.append("open questions: " + "; ".join(sorted({a.split(": ", 1)[1] for a in asks if ": " in a})))
    if st == "time":
        why.append("no end after %g seconds" % limit)
    elif st < 0 or st == 70 or st in range(128, 160):
        why.append("crash: status %s" % st)
        why += show(err.strip().split("\n")[-8:])
    elif t.refused is not None:
        if st != (t.status or 1) or out.strip() or t.refused not in err:
            why.append("it has to be refused before it runs, with %r in the message; status %s, output %r" % (t.refused, st, out[:80]))
            why += show(err.strip().split("\n"))
    elif t.errors:
        ds = [d for d in diags(err + "\n" + out) if d[0][0] == "E"]
        if o["model"] and st in (0, 1, 101):
            return "none", "found only by the compiler"
        if st in (0, 101):
            why.append("accepted, status %s; expected %s at line %d" % (st, t.errors[0][0], t.errors[0][2]))
        for code, file, line, col, piece, soft in t.errors:
            hit = [d for d in ds if (d[2] == line or soft) and same_code(d[0], code) and (not file or d[1] and d[1].endswith(file))]
            if not hit and st not in (0, 101):
                why.append("expected %s at %d:%d, found %s" % (code, line, col, ", ".join("%s at %d:%d" % (d[0], d[2], d[3]) for d in ds) or "no message with code and place"))
            elif hit and piece and not o["model"] and piece not in "\n".join(d[4] for d in hit):
                why.append("the message at line %d does not say %r" % (line, piece))
            elif hit and o["strict"] and not any(d[3] == col for d in hit):
                why.append("%s: column %d expected, found %d" % (code, col, hit[0][3]))
        extra = [d for d in ds if d[2] not in [e[2] for e in t.errors] and not any(e[5] for e in t.errors)]
        if extra and not why:
            why.append("other errors too: " + ", ".join("%s at %d:%d" % (d[0], d[2], d[3]) for d in extra))
        if why:
            why += show(err.strip().split("\n"))
    else:
        want = t.expect or []
        have = out.split("\n")
        if have and have[-1] == "":
            have.pop()
        status = t.status if t.status is not None else 101 if t.trap else 0
        if t.mode == "test":
            for f in t.failed:
                if f not in out + err:
                    why.append("the failure of %r is not reported" % f)
            status = t.status if t.status is not None else 1 if t.failed else 0
        elif t.expect is not None and have != want and t.mode == "run":
            why.append("output:")
            for i in range(max(len(have), len(want))):
                a, b = (x[i] if i < len(x) else None for x in (want, have))
                if a != b:
                    why.append("    line %d: expected %s" % (i + 1, "nothing" if a is None else repr(a)))
                    why.append("    line %d: found    %s" % (i + 1, "nothing" if b is None else repr(b)))
                    if len(why) > 9:
                        why.append("    …")
                        break
        if st != status:
            why.append("status %s, expected %s" % (st, status))
            why += show(err.strip().split("\n"))
        if t.trap and st == 101:
            m = re.search(r"-->\s*(\S*?):(\d+)", err) or re.search(r"(\S+\.rush):(\d+)", err)
            # a check inside of a function of the library: the calls that led there (4.1) name the line of the program
            here = re.search(re.escape(os.path.basename(t.path)) + r":%d\b" % t.trap[1], err)
            if not here and (not m or int(m.group(2)) != t.trap[1]) and (not t.trap[3] or o["strict"]):
                why.append("trap at line %s, expected %d" % (m.group(2) if m else "?", t.trap[1]))
            if t.trap[2] and t.trap[2] not in err:
                why.append("the message does not say %r" % t.trap[2])
                why += show(err.strip().split("\n"))
            k = re.search(r"kind (\w+)", err)
            if k and t.trap[0] != "any" and k.group(1) != t.trap[0]:
                why.append("kind %s, expected %s" % (k.group(1), t.trap[0]))
        for p in t.stderr:
            if p not in err:
                why.append("standard error does not say %r" % p)
                why += show(err.strip().split("\n"))
        if (t.notes or t.nonote) and not o["model"] and o["check"]:
            _, a, b = run(o["check"], t.path, limit)
            ds = diags(a + "\n" + b)
            for code in t.nonote:
                for d in ds:
                    if d[0].startswith(code):
                        why.append("the note %s at line %d should not be there" % (d[0], d[2]))
            for code, file, line, col, piece, soft in t.notes:
                if not any(d[0].startswith(code) and d[2] == line for d in ds):
                    why.append("the note %s at line %d is missing" % (code, line))
        if t.fixed and not o["model"] and o["fmt"]:
            _, a, b = run(o["fmt"], t.path, limit)
            ls = [x.strip() for x in a.split("\n")]                     # the formatter has tests of its own for the blanks
            for i, new, soft in t.fixed:
                if new.strip() and not soft and new.strip() not in ls:
                    why.append("the canonical text of line %d is not %r" % (i, new.strip()))
    if not why:
        return "ok", ""
    return ("open" if t.open else "bad"), "\n".join(why)


def main(argv):
    o = {"cmd": None, "test": None, "check": None, "fmt": None, "model": False, "time": None, "strict": False}
    sel, j, verbose, short, listing, by_spec = [], min(6, os.cpu_count() or 1), False, False, False, False
    it = iter(argv)
    for a in it:
        if a in ("--cmd", "--test-cmd", "--check-cmd", "--fmt-cmd", "--time", "-j"):
            v = next(it, None)
            if v is None:
                raise SystemExit("%s needs a value" % a)
            if a == "-j":
                j = max(1, min(6, int(v)))
            elif a == "--time":
                o["time"] = float(v)
            else:
                o[a[2:].replace("-cmd", "")] = v if "{}" in v else v + " {}"
        elif a == "--model":
            o["model"] = True
        elif a == "-v":
            verbose = True
        elif a == "--short":
            short = True
        elif a == "--strict":
            o["strict"] = True
        elif a == "--list":
            listing = True
        elif a == "--spec":
            by_spec = True
        elif a in ("-h", "--help"):
            print(__doc__)
            return 0
        elif a.startswith("-"):
            raise SystemExit("unknown option %s; see --help" % a)
        else:
            sel.append(a)
    ts = tests()
    ts = [t for t in ts if chosen(t, sel, {t.section for t in ts})]
    if listing:
        for t in ts:
            print("%-44s %s%s" % (t.name, t.spec, "  (open: %s)" % t.open if t.open else ""))
        print("%d tests" % len(ts))
        return 0
    if not ts:
        raise SystemExit("no test fits %s" % " ".join(sel))
    if o["model"]:
        o["time"] = o["time"] or 60.0
        o["blind"] = dict(l.rstrip("\n").split(" ", 1) for l in open(os.path.join(MODEL, "blind.txt"), encoding="utf-8") if l[0] not in "#\n")
        o["cmd"] = o["test"] = o["check"] = "%s %s {}" % (shlex.quote(sys.executable), shlex.quote(MODEL))
    else:
        rushc = os.environ.get("RUSHC") or os.path.join(TOP, "compiler", "rushc")
        if o["cmd"] is None:
            if not os.access(rushc, os.X_OK):
                raise SystemExit("no compiler at %s: set RUSHC, give --cmd, or use --model" % rushc)
            o["cmd"] = shlex.quote(rushc) + " --interp {}"
        first = shlex.split(o["cmd"])[0]
        o["test"] = o["test"] or shlex.quote(first) + " --test {}"
        o["check"] = o["check"] or shlex.quote(first) + " --check {}"
        o["time"] = o["time"] or 10.0
    with concurrent.futures.ThreadPoolExecutor(j) as ex:
        rs = list(ex.map(lambda t: judge(t, o), ts))
    rows, bad = {}, 0
    for t, (v, why) in zip(ts, rs):
        k = "chapter " + re.match(r"\d*", t.spec).group(0) if by_spec else t.section
        r = rows.setdefault(k, dict(ok=0, bad=0, open=0, none=0))
        r[v] += 1
        if v == "bad":
            bad += 1
            if not short:
                print("FAILED %s   (%s)" % (t.name, t.spec))
                ls = why.split("\n")
                print("\n".join("  " + x for x in (ls if verbose else ls[:10])))
        elif v == "open" and verbose:
            print("open %s   (%s)  %s\n  %s" % (t.name, t.open, t.spec, why.replace("\n", "\n  ")))
    n = {k: sum(r[k] for r in rows.values()) for k in ("ok", "bad", "open", "none")}
    if not short:
        print("%-16s %6s %6s %6s %6s" % ("section", "tests", "passed", "failed", "open"))
        for k, r in rows.items():
            print("%-16s %6d %6d %6d %6d%s" % (k, sum(r.values()), r["ok"], r["bad"], r["open"], "   (%d not judged)" % r["none"] if r["none"] else ""))
    print("lang: %d tests, %d passed, %d failed, %d differ where the specification is open%s"
          % (len(ts), n["ok"], n["bad"], n["open"], ", %d for the compiler only" % n["none"] if n["none"] else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
