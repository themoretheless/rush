// RFC 7748 X25519 and RFC 8032 Ed25519 (Pure Rush)
// Field arithmetic over GF(2^255 - 19) using TweetNaCl's 16 signed 16-bit limbs.

fn c255_fe_zero(mut o: i64_buf) {
    mut i = 0
    while i < 16 { o[i] = 0; i += 1 }
    return 0
}

fn c255_fe_one(mut o: i64_buf) {
    c255_fe_zero(o)
    o[0] = 1
    return 0
}

fn c255_fe_copy(mut o: i64_buf, a: i64_buf) {
    mut i = 0
    while i < 16 { o[i] = a[i]; i += 1 }
    return 0
}

fn c255_fe_add(mut o: i64_buf, a: i64_buf, b: i64_buf) {
    mut i = 0
    while i < 16 { o[i] = a[i] + b[i]; i += 1 }
    return 0
}

fn c255_fe_sub(mut o: i64_buf, a: i64_buf, b: i64_buf) {
    mut i = 0
    while i < 16 { o[i] = a[i] - b[i]; i += 1 }
    return 0
}

fn c255_fe_car(mut o: i64_buf) {
    mut i = 0
    while i < 16 {
        o[i] = o[i] + 65536
        let c = o[i] >> 16
        if i < 15 {
            o[i + 1] = o[i + 1] + c - 1
        } else {
            o[0] = o[0] + 38 * (c - 1)
        }
        o[i] = o[i] - (c << 16)
        i += 1
    }
    return 0
}

fn c255_fe_mul_w(mut o: i64_buf, a: i64_buf, b: i64_buf, mut t: i64_buf) {
    mut i = 0
    while i < 31 { t[i] = 0; i += 1 }
    i = 0
    while i < 16 {
        let ai = a[i]
        mut j = 0
        while j < 16 {
            t[i + j] = t[i + j] + ai * b[j]
            j += 1
        }
        i += 1
    }
    i = 0
    while i < 15 {
        t[i] = t[i] + 38 * t[i + 16]
        i += 1
    }
    i = 0
    while i < 16 { o[i] = t[i]; i += 1 }
    c255_fe_car(o)
    c255_fe_car(o)
    return 0
}

fn c255_fe_sq_w(mut o: i64_buf, a: i64_buf, mut t: i64_buf) {
    mut i = 0
    while i < 31 { t[i] = 0; i += 1 }
    i = 0
    while i < 16 {
        let ai = a[i]
        t[i * 2] = t[i * 2] + ai * ai
        let ai2 = ai * 2
        mut j = i + 1
        while j < 16 {
            t[i + j] = t[i + j] + ai2 * a[j]
            j += 1
        }
        i += 1
    }
    i = 0
    while i < 15 {
        t[i] = t[i] + 38 * t[i + 16]
        i += 1
    }
    i = 0
    while i < 16 { o[i] = t[i]; i += 1 }
    c255_fe_car(o)
    c255_fe_car(o)
    return 0
}

fn c255_fe_sqn_w(mut o: i64_buf, a: i64_buf, n: int, mut t: i64_buf) {
    c255_fe_sq_w(o, a, t)
    mut i = 1
    while i < n {
        c255_fe_sq_w(o, o, t)
        i += 1
    }
    return 0
}

fn c255_fe_mul(mut o: i64_buf, a: i64_buf, b: i64_buf) {
    mut t = i64_buf(31)
    return c255_fe_mul_w(o, a, b, t)
}

fn c255_fe_sq(mut o: i64_buf, a: i64_buf) {
    mut t = i64_buf(31)
    return c255_fe_sq_w(o, a, t)
}

fn c255_fe_cswap(mut p: i64_buf, mut q: i64_buf, b: int) {
    let mask = 0 - (b & 1)
    mut i = 0
    while i < 16 {
        let t = mask & (p[i] ^ q[i])
        p[i] = p[i] ^ t
        q[i] = q[i] ^ t
        i += 1
    }
    return 0
}

fn c255_fe_from_bytes(mut o: i64_buf, s: u8_buf, off: int) {
    mut i = 0
    while i < 16 {
        o[i] = (s[off + 2 * i] & 255) + ((s[off + 2 * i + 1] & 255) << 8)
        i += 1
    }
    o[15] = o[15] & 32767
    return 0
}

fn c255_fe_to_bytes(mut o: u8_buf, off: int, n: i64_buf) {
    mut t = i64_buf(16)
    mut m = i64_buf(16)
    c255_fe_copy(t, n)
    c255_fe_car(t)
    c255_fe_car(t)
    c255_fe_car(t)
    mut j = 0
    while j < 2 {
        m[0] = t[0] - 65517 // 0xffed
        mut i = 1
        while i < 15 {
            m[i] = t[i] - 65535 - ((m[i - 1] >> 16) & 1)
            m[i - 1] = m[i - 1] & 65535
            i += 1
        }
        m[15] = t[15] - 32767 - ((m[14] >> 16) & 1)
        let b = (m[15] >> 16) & 1
        m[14] = m[14] & 65535
        c255_fe_cswap(t, m, 1 - b)
        j += 1
    }
    mut i = 0
    while i < 16 {
        o[off + 2 * i] = t[i] & 255
        o[off + 2 * i + 1] = (t[i] >> 8) & 255
        i += 1
    }
    return 0
}

// Addition chain for z^(2^250 - 1) given z1, storing z11 into out_z11 and z_2_250_0 into out_250.
fn c255_fe_chain_250(z1: i64_buf, mut out_z11: i64_buf, mut out_250: i64_buf, mut t31: i64_buf) {
    mut z2 = i64_buf(16); mut z9 = i64_buf(16); mut t0 = i64_buf(16)
    mut z_2_5_0 = i64_buf(16); mut z_2_10_0 = i64_buf(16); mut z_2_20_0 = i64_buf(16); mut z_2_50_0 = i64_buf(16)
    c255_fe_sq_w(z2, z1, t31)
    c255_fe_sqn_w(t0, z2, 2, t31)
    c255_fe_mul_w(z9, t0, z1, t31)
    c255_fe_mul_w(out_z11, z9, z2, t31)
    c255_fe_sq_w(t0, out_z11, t31)
    c255_fe_mul_w(z_2_5_0, t0, z9, t31)
    c255_fe_sqn_w(t0, z_2_5_0, 5, t31)
    c255_fe_mul_w(z_2_10_0, t0, z_2_5_0, t31)
    c255_fe_sqn_w(t0, z_2_10_0, 10, t31)
    c255_fe_mul_w(z_2_20_0, t0, z_2_10_0, t31)
    c255_fe_sqn_w(t0, z_2_20_0, 20, t31)
    c255_fe_mul_w(t0, t0, z_2_20_0, t31)
    c255_fe_sqn_w(t0, t0, 10, t31)
    c255_fe_mul_w(z_2_50_0, t0, z_2_10_0, t31)
    c255_fe_sqn_w(t0, z_2_50_0, 50, t31)
    c255_fe_mul_w(t0, t0, z_2_50_0, t31)
    c255_fe_sqn_w(out_250, t0, 100, t31)
    c255_fe_mul_w(out_250, out_250, t0, t31)
    c255_fe_sqn_w(out_250, out_250, 50, t31)
    c255_fe_mul_w(out_250, out_250, z_2_50_0, t31)
    return 0
}

fn c255_fe_inv(mut o: i64_buf, i_val: i64_buf) {
    mut t31 = i64_buf(31)
    mut z11 = i64_buf(16)
    mut z250 = i64_buf(16)
    c255_fe_chain_250(i_val, z11, z250, t31)
    c255_fe_sqn_w(z250, z250, 5, t31)
    c255_fe_mul_w(o, z250, z11, t31)
    return 0
}

fn c255_fe_pow2523(mut o: i64_buf, i_val: i64_buf) {
    mut t31 = i64_buf(31)
    mut z11 = i64_buf(16)
    mut z250 = i64_buf(16)
    c255_fe_chain_250(i_val, z11, z250, t31)
    c255_fe_sqn_w(z250, z250, 2, t31)
    c255_fe_mul_w(o, z250, i_val, t31)
    return 0
}

fn c255_fe_eq(a: i64_buf, b: i64_buf) -> int {
    mut ba = u8_buf(32)
    mut bb = u8_buf(32)
    c255_fe_to_bytes(ba, 0, a)
    c255_fe_to_bytes(bb, 0, b)
    return ct_eq_buf(ba, 0, bb, 0, 32)
}

fn c255_fe_is_zero(a: i64_buf) -> int {
    mut ba = u8_buf(32)
    mut bz = u8_buf(32)
    c255_fe_to_bytes(ba, 0, a)
    return ct_eq_buf(ba, 0, bz, 0, 32)
}

fn c255_fe_parity(a: i64_buf) -> int {
    mut ba = u8_buf(32)
    c255_fe_to_bytes(ba, 0, a)
    return ba[0] & 1
}

// ============================================================================
// RFC 7748 X25519
// ============================================================================

fn c255_x25519_scalarmult(mut out32: u8_buf, n32: u8_buf, p32: u8_buf) {
    mut z = u8_buf(32)
    buf_copy(z, 0, n32, 0, 32)
    z[31] = ((z[31] & 63) + 64) & 255
    z[0] = z[0] & 248

    mut x = i64_buf(16)
    mut a = i64_buf(16)
    mut b = i64_buf(16)
    mut c = i64_buf(16)
    mut d = i64_buf(16)
    mut e = i64_buf(16)
    mut f = i64_buf(16)
    mut a24 = i64_buf(16)
    a24[0] = 56129 // 0xdb41
    a24[1] = 1     // 0x1db41 = 121665

    c255_fe_from_bytes(x, p32, 0)
    c255_fe_one(a)
    c255_fe_copy(b, x)
    c255_fe_zero(c)
    c255_fe_one(d)

    mut t31 = i64_buf(31)
    mut i = 254
    while i >= 0 {
        let r = ((z[i >> 3] & 255) >> (i & 7)) & 1
        c255_fe_cswap(a, b, r)
        c255_fe_cswap(c, d, r)
        c255_fe_add(e, a, c)
        c255_fe_sub(a, a, c)
        c255_fe_add(c, b, d)
        c255_fe_sub(b, b, d)
        c255_fe_sq_w(d, e, t31)
        c255_fe_sq_w(f, a, t31)
        c255_fe_mul_w(a, c, a, t31)
        c255_fe_mul_w(c, b, e, t31)
        c255_fe_add(e, a, c)
        c255_fe_sub(a, a, c)
        c255_fe_sq_w(b, a, t31)
        c255_fe_sub(c, d, f)
        c255_fe_mul_w(a, c, a24, t31)
        c255_fe_add(a, a, d)
        c255_fe_mul_w(c, c, a, t31)
        c255_fe_mul_w(a, d, f, t31)
        c255_fe_mul_w(d, b, x, t31)
        c255_fe_sq_w(b, e, t31)
        c255_fe_cswap(a, b, r)
        c255_fe_cswap(c, d, r)
        i -= 1
    }
    c255_fe_inv(c, c)
    c255_fe_mul_w(a, a, c, t31)
    c255_fe_to_bytes(out32, 0, a)
    buf_fill(z, 0)
    mut zi = 0
    while zi < 16 {
        x[zi] = 0; a[zi] = 0; b[zi] = 0; c[zi] = 0; d[zi] = 0; e[zi] = 0; f[zi] = 0; a24[zi] = 0
        zi += 1
    }
    zi = 0
    while zi < 31 { t31[zi] = 0; zi += 1 }
    return 0
}

pub fn x25519_public_key(secret32: u8_buf, mut pub32: u8_buf) -> int {
    if len(secret32) < 32 || len(pub32) < 32 { return -22 }
    mut base = u8_buf(32)
    base[0] = 9
    c255_x25519_scalarmult(pub32, secret32, base)
    return 0
}

pub fn x25519_shared_secret(my_secret32: u8_buf, peer_pub32: u8_buf, mut shared32: u8_buf) -> int {
    if len(my_secret32) < 32 || len(peer_pub32) < 32 || len(shared32) < 32 { return -22 }
    c255_x25519_scalarmult(shared32, my_secret32, peer_pub32)
    mut zero = u8_buf(32)
    if ct_eq_buf(shared32, 0, zero, 0, 32) == 1 {
        return -5
    }
    return 0
}

// ============================================================================
// RFC 8032 Ed25519 Constants & Extended Coordinates (X:Y:Z:T, stride 16 in i64_buf(64))
// ============================================================================

fn ed_const_d2(mut o: i64_buf) {
    // 2 * d = -243330 / 121666 mod p = 0x2406d9dc56dffce7198e80f2eef3d13000e0149a8283b156ebd69b9426b2f159
    o[0] = 61785; o[1] = 9906;  o[2] = 39828; o[3] = 60374; o[4] = 45398; o[5] = 33411; o[6] = 5274;  o[7] = 224
    o[8] = 53552; o[9] = 61171; o[10] = 33010; o[11] = 6542; o[12] = 64743; o[13] = 22239; o[14] = 55772; o[15] = 9222
    return 0
}

fn ed_const_d(mut o: i64_buf) {
    // d = -121665 / 121666 mod p = 0x52036cee2b6ffe738cc740797779e89800700a4d4141d8ab75eb4dca135978a3
    o[0] = 30883; o[1] = 4953;  o[2] = 19914; o[3] = 30187; o[4] = 55467; o[5] = 16705; o[6] = 2637;  o[7] = 112
    o[8] = 59544; o[9] = 30585; o[10] = 16505; o[11] = 36039; o[12] = 65139; o[13] = 11119; o[14] = 27886; o[15] = 20995
    return 0
}

fn ed_const_sqrtm1(mut o: i64_buf) {
    // sqrt(-1) = 2^((p-1)/4) mod p = 0x2b8324804fc1df0b2b4d00993dfbd7a72f431806ad2fe478c4ee1b274a0ea0b0
    o[0] = 41136; o[1] = 18958; o[2] = 6951;  o[3] = 50414; o[4] = 58488; o[5] = 44335; o[6] = 6150;  o[7] = 12099
    o[8] = 55207; o[9] = 15867; o[10] = 153;  o[11] = 11085; o[12] = 57099; o[13] = 20417; o[14] = 9344; o[15] = 11139
    return 0
}

fn ed_const_bx(mut o: i64_buf) {
    // B_x = 0x216936d3cd6e53fec0a4e231fdd6dc5c692cc7609525a7b2c9562d608f25d51a
    o[0] = 54554; o[1] = 36645; o[2] = 11616; o[3] = 51542; o[4] = 42930; o[5] = 38181; o[6] = 51040; o[7] = 26924
    o[8] = 56412; o[9] = 64982; o[10] = 57905; o[11] = 49316; o[12] = 21502; o[13] = 52590; o[14] = 14035; o[15] = 8553
    return 0
}

fn ed_const_by(mut o: i64_buf) {
    // B_y = 4/5 mod p = 0x6666666666666666666666666666666666666666666666666666666666666658
    o[0] = 26200; o[1] = 26214; o[2] = 26214; o[3] = 26214; o[4] = 26214; o[5] = 26214; o[6] = 26214; o[7] = 26214
    o[8] = 26214; o[9] = 26214; o[10] = 26214; o[11] = 26214; o[12] = 26214; o[13] = 26214; o[14] = 26214; o[15] = 26214
    return 0
}

fn ed_pt_set(mut p: i64_buf, s: i64_buf) {
    mut i = 0
    while i < 64 { p[i] = s[i]; i += 1 }
    return 0
}

fn ed_pt_cswap(mut p: i64_buf, mut q: i64_buf, b: int) {
    let mask = 0 - (b & 1)
    mut i = 0
    while i < 64 {
        let t = mask & (p[i] ^ q[i])
        p[i] = p[i] ^ t
        q[i] = q[i] ^ t
        i += 1
    }
    return 0
}

fn ed_load_limb(mut out: i64_buf, arr: i64_buf, off: int) {
    mut i = 0
    while i < 16 { out[i] = arr[off + i]; i += 1 }
    return 0
}

fn ed_store_limb(mut arr: i64_buf, off: int, v: i64_buf) {
    mut i = 0
    while i < 16 { arr[off + i] = v[i]; i += 1 }
    return 0
}

// Reusable workspace for zero-allocation extended twisted Edwards arithmetic
struct EdWs {
    px: i64_buf, py: i64_buf, pz: i64_buf, pt: i64_buf,
    qx: i64_buf, qy: i64_buf, qz: i64_buf, qt: i64_buf,
    a: i64_buf, b: i64_buf, c: i64_buf, d: i64_buf,
    e: i64_buf, f: i64_buf, g: i64_buf, h: i64_buf,
    t: i64_buf, t31: i64_buf, d2: i64_buf
}

fn ed_ws_new() -> EdWs {
    mut d2 = i64_buf(16)
    ed_const_d2(d2)
    return EdWs {
        px: i64_buf(16), py: i64_buf(16), pz: i64_buf(16), pt: i64_buf(16),
        qx: i64_buf(16), qy: i64_buf(16), qz: i64_buf(16), qt: i64_buf(16),
        a: i64_buf(16), b: i64_buf(16), c: i64_buf(16), d: i64_buf(16),
        e: i64_buf(16), f: i64_buf(16), g: i64_buf(16), h: i64_buf(16),
        t: i64_buf(16), t31: i64_buf(31), d2: d2
    }
}

// Unified extended twisted Edwards addition using reusable workspace: p = p + q
fn ed_add_w(mut p: i64_buf, q: i64_buf, mut ws: EdWs) {
    ed_load_limb(ws.px, p, 0); ed_load_limb(ws.py, p, 16); ed_load_limb(ws.pz, p, 32); ed_load_limb(ws.pt, p, 48)
    ed_load_limb(ws.qx, q, 0); ed_load_limb(ws.qy, q, 16); ed_load_limb(ws.qz, q, 32); ed_load_limb(ws.qt, q, 48)
    c255_fe_sub(ws.a, ws.py, ws.px)
    c255_fe_sub(ws.t, ws.qy, ws.qx)
    c255_fe_mul_w(ws.a, ws.a, ws.t, ws.t31)
    c255_fe_add(ws.b, ws.px, ws.py)
    c255_fe_add(ws.t, ws.qx, ws.qy)
    c255_fe_mul_w(ws.b, ws.b, ws.t, ws.t31)
    c255_fe_mul_w(ws.c, ws.pt, ws.qt, ws.t31)
    c255_fe_mul_w(ws.c, ws.c, ws.d2, ws.t31)
    c255_fe_mul_w(ws.d, ws.pz, ws.qz, ws.t31)
    c255_fe_add(ws.d, ws.d, ws.d)
    c255_fe_sub(ws.e, ws.b, ws.a)
    c255_fe_sub(ws.f, ws.d, ws.c)
    c255_fe_add(ws.g, ws.d, ws.c)
    c255_fe_add(ws.h, ws.b, ws.a)
    c255_fe_mul_w(ws.px, ws.e, ws.f, ws.t31)
    c255_fe_mul_w(ws.py, ws.h, ws.g, ws.t31)
    c255_fe_mul_w(ws.pt, ws.e, ws.h, ws.t31)
    c255_fe_mul_w(ws.pz, ws.f, ws.g, ws.t31)
    ed_store_limb(p, 0, ws.px); ed_store_limb(p, 16, ws.py); ed_store_limb(p, 32, ws.pz); ed_store_limb(p, 48, ws.pt)
    return 0
}

// Dedicated extended twisted Edwards doubling (a = -1): 4 sq + 4 mul, zero d2 mul, zero allocs
fn ed_dbl_w(mut p: i64_buf, mut ws: EdWs) {
    ed_load_limb(ws.px, p, 0); ed_load_limb(ws.py, p, 16); ed_load_limb(ws.pz, p, 32)
    c255_fe_sq_w(ws.a, ws.px, ws.t31)          // A = X^2
    c255_fe_sq_w(ws.b, ws.py, ws.t31)          // B = Y^2
    c255_fe_sq_w(ws.c, ws.pz, ws.t31)
    c255_fe_add(ws.c, ws.c, ws.c)              // C = 2*Z^2
    c255_fe_add(ws.t, ws.px, ws.py)
    c255_fe_sq_w(ws.e, ws.t, ws.t31)
    c255_fe_sub(ws.e, ws.e, ws.a)
    c255_fe_sub(ws.e, ws.e, ws.b)              // E = (X+Y)^2 - A - B
    c255_fe_sub(ws.g, ws.b, ws.a)              // G = B - A
    c255_fe_sub(ws.f, ws.c, ws.g)              // F = C - G (negated)
    c255_fe_add(ws.h, ws.a, ws.b)              // H = A + B (negated)
    c255_fe_mul_w(ws.px, ws.e, ws.f, ws.t31)
    c255_fe_mul_w(ws.py, ws.g, ws.h, ws.t31)
    c255_fe_mul_w(ws.pt, ws.e, ws.h, ws.t31)
    c255_fe_mul_w(ws.pz, ws.f, ws.g, ws.t31)
    ed_store_limb(p, 0, ws.px); ed_store_limb(p, 16, ws.py); ed_store_limb(p, 32, ws.pz); ed_store_limb(p, 48, ws.pt)
    return 0
}

fn ed_add(mut p: i64_buf, q: i64_buf) {
    mut ws = ed_ws_new()
    return ed_add_w(p, q, ws)
}

// Builds 16-entry table [0*q, 1*q, ..., 15*q] packed into i64_buf(1024).
fn ed_build_tab16(q: i64_buf, mut tab: i64_buf, mut ws: EdWs) {
    mut i = 0
    while i < 64 { tab[i] = 0; i += 1 }
    tab[16] = 1
    tab[32] = 1
    mut acc = i64_buf(64)
    ed_pt_set(acc, q)
    mut idx = 1
    while idx < 16 {
        let base = idx * 64
        i = 0
        while i < 64 { tab[base + i] = acc[i]; i += 1 }
        if idx < 15 { ed_add_w(acc, q, ws) }
        idx += 1
    }
    return 0
}

// Constant-time select tab[nib*64..(nib+1)*64] into sel.
fn ed_select_tab16(mut sel: i64_buf, tab: i64_buf, nib: int) {
    mut i = 0
    while i < 64 { sel[i] = 0; i += 1 }
    mut idx = 0
    while idx < 16 {
        let eq = ((idx ^ nib) - 1) >> 63 // -1 if idx == nib, 0 otherwise
        let base = idx * 64
        i = 0
        while i < 64 {
            sel[i] = sel[i] ^ (tab[base + i] & eq)
            i += 1
        }
        idx += 1
    }
    return 0
}

// 4-bit fixed-window constant-time scalar multiplication: 252 doubles + 64 adds.
fn ed_scalarmult(mut r: i64_buf, q: i64_buf, s32: u8_buf) {
    mut ws = ed_ws_new()
    mut tab = i64_buf(1024)
    ed_build_tab16(q, tab, ws)
    mut sel = i64_buf(64)
    mut p = i64_buf(64)
    p[16] = 1
    p[32] = 1

    mut bi = 31
    mut first = 1
    while bi >= 0 {
        let byte_v = s32[bi] & 255
        mut hi = 1
        while hi >= 0 {
            mut nib = byte_v & 15
            if hi != 0 { nib = (byte_v >> 4) & 15 }
            if first == 0 {
                ed_dbl_w(p, ws)
                ed_dbl_w(p, ws)
                ed_dbl_w(p, ws)
                ed_dbl_w(p, ws)
                ed_select_tab16(sel, tab, nib)
                ed_add_w(p, sel, ws)
            } else {
                ed_select_tab16(p, tab, nib)
                first = 0
            }
            hi -= 1
        }
        bi -= 1
    }
    ed_pt_set(r, p)
    mut zi = 0
    while zi < 16 {
        ws.px[zi] = 0; ws.py[zi] = 0; ws.pz[zi] = 0; ws.pt[zi] = 0
        ws.qx[zi] = 0; ws.qy[zi] = 0; ws.qz[zi] = 0; ws.qt[zi] = 0
        ws.a[zi] = 0; ws.b[zi] = 0; ws.c[zi] = 0; ws.d[zi] = 0
        ws.e[zi] = 0; ws.f[zi] = 0; ws.g[zi] = 0; ws.h[zi] = 0
        ws.t[zi] = 0
        zi += 1
    }
    zi = 0
    while zi < 31 { ws.t31[zi] = 0; zi += 1 }
    zi = 0
    while zi < 64 { sel[zi] = 0; p[zi] = 0; zi += 1 }
    zi = 0
    while zi < 1024 { tab[zi] = 0; zi += 1 }
    return 0
}

fn ed_scalarbase(mut r: i64_buf, s32: u8_buf) {
    mut bx = i64_buf(16); mut by = i64_buf(16); mut bt = i64_buf(16)
    ed_const_bx(bx); ed_const_by(by); c255_fe_mul(bt, bx, by)
    mut b = i64_buf(64)
    ed_store_limb(b, 0, bx)
    ed_store_limb(b, 16, by)
    b[32] = 1
    ed_store_limb(b, 48, bt)
    ed_scalarmult(r, b, s32)
    return 0
}

fn ed_pack(mut out32: u8_buf, off: int, p: i64_buf) {
    mut px = i64_buf(16); mut py = i64_buf(16); mut pz = i64_buf(16)
    ed_load_limb(px, p, 0); ed_load_limb(py, p, 16); ed_load_limb(pz, p, 32)
    mut zi = i64_buf(16); mut tx = i64_buf(16); mut ty = i64_buf(16)
    c255_fe_inv(zi, pz)
    c255_fe_mul(tx, px, zi)
    c255_fe_mul(ty, py, zi)
    c255_fe_to_bytes(out32, off, ty)
    let parity = c255_fe_parity(tx)
    out32[off + 31] = (out32[off + 31] & 127) + (parity << 7)
    return 0
}

// Strict RFC 8032 point decoding. Returns 1 on valid point, 0 on invalid.
fn ed_unpack(mut r: i64_buf, s32: u8_buf, off: int) -> int {
    mut rx = i64_buf(16); mut ry = i64_buf(16); mut rz = i64_buf(16); mut rt = i64_buf(16)
    mut d = i64_buf(16); mut sqrtm1 = i64_buf(16)
    ed_const_d(d); ed_const_sqrtm1(sqrtm1)
    let sign = (s32[off + 31] >> 7) & 1

    c255_fe_from_bytes(ry, s32, off)
    mut ycheck = u8_buf(32)
    c255_fe_to_bytes(ycheck, 0, ry)
    mut orig = u8_buf(32)
    buf_copy(orig, 0, s32, off, 32)
    orig[31] = orig[31] & 127
    if ct_eq_buf(ycheck, 0, orig, 0, 32) == 0 { return 0 }

    c255_fe_one(rz)
    mut t = i64_buf(16); mut u = i64_buf(16); mut v = i64_buf(16)
    mut num = i64_buf(16); mut den = i64_buf(16); mut chk = i64_buf(16)
    mut one = i64_buf(16)
    c255_fe_one(one)
    c255_fe_sq(t, ry)
    c255_fe_mul(den, t, d)
    c255_fe_add(den, den, one)
    c255_fe_sub(num, t, one)

    mut v3 = i64_buf(16); mut v7 = i64_buf(16)
    c255_fe_sq(v3, den)
    c255_fe_mul(v3, v3, den)
    c255_fe_sq(v7, v3)
    c255_fe_mul(v7, v7, den)
    c255_fe_mul(u, num, v7)
    c255_fe_pow2523(u, u)
    c255_fe_mul(rx, num, v3)
    c255_fe_mul(rx, rx, u)

    c255_fe_sq(chk, rx)
    c255_fe_mul(chk, chk, den)
    c255_fe_sub(v, chk, num)
    if c255_fe_is_zero(v) == 0 {
        c255_fe_add(v, chk, num)
        if c255_fe_is_zero(v) == 0 { return 0 }
        c255_fe_mul(rx, rx, sqrtm1)
    }

    if c255_fe_is_zero(rx) == 1 && sign == 1 { return 0 }
    if c255_fe_parity(rx) != sign {
        mut zero = i64_buf(16)
        c255_fe_sub(rx, zero, rx)
    }
    c255_fe_mul(rt, rx, ry)
    ed_store_limb(r, 0, rx); ed_store_limb(r, 16, ry); ed_store_limb(r, 32, rz); ed_store_limb(r, 48, rt)
    return 1
}

// Group order L = 2^252 + 27742317777372353535851937790883648493 (32 bytes LE)
fn ed_init_l() -> i64_buf {
    mut l = i64_buf(32)
    l[0] = 237; l[1] = 211; l[2] = 245; l[3] = 92;  l[4] = 26;  l[5] = 99;  l[6] = 18;  l[7] = 88
    l[8] = 214; l[9] = 156; l[10] = 247; l[11] = 162; l[12] = 222; l[13] = 249; l[14] = 222; l[15] = 20
    l[31] = 16
    return l
}

// Returns 1 if 32-byte LE scalar s < L, 0 otherwise.
fn ed_scalar_is_canonical(s32: u8_buf, off: int) -> int {
    let l = ed_init_l()
    mut i = 31
    while i >= 0 {
        let sb = s32[off + i] & 255
        let lb = l[i]
        if sb < lb { return 1 }
        if sb > lb { return 0 }
        i -= 1
    }
    return 0 // equal to L is non-canonical
}

// Reduces 64-limb integer x mod L in place and writes 32-byte LE result to r32.
fn ed_mod_l_i64(mut r32: u8_buf, mut x: i64_buf) {
    let l = ed_init_l()
    mut i = 63
    while i >= 32 {
        mut carry = 0
        mut j = i - 32
        let k = i - 12
        while j < k {
            x[j] = x[j] + carry - 16 * x[i] * l[j - (i - 32)]
            carry = (x[j] + 128) >> 8
            x[j] = x[j] - (carry << 8)
            j += 1
        }
        x[j] = x[j] + carry
        x[i] = 0
        i -= 1
    }
    mut carry = 0
    mut j = 0
    while j < 32 {
        x[j] = x[j] + carry - (x[31] >> 4) * l[j]
        carry = x[j] >> 8
        x[j] = x[j] & 255
        j += 1
    }
    j = 0
    while j < 32 {
        x[j] = x[j] - carry * l[j]
        j += 1
    }
    i = 0
    while i < 32 {
        x[i + 1] = x[i + 1] + (x[i] >> 8)
        r32[i] = x[i] & 255
        i += 1
    }
    return 0
}

// Reduces 64-byte LE integer x64 mod L into r32[0..32].
fn ed_mod_l(mut r32: u8_buf, x64: u8_buf) {
    mut x = i64_buf(64)
    mut i = 0
    while i < 64 { x[i] = x64[i] & 255; i += 1 }
    ed_mod_l_i64(r32, x)
    buf_fill(x, 0)              // for a signature this was its secret nonce
    return 0
}

fn ed_expand_seed(seed32: u8_buf, mut h64: u8_buf) {
    sha512_bytes(seed32, 0, 32, h64, 0)
    h64[0] = h64[0] & 248
    h64[31] = ((h64[31] & 63) + 64) & 255
    return 0
}

pub fn ed25519_public_key(seed32: u8_buf, mut pub32: u8_buf) -> int {
    if len(seed32) < 32 || len(pub32) < 32 { return -22 }
    mut h = u8_buf(64)
    ed_expand_seed(seed32, h)
    mut p = i64_buf(64)
    ed_scalarbase(p, h)
    ed_pack(pub32, 0, p)
    buf_fill(h, 0)
    return 0
}

pub fn ed25519_sign(
    seed32: u8_buf,
    msg: u8_buf, msg_off: int, msg_len: int,
    mut sig64: u8_buf, sig_off: int
) -> int {
    if len(seed32) < 32 { return -22 }
    if msg_len < 0 || msg_off < 0 || msg_off > len(msg) || msg_len > len(msg) - msg_off { return -22 }
    if sig_off < 0 || sig_off > len(sig64) - 64 { return -22 }

    mut d = u8_buf(64)
    ed_expand_seed(seed32, d)

    mut pub32 = u8_buf(32)
    mut p = i64_buf(64)
    ed_scalarbase(p, d)
    ed_pack(pub32, 0, p)

    // r = SHA-512(d[32..64] || msg) mod L
    mut rbuf = u8_buf(32 + msg_len)
    buf_copy(rbuf, 0, d, 32, 32)
    if msg_len > 0 { buf_copy(rbuf, 32, msg, msg_off, msg_len) }
    mut rh64 = u8_buf(64)
    sha512_bytes(rbuf, 0, 32 + msg_len, rh64, 0)
    buf_fill(rbuf, 0)
    mut r32 = u8_buf(32)
    ed_mod_l(r32, rh64)
    buf_fill(rh64, 0)

    // R = r * B
    mut r_enc = u8_buf(32)
    ed_scalarbase(p, r32)
    ed_pack(r_enc, 0, p)
    buf_copy(sig64, sig_off, r_enc, 0, 32)

    // k = SHA-512(R || A || msg) mod L
    mut kbuf = u8_buf(64 + msg_len)
    buf_copy(kbuf, 0, r_enc, 0, 32)
    buf_copy(kbuf, 32, pub32, 0, 32)
    if msg_len > 0 { buf_copy(kbuf, 64, msg, msg_off, msg_len) }
    mut kh64 = u8_buf(64)
    sha512_bytes(kbuf, 0, 64 + msg_len, kh64, 0)
    mut k32 = u8_buf(32)
    ed_mod_l(k32, kh64)

    // S = (r + k * a) mod L
    mut x = i64_buf(64)
    mut i = 0
    while i < 32 { x[i] = r32[i] & 255; i += 1 }
    i = 0
    while i < 32 {
        let ki = k32[i] & 255
        mut j = 0
        while j < 32 {
            x[i + j] = x[i + j] + ki * (d[j] & 255)
            j += 1
        }
        i += 1
    }
    mut s_raw = u8_buf(32)
    ed_mod_l_i64(s_raw, x)
    mut s_chk = u8_buf(64)
    buf_copy(s_chk, 0, s_raw, 0, 32)
    mut s_norm = u8_buf(32)
    ed_mod_l(s_norm, s_chk)
    buf_copy(sig64, sig_off + 32, s_norm, 0, 32)

    mut zi = 0
    while zi < 64 { x[zi] = 0; p[zi] = 0; zi += 1 }
    buf_fill(kh64, 0)
    buf_fill(k32, 0)
    buf_fill(s_raw, 0)
    buf_fill(s_chk, 0)
    buf_fill(s_norm, 0)
    buf_fill(d, 0)
    buf_fill(r32, 0)
    return 0
}

// Strict RFC 8032 Ed25519 signature verification (Shamir 4-bit double-scalar mul + projective equality, zero fe_inv).
// Returns 1 if valid, 0 if invalid.
pub fn ed25519_verify(
    pub32: u8_buf,
    msg: u8_buf, msg_off: int, msg_len: int,
    sig64: u8_buf, sig_off: int
) -> int {
    if len(pub32) < 32 { return 0 }
    if msg_len < 0 || msg_off < 0 || msg_off + msg_len > len(msg) { return 0 }
    if sig_off < 0 || sig_off + 64 > len(sig64) { return 0 }
    if ed_scalar_is_canonical(sig64, sig_off + 32) == 0 { return 0 }

    mut apt = i64_buf(64)
    if ed_unpack(apt, pub32, 0) == 0 { return 0 }
    mut rpt = i64_buf(64)
    if ed_unpack(rpt, sig64, sig_off) == 0 { return 0 }

    mut kbuf = u8_buf(64 + msg_len)
    buf_copy(kbuf, 0, sig64, sig_off, 32)
    buf_copy(kbuf, 32, pub32, 0, 32)
    if msg_len > 0 { buf_copy(kbuf, 64, msg, msg_off, msg_len) }
    mut kh64 = u8_buf(64)
    sha512_bytes(kbuf, 0, 64 + msg_len, kh64, 0)
    mut k32 = u8_buf(32)
    ed_mod_l(k32, kh64)

    // Build 16-entry tables for B and A, compute S*B and k*A sharing the 252 doublings
    mut ws = ed_ws_new()
    mut bx = i64_buf(16); mut by = i64_buf(16); mut bt = i64_buf(16)
    ed_const_bx(bx); ed_const_by(by); c255_fe_mul_w(bt, bx, by, ws.t31)
    mut bpt = i64_buf(64)
    ed_store_limb(bpt, 0, bx); ed_store_limb(bpt, 16, by); bpt[32] = 1; ed_store_limb(bpt, 48, bt)

    mut btab = i64_buf(1024)
    mut atab = i64_buf(1024)
    ed_build_tab16(bpt, btab, ws)

    // Track acc = s*B - k*A using a single negated A table: (-X, Y, Z, -T).
    mut neg_a = i64_buf(64)
    mut zi = 0
    while zi < 16 {
        neg_a[zi] = 0 - apt[zi]
        neg_a[16 + zi] = apt[16 + zi]
        neg_a[32 + zi] = apt[32 + zi]
        neg_a[48 + zi] = 0 - apt[48 + zi]
        zi += 1
    }
    ed_build_tab16(neg_a, atab, ws)

    mut acc = i64_buf(64)
    acc[16] = 1; acc[32] = 1
    mut sel = i64_buf(64)
    mut bi = 31
    while bi >= 0 {
        let sb_byte = sig64[sig_off + 32 + bi] & 255
        let kb_byte = k32[bi] & 255
        mut hi = 1
        while hi >= 0 {
            if bi < 31 || hi < 1 {
                ed_dbl_w(acc, ws)
                ed_dbl_w(acc, ws)
                ed_dbl_w(acc, ws)
                ed_dbl_w(acc, ws)
            }
            mut sn = sb_byte & 15
            mut kn = kb_byte & 15
            if hi != 0 { sn = (sb_byte >> 4) & 15; kn = (kb_byte >> 4) & 15 }
            if sn != 0 {
                let bbase = sn * 64
                zi = 0
                while zi < 64 { sel[zi] = btab[bbase + zi]; zi += 1 }
                ed_add_w(acc, sel, ws)
            }
            if kn != 0 {
                let abase = kn * 64
                zi = 0
                while zi < 64 { sel[zi] = atab[abase + zi]; zi += 1 }
                ed_add_w(acc, sel, ws)
            }
            hi -= 1
        }
        bi -= 1
    }

    // Projective equality: acc == rpt iff acc.X*rpt.Z == rpt.X*acc.Z && acc.Y*rpt.Z == rpt.Y*acc.Z
    ed_load_limb(ws.px, acc, 0); ed_load_limb(ws.py, acc, 16); ed_load_limb(ws.pz, acc, 32)
    ed_load_limb(ws.qx, rpt, 0); ed_load_limb(ws.qy, rpt, 16); ed_load_limb(ws.qz, rpt, 32)
    c255_fe_mul_w(ws.a, ws.px, ws.qz, ws.t31)
    c255_fe_mul_w(ws.b, ws.qx, ws.pz, ws.t31)
    c255_fe_sub(ws.c, ws.a, ws.b)
    if c255_fe_is_zero(ws.c) == 0 { return 0 }
    c255_fe_mul_w(ws.a, ws.py, ws.qz, ws.t31)
    c255_fe_mul_w(ws.b, ws.qy, ws.pz, ws.t31)
    c255_fe_sub(ws.c, ws.a, ws.b)
    return c255_fe_is_zero(ws.c)
}
