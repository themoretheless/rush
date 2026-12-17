#include "defs.inc"

// Signed byte matrix, stored as [columns / 4][pitch][4]. Each occupied
// query group produces one SDOT per four rows. The accumulator is exact up
// to 131068 signed-byte products, including -128 * -128. Apple Silicon.
// tile8(input, byte_offset, matrix, row, pitch, dimensions) -> 0 or -22.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_tile8
_rush_io_tile8:
    cbz x0, Lmat_bad
    cbz x2, Lmat_bad
    cmp x0, x2
    b.eq Lmat_bad
    cmp x3, x4
    b.hs Lmat_bad
    lsr x8, x4, #31
    cbnz x8, Lmat_bad
    cbz x5, Lmat_bad
    tst x5, #3
    b.ne Lmat_bad
    lsr x8, x5, #17
    cbnz x8, Lmat_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lmat_bad
    cmp x9, x5
    b.lo Lmat_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    mul x12, x4, x5
    cmp x11, x12
    b.lo Lmat_bad
    add x8, x8, x1
    add x10, x10, x3, lsl #2
    lsl x4, x4, #2
1:
    ldr w9, [x8], #4
    str w9, [x10]
    add x10, x10, x4
    subs x5, x5, #4
    b.ne 1b
    mov x0, #0
    ret
Lmat_bad:
    mov x0, #-22
    ret

// Convert four adjacent row-major inputs to consecutive SDOT lanes.
// The tail always contains a whole number of four-byte groups.
.p2align 4
.globl _rush_io_tile8x4
_rush_io_tile8x4:
    cbz x0, Lmat_bad
    cbz x2, Lmat_bad
    cmp x0, x2
    b.eq Lmat_bad
    lsr x8, x4, #31
    cbnz x8, Lmat_bad
    subs x8, x4, x3
    b.lo Lmat_bad
    cmp x8, #4
    b.lo Lmat_bad
    cbz x5, Lmat_bad
    tst x5, #3
    b.ne Lmat_bad
    lsr x8, x5, #17
    cbnz x8, Lmat_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lmat_bad
    cmp x9, x5, lsl #2
    b.lo Lmat_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    mul x12, x4, x5
    cmp x11, x12
    b.lo Lmat_bad
    add x8, x8, x1
    add x9, x8, x5
    add x11, x9, x5
    add x12, x11, x5
    add x10, x10, x3, lsl #2
    lsl x4, x4, #2
    cmp x5, #16
    b.lo 2f
1:
    ldr q0, [x8], #16
    ldr q1, [x9], #16
    ldr q2, [x11], #16
    ldr q3, [x12], #16
    zip1 v4.4s, v0.4s, v1.4s
    zip2 v5.4s, v0.4s, v1.4s
    zip1 v6.4s, v2.4s, v3.4s
    zip2 v7.4s, v2.4s, v3.4s
    zip1 v0.2d, v4.2d, v6.2d
    zip2 v1.2d, v4.2d, v6.2d
    zip1 v2.2d, v5.2d, v7.2d
    zip2 v3.2d, v5.2d, v7.2d
    st1 {v0.16b}, [x10], x4
    st1 {v1.16b}, [x10], x4
    st1 {v2.16b}, [x10], x4
    st1 {v3.16b}, [x10], x4
    sub x5, x5, #16
    cmp x5, #16
    b.hs 1b
2:
    cbz x5, 4f
3:
    ldr w0, [x8], #4
    ldr w1, [x9], #4
    ldr w2, [x11], #4
    ldr w3, [x12], #4
    stp w0, w1, [x10]
    stp w2, w3, [x10, #8]
    add x10, x10, x4
    subs x5, x5, #4
    b.ne 3b
4:
    mov x0, #0
    ret

// matvec8(query, offset, matrix, pitch, rows, dims, scales, output).
// Validate all spans, including inactive tail lanes, before writing. Use the
// low half of the output as s32 scratch, then widen backwards in place.
// A zero scale suppresses a missing row. Never round the product via f32.
.p2align 4
.globl _rush_io_matvec8
_rush_io_matvec8:
    cbz x0, Lmat_bad
    cbz x2, Lmat_bad
    cbz x6, Lmat_bad
    cbz x7, Lmat_bad
    cmp x6, x7
    b.eq Lmat_bad
    lsr x8, x3, #31
    cbnz x8, Lmat_bad
    cmp x4, x3
    b.hi Lmat_bad
    cbz x5, Lmat_bad
    tst x5, #3
    b.ne Lmat_bad
    lsr x8, x5, #17
    cbnz x8, Lmat_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lmat_bad
    cmp x9, x5
    b.lo Lmat_bad
    add x8, x8, x1
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    mul x12, x3, x5
    cmp x11, x12
    b.lo Lmat_bad
    add x14, x4, #3
    and x14, x14, #-4
    cmp x14, x3
    b.hi Lmat_bad
    ldp x6, x9, [x6, #BUF_DATA_OFF]
    cmp x9, x4
    b.lo Lmat_bad
    ldp x7, x9, [x7, #BUF_DATA_OFF]
    cmp x9, x4
    b.lo Lmat_bad
    cmp x14, x9, lsl #1
    b.hi Lmat_bad
    cbz x4, Lmat_ok
    movi v0.4s, #0
    mov x11, x7
    mov x12, x14
1:
    str q0, [x11], #16
    subs x12, x12, #4
    b.ne 1b
    lsl x3, x3, #2
Lmat_col:
    ldr w9, [x8], #4
    cbz w9, Lmat_skip
    dup v16.4s, w9
    mov x11, x7
    mov x12, x14
    mov x13, x10
    cmp x12, #16
    b.lo Lmat_tail
.p2align 4
Lmat_tile:
    ldp q0, q1, [x11]
    ldp q2, q3, [x11, #32]
    ldp q4, q5, [x13]
    ldp q6, q7, [x13, #32]
    sdot v0.4s, v4.16b, v16.16b
    sdot v1.4s, v5.16b, v16.16b
    sdot v2.4s, v6.16b, v16.16b
    sdot v3.4s, v7.16b, v16.16b
    stp q0, q1, [x11]
    stp q2, q3, [x11, #32]
    add x11, x11, #64
    add x13, x13, #64
    sub x12, x12, #16
    cmp x12, #16
    b.hs Lmat_tile
    cbz x12, Lmat_skip
Lmat_tail:
    ldr q1, [x13], #16
    ldr q0, [x11]
    sdot v0.4s, v1.16b, v16.16b
    str q0, [x11], #16
    subs x12, x12, #4
    b.ne Lmat_tail
Lmat_skip:
    add x10, x10, x3
    subs x5, x5, #4
    b.ne Lmat_col
    mov x12, x4
1:
    tst x12, #3
    b.eq 2f
    sub x12, x12, #1
    ldr w10, [x7, x12, lsl #2]
    ldr d1, [x6, x12, lsl #3]
    scvtf d0, w10
    fmul d0, d0, d1
    str d0, [x7, x12, lsl #3]
    b 1b
2:
    cbz x12, Lmat_ok
    add x11, x7, x12, lsl #2
    add x13, x6, x12, lsl #3
    add x14, x7, x12, lsl #3
3:
    ldr q0, [x11, #-16]!
    ldp q3, q4, [x13, #-32]!
    sshll v1.2d, v0.2s, #0
    sshll2 v2.2d, v0.4s, #0
    scvtf v1.2d, v1.2d
    scvtf v2.2d, v2.2d
    fmul v1.2d, v1.2d, v3.2d
    fmul v2.2d, v2.2d, v4.2d
    stp q1, q2, [x14, #-32]!
    subs x12, x12, #4
    b.ne 3b
Lmat_ok:
    mov x0, #0
    ret

// int64_t _rush_asm_f64_matmul(RushAsmBuf *x0_a, RushAsmBuf *x1_b, RushAsmBuf *x2_out,
//                              int64_t x3_rows, int64_t x4_inner, int64_t x5_cols)
// Returns 1 on success, 0 on invalid arguments/aliasing.
.p2align 4
.globl _rush_asm_f64_matmul
_rush_asm_f64_matmul:
    cbz x0, Lf64mm_bad
    cbz x1, Lf64mm_bad
    cbz x2, Lf64mm_bad
    cmp x2, x0
    b.eq Lf64mm_bad
    cmp x2, x1
    b.eq Lf64mm_bad
    cmp x3, #0
    b.le Lf64mm_bad
    cmp x4, #0
    b.le Lf64mm_bad
    cmp x5, #0
    b.le Lf64mm_bad

    ldp x6, x7, [x0, #BUF_DATA_OFF]
    cbz x6, Lf64mm_bad
    ldp x8, x9, [x1, #BUF_DATA_OFF]
    cbz x8, Lf64mm_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    cbz x10, Lf64mm_bad

    udiv x12, x7, x4
    cmp x12, x3
    b.lo Lf64mm_bad
    udiv x12, x9, x5
    cmp x12, x4
    b.lo Lf64mm_bad
    udiv x12, x11, x5
    cmp x12, x3
    b.lo Lf64mm_bad

    mul x12, x3, x5             // total output elements
    mov x13, x10
    mov x14, x12
    movi v0.2d, #0
    cmp x14, #8
    b.lo Lf64mm_zero2
Lf64mm_zero8:
    stp q0, q0, [x13], #32
    stp q0, q0, [x13], #32
    sub x14, x14, #8
    cmp x14, #8
    b.hs Lf64mm_zero8
Lf64mm_zero2:
    cmp x14, #2
    b.lo Lf64mm_zero1
    str q0, [x13], #16
    sub x14, x14, #2
    b Lf64mm_zero2
Lf64mm_zero1:
    cbz x14, Lf64mm_loop_start
    str xzr, [x13]

Lf64mm_loop_start:
    lsl x15, x5, #3             // cols * 8 bytes
Lf64mm_i:
    mov x0, x4                  // k_rem = inner
    mov x1, x8                  // b_row = b_data
Lf64mm_k:
    ldr d16, [x6], #8           // alpha = a[i, k]
    dup v16.2d, v16.d[0]
    mov x2, x10                 // out_p = out_row
    mov x7, x1                  // b_p = b_row
    mov x9, x5                  // j_rem = cols
    cmp x9, #8
    b.lo Lf64mm_j2
Lf64mm_j8:
    ldp q0, q1, [x2]
    ldp q2, q3, [x2, #32]
    ldp q4, q5, [x7], #32
    ldp q6, q7, [x7], #32
    fmla v0.2d, v4.2d, v16.2d
    fmla v1.2d, v5.2d, v16.2d
    fmla v2.2d, v6.2d, v16.2d
    fmla v3.2d, v7.2d, v16.2d
    stp q0, q1, [x2]
    stp q2, q3, [x2, #32]
    add x2, x2, #64
    sub x9, x9, #8
    cmp x9, #8
    b.hs Lf64mm_j8
Lf64mm_j2:
    cmp x9, #2
    b.lo Lf64mm_j1
    ldr q0, [x2]
    ldr q4, [x7], #16
    fmla v0.2d, v4.2d, v16.2d
    str q0, [x2], #16
    sub x9, x9, #2
    b Lf64mm_j2
Lf64mm_j1:
    cbz x9, Lf64mm_k_next
    ldr d0, [x2]
    ldr d4, [x7]
    fmadd d0, d4, d16, d0
    str d0, [x2]
Lf64mm_k_next:
    add x1, x1, x15
    subs x0, x0, #1
    b.ne Lf64mm_k
    add x10, x10, x15
    subs x3, x3, #1
    b.ne Lf64mm_i
    mov x0, #1
    ret
Lf64mm_bad:
    mov x0, #0
    ret

// double _rush_asm_f32_dot(const RushAsmBuf *x0_a, const RushAsmBuf *x1_b)
.p2align 4
.globl _rush_asm_f32_dot
_rush_asm_f32_dot:
    cbz x0, Lf32d_zero
    cbz x1, Lf32d_zero
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32d_zero
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32d_zero
    ldp x2, x3, [x0, #BUF_DATA_OFF]
    ldp x4, x5, [x1, #BUF_DATA_OFF]
    cbz x2, Lf32d_zero
    cbz x4, Lf32d_zero
    cmp x3, x5
    csel x6, x3, x5, lo
    cbz x6, Lf32d_zero
    movi v0.4s, #0
    movi v1.4s, #0
1:
    cmp x6, #8
    b.lo 2f
    ldp q2, q3, [x2], #32
    ldp q4, q5, [x4], #32
    fmla v0.4s, v2.4s, v4.4s
    fmla v1.4s, v3.4s, v5.4s
    sub x6, x6, #8
    b 1b
2:
    fadd v0.4s, v0.4s, v1.4s
3:
    cmp x6, #4
    b.lo 4f
    ldr q2, [x2], #16
    ldr q4, [x4], #16
    fmla v0.4s, v2.4s, v4.4s
    sub x6, x6, #4
    b 3b
4:
    fcvtl v2.2d, v0.2s
    fcvtl2 v3.2d, v0.4s
    fadd v2.2d, v2.2d, v3.2d
    faddp d0, v2.2d
5:
    cbz x6, 6f
    ldr s2, [x2], #4
    ldr s3, [x4], #4
    fcvt d2, s2
    fcvt d3, s3
    fmadd d0, d2, d3, d0
    sub x6, x6, #1
    b 5b
6:
    ret
Lf32d_zero:
    fmov d0, xzr
    ret

// int64_t _rush_asm_f32_matmul(const RushAsmBuf *x0_a, const RushAsmBuf *x1_b, RushAsmBuf *x2_out, int64_t x3_m, int64_t x4_k, int64_t x5_n)
.p2align 4
.globl _rush_asm_f32_matmul
_rush_asm_f32_matmul:
    cbz x0, Lf32mm_bad
    cbz x1, Lf32mm_bad
    cbz x2, Lf32mm_bad
    cmp x2, x0
    b.eq Lf32mm_bad
    cmp x2, x1
    b.eq Lf32mm_bad
    cmp x3, #0
    b.le Lf32mm_bad
    cmp x4, #0
    b.le Lf32mm_bad
    cmp x5, #0
    b.le Lf32mm_bad
    ldr x6, [x0, #BUF_ES_OFF]
    cmp x6, #4
    b.ne Lf32mm_bad
    ldr x6, [x1, #BUF_ES_OFF]
    cmp x6, #4
    b.ne Lf32mm_bad
    ldr x6, [x2, #BUF_ES_OFF]
    cmp x6, #4
    b.ne Lf32mm_bad
    ldp x6, x7, [x0, #BUF_DATA_OFF]
    cbz x6, Lf32mm_bad
    ldp x8, x9, [x1, #BUF_DATA_OFF]
    cbz x8, Lf32mm_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    cbz x10, Lf32mm_bad
    udiv x12, x7, x4
    cmp x12, x3
    b.lo Lf32mm_bad
    udiv x12, x9, x5
    cmp x12, x4
    b.lo Lf32mm_bad
    udiv x12, x11, x5
    cmp x12, x3
    b.lo Lf32mm_bad

    mul x12, x3, x5
    mov x13, x10
    movi v0.4s, #0
1:
    cmp x12, #4
    b.lo 2f
    str q0, [x13], #16
    sub x12, x12, #4
    b 1b
2:
    cbz x12, 3f
    str wzr, [x13], #4
    sub x12, x12, #1
    b 2b
3:
    lsl x14, x4, #2
    lsl x15, x5, #2
Lf32mm_i:
    mov x0, x4
    mov x1, x8
    mov x11, x6
    add x6, x6, x14
Lf32mm_k:
    ld1r {v16.4s}, [x11], #4
    mov x2, x10
    mov x7, x1
    mov x9, x5
Lf32mm_j8:
    cmp x9, #8
    b.lo Lf32mm_j4
    ldp q0, q1, [x2]
    ldp q4, q5, [x7], #32
    fmla v0.4s, v4.4s, v16.4s
    fmla v1.4s, v5.4s, v16.4s
    stp q0, q1, [x2], #32
    sub x9, x9, #8
    b Lf32mm_j8
Lf32mm_j4:
    cmp x9, #4
    b.lo Lf32mm_j1
    ldr q0, [x2]
    ldr q4, [x7], #16
    fmla v0.4s, v4.4s, v16.4s
    str q0, [x2], #16
    sub x9, x9, #4
    b Lf32mm_j4
Lf32mm_j1:
    cbz x9, Lf32mm_k_next
    ldr s0, [x2]
    ldr s4, [x7], #4
    fmadd s0, s4, s16, s0
    str s0, [x2], #4
    sub x9, x9, #1
    b Lf32mm_j1
Lf32mm_k_next:
    add x1, x1, x15
    subs x0, x0, #1
    b.ne Lf32mm_k
    add x10, x10, x15
    subs x3, x3, #1
    b.ne Lf32mm_i
    mov x0, #1
    ret
Lf32mm_bad:
    mov x0, #0
    ret
