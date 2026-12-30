// Instruction words of ARM64 with zero in the register fields. The rest of the
// back end puts registers in with rd + (rn << 5) + (rm << 16) + (ra << 10).
//
// Codes used everywhere: sf 0 = 32 bits, 1 = 64 bits; ty 0 = single, 1 = double;
// shift 0 = lsl, 1 = lsr, 2 = asr, 3 = ror; ext 0..7 = uxtb uxth uxtw uxtx sxtb
// sxth sxtw sxtx; Q = 128 bit form.

// ---- conditions ------------------------------------------------------------------
fn CC_EQ() -> int { return 0 }
fn CC_NE() -> int { return 1 }
fn CC_HS() -> int { return 2 }
fn CC_LO() -> int { return 3 }
fn CC_MI() -> int { return 4 }
fn CC_PL() -> int { return 5 }
fn CC_VS() -> int { return 6 }
fn CC_VC() -> int { return 7 }
fn CC_HI() -> int { return 8 }
fn CC_LS() -> int { return 9 }
fn CC_GE() -> int { return 10 }
fn CC_LT() -> int { return 11 }
fn CC_GT() -> int { return 12 }
fn CC_LE() -> int { return 13 }
fn CC_AL() -> int { return 14 }

// ---- bits ------------------------------------------------------------------------
// Logical shift right: >> of the language keeps the sign
fn lsr64(x: int, k: int) -> int {
    if k == 0 { return x }
    return (x >> k) & ((1 << (64 - k)) - 1)
}

fn sext32(x: int) -> int { return (x << 32) >> 32 }
fn zext32(x: int) -> int { return x & 0xFFFFFFFF }

// Power of two (as an unsigned number)? Its exponent or -1
fn log2_of(x: int) -> int {
    if x == 0 { return 0 - 1 }
    if (x & (x - 1)) != 0 { return 0 - 1 }
    return ctz64(x)
}

// ---- integers: add, sub, logic, moves -----------------------------------------------
// op: 0 = add, 1 = adds, 2 = sub, 3 = subs
fn addi_fits(imm: int) -> bool {
    if imm < 0 { return false }
    if imm < 4096 { return true }
    return (imm & 4095) == 0 && imm < 0x1000000
}
fn enc_addi(op: int, sf: int, imm: int) -> int {
    let w = 0x11000000 + (op << 29) + (sf << 31)
    if imm < 4096 { return w + (imm << 10) }
    return w + 0x400000 + ((imm >> 12) << 10)
}
fn enc_addr(op: int, sf: int, shift: int, count: int) -> int {
    return 0x0B000000 + (op << 29) + (sf << 31) + (shift << 22) + (count << 10)
}
fn enc_addx(op: int, sf: int, ext: int, count: int) -> int {
    return 0x0B200000 + (op << 29) + (sf << 31) + (ext << 13) + (count << 10)
}

// op: 0 = and, 1 = orr, 2 = eor, 3 = ands; inv = 1 inverts the second operand
fn enc_logi(op: int, sf: int, code: int) -> int { return 0x12000000 + (op << 29) + (sf << 31) + (code << 10) }
fn enc_logr(op: int, inv: int, sf: int, shift: int, count: int) -> int {
    return 0x0A000000 + (op << 29) + (inv << 21) + (sf << 31) + (shift << 22) + (count << 10)
}

// The 13 bits N:immr:imms of a logical immediate, -1 when the value is not one
fn logic_code(value: int, sf: int) -> int {
    mut v = value
    if sf == 0 { v = zext32(v) + (v << 32) }
    if v == 0 || v == 0 - 1 { return 0 - 1 }
    mut size = 64
    while size > 2 {
        let half = size / 2
        let mask = (1 << half) - 1
        if ((v >> half) & mask) != (v & mask) { break }
        size = half
    }
    let all = if size == 64 { 0 - 1 } else { (1 << size) - 1 }
    let e = v & all
    let ones = pop64(e)
    // The run of ones may go around the end of the element; then the zeros are the run
    let wraps = (e & 1) != 0 && ((e >> (size - 1)) & 1) != 0
    let run = if wraps { e ^ all } else { e }
    let low = ctz64(run)
    let n = if wraps { size - ones } else { ones }
    if lsr64(run, low) != (1 << n) - 1 { return 0 - 1 }
    let from = if wraps { low + n } else { low }
    let immr = (size - from) & (size - 1)
    let imms = ((0 - size * 2) & 63) + ones - 1
    return (b2i(size == 64) << 12) + (immr << 6) + imms
}

// op: 0 = movn, 2 = movz, 3 = movk; half = position of the 16 bits
fn enc_mov16(op: int, sf: int, half: int, imm: int) -> int {
    return 0x12800000 + (op << 29) + (sf << 31) + (half << 21) + (imm << 5)
}

// op: 0 = sbfm, 1 = bfm, 2 = ubfm
fn enc_bfm(op: int, sf: int, immr: int, imms: int) -> int {
    return 0x13000000 + (op << 29) + sf * 0x80400000 + (immr << 16) + (imms << 10)
}
fn enc_lsli(sf: int, k: int) -> int {
    let top = 31 + sf * 32
    return enc_bfm(2, sf, (0 - k) & top, top - k)
}
fn enc_shri(op: int, sf: int, k: int) -> int { return enc_bfm(op, sf, k, 31 + sf * 32) }
fn enc_extr(sf: int, lsb: int) -> int { return 0x13800000 + sf * 0x80400000 + (lsb << 10) }

// ---- integers: the rest ----------------------------------------------------------------
// a + b + carry, or a - b - (1 - carry)
fn enc_adc(sub: int, sf: int) -> int { return 0x1A000000 + (sub << 30) + (sf << 31) }
// op: 0 = csel, 1 = csinc, 2 = csinv, 3 = csneg
fn enc_csel(op: int, sf: int, cond: int) -> int {
    return 0x1A800000 + ((op >> 1) << 30) + ((op & 1) << 10) + (sf << 31) + (cond << 12)
}
// neg = 1 compares with the negated operand (ccmn); imm < 0 = register form
fn enc_ccmp(neg: int, sf: int, imm: int, cond: int, nzcv: int) -> int {
    let w = 0x7A400000 - (neg << 30) + (sf << 31) + (cond << 12) + nzcv
    if imm < 0 { return w }
    return w + 0x800 + (imm << 16)
}
// op: 2 = udiv, 3 = sdiv, 8 = lsl, 9 = lsr, 10 = asr, 11 = ror
fn enc_two(op: int, sf: int) -> int { return 0x1AC00000 + (op << 10) + (sf << 31) }
// op: 0 = rbit, 1 = rev16, 2 = rev of 32 bits, 3 = rev of 64 bits, 4 = clz, 5 = cls
fn enc_one(op: int, sf: int) -> int { return 0x5AC00000 + (op << 10) + (sf << 31) }
// a + n * m or a - n * m
fn enc_madd(sub: int, sf: int) -> int { return 0x1B000000 + (sub << 15) + (sf << 31) }
// 64 bit a + n * m of 32 bit factors
fn enc_maddl(sub: int, uns: int) -> int { return 0x9B200000 + (sub << 15) + (uns << 23) }
fn enc_mulh(uns: int) -> int { return 0x9B407C00 + (uns << 23) }

// ---- branches ------------------------------------------------------------------------
fn W_B() -> int { return 0x14000000 }
fn W_BL() -> int { return 0x94000000 }
fn W_BR() -> int { return 0xD61F0000 }
fn W_BLR() -> int { return 0xD63F0000 }
fn W_RET() -> int { return 0xD65F03C0 }
fn W_NOP() -> int { return 0xD503201F }
fn W_BCC() -> int { return 0x54000000 }
fn W_BRK() -> int { return 0xD4200000 }
fn W_DMB() -> int { return 0xD5033BBF }
fn W_ADR() -> int { return 0x10000000 }
fn W_ADRP() -> int { return 0x90000000 }
fn enc_cbz(nz: int, sf: int) -> int { return 0x34000000 + (nz << 24) + (sf << 31) }
fn enc_tbz(nz: int, bit: int) -> int { return 0x36000000 + (nz << 24) + ((bit >> 5) << 31) + ((bit & 31) << 19) }

// ---- memory ----------------------------------------------------------------------------
// Bytes of a memory format as a power of two
fn mem_log(f: int) -> int {
    if f <= 1 { return 0 }
    if f <= 3 || f == 7 || f == 8 { return 1 }
    if f <= 5 || f == 9 { return 2 }
    if f == 11 { return 4 }
    return 3
}

// Load of a format with an unsigned scaled offset. w32 = 1: a narrow integer gives 32 bits
fn enc_load(f: int, w32: int) -> int {
    if f == 0 { return 0x39400000 }
    if f == 1 { return 0x39800000 + (w32 << 22) }
    if f == 2 { return 0x79400000 }
    if f == 3 { return 0x79800000 + (w32 << 22) }
    if f == 4 { return 0xB9400000 }
    if f == 5 { return if w32 != 0 { 0xB9400000 } else { 0xB9800000 } }
    if f == 6 { return 0xF9400000 }
    if f == 7 || f == 8 { return 0x7D400000 }
    if f == 9 { return 0xBD400000 }
    if f == 10 { return 0xFD400000 }
    return 0x3DC00000
}
fn enc_store(f: int) -> int {
    if f <= 1 { return 0x39000000 }
    if f <= 3 { return 0x79000000 }
    if f <= 5 { return 0xB9000000 }
    if f == 6 { return 0xF9000000 }
    if f <= 8 { return 0x7D000000 }
    if f == 9 { return 0xBD000000 }
    if f == 10 { return 0xFD000000 }
    return 0x3D800000
}

// The other address forms are made from the word with the unsigned scaled offset
fn mem_disp_fits(off: int, log: int) -> bool {
    if off >= 0 - 256 && off < 256 { return true }
    return off >= 0 && (off & ((1 << log) - 1)) == 0 && (off >> log) < 4096
}
fn mem_disp(w: int, off: int, log: int) -> int {
    if off >= 0 && (off & ((1 << log) - 1)) == 0 && (off >> log) < 4096 { return w + ((off >> log) << 10) }
    return w - 0x01000000 + ((off & 511) << 12)
}
// ext: 2 = uxtw, 3 = lsl, 6 = sxtw; scaled = 1 multiplies the index by the size
fn mem_index(w: int, ext: int, scaled: int) -> int { return w - 0x01000000 + 0x200800 + (ext << 13) + (scaled << 12) }
fn mem_post(w: int, off: int) -> int { return w - 0x01000000 + 0x400 + ((off & 511) << 12) }
fn mem_pre(w: int, off: int) -> int { return w - 0x01000000 + 0xC00 + ((off & 511) << 12) }

// Pairs: kind 0 = w, 1 = x, 2 = s, 3 = d, 4 = q, 5 = load of two sign extended words; imm counts elements
fn enc_pair(kind: int, load: int, imm: int) -> int {
    let w = (load << 22) + ((imm & 127) << 15)
    if kind == 0 { return w + 0x29000000 }
    if kind == 1 { return w + 0xA9000000 }
    if kind == 2 { return w + 0x2D000000 }
    if kind == 3 { return w + 0x6D000000 }
    if kind == 4 { return w + 0xAD000000 }
    return w + 0x69000000
}
fn pair_pre(w: int) -> int { return w + 0x800000 }
fn pair_post(w: int) -> int { return w - 0x800000 }

// Load relative to the instruction: kind as above, 0..4
fn enc_literal(kind: int) -> int {
    if kind == 0 { return 0x18000000 }
    if kind == 1 { return 0x58000000 }
    if kind == 2 { return 0x1C000000 }
    if kind == 3 { return 0x5C000000 }
    return 0x9C000000
}
fn W_PRFM() -> int { return 0xF9800000 }

// ---- atomic memory --------------------------------------------------------------------
fn enc_ldar(sf: int) -> int { return 0x88DFFC00 + (sf << 30) }
fn enc_stlr(sf: int) -> int { return 0x889FFC00 + (sf << 30) }
// op: 0 = add, 1 = clear bits, 2 = xor, 3 = set bits, 8 = swap; rm = operand, rd = old value
fn enc_atom(op: int, sf: int) -> int { return 0xB8E00000 + (sf << 30) + (op << 12) }
// rm = expected value and the old one, rd = new value
fn enc_cas(sf: int) -> int { return 0x88E0FC00 + (sf << 30) }

// ---- scalar floats -----------------------------------------------------------------------
fn enc_ftwo(op: int, ty: int) -> int { return 0x1E200800 + (ty << 22) + (op << 12) }
fn F_MUL() -> int { return 0 }
fn F_DIV() -> int { return 1 }
fn F_ADD() -> int { return 2 }
fn F_SUB() -> int { return 3 }
fn F_MAXNM() -> int { return 6 }
fn F_MINNM() -> int { return 7 }
fn F_NMUL() -> int { return 8 }

fn enc_fabd(ty: int) -> int { return 0x7EA0D400 + (ty << 22) }

fn enc_fone(op: int, ty: int) -> int { return 0x1E204000 + (ty << 22) + (op << 15) }
fn F_MOV() -> int { return 0 }
fn F_ABS() -> int { return 1 }
fn F_NEG() -> int { return 2 }
fn F_SQRT() -> int { return 3 }
fn F_RINTN() -> int { return 8 }
fn F_RINTP() -> int { return 9 }
fn F_RINTM() -> int { return 10 }
fn F_RINTZ() -> int { return 11 }

// op: 0 = a + n*m, 1 = a - n*m, 2 = -a - n*m, 3 = n*m - a
fn enc_fmadd(op: int, ty: int) -> int { return 0x1F000000 + (ty << 22) + ((op >> 1) << 21) + ((op & 1) << 15) }
fn enc_fcmp(ty: int, zero: int) -> int { return 0x1E202000 + (ty << 22) + (zero << 3) }
fn enc_fccmp(ty: int, cond: int, nzcv: int) -> int { return 0x1E200400 + (ty << 22) + (cond << 12) + nzcv }
fn enc_fcsel(ty: int, cond: int) -> int { return 0x1E200C00 + (ty << 22) + (cond << 12) }
fn enc_fmovi(ty: int, imm8: int) -> int { return 0x1E201000 + (ty << 22) + (imm8 << 13) }

fn W_FCVT_DS() -> int { return 0x1E22C000 }     // double from single
fn W_FCVT_SD() -> int { return 0x1E624000 }
fn W_FCVT_SH() -> int { return 0x1EE24000 }     // single from half
fn W_FCVT_HS() -> int { return 0x1E23C000 }
fn W_BFCVT() -> int { return 0x1E634000 }       // bfloat16 from single
fn W_SHLL_H() -> int { return 0x2E613800 }      // shll v.4s, v.4h, #16

// Integer register to float and back; sf = width of the integer
fn enc_itof(uns: int, sf: int, ty: int) -> int { return 0x1E220000 + (uns << 16) + (sf << 31) + (ty << 22) }
// mode: 0 = nearest even, 1 = up, 2 = down, 3 = towards zero
fn enc_ftoi(mode: int, uns: int, sf: int, ty: int) -> int { return 0x1E200000 + (mode << 19) + (uns << 16) + (sf << 31) + (ty << 22) }
// The same conversions inside the float registers, both sides of one width
fn enc_itof_s(uns: int, ty: int) -> int { return 0x5E21D800 + (uns << 29) + (ty << 22) }
fn enc_ftoi_s(uns: int, ty: int) -> int { return 0x5EA1B800 + (uns << 29) + (ty << 22) }
// Bits between register files: w or x from s or d, and back
fn enc_fmov_out(sf: int) -> int { return 0x1E260000 + sf * 0x80400000 }
fn enc_fmov_in(sf: int) -> int { return 0x1E270000 + sf * 0x80400000 }

// The eight bits of a float immediate, -1 when the number is not one
fn fimm_code(bits: int, ty: int) -> int {
    if ty == 1 {
        if (bits & 0xFFFFFFFFFFFF) != 0 { return 0 - 1 }
        let e = (bits >> 54) & 511
        if e != 256 && e != 255 { return 0 - 1 }
        return (((bits >> 63) & 1) << 7) + ((e & 1) << 6) + ((bits >> 48) & 63)
    }
    if (bits & 0x7FFFF) != 0 { return 0 - 1 }
    let e = (bits >> 25) & 63
    if e != 32 && e != 31 { return 0 - 1 }
    return (((bits >> 31) & 1) << 7) + ((e & 1) << 6) + ((bits >> 19) & 63)
}

// ---- vectors, always 128 bits unless q says otherwise ----------------------------------------
fn enc_v3(u: int, size: int, op: int) -> int { return 0x4E200400 + (u << 29) + (size << 22) + (op << 11) }
// Lanes of the result are twice as wide; op: 12 = the product
fn enc_v3wide(q: int, u: int, size: int, op: int) -> int { return 0x0E200000 + (q << 30) + (u << 29) + (size << 22) + (op << 12) }
fn enc_v2(q: int, u: int, size: int, op: int) -> int { return 0x0E200800 + (q << 30) + (u << 29) + (size << 22) + (op << 12) }
fn enc_vacross(u: int, size: int, op: int) -> int { return 0x4E300800 + (u << 29) + (size << 22) + (op << 12) }
fn enc_vperm(size: int, op: int) -> int { return 0x4E000800 + (size << 22) + (op << 12) }
fn enc_vshift(q: int, u: int, immhb: int, op: int) -> int { return 0x0F000400 + (q << 30) + (u << 29) + (immhb << 16) + (op << 11) }
// ld2 .. ld4 or st2 .. st4 of whole registers, Rt = the first one
fn enc_records(load: int, n: int, size: int) -> int { return 0x4C000000 + (load << 22) + ((if n == 2 { 8 } else if n == 3 { 4 } else { 0 }) << 12) + (size << 10) }
fn enc_vext(n: int) -> int { return 0x6E000000 + (n << 11) }
fn W_MOVV() -> int { return 0x4EA01C00 }        // orr v.16b with n = m
fn W_EORV() -> int { return 0x6E201C00 }
fn W_MOVI0() -> int { return 0x6F00E400 }       // all 128 bits zero
fn W_EOR3() -> int { return 0xCE000000 }
fn W_BCAX() -> int { return 0xCE200000 }
fn W_TBL() -> int { return 0x4E000000 }

// The lane number inside the instruction: size and position in one field
fn lane_code(shape: int, lane: int) -> int { return (((lane << 1) + 1) << shape) << 16 }
fn enc_dup_lane(shape: int, lane: int) -> int { return 0x4E000400 + lane_code(shape, lane) }
fn enc_dup_reg(shape: int) -> int { return 0x4E000C00 + lane_code(shape, 0) }
fn enc_ins_reg(shape: int, lane: int) -> int { return 0x4E001C00 + lane_code(shape, lane) }
fn enc_ins_lane(shape: int, to: int, from: int) -> int { return 0x6E000400 + lane_code(shape, to) + ((from << shape) << 11) }
fn enc_umov(shape: int, lane: int) -> int { return 0x0E003C00 + (b2i(shape == 3) << 30) + lane_code(shape, lane) }
fn enc_smov(shape: int, lane: int) -> int { return 0x0E002C00 + lane_code(shape, lane) }
fn enc_scalar_lane(shape: int, lane: int) -> int { return 0x5E000400 + lane_code(shape, lane) }

// Float operations with one lane of the second factor; ty 0 = 4s, 1 = 2d. op: 1 = fmla, 5 = fmls, 9 = fmul
fn enc_vfelem(op: int, ty: int, lane: int) -> int {
    let at = if ty == 1 { lane << 11 } else { ((lane & 1) << 21) + ((lane >> 1) << 11) }
    return 0x4F800000 + (ty << 22) + (op << 12) + at
}
// A constant in every lane: 32 bit lanes with eight bits at a byte position, or a float immediate
fn enc_movi_4s(inv: int, byte: int, imm8: int) -> int { return 0x4F000400 + (inv << 29) + (byte << 13) + ((imm8 >> 5) << 16) + ((imm8 & 31) << 5) }
fn enc_movi_16b(imm8: int) -> int { return 0x4F00E400 + ((imm8 >> 5) << 16) + ((imm8 & 31) << 5) }
fn enc_movi_8h(inv: int, byte: int, imm8: int) -> int { return 0x4F008400 + (inv << 29) + (byte << 13) + ((imm8 >> 5) << 16) + ((imm8 & 31) << 5) }
fn enc_vfmovi(ty: int, imm8: int) -> int { return 0x4F00F400 + (ty << 29) + ((imm8 >> 5) << 16) + ((imm8 & 31) << 5) }

fn enc_faddp_s(ty: int) -> int { return 0x7E30D800 + (ty << 22) }
fn W_ADDP_D() -> int { return 0x5EF1B800 }
// Smallest or largest of all lanes; numbers win over NaN
fn enc_fextrv(min: int, ty: int) -> int {
    if ty == 1 { return 0x7E70C800 + (min << 23) }
    return 0x6E30C800 + (min << 23)
}

fn W_MRS_FPSR() -> int { return 0xD53B4420 }
fn W_MSR_FPSR() -> int { return 0xD51B4420 }

// Words of the vector operations that map one to one, by operation * 4 + shape
fn neon_table() -> i64_buf {
    mut t = i64_buf(1024)
    mut k = 0
    while k < 4 {
        t[O_VADD() * 4 + k] = enc_v3(0, k, 16)
        t[O_VSUB() * 4 + k] = enc_v3(1, k, 16)
        t[O_VMUL() * 4 + k] = enc_v3(0, k, 19)
        t[O_VMLA() * 4 + k] = enc_v3(0, k, 18)
        t[O_VAND() * 4 + k] = enc_v3(0, 0, 3)
        t[O_VOR() * 4 + k] = enc_v3(0, 2, 3)
        t[O_VXOR() * 4 + k] = enc_v3(1, 0, 3)
        t[O_VCMEQ() * 4 + k] = enc_v3(1, k, 17)
        t[O_VCMGT() * 4 + k] = enc_v3(0, k, 6)
        t[O_VCMGE() * 4 + k] = enc_v3(0, k, 7)
        t[O_VCMHI() * 4 + k] = enc_v3(1, k, 6)
        t[O_VCMHS() * 4 + k] = enc_v3(1, k, 7)
        t[O_VSMIN() * 4 + k] = enc_v3(0, k, 13)
        t[O_VSMAX() * 4 + k] = enc_v3(0, k, 12)
        t[O_VUMIN() * 4 + k] = enc_v3(1, k, 13)
        t[O_VUMAX() * 4 + k] = enc_v3(1, k, 12)
        t[O_VSQADD() * 4 + k] = enc_v3(0, k, 1)
        t[O_VUQADD() * 4 + k] = enc_v3(1, k, 1)
        t[O_VSQSUB() * 4 + k] = enc_v3(0, k, 5)
        t[O_VUQSUB() * 4 + k] = enc_v3(1, k, 5)
        t[O_VADDP() * 4 + k] = enc_v3(0, k, 23)
        t[O_VNOT() * 4 + k] = enc_v2(1, 1, 0, 5)
        t[O_VNEG() * 4 + k] = enc_v2(1, 1, k, 11)
        t[O_VABS() * 4 + k] = enc_v2(1, 0, k, 11)
        t[O_VCNT() * 4 + k] = enc_v2(1, 0, 0, 5)
        t[O_VZIP1() * 4 + k] = enc_vperm(k, 3)
        t[O_VZIP2() * 4 + k] = enc_vperm(k, 7)
        t[O_VUZP1() * 4 + k] = enc_vperm(k, 1)
        t[O_VUZP2() * 4 + k] = enc_vperm(k, 5)
        t[O_VTBL() * 4 + k] = W_TBL()
        t[O_VSDOT() * 4 + k] = 0x4E809400
        t[O_VUDOT() * 4 + k] = 0x6E809400
        k += 1
    }
    k = 2
    while k < 4 {
        let sz = k - 2
        t[O_VFADD() * 4 + k] = enc_v3(0, sz, 26)
        t[O_VFSUB() * 4 + k] = enc_v3(0, 2 + sz, 26)
        t[O_VFMUL() * 4 + k] = enc_v3(1, sz, 27)
        t[O_VFDIV() * 4 + k] = enc_v3(1, sz, 31)
        t[O_VFMA() * 4 + k] = enc_v3(0, sz, 25)
        t[O_VFNMA() * 4 + k] = enc_v3(0, 2 + sz, 25)
        t[O_VFMIN() * 4 + k] = enc_v3(0, 2 + sz, 24)
        t[O_VFMAX() * 4 + k] = enc_v3(0, sz, 24)
        t[O_VFCMEQ() * 4 + k] = enc_v3(0, sz, 28)
        t[O_VFCMGE() * 4 + k] = enc_v3(1, sz, 28)
        t[O_VFCMGT() * 4 + k] = enc_v3(1, 2 + sz, 28)
        t[O_VFNEG() * 4 + k] = enc_v2(1, 1, 2 + sz, 15)
        t[O_VFABS() * 4 + k] = enc_v2(1, 0, 2 + sz, 15)
        t[O_VFSQRT() * 4 + k] = enc_v2(1, 1, 2 + sz, 31)
        t[O_VFFLOOR() * 4 + k] = enc_v2(1, 0, sz, 25)
        t[O_VFCEIL() * 4 + k] = enc_v2(1, 0, 2 + sz, 24)
        t[O_VFTRUNC() * 4 + k] = enc_v2(1, 0, 2 + sz, 25)
        t[O_VFROUND() * 4 + k] = enc_v2(1, 0, sz, 24)
        t[O_VSITOF() * 4 + k] = enc_v2(1, 0, sz, 29)
        t[O_VUITOF() * 4 + k] = enc_v2(1, 1, sz, 29)
        t[O_VFTOSI() * 4 + k] = enc_v2(1, 0, 2 + sz, 27)
        t[O_VFTOUI() * 4 + k] = enc_v2(1, 1, 2 + sz, 27)
        k += 1
    }
    return t
}
