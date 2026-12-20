#include "defs.inc"

// Expand count sorted (index:u32, word:u32) pairs into a dense, zero-
// initialized array of dim words. All offsets are in bytes. Input and
// output may be unaligned, but must be distinct. The output of a failed
// operation must be discarded. No pointers are exposed to the program.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_scatter32
_rush_io_scatter32:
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
.globl _rush_io_sparse_tile8
_rush_io_sparse_tile8:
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
