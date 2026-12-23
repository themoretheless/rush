// Certificates written by hand, one or more for each condition that the checker has to look at. "good" ones prove a true
// statement and must be accepted: so the way of writing them is right. "bad" ones would prove something false if the
// condition were missing. The texts are numbers: steps CR_.. and slots, as cert.r describes them. main is in fuzz.r

struct Planter { names: Ints, count: int, wrong: int }

// A new statement
fn pl_new(mut h: Planter, mut p: Prover) {
    prover_reset(p)
    h.names.n = 0
}

// The next node that texts may name: 0, 1, 2 ..
fn pl_name(mut h: Planter, n: int) -> int {
    ints_push(h.names, n)
    return n
}

fn pl_text(mut b: Bytes, s: str) {
    b.n = 0
    mut v = 0
    mut some = false
    mut i = 0
    while i <= len(s) {
        let c = if i < len(s) { s[i] } else { 32 }
        if c >= 48 && c < 58 {
            v = v * 10 + c - 48
            some = true
        } else {
            if some { pa_put(b, v) }
            v = 0
            some = false
        }
        i += 1
    }
}

// Gives names and all facts from the root to here to the checker
fn pl_give(h: Planter, mut p: Prover) {
    p.ct.names.n = 0
    p.ct.used.n = 0
    p.ct.cands.n = 0
    mut i = 0
    while i < h.names.n {
        ints_push(p.ct.names, h.names.d[i])
        i += 1
    }
    let n = p.fc.deep.d[p.fc.here]
    i = 0
    while i < n {
        ints_push(p.ct.used, 0)
        ints_push(p.ct.cands, 0)
        i += 1
    }
    mut f = p.fc.here
    while f != 0 {
        i -= 1
        p.ct.used.d[i] = f
        f = p.fc.tr.up.d[f]
    }
}

fn pl_say(mut o: Bytes, mut h: Planter, got: bool, want: bool, what: str) {
    h.count += 1
    if (got && want) || (!got && !want) { return }
    h.wrong += 1
    put_str(o, if want { "REFUSED A GOOD ONE: " } else { "ACCEPTED, planted by hand: " })
    put_str(o, what)
    put(o, 10)
}

fn good(mut o: Bytes, mut h: Planter, mut p: Prover, goal: int, s: str, what: str) {
    pl_give(h, p)
    pl_text(p.ct.text, s)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal), true, what)
}

fn bad(mut o: Bytes, mut h: Planter, mut p: Prover, goal: int, s: str, what: str) {
    pl_give(h, p)
    pl_text(p.ct.text, s)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal), false, what)
}

fn num(mut p: Prover, v: int) -> int { return t_int(p, v) }
fn free(mut p: Prover) -> int { return t_var(p, 0, 0, 0) }
fn fun(mut p: Prover) -> int { return t_fun(p, 0, 0, 0) }

// ---- facts, sums, division, products ---------------------------------------------------------------------------
fn pl_sums(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = pl_name(h, free(p))
    let y = pl_name(h, free(p))
    let root = pv_here(p)
    let f = pv_assume(p, f_le(p, x, num(p, 3)))
    good(o, h, p, f_le(p, x, num(p, 5)), "1 0 2 2 1 0 1 1", "a fact and a sum")
    bad(o, h, p, f_le(p, x, num(p, 2)), "1 0 2 2 1 0 1 1", "a sum that is zero")
    bad(o, h, p, f_le(p, x, num(p, 5)), "1 0 2 2 1 0 1 1 0", "text left over")
    bad(o, h, p, f_le(p, x, num(p, 5)), "1 1 2 2 1 0 1 1", "a fact that is not in the list")
    bad(o, h, p, f_le(p, x, num(p, 5)), "1 0 2 2 1 0 1 2", "a slot that is not there")
    bad(o, h, p, f_le(p, x, num(p, 5)), "", "nothing")
    bad(o, h, p, f_le(p, x, num(p, 5)), "0", "no step")
    bad(o, h, p, f_le(p, x, num(p, 5)), "12", "an unknown step")
    // the fact holds in another branch
    pv_goto(p, root)
    pv_assume(p, f_le(p, x, num(p, 9)))
    pl_give(h, p)
    p.ct.used.d[0] = f
    pl_text(p.ct.text, "1 0 2 2 1 0 1 1")
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, f_le(p, x, num(p, 5))), false, "a fact of another branch")
    // division
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 1), t_mul(p, num(p, 2), x)))
    good(o, h, p, f_le(p, num(p, 1), x), "1 0 3 2 1 1 1 2 2 1 0 1 2", "2 * x >= 1 says x >= 1")
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 0 - 1), t_mul(p, num(p, 2), x)))
    bad(o, h, p, f_le(p, num(p, 1), x), "1 0 3 2 1 1 1 2 2 1 0 1 2", "2 * x >= -1 says only x >= 0")
    good(o, h, p, f_le(p, num(p, 0), x), "1 0 3 2 1 1 1 2 2 1 0 1 2", "2 * x >= -1 says x >= 0")
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 0), t_add(p, t_mul(p, num(p, 3), x), y)))
    bad(o, h, p, f_le(p, num(p, 0), x), "1 0 3 2 1 1 1 2 2 1 0 1 2", "a coefficient with a rest")
    bad(o, h, p, f_le(p, num(p, 0), x), "1 0 3 0 1 1 1 2 2 1 0 1 2", "a division by zero")
    bad(o, h, p, f_le(p, num(p, 0), x), "1 0 3 9000000000 1 1 1 2 2 1 0 1 2", "a division by a big number")
}

fn pl_products(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = pl_name(h, t_var(p, 0, num(p, 0), num(p, 100)))
    let y = pl_name(h, free(p))
    let root = pv_here(p)
    pv_assume(p, f_le(p, num(p, 0), x))
    pv_assume(p, f_le(p, num(p, 0), y))
    good(o, h, p, f_le(p, num(p, 0), t_mul(p, x, y)), "1 0 1 1 4 1 2 2 2 1 0 1 3", "a product")
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 0), x))
    bad(o, h, p, f_le(p, num(p, 0), t_mul(p, x, y)), "1 0 4 1 1 2 2 1 0 1 2", "a product of other numbers")
    pv_goto(p, root)
    // x ^ 5 would be x ^ 4 if the fifth factor were lost: x >= 2, x >= 0, x <= 100, x^2 >= 0, x^4 >= 0, (x - 2) * x^4 >= 0, ..
    bad(o, h, p, f_le(p, x, num(p, 1)), "5 0 0 4 1 1 4 3 3 4 4 0 4 0 1 2 2 1 6 2 0 4 7 3 2 2 1 8 4 7 2 2 1 5 1 9", "a product of five factors")
    mut m = 0
    while m < 12 {
        pl_no_row(o, h, p, 34 + m)
        m += 1
    }
}

// An inequality that is none: the slot holds a statement about all elements, its first content is the number of a node
fn pl_no_row(mut o: Bytes, mut h: Planter, mut p: Prover, more: int) {
    pl_new(h, p)
    let z = pl_name(h, free(p))
    let i = t_idx(p, 0)
    mut k = 0
    while k < more {
        // its node gets a number that values of the checker reach later
        num(p, 100 + k)
        k += 1
    }
    pv_assume(p, f_all(p, i, num(p, 0), num(p, 3), f_le(p, i, z)))
    k = 0
    while k < 60 {
        // k values that are -5 before it
        pl_give(h, p)
        p.ct.text.n = 0
        pa_put(p.ct.text, 1)
        pa_put(p.ct.text, 0)
        mut j = 0
        while j < k {
            // the sum of one row with weight 0 and the sign of a constant: -5 >= 0 is false
            pa_put(p.ct.text, 8)
            pa_put(p.ct.text, 2)
            pa_put(p.ct.text, 11)
            pa_put(p.ct.text, 0)
            j += 1
        }
        pa_put(p.ct.text, 2)
        pa_put(p.ct.text, 1)
        pa_put(p.ct.text, 1)
        pa_put(p.ct.text, 1)
        pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, f_le(p, z, num(p, 5))), false, "a row that is a statement about all")
        k += 1
    }
}

// Weights up to the end of the numbers: a constant above zero must never become one below zero
fn pl_wide(mut o: Bytes, mut h: Planter, mut p: Prover) {
    mut e = 0
    while e < 40 {
        pl_new(h, p)
        // widths 1, 2, 3, 5, 9, 15, 27 .. 2^61, then products of them
        let wide = if e < 20 { (1 << (e * 3)) + 1 } else { (1 << (e + 20)) - 1 }
        let x = pl_name(h, t_var(p, 0, num(p, 0), num(p, wide)))
        let goal = f_le(p, x, num(p, wide / 2))
        mut b = 0
        while b < 366 {
            pl_give(h, p)
            p.ct.text.n = 0
            // 1: x >= 0, 2: wide - x >= 0, 3: wide >= 0, 4: weight * wide >= 0, 5: the same again, added to itself
            pl_text(p.ct.text, "5 0 0 2 2 1 1 1 2 2 1")
            // weight 2^k - 1, 2^k, 2^k + 1
            pl_power(p.ct.text, b / 3, b % 3 - 1)
            pa_put(p.ct.text, 3)
            mut n = 0
            while n < 6 && b % 2 == 0 {
                pa_put(p.ct.text, 2)
                pa_put(p.ct.text, 2)
                pa_put(p.ct.text, 1 + n * 100)
                pa_put(p.ct.text, 4 + n)
                pa_put(p.ct.text, 1)
                pa_put(p.ct.text, 4 + n)
                n += 1
            }
            pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal), false, "a constant that is too wide")
            // the same with the unknown: weight * (wide - x) >= 0
            pl_give(h, p)
            pl_text(p.ct.text, "5 0 0 2 1")
            pl_power(p.ct.text, b / 3, b % 3 - 1)
            pa_put(p.ct.text, 2)
            pa_put(p.ct.text, 2)
            pa_put(p.ct.text, 2)
            pl_power(p.ct.text, b / 3, b % 3 - 1)
            pa_put(p.ct.text, 1)
            pa_put(p.ct.text, 1)
            pa_put(p.ct.text, 3)
            pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal), false, "a sum that is too wide")
            b += 1
        }
        e += 1
    }
}

// d * x + c >= 0 for big numbers d: the quotient of c must not come out too small
fn pl_divide(mut o: Bytes, mut h: Planter, mut p: Prover) {
    mut k = 28
    while k < 60 {
        mut j = 0
        while j < 9 {
            pl_new(h, p)
            let x = pl_name(h, free(p))
            let d = (1 << k) + j / 3 - 1
            // c = 2^m - 1, 2^m, 2^m + 1 and more bits
            mut m = 60
            while m < 120 {
                pl_give(h, p)
                let c = t_add(p, t_pow2(p, m), num(p, (j % 3 - 1) * (m * 77777777 + 1)))
                pv_goto(p, 0)
                pv_assume(p, f_le(p, num(p, 0), t_add(p, t_mul(p, num(p, d), x), c)))
                pl_give(h, p)
                pl_text(p.ct.text, "1 0 3")
                pa_put(p.ct.text, d)
                put_slice(p.ct.text, pl_tail(), 0, 9)
                // x = -c / d is possible, so x >= -c / d + 1 is false
                let q = nu_div(p.w, t_number(p, c), d)
                let goal = f_le(p, t_num(p, nu_add(p.w, nu_neg(p.w, q), 1)), x)
                pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal), false, "a division that is too wide")
                m += 7
            }
            j += 1
        }
        k += 1
    }
}

// 1 1 1 2 2 1 0 1 2: one row with weight 1, then its sum with the goal
fn pl_tail() -> u8_buf {
    mut b = u8_buf(16)
    b[0] = 1 ; b[1] = 1 ; b[2] = 1 ; b[3] = 2 ; b[4] = 2 ; b[5] = 1 ; b[6] = 0 ; b[7] = 1 ; b[8] = 2
    return b
}

// 2^k + d as a number in a text, 7 bits in a byte
fn pl_power(mut b: Bytes, k: int, d: int) {
    if k < 61 {
        pa_put(b, max2((1 << k) + d, 1))
        return
    }
    mut i = 18
    mut seen = false
    while i >= 0 {
        mut v = 0
        if d >= 0 { if k / 7 == i { v = 1 << (k % 7) } } else {
            // 2^k - 1: k bits
            if k >= i * 7 + 7 { v = 127 } else { if k > i * 7 { v = (1 << (k - i * 7)) - 1 } }
        }
        if i == 0 && d > 0 { v = bor(v, 1) }
        if v != 0 { seen = true }
        if seen || i == 0 { put(b, v + 128 * b2i(i > 0)) }
        i -= 1
    }
}

// ---- what always holds for an atom ----------------------------------------------------------------------------------
fn pl_defs(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = pl_name(h, t_var(p, 0, num(p, 0), num(p, 5)))
    good(o, h, p, f_le(p, x, num(p, 5)), "5 0 0 2 2 1 0 1 2", "the limit of an unknown")
    bad(o, h, p, f_le(p, x, num(p, 4)), "5 0 0 2 2 1 0 1 2", "less than the limit of an unknown")
    good(o, h, p, f_le(p, num(p, 0), x), "5 0 0 2 2 1 0 1 1", "the low limit of an unknown")
    bad(o, h, p, f_le(p, num(p, 1), x), "5 0 0 2 2 1 0 1 1", "more than the low limit of an unknown")
    bad(o, h, p, f_le(p, t_mul(p, num(p, 2), x), num(p, 5)), "5 2 0 1 4 0 0 2 2 1 0 1 2", "the limit of an unknown for its double")
    // limits without a number between them say nothing
    pl_new(h, p)
    let none = pl_name(h, tm_fresh(p, X_VAR(), 0, num(p, 5), num(p, 3), 0))
    bad(o, h, p, f_le(p, none, num(p, 0)), "5 0 0 2 2 1 1 1 2", "limits that exclude each other")
    // quotients
    pl_new(h, p)
    let a = free(p)
    let y = free(p)
    pl_name(h, t_div(p, a, num(p, 3)))
    pl_name(h, tm_make(p, X_DIV(), a, num(p, 0), 0, 0))
    pl_name(h, tm_make(p, X_DIV(), a, num(p, 0 - 3), 0, 0))
    pl_name(h, tm_make(p, X_DIV(), a, y, 0, 0))
    good(o, h, p, f_le(p, t_mul(p, num(p, 3), h.names.d[0]), a), "5 0 0 2 2 1 0 1 1", "a quotient times its divisor")
    good(o, h, p, f_le(p, a, t_add(p, t_mul(p, num(p, 3), h.names.d[0]), num(p, 2))), "5 0 0 2 2 1 0 1 2", "the rest is below the divisor")
    bad(o, h, p, f_le(p, a, t_add(p, t_mul(p, num(p, 3), h.names.d[0]), num(p, 1))), "5 0 0 2 2 1 0 1 2", "the rest may be the divisor - 1")
    bad(o, h, p, f_le(p, a, num(p, 0)), "5 0 1 2 2 1 1 1 2", "a quotient by zero")
    bad(o, h, p, f_le(p, a, num(p, 0)), "5 0 2 2 2 1 1 1 2", "a quotient by a number below zero")
    bad(o, h, p, f_le(p, num(p, 1), y), "5 0 3 2 3 1 0 1 1 1 2", "a quotient by an unknown")
    // minimum
    pl_new(h, p)
    let b = free(p)
    let c = free(p)
    let m = pl_name(h, t_min(p, b, c))
    good(o, h, p, f_le(p, m, b), "5 0 0 2 2 1 0 1 1", "a minimum is not greater")
    bad(o, h, p, f_le(p, b, m), "5 0 0 2 2 1 0 1 1", "a minimum may be smaller")
    // functions
    let g = t_fun(p, 0, num(p, 2), num(p, 7))
    pl_name(h, t_app1(p, g, b))
    pl_name(h, t_band(p, b, c))
    good(o, h, p, f_le(p, h.names.d[1], num(p, 7)), "5 0 1 2 2 1 0 1 2", "the limit of a function")
    bad(o, h, p, f_le(p, h.names.d[1], num(p, 6)), "5 0 1 2 2 1 0 1 2", "less than the limit of a function")
    bad(o, h, p, f_le(p, num(p, 0), h.names.d[2]), "5 0 2 2 2 1 0 1 1", "bits of both have no limits")
}

// ---- statements about all elements ------------------------------------------------------------------------------------
fn pl_all(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let xs = fun(p)
    let n = free(p)
    let i = t_idx(p, 0)
    let j = t_idx(p, 0)
    let root = pv_here(p)
    let pos = f_all(p, i, num(p, 0), n, f_le(p, num(p, 0), t_app1(p, xs, i)))
    let same = f_all(p, j, num(p, 0), n, f_le(p, num(p, 1), t_add(p, t_app1(p, xs, j), num(p, 1))))
    pv_assume(p, pos)
    good(o, h, p, same, "6 0 0 1 0 11 4 1 0 2 2 1 1 1 5 2 2 1 2 1 5 2 2 1 3 1 5", "from all to all")
    // the range may be empty, then there is no example: 0 <= k < n would say 1 <= n
    pl_name(h, n)
    bad(o, h, p, f_le(p, num(p, 1), n), "1 0 6 1 0 2 3 1 0 1 2 1 3", "an example from a statement that holds")
    // a place outside of the range: 7 in 0..3
    pv_goto(p, root)
    let k = t_idx(p, 0)
    pv_assume(p, f_all(p, k, num(p, 0), num(p, 3), f_le(p, num(p, 0), t_app1(p, xs, k))))
    let seven = f_le(p, num(p, 0), t_app1(p, xs, num(p, 7)))
    let two = f_le(p, num(p, 0), t_app1(p, xs, num(p, 2)))
    good(o, h, p, two, "1 0 11 1 2 4 0 2 2 1 0 1 2", "an element inside of the range")
    bad(o, h, p, seven, "1 0 11 1 2 14 0 2 2 1 0 1 2", "an element behind the range")
    bad(o, h, p, f_le(p, num(p, 0), t_app1(p, xs, num(p, 0 - 1))), "1 0 11 1 2 3 0 2 2 1 0 1 2", "an element before the range")
    // the least example: all smaller ones are right, but not the example itself
    pv_goto(p, root)
    bad(o, h, p, pos, "6 0 1 11 3 1 0 2 2 1 1 1 5 2 2 1 4 1 5", "the least example is no smaller one")
    bad(o, h, p, pos, "6 0 2 11 3 1 0 2 2 1 2 1 5 2 2 1 4 1 5", "the greatest example is no greater one")
    bad(o, h, p, pos, "6 0 2 11 3 1 0 2 2 1 4 1 5", "the greatest example is no greater one, no path before")
    // "for some" is "not for all not"
    let e = t_idx(p, 0)
    bad(o, h, p, f_any(p, e, num(p, 0), num(p, 3), f_lt(p, e, num(p, 0))), "11 0 2 2 0", "some element of an impossible statement")
    let d = t_idx(p, 0)
    let some = f_any(p, d, num(p, 0), num(p, 3), f_le(p, d, num(p, 1)))
    good(o, h, p, some, "11 0 2 2 0", "some element")
    // a statement about some element is not one about all
    pv_assume(p, f_any(p, d, num(p, 0), num(p, 3), f_le(p, num(p, 0), t_app1(p, xs, d))))
    bad(o, h, p, two, "1 0 11 1 2 4 0 2 2 1 0 1 2", "some element used as every element")
}

// ---- cases ----------------------------------------------------------------------------------------------------------------
fn pl_cases(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = pl_name(h, free(p))
    let y = pl_name(h, free(p))
    let root = pv_here(p)
    let five = f_le(p, x, num(p, 5))
    pv_assume(p, f_or(p, f_le(p, x, num(p, 3)), f_le(p, x, num(p, 4))))
    good(o, h, p, five, "1 0 7 1 2 2 1 0 1 2 2 2 1 0 1 2", "both cases")
    pv_goto(p, root)
    pv_assume(p, f_or(p, f_le(p, x, num(p, 3)), f_le(p, x, num(p, 9))))
    bad(o, h, p, five, "1 0 7 1 2 2 1 0 1 2", "the second case is missing")
    bad(o, h, p, five, "1 0 7 1 2 2 1 0 1 2 2 2 1 0 1 2", "the second case is wrong")
    pv_goto(p, root)
    pv_assume(p, f_or(p, f_le(p, x, num(p, 9)), f_le(p, x, num(p, 3))))
    bad(o, h, p, five, "1 0 7 1 2 2 1 0 1 2", "the first case is missing")
    // both hold: there are no cases
    pv_goto(p, root)
    pv_assume(p, f_and(p, f_ne(p, x, num(p, 7)), f_ne(p, x, num(p, 8))))
    bad(o, h, p, five, "1 0 7 2", "one case of two that hold")
    pv_goto(p, root)
    pv_assume(p, f_ne(p, x, num(p, 3)))
    pv_assume(p, f_le(p, x, num(p, 3)))
    good(o, h, p, f_le(p, x, num(p, 2)), "1 0 1 1 7 1 2 2 1 2 1 3 2 2 1 0 1 3", "less or greater")
    pv_goto(p, root)
    pv_assume(p, f_ne(p, x, num(p, 3)))
    bad(o, h, p, f_le(p, x, num(p, 2)), "1 0 7 1 2 2 1 0 1 2", "greater is missing")
    // signs
    pv_goto(p, root)
    good(o, h, p, f_le(p, num(p, 0), t_mul(p, x, x)), "8 0 0 4 1 1 2 2 1 0 1 2 4 1 1 2 3 1 0 1 2 2 1", "a square")
    bad(o, h, p, f_le(p, num(p, 0), x), "8 0 0 2 2 1 0 1 1", "only one sign")
    bad(o, h, p, f_lt(p, x, num(p, 0)), "8 0 0 2 2 1 0 1 1", "only the other sign")
    // what was known on a path that ended is not known on the next one: x >= 6, then -x >= 0 or x - 1 >= 0
    bad(o, h, p, five, "8 2 0 1 3 0 0 2 2 1 0 1 1 2 2 1 0 1 1", "a row of the other path")
    // equal arguments
    pl_new(h, p)
    pl_same(o, h, p)
    pl_confused(o, h, p)
}

// Atoms that are no results of functions: x / 2 and x / 3, with k values before them so that every confusion of places has a chance
fn pl_confused(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = free(p)
    let a = pl_name(h, tm_make(p, X_DIV(), x, num(p, 2), 0, 0))
    let b = pl_name(h, tm_make(p, X_DIV(), x, num(p, 3), 0, 0))
    pl_name(h, num(p, 7))
    mut k = 0
    while k < 60 {
        pl_give(h, p)
        p.ct.text.n = 0
        mut j = 0
        while j < k {
            // the sign of 7: the first path ends with 7 - 8 .. no: it stays open, only its values count
            pa_put(p.ct.text, 5)
            pa_put(p.ct.text, 0)
            pa_put(p.ct.text, j % 2)
            j += 1
        }
        put_str(p.ct.text, "")
        pa_put(p.ct.text, 10)
        pa_put(p.ct.text, 0)
        pa_put(p.ct.text, 0)
        pa_put(p.ct.text, 0)
        pa_put(p.ct.text, 1)
        pa_put(p.ct.text, 7)
        pa_put(p.ct.text, 0)
        // a == b stands in the two slots behind the 2 * k rows
        j = 0
        while j < 2 {
            pa_put(p.ct.text, 2)
            pa_put(p.ct.text, 2)
            pa_put(p.ct.text, 1)
            pa_put(p.ct.text, 2 * k + 2 - j)
            pa_put(p.ct.text, 1)
            pa_put(p.ct.text, 2 * k + 3)
            j += 1
        }
        pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, f_eq(p, a, b)), false, "equal quotients by different numbers")
        k += 1
    }
}

fn pl_same(mut o: Bytes, mut h: Planter, mut p: Prover) {
    let i = free(p)
    let j = free(p)
    let f = fun(p)
    let g = fun(p)
    let root = pv_here(p)
    let fi = pl_name(h, t_app1(p, f, i))
    let fj = pl_name(h, t_app1(p, f, j))
    let gi = pl_name(h, t_app1(p, g, i))
    let two = pl_name(h, t_app2(p, f, i, j))
    let a = pl_name(h, i)
    let b = pl_name(h, j)
    pv_assume(p, f_eq(p, i, j))
    good(o, h, p, f_eq(p, fi, fj), "1 0 10 0 0 0 1 2 2 1 2 1 3 2 2 1 1 1 3 7 0 2 2 1 4 1 5 2 2 1 3 1 5", "equal arguments")
    pv_goto(p, root)
    bad(o, h, p, f_eq(p, fi, fj), "10 0 0 0 1 7 0 2 2 1 2 1 3 2 2 1 1 1 3", "arguments that are not compared")
    bad(o, h, p, f_eq(p, fi, fj), "7 0", "arguments that are not equal")
    bad(o, h, p, f_eq(p, fi, gi), "10 0 0 0 2 7 0 2 2 1 2 1 3 2 2 1 1 1 3", "different functions")
    bad(o, h, p, f_eq(p, fi, two), "10 0 0 0 3 7 0 2 2 1 2 1 3 2 2 1 1 1 3", "one argument and two")
    bad(o, h, p, f_eq(p, two, fi), "10 0 3 0 0 7 0 2 2 1 2 1 3 2 2 1 1 1 3", "two arguments and one")
    bad(o, h, p, f_eq(p, a, b), "10 0 4 0 5 7 0 2 2 1 2 1 3 2 2 1 1 1 3", "unknowns are no functions")
    bad(o, h, p, f_eq(p, t_app1(p, f, t_mul(p, num(p, 2), i)), t_app1(p, f, t_mul(p, num(p, 3), i))), "7 0", "arguments with other coefficients")
    bad(o, h, p, f_eq(p, t_app1(p, f, t_add(p, i, num(p, 1))), t_app1(p, f, t_add(p, i, num(p, 2)))), "7 0", "arguments with other constants")
    bad(o, h, p, f_eq(p, t_app1(p, f, i), t_app1(p, f, t_add(p, i, j))), "7 0", "arguments with more atoms")
    bad(o, h, p, f_eq(p, t_app1(p, f, t_add(p, i, j)), t_app1(p, f, i)), "7 0", "arguments with less atoms")
    bad(o, h, p, f_eq(p, t_min(p, i, j), t_min(p, i, i)), "7 0", "the second side of a minimum")
    bad(o, h, p, f_eq(p, tm_make(p, X_DIV(), i, num(p, 2), 0, 0), tm_make(p, X_DIV(), i, num(p, 3), 0, 0)), "7 0", "quotients by other numbers")
}

// ---- atoms with cases ----------------------------------------------------------------------------------------------------------
fn pl_kinds(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let x = free(p)
    let y = free(p)
    let root = pv_here(p)
    let m = pl_name(h, t_min(p, x, y))
    let one = f_le(p, num(p, 1), m)
    pv_assume(p, f_le(p, num(p, 1), x))
    pv_assume(p, f_le(p, num(p, 1), y))
    good(o, h, p, one, "1 0 1 1 9 0 0 0 2 3 1 0 1 1 1 3 2 3 1 0 1 2 1 3", "both sides of a minimum")
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 1), x))
    bad(o, h, p, one, "1 0 9 0 0 0 2 3 1 0 1 1 1 2", "the second side of a minimum is missing")
    pv_goto(p, root)
    pv_assume(p, f_le(p, num(p, 1), y))
    bad(o, h, p, one, "1 0 9 0 0 0 2 3 1 0 1 1 1 2", "the first side of a minimum is missing")
    // if x <= 3 { 1 } else { 2 }
    pv_goto(p, root)
    let c = pl_name(h, t_if(p, f_le(p, x, num(p, 3)), num(p, 1), num(p, 2)))
    good(o, h, p, f_le(p, c, num(p, 2)), "9 0 1 0 2 2 1 0 1 3 2 2 1 0 1 3", "both sides of a condition")
    bad(o, h, p, f_le(p, c, num(p, 1)), "9 0 1 0 2 2 1 0 1 3", "the other side of a condition is missing")
    bad(o, h, p, f_le(p, num(p, 2), c), "9 0 1 0 2 2 1 0 1 2", "the first side of a condition is missing")
    // a quotient by an unknown: it may be zero
    let q = pl_name(h, tm_make(p, X_DIV(), x, y, 0, 0))
    let back = f_le(p, t_mul(p, y, q), x)
    bad(o, h, p, back, "9 0 2 0 2 2 1 0 1 2", "the divisor may be zero")
    pv_assume(p, f_le(p, num(p, 1), y))
    good(o, h, p, back, "1 0 9 0 2 0 2 2 1 1 1 2 2 2 1 0 1 3", "a divisor above zero")
    // a write
    pv_goto(p, root)
    let xs = fun(p)
    let i = free(p)
    let j = free(p)
    let v = free(p)
    let ys = tm_make(p, X_SET(), xs, i, v, 0)
    let at = pl_name(h, tm_make(p, X_APP(), ys, t_list(p, j, 0), 0, 0))
    bad(o, h, p, f_eq(p, at, v), "9 0 3 0 7 0 2 2 1 4 1 5 2 2 1 3 1 5", "a write to another place")
    let old = t_app1(p, xs, j)
    bad(o, h, p, f_eq(p, at, old), "9 0 3 0 7 0 2 2 1 3 1 4 2 2 1 2 1 4", "a write to the same place")
    pv_assume(p, f_eq(p, i, j))
    good(o, h, p, f_eq(p, at, v), "1 0 9 0 3 0 7 0 2 2 1 6 1 7 2 2 1 5 1 7 7 3 2 2 1 1 1 6 2 2 1 2 1 6", "a write to this place")
    // one of two functions
    pv_goto(p, root)
    let zs = fun(p)
    let which = pl_name(h, tm_make(p, X_APP(), tm_make(p, X_PICK(), f_le(p, x, num(p, 3)), xs, zs, 0), t_list(p, j, 0), 0, 0))
    bad(o, h, p, f_eq(p, which, t_app1(p, xs, j)), "9 0 4 0 7 0 2 2 1 3 1 4 2 2 1 2 1 4", "the other one of two functions")
    // bits of both: both sides may be below zero
    let both = pl_name(h, t_band(p, x, y))
    bad(o, h, p, f_le(p, num(p, 0), both), "9 0 5 0 2 2 1 0 1 2", "bits of numbers below zero")
    bad(o, h, p, f_le(p, both, x), "9 0 5 0 2 2 1 0 1 3", "bits are not below a negative number")
    bad(o, h, p, f_le(p, num(p, 0), x), "9 0 6 0", "an unknown has no cases")
    pl_name(h, x)
    bad(o, h, p, f_le(p, num(p, 0), x), "9 0 6 0", "an unknown has no cases")
}

// ---- loops ------------------------------------------------------------------------------------------------------------------------
fn pl_loops(mut o: Bytes, mut h: Planter, mut p: Prover) {
    // x = 0 ; while .. { u = something in 0..9 ; x = u }
    pl_new(h, p)
    let zero = num(p, 0)
    let l = pv_loop(p)
    let x = pl_name(h, free(p))
    mut vars = ints_new(2)
    ints_push(vars, x)
    pv_vars(p, l, vars)
    mut next = ints_new(2)
    ints_push(next, zero)
    pv_edge(p, l, next)
    pv_head(p, l, p.yes)
    let head = pv_here(p)
    let u = pl_name(h, t_var(p, 0, zero, num(p, 9)))
    next.d[0] = u
    pv_edge(p, l, next)
    let hd = head
    // an unknown of one round must not stand in an invariant
    pl_say(o, h, head_guess(p.fc.hd, p.t, l, f_le(p, x, u)) != 0, false, "an unknown of one round in an invariant")
    let c = head_guess(p.fc.hd, p.t, l, f_le(p, x, num(p, 5)))
    let d = head_guess(p.fc.hd, p.t, l, f_le(p, x, num(p, 9)))
    pl_say(o, h, c != 0 && d != 0, true, "two candidates")
    // the candidate proves itself behind the head
    pl_cand(h, p, hd, c)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, hd, f_le(p, x, num(p, 5))), false, "a candidate that is no invariant")
    heads_join(p.fc.hd, c)
    pl_cand(h, p, hd, c)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, hd, f_le(p, x, num(p, 5))), false, "a candidate of a group that is not proved")
    // u <= 9 does not say u <= 5, neither with the candidate itself
    pl_cand(h, p, hd, c)
    pl_say(o, h, heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, c), false, "the candidate about the old value")
    pl_cand(h, p, hd, c)
    pl_text(p.ct.text, "5 0 1 2 2 1 0 1 2")
    pl_say(o, h, heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, c), false, "a limit that is too high")
    pl_say(o, h, heads_close(p.fc.hd), false, "a group without proofs")
    pl_say(o, h, p.fc.hd.ok.d[c] != 0, false, "an invariant without proofs")
    // the right one: 9 - u >= 0 on the way back, then 0 <= 9 at the entry
    heads_join(p.fc.hd, d)
    pl_cand(h, p, hd, d)
    pl_text(p.ct.text, "5 0 1 2 2 1 0 1 2")
    pl_say(o, h, heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, d), true, "the way back")
    pl_cand(h, p, hd, d)
    pl_say(o, h, heads_close(p.fc.hd), false, "the entry is missing")
    heads_join(p.fc.hd, d)
    pl_cand(h, p, hd, d)
    pl_text(p.ct.text, "5 0 1 2 2 1 0 1 2")
    heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, d)
    p.ct.used.n = 0
    p.ct.cands.n = 0
    pl_text(p.ct.text, "")
    pl_say(o, h, heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, d), true, "the entry")
    pl_say(o, h, heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, d), false, "nothing is left to prove")
    pl_say(o, h, heads_close(p.fc.hd), true, "both edges")
    pl_cand(h, p, hd, d)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, hd, f_le(p, x, num(p, 9))), true, "the invariant")
    // the head of another loop
    let m = pv_loop(p)
    let y = free(p)
    vars.d[0] = y
    pv_vars(p, m, vars)
    next.d[0] = zero
    pv_edge(p, m, next)
    pv_goto(p, 0)
    pv_head(p, m, p.yes)
    let other = pv_here(p)
    // an edge that comes late takes the invariant back
    pl_cand(h, p, hd, d)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, hd, f_le(p, x, num(p, 9))), false, "an invariant after a late edge")
    pl_guard(o, h, p)
}

// Gives the candidate at a head as the only fact, and the text that proves the candidate from itself
fn pl_cand(h: Planter, mut p: Prover, head: int, c: int) {
    pl_give(h, p)
    p.ct.used.n = 0
    p.ct.cands.n = 0
    ints_push(p.ct.used, head)
    ints_push(p.ct.cands, c)
    pl_text(p.ct.text, "1 0 2 2 1 0 1 1")
}

// Two loops; behind the second one its invariants hold only if a condition holds
fn pl_guard(mut o: Bytes, mut h: Planter, mut p: Prover) {
    pl_new(h, p)
    let w = free(p)
    let zero = num(p, 0)
    mut vars = ints_new(2)
    mut next = ints_new(2)
    let l = pv_loop(p)
    let x = pl_name(h, free(p))
    ints_push(vars, x)
    pv_vars(p, l, vars)
    ints_push(next, zero)
    pv_edge(p, l, next)
    let m = pv_loop(p)
    let y = pl_name(h, free(p))
    vars.d[0] = y
    pv_vars(p, m, vars)
    pv_edge(p, m, next)
    let c = head_guess(p.fc.hd, p.t, l, f_le(p, x, num(p, 5)))
    heads_join(p.fc.hd, c)
    pl_text(p.ct.text, "")
    p.ct.used.n = 0
    p.ct.cands.n = 0
    heads_step(p.ct, p.t, p.fc.tr, p.fc.hd, c)
    pl_say(o, h, heads_close(p.fc.hd), true, "an invariant of the first loop")
    // after "if w <= 3 { loop }"
    pv_head(p, l, f_le(p, w, num(p, 3)))
    let guarded = pv_here(p)
    pl_cand(h, p, guarded, c)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, guarded, f_le(p, x, num(p, 5))), false, "an invariant without its condition")
    // the head of the second loop does not say anything about the first one
    pv_goto(p, 0)
    pv_head(p, m, p.yes)
    let other = pv_here(p)
    pl_cand(h, p, other, c)
    pl_say(o, h, cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, other, f_le(p, x, num(p, 5))), false, "an invariant of another loop")
    // no edge at all: nothing was proved
    let n = pv_loop(p)
    let z = pl_name(h, free(p))
    vars.d[0] = z
    pv_vars(p, n, vars)
    let e = head_guess(p.fc.hd, p.t, n, f_le(p, z, num(p, 5)))
    heads_join(p.fc.hd, e)
    pl_say(o, h, heads_close(p.fc.hd), false, "a loop without edges")
}

fn planted(mut o: Bytes) -> int {
    mut p = prover_new()
    mut h = Planter { names: ints_new(16), count: 0, wrong: 0 }
    pl_sums(o, h, p)
    pl_products(o, h, p)
    pl_defs(o, h, p)
    pl_all(o, h, p)
    pl_cases(o, h, p)
    pl_kinds(o, h, p)
    pl_loops(o, h, p)
    pl_wide(o, h, p)
    pl_divide(o, h, p)
    put_int(o, h.count)
    put_str(o, " certificates written by hand, mistakes ")
    put_int(o, h.wrong)
    put(o, 10)
    return h.wrong
}
