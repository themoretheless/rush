"""Cases for driver.rush: `Run(program)` collects calls, runs them all in one process and gives the results back."""
import os
import struct
import subprocess
import tempfile

OPS = {"crc32": 1, "crc32c": 2, "adler32": 3, "xxh3": 4,
       "sha256": 10, "sha512": 11, "hmac_sha256": 12, "hkdf_sha256": 13, "constant_time_eq": 14, "sha_in_pieces": 15,
       "inflate": 20, "zlib.decompress": 21, "gzip.decompress": 22, "zlib.compress": 23, "gzip.compress": 24,
       "png.decode": 30, "png.encode": 31, "qoi.decode": 32, "qoi.encode": 33, "jpeg.decode": 34,
       "zstd.decompress": 40, "zstd.compress": 41,
       "blake3": 50, "argon2id": 51, "aes_gcm_encrypt": 52, "aes_gcm_decrypt": 53, "chacha20_poly1305_encrypt": 54, "chacha20_poly1305_decrypt": 55,
       "x25519": 56, "x25519_public": 57, "ed25519_public": 58, "ed25519_sign": 59, "ed25519_verify": 60}


def number(n):
    return struct.pack("<q", n) if n < 1 << 63 else struct.pack("<Q", n)


class Trapped(Exception):
    pass


class Run:
    """r = Run(program); a = r.call("crc32", data, 0) …; r.go(); a.ok, a.bytes, a.text"""

    def __init__(self, program):
        self.program, self.calls, self.trapped = program, [], []

    def call(self, name, *parts):
        c = Call(name, [p if isinstance(p, (bytes, bytearray)) else number(p) for p in parts])
        self.calls.append(c)
        return c

    def go(self, time=60):
        with tempfile.TemporaryDirectory() as d:
            a, b = os.path.join(d, "cases"), os.path.join(d, "results")
            with open(a, "wb") as f:
                for c in self.calls:
                    f.write(bytes([OPS[c.name], len(c.parts)]))
                    for p in c.parts:
                        f.write(struct.pack("<I", len(p)) + p)
            r = subprocess.run([self.program, a, b], stdin=subprocess.DEVNULL, capture_output=True, timeout=time)
            if r.returncode:
                raise SystemExit("the driver ends with %d: %s" % (r.returncode, r.stderr.decode(errors="replace")[-600:]))
            out = open(b, "rb").read()
        at = 0
        for c in self.calls:
            state, n = struct.unpack_from("<BI", out, at)
            c.ok, c.bytes = state == 0, out[at + 5:at + 5 + n]
            c.text = "" if state == 0 else c.bytes.decode()
            at += 5 + n
            if state == 2:
                self.trapped.append(c)
        assert at == len(out)
        self.calls = []


class Call:
    def __init__(self, name, parts):
        self.name, self.parts = name, parts

    def __repr__(self):
        return "%s(%s) -> %s" % (self.name, ", ".join("%d bytes %s" % (len(p), p[:24].hex()) for p in self.parts), "%d bytes %s" % (len(self.bytes), self.bytes[:24].hex()) if self.ok else self.text)
