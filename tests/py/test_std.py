"""Run native standard modules through JIT, AOT, and the public C ABI."""
from pathlib import Path
import ctypes as ct
import http.server
import math
import os
import re
import random
import struct
import subprocess
import sys
import tempfile
import threading
import zlib

root = Path(__file__).resolve().parents[2]
build = Path(sys.argv[1]).resolve()
rush = build / "rush"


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


def compare(source, expected, io=False):
    exe = binary(source, io=io)
    flags = ["--io"] if io else []
    assert run(rush, *flags, source) == run(exe) == expected, source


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
    src = (root / "src/kernels/math_functions.inc").read_text()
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


def transformer_oracle():
    rng = random.Random(9012)
    vocab, dim, n_heads, n_kv_heads, head_dim, hidden = 6, 4, 2, 1, 2, 6
    eps, rope_base = 1e-5, 10000.0

    def mat(r, c):
        return [[rng.uniform(-0.5, 0.5) for _ in range(c)] for _ in range(r)]

    def vec(n):
        return [rng.uniform(0.5, 1.5) for _ in range(n)]

    emb = mat(vocab, dim)
    norm_attn = vec(dim)
    wq = mat(n_heads * head_dim, dim)
    wk = mat(n_kv_heads * head_dim, dim)
    wv = mat(n_kv_heads * head_dim, dim)
    wo = mat(dim, n_heads * head_dim)
    norm_ffn = vec(dim)
    w_gate = mat(hidden, dim)
    w_up = mat(hidden, dim)
    w_down = mat(dim, hidden)
    norm_final = vec(dim)
    lm_head = mat(vocab, dim)

    def py_rms(x, w):
        s = math.fsum(v * v for v in x) / len(x) + eps
        inv = 1.0 / math.sqrt(s)
        return [w[i] * x[i] * inv for i in range(len(x))]

    def py_matvec(m, x):
        return [math.fsum(row[j] * x[j] for j in range(len(x))) for row in m]

    def py_rope_neox(x, heads, pos):
        out = list(x)
        half = head_dim // 2
        for i in range(half):
            ang = pos / (rope_base ** ((2 * i) / head_dim))
            c, s = math.cos(ang), math.sin(ang)
            for h in range(heads):
                o = h * head_dim
                a, b = out[o + i], out[o + i + half]
                out[o + i] = a * c - b * s
                out[o + i + half] = a * s + b * c
        return out

    def py_lcg_next(state):
        state = (state * 25214903917 + 11) & 281474976710655
        return state, ((state >> 16) & 2147483647) / 2147483648.0

    def py_sample(logits, temp, top_k, top_p, min_p, state):
        if temp == 0.0:
            return max(range(len(logits)), key=lambda i: (logits[i], -i)), state
        scaled = [v / temp for v in logits]
        mx = max(scaled)
        exps = [math.exp(v - mx) for v in scaled]
        denom = math.fsum(exps)
        probs = [e / denom for e in exps]
        floor_p = min_p * max(probs)
        cand = [i for i, p in enumerate(probs) if p >= floor_p]
        cand.sort(key=lambda i: (-probs[i], i))
        cand = cand[:top_k] if top_k > 0 else cand
        cum, keep = 0.0, 1
        for j, idx in enumerate(cand):
            cum += probs[idx]
            keep = j + 1
            if cum >= top_p:
                break
        state, u = py_lcg_next(state)
        target = u * cum
        acc = 0.0
        for idx in cand[:keep]:
            acc += probs[idx]
            if acc > target:
                return idx, state
        return cand[keep - 1], state

    def emit_mat(name, m):
        flat = [v for row in m for v in row]
        lines = [f"mut {name}_b=f64_buf({len(flat)})"]
        lines.extend(f"{name}_b[{i}]={v:.17f}" for i, v in enumerate(flat))
        lines.append(f"mut {name}=matrix({len(m)},{len(m[0])},{name}_b)")
        return lines

    def emit_vec(name, v):
        lines = [f"mut {name}=f64_buf({len(v)})"]
        lines.extend(f"{name}[{i}]={val:.17f}" for i, val in enumerate(v))
        return lines

    code = ["use llm", "fn verify_transformer() -> int {"]
    for name, m in (
        ("emb", emb), ("wq", wq), ("wk", wk), ("wv", wv), ("wo", wo),
        ("w_gate", w_gate), ("w_up", w_up), ("w_down", w_down), ("lm_head", lm_head),
    ):
        code.extend(emit_mat(name, m))
    for name, v in (("na", norm_attn), ("nf", norm_ffn), ("nfin", norm_final)):
        code.extend(emit_vec(name, v))
    code.extend([
        "let w=TransformerWeights{norm_attn:na,wq:wq,wk:wk,wv:wv,wo:wo,norm_ffn:nf,w_gate:w_gate,w_up:w_up,w_down:w_down}",
        f"mut kv=kv_cache(8,{n_kv_heads},{head_dim},{head_dim})",
        f"mut sc=transformer_scratch({dim},{n_heads},{n_kv_heads},{head_dim},{hidden})",
        f"mut x=f64_buf({dim})",
        f"mut nx=f64_buf({dim})",
        f"mut logits=f64_buf({vocab})",
        "mut rng=llm_rng(99)",
        "mut hist=i64_buf(5)",
    ])

    k_hist, v_hist = [], []
    rng_state = (99 ^ 25214903917) & 281474976710655
    tok = 2
    tokens_seen = []
    for pos in range(5):
        tokens_seen.append(tok)
        x = list(emb[tok])
        xb = py_rms(x, norm_attn)
        q = py_rope_neox(py_matvec(wq, xb), n_heads, pos)
        k = py_rope_neox(py_matvec(wk, xb), n_kv_heads, pos)
        v = py_matvec(wv, xb)
        k_hist.append(k)
        v_hist.append(v)
        attn_out = []
        group = n_heads // n_kv_heads
        for h in range(n_heads):
            kv_h = h // group
            scores = [
                math.fsum(q[h * head_dim + d] * k_hist[t][kv_h * head_dim + d] for d in range(head_dim))
                / math.sqrt(head_dim)
                for t in range(len(k_hist))
            ]
            mx = max(scores)
            exps = [math.exp(s - mx) for s in scores]
            denom = math.fsum(exps)
            weights = [e / denom for e in exps]
            for d in range(head_dim):
                attn_out.append(math.fsum(weights[t] * v_hist[t][kv_h * head_dim + d] for t in range(len(v_hist))))
        proj = py_matvec(wo, attn_out)
        x = [x[i] + proj[i] for i in range(dim)]
        xb = py_rms(x, norm_ffn)
        g = py_matvec(w_gate, xb)
        u = py_matvec(w_up, xb)
        ffn_h = [(g[i] / (1.0 + math.exp(-g[i])) if g[i] >= 0 else g[i] * math.exp(g[i]) / (1.0 + math.exp(g[i]))) * u[i] for i in range(hidden)]
        down = py_matvec(w_down, ffn_h)
        x = [x[i] + down[i] for i in range(dim)]
        final_logits = py_matvec(lm_head, py_rms(x, norm_final))
        penalized = list(final_logits)
        for seen_id in dict.fromkeys(tokens_seen):
            penalized[seen_id] = penalized[seen_id] / 1.2 if penalized[seen_id] > 0 else penalized[seen_id] * 1.2
        next_tok, rng_state = py_sample(penalized, 0.7, 4, 0.9, 0.05, rng_state)

        code.extend([
            f"hist[{pos}]={tok}",
            f"if !embedding_lookup_into(emb,{tok},x) {{return {pos*10+1}}}",
            f"if !transformer_layer_into(x,w,kv,sc,{pos},{rope_base},{eps:.10f}) {{return {pos*10+2}}}",
            f"if !rms_norm_into(x,nfin,{eps:.10f},nx) {{return {pos*10+3}}}",
            "if !matvec_into(lm_head,nx,logits) {return 99}",
        ])
        for d, ref in enumerate(final_logits):
            code.append(f"if !(abs(logits[{d}]-({ref:.17f}))<0.00000000001) {{return {pos*10+4}}}")
        code.extend([
            f"mut subh=i64_buf({pos+1})",
            f"buf_copy(subh,0,hist,0,{pos+1})",
            "if !apply_repetition_penalty_into(logits,subh,1.2) {return 98}",
            "let nt=sample_token(logits,0.7,4,0.9,0.05,rng)",
            f"if nt!={next_tok} {{return {pos*10+5}}}",
        ])
        tok = next_tok

    code.extend(["return 1337}", "verify_transformer()"])
    source = tmp / "transformer_oracle.r"
    source.write_text("\n".join(code))
    compare(source, b"1337\n")


def gguf_and_f32_transformer_oracle():
    import struct

    def f32_round(v):
        return struct.unpack("<f", struct.pack("<f", v))[0]

    def fp16_bits(v):
        return struct.unpack("<H", struct.pack("<e", v))[0]

    def quant_q8_0(mat_rows):
        raw = bytearray()
        for row in mat_rows:
            assert len(row) % 32 == 0
            for b in range(0, len(row), 32):
                blk = row[b : b + 32]
                amax = max(abs(x) for x in blk)
                scale = amax / 127.0 if amax > 0 else 0.0
                hb = fp16_bits(scale)
                raw += struct.pack("<H", hb)
                d = struct.unpack("<e", struct.pack("<H", hb))[0]
                for x in blk:
                    q = 0 if d == 0.0 else max(-127, min(127, int(round(x / d))))
                    raw += struct.pack("<b", q)
        return bytes(raw)

    def quant_q4_0(mat_rows):
        raw = bytearray()
        for row in mat_rows:
            assert len(row) % 32 == 0
            for b in range(0, len(row), 32):
                blk = row[b : b + 32]
                amax = max(abs(x) for x in blk)
                scale = amax / 7.0 if amax > 0 else 0.0
                hb = fp16_bits(scale)
                raw += struct.pack("<H", hb)
                d = struct.unpack("<e", struct.pack("<H", hb))[0]
                qs = [0 if d == 0.0 else max(-8, min(7, int(round(x / d)))) for x in blk]
                for j in range(16):
                    raw.append(((qs[j + 16] + 8) << 4) | (qs[j] + 8))
        return bytes(raw)

    # Use cols = 32 to exercise real F32 + Q8_0 + Q4_0 weights through GGUF v3 + io_mmap + transformer_layer_f32_into
    dim, n_heads, n_kv_heads, head_dim, hidden = 32, 4, 2, 8, 64
    q_dim, kv_dim = n_heads * head_dim, n_kv_heads * head_dim
    vocab = 8
    rope_base, eps = 10000.0, 1e-5

    def mk_mat(r, c, s):
        return [[f32_round(math.sin((i * c + j + s) * 0.13) * 0.25) for j in range(c)] for i in range(r)]

    def mk_vec(n, s, base=0.9):
        return [f32_round(base + 0.1 * math.cos((i + s) * 0.21)) for i in range(n)]

    norm_attn = mk_vec(dim, 1)
    norm_ffn = mk_vec(dim, 2)
    wq = mk_mat(q_dim, dim, 3)
    wk = mk_mat(kv_dim, dim, 7)
    wv = mk_mat(kv_dim, dim, 11)
    wo = mk_mat(dim, q_dim, 13)
    w_gate = mk_mat(hidden, dim, 17)
    w_up = mk_mat(hidden, dim, 19)
    w_down = mk_mat(dim, hidden, 23)
    x_in = [f32_round(math.sin((i + 5) * 0.37) * 0.5) for i in range(dim)]

    # Build a binary GGUF v3 file with metadata + tensors
    def g_str(s):
        b = s.encode()
        return struct.pack("<Q", len(b)) + b

    kvs = [
        ("general.architecture", 8, g_str("llama")),
        ("general.alignment", 4, struct.pack("<I", 32)),
        ("llama.block_count", 4, struct.pack("<I", 1)),
        ("llama.embedding_length", 4, struct.pack("<I", dim)),
        ("llama.attention.head_count", 4, struct.pack("<I", n_heads)),
        ("llama.attention.head_count_kv", 4, struct.pack("<I", n_kv_heads)),
        ("llama.feed_forward_length", 4, struct.pack("<I", hidden)),
        ("llama.context_length", 4, struct.pack("<I", 16)),
        ("llama.vocab_size", 4, struct.pack("<I", vocab)),
        ("llama.rope.freq_base", 6, struct.pack("<f", rope_base)),
        ("llama.attention.layer_norm_rms_epsilon", 6, struct.pack("<f", eps)),
    ]

    tensors = [
        ("blk.0.attn_norm.weight", (dim,), 0, struct.pack(f"<{dim}f", *norm_attn)),
        ("blk.0.ffn_norm.weight", (dim,), 0, struct.pack(f"<{dim}f", *norm_ffn)),
        ("blk.0.attn_q.weight", (dim, q_dim), 0, struct.pack(f"<{q_dim*dim}f", *(v for r in wq for v in r))),
        ("blk.0.attn_k.weight", (dim, kv_dim), 8, quant_q8_0(wk)),
        ("blk.0.attn_v.weight", (dim, kv_dim), 2, quant_q4_0(wv)),
        ("blk.0.attn_output.weight", (q_dim, dim), 0, struct.pack(f"<{dim*q_dim}f", *(v for r in wo for v in r))),
        ("blk.0.ffn_gate.weight", (dim, hidden), 8, quant_q8_0(w_gate)),
        ("blk.0.ffn_up.weight", (dim, hidden), 2, quant_q4_0(w_up)),
        ("blk.0.ffn_down.weight", (hidden, dim), 0, struct.pack(f"<{dim*hidden}f", *(v for r in w_down for v in r))),
        ("test.input", (dim,), 0, struct.pack(f"<{dim}f", *x_in)),
    ]

    header = bytearray(b"GGUF") + bytearray(struct.pack("<IQQ", 3, len(tensors), len(kvs)))
    for k, vt, raw_v in kvs:
        header += g_str(k) + struct.pack("<I", vt) + raw_v
    data_blob = bytearray()
    for name, dims, tt, payload in tensors:
        header += g_str(name) + struct.pack("<I", len(dims))
        for d in dims:
            header += struct.pack("<Q", d)
        rel_off = len(data_blob)
        header += struct.pack("<IQ", tt, rel_off)
        data_blob += payload
        while len(data_blob) % 32 != 0:
            data_blob.append(0)
    while len(header) % 32 != 0:
        header.append(0)
    gguf_path = tmp / "mini.gguf"
    gguf_path.write_bytes(bytes(header) + bytes(data_blob))

    # Python reference with exact dequantized Q8_0 / Q4_0 values for 2 tokens
    def deq_q8(mat_rows):
        out = []
        raw = quant_q8_0(mat_rows)
        pos = 0
        for _ in mat_rows:
            row = []
            for _b in range(len(mat_rows[0]) // 32):
                d = struct.unpack("<e", raw[pos : pos + 2])[0]
                pos += 2
                for j in range(32):
                    q = struct.unpack("<b", raw[pos + j : pos + j + 1])[0]
                    row.append(q * d)
                pos += 32
            out.append(row)
        return out

    def deq_q4(mat_rows):
        out = []
        raw = quant_q4_0(mat_rows)
        pos = 0
        for _ in mat_rows:
            row = []
            for _b in range(len(mat_rows[0]) // 32):
                d = struct.unpack("<e", raw[pos : pos + 2])[0]
                pos += 2
                blk = [0.0] * 32
                for j in range(16):
                    b = raw[pos + j]
                    blk[j] = ((b & 0x0F) - 8) * d
                    blk[j + 16] = ((b >> 4) - 8) * d
                row.extend(blk)
                pos += 16
            out.append(row)
        return out

    wk_dq, wv_dq = deq_q8(wk), deq_q4(wv)
    wg_dq, wu_dq = deq_q8(w_gate), deq_q4(w_up)

    def py_rms(v, w):
        inv = 1.0 / math.sqrt(sum(x * x for x in v) / len(v) + eps)
        return [v[i] * w[i] * inv for i in range(len(v))]

    def py_mv(m, v):
        return [sum(r[j] * v[j] for j in range(len(v))) for r in m]

    def py_rope_nx(v, nh, p):
        res = list(v)
        half = head_dim // 2
        for h in range(nh):
            base = h * head_dim
            for pr in range(half):
                th = p / (rope_base ** ((2.0 * pr) / head_dim))
                c, s = math.cos(th), math.sin(th)
                a, b = res[base + pr], res[base + pr + half]
                res[base + pr] = a * c - b * s
                res[base + pr + half] = a * s + b * c
        return res

    kh, vh = [], []
    py_x = list(x_in)
    for pos in range(2):
        xb = py_rms(py_x, norm_attn)
        q = py_rope_nx(py_mv(wq, xb), n_heads, pos)
        k = py_rope_nx(py_mv(wk_dq, xb), n_kv_heads, pos)
        v = py_mv(wv_dq, xb)
        kh.append(k); vh.append(v)
        ao = []
        gqa = n_heads // n_kv_heads
        for h in range(n_heads):
            kvh = h // gqa
            scs = [sum(q[h * head_dim + d] * kh[t][kvh * head_dim + d] for d in range(head_dim)) / math.sqrt(head_dim) for t in range(len(kh))]
            mx = max(scs)
            exps = [math.exp(z - mx) for z in scs]
            dn = sum(exps)
            ws = [e / dn for e in exps]
            for d in range(head_dim):
                ao.append(sum(ws[t] * vh[t][kvh * head_dim + d] for t in range(len(vh))))
        pr = py_mv(wo, ao)
        py_x = [py_x[i] + pr[i] for i in range(dim)]
        xb = py_rms(py_x, norm_ffn)
        g = py_mv(wg_dq, xb); u = py_mv(wu_dq, xb)
        fh = [(g[i] / (1.0 + math.exp(-g[i]))) * u[i] for i in range(hidden)]
        dn = py_mv(w_down, fh)
        py_x = [py_x[i] + dn[i] for i in range(dim)]

    rush_src = f"""use llm
fn run_gguf_oracle() -> int {{
  let mapped = io_mmap("{gguf_path}")
  if len(mapped) < 24 {{return 1}}
  let g = gguf_parse(mapped)
  if !g.valid || g.version != 3 {{return 2}}
  let cfg = gguf_config(g)
  if !cfg.valid || cfg.block_count != 1 || cfg.embedding_length != {dim} || cfg.head_count != {n_heads} || cfg.head_count_kv != {n_kv_heads} || cfg.feed_forward_length != {hidden} || cfg.vocab_size != {vocab} {{return 3}}
  if abs(cfg.rope_freq_base - {rope_base}) > 0.001 || abs(cfg.rms_eps - {eps}) > 0.000001 {{return 4}}
  let tw = TransformerWeightsF32{{
    dim: cfg.embedding_length,
    n_heads: cfg.head_count,
    n_kv_heads: cfg.head_count_kv,
    head_dim: cfg.embedding_length / cfg.head_count,
    hidden_dim: cfg.feed_forward_length,
    norm_attn: gguf_tensor_f32(g, gguf_find_tensor(g, "blk.0.attn_norm.weight")),
    norm_ffn: gguf_tensor_f32(g, gguf_find_tensor(g, "blk.0.ffn_norm.weight")),
    wq: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "blk.0.attn_q.weight")), {q_dim}, {dim}),
    wk: qw_q8_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "blk.0.attn_k.weight")), {kv_dim}, {dim}),
    wv: qw_q4_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "blk.0.attn_v.weight")), {kv_dim}, {dim}),
    wo: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "blk.0.attn_output.weight")), {dim}, {q_dim}),
    w_gate: qw_q8_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "blk.0.ffn_gate.weight")), {hidden}, {dim}),
    w_up: qw_q4_0(gguf_tensor_bytes(g, gguf_find_tensor(g, "blk.0.ffn_up.weight")), {hidden}, {dim}),
    w_down: qw_f32(gguf_tensor_f32(g, gguf_find_tensor(g, "blk.0.ffn_down.weight")), {dim}, {hidden}),
  }}
  let xin = gguf_tensor_f32(g, gguf_find_tensor(g, "test.input"))
  mut x = f32_buf({dim})
  buf_copy(x, 0, xin, 0, {dim})
  mut kv = kv_f32_cache(8, cfg.head_count_kv, tw.head_dim)
  mut sc = transformer_scratch_f32(tw.dim, tw.n_heads, tw.n_kv_heads, tw.head_dim, tw.hidden_dim)
  if !transformer_layer_f32_into(x, tw, kv, sc, 0, cfg.rope_freq_base, cfg.rms_eps) {{return 5}}
  if !transformer_layer_f32_into(x, tw, kv, sc, 1, cfg.rope_freq_base, cfg.rms_eps) {{return 6}}
"""
    for i, ref in enumerate(py_x):
        rush_src += f"  if !(abs(x[{i}] - ({ref:.9f})) < 0.001) {{return {100 + i}}}\n"
    rush_src += """  mut rng = llm_rng(42)
  let t0 = f32_sample_token(x, 0.0, 0, 1.0, 0.0, rng)
  let t1 = f32_sample_token(x, 0.8, 4, 0.9, 0.05, rng)
  if t0 != f32_argmax(x) || t1 < 0 || t1 >= len(x) {return 7}
  kv_f32_reset(kv)
  if kv.used != 0 {return 8}
  return 1337
}
run_gguf_oracle()
"""
    source = tmp / "gguf_oracle.r"
    source.write_text(rush_src)
    compare(source, b"1337\n", io=True)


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
        "i64_buf[1.5]",
        'f64_buf["hi"]',
        "readonly struct P { x: int }; P { x }",
        "0x",
        "0b",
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


def visibility_and_test_access():
    lib = ct.CDLL(str(build / "librush_asm.dylib"))
    lib.rush_asm_compile.argtypes = [ct.c_char_p, ct.c_size_t, ct.c_int]
    lib.rush_asm_compile.restype = ct.c_void_p
    lib.rush_asm_exec.argtypes = [ct.c_void_p, ct.POINTER(ct.c_int64)]
    lib.rush_asm_exec.restype = ct.c_int
    lib.rush_asm_free.argtypes = [ct.c_void_p]
    lib.rush_asm_free.restype = None

    # 1. Normal mode: priv and pub(test) callable inside same owner type (including 2nd impl, generic, async, lambda)
    ok_normal = """
struct Box<T> { pub v: T }
impl<T> Box<T> {
  priv fn secret(self) -> int { return 11 }
  pub(test) fn peek_test(self) -> int { return self.secret() + 2 }
  fn run_box(self) -> int {
    let f = (d: int) => { return self.secret() + d }
    return self.peek_test() + f.call(3)
  }
}
struct Counter { pub n: int }
impl Counter {
  priv fn hidden(self) -> int { return self.n * 2 }
  priv async fn ahidden(self) -> int { return self.n + 5 }
  pub(test) fn for_test(self) -> int { return self.hidden() + 1 }
  pub(test) async fn afor_test(self) -> int { return await self.ahidden() }
}
impl Counter {
  async fn api(self) -> int {
    let f = (d: int) => { return self.hidden() + self.for_test() + d }
    return f.call(0) + await self.ahidden() + await self.afor_test()
  }
}
struct Plain { priv: int, pub_only: int }
let priv = 3
let test = 4
let testable = 5
let pl = Plain { priv: 1, pub_only: 2 }
let c = Counter { n: 10 }
let b = Box<int> { v: 1 }
await c.api() + b.run_box() + priv + test + testable + pl.priv
"""
    # Counter.api: (20 + 21) + 15 + 15 = 71; Box.run_box: 13 + 14 = 27; rest: 3+4+5+1 = 13 -> 111
    assert run(rush, "-e", ok_normal) == b"111\n"

    # 2. Normal mode rejections
    for bad in (
        "struct C { pub n: int }\nimpl C { priv fn sec(self) -> int { return self.n } }\nlet c = C{n:1}; c.sec()",
        "struct C { pub n: int }\nimpl C { priv fn sec(self) -> int { return self.n } }\nfn f(c: C) -> int { return c.sec() }\nf(C{n:1})",
        "struct A { pub x: int }\nstruct B { pub y: int }\nimpl A { priv fn sec(self) -> int { return self.x } }\nimpl B { fn bad(self, a: A) -> int { return a.sec() } }\nB{y:0}.bad(A{x:1})",
        "struct C { pub n: int }\nimpl C { pub(test) fn dbg_n(self) -> int { return self.n } }\nlet c = C{n:1}; c.dbg_n()",
        "struct C { pub n: int }\nimpl C { pub(test) async fn dbg_n(self) -> int { return self.n } }\nlet c = C{n:1}; await c.dbg_n()",
        "struct B<T> { pub v: T }\nimpl<T> B<T> { priv fn sec(self) -> int { return 1 } }\nB<int>{v:1}.sec()",
        "trait T { fn m(self) -> int }\nstruct S { pub x: int }\nimpl T for S { priv fn m(self) -> int { return self.x } }\n0",
        "trait T { fn m(self) -> int }\nstruct S { pub x: int }\nimpl T for S { pub(test) fn m(self) -> int { return self.x } }\n0",
        "struct S { pub x: int }\ntestable S\n0",
        "testable use math\n0",
        "use math\ntestable PipeQueue\npipe_queue(2,0).head",
    ):
        for flag in ("--check", "--emit-asm"):
            run(rush, flag, "-e", bad, reject=True)

    # 3. --test mode: pub(test) opens automatically; priv needs testable Type or testable use <mod>
    run(rush, "--test", "--check", "-e", "struct C { pub n: int }\nimpl C { priv fn sec(self) -> int { return self.n } }\nC{n:1}.sec()", reject=True)
    run(rush, "--test", "--check", "-e", "struct B<T> { pub v: T }\nimpl<T> B<T> { priv fn sec(self) -> int { return 1 } }\nB<int>{v:1}.sec()", reject=True)
    # Per-module isolation: testable use <mod> opens only that module (not its dependencies or siblings)
    run(rush, "--test", "--check", "-e", "testable use collections\nuse math\npipe_queue(2, 0).head", reject=True)
    run(rush, "--test", "--check", "-e", "testable use math\nuse collections\nvec_new(0).cap", reject=True)
    run(rush, "--test", "--check", "-e", "testable use linq\nvec_new(0).cap", reject=True)
    run(rush, "--test", "--check", "-e", "use collections\nvec_new(0).cap", reject=True)
    run(rush, "--test", "--check", "-e", 'use json\nlen(_json_join_kv("a", "1"))', reject=True)

    ok_test_pub = """
struct Box<T> { pub v: T }
impl<T> Box<T> {
  pub(test) fn test_tag(self) -> int { return 7 }
}
struct Counter { pub n: int }
impl Counter {
  pub(test) fn t(self) -> int { return self.n + 3 }
  pub(test) async fn at(self) -> int { return self.n + 4 }
}
let c = Counter { n: 10 }
let b = Box<int> { v: 1 }
c.t() + await c.at() + b.test_tag()
"""
    assert run(rush, "--test", "-e", ok_test_pub) == b"34\n"

    # testable Type (declared before AND after struct, concrete AND generic)
    ok_testable_types = """
testable Early
struct Early { pub a: int }
impl Early { priv fn sec(self) -> int { return self.a * 3 } }
struct Box<T> { pub v: T }
impl<T> Box<T> { priv fn hidden(self) -> int { return 9 } }
struct Holder { b: Box<int> }
testable Box
struct Counter { pub n: int }
impl Counter { priv async fn async_sec(self) -> int { return self.n + 5 } }
testable Counter
let c = Counter { n: 10 }
Early{a:2}.sec() + Holder{b:Box<int>{v:1}}.b.hidden() + await c.async_sec()
"""
    assert run(rush, "--test", "-e", ok_testable_types) == b"30\n"

    # testable use <mod> & testable StdType
    assert run(rush, "--test", "-e", "use math\ntestable PipeQueue\npipe_queue(4, 0).cap") == b"4\n"
    assert run(rush, "--test", "-e", "testable use math\nmut q = pipe_queue(4, 0)\nlet q2 = PipeQueue { ..q, head: 2 }\nq2.head + q2.cap") == b"6\n"
    assert run(rush, "--test", "-e", 'testable use airbug\n_ab_eq("ok", "ok")') == b"1\n"
    assert run(rush, "--test", "-e", 'testable use airbug\nuse json\n_ab_eq("ok", "ok")') == b"1\n"
    assert run(rush, "--test", "-e", "testable use collections\nuse math\nvec_new(0).cap") == b"4\n"
    assert run(rush, "--test", "-e", "testable use math\nuse collections\npipe_queue(4, 0).cap") == b"4\n"
    assert run(rush, "--test", "-e", 'testable use json\nlen(_json_join_kv("a", "1"))') == b"5\n"

    # Verify default arg error paths
    for bad_def in (
        "fn f(a: int, b: int = 2) -> int { return a + b }; f()",
        "fn f(a: int, b: int = 2) -> int { return a + b }; f(1, 2, 3)",
        "fn bad(a: int = 1, b: int) -> int { return a + b }; bad(1, 2)",
        'fn f(a: int = "bad") -> int { return a }; f()',
        "fn f(a: int = secret) -> int { return a }; let secret = 5; f()",
    ):
        for flag in ("--check", "--emit-asm"):
            run(rush, flag, "-e", bad_def, reject=True)

    # 4. C ABI flag bit 13 (8192)
    c_src = b"struct C { pub n: int }\nimpl C { priv fn s(self) -> int { return self.n } pub(test) fn t(self) -> int { return self.s() } }\nC{n:41}.t()"
    assert not lib.rush_asm_compile(c_src, len(c_src), 0)
    prog = lib.rush_asm_compile(c_src, len(c_src), 8192)
    assert prog
    try:
        res = (ct.c_int64 * 4)()
        assert not lib.rush_asm_exec(prog, res)
        assert res[2] == 41, list(res)
    finally:
        lib.rush_asm_free(prog)

    c_priv_src = b"testable C\nstruct C { pub n: int }\nimpl C { priv fn s(self) -> int { return self.n } }\nC{n:99}.s()"
    assert not lib.rush_asm_compile(c_priv_src, len(c_priv_src), 0)
    prog2 = lib.rush_asm_compile(c_priv_src, len(c_priv_src), 8192)
    assert prog2
    try:
        res2 = (ct.c_int64 * 4)()
        assert not lib.rush_asm_exec(prog2, res2)
        assert res2[2] == 99, list(res2)
    finally:
        lib.rush_asm_free(prog2)


def airbug_hub_sdk():
    captured = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length).decode("utf-8")
            captured.append((self.path, body))
            resp = b'{"ok":true,"ingested":1}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(resp)))
            self.end_headers()
            self.wfile.write(resp)

        def log_message(self, fmt, *args):
            pass

    srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    try:
        src = tmp / "airbug_hub_sdk.r"
        src.write_text(f"""use airbug

fn eq_str(a: str, b: str) -> int {{
    if len(a) != len(b) {{ return 0 }}
    if len(a) == 0 {{ return 1 }}
    mut ba = u8_buf(len(a))
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, len(a), b)
}}

mut s = ab_suite("hub_sdk")
let root = ab_span_start(s, "root_op")
let child = ab_span_child(s, root, "child_op")
let tp_root = ab_traceparent(root)
let tp = ab_traceparent(child)
if len(tp_root) != 55 || len(tp) != 55 {{ return 101 }}
mut broot = u8_buf(64)
mut btp = u8_buf(64)
u8_write_str(broot, 0, tp_root)
u8_write_str(btp, 0, tp)
if u8_eq(btp, 0, 3, "00-") == 0 || btp[35] != 45 || u8_eq(btp, 52, 3, "-01") == 0 {{ return 102 }}
for i in irange(3, 35) {{
    if broot[i] != btp[i] {{ return 103 }}
}}
mut diff_span = 0
for i in irange(36, 52) {{
    if broot[i] != btp[i] {{ diff_span = 1 }}
}}
if diff_span == 0 {{ return 104 }}
ab_span_end(s, child, 1)
ab_span_end(s, root, 1)

if eq_str(ab_hub_url(), "http://127.0.0.1:{port}") == 0 {{ return 107 }}
if eq_str(ab_service_url("api"), "http://127.0.0.1:3001") == 0 {{ return 108 }}
if eq_str(ab_service_url("cache"), "127.0.0.1:6379") == 0 {{ return 109 }}
if eq_str(ab_conn_str("db"), "postgres://local/db") == 0 {{ return 110 }}
if eq_str(ab_conn_str("LegacyDb"), "sqlite://legacy.db") == 0 {{ return 111 }}
if ab_hub_push_line("127.0.0.1", {port}, "@@AIRBUG|LOG|s|t|INFO|1|hello") != 1 {{ return 112 }}
return 1337
""")
        env1 = dict(os.environ)
        env1.pop("RUSH_HUB_URL", None)
        env1["RUSH_HUB_URL"] = f"http://127.0.0.1:{port}"
        env1["AIRBUG_HUB"] = "http://127.0.0.1:9"
        env1["SERVICES__API__HTTP"] = "http://127.0.0.1:3001"
        env1["SERVICES__CACHE__TCP"] = "127.0.0.1:6379"
        env1["CONNECTIONSTRINGS__DB"] = "postgres://local/db"
        env1["ConnectionStrings__LegacyDb"] = "sqlite://legacy.db"

        p_jit = subprocess.run([str(rush), "--io", str(src)], capture_output=True, text=True, env=env1, cwd=tmp, timeout=30)
        assert p_jit.returncode == 0 and p_jit.stdout.splitlines()[-1].strip() == "1337", (p_jit.returncode, p_jit.stdout, p_jit.stderr)
        spans = {
            parts[7]: parts
            for ln in p_jit.stdout.splitlines()
            if ln.startswith("@@AIRBUG|SPAN|")
            for parts in [ln.split("|")]
        }
        assert "root_op" in spans and "child_op" in spans, spans
        assert spans["child_op"][4] == spans["root_op"][4], spans
        assert spans["child_op"][6] == spans["root_op"][5], spans
        assert spans["child_op"][5] != spans["root_op"][5], spans

        exe = binary(src, io=True)
        p_aot = subprocess.run([str(exe)], capture_output=True, text=True, env=env1, cwd=tmp, timeout=30)
        assert p_aot.returncode == 0 and p_aot.stdout.splitlines()[-1].strip() == "1337", (p_aot.returncode, p_aot.stdout, p_aot.stderr)
        assert "@@AIRBUG|SPAN|hub_sdk|" in p_aot.stdout and "|child_op|" in p_aot.stdout

        assert captured == [
            ("/api/v1/ingest/airbug", "@@AIRBUG|LOG|s|t|INFO|1|hello\n"),
            ("/api/v1/ingest/airbug", "@@AIRBUG|LOG|s|t|INFO|1|hello\n"),
        ], captured

        fb_src = tmp / "airbug_hub_fallback.r"
        fb_src.write_text("""use airbug
mut b = u8_buf(64)
let u = ab_hub_url()
if len(u) != 21 { return 1 }
u8_write_str(b, 0, u)
if u8_eq(b, 0, 21, "http://127.0.0.1:7777") == 0 { return 2 }
return 1337
""")
        env2 = dict(os.environ)
        env2.pop("RUSH_HUB_URL", None)
        env2["AIRBUG_HUB"] = "http://127.0.0.1:7777"
        p_fb = subprocess.run([str(rush), "--io", str(fb_src)], capture_output=True, text=True, env=env2, cwd=tmp, timeout=30)
        assert p_fb.returncode == 0 and p_fb.stdout.strip() == "1337", (p_fb.returncode, p_fb.stdout, p_fb.stderr)
    finally:
        srv.shutdown()
        srv.server_close()


with tempfile.TemporaryDirectory() as directory:
    tmp = Path(directory)
    compare(root / "tests/rush/std_checks.r", b"1337\n")
    compare(root / "tests/rush/structures.r", b"1337\n")
    compare(root / "examples/kv.r", b"7.386351\n")
    compare(root / "examples/math.r", b"6.324555\n")
    compare(root / "examples/attention.r", b"1\n")
    compare(root / "examples/transformer.r", b"55\n")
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
    visibility_and_test_access()
    cache_oracle()
    transformer_oracle()
    gguf_and_f32_transformer_oracle()
    airbug_hub_sdk()
    embedded("tests/rush/std_checks.r")
    embedded("tests/rush/structures.r")
    example("mesh", 960, 640)
    example("wave", 900, 600)
    example("orbits", 760, 520)
    print("Standard modules, 26 math functions, tensors, KV oracle, diagnostics, C ABI and 3 JIT/AOT PNGs passed")
