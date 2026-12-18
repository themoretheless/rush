"""Verify all workspace std packages via rush-pkg workspace check, bundling, and test suites."""
import subprocess
import sys
import tempfile
from pathlib import Path


def run(cmd, cwd, timeout=120):
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    if proc.returncode != 0:
        raise AssertionError(
            f"command failed (exit={proc.returncode}): {' '.join(map(str, cmd))}\n"
            f"--- stdout ---\n{proc.stdout}\n--- stderr ---\n{proc.stderr}"
        )
    return proc


def main():
    args = sys.argv[1:]
    aot = "--aot" in args
    pos = [a for a in args if a != "--aot"]
    root = Path(__file__).resolve().parents[2]
    build = (root / (pos[0] if pos else "build")).resolve()
    rush_bin = build / "rush"
    rush_pkg = build / "rush-pkg"

    assert rush_bin.is_file(), f"missing {rush_bin}"
    assert rush_pkg.is_file(), f"missing {rush_pkg}"

    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        cache_dir = tmp / "cache"

        ws_list = run(
            [str(rush_pkg), "--manifest-dir", str(root), "--cache-dir", str(cache_dir), "workspace", "list"],
            cwd=root,
        )
        subdirs = [line.split()[0] for line in ws_list.stdout.splitlines() if line.strip()]
        assert len(subdirs) == 14, f"expected 14 workspace packages, got {len(subdirs)}: {subdirs}"

        run(
            [str(rush_pkg), "--manifest-dir", str(root), "--cache-dir", str(cache_dir), "workspace", "check"],
            cwd=root,
        )

        cert = tmp / "tls_cert.pem"
        key = tmp / "tls_key.pem"
        run(
            [
                "openssl", "req", "-x509", "-newkey", "ec",
                "-pkeyopt", "ec_paramgen_curve:prime256v1",
                "-nodes", "-keyout", str(key), "-out", str(cert),
                "-days", "1", "-subj", "/CN=localhost",
                "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
            ],
            cwd=tmp,
        )

        for subdir in subdirs:
            pkg_dir = root / subdir
            name = pkg_dir.name
            lib_r = tmp / f"{name}_lib.r"
            test_src = pkg_dir / "tests" / "test.r"
            assert test_src.is_file(), f"missing {test_src}"

            run(
                [
                    str(rush_pkg),
                    "--manifest-dir", str(pkg_dir),
                    "--cache-dir", str(cache_dir),
                    "bundle",
                    "--emit-program", str(lib_r),
                ],
                cwd=root,
            )

            combined = tmp / f"{name}_test.r"
            combined.write_text(lib_r.read_text() + "\n" + test_src.read_text())

            jit_cmd = [str(rush_bin), "--io", "--threads", "4", str(combined)]
            if name == "http":
                jit_cmd.extend(["--", str(cert), str(key)])
            jit_res = run(jit_cmd, cwd=tmp)
            assert jit_res.stdout.strip() == "0", (
                f"{name} JIT failed: stdout={jit_res.stdout!r}, stderr={jit_res.stderr!r}"
            )

            if aot:
                asm_path = tmp / f"{name}_test.s"
                exe_path = tmp / f"{name}_test_aot"
                asm_res = run([str(rush_bin), "--io", "--emit-asm", str(combined)], cwd=tmp)
                asm_path.write_text(asm_res.stdout)
                run(
                    [
                        "clang", "-arch", "arm64",
                        str(asm_path),
                        str(build / "obj" / "aot_main.o"),
                        str(build / "librush_asm.a"),
                        "-o", str(exe_path),
                    ],
                    cwd=tmp,
                )
                aot_cmd = [str(exe_path)]
                if name == "http":
                    aot_cmd.extend([str(cert), str(key)])
                aot_res = run(aot_cmd, cwd=tmp)
                assert aot_res.stdout.strip() == "0", (
                    f"{name} AOT failed: stdout={aot_res.stdout!r}, stderr={aot_res.stderr!r}"
                )

            mode = "JIT+AOT" if aot else "JIT"
            print(f"PASS {name} ({mode})")

        subpkgs = [
            "packages/http/bench",
            "packages/json/bench",
            "packages/time/bench",
            "packages/uuid/bench",
            "packages/yaml/bench",
            "packages/serde/cli",
            "packages/hub/cli",
        ]
        for sub_rel in subpkgs:
            sub_dir = root / sub_rel
            slug = sub_rel.replace("/", "_")
            prog_r = tmp / f"{slug}.r"
            run(
                [
                    str(rush_pkg),
                    "--manifest-dir", str(sub_dir),
                    "--cache-dir", str(cache_dir),
                    "bundle",
                    "--emit-program", str(prog_r),
                ],
                cwd=root,
            )
            run([str(rush_bin), "--io", "--check", str(prog_r)], cwd=tmp)
            print(f"PASS {sub_rel} (check)")

    print(f"All {len(subdirs)} packages and {len(subpkgs)} sub-packages passed")


if __name__ == "__main__":
    main()
