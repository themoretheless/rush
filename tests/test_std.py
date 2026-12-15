"""Run native standard modules through JIT, AOT, and the public C ABI."""
from pathlib import Path
import ctypes as ct
import math
import re
import random
import struct
import subprocess
import sys
import tempfile
import zlib

root = Path(__file__).resolve().parents[1]
build = Path(sys.argv[1]).resolve()
rush = build / "rush-asm"


def run(*args, reject=False):
    p = subprocess.run(args, capture_output=True, timeout=30, cwd=tmp)
    assert p.returncode == int(reject), (args[:3], p.returncode, p.stderr[:400])
    return p.stderr if reject else p.stdout


def binary(source, io=False):
    flags = ["--io"] if io else []
    assert not run(rush, *flags, "--check", source)
    asm = run(rush, *flags, "--emit-asm", source)
    assert asm.startswith(b".text")
    assert asm == run(rush, *flags, "--emit-asm", source)
    path = tmp / (source.stem + ".s")
    path.write_bytes(asm)
    exe = path.with_suffix(".out")
    run("clang", "-arch", "arm64", "-Wl,-dead_strip", path, build / "obj/aot_main.o",
        build / "librush_asm.a", "-o", exe)
    return exe


def compare(source, expected):
    exe = binary(source)
    assert run(rush, source) == run(exe) == expected, source


def check_png(data, width, height):
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    chunks = {}
    while pos < len(data):
        n = int.from_bytes(data[pos:pos+4], "big")
        chunk = data[pos+4:pos+n+8]
        assert zlib.crc32(chunk) == int.from_bytes(data[pos+n+8:pos+n+12], "big")
        assert chunk[:4] not in chunks
        chunks[chunk[:4]] = chunk[4:]
        pos += 12+n
    assert pos == len(data) and list(chunks) == [b"IHDR", b"IDAT", b"IEND"]
    assert chunks[b"IHDR"] == struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    pixels = zlib.decompress(chunks[b"IDAT"])
    stride = 1 + width*4
    assert len(pixels) == stride * height and not any(pixels[::stride])
    if width == 960:
        # The indexed scene has a vertical gradient and a nonempty border.
        occupied = []
        for i in range(height):
            row = pixels[i*stride+1:(i+1)*stride]
            assert set(row[3::4]) == {255}
            assert row[:4] == row[-4:]
            occupied.append(width - row.count(row[:4]))
        assert not any(occupied[:30] + occupied[-30:])
        assert sum(occupied) > width*height*0.2
        assert max(occupied) > width//2
        return
    bg = pixels[1:5]
    assert pixels.count(bg) < width * height * .98
    assert pixels.count(bg) > width * height * .25


def example(name, width, height):
    source = root / "examples" / (name + ".r")
    output = tmp / (name + ".png")
    assert not run(rush, "--check", "--io", source, "--", output)
    assert not output.exists(), "checking executed a file-writing program"
    exe = binary(source, io=True)
    assert run(rush, "--io", source, "--", output) == b"1\n"
    first = output.read_bytes()
    check_png(first, width, height)
    assert run(exe, output) == b"0\n" and output.read_bytes() == first
    output.unlink()
    assert run(exe, output) == b"1\n" and output.read_bytes() == first


def native_math():
    src = (root / "src/math_functions.inc").read_text()
    declarations = re.findall(r"RUSH_MATH (\w+), ([12])", src)
    assert len(declarations) == 26
    code = ["use math", "fn verify() -> int {"]
    for i, (name, arity) in enumerate(declarations, 1):
        args = [0.75] if arity == "1" else [0.75, 2]
        value = 1.0 if name == "round" else getattr(math, name)(*args)
        call = name + "(" + ",".join(map(str, args)) + ")"
        code.append(f"if !(abs({call}-({value:.17f}))<0.000000000001) {{return {i}}}")
    code.extend(["return 1337", "}", "verify()"])
    source = tmp / "functions.r"
    source.write_text("\n".join(code))
    compare(source, b"1337\n")


def cache_oracle():
    # Four query heads share two KV heads, with different key/value widths.
    # Compute every prefix independently, without the Rush attention code.
    rng = random.Random(2741)
    history = []
    code = ["use llm"]
    run_steps = ["fn steps() -> int {", "mut c=kv_cache(9,2,3,2)"]
    for step in range(9):
        key = [rng.uniform(-2, 2) for _ in range(6)]
        value = [rng.uniform(-4, 4) for _ in range(4)]
        q = [rng.uniform(-5, 5) for _ in range(12)]
        if step == 6:
            q[0] = 10000.0
        history.append((key, value))
        code.append(f"fn step{step}(mut c:KVCache) -> int {{")
        for name, vec in (("q", q), ("k", key), ("v", value)):
            code.append(f"mut {name}=f64_buf({len(vec)})")
            code.extend(f"{name}[{i}]= {x:.17f}" for i, x in enumerate(vec))
        code.append("mut out=f64_buf(8)")
        code.append("if !kv_step_into(c,q,k,v,out) {return 0}")
        for h in range(4):
            group = h // 2
            scores = [math.fsum(q[h*3+j]*k[group*3+j] for j in range(3)) / math.sqrt(3)
                      for k, _ in history]
            weights = [math.exp(x - max(scores)) for x in scores]
            for d in range(2):
                ref = math.fsum(w*v[2*group+d] for w, (_, v) in zip(weights, history)) / math.fsum(weights)
                code.append(f"if !(abs(out[{2*h+d}]-({ref:.17f}))<0.000000000001) {{return 0}}")
        code.append("return 1}")
        run_steps.append(f"if !step{step}(c) {{return {step+1}}}")
    code.extend(run_steps + ["return 1337}", "steps()"])
    source = tmp / "independent_attention.r"
    source.write_text("\n".join(code))
    compare(source, b"1337\n")


def diagnostics():
    for text in (
        "use unknown\n1",
        "use math sin(2)",
        "use gfx2d\nuse llm\nfn vec3() {return 1}\nvec3()",
        "use math\nstruct Vec3 {x:int}\n7",
        "use math\nfn sin(x) {return x}\nsin(4)",
        'use math\ncos("hello")',
        "use math\npow(1)",
        "use math\nsin(1,2)",
        "use math\nlength3(42)",
        "use math\nfn bad() -> Vec3 {return 1}\nbad()",
        "use math\nfn bad(x:int) -> Vec3 {if x {return 1};return vec3(0,0,0)}\nbad(1)",
        "use math\nfn bad() -> float {vec3(0,0,0)}\nbad()",
        "use math\nmut x=vec3(1,2,3);x=42;x",
        "use math\nfn bad(x:int) {if x {return vec2(1,2)};return 1}\nbad(1)",
        "use math\nvec2(1,2)+vec3(3,4,5)",
        "use math\nvec3(1,2,3)*vec3(3,2,1)",
        "use math\nvec2(1,2)+3",
        "use math\nvec2(1,2)%2",
        "use math\n1/vec2(1,2)",
        "use math\nsqrt(vec2(1,2))",
        "use math\n-int(vec2(1,2))",
        "use math\nmut a=vec2(1,2);a+=vec3(0,0,0)",
        "use math\nmut a=1;a*=vec2(0,0)",
        "use math\nVec2{x:vec2(1,2),y:2}",
        "use math\n-matrix(1,1,f64_buf(1))",
        "use math\nlength3(vec2(1,2))",
        "use llm\nsoftmax(i64_buf(2))",
        "use llm\nargmax(0)",
        "use llm\nkv_cache(1,2.5,3,4)",
        "use llm\nkv_push(kv_cache(1,1,1,1),i64_buf(1),f64_buf(1))",
        "use math\ntensor(f64_buf(4),f64_buf(2))",
        "use gfx3d\nmesh3(i64_buf(3),i64_buf(3))",
        "use gfx3d\ntransform3(vec2(1,2),quat(0,0,0,1),vec3(1,1,1))",
        "use gfx2d\ncanvas(1.5,2)",
        'use gfx2d\nsave_png(canvas(8,8),"forbidden")',
        "use math\npipe_queue(2,0).head",
        "use math\nlet q=pipe_queue(2,0); q.cap=1",
        "use math\nlet t=cancel_token(10); t.used_bytes=0",
        "use math\nlet v=vec3(1,2,3); v.x=9.0",
        "use math\nlet v=vec3(1,2,3); v.x+=1.0",
        "use math\nlet m=matrix(2,2,f64_buf(4)); m.rows=9",
        "use math\nlet t=tensor(f64_buf(4),i64_buf(1)); t.offset=1",
        "use gfx2d\nlet c=canvas(4,4); c.width=1",
        "use gfx3d\nlet cam=look_at(vec3(0,0,5),vec3(0,0,0),vec3(0,1,0),1.0,0.1,10.0); cam.eye.x=1.0",
        "use llm\nlet kv=kv_cache(4,1,2,2); kv.heads=9",
        "use math\nlet q=pipe_queue(4,0); PipeQueue{..q}",
        "readonly struct P { x: int }; let p = P { x: 1 }; p.x = 2",
        "struct Mix { readonly id: int, val: int }; let m = Mix { id: 1, val: 2 }; m.id = 3",
        "readonly struct P { x: int }; readonly struct Q { x: int }; let p = P { x: 1 }; Q { ..p }",
        "let x = 1; x = 2",
        "let x = 1; x += 1",
        "const x = 1",
        "readonly x = 1",
        "fn f(x: int) -> int { x = 2; return x }; f(1)",
        "let b = f64_buf(2); let c: readonly f64_buf = b; c[0] = 1.0",
        "let b = f64_buf(2); let c: readonly f64_buf = b; c[0] += 1.0",
        "let b = f64_buf(2); let c: readonly f64_buf = b; buf_fill(c, 1.0)",
        "let dst: readonly i64_buf = i64_buf(2); buf_copy(dst, 0, i64_buf(2), 0, 2)",
        "fn bad(c: readonly f64_buf) -> f64_buf { return c }; bad(f64_buf(1))",
        "fn take_mut(mut b: f64_buf) -> int { return len(b) }; let c: readonly f64_buf = f64_buf(1); take_mut(c)",
        "use math\nlet a = array(2, vec3(0,0,0)); let ca: readonly Vec3[] = a; ca[0] = vec3(1,1,1)",
        "sin(0)",
    ):
        for flag in ("--check", "--emit-asm"):
            run(rush, flag, "-e", text, reject=True)
    assert not (tmp / "forbidden").exists()
    bad = 'use math\nlet x="ёж"; missing'
    err = run(rush, "--check", "-e", bad, reject=True)
    assert b"line 2, column 13" in err, err
    assert f"source byte {bad.encode().index(b'missing')}".encode() in err
    err = run(rush, "--check", "-e", "use llm\nrms_norm(f64_buf(1),0,1)", reject=True)
    assert b"line 2" in err and b"argument 2" in err
    assert run(rush, "-e", "fn use(a) {return a};use(13)") == b"13\n"
    assert run(rush, "-e", "fn legacy(x:num) {return x*2.0};legacy(9)") == b"18\n"


def embedded(filename):
    lib = ct.CDLL(str(build / "librush_asm.dylib"))
    lib.rush_asm_compile.argtypes = [ct.c_char_p, ct.c_size_t, ct.c_int]
    lib.rush_asm_compile.restype = ct.c_void_p
    lib.rush_asm_exec.argtypes = [ct.c_void_p, ct.POINTER(ct.c_int64)]
    lib.rush_asm_exec.restype = ct.c_int
    lib.rush_asm_free.argtypes = [ct.c_void_p]
    lib.rush_asm_free.restype = None
    src = (root / filename).read_bytes()
    program = lib.rush_asm_compile(src, len(src), 0)
    assert program
    try:
        for _ in range(16):
            result = (ct.c_int64 * 4)()
            assert not lib.rush_asm_exec(program, result)
            assert result[:3] == [0, 0, 1337], list(result)
    finally:
        lib.rush_asm_free(program)


with tempfile.TemporaryDirectory() as directory:
    tmp = Path(directory)
    compare(root / "tests/std_checks.r", b"1337\n")
    compare(root / "tests/structures.r", b"1337\n")
    compare(root / "examples/kv.r", b"7.386351\n")
    compare(root / "examples/math.r", b"6.324555\n")
    compare(root / "examples/attention.r", b"1\n")
    for n, (expr, answer) in enumerate((
        ("vec2(1.25, 2)", b"vec2(1.25, 2)\n"),
        ("vec3(2,3,6)*2+vec3(1,2,3)", b"vec3(5, 8, 15)\n"),
        ("let v= -vec4(1,2,3,4); v", b"vec4(-1, -2, -3, -4)\n"),
        ("fn f(x:int) -> float {if x {return 1};return 2.5};f(1)+f(0)", b"3.5\n"),
        ("fn f(x:int) -> float {x}; f(3)*0.5", b"1.5\n"),
    )):
        source = tmp / f"result{n}.r"
        source.write_text("use math\n" + expr)
        compare(source, answer)
    docs = (root / "docs/STDLIB.md").read_text()
    examples = re.findall(r"```rush\n(.*?)\n```", docs, re.S)
    answers = (b"7\n", b"77\n", b"16\n", b"256283\n", b"0.777778\n", b"0.731059\n", b"3\n")
    assert len(examples) == len(answers)
    for i, (text, answer) in enumerate(zip(examples, answers)):
        source = tmp / f"guide{i}.r"
        source.write_text(text)
        compare(source, answer)
    native_math()
    diagnostics()
    cache_oracle()
    embedded("tests/std_checks.r")
    embedded("tests/structures.r")
    example("mesh", 960, 640)
    example("wave", 900, 600)
    example("orbits", 760, 520)
    print("Standard modules, 26 math functions, tensors, KV oracle, diagnostics, C ABI and 3 JIT/AOT PNGs passed")
