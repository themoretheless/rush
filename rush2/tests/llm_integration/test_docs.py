"""CLI documentation and the last MCP reply on macOS, including resource errors.

Run from rush2 with RUSH=/absolute/path/to/rush python3 -B tests/llm_integration/test_docs.py -v.
Only a child process gets a reduced descriptor limit. No configuration is read
from or written to the user's home directory.
"""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
RUSH = Path(os.environ.get("RUSH", ROOT / "build/rush")).resolve()
LIMIT = """
import os, resource, sys
n = int(sys.argv[1])
resource.setrlimit(resource.RLIMIT_NOFILE, (n, n))
os.execv(sys.argv[2], sys.argv[2:])
"""


class Docs(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.project = self.root / "project"
        self.project.mkdir()

    def invoke(self, *args, limit=None, data=""):
        cmd = [str(RUSH), "mcp", *args]
        if limit is not None:
            cmd[:0] = [sys.executable, "-I", "-c", LIMIT, str(limit)]
        env = dict(os.environ, RUSH_CONFIG=str(self.root / "empty-config"), HOME=str(self.root))
        return subprocess.run(cmd, cwd=self.project, env=env, input=data,
                              text=True, capture_output=True, timeout=10)

    def test_output_before_exit(self):
        # Close the input as soon as the two calls have been written. Both
        # responses must be delivered, including the structured result.
        version = "2025-11-25"
        messages = [
            dict(method="initialize", id=1, params=dict(
                protocolVersion=version, capabilities={}, clientInfo=dict(name="test", version="1"))),
            dict(method="notifications/initialized"),
            dict(method="tools/call", id=2, params=dict(
                name="search", arguments=dict(query="gguf.Network", detail="doc"))),
        ]
        data = "".join(json.dumps(dict(jsonrpc="2.0", **m)) + "\n" for m in messages)
        p = self.invoke("--no-project", data=data)
        self.assertEqual((p.returncode, p.stderr), (0, ""))
        hello, reply = map(json.loads, p.stdout.splitlines())
        self.assertEqual((hello["id"], hello["result"]["protocolVersion"]), (1, version))
        self.assertEqual((reply["id"], reply["jsonrpc"]), (2, "2.0"))
        result = reply["result"]
        self.assertIs(result["isError"], False)
        hit, = result["structuredContent"]["hits"]
        self.assertEqual((hit["name"], hit["kind"]), ("gguf.Network", "type"))
        self.assertIn("List<GraphOp>", hit["sig"])
        self.assertIn(hit["doc"], result["content"][0]["text"])

    def test_worker_channels(self):
        for cap, error in [(6, "refuses to start the process"),
                           (8, "limits on open files"), (10, "limits on open files")]:
            with self.subTest(limit=cap):
                p = self.invoke("--no-project", "docs", "nn.Layer", limit=cap)
                self.assertEqual((p.returncode, p.stdout), (1, ""))
                self.assertIn(error, p.stderr)
        p = self.invoke("--no-project", "docs", "nn.Layer", limit=32)
        self.assertEqual((p.returncode, p.stderr), (0, ""))
        for item in ["trait Layer<input, output>", ".then(", ".gated_by(", ".add_branch("]:
            self.assertIn(item, p.stdout)

    def test_project_memory_limit(self):
        for n in range(256):
            (self.project / f"part{n}.rush").write_text("".join(
                f"pub fn f{n}_{i}(x: int) -> int {{ x + {i} }}\n" for i in range(512)))
        p = self.invoke("--memory-all", "64", "docs", "gguf.Network")
        self.assertEqual((p.returncode, p.stdout), (1, ""))
        self.assertIn("All work together needed more than 64 MB", p.stderr)
        p = self.invoke("docs", "part75.f75_295")
        self.assertEqual((p.returncode, p.stderr), (0, ""))
        self.assertIn("part75.f75_295  pub fn f75_295(x: int) -> int", p.stdout)
        self.assertIn("part75.rush:296:1", p.stdout)
        p = self.invoke("--no-project", "docs", "gguf.Network")
        self.assertEqual((p.returncode, p.stderr), (0, ""))
        self.assertIn("gguf.Network  struct Network", p.stdout)


if __name__ == "__main__":
    unittest.main()
