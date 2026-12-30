#include "packed.inc"

// Expand count sorted (index:u32, word:u32) pairs into a dense, zero-
// initialized array of dim words. All offsets are in bytes. Input and
// output may be unaligned, but must be distinct. The output of a failed
// operation must be discarded. No pointers are exposed to the program.
.text
.p2align 4
FUNC rk_io_scatter32
    cbz x0, Ls_bad
    cbz x3, Ls_bad
    cmp x0, x3
    b.eq Ls_bad
    ldp x8, x9, [x0]
    subs x9, x9, x1
    b.lo Ls_bad
    lsr x9, x9, #3
    cmp x9, x2
    b.lo Ls_bad
    ldp x10, x11, [x3]
    subs x11, x11, x4
    b.lo Ls_bad
    lsr x11, x11, #2
    cmp x11, x5
    b.lo Ls_bad
    cmp x2, x5
    b.hi Ls_bad
    add x8, x8, x1
    add x10, x10, x4
    // A full strictly sorted row must contain exactly 0..dim-1.
    // Validate four indices at a time and write values without clearing.
    cmp x2, x5
    b.ne Ls_sparse
    mov x9, #0
    cmp x2, #4
    b.lo 7f
    mov x11, #1
    lsl x11, x11, #32
    fmov d0, x11
    mov x12, #2
    add x11, x11, x12, lsl #32
    add x11, x11, #2
    mov v0.d[1], x11
    movi v1.4s, #4
Ls_full:
    ld2 {v2.4s, v3.4s}, [x8], #32
    cmeq v2.4s, v2.4s, v0.4s
    uminv s2, v2.4s
    fmov w11, s2
    cbz w11, Ls_bad
    add x11, x10, x9, lsl #2
    str q3, [x11]
    add v0.4s, v0.4s, v1.4s
    add x9, x9, #4
    sub x2, x2, #4
    cmp x2, #4
    b.hs Ls_full
    cbz x2, 9f
    b 8f
Ls_sparse:
    mov x11, x10
    mov x12, x5
    movi v0.16b, #0
    cmp x12, #32
    b.lo 2f
1:
    stp q0, q0, [x11]
    stp q0, q0, [x11, #32]
    stp q0, q0, [x11, #64]
    stp q0, q0, [x11, #96]
    add x11, x11, #128
    sub x12, x12, #32
    cmp x12, #32
    b.hs 1b
2:
    tbz x12, #4, 3f
    stp q0, q0, [x11], #32
    stp q0, q0, [x11], #32
3:
    tbz x12, #3, 4f
    stp q0, q0, [x11], #32
4:
    tbz x12, #2, 5f
    str q0, [x11], #16
5:
    tbz x12, #1, 6f
    str xzr, [x11], #8
6:
    tbz x12, #0, 7f
    str wzr, [x11]
7:
    cbz x2, 9f
    mov x9, #0
8:
    ldp w11, w12, [x8], #8
    cmp x11, x9
    b.lo Ls_bad
    cmp x11, x5
    b.hs Ls_bad
    add x9, x11, #1
    str w12, [x10, x11, lsl #2]
    subs x2, x2, #1
    b.ne 8b
9:
    mov x0, #0
    ret
Ls_bad:
    mov x0, #-22
    ret

// Scatter sorted (u32,f32) pairs directly into a fresh SDOT matrix row.
// Missing elements are untouched and must already be zero. The exact
// four-way f64 norm reduction and f32 packing match unit8 + tile8 for
// dimensions divisible by four. Return a scale, or -1 for bad arguments.
// (pairs, offset, count, matrix, row, pitch, dim)
.p2align 4
FUNC rk_io_sparse_tile8
    cbz x0, Lst_bad
    cbz x3, Lst_bad
    cmp x0, x3
    b.eq Lst_bad
    cmp x4, x5
    b.hs Lst_bad
    lsr x7, x5, #31
    cbnz x7, Lst_bad
    cbz x6, Lst_bad
    tst x6, #3
    b.ne Lst_bad
    lsr x7, x6, #17
    cbnz x7, Lst_bad
    cmp x2, x6
    b.hi Lst_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lst_bad
    lsr x9, x9, #3
    cmp x9, x2
    b.lo Lst_bad
    ldp x10, x11, [x3, #BUF_DATA_OFF]
    mul x12, x5, x6
    cmp x11, x12
    b.lo Lst_bad
    cbz x2, Lst_zero
    add x8, x8, x1
    add x10, x10, x4, lsl #2
    sub sp, sp, #32
    stp xzr, xzr, [sp]
    stp xzr, xzr, [sp, #16]
    mov x9, x8
    mov x11, x2
    mov x13, #0
    fmov s2, wzr
1:
    ldp w12, w14, [x9], #8
    cmp x12, x13
    b.lo Lst_drop
    cmp x12, x6
    b.hs Lst_drop
    add x13, x12, #1
    and x12, x12, #3
    fmov s3, w14
    ldr d0, [sp, x12, lsl #3]
    fabs s3, s3
    fmax s2, s2, s3
    fcvt d3, s3
    fmadd d0, d3, d3, d0
    str d0, [sp, x12, lsl #3]
    subs x11, x11, #1
    b.ne 1b
    ldp q0, q1, [sp], #32
    faddp v0.2d, v0.2d, v1.2d
    faddp d0, v0.2d
    movz x11, #0x43AC
    movk x11, #0xD1D2, lsl #16
    movk x11, #0x725D, lsl #32
    movk x11, #0x3C32, lsl #48
    fmov d1, x11
    fcmp d0, d1
    b.le Lst_zero
    fmov w11, s2
    lsr w11, w11, #23
    cmp w11, #255
    b.eq Lst_zero
    fsqrt d0, d0
    fcvt d2, s2
    mov w11, #127
    scvtf d3, w11
    fmul d0, d0, d3
    fdiv d4, d3, d2
    fdiv d6, d2, d0
    fcvt s4, d4
    fcvt s6, d6
    mov w13, #-127
2:
    ldp w12, w14, [x8], #8
    cmp x12, x6
    b.hs Lst_bad
    fmov s3, w14
    fmul s3, s3, s4
    bic x15, x12, #3
    and x12, x12, #3
    madd x15, x15, x5, x12
    fcvtas w14, s3
    cmp w14, w11
    csel w14, w14, w11, lt
    cmp w14, w13
    csel w14, w14, w13, gt
    strb w14, [x10, x15]
    subs x2, x2, #1
    b.ne 2b
    fcvt d0, s6
    ret
Lst_drop:
    add sp, sp, #32
Lst_bad:
    fmov d0, #-1.0
    ret
Lst_zero:
    fmov d0, xzr
    ret

// Signed byte matrix, stored as [columns / 4][pitch][4]. Each occupied
// query group produces one SDOT per four rows. The accumulator is exact up
// to 131068 signed-byte products, including -128 * -128. Apple Silicon.
// tile8(input, byte_offset, matrix, row, pitch, dimensions) -> 0 or -22.
.text
.p2align 4
FUNC rk_io_tile8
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
FUNC rk_io_tile8x4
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
FUNC rk_io_matvec8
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
