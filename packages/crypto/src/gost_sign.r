// GOST R 34.10-2012 (256-bit & 512-bit, RFC 7091), VKO-256 (RFC 7836), RFC 9215 SPKI/PKCS#8
// Curve 256: CryptoPro-A / id-tc26-gost-3410-12-256-paramSetB (RFC 7091 sec 7.1)
// Curve 512: id-tc26-gost-3410-12-512-paramSetA (RFC 7836 App A.1)
// Public key format: X_le || Y_le (64B / 128B). Signature format (RFC 9215): s_be || r_be (64B / 128B).

fn gost256_curve() -> EccCurve {
    mut pm = i64_buf(16)
    pm[0] = 1073; pm[1] = 0; pm[2] = 0; pm[3] = 0; pm[4] = 0; pm[5] = 0; pm[6] = 0; pm[7] = 0
    pm[8] = 0; pm[9] = 0; pm[10] = 0; pm[11] = 0; pm[12] = 0; pm[13] = 0; pm[14] = 0; pm[15] = 32768
    mut pr2 = i64_buf(16)
    pr2[0] = 17796; pr2[1] = 70; pr2[2] = 0; pr2[3] = 0; pr2[4] = 0; pr2[5] = 0; pr2[6] = 0; pr2[7] = 0
    pr2[8] = 0; pr2[9] = 0; pr2[10] = 0; pr2[11] = 0; pr2[12] = 0; pr2[13] = 0; pr2[14] = 0; pr2[15] = 0
    mut pone = i64_buf(16)
    pone[0] = 64463; pone[1] = 65535; pone[2] = 65535; pone[3] = 65535; pone[4] = 65535; pone[5] = 65535; pone[6] = 65535; pone[7] = 65535
    pone[8] = 65535; pone[9] = 65535; pone[10] = 65535; pone[11] = 65535; pone[12] = 65535; pone[13] = 65535; pone[14] = 65535; pone[15] = 32767
    mut qm = i64_buf(16)
    qm[0] = 62899; qm[1] = 15052; qm[2] = 64537; qm[3] = 50588; qm[4] = 24916; qm[5] = 37527; qm[6] = 35352; qm[7] = 20734
    qm[8] = 1; qm[9] = 0; qm[10] = 0; qm[11] = 0; qm[12] = 0; qm[13] = 0; qm[14] = 0; qm[15] = 32768
    mut qr2 = i64_buf(16)
    qr2[0] = 62093; qr2[1] = 30711; qr2[2] = 54342; qr2[3] = 60590; qr2[4] = 50517; qr2[5] = 29638; qr2[6] = 63660; qr2[7] = 19185
    qr2[8] = 53610; qr2[9] = 51258; qr2[10] = 35589; qr2[11] = 49371; qr2[12] = 4394; qr2[13] = 20539; qr2[14] = 40539; qr2[15] = 28276
    mut qone = i64_buf(16)
    qone[0] = 2637; qone[1] = 50483; qone[2] = 998; qone[3] = 14947; qone[4] = 40619; qone[5] = 28008; qone[6] = 30183; qone[7] = 44801
    qone[8] = 65534; qone[9] = 65535; qone[10] = 65535; qone[11] = 65535; qone[12] = 65535; qone[13] = 65535; qone[14] = 65535; qone[15] = 32767
    mut am = i64_buf(16)
    am[0] = 51587; am[1] = 65535; am[2] = 65535; am[3] = 65535; am[4] = 65535; am[5] = 65535; am[6] = 65535; am[7] = 65535
    am[8] = 65535; am[9] = 65535; am[10] = 65535; am[11] = 65535; am[12] = 65535; am[13] = 65535; am[14] = 65535; am[15] = 32767
    mut bm = i64_buf(16)
    bm[0] = 38186; bm[1] = 9123; bm[2] = 49059; bm[3] = 32891; bm[4] = 9538; bm[5] = 21530; bm[6] = 27060; bm[7] = 68
    bm[8] = 26285; bm[9] = 10028; bm[10] = 6846; bm[11] = 8249; bm[12] = 54702; bm[13] = 5916; bm[14] = 38970; bm[15] = 22751
    mut gxm = i64_buf(16)
    gxm[0] = 62317; gxm[1] = 65535; gxm[2] = 65535; gxm[3] = 65535; gxm[4] = 65535; gxm[5] = 65535; gxm[6] = 65535; gxm[7] = 65535
    gxm[8] = 65535; gxm[9] = 65535; gxm[10] = 65535; gxm[11] = 65535; gxm[12] = 65535; gxm[13] = 65535; gxm[14] = 65535; gxm[15] = 32767
    mut gym = i64_buf(16)
    gym[0] = 9717; gym[1] = 18193; gym[2] = 23130; gym[3] = 39668; gym[4] = 63918; gym[5] = 63131; gym[6] = 2314; gym[7] = 31973
    gym[8] = 56806; gym[9] = 58550; gym[10] = 31331; gym[11] = 26465; gym[12] = 55972; gym[13] = 19107; gym[14] = 27445; gym[15] = 1014
    return EccCurve { n: 16, pm: pm, pr2: pr2, pone: pone, p0_inv: 11055, qm: qm, qr2: qr2, qone: qone, q0_inv: 16005, a_m: am, b_m: bm, gx_m: gxm, gy_m: gym, w: ecc_work(16) }
}

fn gost512_curve() -> EccCurve {
    mut pm = i64_buf(32)
    pm[0] = 64967; pm[1] = 65535; pm[2] = 65535; pm[3] = 65535; pm[4] = 65535; pm[5] = 65535; pm[6] = 65535; pm[7] = 65535
    pm[8] = 65535; pm[9] = 65535; pm[10] = 65535; pm[11] = 65535; pm[12] = 65535; pm[13] = 65535; pm[14] = 65535; pm[15] = 65535
    pm[16] = 65535; pm[17] = 65535; pm[18] = 65535; pm[19] = 65535; pm[20] = 65535; pm[21] = 65535; pm[22] = 65535; pm[23] = 65535
    pm[24] = 65535; pm[25] = 65535; pm[26] = 65535; pm[27] = 65535; pm[28] = 65535; pm[29] = 65535; pm[30] = 65535; pm[31] = 65535
    mut pr2 = i64_buf(32)
    pr2[0] = 61617; pr2[1] = 4; pr2[2] = 0; pr2[3] = 0; pr2[4] = 0; pr2[5] = 0; pr2[6] = 0; pr2[7] = 0
    pr2[8] = 0; pr2[9] = 0; pr2[10] = 0; pr2[11] = 0; pr2[12] = 0; pr2[13] = 0; pr2[14] = 0; pr2[15] = 0
    pr2[16] = 0; pr2[17] = 0; pr2[18] = 0; pr2[19] = 0; pr2[20] = 0; pr2[21] = 0; pr2[22] = 0; pr2[23] = 0
    pr2[24] = 0; pr2[25] = 0; pr2[26] = 0; pr2[27] = 0; pr2[28] = 0; pr2[29] = 0; pr2[30] = 0; pr2[31] = 0
    mut pone = i64_buf(32)
    pone[0] = 569; pone[1] = 0; pone[2] = 0; pone[3] = 0; pone[4] = 0; pone[5] = 0; pone[6] = 0; pone[7] = 0
    pone[8] = 0; pone[9] = 0; pone[10] = 0; pone[11] = 0; pone[12] = 0; pone[13] = 0; pone[14] = 0; pone[15] = 0
    pone[16] = 0; pone[17] = 0; pone[18] = 0; pone[19] = 0; pone[20] = 0; pone[21] = 0; pone[22] = 0; pone[23] = 0
    pone[24] = 0; pone[25] = 0; pone[26] = 0; pone[27] = 0; pone[28] = 0; pone[29] = 0; pone[30] = 0; pone[31] = 0
    mut qm = i64_buf(32)
    qm[0] = 45685; qm[1] = 7952; qm[2] = 45377; qm[3] = 51917; qm[4] = 47197; qm[5] = 64210; qm[6] = 14507; qm[7] = 39755
    qm[8] = 24672; qm[9] = 19973; qm[10] = 11149; qm[11] = 28658; qm[12] = 35089; qm[13] = 62605; qm[14] = 38194; qm[15] = 10214
    qm[16] = 65535; qm[17] = 65535; qm[18] = 65535; qm[19] = 65535; qm[20] = 65535; qm[21] = 65535; qm[22] = 65535; qm[23] = 65535
    qm[24] = 65535; qm[25] = 65535; qm[26] = 65535; qm[27] = 65535; qm[28] = 65535; qm[29] = 65535; qm[30] = 65535; qm[31] = 65535
    mut qr2 = i64_buf(32)
    qr2[0] = 59769; qr2[1] = 8454; qr2[2] = 30137; qr2[3] = 21607; qr2[4] = 4326; qr2[5] = 171; qr2[6] = 54072; qr2[7] = 46428
    qr2[8] = 48071; qr2[9] = 59854; qr2[10] = 35623; qr2[11] = 32944; qr2[12] = 64646; qr2[13] = 47846; qr2[14] = 30370; qr2[15] = 41067
    qr2[16] = 38255; qr2[17] = 58242; qr2[18] = 13689; qr2[19] = 51011; qr2[20] = 25885; qr2[21] = 55217; qr2[22] = 48733; qr2[23] = 47800
    qr2[24] = 13076; qr2[25] = 55533; qr2[26] = 35833; qr2[27] = 60930; qr2[28] = 54979; qr2[29] = 3051; qr2[30] = 59072; qr2[31] = 46698
    mut qone = i64_buf(32)
    qone[0] = 19851; qone[1] = 57583; qone[2] = 20158; qone[3] = 13618; qone[4] = 18338; qone[5] = 1325; qone[6] = 51028; qone[7] = 25780
    qone[8] = 40863; qone[9] = 45562; qone[10] = 54386; qone[11] = 36877; qone[12] = 30446; qone[13] = 2930; qone[14] = 27341; qone[15] = 55321
    qone[16] = 0; qone[17] = 0; qone[18] = 0; qone[19] = 0; qone[20] = 0; qone[21] = 0; qone[22] = 0; qone[23] = 0
    qone[24] = 0; qone[25] = 0; qone[26] = 0; qone[27] = 0; qone[28] = 0; qone[29] = 0; qone[30] = 0; qone[31] = 0
    mut am = i64_buf(32)
    am[0] = 63260; am[1] = 65535; am[2] = 65535; am[3] = 65535; am[4] = 65535; am[5] = 65535; am[6] = 65535; am[7] = 65535
    am[8] = 65535; am[9] = 65535; am[10] = 65535; am[11] = 65535; am[12] = 65535; am[13] = 65535; am[14] = 65535; am[15] = 65535
    am[16] = 65535; am[17] = 65535; am[18] = 65535; am[19] = 65535; am[20] = 65535; am[21] = 65535; am[22] = 65535; am[23] = 65535
    am[24] = 65535; am[25] = 65535; am[26] = 65535; am[27] = 65535; am[28] = 65535; am[29] = 65535; am[30] = 65535; am[31] = 65535
    mut bm = i64_buf(32)
    bm[0] = 41341; bm[1] = 1768; bm[2] = 7041; bm[3] = 15914; bm[4] = 42827; bm[5] = 25756; bm[6] = 19008; bm[7] = 15977
    bm[8] = 64607; bm[9] = 30155; bm[10] = 60773; bm[11] = 31957; bm[12] = 34627; bm[13] = 14396; bm[14] = 29228; bm[15] = 34020
    bm[16] = 46222; bm[17] = 28237; bm[18] = 2158; bm[19] = 38183; bm[20] = 13494; bm[21] = 34245; bm[22] = 16346; bm[23] = 11595
    bm[24] = 36351; bm[25] = 40200; bm[26] = 54134; bm[27] = 40237; bm[28] = 49891; bm[29] = 63047; bm[30] = 41157; bm[31] = 22500
    mut gxm = i64_buf(32)
    gxm[0] = 1707; gxm[1] = 0; gxm[2] = 0; gxm[3] = 0; gxm[4] = 0; gxm[5] = 0; gxm[6] = 0; gxm[7] = 0
    gxm[8] = 0; gxm[9] = 0; gxm[10] = 0; gxm[11] = 0; gxm[12] = 0; gxm[13] = 0; gxm[14] = 0; gxm[15] = 0
    gxm[16] = 0; gxm[17] = 0; gxm[18] = 0; gxm[19] = 0; gxm[20] = 0; gxm[21] = 0; gxm[22] = 0; gxm[23] = 0
    gxm[24] = 0; gxm[25] = 0; gxm[26] = 0; gxm[27] = 0; gxm[28] = 0; gxm[29] = 0; gxm[30] = 0; gxm[31] = 0
    mut gym = i64_buf(32)
    gym[0] = 36968; gym[1] = 29386; gym[2] = 17641; gym[3] = 61679; gym[4] = 10025; gym[5] = 43503; gym[6] = 25302; gym[7] = 56093
    gym[8] = 32765; gym[9] = 40828; gym[10] = 42204; gym[11] = 39693; gym[12] = 3177; gym[13] = 26058; gym[14] = 7423; gym[15] = 55356
    gym[16] = 60488; gym[17] = 18350; gym[18] = 30746; gym[19] = 40032; gym[20] = 49410; gym[21] = 25894; gym[22] = 33851; gym[23] = 44845
    gym[24] = 53504; gym[25] = 3431; gym[26] = 31453; gym[27] = 13105; gym[28] = 37884; gym[29] = 19992; gym[30] = 7096; gym[31] = 5497
    return EccCurve { n: 32, pm: pm, pr2: pr2, pone: pone, p0_inv: 19465, qm: qm, qr2: qr2, qone: qone, q0_inv: 61987, a_m: am, b_m: bm, gx_m: gxm, gy_m: gym, w: ecc_work(32) }
}

fn gost_check_scalar(mut c: EccCurve, s: i64_buf) -> int {
    if bn_is_zero(s, c.n) != 0 { return 0 }
    if bn_cmp(s, c.qm, c.n) >= 0 { return 0 }
    return 1
}

fn gost_det_k(mut c: EccCurve, priv: u8_buf, digest: u8_buf, bits: int, mut k_out: i64_buf) -> int {
    let blen = bits / 8
    mut seed = u8_buf(blen * 2 + 1)
    buf_copy(seed, 0, priv, 0, blen)
    buf_copy(seed, blen, digest, 0, blen)
    mut cand = u8_buf(blen)
    mut ctr = 0
    while ctr < 64 {
        seed[blen * 2] = ctr & 255
        if bits == 256 {
            hmac_streebog256_bytes(priv, 0, blen, seed, 0, blen * 2 + 1, cand)
        } else {
            hmac_streebog512_bytes(priv, 0, blen, seed, 0, blen * 2 + 1, cand)
        }
        bn_from_le(cand, 0, blen, k_out, c.n)
        bn_mod_reduce(k_out, c.qm, c.n)
        if gost_check_scalar(c, k_out) != 0 {
            buf_fill(seed, 0); buf_fill(cand, 0)
            return 1
        }
        ctr += 1
    }
    buf_fill(seed, 0); buf_fill(cand, 0)
    return 0
}

fn gost_public_key_impl(mut c: EccCurve, priv: u8_buf, blen: int, mut out_pub: u8_buf) -> int {
    if len(priv) < blen || len(out_pub) < blen * 2 { return -22 }
    mut d = i64_buf(c.n)
    bn_from_be(priv, 0, blen, d, c.n)
    if gost_check_scalar(c, d) == 0 { bn_zero(d, c.n); return -22 }
    mut qx = i64_buf(c.n); mut qy = i64_buf(c.n)
    let ok = ecc_scalarmult_mont(c, d, c.gx_m, c.gy_m, qx, qy)
    bn_zero(d, c.n)
    if ok == 0 { return -5 }
    bn_to_le(qx, c.n, out_pub, 0)
    bn_to_le(qy, c.n, out_pub, blen)
    return blen * 2
}

fn gost_sign_core(mut c: EccCurve, d: i64_buf, e: i64_buf, k: i64_buf, blen: int, mut sig: u8_buf) -> int {
    let n = c.n
    mut cx = i64_buf(n); mut cy = i64_buf(n)
    if ecc_scalarmult_mont(c, k, c.gx_m, c.gy_m, cx, cy) == 0 { return -5 }
    bn_mod_reduce(cx, c.qm, n)
    if bn_is_zero(cx, n) != 0 { return -5 }
    // s = (r * d + k * e) mod q
    mut rm = i64_buf(n); mut dm = i64_buf(n); mut km = i64_buf(n); mut em = i64_buf(n)
    mut rdm = i64_buf(n); mut kem = i64_buf(n); mut sm = i64_buf(n); mut s = i64_buf(n)
    bn_to_mont_q(c, cx, rm)
    bn_to_mont_q(c, d, dm)
    bn_to_mont_q(c, k, km)
    bn_to_mont_q(c, e, em)
    bn_mont_mul_q(c, rm, dm, rdm)
    bn_mont_mul_q(c, km, em, kem)
    bn_mod_add(c, c.qm, rdm, kem, sm, n)
    bn_from_mont_q(c, sm, s)
    bn_zero(dm, n); bn_zero(km, n); bn_zero(rdm, n); bn_zero(kem, n); bn_zero(sm, n)
    if bn_is_zero(s, n) != 0 { return -5 }
    // RFC 9215: sig = s_be || r_be
    bn_to_be(s, n, sig, 0)
    bn_to_be(cx, n, sig, blen)
    bn_zero(s, n)
    return blen * 2
}

fn gost_sign_digest_impl(mut c: EccCurve, priv: u8_buf, digest: u8_buf, bits: int, mut sig: u8_buf) -> int {
    let blen = bits / 8
    if len(priv) < blen || len(digest) < blen || len(sig) < blen * 2 { return -22 }
    mut d = i64_buf(c.n)
    bn_from_be(priv, 0, blen, d, c.n)
    if gost_check_scalar(c, d) == 0 { bn_zero(d, c.n); return -22 }
    mut e = i64_buf(c.n)
    bn_from_le(digest, 0, blen, e, c.n)
    bn_mod_reduce(e, c.qm, c.n)
    if bn_is_zero(e, c.n) != 0 { e[0] = 1 }
    mut k = i64_buf(c.n)
    if gost_det_k(c, priv, digest, bits, k) == 0 { bn_zero(d, c.n); return -5 }
    let r = gost_sign_core(c, d, e, k, blen, sig)
    bn_zero(d, c.n); bn_zero(k, c.n)
    return r
}

fn gost_verify_digest_impl(mut c: EccCurve, pub_le: u8_buf, digest: u8_buf, blen: int, sig: u8_buf) -> int {
    let n = c.n
    if len(pub_le) < blen * 2 || len(digest) < blen || len(sig) < blen * 2 { return 0 }
    mut qx = i64_buf(n); mut qy = i64_buf(n)
    bn_from_le(pub_le, 0, blen, qx, n)
    bn_from_le(pub_le, blen, blen, qy, n)
    if ecc_point_on_curve(c, qx, qy) == 0 { return 0 }

    mut s = i64_buf(n); mut r = i64_buf(n)
    bn_from_be(sig, 0, blen, s, n)
    bn_from_be(sig, blen, blen, r, n)
    if gost_check_scalar(c, r) == 0 || gost_check_scalar(c, s) == 0 { return 0 }

    mut e = i64_buf(n)
    bn_from_le(digest, 0, blen, e, n)
    bn_mod_reduce(e, c.qm, n)
    if bn_is_zero(e, n) != 0 { e[0] = 1 }

    // v = e^-1 mod q, z1 = s*v mod q, z2 = -r*v mod q
    mut v = i64_buf(n); mut vm = i64_buf(n); mut sm = i64_buf(n); mut rm = i64_buf(n)
    mut z1m = i64_buf(n); mut z2m = i64_buf(n); mut z1 = i64_buf(n); mut z2 = i64_buf(n)
    bn_mod_inv_q(c, e, v)
    bn_to_mont_q(c, v, vm)
    bn_to_mont_q(c, s, sm)
    bn_to_mont_q(c, r, rm)
    bn_mont_mul_q(c, sm, vm, z1m)
    bn_from_mont_q(c, z1m, z1)
    bn_mont_mul_q(c, rm, vm, z2m)
    bn_from_mont_q(c, z2m, z2)
    if bn_is_zero(z2, n) == 0 {
        bn_sub_raw(c.qm, z2, z2, n)
    }

    mut cx = i64_buf(n); mut cy = i64_buf(n)
    if ecc_shamir_mul(c, z1, z2, qx, qy, cx, cy) == 0 { return 0 }
    bn_mod_reduce(cx, c.qm, n)
    if bn_cmp(cx, r, n) == 0 { return 1 }
    return 0
}

// --- Public GOST R 34.10-2012 (256-bit) API ---

pub fn gost3410_256_public_key(priv32: u8_buf, mut out64: u8_buf) -> int {
    return gost_public_key_impl(gost256_curve(), priv32, 32, out64)
}

pub fn gost3410_256_sign_digest(priv32: u8_buf, digest32: u8_buf, mut sig64: u8_buf) -> int {
    return gost_sign_digest_impl(gost256_curve(), priv32, digest32, 256, sig64)
}

pub fn gost3410_256_sign(priv32: u8_buf, msg: u8_buf, msg_len: int, mut sig64: u8_buf) -> int {
    mut d = u8_buf(32)
    if streebog256_bytes(msg, 0, msg_len, d, 0) != 32 { return -1 }
    let r = gost3410_256_sign_digest(priv32, d, sig64)
    buf_fill(d, 0)
    return r
}

pub fn gost3410_256_verify_digest(pub64: u8_buf, digest32: u8_buf, sig64: u8_buf) -> int {
    return gost_verify_digest_impl(gost256_curve(), pub64, digest32, 32, sig64)
}

pub fn gost3410_256_verify(pub64: u8_buf, msg: u8_buf, msg_len: int, sig64: u8_buf) -> int {
    mut d = u8_buf(32)
    if streebog256_bytes(msg, 0, msg_len, d, 0) != 32 { return 0 }
    let ok = gost3410_256_verify_digest(pub64, d, sig64)
    buf_fill(d, 0)
    return ok
}

// --- Public GOST R 34.10-2012 (512-bit) API ---

pub fn gost3410_512_public_key(priv64: u8_buf, mut out128: u8_buf) -> int {
    return gost_public_key_impl(gost512_curve(), priv64, 64, out128)
}

pub fn gost3410_512_sign_digest(priv64: u8_buf, digest64: u8_buf, mut sig128: u8_buf) -> int {
    return gost_sign_digest_impl(gost512_curve(), priv64, digest64, 512, sig128)
}

pub fn gost3410_512_sign(priv64: u8_buf, msg: u8_buf, msg_len: int, mut sig128: u8_buf) -> int {
    mut d = u8_buf(64)
    if streebog512_bytes(msg, 0, msg_len, d, 0) != 64 { return -1 }
    let r = gost3410_512_sign_digest(priv64, d, sig128)
    buf_fill(d, 0)
    return r
}

pub fn gost3410_512_verify_digest(pub128: u8_buf, digest64: u8_buf, sig128: u8_buf) -> int {
    return gost_verify_digest_impl(gost512_curve(), pub128, digest64, 64, sig128)
}

pub fn gost3410_512_verify(pub128: u8_buf, msg: u8_buf, msg_len: int, sig128: u8_buf) -> int {
    mut d = u8_buf(64)
    if streebog512_bytes(msg, 0, msg_len, d, 0) != 64 { return 0 }
    let ok = gost3410_512_verify_digest(pub128, d, sig128)
    buf_fill(d, 0)
    return ok
}

// --- RFC 7836 section 4.3.1: VKO_GOSTR3410_2012_256 ---
// KEK_VKO(d, Q_peer, UKM) = Streebog-256(((UKM * d) mod q * Q_peer).x_le || .y_le)
pub fn gost_vko_256(priv32: u8_buf, peer_pub64: u8_buf, ukm: u8_buf, ukm_len: int, mut out32: u8_buf) -> int {
    if len(priv32) < 32 || len(peer_pub64) < 64 || ukm_len <= 0 || ukm_len > 32 || ukm_len > len(ukm) || len(out32) < 32 {
        return -22
    }
    mut c = gost256_curve()
    mut d = i64_buf(16)
    bn_from_be(priv32, 0, 32, d, 16)
    if gost_check_scalar(c, d) == 0 { bn_zero(d, 16); return -22 }

    mut u = i64_buf(16)
    bn_from_le(ukm, 0, ukm_len, u, 16)
    bn_mod_reduce(u, c.qm, 16)
    if bn_is_zero(u, 16) != 0 { u[0] = 1 }

    mut px = i64_buf(16); mut py = i64_buf(16)
    bn_from_le(peer_pub64, 0, 32, px, 16)
    bn_from_le(peer_pub64, 32, 32, py, 16)
    if ecc_point_on_curve(c, px, py) == 0 { bn_zero(d, 16); bn_zero(u, 16); return -5 }

    mut dm = i64_buf(16); mut um = i64_buf(16); mut sm = i64_buf(16); mut s = i64_buf(16)
    bn_to_mont_q(c, d, dm)
    bn_to_mont_q(c, u, um)
    bn_zero(d, 16); bn_zero(u, 16)
    bn_mont_mul_q(c, dm, um, sm)
    bn_zero(dm, 16); bn_zero(um, 16)
    bn_from_mont_q(c, sm, s)
    bn_zero(sm, 16)
    if bn_is_zero(s, 16) != 0 { return -5 }

    mut pxm = i64_buf(16); mut pym = i64_buf(16)
    mut kx = i64_buf(16); mut ky = i64_buf(16)
    bn_to_mont_p(c, px, pxm)
    bn_to_mont_p(c, py, pym)
    let ok = ecc_scalarmult_mont(c, s, pxm, pym, kx, ky)
    bn_zero(s, 16)
    if ok == 0 { bn_zero(kx, 16); bn_zero(ky, 16); return -5 }

    mut pt64 = u8_buf(64)
    bn_to_le(kx, 16, pt64, 0)
    bn_to_le(ky, 16, pt64, 32)
    bn_zero(kx, 16); bn_zero(ky, 16)
    let r = streebog256_bytes(pt64, 0, 64, out32, 0)
    buf_fill(pt64, 0)
    return r
}

// --- RFC 9215 SPKI & PKCS#8 Encoders for GOST R 34.10-2012 (256-bit, paramSetB) ---

// SubjectPublicKeyInfo: AlgorithmIdentifier(1.2.643.7.1.1.1.1, {1.2.643.7.1.2.1.1.2, 1.2.643.7.1.1.2.2}) + BIT STRING(OCTET STRING(64))
// Fixed length = 106 bytes.
pub fn spki_encode_gost256_der(pub64: u8_buf, mut out: u8_buf, off: int) -> int {
    if len(pub64) < 64 || off < 0 || off > len(out) || len(out) - off < 106 { return -22 }
    mut p = off
    // Outer SEQUENCE (35 + 69 = 104 bytes)
    out[p] = 48; out[p + 1] = 104; p += 2
    // AlgorithmIdentifier SEQUENCE (35 bytes): 10 + 2 + 11 + 10 = 33 -> 35 total
    out[p] = 48; out[p + 1] = 33; p += 2
    // OID 1.2.643.7.1.1.1.1 (10B)
    out[p] = 6; out[p + 1] = 8; out[p + 2] = 42; out[p + 3] = 133; out[p + 4] = 3
    out[p + 5] = 7; out[p + 6] = 1; out[p + 7] = 1; out[p + 8] = 1; out[p + 9] = 1; p += 10
    // Params SEQUENCE (21B): paramSet-256B (11B) + streebog-256 (10B)
    out[p] = 48; out[p + 1] = 21; p += 2
    out[p] = 6; out[p + 1] = 9; out[p + 2] = 42; out[p + 3] = 133; out[p + 4] = 3
    out[p + 5] = 7; out[p + 6] = 1; out[p + 7] = 2; out[p + 8] = 1; out[p + 9] = 1; out[p + 10] = 2; p += 11
    out[p] = 6; out[p + 1] = 8; out[p + 2] = 42; out[p + 3] = 133; out[p + 4] = 3
    out[p + 5] = 7; out[p + 6] = 1; out[p + 7] = 1; out[p + 8] = 2; out[p + 9] = 2; p += 10
    // BIT STRING (67B content: 0x00 + OCTET STRING(64) = 66B + 1)
    out[p] = 3; out[p + 1] = 67; out[p + 2] = 0; p += 3
    out[p] = 4; out[p + 1] = 64; p += 2
    buf_copy(out, p, pub64, 0, 64)
    return 106
}

pub fn spki_encode_gost256_pem(pub64: u8_buf) -> str {
    mut der = u8_buf(106)
    if spki_encode_gost256_der(pub64, der, 0) != 106 { return "" }
    return pem_encode("PUBLIC KEY", der, 0, 106)
}

// PKCS#8 PrivateKeyInfo PEM for GOST R 34.10-2012 (256-bit, paramSetB)
pub fn pkcs8_encode_gost256_pem(priv32: u8_buf) -> str {
    if len(priv32) < 32 { return "" }
    // PrivateKeyInfo: version(3) + AlgId(35) + OCTET STRING(OCTET STRING(32)) (36) = 74 -> 30 4a (76B)
    mut der = u8_buf(80)
    mut p = 0
    der[p] = 48; der[p + 1] = 74; p += 2
    der[p] = 2; der[p + 1] = 1; der[p + 2] = 0; p += 3
    der[p] = 48; der[p + 1] = 33; p += 2
    der[p] = 6; der[p + 1] = 8; der[p + 2] = 42; der[p + 3] = 133; der[p + 4] = 3
    der[p + 5] = 7; der[p + 6] = 1; der[p + 7] = 1; der[p + 8] = 1; der[p + 9] = 1; p += 10
    der[p] = 48; der[p + 1] = 21; p += 2
    der[p] = 6; der[p + 1] = 9; der[p + 2] = 42; der[p + 3] = 133; der[p + 4] = 3
    der[p + 5] = 7; der[p + 6] = 1; der[p + 7] = 2; der[p + 8] = 1; der[p + 9] = 1; der[p + 10] = 2; p += 11
    der[p] = 6; der[p + 1] = 8; der[p + 2] = 42; der[p + 3] = 133; der[p + 4] = 3
    der[p + 5] = 7; der[p + 6] = 1; der[p + 7] = 1; der[p + 8] = 2; der[p + 9] = 2; p += 10
    der[p] = 4; der[p + 1] = 34; der[p + 2] = 4; der[p + 3] = 32; p += 4
    // Store private key in little-endian per RFC 9215 / OpenSSL gost-engine
    mut i = 0
    while i < 32 {
        der[p + i] = priv32[31 - i] & 255
        i += 1
    }
    p += 32
    let s = pem_encode("PRIVATE KEY", der, 0, p)
    buf_fill(der, 0)
    return s
}
