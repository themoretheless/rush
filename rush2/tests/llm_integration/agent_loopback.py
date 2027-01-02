"""Exercise the original agent, including its main, against local services only."""

import argparse
import hashlib
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import traceback


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "tests/programs/8-agent.rush"
REPORT = {"summary": "cache", "issues": [42], "risk": "High"}
CALLS = [
    ("github", "list_issues", {"owner": "acme", "repo": "demo"}),
    ("github", "get_issue", {"issue_number": 42}),
    ("grafana", "query", {"query": "p95"}),
    ("slack", "read_channel", {"channel": "dev"}),
    ("slack", "post_message", {"channel": "ops", "text": REPORT["summary"]}),
]
TOOLS = [*CALLS[:-1], ("", "note", {"text": "local note"}), ("", "get_issue", {})]


def compact(x):
    return json.dumps(x, ensure_ascii=False, separators=(",", ":"))


def catalog(service):
    return [
        {"name": name, "description": "fixture", "inputSchema": {
            "type": "object", "required": list(args),
            "properties": {key: {"type": "integer" if type(v) is int else "string"}
                           for key, v in args.items()}}}
        for server, name, args in CALLS if service == server
    ]


def stream(text=None):
    chunks = []

    def emit(kind, **fields):
        payload = compact(dict(type=kind, **fields))
        chunks.append(f"event: {kind}\ndata: {payload}\n\n")

    emit("message_start", message={"usage": {"input_tokens": 8, "output_tokens": 0}})
    if text is not None:
        emit("content_block_start", index=0, content_block={"type": "text", "text": ""})
        emit("content_block_delta", index=0, delta={"type": "text_delta", "text": text})
        emit("content_block_stop", index=0)
    else:
        for i, (_, name, args) in enumerate(TOOLS):
            emit("content_block_start", index=i, content_block={
                "type": "tool_use", "name": name, "input": {}, "id": f"c{i}"})
            emit("content_block_delta", index=i, delta={
                "type": "input_json_delta", "partial_json": compact(args)})
            emit("content_block_stop", index=i)
    emit("message_delta", delta={"stop_reason": "tool_use" if text is None else "end_turn"},
         usage={"output_tokens": 3})
    emit("message_stop")
    return "".join(chunks)


class Local(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, status, body, kind="application/json", session=None):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        if session:
            self.send_header("Mcp-Session-Id", session)
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        try:
            assert not self.headers.get("x-api-key") and not self.headers.get("authorization")
            data = self.rfile.read(int(self.headers["Content-Length"]))
            assert b"sentinel-never-send" not in data
            req = json.loads(data)
            if self.path == "/v1/messages":
                self.model(req)
            else:
                self.rpc(req)
        except Exception:
            self.server.failures.append(traceback.format_exc())
            self.answer(400, "{}")

    def do_DELETE(self):
        try:
            assert not self.headers.get("x-api-key") and not self.headers.get("authorization")
            assert int(self.headers.get("Content-Length", 0)) == 0
            self.answer(self.close_session(), "")
        except Exception:
            self.server.failures.append(traceback.format_exc())
            self.answer(400, "{}")

    def close_session(self):
        n = self.server.closed
        service, name, _ = CALLS[n]
        assert self.path == "/" + service
        assert self.server.requests == 4 * (n + 1)
        assert self.headers["mcp-session-id"] == "local-" + str(n)
        assert self.headers["mcp-protocol-version"] == "2025-11-25"
        self.server.closed += 1
        # Simulate a cleanup failure after the final write was acknowledged.
        return 503 if name == "post_message" else 204

    def model(self, req):
        i = self.server.round
        self.server.round += 1
        assert req["stream"] is True and req["model"] == "test-model"
        history = req["messages"]
        assert history[0]["content"][0]["text"] == "What happened last night?"
        if i == 0:
            schemas = {t["name"]: t["input_schema"] for t in req["tools"]}
            assert len(history) == 1 and set(schemas) == {name for _, name, _ in TOOLS}
            assert schemas["get_issue"]["required"] == ["issue_number"]
            assert schemas["get_issue"]["properties"]["issue_number"]["type"] == "integer"
            payload = stream()
        elif i == 1:
            assert len(history) == 3
            results = history[-1]["content"]
            assert [r["tool_use_id"] for r in results] == [f"c{j}" for j in range(6)]
            assert [r.get("is_error", False) for r in results] == [False]*5 + [True], results
            assert "issue_number" in results[-1]["content"]
            for j, r in enumerate(results[:4]):
                assert json.loads(r["content"]) == {"checked": CALLS[j][1]}
            payload = stream("done")
        else:
            assert i == 2 and len(history) == 5 and history[-1]["content"][0]["text"] == "Sum it up."
            assert "tools" not in req
            schema = req["output_config"]["format"]["schema"]
            assert set(schema["properties"]) == set(REPORT)
            payload = stream(compact(REPORT))
        self.answer(200, payload, "text/event-stream")

    def rpc(self, req):
        n, step = divmod(self.server.requests, 4)
        service, name, args = CALLS[n]
        assert self.path == "/" + service
        assert req["jsonrpc"] == "2.0"
        assert req["method"] == ("initialize", "notifications/initialized", "tools/list", "tools/call")[step]
        self.server.requests += 1
        session = "local-" + str(n)
        version = "2025-11-25"
        if step == 0:
            assert "mcp-session-id" not in self.headers and req["params"]["protocolVersion"] == version
            result = {"protocolVersion": version, "serverInfo": {"name": service, "version": "1"},
                      "capabilities": {"tools": {}}}
        else:
            assert self.headers["mcp-session-id"] == session
            assert self.headers["mcp-protocol-version"] == version
            if step == 1:
                assert "id" not in req
                self.answer(202, "")
                return
            if step == 2:
                result = {"tools": catalog(service)}
            else:
                assert req["params"] == {"name": name, "arguments": args}, req
                result = {"content": [], "structuredContent": {"checked": name}}
        assert req["id"] == (1, None, 2, 3)[step]
        self.answer(200, compact({"jsonrpc": "2.0", "id": req["id"], "result": result}), session=session)


def run(rush, flags, mode):
    with http.server.HTTPServer(("127.0.0.1", 0), Local) as srv, tempfile.TemporaryDirectory() as tmp:
        srv.round = srv.requests = srv.closed = 0
        srv.failures = []
        port = str(srv.server_port)
        endpoint = "127.0.0.1:" + port
        env = dict(PATH=os.environ["PATH"], API_KEY="sentinel-never-send", MODEL="test-model")
        rights = [f"net:{endpoint}", "env:MODEL", "env:API_KEY", "fs.write:triage.log"]
        for service, name, _ in CALLS:
            if mode != "deny" or name != "post_message":
                rights.append(f"mcp:{service}.{name}")
        for service in ("github", "grafana", "slack"):
            expected = hashlib.sha256(compact(catalog(service)).encode()).hexdigest()
            key = "RUSH_MCP_" + service.upper()
            env[key] = compact({"url": f"http://{endpoint}/{service}", "sha256": expected})
            rights.append("env:" + key)
        cmd = [rush, "--no-proof-cache", *flags, "--llm-loopback", port]
        for grant in rights:
            cmd.extend(["--allow", grant])
        worker = threading.Thread(target=srv.serve_forever, daemon=True)
        worker.start()
        try:
            p = subprocess.run([*cmd, SOURCE], cwd=tmp, env=env, timeout=180,
                               capture_output=True, text=True)
        finally:
            srv.shutdown()
            worker.join()
        assert not srv.failures, "\n".join(srv.failures)
        assert p.returncode == int(mode == "deny"), (p.returncode, p.stdout, p.stderr)
        assert json.loads(p.stdout) == REPORT, p.stdout
        assert srv.round == 3 and srv.requests == (16 if mode == "deny" else 20), (srv.round, srv.requests)
        assert srv.closed * 4 == srv.requests
        if mode == "deny":
            assert "mcp:slack.post_message" in p.stderr, p.stderr
        assert (Path(tmp) / "triage.log").read_text() == "local note\n"
        print(f"agent {mode}: {srv.round} model turns, {srv.requests} MCP POST, {srv.closed} DELETE, exit {p.returncode}")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser()
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--mode", choices=("allow", "deny", "both"), default="both")
    parser.add_argument("--interp", action="store_true")
    parser.add_argument("--paranoid", action="store_true")
    parser.add_argument("--copies", action="store_true")
    args = parser.parse_args()
    flags = [f"--{f}" for f in ("interp", "paranoid", "copies") if getattr(args, f)]
    for mode in (("allow", "deny") if args.mode == "both" else (args.mode,)):
        run(args.rush.resolve(), flags, mode)
