"""Build and compare public packed workloads. Run from rush2 on macOS ARM64."""
import argparse
import csv
import io
from pathlib import Path
import subprocess
import tarfile
import tempfile


def run(*args, **kw):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE,
                          timeout=300, **kw).stdout.decode().splitlines()


def container(folder, platform, image, loader):
    # Copy just the executables. No host paths or network in the guest.
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w") as tar:
        for name in ("packed.exe", "selection.exe", "views.exe", "matrix.exe", "bench.exe"):
            tar.add(folder / name, arcname=name)
    command = ('set -e; mkdir /work; cd /work; tar xf -; '
               'if [ -n "$1" ]; then "$1" /work/packed.exe; "$1" /work/selection.exe; "$1" /work/views.exe; "$1" /work/matrix.exe; "$1" /work/bench.exe; '
               'else ./packed.exe; ./selection.exe; ./views.exe; ./matrix.exe; ./bench.exe; fi')
    return run("docker", "run", "--rm", "-i", "--network", "none",
               "--platform", platform, "-e", "WINEARCH=win64", "-e", "WINEDEBUG=-all",
               "-e", "XDG_RUNTIME_DIR=/tmp", "--entrypoint", "sh", image,
               "-c", command, "runner", loader, input=archive.getvalue())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rush", default="build/rush")
    parser.add_argument("--linux", default="debian:bookworm-slim")
    parser.add_argument("--wine-image", required=True)
    parser.add_argument("--wine", default="/usr/lib/wine/wine64")
    parser.add_argument("--output", type=Path, default=Path("build/packed-cross.csv"))
    args = parser.parse_args()
    rows = []
    reference = {}
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        test, bench = folder / "packed.exe", folder / "bench.exe"
        selection = folder / "selection.exe"
        for target in ("macos-arm64", "linux-arm64", "windows-x86_64"):
            opts = [] if target == "macos-arm64" else ["--target", target]
            for src, dst in (("tests/packed.rush", test), ("tests/selection.rush", selection), ("tests/views.rush", folder / "views.exe"), ("tests/packed_matrix.rush", folder / "matrix.exe"), ("bench/packed_cross.rush", bench)):
                run(args.rush, "--std", "std", "build", "--verify", *opts, src, "-o", dst)
            if target == "macos-arm64":
                output = run(test) + run(selection) + run(folder / "views.exe") + run(folder / "matrix.exe") + run(bench)
            elif target == "linux-arm64":
                output = container(folder, "linux/arm64", args.linux, "")
            else:
                output = container(folder, "linux/amd64", args.wine_image, args.wine)
            if output[:5] != ["25 packed kernels passed", "6 selection and reduction kernels passed", "packed views passed", "packed matrix passed", "kernel,round,ns,checksum"]:
                raise ValueError(f"{target} unexpected output {output[:5]}")
            seen = set()
            for name, r, ns, checksum in csv.reader(output[5:]):
                key = name, int(r)
                if key in seen or not 1 <= int(r) <= 5 or int(ns) < 0:
                    raise ValueError((target, key, ns))
                seen.add(key)
                if target == "macos-arm64":
                    reference.setdefault(name, int(checksum))
                if reference.get(name) != int(checksum):
                    raise ValueError((target, key, checksum, reference.get(name)))
                rows.append([target, name, r, ns, checksum])
            if len(seen) != 205 or len(reference) != 41:
                raise ValueError(f"{target} incomplete workload")
            print(target, "41 workloads and 205 measurements passed")
    args.output.parent.mkdir(exist_ok=True, parents=True)
    with args.output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["target", "kernel", "round", "ns", "checksum"])
        writer.writerows(rows)


if __name__ == "__main__":
    main()
