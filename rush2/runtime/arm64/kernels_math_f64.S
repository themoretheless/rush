// Elementary functions of arrays of f64, on NEON: name(x, out, n), out may be x.
//
//   rk_exp_f64 rk_log_f64 rk_sin_f64 rk_cos_f64
//   rk_pow_f64(x, y, out, n)                     x[i] to the power y[i], as pow of C
//   rk_powr_f64(x, out, n, y)                    one exponent for all
//
// The errors are below 1 unit in the last place; tests/kernels/test_math_f64.c measures them
// against sums of two f64, docs/kernels.md lists them. Only pow reads a table that depends on
// the numbers. See kernels_math.inc for the loops.
#include "kernels.inc"
#include "kernels_math.inc"
#include "kernels_math_f64_tables.inc"

// ---- exp ------------------------------------------------------------------------------------------
// x = n ln2 + r. r is kept as r1 - (a small part), so that adding r1 to the rest of the series
// rounds only once before 2^n (1 + p)

// v\x -> r1 in v\x, bits of 2^n in v4, n in v5; the small part is n times v17.d[0]
.macro EXP_REDUCE x
    mov v4.16b, v20.16b
    fmla v4.2d, v\x\().2d, v16.d[0]
    fsub v5.2d, v4.2d, v20.2d
    fmls v\x\().2d, v5.2d, v16.d[1]     // exact
.endm

// r1 in v\x, small part in v6 -> p in v\x, 2^n in v4; keeps v5
.macro EXP_SERIES x
    fsub v7.2d, v\x\().2d, v6.2d
    shl v4.2d, v4.2d, #52
    fmul v26.2d, v7.2d, v7.2d
    mov v27.16b, v21.16b
    fmla v27.2d, v7.2d, v17.d[1]
    mov v28.16b, v22.16b
    fmla v28.2d, v7.2d, v18.d[0]
    mov v29.16b, v23.16b
    fmla v29.2d, v7.2d, v18.d[1]
    mov v30.16b, v24.16b
    fmla v30.2d, v7.2d, v19.d[0]
    mov v31.16b, v25.16b
    fmla v31.2d, v7.2d, v19.d[1]
    fmul v7.2d, v26.2d, v26.2d
    fmla v27.2d, v28.2d, v26.2d
    fmla v29.2d, v30.2d, v26.2d
    fmla v29.2d, v31.2d, v7.2d
    fmla v27.2d, v29.2d, v7.2d
    fmls v6.2d, v27.2d, v26.2d
    fsub v\x\().2d, v\x\().2d, v6.2d
.endm

.macro exp_CONSTANTS_f64
    adr x3, Lexp_f64
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    ldp q22, q23, [x3, #96]
    ldp q24, q25, [x3, #128]
    mov w5, #0x4086 << 1                // 704: exp does not leave the normal numbers
.endm

.macro exp_CORE_f64 x
    EXP_REDUCE \x
    fmul v6.2d, v5.2d, v17.d[0]
    EXP_SERIES \x
    fmla v4.2d, v4.2d, v\x\().2d
    mov v\x\().16b, v4.16b
.endm

// 1 + p in v0, n in v5 -> v0 2^n for all n from -1100 to 1100: two factors, the last one rounds
.macro TIMES_POWER_OF_2
    fcvtzs v5.2d, v5.2d
    fmov v4.2d, #1.0
    sshr v6.2d, v5.2d, #1
    sub v5.2d, v5.2d, v6.2d
    shl v6.2d, v6.2d, #52
    shl v5.2d, v5.2d, #52
    add v6.2d, v6.2d, v4.2d             // the bits of 1.0 are the bias
    add v5.2d, v5.2d, v4.2d
    fmul v0.2d, v0.2d, v6.2d
    fmul v0.2d, v0.2d, v5.2d
.endm

// Beyond 750 the result is zero or infinite
.macro CLAMP_EXPONENT x
    mov x4, #0x4087 << 48
    movk x4, #0x7000, lsl #32
    dup v7.2d, x4
    fmin v\x\().2d, v\x\().2d, v7.2d
    fneg v7.2d, v7.2d
    fmax v\x\().2d, v\x\().2d, v7.2d
.endm

LOCAL Lgeneral_exp_f64
    CLAMP_EXPONENT 0
    EXP_REDUCE 0
    fmul v6.2d, v5.2d, v17.d[0]
    EXP_SERIES 0
    fmov v4.2d, #1.0
    fadd v0.2d, v0.2d, v4.2d
    TIMES_POWER_OF_2
    ret

MAP exp, f64, 3, ONLY_BELOW_LIMIT

// ---- log --------------------------------------------------------------------------------------------
// x = 2^k (1 + f) with 1 + f from sqrt(1/2) to sqrt(2), s = f / (2 + f):
// log(1 + f) = 2 s + s^3 Q(s^2) = f - s (f - s^2 Q), as 2 s = f - s f

.macro log_CONSTANTS_f64
    adr x3, Llog_f64
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    ldr q22, [x3, #96]
    mov x4, #0xfff0 << 48               // sign and exponent
    dup v23.2d, x4
    fmov v24.2d, #1.0
    fmov v25.2d, #2.0
    movi v31.8h, #0x10
    mov w5, #0x7fe0
.endm

// v\x -> f in v\x, k in v5
.macro LOG_REDUCE x
    sub v4.2d, v\x\().2d, v22.2d
    and v4.16b, v4.16b, v23.16b
    sub v\x\().2d, v\x\().2d, v4.2d
    scvtf v5.2d, v4.2d, #52
    fsub v\x\().2d, v\x\().2d, v24.2d
.endm

.macro LOG_SERIES x
    fadd v6.2d, v\x\().2d, v25.2d
    fdiv v6.2d, v\x\().2d, v6.2d        // s
    fmul v7.2d, v6.2d, v6.2d
    fmul v26.2d, v7.2d, v7.2d
    mov v27.16b, v19.16b
    fmla v27.2d, v7.2d, v17.d[0]
    mov v28.16b, v20.16b
    fmla v28.2d, v7.2d, v17.d[1]
    mov v29.16b, v21.16b
    fmla v29.2d, v7.2d, v18.d[0]
    fmla v29.2d, v26.2d, v18.d[1]
    fmla v28.2d, v29.2d, v26.2d
    fmla v27.2d, v28.2d, v26.2d         // Q
    mov v4.16b, v\x\().16b
    fmls v4.2d, v7.2d, v27.2d
    fmul v30.2d, v5.2d, v16.d[1]
    fmls v30.2d, v6.2d, v4.2d           // small part of k ln2 - s (f - s^2 Q)
    fadd v\x\().2d, v\x\().2d, v30.2d
    fmla v\x\().2d, v5.2d, v16.d[0]
.endm

.macro log_CORE_f64 x
    LOG_REDUCE \x
    LOG_SERIES \x
.endm

LOCAL Lgeneral_log_f64
    str q0, [sp, #-16]!
    mov x4, #0x0010 << 48               // smallest normal number
    dup v26.2d, x4
    mov x4, #0x4350 << 48               // 2^54
    dup v27.2d, x4
    fcmgt v26.2d, v26.2d, v0.2d
    fmul v27.2d, v0.2d, v27.2d
    bit v0.16b, v27.16b, v26.16b
    LOG_REDUCE 0
    mov x4, #0x404b << 48               // 54
    dup v27.2d, x4
    and v27.16b, v27.16b, v26.16b
    fsub v5.2d, v5.2d, v27.2d
    LOG_SERIES 0
    ldr q28, [sp], #16
    mov x4, #0x7ff0 << 48
    dup v29.2d, x4                      // infinity
    fcmeq v30.2d, v28.2d, v29.2d
    bit v0.16b, v29.16b, v30.16b
    fcmeq v30.2d, v28.2d, #0.0
    fneg v29.2d, v29.2d
    bit v0.16b, v29.16b, v30.16b
    fcmge v30.2d, v28.2d, #0.0          // false for NaN too
    mvn v30.16b, v30.16b
    orr v0.16b, v0.16b, v30.16b         // all bits set are a NaN
    ret

MAP log, f64, 3, ONLY_POSITIVE

// ---- sin, cos ------------------------------------------------------------------------------------------
// x = n pi/2 + r. n modulo 4 tells the sign and which of sin r and cos r it is. Both use the
// series of the sine: cos r = 1 - 2 sin^2(r/2). For cos n is one larger. r has two parts, large
// and small. From 2^20 on it comes from integer arithmetic

.set SIN_C4, 112                        // place of the last coefficient, read from memory

.macro sin_CONSTANTS_f64
    adr x3, Lsin_f64
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    ldr q22, [x3, #96]
    mov x4, #1
    dup v23.2d, x4
    fmov v24.2d, #1.0
    fmov v25.2d, #0.5
    shl v31.2d, v23.2d, #63
    mov w5, #0x4130 << 1
.endm
.macro cos_CONSTANTS_f64
    sin_CONSTANTS_f64
    add v20.2d, v20.2d, v23.2d
.endm

// v\x -> r in v6 and v7, n in the low bits of v4
.macro SIN_REDUCE x
    mov v4.16b, v20.16b
    fmla v4.2d, v\x\().2d, v16.d[0]
    fsub v5.2d, v4.2d, v20.2d
    fmls v\x\().2d, v5.2d, v16.d[1]     // exact
    mov v6.16b, v\x\().16b
    fmls v6.2d, v5.2d, v17.d[0]
    fsub v7.2d, v\x\().2d, v6.2d
    fmls v7.2d, v5.2d, v17.d[0]         // what the subtraction lost
    fmls v7.2d, v5.2d, v17.d[1]
.endm

.macro SIN_SERIES x
    cmtst v26.2d, v4.2d, v23.2d         // where the cosine is wanted
    mov v27.16b, v26.16b
    bsl v27.16b, v25.16b, v24.16b
    fmul v6.2d, v6.2d, v27.2d           // u = r or r/2
    fmul v7.2d, v7.2d, v27.2d
    fmul v27.2d, v6.2d, v6.2d
    fmul v28.2d, v27.2d, v27.2d
    mov v29.16b, v21.16b
    fmla v29.2d, v27.2d, v18.d[0]
    mov v30.16b, v22.16b
    fmla v30.2d, v27.2d, v18.d[1]
    ldr q5, [x3, #SIN_C4]
    fmla v5.2d, v27.2d, v19.d[0]
    fmla v30.2d, v5.2d, v28.2d
    fmla v29.2d, v30.2d, v28.2d
    fmul v27.2d, v27.2d, v6.2d
    fmla v7.2d, v27.2d, v29.2d
    fadd v7.2d, v6.2d, v7.2d            // sin u
    fadd v27.2d, v7.2d, v7.2d
    mov v\x\().16b, v24.16b
    fmls v\x\().2d, v27.2d, v7.2d       // 1 - 2 sin^2 u
    bif v\x\().16b, v7.16b, v26.16b
    shl v4.2d, v4.2d, #62
    bic v6.16b, v6.16b, v26.16b         // sin r has the sign of r, also for -0
    eor v4.16b, v4.16b, v6.16b
    bit v\x\().16b, v4.16b, v31.16b
.endm

.macro sin_CORE_f64 x
    SIN_REDUCE \x
    SIN_SERIES \x
.endm
.macro cos_CORE_f64 x
    SIN_REDUCE \x
    SIN_SERIES \x
.endm

// d0 = finite number from 2^20 on, x7 = its bits, w8 = its exponent less that of 2^20
// -> d6, d7 = r, x6 = n for |x|. Uses x8..x17, d26..d30
LOCAL Lreduce_f64
    // |x| = m 2^e. The bits of 2/pi that make multiples of 4 are left out: 192 bits from bit
    // e - 1 on, times m, are |x| 2/pi modulo 4 in fixed point, 2^190 = 1
    add w8, w8, #30                     // place of that bit in the string
    lsr w10, w8, #3
    and w8, w8, #7
    adr x11, Ltwo_over_pi
    add x11, x11, x10
    ldp x12, x13, [x11]
    ldr x14, [x11, #16]
    rev x12, x12
    rev x13, x13
    rev x14, x14
    eor x15, x8, #63
    lsl x12, x12, x8
    lsr x16, x13, #1
    lsr x16, x16, x15
    orr x12, x12, x16
    lsl x13, x13, x8
    lsr x16, x14, #1
    lsr x16, x16, x15
    orr x13, x13, x16
    lsl x14, x14, x8
    and x9, x7, #0xfffffffffffff
    orr x9, x9, #0x10000000000000
    umulh x15, x9, x14
    mul x16, x9, x13
    umulh x17, x9, x13
    mul x12, x9, x12
    adds x13, x16, x15                  // x12:x13 = the first 128 bits
    adc x12, x12, x17
    mov x15, #1 << 61
    add x6, x12, x15
    lsr x6, x6, #62                     // nearest integer
    sub x12, x12, x6, lsl #62
    asr x17, x12, #63
    eor x12, x12, x17
    eor x13, x13, x17
    subs x13, x13, x17
    sbc x12, x12, x17
    // The first 64 bits that count, as two numbers; doubles come as near as 2^-62 to n pi/2
    mov x8, #0
    cbnz x12, 1f
    mov x12, x13
    mov x13, #0
    mov x8, #64
1:  clz x9, x12
    add x8, x8, x9
    eor x10, x9, #63
    lsl x12, x12, x9
    lsr x13, x13, #1
    lsr x13, x13, x10
    orr x12, x12, x13
    lsr x13, x12, #11
    and x12, x12, #0x7ff
    ucvtf d26, x13, #53
    ucvtf d27, x12, #64
    adr x11, Lhalf_pi
    ldp d28, d29, [x11]
    fmul d6, d26, d28
    fnmsub d7, d26, d28, d6
    fmadd d7, d26, d29, d7
    fmadd d7, d27, d28, d7
    fadd d26, d6, d7                    // the small part at most half a unit of the large one
    fsub d6, d6, d26
    fadd d7, d6, d7
    fmov d6, d26
    mov x9, #1025                       // times 2^(2 - zeros), with the sign
    sub x9, x9, x8
    lsl x9, x9, #52
    bfi x9, x17, #63, #1
    fmov d30, x9
    fmul d6, d6, d30
    fmul d7, d7, d30
    ret

.macro GENERAL_SIN name, cosine
LOCAL Lgeneral_\name\()_f64
    stp x29, x30, [sp, #-80]!
    str q0, [sp, #16]
    SIN_REDUCE 0
    stp q6, q7, [sp, #32]
    str q4, [sp, #64]
    mov x4, #16
1:  ldr x7, [sp, x4]
    ubfx x8, x7, #52, #11
    sub w8, w8, #1023 + 20              // finite and from 2^20 on
    cmp w8, #2047 - 1023 - 20
    b.hs 2f
    bl Lreduce_f64
.if \cosine
    add x6, x6, #1
.else
    lsr x7, x7, #63                     // sin(-x) = sin(x + pi)
    add x6, x6, x7, lsl #1
.endif
    add x9, sp, x4
    str d6, [x9, #16]
    str d7, [x9, #32]
    str x6, [x9, #48]
2:  add x4, x4, #8
    cmp x4, #32
    b.ne 1b
    ldp q6, q7, [sp, #32]
    ldr q4, [sp, #64]
    SIN_SERIES 0
    ldp x29, x30, [sp], #80
    ret
.endm

GENERAL_SIN sin, 0
GENERAL_SIN cos, 1
MAP sin, f64, 3, ONLY_BELOW_LIMIT
MAP cos, f64, 3, ONLY_BELOW_LIMIT

// ---- pow ------------------------------------------------------------------------------------------------
// exp(y log x) with log x in two parts, good to 2^-68. x = 2^k m; q from the table is near 1/m
// and has 8 bits, so r = m q - 1 is exact and log x = k ln2 - log q + log(1 + r).
//
// x0 = x, x1 = y, x2 = out, x9 = n, x10 = constants, x11 = table, x12 = step of y in bytes;
// v16..v25 = constants of exp. Frame: 64 bytes for the small parts, 64 for a constant y

.set POW_COEFFICIENTS, 16               // places behind x10
.set POW_C0, 48
.set POW_C2, 64
.set POW_C4, 80
.set POW_START, 96
.set POW_EXPONENT, 112
.set POW_MINUS_1, 128
.set POW_FRAME, 144
.set POW_SMALL, 16
.set POW_Y, 80

// x in v\x, y in memory at \y -> large part of y log x in v\x, small part, negated, in v5.
// With \scaled, v3 = what is to be subtracted from k
.macro POW_LOG x, scaled, y:vararg
    ldr q4, [x10, #POW_START]
    ldr q5, [x10, #POW_EXPONENT]
    sub v4.2d, v\x\().2d, v4.2d
    and v5.16b, v4.16b, v5.16b
    sub v\x\().2d, v\x\().2d, v5.2d     // m
    scvtf v5.2d, v5.2d, #52             // k
.if \scaled
    fsub v5.2d, v5.2d, v3.2d
.endif
    fmov x6, d4
    mov x7, v4.d[1]
    ubfx x6, x6, #45, #7
    ubfx x7, x7, #45, #7
    add x6, x11, x6, lsl #5
    add x7, x11, x7, lsl #5
    ldp q26, q27, [x6]
    ldp q28, q29, [x7]
    zip1 v4.2d, v26.2d, v28.2d          // q
    zip2 v29.2d, v26.2d, v28.2d         // - log q, large part
    ldr q28, [x7, #16]
    zip1 v30.2d, v27.2d, v28.2d         // and small part
    ldp q7, q26, [x10]
    ldr q6, [x10, #POW_MINUS_1]
    fmla v6.2d, v\x\().2d, v4.2d        // r
    fmla v29.2d, v5.2d, v7.d[0]         // t = k ln2 - log q, exact
    fmla v30.2d, v5.2d, v7.d[1]
    ldr q7, [x10, #POW_COEFFICIENTS + 16]
    fadd v31.2d, v29.2d, v6.2d
    fsub v29.2d, v29.2d, v31.2d
    fadd v29.2d, v29.2d, v6.2d          // what t + r lost
    fadd v30.2d, v30.2d, v29.2d
    fmul v4.2d, v6.2d, v7.d[1]
    fmul v27.2d, v6.2d, v4.2d           // - r^2 / 2
    fadd v28.2d, v31.2d, v27.2d         // large part of the logarithm
    fsub v31.2d, v31.2d, v28.2d
    fadd v31.2d, v31.2d, v27.2d         // what this sum lost
    mov v29.16b, v27.16b
    fmls v29.2d, v4.2d, v6.2d           // and what the square lost, negated
    fsub v30.2d, v30.2d, v29.2d
    fadd v30.2d, v30.2d, v31.2d
    ldr q29, [x10, #POW_C0]
    fmla v29.2d, v6.2d, v26.d[0]
    ldr q31, [x10, #POW_C2]
    fmla v31.2d, v6.2d, v26.d[1]
    ldr q5, [x10, #POW_C4]
    fmla v5.2d, v6.2d, v7.d[0]
    fmla v31.2d, v5.2d, v27.2d
    fmla v29.2d, v31.2d, v27.2d
    fmul v6.2d, v6.2d, v27.2d
    fmla v30.2d, v6.2d, v29.2d
    fadd v29.2d, v28.2d, v30.2d
    fsub v28.2d, v28.2d, v29.2d
    fadd v28.2d, v28.2d, v30.2d         // log x = v29 + v28
    ldr q4, \y
    fmul v\x\().2d, v4.2d, v29.2d
    mov v5.16b, v\x\().16b
    fmls v5.2d, v4.2d, v29.2d
    fmls v5.2d, v4.2d, v28.2d
.endm

.macro POW_LOG_ROUND x
    POW_LOG \x, 0, [x1, #16 * \x]
    str q5, [sp, #POW_SMALL + 16 * \x]
.endm

.macro POW_EXP_ROUND x
    EXP_REDUCE \x
    ldr q6, [sp, #POW_SMALL + 16 * \x]
    fmla v6.2d, v5.2d, v17.d[0]
    EXP_SERIES \x
    fmla v4.2d, v4.2d, v\x\().2d
    mov v\x\().16b, v4.16b
.endm

// v0 to the power v1 -> v0 for all numbers: |x| to the power y first, 1 and 0 standing in for
// numbers the logarithm cannot take, then each lane by the rules of C. Keeps x0..x2, x9..x13
LOCAL Lgeneral_pow_f64
    stp x29, x30, [sp, #-80]!
    stp q0, q1, [sp, #16]
    mov x4, #0x7ff0 << 48               // infinity
    dup v2.2d, x4
    fabs v0.2d, v0.2d
    fabs v3.2d, v1.2d
    fcmgt v3.2d, v2.2d, v3.2d
    and v1.16b, v1.16b, v3.16b
    str q1, [sp, #48]
    fcmgt v2.2d, v2.2d, v0.2d
    fcmgt v3.2d, v0.2d, #0.0
    and v2.16b, v2.16b, v3.16b
    fmov v3.2d, #1.0
    bif v0.16b, v3.16b, v2.16b
    mov x4, #0x0010 << 48               // below the normal numbers: times 2^54
    dup v2.2d, x4
    fcmgt v2.2d, v2.2d, v0.2d
    mov x4, #0x4350 << 48
    dup v3.2d, x4
    fmul v3.2d, v0.2d, v3.2d
    bit v0.16b, v3.16b, v2.16b
    mov x4, #0x404b << 48               // 54
    dup v3.2d, x4
    and v3.16b, v3.16b, v2.16b
    POW_LOG 0, 1, [sp, #48]
    mov v2.16b, v0.16b
    CLAMP_EXPONENT 0
    fcmeq v2.2d, v2.2d, v0.2d
    and v3.16b, v5.16b, v2.16b
    EXP_REDUCE 0
    mov v6.16b, v3.16b
    fmla v6.2d, v5.2d, v17.d[0]
    EXP_SERIES 0
    fmov v4.2d, #1.0
    fadd v0.2d, v0.2d, v4.2d
    TIMES_POWER_OF_2
    str q0, [sp, #48]
    mov x14, sp
1:  ldr x7, [x14, #16]
    ldr x8, [x14, #32]
    mov x4, #0x7ff0 << 48
    sub x6, x7, #1
    sub x15, x4, #1
    cmp x6, x15                         // x positive and finite, y finite: nothing to do
    b.hs 2f
    bic x6, x8, #1 << 63
    cmp x6, x4
    b.lt 8f
2:  ldr d0, [x14, #48]
    fmov d2, x7
    fmov d3, x8
    fmov d4, x4
    fmov d5, #1.0
    fcmp d3, #0.0
    b.eq 6f
    fcmp d2, d5
    b.eq 6f
    fcmp d2, d3
    b.vs 7f
    fabs d6, d2
    fabs d7, d3
    fcmp d6, d5
    fcsel d0, d5, d0, eq
    b.eq 3f
    fcmp d6, #0.0
    fccmp d6, d4, #4, ne
    fccmp d7, d4, #4, ne
    b.ne 3f
    fcmp d6, d5                         // infinite when |x| > 1 and y > 0, or neither
    cset w6, gt
    fcmp d3, #0.0
    cset w15, gt
    cmp w6, w15
    fmov d0, xzr
    fcsel d0, d4, d0, eq
3:  tbz x7, #63, 5f
    frintz d5, d3
    fcmp d5, d3
    b.eq 4f
    fcmp d6, #0.0                       // a root of a negative number
    fccmp d6, d4, #4, ne
    b.eq 5f
    b 7f
4:  fmov d5, #0.5
    fmul d5, d3, d5
    frintz d7, d5
    fcmp d7, d5
    b.eq 5f
    fneg d0, d0                         // odd power
5:  str d0, [x14, #48]
8:  add x14, x14, #8
    add x6, sp, #16
    cmp x14, x6
    b.ne 1b
    ldr q0, [sp, #48]
    ldp x29, x30, [sp], #80
    ret
6:  fmov d0, d5
    b 5b
7:  mov x6, #0x7ff8 << 48
    fmov d0, x6
    b 5b

// The same exponent for all: a step of 0 over four copies
FUNC rk_powr_f64
    stp x29, x30, [sp, #-POW_FRAME]!
    mov x29, sp
    mov x9, x2
    mov x2, x1
    dup v0.2d, v0.d[0]
    stp q0, q0, [sp, #POW_Y]
    stp q0, q0, [sp, #POW_Y + 32]
    add x1, sp, #POW_Y
    mov x12, #0
    b Lpow_all

FUNC rk_pow_f64
    stp x29, x30, [sp, #-POW_FRAME]!
    mov x29, sp
    mov x9, x3
    mov x12, #64
Lpow_all:
    exp_CONSTANTS_f64
    adr x10, Lpow_f64
    adr x11, Lpow_log_f64
    subs x9, x9, #8
    b.lt 3f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    movi v31.8h, #0x10
    mov w5, #0x7fe0
    ONLY_POSITIVE 3, 5f
.irp x, 0, 1, 2, 3
    POW_LOG_ROUND \x
.endr
    mov w5, #0x4086 << 1
    ONLY_BELOW_LIMIT 3, 5f
.irp x, 0, 1, 2, 3
    POW_EXP_ROUND \x
.endr
    stp q0, q1, [x2]
    stp q2, q3, [x2, #32]
2:  add x0, x0, #64
    add x1, x1, x12
    add x2, x2, #64
    subs x9, x9, #8
    b.ge 1b
3:  adds x9, x9, #8
    b.le 9f
    lsr x12, x12, #2
4:  cmp x9, #2
    b.lt 6f
    ldr q0, [x0], #16
    ldr q1, [x1]
    bl Lgeneral_pow_f64
    str q0, [x2], #16
    add x1, x1, x12
    subs x9, x9, #2
    b.gt 4b
9:  ldp x29, x30, [sp], #POW_FRAME
    ret
6:  ldr d0, [x0]
    ldr d1, [x1]
    bl Lgeneral_pow_f64
    str d0, [x2]
    b 9b
5:  mov x13, #0
51: ldr q0, [x0, x13]
    ldr q1, [x1, x13]
    bl Lgeneral_pow_f64
    str q0, [x2, x13]
    add x13, x13, #16
    cmp x13, #64
    b.ne 51b
    b 2b
