// Encodings of x86-64 instructions, level v3: AVX2, FMA, BMI2, F16C, MOVBE.
//
// Registers are numbers: 0..15 = rax rcx rdx rbx rsp rbp rsi rdi r8..r15, 16..31 = xmm0..xmm15, the same
// numbers for the whole ymm registers. The routines that write bytes take 0..15 for both.
//
// An operation is a number that says all but the registers and the address:
//   bits 0..7    opcode
//   bits 8..9    its table: 0 = one byte, 1 = 0F, 2 = 0F 38, 3 = 0F 3A
//   bits 10..11  prefix: 0 = none, 1 = 66, 2 = F3, 3 = F2
//   bit 12       64 bits, or the same bit of the VEX prefix (0x1000)
//   bit 13       VEX prefix (0x2000)
//   bit 14       256 bits (0x4000)
//   bit 15       the field reg holds the number in bits 16..18 (0x8000)
//   bit 19, 20   the register in reg, in rm is a byte (0x80000, 0x100000)
//   bits 21..22  what follows: 1 = one byte, 2 = four, 3 = two
//   bit 23       the operands in vvvv and rm may be exchanged (0x800000)
//   bits 24..25  which field of the machine instruction goes to reg: 0 = none, 1 = d, 2 = n, 3 = a
//   bits 26..27  the same for vvvv
//   bit 28       a stands in the last byte
// Field m always goes to rm, as a register or as an address.

fn RAX() -> int { return 0 }
fn RCX() -> int { return 1 }
fn RDX() -> int { return 2 }
fn RBX() -> int { return 3 }
fn RSP() -> int { return 4 }
fn RBP() -> int { return 5 }
fn RSI() -> int { return 6 }
fn RDI() -> int { return 7 }
fn XMM() -> int { return 16 }

fn XW_W() -> int { return 0x1000 }
fn XW_L() -> int { return 0x4000 }
fn XW_IMM8() -> int { return 0x200000 }
fn XW_IMM32() -> int { return 0x400000 }
fn XW_IMM16() -> int { return 0x600000 }

// Where the fields go
fn XP_D() -> int { return 0x1000000 }           // reg = d
fn XP_N() -> int { return 0x2000000 }           // reg = n
fn XP_DN() -> int { return 0x9000000 }          // reg = d, vvvv = n
fn XP_VD() -> int { return 0x4000000 }          // vvvv = d, a number in reg
fn XP_DNA() -> int { return 0x19000000 }        // reg = d, vvvv = n, last byte = a

fn xw_digit(w: int, digit: int) -> int { return w + 0x8000 + (digit << 16) }

// ---- integers ----------------------------------------------------------------------------
// The eight operations add or adc sbb and sub xor cmp: register with register or memory;
// - 2 gives the form that writes to rm
fn XA_ADD() -> int { return 0 }
fn XA_OR() -> int { return 1 }
fn XA_ADC() -> int { return 2 }
fn XA_SBB() -> int { return 3 }
fn XA_AND() -> int { return 4 }
fn XA_SUB() -> int { return 5 }
fn XA_XOR() -> int { return 6 }
fn XA_CMP() -> int { return 7 }
fn xw_alu(op: int, sf: int) -> int { return 8 * op + 3 + (sf << 12) }

fn XW_TEST() -> int { return 0x85 }             // reg = n
fn XW_TESTB() -> int { return 0x180084 }
fn XW_CMPB() -> int { return 0x18003A }         // cmp with a byte: reg = n, rm = m
fn XW_CMPW() -> int { return 0x43B }
fn XW_MOV() -> int { return 0x8B }              // loads; from register to register the other direction is used
fn XW_MOVS() -> int { return 0x89 }             // stores
fn XW_MOVSB() -> int { return 0x180088 }
fn XW_MOVSW() -> int { return 0x489 }
fn XW_ZX8() -> int { return 0x1001B6 }
fn XW_ZX16() -> int { return 0x1B7 }
fn XW_SX8() -> int { return 0x1001BE }
fn XW_SX16() -> int { return 0x1BF }
fn XW_SX32() -> int { return 0x1063 }
fn XW_LEA() -> int { return 0x8D }
fn XW_IMUL() -> int { return 0x1AF }
fn XW_POPCNT() -> int { return 0x9B8 }
fn XW_TZCNT() -> int { return 0x9BC }
fn XW_LZCNT() -> int { return 0x9BD }
fn XW_MOVBE() -> int { return 0x2F0 }
fn XW_MOVBES() -> int { return 0x2F1 }
fn XW_BT() -> int { return 0x1A3 }              // reg = the number of the bit
fn XW_CMOV() -> int { return 0x140 }            // + condition
fn XW_ANDN() -> int { return 0x22F2 }           // ~vvvv & rm
fn XW_BZHI() -> int { return 0x22F5 }           // rm, the bits from vvvv on cleared
fn XW_BEXTR() -> int { return 0x22F7 }          // rm, vvvv = first bit + (number of bits << 8)
fn XW_SHLX() -> int { return 0x26F7 }           // rm shifted by vvvv
fn XW_SARX() -> int { return 0x2AF7 }
fn XW_SHRX() -> int { return 0x2EF7 }
fn XW_RORX() -> int { return 0x202FF0 }         // one byte: the count
fn XW_MULX() -> int { return 0x2EF6 }           // reg: upper, vvvv: lower half of rdx * rm
fn XW_BLSR() -> int { return 0x9A2F3 - 0x80000 }        // x & (x - 1), vvvv = d
fn XW_BLSI() -> int { return 0x3A2F3 }          // x & -x
fn XW_BLSMSK() -> int { return 0x2A2F3 }        // x ^ (x - 1)
fn XW_SHLD() -> int { return 0x2001A4 }
fn XW_XADD() -> int { return 0x1C1 }            // reg with memory, behind a lock
fn XW_CMPXCHG() -> int { return 0x1B1 }
fn XW_XCHG() -> int { return 0x87 }
fn XW_PREFETCH() -> int { return 0x18118 }

// One operand, a number in reg
fn XW_NOT() -> int { return 0x280F7 }
fn XW_NEG() -> int { return 0x380F7 }
fn XW_MUL() -> int { return 0x480F7 }
fn XW_IMULH() -> int { return 0x580F7 }
fn XW_DIV() -> int { return 0x680F7 }
fn XW_IDIV() -> int { return 0x780F7 }

// Shifts by a number
fn XS_ROL() -> int { return 0 }
fn XS_ROR() -> int { return 1 }
fn XS_SHL() -> int { return 4 }
fn XS_SHR() -> int { return 5 }
fn XS_SAR() -> int { return 7 }

// ---- floats --------------------------------------------------------------------------------
// Scalars: ty = 0 single, 1 double. d = n op m
fn xw_fop(opc: int, ty: int) -> int { return 0x2900 + (ty << 10) + opc + XP_DN() }
fn XF_SQRT() -> int { return 0x51 }
fn XF_AND() -> int { return 0x54 }
fn XF_ANDN() -> int { return 0x55 }
fn XF_OR() -> int { return 0x56 }
fn XF_XOR() -> int { return 0x57 }
fn XF_ADD() -> int { return 0x58 }
fn XF_MUL() -> int { return 0x59 }
fn XF_SUB() -> int { return 0x5C }
fn XF_MIN() -> int { return 0x5D }
fn XF_DIV() -> int { return 0x5E }
fn XF_MAX() -> int { return 0x5F }
// All lanes; also the logical ones for scalars
fn xw_fvec(opc: int, ty: int) -> int {
    let swaps = opc == 0x54 || (opc >= 0x56 && opc <= 0x59)
    return 0x2100 + (ty << 10) + opc + XP_DN() + b2i(swaps) * 0x800000
}
fn xw_fvec1(opc: int, ty: int) -> int { return 0x2100 + (ty << 10) + opc + XP_D() }

fn xw_fload(ty: int) -> int { return 0x2910 + (ty << 10) + XP_D() }
fn xw_fstore(ty: int) -> int { return 0x2911 + (ty << 10) + XP_N() }
fn XW_MOVAPS() -> int { return 0x2128 + XP_D() }
fn XW_MOVUPS() -> int { return 0x2110 + XP_D() }
fn XW_MOVUPSS() -> int { return 0x2111 + XP_N() }
fn xw_ucomi(ty: int) -> int { return 0x212E + (ty << 10) + XP_N() }
fn xw_round(ty: int) -> int { return 0x20270A + ty + XP_DN() }          // floor 9, ceil 10, towards zero 11, nearest 8
fn xw_roundv(ty: int) -> int { return 0x202708 + ty + XP_D() }
fn xw_cmpf(ty: int) -> int { return 0x2029C2 + (ty << 10) + XP_DN() }   // 0 =, 1 <, 2 <=, 3 not ordered, 4 !=, 13 >=, 14 >
fn xw_cmpfv(ty: int) -> int { return 0x2021C2 + (ty << 10) + XP_DN() }
fn xw_blendf(ty: int) -> int { return 0x274A + ty + XP_DNA() }          // m where a is negative, else n
fn XW_BLENDB() -> int { return 0x274C + XP_DNA() }
fn XW_BLENDPS() -> int { return 0x20270C + XP_DN() }
fn XW_BLENDPD() -> int { return 0x20270D + XP_DN() }
fn XW_BLENDW() -> int { return 0x20270E + XP_DN() }

// form: 0 = 132 (d * m + n), 1 = 213 (n * d + m), 2 = 231 (n * m + d); op: 0 a*b+c, 1 a*b-c, 2 c-a*b, 3 -a*b-c
fn xw_fma(form: int, op: int, ty: int, vec: int) -> int { return 0x2698 + (form << 4) + 2 * op + (1 - vec) + (ty << 12) + XP_DN() }

fn XW_CVTSS2SD() -> int { return 0x295A + XP_DN() }
fn XW_CVTSD2SS() -> int { return 0x2D5A + XP_DN() }
fn xw_cvtsi(ty: int, sf: int) -> int { return 0x292A + (ty << 10) + (sf << 12) + XP_DN() }
fn xw_cvtt(ty: int, sf: int) -> int { return 0x292C + (ty << 10) + (sf << 12) + XP_D() }
fn XW_CVTPH2PS() -> int { return 0x2613 + XP_D() }
fn XW_CVTPS2PH() -> int { return 0x20271D + XP_N() }                    // rm = result
fn XW_CVTDQ2PS() -> int { return 0x215B + XP_D() }
fn XW_CVTTPS2DQ() -> int { return 0x295B + XP_D() }
fn XW_CVTDQ2PD() -> int { return 0x29E6 + XP_D() }
fn XW_CVTTPD2DQ() -> int { return 0x25E6 + XP_D() }
fn XW_CVTPS2PD() -> int { return 0x215A + XP_D() }
fn XW_CVTPD2PS() -> int { return 0x255A + XP_D() }

// ---- between the files ------------------------------------------------------------------------
fn xw_movd(sf: int) -> int { return 0x256E + (sf << 12) + XP_D() }      // xmm = rm
fn xw_movdr(sf: int) -> int { return 0x257E + (sf << 12) + XP_N() }     // rm = xmm
fn XW_PEXTRB() -> int { return 0x202714 + XP_N() }
fn XW_PEXTRW() -> int { return 0x202715 + XP_N() }                      // to memory
fn XW_PEXTRWR() -> int { return 0x2025C5 + XP_D() }                     // to a register: reg = result, rm = xmm
fn xw_pextrd(sf: int) -> int { return 0x202716 + (sf << 12) + XP_N() }
fn XW_PINSRB() -> int { return 0x202720 + XP_DN() }
fn XW_PINSRW() -> int { return 0x2025C4 + XP_DN() }
fn xw_pinsrd(sf: int) -> int { return 0x202722 + (sf << 12) + XP_DN() }
fn XW_INSERTPS() -> int { return 0x202721 + XP_DN() }
fn XW_PMOVMSKB() -> int { return 0x25D7 + XP_D() }
fn xw_movmsk(ty: int) -> int { return 0x2150 + (ty << 10) + XP_D() }
fn XW_PTEST() -> int { return 0x2617 + XP_N() }

// ---- vectors of integers -------------------------------------------------------------------------
// opc = opcode + (table << 8) with the prefix 66; d = n op m
fn xw_int(opc: int) -> int { return 0x2400 + opc + XP_DN() }
fn xw_int1(opc: int) -> int { return 0x2400 + opc + XP_D() }            // d = op m
fn xw_shift(opc: int, digit: int) -> int { return 0x202400 + opc + 0x8000 + (digit << 16) + XP_VD() }
fn XI_AND() -> int { return 0x8001DB }
fn XI_ANDN() -> int { return 0x1DF }            // ~n & m
fn XI_OR() -> int { return 0x8001EB }
fn XI_XOR() -> int { return 0x8001EF }
fn XI_SHUFB() -> int { return 0x200 }
fn XI_MULD() -> int { return 0x240 }
fn XI_MULW() -> int { return 0x8001D5 }
fn XI_MULUDQ() -> int { return 0x8001F4 }
fn XI_MADDWD() -> int { return 0x8001F5 }
fn XI_MADDUBS() -> int { return 0x204 }
fn XI_HADDD() -> int { return 0x202 }
fn XI_SADBW() -> int { return 0x8001F6 }
fn XI_PACKSSWB() -> int { return 0x163 }
fn XI_PACKSSDW() -> int { return 0x16B }
fn XI_PACKUSWB() -> int { return 0x167 }
fn XI_PACKUSDW() -> int { return 0x22B }
fn XW_PSHUFD() -> int { return 0x202570 + XP_D() }
fn XW_PSHUFLW() -> int { return 0x202D70 + XP_D() }
fn XW_PSHUFHW() -> int { return 0x202970 + XP_D() }
fn XW_PALIGNR() -> int { return 0x20270F + XP_DN() }
fn XW_SHUFPS() -> int { return 0x2021C6 + XP_DN() }
fn XW_SHUFPD() -> int { return 0x2025C6 + XP_DN() }
fn XW_MOVHLPS() -> int { return 0x2112 + XP_DN() }
fn XW_MOVLHPS() -> int { return 0x2116 + XP_DN() }
fn XW_MOVSHDUP() -> int { return 0x2916 + XP_D() }
fn XW_MOVDDUP() -> int { return 0x2D12 + XP_D() }
fn XW_BROADCASTSS() -> int { return 0x2618 + XP_D() }
fn XW_BROADCASTSD() -> int { return 0x6619 + XP_D() }                   // ymm only
fn XW_BROADCASTF() -> int { return 0x661A + XP_D() }                    // 16 bytes of memory into both halves
fn xw_pbroadcast(shape: int) -> int { return (if shape < 2 { 0x2678 + shape } else { 0x2656 + shape }) + XP_D() }
fn XW_EXTRACTF() -> int { return 0x206719 + XP_N() }                    // rm = half of a ymm register
fn XW_EXTRACTI() -> int { return 0x206739 + XP_N() }
fn XW_INSERTF() -> int { return 0x206718 + XP_DN() }
fn XW_PERM2F() -> int { return 0x206706 + XP_DN() }
fn XW_PERMQ() -> int { return 0x207700 + XP_D() }

// ---- bytes ------------------------------------------------------------------------------------------
// An address: base + (index << scale) + disp; base or index = -1: there is none. rip = 1: disp counts
// from the end of the instruction, the linker fills it in
struct XMem { base: int, index: int, scale: int, disp: int, rip: int }
fn xe_mem_new() -> XMem { return XMem { base: 0 - 1, index: 0 - 1, scale: 0, disp: 0, rip: 0 } }

// Prefixes and opcode. r, v, x, m = registers in reg, vvvv, index, rm or base; low = 1: a byte register that
// only exists with a REX prefix
fn xe_head(mut b: Bytes, w: int, r: int, v: int, x: int, m: int, low: int) {
    let map = (w >> 8) & 3
    let pp = (w >> 10) & 3
    let wide = (w >> 12) & 1
    if (w & 0x2000) != 0 {
        let rest = ((15 - v) << 3) + ((w >> 14) & 1) * 4 + pp
        let r_bit = if r < 8 { 128 } else { 0 }
        if map == 1 && wide == 0 && x < 8 && m < 8 {
            put(b, 0xC5)
            put(b, r_bit + rest)
        } else {
            put(b, 0xC4)
            put(b, r_bit + (if x < 8 { 64 } else { 0 }) + (if m < 8 { 32 } else { 0 }) + map)
            put(b, wide * 128 + rest)
        }
        put(b, w)
        return
    }
    if pp == 1 { put(b, 0x66) }
    if pp == 2 { put(b, 0xF3) }
    if pp == 3 { put(b, 0xF2) }
    let rex = wide * 8 + (r >> 3) * 4 + (x >> 3) * 2 + (m >> 3)
    if rex != 0 || low == 1 { put(b, 0x40 + rex) }
    if map > 0 { put(b, 0x0F) }
    if map == 2 { put(b, 0x38) }
    if map == 3 { put(b, 0x3A) }
    put(b, w)
}

fn xe_low(r: int) -> int { return b2i(r >= 4 && r < 8) }

// Registers only
fn xe_rr(mut b: Bytes, w: int, r: int, v: int, m: int) {
    let reg = if (w & 0x8000) != 0 { (w >> 16) & 7 } else { r }
    let low = (if (w & 0x80000) != 0 { xe_low(reg) } else { 0 }) + (if (w & 0x100000) != 0 { xe_low(m) } else { 0 })
    // Between registers every assembler takes the direction to rm
    if (w & 0x1AFC7) == 3 || (w & 0x1AFFF) == 0x8B {
        xe_head(b, w - 2, m, 0, 0, reg, 0)
        put(b, 192 + ((m & 7) << 3) + (reg & 7))
        return
    }
    if (w & 0x2000) != 0 && m >= 8 {
        // The short VEX prefix reaches the upper registers in reg and vvvv only
        if (w & 0x800000) != 0 && v < 8 && (w & 0x1300) == 0x100 {
            xe_rr(b, w - 0x800000, r, m, v)
            return
        }
        let back = xe_reverse(w)
        if back != 0 && reg < 8 {
            xe_rr(b, back, m, v, reg)
            return
        }
    }
    xe_head(b, w, reg, v, 0, m, min2(low, 1))
    put(b, 192 + ((reg & 7) << 3) + (m & 7))
}

// The same copy with the fields the other way round, 0 if there is none
fn xe_reverse(w: int) -> int {
    let k = w & 0xFFFF
    if k == 0x2128 || k == 0x6128 || k == 0x2110 || k == 0x6110 { return w + 1 }
    return 0
}

// Register and memory. Returns where four bytes for the linker stand, or -1
fn xe_rm(mut b: Bytes, w: int, r: int, v: int, a: XMem) -> int {
    let reg = if (w & 0x8000) != 0 { (w >> 16) & 7 } else { r }
    let low = if (w & 0x80000) != 0 { xe_low(reg) } else { 0 }
    xe_head(b, w, reg, v, max2(a.index, 0), if a.rip == 1 { 0 } else { max2(a.base, 0) }, low)
    let field = (reg & 7) << 3
    if a.rip == 1 {
        put(b, field + 5)
        put_u32(b, a.disp)
        return b.n - 4
    }
    if a.base < 0 {
        put(b, field + 4)
        put(b, (a.scale << 6) + ((if a.index < 0 { 4 } else { a.index & 7 }) << 3) + 5)
        put_u32(b, a.disp)
        return 0 - 1
    }
    let base = a.base & 7
    let mode = if a.disp == 0 && base != 5 { 0 } else if xe_short(a.disp) { 64 } else { 128 }
    if a.index >= 0 {
        put(b, mode + field + 4)
        put(b, (a.scale << 6) + ((a.index & 7) << 3) + base)
    } else {
        put(b, mode + field + base)
        if base == 4 { put(b, 0x24) }
    }
    if mode == 64 { put(b, a.disp) }
    if mode == 128 { put_u32(b, a.disp) }
    return 0 - 1
}

fn xe_short(x: int) -> bool { return x >= 0 - 128 && x < 128 }
fn xe_fits(x: int) -> bool { return x >= 0 - (1 << 31) && x < 1 << 31 }

// The number behind an instruction
fn xe_number(mut b: Bytes, w: int, x: int) {
    let kind = (w >> 21) & 3
    if kind == 1 { put(b, x) }
    if kind == 2 { put_u32(b, x) }
    if kind == 3 {
        put(b, x)
        put(b, x >> 8)
    }
}
fn xe_number_size(w: int) -> int {
    let kind = (w >> 21) & 3
    return if kind == 3 { 2 } else if kind == 2 { 4 } else { kind }
}

// op with a number: the word for rm, op of XA_*
fn xw_alu_imm(op: int, sf: int, x: int) -> int { return xw_digit(if xe_short(x) { 0x200083 } else { 0x400081 }, op) + (sf << 12) }
// The same on a register, where rax has a form of its own
fn xe_alu_imm(mut b: Bytes, op: int, sf: int, r: int, x: int) {
    if r == 0 && !xe_short(x) {
        if sf == 1 { put(b, 0x48) }
        put(b, 8 * op + 5)
        put_u32(b, x)
        return
    }
    let w = xw_alu_imm(op, sf, x)
    xe_rr(b, w, 0, 0, r)
    xe_number(b, w, x)
}

fn XW_TEST_IMM() -> int { return 0x4080F7 }
fn XW_TESTB_IMM() -> int { return 0x3080F6 }
fn XW_CMPB_IMM() -> int { return 0x378080 }     // cmp of a byte with a number
fn XW_CMPW_IMM() -> int { return 0x678481 }
fn XW_CMPW_IMM8() -> int { return 0x278483 }
fn XW_MOV_IMM() -> int { return 0x4080C7 }      // to memory, or sign extended to a register
fn XW_MOVB_IMM() -> int { return 0x2080C6 }
fn XW_MOVW_IMM() -> int { return 0x6084C7 }

// test of a register with a number: as few bytes as the number needs
fn xe_test_imm(mut b: Bytes, sf: int, r: int, x: int) {
    let small = x >= 0 && x < 128
    let short = small || (x >= 0 && x < 1 << 31)
    if r == 0 {
        if sf == 1 && !short { put(b, 0x48) }
        put(b, if small { 0xA8 } else { 0xA9 })
        if small { put(b, x) } else { put_u32(b, x) }
        return
    }
    if small {
        xe_rr(b, XW_TESTB_IMM(), 0, 0, r)
        put(b, x)
        return
    }
    xe_rr(b, XW_TEST_IMM() + (if short { 0 } else { sf << 12 }), 0, 0, r)
    put_u32(b, x)
}

// Shift of rm by a number: the words for "by one" and "by so many"
fn xw_shift_imm(op: int, sf: int, count: int) -> int { return xw_digit(if count == 1 { 0xD1 } else { 0x2000C1 }, op) + (sf << 12) }
fn xe_shift_imm(mut b: Bytes, op: int, sf: int, r: int, count: int) {
    let w = xw_shift_imm(op, sf, count)
    xe_rr(b, w, 0, 0, r)
    xe_number(b, w, count)
}
fn xw_shift_cl(op: int, sf: int) -> int { return xw_digit(0xD3, op) + (sf << 12) }

// Bit k of rm: 4 = into the carry, 5 = set, 6 = clear, 7 = change
fn xw_bit(op: int, sf: int) -> int { return xw_digit(0x2001BA, op) + (sf << 12) }

// r = x, all 64 bits. The flags stay as they are
fn xe_mov_imm(mut b: Bytes, r: int, x: int) {
    if x >= 0 && x <= 0xFFFFFFFF {
        if r >= 8 { put(b, 0x41) }
        put(b, 0xB8 + (r & 7))
        put_u32(b, x)
    } else if xe_fits(x) {
        xe_rr(b, XW_MOV_IMM() + XW_W(), 0, 0, r)
        put_u32(b, x)
    } else {
        put(b, 0x48 + (r >> 3))
        put(b, 0xB8 + (r & 7))
        put_u64(b, x)
    }
}

fn xe_mov(mut b: Bytes, sf: int, d: int, n: int) { xe_rr(b, XW_MOVS() + (sf << 12), n, 0, d) }
fn xe_imul_imm(mut b: Bytes, sf: int, d: int, n: int, x: int) {
    xe_rr(b, xw_imul_imm(sf, x), d, 0, n)
    xe_number(b, xw_imul_imm(sf, x), x)
}
fn xw_imul_imm(sf: int, x: int) -> int { return (if xe_short(x) { 0x20006B } else { 0x400069 }) + (sf << 12) + XP_D() }
fn xe_bswap(mut b: Bytes, sf: int, r: int) {
    let rex = 8 * sf + (r >> 3)
    if rex != 0 { put(b, 0x40 + rex) }
    put(b, 0x0F)
    put(b, 0xC8 + (r & 7))
}
fn xe_push(mut b: Bytes, r: int) {
    if r >= 8 { put(b, 0x41) }
    put(b, 0x50 + (r & 7))
}
fn xe_pop(mut b: Bytes, r: int) {
    if r >= 8 { put(b, 0x41) }
    put(b, 0x58 + (r & 7))
}
fn XW_PUSHM() -> int { return 0x680FF }
fn XW_POPM() -> int { return 0x808F }
fn XW_CALLM() -> int { return 0x280FF }         // call of the address in rm
fn XW_JMPM() -> int { return 0x480FF }
fn xe_xchg(mut b: Bytes, x: int, y: int) {
    if x == 0 || y == 0 {
        put(b, 0x48 + ((x + y) >> 3))
        put(b, 0x90 + ((x + y) & 7))
    } else {
        xe_rr(b, XW_XCHG() + XW_W(), x, 0, y)
    }
}
fn xw_set(cc: int) -> int { return 0x108190 + cc }      // a byte: 0 or 1
fn xe_push_imm(mut b: Bytes, x: int) {
    put(b, if xe_short(x) { 0x6A } else { 0x68 })
    if xe_short(x) { put(b, x) } else { put_u32(b, x) }
}

fn xe_ret(mut b: Bytes) { put(b, 0xC3) }
fn xe_cqo(mut b: Bytes, sf: int) {
    if sf == 1 { put(b, 0x48) }
    put(b, 0x99)
}
fn xe_ud2(mut b: Bytes) {
    put(b, 0x0F)
    put(b, 0x0B)
}
fn xe_mfence(mut b: Bytes) {
    put(b, 0x0F)
    put(b, 0xAE)
    put(b, 0xF0)
}
fn xe_vzeroupper(mut b: Bytes) {
    put(b, 0xC5)
    put(b, 0xF8)
    put(b, 0x77)
}

// Conditions
fn XC_O() -> int { return 0 }
fn XC_B() -> int { return 2 }           // below: carry
fn XC_AE() -> int { return 3 }
fn XC_E() -> int { return 4 }
fn XC_NE() -> int { return 5 }
fn XC_BE() -> int { return 6 }
fn XC_A() -> int { return 7 }
fn XC_S() -> int { return 8 }
fn XC_NS() -> int { return 9 }
fn XC_P() -> int { return 10 }
fn XC_NP() -> int { return 11 }
fn XC_L() -> int { return 12 }
fn XC_GE() -> int { return 13 }
fn XC_LE() -> int { return 14 }
fn XC_G() -> int { return 15 }
fn XC_EQF() -> int { return 16 }        // floats: equal and not P. The opposite is, as always, the number ^ 1
fn XC_NEF() -> int { return 17 }

// ---- AVX-512 (EVEX: AVX512F, AVX512_BF16, AVX512_FP16, AVX512_VNNI) ------------------------------
// Encodes an EVEX descriptor word:
//   bits 0..7   opcode
//   bits 8..10  map (1=0F, 2=0F38, 3=0F3A, 5=MAP5, 6=MAP6)
//   bits 11..12 pp  (0=none, 1=66, 2=F3, 3=F2)
//   bit  13     W
//   bits 14..20 disp8 tuple size N (1, 2, 4, 8, 16, 32, 64)
fn xe_evex_op(opc: int, mm: int, pp: int, w_bit: int, tuple_n: int) -> int {
    return (opc & 255) + ((mm & 7) << 8) + ((pp & 3) << 11) + ((w_bit & 1) << 13) + ((tuple_n & 127) << 14)
}

// EVEX ZMM register-register opmask/zeroing/broadcast prefix emitter (4-byte 0x62 P0 P1 P2 + opcode)
// r, v, m: 0..31 (zmm/ymm/xmm or gpr 0..15); x: index register (0..31) or 0 when reg-reg without bit 4
// evf: (k_mask & 7) + ((zeroing & 1) << 3) + ((bcast & 1) << 4) + ((ll & 3) << 5)
fn xe_evex_head(mut b: Bytes, opw: int, r: int, v: int, x: int, m: int, evf: int) {
    let mm = (opw >> 8) & 7
    let pp = (opw >> 11) & 3
    let wb = (opw >> 13) & 1
    let k_mask = evf & 7
    let zeroing = (evf >> 3) & 1
    let bcast = (evf >> 4) & 1
    let ll = (evf >> 5) & 3
    let p0 = (if (r & 8) == 0 { 0x80 } else { 0 })
           + (if (x & 8) == 0 { 0x40 } else { 0 })
           + (if (m & 8) == 0 { 0x20 } else { 0 })
           + (if (r & 16) == 0 { 0x10 } else { 0 })
           + mm
    let p1 = (wb << 7) + (((15 - (v & 15)) & 15) << 3) + 0x04 + pp
    let p2 = (zeroing << 7) + (ll << 5) + (bcast << 4)
           + (if (v & 16) == 0 { 0x08 } else { 0 }) + k_mask
    put(b, 0x62)
    put(b, p0)
    put(b, p1)
    put(b, p2)
    put(b, opw & 255)
}

// EVEX register-register: in Intel EVEX reg-reg encoding, rm[4] is stored inverted in P0.X (bit 6).
fn xe_evex_rr(mut b: Bytes, opw: int, r: int, v: int, m: int, k_mask: int, zeroing: int, ll: int) {
    let x_enc = if (m & 16) != 0 { 8 } else { 0 }
    let evf = (k_mask & 7) + ((zeroing & 1) << 3) + ((ll & 3) << 5)
    xe_evex_head(b, opw, r, v, x_enc, m, evf)
    put(b, 192 + ((r & 7) << 3) + (m & 7))
}

// EVEX register-register with immediate byte (e.g. vcmpps). evf packs k_mask/zeroing/ll as in xe_evex_head.
fn xe_evex_rr_imm(mut b: Bytes, opw: int, r: int, v: int, m: int, evf: int, imm: int) {
    let x_enc = if (m & 16) != 0 { 8 } else { 0 }
    xe_evex_head(b, opw, r, v, x_enc, m, evf)
    put(b, 192 + ((r & 7) << 3) + (m & 7))
    put(b, imm & 255)
}

// EVEX register-memory with compressed disp8 * N tuple scaling (or broadcast scalar N=4/8).
// k_mask: bits 0..2 = k0..k7, optional bit 3 = zeroing.
fn xe_evex_rm(mut b: Bytes, opw: int, r: int, v: int, a: XMem, k_mask: int, bcast: int, ll: int) {
    let base_reg = if a.rip == 1 { 0 } else { max2(a.base, 0) }
    let idx_reg = max2(a.index, 0)
    let evf = (k_mask & 15) + ((bcast & 1) << 4) + ((ll & 3) << 5)
    xe_evex_head(b, opw, r, v, idx_reg, base_reg, evf)
    let field = (r & 7) << 3
    if a.rip == 1 {
        put(b, field + 5)
        put_u32(b, a.disp)
        return
    }
    if a.base < 0 {
        put(b, field + 4)
        put(b, (a.scale << 6) + ((if a.index < 0 { 4 } else { a.index & 7 }) << 3) + 5)
        put_u32(b, a.disp)
        return
    }
    let wb = (opw >> 13) & 1
    mut t_n = (opw >> 14) & 127
    if bcast != 0 { t_n = if wb != 0 { 8 } else { 4 } }
    if t_n == 0 { t_n = 1 }
    let base = a.base & 7
    let fits_c8 = (a.disp % t_n) == 0 && xe_short(a.disp / t_n)
    let mode = if a.disp == 0 && base != 5 { 0 } else if fits_c8 { 64 } else { 128 }
    if a.index >= 0 {
        put(b, mode + field + 4)
        put(b, (a.scale << 6) + ((a.index & 7) << 3) + base)
    } else {
        put(b, mode + field + base)
        if base == 4 { put(b, 0x24) }
    }
    if mode == 64 { put(b, a.disp / t_n) }
    if mode == 128 { put_u32(b, a.disp) }
}

// EVEX memory store (vmovups [mem], zmm): opcode 0x11 with r=src, m=mem
fn xe_evex_mr(mut b: Bytes, opw: int, src: int, a: XMem, k_mask: int, ll: int) {
    xe_evex_rm(b, opw, src, 0, a, k_mask, 0, ll)
}

// Opmask kmovw (VEX.L0.0F 90 /r and 92 /r)
fn xe_kmovw_k_r(mut b: Bytes, k_dst: int, r_src: int) {
    put(b, 0xC5)
    put(b, 0xF8)
    put(b, 0x92)
    put(b, 192 + ((k_dst & 7) << 3) + (r_src & 7))
}
fn xe_kmovw_r_k(mut b: Bytes, r_dst: int, k_src: int) {
    put(b, 0xC5)
    put(b, 0xF8)
    put(b, 0x93)
    put(b, 192 + ((r_dst & 7) << 3) + (k_src & 7))
}

// AVX512F / BW / DQ / VNNI / BF16 / FP16 instruction words (tuple size set for 512-bit ZMM; pass ll=2 for 512b)
fn XW_EVEX_MOVUPS() -> int { return xe_evex_op(0x10, 1, 0, 0, 64) }
fn XW_EVEX_MOVUPSS() -> int { return xe_evex_op(0x11, 1, 0, 0, 64) }
fn XW_EVEX_MOVAPS() -> int { return xe_evex_op(0x28, 1, 0, 0, 64) }
fn XW_EVEX_MOVAPSS() -> int { return xe_evex_op(0x29, 1, 0, 0, 64) }
fn XW_EVEX_ADDPS() -> int { return xe_evex_op(0x58, 1, 0, 0, 64) }
fn XW_EVEX_ADDPD() -> int { return xe_evex_op(0x58, 1, 1, 1, 64) }
fn XW_EVEX_SUBPS() -> int { return xe_evex_op(0x5C, 1, 0, 0, 64) }
fn XW_EVEX_MULPS() -> int { return xe_evex_op(0x59, 1, 0, 0, 64) }
fn XW_EVEX_MULPD() -> int { return xe_evex_op(0x59, 1, 1, 1, 64) }
fn XW_EVEX_DIVPS() -> int { return xe_evex_op(0x5E, 1, 0, 0, 64) }
fn XW_EVEX_MAXPS() -> int { return xe_evex_op(0x5F, 1, 0, 0, 64) }
fn XW_EVEX_MINPS() -> int { return xe_evex_op(0x5D, 1, 0, 0, 64) }
fn XW_EVEX_FMADD132PS() -> int { return xe_evex_op(0x98, 2, 1, 0, 64) }
fn XW_EVEX_FMADD213PS() -> int { return xe_evex_op(0xA8, 2, 1, 0, 64) }
fn XW_EVEX_FMADD231PS() -> int { return xe_evex_op(0xB8, 2, 1, 0, 64) }
fn XW_EVEX_FMADD231PD() -> int { return xe_evex_op(0xB8, 2, 1, 1, 64) }
fn XW_EVEX_BROADCASTSS() -> int { return xe_evex_op(0x18, 2, 1, 0, 4) }
fn XW_EVEX_BROADCASTSD() -> int { return xe_evex_op(0x19, 2, 1, 1, 8) }
fn XW_EVEX_PADDD() -> int { return xe_evex_op(0xFE, 1, 1, 0, 64) }
fn XW_EVEX_PMULLD() -> int { return xe_evex_op(0x40, 2, 1, 0, 64) }
fn XW_EVEX_CMPPS() -> int { return xe_evex_op(0xC2, 1, 0, 0, 64) }
// AVX512_VNNI
fn XW_EVEX_DPBUSD() -> int { return xe_evex_op(0x50, 2, 1, 0, 64) }
// AVX512_BF16
fn XW_EVEX_DPBF16PS() -> int { return xe_evex_op(0x52, 2, 2, 0, 64) }
fn XW_EVEX_CVTNE2PS2BF16() -> int { return xe_evex_op(0x72, 2, 3, 0, 64) }
fn XW_EVEX_CVTNEPS2BF16() -> int { return xe_evex_op(0x72, 2, 2, 0, 64) }
// AVX512_FP16
fn XW_EVEX_ADDPH() -> int { return xe_evex_op(0x58, 5, 0, 0, 64) }
fn XW_EVEX_MULPH() -> int { return xe_evex_op(0x59, 5, 0, 0, 64) }
fn XW_EVEX_FMADD231PH() -> int { return xe_evex_op(0xB8, 6, 1, 0, 64) }
