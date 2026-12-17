"""Tests for human-readable compiler diagnostics and AI JSON diagnostics (--error-format json / --ai)."""
import json
from pathlib import Path
import subprocess
import sys

build = Path(sys.argv[1]).resolve()
compiler = build / "rush"

cases = [
    (
        "E030",
        "let b = region { mut x = i64_buf(4); x }\nlen(b)",
        1,
    ),
    (
        "E031",
        "fn swap_bufs(mut a: i64_buf, mut b: i64_buf) -> int { return a[0] + b[0] }\nmut x = i64_buf(2)\nswap_bufs(x, x)",
        3,
    ),
    (
        "E033",
        "let t = scope { spawn { 42 } }\nt",
        1,
    ),
    (
        "E001",
        "let x = (1 + 2\nx",
        2,
    ),
    (
        "E012",
        "let x = 10\nx = 20",
        2,
    ),
    (
        "E001",
        "break",
        1,
    ),
    (
        "E001",
        "continue",
        1,
    ),
    (
        "E001",
        "bad_label: let x = 1",
        1,
    ),
    (
        "E010",
        "while 1 {\n  break missing\n}",
        2,
    ),
    (
        "E010",
        "outer: while 1 {\n  continue typo\n  break\n}",
        2,
    ),
    (
        "E010",
        "outer: while 1 {\n  let t = spawn { break outer; 1 }\n  break\n}\n0",
        2,
    ),
    (
        "E020",
        'assert_eq(1, "1")',
        1,
    ),
    (
        "E020",
        "dbg(array(2, 1))",
        1,
    ),
    (
        "E013",
        "struct S { pub v: int }\nimpl S { priv fn secret(self) -> int { return self.v } }\nlet s = S { v: 7 }\ns.secret()",
        4,
    ),
    (
        "E013",
        "struct S { pub v: int }\nimpl S { pub(test) fn dbg_val(self) -> int { return self.v } }\nlet s = S { v: 7 }\ns.dbg_val()",
        4,
    ),
    (
        "E013",
        "struct S { pub v: int }\ntestable S\n0",
        2,
    ),
    (
        "E020",
        'let b = i64_buf[1, 2, 3]\nb["x"]',
        2,
    ),
    (
        "E020",
        'let b = i64_buf[1, 2, 3]\nb[0.."x"]',
        2,
    ),
    (
        "E020",
        'let b = i64_buf[1, 2, 3]\nb["x"..2]',
        2,
    ),
    (
        "E001",
        "fn bad(a: int = 1, b: int) -> int { return a + b }\nbad(1, 2)",
        1,
    ),
    (
        "E020",
        'fn f(a: int = "bad") -> int { return a }\nf()',
        2,
    ),
    (
        "E010",
        "fn f(a: int = secret) -> int { return a }\nlet secret = 5\nf()",
        1,
    ),
    (
        "E001",
        "let r = 1..=\n0",
        1,
    ),
    (
        "E001",
        "let r = ..=\n0",
        1,
    ),
    (
        "E020",
        'let r = "bad"..5\n0',
        1,
    ),
]

for expected_code, src, expected_line in cases:
    # 1. Human-readable output via --check
    p_human = subprocess.run([compiler, "--check", "-e", src], capture_output=True, text=True, timeout=10)
    assert p_human.returncode != 0, (expected_code, "human rc=0")
    err_h = p_human.stderr
    assert f"error[{expected_code}]:" in err_h, (expected_code, err_h)
    assert f"line {expected_line}, column " in err_h, (expected_code, err_h)
    assert f"{expected_line} | " in err_h, (expected_code, err_h)
    assert "^" in err_h, (expected_code, err_h)
    assert " = help: " in err_h, (expected_code, err_h)

    # 2. AI JSON output via --error-format json --check and --ai (eval mode)
    for flag_set in (("--error-format", "json", "--check"), ("--ai",)):
        p_json = subprocess.run([compiler, *flag_set, "-e", src], capture_output=True, text=True, timeout=10)
        assert p_json.returncode != 0, (expected_code, flag_set, "rc=0")
        lines = [ln for ln in p_json.stderr.strip().splitlines() if ln.strip()]
        assert len(lines) == 1, (expected_code, flag_set, p_json.stderr)
        obj = json.loads(lines[0])
        assert obj["code"] == expected_code, (expected_code, flag_set, obj)
        assert obj["severity"] == "error", obj
        assert obj["line"] == expected_line, (expected_code, flag_set, obj)
        assert obj["column"] >= 1, obj
        assert 0 <= obj["byte_start"] <= obj["byte_end"] <= len(src.encode()), obj
        assert isinstance(obj["message"], str) and len(obj["message"]) > 0, obj
        assert isinstance(obj["help"], str) and len(obj["help"]) > 0, obj

# 3. Verify --error-format human explicitly switches back to human diagnostics
p_back = subprocess.run(
    [compiler, "--ai", "--error-format", "human", "--check", "-e", "let x = 1\nx = 2"],
    capture_output=True,
    text=True,
    timeout=10,
)
assert p_back.returncode != 0 and "error[E012]:" in p_back.stderr, p_back.stderr

# 4. Also verify --io runtime diagnostic output includes rich code + message + line snippet
p_io = subprocess.run(
    [compiler, "--io", "-e", "let b = region { mut x = i64_buf(2); x }\n0"],
    capture_output=True,
    text=True,
    timeout=10,
)
assert p_io.returncode != 0 and "error[E030]:" in p_io.stderr and " = help: " in p_io.stderr, p_io.stderr

# 5. Runtime assert / assert_eq failure messages and exit code
runtime_assert_fails = [
    ("let x = 1\nassert(x == 2)", ["assertion failed at line 2: x == 2"]),
    ('assert(0, "custom boom")', ["assertion failed at line 1: custom boom"]),
    ("assert_eq(2 + 2, 5)", ["assertion failed at line 1: 2 + 2, 5", "left:  4", "right: 5"]),
    ("assert_eq(1.5, 2.25)", ["assertion failed at line 1: 1.5, 2.25", "left:  1.5", "right: 2.25"]),
    ('assert_eq("abc", "xyz")', ['assertion failed at line 1: "abc", "xyz"', 'left:  "abc"', 'right: "xyz"']),
]
for src, needles in runtime_assert_fails:
    p_fail = subprocess.run([compiler, "-e", src], capture_output=True, text=True, timeout=10)
    assert p_fail.returncode == 1, (src, p_fail.returncode, p_fail.stderr)
    for needle in needles:
        assert needle in p_fail.stderr, (needle, p_fail.stderr)

# 6. Runtime dbg(expr) inline return values and stderr formatting
p_dbg = subprocess.run(
    [compiler, "-e", 'dbg(2 + 3) * 10 + int(dbg(1.5)) + len(dbg("hi")) + len(dbg(f32_buf[1.0, 2.0]))'],
    capture_output=True,
    text=True,
    timeout=10,
)
assert p_dbg.returncode == 0 and p_dbg.stdout.strip() == "55", (p_dbg.returncode, p_dbg.stdout, p_dbg.stderr)
for needle in ("[line 1] 2 + 3 = 5", "[line 1] 1.5 = 1.5", '[line 1] "hi" = "hi"', "[line 1] f32_buf[1.0, 2.0] = <buf len=2>"):
    assert needle in p_dbg.stderr, (needle, p_dbg.stderr)

print(f"diagnostics tests passed: {len(cases)} human & AI JSON cases, --error-format toggle, --io formatting, assert/assert_eq, and dbg")
