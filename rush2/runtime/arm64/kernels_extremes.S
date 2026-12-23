// Smallest and largest element of arrays of f32 and f64, and where it stands.
//
//   rk_max_f32(x, n) -> f32      -infinity when n = 0; NaN is skipped, -0 < +0
//   rk_argmax_f32(x, n) -> i     smallest i such that x[i] equals the largest element,
//                                -1 when there is no element or only NaN
// and the same with min and f64. The order of the comparisons does not change the result
// (a signalling NaN is the exception: it may hide elements before it).
#include "kernels.inc"

.set PIECE, 1024                        // elements between two looks at the best one so far

.macro EIGHT op, v
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ldp q4, q5, [x0, #64]
    ldp q6, q7, [x0, #96]
    add x0, x0, #128
    \op v16.\v, v16.\v, v0.\v
    \op v17.\v, v17.\v, v1.\v
    \op v18.\v, v18.\v, v2.\v
    \op v19.\v, v19.\v, v3.\v
    \op v20.\v, v20.\v, v4.\v
    \op v21.\v, v21.\v, v5.\v
    \op v22.\v, v22.\v, v6.\v
    \op v23.\v, v23.\v, v7.\v
.endm

.macro COPY_16 r
    mov v\r\().16b, v16.16b
.endm

// v0 = the one value of all lanes of v16
.macro ACROSS_f32 op
    \op\()v s0, v16.4s
.endm
.macro ACROSS_f64 op
    \op\()p d0, v16.2d
.endm

// \start = upper half word of the infinity every element beats, \better = condition after
// fcmp x, best when x is better
.macro EXTREME name, op, start, better, t, v, s, count, shift
// x0 = x, x1 = n -> v0
FUNC rk_\name\()_\t
    mov x2, #\start << 16
.ifc \t, f64
    lsl x2, x2, #32
    dup v16.2d, x2
.else
    dup v16.4s, w2
.endif
    cmp x1, #\count
    b.lt 5f
.irp r, 17, 18, 19, 20, 21, 22, 23
    COPY_16 \r
.endr
    subs x1, x1, #8 * \count
    b.lo 2f
1:  EIGHT \op, \v
    subs x1, x1, #8 * \count
    b.hs 1b
    \op v20.\v, v20.\v, v21.\v
    \op v22.\v, v22.\v, v23.\v
    \op v16.\v, v16.\v, v17.\v
    \op v18.\v, v18.\v, v19.\v
    \op v20.\v, v20.\v, v22.\v
    \op v16.\v, v16.\v, v18.\v
    \op v16.\v, v16.\v, v20.\v
2:  adds x1, x1, #7 * \count
    b.mi 4f
3:  ldr q0, [x0], #16
    \op v16.\v, v16.\v, v0.\v
    subs x1, x1, #\count
    b.hs 3b
4:  // the last vector ends with the last element, so some elements are seen twice
    add x0, x0, x1, lsl #\shift
    ldr q0, [x0]
    \op v16.\v, v16.\v, v0.\v
    ACROSS_\t \op
    ret
5:  cmp x1, #0
    b.le 7f
6:  ldr \s\()0, [x0], #1 << \shift
    \op \s\()16, \s\()16, \s\()0
    subs x1, x1, #1
    b.ne 6b
7:  fmov \s\()0, \s\()16
    ret

// x0 = x, x1 = n -> x0. The best value of each piece is compared with the best one before,
// then only the piece that holds the first best one is searched
FUNC rk_arg\name\()_\t
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str d8, [sp, #48]
    mov x19, x0                         // this piece
    mov x20, x1                         // elements from there on
    mov x21, x0                         // the piece with the best one
    mov x22, x0
    mov x2, #\start << 16
.ifc \t, f64
    lsl x2, x2, #32
    fmov d8, x2
.else
    fmov s8, w2
.endif
1:  cmp x20, #0
    b.le 2f
    mov x0, x19
    mov x1, #PIECE
    cmp x20, x1
    csel x1, x20, x1, lo
    bl _rk_\name\()_\t
    fcmp \s\()0, \s\()8
    csel x21, x19, x21, \better
    fcsel \s\()8, \s\()0, \s\()8, \better
    add x19, x19, #PIECE << \shift
    sub x20, x20, #PIECE
    b 1b
2:  add x1, x19, x20, lsl #\shift
    sub x1, x1, x21
    asr x1, x1, #\shift                 // elements from the piece to the end
    dup v16.\v, v8.\s[0]
    mov x0, x21
    subs x1, x1, #4 * \count
    b.lt 5f
3:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    fcmeq v0.\v, v0.\v, v16.\v
    fcmeq v1.\v, v1.\v, v16.\v
    fcmeq v2.\v, v2.\v, v16.\v
    fcmeq v3.\v, v3.\v, v16.\v
    orr v0.16b, v0.16b, v1.16b
    orr v2.16b, v2.16b, v3.16b
    orr v0.16b, v0.16b, v2.16b
    umaxp v0.4s, v0.4s, v0.4s
    fmov x2, d0
    cbnz x2, 4f
    add x0, x0, #64
    subs x1, x1, #4 * \count
    b.ge 3b
    b 5f
4:  mov x1, #0                          // among these 4 * \count
5:  adds x1, x1, #4 * \count
    b.le 7f
6:  ldr \s\()0, [x0]
    fcmp \s\()0, \s\()8
    b.eq 8f
    add x0, x0, #1 << \shift
    subs x1, x1, #1
    b.ne 6b
7:  mov x0, #-1
    b 9f
8:  sub x0, x0, x22
    lsr x0, x0, #\shift
9:  ldr d8, [sp, #48]
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x29, x30, [sp], #64
    ret
.endm

EXTREME max, fmaxnm, 0xff80, gt, f32, 4s, s, 4, 2
EXTREME min, fminnm, 0x7f80, mi, f32, 4s, s, 4, 2
EXTREME max, fmaxnm, 0xfff0, gt, f64, 2d, d, 2, 3
EXTREME min, fminnm, 0x7ff0, mi, f64, 2d, d, 2, 3
