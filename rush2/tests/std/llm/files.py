#!/usr/bin/env python3
"""Model files. A GGUF and a safetensors file written here by the descriptions of the formats, with every type of value and tensors of several
kinds, are read by std/gguf.rush and std/safetensors.rush; what they say is compared with what went in, and what they write is read
here again. Then every byte of both files is changed and every length cut: never a trap, and whatever is still accepted lies inside
of the file."""
import json
import random
import struct

from common import ONMODEL, Bad, main, rush

I32, U32, U64 = "<i", "<I", "<Q"


def text(s):
    b = s.encode()
    return struct.pack(U64, len(b)) + b


SCALAR = {0: "<B", 1: "<b", 2: "<H", 3: "<h", 4: "<I", 5: "<i", 6: "<f", 7: "<?", 10: "<Q", 11: "<q", 12: "<d"}


def value(kind, v):
    if kind == 8:
        return text(v)
    if kind == 9:
        inner, xs = v
        return struct.pack("<IQ", inner, len(xs)) + b"".join(value(inner, x) for x in xs)
    return struct.pack(SCALAR[kind], v)


def plain(kind, v):
    """The value as JSON has it."""
    return [plain(v[0], x) for x in v[1]] if kind == 9 else v


VALUES = [("general.architecture", 8, "llama"), ("general.alignment", 4, 32), ("u8", 0, 200), ("i8", 1, -100), ("u16", 2, 65535), ("i16", 3, -32768),
          ("i32", 5, -7), ("f32", 6, 0.5), ("yes", 7, True), ("u64", 10, 2**64 - 1), ("i64", 11, -2**63), ("f64", 12, 0.1), ("texts", 9, (8, ["", "a\"b\\", "äö\n"])),
          ("lists", 9, (9, [(4, [1, 2]), (4, []), (4, [3])])), ("floats", 9, (6, [1.0, -2.5])), ("bools", 9, (7, [True, False]))]


def gguf(values, tensors, step=32):
    out = b"GGUF" + struct.pack("<IQQ", 3, len(tensors), len(values))
    for k, t, v in values:
        out += text(k) + struct.pack(U32, t) + value(t, v)
    data = b""
    for name, shape, kind, b in tensors:
        out += text(name) + struct.pack(U32, len(shape)) + b"".join(struct.pack(U64, d) for d in reversed(shape)) + struct.pack("<IQ", kind, len(data))
        data += b + bytes(-len(b) % step)
    return out + bytes(-len(out) % step) + data


def tensors():
    rng = random.Random(3)
    raw = lambda n: bytes(rng.randrange(256) for _ in range(n))
    return [("token_embd.weight", [3, 4], 0, struct.pack("<12f", *[x / 4 for x in range(12)])), ("half", [2, 2], 1, struct.pack("<4e", 1, -2, 0.5, 0)),
            ("q8", [2, 32], 8, raw(68)), ("q4", [1, 256], 12, raw(144)), ("strange", [2, 3], 17, raw(40)), ("none", [0, 5], 0, b"")]


def st(ts, meta):
    head, at = {"__metadata__": meta}, 0
    for name, shape, kind, b in ts:
        head[name] = {"dtype": kind, "shape": shape, "data_offsets": [at, at + len(b)]}
        at += len(b)
    h = json.dumps(head).encode()
    h += b" " * (-len(h) % 8)
    return struct.pack(U64, len(h)) + h + b"".join(b for *_, b in ts)


def bytes_of(b):
    """An expression for these bytes: base 16 keeps the program short."""
    return 'hex.decode("%s").unwrap()' % b.hex()


SHOW = """fn show(w: weights.Weights) {
    for k in w.keys() { print(f"{k} {w.metadata(k) ?? Json()}") }
    for t in w.tensors() { print(f"{t.name} {t.kind.text()} {t.shape} {hex.encode(t.data)}") }
}
"""


def reading():
    ts = tensors()
    f = gguf(VALUES, ts)
    names = {0: "f32", 1: "f16", 8: "q8_0", 12: "q4_k", 17: "other"}
    lines = rush(SHOW + "fn main() {\n    let w = gguf.decode(%s).unwrap()\n    show(w)\n    print(hex.encode(gguf.encode(w)))\n}\n" % bytes_of(f), "read_gguf")
    for (k, t, v), l in zip(VALUES, lines):
        key, _, got = l.partition(" ")
        if key != k or json.loads(got) != plain(t, v):
            raise Bad("gguf: %s, expected %s %s" % (l, k, plain(t, v)))
    lens = {"strange": 64, }
    for (name, shape, kind, b), l in zip(ts, lines[len(VALUES):]):
        b = b + bytes(lens.get(name, len(b)) - len(b))                    # of an unknown kind: all up to the next tensor
        if l != "%s %s %s %s" % (name, names[kind], shape, b.hex()) and l != ("%s %s %s %s" % (name, names[kind], shape, b.hex())):
            raise Bad("gguf: %s, expected %s %s %s" % (l[:200], name, shape, b.hex()))
    if lines[-1] != f.hex():
        raise Bad("gguf: the file written again differs")
    ss = [("a.b", [2, 2], "F32", struct.pack("<4f", 1, 2, 3, 4)), ("n", [], "F32", struct.pack("<f", 7)), ("big", [3], "I64", struct.pack("<3q", 1, 2, 3)), ("h", [2], "BF16", b"\x80\x3f\x00\x40")]
    lines = rush(SHOW + "fn main() { show(safetensors.decode(%s).unwrap()) }\n" % bytes_of(st(ss, {"format": "pt"})), "read_st")
    want = ['format "pt"'] + ["%s %s %s %s" % (n, {"F32": "f32", "I64": "other", "BF16": "bf16"}[k], s, b.hex()) for n, s, k, b in ss]
    if lines != want:
        raise Bad("safetensors: %s, expected %s" % (lines, want))
    text_ = "struct Net { a: Tensor<f32, [_, _]>, more: List<Tensor<f32, [_]>> }\nfn main() { print(hex.encode(safetensors.encode(Net(a: Tensor<f32, [_, _]>.from([1.0, 2.0], [1, 2]), more: [Tensor<f32, [_]>.from([3.0], [1])])))) }\n"
    b = bytes.fromhex(rush(text_, "write_st")[0])
    n = struct.unpack(U64, b[:8])[0]
    head, data = json.loads(b[8:8 + n]), b[8 + n:]
    got = {k: (v["shape"], struct.unpack("<%df" % ((v["data_offsets"][1] - v["data_offsets"][0]) // 4), data[slice(*v["data_offsets"])])) for k, v in head.items()}
    if got != {"a": ([1, 2], (1.0, 2.0)), "more.0": ([1], (3.0,))} or n % 8:
        raise Bad("safetensors written: %s" % got)
    return "%d types of values, %d kinds of tensors, both formats read and written" % (len(SCALAR) + 2, len(names))


def damage():
    """Files that must be refused, then every byte changed in three ways and every length."""
    ts = [("a", [2, 32], 8, bytes(68)), ("b", [3], 0, struct.pack("<3f", 1, 2, 3))]
    vs = [("k", 9, (8, ["ab", "c"])), ("n", 4, 9)]
    good = gguf(vs, ts)
    good_st = st([("a", [2, 2], "F32", bytes(16)), ("b", [3], "I8", b"abc")], {"x": "y"})
    head = lambda n, k: b"GGUF" + struct.pack("<IQQ", 3, n, k)
    info = lambda shape, kind, at, name="a": text(name) + struct.pack(U32, len(shape)) + b"".join(struct.pack(U64, d) for d in shape) + struct.pack("<IQ", kind, at)
    bad = {"endless list": head(0, 1) + text("k") + struct.pack("<IIQ", 9, 0, 2**63), "endless text": head(0, 1) + struct.pack(U64, 2**64 - 1),
           "many values": head(0, 2**60), "many tensors": head(2**64 - 1, 0), "large product": head(1, 0) + info([2**33, 2**33, 2**33], 0, 0) + bytes(64),
           "outside": head(1, 0) + info([8], 0, 32) + bytes(64), "crooked": head(1, 0) + info([1], 0, 4) + bytes(128), "part of a block": head(1, 0) + info([31], 8, 0) + bytes(128),
           "twice": head(2, 0) + info([1], 0, 0) + info([1], 0, 32) + bytes(128), "key twice": gguf([("n", 4, 1), ("n", 4, 1)], []), "alignment 0": gguf([("general.alignment", 4, 0)], []),
           "deep lists": head(0, 1) + text("k") + struct.pack(U32, 9) + struct.pack("<IQ", 9, 1) * 100 + struct.pack("<IQ", 0, 0), "bad text": head(0, 1) + struct.pack(U64, 1) + b"\xff" + struct.pack("<II", 4, 1),
           "version 1": b"GGUF" + struct.pack("<IQQ", 1, 0, 0), "highest byte first": b"GGUF" + struct.pack(">IQQ", 3, 0, 0), "bool 2": head(0, 1) + text("k") + struct.pack("<IB", 7, 2)}
    s = lambda h, data=b"": struct.pack(U64, len(h)) + h.encode() + data
    t = '{"dtype":"F32","shape":[%s],"data_offsets":[%s]}'
    bad_st = {"overlap": s('{"a":%s,"b":%s}' % (t % (1, "0,4"), t % (1, "2,6")), bytes(6)), "gap": s('{"a":%s}' % (t % (1, "4,8")), bytes(8)), "rest": s('{"a":%s}' % (t % (1, "0,4")), bytes(8)),
              "twice": s('{"a":%s,"a":%s}' % (t % (1, "0,4"), t % (1, "0,4")), bytes(4)), "size": s('{"a":%s}' % (t % (2, "0,4")), bytes(4)), "backwards": s('{"a":%s}' % (t % (1, "4,0")), bytes(4)),
              "large": s('{"a":%s}' % (t % ("4294967296,4294967296,4294967296", "0,4")), bytes(4)), "minus": s('{"a":%s}' % (t % ("-1,-1", "0,4")), bytes(4)), "header": struct.pack(U64, 2**63) + b"{}",
              "list": s("[]"), "null": s("null"), "deep": s('{"a":' + "[" * 200 + "]" * 200 + "}"), "number": s('{"a":1}'), "kind": s('{"a":{"dtype":"Q1","shape":[],"data_offsets":[0,1]}}', b"a")}
    step, changes = (7, 1) if ONMODEL else (1, 3)
    text_ = """fn inside(w: weights.Weights, n: int) -> bool {
    w.tensors().all(|t| t.data.len() <= n && (t.kind.bytes(t.shape.product()) ?? t.data.len()) == t.data.len()) && w.keys().all(|k| w.metadata(k) != None)
}
fn attack(name: str, good: [u8], read: fn([u8]) -> weights.Weights ! Error) {
    mut accepted = 0
    for n in (0..good.len()).step_by(STEP) { if n + 32 < good.len() { assert read(good[0..n]).is_err(), f"{name} cut at {n}" } else { read(good[0..n]).ignore() } }
    mut b = List.from(good)
    for i in 0..b.len() {
        let old = b[i]
        for new in CHANGES {
            b[i] = new
            if let Ok(w) = read(b) { accepted += 1; assert inside(w, b.len()), f"{name}: byte {i} is {new}" }
        }
        b[i] = old
    }
    print(f"{name}: {accepted} accepted")
}
fn main() {
""".replace("STEP", str(step)).replace("CHANGES", "[old ^ 0x80]" if ONMODEL else "[old ^ 1, old ^ 0x80, 255]")
    for k, b in bad.items():
        text_ += '    print(f"%s: {gguf.decode(%s).err().unwrap().text}")\n' % (k, bytes_of(b))
    for k, b in bad_st.items():
        text_ += '    print(f"%s: {safetensors.decode(%s).err().unwrap().text}")\n' % (k, bytes_of(b))
    text_ += '    attack("gguf", %s, |b| gguf.decode(b))\n    attack("safetensors", %s, |b| safetensors.decode(b))\n}\n' % (bytes_of(good), bytes_of(good_st))
    lines = rush(text_, "damage")
    if len(lines) != len(bad) + len(bad_st) + 2:
        raise Bad("%d lines" % len(lines))
    return "%d wrong files refused, %d changed and %d cut files without a trap" % (len(bad) + len(bad_st), changes * (len(good) + len(good_st)), (len(good) + len(good_st)) // step)


if __name__ == "__main__":
    main({"reading": reading, "damage": damage})
