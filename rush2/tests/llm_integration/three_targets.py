"""Check one training group across macOS arm64, Linux arm64 and Windows x86-64.

Build the same typed_ranks.rush (or graph_ranks.rush with --network) for all
three targets. Pass the three executables and a local Debian amd64 image with
/usr/lib/wine/wine64. Nothing is pulled. No host directories are mounted.
"""

import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import secrets
import subprocess
import tempfile

from mixed_ranks import PORT, docker, group_modes, verify_checkpoints, wait_for_listener


WINE = "/usr/lib/wine/wine64"


def container(stack, platform, options, image):
    box = docker("create", "--pull=never", "--platform=" + platform, "--user=65534:65534",
                 "--cap-drop=ALL", "--security-opt=no-new-privileges", "--workdir=/tmp",
                 "--pids-limit=192", "-e", "RUSH_THREADS=2", *options,
                 "--entrypoint=/bin/sleep", image, "600")
    stack.callback(docker, "rm", "-f", box)
    docker("start", box)
    return box


def peer(box, size, rank, mode):
    command = ("./rank",) if rank == 0 else (WINE, "/tmp/rank.exe")
    host = "0.0.0.0" if rank == 0 else "127.0.0.1"
    return ["docker", "exec", "-e", "RUSH_DDP_KEY", "-e", f"RANK={rank}",
            "-e", f"WORLD_SIZE={size}", "-e", f"MASTER_ADDR={host}",
            "-e", f"MASTER_PORT={PORT}", box, *command, mode, "."]


def check(native, linux, windows, port, mode):
    size = 3 if mode == "train" else 2
    key = secrets.token_hex(32)
    env = dict(os.environ, RUSH_DDP_KEY=key)
    processes = []
    with tempfile.TemporaryDirectory() as tmp:
        try:
            for rank, box in enumerate((linux, windows)):
                processes.append(subprocess.Popen(peer(box, size, rank, mode), env=env))
                if rank == 0:
                    wait_for_listener(linux, processes[0])
            if mode == "train":
                host = dict(PATH=os.environ["PATH"], MASTER_ADDR="127.0.0.1", MASTER_PORT=port,
                            RANK="2", WORLD_SIZE="3", RUSH_THREADS="2", RUSH_DDP_KEY=key)
                processes.append(subprocess.Popen([native, mode, "."], env=host, cwd=tmp))
            status = [p.wait(timeout=75) for p in processes]
            assert status == [0] * size, (mode, status)
            if mode == "train":
                for method in ("LoRA", "QLoRA", "Full"):
                    name = f"{method}-1"
                    docker("cp", f"{windows}:/tmp/{name}", str(Path(tmp) / name))
                verify_checkpoints(Path(tmp), linux)
            else:
                print(f"Linux and Wine rejected {mode} mismatch", flush=True)
        finally:
            for p in processes:
                if p.poll() is None:
                    p.kill()
                    p.wait()


def run(args):
    with ExitStack() as stack:
        linux = container(stack, "linux/arm64", [f"--publish=127.0.0.1::{PORT}"], "debian:bookworm-slim")
        # The Windows worker connects to Linux via loopback in the same VM.
        opts = ["--network=container:" + linux, "-e", "HOME=/tmp/worker",
                "-e", "WINEPREFIX=/tmp/worker/prefix", "-e", "WINEARCH=win64",
                "-e", "XDG_RUNTIME_DIR=/tmp/worker", "-e", "WINEDEBUG=-all", "-e", "LC_ALL=C.UTF-8",
                "-e", "WINEDLLOVERRIDES=mscoree,mshtml="]
        windows = container(stack, "linux/amd64", opts, args.wine_image)
        ip, port = docker("port", linux, f"{PORT}/tcp").split(":")
        assert ip == "127.0.0.1" and 0 < int(port) <= 65535, (ip, port)
        docker("cp", str(args.linux), f"{linux}:/tmp/rank")
        docker("cp", str(args.windows), f"{windows}:/tmp/rank.exe")
        docker("exec", windows, "mkdir", "-m700", "/tmp/worker")
        # Initialise the Wine prefix and test Windows-only training before
        # starting the distributed workers with their unchanged deadlines.
        local = docker("exec", "-e", "RUSH_DDP_KEY", windows, WINE, "/tmp/rank.exe",
                       env=dict(os.environ, RUSH_DDP_KEY=secrets.token_hex(32)))
        expected = ("branched GGUF: 9 reductions, equal checkpoints and rejected graph mismatch"
                    if args.network else
                    "typed ranks: 15 weighted updates, 3 identical checkpoints and 7 rejected mismatches")
        assert local == expected, local
        print("Wine:", local, flush=True)
        for mode in group_modes(args.network):
            check(args.native.resolve(), linux, windows, port, mode)
        print(f"three targets: {9 if args.network else 15} weighted reductions with resume")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    for target in ("native", "linux", "windows"):
        parser.add_argument(target, type=Path)
    parser.add_argument("--wine-image", required=True)
    parser.add_argument("--network", action="store_true", help="use graph_ranks.rush binaries")
    args = parser.parse_args()
    if not args.wine_image or args.wine_image.startswith("-"):
        parser.error("expected a local Wine image name or ID")
    for binary in (args.native, args.linux, args.windows):
        if not binary.is_file() or not os.access(binary, os.X_OK):
            parser.error(f"expected an executable: {binary}")
    run(args)
