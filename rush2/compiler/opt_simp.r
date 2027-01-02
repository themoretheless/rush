// Folding and algebra: one instruction at a time, operands are already as simple
// as they get. A rule answers with
//   a value that is the same (the instruction is not needed any more),
//   NO     nothing to do,
//   AGAIN  the instruction was rewritten in place; it is worth another look.
// New instructions come from the mk_ functions of opt_gvn.r, which number them, so a rule
// never makes a second copy of something that exists.
//
// Canonical forms, on which the rules, the later passes and the back ends may rely:
//   constants stand on the right (checked operations keep the order of the source);
//   x - c is x + -c, x * 2^k is x << k, x + x is x << 1;
//   constants move outwards: (x + c) + y is (x + y) + c;
//   zero extension from 8 or 16 bits is an "and";
//   comparisons with constants use lt, gt, ult, ugt, eq, ne, and le 0, ge 0;
//   the negation of a truth value is xor 1.

fn NO() -> int { return 0 - 1 }
fn AGAIN() -> int { return 0 - 2 }

fn is_constant(m: Ir, v: int) -> bool { return m.ins.op[v] == O_CONST() }
fn equals(m: Ir, v: int, x: int) -> bool { return m.ins.op[v] == O_CONST() && m.ins.x[v] == x }
fn is_opc(m: Ir, v: int, op: int) -> bool { return m.ins.op[v] == op && m.ins.op[m.ins.b[v]] == O_CONST() }
fn is_int(ty: int) -> bool { return ty == T_I32() || ty == T_I64() }
fn is_flt(ty: int) -> bool { return ty == T_F32() || ty == T_F64() }

// The value of the constant that is the right operand
fn right_num(m: Ir, v: int) -> int { return m.ins.x[m.ins.b[v]] }

fn has_operands(m: Ir, v: int, x: int, y: int) -> bool {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    return (a == x && b == y) || (a == y && b == x)
}

// The other operand of a two operand instruction, or -1 when x is none of them
fn other_operand(m: Ir, v: int, x: int) -> int {
    if m.ins.a[v] == x { return m.ins.b[v] }
    if m.ins.b[v] == x { return m.ins.a[v] }
    return 0 - 1
}

fn one_use(o: Opt, v: int) -> bool { return o.uses.d[v] <= 1 }

// v becomes op a, b
fn sm_set(mut m: Ir, mut o: Opt, v: int, op: int, a: int, b: int) -> int {
    o.uses.d[a] += 1
    if b >= 0 { o.uses.d[b] += 1 }
    let old_a = m.ins.a[v]
    let old_b = m.ins.b[v]
    if old_a >= 0 { o.uses.d[old_a] -= 1 }
    if old_b >= 0 { o.uses.d[old_b] -= 1 }
    // k tells something about these operations only, and the caller has set it
    if op != O_ICMP() && op != O_SITOF() && op != O_UITOF() { m.ins.k[v] = 0 }
    m.ins.op[v] = op
    m.ins.a[v] = a
    m.ins.b[v] = b
    return AGAIN()
}

// v becomes (p op q) + c or the like: the constant moves outwards. The old operands are let
// go first, so that the inner operation may absorb them.
fn sm_outward(mut m: Ir, mut o: Opt, v: int, op: int, p: int, q: int, c: int) -> int {
    let outer = if op == O_SUB() || op == O_MUL() || op == O_SHL() { O_ADD() } else { op }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    o.uses.d[a] -= 1
    o.uses.d[b] -= 1
    let t = mk2(m, o, op, m.ins.ty[v], p, q)
    o.uses.d[a] += 1
    o.uses.d[b] += 1
    return sm_set(m, o, v, outer, t, c)
}

fn sm_operand(mut m: Ir, mut o: Opt, v: int, i: int, to: int) {
    o.uses.d[use_at(m, v, i)] -= 1
    o.uses.d[to] += 1
    set_use(m, v, i, to)
}

// v becomes the comparison a cc b of values of type src
fn sm_set_cmp(mut m: Ir, mut o: Opt, v: int, cc: int, src: int, a: int, b: int) -> int {
    m.ins.k[v] = cc + (src << 8)
    return sm_set(m, o, v, O_ICMP(), a, b)
}

// ---- known bits ------------------------------------------------------------------------
// Bits of v that are certainly 0. For i32 the upper half counts as 0: every rule that
// looks at it works on the low half or on a zero extension.
fn zeros(m: Ir, v: int, depth: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let top = if ty == T_I32() { 0 - 4294967296 } else { 0 }
    if op == O_CONST() { return bor(m.ins.x[v] ^ (0 - 1), top) }
    if op == O_ICMP() || op == O_FCMP() { return 0 - 2 }
    if op == O_LOAD() { return bor(top, zeros_load(m.ins.k[v] & 15)) }
    if op == O_POPCNT() || op == O_CLZ() || op == O_CTZ() { return 0 - 128 }
    if op == O_VEXT() && ty == T_I64() && (m.ins.k[v] & 3) < 3 { return (0 - 1) << (8 << (m.ins.k[v] & 3)) }
    // While values are numbered, x of a phi holds what gv_phi_zeros found out
    if op == O_PHI() && m.ins.x[v] != 0 { return bor(top, m.ins.x[v]) }
    if depth <= 0 { return top }
    if op == O_ZEXT() { return bor(0 - 4294967296, zeros(m, m.ins.a[v], depth - 1)) }
    if op == O_TRUNC() { return bor(top, zeros(m, m.ins.a[v], depth - 1)) }
    if op >= O_ADD() && op <= O_UMAX() || op == O_SELECT() { return bor(top, zeros_bin(m, v, depth - 1)) }
    if op == O_SEXT() {
        let z = zeros(m, m.ins.a[v], depth - 1)
        if (z & 2147483648) != 0 { return z }
        return z & 4294967295
    }
    if op == O_PHI() && m.ins.b[v] == 2 && depth > 2 {
        let at = m.ins.a[v]
        return zeros(m, m.pool.d[at + 1], 1) & zeros(m, m.pool.d[at + 3], 1)
    }
    return top
}

fn zeros_load(f: int) -> int {
    if f == M_U8() { return 0 - 256 }
    if f == M_U16() { return 0 - 65536 }
    if f == M_U32() { return 0 - 4294967296 }
    return 0
}

fn zeros_bin(m: Ir, v: int, depth: int) -> int {
    let op = m.ins.op[v]
    if op == O_SELECT() { return zeros(m, m.ins.b[v], depth) & zeros(m, m.ins.c[v], depth) }
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_AND() { return bor(zeros(m, a, depth), zeros(m, b, depth)) }
    if op == O_OR() || op == O_XOR() || op == O_UMAX() || op == O_SMAX() || op == O_SMIN() {
        return zeros(m, a, depth) & zeros(m, b, depth)
    }
    if op == O_UMIN() {
        let x = zeros(m, a, depth)
        let y = zeros(m, b, depth)
        return bor(x & y, bor(high_zeros(x), high_zeros(y)))
    }
    let w = width(m.ins.ty[v])
    if op >= O_SHL() && op <= O_SHR() {
        if !is_constant(m, b) { return 0 }
        let n = m.ins.x[b] & (w - 1)
        let z = zeros(m, a, depth)
        if n == 0 { return z }
        if op == O_SHL() { return bor(z << n, low_mask(n)) }
        return bor(lsr(z, n), low_mask(n) << (64 - n))
    }
    if op == O_UDIV() || op == O_UREM() {
        let z = high_zeros(zeros(m, a, depth))
        // The quotient and the remainder are at most the dividend
        if op == O_UREM() && is_constant(m, b) && m.ins.x[b] > 0 { return bor(z, high_zeros((m.ins.x[b] - 1) ^ (0 - 1))) }
        return z
    }
    if op == O_ADD() || op == O_MUL() || op == O_SUB() {
        let x = zeros(m, a, depth)
        let y = zeros(m, b, depth)
        let tx = ctz64(x ^ (0 - 1))
        let ty = ctz64(y ^ (0 - 1))
        if op == O_MUL() {
            let bits = 128 - clz64(x ^ (0 - 1)) - clz64(y ^ (0 - 1))
            let up = if bits >= 64 { 0 } else { (0 - 1) ^ low_mask(bits) }
            return bor(up, low_mask(min2(tx + ty, 64)))
        }
        let low = low_mask(min2(tx, ty))
        if op == O_SUB() { return low }
        // One bit more than the wider operand
        let hi = 65 - min2(clz64(x ^ (0 - 1)), clz64(y ^ (0 - 1)))
        if hi >= 64 { return low }
        return bor(low, (0 - 1) ^ low_mask(hi))
    }
    return 0
}

// Only the uninterrupted zeros at the top
fn high_zeros(z: int) -> int {
    let n = clz64(z ^ (0 - 1))
    if n == 0 { return 0 }
    return (0 - 1) << (64 - n)
}

// The value is certainly 0 or 1
fn is_bool(m: Ir, v: int) -> bool { return bor(zeros(m, v, 3), 1) == 0 - 1 }

// A value of the same type that agrees with v in all bits of the mask: operations that
// only touch other bits are left out
fn low_same(m: Ir, v: int, mask: int) -> int {
    mut r = v
    mut n = 0
    while n < 8 {
        n += 1
        let op = m.ins.op[r]
        if op == O_AND() && is_constant(m, m.ins.b[r]) {
            if (mask & (right_num(m, r) ^ (0 - 1))) != 0 { return r }
        } else if (op == O_OR() || op == O_XOR()) && is_constant(m, m.ins.b[r]) {
            if (mask & right_num(m, r)) != 0 { return r }
        } else if op == O_ADD() && is_constant(m, m.ins.b[r]) {
            // The addend starts above the highest bit that matters
            if (right_num(m, r) & low_mask(64 - clz64(mask))) != 0 { return r }
        } else if op == O_SEXT8() || op == O_SEXT16() {
            if (mask & (0 - (if op == O_SEXT8() { 256 } else { 65536 }))) != 0 { return r }
        } else if op == O_OR() || op == O_XOR() || op == O_ADD() {
            // Parts put together: one of them has no bits here
            let whole = if op == O_ADD() { low_mask(64 - clz64(mask)) } else { mask }
            if (whole & (zeros(m, m.ins.a[r], 3) ^ (0 - 1))) == 0 {
                r = m.ins.b[r]
                continue
            }
            if (whole & (zeros(m, m.ins.b[r], 3) ^ (0 - 1))) != 0 { return r }
        } else {
            return r
        }
        r = m.ins.a[r]
    }
    return r
}

// ---- addition, subtraction, multiplication ---------------------------------------------------
fn sm_add(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    let ob = m.ins.op[b]
    if ob == O_CONST() {
        let c = m.ins.x[b]
        if c == 0 { return a }
        // Two wrapping affine steps can start from the same input even
        // when the first result is also used: (x*p + q)*r + c. Never
        // compose checked arithmetic or duplicate a shared product.
        if is_opc(m, a, O_MUL()) && one_use(o, a) {
            let first = m.ins.a[a]
            if is_opc(m, first, O_ADD()) && is_opc(m, m.ins.a[first], O_MUL()) {
                let prod = m.ins.a[first]
                let r = right_num(m, a)
                let scale = mk_const(m, o, ty, right_num(m, prod) * r)
                let shift = mk_const(m, o, ty, right_num(m, first) * r + c)
                return sm_outward(m, o, v, O_MUL(), m.ins.a[prod], scale, shift)
            }
        }
        if is_opc(m, a, O_ADD()) { return sm_set(m, o, v, O_ADD(), m.ins.a[a], mk_const(m, o, ty, right_num(m, a) + c)) }
        if oa == O_SUB() {
            if is_constant(m, m.ins.a[a]) { return sm_set(m, o, v, O_SUB(), mk_const(m, o, ty, m.ins.x[m.ins.a[a]] + c), m.ins.b[a]) }
        }
        if oa == O_NOT() && c == 1 { return sm_set(m, o, v, O_NEG(), m.ins.a[a], 0 - 1) }
        return NO()
    }
    if a == b { return sm_set(m, o, v, O_SHL(), a, mk_const(m, o, ty, 1)) }
    if ob == O_NEG() { return sm_set(m, o, v, O_SUB(), a, m.ins.a[b]) }
    if oa == O_NEG() { return sm_set(m, o, v, O_SUB(), b, m.ins.a[a]) }
    if oa == O_SUB() { if m.ins.b[a] == b { return m.ins.a[a] } }
    if ob == O_SUB() { if m.ins.b[b] == a { return m.ins.a[b] } }
    if (oa == O_XOR() && ob == O_AND()) || (oa == O_AND() && ob == O_XOR()) {
        if has_operands(m, a, m.ins.a[b], m.ins.b[b]) { return sm_set(m, o, v, O_OR(), m.ins.a[a], m.ins.b[a]) }
    }
    if is_opc(m, a, O_ADD()) && one_use(o, a) { return sm_outward(m, o, v, O_ADD(), m.ins.a[a], b, m.ins.b[a]) }
    if is_opc(m, b, O_ADD()) && one_use(o, b) { return sm_outward(m, o, v, O_ADD(), a, m.ins.a[b], m.ins.b[b]) }
    let pa = sm_add_choice(m, o, a, b)
    if pa != NO() { return pa }
    let pb = sm_add_choice(m, o, b, a)
    if pb != NO() { return pb }
    let r = sm_rotate(m, o, v)
    if r != NO() { return r }
    return sm_factor(m, o, v, a, b)
}

// x * c + x, x * c + x * d: one multiplication instead of two operations
fn sm_factor(mut m: Ir, mut o: Opt, v: int, a: int, b: int) -> int {
    let ty = m.ins.ty[v]
    let xa = factor_of(m, a)
    let xb = factor_of(m, b)
    if xa == a && xb == b { return NO() }
    if (xa != a && !one_use(o, a)) || (xb != b && !one_use(o, b)) { return NO() }
    if xa != xb {
        if xa == b { return sm_set(m, o, v, O_MUL(), b, mk_const(m, o, ty, times_of(m, a) + 1)) }
        if xb == a { return sm_set(m, o, v, O_MUL(), a, mk_const(m, o, ty, times_of(m, b) + 1)) }
        return NO()
    }
    return sm_set(m, o, v, O_MUL(), xa, mk_const(m, o, ty, times_of(m, a) + times_of(m, b)))
}

fn factor_of(m: Ir, v: int) -> int {
    if is_opc(m, v, O_MUL()) || is_opc(m, v, O_SHL()) { return m.ins.a[v] }
    return v
}
fn times_of(m: Ir, v: int) -> int {
    if is_opc(m, v, O_MUL()) { return right_num(m, v) }
    if is_opc(m, v, O_SHL()) { return 1 << (right_num(m, v) & (width(m.ins.ty[v]) - 1)) }
    return 1
}

fn sm_sub(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    let ob = m.ins.op[b]
    if a == b { return mk_const(m, o, ty, 0) }
    if ob == O_CONST() { return sm_set(m, o, v, O_ADD(), a, mk_const(m, o, ty, 0 - m.ins.x[b])) }
    if oa == O_CONST() {
        let c = m.ins.x[a]
        if c == 0 { return sm_set(m, o, v, O_NEG(), b, 0 - 1) }
        if c == 0 - 1 { return sm_set(m, o, v, O_NOT(), b, 0 - 1) }
        if is_opc(m, b, O_ADD()) { return sm_set(m, o, v, O_SUB(), mk_const(m, o, ty, c - right_num(m, b)), m.ins.a[b]) }
        if ob == O_SUB() {
            if is_constant(m, m.ins.a[b]) { return sm_set(m, o, v, O_ADD(), m.ins.b[b], mk_const(m, o, ty, c - m.ins.x[m.ins.a[b]])) }
        }
    }
    if ob == O_NEG() { return sm_set(m, o, v, O_ADD(), a, m.ins.a[b]) }
    if oa == O_ADD() {
        let r = other_operand(m, a, b)
        if r >= 0 { return r }
    }
    if ob == O_ADD() {
        let r = other_operand(m, b, a)
        if r >= 0 { return sm_set(m, o, v, O_NEG(), r, 0 - 1) }
    }
    if oa == O_SUB() { if m.ins.a[a] == b { return sm_set(m, o, v, O_NEG(), m.ins.b[a], 0 - 1) } }
    if ob == O_SUB() { if m.ins.a[b] == a { return m.ins.b[b] } }
    if is_opc(m, b, O_AND()) { if m.ins.a[b] == a { return sm_set(m, o, v, O_AND(), a, mk_const(m, o, ty, right_num(m, b) ^ (0 - 1))) } }
    if is_opc(m, a, O_ADD()) && one_use(o, a) { return sm_outward(m, o, v, O_SUB(), m.ins.a[a], b, m.ins.b[a]) }
    if is_opc(m, b, O_ADD()) && one_use(o, b) { return sm_outward(m, o, v, O_SUB(), a, m.ins.a[b], mk_const(m, o, ty, 0 - right_num(m, b))) }
    // (x ^ s) - s with s = x >> 63 is the absolute value
    if oa == O_XOR() && is_opc(m, b, O_SAR()) {
        let x = other_operand(m, a, b)
        if x >= 0 && x == m.ins.a[b] && right_num(m, b) == width(ty) - 1 { return sm_set(m, o, v, O_ABS(), x, 0 - 1) }
    }
    let x = factor_of(m, a)
    if x == b && one_use(o, a) && x != a { return sm_set(m, o, v, O_MUL(), b, mk_const(m, o, ty, times_of(m, a) - 1)) }
    let y = factor_of(m, b)
    if y == a && one_use(o, b) && y != b { return sm_set(m, o, v, O_MUL(), a, mk_const(m, o, ty, 1 - times_of(m, b))) }
    return NO()
}

fn sm_mul(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if m.ins.op[a] == O_NEG() && m.ins.op[b] == O_NEG() { return sm_set(m, o, v, O_MUL(), m.ins.a[a], m.ins.a[b]) }
    if !is_constant(m, b) { return NO() }
    let c = m.ins.x[b]
    if c == 0 { return b }
    if c == 1 { return a }
    if c == 0 - 1 { return sm_set(m, o, v, O_NEG(), a, 0 - 1) }
    if is_opc(m, a, O_MUL()) || is_opc(m, a, O_SHL()) {
        return sm_set(m, o, v, O_MUL(), m.ins.a[a], mk_const(m, o, ty, times_of(m, a) * c))
    }
    let u = if ty == T_I32() { zx32(c) } else { c }
    if is_pow2(u) { return sm_set(m, o, v, O_SHL(), a, mk_const(m, o, ty, ctz64(u))) }
    if m.ins.op[a] == O_NEG() { return sm_set(m, o, v, O_MUL(), m.ins.a[a], mk_const(m, o, ty, 0 - c)) }
    if is_opc(m, a, O_ADD()) && one_use(o, a) {
        return sm_outward(m, o, v, O_MUL(), m.ins.a[a], b, mk_const(m, o, ty, right_num(m, a) * c))
    }
    return NO()
}

fn sm_neg(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let oa = m.ins.op[a]
    if m.ins.op[v] == O_NEG() {
        if oa == O_NEG() { return m.ins.a[a] }
        if oa == O_NOT() { return sm_set(m, o, v, O_ADD(), m.ins.a[a], mk_const(m, o, ty, 1)) }
        if oa == O_SUB() { return sm_set(m, o, v, O_SUB(), m.ins.b[a], m.ins.a[a]) }
        if is_opc(m, a, O_ADD()) { return sm_set(m, o, v, O_SUB(), mk_const(m, o, ty, 0 - right_num(m, a)), m.ins.a[a]) }
        if is_opc(m, a, O_MUL()) && one_use(o, a) { return sm_set(m, o, v, O_MUL(), m.ins.a[a], mk_const(m, o, ty, 0 - right_num(m, a))) }
        return NO()
    }
    if oa == O_NOT() { return m.ins.a[a] }
    if oa == O_NEG() { return sm_set(m, o, v, O_ADD(), m.ins.a[a], mk_const(m, o, ty, 0 - 1)) }
    if is_opc(m, a, O_ADD()) { return sm_set(m, o, v, O_SUB(), mk_const(m, o, ty, (0 - 1) - right_num(m, a)), m.ins.a[a]) }
    return NO()
}

// ---- bits --------------------------------------------------------------------------------------
// The truth value c when v is -(c), all ones or nothing; -1 = it is not
fn sm_mask(m: Ir, v: int) -> int {
    if m.ins.op[v] != O_NEG() { return 0 - 1 }
    mut c = m.ins.a[v]
    if m.ins.op[c] == O_ZEXT() { c = m.ins.a[c] }
    if m.ins.ty[c] != T_I32() || !is_bool(m, c) { return 0 - 1 }
    return c
}

// (c ? x : 0) + y = c ? x + y : y
fn sm_add_choice(mut m: Ir, mut o: Opt, a: int, y: int) -> int {
    if m.ins.op[a] != O_SELECT() || !one_use(o, a) { return NO() }
    let ty = m.ins.ty[a]
    if equals(m, m.ins.c[a], 0) { return mk3(m, o, O_SELECT(), ty, m.ins.a[a], mk2(m, o, O_ADD(), ty, m.ins.b[a], y), y) }
    if equals(m, m.ins.b[a], 0) { return mk3(m, o, O_SELECT(), ty, m.ins.a[a], y, mk2(m, o, O_ADD(), ty, m.ins.c[a], y)) }
    return NO()
}

fn sm_and(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    if a == b { return a }
    if is_constant(m, b) {
        let c = m.ins.x[b]
        if c == 0 { return b }
        if is_opc(m, a, O_AND()) { return sm_set(m, o, v, O_AND(), m.ins.a[a], mk_const(m, o, ty, right_num(m, a) & c)) }
        let live = zeros(m, a, 5) ^ (0 - 1)
        if (live & (c ^ (0 - 1))) == 0 { return a }
        if (live & c) == 0 { return mk_const(m, o, ty, 0) }
        if is_opc(m, a, O_OR()) { if (right_num(m, a) & c) == c { return b } }
        let s = low_same(m, a, c)
        if s != a { return sm_set(m, o, v, O_AND(), s, b) }
        // No bit that the shift copies from the sign is kept
        if is_opc(m, a, O_SAR()) {
            let n = right_num(m, a)
            let w = width(ty)
            if n > 0 && n < w && c > 0 && clz64(c) >= n + 64 - w { return sm_set(m, o, v, O_AND(), mk2(m, o, O_SHR(), ty, m.ins.a[a], m.ins.b[a]), b) }
        }
        return NO()
    }
    let ob = m.ins.op[b]
    // x & -(c) with a truth value c: a choice written as a mask
    let ca = sm_mask(m, a)
    if ca >= 0 { return mk3(m, o, O_SELECT(), ty, ca, b, mk_const(m, o, ty, 0)) }
    let cb = sm_mask(m, b)
    if cb >= 0 { return mk3(m, o, O_SELECT(), ty, cb, a, mk_const(m, o, ty, 0)) }
    if ob == O_OR() { if other_operand(m, b, a) >= 0 { return a } }
    if oa == O_OR() { if other_operand(m, a, b) >= 0 { return b } }
    if ob == O_AND() { if other_operand(m, b, a) >= 0 { return b } }
    if oa == O_AND() { if other_operand(m, a, b) >= 0 { return a } }
    if (ob == O_NOT() && m.ins.a[b] == a) || (oa == O_NOT() && m.ins.a[a] == b) { return mk_const(m, o, ty, 0) }
    if is_opc(m, a, O_AND()) && one_use(o, a) { return sm_outward(m, o, v, O_AND(), m.ins.a[a], b, m.ins.b[a]) }
    if is_opc(m, b, O_AND()) && one_use(o, b) { return sm_outward(m, o, v, O_AND(), a, m.ins.a[b], m.ins.b[b]) }
    if oa == O_ICMP() && ob == O_ICMP() {
        let r = sm_cmp_pair(m, o, v, 1)
        if r != NO() { return r }
    }
    return sm_class(m, o, v)
}

fn sm_or(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    if a == b { return a }
    if is_constant(m, b) {
        let c = m.ins.x[b]
        if c == 0 { return a }
        if c == 0 - 1 { return b }
        if is_opc(m, a, O_OR()) { return sm_set(m, o, v, O_OR(), m.ins.a[a], mk_const(m, o, ty, bor(right_num(m, a), c))) }
        // Bits that are set anyway need no mask in front
        let s = low_same(m, a, (c ^ (0 - 1)) & (if ty == T_I32() { 4294967295 } else { 0 - 1 }))
        if s != a { return sm_set(m, o, v, O_OR(), s, b) }
        return NO()
    }
    let ob = m.ins.op[b]
    if ob == O_AND() { if other_operand(m, b, a) >= 0 { return a } }
    if oa == O_AND() { if other_operand(m, a, b) >= 0 { return b } }
    if ob == O_OR() { if other_operand(m, b, a) >= 0 { return b } }
    if oa == O_OR() { if other_operand(m, a, b) >= 0 { return a } }
    if (ob == O_NOT() && m.ins.a[b] == a) || (oa == O_NOT() && m.ins.a[a] == b) { return mk_const(m, o, ty, 0 - 1) }
    if (oa == O_XOR() && ob == O_AND()) || (oa == O_AND() && ob == O_XOR()) {
        if has_operands(m, a, m.ins.a[b], m.ins.b[b]) { return sm_set(m, o, v, O_OR(), m.ins.a[a], m.ins.b[a]) }
    }
    if is_opc(m, a, O_AND()) && is_opc(m, b, O_AND()) {
        if m.ins.a[a] == m.ins.a[b] { return sm_set(m, o, v, O_AND(), m.ins.a[a], mk_const(m, o, ty, bor(right_num(m, a), right_num(m, b)))) }
    }
    if is_opc(m, a, O_OR()) && one_use(o, a) { return sm_outward(m, o, v, O_OR(), m.ins.a[a], b, m.ins.b[a]) }
    if is_opc(m, b, O_OR()) && one_use(o, b) { return sm_outward(m, o, v, O_OR(), a, m.ins.a[b], m.ins.b[b]) }
    if oa == O_ICMP() && ob == O_ICMP() {
        let r = sm_cmp_pair(m, o, v, 0)
        if r != NO() { return r }
    }
    let r = sm_class(m, o, v)
    if r != NO() { return r }
    return sm_rotate(m, o, v)
}

fn sm_xor(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    if a == b { return mk_const(m, o, ty, 0) }
    if is_constant(m, b) {
        let c = m.ins.x[b]
        if c == 0 { return a }
        if c == 0 - 1 { return sm_set(m, o, v, O_NOT(), a, 0 - 1) }
        if is_opc(m, a, O_XOR()) { return sm_set(m, o, v, O_XOR(), m.ins.a[a], mk_const(m, o, ty, right_num(m, a) ^ c)) }
        if oa == O_NOT() { return sm_set(m, o, v, O_XOR(), m.ins.a[a], mk_const(m, o, ty, c ^ (0 - 1))) }
        if c == 1 && oa == O_ICMP() { return mk_cmp(m, o, cond_not(m.ins.k[a] & 255), m.ins.k[a] >> 8, m.ins.a[a], m.ins.b[a]) }
        // The opposites of the other float comparisons differ for NaN
        if c == 1 && oa == O_FCMP() && (m.ins.k[a] & 255) <= C_NE() { return mk_cmp(m, o, 1 - (m.ins.k[a] & 255), m.ins.k[a] >> 8, m.ins.a[a], m.ins.b[a]) }
        return NO()
    }
    let ob = m.ins.op[b]
    if oa == O_XOR() {
        let r = other_operand(m, a, b)
        if r >= 0 { return r }
    }
    if ob == O_XOR() {
        let r = other_operand(m, b, a)
        if r >= 0 { return r }
    }
    if oa == O_NOT() && ob == O_NOT() { return sm_set(m, o, v, O_XOR(), m.ins.a[a], m.ins.a[b]) }
    if (oa == O_XOR() && ob == O_AND()) || (oa == O_AND() && ob == O_XOR()) {
        if has_operands(m, a, m.ins.a[b], m.ins.b[b]) { return sm_set(m, o, v, O_OR(), m.ins.a[a], m.ins.b[a]) }
    }
    if (oa == O_OR() && ob == O_AND()) || (oa == O_AND() && ob == O_OR()) {
        if has_operands(m, a, m.ins.a[b], m.ins.b[b]) { return sm_set(m, o, v, O_XOR(), m.ins.a[a], m.ins.b[a]) }
    }
    if is_opc(m, a, O_XOR()) && one_use(o, a) { return sm_outward(m, o, v, O_XOR(), m.ins.a[a], b, m.ins.b[a]) }
    if is_opc(m, b, O_XOR()) && one_use(o, b) { return sm_outward(m, o, v, O_XOR(), a, m.ins.a[b], m.ins.b[b]) }
    return sm_rotate(m, o, v)
}

// (x << n) + (x >>> (w - n)), also with "or" and "xor": the two parts share no bit
fn sm_rotate(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let left = if m.ins.op[a] == O_SHL() { a } else { b }
    let right = if left == a { b } else { a }
    if m.ins.op[left] != O_SHL() || m.ins.op[right] != O_SHR() { return NO() }
    if m.ins.a[left] != m.ins.a[right] { return NO() }
    let n = m.ins.b[left]
    let r = m.ins.b[right]
    let w = width(ty)
    if is_constant(m, n) && is_constant(m, r) {
        if (m.ins.x[n] & (w - 1)) + (m.ins.x[r] & (w - 1)) != w { return NO() }
        return sm_set(m, o, v, O_ROR(), m.ins.a[left], r)
    }
    // A count of 0 gives x and x, which only "or" joins to x
    if m.ins.op[v] != O_OR() { return NO() }
    if m.ins.op[r] == O_NEG() { if m.ins.a[r] == n { return sm_set(m, o, v, O_ROR(), m.ins.a[left], r) } }
    if m.ins.op[n] == O_NEG() { if m.ins.a[n] == r { return sm_set(m, o, v, O_ROR(), m.ins.a[left], r) } }
    return NO()
}

fn sm_shift(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let w = width(ty)
    if is_constant(m, a) { if m.ins.x[a] == 0 || (m.ins.x[a] == 0 - 1 && (op == O_SAR() || op == O_ROR())) { return a } }
    if !is_constant(m, b) {
        // Counts are taken modulo the width
        let s = low_same(m, b, w - 1)
        if s != b { return sm_set(m, o, v, op, a, s) }
        if m.ins.op[b] == O_SUB() {
            let c = m.ins.a[b]
            if is_constant(m, c) { if (m.ins.x[c] & (w - 1)) == 0 { return sm_set(m, o, v, op, a, mk1(m, o, O_NEG(), ty, m.ins.b[b])) } }
        }
        return NO()
    }
    let n = m.ins.x[b] & (w - 1)
    if n == 0 { return a }
    if n != m.ins.x[b] { return sm_set(m, o, v, op, a, mk_const(m, o, ty, n)) }
    let oa = m.ins.op[a]
    let inner = oa >= O_SHL() && oa <= O_ROR() && is_constant(m, m.ins.b[a])
    let k = if inner { right_num(m, a) & (w - 1) } else { 0 }
    let x = m.ins.a[a]
    if op == O_ROR() {
        if inner && oa == O_ROR() { return sm_set(m, o, v, O_ROR(), x, mk_const(m, o, ty, (k + n) & (w - 1))) }
        return NO()
    }
    if op == O_SHL() { return sm_shl(m, o, v, n) }
    let z = zeros(m, a, 5)
    if op == O_SHR() {
        // Reversing the low word moves it to the high half. The shift
        // drops every bit that came from the other half.
        if oa == O_BSWAP() && n == w - 8 { return sm_set(m, o, v, O_AND(), x, mk_const(m, o, ty, 255)) }
        if (oa == O_BSWAP() || oa == O_RBIT()) && w == 64 && n == 32 && one_use(o, a) {
            let word = mk1(m, o, O_TRUNC(), T_I32(), x)
            return sm_set(m, o, v, O_ZEXT(), mk1(m, o, oa, T_I32(), word), 0 - 1)
        }
        if inner && oa == O_SHR() {
            if k + n >= w { return mk_const(m, o, ty, 0) }
            return sm_set(m, o, v, O_SHR(), x, mk_const(m, o, ty, k + n))
        }
        if lsr(z ^ (0 - 1), n) == 0 { return mk_const(m, o, ty, 0) }
        if inner && oa == O_SHL() && k <= n {
            let t = if k == n { x } else { mk2(m, o, O_SHR(), ty, x, mk_const(m, o, ty, n - k)) }
            return sm_set(m, o, v, O_AND(), t, mk_const(m, o, ty, low_mask(w - n)))
        }
        if inner && oa == O_SAR() && n == w - 1 { return sm_set(m, o, v, O_SHR(), x, b) }
        if oa == O_OR() && (n & 7) == 0 { if sm_bytes(m, o, a, n, false, 0) > 1 { return sm_bytes_moved(m, o, a, n, false) } }
        if oa == O_OR() || oa == O_XOR() || oa == O_ADD() {
            // Parts put together: one of them is shifted out. A sum has no carry when the other has no low bits
            let y = m.ins.b[a]
            let zx = zeros(m, x, 3) ^ (0 - 1)
            let zy = zeros(m, y, 3) ^ (0 - 1)
            if lsr(zx, n) == 0 && (oa != O_ADD() || (zy & low_mask(n)) == 0) { return sm_set(m, o, v, O_SHR(), y, b) }
            if lsr(zy, n) == 0 && (oa != O_ADD() || (zx & low_mask(n)) == 0) { return sm_set(m, o, v, O_SHR(), x, b) }
        }
        if is_opc(m, a, O_AND()) && one_use(o, a) {
            let c = right_num(m, a)
            let u = if ty == T_I32() { zx32(c) } else { c }
            return sm_set(m, o, v, O_AND(), mk2(m, o, O_SHR(), ty, x, b), mk_const(m, o, ty, lsr(u, n)))
        }
        return NO()
    }
    // Shift right with the sign
    if ((z >> (w - 1)) & 1) != 0 { return sm_set(m, o, v, O_SHR(), a, b) }
    if inner && oa == O_SAR() { return sm_set(m, o, v, O_SAR(), x, mk_const(m, o, ty, min2(k + n, w - 1))) }
    if inner && oa == O_SHL() && k == n {
        if w - n == 8 { return sm_set(m, o, v, O_SEXT8(), x, 0 - 1) }
        if w - n == 16 { return sm_set(m, o, v, O_SEXT16(), x, 0 - 1) }
        if w - n == 32 { return sm_set(m, o, v, O_SEXT(), mk1(m, o, O_TRUNC(), T_I32(), x), 0 - 1) }
    }
    return NO()
}

fn sm_shl(mut m: Ir, mut o: Opt, v: int, n: int) -> int {
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let w = width(ty)
    let x = m.ins.a[a]
    if is_opc(m, a, O_SHL()) {
        let k = (right_num(m, a) & (w - 1)) + n
        if k >= w { return mk_const(m, o, ty, 0) }
        return sm_set(m, o, v, O_SHL(), x, mk_const(m, o, ty, k))
    }
    if is_opc(m, a, O_MUL()) { return sm_set(m, o, v, O_MUL(), x, mk_const(m, o, ty, right_num(m, a) << n)) }
    if is_opc(m, a, O_SHR()) || is_opc(m, a, O_SAR()) {
        if (right_num(m, a) & (w - 1)) == n { return sm_set(m, o, v, O_AND(), x, mk_const(m, o, ty, (0 - 1) << n)) }
    }
    if is_opc(m, a, O_ADD()) && one_use(o, a) { return sm_outward(m, o, v, O_SHL(), x, m.ins.b[v], mk_const(m, o, ty, right_num(m, a) << n)) }
    // The upper n bits of the operand fall out
    let s = low_same(m, a, low_mask(w - n))
    if s != a { return sm_set(m, o, v, O_SHL(), s, m.ins.b[v]) }
    return NO()
}

// ---- division --------------------------------------------------------------------------------------
fn sm_div(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let rem = op == O_SREM() || op == O_UREM()
    if equals(m, a, 0) { return a }
    if a == b && rem { return mk_const(m, o, ty, 0) }
    if !is_constant(m, b) { return NO() }
    let c = m.ins.x[b]
    if c == 0 { if rem { return a } ; return b }
    if c == 1 { if rem { return mk_const(m, o, ty, 0) } ; return a }
    let w = width(ty)
    let most = (zeros(m, a, 5) ^ (0 - 1)) & (if w == 32 { 4294967295 } else { 0 - 1 })
    if op == O_SDIV() || op == O_SREM() {
        if c == 0 - 1 { if rem { return mk_const(m, o, ty, 0) } ; return sm_set(m, o, v, O_NEG(), a, 0 - 1) }
        if ((most >> (w - 1)) & 1) == 0 && c > 0 { return sm_set(m, o, v, op + 1, a, b) }
        // The remainder has the sign of the dividend
        if rem && c < 0 && 0 - c > 0 && norm(ty, 0 - c) > 0 { return sm_set(m, o, v, op, a, mk_const(m, o, ty, 0 - c)) }
        if op == O_SDIV() && is_opc(m, a, O_SDIV()) {
            let d = right_num(m, a)
            if fold_fits(O_SMULT(), ty, c, d) && c != 0 && d != 0 && !(c == 0 - 1 || d == 0 - 1) { return sm_set(m, o, v, op, m.ins.a[a], mk_const(m, o, ty, c * d)) }
        }
        return NO()
    }
    let u = if w == 32 { zx32(c) } else { c }
    if is_pow2(u) {
        if rem { return sm_set(m, o, v, O_AND(), a, mk_const(m, o, ty, u - 1)) }
        return sm_set(m, o, v, O_SHR(), a, mk_const(m, o, ty, ctz64(u)))
    }
    if ult(most, u) { if rem { return a } ; return mk_const(m, o, ty, 0) }
    if op == O_UDIV() && is_opc(m, a, O_UDIV()) {
        let d = right_num(m, a)
        if fold_fits(O_UMULT(), ty, c, d) { return sm_set(m, o, v, op, m.ins.a[a], mk_const(m, o, ty, c * d)) }
    }
    return NO()
}

fn sm_mulh(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let b = m.ins.b[v]
    if !is_constant(m, b) { return NO() }
    let c = m.ins.x[b]
    let w = width(ty)
    if c == 0 { return b }
    if m.ins.op[v] == O_SMULH() {
        if c == 1 { return sm_set(m, o, v, O_SAR(), m.ins.a[v], mk_const(m, o, ty, w - 1)) }
        return NO()
    }
    if c == 1 { return mk_const(m, o, ty, 0) }
    let u = if w == 32 { zx32(c) } else { c }
    if is_pow2(u) { return sm_set(m, o, v, O_SHR(), m.ins.a[v], mk_const(m, o, ty, w - ctz64(u))) }
    return NO()
}

// ---- minimum, maximum, single operand ----------------------------------------------------------------
fn sm_minmax(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if a == b { return a }
    let back = if op == O_SMIN() || op == O_UMIN() { op + 1 } else { op - 1 }
    if m.ins.op[a] == op { if other_operand(m, a, b) >= 0 { return a } }
    if m.ins.op[b] == op { if other_operand(m, b, a) >= 0 { return b } }
    if m.ins.op[a] == back { if other_operand(m, a, b) >= 0 { return b } }
    if m.ins.op[b] == back { if other_operand(m, b, a) >= 0 { return a } }
    if !is_constant(m, b) { return NO() }
    let c = m.ins.x[b]
    let least = if op >= O_UMIN() { 0 } else if ty == T_I32() { 0 - 2147483648 } else { MIN64() }
    let most = if op >= O_UMIN() { 0 - 1 } else if ty == T_I32() { 2147483647 } else { MAX64() }
    if c == (if back > op { most } else { least }) { return a }
    if c == (if back > op { least } else { most }) { return b }
    if is_opc(m, a, op) { return sm_set(m, o, v, op, m.ins.a[a], mk_const(m, o, ty, fold_bin(op, ty, right_num(m, a), c))) }
    // The inner bound already lies on the far side of the outer one
    if is_opc(m, a, back) { if fold_bin(op, ty, right_num(m, a), c) == c { return b } }
    return NO()
}

// Is v made of single bytes, each shifted to a place of its own and put together with or? How many, 0 = no. Every byte must fit where it goes: to
// place n - k when turned, otherwise to k - n
fn sm_bytes(m: Ir, o: Opt, v: int, n: int, turned: bool, depth: int) -> int {
    if m.ins.op[v] == O_OR() {
        if depth > 7 || !one_use(o, v) { return 0 }
        let p = sm_bytes(m, o, m.ins.a[v], n, turned, depth + 1)
        if p == 0 { return 0 }
        let q = sm_bytes(m, o, m.ins.b[v], n, turned, depth + 1)
        return if q == 0 { 0 } else { p + q }
    }
    let k = sm_byte_at(m, v)
    if k < 0 { return 0 }
    return b2i(if turned { k <= n } else { k >= n })
}

// The place of the only byte of v, which must be a multiple of eight, -1 = v is something else
fn sm_byte_at(m: Ir, v: int) -> int {
    let shifted = is_opc(m, v, O_SHL())
    let k = if shifted { right_num(m, v) } else { 0 }
    let x = if shifted { m.ins.a[v] } else { v }
    if is_constant(m, x) || (k & 7) != 0 || k < 0 || k >= width(m.ins.ty[v]) { return 0 - 1 }
    if (zeros(m, x, 3) ^ (0 - 1)) >> 8 != 0 { return 0 - 1 }
    return k
}

fn sm_bytes_moved(mut m: Ir, mut o: Opt, v: int, n: int, turned: bool) -> int {
    let ty = m.ins.ty[v]
    if m.ins.op[v] == O_OR() {
        let p = sm_bytes_moved(m, o, m.ins.a[v], n, turned)
        let q = sm_bytes_moved(m, o, m.ins.b[v], n, turned)
        return mk2(m, o, O_OR(), ty, p, q)
    }
    let k = sm_byte_at(m, v)
    let x = if is_opc(m, v, O_SHL()) { m.ins.a[v] } else { v }
    let to = if turned { n - k } else { k - n }
    if to == 0 { return x }
    return mk2(m, o, O_SHL(), ty, x, mk_const(m, o, ty, to))
}

fn sm_unary(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let oa = m.ins.op[a]
    if op == O_NEG() || op == O_NOT() { return sm_neg(m, o, v) }
    if op == O_ZEXT8() || op == O_ZEXT16() { return sm_set(m, o, v, O_AND(), a, mk_const(m, o, ty, if op == O_ZEXT8() { 255 } else { 65535 })) }
    if (op == O_BSWAP() || op == O_RBIT()) && oa == op { return m.ins.a[a] }
    if op == O_BSWAP() {
        // Bytes that were put together one by one are put together the other way round
        let n = width(ty) - 8
        if sm_bytes(m, o, a, n, true, 0) > 1 { return sm_bytes_moved(m, o, a, n, true) }
        // The narrow reversal may have come from bswap.i64(x) >> 32.
        // Move the bytes before the truncation only if every one fits
        // in the low word. Use that word's width for their new positions.
        if oa == O_TRUNC() && one_use(o, a) {
            let x = m.ins.a[a]
            if sm_bytes(m, o, x, n, true, 0) > 1 {
                return sm_set(m, o, v, O_TRUNC(), sm_bytes_moved(m, o, x, n, true), 0 - 1)
            }
        }
    }
    if op == O_CTZ() && oa == O_RBIT() { return sm_set(m, o, v, O_CLZ(), m.ins.a[a], 0 - 1) }
    if op == O_CLZ() && oa == O_RBIT() { return sm_set(m, o, v, O_CTZ(), m.ins.a[a], 0 - 1) }
    if op == O_ABS() {
        if oa == O_ABS() { return a }
        if oa == O_NEG() { return sm_set(m, o, v, O_ABS(), m.ins.a[a], 0 - 1) }
        if ((zeros(m, a, 5) >> (width(ty) - 1)) & 1) != 0 { return a }
        return NO()
    }
    if op == O_SEXT8() || op == O_SEXT16() {
        let bits = if op == O_SEXT8() { 8 } else { 16 }
        if oa == O_SEXT8() || oa == op { return a }
        if oa == O_LOAD() && one_use(o, a) {
            let f = m.ins.k[a] & 15
            if (f == M_U8() || f == M_I8()) && bits == 8 || (f == M_U16() || f == M_I16()) && bits == 16 {
                m.ins.k[a] = m.ins.k[a] - f + (if bits == 8 { M_I8() } else { M_I16() })
                return a
            }
            if f == M_I8() { return a }
        }
        if (zeros(m, a, 5) >> (bits - 1)) == 0 - 1 { return a }
        let s = low_same(m, a, low_mask(bits))
        if s != a { return sm_set(m, o, v, op, s, 0 - 1) }
    }
    return NO()
}

// Between i32 and i64
fn sm_widen(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let oa = m.ins.op[a]
    if op == O_TRUNC() {
        if oa == O_SEXT() || oa == O_ZEXT() { return m.ins.a[a] }
        let s = low_same(m, a, 4294967295)
        if s != a { return sm_set(m, o, v, O_TRUNC(), s, 0 - 1) }
        if oa >= O_ADD() && oa <= O_XOR() && one_use(o, a) {
            let x = sm_narrow(m, o, m.ins.a[a])
            let y = sm_narrow(m, o, m.ins.b[a])
            if x >= 0 && y >= 0 { return sm_set(m, o, v, oa, x, y) }
        }
        return NO()
    }
    if oa == O_LOAD() && one_use(o, a) {
        // The load can extend by itself
        let f = m.ins.k[a] & 15
        let want = if f < M_U32() { f } else if op == O_SEXT() { M_I32() } else { M_U32() }
        if f >= M_U32() || op == O_SEXT() || (f & 1) == 0 {
            m.ins.k[a] = m.ins.k[a] - f + want
            m.ins.ty[a] = T_I64()
            return a
        }
    }
    if oa == O_TRUNC() {
        let x = m.ins.a[a]
        if op == O_ZEXT() { return sm_set(m, o, v, O_AND(), x, mk_const(m, o, T_I64(), 4294967295)) }
        if (zeros(m, x, 5) >> 31) == 0 - 1 { return x }
        return NO()
    }
    if op == O_SEXT() {
        if (zeros(m, a, 5) & 2147483648) != 0 { return sm_set(m, o, v, O_ZEXT(), a, 0 - 1) }
    }
    return NO()
}

// The i32 of which v is an extension, or the constant cut to 32 bits; -1 when there is none
fn sm_narrow(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_SEXT() || op == O_ZEXT() { return m.ins.a[v] }
    if op == O_CONST() { return mk_const(m, o, T_I32(), m.ins.x[v]) }
    return 0 - 1
}

// ---- comparisons ------------------------------------------------------------------------------------------
fn sm_icmp(mut m: Ir, mut o: Opt, v: int) -> int {
    let cc = m.ins.k[v] & 255
    let src = m.ins.k[v] >> 8
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let oa = m.ins.op[a]
    let ob = m.ins.op[b]
    if a == b { return mk_const(m, o, T_I32(), b2i(cond_holds(cc, 0, 0))) }
    if oa == O_CONST() {
        if ob != O_CONST() {
            m.ins.a[v] = b
            m.ins.b[v] = a
            m.ins.k[v] = cond_swap(cc) + (src << 8)
            if (m.ins.x[v] & CMP_NAMED()) != 0 { m.ins.x[v] = m.ins.x[v] ^ 1 }
            return AGAIN()
        }
    }
    if ob == O_CONST() { return sm_icmp_const(m, o, v) }
    // The remaining rewrites replace the operands themselves. A named
    // assertion needs their values on its failure edge (e.g. x & M == x).
    if (m.ins.x[v] & CMP_NAMED()) != 0 { return NO() }
    if (oa == O_SEXT() && ob == O_SEXT()) || (oa == O_ZEXT() && ob == O_ZEXT()) {
        let as_unsigned = oa == O_ZEXT() && cc >= C_LT() && cc <= C_GE()
        return sm_set_cmp(m, o, v, if as_unsigned { cc + 4 } else { cc }, T_I32(), m.ins.a[a], m.ins.a[b])
    }
    if cc <= C_NE() {
        // (x & M) == x / (x & M) != x where M = 2^k - 1 -> x <u M + 1 / x >u M
        let is_and_l = oa == O_AND() && is_constant(m, m.ins.b[a]) && m.ins.a[a] == b
        let is_and_r = ob == O_AND() && is_constant(m, m.ins.b[b]) && m.ins.a[b] == a
        if is_and_l || is_and_r {
            let and_v = if is_and_l { a } else { b }
            let x = if is_and_l { b } else { a }
            let raw = right_num(m, and_v)
            let mask = if src == T_I32() { zx32(raw) } else { raw }
            let full = if src == T_I32() { 4294967295 } else { 0 - 1 }
            if mask > 0 && mask != full && (mask & (mask + 1)) == 0 {
                if cc == C_EQ() {
                    let lim = if src == T_I32() { sx32(mask + 1) } else { mask + 1 }
                    return sm_set_cmp(m, o, v, C_ULT(), src, x, mk_const(m, o, src, lim))
                }
                return sm_set_cmp(m, o, v, C_UGT(), src, x, mk_const(m, o, src, mask))
            }
        }
        if is_opc(m, a, O_ADD()) && is_opc(m, b, O_ADD()) && (m.ins.b[a] == m.ins.b[b] || (one_use(o, a) && one_use(o, b))) {
            let c = mk_const(m, o, src, right_num(m, b) - right_num(m, a))
            return sm_set_cmp(m, o, v, cc, src, m.ins.a[a], mk2(m, o, O_ADD(), src, m.ins.a[b], c))
        }
        // x + y == x
        if oa == O_ADD() || oa == O_XOR() {
            let r = other_operand(m, a, b)
            if r >= 0 { return sm_set_cmp(m, o, v, cc, src, r, mk_const(m, o, src, 0)) }
        }
        if ob == O_ADD() || ob == O_XOR() {
            let r = other_operand(m, b, a)
            if r >= 0 { return sm_set_cmp(m, o, v, cc, src, r, mk_const(m, o, src, 0)) }
        }
    }
    return NO()
}

fn sm_icmp_const(mut m: Ir, mut o: Opt, v: int) -> int {
    let cc = m.ins.k[v] & 255
    let src = m.ins.k[v] >> 8
    let a = m.ins.a[v]
    let c = m.ins.x[m.ins.b[v]]
    let least = if src == T_I32() { 0 - 2147483648 } else { MIN64() }
    let most = if src == T_I32() { 2147483647 } else { MAX64() }
    if c == least && (cc == C_LT() || cc == C_GE()) || c == most && (cc == C_GT() || cc == C_LE()) { return mk_const(m, o, T_I32(), b2i(cc == C_GE() || cc == C_LE())) }
    if c == 0 && (cc == C_ULT() || cc == C_UGE()) || c == 0 - 1 && (cc == C_UGT() || cc == C_ULE()) { return mk_const(m, o, T_I32(), b2i(cc == C_UGE() || cc == C_ULE())) }
    let form = cond_canon(cc, c)
    if form >= 0 {
        if (m.ins.x[v] & CMP_NAMED()) != 0 { m.ins.x[v] -= 2 * ((form >> 8) - 1) }
        return sm_set_cmp(m, o, v, form & 255, src, a, mk_const(m, o, src, c + (form >> 8) - 1))
    }
    // A swap and an adjacent constant can be recovered by site_bound.
    // Replacing x + k == c with x == c - k would lose the source values.
    if (m.ins.x[v] & CMP_NAMED()) != 0 { return NO() }
    let r = sm_icmp_bits(m, o, v)
    if r != NO() { return r }
    let oa = m.ins.op[a]
    if oa == O_SEXT() {
        if sx32(c) == c && (cc <= C_GE() || c >= 0) { return sm_set_cmp(m, o, v, cc, T_I32(), m.ins.a[a], mk_const(m, o, T_I32(), c)) }
    }
    if oa == O_ZEXT() {
        if zx32(c) == c { return sm_set_cmp(m, o, v, if cc >= C_LT() && cc <= C_GE() { cc + 4 } else { cc }, T_I32(), m.ins.a[a], mk_const(m, o, T_I32(), c)) }
    }
    if oa == O_SELECT() {
        let p = m.ins.b[a]
        let q = m.ins.c[a]
        if is_constant(m, p) && is_constant(m, q) {
            let yes = cond_holds(cc, m.ins.x[p], c)
            let no = cond_holds(cc, m.ins.x[q], c)
            if yes == no { return mk_const(m, o, T_I32(), b2i(yes)) }
            let truth = mk_truth(m, o, m.ins.a[a])
            if yes { return truth }
            return mk2(m, o, O_XOR(), T_I32(), truth, mk_const(m, o, T_I32(), 1))
        }
    }
    if cc <= C_NE() { return sm_icmp_eq(m, o, v) }
    return NO()
}

// The canonical spelling of a comparison with a constant: condition + ((change of the
// constant + 1) << 8), or -1 when it is canonical already
fn cond_canon(cc: int, c: int) -> int {
    if cc == C_LE() && c != 0 { return C_LT() + 512 }
    if cc == C_GE() && c != 0 { return C_GT() }
    if cc == C_LT() && c == 1 { return C_LE() }
    if cc == C_GT() && c == 0 - 1 { return C_GE() + 512 }
    if cc == C_ULE() { if c == 0 { return C_EQ() + 256 } ; return C_ULT() + 512 }
    if cc == C_UGE() { if c == 1 { return C_NE() } ; return C_UGT() }
    if cc == C_ULT() && c == 1 { return C_EQ() }
    if cc == C_UGT() && c == 0 { return C_NE() + 256 }
    return 0 - 1
}

// What the known zero bits of the left side decide
fn sm_icmp_bits(mut m: Ir, mut o: Opt, v: int) -> int {
    let cc = m.ins.k[v] & 255
    let src = m.ins.k[v] >> 8
    let a = m.ins.a[v]
    let c = m.ins.x[m.ins.b[v]]
    let z = zeros(m, a, 5)
    if z == 0 { return NO() }
    let u = if src == T_I32() { zx32(c) } else { c }
    let most = z ^ (0 - 1)
    if cc <= C_NE() {
        if (u & z) != 0 { return mk_const(m, o, T_I32(), cc) }
        // A truth value compared with 0 or 1
        if most == 1 && src == T_I32() {
            if (cc == C_NE()) == (c == 0) { return a }
            return mk2(m, o, O_XOR(), T_I32(), a, mk_const(m, o, T_I32(), 1))
        }
        return NO()
    }
    let sign = if src == T_I32() { 2147483648 } else { MIN64() }
    let below = cc == C_LT() || cc == C_LE() || cc == C_ULT()
    if cc >= C_ULT() || (z & sign) != 0 {
        if cc < C_ULT() && c < 0 { return mk_const(m, o, T_I32(), b2i(!below)) }
        // 0 <= a <= most
        if cc == C_LT() || cc == C_ULT() { if ult(most, u) { return mk_const(m, o, T_I32(), 1) } }
        if cc == C_LE() { if most == 0 { return mk_const(m, o, T_I32(), 1) } ; return sm_set_cmp(m, o, v, C_EQ(), src, a, m.ins.b[v]) }
        if cc == C_GE() { return mk_const(m, o, T_I32(), 1) }
        if cc == C_GT() || cc == C_UGT() {
            if !ult(u, most) { return mk_const(m, o, T_I32(), 0) }
            if c == 0 { return sm_set_cmp(m, o, v, C_NE(), src, a, m.ins.b[v]) }
        }
        if cc == C_LT() && c == 0 { return mk_const(m, o, T_I32(), 0) }
    }
    return NO()
}

// x == c and x != c where x is an operation that can be undone
fn sm_icmp_eq(mut m: Ir, mut o: Opt, v: int) -> int {
    let cc = m.ins.k[v] & 255
    let src = m.ins.k[v] >> 8
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let c = m.ins.x[b]
    let oa = m.ins.op[a]
    let x = m.ins.a[a]
    if oa == O_NEG() { return sm_set_cmp(m, o, v, cc, src, x, mk_const(m, o, src, 0 - c)) }
    if oa == O_NOT() { return sm_set_cmp(m, o, v, cc, src, x, mk_const(m, o, src, c ^ (0 - 1))) }
    if oa == O_SUB() || oa == O_XOR() { if c == 0 { return sm_set_cmp(m, o, v, cc, src, x, m.ins.b[a]) } }
    if is_opc(m, a, O_ADD()) { return sm_set_cmp(m, o, v, cc, src, x, mk_const(m, o, src, c - right_num(m, a))) }
    if is_opc(m, a, O_XOR()) { return sm_set_cmp(m, o, v, cc, src, x, mk_const(m, o, src, right_num(m, a) ^ c)) }
    if oa == O_SUB() {
        if is_constant(m, x) { return sm_set_cmp(m, o, v, cc, src, m.ins.b[a], mk_const(m, o, src, m.ins.x[x] - c)) }
    }
    if is_opc(m, a, O_AND()) {
        // One bit is either set or not
        let u = if src == T_I32() { zx32(c) } else { c }
        if is_pow2(u) && right_num(m, a) == c { return sm_set_cmp(m, o, v, 1 - cc, src, a, mk_const(m, o, src, 0)) }
    }
    if c == 0 && is_opc(m, a, O_SREM()) {
        let d = right_num(m, a)
        if d > 0 && is_pow2(d) { return sm_set_cmp(m, o, v, cc, src, mk2(m, o, O_AND(), src, x, mk_const(m, o, src, d - 1)), b) }
    }
    if c == 0 && is_opc(m, a, O_SHR()) && one_use(o, a) {
        let n = right_num(m, a)
        if n > 0 && n < width(src) - 1 { return sm_set_cmp(m, o, v, if cc == C_EQ() { C_ULT() } else { C_UGT() }, src, x, mk_const(m, o, src, (1 << n) - cc)) }
    }
    if c == 0 && (oa == O_ABS() || oa == O_BSWAP() || oa == O_RBIT()) { return sm_set_cmp(m, o, v, cc, src, x, b) }
    return NO()
}

// A fixed-width interval need not have constant endpoints. Turn
// lo <= x < lo + width into (unsigned)(x - lo) < width only when
// the upper endpoint cannot wrap. The subtraction itself may wrap.
fn sm_window(mut m: Ir, mut o: Opt, lower: int, upper: int, lc: int, hc: int, both: int) -> int {
    let unsigned = lc == C_ULE() || lc == C_UGE()
    if !unsigned && lc != C_LE() && lc != C_GE() { return NO() }
    let less = if unsigned { C_ULT() } else { C_LT() }
    if hc != less && hc != cond_swap(less) { return NO() }
    let lo = if lc == C_LE() || lc == C_ULE() { m.ins.a[lower] } else { m.ins.b[lower] }
    let x = other_operand(m, lower, lo)
    if x != (if hc == less { m.ins.a[upper] } else { m.ins.b[upper] }) { return NO() }
    let hi = other_operand(m, upper, x)
    if !is_opc(m, hi, O_ADD()) || m.ins.a[hi] != lo { return NO() }
    let span = right_num(m, hi)
    let ty = m.ins.ty[x]
    let top = low_mask(width(ty) - b2i(!unsigned))
    let max_lo = top & (zeros(m, lo, 5) ^ (0 - 1))
    if span <= 0 || ult(top - span, max_lo) { return NO() }
    let offset = mk2(m, o, O_SUB(), ty, x, lo)
    return mk_cmp(m, o, if both == 1 { C_ULT() } else { C_UGE() }, ty, offset, m.ins.b[hi])
}

// Two comparisons of the same value joined by "and" (both = 1) or "or": an interval
fn sm_cmp_pair(mut m: Ir, mut o: Opt, v: int, both: int) -> int {
    let p = m.ins.a[v]
    let q = m.ins.b[v]
    let src = m.ins.k[p] >> 8
    let x = m.ins.a[p]
    if m.ins.k[q] >> 8 != src || !one_use(o, p) || !one_use(o, q) { return NO() }
    // The same operands: conditions join or exclude each other
    if m.ins.a[q] == x && m.ins.b[q] == m.ins.b[p] {
        if (m.ins.k[q] & 255) == cond_not(m.ins.k[p] & 255) { return mk_const(m, o, T_I32(), 1 - both) }
    }
    // As intervals lo <= x < hi that hold for "and", or that are excluded by "or"
    let c1 = if both == 1 { m.ins.k[p] & 255 } else { cond_not(m.ins.k[p] & 255) }
    let c2 = if both == 1 { m.ins.k[q] & 255 } else { cond_not(m.ins.k[q] & 255) }
    if !is_constant(m, m.ins.b[p]) || !is_constant(m, m.ins.b[q]) || m.ins.a[q] != x {
        if c1 == C_LE() || c1 == C_GE() || c1 == C_ULE() || c1 == C_UGE() {
            return sm_window(m, o, p, q, c1, c2, both)
        }
        return sm_window(m, o, q, p, c2, c1, both)
    }
    let n1 = m.ins.x[m.ins.b[p]]
    let n2 = m.ins.x[m.ins.b[q]]
    let low1 = c1 == C_GT() || c1 == C_GE()
    let low2 = c2 == C_GT() || c2 == C_GE()
    let high1 = c1 == C_LT() || c1 == C_LE()
    let high2 = c2 == C_LT() || c2 == C_LE()
    if !(low1 && high2) && !(low2 && high1) { return NO() }
    let lc = if low1 { c1 } else { c2 }
    let hc = if low1 { c2 } else { c1 }
    let ln = if low1 { n1 } else { n2 }
    let hn = if low1 { n2 } else { n1 }
    // Neither step wraps: the canonical forms exclude the extreme constants
    let lo = if lc == C_GT() { ln + 1 } else { ln }
    let hi = if hc == C_LE() { hn + 1 } else { hn }
    if lo >= hi { return mk_const(m, o, T_I32(), 1 - both) }
    let shifted = mk2(m, o, O_ADD(), src, x, mk_const(m, o, src, 0 - lo))
    return mk_cmp(m, o, if both == 1 { C_ULT() } else { C_UGE() }, src, shifted, mk_const(m, o, src, hi - lo))
}

// ---- selection ---------------------------------------------------------------------------------------------
fn sm_select(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let c = m.ins.a[v]
    let a = m.ins.b[v]
    let b = m.ins.c[v]
    if is_constant(m, c) { if m.ins.x[c] != 0 { return a } ; return b }
    if a == b { return a }
    let oc = m.ins.op[c]
    if is_opc(m, c, O_XOR()) {
        if right_num(m, c) == 1 && is_bool(m, m.ins.a[c]) {
            sm_operand(m, o, v, 0, m.ins.a[c])
            m.ins.b[v] = b
            m.ins.c[v] = a
            return AGAIN()
        }
    }
    if (a == c || b == c) && is_bool(m, c) {
        // c is 1 where the first value is chosen and 0 where the second one is
        let known = mk_const(m, o, ty, b2i(a == c))
        return mk3(m, o, O_SELECT(), ty, c, if a == c { known } else { a }, if a == c { b } else { known })
    }
    if m.ins.op[a] == O_SELECT() { if m.ins.a[a] == c { return mk3(m, o, O_SELECT(), ty, c, m.ins.b[a], b) } }
    if m.ins.op[b] == O_SELECT() { if m.ins.a[b] == c { return mk3(m, o, O_SELECT(), ty, c, a, m.ins.c[b]) } }
    if !is_int(ty) { return NO() }
    if is_constant(m, a) && is_constant(m, b) {
        let x = m.ins.x[a]
        let y = m.ins.x[b]
        if (x == 1 || x == 0 - 1) && y == 0 || x == 0 && y == 1 {
            mut t = mk_truth(m, o, c)
            if y == 1 { t = mk2(m, o, O_XOR(), T_I32(), t, mk_const(m, o, T_I32(), 1)) }
            if ty == T_I64() { t = mk1(m, o, O_ZEXT(), T_I64(), t) }
            if x == 0 - 1 { return mk1(m, o, O_NEG(), ty, t) }
            return t
        }
    }
    if ty == T_I32() && is_bool(m, a) && is_bool(m, b) && is_bool(m, c) {
        if equals(m, b, 0) { return mk2(m, o, O_AND(), ty, c, a) }
        if equals(m, a, 1) { return mk2(m, o, O_OR(), ty, c, b) }
        if equals(m, a, 0) { return mk2(m, o, O_AND(), ty, mk2(m, o, O_XOR(), ty, c, mk_const(m, o, ty, 1)), b) }
        if equals(m, b, 1) { return mk2(m, o, O_OR(), ty, mk2(m, o, O_XOR(), ty, c, mk_const(m, o, ty, 1)), a) }
    }
    if oc == O_ICMP() {
        let r = sm_select_cmp(m, o, v)
        if r != NO() { return r }
    }
    // One more or not
    if is_bool(m, c) {
        if is_one_more(m, a, b) { return mk2(m, o, O_ADD(), ty, b, as_number(m, o, c, ty)) }
        if is_one_more(m, b, a) { return mk2(m, o, O_ADD(), ty, a, as_number(m, o, mk2(m, o, O_XOR(), T_I32(), c, mk_const(m, o, T_I32(), 1)), ty)) }
    }
    return NO()
}

// Is v = x + 1?
fn is_one_more(m: Ir, v: int, x: int) -> bool {
    if !is_opc(m, v, O_ADD()) { return false }
    return m.ins.a[v] == x && right_num(m, v) == 1
}

fn as_number(mut m: Ir, mut o: Opt, c: int, ty: int) -> int {
    if ty == T_I32() { return c }
    return mk1(m, o, O_ZEXT(), ty, c)
}

// select (x cc y), a, b as minimum, maximum or absolute value
fn sm_select_cmp(mut m: Ir, mut o: Opt, v: int) -> int {
    let ty = m.ins.ty[v]
    let p = m.ins.a[v]
    let a = m.ins.b[v]
    let b = m.ins.c[v]
    let cc = m.ins.k[p] & 255
    let x = m.ins.a[p]
    let y = m.ins.b[p]
    if m.ins.k[p] >> 8 != ty { return NO() }
    if cc <= C_NE() {
        if has_pair(a, b, x, y) { if cc == C_EQ() { return b } ; return a }
        return NO()
    }
    // smin or umin when the smaller one is taken if cc holds, else the maximum
    let less = cc == C_LT() || cc == C_LE() || cc == C_ULT() || cc == C_ULE()
    let kind = if cc >= C_ULT() { O_UMIN() } else { O_SMIN() }
    if a == x && b == y { return mk2(m, o, if less { kind } else { kind + 1 }, ty, x, y) }
    if a == y && b == x { return mk2(m, o, if less { kind + 1 } else { kind }, ty, x, y) }
    if !is_constant(m, y) { return NO() }
    let n = m.ins.x[y]
    if cc <= C_GE() {
        // The bound of a clamp may be one away from the constant of the comparison
        let edge = if a == x { b } else { a }
        if (a == x || b == x) && is_constant(m, edge) {
            let k = m.ins.x[edge]
            let near = if cc == C_LT() { n - 1 } else if cc == C_LE() { n + 1 } else if cc == C_GT() { n + 1 } else { n - 1 }
            if k == n || k == near { return mk2(m, o, if less == (a == x) { O_SMIN() } else { O_SMAX() }, ty, x, edge) }
        }
        let zero = n == 0 || (n == 1 && cc == C_LT()) || (n == 0 - 1 && cc == C_GT())
        if zero {
            let neg = if less { a } else { b }
            let pos = if less { b } else { a }
            if pos == x && m.ins.op[neg] == O_NEG() { if m.ins.a[neg] == x { return mk1(m, o, O_ABS(), ty, x) } }
            // The negative absolute value
            if neg == x && m.ins.op[pos] == O_NEG() { if m.ins.a[pos] == x { return mk1(m, o, O_NEG(), ty, mk1(m, o, O_ABS(), ty, x)) } }
        }
    }
    return NO()
}

fn has_pair(a: int, b: int, x: int, y: int) -> bool { return (a == x && b == y) || (a == y && b == x) }

// ---- checked arithmetic -----------------------------------------------------------------------------------------
fn sm_checked(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let sub = op == O_SSUBT() || op == O_USUBT()
    let mul = op == O_SMULT() || op == O_UMULT()
    if is_constant(m, a) && is_constant(m, b) {
        if !fold_fits(op, ty, m.ins.x[a], m.ins.x[b]) { return NO() }
        return mk_const(m, o, ty, fold_bin(op_plain(op), ty, m.ins.x[a], m.ins.x[b]))
    }
    if sub && a == b { return mk_const(m, o, ty, 0) }
    if mul {
        if equals(m, a, 0) || equals(m, b, 1) { return a }
        if equals(m, b, 0) || equals(m, a, 1) { return b }
        if equals(m, b, 2) { return sm_set(m, o, v, op - 2, a, a) }
        if equals(m, a, 2) { return sm_set(m, o, v, op - 2, b, b) }
    } else {
        if equals(m, b, 0) { return a }
        if equals(m, a, 0) && !sub { return b }
    }
    // Known zeros at the top leave room for the result
    if sub { return NO() }
    let free = 64 - width(ty) + b2i(op <= O_SMULT())
    let x = clz64(zeros(m, a, 4) ^ (0 - 1))
    let y = clz64(zeros(m, b, 4) ^ (0 - 1))
    if x < free || y < free { return NO() }
    let fits = if mul { x + y >= 64 + free } else { x > free && y > free }
    if fits { return mk2(m, o, op_plain(op), ty, a, b) }
    return NO()
}

// The operation without its check
fn op_plain(op: int) -> int {
    if op >= O_UADDT() { return op - O_UADDT() + O_ADD() }
    return op - O_SADDT() + O_ADD()
}

// ---- floating point: only what gives the same bits ------------------------------------------------------------------
fn fold_float(mut o: Opt, op: int, ty: int, a: int, b: int, c: int) -> int {
    o.fp[0] = op
    o.fp[1] = a
    o.fp[2] = b
    o.fp[3] = c
    let r = host_float(o.fp)
    if ty == T_F32() || ty == T_I32() { return if ty == T_I32() { sx32(r) } else { zx32(r) } }
    return r
}

// A subnormal f32
fn is_small(x: int) -> bool { return (x & 2139095040) == 0 && (x & 8388607) != 0 }
fn sign_bit(ty: int) -> int { if ty == T_F32() { return 2147483648 } ; return MIN64() }
fn float_one(ty: int) -> int { if ty == T_F32() { return 1065353216 } ; return 4607182418800017408 }
fn float_two(ty: int) -> int { if ty == T_F32() { return 1073741824 } ; return 4611686018427387904 }

fn is_fnum(m: Ir, v: int, bits: int) -> bool { return m.ins.op[v] == O_CONST() && m.ins.x[v] == bits }

// The bits of 1 / x when x is a power of two whose reciprocal is a normal number, else 0
fn exact_inverse(ty: int, x: int) -> int {
    let mant = if ty == T_F32() { 23 } else { 52 }
    let most = if ty == T_F32() { 255 } else { 2047 }
    if (x & low_mask(mant)) != 0 { return 0 }
    let e = lsr(x, mant) & most
    let r = most - 1 - e
    if e == 0 || r <= 0 { return 0 }
    return (x & sign_bit(ty)) + (r << mant)
}

fn sm_float(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let sign = sign_bit(ty)
    let one = float_one(ty)
    if op == O_FADD() {
        if is_fnum(m, b, sign) { return a }
        if is_fnum(m, a, sign) { return b }
        if m.ins.op[b] == O_FNEG() { return sm_set(m, o, v, O_FSUB(), a, m.ins.a[b]) }
        if m.ins.op[a] == O_FNEG() { return sm_set(m, o, v, O_FSUB(), b, m.ins.a[a]) }
        return NO()
    }
    if op == O_FSUB() {
        if is_fnum(m, b, 0) { return a }
        if is_fnum(m, a, sign) { return sm_set(m, o, v, O_FNEG(), b, 0 - 1) }
        if m.ins.op[b] == O_FNEG() { return sm_set(m, o, v, O_FADD(), a, m.ins.a[b]) }
        return NO()
    }
    if op == O_FMUL() {
        if is_constant(m, a) && !is_constant(m, b) { return sm_set(m, o, v, O_FMUL(), b, a) }
        if is_fnum(m, b, one) { return a }
        if is_fnum(m, b, one + sign) { return sm_set(m, o, v, O_FNEG(), a, 0 - 1) }
        if is_fnum(m, b, float_two(ty)) { return sm_set(m, o, v, O_FADD(), a, a) }
        if m.ins.op[a] == O_FNEG() && m.ins.op[b] == O_FNEG() { return sm_set(m, o, v, O_FMUL(), m.ins.a[a], m.ins.a[b]) }
        if m.ins.op[a] == O_FNEG() && is_constant(m, b) { return sm_set(m, o, v, O_FMUL(), m.ins.a[a], mk_const(m, o, ty, m.ins.x[b] ^ sign)) }
        return NO()
    }
    if op == O_FDIV() {
        if is_constant(m, b) {
            if m.ins.x[b] == one { return a }
            let r = exact_inverse(ty, m.ins.x[b])
            if r != 0 { return sm_set(m, o, v, O_FMUL(), a, mk_const(m, o, ty, r)) }
        }
        if m.ins.op[a] == O_FNEG() && m.ins.op[b] == O_FNEG() { return sm_set(m, o, v, O_FDIV(), m.ins.a[a], m.ins.a[b]) }
        return NO()
    }
    if op == O_FMIN() || op == O_FMAX() { if a == b { return a } ; return NO() }
    if op == O_FNEG() { if m.ins.op[a] == O_FNEG() { return m.ins.a[a] } ; return NO() }
    if op == O_FABS() { if m.ins.op[a] == O_FNEG() { return sm_set(m, o, v, O_FABS(), m.ins.a[a], 0 - 1) } }
    if op == O_FABS() || (op >= O_FFLOOR() && op <= O_FROUND()) {
        // Nothing is left to round after rounding
        let oa = m.ins.op[a]
        if oa == op || (op != O_FABS() && oa >= O_FFLOOR() && oa <= O_FROUND()) { return a }
        if op != O_FABS() && (oa == O_SITOF() || oa == O_UITOF()) { return a }
    }
    return NO()
}

// a * b + c, a * b - c, c - a * b: signs move into the choice of the operation
fn sm_fused(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let c = m.ins.c[v]
    let na = m.ins.op[a] == O_FNEG()
    let nb = m.ins.op[b] == O_FNEG()
    if na || nb {
        let x = if na { m.ins.a[a] } else { a }
        let y = if nb { m.ins.a[b] } else { b }
        if na == nb { return mk3(m, o, op, ty, x, y, c) }
        if op != O_FMS() { return mk3(m, o, O_FMA() + O_FNMA() - op, ty, x, y, c) }
    }
    if m.ins.op[c] == O_FNEG() && op != O_FNMA() { return mk3(m, o, O_FMA() + O_FMS() - op, ty, a, b, m.ins.a[c]) }
    let one = float_one(ty)
    if is_fnum(m, a, one) || is_fnum(m, b, one) {
        let x = if is_fnum(m, a, one) { b } else { a }
        if op == O_FMA() { return mk2(m, o, O_FADD(), ty, x, c) }
        if op == O_FMS() { return mk2(m, o, O_FSUB(), ty, x, c) }
        return mk2(m, o, O_FSUB(), ty, c, x)
    }
    return NO()
}

fn sm_convert(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let oa = m.ins.op[a]
    if op == O_BITS() {
        if oa == O_BITS() { if m.ins.k[a] == ty { return m.ins.a[a] } }
        if oa == O_LOAD() && one_use(o, a) {
            // The other register file can load the same bytes
            let f = m.ins.k[a] & 15
            let to = if f == M_I64() && ty == T_F64() { M_F64() } else if f == M_F64() { M_I64() } else if f == M_F32() { M_I32() } else if (f == M_I32() || f == M_U32()) && ty == T_F32() { M_F32() } else { 0 - 1 }
            if to >= 0 {
                m.ins.k[a] = m.ins.k[a] - f + to
                m.ins.ty[a] = ty
                return a
            }
        }
        return NO()
    }
    if op == O_FCUT() { if oa == O_FEXT() { return m.ins.a[a] } ; return NO() }
    if op == O_FTOSI() && oa == O_SITOF() {
        // Every i32 has an exact f64
        if m.ins.k[a] == T_I32() && m.ins.ty[a] == T_F64() {
            if ty == T_I32() { return m.ins.a[a] }
            return sm_set(m, o, v, O_SEXT(), m.ins.a[a], 0 - 1)
        }
    }
    if op == O_SITOF() && oa == O_SEXT() {
        m.ins.k[v] = T_I32()
        return sm_set(m, o, v, op, m.ins.a[a], 0 - 1)
    }
    if (op == O_SITOF() || op == O_UITOF()) && oa == O_ZEXT() {
        m.ins.k[v] = T_I32()
        return sm_set(m, o, v, O_UITOF(), m.ins.a[a], 0 - 1)
    }
    return NO()
}

// ---- all operands are constants ----------------------------------------------------------------------------------------
fn sm_fold(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if !is_constant(m, a) { return NO() }
    let x = m.ins.x[a]
    if op == O_BITS() { return mk_const(m, o, ty, x) }
    if op >= O_NEG() && op <= O_TRUNC() { return mk_const(m, o, ty, fold_un(op, ty, x)) }
    if op >= O_FNEG() && op <= O_FROUND() { return mk_const(m, o, ty, fold_float(o, (op - O_FADD()) * 2 + ty - T_F32(), ty, x, 0, 0)) }
    if op >= O_SITOF() && op <= O_FTOUI() {
        let from = m.ins.k[v]
        let whole = if is_int(ty) { ty } else { from }
        let real = if is_int(ty) { from } else { ty }
        return mk_const(m, o, ty, fold_float(o, 32 + (op - O_SITOF()) * 4 + (whole - T_I32()) * 2 + real - T_F32(), ty, x, 0, 0))
    }
    if op == O_FEXT() || op == O_FCUT() { return mk_const(m, o, ty, fold_float(o, 48 + op - O_FEXT(), ty, x, 0, 0)) }
    if b < 0 { return NO() }
    if !is_constant(m, b) { return NO() }
    let y = m.ins.x[b]
    if op >= O_ADD() && op <= O_UMAX() { return mk_const(m, o, ty, fold_bin(op, ty, x, y)) }
    if op >= O_FADD() && op <= O_FMAX() {
        let r32 = fold_float(o, (op - O_FADD()) * 2 + ty - T_F32(), ty, x, y, 0)
        // The rounds of par(gpu) count subnormal numbers as zero wherever they run: the machine knows whether this is one
        if ty == T_F32() && (is_small(x) || is_small(y) || is_small(r32)) { return NO() }
        return mk_const(m, o, ty, r32)
    }
    if op == O_ICMP() { return mk_const(m, o, T_I32(), b2i(cond_holds(m.ins.k[v] & 255, x, y))) }
    if op == O_FCMP() {
        // 0 equal, 1 less, 2 greater, 3 not ordered
        let r = fold_float(o, 50 + (m.ins.k[v] >> 8) - T_F32(), T_I64(), x, y, 0)
        let cc = m.ins.k[v] & 255
        if cc == C_NE() { return mk_const(m, o, T_I32(), b2i(r != 0)) }
        let yes = (r == 0 && (cc == C_EQ() || cc == C_LE() || cc == C_GE())) || (r == 1 && (cc == C_LT() || cc == C_LE())) || (r == 2 && (cc == C_GT() || cc == C_GE()))
        return mk_const(m, o, T_I32(), b2i(yes))
    }
    if op >= O_FMA() && op <= O_FNMA() {
        let c = m.ins.c[v]
        if !is_constant(m, c) { return NO() }
        return mk_const(m, o, ty, fold_float(o, (op - O_FADD()) * 2 + ty - T_F32(), ty, x, y, m.ins.x[c]))
    }
    return NO()
}

// One step for one instruction
fn sm_step(mut m: Ir, mut o: Opt, v: int) -> int {
    let op = m.ins.op[v]
    if op >= O_ADD() && op <= O_TRUNC() {
        let r = sm_fold(m, o, v)
        if r != NO() { return r }
        // Constants to the right
        if (m.ops.flags[op] & 1) != 0 {
            let a = m.ins.a[v]
            if is_constant(m, a) {
                m.ins.a[v] = m.ins.b[v]
                m.ins.b[v] = a
            }
        }
        if op == O_ADD() { return sm_add(m, o, v) }
        if op == O_SUB() { return sm_sub(m, o, v) }
        if op == O_MUL() { return sm_mul(m, o, v) }
        if op == O_AND() { return sm_and(m, o, v) }
        if op == O_OR() { return sm_or(m, o, v) }
        if op == O_XOR() { return sm_xor(m, o, v) }
        if op <= O_ROR() { return sm_shift(m, o, v) }
        if op <= O_UREM() { return sm_div(m, o, v) }
        if op <= O_UMULH() { return sm_mulh(m, o, v) }
        if op <= O_UMAX() { return sm_minmax(m, o, v) }
        if op <= O_ZEXT16() { return sm_unary(m, o, v) }
        return sm_widen(m, o, v)
    }
    if op >= O_FADD() && op <= O_BITS() {
        let r = sm_fold(m, o, v)
        if r != NO() { return r }
        if op <= O_FROUND() { return sm_float(m, o, v) }
        if op <= O_FNMA() { return sm_fused(m, o, v) }
        return sm_convert(m, o, v)
    }
    if op == O_ICMP() { return sm_icmp(m, o, v) }
    if op == O_FCMP() { return sm_fold(m, o, v) }
    if op == O_SELECT() { return sm_select(m, o, v) }
    if op >= O_SADDT() && op <= O_UMULT() { return sm_checked(m, o, v) }
    if op == O_VEXT() { return sm_extract(m, v) }
    if op >= O_VAND() && op <= O_VSXTL() { return sm_lanes(m, o, v) }
    return NO()
}

// The simplest value that is the same as v; v itself may have been rewritten
fn simplify(mut m: Ir, mut o: Opt, v: int) -> int {
    mut n = 0
    while n < 12 {
        let r = sm_step(m, o, v)
        if r >= 0 { return r }
        if r == NO() { return v }
        n += 1
    }
    return v
}
