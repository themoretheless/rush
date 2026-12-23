// Matrix times vector: y[i] = dot(row i of a, x) with the 32 lanes of kernels_reduce.S, so
// every element has the bits of the dot product, whatever unit and however many threads
// made it.
//
//   rk_gemv_f32(m, n, a, lda, x, y)     a[i * lda + j], y is overwritten
//   rk_gemv_f64                         all f64
//   rk_gemv_f16, rk_gemv_bf16         a in half precision, x and y f32
//   rk_gemv_i8                            a and x i8, y i32 modulo 2^32
//   rk_dot_i8(x, y, n) -> i64             exact
//   ..._neon                              for threads that share a cluster
//
// The matrix unit takes 16 rows at once. A load of four vectors brings 256 bytes of a row;
// they go to registers four apart, so that four neighbours hold the same lanes of four rows
// and are multiplied by one vector of x with one instruction. Half precision is widened
// at one vector a cycle, twice the rate of NEON.
#include "kernels.inc"

.set BLOCK, 16384                       // longer rows are cut in blocks: one dot after the other
.set STREAM_MIN, 256                    // elements of a matrix from which on the matrix unit is used,
.set STREAM_MIN_i8, 4096                // for i8, and elements of a dot product of i8
.set FLUSH, 1 << 18                     // products of i8 whose sum fits one lane of 32 bits
.set FAR, 6 << 20                       // bytes of a matrix that does not stay in the L2 cache,
.set AHEAD, 1024                        // and how far ahead its rows are fetched then

// ---- four rows of one step of columns ----------------------------------------------------
// x12..x15 = offsets of four rows, \base their first one; the vector stands in z0..z3

.macro LOAD_ROWS base, mask
    ld1b {z16.b, z20.b, z24.b, z28.b}, \mask/z, [\base, x12]
    ld1b {z17.b, z21.b, z25.b, z29.b}, \mask/z, [\base, x13]
    ld1b {z18.b, z22.b, z26.b, z30.b}, \mask/z, [\base, x14]
    ld1b {z19.b, z23.b, z27.b, z31.b}, \mask/z, [\base, x15]
.endm

// Groups of four vectors of ZA: f32 two for every four rows, f64 four.
// w8 = 0, w9 = 8: an instruction reaches eight groups
.macro FOUR_ROWS_f32 quad, base, mask, half0, half1
    LOAD_ROWS \base, \mask
    fmla za.s[w8, 2 * \quad, vgx4], {z16.s-z19.s}, z0.s
    fmla za.s[w8, 2 * \quad + 1, vgx4], {z20.s-z23.s}, z1.s
    fmla za.s[w8, 2 * \quad, vgx4], {z24.s-z27.s}, z2.s
    fmla za.s[w8, 2 * \quad + 1, vgx4], {z28.s-z31.s}, z3.s
.endm

.macro FOUR_ROWS_f64 quad, base, mask, half0, half1
    LOAD_ROWS \base, \mask
.if \quad < 2
    GROUPS_f64 w8, 4 * \quad
.else
    GROUPS_f64 w9, 4 * \quad - 8
.endif
.endm
.macro GROUPS_f64 select, first
    fmla za.d[\select, \first, vgx4], {z16.d-z19.d}, z0.d
    fmla za.d[\select, \first + 1, vgx4], {z20.d-z23.d}, z1.d
    fmla za.d[\select, \first + 2, vgx4], {z24.d-z27.d}, z2.d
    fmla za.d[\select, \first + 3, vgx4], {z28.d-z31.d}, z3.d
.endm

// i8: 256 columns, one vector of x for 64 bytes of a row
.macro FOUR_ROWS_i8 quad, base, mask, half0, half1
    LOAD_ROWS \base, \mask
    sdot za.s[w8, 2 * \quad, vgx4], {z16.b-z19.b}, z0.b
    sdot za.s[w8, 2 * \quad + 1, vgx4], {z20.b-z23.b}, z1.b
    sdot za.s[w8, 2 * \quad, vgx4], {z24.b-z27.b}, z2.b
    sdot za.s[w8, 2 * \quad + 1, vgx4], {z28.b-z31.b}, z3.b
.endm

// Half precision: 32 columns, one load and one conversion for 16 elements
.macro WIDEN t, r, base, offset, at, mask
    add x10, \base, \offset
    ld1h {z\r\().s}, \mask/z, [x10, #\at, mul vl]
.ifc \t, f16
    fcvt z\r\().s, p0/m, z\r\().h
.else
    lsl z\r\().s, z\r\().s, #16
.endif
.endm
.macro FOUR_ROWS_HALF t, quad, base, half0, half1
    WIDEN \t, 16, \base, x12, 0, \half0
    WIDEN \t, 17, \base, x13, 0, \half0
    WIDEN \t, 18, \base, x14, 0, \half0
    WIDEN \t, 19, \base, x15, 0, \half0
    fmla za.s[w8, 2 * \quad, vgx4], {z16.s-z19.s}, z0.s
    WIDEN \t, 20, \base, x12, 1, \half1
    WIDEN \t, 21, \base, x13, 1, \half1
    WIDEN \t, 22, \base, x14, 1, \half1
    WIDEN \t, 23, \base, x15, 1, \half1
    fmla za.s[w8, 2 * \quad + 1, vgx4], {z20.s-z23.s}, z1.s
.endm
.macro FOUR_ROWS_f16 quad, base, mask, half0, half1
    FOUR_ROWS_HALF f16, \quad, \base, \half0, \half1
.endm
.macro FOUR_ROWS_bf16 quad, base, mask, half0, half1
    FOUR_ROWS_HALF bf16, \quad, \base, \half0, \half1
.endm

// All rows of the pass
.macro STEP t, quads, mask, half0, half1
    FOUR_ROWS_\t 0, x6, \mask, \half0, \half1
.if \quads == 4
    FOUR_ROWS_\t 1, x7, \mask, \half0, \half1
    FOUR_ROWS_\t 2, x16, \mask, \half0, \half1
    FOUR_ROWS_\t 3, x17, \mask, \half0, \half1
.endif
.endm

// ---- the lanes become results -------------------------------------------------------------

// f32: rows of a quad in z\to..z\to+3 = lanes 0..15 and 16..31 added, then a transposition of
// quarters: z\to.. = lanes 0..3 of the four rows, lanes 4..7, 8..11, 12..15; the sums end in z\out
.macro JOIN_QUAD_f32 quad, out, add
    mova {z16.d-z19.d}, za.d[w8, 2 * \quad + 1, vgx4]
    \add za.s[w8, 2 * \quad, vgx4], {z16.s-z19.s}
    mova {z16.d-z19.d}, za.d[w8, 2 * \quad, vgx4]
    zip {z16.q-z19.q}, {z16.q-z19.q}
    \add z16.s, z16.s, z18.s
    \add z17.s, z17.s, z19.s
    \add z\out\().s, z16.s, z17.s
.endm

// Results of the pass in z0 (f64: z0, z1)
.macro JOIN_f32 quads, add=fadd
    JOIN_QUAD_f32 0, 0, \add
.if \quads == 4
    JOIN_QUAD_f32 1, 1, \add
    JOIN_QUAD_f32 2, 2, \add
    JOIN_QUAD_f32 3, 3, \add
.endif
    uzp {z0.s-z3.s}, {z0.s-z3.s}        // lane 0 of all rows, lane 1, 2, 3
    \add z0.s, z0.s, z2.s
    \add z1.s, z1.s, z3.s
    \add z0.s, z0.s, z1.s
.endm
.macro JOIN_i8 quads
    JOIN_f32 \quads, add
.endm

.macro JOIN_QUAD_f64 select, first, out
    mova {z16.d-z19.d}, za.d[\select, \first + 2, vgx4]
    mova {z20.d-z23.d}, za.d[\select, \first + 3, vgx4]
    fadd za.d[\select, \first, vgx4], {z16.d-z19.d}
    fadd za.d[\select, \first + 1, vgx4], {z20.d-z23.d}
    mova {z20.d-z23.d}, za.d[\select, \first + 1, vgx4]
    fadd za.d[\select, \first, vgx4], {z20.d-z23.d}
    mova {z16.d-z19.d}, za.d[\select, \first, vgx4]
    zip {z16.q-z19.q}, {z16.q-z19.q}
    fadd z16.d, z16.d, z18.d
    fadd z17.d, z17.d, z19.d
    fadd z\out\().d, z16.d, z17.d
.endm

.macro JOIN_f64 quads
    JOIN_QUAD_f64 w8, 0, 0
.if \quads == 4
    JOIN_QUAD_f64 w8, 4, 1
    JOIN_QUAD_f64 w9, 0, 2
    JOIN_QUAD_f64 w9, 4, 3
.endif
    uzp {z0.d-z1.d}, z0.d, z1.d
    uzp {z2.d-z3.d}, z2.d, z3.d
    fadd z0.d, z0.d, z1.d
    fadd z1.d, z2.d, z3.d
.endm

.macro JOIN_f16 quads
    JOIN_f32 \quads
.endm
.macro JOIN_bf16 quads
    JOIN_f32 \quads
.endm

// ---- one pass over all columns ----------------------------------------------------------------

.macro FETCH_LINE base, offset, lines
    add x10, \base, \offset
    prfm pldl2keep, [x10, #AHEAD]
.if \lines == 2
    prfm pldl2keep, [x10, #AHEAD + 128]
.endif
.endm

// The caches do not notice 16 short streams in time
.macro FETCH_ROWS bytes
.if \bytes == 64
    tst x12, #64                        // one line of 128 bytes every second step
    b.ne 15f
.endif
.irp offset, x12, x13, x14, x15
    FETCH_LINE x6, \offset, \bytes / 128
    FETCH_LINE x7, \offset, \bytes / 128
    FETCH_LINE x16, \offset, \bytes / 128
    FETCH_LINE x17, \offset, \bytes / 128
.endr
15:
.endm

// The rows start at x6 (and x7, x16, x17); x2 = n, x4 = x
.macro COLUMNS t, quads, step, shift_a, shift_x
.irp group, 0, 1
    mova za.d[w8, \group, vgx4], {z4.d-z7.d}
.endr
.if \quads == 4 || \shift_x == 3
.irp group, 2, 3
    mova za.d[w8, \group, vgx4], {z4.d-z7.d}
.endr
.endif
.if \quads == 4
.irp group, 4, 5, 6, 7
    mova za.d[w8, \group, vgx4], {z4.d-z7.d}
.endr
.ifc \t, f64
.irp group, 0, 1, 2, 3, 4, 5, 6, 7
    mova za.d[w9, \group, vgx4], {z4.d-z7.d}
.endr
.endif
.endif
    mov x3, x4
    subs x11, x1, #\step
    b.lo 12f
11:
.if \step << \shift_x == 256
    ld1b {z0.b-z3.b}, pn8/z, [x3]
.else
    ld1b {z0.b-z1.b}, pn8/z, [x3]
.endif
.if \quads == 4
    cbz x20, 14f
    FETCH_ROWS \step << \shift_a
14:
.endif
    STEP \t, \quads, pn8, p0, p0
    add x3, x3, #\step << \shift_x
    add x12, x12, #\step << \shift_a
    add x13, x13, #\step << \shift_a
    add x14, x14, #\step << \shift_a
    add x15, x15, #\step << \shift_a
    subs x11, x11, #\step
    b.hs 11b
12: adds x11, x11, #\step
    b.eq 13f
    // the columns that do not exist: 0 from the row, -0.0 from the vector
    lsl x10, x11, #\shift_x
    whilelt pn9.b, xzr, x10, vlx4
    pext {p2.b, p3.b}, pn9[0]
    pext {p4.b, p5.b}, pn9[1]
    ld1b {z0.b-z3.b}, pn9/z, [x3]
    sel z0.b, p2, z0.b, z4.b
    sel z1.b, p3, z1.b, z4.b
    sel z2.b, p4, z2.b, z4.b
    sel z3.b, p5, z3.b, z4.b
    STEP \t, \quads, pn9, p2, p3
13:
.endm

// x0 m > 0, x1 n = 1..BLOCK, x2 a, x3 lda in bytes, x4 x, x5 y
.macro MATVEC t, step, shift_a, shift_x, shift_y
LOCAL Lmatvec_sme_\t
    stp x19, x20, [sp, #-16]!
    SAVE_D8_D15
    mov x19, x3
    mul x9, x0, x3
    mov x10, #FAR
    cmp x9, x10
    cset x20, hi
    smstart
    ptrue pn8.b
    ptrue p0.b
    mov w8, #0
    mov w9, #8
.ifc \t, f64
    mov z4.d, #0x8000000000000000
.else
.ifc \t, i8
    mov z4.b, #0
.else
    mov z4.s, #0x80000000
.endif
.endif
    mov z5.d, z4.d
    mov z6.d, z4.d
    mov z7.d, z4.d
1:  cmp x0, #16
    b.lo 2f
    mov x6, x2
    add x7, x6, x19, lsl #2
    add x16, x7, x19, lsl #2
    add x17, x16, x19, lsl #2
    mov x12, #0
    mov x13, x19
    add x14, x19, x19
    add x15, x14, x19
    COLUMNS \t, 4, \step, \shift_a, \shift_x
    JOIN_\t 4
.ifc \t, f64
    st1b {z0.b-z1.b}, pn8, [x5]
.else
    str z0, [x5]
.endif
    add x5, x5, #16 << \shift_y
    add x2, x2, x19, lsl #4
    subs x0, x0, #16
    b.ne 1b
    b 4f
    // fewer than 16 rows: four at a time, the last one stands for rows that do not exist
2:  mov x6, x2
    mov x12, #0
    cmp x0, #2
    csel x13, x19, xzr, hs
    cmp x0, #3
    add x14, x19, x19
    csel x14, x14, x13, hs
    cmp x0, #4
    add x15, x19, x19, lsl #1
    csel x15, x15, x14, hs
    COLUMNS \t, 1, \step, \shift_a, \shift_x
    JOIN_\t 1
    mov x10, #4
    cmp x0, x10
    csel x10, x0, x10, lo
    lsl x10, x10, #\shift_y
    whilelt p1.b, xzr, x10
    st1b {z0.b}, p1, [x5]
    add x5, x5, #4 << \shift_y
    add x2, x2, x19, lsl #2
    subs x0, x0, #4
    b.hi 2b
4:  smstop
    RESTORE_D8_D15
    ldp x19, x20, [sp], #16
    ret
.endm

// ---- entries -------------------------------------------------------------------------------------

// x0 m, x1 n, x2 a, x3 lda, x4 x, x5 y. \dot(row, x, n) makes one element on NEON, in \r\()0
.macro ENTRIES t, r, shift_a, shift_y, dot, dot_neon, stream_min=STREAM_MIN
FUNC rk_gemv_\t
    cmp x0, #1
    b.lt 9f
    b.eq 1f
    sub x9, x1, #1
    cmp x9, #BLOCK
    b.hs 1f                             // also n <= 0
    mul x9, x0, x1
    cmp x9, #\stream_min
    b.lo 1f
    UNLESS_FEATURE FEATURE_SME, 1f
    lsl x3, x3, #\shift_a
    b Lmatvec_sme_\t
1:  ADDRESS x7, _\dot
    b Lrows_\t
9:  ret

FUNC rk_gemv_\t\()_neon
    ADDRESS x7, _\dot_neon
Lrows_\t:
    cmp x0, #1
    b.lt 9f
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    mov x19, x0
    mov x20, x2
    lsl x21, x3, #\shift_a
    mov x22, x4
    mov x23, x1
    mov x24, x5
    mov x25, x7
1:  mov x0, x20
    mov x1, x22
    mov x2, x23
    blr x25
    str \r\()0, [x24], #1 << \shift_y
    add x20, x20, x21
    subs x19, x19, #1
    b.ne 1b
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldr x25, [sp, #64]
    ldp x29, x30, [sp], #80
9:  ret
.endm

MATVEC f32, 64, 2, 2, 2
MATVEC f64, 32, 3, 3, 3
MATVEC f16, 32, 1, 2, 2
MATVEC bf16, 32, 1, 2, 2
MATVEC i8, 256, 0, 0, 2
ENTRIES f32, s, 2, 2, rk_dot_f32, rk_dot_f32_neon
ENTRIES f64, d, 3, 3, rk_dot_f64, rk_dot_f64_neon
ENTRIES f16, s, 1, 2, rk_dot_f16_f32, rk_dot_f16_f32
ENTRIES bf16, s, 1, 2, rk_dot_bf16_f32, rk_dot_bf16_f32
ENTRIES i8, w, 0, 2, rk_dot_i8, rk_dot_i8_neon, STREAM_MIN_i8

// ---- dot product of i8 ---------------------------------------------------------------------------

// Missing bytes of the registers are zero
.macro REST_OF_DOT bit, r
    tbz x4, #\bit, 51f
    ldr \r\()0, [x0], #1 << \bit
    ldr \r\()5, [x1], #1 << \bit
    sdot v16.4s, v0.16b, v5.16b
51:
.endm

FUNC rk_dot_i8
    cmp x2, #STREAM_MIN_i8
    b.lt Ldot_i8_neon
    UNLESS_FEATURE FEATURE_SME, Ldot_i8_neon
    SAVE_D8_D15
    smstart
    ptrue p0.b
    ptrue pn8.b
    mov w8, #0
    mov x3, #0                          // the result
1:  mov x4, #FLUSH
    cmp x2, x4
    csel x4, x2, x4, lo
    sub x2, x2, x4
    zero {za}
2:  whilelt pn9.b, xzr, x4, vlx4
    ld1b {z0.b-z3.b}, pn9/z, [x0]
    ld1b {z4.b-z7.b}, pn9/z, [x1]
    sdot za.s[w8, 0, vgx4], {z0.b-z3.b}, {z4.b-z7.b}
    subs x4, x4, #256
    b.ls 3f                             // only at the end: FLUSH is a multiple of 512
    whilelt pn9.b, xzr, x4, vlx4
    add x0, x0, #256
    add x1, x1, #256
    ld1b {z0.b-z3.b}, pn9/z, [x0]
    ld1b {z4.b-z7.b}, pn9/z, [x1]
    sdot za.s[w8, 1, vgx4], {z0.b-z3.b}, {z4.b-z7.b}
    add x0, x0, #256
    add x1, x1, #256
    subs x4, x4, #256
    b.hi 2b
3:  mova {z0.d-z3.d}, za.d[w8, 1, vgx4]
    add za.s[w8, 0, vgx4], {z0.s-z3.s}
    mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
.irp r, 0, 1, 2, 3
    saddv d4, p0, z\r\().s
    fmov x5, d4
    add x3, x3, x5
.endr
    cbnz x2, 1b
    mov x0, x3
    smstop
    RESTORE_D8_D15
    ret

FUNC rk_dot_i8_neon
Ldot_i8_neon:
    movi v4.2d, #0                      // the result, in lanes of 64 bits
    cmp x2, #1
    b.lt 9f
1:  mov x4, #FLUSH
    cmp x2, x4
    csel x4, x2, x4, lo
    movi v16.2d, #0
    movi v17.2d, #0
    movi v18.2d, #0
    movi v19.2d, #0
    sub x2, x2, x4
    subs x4, x4, #64
    b.lo 3f
2:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ldp q5, q6, [x1]
    ldp q7, q20, [x1, #32]
    add x0, x0, #64
    add x1, x1, #64
    sdot v16.4s, v0.16b, v5.16b
    sdot v17.4s, v1.16b, v6.16b
    sdot v18.4s, v2.16b, v7.16b
    sdot v19.4s, v3.16b, v20.16b
    subs x4, x4, #64
    b.hs 2b
3:  tst x4, #63
    b.eq 5f
4:  tbz x4, #5, 41f
    ldp q0, q1, [x0], #32
    ldp q5, q6, [x1], #32
    sdot v16.4s, v0.16b, v5.16b
    sdot v17.4s, v1.16b, v6.16b
41:
    REST_OF_DOT 4, q
    REST_OF_DOT 3, d
    REST_OF_DOT 2, s
    REST_OF_DOT 1, h
    REST_OF_DOT 0, b
5:  add v16.4s, v16.4s, v17.4s
    add v18.4s, v18.4s, v19.4s
    add v16.4s, v16.4s, v18.4s
    sadalp v4.2d, v16.4s
    cbnz x2, 1b
    addp d4, v4.2d
9:  fmov x0, d4
    ret
