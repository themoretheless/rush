"""Check complete Rush programs verbatim from the Russian guides.

Use --check-only for a compiler-only pass. The execution pass uses Qwen2.5
0.5B Q5_0 and Nomic F16, two local ranks and a fixture on 127.0.0.1:8181.
"""

import argparse
import ast
import http.server
import json
import math
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import tempfile
import threading

from agent_loopback import Local, ROOT, compact
from mcp_http import ADD


# In document order. A missing or added program needs an explicit test.
GUIDES = {
    "14-layers": "chain gain stack frozen packed adapter embeddings detect dense",
    "14-structures": "gates reshape score",
    "14-llm": "pretrain chat sessions",
    "14-finetune": "cities pairs classifier objective data parallel",
    "07-agents-mcp": "catalog",
}


def programs():
    for doc, names in GUIDES.items():
        raw = (ROOT / "ru" / f"{doc}.md").read_bytes()
        blocks = re.findall(rb"^```rush2?\r?\n(.*?)^```[ \t]*\r?$", raw, re.M | re.S)
        mains = [code for code in blocks if re.search(rb"^fn main\s*\(", code, re.M)]
        assert len(mains) == len(names.split()), (doc, len(mains))
        yield from zip(names.split(), mains)


class Catalog(Local):
    version = "2025-11-25"
    steps = ("initialize", "notifications/initialized", "tools/list", "DELETE")

    def event(self, method):
        i = len(self.server.events)
        assert self.path == "/mcp" and method == self.steps[i]
        if i:
            assert self.headers["mcp-session-id"] == "guide"
            assert self.headers["mcp-protocol-version"] == self.version
        else:
            assert "mcp-session-id" not in self.headers
        self.server.events.append(method)
        return i

    def rpc(self, request):
        step = self.event(request["method"])
        assert request["jsonrpc"] == "2.0"
        if step == 1:
            assert "id" not in request
            self.answer(202, "")
            return
        if step == 0:
            assert request["params"]["protocolVersion"] == self.version
            result = {"protocolVersion": self.version, "capabilities": {"tools": {}},
                      "serverInfo": {"name": "guide", "version": "1"}}
        else:
            assert step == 2
            result = {"tools": [ADD]}
        assert request["id"] == (1 if step == 0 else 2)
        self.answer(200, compact({"jsonrpc": "2.0", "id": request["id"], "result": result}), session="guide")

    def close_session(self):
        self.event("DELETE")
        return 204


def catalog(run):
    with http.server.HTTPServer(("127.0.0.1", 8181), Catalog) as server:
        server.events, server.failures = [], []
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            tool, digest = run("catalog").splitlines()
        finally:
            server.shutdown()
            worker.join()
        assert not server.failures and tuple(server.events) == Catalog.steps, (server.events, server.failures)
        assert tool.startswith("add ") and json.loads(tool[4:]) == ADD["inputSchema"]
        assert re.fullmatch("[a-f0-9]{64}", digest)


def execute(folder, binaries):
    seen = set()
    env = dict(HOME=str(folder), PATH=os.defpath, RUSH_THREADS="4", RUSH_MEMORY_MB="16384")

    def run(name, *args):
        cmd = [binaries[name], *args]
        settings = env
        if name == "parallel":
            cmd = [folder / "ranks", "2", *cmd]
            settings = dict(env, RUSH_DDP_KEY=secrets.token_hex(32))
        p = subprocess.run(cmd, env=settings, cwd=folder, text=True, capture_output=True, timeout=600)
        assert p.returncode == 0 and not p.stderr, (name, p.returncode, p.stderr[-2000:])
        assert not re.search(r"\b(nan|inf)\b", p.stdout, re.I), name
        seen.add(name)
        print(f"{name} {' '.join(args)}".rstrip(), "ok", flush=True)
        return p.stdout.strip()

    def losses(name, count):
        values = [float(v) for v in run(name).splitlines()]
        assert len(values) == count and all(math.isfinite(v) and v >= 0 for v in values), values
        assert values[0] > values[-1], values

    for name in ("chain", "stack", "reshape"):
        assert run(name) == ""
    assert ast.literal_eval(run("gain")) == ("layers.0.scale", [1.0, 0.5])
    assert [ast.literal_eval(line) for line in run("frozen").splitlines()] == [
        ("first.first.weight", [8, 12]), ("second.weight", [12, 4])]
    assert ast.literal_eval(run("gates")) == [3, 2]
    assert float(run("score")) == 8.0
    assert len(ast.literal_eval(run("dense"))) == 2
    assert re.fullmatch(r"loss 0\.0\d+, output bcabcabc", run("pretrain"))
    losses("classifier", 20)
    losses("objective", 11)  # uses classifier.gguf from the preceding example
    run("data")
    catalog(run)

    before, after = ast.literal_eval(run("packed", "base.gguf"))
    assert 0 < after < before
    count, before, after = ast.literal_eval(run("adapter", "base.gguf", "adapter.gguf"))
    assert count == 7168 and 0 < after < before
    states, shape, similarity = ast.literal_eval(run("embeddings", "nomic.gguf"))
    assert states == [6, 768] and shape == [768] and -1 <= similarity <= 1
    for file, kind, width, size in (("base.gguf", "Qwen2", 0, 270336), ("nomic.gguf", "NomicBert", 768, 147456)):
        desc, plan, value = run("detect", file).splitlines()
        params, packed, optimizer = ast.literal_eval(plan)
        assert kind in desc and int(value) == width and params == size and packed > 0 and optimizer == 8 * params
    losses("cities", 2)
    similarity, *history, width = [float(v) for v in run("pairs").splitlines()]
    assert -1 <= similarity <= 1 and len(history) == 4 and history[0] > history[-1] >= 0 and width == 768
    first, second = run("chat").splitlines()
    assert re.search(r"\b4\b", first) and re.search(r"\b12\b", second), (first, second)
    estimate, *answers = run("sessions").splitlines()
    assert re.fullmatch(r"Дополнительно [1-9]\d* байт", estimate) and sum(bool(t.strip()) for t in answers) >= 2

    (folder / "train.txt").write_text(
        "The capital of France is Paris. The capital of Germany is Berlin. The capital of Japan is Tokyo.\n" * 48)
    loss = float(run("parallel"))
    assert math.isfinite(loss) and loss > 0
    for file in ("adapter.gguf", "classifier.gguf", "head.adapter.gguf", "pairs.gguf", "city.adapter.gguf",
                 "search.adapter.gguf", "parallel.adapter.gguf", "city.ckpt", "parallel.ckpt"):
        path = folder / file
        with path.open("rb") as stream:
            assert path.stat().st_size > 32 and stream.read(4) == (b"GGUF" if path.suffix == ".gguf" else b"RUSH"), file
    assert seen == set(binaries), set(binaries) - seen


def verify(args, folder):
    compiler = args.rush.resolve(strict=True)
    binaries = {}

    def compile_one(source, binary):
        cmd = [compiler, "check" if args.check_only else "build", "--no-proof-cache", "--copies", "--paranoid"]
        if not args.check_only:
            cmd.extend(["-o", binary])
        result = subprocess.run([*cmd, source], cwd=folder, text=True, capture_output=True, timeout=180)
        assert result.returncode == 0, (source, result.stdout, result.stderr)
        if not args.check_only:
            assert binary.is_file()

    for name, body in programs():
        assert name not in binaries, name
        source = folder / f"guide_{name}.rush"
        source.write_bytes(body)
        binaries[name] = source.with_suffix("")
        compile_one(source, binaries[name])
        assert source.read_bytes() == body
    assert len(binaries) == 22
    if args.check_only:
        print("22/22 guide programs checked, execution not requested")
        return
    compile_one(ROOT / "tools/ranks.rush", folder / "ranks")
    shutil.copyfile(args.qwen, folder / "base.gguf")
    shutil.copyfile(args.nomic, folder / "nomic.gguf")
    (folder / "model.gguf").symlink_to("base.gguf")
    execute(folder, binaries)
    print("22/22 guide programs built and executed")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--check-only", action="store_true")
    parser.add_argument("--qwen", type=Path)
    parser.add_argument("--nomic", type=Path)
    options = parser.parse_args()
    if not options.check_only and not all(p and p.is_file() for p in (options.qwen, options.nomic)):
        parser.error("execution requires both --qwen and --nomic files")
    with tempfile.TemporaryDirectory(prefix="rush_guides_") as temp:
        verify(options, Path(temp))
