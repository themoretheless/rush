// Small matrix products on NEON, straight from the operands: no packing, no work memory.
//
// Four rows (then the rest one by one) by up to four vectors of columns. A width that is no
// multiple of the vector is covered by a last vector that ends at the last column and
// overlaps the one before: its sums are the same numbers again. Lanes that an earlier pass
// has done keep what stands in C.
// Two and three columns of f32 have kernels of their own, and so has a single column.
#include "kernels.inc"
#include "kernels_gemm.inc"

// Registers: x0 m, x1 columns left, x2 k, x3 a, x4 lda, x5 b, x6 ldb, x7 c, x8 ldc (bytes),
// x9 beta, x15 offset of the last vector, x16 mask of its new lanes, x10 row of A, x11 2 lda,
// x12 3 lda, x13 address of a third column, x14 row of B (of C at first), x17 steps, x19 rows,
// x20 row of C

// One step of the product for a row whose elements stand in v\f: its sums are \p.. \u
.macro ROW v, e, vectors, f, lane, p, q, s, u
    fmla v\p\().\v, v0.\v, v\f\().\e[\lane]
.if \vectors > 1
    fmla v\q\().\v, v1.\v, v\f\().\e[\lane]
.endif
.if \vectors > 2
    fmla v\s\().\v, v2.\v, v\f\().\e[\lane]
.endif
.if \vectors > 3
    fmla v\u\().\v, v3.\v, v\f\().\e[\lane]
.endif
.endm

// \kind = 1..4 vectors, or 12, 13 = two or three single columns
.macro STEP v, e, rows, kind, lane
.if \kind == 1
    ldr q0, [x14, x15]
.elseif \kind == 2
    ldr q0, [x14]
    ldr q1, [x14, x15]
.elseif \kind == 3
    ldp q0, q1, [x14]
    ldr q2, [x14, x15]
.elseif \kind == 4
    ldp q0, q1, [x14]
    ldr q2, [x14, #32]
    ldr q3, [x14, x15]
.else
    ldr d0, [x14]
.if \kind == 13
    add x13, x14, #8
    ld1 {v0.s}[2], [x13]
.endif
.endif
    add x14, x14, x6
    ROW \v, \e, (\kind % 11), 4, \lane, 16, 17, 18, 19
.if \rows == 4
    ROW \v, \e, (\kind % 11), 5, \lane, 20, 21, 22, 23
    ROW \v, \e, (\kind % 11), 6, \lane, 24, 25, 26, 27
    ROW \v, \e, (\kind % 11), 7, \lane, 28, 29, 30, 31
.endif
.endm

// The sums of the row of C at x14
.macro GET kind, p, q, s, u
.if \kind == 1
    ldr q\p, [x14, x15]
.elseif \kind == 2
    ldr q\p, [x14]
    ldr q\q, [x14, x15]
.elseif \kind == 3
    ldp q\p, q\q, [x14]
    ldr q\s, [x14, x15]
.elseif \kind == 4
    ldp q\p, q\q, [x14]
    ldr q\s, [x14, #32]
    ldr q\u, [x14, x15]
.else
    ldr d\p, [x14]
.if \kind == 13
    add x13, x14, #8
    ld1 {v\p\().s}[2], [x13]
.endif
.endif
    add x14, x14, x8
.endm

.macro CLEAR vectors, p, q, s, u
    movi v\p\().2d, #0
.if \vectors > 1
    movi v\q\().2d, #0
.endif
.if \vectors > 2
    movi v\s\().2d, #0
.endif
.if \vectors > 3
    movi v\u\().2d, #0
.endif
.endm

// The sums of one row go to C at x20; v7 = mask of the new lanes of a single vector
.macro PUT kind, p, q, s, u
.if \kind == 1
    ldr q3, [x20, x15]
    bif v\p\().16b, v3.16b, v7.16b
    str q\p, [x20, x15]
.elseif \kind == 2
    str q\p, [x20]
    str q\q, [x20, x15]
.elseif \kind == 3
    stp q\p, q\q, [x20]
    str q\s, [x20, x15]
.elseif \kind == 4
    stp q\p, q\q, [x20]
    str q\s, [x20, #32]
    str q\u, [x20, x15]
.else
    str d\p, [x20]
.if \kind == 13
    add x13, x20, #8
    st1 {v\p\().s}[2], [x13]
.endif
.endif
    add x20, x20, x8
.endm

.macro ALL_ROWS what, rows, kind
    \what \kind, 16, 17, 18, 19
.if \rows == 4
    \what \kind, 20, 21, 22, 23
    \what \kind, 24, 25, 26, 27
    \what \kind, 28, 29, 30, 31
.endif
.endm

// \rows rows of the product for the columns of one pass
.macro ROWS t, v, e, count, rows, kind
    cbz x9, 24f
    mov x14, x20
    ALL_ROWS GET, \rows, \kind
    b 25f
24: ALL_ROWS CLEAR, \rows, (\kind % 11)
25:
    mov x14, x5
    subs x17, x2, #\count
    b.lo 22f
21: LOAD_ROWS \rows, q, 16
    STEP \v, \e, \rows, \kind, 0
    STEP \v, \e, \rows, \kind, 1
.if \count == 4
    STEP \v, \e, \rows, \kind, 2
    STEP \v, \e, \rows, \kind, 3
.endif
    subs x17, x17, #\count
    b.hs 21b
22: adds x17, x17, #\count
    b.eq 26f
23: LOAD_ROWS \rows, \e, 16 / \count
    STEP \v, \e, \rows, \kind, 0
    subs x17, x17, #1
    b.ne 23b
26:
.if \kind == 1
    ldr q7, [x16]
.endif
    ALL_ROWS PUT, \rows, \kind
.endm

// The next elements of the rows at x10
.macro LOAD_ROWS rows, r, bytes
.if \rows == 4
    ldr \r\()5, [x10, x4]
    ldr \r\()6, [x10, x11]
    ldr \r\()7, [x10, x12]
.endif
    ldr \r\()4, [x10], #\bytes
.endm

// All rows for the columns of one pass
.macro PASS t, v, e, count, kind
LOCAL Lpass\kind\()_\t
    mov x19, x0
    mov x20, x7
    mov x21, x3
    subs x19, x19, #4
    b.lo 2f
1:  mov x10, x21
    ROWS \t, \v, \e, \count, 4, \kind
    add x21, x21, x4, lsl #2
    subs x19, x19, #4
    b.hs 1b
2:  adds x19, x19, #4
    b.eq 4f
3:  mov x10, x21
    ROWS \t, \v, \e, \count, 1, \kind
    add x21, x21, x4
    subs x19, x19, #1
    b.ne 3b
4:  ret
.endm

// ---- one column ----------------------------------------------------------------------------------
// Every row is a chain of its own, so nothing can be done with vectors unless A is turned, which
// costs as much as it saves. 16 chains at a time hide the latency of four cycles. Fewer rows
// than that go four at a time, the last one stands for those that do not exist.

// Row at \base + \offset: \count elements, or a single one
.macro CHAIN e, count, single, sum, base, offset
.if \single
    ldr \e\()4, [\base, \offset]
    fmadd \e\sum, \e\()4, \e\()0, \e\sum
.else
    ldr q4, [\base, \offset]
    fmla \e\sum, \e\()0, v4.\e[0]
    fmla \e\sum, \e\()1, v4.\e[1]
.if \count == 4
    fmla \e\sum, \e\()2, v4.\e[2]
    fmla \e\sum, \e\()3, v4.\e[3]
.endif
.endif
.endm
.macro CHAINS e, count, single, rows
    CHAIN \e, \count, \single, 16, x10, xzr
    CHAIN \e, \count, \single, 17, x10, x4
    CHAIN \e, \count, \single, 18, x10, x11
    CHAIN \e, \count, \single, 19, x10, x12
.if \rows == 16
.irp quad, 13, 15, 16
    CHAINS_OF_QUAD_\quad \e, \count, \single
.endr
.endif
.endm
.macro CHAINS_OF_QUAD_13 e, count, single
    CHAIN \e, \count, \single, 20, x13, xzr
    CHAIN \e, \count, \single, 21, x13, x4
    CHAIN \e, \count, \single, 22, x13, x11
    CHAIN \e, \count, \single, 23, x13, x12
.endm
.macro CHAINS_OF_QUAD_15 e, count, single
    CHAIN \e, \count, \single, 24, x15, xzr
    CHAIN \e, \count, \single, 25, x15, x4
    CHAIN \e, \count, \single, 26, x15, x11
    CHAIN \e, \count, \single, 27, x15, x12
.endm
.macro CHAINS_OF_QUAD_16 e, count, single
    CHAIN \e, \count, \single, 28, x16, xzr
    CHAIN \e, \count, \single, 29, x16, x4
    CHAIN \e, \count, \single, 30, x16, x11
    CHAIN \e, \count, \single, 31, x16, x12
.endm

.macro CHAIN_ADVANCE rows, bytes
    add x10, x10, #\bytes
.if \rows == 16
    add x13, x13, #\bytes
    add x15, x15, #\bytes
    add x16, x16, #\bytes
.endif
.endm

// \op = ldr or str: the sums of \rows rows from or to the column of C at x14
.macro CHAIN_SUMS op, e, rows
.irp sum, 16, 17, 18, 19
    \op \e\sum, [x14]
    add x14, x14, x8
.endr
.if \rows == 16
.irp sum, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31
    \op \e\sum, [x14]
    add x14, x14, x8
.endr
.endif
.endm

// The chains over all of k, for sums that are set
.macro CHAIN_STEPS e, count, rows
    mov x14, x5
    subs x17, x2, #\count
    b.lo 32f
31: ldr \e\()0, [x14]
    ldr \e\()1, [x14, x6]
    add x14, x14, x6, lsl #1
.if \count == 4
    ldr \e\()2, [x14]
    ldr \e\()3, [x14, x6]
    add x14, x14, x6, lsl #1
.endif
    CHAINS \e, \count, 0, \rows
    CHAIN_ADVANCE \rows, 16
    subs x17, x17, #\count
    b.hs 31b
32: adds x17, x17, #\count
    b.eq 34f
33: ldr \e\()0, [x14]
    add x14, x14, x6
    CHAINS \e, \count, 1, \rows
    CHAIN_ADVANCE \rows, 16 / \count
    subs x17, x17, #1
    b.ne 33b
34:
.endm

// x0 m > 0, x2 k, x3 a, x4 lda, x5 b, x6 ldb, x7 c, x8 ldc, x9 beta, all strides in bytes
.macro ONE_COLUMN t, e, count
SHARED rk_gemm_column_\t
    add x11, x4, x4
    add x12, x11, x4
1:  cmp x0, #16
    b.lo 4f
    mov x10, x3
    add x13, x10, x4, lsl #2
    add x15, x13, x4, lsl #2
    add x16, x15, x4, lsl #2
    add x3, x16, x4, lsl #2
    cbz x9, 2f
    mov x14, x7
    CHAIN_SUMS ldr, \e, 16
    b 3f
2:
.irp sum, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31
    movi d\sum, #0
.endr
3:  CHAIN_STEPS \e, \count, 16
    mov x14, x7
    CHAIN_SUMS str, \e, 16
    mov x7, x14
    subs x0, x0, #16
    b.ne 1b
    ret
    // up to four rows
4:  cmp x0, #2
    csel x4, x4, xzr, hs
    csel x13, x8, xzr, hs
    cmp x0, #3
    csel x11, x11, x4, hs
    add x14, x8, x8
    csel x15, x14, x13, hs
    cmp x0, #4
    csel x12, x12, x11, hs
    add x14, x14, x8
    csel x16, x14, x15, hs
    mov x10, x3
    cbz x9, 5f
    ldr \e\()16, [x7]
    ldr \e\()17, [x7, x13]
    ldr \e\()18, [x7, x15]
    ldr \e\()19, [x7, x16]
    b 6f
5:
.irp sum, 16, 17, 18, 19
    movi d\sum, #0
.endr
6:  CHAIN_STEPS \e, \count, 4
    str \e\()16, [x7]
    str \e\()17, [x7, x13]
    str \e\()18, [x7, x15]
    str \e\()19, [x7, x16]
    add x7, x7, x8, lsl #2
    add x3, x3, x4, lsl #2
    subs x0, x0, #4
    b.hi 4b
    ret
.endm

// The product: x0 m, x1 n, x2 k > 0, x3 a, x4 lda, x5 b, x6 ldb, x7 c, stack: ldc, beta
.macro SMALL t, v, e, count, shift
.ifc \t, f32
PASS \t, \v, \e, \count, 12
PASS \t, \v, \e, \count, 13
.endif
PASS \t, \v, \e, \count, 1
PASS \t, \v, \e, \count, 2
PASS \t, \v, \e, \count, 3
PASS \t, \v, \e, \count, 4
ONE_COLUMN \t, \e, \count

SHARED rk_gemm_small_\t
    ldp x8, x9, [sp]
    lsl x4, x4, #\shift
    lsl x6, x6, #\shift
    lsl x8, x8, #\shift
    cmp x1, #1
    b.eq _rk_gemm_column_\t
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    add x11, x4, x4
    add x12, x11, x4
.ifc \t, f32
    cmp x1, #4
    b.hs 1f
    cmp x1, #3
    b.eq 5f
    bl Lpass12_\t
    b 9f
5:  bl Lpass13_\t
    b 9f
.endif
1:  subs x1, x1, #4 * \count            // passes of four whole vectors
    b.lo 2f
    mov x15, #48
    bl Lpass4_\t
    add x5, x5, #64
    add x7, x7, #64
    b 1b
2:  adds x1, x1, #4 * \count
    b.eq 9f
    lsl x15, x1, #\shift
    sub x15, x15, #16                   // negative when the vector starts in the pass before
    neg x10, x1
    and x10, x10, #\count - 1           // lanes that are done already
    adr x16, Lnew_\t
    sub x16, x16, x10, lsl #\shift
    cmp x1, #3 * \count
    b.ls 3f
    bl Lpass4_\t
    b 9f
3:  cmp x1, #2 * \count
    b.ls 4f
    bl Lpass3_\t
    b 9f
4:  cmp x1, #\count
    b.ls 6f
    bl Lpass2_\t
    b 9f
6:  bl Lpass1_\t
9:  ldp x19, x20, [sp, #16]
    ldr x21, [sp, #32]
    ldp x29, x30, [sp], #48
    ret

// Read from Lnew - 4 i on: the first i lanes are zeros, the others ones
.p2align 4
    .quad 0, 0
Lnew_\t:
    .quad -1, -1
.endm

SMALL f32, 4s, s, 4, 2
SMALL f64, 2d, d, 2, 3
