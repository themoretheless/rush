// Kernels as text of the Metal shading language, first part: values as expressions. The rest is in msl.r
//
// Every value has one C type. RIR has no signs in its types, so the type follows from the operation or from most of the
// users; where another one is wanted, a conversion is written, which never changes the bits. What the language leaves open
// or what the vendor's compiler uses against the program is avoided: signed numbers that overflow (only where gpu_range.r
// knows that they do not), counts of shifts, division by zero, conversions of floats that do not fit.

fn CT_ANY() -> int { return 0 }
fn CT_BOOL() -> int { return 1 }
fn CT_INT() -> int { return 2 }
fn CT_UINT() -> int { return 3 }
fn CT_LONG() -> int { return 4 }
fn CT_ULONG() -> int { return 5 }
fn CT_FLOAT() -> int { return 6 }

fn ct_name(t: int) -> str {
    if t == CT_BOOL() { return "bool" }
    if t == CT_INT() { return "int" }
    if t == CT_UINT() { return "uint" }
    if t == CT_LONG() { return "long" }
    if t == CT_ULONG() { return "ulong" }
    return "float"
}

// Type of a number in memory: names of their own, see msl_head
fn ct_elem(f: int) -> str {
    if f == M_U8() { return "u8" }
    if f == M_I8() { return "i8" }
    if f == M_U16() { return "u16" }
    if f == M_BF16() { return "bf16" }
    if f == M_I16() { return "i16" }
    if f == M_U32() { return "u32" }
    if f == M_I32() { return "i32" }
    if f == M_I64() { return "i64" }
    if f == M_F16() { return "f16" }
    if f == M_F32() { return "f32" }
    return "f64"
}

fn ct_size(f: int) -> int {
    if f <= M_I8() { return 1 }
    if f <= M_I16() || f == M_F16() || f == M_BF16() { return 2 }
    if f <= M_I32() || f == M_F32() { return 4 }
    return 8
}

// The type of an element once it is read, 0 = it has to be converted in any case
fn ct_of_elem(f: int) -> int {
    if f == M_U32() { return CT_UINT() }
    if f == M_I32() { return CT_INT() }
    if f == M_I64() { return CT_LONG() }
    if f == M_F32() { return CT_FLOAT() }
    if f == M_F64() { return CT_ULONG() }
    return CT_ANY()
}

fn ct_signed(t: int) -> bool { return t == CT_INT() || t == CT_LONG() }

// Bits of x.at.need: which helpers the text uses
fn MH_FAIL() -> int { return 1 }
fn MH_DIV() -> int { return 2 }
fn MH_REM() -> int { return 4 }
fn MH_TOINT() -> int { return 8 }
fn MH_FLUSH() -> int { return 16 }
fn MH_FMIN() -> int { return 32 }
fn MH_FMAX() -> int { return 64 }
fn MH_AWAY() -> int { return 128 }
fn MH_BF16() -> int { return 256 }
fn MH_SWAP() -> int { return 512 }
fn MH_ABS() -> int { return 1024 }
fn MH_ADD() -> int { return 2048 }
fn MH_SUB() -> int { return 4096 }
fn MH_MUL() -> int { return 8192 }
fn MH_CAS() -> int { return 16384 }
fn MH_WIDE() -> int { return 32768 }
fn MH_COPIES() -> int { return 1 << 16 }      // six bits: to device or thread, from device, thread or constant
fn MH_FILL() -> int { return 1 << 22 }      // two bits: device, thread
fn MH_CLZ() -> int { return 1 << 24 }
fn MH_ONES() -> int { return 1 << 25 }

fn msl_need(mut x: Msl, bit: int) { x.at.need = bor(x.at.need, bit) }

// ---- numbers ---------------------------------------------------------------------------------------------------------------
fn msl_s32(v: int) -> int { return (v << 32) >> 32 }

fn mx_const(mut x: Msl, m: Ir, v: int, want: int, prec: int) {
    let n = if m.ins.op[v] == O_UNDEF() { 0 } else { m.ins.x[v] }
    let t = if want == CT_ANY() { x.ty.d[v] } else { want }
    if t == CT_BOOL() {
        put_str(x.o, if n == 0 { "false" } else { "true" })
        return
    }
    if t == CT_FLOAT() {
        // The vendor's compiler computes with subnormal constants, the GPU counts them as zero
        mx_float(x.o, if (n & 2139095040) == 0 { n & 2147483648 } else { n & 4294967295 }, prec)
        return
    }
    if t == CT_INT() || t == CT_LONG() {
        let s = if t == CT_INT() || m.ins.ty[v] == T_I32() { msl_s32(n) } else { n }
        mx_signed(x.o, s, t, prec)
        return
    }
    // A narrow number with 64 bits is only wanted for the record of a failed check
    let u = if t == CT_UINT() { n & 4294967295 } else if m.ins.ty[v] == T_I32() { msl_s32(n) } else { n }
    if u < 0 || u >= 16777216 {
        put_str(x.o, "0x")
        mx_hex(x.o, u)
    } else {
        put_int(x.o, u)
    }
    put_str(x.o, if t == CT_UINT() { "u" } else { "ul" })
}

fn mx_signed(mut o: Bytes, s: int, t: int, prec: int) {
    let least = if t == CT_INT() { 0 - 2147483648 } else { 1 << 63 }
    let wrap = s < 0 && prec > 12
    if s == least {
        put_str(o, if t == CT_INT() { "(-2147483647 - 1)" } else { "(-9223372036854775807L - 1)" })
        return
    }
    if wrap { put(o, 40) }
    put_int(o, s)
    if t == CT_LONG() { put(o, 76) }
    if wrap { put(o, 41) }
}

fn mx_hex(mut o: Bytes, u: int) {
    mut digits = 16
    while digits > 1 && ((u >> (4 * digits - 4)) & 15) == 0 { digits -= 1 }
    put_hex(o, u, digits)
}

// The shortest decimal number that is read as the same float, or a hexadecimal one
fn mx_float(mut o: Bytes, bits: int, prec: int) {
    let exp = (bits >> 23) & 255
    let frac = bits & 8388607
    if (exp == 255 && frac != 0) || (exp == 0 && frac != 0) {
        put_str(o, "as_type<float>(0x")
        put_hex(o, bits, 8)
        put_str(o, "u)")
        return
    }
    let minus = bits >= 2147483648
    let wrap = minus && prec > 12
    if wrap { put(o, 40) }
    if minus { put(o, 45) }
    if exp == 255 {
        put_str(o, "INFINITY")
    } else if exp == 0 {
        put_str(o, "0.0f")
    } else if !mx_decimal(o, frac + 8388608, exp - 150) {
        put_str(o, "0x1.")
        mut rest = frac << 1
        mut digits = 6
        while digits > 1 && (rest & 15) == 0 {
            rest = rest >> 4
            digits -= 1
        }
        put_hex(o, rest, digits)
        put(o, 112)
        put_int(o, exp - 127)
        put(o, 102)
    }
    if wrap { put(o, 41) }
}

// mant * 2^e in decimal digits; false if that takes more than nine behind the point or more than 18 in front of it
fn mx_decimal(mut o: Bytes, mant: int, e: int) -> bool {
    if e >= 0 {
        if e > 35 { return false }
        put_int(o, mant << e)
        put_str(o, ".0f")
        return true
    }
    let sh = 0 - e
    if sh > 60 { return false }
    mut ten = 1
    mut d = 0
    while d <= 11 {
        let p = mant * ten
        let q = (p + (1 << (sh - 1))) >> sh
        let off = (q << sh) - p
        // Closer than a quarter of the distance to the next float
        if q > 0 && 4 * max2(off, 0 - off) < ten {
            mx_digits(o, q, d, ten)
            return true
        }
        ten = ten * 10
        d += 1
    }
    return false
}

// q / ten, ten = 10^d
fn mx_digits(mut o: Bytes, q: int, d: int, ten: int) {
    mut lead = 1
    mut digits = 1
    while lead * 10 <= q {
        lead = lead * 10
        digits += 1
    }
    let e = digits - 1 - d
    if e >= 0 - 4 {
        put_int(o, q / ten)
        put(o, 46)
        mx_padded(o, q % ten, d)
        if d == 0 { put(o, 48) }
    } else {
        put_int(o, q / lead)
        if digits > 1 {
            put(o, 46)
            mx_padded(o, q % lead, digits - 1)
        }
        put(o, 101)
        put_int(o, e)
    }
    put(o, 102)
}

fn mx_padded(mut o: Bytes, n: int, digits: int) {
    mut ten = 1
    for i in irange(1, digits) { ten = ten * 10 }
    mut left = digits
    while left > 0 {
        put(o, 48 + (n / ten) % 10)
        ten = ten / 10
        left -= 1
    }
}

// ---- names -----------------------------------------------------------------------------------------------------------------
fn gx_scope_up(x: Msl, l: int) -> int {
    let o = x.s.x.own.d[l]
    if o < 0 { return 0 - 1 }
    return x.frame.d[x.s.x.at.d[o]]
}

// The innermost list around both
fn msl_meet(x: Msl, p: int, q: int) -> int {
    mut a = p
    mut b = q
    while a != b {
        if x.s.x.deep.d[a] >= x.s.x.deep.d[b] { a = gx_scope_up(x, a) } else { b = gx_scope_up(x, b) }
    }
    return a
}

// A variable is named here. The first pass over the text only finds out where it has to be declared
fn msl_seen(mut x: Msl, v: int) {
    if x.at.dry == 0 { return }
    x.spot.d[v] = if x.spot.d[v] < 0 { x.at.cur } else { msl_meet(x, x.spot.d[v], x.at.cur) }
}

fn msl_name(mut x: Msl, v: int) {
    msl_seen(x, v)
    if x.temp.d[v] >= 0 {
        put(x.o, 116)
        put_int(x.o, x.temp.d[v])
        return
    }
    let t = x.ty.d[v]
    put_str(x.o, if t == CT_INT() { "i" } else if t == CT_UINT() { "u" } else if t == CT_FLOAT() { "f" } else if t == CT_BOOL() { "b" } else if t == CT_LONG() { "l" } else { "m" })
    put_int(x.o, x.id.d[v])
}

fn msl_line(mut x: Msl) { for i in irange(0, x.at.tab) { put_str(x.o, "    ") } }

// "int i3 = ", or "i3 = " when it is declared already
fn msl_set(mut x: Msl, v: int) {
    msl_line(x)
    if x.at.dry == 1 {
        if x.first.d[v] < 0 { x.first.d[v] = x.at.node }
    } else if x.id.d[v] < 0 {
        msl_number(x)
        x.id.d[v] = x.at.count
        put_str(x.o, ct_name(x.ty.d[v]))
        put(x.o, 32)
    }
    msl_name(x, v)
    put_str(x.o, " = ")
}
fn msl_done(mut x: Msl) {
    put(x.o, 59)
    put(x.o, 10)
}

// ---- expressions --------------------------------------------------------------------------------------------------------------
// Value v as C type `want`. prec: how tight the text around it binds (C: 1 ?: 2 || 3 && 4 | 5 ^ 6 & 7 == 8 < 9 << 10 + 11 * 12
// unary 13 postfix)
fn mx(mut x: Msl, mut k: Gpu, m: Ir, v: int, want: int, prec: int) {
    let op = m.ins.op[v]
    if op == O_CONST() || op == O_UNDEF() {
        mx_const(x, m, v, want, prec)
        return
    }
    if op == O_SEXT() || op == O_ZEXT() {
        // Any 64-bit type: the number that is widened decides what comes into the upper half
        put_str(x.o, if want == CT_ANY() { ct_name(x.ty.d[v]) } else { ct_name(want) })
        put(x.o, 40)
        mx(x, k, m, m.ins.a[v], if op == O_SEXT() { CT_INT() } else { CT_UINT() }, 0)
        put(x.o, 41)
        return
    }
    let t = x.ty.d[v]
    if want == CT_BOOL() && t != CT_BOOL() {
        mx_open(x, prec > 7)
        mx(x, k, m, v, t, 8)
        put_str(x.o, " != 0")
        mx_close(x, prec > 7)
        return
    }
    if want != CT_ANY() && want != t {
        put_str(x.o, ct_name(want))
        put(x.o, 40)
        mx(x, k, m, v, t, 0)
        put(x.o, 41)
        return
    }
    if x.how.d[v] == MW_VAR() {
        msl_name(x, v)
        return
    }
    if op == O_PARAM() {
        mx_param(x, m, v)
        return
    }
    if op == O_LOAD() {
        mx_load(x, k, m, v, prec)
        return
    }
    if op == O_SLOT() || op == O_ADDR() {
        mx_signed(x.o, 16 + gpu_get(x.area.base, v), CT_LONG(), prec)
        return
    }
    if op <= O_UMAX() {
        mx_int2(x, k, m, v, t, prec)
    } else if op <= O_TRUNC() {
        mx_int1(x, k, m, v, t, prec)
    } else if op >= O_FADD() && op <= O_FNMA() {
        mx_float_op(x, k, m, v, prec)
    } else if op >= O_SITOF() && op <= O_BITS() {
        mx_convert(x, k, m, v, t)
    } else if op == O_ICMP() || op == O_FCMP() {
        mx_compare(x, k, m, v, false, prec)
    } else if op == O_SELECT() {
        mx_open(x, prec > 1)
        mx(x, k, m, m.ins.a[v], CT_BOOL(), 2)
        put_str(x.o, " ? ")
        mx(x, k, m, m.ins.b[v], t, 2)
        put_str(x.o, " : ")
        mx(x, k, m, m.ins.c[v], t, 2)
        mx_close(x, prec > 1)
    } else {
        mx_callx(x, k, m, v)
    }
}

fn mx_open(mut x: Msl, yes: bool) { if yes { put(x.o, 40) } }
fn mx_close(mut x: Msl, yes: bool) { if yes { put(x.o, 41) } }

// The index of the round, or the address of the environment
fn mx_param(mut x: Msl, m: Ir, v: int) {
    let i = m.ins.x[v]
    if i == 3 {
        put_str(x.o, "0L")
        return
    }
    x.axis.d[i] = bor(x.axis.d[i], 1)
    put_str(x.o, "long(")
    put(x.o, 120 + i)
    put(x.o, 41)
}

fn mx_two(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int, op: str, own: int, prec: int) {
    mx_open(x, own < prec)
    mx(x, k, m, m.ins.a[v], t, own)
    put_str(x.o, op)
    mx(x, k, m, m.ins.b[v], t, own + 1)
    mx_close(x, own < prec)
}

// name(a) or name(a, b) with operands of type t
fn mx_call(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int, name: str, n: int) {
    put_str(x.o, name)
    put(x.o, 40)
    mx(x, k, m, m.ins.a[v], t, 0)
    if n > 1 {
        put_str(x.o, ", ")
        mx(x, k, m, m.ins.b[v], t, 0)
    }
    if n > 2 {
        put_str(x.o, ", ")
        mx(x, k, m, m.ins.c[v], t, 0)
    }
    put(x.o, 41)
}

// Both arms of the operation in the type of the result; the result of a helper has it too
fn mx_int2(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int, prec: int) {
    let op = m.ins.op[v]
    if op == O_ADD() {
        mx_two(x, k, m, v, t, " + ", 10, prec)
    } else if op == O_SUB() {
        mx_two(x, k, m, v, t, " - ", 10, prec)
    } else if op == O_MUL() {
        mx_two(x, k, m, v, t, " * ", 11, prec)
    } else if op >= O_AND() && op <= O_XOR() {
        if t == CT_BOOL() {
            mx_bool2(x, k, m, v, op, prec)
        } else {
            // Bit operations keep brackets around everything inside of them that is an operation too
            mx_open(x, prec > 0)
            mx(x, k, m, m.ins.a[v], t, 12)
            put_str(x.o, if op == O_AND() { " & " } else if op == O_OR() { " | " } else { " ^ " })
            mx(x, k, m, m.ins.b[v], t, 12)
            mx_close(x, prec > 0)
        }
    } else if op == O_SHL() || op == O_SHR() || op == O_SAR() {
        mx_open(x, prec > 0)
        mx(x, k, m, m.ins.a[v], t, 12)
        put_str(x.o, if op == O_SHL() { " << " } else { " >> " })
        mx_count(x, k, m, m.ins.b[v], m.ins.ty[v], false)
        mx_close(x, prec > 0)
    } else if op == O_ROR() {
        put_str(x.o, "rotate(")
        mx(x, k, m, m.ins.a[v], t, 0)
        put_str(x.o, if t == CT_ULONG() { ", ulong(" } else { ", uint(" })
        mx_count(x, k, m, m.ins.b[v], m.ins.ty[v], true)
        put_str(x.o, "))")
    } else if op >= O_SDIV() && op <= O_UREM() {
        mx_divide(x, k, m, v, t, prec)
    } else if op == O_SMULH() || op == O_UMULH() {
        mx_call(x, k, m, v, t, "mulhi", 2)
    } else {
        mx_call(x, k, m, v, t, if op == O_SMIN() || op == O_UMIN() { "min" } else { "max" }, 2)
    }
}

// The count of a shift below the width of the number; `turn` = the count that turns the other way
fn mx_count(mut x: Msl, mut k: Gpu, m: Ir, u: int, ty: int, turn: bool) {
    let mask = if ty == T_I32() { 31 } else { 63 }
    if m.ins.op[u] == O_CONST() {
        put_int(x.o, if turn { (0 - m.ins.x[u]) & mask } else { m.ins.x[u] & mask })
        return
    }
    put_str(x.o, if turn { "(0 - int(" } else { "(int(" })
    mx(x, k, m, u, CT_ANY(), 0)
    put_str(x.o, if ty == T_I32() { ") & 31)" } else { ") & 63)" })
}

fn mx_bool2(mut x: Msl, mut k: Gpu, m: Ir, v: int, op: int, prec: int) {
    let b = m.ins.b[v]
    if op == O_XOR() && m.ins.op[b] == O_CONST() {
        if m.ins.x[b] != 0 {
            put(x.o, 33)
            mx(x, k, m, m.ins.a[v], CT_BOOL(), 12)
        } else {
            mx(x, k, m, m.ins.a[v], CT_BOOL(), prec)
        }
        return
    }
    if op == O_AND() {
        mx_two(x, k, m, v, CT_BOOL(), " && ", 3, if prec == 2 { 12 } else { prec })
    } else if op == O_OR() {
        mx_two(x, k, m, v, CT_BOOL(), " || ", 2, if prec == 3 { 12 } else { prec })
    } else {
        mx_two(x, k, m, v, CT_BOOL(), " != ", 7, prec)
    }
}

// Division is a plain one when the divisor is a number that cannot make trouble
fn mx_divide(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int, prec: int) {
    let op = m.ins.op[v]
    let b = m.ins.b[v]
    let rem = op == O_SREM() || op == O_UREM()
    mut plain = false
    if m.ins.op[b] == O_CONST() {
        let n = if m.ins.ty[v] == T_I32() { msl_s32(m.ins.x[b]) } else { m.ins.x[b] }
        plain = n != 0 && (n != 0 - 1 || !ct_signed(t))
    }
    if plain {
        mx_two(x, k, m, v, t, if rem { " % " } else { " / " }, 11, prec)
        return
    }
    msl_need(x, if rem { MH_REM() } else { MH_DIV() })
    mx_call(x, k, m, v, t, if rem { "rem_any" } else { "div_any" }, 2)
}

fn mx_int1(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int, prec: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    if op == O_TRUNC() {
        if m.ins.op[a] == O_PARAM() && m.ins.x[a] < 3 {
            // The type of x, y, z is made to fit
            let i = m.ins.x[a]
            x.axis.d[i] = bor(x.axis.d[i], 1)
            put(x.o, 120 + i)
            return
        }
        put_str(x.o, ct_name(t))
        put(x.o, 40)
        mx(x, k, m, a, CT_ANY(), 0)
        put(x.o, 41)
        return
    }
    if op == O_NEG() || op == O_NOT() {
        mx_open(x, prec > 12)
        put(x.o, if op == O_NEG() { 45 } else { 126 })
        mx(x, k, m, a, t, 13)
        mx_close(x, prec > 12)
        return
    }
    if op >= O_SEXT8() && op <= O_ZEXT16() {
        put_str(x.o, ct_name(t))
        put_str(x.o, if op == O_SEXT8() { "(char(" } else if op == O_SEXT16() { "(short(" } else if op == O_ZEXT8() { "(uchar(" } else { "(ushort(" })
        mx(x, k, m, a, CT_ANY(), 0)
        put_str(x.o, "))")
        return
    }
    if op == O_ABS() { msl_need(x, MH_ABS()) }
    if op == O_BSWAP() { msl_need(x, MH_SWAP()) }
    if op == O_CLZ() { msl_need(x, MH_CLZ()) }
    if op == O_POPCNT() { msl_need(x, MH_ONES()) }
    mx_call(x, k, m, v, t, if op == O_CLZ() { "leading_zeros" } else if op == O_CTZ() { "ctz" } else if op == O_POPCNT() { "count_ones" } else if op == O_RBIT() { "reverse_bits" } else if op == O_ABS() { "abs_wrap" } else { "swap_bytes" }, 1)
}

// flip: the opposite. !(a < b) is not a >= b for floats
fn mx_compare(mut x: Msl, mut k: Gpu, m: Ir, v: int, flip: bool, prec: int) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    mut cond = m.ins.k[v] & 255
    if m.ins.op[v] == O_FCMP() {
        if flip && cond > C_NE() {
            put_str(x.o, "!(")
            mx_two(x, k, m, v, CT_FLOAT(), mx_sign(cond), 8, 0)
            put(x.o, 41)
            return
        }
        if flip { cond = 1 - cond }
        mx_two(x, k, m, v, CT_FLOAT(), mx_sign(cond), if cond <= C_NE() { 7 } else { 8 }, prec)
        return
    }
    if flip { cond = mx_opposite(cond) }
    let wide = m.ins.ty[a] == T_I64()
    if cond > C_NE() {
        let t = if cond >= C_ULT() { if wide { CT_ULONG() } else { CT_UINT() } } else { if wide { CT_LONG() } else { CT_INT() } }
        mx_two(x, k, m, v, t, mx_sign(cond), 8, prec)
        return
    }
    let first = if m.ins.op[a] == O_CONST() { b } else { a }
    if x.ty.d[first] == CT_BOOL() && m.ins.op[b] == O_CONST() && first == a && (m.ins.x[b] == 0 || m.ins.x[b] == 1) {
        // b == 0, b != 1: not b
        if (cond == C_EQ()) == (m.ins.x[b] == 0) {
            mx_not(x, k, m, a, prec)
        } else {
            mx(x, k, m, a, CT_BOOL(), prec)
        }
        return
    }
    mx_two(x, k, m, v, if x.ty.d[first] == CT_BOOL() { CT_INT() } else { x.ty.d[first] }, mx_sign(cond), 7, prec)
}

fn mx_opposite(cond: int) -> int {
    if cond <= C_NE() { return 1 - cond }
    if cond <= C_GE() { return 7 - cond }
    return 15 - cond
}

fn mx_sign(cond: int) -> str {
    if cond == C_EQ() { return " == " }
    if cond == C_NE() { return " != " }
    if cond == C_LT() || cond == C_ULT() { return " < " }
    if cond == C_LE() || cond == C_ULE() { return " <= " }
    if cond == C_GT() || cond == C_UGT() { return " > " }
    return " >= "
}

// The opposite of a value that is a condition
fn mx_not(mut x: Msl, mut k: Gpu, m: Ir, v: int, prec: int) {
    let op = m.ins.op[v]
    if x.how.d[v] == MW_EXPR() && (op == O_ICMP() || op == O_FCMP()) {
        mx_compare(x, k, m, v, true, prec)
        return
    }
    if x.ty.d[v] != CT_BOOL() && op != O_CONST() {
        mx_open(x, prec > 7)
        mx(x, k, m, v, CT_ANY(), 8)
        put_str(x.o, " == 0")
        mx_close(x, prec > 7)
        return
    }
    put(x.o, 33)
    mx(x, k, m, v, CT_BOOL(), 12)
}

// A condition of gpu_shape.r
fn mx_cond(mut x: Msl, mut k: Gpu, m: Ir, c: int, prec: int) {
    let op = x.s.cop.d[c]
    if op == GC_IS() {
        mx(x, k, m, x.s.ca.d[c], CT_BOOL(), prec)
        return
    }
    if op == GC_NOT() {
        mx_not(x, k, m, x.s.ca.d[c], prec)
        return
    }
    let own = if op == GC_BOTH() { 3 } else { 2 }
    // Brackets where && and || meet
    let wrap = prec > own || (prec > 0 && prec != own)
    mx_open(x, wrap)
    mx_cond(x, k, m, x.s.ca.d[c], own)
    put_str(x.o, if op == GC_BOTH() { " && " } else { " || " })
    mx_cond(x, k, m, x.s.cb.d[c], own)
    mx_close(x, wrap)
}

// ---- floats -------------------------------------------------------------------------------------------------------------------
fn mx_float_op(mut x: Msl, mut k: Gpu, m: Ir, v: int, prec: int) {
    let op = m.ins.op[v]
    if m.ins.ty[v] == T_F64() {
        gpu_fail(k, m, v, "f64 has no arithmetic in a kernel; convert to f32 in front of the loop, or let the loop run on the CPU")
        return
    }
    let f = CT_FLOAT()
    if op == O_FADD() {
        mx_two(x, k, m, v, f, " + ", 10, prec)
    } else if op == O_FSUB() {
        mx_two(x, k, m, v, f, " - ", 10, prec)
    } else if op == O_FMUL() {
        mx_two(x, k, m, v, f, " * ", 11, prec)
    } else if op == O_FDIV() {
        mx_two(x, k, m, v, f, " / ", 11, prec)
    } else if op == O_FMIN() || op == O_FMAX() {
        mx_least(x, k, m, v, op == O_FMIN(), m.ins.a[v], m.ins.b[v])
    } else if op == O_FNEG() {
        mx_open(x, prec > 12)
        put(x.o, 45)
        mx(x, k, m, m.ins.a[v], f, 13)
        mx_close(x, prec > 12)
    } else if op == O_FMA() {
        mx_call(x, k, m, v, f, "fma", 3)
    } else if op == O_FMS() || op == O_FNMA() {
        // a * b - c and c - a * b
        put_str(x.o, if op == O_FMS() { "fma(" } else { "fma(-" })
        mx(x, k, m, m.ins.a[v], f, if op == O_FMS() { 0 } else { 13 })
        put_str(x.o, ", ")
        mx(x, k, m, m.ins.b[v], f, 0)
        put_str(x.o, if op == O_FMS() { ", -" } else { ", " })
        mx(x, k, m, m.ins.c[v], f, if op == O_FMS() { 13 } else { 0 })
        put(x.o, 41)
    } else {
        mx_call(x, k, m, v, f, if op == O_FABS() { "fabs" } else if op == O_FSQRT() { "precise::sqrt" } else if op == O_FFLOOR() { "floor" } else if op == O_FCEIL() { "ceil" } else if op == O_FTRUNC() { "trunc" } else { "rint" }, 1)
    }
}

// minNum and maxNum. The function of the machine gives the bits of one operand, also those of a number that counts as zero,
// and either zero when both are zeros
fn mx_least(mut x: Msl, mut k: Gpu, m: Ir, v: int, low: bool, a: int, b: int) {
    let number = mx_normal(m, a) || mx_normal(m, b)
    let lazy = gpu_get(x.lazy, v) == 1
    if number && !lazy {
        msl_need(x, MH_FLUSH())
        put_str(x.o, "flush(")
    }
    if !number { msl_need(x, bor(MH_FLUSH(), if low { MH_FMIN() } else { MH_FMAX() })) }
    put_str(x.o, if number { if low { "fmin(" } else { "fmax(" } } else { if low { "fmin_any(" } else { "fmax_any(" } })
    mx(x, k, m, a, CT_FLOAT(), 0)
    put_str(x.o, ", ")
    mx(x, k, m, b, CT_FLOAT(), 0)
    put(x.o, 41)
    if number && !lazy { put(x.o, 41) }
}

fn mx_normal(m: Ir, v: int) -> bool {
    if m.ins.op[v] != O_CONST() { return false }
    let exp = (m.ins.x[v] >> 23) & 255
    return exp > 0 && exp < 255
}

fn mx_convert(mut x: Msl, mut k: Gpu, m: Ir, v: int, t: int) {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let from = m.ins.ty[a]
    if op == O_BITS() {
        if from == T_I64() || from == T_F64() {
            // Numbers of 64 bits are integers here in any case
            mx(x, k, m, a, t, 13)
            return
        }
        put_str(x.o, "as_type<")
        put_str(x.o, ct_name(t))
        put_str(x.o, ">(")
        if from == T_F32() { mx(x, k, m, a, CT_FLOAT(), 0) } else { mx(x, k, m, a, if x.ty.d[a] == CT_BOOL() { CT_INT() } else { CT_ANY() }, 0) }
        put(x.o, 41)
        return
    }
    if op == O_FEXT() || op == O_FCUT() || from == T_F64() || m.ins.ty[v] == T_F64() {
        gpu_fail(k, m, v, "f64 has no arithmetic in a kernel; convert to f32 in front of the loop, or let the loop run on the CPU")
        return
    }
    if op == O_SITOF() || op == O_UITOF() {
        put_str(x.o, "float(")
        if op == O_SITOF() { mx(x, k, m, a, if from == T_I32() { CT_INT() } else { CT_LONG() }, 0) } else { mx(x, k, m, a, if from == T_I32() { CT_UINT() } else { CT_ULONG() }, 0) }
        put(x.o, 41)
        return
    }
    msl_need(x, MH_TOINT())
    put_str(x.o, "to_")
    put_str(x.o, ct_name(t))
    put(x.o, 40)
    mx(x, k, m, a, CT_FLOAT(), 0)
    put(x.o, 41)
}

// The functions of C that are exact, plus workgroup shared-memory / barrier intrinsics
fn mx_callx(mut x: Msl, mut k: Gpu, m: Ir, v: int) {
    let name = m.ins.x[v]
    let n = m.ins.b[v]
    let at = m.ins.a[v]
    let wg = gpu_is_wg(m, v)
    if wg > 0 {
        if wg == 1 { put_str(x.o, "(i64)tid.x") ; return }
        if wg == 2 { put_str(x.o, "(i64)gid.x") ; return }
        if wg == 3 { put_str(x.o, "(i64)tgs.x") ; return }
        if wg == 5 {
            put_str(x.o, "rt_wg[(uint)(")
            mx(x, k, m, m.pool.d[at], CT_INT(), 0)
            put_str(x.o, ") & 4095u]")
            return
        }
        if wg == 7 {
            put_str(x.o, "as_type<i32>(rt_wg[(uint)(")
            mx(x, k, m, m.pool.d[at], CT_INT(), 0)
            put_str(x.o, ") & 4095u])")
            return
        }
        return
    }
    let f = msl_function(m, name)
    if f == 0 || n != (if f >= 8 { 3 } else if f >= 6 { 2 } else { 1 }) {
        gpu_fail_name(k, m, v, "the function ", name, " does not exist in a kernel; the functions of math are written in Rush and can be used")
        return
    }
    if f == 6 || f == 7 {
        mx_least(x, k, m, v, f == 6, m.pool.d[at], m.pool.d[at + 1])
        return
    }
    if f == 5 { msl_need(x, MH_AWAY()) }
    put_str(x.o, if f == 1 { "precise::sqrt(" } else if f == 2 { "floor(" } else if f == 3 { "ceil(" } else if f == 4 { "trunc(" } else if f == 5 { "round_away(" } else { "fma(" })
    for i in irange(0, n) {
        if i > 0 { put_str(x.o, ", ") }
        mx(x, k, m, m.pool.d[at + i], CT_FLOAT(), 0)
    }
    put(x.o, 41)
}

fn msl_function(m: Ir, name: int) -> int {
    if name_is(m.names, name, "sqrtf") { return 1 }
    if name_is(m.names, name, "floorf") { return 2 }
    if name_is(m.names, name, "ceilf") { return 3 }
    if name_is(m.names, name, "truncf") { return 4 }
    if name_is(m.names, name, "roundf") { return 5 }
    if name_is(m.names, name, "fminf") { return 6 }
    if name_is(m.names, name, "fmaxf") { return 7 }
    if name_is(m.names, name, "fmaf") { return 8 }
    return 0
}

// ---- memory -------------------------------------------------------------------------------------------------------------------
// The format an access is written with: the one of the pointer when both only differ in signs
fn msl_format(x: Msl, k: Gpu, m: Ir, base: int, f: int) -> int {
    let own = msl_pointer_format(x, k, m, base)
    if own == f { return f }
    if own >= M_U32() && own <= M_I32() && f >= M_U32() && f <= M_I32() { return own }
    return f
}

// Format of the elements a typed pointer or array points to, -1 when it is only an address
fn msl_pointer_format(x: Msl, k: Gpu, m: Ir, base: int) -> int {
    let g = msl_field_of(x, k, m, base)
    if g >= 0 { return if x.field.ptr.d[g] > 0 { x.field.elem.d[g] } else { 0 - 1 } }
    let a = msl_area_of(x, k, m, base)
    if a >= 0 { return x.area.fmt.d[a] }
    return 0 - 1
}

// The field of the environment a value is read from, -1 if it is something else
fn msl_field_of(x: Msl, k: Gpu, m: Ir, v: int) -> int {
    if m.ins.op[v] != O_LOAD() { return 0 - 1 }
    return gpu_get(x.field.of, v)
}

// The array of a slot or of read only data an address belongs to
fn msl_area_of(x: Msl, k: Gpu, m: Ir, v: int) -> int {
    let space = gpu_get(k.kind, v)
    if space == GS_SLOT() { return x.area.of.d[k.root.d[v]] }
    if space == GS_DATA() { return if k.root.d[v] >= 0 { x.area.of.d[k.root.d[v]] } else { x.area.pool } }
    return 0 - 1
}

fn mx_index(mut x: Msl, mut k: Gpu, m: Ir, i: int, prec: int) {
    let op = m.ins.op[i]
    if m.ins.ty[i] == T_I32() {
        mx(x, k, m, i, CT_INT(), prec)
    } else if op == O_SEXT() {
        mx(x, k, m, m.ins.a[i], CT_INT(), prec)
    } else if op == O_ZEXT() {
        mx(x, k, m, m.ins.a[i], CT_UINT(), prec)
    } else if op == O_CONST() {
        put_int(x.o, m.ins.x[i])
    } else {
        mx(x, k, m, i, CT_ANY(), prec)
    }
}

// base[index * 2^shift + offset] as something that can be read and assigned. v = the instruction, for messages
fn mx_place(mut x: Msl, mut k: Gpu, m: Ir, v: int, a: MslAccess) {
    let space = gpu_get(k.kind, a.base)
    if space == GS_MIX() {
        gpu_fail(k, m, v, "an address can belong to memory of the kernel or to that of the GPU; read both values and choose then")
        return
    }
    if space == GS_ENV() {
        mx_env_place(x, k, m, a)
        return
    }
    if space == GS_SLOT() || space == GS_DATA() {
        mx_area_place(x, k, m, a, space)
        return
    }
    let size = ct_size(a.fmt)
    let plain = (a.index < 0 || (1 << a.shift) == size) && (a.offset & (size - 1)) == 0
    if !plain {
        put_str(x.o, "*(device ")
        put_str(x.o, ct_elem(a.fmt))
        put_str(x.o, "*)(")
        mx_bytes(x, k, m, a.base)
        mx_distance(x, k, m, a, CT_LONG())
        put(x.o, 41)
        return
    }
    let far = a.offset / size
    let shifted = a.index >= 0 && far != 0
    if shifted { put(x.o, 40) }
    if msl_pointer_format(x, k, m, a.base) == a.fmt {
        mx_field(x, m, msl_field_of(x, k, m, a.base))
    } else {
        if !shifted { put(x.o, 40) }
        put_str(x.o, "(device ")
        put_str(x.o, ct_elem(a.fmt))
        put_str(x.o, "*)")
        mx_address(x, k, m, a.base, 12)
        if !shifted { put(x.o, 41) }
    }
    if shifted {
        put_str(x.o, " + ")
        put_int(x.o, far)
        put(x.o, 41)
    }
    put(x.o, 91)
    if a.index >= 0 { mx_index(x, k, m, a.index, 0) } else { put_int(x.o, far) }
    put(x.o, 93)
}

// " + index * scale + offset" in bytes
fn mx_distance(mut x: Msl, mut k: Gpu, m: Ir, a: MslAccess, t: int) {
    if a.index >= 0 {
        put_str(x.o, " + ")
        mx(x, k, m, a.index, t, 11)
        if a.shift > 0 {
            put_str(x.o, " * ")
            put_int(x.o, 1 << a.shift)
        }
    }
    if a.offset != 0 {
        put_str(x.o, if a.offset < 0 { " - " } else { " + " })
        put_int(x.o, max2(a.offset, 0 - a.offset))
    }
}

// A device address as a number or as a pointer
fn mx_address(mut x: Msl, mut k: Gpu, m: Ir, u: int, prec: int) {
    let g = msl_field_of(x, k, m, u)
    if g >= 0 && x.how.d[u] == MW_EXPR() { mx_field(x, m, g) } else { mx(x, k, m, u, CT_ULONG(), prec) }
}

// Pointer to bytes, in the memory the address belongs to
fn mx_bytes(mut x: Msl, mut k: Gpu, m: Ir, u: int) {
    let space = gpu_get(k.kind, u)
    if space == GS_SLOT() || space == GS_DATA() {
        put_str(x.o, if space == GS_SLOT() { "(thread u8*)" } else { "(constant u8*)" })
        msl_area_name(x, msl_area_of(x, k, m, u))
        if m.ins.op[u] == O_SLOT() || m.ins.op[u] == O_ADDR() {
            if x.area.base.d[u] > 0 {
                put_str(x.o, " + ")
                put_int(x.o, x.area.base.d[u])
            }
            return
        }
        // Addresses count from 16, so none of them is the address of nothing
        put_str(x.o, " + (")
        mx(x, k, m, u, CT_LONG(), 0)
        put_str(x.o, " - 16)")
        return
    }
    if space == GS_ENV() {
        put_str(x.o, "(constant u8*)&e + (32 + ")
        mx(x, k, m, u, CT_LONG(), 10)
        put(x.o, 41)
        return
    }
    put_str(x.o, "(device u8*)")
    mx_address(x, k, m, u, 12)
}

fn mx_field(mut x: Msl, m: Ir, g: int) {
    put_str(x.o, "e.")
    msl_field_name(x, m, g)
}

fn mx_env_place(mut x: Msl, mut k: Gpu, m: Ir, a: MslAccess) {
    put_str(x.o, "*(constant ")
    put_str(x.o, ct_elem(a.fmt))
    put_str(x.o, "*)(")
    mx_bytes(x, k, m, a.base)
    mx_distance(x, k, m, a, CT_LONG())
    put(x.o, 41)
}

fn msl_area_name(mut x: Msl, a: int) {
    put_str(x.o, if x.area.kind.d[a] == GS_SLOT() { "s" } else { "table" })
    put_int(x.o, a + 1)
}

fn mx_area_place(mut x: Msl, mut k: Gpu, m: Ir, a: MslAccess, space: int) {
    let area = msl_area_of(x, k, m, a.base)
    if x.area.fmt.d[area] >= 0 {
        // Every access is one of the same element
        let far = a.offset / ct_size(a.fmt)
        msl_area_name(x, area)
        put(x.o, 91)
        if a.index >= 0 {
            mx_index(x, k, m, a.index, if far == 0 { 0 } else { 10 })
            if far != 0 {
                put_str(x.o, if far < 0 { " - " } else { " + " })
                put_int(x.o, max2(far, 0 - far))
            }
        } else {
            put_int(x.o, far)
        }
        put(x.o, 93)
        return
    }
    put_str(x.o, if space == GS_SLOT() { "*(thread " } else { "*(constant " })
    put_str(x.o, ct_elem(a.fmt))
    put_str(x.o, "*)(")
    mx_bytes(x, k, m, a.base)
    mx_distance(x, k, m, a, CT_LONG())
    put(x.o, 41)
}

// A value from memory in its own type
fn mx_load(mut x: Msl, mut k: Gpu, m: Ir, v: int, prec: int) {
    let g = msl_field_of(x, k, m, v)
    let t = x.ty.d[v]
    if g >= 0 {
        // The environment
        let want = m.ins.k[v] & 15
        if want != x.field.fmt.d[g] && want <= M_I32() && m.ins.ty[v] == T_I64() {
            // Half of a number as a long one: its sign counts
            put_str(x.o, ct_name(t))
            put_str(x.o, if want == M_U32() { "(uint(" } else { "(int(" })
            mx_field(x, m, g)
            put_str(x.o, "))")
        } else if x.field.ptr.d[g] > 0 || ct_of_elem(x.field.fmt.d[g]) != t {
            put_str(x.o, ct_name(t))
            put(x.o, 40)
            mx_field(x, m, g)
            put(x.o, 41)
        } else {
            mx_field(x, m, g)
        }
        return
    }
    mut f = m.ins.k[v] & 15
    if f > M_F64() {
        gpu_fail(k, m, v, "a vector in a kernel; the lowering for the GPU works with single numbers")
        return
    }
    if (f == M_U32() || f == M_I32()) && m.ins.ty[v] == T_I32() { f = if t == CT_UINT() { M_U32() } else { M_I32() } }
    f = msl_format(x, k, m, m.ins.a[v], f)
    let a = MslAccess { base: m.ins.a[v], index: m.ins.b[v], shift: (m.ins.k[v] >> 4) & 15, offset: m.ins.x[v], fmt: f }
    if f == M_BF16() {
        put_str(x.o, "as_type<float>(uint(")
        mx_place(x, k, m, v, a)
        put_str(x.o, ") << 16)")
        return
    }
    if ct_of_elem(f) == t {
        // A pointer that is followed binds less than an index
        let star = prec > 12
        mx_open(x, star)
        mx_place(x, k, m, v, a)
        mx_close(x, star)
        return
    }
    put_str(x.o, ct_name(t))
    put(x.o, 40)
    mx_place(x, k, m, v, a)
    put(x.o, 41)
}
