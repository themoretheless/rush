"""planted.py RUSH STD TEMP   puts one mistake after the other into the cryptography of a copy of the library: each has to give E0506"""
import os
import shutil
import subprocess
import sys

PLANTED = [
    ("crypto/curve.rush","p.double().add(chosen(COMB, bit(0) | bit(1) << 1 | bit(2) << 2 | bit(3) << 3))","p.double().add(COMB[bit(0) | bit(1) << 1 | bit(2) << 2 | bit(3) << 3])"),
    ("crypto/curve.rush","        swap_when(last ^ bit, mut x2, mut x3)\n","        if last != bit { swap_when(1, mut x2, mut x3) }\n"),
    ("crypto/curve.rush","        let mask = 0 -% (u64.from_bits((k ^ i) -% 1) >> 63)\n","        if k != i { continue }\n        let mask = u64.MAX\n"),
    ("crypto/chacha.rush","        let keep = 0 -% (z >> 63)\n","        let keep = if z >> 63 == 1 { u64.MAX } else { 0 }\n"),
    ("crypto/chacha.rush","h0 = self.h[0] +% (a & M44)","h0 = self.h[0] + (a & M44)"),
    ("crypto/aes.rush","    let r = substitute(u8x64.load(b, 0))\n    [r[0], r[1], r[2], r[3]]","    [SBOX[x[0]], SBOX[x[1]], SBOX[x[2]], SBOX[x[3]]]"),
    ("crypto.rush","    for i in 0..a.len() { d |= a[i] ^ b[i] }\n","    for i in 0..a.len() { if a[i] != b[i] { return false } }\n"),
    ("crypto.rush","constant_time_eq(k, zero)","k == zero"),
    ("crypto/sha2.rush","(a & b) ^ (a & c) ^ (b & c)","(if a == b { a } else { c })"),
    ("crypto/blake.rush","            self.rest[self.held] = b\n","            if b != 0 { self.rest[self.held] = b }\n"),
    ("crypto/curve.rush","x[i + j] +% k[i] *% int(h[j])","x[i + j] + k[i] * int(h[j])")]
rush, std, temp = sys.argv[1:]
bad = 0
for name, old, new in PLANTED:
    lib = os.path.join(temp, "planted")
    shutil.rmtree(lib, ignore_errors=True)
    shutil.copytree(std, lib)
    p = os.path.join(lib, name)
    s = open(p, encoding="utf-8").read()
    if s.count(old) < 1:
        print("secrets: planted.py does not find its place in %s: %s" % (name, old.strip()[:60]))
        bad += 1
        continue
    open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
    out = subprocess.run([rush, "check", "--library", "--all", "--std", lib], stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout
    if "E0506" not in out:
        print("secrets: not found in %s: %s" % (name, new.strip()[:60]))
        bad += 1
print("secrets: %d mistakes planted into the library, %d not found" % (len(PLANTED), bad))
sys.exit(bad != 0)
