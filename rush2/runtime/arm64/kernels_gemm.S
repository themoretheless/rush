// Matrix products, the entries: C = beta*C + A*B with beta 0 or 1, row major.
//
//   rk_gemm_f32(m, n, k, a, lda, b, ldb, c, ldc, beta, work)     A is m x k, B k x n
//   rk_gemm_f64                   all f64
//   rk_gemm_i8                    A and B i8, C i32 modulo 2^32
//   rk_gemm_f32_work(m, n, k)     bytes of work memory, 0 when none is needed
//
//   rk_ger_f32(m, n, x, y, c, ldc, beta, work)     C = beta*C + x*y', the product with k = 1
//   rk_ger_f32_work(m, n)                          f64 as well
//
// Strides count elements. With beta = 0 C is not read. C must not overlap the others.
//
// Element c[i][j] is one chain: it starts with +0, or with what C holds when beta = 1, and adds
// a[i][0] * b[0][j], a[i][1] * b[1][j], ... in this order, each with one rounding. So the bits
// depend on the numbers only, not on the shapes, the unit or the number of threads. (A matrix
// times a vector as rk_gemv_f32 has it is something else: a dot product for every row.)
//
// For several threads: rk_gemm_f32_next_k(k) says how many of the k steps that are left are a
// good block. For each block, threads pack pieces of 16 rows of A (rk_gemm_f32_pack_a) and of
// 64 columns (f64: 32) of B (_pack_b), then multiply any set of pieces (_block, on the matrix
// unit, or _block_neon), with beta = 1 from the second block on. A piece of C takes its blocks
// of k in rising order; different pieces do not wait for each other.
#include "kernels.inc"
#include "kernels_gemm.inc"

// m, n, k > 0 in x0, x1, x2
.macro IF_SMALL t, count_shift, target
    add x9, x1, #(1 << \count_shift) - 1
    lsr x9, x9, #\count_shift
    mul x9, x9, x0
    mul x9, x9, x2
    cmp x9, #SMALL_\t
    b.ls \target
.endm

// Common to all types: what happens when a dimension is not positive
.macro ENTER t
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    cmp x2, #1
    b.lt Lempty_\t
.endm

.macro FLOAT_PRODUCT t, count_shift
FUNC rk_gemm_\t
    ENTER \t
    IF_SMALL \t, \count_shift, 2f
    UNLESS_FEATURE FEATURE_SME, 1f
    b _rk_gemm_sme_\t
1:  cmp x1, #1
    b.eq 2f                             // packing does not pay
    b _rk_gemm_neon_\t
2:  b _rk_gemm_small_\t
9:  ret
.endm

.macro OUTER_PRODUCT t
FUNC rk_ger_\t
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-32]!
    str x7, [sp, #16]
    mov x7, x4
    mov x5, x3
    mov x3, x2
    mov x6, x1
    mov x2, #1
    mov x4, #1
    bl _rk_gemm_\t
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret

FUNC rk_ger_\t\()_work
    mov x2, #1
    b _rk_gemm_\t\()_work
.endm

// k = 0: C = beta*C
.macro EMPTY t, size
LOCAL Lempty_\t
    ldp x8, x9, [sp]
    cbnz x9, 9f
.if \size == 8
    lsl x1, x1, #3
    lsl x8, x8, #3
.else
    lsl x1, x1, #2
    lsl x8, x8, #2
.endif
1:  mov x9, #0
2:  str wzr, [x7, x9]
    add x9, x9, #4
    cmp x9, x1
    b.lo 2b
    add x7, x7, x8
    subs x0, x0, #1
    b.ne 1b
9:  ret
.endm

FUNC rk_gemm_i8
    ENTER i8
    UNLESS_FEATURE FEATURE_SME, 1f
    b _rk_gemm_sme_i8
1:  b _rk_gemm_neon_i8
9:  ret

// ---- sizes ----------------------------------------------------------------------------------------

// \a = log2 of the size of an element of A, \c of C, \step of the bytes of A in one step
.macro SIZES t, a, c, step
// x0 m, x1 n, x2 k -> bytes of work memory
FUNC rk_gemm_\t\()_work
    cmp x0, #1
    b.lt 9f
    cmp x1, #1
    b.lt 9f
    cmp x2, #1
    b.lt 9f
.ifnc \t, i8
    IF_SMALL \t, 4 - \c, 9f
.endif
    WORK_BYTES \a, \c, \step
    ret
9:  mov x0, #0
    ret

// x0 = steps of k that are left -> how many of them form the next block
FUNC rk_gemm_\t\()_next_k
    cmp x0, #0
    b.le 1f
    lsl x1, x0, #\a
    NEXT_BLOCK_K x0, x1
    lsr x0, x0, #\a
    ret
1:  mov x0, #0
    ret

// x0 m, x1 k -> bytes of A packed. Every 16 rows take rk_gemm_t_pack_a_bytes(16, k)
FUNC rk_gemm_\t\()_pack_a_bytes
    add x0, x0, #PANEL_ROWS - 1
    and x0, x0, #~(PANEL_ROWS - 1)
    lsl x1, x1, #\a
    add x1, x1, #63
    and x1, x1, #~63
    mul x0, x0, x1
    ret

// x0 k, x1 n -> bytes of B packed. Every 256 bytes of a row of C take the same share
FUNC rk_gemm_\t\()_pack_b_bytes
    lsl x0, x0, #\a
    add x0, x0, #(1 << \step) - 1
    lsr x0, x0, #\step
    lsl x1, x1, #\c
    add x1, x1, #STRIP - 1
    and x1, x1, #~(STRIP - 1)
    mul x0, x0, x1
    ret
.endm

FLOAT_PRODUCT f32, 2
FLOAT_PRODUCT f64, 1
OUTER_PRODUCT f32
OUTER_PRODUCT f64
EMPTY f32, 4
EMPTY f64, 8
EMPTY i8, 4
SIZES f32, 2, 2, 2
SIZES f64, 3, 3, 3
SIZES i8, 0, 2, 2
