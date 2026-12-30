// Elementary functions of arrays of f32, on NEON: name(x, out, n), out may be x.
//
//   rk_exp_f32 rk_log_f32 rk_sin_f32 rk_cos_f32 rk_tanh_f32 rk_erf_f32 rk_gelu_f32
//   rk_sigmoid_f32 rk_silu_f32 rk_rsqrt_f32      gelu(x) = x * (1 + erf(x / sqrt 2)) / 2,
//                                                silu(x) = x * sigmoid(x)
//   rk_softmax_f32(x, out, n)                    exp(x[i] - max) / sum of them
//
// tests/kernels/test_math.c measures the errors over all 2^32 inputs; docs/kernels.md lists
// them, all are below 2 units in the last place. The matrix unit is no help here: in
// streaming mode an operation on one vector takes as long as sixteen of NEON.
#include "kernels.inc"
#include "kernels_math.inc"
#include "kernels_math_f32_tables.inc"

// ---- exp ------------------------------------------------------------------------------------------
// x = n ln2 + r, exp x = 2^n (1 + p). The shift rounds to an integer and carries the bias of the
// exponent, so its low bits are those of 2^n

// v\x -> r in v\x, 2^n in v4, n in v5
.macro EXP_REDUCE x
    mov v4.16b, v18.16b
    fmla v4.4s, v\x\().4s, v16.s[0]
    fsub v5.4s, v4.4s, v18.4s
    fmls v\x\().4s, v5.4s, v16.s[1]
    fmls v\x\().4s, v5.4s, v16.s[2]
.endm

// r in v\x -> 2^n in v4, r^2 in v5, (exp r - 1 - r) / r^2 in v6
.macro EXP_SERIES x
    shl v4.4s, v4.4s, #23
    fmul v5.4s, v\x\().4s, v\x\().4s
    mov v6.16b, v19.16b
    fmla v6.4s, v\x\().4s, v17.s[0]
    mov v7.16b, v20.16b
    fmla v7.4s, v\x\().4s, v17.s[1]
    fmla v7.4s, v5.4s, v17.s[2]
    fmla v6.4s, v7.4s, v5.4s
.endm

// r in v\x -> p in v\x
.macro EXP_POLYNOMIAL x
    EXP_SERIES \x
    fmla v\x\().4s, v6.4s, v5.4s
.endm

.macro exp_CONSTANTS_f32
    adr x3, Lexp_f32
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldr q20, [x3, #64]
    mov w5, #0x42ae << 1                // 87: exp does not leave the normal numbers
.endm

.macro exp_CORE_f32 x
    EXP_REDUCE \x
    EXP_POLYNOMIAL \x
    fmla v4.4s, v4.4s, v\x\().4s
    mov v\x\().16b, v4.16b
.endm

// exp(v0) * v29 for all numbers: 2^n in two factors, the last one rounds. Leaves exp(v0) in
// v29. Uses v4..v7, v28, v30
LOCAL Lexp_times
    movi v28.4s, #0x42, lsl #24         // 110: beyond it the result is zero or infinite
    movi v30.4s, #0xdc, lsl #16
    orr v28.16b, v28.16b, v30.16b
    fmin v0.4s, v0.4s, v28.4s
    fneg v28.4s, v28.4s
    fmax v0.4s, v0.4s, v28.4s
    EXP_REDUCE 0
    fcvtzs v28.4s, v5.4s
    EXP_POLYNOMIAL 0
    fmov v4.4s, #1.0
    sshr v30.4s, v28.4s, #1
    fadd v0.4s, v0.4s, v4.4s
    sub v28.4s, v28.4s, v30.4s
    shl v30.4s, v30.4s, #23
    shl v28.4s, v28.4s, #23
    add v30.4s, v30.4s, v4.4s           // the bits of 1.0 are the bias
    add v28.4s, v28.4s, v4.4s
    fmul v4.4s, v0.4s, v29.4s
    fmul v29.4s, v0.4s, v30.4s
    fmul v0.4s, v4.4s, v30.4s
    fmul v29.4s, v29.4s, v28.4s
    fmul v0.4s, v0.4s, v28.4s
    ret

LOCAL Lgeneral_exp_f32
    fmov v29.4s, #1.0
    b Lexp_times

MAP exp, f32, 2, ONLY_BELOW_LIMIT

// ---- functions made of exp --------------------------------------------------------------------------
// sigmoid x = 1 / (1 + exp(-x)): as long as 1 + 2^n is exact, the sum is rounded only once.
// silu divides x instead of multiplying the quotient with it

.macro sigmoid_CONSTANTS_f32
    exp_CONSTANTS_f32
    fmov v21.4s, #1.0
    mov w5, #0x4180 << 1                // 16
.endm

.macro SIGMOID x, silu
    mov v22.16b, v\x\().16b
    fneg v\x\().4s, v\x\().4s
    EXP_REDUCE \x
    EXP_POLYNOMIAL \x
    fadd v5.4s, v4.4s, v21.4s
    fmla v5.4s, v4.4s, v\x\().4s
.if \silu
    fdiv v\x\().4s, v22.4s, v5.4s
.else
    fdiv v\x\().4s, v21.4s, v5.4s
.endif
.endm

.macro sigmoid_CORE_f32 x
    SIGMOID \x, 0
.endm
.macro silu_CONSTANTS_f32
    sigmoid_CONSTANTS_f32
.endm
.macro silu_CORE_f32 x
    SIGMOID \x, 1
.endm

// Below -16 the result is e - e^2 with e = exp(x), times x for silu; above 87 it is 1 or x
.macro GENERAL_SIGMOID name, silu
LOCAL Lgeneral_\name\()_f32
    stp x29, x30, [sp, #-48]!
    fmov v26.4s, #-16.0
    movi v28.4s, #0x42, lsl #24         // 87
    movi v30.4s, #0xae, lsl #16
    orr v28.16b, v28.16b, v30.16b
    mov v25.16b, v0.16b
    fmin v0.4s, v0.4s, v28.4s
    fmax v0.4s, v0.4s, v26.4s
    fcmgt v26.4s, v26.4s, v25.4s        // far below
    fcmgt v27.4s, v25.4s, v28.4s        // far above
    SIGMOID 0, \silu
.if \silu
    bit v0.16b, v25.16b, v27.16b
.endif
    stp q0, q26, [sp, #16]
    mov v0.16b, v25.16b
.if \silu
    movi v28.4s, #0xc2, lsl #24         // -128 instead of -infinity as a factor
    movi v30.4s, #0xff, lsl #16
    orr v28.16b, v28.16b, v30.16b
    fmax v29.4s, v25.4s, v28.4s
.else
    fmov v29.4s, #1.0
.endif
    bl Lexp_times
    fmls v0.4s, v0.4s, v29.4s
    ldp q4, q26, [sp, #16]
    bit v4.16b, v0.16b, v26.16b
    mov v0.16b, v4.16b
    ldp x29, x30, [sp], #48
    ret
.endm

GENERAL_SIGMOID sigmoid, 0
GENERAL_SIGMOID silu, 1
MAP sigmoid, f32, 2, ONLY_BELOW_LIMIT
MAP silu, f32, 2, ONLY_BELOW_LIMIT

// ---- log --------------------------------------------------------------------------------------------
// x = 2^k m with m from 2/3 to 4/3, log x = k ln2 + log(1 + r)

.macro log_CONSTANTS_f32
    adr x3, Llog_f32
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    movi v22.4s, #0x3f, lsl #24         // 2/3 = 0x3f2aaaab
    movi v23.4s, #0x2a, lsl #16
    orr v22.16b, v22.16b, v23.16b
    movi v23.4s, #0xaa, lsl #8
    orr v22.16b, v22.16b, v23.16b
    movi v23.4s, #0xab
    orr v22.16b, v22.16b, v23.16b
    movi v23.4s, #0xff, lsl #24         // sign and exponent
    movi v24.4s, #0x80, lsl #16
    orr v23.16b, v23.16b, v24.16b
    fmov v24.4s, #1.0
    movi v31.8h, #0x80
    mov w5, #0x7f00
.endm

// v\x -> r in v\x, k in v5
.macro LOG_REDUCE x
    sub v4.4s, v\x\().4s, v22.4s
    and v4.16b, v4.16b, v23.16b
    sub v\x\().4s, v\x\().4s, v4.4s
    scvtf v5.4s, v4.4s, #23
    fsub v\x\().4s, v\x\().4s, v24.4s
.endm

.macro LOG_POLYNOMIAL x
    fmul v4.4s, v\x\().4s, v\x\().4s
    mov v6.16b, v18.16b
    fmla v6.4s, v\x\().4s, v16.s[2]
    mov v7.16b, v19.16b
    fmla v7.4s, v\x\().4s, v16.s[3]
    mov v25.16b, v20.16b
    fmla v25.4s, v\x\().4s, v17.s[0]
    mov v26.16b, v21.16b
    fmla v26.4s, v\x\().4s, v17.s[1]
    fmla v26.4s, v4.4s, v17.s[2]
    fmul v27.4s, v4.4s, v4.4s
    fmla v6.4s, v7.4s, v4.4s
    fmla v25.4s, v26.4s, v4.4s
    fmla v6.4s, v25.4s, v27.4s
    fmul v4.4s, v4.4s, v6.4s
    fmla v4.4s, v5.4s, v16.s[1]
    fadd v\x\().4s, v\x\().4s, v4.4s
    fmla v\x\().4s, v5.4s, v16.s[0]
.endm

.macro log_CORE_f32 x
    LOG_REDUCE \x
    LOG_POLYNOMIAL \x
.endm

LOCAL Lgeneral_log_f32
    mov v28.16b, v0.16b
    movi v29.4s, #0x80, lsl #16         // smallest normal number
    movi v30.4s, #0x4b, lsl #24         // 2^23
    fcmgt v29.4s, v29.4s, v0.4s
    fmul v30.4s, v0.4s, v30.4s
    bit v0.16b, v30.16b, v29.16b
    LOG_REDUCE 0
    fmov v30.4s, #23.0
    and v30.16b, v30.16b, v29.16b
    fsub v5.4s, v5.4s, v30.4s
    LOG_POLYNOMIAL 0
    movi v29.4s, #0x7f, lsl #24
    movi v30.4s, #0x80, lsl #16
    orr v29.16b, v29.16b, v30.16b       // infinity
    fcmeq v30.4s, v28.4s, v29.4s
    bit v0.16b, v29.16b, v30.16b
    fcmeq v30.4s, v28.4s, #0.0
    fneg v29.4s, v29.4s
    bit v0.16b, v29.16b, v30.16b
    fcmge v30.4s, v28.4s, #0.0          // false for NaN too
    mvn v30.16b, v30.16b
    orr v0.16b, v0.16b, v30.16b         // all bits set are a NaN
    ret

MAP log, f32, 2, ONLY_POSITIVE

// ---- sin, cos ------------------------------------------------------------------------------------------
// x = n pi + r with |r| up to pi/2; the lowest bit of n is the sign. For cos n lies between two
// integers. From 2^18 on r comes from integer arithmetic

.macro sin_CONSTANTS_f32
    adr x3, Lsin_f32
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    movi v22.4s, #0x80, lsl #24
    fmov v23.4s, #0.5
    mov w5, #0x4880 << 1
.endm
.macro cos_CONSTANTS_f32
    sin_CONSTANTS_f32
.endm

// v\x -> r in v\x, n in the low bits of v5
.macro SIN_REDUCE x, half
.if \half
    mov v4.16b, v23.16b
    fmla v4.4s, v\x\().4s, v16.s[0]
    fadd v5.4s, v4.4s, v17.4s
    fsub v4.4s, v5.4s, v17.4s
    fsub v4.4s, v4.4s, v23.4s
.else
    mov v5.16b, v17.16b
    fmla v5.4s, v\x\().4s, v16.s[0]
    fsub v4.4s, v5.4s, v17.4s
.endif
    fmls v\x\().4s, v4.4s, v16.s[1]
    fmls v\x\().4s, v4.4s, v16.s[2]
    fmls v\x\().4s, v4.4s, v16.s[3]
.endm

// sin r = r + r S with S = c0 z + (c1 z^2 + ...), z = r^2. S reaches -0.36, so its error counts:
// it is rounded once, and what z lost is put back. A result above 1 would cost 2 units
.macro SIN_POLYNOMIAL x
    shl v5.4s, v5.4s, #31
    fmul v4.4s, v\x\().4s, v\x\().4s
    mov v7.16b, v4.16b
    fmls v7.4s, v\x\().4s, v\x\().4s
    mov v6.16b, v20.16b
    fmla v6.4s, v4.4s, v21.4s
    mov v24.16b, v19.16b
    fmla v24.4s, v4.4s, v6.4s
    fmul v24.4s, v24.4s, v4.4s
    fmul v24.4s, v24.4s, v4.4s
    fmls v24.4s, v7.4s, v18.4s
    fmla v24.4s, v4.4s, v18.4s
    eor v5.16b, v5.16b, v\x\().16b
    fmla v\x\().4s, v\x\().4s, v24.4s
    bit v\x\().16b, v5.16b, v22.16b     // sin r has the sign of r, also for -0
.endm

.macro sin_CORE_f32 x
    SIN_REDUCE \x, 0
    SIN_POLYNOMIAL \x
.endm
.macro cos_CORE_f32 x
    SIN_REDUCE \x, 1
    SIN_POLYNOMIAL \x
.endm

.macro GENERAL_SIN name, half
LOCAL Lgeneral_\name\()_f32
    sub sp, sp, #48
    str q0, [sp]
    SIN_REDUCE 0, \half
    stp q0, q5, [sp, #16]
    mov x4, #0
1:  ldr w7, [sp, x4]
    ubfx w8, w7, #23, #8
    sub w8, w8, #127 + 18               // finite and from 2^18 on
    cmp w8, #255 - 127 - 18
    b.hs 2f
    // x = m 2^e. Bits of 1/pi that make multiples of 2 are left out: 96 bits from bit e on,
    // times m, are x / pi modulo 2 in fixed point, 2^63 = 1
    add w8, w8, #2                      // place of bit e in the string
    and w9, w7, #0x7fffff
    orr w9, w9, #0x800000
    lsr w10, w8, #3
    and w8, w8, #7
    adr x11, Linverse_pi
    add x11, x11, x10
    ldp x12, x13, [x11]
    rev x12, x12
    rev x13, x13
    lsl x12, x12, x8
    lsr x14, x13, #1
    eor x15, x8, #63
    lsr x14, x14, x15
    orr x12, x12, x14
    lsl x13, x13, x8
    lsr x13, x13, #32
    mul x12, x12, x9
    mul x13, x13, x9
    add x12, x12, x13, lsr #32
    mov x14, #1 << 62
.if \half
    add x12, x12, x14
.endif
    add x13, x12, x14
    lsr x13, x13, #63                   // nearest integer, 0 or 1
    sub x12, x12, x13, lsl #63
    adr x14, Lpi_scaled
    ldr d5, [x14]
    scvtf d4, x12
    fmul d4, d4, d5
    fcvt s4, d4
.if \half == 0
    fneg s5, s4
    cmp w7, #0
    fcsel s4, s5, s4, lt
.endif
    add x14, sp, #16
    str s4, [x14, x4]
    add x14, sp, #32
    str w13, [x14, x4]
2:  add x4, x4, #4
    cmp x4, #16
    b.ne 1b
    ldp q0, q5, [sp, #16]
    add sp, sp, #48
    SIN_POLYNOMIAL 0
    ret
.endm

GENERAL_SIN sin, 0
GENERAL_SIN cos, 1
MAP sin, f32, 2, ONLY_BELOW_LIMIT
MAP cos, f32, 2, ONLY_BELOW_LIMIT

// ---- functions in pieces -------------------------------------------------------------------------------
// Eight pieces, in each a polynomial around an origin where the function is almost exactly an
// f32, so the constant term adds no error. A table instruction picks origin and coefficients
// for four numbers at once: one row of eight for every power. The number of the piece is
// multiplied by 4 in every byte, plus the number of the byte.

.set PIECE_POWERS, 8
.set PIECE_ROW, 32
.set BYTE_NUMBERS, 0x03020100
.set EACH_BYTE_4, 0x04040404
.set TOP_BITS_OF_1, 0x3f800000 >> 22

.macro LOAD_WORD r, value
    mov w4, #(\value) & 0xffff
    movk w4, #((\value) >> 16) & 0xffff, lsl #16
    dup v\r\().4s, w4
.endm

// magnitude in v\t, number of the piece in v24 -> distance from the origin in v\t, table
// index in v\i. v27.s[0] = EACH_BYTE_4, v28 = BYTE_NUMBERS less what the numbers have too much
.macro TO_ORIGIN t, i
    mov v\i\().16b, v28.16b
    mla v\i\().4s, v24.4s, v27.s[0]
    ldp q24, q25, [x3]
    tbl v24.16b, {v24.16b, v25.16b}, v\i\().16b
    fsub v\t\().4s, v\t\().4s, v24.4s
.endm

// v\p = v\p * v\t + coefficient of the row in v24, v25
.macro PIECE_TERM p, t, i
    tbl v26.16b, {v24.16b, v25.16b}, v\i\().16b
    fmla v26.4s, v\p\().4s, v\t\().4s
    mov v\p\().16b, v26.16b
.endm

// The last row for functions whose first piece stands for f(t) - t: the constant term is t there
.macro LAST_TERM p, t, i, first
    tbl v26.16b, {v24.16b, v25.16b}, v\i\().16b
    \first v26, v\t
    fmla v26.4s, v\p\().4s, v\t\().4s
    mov v\p\().16b, v26.16b
.endm
// The constant term is 0 in the first piece only, and elsewhere larger than any t
.macro LARGER_ONE constant, t
    fmax \constant\().4s, \constant\().4s, \t\().4s
.endm
.macro CONSTANT_ONLY constant, t
.endm

// The number of the piece by the top bits of 1 + scale * a, scale = v27.s[1]
.macro PIECE_BY_TOP_BITS t, i
    mov v24.16b, v29.16b
    fmla v24.4s, v\t\().4s, v27.s[1]
    ushr v24.4s, v24.4s, #22
    TO_ORIGIN \t, \i
.endm

// Odd functions that reach 1. x in v\x stays, v30 = largest magnitude
.macro erf_PIECE x, t, i
    fabs v\t\().4s, v\x\().4s
    fmin v\t\().4s, v\t\().4s, v30.4s
    fcvtzu v24.4s, v\t\().4s, #1
    TO_ORIGIN \t, \i
.endm
.macro tanh_PIECE x, t, i
    fabs v\t\().4s, v\x\().4s
    fmin v\t\().4s, v\t\().4s, v30.4s
    PIECE_BY_TOP_BITS \t, \i
.endm

.macro erf_CONSTANTS_f32
    adr x3, Lerf_f32
    LOAD_WORD 27, EACH_BYTE_4
    LOAD_WORD 28, BYTE_NUMBERS
    LOAD_WORD 30, 0x407fffff            // the largest number below 4
    movi v31.4s, #0x80, lsl #24
.endm
.macro tanh_CONSTANTS_f32
    adr x3, Ltanh_f32
    LOAD_WORD 27, EACH_BYTE_4
    LOAD_WORD 24, 0x3fcccccd            // 1.6
    mov v27.s[1], v24.s[0]
    LOAD_WORD 28, BYTE_NUMBERS - TOP_BITS_OF_1 * EACH_BYTE_4
    fmov v29.4s, #1.0
    LOAD_WORD 30, 0x4114cccc            // 9.3: from 9.01 on the result is 1
    movi v31.4s, #0x80, lsl #24
.endm

.macro ODD_FUNCTION name, first
// Four vectors share the loads of the rows
.macro \name\()_CORE_f32
    \name\()_PIECE 0, 4, 16
    \name\()_PIECE 1, 5, 17
    \name\()_PIECE 2, 6, 18
    \name\()_PIECE 3, 7, 19
    ldp q24, q25, [x3, #PIECE_POWERS * PIECE_ROW]
    tbl v20.16b, {v24.16b, v25.16b}, v16.16b
    tbl v21.16b, {v24.16b, v25.16b}, v17.16b
    tbl v22.16b, {v24.16b, v25.16b}, v18.16b
    tbl v23.16b, {v24.16b, v25.16b}, v19.16b
.irp power, 6, 5, 4, 3, 2, 1
    ldp q24, q25, [x3, #(\power + 1) * PIECE_ROW]
    PIECE_TERM 20, 4, 16
    PIECE_TERM 21, 5, 17
    PIECE_TERM 22, 6, 18
    PIECE_TERM 23, 7, 19
.endr
    ldp q24, q25, [x3, #PIECE_ROW]
    LAST_TERM 20, 4, 16, \first
    LAST_TERM 21, 5, 17, \first
    LAST_TERM 22, 6, 18, \first
    LAST_TERM 23, 7, 19, \first
    bif v0.16b, v20.16b, v31.16b
    bif v1.16b, v21.16b, v31.16b
    bif v2.16b, v22.16b, v31.16b
    bif v3.16b, v23.16b, v31.16b
.endm

LOCAL Lgeneral_\name\()_f32
    \name\()_PIECE 0, 4, 16
    ldp q24, q25, [x3, #PIECE_POWERS * PIECE_ROW]
    tbl v20.16b, {v24.16b, v25.16b}, v16.16b
.irp power, 6, 5, 4, 3, 2, 1
    ldp q24, q25, [x3, #(\power + 1) * PIECE_ROW]
    PIECE_TERM 20, 4, 16
.endr
    ldp q24, q25, [x3, #PIECE_ROW]
    LAST_TERM 20, 4, 16, \first
    bif v0.16b, v20.16b, v31.16b
    ret

MAP \name, f32, 2, , 1
.endm

ODD_FUNCTION erf, LARGER_ONE
ODD_FUNCTION tanh, CONSTANT_ONLY

// ---- gelu ------------------------------------------------------------------------------------------------
// max(x, 0) - exp(-a^2 / 2) h(a) / 2 with a = |x|. h(a) = 2 a exp(a^2 / 2) (1 - normal(a)) is
// smooth and goes in pieces. The rounding error of a^2 / 2 is put into the reduced argument of
// exp, the factor 1/2 into the exponent of 2^n

.macro gelu_CONSTANTS_f32
    exp_CONSTANTS_f32
    movi v27.4s, #1
    sub v18.4s, v18.4s, v27.4s          // the bias in the shift: 2^(n - 1)
    adr x3, Lgelu_f32
    LOAD_WORD 27, EACH_BYTE_4
    fmov v28.4s, #1.0
    mov v27.s[1], v28.s[0]
    fmov v28.4s, #0.5
    mov v27.s[2], v28.s[0]
    LOAD_WORD 28, BYTE_NUMBERS - TOP_BITS_OF_1 * EACH_BYTE_4
    fmov v29.4s, #1.0
    mov w5, #0x4150 << 1                // 13: 2^n does not leave the normal numbers
.endm

// x in v\x -> h in v21
.macro GELU_SMOOTH x
    fabs v22.4s, v\x\().4s
    PIECE_BY_TOP_BITS 22, 23
    ldp q24, q25, [x3, #PIECE_POWERS * PIECE_ROW]
    tbl v21.16b, {v24.16b, v25.16b}, v23.16b
.irp power, 6, 5, 4, 3, 2, 1
    ldp q24, q25, [x3, #(\power + 1) * PIECE_ROW]
    PIECE_TERM 21, 22, 23
.endr
    // in the first piece the distance t is a itself, and the constant term as well
    ldp q24, q25, [x3, #PIECE_ROW]
    tbl v26.16b, {v24.16b, v25.16b}, v23.16b
    fcmeq v24.4s, v26.4s, #0.0
    bit v26.16b, v22.16b, v24.16b
    fmla v26.4s, v21.4s, v22.4s
    mov v21.16b, v26.16b
.endm

// -> reduced argument of exp(-a^2 / 2) in v22, 2^n in v4, n in v5
.macro GELU_ARGUMENT x
    movi v22.2d, #0
    fmul v4.4s, v\x\().4s, v27.s[2]
    fmls v22.4s, v4.4s, v\x\().4s        // -a^2 / 2, rounded
    mov v24.16b, v22.16b
    fmla v24.4s, v4.4s, v\x\().4s        // and what that lost
    EXP_REDUCE 22
    fsub v22.4s, v22.4s, v24.4s
.endm

// -> h (1 + p) in v21; the result is max(x, 0) - 2^n v21, in v5
.macro GELU_RESULT x
    EXP_POLYNOMIAL 22
    fmla v21.4s, v21.4s, v22.4s
    movi v5.2d, #0
    fmax v5.4s, v5.4s, v\x\().4s
    fmls v5.4s, v4.4s, v21.4s
.endm

.macro gelu_CORE_f32 x
    GELU_SMOOTH \x
    GELU_ARGUMENT \x
    GELU_RESULT \x
    mov v\x\().16b, v5.16b
.endm

// From 13 on the result is x, below -13 the exponent of 2^n does not fit: two factors
LOCAL Lgeneral_gelu_f32
    str q0, [sp, #-16]!
    fmov v26.4s, #14.5                  // the result is -0 below -14.5
    fmin v0.4s, v0.4s, v26.4s
    fneg v26.4s, v26.4s
    fmax v0.4s, v0.4s, v26.4s
    GELU_SMOOTH 0
    GELU_ARGUMENT 0
    fcvtzs v23.4s, v5.4s
    movi v26.4s, #1
    sub v23.4s, v23.4s, v26.4s          // n - 1
    GELU_RESULT 0
    sshr v4.4s, v23.4s, #1
    sub v23.4s, v23.4s, v4.4s
    shl v4.4s, v4.4s, #23
    shl v23.4s, v23.4s, #23
    add v4.4s, v4.4s, v29.4s            // the bits of 1.0 are the bias
    add v23.4s, v23.4s, v29.4s
    fmul v4.4s, v21.4s, v4.4s
    fmul v4.4s, v4.4s, v23.4s
    fneg v4.4s, v4.4s
    ldr q0, [sp], #16
    fmov v6.4s, #13.0
    facge v6.4s, v0.4s, v6.4s
    fcmgt v7.4s, v0.4s, #0.0
    bit v4.16b, v0.16b, v7.16b
    bit v5.16b, v4.16b, v6.16b
    mov v0.16b, v5.16b
    ret

MAP gelu, f32, 2, ONLY_BELOW_LIMIT

// ---- 1 / sqrt x --------------------------------------------------------------------------------------------
// Two Newton steps from the estimate of 8 bits, the last one with an exact residual. That
// takes fewer slots than fsqrt and fdiv and errs less. The estimates for 0, infinity and NaN
// are the results, the steps turn those into NaN.

.macro rsqrt_CONSTANTS_f32
    fmov v16.4s, #1.0
    fmov v17.4s, #0.5
.endm

// x in v\x, estimate in v\e -> v\x
.macro RSQRT_STEPS x, e
    fmul v20.4s, v\x\().4s, v\e\().4s
    frsqrts v20.4s, v20.4s, v\e\().4s
    fmul v20.4s, v\e\().4s, v20.4s
    fmul v21.4s, v\x\().4s, v20.4s
    mov v22.16b, v16.16b
    fmls v22.4s, v21.4s, v20.4s         // 1 - x y^2
    fmul v21.4s, v20.4s, v17.4s
    fmla v20.4s, v21.4s, v22.4s
    fcmeq v\x\().4s, v20.4s, v20.4s
    bsl v\x\().16b, v20.16b, v\e\().16b
.endm

// The estimates together: spread out, each of them keeps other work from its unit
.macro rsqrt_CORE_f32
    frsqrte v4.4s, v0.4s
    frsqrte v5.4s, v1.4s
    frsqrte v6.4s, v2.4s
    frsqrte v7.4s, v3.4s
    RSQRT_STEPS 0, 4
    RSQRT_STEPS 1, 5
    RSQRT_STEPS 2, 6
    RSQRT_STEPS 3, 7
.endm

LOCAL Lgeneral_rsqrt_f32
    frsqrte v4.4s, v0.4s
    RSQRT_STEPS 0, 4
    ret

MAP rsqrt, f32, 2, , 1

// ---- softmax --------------------------------------------------------------------------------------------------
// out = exp(x - max) divided by the sum of these. The terms are stored times 2^64, which keeps
// the smallest among the normal numbers and goes away in the division.
//
// The error stays below 2 units because every term is rounded once: what x - max and 1 + r lose
// is put back before. What the last rounding loses still goes into the sum, and the sum is
// taken in f64, as the errors of many additions of f32 would be larger than all the rest.

.set SOFTMAX_SCALE, 64

// x in v\x -> term in v\x. v18 = shift, v21 = max, v22 = max - 110, v23 = 1; the sums are
// v27 (small parts), v\low and v\high
.macro SOFTMAX_TERM x, low, high
    fmax v\x\().4s, v\x\().4s, v22.4s    // farther below max is 0
    fsub v24.4s, v\x\().4s, v21.4s
    fsub v25.4s, v24.4s, v\x\().4s
    fsub v26.4s, v24.4s, v25.4s
    fadd v25.4s, v25.4s, v21.4s
    fsub v26.4s, v\x\().4s, v26.4s
    fsub v26.4s, v26.4s, v25.4s         // x - max - the rounded difference
    mov v4.16b, v18.16b
    fmla v4.4s, v24.4s, v16.s[0]
    fsub v5.4s, v4.4s, v18.4s
    fmls v24.4s, v5.4s, v16.s[1]        // large part of r, exact
    fmls v26.4s, v5.4s, v16.s[2]        // small part
    fadd v25.4s, v24.4s, v26.4s
    EXP_SERIES 25
    fmla v26.4s, v6.4s, v5.4s
    fadd v5.4s, v23.4s, v24.4s          // 1 + large part
    fsub v6.4s, v5.4s, v23.4s
    fsub v6.4s, v24.4s, v6.4s           // what that lost
    fadd v6.4s, v6.4s, v26.4s
    fadd v\x\().4s, v5.4s, v6.4s
    fsub v5.4s, v\x\().4s, v5.4s
    fsub v5.4s, v6.4s, v5.4s
    fmla v27.4s, v5.4s, v4.4s
    fmul v\x\().4s, v\x\().4s, v4.4s
    fcvtl v24.2d, v\x\().2s
    fcvtl2 v25.2d, v\x\().4s
    fadd v\low\().2d, v\low\().2d, v24.2d
    fadd v\high\().2d, v\high\().2d, v25.2d
.endm

// times 1 / sum in two parts, rounded once
.macro SOFTMAX_SHARE x, out
    fmul v\out\().4s, v\x\().4s, v5.s[0]
    fmla v\out\().4s, v\x\().4s, v4.s[0]
.endm

FUNC rk_softmax_f32
    cmp x2, #1
    b.lt 9f
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x1, x2
    bl _rk_max_f32
    // From 2^20 on the differences that matter are exact: take them first. An infinite max
    // makes everything NaN here
    movi v1.2s, #0x49, lsl #24
    movi v2.2s, #0x80, lsl #16
    orr v1.8b, v1.8b, v2.8b
    facgt s1, s1, s0
    fmov w4, s1
    cbnz w4, 2f
    mov x0, x19
    mov x1, x20
    mov x2, x21
1:  ldr s1, [x0], #4
    fsub s1, s1, s0
    str s1, [x1], #4
    subs x2, x2, #1
    b.ne 1b
    mov x19, x20
    movi v0.2d, #0
2:  dup v21.4s, v0.s[0]
    movi v22.4s, #0x42, lsl #24
    movi v23.4s, #0xdc, lsl #16
    orr v22.16b, v22.16b, v23.16b       // 110
    fsub v22.4s, v21.4s, v22.4s
    exp_CONSTANTS_f32
    movi v23.4s, #SOFTMAX_SCALE
    add v18.4s, v18.4s, v23.4s          // the shift carries the bias 127 + 64: its unit is 1
    fmov v23.4s, #1.0
.irp r, 27, 28, 29, 30, 31
    movi v\r\().2d, #0
.endr
    mov x0, x19
    mov x1, x20
    subs x2, x21, #8
    b.lt 4f
3:  ldp q0, q1, [x0], #32
    SOFTMAX_TERM 0, 28, 29
    SOFTMAX_TERM 1, 30, 31
    stp q0, q1, [x1], #32
    subs x2, x2, #8
    b.ge 3b
4:  adds x2, x2, #8
    b.eq 6f
    movi v2.4s, #0xff, lsl #24
    movi v3.4s, #0x80, lsl #16
    orr v2.16b, v2.16b, v3.16b          // -infinity: too small to change the sums
5:  mov v0.16b, v2.16b
    ld1 {v0.s}[0], [x0], #4
    SOFTMAX_TERM 0, 28, 29
    str s0, [x1], #4
    subs x2, x2, #1
    b.ne 5b
6:  fcvtl v24.2d, v27.2s
    fcvtl2 v25.2d, v27.4s
    fadd v28.2d, v28.2d, v30.2d
    fadd v29.2d, v29.2d, v31.2d
    fadd v24.2d, v24.2d, v25.2d
    fadd v28.2d, v28.2d, v29.2d
    fadd v28.2d, v28.2d, v24.2d
    faddp d28, v28.2d
    fmov d5, #1.0
    fdiv d5, d5, d28
    fcvt s4, d5
    fcvt d6, s4
    fsub d5, d5, d6
    fcvt s5, d5
    mov x0, x20
    subs x2, x21, #16
    b.lt 72f
71: ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    SOFTMAX_SHARE 0, 24
    SOFTMAX_SHARE 1, 25
    SOFTMAX_SHARE 2, 26
    SOFTMAX_SHARE 3, 27
    stp q24, q25, [x0]
    stp q26, q27, [x0, #32]
    add x0, x0, #64
    subs x2, x2, #16
    b.ge 71b
72: adds x2, x2, #16
    b.eq 8f
73: ldr s0, [x0]
    SOFTMAX_SHARE 0, 24
    str s24, [x0], #4
    subs x2, x2, #1
    b.ne 73b
8:  ldp x19, x20, [sp, #16]
    ldr x21, [sp, #32]
    ldp x29, x30, [sp], #48
9:  ret

// ---- fused exp(x[i] - top) with 32-lane sum (softmax hot loop) ---------------------------------------
// rk_exp_sub_lanes_f32(x: Ptr<f32>, out: Ptr<f32>, n: int, top: f32, lanes: Ptr<f32>[32])
// Computes out[i] = exp(x[i] - top) and lanes[i & 31] += out[i] for multiples of 32 elements.
.macro EXP4_POLY r, r2, s2, t0, t1
    mov v\t0\().16b, v19.16b
    fmla v\t0\().4s, v\r\().4s, v17.s[0]
    mov v\t1\().16b, v20.16b
    fmla v\t1\().4s, v\r\().4s, v17.s[1]
    fmla v\t1\().4s, v\r2\().4s, v17.s[2]
    fmla v\t0\().4s, v\t1\().4s, v\r2\().4s
    fmla v\r\().4s, v\t0\().4s, v\r2\().4s
    fadd v\r\().4s, v\r\().4s, v23.4s
    fmul v\r\().4s, v\r\().4s, v\s2\().4s
.endm

.macro EXP4_STEP acc0, acc1, acc2, acc3
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    add x0, x0, #64
    fsub v0.4s, v0.4s, v21.4s
    fsub v1.4s, v1.4s, v21.4s
    fsub v2.4s, v2.4s, v21.4s
    fsub v3.4s, v3.4s, v21.4s
    fmax v0.4s, v0.4s, v22.4s
    fmax v1.4s, v1.4s, v22.4s
    fmax v2.4s, v2.4s, v22.4s
    fmax v3.4s, v3.4s, v22.4s
    fmin v0.4s, v0.4s, v15.4s
    fmin v1.4s, v1.4s, v15.4s
    fmin v2.4s, v2.4s, v15.4s
    fmin v3.4s, v3.4s, v15.4s
    mov v4.16b, v18.16b
    mov v5.16b, v18.16b
    mov v6.16b, v18.16b
    mov v7.16b, v18.16b
    fmla v4.4s, v0.4s, v16.s[0]
    fmla v5.4s, v1.4s, v16.s[0]
    fmla v6.4s, v2.4s, v16.s[0]
    fmla v7.4s, v3.4s, v16.s[0]
    fsub v8.4s, v4.4s, v18.4s
    fsub v9.4s, v5.4s, v18.4s
    fsub v10.4s, v6.4s, v18.4s
    fsub v11.4s, v7.4s, v18.4s
    fmls v0.4s, v8.4s, v16.s[1]
    fmls v1.4s, v9.4s, v16.s[1]
    fmls v2.4s, v10.4s, v16.s[1]
    fmls v3.4s, v11.4s, v16.s[1]
    fmls v0.4s, v8.4s, v16.s[2]
    fmls v1.4s, v9.4s, v16.s[2]
    fmls v2.4s, v10.4s, v16.s[2]
    fmls v3.4s, v11.4s, v16.s[2]
    shl v4.4s, v4.4s, #23
    shl v5.4s, v5.4s, #23
    shl v6.4s, v6.4s, #23
    shl v7.4s, v7.4s, #23
    fmul v8.4s, v0.4s, v0.4s
    fmul v9.4s, v1.4s, v1.4s
    fmul v10.4s, v2.4s, v2.4s
    fmul v11.4s, v3.4s, v3.4s
    EXP4_POLY 0, 8, 4, 12, 13
    EXP4_POLY 1, 9, 5, 12, 14
    EXP4_POLY 2, 10, 6, 12, 13
    EXP4_POLY 3, 11, 7, 12, 14
    stp q0, q1, [x1]
    stp q2, q3, [x1, #32]
    add x1, x1, #64
    fadd v\acc0\().4s, v\acc0\().4s, v0.4s
    fadd v\acc1\().4s, v\acc1\().4s, v1.4s
    fadd v\acc2\().4s, v\acc2\().4s, v2.4s
    fadd v\acc3\().4s, v\acc3\().4s, v3.4s
.endm

FUNC rk_exp_sub_lanes_f32
    cmp x2, #32
    b.lt 9f
    SAVE_D8_D15
    dup v21.4s, v0.s[0]
    adr x4, Lexp_f32
    ldp q16, q17, [x4]
    ldp q18, q19, [x4, #32]
    ldr q20, [x4, #64]
    movz w4, #0x0f34
    movk w4, #0xc2b0, lsl #16           // -88.02969f (n = -127 -> 0.0)
    dup v22.4s, w4
    movz w4, #0x7218
    movk w4, #0x42b1, lsl #16           // +88.72284f (n = +128 -> +Inf)
    dup v15.4s, w4
    fmov v23.4s, #1.0
    ldp q24, q25, [x3]
    ldp q26, q27, [x3, #32]
    ldp q28, q29, [x3, #64]
    ldp q30, q31, [x3, #96]
    subs x2, x2, #32
1:  EXP4_STEP 24, 25, 26, 27
    EXP4_STEP 28, 29, 30, 31
    subs x2, x2, #32
    b.ge 1b
    stp q24, q25, [x3]
    stp q26, q27, [x3, #32]
    stp q28, q29, [x3, #64]
    stp q30, q31, [x3, #96]
    RESTORE_D8_D15
9:  ret
