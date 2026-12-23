// Matrix product with NEON on the packed forms of kernels_gemm.inc, one thread: the whole
// product for machines without SME2, and the pieces for threads that have no matrix unit.
//
// The kernel multiplies 6 rows (the last 4 of a panel) by 64 bytes of a row of C: 24
// accumulators, one factor of A to a lane. With 16 accumulators only, the latency of four
// cycles leaves no slack and one operation in eight is lost.
// The sums of 16 rows by one strip stand in a buffer of 4 KiB on the stack, which begins as
// zeros or as the block of C. A piece of SUB steps after the other goes on from them, so the
// data stays in the L1 cache.
#include "kernels.inc"
#include "kernels_gemm.inc"

.set SUB, 256                           // steps whose panel and quarter of a strip fit L1
.set TILE_ROW, STRIP                    // bytes from row to row in the buffer

// ---- 6 or 4 rows x 64 bytes ----------------------------------------------------------

// One row: accumulators v\a.., factor in lane \l of v\f, pieces of B in v0..v3
.macro ROW_SUM t, a, b, c, d, f, l
.ifc \t, f32
    fmla v\a\().4s, v0.4s, v\f\().s[\l]
    fmla v\b\().4s, v1.4s, v\f\().s[\l]
    fmla v\c\().4s, v2.4s, v\f\().s[\l]
    fmla v\d\().4s, v3.4s, v\f\().s[\l]
.endif
.ifc \t, f64
    fmla v\a\().2d, v0.2d, v\f\().d[\l]
    fmla v\b\().2d, v1.2d, v\f\().d[\l]
    fmla v\c\().2d, v2.2d, v\f\().d[\l]
    fmla v\d\().2d, v3.2d, v\f\().d[\l]
.endif
.ifc \t, i8
    sdot v\a\().4s, v0.16b, v\f\().4b[\l]
    sdot v\b\().4s, v1.16b, v\f\().4b[\l]
    sdot v\c\().4s, v2.16b, v\f\().4b[\l]
    sdot v\d\().4s, v3.16b, v\f\().4b[\l]
.endif
.endm

// x9 the first of the rows in the panel, x10 strip: step \i of the unrolled loop
.macro STEP t, rows, i
    ldp q0, q1, [x10]
    ldp q2, q3, [x10, #32]
    add x10, x10, #STRIP
.ifc \t, f64
    ldp q4, q5, [x9, #128 * \i]
    ROW_SUM \t, 16, 17, 18, 19, 4, 0
    ROW_SUM \t, 20, 21, 22, 23, 4, 1
    ROW_SUM \t, 24, 25, 26, 27, 5, 0
    ROW_SUM \t, 28, 29, 30, 31, 5, 1
.if \rows == 6
    ldr q6, [x9, #128 * \i + 32]
    ROW_SUM \t, 8, 9, 10, 11, 6, 0
    ROW_SUM \t, 12, 13, 14, 15, 6, 1
.endif
.else
    ldur q4, [x9, #64 * \i]
    ROW_SUM \t, 16, 17, 18, 19, 4, 0
    ROW_SUM \t, 20, 21, 22, 23, 4, 1
    ROW_SUM \t, 24, 25, 26, 27, 4, 2
    ROW_SUM \t, 28, 29, 30, 31, 4, 3
.if \rows == 6
    ldr d5, [x9, #64 * \i + 16]
    ROW_SUM \t, 8, 9, 10, 11, 5, 0
    ROW_SUM \t, 12, 13, 14, 15, 5, 1
.endif
.endif
.endm

// x11 steps from the sums at x14 back to them. Labels 61 to 64 are used
.macro ROWS t, rows
    TILE ldp, \rows
    lsr x15, x11, #2
    cbz x15, 62f
61: STEP \t, \rows, 0
    STEP \t, \rows, 1
    STEP \t, \rows, 2
    STEP \t, \rows, 3
    add x9, x9, #4 * STEP_A
    subs x15, x15, #1
    b.ne 61b
62: ands x15, x11, #3
    b.eq 64f
63: STEP \t, \rows, 0
    add x9, x9, #STEP_A
    subs x15, x15, #1
    b.ne 63b
64: TILE stp, \rows
.endm

.macro TILE op, rows
    \op q16, q17, [x14]
    \op q18, q19, [x14, #32]
    \op q20, q21, [x14, #TILE_ROW]
    \op q22, q23, [x14, #TILE_ROW + 32]
    \op q24, q25, [x14, #2 * TILE_ROW]
    \op q26, q27, [x14, #2 * TILE_ROW + 32]
    \op q28, q29, [x14, #3 * TILE_ROW]
    \op q30, q31, [x14, #3 * TILE_ROW + 32]
.if \rows == 6
    add x16, x14, #4 * TILE_ROW
    \op q8, q9, [x16]
    \op q10, q11, [x16, #32]
    \op q12, q13, [x16, #TILE_ROW]
    \op q14, q15, [x16, #TILE_ROW + 32]
.endif
.endm

.macro ROUTINES t
.ifc \t, f64
    .set STEP_A, 128
.else
    .set STEP_A, 64
.endif

// The block of up to 16 rows and one strip.
// x0 panel, x1 strip, x2 steps, x3 rows (1..16), x4 bytes of the columns (1..256),
// x5 C, x6 stride in bytes, x7 = 1 to go on from C, 0 to begin with zeros
LOCAL Ltile_\t
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #PANEL_ROWS * TILE_ROW
    movi v0.2d, #0
    mov x9, sp
    mov x10, #PANEL_ROWS * TILE_ROW
1:  stp q0, q0, [x9]
    stp q0, q0, [x9, #32]
    stp q0, q0, [x9, #64]
    stp q0, q0, [x9, #96]
    add x9, x9, #128
    subs x10, x10, #128
    b.ne 1b
    cbz x7, 2f
    mov x9, sp
    mov x10, x5
    mov x14, x3
11: COPY_BYTES x9, x10, x4, x11, w12, x13
    add x9, x9, #TILE_ROW
    add x10, x10, x6
    subs x14, x14, #1
    b.ne 11b
    // x11 = steps of this piece, x12 row, x13 column in bytes
2:  mov x11, #SUB
    cmp x2, x11
    csel x11, x2, x11, lo
    mov x13, #0
3:  mov x12, #0
4:
.ifc \t, f64
    add x9, x0, x12, lsl #3
.else
    add x9, x0, x12, lsl #2
.endif
    add x10, x1, x13
    add x14, x13, x12, lsl #8
    add x14, sp, x14
    sub x15, x3, x12
    cmp x15, #4
    b.ls 5f
    ROWS \t, 6
    add x12, x12, #6
    b 6f
5:  ROWS \t, 4
    add x12, x12, #4
6:  cmp x3, x12
    b.hi 4b
    add x13, x13, #64
    cmp x4, x13
    b.hi 3b
.ifc \t, f64
    add x0, x0, x11, lsl #7
.else
    add x0, x0, x11, lsl #6
.endif
    add x1, x1, x11, lsl #8
    subs x2, x2, x11
    b.ne 2b
    mov x9, sp
12: COPY_BYTES x5, x9, x4, x11, w12, x13
    add x9, x9, #TILE_ROW
    add x5, x5, x6
    subs x3, x3, #1
    b.ne 12b
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret

// x0 m, x1 n, x2 k, x3 packed A, x4 packed B, x5 beta, x6 C, x7 stride: C = beta*C + A*B
FUNC rk_gemm_\t\()_block_neon
    cbz x0, 9f
    cbz x1, 9f
    cbz x2, 9f
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    SAVE_D8_D15
    BLOCK_SETUP \t
    // x19 rows, x20 bytes of the columns, x21 steps, x22 panel, x23 strips, x24 add, x25 C, x26 stride, x27 bytes of a panel
1:  mov x28, #0
2:  mov x0, x22
    lsr x9, x28, #8
    lsl x10, x21, #8
    madd x1, x9, x10, x23
    mov x2, x21
    mov x3, #PANEL_ROWS
    cmp x19, x3
    csel x3, x19, x3, lo
    sub x4, x20, x28
    mov x9, #STRIP
    cmp x4, x9
    csel x4, x4, x9, lo
    add x5, x25, x28
    mov x6, x26
    mov x7, x24
    bl Ltile_\t
    add x28, x28, #STRIP
    cmp x28, x20
    b.lo 2b
    add x22, x22, x27
    add x25, x25, x26, lsl #4
    subs x19, x19, #PANEL_ROWS
    b.hi 1b
    RESTORE_D8_D15
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp x29, x30, [sp], #96
9:  ret

// x0 m, x1 k, x2 A, x3 stride, x4 out: every 16 rows of A become a panel
FUNC rk_gemm_\t\()_pack_a
    cbz x0, 9f
    cbz x1, 9f
    ROW_BYTES \t, x1, x3
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #1024
1:  mov x5, x2                          // rows of this panel
    mov x6, x1                          // bytes left in them
2:  cmp x0, #PANEL_ROWS
    b.lo 3f
    cmp x6, #64
    b.lo 3f
    mov x7, x5
    mov x8, x3
    b 6f
    // a piece at the edge is copied into a square of zeros
3:  movi v0.2d, #0
    mov x7, sp
    mov x9, #1024
4:  stp q0, q0, [x7], #32
    subs x9, x9, #32
    b.ne 4b
    mov x7, #PANEL_ROWS
    cmp x0, x7
    csel x7, x0, x7, lo
    mov x8, #64
    cmp x6, x8
    csel x8, x6, x8, lo
    mov x9, x5
    mov x10, sp
5:  COPY_BYTES x10, x9, x8, x11, w12, x13
    add x9, x9, x3
    add x10, x10, #64
    subs x7, x7, #1
    b.ne 5b
    mov x7, sp
    mov x8, #64
6:  // 16 rows of 64 bytes at x7, stride x8
    mov x9, x4
    mov x10, #4
7:  add x11, x7, x8
    add x12, x11, x8
    add x13, x12, x8
    TURN \t, 0
    TURN \t, 1
    TURN \t, 2
    TURN \t, 3
    add x7, x7, x8, lsl #2
.ifc \t, f64
    add x9, x9, #32
.else
    add x9, x9, #16
.endif
    subs x10, x10, #1
    b.ne 7b
    add x4, x4, #1024
    add x5, x5, #64
    subs x6, x6, #64
    b.hi 2b
    add x2, x2, x3, lsl #4
    subs x0, x0, #PANEL_ROWS
    b.hi 1b
    mov sp, x29
    ldp x29, x30, [sp], #16
9:  ret

// x0 k, x1 n, x2 B, x3 stride, x4 out: every 256 bytes of a row of C become a strip
FUNC rk_gemm_\t\()_pack_b
    cbz x0, 9f
    cbz x1, 9f
.ifc \t, i8
    add x5, x0, #3
    and x5, x5, #~3
    lsl x5, x5, #6                      // bytes of a strip
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #256
1:  mov x6, x2
    mov x7, x4
    mov x8, x1
    // rows that do not exist are read from a row of zeros
    add x9, x6, x3
    add x10, x9, x3
    add x11, x10, x3
    cmp x0, #4
    b.hs 3f
    movi v0.2d, #0
    stp q0, q0, [sp, #64]
    stp q0, q0, [sp, #96]
    add x11, sp, #64
    cmp x0, #3
    csel x10, x10, x11, hs
    cmp x0, #2
    csel x9, x9, x11, hs
3:  cmp x8, #64
    b.lo 4f
    ZIP4 x6, x9, x10, x11, 0
    ZIP4 x6, x9, x10, x11, 1
    ZIP4 x6, x9, x10, x11, 2
    ZIP4 x6, x9, x10, x11, 3
    add x6, x6, #64
    add x9, x9, #64
    add x10, x10, #64
    add x11, x11, #64
    cmp x0, #4
    b.hs 31f
    // the row of zeros does not move
    add x11, sp, #64
    cmp x0, #3
    csel x10, x10, x11, hs
    cmp x0, #2
    csel x9, x9, x11, hs
31: sub x7, x7, #256
    add x7, x7, x5
    subs x8, x8, #64
    b.ne 3b
    b 7f
4:  cbz x8, 7f
    movi v0.2d, #0
    mov x12, x7
    mov x13, #256
5:  stp q0, q0, [x12], #32
    subs x13, x13, #32
    b.ne 5b
6:  ldrb w12, [x6], #1
    ldrb w13, [x9], #1
    ldrb w14, [x10], #1
    ldrb w15, [x11], #1
    strb w12, [x7], #1
    strb w13, [x7], #1
    strb w14, [x7], #1
    strb w15, [x7], #1
    subs x8, x8, #1
    b.ne 6b
7:  add x2, x2, x3, lsl #2
    add x4, x4, #STRIP
    subs x0, x0, #4
    b.hi 1b
    mov sp, x29
    ldp x29, x30, [sp], #16
.else
.ifc \t, f64
    lsl x1, x1, #3
    lsl x3, x3, #3
.else
    lsl x1, x1, #2
    lsl x3, x3, #2
.endif
    lsl x5, x0, #8                      // bytes of a strip
1:  mov x6, x2
    mov x7, x4
    mov x8, x1
2:  cmp x8, #STRIP
    b.lo 3f
    ldp q0, q1, [x6]
    ldp q2, q3, [x6, #32]
    ldp q4, q5, [x6, #64]
    ldp q6, q7, [x6, #96]
    stp q0, q1, [x7]
    stp q2, q3, [x7, #32]
    stp q4, q5, [x7, #64]
    stp q6, q7, [x7, #96]
    ldp q0, q1, [x6, #128]
    ldp q2, q3, [x6, #160]
    ldp q4, q5, [x6, #192]
    ldp q6, q7, [x6, #224]
    stp q0, q1, [x7, #128]
    stp q2, q3, [x7, #160]
    stp q4, q5, [x7, #192]
    stp q6, q7, [x7, #224]
    add x6, x6, #STRIP
    add x7, x7, x5
    subs x8, x8, #STRIP
    b.ne 2b
    b 6f
3:  cbz x8, 6f
    movi v0.2d, #0
    mov x9, x7
    mov x10, #STRIP
4:  stp q0, q0, [x9], #32
    subs x10, x10, #32
    b.ne 4b
5:  COPY_BYTES x7, x6, x8, x11, w12, x13
6:  add x2, x2, x3
    add x4, x4, #STRIP
    subs x0, x0, #1
    b.ne 1b
.endif
9:  ret

// The whole product: x0 m, x1 n, x2 k, x3 a, x4 lda, x5 b, x6 ldb, x7 c, stack: ldc, beta, work.
// m, n, k > 0. B is packed a block after the other, A by pieces of NEON_ROWS rows
SHARED rk_gemm_neon_\t
    SAVE_ALL
    ldp x9, x10, [x29, #160]
    ldr x11, [x29, #176]
    sub sp, sp, #N_SIZE
    stp x0, x1, [sp, #N_M]
    stp x2, x3, [sp, #N_K]
    stp x4, x5, [sp, #N_LDA]
    stp x6, x7, [sp, #N_LDB]
    stp x9, x10, [sp, #N_LDC]
    add x11, x11, #127
    and x11, x11, #~127
    str x11, [sp, #N_PA]
    K_TO_BYTES \t, x2
    PANEL_AREA x9, x0, x2, x12
    add x11, x11, x9
    str x11, [sp, #N_PB]
    mov x19, #0                         // columns done
1:  ldr x20, [sp, #N_N]
    sub x20, x20, x19
    mov x9, #NEON_COLUMNS
    cmp x20, x9
    csel x20, x20, x9, lo               // columns of this block
    mov x21, #0                         // k done
    ldr x24, [sp, #N_BETA]
2:  ldr x9, [sp, #N_K]
    sub x9, x9, x21
    K_TO_BYTES \t, x9
    NEXT_BLOCK_K x22, x9
    BYTES_TO_K \t, x22                  // k of this block
    mov x0, x22
    mov x1, x20
    ldp x9, x3, [sp, #N_B]
    madd x2, x21, x3, x19
    ELEMENT_ADDRESS \t, x2, x9, x2
    ldr x4, [sp, #N_PB]
    bl _rk_gemm_\t\()_pack_b
    mov x23, #0                         // rows done
3:  ldr x25, [sp, #N_M]
    sub x25, x25, x23
    mov x9, #NEON_ROWS
    cmp x25, x9
    csel x25, x25, x9, lo
    mov x0, x25
    mov x1, x22
    ldp x9, x3, [sp, #N_A]
    madd x2, x23, x3, x21
    ELEMENT_ADDRESS \t, x2, x9, x2
    ldr x4, [sp, #N_PA]
    bl _rk_gemm_\t\()_pack_a
    mov x0, x25
    mov x1, x20
    mov x2, x22
    ldp x3, x4, [sp, #N_PA]
    mov x5, x24
    ldp x9, x7, [sp, #N_C]
    madd x6, x23, x7, x19
.ifc \t, f64
    add x6, x9, x6, lsl #3
.else
    add x6, x9, x6, lsl #2
.endif
    bl _rk_gemm_\t\()_block_neon
    add x23, x23, x25
    ldr x9, [sp, #N_M]
    cmp x23, x9
    b.lo 3b
    mov x24, #1
    add x21, x21, x22
    ldr x9, [sp, #N_K]
    cmp x21, x9
    b.lo 2b
    add x19, x19, x20
    ldr x9, [sp, #N_N]
    cmp x19, x9
    b.lo 1b
    add sp, sp, #N_SIZE
    RESTORE_ALL
    ret
.endm

.set NEON_ROWS, PANELS_AT_ONCE * PANEL_ROWS // rows of A packed at once
.set NEON_COLUMNS, 1024                 // columns of B packed at once
.set N_M, 0
.set N_N, 8
.set N_K, 16
.set N_A, 24
.set N_LDA, 32
.set N_B, 40
.set N_LDB, 48
.set N_C, 56
.set N_LDC, 64
.set N_BETA, 72
.set N_PA, 80
.set N_PB, 88
.set N_SIZE, 96

// ---- pieces of the routines ---------------------------------------------------------------

.macro K_TO_BYTES t, r
.ifc \t, f32
    lsl \r, \r, #2
.endif
.ifc \t, f64
    lsl \r, \r, #3
.endif
.endm

.macro BYTES_TO_K t, r
.ifc \t, f32
    lsr \r, \r, #2
.endif
.ifc \t, f64
    lsr \r, \r, #3
.endif
.endm

// \out = \base + \index elements of A or B
.macro ELEMENT_ADDRESS t, out, base, index
.ifc \t, f32
    add \out, \base, \index, lsl #2
.endif
.ifc \t, f64
    add \out, \base, \index, lsl #3
.endif
.ifc \t, i8
    add \out, \base, \index
.endif
.endm

// k and a stride of A in bytes
.macro ROW_BYTES t, k, stride
    K_TO_BYTES \t, \k
    K_TO_BYTES \t, \stride
.endm

.macro BLOCK_SETUP t
    mov x19, x0
    mov x22, x3
    mov x23, x4
    mov x24, x5
    mov x25, x6
.ifc \t, f64
    lsl x20, x1, #3
    mov x21, x2
    lsl x26, x7, #3
    lsl x27, x2, #3
.else
    lsl x20, x1, #2
    lsl x26, x7, #2
.ifc \t, f32
    mov x21, x2
    lsl x27, x2, #2
.else
    add x21, x2, #3
    lsr x21, x21, #2
    mov x27, x2
.endif
.endif
    add x27, x27, #63
    and x27, x27, #~63
    lsl x27, x27, #4
.endm

// \n bytes (at most 256) from \from to \to, both stay as they are
.macro COPY_BYTES to, from, n, i, byte, whole
    mov \i, #0
    and \whole, \n, #~15
51: cmp \i, \whole
    b.eq 52f
    ldr q7, [\from, \i]
    str q7, [\to, \i]
    add \i, \i, #16
    b 51b
52: cmp \i, \n
    b.eq 53f
    ldrb \byte, [\from, \i]
    strb \byte, [\to, \i]
    add \i, \i, #1
    b 52b
53:
.endm

// Four rows (x7, x11, x12, x13), 16 bytes at \c * 16, to x9: steps lie 64 (f64: 128) bytes apart
.macro TURN t, c
    ldr q0, [x7, #16 * \c]
    ldr q1, [x11, #16 * \c]
    ldr q2, [x12, #16 * \c]
    ldr q3, [x13, #16 * \c]
.ifc \t, f64
    zip1 v4.2d, v0.2d, v1.2d
    zip1 v5.2d, v2.2d, v3.2d
    zip2 v6.2d, v0.2d, v1.2d
    zip2 v7.2d, v2.2d, v3.2d
    stp q4, q5, [x9, #256 * \c]
    stp q6, q7, [x9, #256 * \c + 128]
.else
    zip1 v4.4s, v0.4s, v2.4s
    zip2 v5.4s, v0.4s, v2.4s
    zip1 v6.4s, v1.4s, v3.4s
    zip2 v7.4s, v1.4s, v3.4s
    zip1 v0.4s, v4.4s, v6.4s
    zip2 v1.4s, v4.4s, v6.4s
    zip1 v2.4s, v5.4s, v7.4s
    zip2 v3.4s, v5.4s, v7.4s
    str q0, [x9, #256 * \c]
    str q1, [x9, #256 * \c + 64]
    str q2, [x9, #256 * \c + 128]
    str q3, [x9, #256 * \c + 192]
.endif
.endm

// 16 columns of four rows of bytes become 16 groups of four at x7
.macro ZIP4 a, b, c, d, i
    ldr q0, [\a, #16 * \i]
    ldr q1, [\b, #16 * \i]
    ldr q2, [\c, #16 * \i]
    ldr q3, [\d, #16 * \i]
    zip1 v4.16b, v0.16b, v2.16b
    zip2 v5.16b, v0.16b, v2.16b
    zip1 v6.16b, v1.16b, v3.16b
    zip2 v7.16b, v1.16b, v3.16b
    zip1 v0.16b, v4.16b, v6.16b
    zip2 v1.16b, v4.16b, v6.16b
    zip1 v2.16b, v5.16b, v7.16b
    zip2 v3.16b, v5.16b, v7.16b
    stp q0, q1, [x7], #32
    stp q2, q3, [x7], #32
.endm

ROUTINES f32
ROUTINES f64
ROUTINES i8
