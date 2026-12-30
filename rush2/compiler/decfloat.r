// Decimal text to binary floating point, correctly rounded, with integers only.
// A big number is an Ints of digits of 30 bits, lowest first.

fn big_set(mut x: Ints, v: int) {
    x.n = 0
    mut r = v
    while r != 0 {
        ints_push(x, r & 1073741823)
        r = r >> 30
    }
}

fn big_muladd(mut x: Ints, m: int, a: int) {
    mut carry = a
    for i in irange(0, x.n) {
        let t = x.d[i] * m + carry
        x.d[i] = t & 1073741823
        carry = t >> 30
    }
    while carry != 0 {
        ints_push(x, carry & 1073741823)
        carry = carry >> 30
    }
}

fn big_bits(x: Ints) -> int {
    if x.n == 0 { return 0 }
    mut top = x.d[x.n - 1]
    mut b = 0
    while top != 0 {
        b += 1
        top = top >> 1
    }
    return (x.n - 1) * 30 + b
}

fn big_shl(mut x: Ints, bits: int) {
    let words = bits / 30
    let rest = bits % 30
    if rest != 0 { big_muladd(x, 1 << rest, 0) }
    if words == 0 || x.n == 0 { return }
    let n = x.n
    for i in irange(0, words) { ints_push(x, 0) }
    mut i = n - 1
    while i >= 0 {
        x.d[i + words] = x.d[i]
        i -= 1
    }
    for j in irange(0, words) { x.d[j] = 0 }
}

fn big_less(a: Ints, b: Ints) -> bool {
    if a.n != b.n { return a.n < b.n }
    mut i = a.n - 1
    while i >= 0 {
        if a.d[i] != b.d[i] { return a.d[i] < b.d[i] }
        i -= 1
    }
    return false
}

fn big_sub(mut a: Ints, b: Ints) {
    mut borrow = 0
    for i in irange(0, a.n) {
        mut t = a.d[i] - borrow
        if i < b.n { t -= b.d[i] }
        borrow = 0
        if t < 0 {
            t += 1073741824
            borrow = 1
        }
        a.d[i] = t
    }
    while a.n > 0 && a.d[a.n - 1] == 0 { a.n -= 1 }
}

// The top `keep` bits of num / den with a last bit that is 1 when anything is left; out: mantissa, exponent (value = mantissa * 2^exponent)
fn big_ratio(mut num: Ints, mut den: Ints, keep: int, mut out: Ints) {
    let shift = keep + 1 - (big_bits(num) - big_bits(den))
    if shift > 0 { big_shl(num, shift) }
    if shift < 0 { big_shl(den, 0 - shift) }
    // now 2^keep < num / den < 2^(keep + 2): subtract and shift, one bit a step
    big_shl(den, keep + 1)
    mut q = 0
    mut i = 0
    big_norm(num)
    while i <= keep + 1 {
        q = q << 1
        if !big_less(num, den) {
            big_sub(num, den)
            q += 1
        }
        big_muladd(num, 2, 0)
        i += 1
    }
    if num.n > 0 { q = bor(q, 1) }
    out.n = 0
    ints_push(out, q)
    ints_push(out, 0 - shift)
}

fn big_norm(mut x: Ints) { while x.n > 0 && x.d[x.n - 1] == 0 { x.n -= 1 } }

// Bits of the nearest floating number: `mant` bits of mantissa without the hidden one, smallest exponent `low`, largest `high`
fn round_bits(q: int, e: int, mant: int, low: int, high: int) -> int {
    if q == 0 { return 0 }
    mut top = 0
    mut t = q
    while t != 0 {
        top += 1
        t = t >> 1
    }
    mut drop = top - (mant + 1)
    if e + drop < low { drop = low - e }
    mut m = q
    mut exp = e
    if drop > 0 {
        if drop > 62 { return 0 }
        let rest = q & ((1 << drop) - 1)
        m = q >> drop
        exp = e + drop
        let half = 1 << (drop - 1)
        if rest > half || (rest == half && (m & 1) == 1) { m += 1 }
        if m == (1 << (mant + 1)) {
            m = m >> 1
            exp += 1
        }
    } else {
        m = q << (0 - drop)
        exp = e + drop
    }
    if m == 0 { return 0 }
    if m < (1 << mant) { return m }
    if exp > high { return (high - low + 2) << mant }
    return ((exp - low + 1) << mant) + (m - (1 << mant))
}

// Fifteen digits fit in 50 bits. Generate enough quotient bits for
// both formats independently, including a sticky bit for inexact ties.
fn dec_short(d: u8_buf, at: int, to: int, mut out: Ints) -> bool {
    if to - at > 16 { return false }
    mut num = 0
    mut den = 1
    mut dot = false
    mut digits = 0
    for i in irange(at, to) {
        let c = d[i]
        if c == 46 { dot = true }
        else {
            if c < 48 || c > 57 { return false }
            digits += 1
            if digits > 15 { return false }
            num = num * 10 + c - 48
            if dot { den *= 10 }
        }
    }
    mut q = num / den
    mut rem = num % den
    mut e = 0
    while rem != 0 && q < (1 << 57) {
        let shift = min2(12, clz64(q) - 6)
        rem = rem << shift
        q = (q << shift) + rem / den
        rem = rem % den
        e -= shift
    }
    if rem != 0 { q = bor(q, 1) }
    out.n = 0
    ints_push(out, round_bits(q, e, 52, 0 - 1074, 971))
    ints_push(out, round_bits(q, e, 23, 0 - 149, 104))
    return true
}

// text d[at..to] holds digits, _ . e +- ; out: bits as f64, bits as f32
fn dec_float(d: u8_buf, at: int, to: int, mut out: Ints) {
    if dec_short(d, at, to, out) { return }
    mut num = ints_new(32)
    mut den = ints_new(32)
    mut digits = 0
    mut exp10 = 0
    mut dot = false
    mut dropped = false
    mut i = at
    while i < to {
        let c = d[i]
        if c >= 48 && c <= 57 {
            if digits < 800 {
                if digits > 0 || c != 48 {
                    big_muladd(num, 10, c - 48)
                    digits += 1
                }
                if dot { exp10 -= 1 }
            } else {
                if c != 48 { dropped = true }
                if !dot { exp10 += 1 }
            }
        } else {
            if c == 46 { dot = true } else { if c != 95 { break } }
        }
        i += 1
    }
    if i < to {
        mut e = 0
        mut neg = false
        i += 1
        while i < to {
            let c = d[i]
            if c == 45 { neg = true }
            if c >= 48 && c <= 57 && e < 100000 { e = e * 10 + c - 48 }
            i += 1
        }
        if neg { exp10 -= e } else { exp10 += e }
    }
    out.n = 0
    if num.n == 0 || exp10 + digits < 0 - 400 {
        ints_push(out, 0)
        ints_push(out, 0)
        return
    }
    if exp10 + digits > 400 {
        ints_push(out, 2047 << 52)
        ints_push(out, 255 << 23)
        return
    }
    if dropped { big_muladd(num, 10, 1) ; exp10 -= 1 }
    big_set(den, 1)
    while exp10 > 0 {
        big_muladd(num, 10, 0)
        exp10 -= 1
    }
    while exp10 < 0 {
        big_muladd(den, 10, 0)
        exp10 += 1
    }
    mut r = ints_new(4)
    big_ratio(num, den, 58, r)
    ints_push(out, round_bits(r.d[0], r.d[1], 52, 0 - 1074, 971))
    ints_push(out, round_bits(r.d[0], r.d[1], 23, 0 - 149, 104))
}
