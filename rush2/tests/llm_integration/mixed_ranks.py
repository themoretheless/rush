"""Run typed_ranks.rush across a host and a local Linux ARM64 Docker VM.

The Linux worker is rank zero. Only its temporary port is published on
loopback. No mounts, pulls, external rendezvous service or saved key.
"""

import argparse
import hashlib
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import time


PORT = 29500


def docker(*args, env=None):
    result = subprocess.run(["docker", *args], check=True, text=True, env=env,
                            stdout=subprocess.PIPE, timeout=90)
    return result.stdout.strip()


def group_modes(network):
    if network:
        return ("train", "graph")
    return ("train", "layout", "weights", "moments", "rate", "objective", "empty", "epsilon")


def wait_for_listener(box, leader=None):
    # Docker's forwarding port can accept a connection before the guest
    # listener exists. Do not consume a worker slot with a probe.
    until = time.monotonic() + 15
    while (leader is None or leader.poll() is None) and time.monotonic() < until:
        for entry in docker("exec", box, "cat", "/proc/net/tcp").splitlines()[1:]:
            fields = entry.split()
            if fields[1] == f"00000000:{PORT:04X}" and fields[3] == "0A":
                return
        time.sleep(0.05)
    raise RuntimeError("training coordinator did not start listening")


def verify_checkpoints(directory, container):
    for method in ("LoRA", "QLoRA", "Full"):
        name = f"{method}-0"
        docker("cp", f"{container}:/tmp/{name}", str(directory / name))
        expected = (directory / name).read_bytes()
        assert expected, name
        for rank in (1, 2):
            assert (directory / f"{method}-{rank}").read_bytes() == expected, (method, rank)
        print(f"{method}: 3 identical checkpoints, {len(expected)} bytes, "
              f"sha256={hashlib.sha256(expected).hexdigest()}", flush=True)


def run(native, linux, mode, network):
    size = 3 if mode == "train" else 2
    key = secrets.token_hex(32)
    with tempfile.TemporaryDirectory() as tmp:
        container = docker(
            "create", "--pull=never", "--user=65534:65534", "--cap-drop=ALL",
            "--security-opt=no-new-privileges", "--workdir=/tmp", "--pids-limit=128",
            f"--publish=127.0.0.1::{PORT}", "-e", "RUSH_DDP_KEY", "-e", "RUSH_THREADS=2",
            "-e", "MASTER_ADDR=0.0.0.0", "-e", f"MASTER_PORT={PORT}", "-e", "RANK=0",
            "-e", f"WORLD_SIZE={size}", "debian:bookworm-slim", "./rank", mode, ".",
            env=dict(os.environ, RUSH_DDP_KEY=key))
        workers = []
        try:
            docker("cp", str(linux), f"{container}:/tmp/rank")
            docker("start", container)
            ip, port = docker("port", container, f"{PORT}/tcp").split(":")
            assert ip == "127.0.0.1" and 0 < int(port) <= 65535, (ip, port)
            wait_for_listener(container)
            for rank in range(1, size):
                env = dict(PATH=os.environ["PATH"], RUSH_THREADS="2", RANK=str(rank),
                           MASTER_ADDR=ip, MASTER_PORT=port, WORLD_SIZE=str(size), RUSH_DDP_KEY=key)
                workers.append(subprocess.Popen([native, mode, "."], env=env, cwd=tmp))
            results = [p.wait(timeout=75) for p in workers]
            status = docker("wait", container)
            assert status == "0" and all(rc == 0 for rc in results), (mode, status, results)
            if mode == "train":
                verify_checkpoints(Path(tmp), container)
                print(f"mixed ranks: {9 if network else 15} weighted reductions with resume", flush=True)
            else:
                print(f"mixed ranks: rejected {mode} mismatch on both systems", flush=True)
        except Exception:
            print(docker("logs", container))
            raise
        finally:
            for p in workers:
                if p.poll() is None:
                    p.kill()
                    p.wait()
            docker("rm", "-f", container)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("native", type=Path)
    parser.add_argument("linux", type=Path)
    parser.add_argument("--network", action="store_true", help="use graph_ranks.rush binaries")
    args = parser.parse_args()
    for binary in (args.native, args.linux):
        if not binary.is_file() or not os.access(binary, os.X_OK):
            raise SystemExit(f"Expected an executable: {binary}")
    for check in group_modes(args.network):
        run(args.native.resolve(), args.linux.resolve(), check, args.network)
