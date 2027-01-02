"""Apply the actual first E0345 suggestion, then check the rewritten line."""
import json
import subprocess
import sys


def check(src):
    p = subprocess.run([sys.argv[1], "check", "--json", "-e", src],
                       capture_output=True, text=True)
    return p.returncode, json.loads(p.stdout)


for narrow, wide in (("i8", "int"), ("u8", "u64")):
    for op in ("<<", ">>"):
        for amount in (7, 8, 63, 64, 65):
            src = f"fn f(x: {narrow}) -> {wide} {{ x {op} {amount} }}"
            status, issues = check(src)
            if amount == 7:
                assert (status, issues) == (0, []), (src, issues)
                continue
            assert status != 0 and issues[0]["code"] == "E0345", (src, issues)
            fix = issues[0]["fix"][0]
            assert fix["id"] == "F1" and not fix["safe"], fix
            assert check(fix["line"]) == (0, []), fix
print("shift fix: 20 passed")
