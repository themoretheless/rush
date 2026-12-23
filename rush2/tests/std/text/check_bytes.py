#!/usr/bin/env python3
"""check_bytes.py [COUNT] [SEED]   std/bytes.rush against Python's struct: numbers of all types written and read in both orders"""
import struct
import sys

from common import arguments, bytes_of, compare

TYPES = {"u8": "B", "i8": "b", "u16": "H", "i16": "h", "u32": "I", "i32": "i", "u64": "Q", "int": "q", "f16": "e", "f32": "f", "f64": "d"}
UNSIGNED = {1: "u8", 2: "u16", 4: "u32", 8: "u64"}


def main():
    n, rnd = arguments(150)
    head, cases = "", []
    for t, c in TYPES.items():
        size = struct.calcsize(c)
        for end in "le", "be":
            head += """
fn %s_%s(b: [u8], w: %s) {
    mut r = bytes.Reader(b)
    let x = match r.read_%s<%s>() { Ok(x) => x, Err(_) => { print("Err"); return } }
    mut out: List<u8> = []
    out.push_%s(%s.from_bits(w))
    print(f"{%s.from_bits(x)} {r.remaining().len()} {hex.encode(out)}")
}""" % (t, end, UNSIGNED[size], end, t, end, t, UNSIGNED[size])
    for i in range(n):
        t = rnd.choice(list(TYPES))
        c, end = TYPES[t], rnd.choice(["le", "be"])
        size, mark = struct.calcsize(c), "<" if end == "le" else ">"
        b, w = rnd.randbytes(rnd.randrange(12)), rnd.randbytes(size)
        if t == "f16" and b[1:2] and struct.unpack(mark + "e", b[:2])[0] != struct.unpack(mark + "e", b[:2])[0]:
            b = b"\0\0" + b[2:]                                                # NaN: the machine may set its quiet bit
        if t == "f16" and struct.unpack("<e", w)[0] != struct.unpack("<e", w)[0]:
            w = b"\0\0"
        unsigned = "BHIQ"[size.bit_length() - 1]
        want = "Err"
        if len(b) >= size:
            want = "%d %d %s" % (struct.unpack(mark + unsigned, b[:size])[0], len(b) - size, struct.pack(mark + unsigned, struct.unpack("<" + unsigned, w)[0]).hex())
        cases.append(("%s_%s(%s, %d)" % (t, end, bytes_of(b), struct.unpack("<" + unsigned, w)[0]) if size < 8 else
                      "%s_%s(%s, u64(0x%x))" % (t, end, bytes_of(b), struct.unpack("<Q", w)[0]), want))
    return bool(compare("bytes", head, cases))


sys.exit(main())
