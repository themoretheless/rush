"""Regression tests for the accounting in verify_programs.py. No model required."""

from pathlib import Path
import subprocess
import sys
import unittest

import verify_programs as programs


class Reports(unittest.TestCase):
    def test_whole(self):
        expected = programs.originals()
        self.assertEqual(len(expected), 60)
        self.assertEqual({n: c for n, c in expected.items() if c}, {"d2": 101})
        lines = []
        for name, code in {"1-cad": 0, **expected}.items():
            lines.extend([f"{name} run: 123 ms, status {code}",
                          f"{name} run --copies: 124 ms, status {code}"])
        lines.extend(f"passed {n:<10} run + --copies, status {c}" for n, c in expected.items())
        lines.extend(["models: 60/60 executed twice, 59 exit 0, 1 expected assertion, "
                      "sources and original outputs unchanged",
                      "whole: 69 programs, 69 passed, 0 wait for the compiler, 0 FAILED"])
        text = "\n".join(lines)
        strict = "whole: --paranoid for all checks, runs and tests\n"
        got = programs.audit(text, expected, False)
        self.assertEqual(len(got), 122)
        self.assertEqual(got["d2", True], (101, 124))
        self.assertEqual(programs.audit(strict + text, expected, True), got)
        run = "d2 run --copies: 124 ms, status 101"
        status = next(s for s in lines if s.startswith("passed c17 "))
        mutations = {
            "missing run": text.replace(run, ""),
            "duplicate run": text + "\n" + run,
            "duplicate pass": text + "\n" + status,
            "missing pass": text.replace(status, ""),
            "wrong mode": text.replace(run, run.replace(" --copies", "")),
            "wrong d2 exit": text.replace(run, run.replace("101", "0")),
            "wrong c17 exit": text.replace(status, status.replace("status 0", "status 101")),
            "deadline": text.replace(run, run.replace("124", "60000")),
            "wait": text + "\nwaits  7-compiler unknown",
            "diagnostic": text + "\nerror[E0001]: bad input",
            "failed": text + "\nFAILED 8-agent",
            "wrong count": text.replace("69 passed", "68 passed"),
            "contradictory whole": text + "\nwhole: 69 programs, 68 passed, 0 wait for the compiler, 1 FAILED",
            "contradictory models": text + "\nmodels: 59/60 executed twice",
            "unexpected paranoid": strict + text,
        }
        for reason, changed in mutations.items():
            with self.subTest(reason), self.assertRaises(AssertionError):
                programs.audit(changed, expected, False)

    def test_extra(self):
        lines = [f"verified {name} copies=1 paranoid=0 in 42 ms" for name in programs.extra.PROGRAMS]
        summary = "9 programs executed and verified, all source digests unchanged"
        text = f"""entry selection and invalid launch options verified
1-cad
CAD: 7508 STL triangles, GLB and (1536, 1058) PNG
{lines[0]}
2-game
film: 120 distinct 960x540 frames
main: native hidden window, six matching frames, Space changes frames 3-6, three invalid traces rejected
{lines[1]}
3a-chat
chat: 2221 bytes
chat: four exact records, including two identical rows
{lines[2]}
3b-train
training: 2.514 -> 0.002, 12 tensors, sha256=abababababababababababababababababababababababababababababababab
checkpoint: 252 correct next characters, worst mean loss 0.0003
{lines[3]}
4-images
images: PNG, JPEG, exposure, two rows and malformed input
{lines[4]}
5-api
API: verified SQLite and [('GET', '/notes', 200), ('POST', '/notes', 201), ('POST', '/notes', 201), ('GET', '/notes/1', 200), ('GET', '/notes/2', 200), ('GET', '/notes/7', 404), ('DELETE', '/notes/1', 404), ('GET', '/notes', 200)]
{lines[5]}
6-search
search: stdin, nested files, per-file limits, exits 0/1/2
{lines[6]}
7-compiler
compiler: generated ARM64 executable, five results and missing variable
{lines[7]}
8-agent
agent allow: 3 model turns, 20 MCP POST, 5 DELETE, exit 0
agent deny: 3 model turns, 16 MCP POST, 4 DELETE, exit 1
{lines[8]}
{summary}"""
        times = programs.audit_extra(text, True, False)
        self.assertEqual(len(times), 9)
        last = lines[-1]
        for reason, changed in {
            "missing result": text.replace(last, ""),
            "duplicate result": text + "\n" + last,
            "wrong copies": text.replace(last, last.replace("copies=1", "copies=0")),
            "wrong paranoid": text.replace(last, last.replace("paranoid=0", "paranoid=1")),
            "no duration": text.replace(last, last.replace("42 ms", "0 ms")),
            "repeated name": text.replace("8-agent", "7-compiler"),
            "missing summary": text.replace(summary, ""),
            "duplicate summary": text + "\n" + summary,
            "contradictory summary": text + "\n8 programs executed and verified, all source digests unchanged",
            "reported failure": text + "\nFAILED 8-agent",
            "missing launch checks": text.split("\n", 1)[1],
            "missing film": text.replace("film: 120 distinct 960x540 frames\n", ""),
            "missing main": "\n".join(s for s in text.splitlines() if not s.startswith("main:")),
            "missing invoice": text.replace("four exact records", "three exact records"),
            "missing checkpoint": "\n".join(s for s in text.splitlines() if not s.startswith("checkpoint:")),
            "wrong API status": text.replace("'/notes/7', 404", "'/notes/7', 400"),
            "wrong API method": text.replace("'DELETE'", "'GET'"),
            "wrong API path": text.replace("'/notes/7'", "'/notes/9'"),
            "duplicate agent request": text.replace("20 MCP POST", "21 MCP POST"),
            "missing refusal": "\n".join(s for s in text.splitlines() if not s.startswith("agent deny:")),
            "wrong refusal": text.replace("exit 1", "exit 0"),
        }.items():
            with self.subTest(reason), self.assertRaises(AssertionError):
                programs.audit_extra(changed, True, False)

    def test_checkpoint(self):
        digest = "ab" * 32
        first = f"training: 2.514 -> 0.002, 12 tensors, sha256={digest}"
        second = "checkpoint: 252 correct next characters, worst mean loss 0.0003"
        text = first + "\n" + second
        self.assertEqual(programs.audit_checkpoint(text, None), digest)
        self.assertEqual(programs.audit_checkpoint(text, digest), digest)
        for reason, changed in {
            "missing training": second,
            "missing decoder": first,
            "duplicate decoder": text + "\n" + second,
            "wrong token count": text.replace("252", "251"),
            "different weights": text.replace(digest, "cd" * 32),
            "partial hash": text.replace(digest, digest[:-1]),
            "nonfinite loss": text.replace("2.514", "inf"),
            "training loss": text.replace("0.002", "0.02"),
            "decoder loss": text.replace("0.0003", "0.02"),
        }.items():
            with self.subTest(reason), self.assertRaises(AssertionError):
                programs.audit_checkpoint(changed, digest)

    def test_assertions_required(self):
        for name in ("verify_programs", "extra_programs", "compare_compilers", "agent_loopback",
                     "audit_program_runs", "mcp_http", "mixed_ranks", "three_targets",
                     "restart_finetune", "guide_examples"):
            with self.subTest(name):
                script = Path(__file__).with_name(name + ".py")
                result = subprocess.run([sys.executable, "-OB", script, "--help"],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Assertions must be enabled", result.stderr)


if __name__ == "__main__":
    unittest.main()
