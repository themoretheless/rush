#!/usr/bin/env python3
"""check_cbor.py [COUNT] [SEED]   std/cbor.rush against a reader and a writer of its own, written from RFC 8949: every form of a size, pieces, tags, floats of
three sizes, damaged bytes; what we write is read here as the same value"""
import json
import math
import struct
import sys

from common import arguments, bytes_of, damaged, quote, run


class Bad(ValueError):
    pass


def read(b, i, d=0):
    if d > 128 or i >= len(b):
        raise Bad
    m, low = b[i] >> 5, b[i] & 31
    i += 1
    n = low
    if 24 <= low < 28:
        k = 1 << low - 24
        if i + k > len(b):
            raise Bad
        n = int.from_bytes(b[i:i + k], "big")
        i += k
    elif low == 31:
        n = None
    elif low > 27:
        raise Bad
    if m < 2:
        if n is None:
            raise Bad
        return (n if m == 0 else -1 - n), i
    if m < 4:
        out = b""
        if n is not None:
            if i + n > len(b):
                raise Bad
            out, i = b[i:i + n], i + n
        else:
            while True:
                if i >= len(b):
                    raise Bad
                if b[i] == 255:
                    i += 1
                    break
                if b[i] >> 5 != m or b[i] & 31 == 31:
                    raise Bad
                x, i = read(b, i, 0) if m == 2 else raw(b, i)
                out += x
        return (out if m == 2 else out.decode()), i
    if m < 6:
        out, more = [], n
        while True:
            if n is None:
                if i >= len(b):
                    raise Bad
                if b[i] == 255:
                    i += 1
                    break
            elif more == 0:
                break
            else:
                more -= 1
            x, i = read(b, i, d + 1)
            if m == 5:
                y, i = read(b, i, d + 1)
                x = (x, y)
            out.append(x)
        if m == 4:
            return out, i
        if out and not isinstance(out[0][0], str):
            return [list(x) for x in out], i
        if any(not isinstance(k, str) for k, _ in out) or len({k for k, _ in out}) != len(out):
            raise Bad
        return dict(out), i
    if m == 6:
        if n is None:
            raise Bad
        return read(b, i, d)
    if low in (20, 21, 22, 23):
        return {20: False, 21: True}.get(low), i
    if low in (25, 26, 27):
        x = struct.unpack({25: ">e", 26: ">f", 27: ">d"}[low], b[i - (1 << low - 24):i])[0]
        return (x if math.isfinite(x) else None), i
    raise Bad


def raw(b, i):
    """A piece of a text: whether it is UTF-8 is asked of the whole"""
    low = b[i] & 31
    k = 0 if low < 24 else 1 << low - 24
    if low > 27 or i + 1 + k > len(b):
        raise Bad
    n = int.from_bytes(b[i + 1:i + 1 + k], "big") if k else low
    if i + 1 + k + n > len(b):
        raise Bad
    return b[i + 1 + k:i + 1 + k + n], i + 1 + k + n


def head(m, n, rnd):
    k = rnd.choice([k for k in range(5) if n < (24, 1 << 8, 1 << 16, 1 << 32, 1 << 64)[k]][:rnd.choice([1, 5])])
    return bytes([m << 5 | (n if k == 0 else 23 + k)]) + (n.to_bytes(1 << k - 1, "big") if k else b"")


def write(rnd, d=0):
    k = rnd.randrange(11 if d < 4 else 7)
    tag = head(6, rnd.randrange(99), rnd) if rnd.random() < .1 else b""
    if k < 2:
        return tag + head(k, rnd.getrandbits(rnd.choice([4, 8, 16, 32, 64])), rnd)
    if k == 2:
        return tag + struct.pack(rnd.choice([">Bd", ">Bf"]), 0, 0)[:0] + rnd.choice([b"\xfb" + rnd.randbytes(8), b"\xfa" + rnd.randbytes(4), b"\xf9" + rnd.randbytes(2)])
    if k == 3:
        return rnd.choice([b"\xf4", b"\xf5", b"\xf6", b"\xf7"])
    if k < 7:
        m = 3 if k < 6 else 2
        ps = [rnd.choice(["a", "é", "", "long text", '"\\\n']).encode() if m == 3 else rnd.randbytes(rnd.randrange(6)) for _ in range(rnd.randrange(3))]
        return tag + (bytes([m << 5 | 31]) + b"".join(head(m, len(p), rnd) + p for p in ps) + b"\xff" if rnd.random() < .3 else head(m, len(b"".join(ps)), rnd) + b"".join(ps))
    n = rnd.randrange(4)
    if k < 9:
        body, m = [write(rnd, d + 1) for _ in range(n)], 4
    else:
        named = rnd.random() < .8
        body, m = [(head(3, 1, rnd) + bytes([97 + i]) if named else head(0, i, rnd)) + write(rnd, d + 1) for i in range(n)], 5
    return tag + (bytes([m << 5 | 31]) + b"".join(body) + b"\xff" if rnd.random() < .3 else head(m, n, rnd) + b"".join(body))


def same(a, b):
    if isinstance(a, bytes):
        import base64
        a = base64.b64encode(a).decode()
    if isinstance(a, list):
        return isinstance(b, list) and len(a) == len(b) and all(map(same, a, b))
    if isinstance(a, dict):
        return isinstance(b, dict) and list(a) == list(b) and all(same(a[k], b[k]) for k in a)
    return type(a) is type(b) and a == b


def main():
    n, rnd = arguments(150)
    datas = [write(rnd) for _ in range(n)]
    datas += [damaged(d, rnd) for d in datas]
    calls = ["read(%s)" % bytes_of(d) for d in datas]
    values = []
    for d in datas[:n]:
        v = json.loads(json.dumps(read(d, 0)[0], default=lambda b: b.hex()))
        values.append(v)
        calls.append("write(%s)" % quote(json.dumps(v)))
    got, err = run("""fn read(b: [u8]) { print(match cbor.decode(b) { Ok(j) => json.stringify(j), Err(_) => "Err" }) }
fn write(t: str) { print(hex.encode(cbor.encode(json.parse(t).unwrap()))) }
fn main() {
    """ + "\n    ".join(calls) + "\n}\n")
    wrong = int(len(got) != len(calls))
    if wrong:
        print(len(got), len(calls), err[-500:])
    for i, (c, g) in enumerate(zip(calls, got)):
        if i < 2 * n:
            try:
                v, end = read(datas[i], 0)
                want = v if end == len(datas[i]) else "Err"
            except (Bad, UnicodeDecodeError):
                want = "Err"
            ok = g == "Err" if isinstance(want, str) and want == "Err" else g != "Err" and same(want, json.loads(g))
        else:
            want = values[i - 2 * n]
            ok = same(want, read(bytes.fromhex(g), 0)[0])
        if not ok:
            wrong += 1
            if wrong < 7:
                print("%s\n   gave %s\n   not  %s" % (c[:300], g[:300], repr(want)[:300]))
    print("cbor: %d cases, %d wrong" % (len(calls), wrong))
    return bool(wrong)


sys.exit(main())
