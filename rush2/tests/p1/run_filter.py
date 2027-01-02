"""Reject invalid suite names before touching logs. Run the real api suite."""
import subprocess
import sys
import tempfile
from pathlib import Path

rush = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    for name in ("tools", "tests", "spec", "std", "compiler", "runtime"):
        (root / name).symlink_to(Path(name).resolve(), target_is_directory=True)
    logs = root / "build" / "tests"
    logs.mkdir(parents=True)
    (root / "build" / "rush").symlink_to(rush)
    exe = root / "runner"
    subprocess.run([rush, "build", "--verify", "tests/run.rush", "-o", exe], check=True)
    keep = {"api.out": "previous", "other.line": "old"}
    for name, text in keep.items():
        (logs / name).write_text(text)
    for names in (["audit_unknown"], ["api", "audit_unknown"], ["run", "gpu_info"],
                  ["run_rir", "api"]):
        result = subprocess.run([exe, *names], cwd=root, capture_output=True, text=True)
        assert result.returncode == 2, result
        assert "passed" not in result.stdout
        for name in names:
            if name != "api":
                assert name in result.stderr, result
        assert {p.name: p.read_text() for p in logs.iterdir()} == keep
    result = subprocess.run([exe, "api"], cwd=root, capture_output=True, text=True)
    assert result.returncode == 0 and "1 passed, 0 failed" in result.stdout, result
    assert "declarations of the library: ok" in (logs / "api.out").read_text()
    print("unknown, mixed and skipped filters rejected with logs intact, api passed")
