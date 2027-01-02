"""Exercise the offline verifier against private copies of the published records."""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


HERE = Path(__file__).resolve().parent
REPORTS = HERE.parents[1] / "ru"


def mutations(folder):
    for suffix, pair in [("", ""), ("-fast", "-clean")]:
        log = folder / f"14-programs-transcript{suffix}.txt"
        other = folder / ("14-programs-transcript.txt" if suffix else "14-programs-transcript-fast.txt")
        same_compiler = other.read_text().splitlines()[0]
        yield log, "same compiler", r"^rush sha256 \w+", same_compiler
        yield log, "different GGUF", r"^gguf sha256 \w+", "gguf sha256 " + "0" * 64
        # All four runs of this compiler still agree, but the other compiler does not.
        yield log, "different weights", r"sha256=[a-f0-9]{64}", "sha256=" + "0" * 64
        yield log, "unexpected success", r"status 101", "status 0"
        yield log, "wrong HTTP status", r"'/notes/7', 404", "'/notes/7', 200"
        yield log, "missing completion", r"^9/9 and 60/60 .*", ""
        runs = folder / f"14-programs-runs{suffix}.csv"
        yield runs, "changed duration", r"^a1\.rush,0,0,", "a1.rush,0,0,2"
        extra = folder / f"14-programs-extra{suffix}.csv"
        yield extra, "missing program", r"^8-agent\.rush,.*\n", ""
        yield extra, "wrong mode", r"copies_ms", "run_ms"
        products = folder / f"14-programs-compilers{pair}.csv"
        yield products, "duplicate entry", r"^2-game\.rush,film,", "2-game.rush,main,"
        yield products, "different executable", r"^a1\.rush,main,\w+,", "a1.rush,main," + "0" * 64 + ","
        yield products, "invalid CPU time", r"^(a1\.rush,main,\w+,)[^,]+", r"\g<1>nan"


class Archive(unittest.TestCase):
    def test_offline_audit(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            for pattern in ("14-programs-*.csv", "14-programs-transcript*.txt"):
                for path in REPORTS.glob(pattern):
                    shutil.copyfile(path, folder / path.name)

            def check():
                return subprocess.run([sys.executable, "-B", HERE / "audit_program_runs.py",
                                       "--folder", folder], text=True, capture_output=True)

            clean = check()
            self.assertEqual(clean.returncode, 0, clean.stderr)
            self.assertIn("552 recorded results, 70 matching executable hashes", clean.stdout)
            cases = list(mutations(folder))
            self.assertEqual(len(cases), 24)
            for path, reason, pattern, replacement in cases:
                with self.subTest(file=path.name, reason=reason):
                    data = path.read_text()
                    changed = re.sub(pattern, replacement, data, flags=re.MULTILINE)
                    self.assertNotEqual(data, changed)
                    try:
                        path.write_text(changed)
                        result = check()
                        self.assertNotEqual(result.returncode, 0, result.stdout)
                        self.assertIn("AssertionError", result.stderr)
                    finally:
                        path.write_text(data)


if __name__ == "__main__":
    unittest.main()
