// NIST P-256 (secp256r1 / prime256v1) ECDH, ECDSA (RFC 6979 deterministic k, low-S), DER/SPKI/PKCS#8
// Pure Rush, reuses ecc_prime.r and sha256/hmac.r.

fn p256_curve() -> EccCurve {
    mut pm = i64_buf(16)
    pm[0] = 65535; pm[1] = 65535; pm[2] = 65535; pm[3] = 65535; pm[4] = 65535; pm[5] = 65535; pm[6] = 0; pm[7] = 0
    pm[8] = 0; pm[9] = 0; pm[10] = 0; pm[11] = 0; pm[12] = 1; pm[13] = 0; pm[14] = 65535; pm[15] = 65535
    mut pr2 = i64_buf(16)
    pr2[0] = 3; pr2[1] = 0; pr2[2] = 0; pr2[3] = 0; pr2[4] = 65535; pr2[5] = 65535; pr2[6] = 65531; pr2[7] = 65535
    pr2[8] = 65534; pr2[9] = 65535; pr2[10] = 65535; pr2[11] = 65535; pr2[12] = 65533; pr2[13] = 65535; pr2[14] = 4; pr2[15] = 0
    mut pone = i64_buf(16)
    pone[0] = 1; pone[1] = 0; pone[2] = 0; pone[3] = 0; pone[4] = 0; pone[5] = 0; pone[6] = 65535; pone[7] = 65535
    pone[8] = 65535; pone[9] = 65535; pone[10] = 65535; pone[11] = 65535; pone[12] = 65534; pone[13] = 65535; pone[14] = 0; pone[15] = 0
    mut qm = i64_buf(16)
    qm[0] = 9553; qm[1] = 64611; qm[2] = 51906; qm[3] = 62393; qm[4] = 40580; qm[5] = 42775; qm[6] = 64173; qm[7] = 48358
    qm[8] = 65535; qm[9] = 65535; qm[10] = 65535; qm[11] = 65535; qm[12] = 0; qm[13] = 0; qm[14] = 65535; qm[15] = 65535
    mut qr2 = i64_buf(16)
    qr2[0] = 61090; qr2[1] = 48761; qr2[2] = 19605; qr2[3] = 33572; qr2[4] = 28582; qr2[5] = 18877; qr2[6] = 31132; qr2[7] = 18073
    qr2[8] = 60505; qr2[9] = 11115; qr2[10] = 45625; qr2[11] = 10309; qr2[12] = 22048; qr2[13] = 62425; qr2[14] = 11668; qr2[15] = 26337
    mut qone = i64_buf(16)
    qone[0] = 55983; qone[1] = 924; qone[2] = 13629; qone[3] = 3142; qone[4] = 24955; qone[5] = 22760; qone[6] = 1362; qone[7] = 17177
    qone[8] = 0; qone[9] = 0; qone[10] = 0; qone[11] = 0; qone[12] = 65535; qone[13] = 65535; qone[14] = 0; qone[15] = 0
    mut am = i64_buf(16)
    am[0] = 65532; am[1] = 65535; am[2] = 65535; am[3] = 65535; am[4] = 65535; am[5] = 65535; am[6] = 3; am[7] = 0
    am[8] = 0; am[9] = 0; am[10] = 0; am[11] = 0; am[12] = 4; am[13] = 0; am[14] = 65532; am[15] = 65535
    mut bm = i64_buf(16)
    bm[0] = 48607; bm[1] = 10692; bm[2] = 57186; bm[3] = 55452; bm[4] = 12432; bm[5] = 30852; bm[6] = 1485; bm[7] = 44272
    bm[8] = 11990; bm[9] = 63265; bm[10] = 8363; bm[11] = 58786; bm[12] = 18484; bm[13] = 1159; bm[14] = 1565; bm[15] = 56368
    mut gxm = i64_buf(16)
    gxm[0] = 5180; gxm[1] = 6313; gxm[2] = 12500; gxm[3] = 31207; gxm[4] = 46593; gxm[5] = 24557; gxm[6] = 38396; gxm[7] = 30138
    gxm[8] = 9488; gxm[9] = 30562; gxm[10] = 29483; gxm[11] = 31227; gxm[12] = 21958; gxm[13] = 42295; gxm[14] = 24438; gxm[15] = 6288
    mut gym = i64_buf(16)
    gym[0] = 22026; gym[1] = 52885; gym[2] = 21335; gym[3] = 56818; gym[4] = 58460; gym[5] = 47641; gym[6] = 47332; gym[7] = 35658
    gym[8] = 62245; gym[9] = 56609; gym[10] = 34440; gym[11] = 53992; gym[12] = 23941; gym[13] = 9608; gym[14] = 65304; gym[15] = 34161
    return EccCurve { n: 16, pm: pm, pr2: pr2, pone: pone, p0_inv: 1, qm: qm, qr2: qr2, qone: qone, q0_inv: 48207, a_m: am, b_m: bm, gx_m: gxm, gy_m: gym, w: ecc_work(16) }
}

fn p256_half_n(mut h: i64_buf) -> int {
    // floor(n / 2) = 0x7fffffff800000007fffffffffffffffde737d56d38bcf4279dce5617e3192a8
    h[0] = 37544; h[1] = 32305; h[2] = 58721; h[3] = 31196; h[4] = 53058; h[5] = 54155; h[6] = 32086; h[7] = 56947
    h[8] = 65535; h[9] = 65535; h[10] = 65535; h[11] = 65535; h[12] = 0; h[13] = 32768; h[14] = 65535; h[15] = 32767
    return 0
}

fn p256_check_priv(mut c: EccCurve, d: i64_buf) -> int {
    if bn_is_zero(d, 16) != 0 { return 0 }
    if bn_cmp(d, c.qm, 16) >= 0 { return 0 }
    return 1
}

// Compute uncompressed P-256 public key (0x04 || X || Y, 65 bytes). Returns 65 or negative error.
pub fn p256_public_key(priv32: u8_buf, mut out65: u8_buf) -> int {
    if len(priv32) < 32 || len(out65) < 65 { return -22 }
    mut c = p256_curve()
    mut d = i64_buf(16)
    bn_from_be(priv32, 0, 32, d, 16)
    if p256_check_priv(c, d) == 0 { bn_zero(d, 16); return -22 }
    mut qx = i64_buf(16); mut qy = i64_buf(16)
    let ok = ecc_scalarmult_mont(c, d, c.gx_m, c.gy_m, qx, qy)
    bn_zero(d, 16)
    if ok == 0 { return -5 }
    out65[0] = 4
    bn_to_be(qx, 16, out65, 1)
    bn_to_be(qy, 16, out65, 33)
    return 65
}

// P-256 ECDH returning 32-byte shared X coordinate (validates peer point is on curve).
pub fn p256_ecdh(priv32: u8_buf, peer_pub65: u8_buf, mut out32: u8_buf) -> int {
    if len(priv32) < 32 || len(peer_pub65) < 65 || len(out32) < 32 { return -22 }
    if (peer_pub65[0] & 255) != 4 { return -22 }
    mut c = p256_curve()
    mut d = i64_buf(16)
    bn_from_be(priv32, 0, 32, d, 16)
    if p256_check_priv(c, d) == 0 { bn_zero(d, 16); return -22 }
    mut px = i64_buf(16); mut py = i64_buf(16)
    bn_from_be(peer_pub65, 1, 32, px, 16)
    bn_from_be(peer_pub65, 33, 32, py, 16)
    if ecc_point_on_curve(c, px, py) == 0 { bn_zero(d, 16); return -5 }
    mut pxm = i64_buf(16); mut pym = i64_buf(16)
    mut rx = i64_buf(16); mut ry = i64_buf(16)
    bn_to_mont_p(c, px, pxm)
    bn_to_mont_p(c, py, pym)
    let ok = ecc_scalarmult_mont(c, d, pxm, pym, rx, ry)
    bn_zero(d, 16)
    if ok == 0 { bn_zero(rx, 16); bn_zero(ry, 16); return -5 }
    bn_to_be(rx, 16, out32, 0)
    bn_zero(rx, 16); bn_zero(ry, 16)
    return 32
}

// RFC 6979 deterministic nonce generation for P-256 using HMAC-SHA256.
fn p256_rfc6979_k(mut c: EccCurve, priv32: u8_buf, z32: u8_buf, mut k_out: i64_buf) -> int {
    mut v = u8_buf(32)
    mut k = u8_buf(32)
    mut i = 0
    while i < 32 { v[i] = 1; k[i] = 0; i += 1 }

    mut m1 = u8_buf(97)
    buf_copy(m1, 0, v, 0, 32)
    m1[32] = 0
    buf_copy(m1, 33, priv32, 0, 32)
    buf_copy(m1, 65, z32, 0, 32)
    hmac_sha256_bytes(k, 0, 32, m1, 0, 97, k, 0)
    hmac_sha256_bytes(k, 0, 32, v, 0, 32, v, 0)

    m1[32] = 1
    buf_copy(m1, 0, v, 0, 32)
    hmac_sha256_bytes(k, 0, 32, m1, 0, 97, k, 0)
    hmac_sha256_bytes(k, 0, 32, v, 0, 32, v, 0)
    buf_fill(m1, 0)

    mut tries = 0
    while tries < 64 {
        hmac_sha256_bytes(k, 0, 32, v, 0, 32, v, 0)
        bn_from_be(v, 0, 32, k_out, 16)
        if p256_check_priv(c, k_out) != 0 {
            buf_fill(k, 0); buf_fill(v, 0)
            return 1
        }
        mut m2 = u8_buf(33)
        buf_copy(m2, 0, v, 0, 32)
        m2[32] = 0
        hmac_sha256_bytes(k, 0, 32, m2, 0, 33, k, 0)
        hmac_sha256_bytes(k, 0, 32, v, 0, 32, v, 0)
        buf_fill(m2, 0)
        tries += 1
    }
    buf_fill(k, 0); buf_fill(v, 0)
    return 0
}

// ECDSA P-256 sign pre-hashed digest (uses first min(dlen, 32) bytes). Writes 64-byte r||s (low-S).
pub fn p256_ecdsa_sign_digest(priv32: u8_buf, digest: u8_buf, dlen: int, mut sig64: u8_buf) -> int {
    if len(priv32) < 32 || dlen <= 0 || dlen > len(digest) || len(sig64) < 64 { return -22 }
    mut c = p256_curve()
    mut d = i64_buf(16)
    bn_from_be(priv32, 0, 32, d, 16)
    if p256_check_priv(c, d) == 0 { bn_zero(d, 16); return -22 }

    mut use_len = dlen
    if use_len > 32 { use_len = 32 }
    mut z = i64_buf(16)
    bn_from_be(digest, 0, use_len, z, 16)
    bn_mod_reduce(z, c.qm, 16)
    mut z32 = u8_buf(32)
    bn_to_be(z, 16, z32, 0)

    mut k = i64_buf(16)
    if p256_rfc6979_k(c, priv32, z32, k) == 0 { bn_zero(d, 16); buf_fill(z32, 0); return -5 }
    buf_fill(z32, 0)
    mut rx = i64_buf(16); mut ry = i64_buf(16)
    if ecc_scalarmult_mont(c, k, c.gx_m, c.gy_m, rx, ry) == 0 {
        bn_zero(d, 16); bn_zero(k, 16)
        return -5
    }
    bn_mod_reduce(rx, c.qm, 16)
    if bn_is_zero(rx, 16) != 0 { bn_zero(d, 16); bn_zero(k, 16); return -5 }

    // s = k^-1 * (z + r * d) mod n
    mut k_inv = i64_buf(16)
    bn_mod_inv_q(c, k, k_inv)
    bn_zero(k, 16)
    mut rm = i64_buf(16); mut dm = i64_buf(16); mut rdm = i64_buf(16); mut rd = i64_buf(16)
    bn_to_mont_q(c, rx, rm)
    bn_to_mont_q(c, d, dm)
    bn_zero(d, 16)
    bn_mont_mul_q(c, rm, dm, rdm)
    bn_zero(dm, 16)
    bn_from_mont_q(c, rdm, rd)
    bn_zero(rdm, 16)
    mut num = i64_buf(16)
    bn_mod_add(c, c.qm, z, rd, num, 16)
    bn_zero(rd, 16)
    mut num_m = i64_buf(16); mut ki_m = i64_buf(16); mut sm = i64_buf(16); mut s = i64_buf(16)
    bn_to_mont_q(c, num, num_m)
    bn_to_mont_q(c, k_inv, ki_m)
    bn_zero(k_inv, 16)
    bn_mont_mul_q(c, ki_m, num_m, sm)
    bn_zero(ki_m, 16); bn_zero(num_m, 16); bn_zero(num, 16)
    bn_from_mont_q(c, sm, s)
    bn_zero(sm, 16)
    if bn_is_zero(s, 16) != 0 { return -5 }

    // Low-S normalization
    mut half_n = i64_buf(16)
    p256_half_n(half_n)
    if bn_cmp(s, half_n, 16) > 0 {
        bn_sub_raw(c.qm, s, s, 16)
    }

    bn_to_be(rx, 16, sig64, 0)
    bn_to_be(s, 16, sig64, 32)
    bn_zero(s, 16)
    return 64
}

pub fn p256_ecdsa_sign(priv32: u8_buf, msg: u8_buf, msg_len: int, mut sig64: u8_buf) -> int {
    mut digest = u8_buf(32)
    if sha256_bytes(msg, 0, msg_len, digest, 0) != 32 { return -1 }
    let r = p256_ecdsa_sign_digest(priv32, digest, 32, sig64)
    buf_fill(digest, 0)
    return r
}

// ECDSA P-256 verify pre-hashed digest against 65-byte uncompressed public key and 64-byte r||s signature.
// Returns 1 if valid, 0 if invalid.
pub fn p256_ecdsa_verify_digest(pub65: u8_buf, digest: u8_buf, dlen: int, sig64: u8_buf) -> int {
    if len(pub65) < 65 || (pub65[0] & 255) != 4 || dlen <= 0 || dlen > len(digest) || len(sig64) < 64 {
        return 0
    }
    mut c = p256_curve()
    mut qx = i64_buf(16); mut qy = i64_buf(16)
    bn_from_be(pub65, 1, 32, qx, 16)
    bn_from_be(pub65, 33, 32, qy, 16)
    if ecc_point_on_curve(c, qx, qy) == 0 { return 0 }

    mut r = i64_buf(16); mut s = i64_buf(16)
    bn_from_be(sig64, 0, 32, r, 16)
    bn_from_be(sig64, 32, 32, s, 16)
    if p256_check_priv(c, r) == 0 || p256_check_priv(c, s) == 0 { return 0 }

    mut use_len = dlen
    if use_len > 32 { use_len = 32 }
    mut z = i64_buf(16)
    bn_from_be(digest, 0, use_len, z, 16)
    bn_mod_reduce(z, c.qm, 16)

    mut w = i64_buf(16); mut wm = i64_buf(16); mut zm = i64_buf(16); mut rm = i64_buf(16)
    mut u1m = i64_buf(16); mut u2m = i64_buf(16); mut u1 = i64_buf(16); mut u2 = i64_buf(16)
    bn_mod_inv_q(c, s, w)
    bn_to_mont_q(c, w, wm)
    bn_to_mont_q(c, z, zm)
    bn_to_mont_q(c, r, rm)
    bn_mont_mul_q(c, zm, wm, u1m)
    bn_mont_mul_q(c, rm, wm, u2m)
    bn_from_mont_q(c, u1m, u1)
    bn_from_mont_q(c, u2m, u2)

    mut rx = i64_buf(16); mut ry = i64_buf(16)
    if ecc_shamir_mul(c, u1, u2, qx, qy, rx, ry) == 0 { return 0 }
    bn_mod_reduce(rx, c.qm, 16)
    if bn_cmp(rx, r, 16) == 0 { return 1 }
    return 0
}

pub fn p256_ecdsa_verify(pub65: u8_buf, msg: u8_buf, msg_len: int, sig64: u8_buf) -> int {
    mut digest = u8_buf(32)
    if sha256_bytes(msg, 0, msg_len, digest, 0) != 32 { return 0 }
    let ok = p256_ecdsa_verify_digest(pub65, digest, 32, sig64)
    buf_fill(digest, 0)
    return ok
}

// ---------------- DER ECDSA Signature & SPKI / PKCS#8 Encoders ----------------

fn p256_write_der_uint(src: u8_buf, off: int, n: int, mut out: u8_buf, dst: int) -> int {
    mut s = 0
    while s < n - 1 && (src[off + s] & 255) == 0 { s += 1 }
    let need_zero = ((src[off + s] & 128) != 0)
    mut dlen = n - s
    if need_zero { dlen += 1 }
    out[dst] = 2
    out[dst + 1] = dlen
    mut p = dst + 2
    if need_zero { out[p] = 0; p += 1 }
    buf_copy(out, p, src, off + s, n - s)
    return 2 + dlen
}

// Encode 64-byte raw r||s P-256 signature as ASN.1 DER SEQUENCE { INTEGER r, INTEGER s }.
// Returns DER byte length (<= 72).
pub fn p256_sig_to_der(sig64: u8_buf, mut out_der: u8_buf, off: int) -> int {
    if len(sig64) < 64 || off < 0 || off + 72 > len(out_der) { return -22 }
    mut tmp = u8_buf(72)
    let rlen = p256_write_der_uint(sig64, 0, 32, tmp, 0)
    let slen = p256_write_der_uint(sig64, 32, 32, tmp, rlen)
    let body = rlen + slen
    out_der[off] = 48
    out_der[off + 1] = body
    buf_copy(out_der, off + 2, tmp, 0, body)
    return 2 + body
}

// Strict ECDSA P-256 verification rejecting malleable high-S signatures (s > floor(n/2)).
pub fn p256_ecdsa_verify_digest_strict(pub65: u8_buf, digest: u8_buf, dlen: int, sig64: u8_buf) -> int {
    if len(sig64) < 64 { return 0 }
    mut s = i64_buf(16)
    bn_from_be(sig64, 32, 32, s, 16)
    mut half_n = i64_buf(16)
    p256_half_n(half_n)
    if bn_cmp(s, half_n, 16) > 0 { return 0 }
    return p256_ecdsa_verify_digest(pub65, digest, dlen, sig64)
}

// Decode ASN.1 DER ECDSA signature strictly (canonical minimal positive INTEGERs, no long-form/trailing bytes).
// Returns 64 on success, -1 on error.
pub fn p256_sig_from_der(der: u8_buf, off: int, n: int, mut sig64: u8_buf) -> int {
    if n < 8 || off < 0 || off + n > len(der) || len(sig64) < 64 { return -1 }
    if (der[off] & 255) != 48 { return -1 }
    let seq_len = der[off + 1] & 255
    if (seq_len & 128) != 0 || 2 + seq_len != n { return -1 }
    mut p = off + 2
    let end_p = off + n

    if p + 2 > end_p || (der[p] & 255) != 2 { return -1 }
    mut rlen = der[p + 1] & 255
    if (rlen & 128) != 0 || rlen == 0 { return -1 }
    p += 2
    if p + rlen > end_p { return -1 }
    let r_b0 = der[p] & 255
    if (r_b0 & 128) != 0 { return -1 } // reject negative INTEGER
    if rlen > 1 && r_b0 == 0 && (der[p + 1] & 128) == 0 { return -1 } // reject non-minimal leading 0x00
    mut roff = p
    p += rlen
    if rlen == 33 && r_b0 == 0 { roff += 1; rlen -= 1 }
    if rlen > 32 { return -1 }

    if p + 2 > end_p || (der[p] & 255) != 2 { return -1 }
    mut slen = der[p + 1] & 255
    if (slen & 128) != 0 || slen == 0 { return -1 }
    p += 2
    if p + slen != end_p { return -1 }
    let s_b0 = der[p] & 255
    if (s_b0 & 128) != 0 { return -1 } // reject negative INTEGER
    if slen > 1 && s_b0 == 0 && (der[p + 1] & 128) == 0 { return -1 } // reject non-minimal leading 0x00
    mut soff = p
    if slen == 33 && s_b0 == 0 { soff += 1; slen -= 1 }
    if slen > 32 { return -1 }

    buf_fill(sig64, 0)
    buf_copy(sig64, 32 - rlen, der, roff, rlen)
    buf_copy(sig64, 64 - slen, der, soff, slen)
    return 64
}

// Encode P-256 SubjectPublicKeyInfo (DER, fixed 91 bytes): id-ecPublicKey + prime256v1 + BIT STRING pub65.
pub fn spki_encode_p256_der(pub65: u8_buf, mut out: u8_buf, off: int) -> int {
    if len(pub65) < 65 || off < 0 || off + 91 > len(out) { return -22 }
    // Fixed 26-byte prefix: 30 59 30 13 06 07 2a 86 48 ce 3d 02 01 06 08 2a 86 48 ce 3d 03 01 07 03 42 00
    let p = off
    out[p] = 48; out[p + 1] = 89
    out[p + 2] = 48; out[p + 3] = 19
    out[p + 4] = 6; out[p + 5] = 7
    out[p + 6] = 42; out[p + 7] = 134; out[p + 8] = 72; out[p + 9] = 206; out[p + 10] = 61; out[p + 11] = 2; out[p + 12] = 1
    out[p + 13] = 6; out[p + 14] = 8
    out[p + 15] = 42; out[p + 16] = 134; out[p + 17] = 72; out[p + 18] = 206; out[p + 19] = 61; out[p + 20] = 3; out[p + 21] = 1; out[p + 22] = 7
    out[p + 23] = 3; out[p + 24] = 66; out[p + 25] = 0
    buf_copy(out, p + 26, pub65, 0, 65)
    return 91
}

pub fn spki_encode_p256_pem(pub65: u8_buf) -> str {
    mut der = u8_buf(91)
    if spki_encode_p256_der(pub65, der, 0) != 91 { return "" }
    return pem_encode("PUBLIC KEY", der, 0, 91)
}

// Encode P-256 PKCS#8 PrivateKeyInfo PEM (RFC 5958 wrapping SEC 1 ECPrivateKey with curve & public key).
pub fn pkcs8_encode_p256_pem(priv32: u8_buf, pub65: u8_buf) -> str {
    if len(priv32) < 32 || len(pub65) < 65 { return "" }
    // SEC 1 ECPrivateKey (121 bytes? 1+1 + 3 + 34 + 2+10 + 4+68 = 123? Let's compute dynamically!)
    mut der = u8_buf(160)
    // Inner ECPrivateKey body:
    //   INTEGER 1 (3B): 02 01 01
    //   OCTET STRING priv32 (34B): 04 20 <32>
    //   [1] BIT STRING pub65 (70B): a1 44 03 42 00 <65>
    //   total = 107 bytes -> outer 30 6b (109 bytes)
    // AlgorithmIdentifier (21B): 30 13 06 07 2a 86 48 ce 3d 02 01 06 08 2a 86 48 ce 3d 03 01 07
    // OCTET STRING wrap (111B): 04 6d <109>
    // PKCS#8 PrivateKeyInfo body = 3 (ver) + 21 (alg) + 111 (key) = 135 bytes -> 30 81 87 (138 bytes total)
    mut p = 0
    der[p] = 48; der[p + 1] = 129; der[p + 2] = 135; p += 3
    der[p] = 2; der[p + 1] = 1; der[p + 2] = 0; p += 3
    // AlgorithmIdentifier
    der[p] = 48; der[p + 1] = 19
    der[p + 2] = 6; der[p + 3] = 7
    der[p + 4] = 42; der[p + 5] = 134; der[p + 6] = 72; der[p + 7] = 206; der[p + 8] = 61; der[p + 9] = 2; der[p + 10] = 1
    der[p + 11] = 6; der[p + 12] = 8
    der[p + 13] = 42; der[p + 14] = 134; der[p + 15] = 72; der[p + 16] = 206; der[p + 17] = 61; der[p + 18] = 3; der[p + 19] = 1; der[p + 20] = 7
    p += 21
    // OCTET STRING wrapping ECPrivateKey
    der[p] = 4; der[p + 1] = 109; p += 2
    der[p] = 48; der[p + 1] = 107; p += 2
    der[p] = 2; der[p + 2] = 1; der[p + 1] = 1; p += 3
    der[p] = 4; der[p + 1] = 32; p += 2
    buf_copy(der, p, priv32, 0, 32); p += 32
    der[p] = 161; der[p + 1] = 68; der[p + 2] = 3; der[p + 3] = 66; der[p + 4] = 0; p += 5
    buf_copy(der, p, pub65, 0, 65); p += 65
    let s = pem_encode("PRIVATE KEY", der, 0, p)
    buf_fill(der, 0)
    return s
}
