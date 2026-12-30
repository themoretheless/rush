// The operations of RIR as patterns of PTX instructions, see px in ptx.r. What each operation has to give stands in
// docs/ir.md; where PTX leaves something open (division by zero, NaN to integers of 64 bits, shift counts above the
// width) the pattern decides it.

// ---- integers ----------------------------------------------------------------------------------------------------
fn pt_int2(op: int) -> str {
    if op == O_ADD() { return "add.$s $d, $A, $b" }
    if op == O_SUB() { return "sub.$s $d, $A, $b" }
    if op == O_MUL() { return "mul.lo.$s $d, $A, $b" }
    if op == O_AND() { return "and.$t $d, $A, $b" }
    if op == O_OR() { return "or.$t $d, $A, $b" }
    if op == O_XOR() { return "xor.$t $d, $A, $b" }
    if op == O_SMULH() { return "mul.hi.$s $d, $A, $b" }
    if op == O_UMULH() { return "mul.hi.$u $d, $A, $b" }
    if op == O_SMIN() { return "min.$s $d, $A, $b" }
    if op == O_SMAX() { return "max.$s $d, $A, $b" }
    if op == O_UMIN() { return "min.$u $d, $A, $b" }
    return "max.$u $d, $A, $b"
}

// Counts are taken modulo the width; PTX would clamp them
fn pt_shift(op: int, w: int, fixed: bool) -> str {
    if fixed {
        if op == O_SHL() { return "shl.$t $d, $A, $x" }
        if op == O_SHR() { return "shr.$u $d, $A, $x" }
        if op == O_SAR() { return "shr.$s $d, $A, $x" }
        if w == 32 { return "shf.r.wrap.b32 $d, $A, $A, $x" }
        return "shr.u64 $q0, $A, $x;shl.b64 $q1, $A, $y;or.b64 $d, $q0, $q1"
    }
    if w == 32 {
        if op == O_SHL() { return "and.b32 $r0, $B, 31;shl.b32 $d, $A, $r0" }
        if op == O_SHR() { return "and.b32 $r0, $B, 31;shr.u32 $d, $A, $r0" }
        if op == O_SAR() { return "and.b32 $r0, $B, 31;shr.s32 $d, $A, $r0" }
        return "shf.r.wrap.b32 $d, $A, $A, $B"
    }
    if op == O_SHL() { return "cvt.u32.u64 $r0, $B;and.b32 $r1, $r0, 63;shl.b64 $d, $A, $r1" }
    if op == O_SHR() { return "cvt.u32.u64 $r0, $B;and.b32 $r1, $r0, 63;shr.u64 $d, $A, $r1" }
    if op == O_SAR() { return "cvt.u32.u64 $r0, $B;and.b32 $r1, $r0, 63;shr.s64 $d, $A, $r1" }
    return "cvt.u32.u64 $r0, $B;and.b32 $r1, $r0, 63;neg.s32 $r2, $r0;and.b32 $r3, $r2, 63;shr.u64 $q0, $A, $r1;shl.b64 $q1, $A, $r3;or.b64 $d, $q0, $q1"
}

fn pt_int1(op: int, w: int) -> str {
    if op == O_NEG() { return "neg.$s $d, $A" }
    if op == O_NOT() { return "not.$t $d, $A" }
    if op == O_ABS() { return "abs.$s $d, $A" }
    if op == O_RBIT() { return "brev.$t $d, $A" }
    if op == O_SEXT8() { return "cvt.$s.s8 $d, $A" }
    if op == O_SEXT16() { return "cvt.$s.s16 $d, $A" }
    if op == O_ZEXT8() { return "and.$t $d, $A, 255" }
    if op == O_ZEXT16() { return "and.$t $d, $A, 65535" }
    if op == O_SEXT() { return "cvt.s64.s32 $d, $A" }
    if op == O_ZEXT() { return "cvt.u64.u32 $d, $A" }
    if op == O_TRUNC() { return "cvt.u32.u64 $d, $A" }
    if w == 32 {
        if op == O_CLZ() { return "clz.b32 $d, $A" }
        if op == O_CTZ() { return "brev.b32 $r0, $A;clz.b32 $d, $r0" }
        if op == O_POPCNT() { return "popc.b32 $d, $A" }
        return "prmt.b32 $d, $A, 0, 0x0123"
    }
    if op == O_CLZ() { return "clz.b64 $r0, $A;cvt.u64.u32 $d, $r0" }
    if op == O_CTZ() { return "brev.b64 $q0, $A;clz.b64 $r0, $q0;cvt.u64.u32 $d, $r0" }
    if op == O_POPCNT() { return "popc.b64 $r0, $A;cvt.u64.u32 $d, $r0" }
    return "mov.b64 <$r0, $r1>, $A;prmt.b32 $r2, $r1, 0, 0x0123;prmt.b32 $r3, $r0, 0, 0x0123;mov.b64 $d, <$r2, $r3>"
}

// Division never fails: x / 0 = 0, x % 0 = x, MIN / -1 = MIN, MIN % -1 = 0. PTX gives any number for these cases.
// 64 bits: most operands are small, then the division of 32 bits is about five times cheaper
fn pt_div(op: int, w: int) -> str {
    if w == 32 {
        if op == O_UDIV() { return "div.u32 $r0, $A, $B;setp.eq.b32 $p0, $B, 0;selp.b32 $d, 0, $r0, $p0" }
        if op == O_UREM() { return "rem.u32 $r0, $A, $B;setp.eq.b32 $p0, $B, 0;selp.b32 $d, $A, $r0, $p0" }
        if op == O_SDIV() { return "div.s32 $r0, $A, $B;neg.s32 $r1, $A;setp.eq.b32 $p0, $B, -1;selp.b32 $r2, $r1, $r0, $p0;setp.eq.b32 $p1, $B, 0;selp.b32 $d, 0, $r2, $p1" }
        return "rem.s32 $r0, $A, $B;setp.eq.b32 $p0, $B, -1;selp.b32 $r1, 0, $r0, $p0;setp.eq.b32 $p1, $B, 0;selp.b32 $d, $A, $r1, $p1"
    }
    if op == O_UDIV() { return "or.b64 $q0, $A, $B;shr.u64 $q1, $q0, 32;setp.ne.b64 $p0, $q1, 0;@$p0 bra $L0;cvt.u32.u64 $r0, $A;cvt.u32.u64 $r1, $B;div.u32 $r2, $r0, $r1;cvt.u64.u32 $q2, $r2;bra $L1;$L0: div.u64 $q2, $A, $B;$L1: setp.eq.b64 $p1, $B, 0;selp.b64 $d, 0, $q2, $p1" }
    if op == O_UREM() { return "or.b64 $q0, $A, $B;shr.u64 $q1, $q0, 32;setp.ne.b64 $p0, $q1, 0;@$p0 bra $L0;cvt.u32.u64 $r0, $A;cvt.u32.u64 $r1, $B;rem.u32 $r2, $r0, $r1;cvt.u64.u32 $q2, $r2;bra $L1;$L0: rem.u64 $q2, $A, $B;$L1: setp.eq.b64 $p1, $B, 0;selp.b64 $d, $A, $q2, $p1" }
    if op == O_SDIV() { return "or.b64 $q0, $A, $B;shr.u64 $q1, $q0, 32;setp.ne.b64 $p0, $q1, 0;@$p0 bra $L0;cvt.u32.u64 $r0, $A;cvt.u32.u64 $r1, $B;div.u32 $r2, $r0, $r1;cvt.u64.u32 $q2, $r2;bra $L1;$L0: div.s64 $q3, $A, $B;neg.s64 $q4, $A;setp.eq.b64 $p2, $B, -1;selp.b64 $q2, $q4, $q3, $p2;$L1: setp.eq.b64 $p1, $B, 0;selp.b64 $d, 0, $q2, $p1" }
    return "or.b64 $q0, $A, $B;shr.u64 $q1, $q0, 32;setp.ne.b64 $p0, $q1, 0;@$p0 bra $L0;cvt.u32.u64 $r0, $A;cvt.u32.u64 $r1, $B;rem.u32 $r2, $r0, $r1;cvt.u64.u32 $q2, $r2;bra $L1;$L0: rem.s64 $q3, $A, $B;setp.eq.b64 $p2, $B, -1;selp.b64 $q2, 0, $q3, $p2;$L1: setp.eq.b64 $p1, $B, 0;selp.b64 $d, $A, $q2, $p1"
}

// The divisor is a constant and not 0 or -1: the assembler makes a multiplication of it
fn pt_div_const(op: int) -> str {
    if op == O_SDIV() { return "div.$s $d, $A, $b" }
    if op == O_UDIV() { return "div.$u $d, $A, $b" }
    if op == O_SREM() { return "rem.$s $d, $A, $b" }
    return "rem.$u $d, $A, $b"
}

// Checked arithmetic. $p0 = the exact result does not fit. sign: 0 = b is not a constant, 1 = constant >= 0, 2 = < 0
fn pt_checked(op: int, w: int, sign: int) -> str {
    if op == O_SADDT() {
        if sign == 1 { return "add.$s $d, $A, $b;setp.lt.$s $p0, $d, $A" }
        if sign == 2 { return "add.$s $d, $A, $b;setp.gt.$s $p0, $d, $A" }
        return "add.$s $d, $A, $B;xor.$t $i0, $A, $d;xor.$t $i1, $B, $d;and.$t $i2, $i0, $i1;setp.lt.$s $p0, $i2, 0"
    }
    if op == O_SSUBT() {
        if sign == 1 { return "sub.$s $d, $A, $b;setp.gt.$s $p0, $d, $A" }
        if sign == 2 { return "sub.$s $d, $A, $b;setp.lt.$s $p0, $d, $A" }
        return "sub.$s $d, $A, $B;xor.$t $i0, $A, $B;xor.$t $i1, $A, $d;and.$t $i2, $i0, $i1;setp.lt.$s $p0, $i2, 0"
    }
    if op == O_UADDT() { return "add.$s $d, $A, $b;setp.lt.$u $p0, $d, $A" }
    if op == O_USUBT() { return "setp.lt.$u $p0, $A, $b;sub.$s $d, $A, $b" }
    if w == 32 {
        if op == O_SMULT() { return "mul.wide.s32 $q0, $A, $b;cvt.u32.u64 $d, $q0;cvt.s64.s32 $q1, $d;setp.ne.b64 $p0, $q0, $q1" }
        return "mul.wide.u32 $q0, $A, $b;cvt.u32.u64 $d, $q0;setp.gt.u64 $p0, $q0, 4294967295"
    }
    if op == O_SMULT() { return "mul.lo.s64 $d, $A, $b;mul.hi.s64 $q0, $A, $b;shr.s64 $q1, $d, 63;setp.ne.b64 $p0, $q0, $q1" }
    return "mul.lo.s64 $d, $A, $b;mul.hi.u64 $q0, $A, $b;setp.ne.b64 $p0, $q0, 0"
}

// ---- floating point ----------------------------------------------------------------------------------------------------
// f32 always with .ftz, only changes of the sign work on the bits as they are
fn pt_float(op: int) -> str {
    if op == O_FADD() { return "add.rn.$g $d, $A, $b" }
    if op == O_FSUB() { return "sub.rn.$g $d, $A, $b" }
    if op == O_FMUL() { return "mul.rn.$g $d, $A, $b" }
    if op == O_FDIV() { return "div.rn.$g $d, $A, $b" }
    if op == O_FMIN() { return "min.$g $d, $A, $b" }
    if op == O_FMAX() { return "max.$g $d, $A, $b" }
    if op == O_FNEG() { return "neg.$f $d, $A" }
    if op == O_FABS() { return "abs.$f $d, $A" }
    if op == O_FSQRT() { return "sqrt.rn.$g $d, $A" }
    if op == O_FFLOOR() { return "cvt.rmi.$g.$f $d, $A" }
    if op == O_FCEIL() { return "cvt.rpi.$g.$f $d, $A" }
    if op == O_FTRUNC() { return "cvt.rzi.$g.$f $d, $A" }
    if op == O_FROUND() { return "cvt.rni.$g.$f $d, $A" }
    if op == O_FMA() { return "fma.rn.$g $d, $A, $b, $c" }
    if op == O_FMS() { return "neg.$f $z0, $C;fma.rn.$g $d, $A, $b, $z0" }
    return "neg.$f $z0, $A;fma.rn.$g $d, $z0, $b, $c"
}

// The exact functions of C that a kernel may call, by name: the operation, or -1 for roundf
fn ptx_known(m: Ir, name: int) -> int {
    let n = m.names.size.d[name]
    if n < 4 || n > 6 { return 0 }
    if ptx_is_name(m, name, "sqrtf") { return O_FSQRT() }
    if ptx_is_name(m, name, "floorf") { return O_FFLOOR() }
    if ptx_is_name(m, name, "ceilf") { return O_FCEIL() }
    if ptx_is_name(m, name, "truncf") { return O_FTRUNC() }
    if ptx_is_name(m, name, "fminf") { return O_FMIN() }
    if ptx_is_name(m, name, "fmaxf") { return O_FMAX() }
    if ptx_is_name(m, name, "fmaf") { return O_FMA() }
    if ptx_is_name(m, name, "roundf") { return 0 - 1 }
    return 0
}

fn ptx_is_name(m: Ir, name: int, s: str) -> bool {
    let n = len(s)
    if m.names.size.d[name] != n { return false }
    mut i = 0
    while i < n {
        if m.names.text.d[m.names.start.d[name] + i] != s[i] { return false }
        i += 1
    }
    return true
}

// Halves away from zero: the largest number below one half, with the sign of the operand, goes onto it, then the
// fraction is cut. 0.5 itself would lift 0.49999997 to 1
fn pt_round_away() -> str { return "copysign.f32 $e0, $A, 0f3EFFFFFF;add.rn.ftz.f32 $e1, $A, $e0;cvt.rzi.ftz.f32.f32 $d, $e1" }

fn ptx_wg_addr(mut p: Ptx, mut m: Ir, idx: int) -> int {
    let r_i = ptx_new_reg(p, RC_R())
    let r_o = ptx_new_reg(p, RC_R())
    let rd_b = ptx_new_reg(p, RC_Q())
    let rd_a = ptx_new_reg(p, RC_Q())
    if ptx_is_const(m, idx) {
        put_str(p.o, "	mov.b32 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; put_int(p.o, ptx_const_of(m, idx) & 4095) ; ptx_end(p.o)
    } else if m.ins.ty[idx] == T_I64() {
        put_str(p.o, "	cvt.u32.u64 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; ptx_put(p, m, idx) ; ptx_end(p.o)
        put_str(p.o, "	and.b32 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", 4095") ; ptx_end(p.o)
    } else {
        put_str(p.o, "	and.b32 ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", ") ; ptx_put(p, m, idx) ; put_str(p.o, ", 4095") ; ptx_end(p.o)
    }
    put_str(p.o, "	shl.b32 ") ; ptx_reg(p.o, RC_R(), r_o) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_i) ; put_str(p.o, ", 2") ; ptx_end(p.o)
    put_str(p.o, "	cvt.u64.u32 ") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_o) ; ptx_end(p.o)
    put_str(p.o, "	mov.u64 ") ; ptx_reg(p.o, RC_Q(), rd_b) ; put_str(p.o, ", rt_wg") ; ptx_end(p.o)
    put_str(p.o, "	add.u64 ") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_Q(), rd_b) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_Q(), rd_a) ; ptx_end(p.o)
    return rd_a
}

fn ptx_wg(mut p: Ptx, mut m: Ir, v: int, wg: int) {
    if wg == 4 {
        put_str(p.o, "	bar.sync 0")
        ptx_end(p.o)
        return
    }
    if wg >= 1 && wg <= 3 {
        let r_t = ptx_new_reg(p, RC_R())
        let dst = ptx_num(p, m, v)
        put_str(p.o, "	mov.u32 ") ; ptx_reg(p.o, RC_R(), r_t)
        put_str(p.o, if wg == 1 { ", %tid.x" } else if wg == 2 { ", %ctaid.x" } else { ", %ntid.x" })
        ptx_end(p.o)
        put_str(p.o, "	cvt.u64.u32 ") ; ptx_reg(p.o, RC_Q(), dst) ; put_str(p.o, ", ") ; ptx_reg(p.o, RC_R(), r_t) ; ptx_end(p.o)
        return
    }
    let idx = use_at(m, v, 0)
    let rd_a = ptx_wg_addr(p, m, idx)
    if wg == 5 {
        let dst = ptx_num(p, m, v)
        put_str(p.o, "	ld.shared.f32 ") ; ptx_reg(p.o, RC_F(), dst) ; put_str(p.o, ", [") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, "]") ; ptx_end(p.o)
    } else if wg == 6 {
        let val = use_at(m, v, 1)
        put_str(p.o, "	st.shared.f32 [") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, "], ") ; ptx_put(p, m, val) ; ptx_end(p.o)
    } else if wg == 7 {
        let dst = ptx_num(p, m, v)
        put_str(p.o, "	ld.shared.s32 ") ; ptx_reg(p.o, RC_R(), dst) ; put_str(p.o, ", [") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, "]") ; ptx_end(p.o)
    } else if wg == 8 {
        let val = use_at(m, v, 1)
        put_str(p.o, "	st.shared.s32 [") ; ptx_reg(p.o, RC_Q(), rd_a) ; put_str(p.o, "], ") ; ptx_put(p, m, val) ; ptx_end(p.o)
    }
}

fn ptx_function(mut p: Ptx, mut m: Ir, v: int) {
    let op = ptx_known(m, m.ins.x[v])
    let n = n_uses(m, v)
    let want = if op == O_FMA() { 3 } else if op == O_FMIN() || op == O_FMAX() { 2 } else { 1 }
    mut good = m.ins.ty[v] == T_F32() && n == want
    for i in irange(0, n) { if ptx_type(m, use_at(m, v, i)) != T_F32() { good = false } }
    if !good {
        ptx_fail(m, v, "wrong operands for this function", "the functions of docs/gpu.md, section 5, take and give f32")
        return
    }
    p.a = use_at(m, v, 0)
    p.b = if n > 1 { use_at(m, v, 1) } else { 0 - 1 }
    p.c = if n > 2 { use_at(m, v, 2) } else { 0 - 1 }
    p.w = 32
    px(p, m, v, if op < 0 { pt_round_away() } else { pt_float(op) })
}

// Conversions to integers clamp by themselves. NaN gives 0 only from f32 to 32 bits, the manual says 2^63 or 2^31 for
// the others
fn pt_convert(op: int, ty: int, src: int) -> str {
    if op == O_SITOF() { return "cvt.rn.$f.$S $d, $A" }
    if op == O_UITOF() { return "cvt.rn.$f.$U $d, $A" }
    if op == O_FEXT() { return "cvt.ftz.f64.f32 $d, $A" }
    if op == O_FCUT() { return "cvt.rn.ftz.f32.f64 $d, $A" }
    if op == O_BITS() { return "mov.$t $d, $A" }
    if ty == T_I32() && src == T_F32() { return if op == O_FTOSI() { "cvt.rzi.s32.f32 $d, $A" } else { "cvt.rzi.u32.f32 $d, $A" } }
    if op == O_FTOSI() { return "cvt.rzi.$s.$F $i0, $A;setp.nan.$F $p0, $A, $A;selp.$t $d, 0, $i0, $p0" }
    return "cvt.rzi.$u.$F $i0, $A;setp.nan.$F $p0, $A, $A;selp.$t $d, 0, $i0, $p0"
}

// ---- comparisons ---------------------------------------------------------------------------------------------------------
fn pt_icmp(cond: int) -> str {
    if cond == C_EQ() { return "setp.eq.$t $D, $A, $b" }
    if cond == C_NE() { return "setp.ne.$t $D, $A, $b" }
    if cond == C_LT() { return "setp.lt.$s $D, $A, $b" }
    if cond == C_LE() { return "setp.le.$s $D, $A, $b" }
    if cond == C_GT() { return "setp.gt.$s $D, $A, $b" }
    if cond == C_GE() { return "setp.ge.$s $D, $A, $b" }
    if cond == C_ULT() { return "setp.lt.$u $D, $A, $b" }
    if cond == C_ULE() { return "setp.le.$u $D, $A, $b" }
    if cond == C_UGT() { return "setp.gt.$u $D, $A, $b" }
    return "setp.ge.$u $D, $A, $b"
}

// Comparisons of addresses in the registers p.x and p.y
fn pt_icmp_regs(cond: int) -> str {
    if cond == C_EQ() { return "setp.eq.b64 $D, %rd$x, %rd$y" }
    if cond == C_NE() { return "setp.ne.b64 $D, %rd$x, %rd$y" }
    if cond == C_LT() || cond == C_ULT() { return "setp.lt.u64 $D, %rd$x, %rd$y" }
    if cond == C_LE() || cond == C_ULE() { return "setp.le.u64 $D, %rd$x, %rd$y" }
    if cond == C_GT() || cond == C_UGT() { return "setp.gt.u64 $D, %rd$x, %rd$y" }
    return "setp.ge.u64 $D, %rd$x, %rd$y"
}

// "Not equal" is true for NaN, so it is the unordered form
fn pt_fcmp(cond: int) -> str {
    if cond == C_EQ() { return "setp.eq.$g $D, $A, $b" }
    if cond == C_NE() { return "setp.neu.$g $D, $A, $b" }
    if cond == C_LT() { return "setp.lt.$g $D, $A, $b" }
    if cond == C_LE() { return "setp.le.$g $D, $A, $b" }
    if cond == C_GT() { return "setp.gt.$g $D, $A, $b" }
    return "setp.ge.$g $D, $A, $b"
}

// The condition after its operands have changed places
fn ptx_mirror(cond: int) -> int {
    if cond == C_LT() { return C_GT() }
    if cond == C_GT() { return C_LT() }
    if cond == C_LE() { return C_GE() }
    if cond == C_GE() { return C_LE() }
    if cond == C_ULT() { return C_UGT() }
    if cond == C_UGT() { return C_ULT() }
    if cond == C_ULE() { return C_UGE() }
    if cond == C_UGE() { return C_ULE() }
    return cond
}

// ---- memory --------------------------------------------------------------------------------------------------------------------
fn pt_load(f: int, ty: int, target: int) -> str {
    if f == M_U8() { return "ld.$Nu8 $d, $M" }
    if f == M_I8() { return "ld.$Ns8 $d, $M" }
    if f == M_U16() { return "ld.$Nu16 $d, $M" }
    if f == M_I16() { return "ld.$Ns16 $d, $M" }
    if f == M_U32() || f == M_I32() {
        if ty == T_I32() { return "ld.$Nb32 $d, $M" }
        return if f == M_U32() { "ld.$Nu32 $d, $M" } else { "ld.$Ns32 $d, $M" }
    }
    if f == M_I64() { return "ld.$Nb64 $d, $M" }
    if f == M_F16() { return "ld.$Nb16 $h0, $M;cvt.f32.f16 $d, $h0" }
    if f == M_BF16() {
        if target >= 90 { return "ld.$Nb16 $h0, $M;cvt.f32.bf16 $d, $h0" }
        return "ld.$Nu16 $r0, $M;shl.b32 $r1, $r0, 16;mov.b32 $d, $r1"
    }
    if f == M_F32() { return "ld.$Nf32 $d, $M" }
    return "ld.$Nf64 $d, $M"
}

fn pt_store(f: int) -> str {
    if f <= M_I8() { return "st.$Nb8 $M, $A" }
    if f <= M_I16() { return "st.$Nb16 $M, $A" }
    if f <= M_I32() { return "st.$Nb32 $M, $A" }
    if f == M_I64() { return "st.$Nb64 $M, $A" }
    if f == M_F16() { return "cvt.rn.f16.f32 $h0, $A;st.$Nb16 $M, $h0" }
    if f == M_BF16() { return "cvt.rn.bf16.f32 $h0, $A;st.$Nb16 $M, $h0" }
    if f == M_F32() { return "st.$Nf32 $M, $A" }
    return "st.$Nf64 $M, $A"
}

// Atomics act between the rounds of a launch; on a slot they are ordinary accesses
fn pt_atomic(op: int, local: bool) -> str {
    if local {
        if op == O_ALOAD() { return "ld.local.$t $d, $M" }
        if op == O_ASTORE() { return "st.local.$t $M, $B" }
        if op == O_AADD() { return "ld.local.$t $d, $M;add.$s $i0, $d, $b;st.local.$t $M, $i0" }
        if op == O_AAND() { return "ld.local.$t $d, $M;and.$t $i0, $d, $b;st.local.$t $M, $i0" }
        if op == O_AOR() { return "ld.local.$t $d, $M;or.$t $i0, $d, $b;st.local.$t $M, $i0" }
        if op == O_AXOR() { return "ld.local.$t $d, $M;xor.$t $i0, $d, $b;st.local.$t $M, $i0" }
        if op == O_ASWAP() { return "ld.local.$t $d, $M;st.local.$t $M, $B" }
        return "ld.local.$t $d, $M;setp.eq.$t $p0, $d, $b;selp.$t $i0, $c, $d, $p0;st.local.$t $M, $i0"
    }
    if op == O_ALOAD() { return "ld.relaxed.gpu.$N$t $d, $M" }
    if op == O_ASTORE() { return "st.relaxed.gpu.$N$t $M, $B" }
    if op == O_AADD() { return "atom.$Nadd.$u $d, $M, $B" }
    if op == O_AAND() { return "atom.$Nand.$t $d, $M, $B" }
    if op == O_AOR() { return "atom.$Nor.$t $d, $M, $B" }
    if op == O_AXOR() { return "atom.$Nxor.$t $d, $M, $B" }
    if op == O_ASWAP() { return "atom.$Nexch.$t $d, $M, $B" }
    return "atom.$Ncas.$t $d, $M, $B, $C"
}

// ---- one instruction ---------------------------------------------------------------------------------------------------------
fn ptx_ins(mut p: Ptx, mut m: Ir, v: int) {
    let op = m.ins.op[v]
    if op == O_CONST() || op == O_UNDEF() || op == O_PHI() || op == O_PREFETCH() || op == O_EXTENT() { return }
    if p.wants.d[v] == 0 && (m.ops.flags[op] & 2) == 0 && !(op == O_CALLX() && gpu_is_wg(m, v) >= 4) { return }
    if op == O_CALLX() {
        let wg = gpu_is_wg(m, v)
        if wg > 0 { ptx_wg(p, m, v, wg) ; return }
        ptx_function(p, m, v)
        return
    }
    px_abc(p, m, v)
    if p.a >= 0 && p.b >= 0 && (m.ops.flags[op] & 1) != 0 {
        if ptx_is_const(m, p.a) {
            p.a = m.ins.b[v]
            p.b = m.ins.a[v]
        }
    }
    if op < O_ADD() { ptx_source(p, m, v) }
    else if op <= O_TRUNC() { ptx_integer(p, m, v) }
    else if op < O_FADD() { ptx_checked(p, m, v) }
    else if op <= O_FNMA() { px(p, m, v, pt_float(op)) }
    else if op <= O_BITS() { px(p, m, v, pt_convert(op, m.ins.ty[v], m.ins.ty[p.a])) }
    else if op <= O_FCMP() { ptx_compare(p, m, v) }
    else if op == O_SELECT() { ptx_select(p, m, v) }
    else if op <= O_FENCE() { ptx_memory(p, m, v) }
    else { ptx_check(p, m, v) }
}

fn ptx_source(mut p: Ptx, mut m: Ir, v: int) {
    if m.ins.op[v] == O_SLOT() {
        if (p.wants.d[v] & 2) == 0 { return }
        p.x = v
        px(p, m, v, "mov.b64 $d, slot$x")
    } else if m.ins.op[v] == O_ADDR() {
        p.x = ptx_table_of(p, m, v)
        px(p, m, v, "mov.b64 $d, tab$x")
    } else if ptx_is_round(m, v) {
        if (p.wants.d[v] & 2) == 0 { return }
        p.x = m.ins.x[v]
        px(p, m, v, "cvt.u64.u32 $d, %r$x")
    } else if (p.wants.d[v] & 2) != 0 {
        put_str(p.o, if p.byref { "	ld.param.u64 " } else { "	mov.b64 " })
        ptx_reg(p.o, RC_Q(), ptx_num(p, m, v))
        put_str(p.o, if p.byref { ", [" } else { ", " })
        ptx_param(p.o, p, m, if p.byref { "_env]" } else { "_env" })
        ptx_end(p.o)
    }
}

// The number of the table with this data
fn ptx_table_of(mut p: Ptx, mut m: Ir, v: int) -> int {
    let name = m.ins.x[v]
    mut d = 0
    while d < m.dat.name.n && m.dat.name.d[d] != name { d += 1 }
    if d == m.dat.name.n {
        ptx_fail(m, v, "a name that the module does not define", "only read-only data can be reached from a kernel")
        return 0
    }
    if m.dat.mode.d[d] != 0 || m.dat.nrel.d[d] != 0 {
        ptx_fail(m, v, "writable data and addresses inside data do not exist on a GPU", "pass the memory through the environment")
        return 0
    }
    mut i = 0
    while i < p.tabs.n {
        if p.tabs.d[i] == d { return i }
        i += 1
    }
    return ints_push(p.tabs, d)
}

fn ptx_integer(mut p: Ptx, m: Ir, v: int) {
    let op = m.ins.op[v]
    if op >= O_NEG() {
        px(p, m, v, pt_int1(op, p.w))
        return
    }
    if p.bit.d[v] != 0 - 1 {
        ptx_logic(p, m, v)
        return
    }
    if op >= O_SHL() && op <= O_ROR() {
        let fixed = ptx_is_const(m, p.b)
        if fixed {
            p.x = ptx_const_of(m, p.b) & (p.w - 1)
            p.y = (p.w - p.x) & (p.w - 1)
        }
        px(p, m, v, pt_shift(op, p.w, fixed))
        return
    }
    if op >= O_SDIV() && op <= O_UREM() {
        if ptx_is_const(m, p.b) { ptx_div_const(p, m, v) } else { px(p, m, v, pt_div(op, p.w)) }
        return
    }
    let how = ptx_product(m, v)
    if how != 0 { ptx_wide_mul(p, m, v, how) } else { px(p, m, v, pt_int2(op)) }
}

fn ptx_div_const(mut p: Ptx, m: Ir, v: int) {
    let op = m.ins.op[v]
    let n = ptx_const_of(m, p.b)
    let quotient = op == O_SDIV() || op == O_UDIV()
    let sign = op == O_SDIV() || op == O_SREM()
    if n == 0 { px(p, m, v, if quotient { "mov.$t $d, 0" } else { "mov.$t $d, $A" }) }
    else if n == 0 - 1 && sign { px(p, m, v, if quotient { "neg.$s $d, $A" } else { "mov.$t $d, 0" }) }
    else { px(p, m, v, pt_div_const(op)) }
}

// Is an i64 made of an i32, so that the operation can take the 32 bits? 1 = extended with the sign, 2 = with zeros,
// 3 = a constant that fits both ways, 4 = one with a sign
fn ptx_half(m: Ir, v: int) -> int {
    if m.ins.op[v] == O_SEXT() { return 1 }
    if m.ins.op[v] == O_ZEXT() || ptx_is_round(m, v) { return 2 }
    if !ptx_is_const(m, v) { return 0 }
    let x = ptx_const_of(m, v)
    if x >= 0 && x < 2147483648 { return 3 }
    if x < 0 && x >= 0 - 2147483648 { return 4 }
    return 0
}

// A product of two such numbers: 1 = signed, 2 = unsigned, 0 = it needs 64 bits
fn ptx_narrow(m: Ir, v: int) -> int {
    let x = ptx_half(m, m.ins.a[v])
    let y = ptx_half(m, m.ins.b[v])
    if x == 0 || y == 0 || (x > 2 && y > 2) { return 0 }
    let s = x == 1 || x == 4 || y == 1 || y == 4
    let u = x == 2 || y == 2
    if s && u { return 0 }
    return if u { 2 } else { 1 }
}

// Is v a multiplication of 64 bits that mul.wide can do? The product of two numbers of 32 bits always fits, so the
// checked forms cannot fail then
fn ptx_product(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if m.ins.ty[v] != T_I64() || op != O_MUL() && op != O_SMULT() && op != O_UMULT() { return 0 }
    let how = ptx_narrow(m, v)
    if how == 1 && op == O_UMULT() { return 0 }
    return how
}

fn ptx_is_round(m: Ir, v: int) -> bool { return m.ins.op[v] == O_PARAM() && m.ins.x[v] < 3 }

// The value in 32 bits below an extension
fn ptx_inner(m: Ir, v: int) -> int {
    if ptx_is_const(m, v) { return v }
    return if ptx_is_round(m, v) { ptx_round32(m.ins.x[v]) } else { m.ins.a[v] }
}

fn ptx_wide_mul(mut p: Ptx, m: Ir, v: int, how: int) {
    let swap = ptx_is_const(m, m.ins.a[v])
    p.a = ptx_inner(m, if swap { m.ins.b[v] } else { m.ins.a[v] })
    p.b = ptx_inner(m, if swap { m.ins.a[v] } else { m.ins.b[v] })
    px(p, m, v, if how == 1 { "mul.wide.s32 $d, $A, $b" } else { "mul.wide.u32 $d, $A, $b" })
}

// and, or, xor of truth values
fn ptx_logic(mut p: Ptx, m: Ir, v: int) {
    let op = m.ins.op[v]
    if (p.wants.d[v] & 1) == 0 {
        px(p, m, v, pt_int2(op))
        return
    }
    p.x = p.bit.d[m.ins.a[v]]
    p.y = p.bit.d[m.ins.b[v]]
    if op == O_AND() { px(p, m, v, "and.pred $D, %p$x, %p$y") }
    else if op == O_OR() { px(p, m, v, "or.pred $D, %p$x, %p$y") }
    else { px(p, m, v, "xor.pred $D, %p$x, %p$y") }
    if (p.wants.d[v] & 2) != 0 { px(p, m, v, "selp.b32 $d, 1, 0, $D") }
}

fn ptx_compare(mut p: Ptx, m: Ir, v: int) {
    mut cond = m.ins.k[v] & 255
    p.w = ptx_width(m.ins.k[v] >> 8)
    if p.space.d[p.a] == SP_LOCAL() || p.space.d[p.b] == SP_LOCAL() {
        // The first slot of a thread can have the address 0 in its own space, but it is not a null pointer
        p.x = ptx_any(p, m, p.a)
        p.y = ptx_any(p, m, p.b)
        px(p, m, v, pt_icmp_regs(cond))
        if (p.wants.d[v] & 2) != 0 { px(p, m, v, "selp.b32 $d, 1, 0, $D") }
        return
    }
    if ptx_is_const(m, m.ins.a[v]) {
        p.a = m.ins.b[v]
        p.b = m.ins.a[v]
        cond = ptx_mirror(cond)
    }
    px(p, m, v, if m.ins.op[v] == O_ICMP() { pt_icmp(cond) } else { pt_fcmp(cond) })
    if (p.wants.d[v] & 2) != 0 { px(p, m, v, "selp.b32 $d, 1, 0, $D") }
}

// The predicate with the truth value of c
fn ptx_truth(mut p: Ptx, m: Ir, c: int) -> int {
    if p.bit.d[c] != 0 - 1 { return p.bit.d[c] }
    p.a = c
    px(p, m, c, "setp.ne.b32 $p0, $A, 0")
    return px_pred(p)
}

fn ptx_select(mut p: Ptx, m: Ir, v: int) {
    p.x = ptx_truth(p, m, m.ins.a[v])
    p.b = m.ins.b[v]
    p.c = m.ins.c[v]
    let ty = m.ins.ty[v]
    if ty == T_I64() && p.space.d[v] == SP_ANY() {
        let x = ptx_any(p, m, p.b)
        p.y = ptx_any(p, m, p.c)
        put_str(p.o, "	selp.b64 ")
        ptx_reg(p.o, RC_Q(), ptx_num(p, m, v))
        put_str(p.o, ", ")
        ptx_reg(p.o, RC_Q(), x)
        px(p, m, v, ", %rd$y, %p$x")
        return
    }
    px(p, m, v, if ty <= T_I64() { "selp.$t $d, $b, $c, %p$x" } else { "selp.$f $d, $b, $c, %p$x" })
}

// ---- checks -----------------------------------------------------------------------------------------------------------------------
// The thread leaves for the code of failed check number p.t.site.n when the predicate is true (or false: neg)
fn ptx_fails(mut p: Ptx, pred: int, neg: bool, site: int, left: int, right: int, wide: int) {
    put_str(p.o, if neg { "	@!" } else { "	@" })
    ptx_reg(p.o, RC_P(), pred)
    put_str(p.o, " bra T")
    put_int(p.o, p.t.site.n)
    ptx_end(p.o)
    ptx_note(p, site, left, right, wide)
}

fn ptx_note(mut p: Ptx, site: int, left: int, right: int, wide: int) {
    ints_push(p.t.site, site)
    ints_push(p.t.left, left)
    ints_push(p.t.right, right)
    ints_push(p.t.wide, wide)
}

fn ptx_checked(mut p: Ptx, m: Ir, v: int) {
    let op = m.ins.op[v]
    let unsigned = op >= O_UADDT()
    let how = ptx_product(m, v)
    if how != 0 {
        ptx_wide_mul(p, m, v, how)
        return
    }
    mut sign = 0
    if ptx_is_const(m, p.b) { sign = if ptx_const_of(m, p.b) >= 0 { 1 } else { 2 } }
    px(p, m, v, pt_checked(op, p.w, sign))
    ptx_fails(p, px_pred(p), false, m.ins.x[v], m.ins.a[v], m.ins.b[v], b2i(unsigned))
}

fn ptx_check(mut p: Ptx, m: Ir, v: int) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    let site = m.ins.x[v]
    if m.ins.op[v] == O_CHKIDX() {
        // One unsigned comparison is enough when the length cannot be negative. A constant is always the second operand
        let near = ptx_near_index(m, v)
        let turn = ptx_is_const(m, a)
        p.a = if turn { b } else { a }
        p.b = if turn { a } else { b }
        if near {
            p.a = ptx_inner(m, p.a)
            p.b = ptx_inner(m, p.b)
            px(p, m, v, if turn { "setp.le.u32 $p0, $A, $b" } else { "setp.ge.u32 $p0, $A, $b" })
        } else if ptx_not_negative(m, b) || (m.ins.k[v] & 1) != 0 {
            px(p, m, v, if turn { "setp.le.u64 $p0, $A, $b" } else { "setp.ge.u64 $p0, $A, $b" })
        } else if ptx_not_negative(m, a) || (m.ins.k[v] & 2) != 0 {
            px(p, m, v, if turn { "setp.le.s64 $p0, $A, $b" } else { "setp.ge.s64 $p0, $A, $b" })
        } else {
            p.a = a
            p.b = b
            px(p, m, v, "setp.lt.s64 $p1, $A, 0;setp.ge.s64 $p2, $A, $b;or.pred $p0, $p1, $p2")
        }
        ptx_fails(p, px_pred(p), false, site, a, b, 0)
        return
    }
    let pred = ptx_truth(p, m, a)
    if m.ins.op[a] == O_ICMP() {
        let cond = m.ins.k[a] & 255
        ptx_fails(p, pred, true, site, m.ins.a[a], m.ins.b[a], b2i(cond >= C_ULT()))
    } else {
        ptx_fails(p, pred, true, site, 0 - 1, 0 - 1, 0)
    }
}

// Can an index check compare the numbers of 32 bits that its operands were extended from? The length must not be
// negative and, when the index has a sign, below 2^31
fn ptx_near_index(m: Ir, v: int) -> bool {
    let x = ptx_half(m, m.ins.a[v])
    let y = ptx_half(m, m.ins.b[v])
    if x == 0 || x == 4 || y == 0 || y == 4 { return false }
    if y == 3 || ptx_is_round(m, m.ins.b[v]) { return x < 3 || y < 3 }
    if y == 1 { return (m.ins.k[v] & 1) != 0 }
    return x != 1
}

fn ptx_not_negative(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CONST() { return m.ins.x[v] >= 0 }
    if op == O_PARAM() { return ptx_is_round(m, v) }
    if op == O_LOAD() { return (m.ins.k[v] & 15) == M_U8() || (m.ins.k[v] & 15) == M_U16() || (m.ins.k[v] & 15) == M_U32() }
    return op == O_ZEXT() || op == O_ZEXT8() || op == O_ZEXT16() || op == O_CLZ() || op == O_CTZ() || op == O_POPCNT()
}

// ---- memory -----------------------------------------------------------------------------------------------------------------------
// The parts of an address: p.at.base + p.at.idx * 2^scale + p.at.off. Constants move into the offset, an index that was
// extended from 32 bits stands for its inner value: ext = 1 with the sign, 2 with zeros, 0 = 64 bits
fn ptx_place(mut p: Ptx, m: Ir, base: int, idx: int, scale: int, off: int) {
    p.at.base = base
    p.at.off = off
    while m.ins.op[p.at.base] == O_ADD() {
        let x = m.ins.a[p.at.base]
        let y = m.ins.b[p.at.base]
        if ptx_is_const(m, y) && ptx_short(p.at.off + ptx_const_of(m, y)) {
            p.at.off += ptx_const_of(m, y)
            p.at.base = x
        } else if ptx_is_const(m, x) && ptx_short(p.at.off + ptx_const_of(m, x)) {
            p.at.off += ptx_const_of(m, x)
            p.at.base = y
        } else {
            break
        }
    }
    p.at.idx = idx
    p.at.scale = scale
    p.at.ext = 0
    if idx >= 0 { ptx_place_index(p, m) }
}

fn ptx_short(x: int) -> bool { return x > 0 - 1073741824 && x < 1073741824 }

fn ptx_place_index(mut p: Ptx, m: Ir) {
    while true {
        let op = m.ins.op[p.at.idx]
        if ptx_is_const(m, p.at.idx) {
            let c = ptx_const_of(m, p.at.idx)
            if !ptx_short(c) { return }
            if !ptx_short(p.at.off + (c << p.at.scale)) { return }
            p.at.off += c << p.at.scale
            p.at.idx = 0 - 1
            return
        }
        // A checked addition gives the same number when the program goes on
        if op != O_ADD() && op != O_SADDT() && op != O_SUB() && op != O_SSUBT() { break }
        let y = m.ins.b[p.at.idx]
        if !ptx_is_const(m, y) { break }
        let d = if op == O_ADD() || op == O_SADDT() { ptx_const_of(m, y) } else { 0 - ptx_const_of(m, y) }
        if !ptx_short(d) { break }
        if !ptx_short(p.at.off + (d << p.at.scale)) { break }
        p.at.off += d << p.at.scale
        p.at.idx = m.ins.a[p.at.idx]
    }
    if m.ins.op[p.at.idx] == O_SEXT() { p.at.ext = 1 }
    if m.ins.op[p.at.idx] == O_ZEXT() || ptx_is_round(m, p.at.idx) { p.at.ext = 2 }
    if p.at.ext != 0 { p.at.idx = ptx_inner(m, p.at.idx) }
}

// The parts of the address of a load, store or atomic operation
fn ptx_place_of(mut p: Ptx, m: Ir, v: int) {
    if m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE() {
        let scale = (m.ins.k[v] >> 4) & 15
        let base = m.ins.a[v]
        let idx = m.ins.b[v]
        if idx >= 0 && scale == 0 {
            if p.space.d[idx] != SP_NONE() && !ptx_is_place(p.space.d[base]) {
                ptx_place(p, m, idx, base, 0, m.ins.x[v])
                return
            }
        }
        ptx_place(p, m, base, idx, scale, m.ins.x[v])
    } else {
        ptx_place(p, m, m.ins.a[v], 0 - 1, 0, 0)
    }
}

// Can the address be written with the name of its object, without a register?
fn ptx_named(p: Ptx, m: Ir) -> bool {
    if p.at.idx != 0 - 1 { return false }
    let op = m.ins.op[p.at.base]
    return op == O_SLOT() || op == O_PARAM() && !p.byref
}

// Makes the address: p.at.reg is a register, or -1 for the name of a slot or of the environment
fn ptx_address(mut p: Ptx, mut m: Ir, v: int) {
    ptx_place_of(p, m, v)
    p.at.space = p.space.d[p.at.base]
    if p.at.space == SP_ENV() { p.at.space = SP_GLOBAL() }
    p.at.reg = 0 - 1
    if p.at.idx == 0 - 1 { ptx_inside(p, m, v) }
    if ptx_named(p, m) { return }
    p.a = p.at.base
    p.b = p.at.idx
    if p.at.idx == 0 - 1 {
        p.at.reg = ptx_in_reg(p, m, p.at.base)
        ptx_far(p)
        return
    }
    let how = p.at.ext + 4 * p.at.scale
    mut i = p.at.seen.n - 4
    while i >= 0 {
        if p.at.seen.d[i] == p.a && p.at.seen.d[i + 1] == p.b && p.at.seen.d[i + 2] == how {
            p.at.reg = p.at.seen.d[i + 3]
            ptx_far(p)
            return
        }
        i -= 4
    }
    p.x = 1 << p.at.scale
    p.y = p.at.scale
    if p.at.ext == 1 { px(p, m, v, "mad.wide.s32 $q0, $B, $x, $A") }
    else if p.at.ext == 2 { px(p, m, v, "mad.wide.u32 $q0, $B, $x, $A") }
    else if p.at.scale == 0 { px(p, m, v, "add.s64 $q0, $A, $B") }
    else { px(p, m, v, "shl.b64 $q1, $B, $y;add.s64 $q0, $A, $q1") }
    p.at.reg = p.regs[3] - p.top[3]
    if p.at.seen.n == 64 { p.at.seen.n = 0 }
    ints_push(p.at.seen, p.a)
    ints_push(p.at.seen, p.b)
    ints_push(p.at.seen, how)
    ints_push(p.at.seen, p.at.reg)
    ptx_far(p)
}

// An instruction has 32 bits for the offset; a longer one is added before
fn ptx_far(mut p: Ptx) {
    if ptx_short(p.at.off) { return }
    let n = ptx_new_reg(p, RC_Q())
    put_str(p.o, "	add.s64 ")
    ptx_reg(p.o, RC_Q(), n)
    put_str(p.o, ", ")
    ptx_reg(p.o, RC_Q(), p.at.reg)
    put_str(p.o, ", ")
    put_int(p.o, p.at.off)
    ptx_end(p.o)
    p.at.reg = n
    p.at.off = 0
}

// An access at a fixed place of an array of the round or of the environment: the assembler refuses it when it lies outside
// or across
fn ptx_inside(p: Ptx, mut m: Ir, v: int) {
    let slot = m.ins.op[p.at.base] == O_SLOT()
    if !slot && (m.ins.op[p.at.base] != O_PARAM() || m.ins.x[p.at.base] != 3) { return }
    let op = m.ins.op[v]
    let f = m.ins.k[v] & 15
    mut bytes = ptx_width(m.ins.ty[if op == O_ALOAD() { v } else { max2(m.ins.b[v], 0) }]) / 8
    if op == O_LOAD() || op == O_STORE() { bytes = if f <= M_I8() { 1 } else if f <= M_I16() || f == M_F16() || f == M_BF16() { 2 } else if f <= M_I32() || f == M_F32() { 4 } else { 8 } }
    let room = if slot { m.ins.x[p.at.base] } else { p.env }
    if p.at.off >= 0 && p.at.off <= room - bytes {
        if (p.at.off & (bytes - 1)) != 0 { ptx_fail(m, v, "an access whose address is no multiple of its size", "align the field, or read it in bytes") }
        return
    }
    if slot {
        ptx_fail(m, v, "an access outside of its array", "the index has to be checked before")
    } else {
        ptx_fail(m, v, "an access outside of the environment", "the front end has to give its size in bytes")
    }
}

fn ptx_put_address(mut p: Ptx, m: Ir) {
    put(p.o, 91)
    if p.at.reg >= 0 {
        ptx_reg(p.o, RC_Q(), p.at.reg)
    } else if m.ins.op[p.at.base] == O_SLOT() {
        put_str(p.o, "slot")
        put_int(p.o, p.at.base)
    } else {
        ptx_param(p.o, p, m, "_env")
    }
    if p.at.off != 0 {
        put(p.o, 43)
        put_int(p.o, p.at.off)
    }
    put(p.o, 93)
}

fn ptx_put_space(mut o: Bytes, s: int) {
    if s == SP_GLOBAL() || s == SP_ENV() { put_str(o, "global.") }
    else if s == SP_LOCAL() { put_str(o, "local.") }
    else if s == SP_PARAM() { put_str(o, "param.") }
}

fn ptx_memory(mut p: Ptx, mut m: Ir, v: int) {
    let op = m.ins.op[v]
    if op == O_FENCE() {
        px(p, m, v, "fence.sc.gpu")
        return
    }
    if op == O_MCOPY() || op == O_MFILL() {
        ptx_block_move(p, m, v)
        return
    }
    ptx_address(p, m, v)
    if op == O_LOAD() {
        px(p, m, v, pt_load(m.ins.k[v] & 15, m.ins.ty[v], p.target))
        return
    }
    if op == O_STORE() {
        let f = m.ins.k[v] & 15
        p.a = m.ins.c[v]
        if f == M_I64() && p.space.d[p.a] == SP_LOCAL() {
            p.x = ptx_any(p, m, p.a)
            px(p, m, v, "st.$Nb64 $M, %rd$x")
            return
        }
        px(p, m, v, pt_store(f))
        return
    }
    ptx_atomic_fits(p, m, v)
    p.b = m.ins.b[v]
    p.c = m.ins.c[v]
    p.w = if op == O_ALOAD() { ptx_width(m.ins.ty[v]) } else { ptx_width(m.ins.ty[p.b]) }
    px(p, m, v, pt_atomic(op, p.at.space == SP_LOCAL()))
}

// The verifier of RIR says nothing about these
fn ptx_atomic_fits(p: Ptx, mut m: Ir, v: int) {
    let op = m.ins.op[v]
    if p.at.space == SP_ANY() {
        ptx_fail(m, v, "an atomic operation on an address that may be a variable of the round", "use an ordinary variable, or memory from outside of the kernel")
        return
    }
    let value = if op == O_ALOAD() { v } else { m.ins.b[v] }
    let ty = m.ins.ty[value]
    mut same = ty == T_I32() || ty == T_I64()
    if op != O_ASTORE() { same = same && m.ins.ty[v] == ty }
    if op == O_ACAS() { same = same && m.ins.ty[m.ins.c[v]] == ty }
    if !same { ptx_fail(m, v, "operands of different types", "atomic operations take i32 or i64, the same everywhere") }
}
