"""Verify 1 -> 2 and 2 -> 1 process restarts of the stock fine-tuning CLI.

Uses a local Qwen2.5 0.5B Q5_0 GGUF, four CPU threads per process, a fresh
loopback group and only temporary outputs. Full also writes dense GGUF files
and 5.9 GB checkpoints. Allow space for a reference and a resumed run.
"""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
INPUTS = ("examples/llm/finetune.rush", "tools/ranks.rush")


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as src:
        for chunk in iter(lambda: src.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def compare(a, b):
    assert a.stat().st_size == b.stat().st_size > 0, (a, b)
    with a.open("rb") as first, b.open("rb") as second:
        for offset, chunk in enumerate(iter(lambda: first.read(1024 * 1024), b"")):
            assert second.read(len(chunk)) == chunk, (a, b, "MiB", offset)
        assert second.read(1) == b""


def data(path, endings):
    # Only "The" is masked. The samples have different target lengths.
    path.write_text("".join(json.dumps({"prompt": "The", "completion": text}) + "\n"
                            for text in endings))


def train(folder, gguf, method, prefix, parallel, steps, resume):
    env = dict(os.environ, RUSH_THREADS="4",
               RUSH_MEMORY_MB="32768" if method == "Full" else "8192")
    rate = "0.000002" if method == "Full" else "0.0003"
    cmd = [folder / "tune", gguf, folder / "train.jsonl", prefix,
           "--valid", folder / "valid.jsonl", "--jsonl", "--steps", str(steps),
           "--batch", "1" if parallel else "2"]
    if resume:
        # No method or other training configuration: these must survive on disk.
        cmd.append("--resume")
    else:
        cmd.extend(["--method", method, "--rank", "4", "--alpha", "8",
                    "--lr", rate, "--context", "32"])
    if parallel:
        env["RUSH_DDP_KEY"] = secrets.token_hex(32)
        cmd = [folder / "ranks", "2", *cmd, "--distributed", "--timeout", "240"]
    print(method, "ranks", 2 if parallel else 1, "steps", steps, "resume", resume, flush=True)
    done = subprocess.run(cmd, env=env, cwd=folder, stdout=subprocess.PIPE, text=True, check=True)
    log = done.stdout
    print(log, end="", flush=True)
    ranks = re.findall(r"^rank (\d+) of 2 on Cpu$", log, re.M)
    assert sorted(ranks) == (["0", "1"] if parallel else []), log
    targets, params = (290, 494032768) if method == "Full" else (48, 270336)
    projections, packed = (168, 157687488) if method == "QLoRA" else (0, 0)
    assert log.splitlines().count(
        f"{targets} tensors, {params} trainable parameters, {params * 8} AdamW bytes") == 1
    assert log.splitlines().count(
        f"391859712 base bytes, {projections} four-bit projections, {packed} NF4 bytes") == 1
    losses = re.findall(r"^step (\d+) loss (\S+)$", log, re.M)
    valid = re.findall(r"^step (\d+) validation loss (\S+) perplexity (\S+) on 6 predictions$", log, re.M)
    start = int(resume)
    assert [int(i) for i, _ in losses] == list(range(start + 1, start + steps + 1)), log
    assert [int(i) for i, *_ in valid] == [start, start + steps], log
    for _, loss, perplexity in valid:
        assert math.isclose(math.exp(float(loss)), float(perplexity), rel_tol=1e-6), log
    assert log.count("validation loss ") == 2 and log.count(" loss ") == 2 + steps, log
    assert all(math.isfinite(float(v)) and float(v) > 0
               for row in losses + valid for v in row[1:]), log
    assert log.splitlines().count(f"{method} step {start + steps}, checkpoint {prefix}.ckpt") == 1
    assert prefix.with_suffix(".ckpt").stat().st_size > 12 * params
    export = prefix.with_suffix(".gguf" if method == "Full" else ".adapter.gguf")
    with export.open("rb") as model:
        assert model.read(4) == b"GGUF"
    assert export.stat().st_size > 0
    return losses, valid


def exercise(folder, gguf, method):
    output = ".gguf" if method == "Full" else ".adapter.gguf"
    with tempfile.TemporaryDirectory(dir=folder) as ref:
        reference = Path(ref) / "serial"
        losses, validation = train(folder, gguf, method, reference, False, 2, False)
        assert float(validation[-1][1]) < float(validation[0][1]), validation
        intermediate = None
        for start_parallel in (False, True):
            with tempfile.TemporaryDirectory(dir=folder) as run:
                prefix = Path(run) / "resumed"
                first, before = train(folder, gguf, method, prefix, start_parallel, 1, False)
                assert first == losses[:1] and before[0] == validation[0]
                snapshot = (before[1], digest(prefix.with_suffix(".ckpt")),
                            digest(prefix.with_suffix(output)))
                if intermediate is not None:
                    assert snapshot == intermediate, (snapshot, intermediate)
                intermediate = snapshot
                step, after = train(folder, gguf, method, prefix, not start_parallel, 1, True)
                assert before[1] == after[0] and step == losses[1:] and after[1] == validation[1]
                for suffix in (".ckpt", output):
                    compare(reference.with_suffix(suffix), prefix.with_suffix(suffix))
        print(method, "first step hashes", *intermediate[1:])
        for suffix in (".ckpt", output):
            path = reference.with_suffix(suffix)
            print(method, suffix, path.stat().st_size, digest(path), "equal across all three runs")


def run(args):
    gguf = args.gguf.resolve(strict=True)
    compiler = args.rush.resolve(strict=True)
    inputs = [compiler, gguf, *(ROOT / item for item in INPUTS)]
    before = list(map(digest, inputs))
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory).resolve()
        for src, exe in zip(INPUTS, ["tune", "ranks"]):
            subprocess.run([compiler, "build", "--no-proof-cache", "--copies", "--paranoid",
                            "-o", folder / exe, ROOT / src], cwd=ROOT, check=True)
        data(folder / "train.jsonl", [" capital of France is Paris.",
                                      " capital of Japan is the city of Tokyo."])
        data(folder / "valid.jsonl", [" capital of Italy is Rome."])
        for method in args.methods:
            exercise(folder, gguf, method)
        assert list(map(digest, inputs)) == before
    print("uninterrupted, 1 -> 2 and 2 -> 1 all matched:", *args.methods)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--gguf", type=Path, required=True)
    parser.add_argument("--methods", nargs="+", choices=["LoRA", "QLoRA", "Full"],
                        default=["LoRA", "QLoRA"])
    run(parser.parse_args())
