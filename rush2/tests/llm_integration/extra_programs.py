"""Exercise the unmodified programs beyond the tests in whole.rush.

The complete run requires Apple Silicon, clang, Qwen2.5 0.5B GGUF and a
free 127.0.0.1:8080. The agent uses only local protocol fixtures. No file
is written next to any of the sources. Run with assertions enabled.
"""

import argparse
from collections import Counter
from hashlib import sha256
import http.client
import json
import math
import os
from pathlib import Path
import shutil
import socket
import sqlite3
import struct
import subprocess
import tempfile
import time
import zlib

import agent_loopback
import training_reference


ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / "tests/programs"
PROGRAMS = ("1-cad", "2-game", "3a-chat", "3b-train", "4-images", "5-api",
            "6-search", "7-compiler", "8-agent")


def execute(cmd, folder, *args, rc=0, stdin="", timeout=300, hidden=False):
    env = dict(os.environ, RUSH_THREADS="4", RUSH_MEMORY_MB="8192")
    if hidden:
        env["RUSH_WINDOW"] = "hidden"
    p = subprocess.run([cmd, *args], cwd=folder, input=stdin, capture_output=True,
                       text=True, timeout=timeout, env=env)
    assert p.returncode == rc, (cmd, args, p.returncode, p.stdout[-500:], p.stderr[-1800:])
    return p


def png(file):
    data = file.read_bytes()
    assert data.startswith(b"\x89PNG\r\n\x1a\n")
    at, compressed, kinds = 8, bytearray(), []
    while at < len(data):
        length, kind = struct.unpack_from(">I4s", data, at)
        end = at + 8 + length
        assert zlib.crc32(data[at+4:end]) == struct.unpack_from(">I", data, end)[0]
        if kind == b"IDAT":
            compressed.extend(data[at+8:end])
        kinds.append(kind)
        at = end + 4
    assert at == len(data) and kinds[0] == b"IHDR" and kinds[-1] == b"IEND"
    w, h, bits, color, compression, filt, interlace = struct.unpack_from(">IIBBBBB", data, 16)
    assert bits == 8 and color in (2, 6) and compression == filt == interlace == 0
    pixels = zlib.decompress(compressed)
    stride = w * (4 if color == 6 else 3) + 1
    assert len(pixels) == stride * h and len(set(pixels)) > 8
    assert max(pixels[::stride]) <= 4
    return (w, h), sha256(pixels).digest()


def cad(binary, folder):
    report = execute(binary, folder).stdout.splitlines()
    stl = (folder / "bracket.stl").read_bytes()
    triangles = struct.unpack_from("<I", stl, 80)[0]
    assert triangles > 0 and len(stl) == 84 + triangles * 50
    # Validate the exported solid independently of the in-memory mesh test.
    # Binary STL uses millimetres and Z up, whereas the model has Y up.
    edges = Counter()
    points = set()
    for face in struct.iter_unpack("<12fH", stl[84:]):
        assert all(math.isfinite(x) for x in face[:12])
        a, b, c = face[3:6], face[6:9], face[9:12]
        assert len({a, b, c}) == 3
        points.update((a, b, c))
        edges.update(((a, b), (b, c), (c, a)))
    assert all(n == 1 and edges[b, a] == 1 for (a, b), n in edges.items())
    box = [max(axis) - min(axis) for axis in zip(*points)]
    assert math.dist(box, [80, 40, 28]) < 0.01, box
    glb = (folder / "bracket.glb").read_bytes()
    assert struct.unpack_from("<4sII", glb) == (b"glTF", 2, len(glb))
    n, kind = struct.unpack_from("<I4s", glb, 12)
    doc = json.loads(glb[20:20+n])
    assert kind == b"JSON" and doc["meshes"] and doc["nodes"]
    length, kind = struct.unpack_from("<I4s", glb, 20+n)
    assert kind == b"BIN\0" and len(glb) == 28+n+length
    assert 0 <= length - doc["buffers"][0]["byteLength"] < 4
    index_count = 0
    for mesh in doc["meshes"]:
        for primitive in mesh["primitives"]:
            assert primitive.get("mode", 4) == 4
            positions = doc["accessors"][primitive["attributes"]["POSITION"]]
            assert positions["type"] == "VEC3" and positions["count"] >= len(points)
            index_count += doc["accessors"][primitive["indices"]]["count"]
    assert index_count == 3 * triangles
    size, _ = png(folder / "bracket.png")
    # inspect.sheet draws six 512x470 views, one header, one part,
    # up to four diagnostics or one empty row, and an overflow indicator.
    rows = 2 + max(1, min(4, len(report))) + int(len(report) > 4)
    assert size == (1536, 940 + 34 * rows + 16), (report, size)
    print(f"CAD: {triangles} STL triangles, GLB and {size} PNG")


def film(binary, folder):
    out = folder / "out"
    out.mkdir()
    execute(binary, folder, timeout=900)
    assert sorted(p.name for p in out.iterdir()) == [f"{i:04}.png" for i in range(120)]
    frames = [png(p) for p in out.iterdir()]
    assert {size for size, _ in frames} == {(960, 540)} and len(set(frames)) == 120
    print("film: 120 distinct 960x540 frames")


def game(rush, flags, folder):
    # Run the actual main with a hidden native window. The first frames must
    # agree byte for byte with the independent off-screen rendering path.
    src = SOURCES / "2-game.rush"
    cmd = ["run", "--no-proof-cache", *flags, "--replay-window", src]
    frames = [{"width": 960, "height": 540} for i in range(6)]
    expected = [sha256((folder / "out" / f"{i:04}.png").read_bytes()).hexdigest()
                for i in range(len(frames))]

    def replay():
        trace = json.dumps({"title": "Balls", "frames": frames})
        lines = execute(rush, folder, *cmd, stdin=trace, hidden=True).stdout.splitlines()
        assert len(lines) == len(frames), lines
        result = []
        for i, line in enumerate(lines, 1):
            item = line.split()
            assert item[:4] == ["frame", str(i), "960", "540"] and len(item) == 5, item
            assert len(item[4]) == 64 and bytes.fromhex(item[4])
            result.append(item[4])
        return result

    assert replay() == expected
    frames[2]["pressed"] = ["Space"]
    jumped = replay()
    assert jumped[:2] == expected[:2]
    assert all(a != b for a, b in zip(jumped[2:], expected[2:]))
    assert len(set(jumped)) == len(frames)
    for title, data, reason in [("wrong", frames, "title mismatch"), ("Balls", [], "at least one frame"),
                                ("Balls", [{"width": 0}], "invalid window replay frame")]:
        bad = execute(rush, folder, *cmd, stdin=json.dumps(dict(title=title, frames=data)), rc=1, hidden=True)
        assert reason in bad.stderr and not bad.stdout, bad
    print("main: native hidden window, six matching frames, Space changes frames 3-6, three invalid traces rejected")


def chat(binary, folder, model):
    # Keep the document and the conversation fixed. A well-formed response
    # can still duplicate a row. The program reports that even with exit 0.
    (folder / "scan.txt").write_text("Invoice number: 420. One line. Description: apple. "
                                     "Quantity: 2. Price per item: 3. Total: 6.\n")
    shutil.copyfile(model, folder / "model.gguf")
    output = execute(binary, folder, timeout=1200).stdout
    assert output.startswith("context 16384 tokens, 1 sessions\n")
    assert "fillet" in output.lower() and len(output.split("\n\n", 1)[1]) > 100
    print(f"chat: {len(output.encode())} bytes")
    assert "the lines give " not in output, output


def train(binary, folder):
    text = "rush and layers\n" * 80
    (folder / "input.txt").write_text(text)
    log = execute(binary, folder, timeout=1200).stdout
    points = [s.split() for s in log.splitlines()]
    assert [int(i) for i, _ in points] == list(range(0, 2000, 100))
    losses = [float(x) for _, x in points]
    assert all(math.isfinite(x) and x >= 0 for x in losses)
    assert losses[-1] < min(0.02, losses[0] / 10)
    raw = (folder / "net.safetensors").read_bytes()
    n = int.from_bytes(raw[:8], "little")
    tensors = json.loads(raw[8:8+n])
    tensors.pop("__metadata__", None)
    assert len(tensors) == 12
    vocabulary = len(set(text))
    expected = {"table": [vocabulary, 96], "out": [96, vocabulary]}
    for layer in range(2):
        shapes = {"q": [96, 96], "k": [96, 96], "v": [96, 96],
                  "up": [96, 384], "down": [384, 96]}
        expected.update({f"blocks.{layer}.{key}": shape for key, shape in shapes.items()})
    shapes = {key: t["shape"] for key, t in tensors.items()}
    assert shapes == expected, shapes
    at = 0
    weights = {}
    for name, t in sorted(tensors.items(), key=lambda item: item[1]["data_offsets"]):
        start, end = t["data_offsets"]
        assert t["dtype"] == "F32" and start == at and end-start == math.prod(t["shape"]) * 4
        values = struct.unpack_from(f"<{math.prod(t['shape'])}f", raw, 8+n+start)
        assert all(math.isfinite(v) for v in values) and max(values) > min(values)
        width = t["shape"][1]
        weights[name] = [values[i:i+width] for i in range(0, len(values), width)]
        at = end
    assert len(raw) == 8 + n + at
    print(f"training: {losses[0]} -> {losses[-1]}, 12 tensors, sha256={sha256(raw).hexdigest()}")
    count, loss = training_reference.verify(weights, text)
    print(f"checkpoint: {count} correct next characters, worst mean loss {loss}")


def images(binary, folder):
    def chunk(kind, content):
        return (struct.pack(">I", len(content)) + kind + content +
                struct.pack(">I", zlib.crc32(kind + content)))

    samples = folder / "samples"
    samples.mkdir()
    (samples / "ignore.txt").write_text("unrelated file")
    for i in range(5):
        row = b"\x00" + bytes(v for x in range(128) for v in (2*x, 40*i, 255-2*x))
        data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 128, 64, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(row * 64)) + chunk(b"IEND", b""))
        (samples / f"pic{i}.png").write_bytes(data)
    execute("/usr/bin/sips", folder, "-s", "format", "jpeg", "samples/pic4.png",
            "--out", "samples/photo.jpg")
    execute(binary, folder, "samples", "--width", "96", "--out", "contact.png")
    size, first = png(folder / "contact.png")
    assert size == (384, 96), size
    execute(binary, folder, "samples", "--width", "96", "--exposure", "1")
    second_size, second = png(folder / "sheet.png")
    assert size == second_size and first != second
    (samples / "damaged.png").write_bytes(b"not a png")
    p = execute(binary, folder, "samples", "--out", "invalid.png", rc=1)
    assert p.stderr and not (folder / "invalid.png").exists()
    print("images: PNG, JPEG, exposure, two rows and malformed input")


def search(binary, folder):
    text = "skip\nRush 2\nrush 3\nRush 4\n"
    p = execute(binary, folder, "--ignore-case", "--max", "2", "rush [0-9]", stdin=text)
    assert p.stdout == "-:2: Rush 2\n-:3: rush 3\n" and not p.stderr
    (folder / "tree/sub").mkdir(parents=True)
    for path in ("tree/a.txt", "tree/sub/b.txt"):
        (folder / path).write_text(text)
    p = execute(binary, folder, "--max", "1", "Rush", "tree")
    assert sorted(p.stdout.splitlines()) == ["tree/a.txt:2: Rush 2", "tree/sub/b.txt:2: Rush 2"], p
    assert not execute(binary, folder, "absent", "tree", rc=1).stdout
    assert execute(binary, folder, "--wrong", rc=2).stderr
    print("search: stdin, nested files, per-file limits, exits 0/1/2")


def compiler(binary, folder):
    (folder / "ok.txt").write_text("a = 2\na + 3 * 4\n( a + 3 ) * 4\n100 / 5 / 2\na = a + 40\na\n0 - 8\n")
    (folder / "bad.txt").write_text("b = 2\nmissing\n")
    execute(binary, folder, "ok.txt", "--out", "expr")
    assert execute(folder / "expr", folder).stdout == "14\n20\n10\n42\n-8\n"
    bad = execute(binary, folder, "bad.txt", "--out", "wrong", rc=1)
    assert "missing has no value yet" in bad.stderr and not (folder / "wrong").exists()
    print("compiler: generated ARM64 executable, five results and missing variable")


def api(binary, folder):
    address = ("127.0.0.1", 8080)
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        probe.bind(address)
    child = subprocess.Popen([binary], cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    transcript = []

    def request(method, target, status, expected, item=None):
        assert child.poll() is None
        conn = http.client.HTTPConnection(*address, timeout=10)
        try:
            data = None if item is None else json.dumps(item, ensure_ascii=False).encode()
            conn.request(method, target, body=data, headers={"Content-Type": "application/json"})
            reply = conn.getresponse()
            text = reply.read().decode()
            assert reply.status == status, (method, target, status, reply.status, text)
            actual = text if isinstance(expected, str) else json.loads(text)
            assert actual == expected, (method, target, actual, expected)
            transcript.append((method, target, reply.status))
        finally:
            conn.close()

    try:
        # Wait for this process to own the listener, without sending probes to
        # any unrelated service which might have won a race for the fixed port.
        until = time.monotonic() + 20
        while time.monotonic() < until:
            if child.poll() is not None:
                raise RuntimeError(child.communicate())
            check = subprocess.run(["/usr/sbin/lsof", "-nP", "-a", "-p", str(child.pid),
                                    "-iTCP:8080", "-sTCP:LISTEN"], text=True, capture_output=True)
            if check.returncode == 0 and "127.0.0.1:8080 (LISTEN)" in check.stdout:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("The new server did not open its own loopback listener")
        first = dict(id=1, text="One 'quoted' note\nСтрока", done=False)
        second = dict(id=2, text="Done", done=True)
        request("GET", "/notes", 200, [])
        request("POST", "/notes", 201, first, {"text": first["text"]})
        request("POST", "/notes", 201, second, {"text": "Done", "done": True})
        request("GET", "/notes/1", 200, first)
        request("GET", "/notes/2", 200, second)
        request("GET", "/notes/7", 404, "no such note")
        request("DELETE", "/notes/1", 404, "not found")
        request("GET", "/notes", 200, [first, second])
        assert child.poll() is None
        db = sqlite3.connect((folder / "notes.db").as_uri() + "?mode=ro", uri=True)
        try:
            assert db.execute("pragma integrity_check").fetchall() == [("ok",)]
            rows = db.execute("select id, text, done from notes order by id").fetchall()
            assert rows == [(1, first["text"], 0), (2, "Done", 1)]
        finally:
            db.close()
        print("API: verified SQLite and", transcript)
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
        child.communicate()


def run(args, program):
    flags = [f"--{flag}" for flag in ("copies", "paranoid") if getattr(args, flag)]
    if program == "8-agent":
        for mode in ("allow", "deny"):
            agent_loopback.run(args.rush, flags, mode)
        return
    functions = {"1-cad": cad, "2-game": film, "3b-train": train, "4-images": images,
                 "5-api": api, "6-search": search, "7-compiler": compiler}
    with tempfile.TemporaryDirectory(prefix=program + "-") as tmp:
        folder = Path(tmp).resolve()
        binary = folder / "program"
        entry = ["--entry", "film"] if program == "2-game" else []
        execute(args.rush, folder, "build", "--no-proof-cache", *flags, *entry, "-o", binary,
                SOURCES / f"{program}.rush")
        if program == "3a-chat":
            chat(binary, folder, args.gguf)
            # The original reports a discrepancy but does not print the
            # individual fields. Check the same conversation independently
            # with single, distinct and repeated rows, including all totals.
            checks = ROOT / "tests/llm_integration/typed_records.rush"
            p = execute(args.rush, folder, "run", "--no-proof-cache", *flags,
                        "--allow", "fs.read:model.gguf", checks, "model.gguf", timeout=1200)
            records = [json.loads(line) for line in p.stdout.splitlines()]
            assert [row["number"] for row in records] == ["420", "555", "62", "83"], records
            assert [len(row["lines"]) for row in records] == [1, 1, 2, 2], records
            assert [row["total"] for row in records] == [6, 28, 34, 4], records
            print("chat: four exact records, including two identical rows")
        else:
            functions[program](binary, folder)
        if program == "2-game":
            game(args.rush, flags, folder)


def sources():
    return {p.name: sha256(p.read_bytes()).hexdigest() for p in SOURCES.glob("*.rush")}


def verify_originals():
    manifest = ROOT / "tests/model_runtime/programs.sha256"
    lines = manifest.read_text().splitlines()
    assert len(lines) == len(PROGRAMS)
    expected = {}
    for line in lines:
        digest, name = line.split("  ", 1)
        assert name == "tests/programs/" + Path(name).name
        expected[Path(name).name] = digest
    assert set(expected) == {p + ".rush" for p in PROGRAMS}
    assert sources() == expected, "a program differs from the original corpus"
    return expected


def check_options(rush):
    with tempfile.TemporaryDirectory() as folder:
        code = 'fn main() { print("main") } fn alternate() { print("other") }'
        p = execute(rush, folder, "--interp", "--entry", "alternate", "-e", code)
        assert p.stdout == "other\n"
        for invalid in ['fn main() {}', 'fn alternate(i: int) { print(i) }',
                        'fn alternate<T>() {}', 'fn alternate() requires false {}']:
            p = execute(rush, folder, "--interp", "--entry", "alternate", "-e", invalid, rc=2)
            assert not p.stdout and "--entry" in p.stderr
        for port in ("0", "00", "081", "65536", "1.2", "abc", "1234432"):
            p = execute(rush, folder, "--llm-loopback", port, "-e", code, rc=2)
            assert not p.stdout and "--llm-loopback" in p.stderr
        for invalid in (["check", "--entry", "alternate"], ["build", "--llm-loopback", "2301"],
                        ["--entry", "main", "--entry", "alternate"],
                        ["--replay-window", "--replay-window"], ["build", "--replay-window"],
                        ["--interp", "--replay-window"], ["check", "--replay-window"],
                        ["--llm-loopback", "13", "--llm-loopback", "14"]):
            execute(rush, folder, *invalid, "-e", code, rc=2)
    print("entry selection and invalid launch options verified")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rush", type=Path, default=ROOT / "build/rush")
    parser.add_argument("--gguf", type=Path)
    parser.add_argument("--copies", action="store_true")
    parser.add_argument("--paranoid", action="store_true")
    parser.add_argument("--only", nargs="+", choices=PROGRAMS, default=PROGRAMS)
    args = parser.parse_args()
    args.rush = args.rush.resolve()
    if len(set(args.only)) != len(args.only):
        parser.error("Each program may only be counted once")
    if "3a-chat" in args.only and (not args.gguf or not args.gguf.is_file()):
        parser.error("3a-chat requires --gguf FILE")
    before = verify_originals()
    if "2-game" in args.only or "8-agent" in args.only:
        check_options(args.rush)
    for name in args.only:
        print(name, flush=True)
        start = time.monotonic_ns()
        run(args, name)
        assert sources() == before
        elapsed = (time.monotonic_ns() - start) // 1_000_000
        print(f"verified {name} copies={int(args.copies)} paranoid={int(args.paranoid)} in {elapsed} ms",
              flush=True)
    label = "program" if len(args.only) == 1 else "programs"
    print(f"{len(args.only)} {label} executed and verified, all source digests unchanged")
