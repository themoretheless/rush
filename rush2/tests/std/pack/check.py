#!/usr/bin/env python3
"""check.py PROGRAM [PART...]: compares the packing libraries with programs that others wrote.

PROGRAM is driver.rush, built by whatever builds it. The parts are the functions below whose names begin with `check_`; without
names all of them run. What stands on the other side: python3 (zlib, hashlib, hmac, compression.zstd), and where they are on this
machine libdeflate, libpng, libturbojpeg, libzstd, libsodium and OpenSSL. Numbers in this file come from the documents that are named.
"""
import gzip
import hashlib
import hmac
import random
import shutil
import struct
import subprocess
import sys
import zlib

import others
from cases import Run

failures, left_out = [], set()


def expect(c, want, what=""):
    """want: the bytes, or None for an error"""
    if c.text == "Other: no such function":                                                # the program was made without it
        left_out.add(c.name)
        return
    if (c.ok, c.bytes if c.ok else None) != (want is not None, want):
        failures.append("%s %s, expected %s" % (what, c, "an error" if want is None else "%d bytes %s" % (len(want), want[:24].hex())))


def crc32c(data):
    """Bit by bit, as the definition has it"""
    c = 0xffffffff
    for b in data:
        c ^= b
        for _ in range(8):
            c = c >> 1 ^ (0x82f63b78 if c & 1 else 0)
    return c ^ 0xffffffff


def check_checksum(r, rnd):
    cs = []
    for n in list(range(300)) + [rnd.randrange(100000) for _ in range(20)]:
        d = rnd.randbytes(n) if n % 3 else b"\xff" * n
        k = rnd.randrange(n + 1)
        cs += [(r.call("crc32", d, 0), zlib.crc32(d)), (r.call("crc32", d[k:], zlib.crc32(d[:k])), zlib.crc32(d)),
               (r.call("adler32", d, 1), zlib.adler32(d)), (r.call("adler32", d[k:], zlib.adler32(d[:k])), zlib.adler32(d))]
        if n < 300:
            cs.append((r.call("crc32c", d, 0), crc32c(d)))
    r.go()
    for c, w in cs:
        expect(c, struct.pack("<I", w), "sum")
    return len(cs)


def check_hashes(r, rnd):
    cs = []
    for n in list(range(300)) + [rnd.randrange(100000) for _ in range(20)]:
        d, key = rnd.randbytes(n), rnd.randbytes(rnd.randrange(200))
        cs += [(r.call("sha256", d), hashlib.sha256(d).digest()), (r.call("sha512", d), hashlib.sha512(d).digest()),
               (r.call("sha_in_pieces", d, rnd.randrange(1, 300)), hashlib.sha256(d).digest() + hashlib.sha512(d).digest()),
               (r.call("hmac_sha256", key, d), hmac.digest(key, d, "sha256"))]
    for n in list(range(100)) + [8160]:
        key, salt, info = rnd.randbytes(rnd.randrange(80)), rnd.randbytes(rnd.randrange(80)), rnd.randbytes(rnd.randrange(80))
        cs.append((r.call("hkdf_sha256", key, salt, info, n), hkdf(key, salt, info, n)))
        a, b = rnd.randbytes(n), rnd.randbytes(n)
        flip = bytearray(a)
        if n:
            flip[rnd.randrange(n)] ^= 1 << rnd.randrange(8)
        cs += [(r.call("constant_time_eq", a, a), b"\1"), (r.call("constant_time_eq", a, bytes(flip)), bytes([n == 0])), (r.call("constant_time_eq", a, b + b"\0"), b"\0")]
    r.go()
    for c, w in cs:
        expect(c, w, "hash")
    return len(cs)


def hkdf(key, salt, info, n):
    """RFC 5869, section 2"""
    master = hmac.digest(salt or bytes(32), key, "sha256")
    out, t, i = b"", b"", 1
    while len(out) < n:
        t = hmac.digest(master, t + info + bytes([i]), "sha256")
        out, i = out + t, i + 1
    return out[:n]


def check_crypto(r, rnd):
    if not others.SSL or not others.SODIUM:
        print("crypto: not compared, libcrypto or libsodium is not on this machine")
        return 0
    cs, no = [], []
    for n in list(range(0, 130)) + [255, 256, 257, 1023, 1024, 1025, 2048, 2049, 3072, 3073, 4096, 4097, 5120, 5121, 6145, 7168, 8192, 8193, 9217, 16384, 31744, 40000]:
        d, more, nonce = rnd.randbytes(n), rnd.randbytes(rnd.choice([0, 0, 1, 15, 16, 17, 40])), rnd.randbytes(12)
        if n > 129 or n % 9 == 0 or 60 < n < 70:
            cs.append((r.call("blake3", d), others.blake3(d)))
        for size in (16, 24, 32):
            key = rnd.randbytes(size)
            both = [("aes_gcm", "EVP_aes_%d_gcm" % (8 * size))] + ([("chacha20_poly1305", "EVP_chacha20_poly1305")] if size == 32 else [])
            for name, cipher in both:
                z = others.ssl_seal(cipher, key, nonce, d, more)
                cs += [(r.call(name + "_encrypt", key, nonce, d, more), z), (r.call(name + "_decrypt", key, nonce, z, more), d)]
                b = bytearray(z)
                b[rnd.randrange(len(b))] ^= 1 << rnd.randrange(8)
                no += [r.call(name + "_decrypt", key, nonce, bytes(b), more), r.call(name + "_decrypt", key, nonce, z, more + b"\0"), r.call(name + "_decrypt", key, nonce, z[:rnd.randrange(len(z))], more)]
    for name, size, n in (("aes_gcm", 15, 12), ("aes_gcm", 0, 12), ("aes_gcm", 16, 11), ("chacha20_poly1305", 16, 12), ("chacha20_poly1305", 32, 8), ("aes_gcm", 32, 0)):
        no.append(r.call(name + "_decrypt", rnd.randbytes(size), rnd.randbytes(n), rnd.randbytes(40), b""))
    for n in (0, 31, 33):
        no.append(r.call("x25519", rnd.randbytes(n), rnd.randbytes(32)))
    top, p = b"\xff" * 32, 2**255 - 19
    points = [rnd.randbytes(32) for _ in range(40)] + [top, bytes(31) + b"\x40"] + [(k).to_bytes(32, "little") for k in (2, 9, p - 2, p + 2, p + 9)]
    for u in points:
        k = rnd.randbytes(32)
        cs += [(r.call("x25519", k, u), others.sodium("crypto_scalarmult_curve25519", 32, k, u)), (r.call("x25519_public", k), others.sodium("crypto_scalarmult_curve25519_base", 32, k))]
    # Points of small order: 0, 1, -1, two of order 8, and the forms of 0 and 1 above p. libsodium refuses them as well
    eight = [0x00b8495f16056286fdb1329ceb8d09da6ac49ff1fae35616aeb8413b7c7aebe0, 0x57119fd0dd4e22d8868e1c58c45c44045bef839c55b1d0b1248c50a3bc959c5f]
    for k in [0, 1, p - 1, p, p + 1] + eight:
        s, u = rnd.randbytes(32), k.to_bytes(32, "little")
        assert others.sodium("crypto_scalarmult_curve25519", 32, s, u) is None
        cs.append((r.call("x25519", s, u), None))
    for n in (0, 31, 33):
        cs.append((r.call("x25519", rnd.randbytes(32), rnd.randbytes(n)), None))
    for n in list(range(40)) + [111, 112, 127, 128, 1000]:
        seed, d = rnd.randbytes(32), rnd.randbytes(n)
        public, sig = others.ed25519(seed, d)
        cs += [(r.call("ed25519_public", seed), public), (r.call("ed25519_sign", seed, d), sig), (r.call("ed25519_verify", public, d, sig), b"\1")]
        order = 2**252 + 27742317777372353535851937790883648493
        s = int.from_bytes(sig[32:], "little") + order
        wrong = [(public, d + b"x", sig), (public, d, sig[:63]), (public[:31], d, sig), (rnd.randbytes(32), d, sig), (public, d, sig[:32] + s.to_bytes(32, "little"))]
        for _ in range(4):
            b = bytearray(public + sig)
            b[rnd.randrange(96)] ^= 1 << rnd.randrange(8)
            wrong.append((bytes(b[:32]), d, bytes(b[32:])))
        for a in wrong:
            cs.append((r.call("ed25519_verify", *a), b"\0"))
    for memory, rounds in [(8, 1), (9, 1), (8, 3), (32, 2), (67, 4), (513, 2), (1024, 1), (2050, 3)]:
        w, salt = "".join(rnd.choice("abcdef ") for _ in range(rnd.randrange(150))).encode(), rnd.randbytes(16)
        cs.append((r.call("argon2id", w, salt, 1024 * memory, rounds), others.argon2id(w, salt, 1024 * memory, rounds)))
    r.go()
    for c, w in cs:
        expect(c, w, c.name)
    for c in no:
        expect(c, None, c.name + " of changed data")
    return len(cs) + len(no)


# ---- compression ---------------------------------------------------------------------------------------------------

WORDS = [w.encode() for w in "the of and to in is that for it was on are as with his they at be this from have or by one had not but what all were when we there can an your which their said if do".split()]


def sample(rnd, n):
    """Some kind of data with about n bytes: text, noise, runs, short periods, numbers that grow, copies from far away"""
    kind = rnd.randrange(7)
    if kind == 0:
        return b" ".join(rnd.choice(WORDS) for _ in range(n // 4 + 1))[:n]
    if kind == 1:
        return rnd.randbytes(n)
    if kind == 2:
        return b"".join(bytes([rnd.randrange(256)]) * rnd.randrange(1, 600) for _ in range(n // 300 + 1))[:n]
    if kind == 3:
        return (rnd.randbytes(rnd.randrange(1, 40)) * (n + 1))[:n]
    if kind == 4:
        return b"".join(struct.pack("<I", 1000 * i + rnd.randrange(9)) for i in range(n // 4 + 1))[:n]
    if kind == 5:
        a = rnd.randbytes(max(n // 3, 1))
        return (a + rnd.randbytes(n % 1000) + a + bytes(n % 77) + a)[:n]
    return bytes(rnd.choice(b"\0\0\0\0\0\1\2\3\xff") for _ in range(n))


def packed(rnd, d, wbits):
    c = zlib.compressobj(rnd.choice([0, 1, 3, 6, 9]), zlib.DEFLATED, wbits, rnd.choice([1, 5, 9]), rnd.choice([0, 0, 0, 1, 2, 3, 4]))
    if rnd.randrange(4) == 0:
        k = rnd.randrange(len(d) + 1)
        return c.compress(d[:k]) + c.flush(rnd.choice([zlib.Z_SYNC_FLUSH, zlib.Z_FULL_FLUSH, zlib.Z_PARTIAL_FLUSH])) + c.compress(d[k:]) + c.flush()
    return c.compress(d) + c.flush()


def damaged(rnd, d):
    """A copy with a few changes of the kinds that happen, or made to look for mistakes"""
    d = bytearray(d)
    for _ in range(rnd.choice([1, 1, 1, 2, 5])):
        k = rnd.randrange(7)
        i = rnd.randrange(len(d) + 1)
        if k == 0:
            d = d[:i]
        elif k == 1 and d:
            d[i % len(d)] ^= 1 << rnd.randrange(8)
        elif k == 2 and d:
            d[i % len(d)] = rnd.choice([0, 1, 0x7f, 0x80, 0xff, rnd.randrange(256)])
        elif k == 3:
            d[i:i] = rnd.randbytes(rnd.randrange(1, 9))
        elif k == 4:
            del d[i:i + rnd.randrange(1, 9)]
        elif k == 5:
            j = rnd.randrange(len(d) + 1)
            d[i:i] = d[j:j + rnd.randrange(40)]
        elif d:
            d[rnd.randrange(min(len(d), 24))] = rnd.randrange(256)
    return bytes(d)


class Stream:
    """Writes bits, the lowest first"""

    def __init__(self):
        self.value, self.n = 0, 0

    def put(self, x, n):
        self.value |= x << self.n
        self.n += n

    def code(self, codes, symbol):
        """The first bit of a code is its highest"""
        c, n = codes[symbol]
        self.put(int(format(c & (1 << n) - 1, "0%db" % n)[::-1], 2), n)

    def bytes(self):
        return self.value.to_bytes((self.n + 7) // 8, "little")


def random_lengths(rnd, symbols, most):
    """A complete code for these symbols: a tree whose leaves are divided at random, some trees deep, some flat"""
    leaves, deep = [0], rnd.random()
    while len(leaves) < len(symbols):
        i = max(range(len(leaves)), key=lambda k: leaves[k] if leaves[k] < most else -1) if rnd.random() < deep else rnd.randrange(len(leaves))
        if leaves[i] < most:
            leaves[i:i + 1] = [leaves[i] + 1] * 2
    rnd.shuffle(leaves)
    return dict(zip(symbols, [max(x, 1) for x in leaves]))


def canonical(lengths):
    """RFC 1951, 3.2.2"""
    codes, code, last = {}, 0, 0
    for n, s in sorted((n, s) for s, n in lengths.items()):
        code <<= n - last
        codes[s], last, code = (code, n), n, code + 1
    return codes


ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]


def random_block(rnd, s, last, done):
    """A block with codes of its own, long ones too. done: bytes in front of it. Gives the number of bytes behind it; now and then
    something is wrong on purpose"""
    near = sorted(set(rnd.sample(range(256), rnd.randrange(1, 250))) | {256} | set(rnd.sample(range(257, 286), rnd.randrange(29))))
    far = sorted(rnd.sample(range(30), rnd.choice([1, 2, 5, 30])))
    a, b = random_lengths(rnd, near, 15), random_lengths(rnd, far, 15)
    if rnd.randrange(12) == 0:
        rnd.choice([a, b])[rnd.randrange(30)] = rnd.randrange(1, 16)
    s.put(last | 2 << 1, 3)
    hlit, hdist = max(max(a), 256) + 1, max(b) + 1
    s.put(hlit - 257, 5)
    s.put(hdist - 1, 5)
    lens = [a.get(i, 0) for i in range(hlit)] + [b.get(i, 0) for i in range(hdist)]
    out, i = [], 0
    while i < len(lens):
        n = 1
        while i + n < len(lens) and lens[i + n] == lens[i]:
            n += 1
        if lens[i] == 0 and n >= 3 and rnd.randrange(8):
            n = min(n, 138)
            out.append((17, n - 3, 3) if n < 11 else (18, n - 11, 7))
        elif i and lens[i] == lens[i - 1] and n >= 3 and rnd.randrange(8):
            n = min(n, 6)
            out.append((16, n - 3, 2))
        else:
            n = 1
            out.append((lens[i], 0, 0))
        i += n
    used = sorted({x for x, _, _ in out} | {0})
    p = random_lengths(rnd, used, 7)
    count = max(k for k, x in enumerate(ORDER) if x in p) + 1
    s.put(max(count, 4) - 4, 4)
    for x in ORDER[:max(count, 4)]:
        s.put(p.get(x, 0), 3)
    pc = canonical(p)
    for x, e, n in out:
        s.code(pc, x)
        s.put(e, n)
    ac, bc = canonical(a), canonical(b)
    try:
        for _ in range(rnd.randrange(600)):
            x = rnd.choice(near)
            if x == 256:
                continue
            s.code(ac, x)
            if x < 256:
                done += 1
                continue
            k = 0 if x < 265 or x == 285 else (x - 261) // 4
            extra = rnd.getrandbits(k)
            s.put(extra, k)
            base = 258 if x == 285 else 3 + sum(1 << (0 if y < 265 else (y - 261) // 4) for y in range(257, x))
            size = [0 if y < 4 else y // 2 - 1 for y in range(30)]
            fits = [y for y in far if 1 + sum(1 << z for z in size[:y]) <= done]
            y = rnd.choice(fits) if fits and rnd.randrange(400) else rnd.choice(far)
            s.code(bc, y)
            e = rnd.getrandbits(size[y])
            if 1 + sum(1 << z for z in size[:y]) + e > done and rnd.randrange(400):
                e = 0
            s.put(e, size[y])
            done += base + extra
        s.code(ac, 256)
    except (ValueError, OverflowError):                                                    # a code that does not exist
        pass
    return done


def zlib_reads(d, limit=1 << 26):
    """(end, content) as zlib sees a raw stream, or None"""
    z = zlib.decompressobj(-15)
    try:
        out = z.decompress(d, limit)
    except zlib.error:
        return None
    return (len(d) - len(z.unused_data), out) if z.eof else None


def check_inflate(r, rnd):
    cs = []
    for i in range(1200):
        d = sample(rnd, rnd.choice([rnd.randrange(40), rnd.randrange(3000), rnd.randrange(3000), rnd.randrange(70000)]))
        z = packed(rnd, d, -rnd.randrange(9, 16))
        tail = rnd.randbytes(rnd.choice([0, 0, 3, 40]))
        cs.append((r.call("inflate", z + tail, 1 << 26), struct.pack("<q", len(z)) + d))
        if d:
            cs += [(r.call("inflate", z, len(d)), struct.pack("<q", len(z)) + d), (r.call("inflate", z, len(d) - 1), None), (r.call("inflate", z, rnd.randrange(len(d))), None)]
        for _ in range(4):
            b = damaged(rnd, z)
            want = zlib_reads(b)
            cs.append((r.call("inflate", b, 1 << 26), want and struct.pack("<q", want[0]) + want[1]))
    for _ in range(1500):                                                                  # streams that no program would write
        s, n = Stream(), 0
        for last in [0] * rnd.randrange(3) + [1]:
            n = random_block(rnd, s, last, n)
        b = s.bytes()
        for x in (b, damaged(rnd, b)):
            want = zlib_reads(x)
            cs.append((r.call("inflate", x, 1 << 26), want and struct.pack("<q", want[0]) + want[1]))
    for _ in range(3000):                                                                  # noise that begins like a block with its own codes
        b = bytearray(rnd.randbytes(rnd.randrange(1, 200)))
        b[0] = b[0] & 0xf8 | rnd.choice([1, 2, 3, 4, 5, 5, 5])
        want = zlib_reads(bytes(b))
        cs.append((r.call("inflate", bytes(b), 1 << 26), want and struct.pack("<q", want[0]) + want[1]))
    r.go()
    for c, w in cs:
        expect(c, w, "inflate")
    print("inflate: %d of %d are streams for zlib" % (sum(w is not None for _, w in cs), len(cs)))
    return len(cs)


def check_deflate(r, rnd):
    """What is packed here is unpacked by zlib, which also checks the sums"""
    cs = []
    sizes = [0, 1, 2, 3, 4, 7, 8, 9, 20, 257, 258, 259, 65018, 65019, 65020, 65534, 65535, 65536, 131070, 200000]
    data = [sample(rnd, n) for n in sizes for _ in range(3)] + [sample(rnd, rnd.randrange(3000)) for _ in range(500)] + [sample(rnd, rnd.randrange(300000)) for _ in range(40)]
    data += [bytes(300000), bytes(range(256)) * 700, b"ab" * 99999, b"".join(sample(rnd, 30000) for _ in range(9)), fibonacci(rnd)]
    data += [d + d[:40000] + d for d in (rnd.randbytes(32768), rnd.randbytes(32767), rnd.randbytes(32769))]
    for d in data:
        cs.append((d, r.call("zlib.compress", d), r.call("gzip.compress", d)))
    r.go()
    ours = theirs = 0
    for d, z, g in cs:
        expect(z, z.bytes if unpacks(zlib.decompress, z, d) else None, "zlib.compress")
        expect(g, g.bytes if unpacks(gzip.decompress, g, d) else None, "gzip.compress")
        ours, theirs = ours + len(z.bytes), theirs + len(zlib.compress(d))
    print("deflate: %d bytes, %.3f of what zlib makes at level 6" % (ours, ours / theirs))
    return 2 * len(cs)


def unpacks(reader, c, want):
    """Another program reads what was packed here"""
    try:
        return c.ok and reader(c.bytes) == want
    except Exception:
        return False


def fibonacci(rnd):
    """Counts that would make codes of more than 15 bits"""
    a, b, out = 1, 1, bytearray()
    for i in range(22):
        out += bytes([i * 11]) * a
        a, b = b, a + b
    out = list(out[:60000])
    rnd.shuffle(out)
    return bytes(out)


def zstd_reads(d):
    from compression import zstd
    try:
        return zstd.decompress(d, options={zstd.DecompressionParameter.window_log_max: 31}) if d else None      # as large as the format allows
    except zstd.ZstdError as e:
        return "window" if "memory" in str(e) else None                                    # it takes memory for the window, we do not


def check_zstd(r, rnd):
    """In both directions against the zstd of Python (3.14 and later)"""
    try:
        from compression import zstd
    except ImportError:
        print("zstd: not compared, this Python does not have it")
        return 0
    P = zstd.CompressionParameter
    cs, strict = [], []
    for i in range(700):
        d = sample(rnd, rnd.choice([rnd.randrange(300), rnd.randrange(3000), rnd.randrange(30000), rnd.randrange(300000) if i % 9 == 0 else 700]))
        z = b""
        for part in rnd.choice([[d], [d], [d[:len(d) // 3], d[len(d) // 3:]]]):
            z += zstd.compress(part, options={P.compression_level: rnd.choice([-20, -3, 1, 3, 6, 12, 19]), P.checksum_flag: rnd.randrange(2), P.content_size_flag: rnd.randrange(4) > 0, P.window_log: rnd.randrange(10, 20)})
            z += rnd.choice([b"", b"", b"\x5a\x2a\x4d\x18\3\0\0\0abc"])
        cs += [(r.call("zstd.decompress", z, len(d)), d), (r.call("zstd.decompress", z[:-1], 1 << 26), None)]
        if d:
            cs.append((r.call("zstd.decompress", z, rnd.randrange(len(d))), None))
        for _ in range(12):
            b = damaged(rnd, z)
            strict.append((b, r.call("zstd.decompress", b, 1 << 26)))
    ws = [sample(rnd, n) for n in [0, 1, 2, 3, 4, 5, 63, 64, 65, 255, 256, 1023, 1024, 16383, 16384, 131071, 131072, 131073, 262144, 400000] for _ in range(4)]
    ws += [sample(rnd, rnd.randrange(3000)) for _ in range(300)] + [fibonacci(rnd), bytes(400000), bytes(range(256)) * 900, bytes(i // 200 & 255 for i in range(70000))]
    ws = [(d, r.call("zstd.compress", d)) for d in ws]
    r.go()
    for c, want in cs:
        expect(c, want, "zstd.decompress")
    more = 0
    for b, c in strict:
        want = zstd_reads(b)
        if want == "window":
            continue
        if c.ok:
            expect(c, want, "zstd.decompress of damaged data")
        elif want is not None:
            more += 1
    ours = theirs = 0
    for d, c in ws:
        expect(c, c.bytes if unpacks(zstd.decompress, c, d) else None, "zstd.compress")
        ours, theirs = ours + len(c.bytes), theirs + len(zstd.compress(d))
    print("zstd: %d bytes, %.3f of what zstd makes at level 3; %d of %d damaged files are read, %d more by the reference" % (ours, ours / theirs, sum(c.ok for _, c in strict), len(strict), more))
    return len(cs) + len(strict) + len(ws)


# ---- pictures ------------------------------------------------------------------------------------------------------

PASSES = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
NUMBERS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}


def chunk(name, body):
    return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if pa <= pb and pa <= pc else b if pb <= pc else c


def guess(kind, a, b, c):
    return [0, a, b, (a + b) // 2, paeth(a, b, c)][kind]


def png_chunks(d):
    at, out = 8, []
    while at < len(d):
        n = struct.unpack_from(">I", d, at)[0]
        out.append((d[at + 4:at + 8], d[at + 8:at + 8 + n]))
        at += 12 + n
    return out


def png_make(rnd):
    """A PNG file of some kind with random content, and what it shows"""
    kind = rnd.choice([0, 0, 2, 3, 3, 4, 6])
    depth = rnd.choice({0: [1, 2, 4, 8, 16], 3: [1, 2, 4, 8]}.get(kind, [8, 16]))
    w, h, lace = rnd.choice([1, 2, 3, 5, 8, 9, 17, 40, rnd.randrange(1, 70)]), rnd.choice([1, 2, 4, 5, 9, rnd.randrange(1, 40)]), rnd.randrange(2)
    k, top = NUMBERS[kind], (1 << depth) - 1
    count = rnd.randrange(1, min(1 << depth, 256) + 1) if kind == 3 else top + 1
    few = [rnd.randrange(count) for _ in range(rnd.choice([1, 3, 1000]))]
    img = [[[rnd.choice(few) for _ in range(k)] for _ in range(w)] for _ in range(h)]
    palette = rnd.randbytes(3 * count) if kind == 3 else b""
    clear = None
    if kind in (0, 2) and rnd.randrange(2):
        clear = list(rnd.choice(rnd.choice(img))) if rnd.randrange(3) else [rnd.randrange(top + 1) for _ in range(k)]
    if kind == 3 and rnd.randrange(2):
        clear = rnd.randbytes(rnd.randrange(1, count + 1))

    raw = bytearray()
    for x0, y0, dx, dy in PASSES if lace else [(0, 0, 1, 1)]:
        if x0 >= w:
            continue
        above, step = None, max(k * depth // 8, 1)
        for y in range(y0, h, dy):
            bits = "".join(format(v, "0%db" % depth) for x in range(x0, w, dx) for v in img[y][x])
            bits += "0" * (-len(bits) % 8) if rnd.randrange(2) else "1" * (-len(bits) % 8)
            line = bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits), 8))
            above = above or bytes(len(line))
            f = rnd.randrange(5)
            raw.append(f)
            raw += bytes((v - guess(f, line[i - step] if i >= step else 0, above[i], above[i - step] if i >= step else 0)) & 255 for i, v in enumerate(line))
            above = line
    z = packed(rnd, bytes(raw), 15)
    parts = [chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, kind, 0, 0, lace))]
    if rnd.randrange(3) == 0:
        parts.append(chunk(b"gAMA", rnd.randbytes(4)))
    if palette:
        parts.append(chunk(b"PLTE", palette))
    if clear is not None:
        parts.append(chunk(b"tRNS", bytes(clear) if kind == 3 else b"".join(struct.pack(">H", v) for v in clear)))
    while z:
        n = rnd.choice([len(z), rnd.randrange(len(z) + 1)])
        parts.append(chunk(b"IDAT", z[:n]))
        z = z[n:]
    if rnd.randrange(3) == 0:
        parts.append(chunk(b"tEXt", b"Title\0" + rnd.randbytes(9)))
    parts.append(chunk(b"IEND", b""))

    out = bytearray(struct.pack("<II", w, h))
    for row in img:
        for p in row:
            if kind == 3:
                out += palette[3 * p[0]:3 * p[0] + 3] + bytes([clear[p[0]] if clear is not None and p[0] < len(clear) else 255])
                continue
            v = [(x * 255 * 2 + top) // (2 * top) for x in p]                              # to the nearest of 256 numbers
            v = v[:1] * 3 + v[1:] if kind in (0, 4) else v
            out += bytes(v + [0 if p == clear else 255] if kind in (0, 2) else v)
    return b"\x89PNG\r\n\x1a\n" + b"".join(parts), bytes(out)


def check_png(r, rnd):
    cs = []
    for _ in range(1500):
        d, want = png_make(rnd)
        cs.append((r.call("png.decode", d, 1 << 28), want))
        n = len(want) - 8
        cs.append((r.call("png.decode", d, n), want))
        cs.append((r.call("png.decode", d, n - 1), None))
        cs.append((r.call("png.decode", d[:rnd.randrange(len(d))], 1 << 28), None))
    n = count = 0
    r.go()
    for c, w in cs:
        expect(c, w, "png.decode")
    count += len(cs)

    # Damage behind right sums: nothing is known about the answer, except that there is one
    bad = []
    for _ in range(3000):
        d, want = png_make(rnd)
        ps = png_chunks(d)
        i = rnd.randrange(len(ps))
        name, body = ps[i]
        k = rnd.randrange(5)
        if k == 0:
            del ps[i]
        elif k == 1:
            ps.insert(rnd.randrange(len(ps) + 1), ps[i])
        elif name == b"IDAT" and k < 4:
            z = zlib.decompressobj()
            raw = damaged(rnd, z.decompress(b"".join(b for n, b in ps if n == b"IDAT")))
            ps = [x for x in ps if x[0] != b"IDAT"]
            ps.insert(-1, (b"IDAT", zlib.compress(raw)))
        elif body:
            ps[i] = (name, damaged(rnd, body))
        bad.append(r.call("png.decode", d[:8] + b"".join(chunk(*x) for x in ps), 1 << 24))
        bad.append(r.call("png.decode", damaged(rnd, d), 1 << 24))
    r.go()
    good = sum(c.ok for c in bad)
    count += len(bad)

    # What is written here is read by the reader above and by a plain one in this file
    ws = []
    for i in range(400):
        w, h = rnd.choice([1, 2, 7, rnd.randrange(1, 90)]), rnd.choice([1, 2, rnd.randrange(1, 60)])
        style = rnd.randrange(4)
        px = bytearray()
        for y in range(h):
            for x in range(w):
                px += [rnd.randbytes(4), bytes([x * 3 & 255, y * 5 & 255, x + y & 255, 255]), bytes([200, 100, 50 + (x // 9 * y // 7) % 2, 255]), bytes([rnd.randrange(3), 0, 0, 255 - rnd.randrange(2)])][style]
        ws.append((w, h, bytes(px), r.call("png.encode", w, h, bytes(px))))
    r.go()
    again = [r.call("png.decode", c.bytes, 1 << 28) for _, _, _, c in ws]
    r.go()
    for (w, h, px, c), a in zip(ws, again):
        want = struct.pack("<II", w, h) + px
        expect(a, want, "png.encode and png.decode")
        expect(c, c.bytes if c.ok and png_plain(c.bytes) == want else None, "png.encode")
    print("png: %d of %d damaged files are pictures" % (good, len(bad)))
    return count + 2 * len(ws)


def png_plain(d):
    """Reads the two kinds that are written here"""
    ps = png_chunks(d)
    w, h, depth, kind = struct.unpack(">IIBB", ps[0][1][:10])
    k = NUMBERS[kind]
    if depth != 8 or kind not in (2, 6) or [n for n, _ in ps] != [b"IHDR", b"IDAT", b"IEND"] or any(zlib.crc32(n + b) != struct.unpack_from(">I", d, d.index(n) + 4 + len(b))[0] for n, b in ps):
        return None
    raw, above, out = zlib.decompress(ps[1][1]), bytes(k * w), bytearray(struct.pack("<II", w, h))
    if len(raw) != h * (1 + k * w):
        return None
    for y in range(h):
        f, line = raw[y * (1 + k * w)], bytearray(raw[y * (1 + k * w) + 1:(y + 1) * (1 + k * w)])
        for i in range(k * w):
            line[i] = (line[i] + guess(f, line[i - k] if i >= k else 0, above[i], above[i - k] if i >= k else 0)) & 255
        above = line
        for x in range(w):
            out += line[k * x:k * x + 3] + (line[4 * x + 3:4 * x + 4] if k == 4 else b"\xff")
    return bytes(out)


def qoi_plain(d):
    """The reader as qoiformat.org describes it"""
    w, h = struct.unpack(">II", d[4:12])
    seen, p, at, out = [(0, 0, 0, 0)] * 64, (0, 0, 0, 255), 14, bytearray(struct.pack("<II", w, h))
    while len(out) < 8 + 4 * w * h:
        b, at, n = d[at], at + 1, 1
        r, g, bl, a = p
        if b == 0xfe:
            p, at = (d[at], d[at + 1], d[at + 2], a), at + 3
        elif b == 0xff:
            p, at = tuple(d[at:at + 4]), at + 4
        elif b >> 6 == 0:
            p = seen[b]
        elif b >> 6 == 1:
            p = ((r + (b >> 4 & 3) - 2) & 255, (g + (b >> 2 & 3) - 2) & 255, (bl + (b & 3) - 2) & 255, a)
        elif b >> 6 == 2:
            v, e, at = (b & 63) - 32, d[at], at + 1
            p = ((r + v - 8 + (e >> 4)) & 255, (g + v) & 255, (bl + v - 8 + (e & 15)) & 255, a)
        else:
            n = (b & 63) + 1
        seen[(p[0] * 3 + p[1] * 5 + p[2] * 7 + p[3] * 11) % 64] = p
        out += bytes(p) * n
    return bytes(out) if d[at:] == bytes(7) + b"\1" and len(out) == 8 + 4 * w * h else None


def check_qoi(r, rnd):
    ws = []
    for _ in range(600):
        w, h = rnd.randrange(1, 80), rnd.randrange(1, 60)
        px, p, style = bytearray(), [0, 0, 0, 255], rnd.randrange(4)
        for _ in range(w * h):
            k = rnd.randrange(12)
            if k < 4 and style:
                p = [(v + rnd.randrange(-2, 2)) & 255 for v in p[:3]] + p[3:]
            elif k < 6 and style:
                g = rnd.randrange(-33, 33)
                p = [(p[0] + g + rnd.randrange(-9, 9)) & 255, (p[1] + g) & 255, (p[2] + g + rnd.randrange(-9, 9)) & 255, p[3]]
            elif k == 6:
                p = list(rnd.randbytes(3)) + [p[3] if rnd.randrange(3) else rnd.randrange(256)]
            elif k == 7 and len(px) >= 160:
                p = list(px[-160:-156])
            px += bytes(p)
        if style == 3:
            px = bytearray(bytes(px[:4]) * (w * h))
        ws.append((w, h, bytes(px), r.call("qoi.encode", w, h, bytes(px))))
    r.go()
    again, bad = [], []
    for w, h, px, c in ws:
        again.append((r.call("qoi.decode", c.bytes, 4 * w * h), r.call("qoi.decode", c.bytes, 4 * w * h - 1), r.call("qoi.decode", c.bytes[:rnd.randrange(len(c.bytes))], 1 << 24)))
        for _ in range(4):
            bad.append(r.call("qoi.decode", damaged(rnd, c.bytes), 1 << 24))
        bad.append(r.call("qoi.decode", c.bytes[:14] + rnd.randbytes(len(c.bytes) - 22) + bytes(7) + b"\1", 1 << 24))
    r.go()
    for (w, h, px, c), (a, b, e) in zip(ws, again):
        want = struct.pack("<II", w, h) + px
        expect(c, c.bytes if c.ok and qoi_plain(c.bytes) == want else None, "qoi.encode")
        expect(a, want, "qoi.decode")
        expect(b, None, "qoi.decode with a limit")
        expect(e, None, "qoi.decode of a part")
    for c in bad:
        if c.ok:
            expect(c, qoi_plain(c.parts[0]), "qoi.decode of damaged data")
    print("qoi: %d of %d damaged files are pictures" % (sum(c.ok for c in bad), len(bad)))
    return 4 * len(ws) + len(bad)


def tool(cmd, data):
    return subprocess.run(cmd, input=data, capture_output=True).stdout


def turned(px, w, h, mark):
    """The pixels as a camera means them that wrote this mark (EXIF 2.3, tag 274)"""
    at = {1: lambda x, y: (x, y), 2: lambda x, y: (w - 1 - x, y), 3: lambda x, y: (w - 1 - x, h - 1 - y), 4: lambda x, y: (x, h - 1 - y),
          5: lambda x, y: (y, x), 6: lambda x, y: (y, h - 1 - x), 7: lambda x, y: (w - 1 - y, h - 1 - x), 8: lambda x, y: (w - 1 - y, x)}[mark]
    a, b = (h, w) if mark > 4 else (w, h)
    out = bytearray(struct.pack("<II", a, b))
    for y in range(b):
        for x in range(a):
            u, v = at(x, y)
            out += px[4 * (v * w + u):4 * (v * w + u) + 4]
    return bytes(out)


def check_jpeg(r, rnd):
    """Files of cjpeg have to give the bytes that djpeg gives"""
    if not shutil.which("cjpeg") or not shutil.which("djpeg"):
        print("jpeg: not compared, cjpeg and djpeg are not on this machine")
        return 0
    cs, bad = [], []
    for n in range(160):
        w, h = rnd.randrange(1, 70), rnd.randrange(1, 60)
        px = rnd.randbytes(3 * w * h) if n % 3 == 0 else bytes(v & 255 for y in range(h) for x in range(w) for v in (x * 7, y * 5, x * y // 3))
        args = ["-quality", str(rnd.choice([5, 30, 75, 95, 100])), "-sample", rnd.choice(["1x1", "2x1", "2x2", "1x2", "4x1", "2x2,1x1,2x1", "1x1,2x2,1x1"])]
        args += rnd.choice([[], ["-progressive"], ["-optimize"]]) + rnd.choice([[], [], ["-restart", "1"], ["-restart", "%dB" % rnd.randrange(1, 12)]]) + rnd.choice([[], [], [], ["-grayscale"], ["-rgb"]])
        d = tool(["cjpeg"] + args, b"P6\n%d %d\n255\n" % (w, h) + px)
        px = tool(["djpeg", "-rgb", "-dct", "int"], d).split(b"\n", 3)[3]
        px = b"".join(px[i:i + 3] + b"\xff" for i in range(0, len(px), 3))
        mark = rnd.randrange(1, 9)
        e = rnd.choice("<>")
        exif = b"Exif\0\0" + {"<": b"II*\0", ">": b"MM\0*"}[e] + struct.pack(e + "IHHHIIHHIHHI", 8, 2, 271, 2, 4, 0, 274, 3, 1, mark, 0, 0)
        cs.append((r.call("jpeg.decode", d, 4 * w * h), struct.pack("<II", w, h) + px))
        cs.append((r.call("jpeg.decode", d, 4 * w * h - 1), None))
        cs.append((r.call("jpeg.decode", d[:2] + b"\xff\xe1" + struct.pack(">H", len(exif) + 2) + exif + d[2:], 1 << 26), turned(px, w, h, mark)))
        cs += [(r.call("jpeg.decode", d[:rnd.randrange(len(d) - 1)], 1 << 26), None) for _ in range(4)]
        bad += [r.call("jpeg.decode", damaged(rnd, d), 1 << 24) for _ in range(15)]
    r.go()
    for c, want in cs:
        expect(c, want, "jpeg.decode")
    print("jpeg: %d of %d damaged files are pictures" % (sum(c.ok for c in bad), len(bad)))
    return len(cs) + len(bad)


def main():
    r, seed = Run(sys.argv[1]), 1
    parts = {k[6:]: v for k, v in globals().items() if k.startswith("check_")}
    count = 0
    for name in sys.argv[2:] or parts:
        count += parts[name](r, random.Random(seed))
    for c in r.trapped[:10]:
        print("a failed check: %s" % c)
    for f in failures[:10]:
        print(f)
    if left_out:
        print("not in this program: " + ", ".join(sorted(left_out)))
    bad = len(failures) + len(r.trapped)
    print("pack: %d cases, %d failed" % (count, bad))
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
