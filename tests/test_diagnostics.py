"""Tests for human-readable compiler diagnostics and AI JSON diagnostics (--error-format json / --ai)."""
import json
from pathlib import Path
import subprocess
import sys

build = Path(sys.argv[1]).resolve()
compiler = build / "rush-asm"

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

print(f"diagnostics tests passed: {len(cases)} human & AI JSON cases, --error-format toggle, and --io formatting")
