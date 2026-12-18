"""Produce a relocatable macOS arm64 CLI archive, without repository state."""
import gzip
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile

root = Path(__file__).resolve().parents[1]
build = Path(sys.argv[1]).resolve()
version = (root / "VERSION").read_text().strip()
if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version):
    raise SystemExit("Invalid VERSION")
name = f"rush-{version}-macos-arm64"
archive = build / (name + ".tar.gz")
files = {"bin/" + s: build / s for s in ("rush", "rush-pkg", "obj/aot_main.o", "librush_asm.a")}
files["README.md"] = root / "docs/DISTRIBUTION.md"
for pattern in ("VERSION", "docs/PACKAGES.md", "docs/STDLIB.md", "docs/stdlib.json",
                "examples/*.r", "std/*.r", "tests/py/test_packages.py",
                "tests/py/test_std_packages.py", "tests/py/test_std.py", "tests/rush/structures.r", "tests/rush/std_checks.r",
                "tools/std_api.py", "tools/pkg/Cargo.toml", "tools/pkg/Cargo.lock",
                "tools/pkg/src/*.rs", "tools/pkg/src/*/*.rs",
                "src/kernels/math_functions.inc"):
    for item in root.glob(pattern):
        files[item.relative_to(root).as_posix()] = item


def run(cwd, *command):
    return subprocess.check_output(command, cwd=cwd, text=True, timeout=40,
                                   env={**os.environ, "RUSH_HOME": str(cwd / ".home")}).strip()


with tempfile.TemporaryDirectory(dir=build) as stage:
    artifact = Path(stage) / archive.name
    with artifact.open("wb") as raw, gzip.GzipFile(filename="", mode="wb", mtime=0, fileobj=raw) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for key, source in sorted(files.items()):
                if source.is_symlink() or not source.is_file():
                    raise SystemExit(f"Unexpected input {source}")
                content = source.read_bytes()
                if key == "README.md":
                    content = content.replace(b"](", b"](docs/")
                if key == "docs/STDLIB.md":
                    content = content.replace("[План развития](PLAN.md)".encode(),
                                              "[Пакеты и Git](PACKAGES.md)".encode())
                info = tarfile.TarInfo(f"{name}/{key}")
                info.mode = 0o755 if key in ("bin/rush", "bin/rush-pkg") else 0o644
                info.size = len(content)
                tar.addfile(info, io.BytesIO(content))

    # Verify the actual compressed bytes at a different location. No source
    # tree objects, local registry, shell startup or Python code are needed.
    with tempfile.TemporaryDirectory(prefix="Rush portable ") as tmp:
        dest = Path(tmp)
        run(dest, "/usr/bin/tar", "-xzf", artifact)
        kit = dest / name
        for guide in kit.rglob("*.md"):
            for link in re.findall(r"\[[^\]]*\]\(([^ )#]+)", guide.read_text()):
                if "://" not in link and not (guide.parent / link).exists():
                    raise SystemExit(f"Broken documentation link in {guide.name} to {link}")
        cli = kit / "bin/rush"
        pkg = kit / "bin/rush-pkg"
        if run(dest, cli, "--version") != f"rush {version}":
            raise SystemExit("Mismatched toolchain version")
        run(dest, pkg, "new", "--lib", "geometry")
        (dest / "geometry/src/lib.r").write_text("export fn geometry_answer() -> int { return 42 }\n")
        run(dest, pkg, "new", "--bin", "scene")
        app = dest / "scene"
        (app / "Rush.toml").write_text(
            (app / "Rush.toml").read_text() + '\n[dependencies]\ngeometry = { path = "../geometry" }\n'
        )
        (app / "src/main.r").write_text("use geometry\nuse math\nvec3(geometry_answer(),1,2)*2\n")
        run(app, pkg, "sync")
        run(app, pkg, "verify")
        if run(app, pkg, "run", "--offline") != "vec3(84, 2, 4)":
            raise SystemExit("Relocated package check failed")
        link = dest / "rush"
        link.symlink_to(cli)
        if run(app, link, kit / "examples/kv.r") != "7.386351":
            raise SystemExit("Relocated LLM example failed")
        if run(app, link, "--io", kit / "examples/mesh.r", "--", dest / "test.png") != "1":
            raise SystemExit("Relocated mesh example failed")

    checksum = hashlib.sha256(artifact.read_bytes()).hexdigest()
    artifact.replace(archive)
    digest = Path(stage) / (archive.name + ".sha256")
    digest.write_text(f"{checksum}  {archive.name}\n")
    digest.replace(archive.parent / digest.name)
    print(f"Verified {archive.name} ({archive.stat().st_size} bytes) SHA-256 {checksum}")
