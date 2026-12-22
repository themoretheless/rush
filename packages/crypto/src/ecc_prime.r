// Generic Prime-Field BigInt & Elliptic Curve Engine (16-bit limbs, CIOS Montgomery)
// Supports 256-bit (n=16 limbs) and 512-bit (n=32 limbs) curves in pure Rush.
// All products fit in <48 bits so Rush signed 64-bit arithmetic and >> 16 never overflow or sign-extend.

// Working memory of the field operations. A curve is made for each public
// operation and never shared between tasks, so one set is enough: allocating it
// in every multiplication cost megabytes per signature.
struct EccWork {
    acc: i64_buf,
    red: i64_buf,
    b3: i64_buf,
    t0: i64_buf,
    t1: i64_buf,
    t2: i64_buf,
    t3: i64_buf,
    t4: i64_buf,
    t5: i64_buf,
    x3: i64_buf,
    y3: i64_buf,
    z3: i64_buf
}

fn ecc_work(n: int) -> EccWork {
    return EccWork {
        acc: i64_buf(n + 1), red: i64_buf(n), b3: i64_buf(n),
        t0: i64_buf(n), t1: i64_buf(n), t2: i64_buf(n), t3: i64_buf(n), t4: i64_buf(n), t5: i64_buf(n),
        x3: i64_buf(n), y3: i64_buf(n), z3: i64_buf(n)
    }
}

// Partial results depend on the secret scalar
fn ecc_work_wipe(mut w: EccWork) -> int {
    buf_fill(w.acc, 0); buf_fill(w.red, 0); buf_fill(w.b3, 0)
    buf_fill(w.t0, 0); buf_fill(w.t1, 0); buf_fill(w.t2, 0); buf_fill(w.t3, 0); buf_fill(w.t4, 0); buf_fill(w.t5, 0)
    buf_fill(w.x3, 0); buf_fill(w.y3, 0); buf_fill(w.z3, 0)
    return 0
}

struct EccCurve {
    n: int,
    pm: i64_buf,
    pr2: i64_buf,
    pone: i64_buf,
    p0_inv: int,
    qm: i64_buf,
    qr2: i64_buf,
    qone: i64_buf,
    q0_inv: int,
    a_m: i64_buf,
    b_m: i64_buf,
    gx_m: i64_buf,
    gy_m: i64_buf,
    w: EccWork
}

fn bn_zero(mut dst: i64_buf, n: int) -> int {
    mut i = 0
    while i < n { dst[i] = 0; i += 1 }
    return 0
}

fn bn_copy(mut dst: i64_buf, src: i64_buf, n: int) -> int {
    mut i = 0
    while i < n { dst[i] = src[i]; i += 1 }
    return 0
}

fn bn_is_zero(a: i64_buf, n: int) -> int {
    mut acc = 0
    mut i = 0
    while i < n {
        if a[i] != 0 { acc = 1 }
        i += 1
    }
    if acc == 0 { return 1 }
    return 0
}

fn bn_cmp(a: i64_buf, b: i64_buf, n: int) -> int {
    mut i = n - 1
    while i >= 0 {
        let av = a[i] & 65535
        let bv = b[i] & 65535
        if av < bv { return -1 }
        if av > bv { return 1 }
        i -= 1
    }
    return 0
}

fn bn_from_be(src: u8_buf, off: int, nbytes: int, mut dst: i64_buf, n: int) -> int {
    bn_zero(dst, n)
    mut i = 0
    while i < n {
        let bi = nbytes - 1 - i * 2
        mut lo = 0
        mut hi = 0
        if bi >= 0 { lo = src[off + bi] & 255 }
        if bi - 1 >= 0 { hi = src[off + bi - 1] & 255 }
        dst[i] = (hi << 8) + lo
        i += 1
    }
    return 0
}

fn bn_to_be(a: i64_buf, n: int, mut out: u8_buf, off: int) -> int {
    let nbytes = n * 2
    mut i = 0
    while i < n {
        let v = a[i] & 65535
        let bi = nbytes - 1 - i * 2
        out[off + bi] = v & 255
        out[off + bi - 1] = (v >> 8) & 255
        i += 1
    }
    return 0
}

fn bn_from_le(src: u8_buf, off: int, nbytes: int, mut dst: i64_buf, n: int) -> int {
    bn_zero(dst, n)
    mut i = 0
    while i < n {
        let bi = i * 2
        mut lo = 0
        mut hi = 0
        if bi < nbytes { lo = src[off + bi] & 255 }
        if bi + 1 < nbytes { hi = src[off + bi + 1] & 255 }
        dst[i] = (hi << 8) + lo
        i += 1
    }
    return 0
}

fn bn_to_le(a: i64_buf, n: int, mut out: u8_buf, off: int) -> int {
    mut i = 0
    while i < n {
        let v = a[i] & 65535
        out[off + i * 2] = v & 255
        out[off + i * 2 + 1] = (v >> 8) & 255
        i += 1
    }
    return 0
}

fn bn_get_bit(a: i64_buf, bit_idx: int) -> int {
    let li = bit_idx >> 4
    let bi = bit_idx & 15
    return (a[li] >> bi) & 1
}

fn bn_ct_select(mut dst: i64_buf, a: i64_buf, b: i64_buf, sel: int, n: int) -> int {
    let mask = 0 - (sel & 1)
    let inv = mask ^ -1
    mut i = 0
    while i < n {
        dst[i] = (a[i] & inv) ^ (b[i] & mask)
        i += 1
    }
    return 0
}

fn bn_sub_raw(a: i64_buf, b: i64_buf, mut out: i64_buf, n: int) -> int {
    mut borrow = 0
    mut i = 0
    while i < n {
        let d = (a[i] & 65535) - (b[i] & 65535) - borrow
        out[i] = d & 65535
        borrow = (d >> 63) & 1
        i += 1
    }
    return borrow
}

fn bn_add_raw(a: i64_buf, b: i64_buf, mut out: i64_buf, n: int) -> int {
    mut carry = 0
    mut i = 0
    while i < n {
        let s = (a[i] & 65535) + (b[i] & 65535) + carry
        out[i] = s & 65535
        carry = (s >> 16) & 1
        i += 1
    }
    return carry
}

fn bn_mod_reduce(mut a: i64_buf, m: i64_buf, n: int) -> int {
    while bn_cmp(a, m, n) >= 0 {
        bn_sub_raw(a, m, a, n)
    }
    return 0
}

fn bn_mod_add(mut c: EccCurve, m: i64_buf, a: i64_buf, b: i64_buf, mut out: i64_buf, n: int) -> int {
    mut s = c.w.acc
    mut d = c.w.red
    mut carry = 0
    mut borrow = 0
    for i in 0..n {
        let t = a[i] + b[i] + carry
        carry = t >> 16
        s[i] = t & 65535
        let u = (t & 65535) - m[i] - borrow
        borrow = (u >> 63) & 1
        d[i] = u & 65535
    }
    let nb = 1 - borrow
    return bn_ct_select(out, s, d, carry ^ nb ^ (carry & nb), n)
}

fn bn_mod_sub(mut c: EccCurve, m: i64_buf, a: i64_buf, b: i64_buf, mut out: i64_buf, n: int) -> int {
    mut d = c.w.acc
    mut dm = c.w.red
    mut borrow = 0
    mut carry = 0
    for i in 0..n {
        let t = a[i] - b[i] - borrow
        borrow = (t >> 63) & 1
        d[i] = t & 65535
        let u = (t & 65535) + m[i] + carry
        carry = u >> 16
        dm[i] = u & 65535
    }
    return bn_ct_select(out, d, dm, borrow, n)
}

// Montgomery multiplication: out = a * b * R^-1 mod m (R = 2^(16*n)).
// Safe for any odd modulus up to 2^(16*n)-1, including out aliasing a or b. Limbs
// must be below 2^16, as every function here leaves them.
// Carries are left in the limbs until the end: each of the n steps adds two
// products below 2^32 to a limb, so even n = 32 stays below 2^39.
fn bn_mont_mul_raw(mut w: EccWork, m: i64_buf, m0_inv: int, n: int, a: i64_buf, b: i64_buf, mut out: i64_buf) -> int {
    mut acc = w.acc
    mut d = w.red
    let b0 = b[0]
    let m0 = m[0]
    for i in 0..n { acc[i] = 0 }
    for i in 0..n {
        let ai = a[i]
        let t0 = acc[0] + ai * b0
        let u = ((t0 & 65535) * m0_inv) & 65535
        let low = (t0 + u * m0) >> 16
        for j in 1..n { acc[j - 1] = acc[j] + ai * b[j] + u * m[j] }
        acc[n - 1] = 0
        acc[0] = acc[0] + low
    }
    mut carry = 0
    mut borrow = 0
    for i in 0..n {
        let t = acc[i] + carry
        carry = t >> 16
        acc[i] = t & 65535
        let v = (t & 65535) - m[i] - borrow
        borrow = (v >> 63) & 1
        d[i] = v & 65535
    }
    let nb = 1 - borrow
    return bn_ct_select(out, acc, d, carry ^ nb ^ (carry & nb), n)
}

fn bn_mont_mul_p(mut c: EccCurve, a: i64_buf, b: i64_buf, mut out: i64_buf) -> int {
    return bn_mont_mul_raw(c.w, c.pm, c.p0_inv, c.n, a, b, out)
}

fn bn_mont_mul_q(mut c: EccCurve, a: i64_buf, b: i64_buf, mut out: i64_buf) -> int {
    return bn_mont_mul_raw(c.w, c.qm, c.q0_inv, c.n, a, b, out)
}

fn bn_to_mont_p(mut c: EccCurve, a: i64_buf, mut out: i64_buf) -> int {
    return bn_mont_mul_raw(c.w, c.pm, c.p0_inv, c.n, a, c.pr2, out)
}

fn bn_from_mont_p(mut c: EccCurve, a: i64_buf, mut out: i64_buf) -> int {
    mut one = i64_buf(c.n)
    one[0] = 1
    return bn_mont_mul_raw(c.w, c.pm, c.p0_inv, c.n, a, one, out)
}

fn bn_to_mont_q(mut c: EccCurve, a: i64_buf, mut out: i64_buf) -> int {
    return bn_mont_mul_raw(c.w, c.qm, c.q0_inv, c.n, a, c.qr2, out)
}

fn bn_from_mont_q(mut c: EccCurve, a: i64_buf, mut out: i64_buf) -> int {
    mut one = i64_buf(c.n)
    one[0] = 1
    return bn_mont_mul_raw(c.w, c.qm, c.q0_inv, c.n, a, one, out)
}

// Montgomery exponentiation: out_m = base_m^exp mod m
fn bn_mont_pow_raw(mut w: EccWork, m: i64_buf, one_m: i64_buf, m0_inv: int, n: int, base_m: i64_buf, exp: i64_buf, mut out_m: i64_buf) -> int {
    mut res = i64_buf(n)
    bn_copy(res, one_m, n)
    mut top = n * 16 - 1
    while top > 0 && bn_get_bit(exp, top) == 0 {
        top -= 1
    }
    mut bi = top
    while bi >= 0 {
        bn_mont_mul_raw(w, m, m0_inv, n, res, res, res)
        if bn_get_bit(exp, bi) != 0 {
            bn_mont_mul_raw(w, m, m0_inv, n, res, base_m, res)
        }
        bi -= 1
    }
    bn_copy(out_m, res, n)
    return 0
}

// Modular inverse mod q via Fermat's Little Theorem: out = a^(q-2) mod q.
fn bn_mod_inv_q(mut c: EccCurve, a: i64_buf, mut out: i64_buf) -> int {
    let n = c.n
    mut two = i64_buf(n); two[0] = 2
    mut exp = i64_buf(n)
    bn_sub_raw(c.qm, two, exp, n)
    mut am = i64_buf(n); mut inv_m = i64_buf(n)
    bn_to_mont_q(c, a, am)
    bn_mont_pow_raw(c.w, c.qm, c.qone, c.q0_inv, n, am, exp, inv_m)
    bn_from_mont_q(c, inv_m, out)
    return 0
}

// Modular inverse mod p of a value already in Montgomery domain.
fn bn_mont_inv_p(mut c: EccCurve, a_m: i64_buf, mut out_m: i64_buf) -> int {
    let n = c.n
    mut two = i64_buf(n); two[0] = 2
    mut exp = i64_buf(n)
    bn_sub_raw(c.pm, two, exp, n)
    return bn_mont_pow_raw(c.w, c.pm, c.pone, c.p0_inv, n, a_m, exp, out_m)
}

// ---------------- Generic Short Weierstrass Jacobian Point Arithmetic ----------------
// Coordinates (X, Y, Z) are stored in Montgomery domain mod c.pm; Z == 0 => infinity.

struct JacPt {
    x: i64_buf,
    y: i64_buf,
    z: i64_buf
}

fn jac_inf(n: int) -> JacPt {
    mut x = i64_buf(n)
    mut y = i64_buf(n)
    mut z = i64_buf(n)
    return JacPt { x: x, y: y, z: z }
}

fn jac_copy(mut dst: JacPt, src: JacPt, n: int) -> int {
    bn_copy(dst.x, src.x, n)
    bn_copy(dst.y, src.y, n)
    bn_copy(dst.z, src.z, n)
    return 0
}

// Zero-branch complete projective doubling (Renes-Costello-Batina 2015, Algorithm 3)
// Homogeneous projective coordinates (X:Y:Z), affine = (X/Z, Y/Z), infinity = (0:1:0).
fn ecc_proj_dbl(mut c: EccCurve, pt: JacPt, mut out: JacPt) -> int {
    let n = c.n
    let pm = c.pm
    mut b3 = c.w.b3
    bn_mod_add(c, pm, c.b_m, c.b_m, b3, n)
    bn_mod_add(c, pm, b3, c.b_m, b3, n)

    mut t0 = c.w.t0; mut t1 = c.w.t1; mut t2 = c.w.t2; mut t3 = c.w.t3
    mut x3 = c.w.x3; mut y3 = c.w.y3; mut z3 = c.w.z3

    bn_mont_mul_p(c, pt.x, pt.x, t0)
    bn_mont_mul_p(c, pt.y, pt.y, t1)
    bn_mont_mul_p(c, pt.z, pt.z, t2)
    bn_mont_mul_p(c, pt.x, pt.y, t3)
    bn_mod_add(c, pm, t3, t3, t3, n)
    bn_mont_mul_p(c, pt.x, pt.z, z3)
    bn_mod_add(c, pm, z3, z3, z3, n)
    bn_mont_mul_p(c, c.a_m, z3, x3)
    bn_mont_mul_p(c, b3, t2, y3)
    bn_mod_add(c, pm, x3, y3, y3, n)
    bn_mod_sub(c, pm, t1, y3, x3, n)
    bn_mod_add(c, pm, t1, y3, y3, n)
    bn_mont_mul_p(c, x3, y3, y3)
    bn_mont_mul_p(c, t3, x3, x3)
    bn_mont_mul_p(c, b3, z3, z3)
    bn_mont_mul_p(c, c.a_m, t2, t2)
    bn_mod_sub(c, pm, t0, t2, t3, n)
    bn_mont_mul_p(c, c.a_m, t3, t3)
    bn_mod_add(c, pm, t3, z3, t3, n)
    bn_mod_add(c, pm, t0, t0, z3, n)
    bn_mod_add(c, pm, z3, t0, t0, n)
    bn_mod_add(c, pm, t0, t2, t0, n)
    bn_mont_mul_p(c, t0, t3, t0)
    bn_mod_add(c, pm, y3, t0, y3, n)
    bn_mont_mul_p(c, pt.y, pt.z, t2)
    bn_mod_add(c, pm, t2, t2, t2, n)
    bn_mont_mul_p(c, t2, t3, t0)
    bn_mod_sub(c, pm, x3, t0, out.x, n)
    bn_mont_mul_p(c, t2, t1, z3)
    bn_mod_add(c, pm, z3, z3, z3, n)
    bn_mod_add(c, pm, z3, z3, out.z, n)
    bn_copy(out.y, y3, n)
    return 0
}

// Zero-branch complete projective addition (Renes-Costello-Batina 2015, Algorithm 1)
// Works for all point pairs: O+O, O+P, P+O, P+P, P+(-P), P+Q.
fn ecc_proj_add(mut c: EccCurve, p1: JacPt, p2: JacPt, mut out: JacPt) -> int {
    let n = c.n
    let pm = c.pm
    mut b3 = c.w.b3
    bn_mod_add(c, pm, c.b_m, c.b_m, b3, n)
    bn_mod_add(c, pm, b3, c.b_m, b3, n)

    mut t0 = c.w.t0; mut t1 = c.w.t1; mut t2 = c.w.t2
    mut t3 = c.w.t3; mut t4 = c.w.t4; mut t5 = c.w.t5
    mut x3 = c.w.x3; mut y3 = c.w.y3; mut z3 = c.w.z3

    bn_mont_mul_p(c, p1.x, p2.x, t0)
    bn_mont_mul_p(c, p1.y, p2.y, t1)
    bn_mont_mul_p(c, p1.z, p2.z, t2)
    bn_mod_add(c, pm, p1.x, p1.y, t3, n)
    bn_mod_add(c, pm, p2.x, p2.y, t4, n)
    bn_mont_mul_p(c, t3, t4, t3)
    bn_mod_add(c, pm, t0, t1, t4, n)
    bn_mod_sub(c, pm, t3, t4, t3, n)
    bn_mod_add(c, pm, p1.x, p1.z, t4, n)
    bn_mod_add(c, pm, p2.x, p2.z, t5, n)
    bn_mont_mul_p(c, t4, t5, t4)
    bn_mod_add(c, pm, t0, t2, t5, n)
    bn_mod_sub(c, pm, t4, t5, t4, n)
    bn_mod_add(c, pm, p1.y, p1.z, t5, n)
    bn_mod_add(c, pm, p2.y, p2.z, x3, n)
    bn_mont_mul_p(c, t5, x3, t5)
    bn_mod_add(c, pm, t1, t2, x3, n)
    bn_mod_sub(c, pm, t5, x3, t5, n)
    bn_mont_mul_p(c, c.a_m, t4, z3)
    bn_mont_mul_p(c, b3, t2, x3)
    bn_mod_add(c, pm, x3, z3, z3, n)
    bn_mod_sub(c, pm, t1, z3, x3, n)
    bn_mod_add(c, pm, t1, z3, z3, n)
    bn_mont_mul_p(c, x3, z3, y3)
    bn_mod_add(c, pm, t0, t0, t1, n)
    bn_mod_add(c, pm, t1, t0, t1, n)
    bn_mont_mul_p(c, c.a_m, t2, t2)
    bn_mont_mul_p(c, b3, t4, t4)
    bn_mod_add(c, pm, t1, t2, t1, n)
    bn_mod_sub(c, pm, t0, t2, t2, n)
    bn_mont_mul_p(c, c.a_m, t2, t2)
    bn_mod_add(c, pm, t4, t2, t4, n)
    bn_mont_mul_p(c, t1, t4, t0)
    bn_mod_add(c, pm, y3, t0, y3, n)
    bn_mont_mul_p(c, t5, t4, t0)
    bn_mont_mul_p(c, t3, x3, x3)
    bn_mod_sub(c, pm, x3, t0, out.x, n)
    bn_mont_mul_p(c, t3, t1, t0)
    bn_mont_mul_p(c, t5, z3, z3)
    bn_mod_add(c, pm, z3, t0, out.z, n)
    bn_copy(out.y, y3, n)
    return 0
}

fn bn_ct_swap(mut a: i64_buf, mut b: i64_buf, swap: int, n: int) -> int {
    let mask = 0 - (swap & 1)
    mut i = 0
    while i < n {
        let d = (a[i] ^ b[i]) & mask
        a[i] = a[i] ^ d
        b[i] = b[i] ^ d
        i += 1
    }
    return 0
}

fn jac_ct_swap(mut a: JacPt, mut b: JacPt, swap: int, n: int) -> int {
    bn_ct_swap(a.x, b.x, swap, n)
    bn_ct_swap(a.y, b.y, swap, n)
    bn_ct_swap(a.z, b.z, swap, n)
    return 0
}

fn jac_zero(mut p: JacPt, n: int) -> int {
    bn_zero(p.x, n)
    bn_zero(p.y, n)
    bn_zero(p.z, n)
    return 0
}

// Zero-branch Montgomery ladder scalar multiplication out = k * (px_m, py_m) using complete projective RCB formulas.
fn ecc_scalarmult_mont(mut c: EccCurve, k: i64_buf, px_m: i64_buf, py_m: i64_buf, mut out_x: i64_buf, mut out_y: i64_buf) -> int {
    let n = c.n
    mut r0 = jac_inf(n)
    mut r1 = jac_inf(n)
    mut sum = jac_inf(n)
    mut dbl = jac_inf(n)
    // Projective infinity = (0 : 1 : 0)
    bn_copy(r0.y, c.pone, n)
    bn_copy(r1.x, px_m, n)
    bn_copy(r1.y, py_m, n)
    bn_copy(r1.z, c.pone, n)

    mut bi = n * 16 - 1
    while bi >= 0 {
        let bit = bn_get_bit(k, bi)
        jac_ct_swap(r0, r1, bit, n)
        ecc_proj_add(c, r0, r1, sum)
        ecc_proj_dbl(c, r0, dbl)
        jac_copy(r1, sum, n)
        jac_copy(r0, dbl, n)
        jac_ct_swap(r0, r1, bit, n)
        bi -= 1
    }

    jac_zero(r1, n)
    jac_zero(sum, n)
    jac_zero(dbl, n)
    ecc_work_wipe(c.w)
    if bn_is_zero(r0.z, n) != 0 {
        jac_zero(r0, n)
        return 0
    }

    mut z_inv = i64_buf(n); mut xm = i64_buf(n); mut ym = i64_buf(n)
    bn_mont_inv_p(c, r0.z, z_inv)
    bn_mont_mul_p(c, r0.x, z_inv, xm)
    bn_mont_mul_p(c, r0.y, z_inv, ym)
    bn_from_mont_p(c, xm, out_x)
    bn_from_mont_p(c, ym, out_y)
    jac_zero(r0, n)
    bn_zero(z_inv, n); bn_zero(xm, n); bn_zero(ym, n)
    return 1
}

// Check affine point (x, y) is in [0, p-1] and satisfies y^2 == x^3 + a*x + b (mod p).
fn ecc_point_on_curve(mut c: EccCurve, x: i64_buf, y: i64_buf) -> int {
    let n = c.n
    if bn_cmp(x, c.pm, n) >= 0 || bn_cmp(y, c.pm, n) >= 0 { return 0 }
    mut xm = i64_buf(n); mut ym = i64_buf(n)
    mut lhs = i64_buf(n); mut x2 = i64_buf(n); mut x3 = i64_buf(n); mut ax = i64_buf(n); mut rhs = i64_buf(n)
    bn_to_mont_p(c, x, xm)
    bn_to_mont_p(c, y, ym)
    bn_mont_mul_p(c, ym, ym, lhs)
    bn_mont_mul_p(c, xm, xm, x2)
    bn_mont_mul_p(c, x2, xm, x3)
    bn_mont_mul_p(c, c.a_m, xm, ax)
    bn_mod_add(c, c.pm, x3, ax, rhs, n)
    bn_mod_add(c, c.pm, rhs, c.b_m, rhs, n)
    if bn_cmp(lhs, rhs, n) == 0 { return 1 }
    return 0
}

// Compute R = k1*G + k2*Q (affine normal domain). Returns 1 if non-infinity, 0 if infinity.
// Both scalars are read in one pass, adding G, Q or G+Q for each pair of bits. The steps
// depend on the bits: only for verification, where scalars and points are public.
fn ecc_shamir_mul(mut c: EccCurve, k1: i64_buf, k2: i64_buf, qx: i64_buf, qy: i64_buf, mut out_x: i64_buf, mut out_y: i64_buf) -> int {
    let n = c.n
    mut g = jac_inf(n)
    mut q = jac_inf(n)
    mut both = jac_inf(n)
    bn_copy(g.x, c.gx_m, n); bn_copy(g.y, c.gy_m, n); bn_copy(g.z, c.pone, n)
    bn_to_mont_p(c, qx, q.x); bn_to_mont_p(c, qy, q.y); bn_copy(q.z, c.pone, n)
    ecc_proj_add(c, g, q, both)

    // Projective infinity = (0 : 1 : 0). Both formulas may write over their input.
    mut r = jac_inf(n)
    bn_copy(r.y, c.pone, n)
    mut bi = n * 16 - 1
    while bi >= 0 {
        ecc_proj_dbl(c, r, r)
        let b1 = bn_get_bit(k1, bi)
        let b2 = bn_get_bit(k2, bi)
        if b1 != 0 && b2 != 0 { ecc_proj_add(c, r, both, r) }
        else if b1 != 0 { ecc_proj_add(c, r, g, r) }
        else if b2 != 0 { ecc_proj_add(c, r, q, r) }
        bi -= 1
    }
    if bn_is_zero(r.z, n) != 0 { return 0 }

    mut z_inv = i64_buf(n); mut xm = i64_buf(n); mut ym = i64_buf(n)
    bn_mont_inv_p(c, r.z, z_inv)
    bn_mont_mul_p(c, r.x, z_inv, xm)
    bn_mont_mul_p(c, r.y, z_inv, ym)
    bn_from_mont_p(c, xm, out_x)
    bn_from_mont_p(c, ym, out_y)
    return 1
}
