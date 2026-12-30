// Reductions of arrays of f32 and f64: sum, dot, min, max, argmin, argmax.
//
// The sum of floats is defined with 32 lanes: element i is added to lane i mod 32, the lanes
// start at -0.0, then lanes[j] += lanes[j + w] for w = 16, 8, 4, 2, 1. An input of more than
// BLOCK elements is cut into blocks of BLOCK; the lanes of the blocks are added pairwise,
// neighbours first (1, 2, 4... blocks), before the 32 lanes are joined. So the bits do not
// depend on the vector unit or on the number of threads:
//
//   whole array        rk_sum_f32(x, n)
//   piece of a thread  rk_sum_f32_lanes(x, n, lanes), pieces of 2^p blocks each,
//   then               rk_lanes_add_f32(lanes, other) neighbours first, rk_lanes_join_f32(lanes)
//
// rk_sum_f32_neon and so on leave the matrix unit alone: threads of one cluster share a
// single one, so together they are faster without it.
// Half precision (rk_dot_f16, rk_dot_bf16, and _f32 behind them when only x is short) is
// widened exactly to f32 first.
//
// NEON takes one block after the other: its lanes fill 8 registers (f64: 16). From four
// blocks on the matrix unit takes several blocks at once: independent chains hide its
// latency, and it reads the L2 cache at 200 bytes a cycle where NEON gets 28.
#include "kernels.inc"

.set BLOCK_SHIFT, 14
.set BLOCK, 1 << BLOCK_SHIFT
.set LEVELS, 32                         // enough for 2^46 elements

// ---- sums on NEON ---------------------------------------------------------------------------

// Lanes v\acc += x, or fma(x, y, v\acc)
.macro ACCUMULATE op, v, acc, x, y
.ifc \op, sum
    fadd v\acc\().\v, v\acc\().\v, v\x\().\v
.else
    fmla v\acc\().\v, v\x\().\v, v\y\().\v
.endif
.endm

// v\a..v\d (\v lanes) = 64 bytes of lanes from element \at of an array of kind \k at \base.
// The caller moves the addresses once a round: loads that also write their address back
// take a load slot more
.macro LOAD_FOUR k, base, at, a, b, c, d
.ifc \k, f16
    ldp q\a, q\c, [\base, #2 * \at]
    fcvtl2 v\b\().4s, v\a\().8h
    fcvtl v\a\().4s, v\a\().4h
    fcvtl2 v\d\().4s, v\c\().8h
    fcvtl v\c\().4s, v\c\().4h
.endif
.ifc \k, bf16
    ldp q\a, q\c, [\base, #2 * \at]
    shll2 v\b\().4s, v\a\().8h, #16
    shll v\a\().4s, v\a\().4h, #16
    shll2 v\d\().4s, v\c\().8h, #16
    shll v\c\().4s, v\c\().4h, #16
.endif
.ifc \k, f32
    ldp q\a, q\b, [\base, #4 * \at]
    ldp q\c, q\d, [\base, #4 * \at + 32]
.endif
.ifc \k, f64
    ldp q\a, q\b, [\base, #8 * \at]
    ldp q\c, q\d, [\base, #8 * \at + 32]
.endif
.endm

// v\r = one vector of lanes, the address moves on
.macro LOAD_ONE k, base, r
.ifc \k, f16
    ldr d\r, [\base], #8
    fcvtl v\r\().4s, v\r\().4h
.endif
.ifc \k, bf16
    ldr d\r, [\base], #8
    shll v\r\().4s, v\r\().4h, #16
.endif
.ifc \k, f32
    ldr q\r, [\base], #16
.endif
.ifc \k, f64
    ldr q\r, [\base], #16
.endif
.endm

// v\r = the last x2 elements, fewer than a vector; the other lanes keep what they hold
.macro LOAD_PART k, base, r
.ifc \k, f64
    ld1 {v\r\().d}[0], [\base]
.endif
.ifc \k, f32
    LOAD_PART_LANES s, \base, \r, 4
.endif
.ifc \k, f16
    LOAD_PART_LANES h, \base, \r, 2
    fcvtl v\r\().4s, v\r\().4h
.endif
.ifc \k, bf16
    LOAD_PART_LANES h, \base, \r, 2
    shll v\r\().4s, v\r\().4h, #16
.endif
.endm
.macro LOAD_PART_LANES e, base, r, size
    ld1 {v\r\().\e}[0], [\base], #\size
    cmp x2, #2
    b.lo 3f
    ld1 {v\r\().\e}[1], [\base], #\size
    b.eq 3f
    ld1 {v\r\().\e}[2], [\base]
3:
.endm

// The lanes in four registers take 64 bytes of lanes from element \at on
.macro FOUR op, v, kx, ky, at, a, b, c, d
    LOAD_FOUR \kx, x0, \at, 0, 1, 2, 3
.ifc \op, dot
    LOAD_FOUR \ky, x1, \at, 4, 5, 6, 7
.endif
    ACCUMULATE \op, \v, \a, 0, 4
    ACCUMULATE \op, \v, \b, 1, 5
    ACCUMULATE \op, \v, \c, 2, 6
    ACCUMULATE \op, \v, \d, 3, 7
.endm

// The next vector of the rest goes to the lanes in v\acc; when only a part of it exists,
// that is the end (label 9)
.macro ONE op, name, v, kx, ky, count, acc
    subs x2, x2, #\count
    b.lo 1f
    LOAD_ONE \kx, x0, 0
.ifc \op, dot
    LOAD_ONE \ky, x1, 4
.endif
    ACCUMULATE \op, \v, \acc, 0, 4
    b 2f
1:  adds x2, x2, #\count
    b.eq 9f
    bl Lpart_\name
    ACCUMULATE \op, \v, \acc, 0, 4
    b 9f
2:
.endm

// v0 (and v4) = the last x2 elements, fewer than a vector, and such numbers behind
// them that the lanes keep their value: -0.0, for dot -0.0 * 0
.macro PART op, name, kx, ky
LOCAL Lpart_\name
    movi v0.2d, #0
.ifc \kx, f64
    fneg v0.2d, v0.2d
.endif
.ifc \kx, f32
    fneg v0.4s, v0.4s
.endif
.ifc \kx, f16
    fneg v0.4h, v0.4h
.endif
.ifc \kx, bf16
    fneg v0.4h, v0.4h                   // the sign stands in the same bit
.endif
    LOAD_PART \kx, x0, 0
.ifc \op, dot
    movi v4.2d, #0
    LOAD_PART \ky, x1, 4
.endif
    ret
.endm

.macro ALL_LANES t, macro:vararg
.irp r, 16, 17, 18, 19, 20, 21, 22, 23
    \macro \r
.endr
.ifc \t, f64
.irp r, 24, 25, 26, 27, 28, 29, 30, 31
    \macro \r
.endr
.endif
.endm

.macro CLEAR_f32 r
    movi v\r\().4s, #0x80, lsl #24
.endm
.macro CLEAR_f64 r
    fneg v\r\().2d, v0.2d
.endm

// Lanes of 32 values to and from memory; ADD_LANES adds them to those in the registers
.macro STORE_LANES t, at
    stp q16, q17, [\at]
    stp q18, q19, [\at, #32]
    stp q20, q21, [\at, #64]
    stp q22, q23, [\at, #96]
.ifc \t, f64
    stp q24, q25, [\at, #128]
    stp q26, q27, [\at, #160]
    stp q28, q29, [\at, #192]
    stp q30, q31, [\at, #224]
.endif
.endm

.macro LOAD_LANES t, at
    ldp q16, q17, [\at]
    ldp q18, q19, [\at, #32]
    ldp q20, q21, [\at, #64]
    ldp q22, q23, [\at, #96]
.ifc \t, f64
    ldp q24, q25, [\at, #128]
    ldp q26, q27, [\at, #160]
    ldp q28, q29, [\at, #192]
    ldp q30, q31, [\at, #224]
.endif
.endm

.macro ADD_FOUR_LANES v, at, offset, a, b, c, d
    ldp q0, q1, [\at, #\offset]
    ldp q2, q3, [\at, #\offset + 32]
    fadd v\a\().\v, v0.\v, v\a\().\v
    fadd v\b\().\v, v1.\v, v\b\().\v
    fadd v\c\().\v, v2.\v, v\c\().\v
    fadd v\d\().\v, v3.\v, v\d\().\v
.endm

.macro ADD_LANES t, v, at
    ADD_FOUR_LANES \v, \at, 0, 16, 17, 18, 19
    ADD_FOUR_LANES \v, \at, 64, 20, 21, 22, 23
.ifc \t, f64
    ADD_FOUR_LANES \v, \at, 128, 24, 25, 26, 27
    ADD_FOUR_LANES \v, \at, 192, 28, 29, 30, 31
.endif
.endm

// The 32 lanes become one value in v0
.macro JOIN t
.ifc \t, f64
    fadd v16.2d, v16.2d, v24.2d
    fadd v17.2d, v17.2d, v25.2d
    fadd v18.2d, v18.2d, v26.2d
    fadd v19.2d, v19.2d, v27.2d
    fadd v20.2d, v20.2d, v28.2d
    fadd v21.2d, v21.2d, v29.2d
    fadd v22.2d, v22.2d, v30.2d
    fadd v23.2d, v23.2d, v31.2d
    fadd v16.2d, v16.2d, v20.2d
    fadd v17.2d, v17.2d, v21.2d
    fadd v18.2d, v18.2d, v22.2d
    fadd v19.2d, v19.2d, v23.2d
    fadd v16.2d, v16.2d, v18.2d
    fadd v17.2d, v17.2d, v19.2d
    fadd v16.2d, v16.2d, v17.2d
    faddp d0, v16.2d
.else
    fadd v16.4s, v16.4s, v20.4s
    fadd v17.4s, v17.4s, v21.4s
    fadd v18.4s, v18.4s, v22.4s
    fadd v19.4s, v19.4s, v23.4s
    fadd v16.4s, v16.4s, v18.4s
    fadd v17.4s, v17.4s, v19.4s
    fadd v16.4s, v16.4s, v17.4s
    ext v17.16b, v16.16b, v16.16b, #8
    fadd v16.2s, v16.2s, v17.2s
    faddp s0, v16.2s
.endif
.endm

// ---- sums on the matrix unit ------------------------------------------------------------------
// Loads of four vectors are the fast ones. For f64 they are the 32 lanes of one block, which
// go to one group of four vectors of ZA. For f32 they are two rounds of a block, so four
// blocks are loaded into registers four apart: z0..z3 are then the lanes 0..15 of all four
// blocks, z4..z7 the lanes 16..31, z8..z15 the next round.

.macro ADD_GROUP op, e, group, a, b, c, d
.ifc \op, sum
    fadd za.\e[w8, \group, vgx4], {z\a\().\e-z\b\().\e}
.else
    fmla za.\e[w8, \group, vgx4], {z\a\().\e-z\b\().\e}, {z\c\().\e-z\d\().\e}
.endif
.endm

.macro LOAD_ROUNDS a, b, c, d, base, index
    ld1b {z\a\().b, z\b\().b, z\c\().b, z\d\().b}, pn8/z, [\base, \index]
.endm

// Two rounds of four f32 blocks at \p \q \s \u, groups \g and \h
.macro FOUR_BLOCKS op, g, h, p, q, s, u
    LOAD_ROUNDS 0, 4, 8, 12, \p, x9
    LOAD_ROUNDS 1, 5, 9, 13, \q, x9
    LOAD_ROUNDS 2, 6, 10, 14, \s, x9
    LOAD_ROUNDS 3, 7, 11, 15, \u, x9
.ifc \op, dot
    LOAD_ROUNDS 16, 20, 24, 28, \p, x10
    LOAD_ROUNDS 17, 21, 25, 29, \q, x10
    LOAD_ROUNDS 18, 22, 26, 30, \s, x10
    LOAD_ROUNDS 19, 23, 27, 31, \u, x10
.endif
    ADD_GROUP \op, s, \g, 0, 3, 16, 19
    ADD_GROUP \op, s, \h, 4, 7, 20, 23
    ADD_GROUP \op, s, \g, 8, 11, 24, 27
    ADD_GROUP \op, s, \h, 12, 15, 28, 31
.endm

.macro ONE_BLOCK op, group, base
    ld1b {z0.b-z3.b}, pn8/z, [\base, x9]
.ifc \op, dot
    ld1b {z4.b-z7.b}, pn8/z, [\base, x10]
.endif
    ADD_GROUP \op, d, \group, 0, 3, 4, 7
.endm

// \blocks (4 or 8) whole blocks at x0 (and x1): their joined lanes go to x3
.macro GROUP op, t, blocks
LOCAL Lgroup\blocks\()_\op\()_\t
    SAVE_D8_D15
    sub x10, x1, x0
    mov x4, x0
.irp r, 5, 6, 7, 11, 12, 13, 14
.ifc \t, f64
    add x0, x0, #BLOCK / 512, lsl #12
.else
    add x0, x0, #BLOCK / 1024, lsl #12
.endif
    mov x\r, x0
.endr
    smstart
    ptrue pn8.b
    mov w8, #0
.ifc \t, f64
    mov z0.d, #0x8000000000000000
.else
    mov z0.s, #0x80000000
.endif
    mov z1.d, z0.d
    mov z2.d, z0.d
    mov z3.d, z0.d
.irp group, 0, 1, 2, 3, 4, 5, 6, 7
    mova za.d[w8, \group, vgx4], {z0.d-z3.d}
.endr
    mov x9, #0
1:
.ifc \t, f64
    ONE_BLOCK \op, 0, x4
    ONE_BLOCK \op, 1, x5
    ONE_BLOCK \op, 2, x6
    ONE_BLOCK \op, 3, x7
.if \blocks == 8
    ONE_BLOCK \op, 4, x11
    ONE_BLOCK \op, 5, x12
    ONE_BLOCK \op, 6, x13
    ONE_BLOCK \op, 7, x14
.endif
.else
    FOUR_BLOCKS \op, 0, 1, x4, x5, x6, x7
.if \blocks == 8
    FOUR_BLOCKS \op, 2, 3, x11, x12, x13, x14
.endif
.endif
    add x9, x9, #256
    add x10, x10, #256
.ifc \t, f64
    cmp x9, #BLOCK / 512, lsl #12
.else
    cmp x9, #BLOCK / 1024, lsl #12
.endif
    b.ne 1b
    // neighbours first
.ifc \t, f64
    mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
    mova {z4.d-z7.d}, za.d[w8, 1, vgx4]
    mova {z16.d-z19.d}, za.d[w8, 2, vgx4]
    mova {z20.d-z23.d}, za.d[w8, 3, vgx4]
    ADD4_Z 0, 1, 2, 3, 4, 5, 6, 7
    ADD4_Z 16, 17, 18, 19, 20, 21, 22, 23
    ADD4_Z 0, 1, 2, 3, 16, 17, 18, 19
.if \blocks == 8
    mova {z4.d-z7.d}, za.d[w8, 4, vgx4]
    mova {z16.d-z19.d}, za.d[w8, 5, vgx4]
    mova {z20.d-z23.d}, za.d[w8, 6, vgx4]
    mova {z24.d-z27.d}, za.d[w8, 7, vgx4]
    ADD4_Z 4, 5, 6, 7, 16, 17, 18, 19
    ADD4_Z 20, 21, 22, 23, 24, 25, 26, 27
    ADD4_Z 4, 5, 6, 7, 20, 21, 22, 23
    ADD4_Z 0, 1, 2, 3, 4, 5, 6, 7
.endif
    st1b {z0.b-z3.b}, pn8, [x3]
.else
    // z0..z3 lanes 0..15 of the first four blocks, z4..z7 lanes 16..31
    mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
    mova {z4.d-z7.d}, za.d[w8, 1, vgx4]
    ADD2_Z 0, 4, 1, 5
    ADD2_Z 2, 6, 3, 7
    ADD2_Z 0, 4, 2, 6
.if \blocks == 8
    mova {z16.d-z19.d}, za.d[w8, 2, vgx4]
    mova {z20.d-z23.d}, za.d[w8, 3, vgx4]
    ADD2_Z 16, 20, 17, 21
    ADD2_Z 18, 22, 19, 23
    ADD2_Z 16, 20, 18, 22
    ADD2_Z 0, 4, 16, 20
.endif
    mov z1.d, z4.d
    st1b {z0.b-z1.b}, pn8, [x3]
.endif
    smstop
    RESTORE_D8_D15
    ret
.endm

.macro ADD2_Z a, b, x, y
    fadd z\a\().s, z\a\().s, z\x\().s
    fadd z\b\().s, z\b\().s, z\y\().s
.endm
.macro ADD4_Z a, b, c, d, x, y, u, w
    fadd z\a\().d, z\a\().d, z\x\().d
    fadd z\b\().d, z\b\().d, z\y\().d
    fadd z\c\().d, z\c\().d, z\u\().d
    fadd z\d\().d, z\d\().d, z\w\().d
.endm

// ---- whole arrays --------------------------------------------------------------------------------

// What the tree has to know about a reduction: \name = its routine for a block, routines
// for groups of four and eight blocks (0 = none), log2 of the sizes of the elements
.set KIND_BLOCK, 0
.set KIND_GROUP4, 4
.set KIND_GROUP8, 8
.set KIND_SHIFTS, 12
.macro KIND name, groups, shift_x, shift_y
.p2align 2
Lkind_\name:
    .long Lblock_\name - Lkind_\name
.if \groups
    .long Lgroup4_\name - Lkind_\name, Lgroup8_\name - Lkind_\name
.else
    .long 0, 0
.endif
    .long \shift_x, \shift_y
.endm

.macro REDUCTION op, name, t, v, count, kx, ky, shift_x, shift_y, groups
PART \op, \name, \kx, \ky

// Lanes of the x2 <= BLOCK elements at x0 (and x1)
LOCAL Lblock_\name
.if \groups
.ifc \op, dot
    cbnz x4, 0f
    cmp x2, #(4096 >> \shift_x)
    b.lo 0f
    UNLESS_FEATURE FEATURE_SME, 0f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    SAVE_D8_D15
    sub sp, sp, #256
    mov x13, sp
.ifc \t, f64
    and x11, x2, #-32
.else
    and x11, x2, #-64
.endif
    lsl x12, x11, #\shift_x
    mov x9, #0
    smstart
    ptrue pn8.b
    mov w8, #0
.ifc \t, f64
    mov z0.d, #0x8000000000000000
    mov z1.d, z0.d
    mov z2.d, z0.d
    mov z3.d, z0.d
    mova za.d[w8, 0, vgx4], {z0.d-z3.d}
11: ld1b {z0.b-z3.b}, pn8/z, [x0, x9]
    ld1b {z4.b-z7.b}, pn8/z, [x1, x9]
    fmla za.d[w8, 0, vgx4], {z0.d-z3.d}, {z4.d-z7.d}
    add x9, x9, #256
    cmp x9, x12
    b.lo 11b
    mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
    st1b {z0.b-z3.b}, pn8, [x13]
.else
    mov z0.s, #0x80000000
    mov z1.d, z0.d
    mova za.d[w8, 0, vgx2], {z0.d-z1.d}
11: ld1b {z0.b-z3.b}, pn8/z, [x0, x9]
    ld1b {z4.b-z7.b}, pn8/z, [x1, x9]
    fmla za.s[w8, 0, vgx2], {z0.s-z1.s}, {z4.s-z5.s}
    fmla za.s[w8, 0, vgx2], {z2.s-z3.s}, {z6.s-z7.s}
    add x9, x9, #256
    cmp x9, x12
    b.lo 11b
    mova {z0.d-z1.d}, za.d[w8, 0, vgx2]
    st1b {z0.b-z1.b}, pn8, [x13]
.endif
    smstop
    LOAD_LANES \t, x13
    add sp, sp, #256
    RESTORE_D8_D15
    ldp x29, x30, [sp], #16
    add x0, x0, x12
    add x1, x1, x12
    sub x2, x2, x11
    mov x17, x30
    subs x2, x2, #32
    b.hs 1f                             // 32 more f32 values, continue on NEON
    b 2f
.endif
.endif
0:  mov x17, x30
    movi v0.2d, #0
    ALL_LANES \t, CLEAR_\t
    subs x2, x2, #32
    b.lo 2f
1:  FOUR \op, \v, \kx, \ky, 0, 16, 17, 18, 19
.ifc \t, f64
    FOUR \op, \v, \kx, \ky, 8, 20, 21, 22, 23
    FOUR \op, \v, \kx, \ky, 16, 24, 25, 26, 27
    FOUR \op, \v, \kx, \ky, 24, 28, 29, 30, 31
.else
    FOUR \op, \v, \kx, \ky, 16, 20, 21, 22, 23
.endif
    add x0, x0, #32 << \shift_x
.ifc \op, dot
    add x1, x1, #32 << \shift_y
.endif
    subs x2, x2, #32
    b.hs 1b
2:  adds x2, x2, #32
    b.eq 9f
    ALL_LANES \t, ONE \op, \name, \v, \kx, \ky, \count,
9:  ret x17

.if \groups
GROUP \op, \t, 4
GROUP \op, \t, 8
.endif
KIND \name, \groups, \shift_x, \shift_y
.endm

// Lanes of all x2 elements at x0 (and x1) by the reduction x5; x4 = 1 to keep off the matrix
// unit. A stack holds the lanes of finished groups of 2^p blocks, larger ones below, as the
// digits of a counter hold its value
.macro TREE t, v, shift
LOCAL Ltree_\t
    ldrsw x9, [x5, #KIND_BLOCK]
    add x9, x5, x9
    cmp x2, #BLOCK
    b.hi 1f
    br x9
1:  stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    str x27, [sp, #80]
    sub sp, sp, #LEVELS * (32 << \shift)
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, #0                         // blocks done
    mov x23, sp                         // free place of the stack
    mov x26, x5
    mov x27, x9
    ldr w25, [x5, #KIND_GROUP4]         // 0 = one block after the other
    cmp x4, #0
    csel x25, x25, xzr, eq
    UNLESS_FEATURE FEATURE_SME, 2f
    b 1f
2:  mov x25, #0
1:  mov x0, x19
    mov x1, x20
    lsr x9, x21, #BLOCK_SHIFT
    cmp x9, #4
    b.lo 3f
    cbz x25, 3f
    mov x24, #4
    ldrsw x10, [x26, #KIND_GROUP4]
    cmp x9, #8
    b.lo 2f
    mov x24, #8
    ldrsw x10, [x26, #KIND_GROUP8]
2:  add x10, x26, x10
    mov x3, x23
    blr x10
    LOAD_LANES \t, x23
    b 4f
3:  mov x24, #1
    mov x2, #BLOCK
    cmp x21, x2
    csel x2, x21, x2, lo
    cmp x25, #0
    cset x4, eq
    blr x27
4:  lsl x9, x24, #BLOCK_SHIFT
    ldp w10, w11, [x26, #KIND_SHIFTS]
    lsl x10, x9, x10
    lsl x11, x9, x11
    add x19, x19, x10
    add x20, x20, x11
    subs x21, x21, x9
    csel x21, x21, xzr, hi
    mov x9, x24
5:  tst x22, x9
    b.eq 6f
    sub x23, x23, #32 << \shift
    ADD_LANES \t, \v, x23
    lsl x9, x9, #1
    b 5b
6:  STORE_LANES \t, x23
    add x22, x22, x24
    cbz x21, 7f
    add x23, x23, #32 << \shift
    b 1b
7:  mov x9, sp
    cmp x23, x9
    b.eq 8f
    sub x23, x23, #32 << \shift
    ADD_LANES \t, \v, x23
    b 7b
8:  mov sp, x29
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldr x27, [sp, #80]
    ldp x29, x30, [sp], #96
    ret
.endm

// Arguments of a reduction become x0 = x, x1 = y, x2 = n >= 0, x3 = lanes
.macro ENTER_REDUCTION op, name
.ifc \op, sum
    mov x3, x2
    mov x2, x1
.endif
    cmp x2, #0
    csel x2, x2, xzr, gt
    adr x5, Lkind_\name
.endm

// \suffix = _neon and \neon = 1: never the matrix unit
.macro ENTRY_PAIR op, name, t, suffix, neon
FUNC rk_\name\suffix
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ENTER_REDUCTION \op, \name
    mov x4, #\neon
    bl Ltree_\t
    JOIN \t
    ldp x29, x30, [sp], #16
    ret

FUNC rk_\name\()_lanes\suffix
    ENTER_REDUCTION \op, \name
    mov x4, #\neon
    b Lstore_\t
.endm

.macro ENTRIES op, name, t, groups
ENTRY_PAIR \op, \name, \t, , 0
.if \groups
ENTRY_PAIR \op, \name, \t, _neon, 1
.endif
.endm

.macro LANES t, v, shift
TREE \t, \v, \shift

LOCAL Lstore_\t
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x3, [sp, #16]
    bl Ltree_\t
    ldr x3, [sp, #16]
    STORE_LANES \t, x3
    ldp x29, x30, [sp], #32
    ret

FUNC rk_lanes_add_\t
    LOAD_LANES \t, x1
    ADD_LANES \t, \v, x0
    STORE_LANES \t, x0
    ret

FUNC rk_lanes_join_\t
    LOAD_LANES \t, x0
    JOIN \t
    ret
.endm

REDUCTION sum, sum_f32, f32, 4s, 4, f32, f32, 2, 2, 1
REDUCTION dot, dot_f32, f32, 4s, 4, f32, f32, 2, 2, 1
REDUCTION dot, dot_f16, f32, 4s, 4, f16, f16, 1, 1, 0
REDUCTION dot, dot_bf16, f32, 4s, 4, bf16, bf16, 1, 1, 0
REDUCTION dot, dot_f16_f32, f32, 4s, 4, f16, f32, 1, 2, 0
REDUCTION dot, dot_bf16_f32, f32, 4s, 4, bf16, f32, 1, 2, 0
REDUCTION sum, sum_f64, f64, 2d, 2, f64, f64, 3, 3, 1
REDUCTION dot, dot_f64, f64, 2d, 2, f64, f64, 3, 3, 1
LANES f32, 4s, 2
LANES f64, 2d, 3
ENTRIES sum, sum_f32, f32, 1
ENTRIES dot, dot_f32, f32, 1
ENTRIES dot, dot_f16, f32, 0
ENTRIES dot, dot_bf16, f32, 0
ENTRIES dot, dot_f16_f32, f32, 0
ENTRIES dot, dot_bf16_f32, f32, 0
ENTRIES sum, sum_f64, f64, 1
ENTRIES dot, dot_f64, f64, 1
