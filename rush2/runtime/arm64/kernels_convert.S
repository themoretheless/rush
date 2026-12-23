// Conversions of arrays between f32 and smaller types.
//
//   rk_f16_to_f32(x, out, n)       rk_f32_to_f16(x, out, n)       nearest, ties to even
//   rk_bf16_to_f32(x, out, n)      rk_f32_to_bf16(x, out, n)      nearest, ties to even
//                                  all four also with _neon for threads that share a matrix unit
//   rk_i8_to_f32(x, out, n, scale)   out = x * scale
//   rk_u8_to_f32(x, out, n, scale)
//   rk_f32_to_i8(x, out, n, scale)   out = x * scale, to the nearest integer (ties to even), then
//   rk_f32_to_u8(x, out, n, scale)   to the nearest value of the type; NaN gives 0
//   rk_rgba8_to_linear(x, out, pixels)   sRGB colours to linear f32, alpha to alpha / 255
//   rk_linear_to_rgba8(x, out, pixels)   back, to the nearest code; NaN gives 0
//
// x and out do not overlap.
#include "kernels.inc"
#include "kernels_srgb_tables.inc"

.set STREAM_MIN, 2048                   // elements from which streaming mode pays for its start

// ---- NEON -----------------------------------------------------------------------------------
// A loop over blocks of 16 elements. The rest is done by the last 16 elements once more, or
// one by one when there are fewer than 16. x0 = x, x1 = out, x2 = n.
.macro CONVERT_LOOP block, one, in_shift, out_shift
    mov x3, x2
    subs x2, x2, #16
    b.lo 2f
1:  \block
    add x0, x0, #16 << \in_shift
    add x1, x1, #16 << \out_shift
    subs x2, x2, #16
    b.hs 1b
2:  adds x2, x2, #16
    b.eq 5f
    subs x3, x3, #16
    b.lo 4f
    sub x3, x2, #16                     // negative: how far the last block reaches back
    add x0, x0, x3, lsl #\in_shift
    add x1, x1, x3, lsl #\out_shift
    \block
    ret
4:  \one
    add x0, x0, #1 << \in_shift
    add x1, x1, #1 << \out_shift
    subs x2, x2, #1
    b.ne 4b
5:  ret
.endm

// The same operation on four vectors, in place
.macro FOUR a, b, c, d, op, with
    \op v\a\().4s, v\a\().4s, \with
    \op v\b\().4s, v\b\().4s, \with
    \op v\c\().4s, v\c\().4s, \with
    \op v\d\().4s, v\d\().4s, \with
.endm

.macro WIDEN_F16
    ldp q0, q1, [x0]
    fcvtl v2.4s, v0.4h
    fcvtl2 v3.4s, v0.8h
    fcvtl v4.4s, v1.4h
    fcvtl2 v5.4s, v1.8h
    stp q2, q3, [x1]
    stp q4, q5, [x1, #32]
.endm
.macro WIDEN_F16_ONE
    ldr h0, [x0]
    fcvt s0, h0
    str s0, [x1]
.endm

.macro WIDEN_BF16
    ldp q0, q1, [x0]
    shll v2.4s, v0.4h, #16
    shll2 v3.4s, v0.8h, #16
    shll v4.4s, v1.4h, #16
    shll2 v5.4s, v1.8h, #16
    stp q2, q3, [x1]
    stp q4, q5, [x1, #32]
.endm
.macro WIDEN_BF16_ONE
    ldrh w4, [x0]
    lsl w4, w4, #16
    str w4, [x1]
.endm

.macro NARROW_F16
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    fcvtn v0.4h, v0.4s
    fcvtn2 v0.8h, v1.4s
    fcvtn v2.4h, v2.4s
    fcvtn2 v2.8h, v3.4s
    stp q0, q2, [x1]
.endm
.macro NARROW_F16_ONE
    ldr s0, [x0]
    fcvt h0, s0
    str h0, [x1]
.endm

#ifdef PLAIN_CPU
// bfcvtn is newer than ARMv8.2. \n = the upper half of the bits of \n, rounded to the nearest, to an even one when both are as near;
// what is no number stays none
.macro ROUND_BF16 n
    ushr v20.4s, \n\().4s, #16
    movi v21.4s, #1
    and v22.16b, v20.16b, v21.16b
    movi v23.4s, #0x7f, msl #8
    add v22.4s, v22.4s, v23.4s
    add v22.4s, v22.4s, \n\().4s
    ushr v22.4s, v22.4s, #16
    movi v23.4s, #0x40
    orr v20.16b, v20.16b, v23.16b
    fcmeq v21.4s, \n\().4s, \n\().4s
    bif v22.16b, v20.16b, v21.16b
    mov \n\().16b, v22.16b
.endm
.macro NARROW_BF16
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ROUND_BF16 v0
    ROUND_BF16 v1
    ROUND_BF16 v2
    ROUND_BF16 v3
    uzp1 v0.8h, v0.8h, v1.8h
    uzp1 v2.8h, v2.8h, v3.8h
    stp q0, q2, [x1]
.endm
.macro NARROW_BF16_ONE
    ldr s0, [x0]
    ROUND_BF16 v0
    str h0, [x1]
.endm
#else
.macro NARROW_BF16
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    bfcvtn v0.4h, v0.4s
    bfcvtn2 v0.8h, v1.4s
    bfcvtn v2.4h, v2.4s
    bfcvtn2 v2.8h, v3.4s
    stp q0, q2, [x1]
.endm
.macro NARROW_BF16_ONE
    ldr s0, [x0]
    bfcvt h0, s0
    str h0, [x1]
.endm
#endif

// The bytes go to the top of the lanes; the conversion divides by 2^24 and knows the sign
.macro BYTES_TO_F32 convert
    ldr q0, [x0]
    tbl v1.16b, {v0.16b}, v16.16b
    tbl v2.16b, {v0.16b}, v17.16b
    tbl v3.16b, {v0.16b}, v18.16b
    tbl v4.16b, {v0.16b}, v19.16b
    FOUR 1, 2, 3, 4, \convert, #24
    FOUR 1, 2, 3, 4, fmul, v31.4s
    stp q1, q2, [x1]
    stp q3, q4, [x1, #32]
.endm
.macro BYTE_TO_F32 convert
    ldr b0, [x0]
    shl v0.2s, v0.2s, #24
    \convert s0, s0, #24
    fmul s0, s0, s31
    str s0, [x1]
.endm

.macro F32_TO_BYTES convert, narrow
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    FOUR 0, 1, 2, 3, fmul, v31.4s
    \convert v0.4s, v0.4s
    \convert v1.4s, v1.4s
    \convert v2.4s, v2.4s
    \convert v3.4s, v3.4s
    \narrow v0.4h, v0.4s
    \narrow\()2 v0.8h, v1.4s
    \narrow v2.4h, v2.4s
    \narrow\()2 v2.8h, v3.4s
    \narrow v0.8b, v0.8h
    \narrow\()2 v0.16b, v2.8h
    str q0, [x1]
.endm
.macro F32_TO_BYTE convert, narrow
    ldr s0, [x0]
    fmul s0, s0, s31
    \convert s0, s0
    \narrow h0, s0
    \narrow b0, h0
    str b0, [x1]
.endm

.macro PLACES
    adr x4, Lbyte_places
    ldp q16, q17, [x4]
    ldp q18, q19, [x4, #32]
    dup v31.4s, v0.s[0]
.endm

// ---- streaming --------------------------------------------------------------------------
// Four vectors of f32 a round, x3 = bytes left on the side of f32
.macro STREAM_BEGIN
    SAVE_D8_D15
    smstart sm
    ptrue p0.b
    mov z9.b, #0
    lsl x3, x2, #2
    mov x4, #0
.endm

.macro STREAM_END
    smstop sm
    RESTORE_D8_D15
    ret
.endm

.macro STREAM_WIDEN t
    STREAM_BEGIN
    ptrue pn9.b
    subs x3, x3, #256
    b.lo 2f
1:
.ifc \t, f16
    ld1h {z0.s}, p0/z, [x0]
    ld1h {z1.s}, p0/z, [x0, #1, mul vl]
    ld1h {z2.s}, p0/z, [x0, #2, mul vl]
    ld1h {z3.s}, p0/z, [x0, #3, mul vl]
    fcvt z0.s, p0/m, z0.h
    fcvt z1.s, p0/m, z1.h
    fcvt z2.s, p0/m, z2.h
    fcvt z3.s, p0/m, z3.h
.else
    ld1h {z4.h-z5.h}, pn9/z, [x0]
    zip1 z0.h, z9.h, z4.h
    zip2 z1.h, z9.h, z4.h
    zip1 z2.h, z9.h, z5.h
    zip2 z3.h, z9.h, z5.h
.endif
    add x0, x0, #128
    st1w {z0.s-z3.s}, pn9, [x1]
    add x1, x1, #256
    subs x3, x3, #256
    b.hs 1b
2:  adds x3, x3, #256
    b.eq 4f
    lsr x3, x3, #2
3:  whilelt p1.s, xzr, x3
    ld1h {z0.s}, p1/z, [x0]
    add x0, x0, #32
.ifc \t, f16
    fcvt z0.s, p1/m, z0.h
.else
    lsl z0.s, z0.s, #16
.endif
    st1w {z0.s}, p1, [x1]
    add x1, x1, #64
    subs x3, x3, #16
    b.hi 3b
4:  STREAM_END
.endm

.macro STREAM_NARROW convert
    STREAM_BEGIN
    ptrue pn8.b
    ptrue pn9.b
    subs x3, x3, #256
    b.lo 2f
1:  ld1b {z0.b-z3.b}, pn8/z, [x0]
    add x0, x0, #256
    \convert z4.h, {z0.s-z1.s}
    \convert z5.h, {z2.s-z3.s}
    st1b {z4.b-z5.b}, pn9, [x1]
    add x1, x1, #128
    subs x3, x3, #256
    b.hs 1b
2:  adds x3, x3, #256
    b.eq 3f
    whilelt pn8.b, xzr, x3, vlx4
    lsr x3, x3, #1
    whilelt pn9.b, xzr, x3, vlx2
    ld1b {z0.b-z3.b}, pn8/z, [x0]
    \convert z4.h, {z0.s-z1.s}
    \convert z5.h, {z2.s-z3.s}
    st1b {z4.b-z5.b}, pn9, [x1]
3:  STREAM_END
.endm

// ---- entries ---------------------------------------------------------------------------------
.macro HALF_ENTRIES name, block, stream:vararg
FUNC rk_\name
    cmp x2, #STREAM_MIN
    b.lo _rk_\name\()_neon
    UNLESS_FEATURE FEATURE_SME, _rk_\name\()_neon
    \stream
.endm

HALF_ENTRIES f16_to_f32, WIDEN_F16, STREAM_WIDEN f16
FUNC rk_f16_to_f32_neon
    CONVERT_LOOP WIDEN_F16, WIDEN_F16_ONE, 1, 2

HALF_ENTRIES bf16_to_f32, WIDEN_BF16, STREAM_WIDEN bf16
FUNC rk_bf16_to_f32_neon
    CONVERT_LOOP WIDEN_BF16, WIDEN_BF16_ONE, 1, 2

HALF_ENTRIES f32_to_f16, NARROW_F16, STREAM_NARROW fcvt
FUNC rk_f32_to_f16_neon
    CONVERT_LOOP NARROW_F16, NARROW_F16_ONE, 2, 1

HALF_ENTRIES f32_to_bf16, NARROW_BF16, STREAM_NARROW bfcvt
FUNC rk_f32_to_bf16_neon
    CONVERT_LOOP NARROW_BF16, NARROW_BF16_ONE, 2, 1

FUNC rk_i8_to_f32
    PLACES
    CONVERT_LOOP "BYTES_TO_F32 scvtf", "BYTE_TO_F32 scvtf", 0, 2

FUNC rk_u8_to_f32
    PLACES
    CONVERT_LOOP "BYTES_TO_F32 ucvtf", "BYTE_TO_F32 ucvtf", 0, 2

FUNC rk_f32_to_i8
    dup v31.4s, v0.s[0]
    CONVERT_LOOP "F32_TO_BYTES fcvtns, sqxtn", "F32_TO_BYTE fcvtns, sqxtn", 2, 0

FUNC rk_f32_to_u8
    dup v31.4s, v0.s[0]
    CONVERT_LOOP "F32_TO_BYTES fcvtnu, uqxtn", "F32_TO_BYTE fcvtnu, uqxtn", 2, 0

.p2align 4
Lbyte_places:                           // byte i to the top of lane i, zeros below it
.irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    .byte 255, 255, 255, \i
.endr

// ---- colours ------------------------------------------------------------------------------------
// v31.4s = 255
.macro LOAD_255 with
    movi v31.4s, #0x43, lsl #24         // 0x437f0000
    movi v\with\().4s, #0x7f, lsl #16
    orr v31.16b, v31.16b, v\with\().16b
.endm

// The pixel in w\pixel, whose alpha stands in lane \lane of v1, to x1 + 16 * \lane
.macro DECODE_PIXEL pixel, lane
    and w6, w\pixel, #0xff
    ubfx w7, w\pixel, #8, #8
    ubfx w8, w\pixel, #16, #8
    add x7, x3, x7, lsl #2
    add x8, x3, x8, lsl #2
    ldr s0, [x3, x6, lsl #2]
    ld1 {v0.s}[1], [x7]
    ld1 {v0.s}[2], [x8]
    mov v0.s[3], v1.s[\lane]
    str q0, [x1, #16 * \lane]
.endm

// The division rounds correctly, a product with 1 / 255 would not
.macro DECODE_ALPHA
    ushr v1.4s, v1.4s, #24
    ucvtf v1.4s, v1.4s
    fdiv v1.4s, v1.4s, v31.4s
.endm

FUNC rk_rgba8_to_linear
    adr x3, Lsrgb_to_linear
    LOAD_255 0
    subs x2, x2, #4
    b.lo 2f
1:  ldr q1, [x0]
    ldp w9, w10, [x0]
    ldp w11, w12, [x0, #8]
    add x0, x0, #16
    DECODE_ALPHA
    DECODE_PIXEL 9, 0
    DECODE_PIXEL 10, 1
    DECODE_PIXEL 11, 2
    DECODE_PIXEL 12, 3
    add x1, x1, #64
    subs x2, x2, #4
    b.hs 1b
2:  adds x2, x2, #4
    b.eq 4f
3:  ldr s1, [x0]
    ldr w9, [x0], #4
    DECODE_ALPHA
    DECODE_PIXEL 9, 0
    add x1, x1, #16
    subs x2, x2, #1
    b.ne 3b
4:  ret

// Four values of one colour in v\x (0 to 1) -> their codes in the lanes of v\x.
// A polynomial in the square root is right or one too low, the table of limits decides.
// v16..v23 = Lsrgb_guess, x3 = Lsrgb_limits + 4
.macro ENCODE x, t, u, l
    fsqrt v\t\().4s, v\x\().4s
    mov v\l\().16b, v22.16b
    fmla v\l\().4s, v\t\().4s, v23.4s
    mov v\u\().16b, v21.16b
    fmla v\u\().4s, v\t\().4s, v\l\().4s
    mov v\l\().16b, v20.16b
    fmla v\l\().4s, v\t\().4s, v\u\().4s
    mov v\u\().16b, v19.16b
    fmla v\u\().4s, v\t\().4s, v\l\().4s
    mov v\l\().16b, v17.16b
    fmla v\l\().4s, v\x\().4s, v16.4s
    fcmgt v\t\().4s, v18.4s, v\x\().4s
    bsl v\t\().16b, v\l\().16b, v\u\().16b
    fcvtzu v\t\().4s, v\t\().4s
    fmov x4, d\t
    umov x5, v\t\().d[1]
    add x6, x3, x4, lsr #30
    ldr s\l, [x3, w4, uxtw #2]
    add x7, x3, w5, uxtw #2
    add x8, x3, x5, lsr #30
    ld1 {v\l\().s}[1], [x6]
    ld1 {v\l\().s}[2], [x7]
    ld1 {v\l\().s}[3], [x8]
    fcmge v\l\().4s, v\x\().4s, v\l\().4s
    sub v\x\().4s, v\t\().4s, v\l\().4s
.endm

// Four pixels in v0..v3 (colour by colour) -> v0. maxnm turns NaN into the other operand
.macro ENCODE_PIXELS
    FOUR 0, 1, 2, 3, fmaxnm, v24.4s
    FOUR 0, 1, 2, 3, fminnm, v25.4s
    ENCODE 0, 4, 5, 6
    ENCODE 1, 4, 5, 6
    ENCODE 2, 4, 5, 6
    fmul v3.4s, v3.4s, v31.4s
    fcvtnu v3.4s, v3.4s
    sli v0.4s, v1.4s, #8
    sli v0.4s, v2.4s, #16
    sli v0.4s, v3.4s, #24
.endm

FUNC rk_linear_to_rgba8
    adr x3, Lsrgb_guess
    ld4r {v16.4s-v19.4s}, [x3], #16
    ld4r {v20.4s-v23.4s}, [x3]
    adr x3, Lsrgb_limits
    add x3, x3, #4
    movi v24.4s, #0
    fmov v25.4s, #1.0
    LOAD_255 0
    subs x2, x2, #4
    b.lo 2f
1:  ld4 {v0.4s-v3.4s}, [x0], #64
    ENCODE_PIXELS
    str q0, [x1], #16
    subs x2, x2, #4
    b.hs 1b
2:  add x2, x2, #4
    cbz x2, 4f
3:  ld4r {v0.4s-v3.4s}, [x0], #16
    ENCODE_PIXELS
    str s0, [x1], #4
    subs x2, x2, #1
    b.ne 3b
4:  ret
