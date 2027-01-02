"""Strict local HTTP/SSE counterpart of mcp_http.rush."""

import argparse
import collections
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading

from agent_loopback import Local, ROOT, compact


def obj(name):
    return {"type": "object", "required": [name], "additionalProperties": False,
            "properties": {name: {"type": "integer"}}}


ADD = {"name": "add", "inputSchema": obj("a"), "outputSchema": obj("sum")}
READ = {"name": "read", "inputSchema": {"type": "object"}}
STEPS = {"redirect": 1, "revision": 1, "capability": 1, "session": 2, "duplicate": 3,
         "cursor": 4, "drift": 3, "content": 3, "pin": 3, "pages": 7, "replay": 4,
         "invalid": 4, "output": 4, "missing_output": 4, "result_and_error": 4, "two": 4,
         "shutdown": 3}


class Fixture(Local):
    def close_session(self):
        case = self.path[1:]
        assert self.headers["mcp-session-id"] == "s-" + case
        assert self.headers["mcp-protocol-version"] == "2025-06-18"
        assert self.server.counts[case] == STEPS[case]
        self.server.closed[case] += 1
        return {"cursor": 404, "two": 405, "shutdown": 503}.get(case, 204)

    def rpc(self, req):
        case = self.path[1:]
        step = self.server.counts[case]
        assert step < STEPS[case], (case, step)
        self.server.counts[case] += 1
        assert req["jsonrpc"] == "2.0"
        assert "text/event-stream" in self.headers["accept"]
        version, session = "2025-06-18", "s-" + case
        if step == 0:
            assert req["method"] == "initialize" and req["id"] == 1
            assert not self.headers.get("mcp-session-id")
            if case == "redirect":
                self.send_response(307)
                self.send_header("Location", "/unexpected")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            result = {"serverInfo": {"name": "fixture", "version": "1"},
                      "capabilities": {} if case == "capability" else {"tools": {}},
                      "protocolVersion": "unknown" if case == "revision" else version}
        else:
            assert self.headers["mcp-session-id"] == session
            assert self.headers["mcp-protocol-version"] == version
            if step == 1:
                assert req == {"jsonrpc": "2.0", "method": "notifications/initialized"}
                return self.answer(202, "", session="changed" if case == "session" else session)
            assert req["id"] == step
            if step == 2 or (step == 3 and case in ("pages", "cursor")):
                assert req["method"] == "tools/list"
                assert req["params"] == ({} if step == 2 else {"cursor": "next"})
                result = {"tools": [ADD]}
                if case == "duplicate":
                    result["tools"].append(ADD)
                if case == "cursor" or (case == "pages" and step == 2):
                    result = {"tools": [READ] if step == 2 else [ADD], "nextCursor": "next"}
                if case == "content":
                    return self.answer(200, "{}", "text/plain")
            else:
                assert req["method"] == "tools/call"
                if step == 5:
                    assert req["params"] == {"name": "read", "arguments": {}}
                    result = {"content": [{"type": "text", "text": "try again"}], "isError": True}
                else:
                    x = 2 if step == 6 else 1
                    assert req["params"] == {"name": "add", "arguments": {"a": x}}
                    result = {"content": [], "structuredContent": {"sum": x + 1}}
                    if case == "output":
                        result["structuredContent"] = {"sum": "bad"}
                    if case == "missing_output":
                        del result["structuredContent"]
                    if case == "invalid":
                        result["isError"] = 1
        reply = {"jsonrpc": "2.0", "id": req["id"], "result": result}
        if step == 3 and case == "replay":
            reply["id"] = 2
        if step == 3 and case == "result_and_error":
            reply["error"] = {"code": -1, "message": "bad reply"}
        if case == "pages" or (step == 2 and case == "drift") or (step == 3 and case == "two"):
            method = "tools/list_changed" if case == "drift" else "progress"
            note = compact({"jsonrpc": "2.0", "method": "notifications/" + method})
            event = "event: message\r\ndata: " + compact(reply).replace(",", ",\r\ndata: ", 1) + "\r\n\r\n"
            body = f": hi\r\ndata: {note}\r\n\r\n" + event * (2 if case == "two" else 1)
            return self.answer(200, body, kind="text/event-stream; charset=utf-8", session=session)
        self.answer(200, compact(reply), session=session)


def main():
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser()
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--std", type=Path)
    parser.add_argument("--interp", action="store_true")
    args = parser.parse_args()
    cmd = [args.rush.resolve(), "--no-proof-cache", "--paranoid", "--copies"]
    if args.std:
        cmd += ["--std", args.std.resolve()]
    if args.interp:
        cmd += ["--interp"]
    with http.server.HTTPServer(("127.0.0.1", 0), Fixture) as srv, tempfile.TemporaryDirectory() as tmp:
        srv.failures = []
        srv.counts = collections.Counter()
        srv.closed = collections.Counter()
        endpoint = f"127.0.0.1:{srv.server_port}"
        url = f"http://{endpoint}"
        env = dict(PATH=os.environ["PATH"], RUSH_MCP_GITHUB=compact({"url": url + "/pin", "sha256": "0"*64}))
        for grant in ("net:" + endpoint, "mcp:github.get_issue", "env:RUSH_MCP_GITHUB"):
            cmd.extend(["--allow", grant])
        worker = threading.Thread(target=srv.serve_forever, daemon=True)
        worker.start()
        try:
            result = subprocess.run([*cmd, Path(__file__).resolve().with_suffix(".rush"), url],
                                    env=env, cwd=tmp, timeout=180, capture_output=True, text=True)
        finally:
            srv.shutdown()
            worker.join()
        assert not srv.failures, "\n".join(srv.failures)
        assert result.returncode == 0 and result.stdout == "MCP HTTP checks passed\n", result.stderr
        assert srv.counts == STEPS, srv.counts
        assert srv.closed == {case: 1 for case in STEPS if STEPS[case] >= 2}, srv.closed
        print(f"MCP HTTP: {len(STEPS)} cases, {sum(STEPS.values())} POST, {len(srv.closed)} DELETE")


if __name__ == "__main__":
    main()
