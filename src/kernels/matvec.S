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
    lsl x12, x12, #2
    add x12, x10, x12           // out_end
    mul x13, x3, x4
    lsl x13, x13, #2
    add x13, x6, x13            // a_end
    cmp x10, x13
    b.hs 10f
    cmp x6, x12
    b.lo Lf32mm_bad
10:
    mul x14, x4, x5
    lsl x14, x14, #2
    add x14, x8, x14            // b_end
    cmp x10, x14
    b.hs 11f
    cmp x8, x12
    b.lo Lf32mm_bad
11:
    // Pack env[48]: [0]=a_data, [8]=b_data, [16]=out_data, [24]=k, [32]=n
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x6, x8, [sp, #16]       // [16]=a, [24]=b
    stp x10, x4, [sp, #32]      // [32]=out, [40]=k
    str x5, [sp, #48]           // [48]=n
    mul x12, x3, x5
    mul x12, x12, x4            // work = m * k * n
    cmp x3, #4
    b.lo Lf32mm_seq
    movz x13, #0x8000
    cmp x12, x13
    b.lo Lf32mm_seq
    lsr x5, x3, #6
    cmp x5, #1
    mov x9, #1
    csel x5, x9, x5, lo         // chunk = max(1, m / 64)
    mov x0, x19
    adrp x1, Lf32mm_chunk@PAGE
    add x1, x1, Lf32mm_chunk@PAGEOFF
    add x2, sp, #16
    mov x4, x3
    mov x3, #0
    bl _rush_par_try_exec
    b Lf32mm_done
Lf32mm_seq:
    add x0, sp, #16
    mov x1, #0
    mov x2, x3
    bl Lf32mm_chunk
Lf32mm_done:
    mov x0, #1
    ldp x29, x30, [sp], #64
    ret
Lf32mm_bad:
    mov x0, #0
    ret

// Chunk fn(env x0, r_start x1, r_end x2) for f32_matmul
.p2align 4
Lf32mm_chunk:
    subs x3, x2, x1
    b.le Lf32mmc_ret
    ldp x6, x8, [x0, #0]
    ldp x10, x4, [x0, #16]
    ldr x5, [x0, #32]
    mul x9, x1, x4
    add x6, x6, x9, lsl #2
    mul x9, x1, x5
    add x10, x10, x9, lsl #2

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
Lf32mmc_ret:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_matvec(const RushAsmBuf *x0_w, const RushAsmBuf *x1_x, RushAsmBuf *x2_out, int64_t x3_rows, int64_t x4_cols)
.p2align 4
.globl _rush_asm_f32_matvec
_rush_asm_f32_matvec:
    cbz x0, Lf32mv_bad
    cbz x1, Lf32mv_bad
    cbz x2, Lf32mv_bad
    cmp x2, x0
    b.eq Lf32mv_bad
    cmp x2, x1
    b.eq Lf32mv_bad
    cmp x3, #0
    b.le Lf32mv_bad
    cmp x4, #0
    b.le Lf32mv_bad
    ldr x5, [x0, #BUF_ES_OFF]
    cmp x5, #4
    b.ne Lf32mv_bad
    ldr x5, [x1, #BUF_ES_OFF]
    cmp x5, #4
    b.ne Lf32mv_bad
    ldr x5, [x2, #BUF_ES_OFF]
    cmp x5, #4
    b.ne Lf32mv_bad
    ldp x6, x7, [x0, #BUF_DATA_OFF]
    cbz x6, Lf32mv_bad
    ldp x8, x9, [x1, #BUF_DATA_OFF]
    cbz x8, Lf32mv_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    cbz x10, Lf32mv_bad
    udiv x12, x7, x4
    cmp x12, x3
    b.lo Lf32mv_bad
    cmp x9, x4
    b.lo Lf32mv_bad
    cmp x11, x3
    b.lo Lf32mv_bad

    add x12, x10, x3, lsl #2    // out_end
    mul x13, x3, x4
    add x13, x6, x13, lsl #2    // w_end
    cmp x10, x13
    b.hs 1f
    cmp x6, x12
    b.lo Lf32mv_bad
1:
    add x14, x8, x4, lsl #2     // x_end
    cmp x10, x14
    b.hs 2f
    cmp x8, x12
    b.lo Lf32mv_bad
2:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x6, x8, [sp, #16]       // [16]=w_data, [24]=x_data
    stp x10, x4, [sp, #32]      // [32]=out_data, [40]=cols
    mul x12, x3, x4
    cmp x3, #8
    b.lo Lf32mv_seq
    cmp x12, #16384
    b.lo Lf32mv_seq
    lsr x5, x3, #6
    cmp x5, #4
    mov x9, #4
    csel x5, x9, x5, lo
    mov x0, x19
    adrp x1, Lf32mv_chunk@PAGE
    add x1, x1, Lf32mv_chunk@PAGEOFF
    add x2, sp, #16
    mov x4, x3
    mov x3, #0
    bl _rush_par_try_exec
    b Lf32mv_done
Lf32mv_seq:
    add x0, sp, #16
    mov x1, #0
    mov x2, x3
    bl Lf32mv_chunk
Lf32mv_done:
    mov x0, #1
    ldp x29, x30, [sp], #48
    ret
Lf32mv_bad:
    mov x0, #0
    ret

// Chunk fn(env x0, r_start x1, r_end x2) for f32_matvec
// 4-row unroll cuts x_data loads by 4x
.p2align 4
Lf32mv_chunk:
    subs x3, x2, x1
    b.le Lf32mvc_ret
    ldp x5, x17, [x0, #0]       // w_base, x_base
    ldp x14, x8, [x0, #16]      // out_base, cols
    lsl x9, x8, #2              // row_bytes = cols * 4
    mul x4, x1, x9
    add x5, x5, x4              // w_row
    add x14, x14, x1, lsl #2    // out_ptr

Lf32mvc_4rows:
    cmp x3, #4
    b.lo Lf32mvc_1row
    mov x10, x5
    add x11, x10, x9
    add x12, x11, x9
    add x13, x12, x9
    movi v0.4s, #0
    movi v1.4s, #0
    movi v2.4s, #0
    movi v3.4s, #0
    mov x15, x17
    mov x16, x8
1:
    cmp x16, #4
    b.lo 2f
    ldr q4, [x15], #16
    ldr q5, [x10], #16
    fmla v0.4s, v5.4s, v4.4s
    ldr q6, [x11], #16
    fmla v1.4s, v6.4s, v4.4s
    ldr q7, [x12], #16
    fmla v2.4s, v7.4s, v4.4s
    ldr q16, [x13], #16
    fmla v3.4s, v16.4s, v4.4s
    sub x16, x16, #4
    b 1b
2:
    faddp v0.4s, v0.4s, v0.4s
    faddp s0, v0.2s
    faddp v1.4s, v1.4s, v1.4s
    faddp s1, v1.2s
    faddp v2.4s, v2.4s, v2.4s
    faddp s2, v2.2s
    faddp v3.4s, v3.4s, v3.4s
    faddp s3, v3.2s
3:
    cbz x16, 4f
    ldr s4, [x15], #4
    ldr s5, [x10], #4
    fmadd s0, s5, s4, s0
    ldr s6, [x11], #4
    fmadd s1, s6, s4, s1
    ldr s7, [x12], #4
    fmadd s2, s7, s4, s2
    ldr s16, [x13], #4
    fmadd s3, s16, s4, s3
    sub x16, x16, #1
    b 3b
4:
    stp s0, s1, [x14], #8
    stp s2, s3, [x14], #8
    add x5, x5, x9, lsl #2
    sub x3, x3, #4
    b Lf32mvc_4rows

Lf32mvc_1row:
    cbz x3, Lf32mvc_ret
    mov x10, x5
    mov x15, x17
    mov x16, x8
    movi v0.4s, #0
    movi v1.4s, #0
5:
    cmp x16, #8
    b.lo 6f
    ldp q4, q5, [x15], #32
    ldp q6, q7, [x10], #32
    fmla v0.4s, v6.4s, v4.4s
    fmla v1.4s, v7.4s, v5.4s
    sub x16, x16, #8
    b 5b
6:
    fadd v0.4s, v0.4s, v1.4s
7:
    cmp x16, #4
    b.lo 8f
    ldr q4, [x15], #16
    ldr q6, [x10], #16
    fmla v0.4s, v6.4s, v4.4s
    sub x16, x16, #4
    b 7b
8:
    faddp v0.4s, v0.4s, v0.4s
    faddp s0, v0.2s
9:
    cbz x16, 10f
    ldr s4, [x15], #4
    ldr s6, [x10], #4
    fmadd s0, s6, s4, s0
    sub x16, x16, #1
    b 9b
10:
    str s0, [x14], #4
    add x5, x5, x9
    sub x3, x3, #1
    b Lf32mvc_1row
Lf32mvc_ret:
    mov x0, #0
    ret

// Shared validation & dispatch for GGML quantized matvec (Q8_0: bs=34, Q4_0: bs=18)
// int64_t _rush_asm_q8_0_matvec(u8_buf w, f32_buf x, f32_buf out, rows, cols)
.p2align 4
.globl _rush_asm_q8_0_matvec
_rush_asm_q8_0_matvec:
    mov x15, #34                // block_bytes = 34
    adrp x16, Lq8mv_chunk@PAGE
    add x16, x16, Lq8mv_chunk@PAGEOFF
    b Lqmv_entry

.p2align 4
.globl _rush_asm_q4_0_matvec
_rush_asm_q4_0_matvec:
    mov x15, #18                // block_bytes = 18
    adrp x16, Lq4mv_chunk@PAGE
    add x16, x16, Lq4mv_chunk@PAGEOFF

Lqmv_entry:
    cbz x0, Lqmv_bad
    cbz x1, Lqmv_bad
    cbz x2, Lqmv_bad
    cmp x2, x0
    b.eq Lqmv_bad
    cmp x2, x1
    b.eq Lqmv_bad
    cmp x3, #0
    b.le Lqmv_bad
    cmp x4, #0
    b.le Lqmv_bad
    tst x4, #31                 // GGML block size = 32
    b.ne Lqmv_bad
    ldr x5, [x0, #BUF_ES_OFF]
    cmp x5, #1
    b.ne Lqmv_bad
    ldr x5, [x1, #BUF_ES_OFF]
    cmp x5, #4
    b.ne Lqmv_bad
    ldr x5, [x2, #BUF_ES_OFF]
    cmp x5, #4
    b.ne Lqmv_bad
    ldp x6, x7, [x0, #BUF_DATA_OFF]
    cbz x6, Lqmv_bad
    ldp x8, x9, [x1, #BUF_DATA_OFF]
    cbz x8, Lqmv_bad
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    cbz x10, Lqmv_bad
    lsr x12, x4, #5             // nblocks = cols >> 5
    mul x13, x12, x15           // row_bytes = nblocks * block_bytes
    udiv x14, x7, x13
    cmp x14, x3
    b.lo Lqmv_bad
    cmp x9, x4
    b.lo Lqmv_bad
    cmp x11, x3
    b.lo Lqmv_bad

    add x14, x10, x3, lsl #2    // out_end
    mul x17, x3, x13
    add x17, x6, x17            // w_end
    cmp x10, x17
    b.hs 1f
    cmp x6, x14
    b.lo Lqmv_bad
1:
    add x17, x8, x4, lsl #2     // x_end
    cmp x10, x17
    b.hs 2f
    cmp x8, x14
    b.lo Lqmv_bad
2:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x6, x8, [sp, #16]       // [16]=w_data, [24]=x_data
    stp x10, x12, [sp, #32]     // [32]=out_data, [40]=nblocks
    str x13, [sp, #48]          // [48]=row_bytes
    mul x14, x3, x4
    cmp x3, #8
    b.lo 3f
    cmp x14, #16384
    b.lo 3f
    lsr x5, x3, #6
    cmp x5, #4
    mov x9, #4
    csel x5, x9, x5, lo
    mov x0, x19
    mov x1, x16
    add x2, sp, #16
    mov x4, x3
    mov x3, #0
    bl _rush_par_try_exec
    b 4f
3:
    add x0, sp, #16
    mov x1, #0
    mov x2, x3
    blr x16
4:
    mov x0, #1
    ldp x29, x30, [sp], #64
    ret
Lqmv_bad:
    mov x0, #0
    ret

// Q8_0 block (34B: fp16 d + 32 x i8) matvec chunk
.p2align 4
Lq8mv_chunk:
    subs x3, x2, x1
    b.le 9f
    ldp x4, x5, [x0, #0]        // w_base, x_base
    ldp x6, x7, [x0, #16]       // out_base, nblocks
    ldr x8, [x0, #32]           // row_bytes
    mul x9, x1, x8
    add x4, x4, x9              // wp_row
    add x6, x6, x1, lsl #2      // out_ptr
1:
    mov x10, x4                 // wp
    mov x11, x5                 // xp
    mov x12, x7                 // blk_rem
    fmov s0, wzr                // row sum
2:
    ldrh w9, [x10], #2
    fmov s6, w9
    fcvt s6, h6                 // d (f32)
    ldp q16, q17, [x10], #32

    sxtl v18.8h, v16.8b
    sxtl2 v19.8h, v16.16b
    sxtl v20.4s, v18.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v18.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmul v2.4s, v20.4s, v4.4s
    fmul v3.4s, v21.4s, v5.4s

    sxtl v20.4s, v19.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v19.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    sxtl v18.8h, v17.8b
    sxtl2 v19.8h, v17.16b
    sxtl v20.4s, v18.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v18.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    sxtl v20.4s, v19.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v19.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    fadd v2.4s, v2.4s, v3.4s
    faddp v2.4s, v2.4s, v2.4s
    faddp s2, v2.2s
    fmadd s0, s2, s6, s0
    subs x12, x12, #1
    b.ne 2b

    str s0, [x6], #4
    add x4, x4, x8
    subs x3, x3, #1
    b.ne 1b
9:
    mov x0, #0
    ret

// Q4_0 block (18B: fp16 d + 16 packed bytes = low nibbles 0..15, high nibbles 16..31) matvec chunk
.p2align 4
Lq4mv_chunk:
    subs x3, x2, x1
    b.le 9f
    ldp x4, x5, [x0, #0]        // w_base, x_base
    ldp x6, x7, [x0, #16]       // out_base, nblocks
    ldr x8, [x0, #32]           // row_bytes
    mul x9, x1, x8
    add x4, x4, x9
    add x6, x6, x1, lsl #2
    movi v22.16b, #0x0F
    movi v23.16b, #8
1:
    mov x10, x4
    mov x11, x5
    mov x12, x7
    fmov s0, wzr
2:
    ldrh w9, [x10], #2
    fmov s6, w9
    fcvt s6, h6                 // d (f32)
    ldr q24, [x10], #16
    and v16.16b, v24.16b, v22.16b
    sub v16.16b, v16.16b, v23.16b
    ushr v17.16b, v24.16b, #4
    sub v17.16b, v17.16b, v23.16b

    sxtl v18.8h, v16.8b
    sxtl2 v19.8h, v16.16b
    sxtl v20.4s, v18.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v18.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmul v2.4s, v20.4s, v4.4s
    fmul v3.4s, v21.4s, v5.4s

    sxtl v20.4s, v19.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v19.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    sxtl v18.8h, v17.8b
    sxtl2 v19.8h, v17.16b
    sxtl v20.4s, v18.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v18.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    sxtl v20.4s, v19.4h
    scvtf v20.4s, v20.4s
    sxtl2 v21.4s, v19.8h
    scvtf v21.4s, v21.4s
    ldp q4, q5, [x11], #32
    fmla v2.4s, v20.4s, v4.4s
    fmla v3.4s, v21.4s, v5.4s

    fadd v2.4s, v2.4s, v3.4s
    faddp v2.4s, v2.4s, v2.4s
    faddp s2, v2.2s
    fmadd s0, s2, s6, s0
    subs x12, x12, #1
    b.ne 2b

    str s0, [x6], #4
    add x4, x4, x8
    subs x3, x3, #1
    b.ne 1b
9:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_rms_norm(const RushAsmBuf *x0_x, const RushAsmBuf *x1_w, int64_t x2_eps_bits, RushAsmBuf *x3_out)
.p2align 4
.globl _rush_asm_f32_rms_norm
_rush_asm_f32_rms_norm:
    cbz x0, Lf32rn_bad
    cbz x1, Lf32rn_bad
    cbz x3, Lf32rn_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32rn_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32rn_bad
    ldr x9, [x3, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32rn_bad
    ldp x4, x5, [x0, #BUF_DATA_OFF]
    cbz x4, Lf32rn_bad
    cmp x5, #0
    b.le Lf32rn_bad
    ldp x6, x7, [x1, #BUF_DATA_OFF]
    cbz x6, Lf32rn_bad
    cmp x7, x5
    b.lo Lf32rn_bad
    ldp x8, x9, [x3, #BUF_DATA_OFF]
    cbz x8, Lf32rn_bad
    cmp x9, x5
    b.lo Lf32rn_bad

    // Pass 1: NEON f32 sqsum -> f64 sum
    mov x10, x4
    mov x11, x5
    movi v0.4s, #0
    movi v1.4s, #0
1:
    cmp x11, #8
    b.lo 2f
    ldp q2, q3, [x10], #32
    fmla v0.4s, v2.4s, v2.4s
    fmla v1.4s, v3.4s, v3.4s
    sub x11, x11, #8
    b 1b
2:
    fadd v0.4s, v0.4s, v1.4s
3:
    cmp x11, #4
    b.lo 4f
    ldr q2, [x10], #16
    fmla v0.4s, v2.4s, v2.4s
    sub x11, x11, #4
    b 3b
4:
    fcvtl v2.2d, v0.2s
    fcvtl2 v3.2d, v0.4s
    fadd v2.2d, v2.2d, v3.2d
    faddp d0, v2.2d
5:
    cbz x11, 6f
    ldr s2, [x10], #4
    fcvt d2, s2
    fmadd d0, d2, d2, d0
    sub x11, x11, #1
    b 5b
6:
    ucvtf d1, x5
    fdiv d0, d0, d1
    fmov d2, x2                 // eps
    fadd d0, d0, d2
    fsqrt d0, d0
    fmov d3, #1.0
    fdiv d0, d3, d0
    fcvt s0, d0
    dup v0.4s, v0.s[0]

    // Pass 2: out[i] = x[i] * w[i] * inv_rms
    mov x11, x5
7:
    cmp x11, #8
    b.lo 8f
    ldp q2, q3, [x4], #32
    ldp q4, q5, [x6], #32
    fmul v2.4s, v2.4s, v4.4s
    fmul v3.4s, v3.4s, v5.4s
    fmul v2.4s, v2.4s, v0.4s
    fmul v3.4s, v3.4s, v0.4s
    stp q2, q3, [x8], #32
    sub x11, x11, #8
    b 7b
8:
    cmp x11, #4
    b.lo 9f
    ldr q2, [x4], #16
    ldr q4, [x6], #16
    fmul v2.4s, v2.4s, v4.4s
    fmul v2.4s, v2.4s, v0.4s
    str q2, [x8], #16
    sub x11, x11, #4
    b 8b
9:
    cbz x11, 10f
    ldr s2, [x4], #4
    ldr s4, [x6], #4
    fmul s2, s2, s4
    fmul s2, s2, s0
    str s2, [x8], #4
    sub x11, x11, #1
    b 9b
10:
    mov x0, #1
    ret
Lf32rn_bad:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_softmax(const RushAsmBuf *x0_x, RushAsmBuf *x1_out)
.p2align 4
.globl _rush_asm_f32_softmax
_rush_asm_f32_softmax:
    cbz x0, Lf32sm_bad
    cbz x1, Lf32sm_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sm_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sm_bad
    ldp x2, x3, [x0, #BUF_DATA_OFF]
    cbz x2, Lf32sm_bad
    cmp x3, #0
    b.le Lf32sm_bad
    ldp x4, x5, [x1, #BUF_DATA_OFF]
    cbz x4, Lf32sm_bad
    cmp x5, x3
    b.lo Lf32sm_bad

    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp d8, d9, [sp, #48]

    mov x19, x2                 // x_data
    mov x20, x4                 // out_data
    mov x21, x3                 // n

    // Pass 1: NEON max
    ldr s0, [x19]
    dup v0.4s, v0.s[0]
    mov x9, x19
    mov x10, x21
1:
    cmp x10, #4
    b.lo 2f
    ldr q1, [x9], #16
    fmax v0.4s, v0.4s, v1.4s
    sub x10, x10, #4
    b 1b
2:
    fmaxv s0, v0.4s
3:
    cbz x10, 4f
    ldr s1, [x9], #4
    fmax s0, s0, s1
    sub x10, x10, #1
    b 3b
4:
    fcvt d8, s0                 // max_val (f64)
    fmov d9, xzr                // sum (f64)
    mov x22, #0
5:
    ldr s0, [x19, x22, lsl #2]
    fcvt d0, s0
    fsub d0, d0, d8
    bl _exp
    fadd d9, d9, d0
    fcvt s0, d0
    str s0, [x20, x22, lsl #2]
    add x22, x22, #1
    cmp x22, x21
    b.lo 5b

    // Pass 3: out *= 1 / sum
    fmov d1, #1.0
    fdiv d0, d1, d9
    fcvt s0, d0
    dup v0.4s, v0.s[0]
    mov x9, x20
    mov x10, x21
6:
    cmp x10, #8
    b.lo 7f
    ldp q1, q2, [x9]
    fmul v1.4s, v1.4s, v0.4s
    fmul v2.4s, v2.4s, v0.4s
    stp q1, q2, [x9], #32
    sub x10, x10, #8
    b 6b
7:
    cmp x10, #4
    b.lo 8f
    ldr q1, [x9]
    fmul v1.4s, v1.4s, v0.4s
    str q1, [x9], #16
    sub x10, x10, #4
    b 7b
8:
    cbz x10, 9f
    ldr s1, [x9]
    fmul s1, s1, s0
    str s1, [x9], #4
    sub x10, x10, #1
    b 8b
9:
    mov x0, #1
    ldp d8, d9, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
Lf32sm_bad:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_swiglu(const RushAsmBuf *x0_gate, const RushAsmBuf *x1_up, RushAsmBuf *x2_out)
.p2align 4
.globl _rush_asm_f32_swiglu
_rush_asm_f32_swiglu:
    cbz x0, Lf32sw_bad
    cbz x1, Lf32sw_bad
    cbz x2, Lf32sw_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldp x3, x4, [x0, #BUF_DATA_OFF]
    cbz x3, Lf32sw_bad
    cmp x4, #0
    b.le Lf32sw_bad
    ldp x5, x6, [x1, #BUF_DATA_OFF]
    cbz x5, Lf32sw_bad
    cmp x6, x4
    b.lo Lf32sw_bad
    ldp x7, x8, [x2, #BUF_DATA_OFF]
    cbz x7, Lf32sw_bad
    cmp x8, x4
    b.lo Lf32sw_bad

    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp d8, d9, [sp, #48]
    mov x19, x3                 // gate
    mov x20, x5                 // up
    mov x21, x7                 // out
    mov x22, x4                 // n
Lf32sw_loop:
    ldr s8, [x19], #4
    ldr s9, [x20], #4
    fcvt d8, s8                 // g
    fneg d0, d8
    bl _exp
    fmov d1, #1.0
    fadd d0, d0, d1
    fdiv d0, d8, d0             // silu(g)
    fcvt d9, s9                 // u
    fmul d0, d0, d9
    fcvt s0, d0
    str s0, [x21], #4
    subs x22, x22, #1
    b.ne Lf32sw_loop

    mov x0, #1
    ldp d8, d9, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
Lf32sw_bad:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_axpy(RushAsmBuf *x0_dst, const RushAsmBuf *x1_x, int64_t x2_alpha_bits)
.p2align 4
.globl _rush_asm_f32_axpy
_rush_asm_f32_axpy:
    cbz x0, Lf32ax_bad
    cbz x1, Lf32ax_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32ax_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32ax_bad
    ldp x3, x4, [x0, #BUF_DATA_OFF]
    cbz x3, Lf32ax_bad
    ldp x5, x6, [x1, #BUF_DATA_OFF]
    cbz x5, Lf32ax_bad
    cmp x4, x6
    csel x4, x4, x6, lo         // n = min(len(dst), len(x))
    cbz x4, Lf32ax_ok
    fmov d0, x2
    fcvt s0, d0
    dup v0.4s, v0.s[0]
1:
    cmp x4, #8
    b.lo 2f
    ldp q1, q2, [x3]
    ldp q3, q4, [x5], #32
    fmla v1.4s, v3.4s, v0.4s
    fmla v2.4s, v4.4s, v0.4s
    stp q1, q2, [x3], #32
    sub x4, x4, #8
    b 1b
2:
    cmp x4, #4
    b.lo 3f
    ldr q1, [x3]
    ldr q3, [x5], #16
    fmla v1.4s, v3.4s, v0.4s
    str q1, [x3], #16
    sub x4, x4, #4
    b 2b
3:
    cbz x4, Lf32ax_ok
    ldr s1, [x3]
    ldr s3, [x5], #4
    fmadd s1, s3, s0, s1
    str s1, [x3], #4
    sub x4, x4, #1
    b 3b
Lf32ax_ok:
    mov x0, #1
    ret
Lf32ax_bad:
    mov x0, #0
    ret

// int64_t _rush_asm_f32_rope(RushAsmBuf *x0_x, i64 x1_n_heads, i64 x2_head_dim, i64 x3_pos, i64 x4_base_bits, i64 x5_neox)
.p2align 4
.globl _rush_asm_f32_rope
_rush_asm_f32_rope:
    cbz x0, Lf32rp_bad
    cmp x1, #0
    b.le Lf32rp_bad
    cmp x2, #0
    b.le Lf32rp_bad
    tst x2, #1
    b.ne Lf32rp_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32rp_bad
    ldp x6, x7, [x0, #BUF_DATA_OFF]
    cbz x6, Lf32rp_bad
    mul x9, x1, x2
    cmp x7, x9
    b.lo Lf32rp_bad
    fmov d0, x4
    fcmp d0, #0.0
    b.le Lf32rp_bad

    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp d8, d9, [sp, #64]
    stp d10, d11, [sp, #80]

    mov x19, x6                 // x_data
    mov x20, x1                 // n_heads
    mov x21, x2                 // head_dim
    lsr x22, x2, #1             // half = head_dim / 2
    mov x23, x5                 // neox
    scvtf d8, x3                // pos (f64)
    fmov d9, d0                 // base (f64)
    mov x24, #0                 // pair = 0
Lf32rp_pair:
    cmp x24, x22
    b.hs Lf32rp_ok
    // exponent = (2 * pair) / head_dim
    lsl x9, x24, #1
    ucvtf d1, x9
    ucvtf d2, x21
    fdiv d1, d1, d2
    fmov d0, d9
    bl _pow                     // base ^ exp
    fdiv d10, d8, d0            // theta = pos / freq
    fmov d0, d10
    bl _cos
    fmov d11, d0                // c = cos(theta)
    fmov d0, d10
    bl _sin
    fmov d10, d0                // s = sin(theta)

    mov x9, x19                 // head_ptr = x_data
    mov x10, x20                // h_rem = n_heads
    lsl x11, x21, #2            // head_bytes = head_dim * 4
    cbnz x23, Lf32rp_neox
    // Standard interleaved pair (2*pair, 2*pair + 1)
    add x9, x9, x24, lsl #3     // + pair * 8
1:
    ldp s0, s1, [x9]
    fcvt d0, s0
    fcvt d1, s1
    fmul d2, d0, d11
    fmsub d2, d1, d10, d2       // x0*c - x1*s
    fmul d3, d0, d10
    fmadd d3, d1, d11, d3       // x0*s + x1*c
    fcvt s0, d2
    fcvt s1, d3
    stp s0, s1, [x9]
    add x9, x9, x11
    subs x10, x10, #1
    b.ne 1b
    b Lf32rp_next
Lf32rp_neox:
    // Half-split NeoX pair (pair, pair + half)
    add x9, x9, x24, lsl #2     // + pair * 4
    lsl x12, x22, #2            // half_bytes = half * 4
2:
    ldr s0, [x9]
    ldr s1, [x9, x12]
    fcvt d0, s0
    fcvt d1, s1
    fmul d2, d0, d11
    fmsub d2, d1, d10, d2
    fmul d3, d0, d10
    fmadd d3, d1, d11, d3
    fcvt s0, d2
    fcvt s1, d3
    str s0, [x9]
    str s1, [x9, x12]
    add x9, x9, x11
    subs x10, x10, #1
    b.ne 2b
Lf32rp_next:
    add x24, x24, #1
    b Lf32rp_pair
Lf32rp_ok:
    mov x0, #1
    ldp d10, d11, [sp, #80]
    ldp d8, d9, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
Lf32rp_bad:
    mov x0, #0
    ret
