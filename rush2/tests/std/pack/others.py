"""Other programs for cryptography: libcrypto and libsodium where they are installed, and BLAKE3 by its description"""
import ctypes
import ctypes.util
import os
import struct


def library(*names):
    for n in names:
        for p in ("/opt/homebrew/lib/lib%s.dylib" % n, "/usr/local/lib/lib%s.dylib" % n, ctypes.util.find_library(n)):
            if p and (os.path.isabs(p) and os.path.exists(p) or not os.path.isabs(p)):
                return ctypes.CDLL(p)
    return None


SSL, SODIUM = library("crypto"), library("sodium")
if SSL:
    for f in ("EVP_CIPHER_CTX_new", "EVP_aes_128_gcm", "EVP_aes_192_gcm", "EVP_aes_256_gcm", "EVP_chacha20_poly1305"):
        getattr(SSL, f).restype = ctypes.c_void_p


def ssl_seal(cipher, key, nonce, data, more):
    """Data encrypted by libcrypto, the tag behind it"""
    c = ctypes.c_void_p(SSL.EVP_CIPHER_CTX_new())
    out, n = ctypes.create_string_buffer(len(data) + 32), ctypes.c_int()
    ok = SSL.EVP_EncryptInit_ex(c, ctypes.c_void_p(getattr(SSL, cipher)()), None, key, nonce)
    if more:
        ok &= SSL.EVP_EncryptUpdate(c, None, ctypes.byref(n), more, len(more))
    ok &= SSL.EVP_EncryptUpdate(c, out, ctypes.byref(n), data, len(data))
    ok &= SSL.EVP_EncryptFinal_ex(c, ctypes.byref(out, len(data)), ctypes.byref(n))
    tag = ctypes.create_string_buffer(16)
    ok &= SSL.EVP_CIPHER_CTX_ctrl(c, 0x10, 16, tag)
    SSL.EVP_CIPHER_CTX_free(c)
    assert ok == 1
    return out.raw[:len(data)] + tag.raw


def sodium(name, size, *args):
    out = ctypes.create_string_buffer(size)
    return out.raw if getattr(SODIUM, name)(out, *args) == 0 else None


def ed25519(seed, data):
    """(public key, signature) of libsodium"""
    public, secret, sig = (ctypes.create_string_buffer(n) for n in (32, 64, 64))
    SODIUM.crypto_sign_seed_keypair(public, secret, seed)
    SODIUM.crypto_sign_detached(sig, None, data, ctypes.c_ulonglong(len(data)), secret)
    return public.raw, sig.raw


def ed25519_verify(public, data, sig):
    return SODIUM.crypto_sign_verify_detached(sig, data, ctypes.c_ulonglong(len(data)), public) == 0


def argon2id(password, salt, memory, rounds):
    out = ctypes.create_string_buffer(32)
    r = SODIUM.crypto_pwhash_argon2id(out, ctypes.c_ulonglong(32), password, ctypes.c_ulonglong(len(password)), salt, ctypes.c_ulonglong(rounds), ctypes.c_size_t(memory), 2)
    return out.raw if r == 0 else None


# ---- BLAKE3, sections 2.1 to 2.5 of its paper
IV = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
MASK = 0xffffffff


def compress(cv, block, counter, size, flags):
    m = list(struct.unpack("<16I", block))
    v = cv + IV[:4] + [counter & MASK, counter >> 32, size, flags]

    def g(a, b, c, d, x, y):
        for k, r1, r2 in ((x, 16, 12), (y, 8, 7)):
            v[a] = (v[a] + v[b] + k) & MASK
            t = v[d] ^ v[a]
            v[d] = (t >> r1 | t << 32 - r1) & MASK
            v[c] = (v[c] + v[d]) & MASK
            t = v[b] ^ v[c]
            v[b] = (t >> r2 | t << 32 - r2) & MASK
    for _ in range(7):
        for i in range(4):
            g(i, i + 4, i + 8, i + 12, m[2 * i], m[2 * i + 1])
        for i in range(4):
            g(i, 4 + (i + 1) % 4, 8 + (i + 2) % 4, 12 + (i + 3) % 4, m[8 + 2 * i], m[9 + 2 * i])
        m = [m[i] for i in (2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8)]
    return [v[i] ^ v[i + 8] for i in range(8)]


def blake3(d):
    def tree(d, first, root):
        if len(d) <= 1024:
            cv, blocks = IV, [d[i:i + 64] for i in range(0, len(d), 64)] or [b""]
            for i, b in enumerate(blocks):
                last = i == len(blocks) - 1
                cv = compress(cv, b.ljust(64, b"\0"), first, len(b), (i == 0) | last * 2 | (last and root) * 8)
            return cv
        n = 1024                                                                           # the left part: the largest power of 2 that leaves something
        while 2 * n < len(d):
            n *= 2
        return compress(IV, struct.pack("<16I", *tree(d[:n], first, 0), *tree(d[n:], first + n // 1024, 0)), 0, 64, 4 | root * 8)
    return struct.pack("<8I", *tree(d, 0, 1))
