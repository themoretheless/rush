// Matrix product with the SME2 outer product instructions, one thread.
//
// C = beta*C + A*B, row major. The unit multiplies a column piece of A (16 rows)
// with a row piece of B (256 bytes) into the tiles of ZA. Three types share the code:
//
//          one step in k      A piece per step      B piece per step   tiles
//   f32    1                  16 f32  (1 vector)    64 f32             4 of 16 x 16
//   i8     4 (summed)         16 x 4 i8             64 x 4 i8          4 of 16 x 16
//   f64    1                  16 f64  (2 vectors)   32 f64             8 of 8 x 8
//
// Everything is counted in bytes, so loads and stores are the same for all types:
// 64 bytes of a row of A are one chunk (16, 16 or 8 steps), a block in k is 4096 bytes
// of a row of A, a strip is 256 bytes of a row of C.
//
// Measured facts behind the shape (Apple M4 Max, cycles of the core):
//   - an outer product starts every cycle and takes four, so four tiles must rotate
//   - outer products, permutations, loads (4 vectors in 1.25) and stores (1 vector)
//     run side by side, but the unit looks only a short way ahead. So the transposition
//     of the next panel of A is written between the outer products of the current one
//     and costs nothing
//   - ZA takes and gives back four rows in a cycle: some 40 cycles each way for a block of C,
//     once per 4096 bytes in k
//
// Every element is one chain of fused multiply-adds in increasing k, from +0 or from what C
// holds: a block in k begins with the sums that the one before has left in C. The NEON kernels
// follow the same definition, so the bits do not depend on the unit, the shape of the blocks
// or the threads.
#include "kernels.inc"
#include "kernels_gemm.inc"

// ---- outer products ---------------------------------------------------------------

// Shape 1: 16 rows x one strip; the piece of A stands in z\a (f64: rows 8 to 15 in z\b, which
// is left out with \half = 1)
.macro OUTER1 t, a, b, half=0
.ifc \t, f64
    fmopa za0.d, p0/m, p0/m, z\a\().d, z0.d
    fmopa za1.d, p0/m, p0/m, z\a\().d, z1.d
    fmopa za2.d, p0/m, p0/m, z\a\().d, z2.d
    fmopa za3.d, p0/m, p0/m, z\a\().d, z3.d
.if \half == 0
    fmopa za4.d, p0/m, p0/m, z\b\().d, z0.d
    fmopa za5.d, p0/m, p0/m, z\b\().d, z1.d
    fmopa za6.d, p0/m, p0/m, z\b\().d, z2.d
    fmopa za7.d, p0/m, p0/m, z\b\().d, z3.d
.endif
.else
.ifc \t, f32
    fmopa za0.s, p0/m, p0/m, z\a\().s, z0.s
    fmopa za1.s, p0/m, p0/m, z\a\().s, z1.s
    fmopa za2.s, p0/m, p0/m, z\a\().s, z2.s
    fmopa za3.s, p0/m, p0/m, z\a\().s, z3.s
.else
    smopa za0.s, p0/m, p0/m, z\a\().b, z0.b
    smopa za1.s, p0/m, p0/m, z\a\().b, z1.b
    smopa za2.s, p0/m, p0/m, z\a\().b, z2.b
    smopa za3.s, p0/m, p0/m, z\a\().b, z3.b
.endif
.endif
.endm

// Shape 3: four panels of 16 rows x one vector of a strip in z0
.macro OUTER3 t, a, b, c, d, e, f, g, h
.ifc \t, f64
    fmopa za0.d, p0/m, p0/m, z\a\().d, z0.d
    fmopa za1.d, p0/m, p0/m, z\b\().d, z0.d
    fmopa za2.d, p0/m, p0/m, z\c\().d, z0.d
    fmopa za3.d, p0/m, p0/m, z\d\().d, z0.d
    fmopa za4.d, p0/m, p0/m, z\e\().d, z0.d
    fmopa za5.d, p0/m, p0/m, z\f\().d, z0.d
    fmopa za6.d, p0/m, p0/m, z\g\().d, z0.d
    fmopa za7.d, p0/m, p0/m, z\h\().d, z0.d
.else
.ifc \t, f32
    fmopa za0.s, p0/m, p0/m, z\a\().s, z0.s
    fmopa za1.s, p0/m, p0/m, z\b\().s, z0.s
    fmopa za2.s, p0/m, p0/m, z\c\().s, z0.s
    fmopa za3.s, p0/m, p0/m, z\d\().s, z0.s
.else
    smopa za0.s, p0/m, p0/m, z\a\().b, z0.b
    smopa za1.s, p0/m, p0/m, z\b\().b, z0.b
    smopa za2.s, p0/m, p0/m, z\c\().b, z0.b
    smopa za3.s, p0/m, p0/m, z\d\().b, z0.b
.endif
.endif
.endm

// \keep = 1: the piece of B is also stored as part of a packed strip at x13
.macro STEP1 t, a, b, keep=0, half=0
    ld1b {z0.b-z3.b}, pn8/z, [x10]
.if \keep
    st1b {z0.b-z3.b}, pn9, [x13]
    add x13, x13, #STRIP
.endif
    add x10, x10, x11
    OUTER1 \t, \a, \b, \half
.endm

// ---- transposition of 16 rows of A between the outer products ------------------------

.macro ROWS_0_4_8_12 p
    ld1b {z16.b}, \p/z, [x0]
    ld1b {z17.b}, \p/z, [x1]
    ld1b {z18.b}, \p/z, [x2]
    ld1b {z19.b}, \p/z, [x3]
.endm
.macro ROWS_1_5_9_13 p
    ld1b {z20.b}, \p/z, [x0, x4]
    ld1b {z21.b}, \p/z, [x1, x4]
    ld1b {z22.b}, \p/z, [x2, x4]
    ld1b {z23.b}, \p/z, [x3, x4]
.endm
.macro ROWS_2_6_10_14 p
    ld1b {z24.b}, \p/z, [x0, x5]
    ld1b {z25.b}, \p/z, [x1, x5]
    ld1b {z26.b}, \p/z, [x2, x5]
    ld1b {z27.b}, \p/z, [x3, x5]
.endm
.macro ROWS_3_7_11_15 p
    ld1b {z28.b}, \p/z, [x0, x6]
    ld1b {z29.b}, \p/z, [x1, x6]
    ld1b {z30.b}, \p/z, [x2, x6]
    ld1b {z31.b}, \p/z, [x3, x6]
.endm
.macro ROWS_NEXT
    add x0, x0, #64
    add x1, x1, #64
    add x2, x2, #64
    add x3, x3, #64
.endm

// Four columns of 16 x 32 bit out of the four quarters p q s u, stored one after the other
.macro COLUMNS4 at, a, b, c, d, p, q, s, u
    zip1 z\a\().s, z\p\().s, z\s\().s
    zip2 z\b\().s, z\p\().s, z\s\().s
    zip1 z\c\().s, z\q\().s, z\u\().s
    zip2 z\d\().s, z\q\().s, z\u\().s
    zip1 z\p\().s, z\a\().s, z\c\().s
    zip2 z\q\().s, z\a\().s, z\c\().s
    zip1 z\s\().s, z\b\().s, z\d\().s
    zip2 z\u\().s, z\b\().s, z\d\().s
    st1b {z\p\().b, z\q\().b, z\s\().b, z\u\().b}, pn9, [x7, #\at, mul vl]
.endm

// Two columns of 16 x 64 bit: rows 0..7 in e o, rows 8..15 in g u
.macro COLUMNS2 at, a, b, c, d, e, o, g, u
    zip1 z\a\().d, z\e\().d, z\o\().d
    zip1 z\b\().d, z\g\().d, z\u\().d
    zip2 z\c\().d, z\e\().d, z\o\().d
    zip2 z\d\().d, z\g\().d, z\u\().d
    st1b {z\a\().b-z\d\().b}, pn9, [x7, #\at, mul vl]
.endm

// One chunk of the panel at x9 is multiplied, one chunk of the rows at x0..x3 transposed
.macro CHUNK t
.ifc \t, f64
    ld1b {z4.b-z7.b}, pn9/z, [x9]
    // rows 0 2 4 6, 1 3 5 7, 8 10 12 14, 9 11 13 15
    ld1b {z16.b}, p0/z, [x0]
    ld1b {z17.b}, p0/z, [x0, x5]
    ld1b {z18.b}, p0/z, [x1]
    ld1b {z19.b}, p0/z, [x1, x5]
    STEP1 \t, 4, 5
    ld1b {z20.b}, p0/z, [x0, x4]
    ld1b {z21.b}, p0/z, [x0, x6]
    ld1b {z22.b}, p0/z, [x1, x4]
    ld1b {z23.b}, p0/z, [x1, x6]
    STEP1 \t, 6, 7
    ld1b {z4.b-z7.b}, pn9/z, [x9, #4, mul vl]
    ld1b {z24.b}, p0/z, [x2]
    ld1b {z25.b}, p0/z, [x2, x5]
    ld1b {z26.b}, p0/z, [x3]
    ld1b {z27.b}, p0/z, [x3, x5]
    zip {z16.d-z19.d}, {z16.d-z19.d}
    STEP1 \t, 4, 5
    ld1b {z28.b}, p0/z, [x2, x4]
    ld1b {z29.b}, p0/z, [x2, x6]
    ld1b {z30.b}, p0/z, [x3, x4]
    ld1b {z31.b}, p0/z, [x3, x6]
    zip {z20.d-z23.d}, {z20.d-z23.d}
    STEP1 \t, 6, 7
    ld1b {z4.b-z7.b}, pn9/z, [x9, #8, mul vl]
    zip {z24.d-z27.d}, {z24.d-z27.d}
    zip {z28.d-z31.d}, {z28.d-z31.d}
    ROWS_NEXT
    STEP1 \t, 4, 5
    COLUMNS2 0, 8, 9, 10, 11, 16, 20, 24, 28
    STEP1 \t, 6, 7
    ld1b {z4.b-z7.b}, pn9/z, [x9, #12, mul vl]
    COLUMNS2 4, 12, 13, 14, 15, 17, 21, 25, 29
    STEP1 \t, 4, 5
    COLUMNS2 8, 8, 9, 10, 11, 18, 22, 26, 30
    STEP1 \t, 6, 7
    COLUMNS2 12, 12, 13, 14, 15, 19, 23, 27, 31
.else
    ld1b {z4.b-z7.b}, pn9/z, [x9]
    ROWS_0_4_8_12 p0
    STEP1 \t, 4, 0
    ROWS_1_5_9_13 p0
    STEP1 \t, 5, 0
    ROWS_2_6_10_14 p0
    STEP1 \t, 6, 0
    ROWS_3_7_11_15 p0
    STEP1 \t, 7, 0
    ld1b {z4.b-z7.b}, pn9/z, [x9, #4, mul vl]
    ROWS_NEXT
    zip {z16.s-z19.s}, {z16.s-z19.s}
    STEP1 \t, 4, 0
    zip {z20.s-z23.s}, {z20.s-z23.s}
    STEP1 \t, 5, 0
    zip {z24.s-z27.s}, {z24.s-z27.s}
    STEP1 \t, 6, 0
    zip {z28.s-z31.s}, {z28.s-z31.s}
    STEP1 \t, 7, 0
    ld1b {z4.b-z7.b}, pn9/z, [x9, #8, mul vl]
    COLUMNS4 0, 8, 9, 10, 11, 16, 20, 24, 28
    STEP1 \t, 4, 0
    STEP1 \t, 5, 0
    COLUMNS4 4, 12, 13, 14, 15, 17, 21, 25, 29
    STEP1 \t, 6, 0
    STEP1 \t, 7, 0
    ld1b {z4.b-z7.b}, pn9/z, [x9, #12, mul vl]
    COLUMNS4 8, 8, 9, 10, 11, 18, 22, 26, 30
    STEP1 \t, 4, 0
    STEP1 \t, 5, 0
    COLUMNS4 12, 12, 13, 14, 15, 19, 23, 27, 31
    STEP1 \t, 6, 0
    STEP1 \t, 7, 0
.endif
    add x9, x9, #1024
    add x7, x7, #1024
.endm

// The rest of the rows at x0..x3 (x17 bytes, less than a chunk), padded with zeros
.macro TRANSPOSE_REST t
    whilelt p1.b, xzr, x17
.ifc \t, f64
    ld1b {z16.b}, p1/z, [x0]
    ld1b {z17.b}, p1/z, [x0, x5]
    ld1b {z18.b}, p1/z, [x1]
    ld1b {z19.b}, p1/z, [x1, x5]
    ld1b {z20.b}, p1/z, [x0, x4]
    ld1b {z21.b}, p1/z, [x0, x6]
    ld1b {z22.b}, p1/z, [x1, x4]
    ld1b {z23.b}, p1/z, [x1, x6]
    ld1b {z24.b}, p1/z, [x2]
    ld1b {z25.b}, p1/z, [x2, x5]
    ld1b {z26.b}, p1/z, [x3]
    ld1b {z27.b}, p1/z, [x3, x5]
    ld1b {z28.b}, p1/z, [x2, x4]
    ld1b {z29.b}, p1/z, [x2, x6]
    ld1b {z30.b}, p1/z, [x3, x4]
    ld1b {z31.b}, p1/z, [x3, x6]
    zip {z16.d-z19.d}, {z16.d-z19.d}
    zip {z20.d-z23.d}, {z20.d-z23.d}
    zip {z24.d-z27.d}, {z24.d-z27.d}
    zip {z28.d-z31.d}, {z28.d-z31.d}
    COLUMNS2 0, 8, 9, 10, 11, 16, 20, 24, 28
    COLUMNS2 4, 12, 13, 14, 15, 17, 21, 25, 29
    COLUMNS2 8, 8, 9, 10, 11, 18, 22, 26, 30
    COLUMNS2 12, 12, 13, 14, 15, 19, 23, 27, 31
.else
    ROWS_0_4_8_12 p1
    ROWS_1_5_9_13 p1
    ROWS_2_6_10_14 p1
    ROWS_3_7_11_15 p1
    zip {z16.s-z19.s}, {z16.s-z19.s}
    zip {z20.s-z23.s}, {z20.s-z23.s}
    zip {z24.s-z27.s}, {z24.s-z27.s}
    zip {z28.s-z31.s}, {z28.s-z31.s}
    COLUMNS4 0, 8, 9, 10, 11, 16, 20, 24, 28
    COLUMNS4 4, 12, 13, 14, 15, 17, 21, 25, 29
    COLUMNS4 8, 8, 9, 10, 11, 18, 22, 26, 30
    COLUMNS4 12, 12, 13, 14, 15, 19, 23, 27, 31
.endif
.endm

// ---- ZA and C ---------------------------------------------------------------------------

// Four rows of C at x0 become rows of the tiles \a..; x17 = rows left. Rows that do not exist
// are read from the last one that does: nobody looks at their sums
.macro GET4 t, w, a, b, c, d
    cmp x17, #2
    csel x4, x1, xzr, hs
    cmp x17, #3
    csel x5, x2, x4, hs
    cmp x17, #4
    csel x6, x3, x5, hs
    ld1b {z0.b, z4.b, z8.b, z12.b}, pn8/z, [x0]
    ld1b {z1.b, z5.b, z9.b, z13.b}, pn8/z, [x0, x4]
    ld1b {z2.b, z6.b, z10.b, z14.b}, pn8/z, [x0, x5]
    ld1b {z3.b, z7.b, z11.b, z15.b}, pn8/z, [x0, x6]
.ifc \t, f64
    mova za\a\()h.d[\w, 0:3], {z0.d-z3.d}
    mova za\b\()h.d[\w, 0:3], {z4.d-z7.d}
    mova za\c\()h.d[\w, 0:3], {z8.d-z11.d}
    mova za\d\()h.d[\w, 0:3], {z12.d-z15.d}
.else
    mova za\a\()h.s[\w, 0:3], {z0.s-z3.s}
    mova za\b\()h.s[\w, 0:3], {z4.s-z7.s}
    mova za\c\()h.s[\w, 0:3], {z8.s-z11.s}
    mova za\d\()h.s[\w, 0:3], {z12.s-z15.s}
.endif
    subs x17, x17, #4
    b.ls 8f
    add x0, x0, x1, lsl #2
.endm

// Four rows of the tiles \a.. to C; \last = number of the last of them + 1
.macro PUT4 t, w, a, b, c, d, last
.ifc \t, f64
    mova {z0.d-z3.d}, za\a\()h.d[\w, 0:3]
    mova {z4.d-z7.d}, za\b\()h.d[\w, 0:3]
    mova {z8.d-z11.d}, za\c\()h.d[\w, 0:3]
    mova {z12.d-z15.d}, za\d\()h.d[\w, 0:3]
.else
    mova {z0.s-z3.s}, za\a\()h.s[\w, 0:3]
    mova {z4.s-z7.s}, za\b\()h.s[\w, 0:3]
    mova {z8.s-z11.s}, za\c\()h.s[\w, 0:3]
    mova {z12.s-z15.s}, za\d\()h.s[\w, 0:3]
.endif
    cmp x16, #\last
    b.lo 9f
    st1b {z0.b, z4.b, z8.b, z12.b}, pn8, [x0]
    st1b {z1.b, z5.b, z9.b, z13.b}, pn8, [x0, x1]
    st1b {z2.b, z6.b, z10.b, z14.b}, pn8, [x0, x2]
    st1b {z3.b, z7.b, z11.b, z15.b}, pn8, [x0, x3]
    b.eq 8f
    add x0, x0, x1, lsl #2
.endm

// ---- the routines of one type --------------------------------------------------------------

// \reg = steps in \bytes bytes of a row of A
.macro STEPS t, reg, bytes
.ifc \t, f64
    lsr \reg, \bytes, #3
.else
    add \reg, \bytes, #3
    lsr \reg, \reg, #2
.endif
.endm

.macro ACCUMULATE1 t, keep, half=0
    STEPS \t, x8, x12
.ifc \t, f64
    lsr x17, x8, #1
    and x8, x8, #1
.else
    lsr x17, x8, #2
    and x8, x8, #3
.endif
    cbz x17, 2f
    mov x2, x0
1:  ld1b {z4.b-z7.b}, pn9/z, [x9]
    add x9, x9, #256
    prfm pldl2keep, [x0]
    add x0, x0, x1
    add x3, x2, #128
    tst x17, #7
    csel x2, x3, x2, eq
    csel x0, x2, x0, eq
.ifc \t, f64
    STEP1 \t, 4, 5, \keep, \half
    STEP1 \t, 6, 7, \keep, \half
.else
    STEP1 \t, 4, 0, \keep
    STEP1 \t, 5, 0, \keep
    STEP1 \t, 6, 0, \keep
    STEP1 \t, 7, 0, \keep
.endif
    subs x17, x17, #1
    b.ne 1b
2:  REST1 \t, \keep, \half
.endm

// x8 single steps
.macro REST1 t, keep, half=0
    cbz x8, 4f
3:
.ifc \t, f64
    ld1b {z4.b-z5.b}, pn9/z, [x9]
    add x9, x9, #128
.else
    ld1b {z4.b}, p0/z, [x9]
    add x9, x9, #64
.endif
    STEP1 \t, 4, 5, \keep, \half
    subs x8, x8, #1
    b.ne 3b
4:  ret
.endm

.macro ROUTINES t

// Shape 1, ZA += panel x strip.
// x9 panel, x10 strip, x11 bytes from step to step of the strip, x12 bytes of a row of A, pn8 columns.
// Meanwhile eight rows from x0 on (stride x1) are fetched into the L2 cache, a line at a time
LOCAL Lacc1_\t
    ACCUMULATE1 \t, 0
// The same for a strip in place, which becomes a packed one at x13
.ifnc \t, i8
LOCAL Lacc1_keep_\t
    lsl x14, x11, #4
    add x15, x14, #128
    ACCUMULATE1 \t, 1
.endif

// The same for at most 8 rows
.ifc \t, f64
LOCAL Lacc1_half_\t
    ACCUMULATE1 \t, 0, 1
.endif

// The same, and the next 16 rows of A (x0..x3 = rows 0 4 8 12, x4..x6 = 1 2 3 strides)
// become a panel at x7
LOCAL Lacc1_pack_\t
    and x17, x12, #63
    lsr x12, x12, #6
    cbz x12, 2f
1:  CHUNK \t
    subs x12, x12, #1
    b.ne 1b
2:  cbz x17, 5f
    TRANSPOSE_REST \t
    STEPS \t, x8, x17
    REST1 \t, 0
5:  ret

// Shape 3, ZA += four panels x one vector of a strip.
// x0..x3 panels, x10 x11 x12 as above, p2 columns
LOCAL Lacc3_\t
    STEPS \t, x8, x12
.ifc \t, f64
    lsr x17, x8, #1
    and x8, x8, #1
.else
    lsr x17, x8, #2
    and x8, x8, #3
.endif
    cbz x17, 2f
1:  ld1b {z16.b-z19.b}, pn9/z, [x0]
    ld1b {z20.b-z23.b}, pn9/z, [x1]
    ld1b {z24.b-z27.b}, pn9/z, [x2]
    ld1b {z28.b-z31.b}, pn9/z, [x3]
    add x0, x0, #256
    add x1, x1, #256
    add x2, x2, #256
    add x3, x3, #256
    ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
.ifc \t, f64
    OUTER3 \t, 16, 17, 20, 21, 24, 25, 28, 29
    ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
    OUTER3 \t, 18, 19, 22, 23, 26, 27, 30, 31
.else
    OUTER3 \t, 16, 20, 24, 28
    ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
    OUTER3 \t, 17, 21, 25, 29
    ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
    OUTER3 \t, 18, 22, 26, 30
    ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
    OUTER3 \t, 19, 23, 27, 31
.endif
    subs x17, x17, #1
    b.ne 1b
2:  cbz x8, 4f
3:  ld1b {z0.b}, p2/z, [x10]
    add x10, x10, x11
.ifc \t, f64
    ld1b {z16.b-z17.b}, pn9/z, [x0]
    ld1b {z20.b-z21.b}, pn9/z, [x1]
    ld1b {z24.b-z25.b}, pn9/z, [x2]
    ld1b {z28.b-z29.b}, pn9/z, [x3]
    add x0, x0, #128
    add x1, x1, #128
    add x2, x2, #128
    add x3, x3, #128
    OUTER3 \t, 16, 17, 20, 21, 24, 25, 28, 29
.else
    ld1b {z16.b}, p0/z, [x0]
    ld1b {z20.b}, p0/z, [x1]
    ld1b {z24.b}, p0/z, [x2]
    ld1b {z28.b}, p0/z, [x3]
    add x0, x0, #64
    add x1, x1, #64
    add x2, x2, #64
    add x3, x3, #64
    OUTER3 \t, 16, 20, 24, 28
.endif
    subs x8, x8, #1
    b.ne 3b
4:  ret

// Shape 1: x0 C, x1 stride, x16 rows (1..16), pn8 columns. ZA = C
LOCAL Lget1_\t
    add x2, x1, x1
    add x3, x2, x1
    mov x17, x16
    mov w12, #0
    mov w13, #4
.ifc \t, f64
    GET4 \t, w12, 0, 1, 2, 3
    GET4 \t, w13, 0, 1, 2, 3
    GET4 \t, w12, 4, 5, 6, 7
    GET4 \t, w13, 4, 5, 6, 7
.else
    mov w14, #8
    mov w15, #12
    GET4 \t, w12, 0, 1, 2, 3
    GET4 \t, w13, 0, 1, 2, 3
    GET4 \t, w14, 0, 1, 2, 3
    GET4 \t, w15, 0, 1, 2, 3
.endif
8:  ret

// C = ZA
LOCAL Lput1_\t
    add x2, x1, x1
    add x3, x2, x1
    mov w12, #0
    mov w13, #4
.ifc \t, f64
    PUT4 \t, w12, 0, 1, 2, 3, 4
    PUT4 \t, w13, 0, 1, 2, 3, 8
    PUT4 \t, w12, 4, 5, 6, 7, 12
    PUT4 \t, w13, 4, 5, 6, 7, 16
.else
    mov w14, #8
    mov w15, #12
    PUT4 \t, w12, 0, 1, 2, 3, 4
    PUT4 \t, w13, 0, 1, 2, 3, 8
    PUT4 \t, w14, 0, 1, 2, 3, 12
    PUT4 \t, w15, 0, 1, 2, 3, 16
.endif
8:  ret
9:  and x17, x16, #3                    // the last one to three rows
    st1b {z0.b, z4.b, z8.b, z12.b}, pn8, [x0]
    cmp x17, #2
    b.lo 8b
    st1b {z1.b, z5.b, z9.b, z13.b}, pn8, [x0, x1]
    b.eq 8b
    st1b {z2.b, z6.b, z10.b, z14.b}, pn8, [x0, x2]
    ret

// Shape 3: x0 C, x1 stride, x15 bytes of the columns (up to 64), x16 rows (1..64), p2 columns.
// ZA vector v holds, with v+16, v+32 and v+48, four rows of one tile. ZA = C, or C = ZA
LOCAL Lget3_\t
    mov x17, #1
    b 1f
LOCAL Lput3_\t
    mov x17, #0
1:
.ifc \t, f64
    lsl x2, x1, #1                      // from row to row inside a group
    lsl x5, x1, #3                      // from tile to tile
.else
    lsl x2, x1, #2
    lsl x5, x1, #4
.endif
    add x3, x2, x2
    add x4, x3, x2
    mov p4.b, p2.b
    mov p5.b, p2.b
    mov p6.b, p2.b
    mov p7.b, p2.b
    mov w8, #0
    mov x6, x0                          // row of the first tile
    mov x9, #0                          // its number
3:  mov x7, x6
    mov x10, x9
4:  cmp x16, #64
    b.eq 5f
.ifc \t, f64
    .set SPACING, 2
.else
    .set SPACING, 4
.endif
    cmp x16, x10
    csel x11, x15, xzr, hi
    whilelt p4.b, xzr, x11
    add x12, x10, #SPACING
    cmp x16, x12
    csel x11, x15, xzr, hi
    whilelt p5.b, xzr, x11
    add x12, x12, #SPACING
    cmp x16, x12
    csel x11, x15, xzr, hi
    whilelt p6.b, xzr, x11
    add x12, x12, #SPACING
    cmp x16, x12
    csel x11, x15, xzr, hi
    whilelt p7.b, xzr, x11
5:  cbz x17, 6f
    ld1b {z0.b}, p4/z, [x7]
    ld1b {z1.b}, p5/z, [x7, x2]
    ld1b {z2.b}, p6/z, [x7, x3]
    ld1b {z3.b}, p7/z, [x7, x4]
    mova za.d[w8, 0, vgx4], {z0.d-z3.d}
    b 7f
6:  mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
    st1b {z0.b}, p4, [x7]
    st1b {z1.b}, p5, [x7, x2]
    st1b {z2.b}, p6, [x7, x3]
    st1b {z3.b}, p7, [x7, x4]
7:  add w8, w8, #1
    add x7, x7, x5
.ifc \t, f64
    add x10, x10, #8
    tst w8, #7
.else
    add x10, x10, #16
    tst w8, #3
.endif
    b.ne 4b
    add x6, x6, x1
    add x9, x9, #1
    cmp w8, #16
    b.lo 3b
    ret

// Rows of A become a panel through ZA (which must be free).
// x0..x3 = rows 0 4 8 12, x4..x6 = 1 2 3 strides, x7 out, x16 rows (1..16), x12 bytes of a row
LOCAL Lpanel_\t
    mov x8, x12
    mov w12, #0
    mov w13, #4
    mov w14, #8
    mov w15, #12
1:  PANEL_ROWS4 \t, 0, x0, w12, 0, 1, 2, 3
    PANEL_ROWS4 \t, 4, x1, w13, 0, 1, 2, 3
.ifc \t, f64
    PANEL_ROWS4 \t, 8, x2, w12, 4, 5, 6, 7
    PANEL_ROWS4 \t, 12, x3, w13, 4, 5, 6, 7
.else
    PANEL_ROWS4 \t, 8, x2, w14, 0, 1, 2, 3
    PANEL_ROWS4 \t, 12, x3, w15, 0, 1, 2, 3
.endif
    PANEL_COLUMNS \t, 0, 4
    PANEL_COLUMNS \t, 1, 5
    PANEL_COLUMNS \t, 2, 6
    PANEL_COLUMNS \t, 3, 7
    add x0, x0, #256
    add x1, x1, #256
    add x2, x2, #256
    add x3, x3, #256
    b 1b
9:  ret

// B becomes strips. The rows are read one after the other, all their strips at once:
// memory is far away and the order of the addresses is what the prefetcher needs.
// x0 = B, x1 stride, x2 out, x3 bytes from strip to strip, x4 rows of B, x5 bytes of a row of C
LOCAL Lstrips_\t
.ifc \t, i8
    lsr x5, x5, #2                      // columns
    add x6, x1, x1
    add x7, x6, x1
1:  mov p4.b, p0.b                      // rows that exist
    mov p5.b, p0.b
    mov p6.b, p0.b
    cmp x4, #4
    b.hs 2f
    pfalse p6.b
    cmp x4, #3
    b.hs 2f
    pfalse p5.b
    cmp x4, #2
    b.hs 2f
    pfalse p4.b
2:  mov x8, x0
    mov x9, x2
    mov x10, x5
3:  whilelt p3.b, xzr, x10
    and p7.b, p3/z, p4.b, p4.b
    and p1.b, p3/z, p5.b, p5.b
    and p2.b, p3/z, p6.b, p6.b
    ld1b {z0.b}, p3/z, [x8]
    ld1b {z1.b}, p7/z, [x8, x1]
    ld1b {z2.b}, p1/z, [x8, x6]
    ld1b {z3.b}, p2/z, [x8, x7]
    zip {z0.b-z3.b}, {z0.b-z3.b}
    st1b {z0.b-z3.b}, pn9, [x9]
    add x8, x8, #64
    add x9, x9, x3
    subs x10, x10, #64
    b.hi 3b
    add x0, x0, x1, lsl #2
    add x2, x2, #256
    subs x4, x4, #4
    b.hi 1b
    ret
.else
1:  mov x8, x0
    mov x9, x2
    mov x10, x5
2:  whilelt pn10.b, xzr, x10, vlx4
    ld1b {z0.b-z3.b}, pn10/z, [x8]
    st1b {z0.b-z3.b}, pn9, [x9]
    add x8, x8, #256
    add x9, x9, x3
    subs x10, x10, #256
    b.hi 2b
    add x0, x0, x1
    add x2, x2, #256
    subs x4, x4, #1
    b.ne 1b
    ret
.endif
.endm

// Up to 256 bytes of the rows \row .. \row+3 into slices of four tiles
.macro PANEL_ROWS4 t, row, base, w, a, b, c, d
    PANEL_MASK 12, \row
    PANEL_MASK 13, \row + 1
    PANEL_MASK 14, \row + 2
    PANEL_MASK 15, \row + 3
    ld1b {z0.b, z4.b, z8.b, z12.b}, pn12/z, [\base]
    ld1b {z1.b, z5.b, z9.b, z13.b}, pn13/z, [\base, x4]
    ld1b {z2.b, z6.b, z10.b, z14.b}, pn14/z, [\base, x5]
    ld1b {z3.b, z7.b, z11.b, z15.b}, pn15/z, [\base, x6]
.ifc \t, f64
    mova za\a\()h.d[\w, 0:3], {z0.d-z3.d}
    mova za\b\()h.d[\w, 0:3], {z4.d-z7.d}
    mova za\c\()h.d[\w, 0:3], {z8.d-z11.d}
    mova za\d\()h.d[\w, 0:3], {z12.d-z15.d}
.else
    mova za\a\()h.s[\w, 0:3], {z0.s-z3.s}
    mova za\b\()h.s[\w, 0:3], {z4.s-z7.s}
    mova za\c\()h.s[\w, 0:3], {z8.s-z11.s}
    mova za\d\()h.s[\w, 0:3], {z12.s-z15.s}
.endif
.endm

.macro PANEL_MASK pn, row
    cmp x16, #\row
    csel x17, x8, xzr, hi
    whilelt pn\pn\().b, xzr, x17, vlx4
.endm

// One chunk (64 bytes of every row) out of tile \a, for f64 out of \a and \b
.macro PANEL_COLUMNS t, a, b
.ifc \t, f64
    mova {z0.d-z3.d}, za\a\()v.d[w12, 0:3]
    mova {z8.d-z11.d}, za\b\()v.d[w12, 0:3]
    mova {z4.d-z7.d}, za\a\()v.d[w13, 0:3]
    mova {z12.d-z15.d}, za\b\()v.d[w13, 0:3]
    st1b {z0.b, z8.b}, pn9, [x7]
    st1b {z1.b, z9.b}, pn9, [x7, #2, mul vl]
    st1b {z2.b, z10.b}, pn9, [x7, #4, mul vl]
    st1b {z3.b, z11.b}, pn9, [x7, #6, mul vl]
    st1b {z4.b, z12.b}, pn9, [x7, #8, mul vl]
    st1b {z5.b, z13.b}, pn9, [x7, #10, mul vl]
    st1b {z6.b, z14.b}, pn9, [x7, #12, mul vl]
    st1b {z7.b, z15.b}, pn9, [x7, #14, mul vl]
.else
    mova {z0.s-z3.s}, za\a\()v.s[w12, 0:3]
    mova {z4.s-z7.s}, za\a\()v.s[w13, 0:3]
    mova {z8.s-z11.s}, za\a\()v.s[w14, 0:3]
    mova {z12.s-z15.s}, za\a\()v.s[w15, 0:3]
    st1b {z0.b-z3.b}, pn9, [x7]
    st1b {z4.b-z7.b}, pn9, [x7, #4, mul vl]
    st1b {z8.b-z11.b}, pn9, [x7, #8, mul vl]
    st1b {z12.b-z15.b}, pn9, [x7, #12, mul vl]
.endif
    add x7, x7, #1024
    subs x8, x8, #64
    b.ls 9f
.endm

// ---- one to three rows ----------------------------------------------------------------------
// An outer product computes 16 rows whether they exist or not. For up to three rows it is
// cheaper to multiply four vectors of B with one element of A, at one instruction a cycle.
// The rows of A are read in place. Up to four strips are done at once, so that enough
// independent sums hide the latency of four cycles. Sums of row r and strip j stand in group
// 4 r + j of ZA.
.set FEW_ROWS, 3
.set FEW_FAR, 8 << 20                   // bytes from the first to the last row of a block of B

.macro FEW_MULTIPLY t, select, group, a, d, row, lane
.ifc \t, f32
    fmla za.s[\select, \group, vgx4], {z\a\().s-z\d\().s}, z\row\().s[\lane]
.endif
.ifc \t, f64
    fmla za.d[\select, \group, vgx4], {z\a\().d-z\d\().d}, z\row\().d[\lane]
.endif
.ifc \t, i8
    sdot za.s[\select, \group, vgx4], {z\a\().b-z\d\().b}, z\row\().b[\lane]
.endif
.endm

// 16 bytes of the row at x\row, repeated along z\row; a step uses one lane of them.
// x5 = bytes left in the rows, p1 = those that exist
.macro FEW_ELEMENTS row
    ld1rqb {z\row\().b}, p1/z, [x\row]
    add x\row, x\row, #16
.endm

.macro FEW_STRIP t, rows, strip, lane, a, d, base, mask
    ld1b {z\a\().b-z\d\().b}, \mask/z, [\base]
    add \base, \base, x11
    FEW_MULTIPLY \t, w8, \strip, \a, \d, 0, \lane
.if \rows > 1
    FEW_MULTIPLY \t, w8, 4 + \strip, \a, \d, 1, \lane
.endif
.if \rows > 2
    FEW_MULTIPLY \t, w9, \strip, \a, \d, 2, \lane
.endif
.endm

.macro FEW_STEP t, rows, strips, lane
.if \strips == 4
    cbz x7, 24f
    // the strips that come next, which nobody could guess
    prfm pldl2keep, [x10, #1024]
    prfm pldl2keep, [x10, #1152]
    prfm pldl2keep, [x10, #1280]
    prfm pldl2keep, [x10, #1408]
    prfm pldl2keep, [x10, #1536]
    prfm pldl2keep, [x10, #1664]
    prfm pldl2keep, [x10, #1792]
    prfm pldl2keep, [x10, #1920]
24:
.endif
    FEW_STRIP \t, \rows, 0, \lane, 16, 19, x10, pn8
.if \strips > 1
    FEW_STRIP \t, \rows, 1, \lane, 20, 23, x13, pn10
.endif
.if \strips > 2
    FEW_STRIP \t, \rows, 2, \lane, 24, 27, x14, pn11
    FEW_STRIP \t, \rows, 3, \lane, 28, 31, x16, pn12
.endif
.endm

// Sums of row \select, \group and the next groups come from C at x0, or go there
.macro FEW_ROW what, select, group, strips
    \what \select, \group, 0, pn8
.if \strips > 1
    \what \select, \group + 1, 1, pn10
.endif
.if \strips > 2
    \what \select, \group + 2, 2, pn11
    \what \select, \group + 3, 3, pn12
.endif
    add x0, x0, x1
.endm
.macro FEW_GET select, group, strip, mask
    ld1b {z4.b-z7.b}, \mask/z, [x0, #4 * \strip, mul vl]
    mova za.d[\select, \group, vgx4], {z4.d-z7.d}
.endm
.macro FEW_PUT select, group, strip, mask
    mova {z4.d-z7.d}, za.d[\select, \group, vgx4]
    st1b {z4.b-z7.b}, \mask, [x0, #4 * \strip, mul vl]
.endm
.macro FEW_SUMS what, rows, strips
    FEW_ROW \what, w8, 0, \strips
.if \rows > 1
    FEW_ROW \what, w8, 4, \strips
.endif
.if \rows > 2
    FEW_ROW \what, w9, 0, \strips
.endif
.endm

// x19 rows of A, x12 bytes in them, x27 first strip, x25 C, x15 bytes of the columns
.macro FEW t, rows, strips
.ifc \t, f64
    .set FEW_BYTES, 8                   // of a row of A in one step
.else
    .set FEW_BYTES, 4
.endif
    whilelt pn8.b, xzr, x15, vlx4
    mov x10, x27
    ldr x3, [sp, #L_NEXT]
.if \strips > 1
    mov x4, #STRIP
    whilelt pn10.b, x4, x15, vlx4
    add x13, x10, x3
.endif
.if \strips > 2
    mov x4, #2 * STRIP
    whilelt pn11.b, x4, x15, vlx4
    add x14, x13, x3
    mov x4, #3 * STRIP
    whilelt pn12.b, x4, x15, vlx4
    add x16, x14, x3
.endif
    mov w8, #0
    mov w9, #8
    ldp x1, x17, [sp, #L_LDC]
    cbz x17, 24f
    mov x0, x25
    FEW_SUMS FEW_GET, \rows, \strips
    b 25f
24: zero {za}
25: ldr x11, [sp, #L_STEP]
    ldr x4, [sp, #L_LDA]
    mov x0, x19
    add x1, x0, x4
    add x2, x1, x4
    // Fetch ahead when this block of B is not in the L2 cache; if it is, that would cost
    // half of the speed
    ldr x5, [sp, #L_LDB]
    mul x5, x5, x12
    mov x7, #FEW_FAR * FEW_BYTES
    cmp x5, x7
    cset x7, hi
    mov x5, x12
    ptrue p1.b
21: cmp x5, #16
    b.hs 22f
    whilelt p1.b, xzr, x5               // not every time: it waits for the general registers
22: FEW_ELEMENTS 0
.if \rows > 1
    FEW_ELEMENTS 1
.endif
.if \rows > 2
    FEW_ELEMENTS 2
.endif
    FEW_STEP \t, \rows, \strips, 0
    subs x5, x5, #FEW_BYTES
    b.ls 23f
    FEW_STEP \t, \rows, \strips, 1
    subs x5, x5, #FEW_BYTES
.ifc \t, f64
    b.hi 21b
.else
    b.ls 23f
    FEW_STEP \t, \rows, \strips, 2
    subs x5, x5, #FEW_BYTES
    b.ls 23f
    FEW_STEP \t, \rows, \strips, 3
    subs x5, x5, #FEW_BYTES
    b.hi 21b
.endif
23: mov x0, x25
    ldr x1, [sp, #L_LDC]
    FEW_SUMS FEW_PUT, \rows, \strips
.endm

// The last x21 = 1..FEW_ROWS rows, over all columns of the block
.macro FEW_ROWS_PASS t
    mov x25, x20
    ldr x26, [sp, #L_NB]
    ldr x27, [sp, #L_STRIPS]
    ldr x12, [sp, #L_KB]
Lfew4_\t:
.irp strips, 4, 2, 1
.if \strips == 4
    cmp x26, #3 * STRIP
    b.ls Lfew2_\t
.endif
.if \strips == 2
Lfew2_\t:
    cmp x26, #STRIP
    b.ls Lfew1_\t
.endif
.if \strips == 1
Lfew1_\t:
.endif
    mov x15, #\strips * STRIP
    cmp x26, x15
    csel x15, x26, x15, lo
    cmp x21, #2
    b.lo 3f
    b.eq 2f
    FEW \t, 3, \strips
    b 4f
2:  FEW \t, 2, \strips
    b 4f
3:  FEW \t, 1, \strips
4:  add x25, x25, #\strips * STRIP
    ldr x3, [sp, #L_NEXT]
    add x27, x27, x3, lsl #\strips / 2
    subs x26, x26, #\strips * STRIP
    b.hi Lfew4_\t
.if \strips > 1
    b 5f
.endif
.endr
5:
.endm

// ---- the whole product on one thread ---------------------------------------------------

// Locals below the saved registers
.set L_M, 0
.set L_KB, 8                            // bytes of a row of A in this block of k
.set L_N, 16                            // columns of C still to do, in bytes of a row
.set L_NB, 24                           // of them in this block
.set L_K, 32                            // bytes of a row of A still to do
.set L_A, 40                            // first row of A in this block of k
.set L_LDA, 48
.set L_B, 56                            // B at this block of k and n
.set L_LDB, 64
.set L_C, 72                            // C at this block of n
.set L_LDC, 80
.set L_ADD, 88                          // 1 = go on from C, 0 = from zero
.set L_PANELS, 96                       // eight slots for panels
.set L_PACKED, 104                      // packed strips
.set L_STRIPS, 112                      // the strips in use, packed or in place
.set L_STEP, 120                        // bytes from step to step in them
.set L_NEXT, 128                        // bytes from strip to strip
.set L_KALL, 136
.set L_AALL, 144
.set L_BALL, 152
.set L_BETA, 160
.set L_AHEAD, 168                       // rows of A to fetch during the next strips
.set L_AHEAD_LEFT, 176                  // how many times eight of them
.set L_KEEP, 184                        // where the next strip of B goes while the first panel is computed, 0 = nowhere
.set L_FEW, 192                         // rows that are done apart
.set L_SIZE, 208

.macro PRODUCT t, asize, bsize, csize
// x0 m, x1 n, x2 k, x3 a, x4 lda, x5 b, x6 ldb, x7 c, stack: ldc, beta, work.
// m, n, k > 0
SHARED rk_gemm_sme_\t
    SAVE_ALL
    ldp x9, x10, [x29, #160]
    ldr x11, [x29, #176]
    sub sp, sp, #L_SIZE
    str x0, [sp, #L_M]
    lsl x1, x1, #\csize
    str x1, [sp, #L_N]
    lsl x2, x2, #\asize
    str x2, [sp, #L_KALL]
    str x3, [sp, #L_AALL]
    lsl x4, x4, #\asize
    str x4, [sp, #L_LDA]
    lsl x6, x6, #\bsize
    stp x5, x6, [sp, #L_B]
    str x5, [sp, #L_BALL]
    lsl x9, x9, #\csize
    stp x7, x9, [sp, #L_C]
    str x10, [sp, #L_BETA]
    add x11, x11, #127
    and x11, x11, #~127
    str x11, [sp, #L_PANELS]
    PANEL_AREA x12, x0, x2, x17
    add x11, x11, x12
    str x11, [sp, #L_PACKED]
    smstart
    ptrue p0.b
    ptrue pn9.b

Lblock_n_\t:
    // the last block of k may be the longest one, and its strips must fit as well
    ldr x0, [sp, #L_KALL]
    mov x1, #BLOCK_K_MAX
    cmp x0, x1
    csel x1, x0, x1, lo
    STEPS \t, x2, x1
    ldr x0, [sp, #L_N]
    NEXT_BLOCK_N x1, x0, x2
    str x1, [sp, #L_NB]
    ldr x0, [sp, #L_KALL]
    ldr x1, [sp, #L_AALL]
    stp x0, x1, [sp, #L_K]
    ldr x0, [sp, #L_BETA]
    str x0, [sp, #L_ADD]
    ldr x0, [sp, #L_BALL]
    str x0, [sp, #L_B]

Lblock_k_\t:
    ldr x0, [sp, #L_K]
    NEXT_BLOCK_K x1, x0
    str x1, [sp, #L_KB]
    PLACE_STRIPS \t, \asize, \bsize
    ldr x19, [sp, #L_A]
    ldr x20, [sp, #L_C]
    ldr x21, [sp, #L_M]
    // one to three rows behind the last full panel are done apart, at the end
    ands x0, x21, #(PANEL_ROWS - 1)
    cmp x0, #FEW_ROWS
    csel x0, x0, xzr, ls
    str x0, [sp, #L_FEW]
    subs x21, x21, x0
    b.eq Lfew_\t
    mov x22, #0
    mov x23, #0

Lpanels_\t:
    tst x22, #3
    b.ne 1f
    // A group of four panels: is the narrow rest of the columns cheaper as four panels
    // by one vector? Both cost four cycles a step, for each panel or for each vector
    ldr x0, [sp, #L_NB]
    and x28, x0, #(STRIP - 1)
    add x1, x28, #63
    lsr x1, x1, #6
    add x2, x21, #(PANEL_ROWS - 1)
    lsr x2, x2, #4
    cmp x2, #4
    mov x3, #4
    csel x2, x2, x3, lo
    // without a full strip nothing hides the transposition, so only one or two vectors pay
    cmp x0, #STRIP
    mov x3, #3
    ccmp x1, x3, #0, lo
    csel x28, x28, xzr, lo
    cmp x1, x2
    csel x28, x28, xzr, lo
1:  cmp x21, #PANEL_ROWS
    mov x16, #PANEL_ROWS
    csel x16, x21, x16, lo
    SLOT x24, x22
    cbnz x23, 2f
    RAW_ROWS x19
    mov x7, x24
    ldr x12, [sp, #L_KB]
    bl Lpanel_\t
2:  mov x23, #0
    mov x25, x20
    ldr x0, [sp, #L_LDA]
    add x0, x19, x0, lsl #5
    cmp x21, #3 * PANEL_ROWS
    mov x1, #2
    csel x1, x1, xzr, hs
    stp x0, x1, [sp, #L_AHEAD]
    ldr x26, [sp, #L_NB]
    ldr x27, [sp, #L_STRIPS]
    cmp x26, x28
    b.eq Lstrips_done_\t
    STRIP_COLUMNS
    START_SUMS \t
    ldr x0, [sp, #L_KEEP]
    cbnz x0, Lstrip_plain_\t
    cmp x21, #2 * PANEL_ROWS
    b.lo Lstrip_plain_\t
    ldr x8, [sp, #L_LDA]
    add x8, x19, x8, lsl #4
    RAW_ROWS x8
    add x8, x22, #1
    SLOT x7, x8
    mov x23, #1
    mov x9, x24
    mov x10, x27
    ldr x11, [sp, #L_STEP]
    ldr x12, [sp, #L_KB]
    bl Lacc1_pack_\t
    b Lstrip_update_\t
Lstrip_next_\t:
    STRIP_COLUMNS
    START_SUMS \t
Lstrip_plain_\t:
    ldp x2, x3, [sp, #L_AHEAD]
    ldr x1, [sp, #L_LDA]
    cmp x3, #0
    csel x0, x2, x24, ne
    csel x1, x1, xzr, ne
    add x2, x2, x1, lsl #3
    cset x4, ne
    sub x3, x3, x4
    stp x2, x3, [sp, #L_AHEAD]
    mov x9, x24
    mov x10, x27
    ldr x11, [sp, #L_STEP]
    ldr x12, [sp, #L_KB]
.ifnc \t, i8
    ldr x13, [sp, #L_KEEP]
    cbz x13, 1f
    STEPS \t, x3, x12
    add x3, x13, x3, lsl #8
    str x3, [sp, #L_KEEP]
    bl Lacc1_keep_\t
    b Lstrip_update_\t
1:
.endif
.ifc \t, f64
    cmp x21, #PANEL_ROWS / 2
    b.hi 1f
    bl Lacc1_half_\t
    b Lstrip_update_\t
1:
.endif
    bl Lacc1_\t
Lstrip_update_\t:
    STRIP_ROWS
    mov x0, x25
    ldr x1, [sp, #L_LDC]
    bl Lput1_\t
    add x25, x25, #STRIP
    ldr x3, [sp, #L_NEXT]
    add x27, x27, x3
    sub x26, x26, #STRIP                // below zero behind a narrow strip
    cmp x26, x28
    b.gt Lstrip_next_\t

Lstrips_done_\t:
    cbz x28, Lpanel_done_\t
    // Shape 3 when the last panel of the group is packed
    and x0, x22, #3
    cmp x0, #3
    ccmp x21, #PANEL_ROWS, #0, ne
    b.hi Lpanel_done_\t
    sub x1, x22, x0
    SLOT x24, x1
    ldr x1, [sp, #L_LDC]
    mul x2, x1, x0
    sub x25, x25, x2, lsl #4
    mov x26, x28
1:  cmp x26, #64
    mov x15, #64
    csel x15, x26, x15, lo
    whilelt p2.b, xzr, x15
    ldp x1, x17, [sp, #L_LDC]
    cbz x17, 2f
    GROUP_ROWS
    mov x0, x25
    bl Lget3_\t
    b 3f
2:  zero {za}
3:  // the last panel of the group stands for those that do not exist
    ldr x4, [sp, #L_KB]
    add x4, x4, #63
    and x4, x4, #~63
    lsl x4, x4, #4
    and x5, x22, #3
    cmp x5, #1
    csel x6, x4, xzr, hs
    cmp x5, #2
    csel x7, x4, xzr, hs
    cmp x5, #3
    csel x8, x4, xzr, hs
    mov x0, x24
    add x1, x0, x6
    add x2, x1, x7
    add x3, x2, x8
    mov x10, x27
    ldr x11, [sp, #L_STEP]
    ldr x12, [sp, #L_KB]
    bl Lacc3_\t
    GROUP_ROWS
    mov x0, x25
    ldr x1, [sp, #L_LDC]
    bl Lput3_\t
    add x25, x25, #64
    add x27, x27, #64
    subs x26, x26, #64
    b.hi 1b

Lpanel_done_\t:
    ldr x0, [sp, #L_KEEP]
    cbz x0, 1f
    str xzr, [sp, #L_KEEP]
    PACKED_STRIPS \t
1:  ldr x0, [sp, #L_LDA]
    add x19, x19, x0, lsl #4
    ldr x0, [sp, #L_LDC]
    add x20, x20, x0, lsl #4
    add x22, x22, #1
    subs x21, x21, #PANEL_ROWS
    b.hi Lpanels_\t

Lfew_\t:
    ldr x21, [sp, #L_FEW]
    cbz x21, Lnext_k_\t
    FEW_ROWS_PASS \t

Lnext_k_\t:
    ldr x0, [sp, #L_KB]
    ldp x1, x2, [sp, #L_K]
    add x2, x2, x0
    subs x1, x1, x0
    stp x1, x2, [sp, #L_K]
    ldp x3, x4, [sp, #L_B]
    lsr x0, x0, #\asize
    madd x3, x0, x4, x3
    str x3, [sp, #L_B]
    mov x3, #1
    str x3, [sp, #L_ADD]
    b.ne Lblock_k_\t

    // next block of n
    ldr x0, [sp, #L_NB]
    ldr x1, [sp, #L_C]
    add x1, x1, x0
    str x1, [sp, #L_C]
    ldr x1, [sp, #L_BALL]
    add x1, x1, x0, lsr #(\csize - \bsize)
    str x1, [sp, #L_BALL]
    ldr x1, [sp, #L_N]
    subs x1, x1, x0
    str x1, [sp, #L_N]
    b.ne Lblock_n_\t

    smstop
    add sp, sp, #L_SIZE
    RESTORE_ALL
    ret
.endm

// \block = bytes of a row of C whose piece of B (\steps rows) fits the cache, \left are left
.macro NEXT_BLOCK_N block, left, steps
    mov \block, #BLOCK_B
    udiv \block, \block, \steps
    and \block, \block, #~(STRIP - 1)
    cmp \left, \block
    csel \block, \left, \block, ls
    b.ls 77f
    cmp \left, \block, lsl #1
    b.hs 77f
    lsr \block, \left, #1
    add \block, \block, #(STRIP - 1)
    and \block, \block, #~(STRIP - 1)
77:
.endm

// \out = place of panel number \number
.macro SLOT out, number
    ldr x17, [sp, #L_KB]
    add x17, x17, #63
    and x17, x17, #~63
    and \out, \number, #7
    mul \out, \out, x17
    ldr x17, [sp, #L_PANELS]
    add \out, x17, \out, lsl #4
.endm

// x0..x6 for 16 rows of A that start at \row
.macro RAW_ROWS row
    ldr x4, [sp, #L_LDA]
    mov x0, \row
    add x1, x0, x4, lsl #2
    add x2, x1, x4, lsl #2
    add x3, x2, x4, lsl #2
    add x5, x4, x4
    add x6, x5, x4
.endm

// pn8 = the columns of the next strip
.macro STRIP_COLUMNS
    sub x15, x26, x28
    whilelt pn8.b, xzr, x15, vlx4
.endm

// x16 = rows of the panel
.macro STRIP_ROWS
    cmp x21, #PANEL_ROWS
    mov x16, #PANEL_ROWS
    csel x16, x21, x16, lo
.endm

// x16 = rows of the group of four panels that ends with this one
.macro GROUP_ROWS
    STRIP_ROWS
    and x0, x22, #3
    add x16, x16, x0, lsl #4
.endm

// ZA = the block of C at x25, or zero. The block after it, whose turn comes in some thousand
// cycles, is fetched: the next strip, or the first one of the next panel
.macro START_SUMS t
    ldp x1, x17, [sp, #L_LDC]
    cbz x17, 3f
    ldr x2, [sp, #L_KB]
    cmp x2, #BLOCK_K / 4
    b.lo 2f
    add x0, x25, #STRIP
    add x3, x20, x1, lsl #4
    sub x2, x26, x28
    cmp x2, #STRIP
    csel x0, x0, x3, hi
    mov x2, #PANEL_ROWS
1:  prfm pldl2keep, [x0]
    prfm pldl2keep, [x0, #128]
    prfm pldl2keep, [x0, #248]
    add x0, x0, x1
    subs x2, x2, #1
    b.ne 1b
2:  STRIP_ROWS
    mov x0, x25
    bl Lget1_\t
    b 4f
3:  zero {za}
4:
.endm

// From now on the strips stand packed
.macro PACKED_STRIPS t
    ldr x2, [sp, #L_PACKED]
    ldr x4, [sp, #L_KB]
    STEPS \t, x3, x4
    lsl x3, x3, #8
    mov x0, #STRIP
    stp x2, x0, [sp, #L_STRIPS]
    str x3, [sp, #L_NEXT]
.endm

// Where the strips of B are read. i8 needs them packed (four rows make one step). The others
// are packed for the sake of the stride only: near by while the first panel is computed,
// which costs almost nothing. The narrow rest of the columns, which shape 3 may read, is
// packed here at once.
.set KEEP_LIMIT, 3 << 20                // bytes of B above which it is not in the cache
.macro PLACE_STRIPS t, asize, bsize
.ifc \t, i8
    PACKED_STRIPS \t
    ldp x0, x1, [sp, #L_B]
    ldr x4, [sp, #L_KB]
    ldr x5, [sp, #L_NB]
    bl Lstrips_\t
    str xzr, [sp, #L_KEEP]
.else
    ldp x0, x2, [sp, #L_B]
    mov x3, #STRIP
    stp x0, x2, [sp, #L_STRIPS]
    str x3, [sp, #L_NEXT]
    str xzr, [sp, #L_KEEP]
    // Strides near a multiple of 2 KiB send all rows to the same banks of the cache:
    // 420 instead of 505 flops a cycle. All others are as fast in place as packed
    add x3, x2, #64
    and x3, x3, #2047
    cmp x3, #128
    b.hi 3f
    ldr x3, [sp, #L_M]
    cmp x3, #3 * PANEL_ROWS
    b.lo 3f
    ldr x4, [sp, #L_KB]
    lsr x4, x4, #\asize
    cmp x4, #64
    b.lo 3f
    mul x3, x4, x2
    cmp x3, #KEEP_LIMIT
    b.lo 1f
    // B comes from far away: pack it first, row by row
    PACKED_STRIPS \t
    ldp x0, x1, [sp, #L_B]
    ldr x4, [sp, #L_KB]
    lsr x4, x4, #\asize
    ldr x5, [sp, #L_NB]
    bl Lstrips_\t
    b 3f
1:  ldr x2, [sp, #L_PACKED]
    str x2, [sp, #L_KEEP]
    ldr x5, [sp, #L_NB]
    ands x5, x5, #(STRIP - 1)
    b.eq 3f
    ldp x0, x1, [sp, #L_B]
    ldr x4, [sp, #L_KB]
    lsr x4, x4, #\asize
    lsl x3, x4, #8
    ldr x6, [sp, #L_NB]
    lsr x6, x6, #8
    madd x2, x3, x6, x2
    add x0, x0, x6, lsl #8
    bl Lstrips_\t
3:
.endif
.endm

ROUTINES f32
ROUTINES i8
ROUTINES f64
PRODUCT f32, 2, 2, 2
PRODUCT i8, 0, 0, 2
PRODUCT f64, 3, 3, 3

// ---- one block for threads --------------------------------------------------------------------

.macro BLOCK_KERNEL t, asize, csize
// x0 m, x1 n, x2 k, x3 packed A, x4 packed B, x5 beta, x6 C, x7 stride: C = beta*C + A*B
FUNC rk_gemm_\t\()_block
    cbz x0, 9f
    cbz x1, 9f
    cbz x2, 9f
    IF_FEATURE FEATURE_SME, 5f
    b _rk_gemm_\t\()_block_neon
5:  SAVE_ALL
    mov x19, x0
    lsl x20, x1, #\csize                // bytes of the columns
    lsl x21, x2, #\asize                // bytes of a row of A
    mov x22, x3
    mov x23, x4
    mov x24, x5
    mov x25, x6
    lsl x26, x7, #\csize
    add x27, x21, #63
    and x27, x27, #~63
    lsl x27, x27, #4                    // bytes of a panel
    smstart
    ptrue p0.b
    ptrue pn9.b
1:  mov x28, #0                         // column in bytes
2:  sub x15, x20, x28
    whilelt pn8.b, xzr, x15, vlx4
    mov x16, #PANEL_ROWS
    cmp x19, x16
    csel x16, x19, x16, lo
    cbz x24, 3f
    add x0, x25, x28
    mov x1, x26
    bl Lget1_\t
    b 4f
3:  zero {za}
4:  mov x9, x22
    STEPS \t, x11, x21
    lsl x11, x11, #8
    lsr x10, x28, #8
    madd x10, x10, x11, x23
    mov x11, #STRIP
    mov x12, x21
    add x0, x22, x27                    // the next panel will be needed soon
    mov x1, #64
    bl Lacc1_\t
    add x0, x25, x28
    mov x1, x26
    bl Lput1_\t
    add x28, x28, #STRIP
    cmp x28, x20
    b.lo 2b
    add x22, x22, x27
    add x25, x25, x26, lsl #4
    subs x19, x19, #PANEL_ROWS
    b.hi 1b
    smstop
    RESTORE_ALL
9:  ret
.endm

BLOCK_KERNEL f32, 2, 2
BLOCK_KERNEL i8, 0, 2
BLOCK_KERNEL f64, 3, 3
