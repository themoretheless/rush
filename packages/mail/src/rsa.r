// mail/rsa — Pure-Rush Overflow-Free BigInt (28-bit unsigned limbs) & RSASSA-PKCS1-v1_5 SHA-256 (RFC 8017 §8.2)
// Supports RSA-512 / RSA-1024 / RSA-2048 keys (max 128 limbs = 3584 bits) for DKIM (RFC 6376 / RFC 8301).

// BigInt limb base = 2^28 = 268435456, mask = 268435455
// Max product of two limbs = (2^28-1)^2 < 2^56 << 2^63 (safe signed i64 accumulation).
struct RsaBig {
    d: i64_buf, // little-endian 28-bit limbs
    n: int,     // active limb count (>=0)
}

fn rsa_big_new(cap: int) -> RsaBig {
    mut c = cap
    if c < 128 { c = 128 }
    return RsaBig { d: i64_buf(c), n: 0 }
}

fn rsa_big_zero(mut a: RsaBig) {
    mut i = 0
    while i < a.n { a.d[i] = 0; i += 1 }
    a.n = 0
    return 0
}

fn rsa_big_trim(mut a: RsaBig) {
    while a.n > 0 && a.d[a.n - 1] == 0 {
        a.n -= 1
    }
    return 0
}

fn rsa_big_copy(mut dst: RsaBig, src: RsaBig) {
    mut i = 0
    while i < src.n { dst.d[i] = src.d[i]; i += 1 }
    while i < dst.n { dst.d[i] = 0; i += 1 }
    dst.n = src.n
    return 0
}

fn rsa_big_wipe(mut a: RsaBig) {
    let cap = len(a.d)
    mut i = 0
    while i < cap { a.d[i] = 0; i += 1 }
    a.n = 0
    return 0
}

fn rsa_big_cswap(mut a: RsaBig, mut b: RsaBig, limbs: int, bit: int) {
    let mask = 0 - (bit & 1)
    mut i = 0
    while i < limbs {
        let t = mask & (a.d[i] ^ b.d[i])
        a.d[i] = a.d[i] ^ t
        b.d[i] = b.d[i] ^ t
        i += 1
    }
    let tn = mask & (a.n ^ b.n)
    a.n = a.n ^ tn
    b.n = b.n ^ tn
    return 0
}

fn rsa_big_cmp(a: RsaBig, b: RsaBig) -> int {
    if a.n != b.n {
        if a.n > b.n { return 1 }
        return -1
    }
    mut i = a.n - 1
    while i >= 0 {
        if a.d[i] != b.d[i] {
            if a.d[i] > b.d[i] { return 1 }
            return -1
        }
        i -= 1
    }
    return 0
}

fn rsa_big_bitlen(a: RsaBig) -> int {
    if a.n <= 0 { return 0 }
    mut top = a.d[a.n - 1]
    mut bits = (a.n - 1) * 28
    while top > 0 {
        bits += 1
        top = top >> 1
    }
    return bits
}

fn rsa_big_get_bit(a: RsaBig, bit_idx: int) -> int {
    let li = bit_idx / 28
    if li < 0 || li >= a.n { return 0 }
    let bi = bit_idx % 28
    return (a.d[li] >> bi) & 1
}

fn rsa_big_from_be(src: u8_buf, off: int, nbytes: int) -> RsaBig {
    mut out = rsa_big_new(128)
    mut bit_pos = 0
    mut i = nbytes - 1
    while i >= 0 {
        let bv = src[off + i] & 255
        let li = bit_pos / 28
        let sh = bit_pos % 28
        if li < len(out.d) {
            out.d[li] += (bv << sh) & 268435455
            if li + 1 > out.n { out.n = li + 1 }
        }
        if sh > 20 && li + 1 < len(out.d) {
            out.d[li + 1] += bv >> (28 - sh)
            if li + 2 > out.n { out.n = li + 2 }
        }
        bit_pos += 8
        i -= 1
    }
    rsa_big_trim(out)
    return out
}

fn rsa_big_to_be(a: RsaBig, mut dst: u8_buf, dst_off: int, out_len: int) {
    mut i = 0
    while i < out_len { dst[dst_off + i] = 0; i += 1 }
    mut bit_pos = 0
    i = out_len - 1
    while i >= 0 {
        let li = bit_pos / 28
        let sh = bit_pos % 28
        mut bv = 0
        if li < a.n {
            bv = (a.d[li] >> sh) & 255
            if sh > 20 && li + 1 < a.n {
                bv = mail_bor(bv, (a.d[li + 1] << (28 - sh)) & 255)
            }
        }
        dst[dst_off + i] = bv
        bit_pos += 8
        i -= 1
    }
    return 0
}

fn rsa_big_sub_inplace(mut a: RsaBig, b: RsaBig) {
    // Assumes a >= b
    mut borrow = 0
    mut i = 0
    while i < a.n {
        mut bv = 0
        if i < b.n { bv = b.d[i] }
        mut diff = a.d[i] - bv - borrow
        if diff < 0 {
            diff += 268435456
            borrow = 1
        } else {
            borrow = 0
        }
        a.d[i] = diff
        i += 1
    }
    rsa_big_trim(a)
    return 0
}

// Shifts `a` left by 1 bit and optionally sets LSB to `lsb` (0 or 1).
fn rsa_big_shl1_set(mut a: RsaBig, lsb: int) {
    mut carry = lsb & 1
    mut i = 0
    while i < a.n || carry != 0 {
        mut v = 0
        if i < a.n { v = a.d[i] }
        let nv = (v << 1) + carry
        a.d[i] = nv & 268435455
        carry = nv >> 28
        i += 1
    }
    a.n = i
    rsa_big_trim(a)
    return 0
}

// Computes r = a mod m using binary long division (simple, exact, zero overflow).
fn rsa_big_mod_into(a: RsaBig, m: RsaBig, mut r: RsaBig) {
    rsa_big_zero(r)
    if m.n <= 0 { return 0 }
    if rsa_big_cmp(a, m) < 0 {
        rsa_big_copy(r, a)
        return 0
    }
    let bits = rsa_big_bitlen(a)
    mut i = bits - 1
    while i >= 0 {
        rsa_big_shl1_set(r, rsa_big_get_bit(a, i))
        if rsa_big_cmp(r, m) >= 0 {
            rsa_big_sub_inplace(r, m)
        }
        i -= 1
    }
    return 0
}

// Computes out = (a * b) mod m using schoolbook multiply + mod reduction.
fn rsa_big_mulmod(a: RsaBig, b: RsaBig, m: RsaBig, mut prod: RsaBig, mut out: RsaBig) {
    // Clear prod
    let pn = a.n + b.n + 2
    mut i = 0
    while i < pn { prod.d[i] = 0; i += 1 }
    prod.n = pn
    i = 0
    while i < a.n {
        let ai = a.d[i]
        if ai != 0 {
            mut carry = 0
            mut j = 0
            while j < b.n {
                let cur = prod.d[i + j] + ai * b.d[j] + carry
                prod.d[i + j] = cur & 268435455
                carry = cur >> 28
                j += 1
            }
            mut k = i + b.n
            while carry != 0 {
                let cur = prod.d[k] + carry
                prod.d[k] = cur & 268435455
                carry = cur >> 28
                k += 1
            }
        }
        i += 1
    }
    rsa_big_trim(prod)
    rsa_big_mod_into(prod, m, out)
    return 0
}

// Computes res = (base ^ exp) mod m using a constant-time Montgomery ladder.
fn rsa_big_modpow(base: RsaBig, exp: RsaBig, m: RsaBig) -> RsaBig {
    mut ml = m.n
    if ml < 1 { ml = 1 }
    if ml > 128 { ml = 128 }
    mut r0 = rsa_big_new(128)
    r0.d[0] = 1
    r0.n = 1
    mut r1 = rsa_big_new(128)
    rsa_big_mod_into(base, m, r1)
    mut prod = rsa_big_new(260)
    mut tmp = rsa_big_new(128)

    let bits = rsa_big_bitlen(exp)
    mut i = bits - 1
    while i >= 0 {
        let bit = rsa_big_get_bit(exp, i)
        rsa_big_cswap(r0, r1, ml, bit)
        rsa_big_mulmod(r0, r1, m, prod, tmp)
        rsa_big_copy(r1, tmp)
        rsa_big_mulmod(r0, r0, m, prod, tmp)
        rsa_big_copy(r0, tmp)
        rsa_big_cswap(r0, r1, ml, bit)
        i -= 1
    }
    rsa_big_wipe(r1)
    rsa_big_wipe(prod)
    rsa_big_wipe(tmp)
    return r0
}

struct RsaPublicKey {
    n: RsaBig,
    e: RsaBig,
    mod_bytes: int,
    valid: int,
}

struct RsaPrivateKey {
    n: RsaBig,
    e: RsaBig,
    d: RsaBig,
    mod_bytes: int,
    valid: int,
}

fn rsa_big_byte_len(a: RsaBig) -> int {
    return (rsa_big_bitlen(a) + 7) / 8
}

// Parses DER INTEGER skipping leading 0x00 sign byte
fn rsa_parse_der_int(buf: u8_buf, off: int, end: int, mut out_next: i64_buf) -> RsaBig {
    let t = asn1_read_tlv(buf, off, end)
    if t.ok == 0 || t.tag != 2 {
        out_next[0] = -1
        return rsa_big_new(4)
    }
    out_next[0] = t.next_off
    mut vo = t.val_off
    mut vl = t.val_len
    while vl > 0 && (buf[vo] & 255) == 0 { vo += 1; vl -= 1 }
    return rsa_big_from_be(buf, vo, vl)
}

fn rsa_pub_invalid() -> RsaPublicKey {
    return RsaPublicKey { n: rsa_big_new(4), e: rsa_big_new(4), mod_bytes: 0, valid: 0 }
}

fn rsa_priv_invalid() -> RsaPrivateKey {
    return RsaPrivateKey { n: rsa_big_new(4), e: rsa_big_new(4), d: rsa_big_new(4), mod_bytes: 0, valid: 0 }
}

// Parses PKCS#1 RSAPublicKey OR X.509 SubjectPublicKeyInfo (SPKI) DER.
pub fn rsa_parse_public_der(der: u8_buf, off: int, n: int) -> RsaPublicKey {
    if n <= 0 || off < 0 || off + n > len(der) { return rsa_pub_invalid() }
    let end = off + n
    let outer = asn1_read_tlv(der, off, end)
    if outer.ok == 0 || outer.tag != 48 { return rsa_pub_invalid() } // SEQUENCE

    let first = asn1_read_tlv(der, outer.val_off, outer.next_off)
    if first.ok == 0 { return rsa_pub_invalid() }

    mut pk_off = outer.val_off
    mut pk_end = outer.next_off
    if first.tag == 48 {
        // SPKI: SEQUENCE { AlgorithmIdentifier, BIT STRING(RSAPublicKey) }
        let bs = asn1_read_tlv(der, first.next_off, outer.next_off)
        if bs.ok == 0 || bs.tag != 3 || bs.val_len < 2 { return rsa_pub_invalid() }
        let inner = asn1_read_tlv(der, bs.val_off + 1, bs.next_off)
        if inner.ok == 0 || inner.tag != 48 { return rsa_pub_invalid() }
        pk_off = inner.val_off
        pk_end = inner.next_off
    }

    mut nx = i64_buf(2)
    mut mod_n = rsa_parse_der_int(der, pk_off, pk_end, nx)
    if nx[0] < 0 { return rsa_pub_invalid() }
    mut exp_e = rsa_parse_der_int(der, nx[0], pk_end, nx)
    if nx[0] < 0 || mod_n.n <= 0 || exp_e.n <= 0 { return rsa_pub_invalid() }
    let mbytes = rsa_big_byte_len(mod_n)
    if mbytes < 64 { return rsa_pub_invalid() }
    // A public exponent is small (65537 in practice). One as wide as the modulus would
    // turn every verification into a full-size exponentiation chosen by the key's sender.
    let ebits = rsa_big_bitlen(exp_e)
    if ebits < 2 || ebits > 32 { return rsa_pub_invalid() }
    return RsaPublicKey { n: mod_n, e: exp_e, mod_bytes: mbytes, valid: 1 }
}

// Parses PKCS#1 RSAPrivateKey OR PKCS#8 PrivateKeyInfo DER.
pub fn rsa_parse_private_der(der: u8_buf, off: int, n: int) -> RsaPrivateKey {
    if n <= 0 || off < 0 || off + n > len(der) { return rsa_priv_invalid() }
    let end = off + n
    let outer = asn1_read_tlv(der, off, end)
    if outer.ok == 0 || outer.tag != 48 { return rsa_priv_invalid() }

    let ver = asn1_read_tlv(der, outer.val_off, outer.next_off)
    if ver.ok == 0 || ver.tag != 2 { return rsa_priv_invalid() }

    mut pk_off = ver.next_off
    mut pk_end = outer.next_off
    let second = asn1_read_tlv(der, ver.next_off, outer.next_off)
    if second.ok == 0 { return rsa_priv_invalid() }
    if second.tag == 48 {
        // PKCS#8: version, AlgorithmIdentifier, OCTET STRING(RSAPrivateKey)
        let os = asn1_read_tlv(der, second.next_off, outer.next_off)
        if os.ok == 0 || os.tag != 4 { return rsa_priv_invalid() }
        let inner = asn1_read_tlv(der, os.val_off, os.next_off)
        if inner.ok == 0 || inner.tag != 48 { return rsa_priv_invalid() }
        let iver = asn1_read_tlv(der, inner.val_off, inner.next_off)
        if iver.ok == 0 || iver.tag != 2 { return rsa_priv_invalid() }
        pk_off = iver.next_off
        pk_end = inner.next_off
    }

    mut nx = i64_buf(2)
    mut mod_n = rsa_parse_der_int(der, pk_off, pk_end, nx)
    if nx[0] < 0 { return rsa_priv_invalid() }
    mut exp_e = rsa_parse_der_int(der, nx[0], pk_end, nx)
    if nx[0] < 0 { return rsa_priv_invalid() }
    mut exp_d = rsa_parse_der_int(der, nx[0], pk_end, nx)
    if nx[0] < 0 || mod_n.n <= 0 || exp_d.n <= 0 { return rsa_priv_invalid() }
    let mbytes = rsa_big_byte_len(mod_n)
    if mbytes < 64 { return rsa_priv_invalid() }
    return RsaPrivateKey { n: mod_n, e: exp_e, d: exp_d, mod_bytes: mbytes, valid: 1 }
}

pub fn rsa_parse_public_pem(pem: str) -> RsaPublicKey {
    mut der = u8_buf(4096)
    mut dn = pem_decode_first(pem, "PUBLIC KEY", der, 0)
    if dn <= 0 { dn = pem_decode_first(pem, "RSA PUBLIC KEY", der, 0) }
    if dn <= 0 { return RsaPublicKey { n: rsa_big_new(4), e: rsa_big_new(4), mod_bytes: 0, valid: 0 } }
    return rsa_parse_public_der(der, 0, dn)
}

pub fn rsa_parse_private_pem(pem: str) -> RsaPrivateKey {
    mut der = u8_buf(4096)
    mut dn = pem_decode_first(pem, "PRIVATE KEY", der, 0)
    if dn <= 0 { dn = pem_decode_first(pem, "RSA PRIVATE KEY", der, 0) }
    if dn <= 0 {
        buf_fill(der, 0)
        return RsaPrivateKey { n: rsa_big_new(4), e: rsa_big_new(4), d: rsa_big_new(4), mod_bytes: 0, valid: 0 }
    }
    mut pk = rsa_parse_private_der(der, 0, dn)
    buf_fill(der, 0)
    return pk
}

// Builds EMSA-PKCS1-v1_5 encoded block for SHA-256: 00 01 FF...FF 00 DigestInfo(19) SHA256(32)
fn rsa_emsa_pkcs1_v15_sha256(msg: u8_buf, off: int, n: int, k: int, mut em: u8_buf) -> int {
    // 19-byte DigestInfo prefix + 32-byte SHA-256 digest = 51 bytes T; min padding = 8 FF + 3 = 11 -> k >= 62
    if k < 62 || len(em) < k { return -1 }
    em[0] = 0
    em[1] = 1
    let ps_len = k - 3 - 51
    mut i = 0
    while i < ps_len { em[2 + i] = 255; i += 1 }
    mut p = 2 + ps_len
    em[p] = 0; p += 1
    // DigestInfo prefix for SHA-256: 30 31 30 0d 06 09 60 86 48 01 65 03 04 02 01 05 00 04 20
    em[p] = 48;  em[p + 1] = 49;  em[p + 2] = 48;  em[p + 3] = 13;  em[p + 4] = 6
    em[p + 5] = 9;   em[p + 6] = 96;  em[p + 7] = 134; em[p + 8] = 72;  em[p + 9] = 1
    em[p + 10] = 101; em[p + 11] = 3;  em[p + 12] = 4;   em[p + 13] = 2;  em[p + 14] = 1
    em[p + 15] = 5;   em[p + 16] = 0;  em[p + 17] = 4;   em[p + 18] = 32
    p += 19
    if sha256_bytes(msg, off, n, em, p) != 32 { return -1 }
    return k
}

// Signs msg[off..off+n] using RSASSA-PKCS1-v1_5 SHA-256. Writes `priv.mod_bytes` bytes to sig_out[sig_off..].
pub fn rsa_sha256_sign(priv: RsaPrivateKey, msg: u8_buf, off: int, n: int, mut sig_out: u8_buf, sig_off: int) -> int {
    if priv.valid == 0 || sig_off + priv.mod_bytes > len(sig_out) { return -1 }
    mut em = u8_buf(priv.mod_bytes)
    if rsa_emsa_pkcs1_v15_sha256(msg, off, n, priv.mod_bytes, em) != priv.mod_bytes { return -1 }
    let m_big = rsa_big_from_be(em, 0, priv.mod_bytes)
    buf_fill(em, 0)
    let s_big = rsa_big_modpow(m_big, priv.d, priv.n)
    rsa_big_to_be(s_big, sig_out, sig_off, priv.mod_bytes)
    return priv.mod_bytes
}

// Verifies RSASSA-PKCS1-v1_5 SHA-256 signature. Returns 1 if valid, 0 otherwise.
pub fn rsa_sha256_verify(pubk: RsaPublicKey, msg: u8_buf, off: int, n: int, sig: u8_buf, sig_off: int, sig_len: int) -> int {
    if pubk.valid == 0 || sig_len != pubk.mod_bytes { return 0 }
    if sig_off < 0 || sig_off + sig_len > len(sig) { return 0 }
    let s_big = rsa_big_from_be(sig, sig_off, sig_len)
    if rsa_big_cmp(s_big, pubk.n) >= 0 { return 0 }
    let m_big = rsa_big_modpow(s_big, pubk.e, pubk.n)
    mut got = u8_buf(pubk.mod_bytes)
    mut want = u8_buf(pubk.mod_bytes)
    rsa_big_to_be(m_big, got, 0, pubk.mod_bytes)
    if rsa_emsa_pkcs1_v15_sha256(msg, off, n, pubk.mod_bytes, want) != pubk.mod_bytes { return 0 }
    return ct_eq_buf(got, 0, want, 0, pubk.mod_bytes)
}
