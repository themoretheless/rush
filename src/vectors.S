#include "defs.inc"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Checked spans shared by f32 and signed-byte vector operations.
// Inputs are (a, byte offset, b, byte offset, count). x5 and x6 are
// log2 element sizes. Validate scaled lengths before adding offsets.
Lvector_spans:
    cbz x0, Lvector_invalid
    cbz x2, Lvector_invalid
    ldr x7, [x0, #BUF_ES_OFF]
    cmp x7, #1
    b.ne Lvector_invalid
    ldr x7, [x2, #BUF_ES_OFF]
    cmp x7, #1
    b.ne Lvector_invalid
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lvector_invalid
    lsr x9, x9, x5
    cmp x4, x9
    b.hi Lvector_invalid
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    subs x11, x11, x3
    b.lo Lvector_invalid
    lsr x11, x11, x6
    cmp x4, x11
    b.hi Lvector_invalid
    add x1, x8, x1
    add x2, x10, x3
    mov x3, x4
    mov x0, #0
    ret
Lvector_invalid:
    mov x0, #-22
    ret

// Four independent accumulators, pairwise sum, scalar f64 tail.
.globl _rush_io_dot32
_rush_io_dot32:
    mov x4, x3
    mov x3, x2
    mov x2, x0
.globl _rush_io_dot32x
_rush_io_dot32x:
    mov x12, x30
    mov x5, #2
    mov x6, #2
    bl Lvector_spans
    mov x30, x12
    movi d0, #0
    cbnz x0, 4f
    movi v0.4s, #0
    movi v1.4s, #0
    movi v2.4s, #0
    movi v3.4s, #0
    cmp x3, #16
    b.lo 2f
1:
    ld1 {v4.4s-v7.4s}, [x1], #64
    ld1 {v16.4s-v19.4s}, [x2], #64
    fmla v0.4s, v4.4s, v16.4s
    fmla v1.4s, v5.4s, v17.4s
    fmla v2.4s, v6.4s, v18.4s
    fmla v3.4s, v7.4s, v19.4s
    sub x3, x3, #16
    cmp x3, #16
    b.hs 1b
    fadd v0.4s, v0.4s, v1.4s
    fadd v2.4s, v2.4s, v3.4s
    fadd v0.4s, v0.4s, v2.4s
    faddp v0.4s, v0.4s, v0.4s
    faddp s0, v0.2s
    fcvt d0, s0
2:
    cbz x3, 4f
3:
    ldr s1, [x1], #4
    ldr s2, [x2], #4
    fcvt d1, s1
    fcvt d2, s2
    fmul d1, d1, d2
    fadd d0, d0, d1
    subs x3, x3, #1
    b.ne 3b
4:
    ret

// Signed i8 dot product. Use widening products and reduce periodically
// so the result is i64 even for millions of identical extrema.
.globl _rush_io_doti8
_rush_io_doti8:
    mov x12, x30
    mov x5, #0
    mov x6, #0
    bl Lvector_spans
    mov x30, x12
    cbz x0, 1f
    mov x0, #0
    ret
1:
    cmp x3, #16
    b.lo 4f
    movi v0.4s, #0
    movi v1.4s, #0
    mov x4, #8192
2:
    ldr q2, [x1], #16
    ldr q3, [x2], #16
    smull v4.8h, v2.8b, v3.8b
    smull2 v5.8h, v2.16b, v3.16b
    sadalp v0.4s, v4.8h
    sadalp v1.4s, v5.8h
    sub x3, x3, #16
    subs x4, x4, #1
    b.eq 3f
    cmp x3, #16
    b.hs 2b
3:
    add v0.4s, v0.4s, v1.4s
    saddlv d0, v0.4s
    fmov x5, d0
    add x0, x0, x5
    b 1b
4:
    cbz x3, 6f
5:
    ldrsb x4, [x1], #1
    ldrsb x5, [x2], #1
    madd x0, x4, x5, x0
    subs x3, x3, #1
    b.ne 5b
6:
    ret

// Symmetric scalar quantization. Nearest with ties away from zero,
// then saturate to [-127,127]. Forward in-place contraction is safe.
.globl _rush_io_pack_i8
_rush_io_pack_i8:
    mov x12, x30
    mov x5, #2
    mov x6, #0
    bl Lvector_spans
    mov x30, x12
    cbnz x0, 6f
    cmp x2, x1
    b.ls 1f
    add x7, x1, x3, lsl #2
    cmp x2, x7
    b.lo Lvector_invalid
1:
    mov x0, x3
    movi v4.4s, #127
    scvtf v4.4s, v4.4s
Lvector_pack:
    movi v5.8b, #129
    cmp x3, #8
    b.lo 3f
2:
    ldp q0, q1, [x1], #32
    fmul v0.4s, v0.4s, v4.4s
    fmul v1.4s, v1.4s, v4.4s
    fcvtas v0.4s, v0.4s
    fcvtas v1.4s, v1.4s
    sqxtn v0.4h, v0.4s
    sqxtn2 v0.8h, v1.4s
    sqxtn v0.8b, v0.8h
    smax v0.8b, v0.8b, v5.8b
    str d0, [x2], #8
    sub x3, x3, #8
    cmp x3, #8
    b.hs 2b
3:
    cbz x3, 6f
    mov w5, #127
    mov w6, #-127
4:
    ldr s0, [x1], #4
    fmul s0, s0, s4
    fcvtas w4, s0
    cmp w4, w5
    csel w4, w4, w5, lt
    cmp w4, w6
    csel w4, w4, w6, gt
    strb w4, [x2], #1
    subs x3, x3, #1
    b.ne 4b
6:
    ret

// Quantize per span with a symmetric range [-max_abs, max_abs].
// Return the f32 multiplier for reconstructing a unit vector. Invalid
// spans return -1. A zero or non-finite vector writes zeroes and returns 0.
.globl _rush_io_unit8
_rush_io_unit8:
    mov x12, x30
    mov x5, #2
    mov x6, #0
    bl Lvector_spans
    mov x30, x12
    cbnz x0, Lunit_invalid
    cmp x2, x1
    b.ls 1f
    add x7, x1, x3, lsl #2
    cmp x2, x7
    b.lo Lunit_invalid
1:
    mov x6, x1
    mov x7, x3
    movi v0.2d, #0
    movi v1.2d, #0
    movi v2.4s, #0
    cmp x7, #4
    b.lo 3f
2:
    ldr q3, [x6], #16
    fcvtl v4.2d, v3.2s
    fcvtl2 v5.2d, v3.4s
    fabs v3.4s, v3.4s
    fmax v2.4s, v2.4s, v3.4s
    fmla v0.2d, v4.2d, v4.2d
    fmla v1.2d, v5.2d, v5.2d
    sub x7, x7, #4
    cmp x7, #4
    b.hs 2b
3:
    faddp v0.2d, v0.2d, v1.2d
    faddp d0, v0.2d
    fmaxv s2, v2.4s
    cbz x7, 5f
4:
    ldr s3, [x6], #4
    fabs s3, s3
    fmax s2, s2, s3
    fcvt d3, s3
    fmadd d0, d3, d3, d0
    subs x7, x7, #1
    b.ne 4b
5:
    movz x6, #0x43ac
    movk x6, #0xd1d2, lsl #16
    movk x6, #0x725d, lsl #32
    movk x6, #0x3c32, lsl #48
    fmov d1, x6
    fcmp d0, d1
    b.le Lunit_empty
    fmov w7, s2
    lsr w7, w7, #23
    cmp w7, #255
    b.eq Lunit_empty
    fsqrt d0, d0
    fcvt d2, s2
    mov w5, #127
    scvtf d3, w5
    fmul d0, d0, d3
    fdiv d4, d3, d2
    fdiv d6, d2, d0
    fcvt s4, d4
    dup v4.4s, v4.s[0]
    fcvt s6, d6
    bl Lvector_pack
    fcvt d0, s6
    ret x12
Lunit_empty:
    movi d0, #0
    cbz x3, 7f
6:
    strb wzr, [x2], #1
    subs x3, x3, #1
    b.ne 6b
7:
    ret
Lunit_invalid:
    fmov d0, #-1.0
    ret

// normalize32(values, output, byte_offset, n) -> n or -22.
// Sum rounded f32 squares in source order. Round the root and reciprocal
// separately, then multiply the original f64 values before narrowing.
// Reassociating the reduction changes the bits of stored embeddings.
.p2align 4
.globl _rush_io_normalize32
_rush_io_normalize32:
    cbz x0, Lvector_invalid
    cbz x1, Lvector_invalid
    ldr x4, [x0, #BUF_ES_OFF]
    cmp x4, #8
    b.ne Lvector_invalid
    ldr x5, [x1, #BUF_ES_OFF]
    cmp x5, #1
    b.ne Lvector_invalid
    ldp x4, x5, [x0, #BUF_DATA_OFF]
    cmp x3, x5
    b.hi Lvector_invalid
    ldp x6, x7, [x1, #BUF_DATA_OFF]
    subs x7, x7, x2
    b.lo Lvector_invalid
    lsr x7, x7, #2
    cmp x3, x7
    b.hi Lvector_invalid
    add x6, x6, x2
    mov x0, x3
    cbz x3, 7f
    mov x8, x4
    mov x9, x3
    fmov s0, wzr
1:
    ldr d1, [x8], #8
    fmul d1, d1, d1
    fcvt s1, d1
    fadd s0, s0, s1
    subs x9, x9, #1
    b.ne 1b
    fcmp s0, #0.0
    fmov d2, xzr
    b.le 2f
    fcvt d0, s0
    fsqrt d0, d0
    fcvt s0, d0
    fcvt d0, s0
    fmov d1, #1.0
    fdiv d2, d1, d0
    fcvt s2, d2
    fcvt d2, s2
2:
    dup v2.2d, v2.d[0]
    cmp x3, #4
    b.lo 4f
3:
    ldp q0, q1, [x4], #32
    fmul v0.2d, v0.2d, v2.2d
    fmul v1.2d, v1.2d, v2.2d
    fcvtn v0.2s, v0.2d
    fcvtn2 v0.4s, v1.2d
    str q0, [x6], #16
    sub x3, x3, #4
    cmp x3, #4
    b.hs 3b
4:
    cbz x3, 7f
5:
    ldr d0, [x4], #8
    fmul d0, d0, d2
    fcvt s0, d0
    str s0, [x6], #4
    subs x3, x3, #1
    b.ne 5b
7:
    ret

// Deterministic compensated f64 sum. Preserve the scalar Neumaier order,
// including cancellation, across both backends. Invalid spans return zero.
.p2align 4
.globl _rush_io_neumaier
_rush_io_neumaier:
    fmov d0, xzr
    cbz x0, 3f
    cbz x2, 3f
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne 3f
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo 3f
    cmp x2, x9
    b.hi 3f
    add x8, x8, x1, lsl #3
    fmov d1, xzr
1:
    ldr d2, [x8], #8
    fadd d3, d0, d2
    fabs d4, d0
    fabs d5, d2
    fcmp d4, d5
    fcsel d6, d0, d2, ge
    fcsel d7, d2, d0, ge
    fsub d6, d6, d3
    fmov d0, d3
    fadd d6, d6, d7
    fadd d1, d1, d6
    subs x2, x2, #1
    b.ne 1b
    fadd d0, d0, d1
3:
    ret
