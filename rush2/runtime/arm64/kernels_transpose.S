// Transposition, and matrix products whose operands are stored the other way round.
//
//   rk_transpose_32(m, n, a, lda, out, ldo)    out[j * ldo + i] = a[i * lda + j] for i < m, j < n,
//   rk_transpose_64                            elements of 32 or 64 bits
//
//   rk_gemm_f32_pack_a_t(m, k, a, lda, out)    the panels of rk_gemm_f32_pack_a, when element
//                                              (i, l) of A stands at a[l * lda + i]
//   rk_gemm_f32_pack_b_t(k, n, b, ldb, out)    the strips of _pack_b, when element (l, j) of B
//                                              stands at b[j * ldb + l]
//   rk_gemm_f32_t(m, n, k, a, lda, b, ldb, c, ldc, beta, work, turned)
//                                              rk_gemm_f32 for such operands: bit 0 of turned
//                                              for A, bit 1 for B; same result, bit for bit
//   rk_gemm_f32_t_work(m, n, k)
//
// and the same for f64 and i8. Strides count elements.
#include "kernels.inc"
#include "kernels_gemm.inc"

.set LINE, 128                          // bytes of a cache line: squares of so many bytes
.set ROWS_AT_ONCE, PANEL_ROWS * PANELS_AT_ONCE

// ---- transposition ----------------------------------------------------------------------------
// Squares of 4 x 4 (2 x 2) elements, inside squares whose side is a cache line.
// x0 m, x1 n, x2 a, x3 stride of a in bytes, x4 out, x5 its stride in bytes

.macro TRANSPOSE bits, shift, lanes, r
LOCAL Lturn_\bits
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    stp x19, x20, [sp, #-32]!
    str x21, [sp, #16]
1:  mov x6, #LINE >> \shift             // rows of this square
    cmp x0, x6
    csel x6, x0, x6, lo
    mov x16, x1                         // columns left
    mov x8, x2
    mov x9, x4
2:  mov x7, #LINE >> \shift             // columns of this square
    cmp x16, x7
    csel x7, x16, x7, lo
    mov x17, x6
    mov x10, x8
    mov x11, x9
3:  mov x12, x10
    mov x20, x11
    mov x19, x7
    subs x17, x17, #\lanes
    b.lo 6f
    add x13, x12, x3
.if \lanes == 4
    add x14, x13, x3
    add x15, x14, x3
.endif
4:  subs x19, x19, #\lanes
    b.lo 5f
    ldr q0, [x12], #16
    ldr q1, [x13], #16
.if \lanes == 4
    ldr q2, [x14], #16
    ldr q3, [x15], #16
    zip1 v4.4s, v0.4s, v2.4s
    zip2 v5.4s, v0.4s, v2.4s
    zip1 v6.4s, v1.4s, v3.4s
    zip2 v7.4s, v1.4s, v3.4s
    zip1 v0.4s, v4.4s, v6.4s
    zip2 v1.4s, v4.4s, v6.4s
    zip1 v2.4s, v5.4s, v7.4s
    zip2 v3.4s, v5.4s, v7.4s
    add x21, x20, x5, lsl #1
    str q0, [x20]
    str q1, [x20, x5]
    str q2, [x21]
    str q3, [x21, x5]
    add x20, x20, x5, lsl #2
.else
    zip1 v2.2d, v0.2d, v1.2d
    zip2 v3.2d, v0.2d, v1.2d
    str q2, [x20]
    str q3, [x20, x5]
    add x20, x20, x5, lsl #1
.endif
    b 4b
5:  adds x19, x19, #\lanes
    b.eq 52f
51: ldr \r\()0, [x12], #1 << \shift
    ldr \r\()1, [x13], #1 << \shift
    stp \r\()0, \r\()1, [x20]
.if \lanes == 4
    ldr \r\()2, [x14], #1 << \shift
    ldr \r\()3, [x15], #1 << \shift
    stp \r\()2, \r\()3, [x20, #8]
.endif
    add x20, x20, x5
    subs x19, x19, #1
    b.ne 51b
52:
.if \lanes == 4
    add x10, x10, x3, lsl #2
.else
    add x10, x10, x3, lsl #1
.endif
    add x11, x11, #16
    b 3b
    // single rows
6:  adds x17, x17, #\lanes
    b.eq 8f
61: mov x12, x10
    mov x20, x11
    mov x19, x7
62: ldr \r\()0, [x12], #1 << \shift
    str \r\()0, [x20]
    add x20, x20, x5
    subs x19, x19, #1
    b.ne 62b
    add x10, x10, x3
    add x11, x11, #1 << \shift
    subs x17, x17, #1
    b.ne 61b
8:  add x8, x8, #LINE
    add x9, x9, x5, lsl #7 - \shift
    subs x16, x16, x7
    b.ne 2b
    add x2, x2, x3, lsl #7 - \shift
    add x4, x4, #LINE
    subs x0, x0, x6
    b.ne 1b
    ldr x21, [sp, #16]
    ldp x19, x20, [sp], #32
9:  ret

FUNC rk_transpose_\bits
    lsl x3, x3, #\shift
    lsl x5, x5, #\shift
    b Lturn_\bits
.endm

TRANSPOSE 32, 2, 4, s
TRANSPOSE 64, 3, 2, d

// ---- packing ---------------------------------------------------------------------------------------

.macro ZERO_STEP at, bytes
    stp q31, q31, [\at]
    stp q31, q31, [\at, #32]
.if \bytes == 128
    stp q31, q31, [\at, #64]
    stp q31, q31, [\at, #96]
.endif
.endm

// Zeros up to a whole chunk of the panel at x4; \steps = steps that are filled
.macro FILL_CHUNK steps, bytes
    neg x8, \steps
    ands x8, x8, #(1024 / \bytes - 1)
    b.eq 26f
25: ZERO_STEP x4, \bytes
    add x4, x4, #\bytes
    subs x8, x8, #1
    b.ne 25b
26:
.endm

// A step of a panel stands in one piece in a row of the source
.macro PACK_A_FLOAT t, shift, step
FUNC rk_gemm_\t\()_pack_a_t
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    movi v31.2d, #0
    lsl x0, x0, #\shift
    lsl x3, x3, #\shift
1:  mov x5, x2
    mov x6, x1
    cmp x0, #\step
    b.lo 3f
2:  ldp q0, q1, [x5]
    ldp q2, q3, [x5, #32]
    stp q0, q1, [x4]
    stp q2, q3, [x4, #32]
.if \step == 128
    ldp q0, q1, [x5, #64]
    ldp q2, q3, [x5, #96]
    stp q0, q1, [x4, #64]
    stp q2, q3, [x4, #96]
.endif
    add x5, x5, x3
    add x4, x4, #\step
    subs x6, x6, #1
    b.ne 2b
    b 5f
3:  ZERO_STEP x4, \step
    mov x7, #0
4:  ldr w8, [x5, x7]
    str w8, [x4, x7]
    add x7, x7, #4
    cmp x7, x0
    b.lo 4b
    add x5, x5, x3
    add x4, x4, #\step
    subs x6, x6, #1
    b.ne 3b
5:  FILL_CHUNK x1, \step
    add x2, x2, #\step
    subs x0, x0, #\step
    b.hi 1b
9:  ret
.endm

PACK_A_FLOAT f32, 2, 64
PACK_A_FLOAT f64, 3, 128

// i8: four rows of the source make a step
FUNC rk_gemm_i8_pack_a_t
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    movi v31.2d, #0
    sub sp, sp, #64
1:  mov x5, x2
    mov x6, x1                          // rows of the source left
2:  cmp x0, #PANEL_ROWS
    ccmp x6, #4, #0, hs
    b.lo 3f
    add x7, x5, x3, lsl #1
    ldr q0, [x5]
    ldr q1, [x5, x3]
    ldr q2, [x7]
    ldr q3, [x7, x3]
    add x5, x5, x3, lsl #2
    b 6f
3:  ZERO_STEP sp, 64                    // a step at the edge
    mov x7, sp
    mov x9, #4
4:  mov x8, #0
5:  ldrb w10, [x5, x8]
    strb w10, [x7, x8]
    add x8, x8, #1
    cmp x8, x0
    ccmp x8, #PANEL_ROWS, #2, lo
    b.lo 5b
    add x5, x5, x3
    add x7, x7, #16
    subs x9, x9, #1
    ccmp x9, #0, #4, ne
    b.eq 51f
    sub x10, x9, #4                     // rows done, negative
    cmn x10, x6
    b.ne 4b
51: ldp q0, q1, [sp]
    ldp q2, q3, [sp, #32]
6:  st4 {v0.16b-v3.16b}, [x4], #64
    subs x6, x6, #4
    b.hi 2b
    add x7, x1, #3
    lsr x7, x7, #2
    FILL_CHUNK x7, 64
    add x2, x2, #PANEL_ROWS
    subs x0, x0, #PANEL_ROWS
    b.hi 1b
    add sp, sp, #64
9:  ret

// x0 k, x1 n, x2 b, x3 ldb, x4 out. A strip is a transposed piece of B; four k of i8 are one
// element of 32 bits
.macro PACK_B t, bits, shift, columns
FUNC rk_gemm_\t\()_pack_b_t
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    lsl x22, x3, #\shift
    mov x23, x4
1:  mov x24, #\columns
    cmp x20, x24
    csel x24, x20, x24, lo
    b.hs 3f
    // columns that do not exist are zero
    movi v31.2d, #0
    mov x9, x23
    mov x10, x19
2:  ZERO_STEP x9, 128
    add x9, x9, #128
    ZERO_STEP x9, 128
    add x9, x9, #128
.ifc \t, i8
    subs x10, x10, #4
.else
    subs x10, x10, #1
.endif
    b.hi 2b
3:  mov x0, x24
.ifc \t, i8
    lsr x1, x19, #2
.else
    mov x1, x19
.endif
    mov x2, x21
    mov x3, x22
    mov x4, x23
    mov x5, #STRIP
    bl Lturn_\bits
.ifc \t, i8
    // a last step of one to three k
    bic x9, x19, #3
    ands x10, x19, #3
    add x23, x23, x9, lsl #6
    b.eq 6f
    add x9, x21, x9
    mov x11, x23
    mov x12, x24
4:  ldrb w13, [x9]
    cmp x10, #2
    b.lo 5f
    ldrb w14, [x9, #1]
    orr w13, w13, w14, lsl #8
    b.eq 5f
    ldrb w14, [x9, #2]
    orr w13, w13, w14, lsl #16
5:  str w13, [x11], #4
    add x9, x9, x22
    subs x12, x12, #1
    b.ne 4b
    add x23, x23, #STRIP
6:
.else
    add x23, x23, x19, lsl #8
.endif
    madd x21, x24, x22, x21
    subs x20, x20, x24
    b.ne 1b
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x29, x30, [sp], #64
9:  ret
.endm

PACK_B f32, 32, 2, 64
PACK_B f64, 64, 3, 32
PACK_B i8, 32, 0, 64

// ---- the product -----------------------------------------------------------------------------------
// Everything is packed, block by block, then multiplied by rk_gemm_t_block.
// Products so small that NEON does them straight from the operands get their operands turned
// first. A turned matrix times one column is one row times the matrix that is not turned.

.set T_LDC, 160                         // arguments on the stack, from x29
.set T_BETA, 168
.set T_WORK, 176
.set T_TURNED, 184
.set T_PANELS, 0                        // locals, from sp
.set T_STRIPS, 8
.set T_LDA, 16
.set T_LDB, 24
.set T_COLUMNS, 32                      // columns of B at once
.set T_COLUMN, 40
.set T_LOCALS, 48

// \a = log2 of the size of an element of A and B, \c of C, \step of the bytes of A in a step
.macro PRODUCT_TURNED t, a, c, step
FUNC rk_gemm_\t\()_t
    ldr x9, [sp, #24]
    cbz x9, 8f
    cmp x2, #1
    b.lt 8f                             // reads neither A nor B
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    SAVE_ALL
    sub sp, sp, #T_LOCALS
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x5
    mov x24, x7
    stp x4, x6, [sp, #T_LDA]
    ldr x9, [x29, #T_WORK]
    add x9, x9, #127
    and x9, x9, #~127
    lsl x10, x21, #\a
    PANEL_AREA x11, x19, x10, x12
    add x11, x9, x11
    stp x9, x11, [sp]
    cmp x20, #1
    b.eq Lcolumn_turned_\t
Lnot_a_column_\t:
.ifnc \t, i8
    add x9, x20, #(16 >> \c) - 1        // the rule of rk_gemm
    lsr x9, x9, #4 - \c
    mul x9, x9, x19
    mul x9, x9, x21
    cmp x9, #SMALL_\t
    b.ls Lsmall_turned_\t
.endif

    // a block of k
1:  lsl x9, x21, #\a
    NEXT_BLOCK_K x25, x9
    add x9, x25, #(1 << \step) - 1
    lsr x9, x9, #\step                  // steps
    lsr x25, x25, #\a
    mov x10, #BLOCK_B / STRIP
    udiv x9, x10, x9                    // strips that stay in the cache
    lsl x9, x9, #8 - \c
    stp x9, xzr, [sp, #T_COLUMNS]

    // a block of columns
2:  ldp x9, x10, [sp, #T_COLUMNS]
    sub x26, x20, x10
    cmp x26, x9
    csel x26, x26, x9, lo
    mov x0, x25
    mov x1, x26
    ldr x3, [sp, #T_LDB]
    ldr x4, [sp, #T_STRIPS]
    ldr x9, [x29, #T_TURNED]
    tbz x9, #1, 3f
    mul x9, x10, x3
    add x2, x23, x9, lsl #\a
    bl _rk_gemm_\t\()_pack_b_t
    b 4f
3:  add x2, x23, x10, lsl #\a
    bl _rk_gemm_\t\()_pack_b
4:  mov x27, #0

    // a block of rows
5:  sub x28, x19, x27
    cmp x28, #ROWS_AT_ONCE
    mov x9, #ROWS_AT_ONCE
    csel x28, x28, x9, lo
    mov x0, x28
    mov x1, x25
    ldr x3, [sp, #T_LDA]
    ldr x4, [sp, #T_PANELS]
    ldr x9, [x29, #T_TURNED]
    tbz x9, #0, 6f
    add x2, x22, x27, lsl #\a
    bl _rk_gemm_\t\()_pack_a_t
    b 7f
6:  mul x9, x27, x3
    add x2, x22, x9, lsl #\a
    bl _rk_gemm_\t\()_pack_a
7:  mov x0, x28
    mov x1, x26
    mov x2, x25
    ldp x3, x4, [sp]
    ldp x7, x5, [x29, #T_LDC]
    ldr x9, [sp, #T_COLUMN]
    madd x9, x27, x7, x9
    add x6, x24, x9, lsl #\c
    bl _rk_gemm_\t\()_block
    add x27, x27, x28
    cmp x27, x19
    b.ne 5b
    ldr x9, [sp, #T_COLUMN]
    add x9, x9, x26
    str x9, [sp, #T_COLUMN]
    cmp x9, x20
    b.ne 2b

    // the next steps of k: rows of a source that is turned, columns of the other one
    ldp x10, x11, [sp, #T_LDA]
    ldr x9, [x29, #T_TURNED]
    tst x9, #1
    csinc x10, x10, xzr, ne
    tst x9, #2
    csinc x11, x11, xzr, eq
    mul x10, x10, x25
    mul x11, x11, x25
    add x22, x22, x10, lsl #\a
    add x23, x23, x11, lsl #\a
    mov x9, #1
    str x9, [x29, #T_BETA]
    subs x21, x21, x25
    b.ne 1b
    mov sp, x29
    RESTORE_ALL
9:  ret
8:  b _rk_gemm_\t

// n = 1. The column of B may stand in one piece, and then so may that of C
LOCAL Lcolumn_turned_\t
    ldp x9, x10, [x29, #T_LDC]
    ldr x11, [x29, #T_TURNED]
    ldr x6, [sp, #T_LDB]
    tst x11, #2
    csinc x6, x6, xzr, eq
    tbz x11, #0, 1f
    cmp x6, #1
    ccmp x9, #1, #0, eq
    b.ne Lnot_a_column_\t
    // c' = b' A'
    mov x0, #1
    mov x1, x19
    mov x2, x21
    mov x3, x23
    mov x4, x21
    mov x5, x22
    ldr x6, [sp, #T_LDA]
    str x19, [x29, #T_LDC]
    b 2f
1:  mov x0, x19
    mov x1, #1
    mov x2, x21
    mov x3, x22
    ldr x4, [sp, #T_LDA]
    mov x5, x23
2:  mov x7, x24
    mov sp, x29
    RESTORE_ALL
    b _rk_gemm_\t

FUNC rk_gemm_\t\()_t_work
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    cmp x2, #1
    b.lt 9f
    mov x3, x0
    mov x4, x2
    cmp x1, #1
    cset x5, eq
    WORK_BYTES \a, \c, \step
    cbz x5, 8f
    // one column may become one row times a matrix with m columns
    mov x6, x0
    mov x0, #1
    mov x1, x3
    mov x2, x4
    WORK_BYTES \a, \c, \step
    cmp x0, x6
    csel x0, x0, x6, hs
8:  ret
9:  mov x0, #0
    ret
.endm

// The operands are copied in the usual order to the work memory, whose size is always enough:
// a panel and a strip are never smaller than the pieces of A and B in them
.macro SMALL_TURNED t, bits, shift
LOCAL Lsmall_turned_\t
    ldr x9, [x29, #T_TURNED]
    tbz x9, #0, 1f
    mov x0, x21
    mov x1, x19
    mov x2, x22
    ldp x4, x3, [sp, #T_PANELS]
    ldr x3, [sp, #T_LDA]
    mov x5, x21
    mov x22, x4
    str x21, [sp, #T_LDA]
    bl _rk_transpose_\bits
1:  ldr x9, [x29, #T_TURNED]
    tbz x9, #1, 2f
    mov x0, x20
    mov x1, x21
    mov x2, x23
    ldr x3, [sp, #T_LDB]
    ldr x4, [sp, #T_STRIPS]
    mov x5, x20
    mov x23, x4
    str x20, [sp, #T_LDB]
    bl _rk_transpose_\bits
2:
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    mov x5, x23
    ldp x4, x6, [sp, #T_LDA]
    mov x7, x24
    mov sp, x29
    RESTORE_ALL
    b _rk_gemm_\t

.endm

PRODUCT_TURNED f32, 2, 2, 2
PRODUCT_TURNED f64, 3, 3, 3
PRODUCT_TURNED i8, 0, 2, 2
SMALL_TURNED f32, 32, 2
SMALL_TURNED f64, 64, 3
