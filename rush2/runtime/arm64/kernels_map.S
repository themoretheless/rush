// Arithmetic of whole arrays of f32 and f64, element by element.
//
//   rk_axpy_f32(a, x, y, n)      y = a*x + y, rounded once
//   rk_scale_f32(a, x, out, n)   out = a*x
//   rk_add_f32(x, y, out, n)     out = x + y
//   rk_sub_f32, rk_mul_f32       the same with - and *
//   rk_fma_f32(x, y, z, out, n)  out = x*y + z, rounded once
//
// out may be one of the inputs (the same address), but must not overlap them otherwise.
// The last elements, fewer than a vector, are the end of a vector that overlaps the one
// before: it is computed first and stored last, so it does not matter that the loop may
// overwrite its inputs.
//
// Long arrays go through the matrix unit, which loads, computes and stores side by side:
// one vector of 64 bytes is stored every cycle, in L2 as in L1. A cluster of cores has one
// such unit: loops that run on several threads call rk_axpy_f32_neon and so on.
#include "kernels.inc"

.set STREAM_ROUND, 1024                 // bytes of one round of the matrix unit
.set STREAM_MIN, 4096                   // bytes of an array from which on it is used

// Operands v\x, v\y, v\z; the result replaces x, for axpy y and for fma z.
// The factor of axpy and scale stands in v31
.macro COMPUTE op, v, x, y, z
.ifc \op, axpy
    fmla v\y\().\v, v\x\().\v, v31.\v
.endif
.ifc \op, scale
    fmul v\x\().\v, v\x\().\v, v31.\v
.endif
.ifc \op, add
    fadd v\x\().\v, v\x\().\v, v\y\().\v
.endif
.ifc \op, sub
    fsub v\x\().\v, v\x\().\v, v\y\().\v
.endif
.ifc \op, mul
    fmul v\x\().\v, v\x\().\v, v\y\().\v
.endif
.ifc \op, fma
    fmla v\z\().\v, v\x\().\v, v\y\().\v
.endif
.endm

// The same for one element in registers of kind \s
.macro COMPUTE_ONE op, s
.ifc \op, axpy
    fmadd \s\()4, \s\()0, \s\()31, \s\()4
.endif
.ifc \op, scale
    fmul \s\()0, \s\()0, \s\()31
.endif
.ifc \op, add
    fadd \s\()0, \s\()0, \s\()4
.endif
.ifc \op, sub
    fsub \s\()0, \s\()0, \s\()4
.endif
.ifc \op, mul
    fmul \s\()0, \s\()0, \s\()4
.endif
.ifc \op, fma
    fmadd \s\()16, \s\()0, \s\()4, \s\()16
.endif
.endm

// Loads for the operands the operation has: \load is a macro that takes the first register
// and the address register
.macro OPERANDS op, load:vararg
    \load 0, x0
.ifnc \op, scale
    \load 4, x1
.endif
.ifc \op, fma
    \load 16, x2
.endif
.endm

.macro LOAD_4 r, at
.if \r == 0
    ldp q0, q1, [\at]
    ldp q2, q3, [\at, #32]
.elseif \r == 4
    ldp q4, q5, [\at]
    ldp q6, q7, [\at, #32]
.else
    ldp q16, q17, [\at]
    ldp q18, q19, [\at, #32]
.endif
    add \at, \at, #64
.endm

.macro LOAD_1 r, at
    ldr q\r, [\at], #16
.endm

.macro LOAD_LAST r, at
    ldr q\r, [\at, x9]
.endm

.macro LOAD_ONE s, size, r, at
    ldr \s\r, [\at], #\size
.endm

// 256 bytes: group \group of ZA becomes the first operand (or -0.0, which no sum changes),
// then the operation is done there. \mask = columns that exist
.macro STREAM_LOAD first, last, base, group, mask
    ld1b {z\first\().b-z\last\().b}, \mask/z, [\base, #4 * \group, mul vl]
.endm

.macro STREAM_STEP op, e, group, mask
.ifc \op, axpy
    STREAM_LOAD 0, 3, x1, \group, \mask
    STREAM_LOAD 4, 7, x0, \group, \mask
    mova za.d[w8, \group, vgx4], {z0.d-z3.d}
    fmla za.\e[w8, \group, vgx4], {z4.\e-z7.\e}, z15.\e
.endif
.ifc \op, scale
    STREAM_LOAD 4, 7, x0, \group, \mask
    mova za.d[w8, \group, vgx4], {z16.d-z19.d}
    fmla za.\e[w8, \group, vgx4], {z4.\e-z7.\e}, z15.\e
.endif
.ifc \op, add
    STREAM_LOAD 0, 3, x0, \group, \mask
    STREAM_LOAD 4, 7, x1, \group, \mask
    mova za.d[w8, \group, vgx4], {z0.d-z3.d}
    fadd za.\e[w8, \group, vgx4], {z4.\e-z7.\e}
.endif
.ifc \op, sub
    STREAM_LOAD 0, 3, x0, \group, \mask
    STREAM_LOAD 4, 7, x1, \group, \mask
    mova za.d[w8, \group, vgx4], {z0.d-z3.d}
    fsub za.\e[w8, \group, vgx4], {z4.\e-z7.\e}
.endif
.ifc \op, mul
    STREAM_LOAD 0, 3, x0, \group, \mask
    STREAM_LOAD 4, 7, x1, \group, \mask
    mova za.d[w8, \group, vgx4], {z16.d-z19.d}
    fmla za.\e[w8, \group, vgx4], {z0.\e-z3.\e}, {z4.\e-z7.\e}
.endif
.ifc \op, fma
    STREAM_LOAD 20, 23, x2, \group, \mask
    STREAM_LOAD 0, 3, x0, \group, \mask
    STREAM_LOAD 4, 7, x1, \group, \mask
    mova za.d[w8, \group, vgx4], {z20.d-z23.d}
    fmla za.\e[w8, \group, vgx4], {z0.\e-z3.\e}, {z4.\e-z7.\e}
.endif
.endm

.macro STREAM_STORE group, mask
    mova {z8.d-z11.d}, za.d[w9, \group, vgx4]
    st1b {z8.b-z11.b}, \mask, [x3, #4 * \group, mul vl]
.endm

// pn12..pn15 = the bytes of this round among the x5 that are left
.macro STREAM_MASKS
    whilelt pn12.b, xzr, x5, vlx4
    mov x6, #256
    whilelt pn13.b, x6, x5, vlx4
    mov x6, #512
    whilelt pn14.b, x6, x5, vlx4
    mov x6, #768
    whilelt pn15.b, x6, x5, vlx4
.endm

// The whole array in rounds of 1 KiB, x4 > 0 elements. The results of a round are stored
// during the next one, when they are ready: w8 and w9 are the two halves of ZA that take
// turns. NEON must not help with the rest: a line that both units touch costs a hundred cycles
.macro STREAM op, t, e, shift
LOCAL Lstream_\op\()_\t
    SAVE_D8_D15
    lsl x5, x4, #\shift
    fmov x9, d31                        // general registers reach the unit sooner than memory
    smstart
    dup z15.d, x9
.ifc \e, d
    mov z16.d, #0x8000000000000000
.else
    mov z16.s, #0x80000000
.endif
    mov z17.d, z16.d
    mov z18.d, z16.d
    mov z19.d, z16.d
    ptrue pn8.b
    STREAM_MASKS
    mov w8, #0
    mov w9, #4
    STREAM_STEP \op, \e, 0, pn12
    STREAM_STEP \op, \e, 1, pn13
    STREAM_STEP \op, \e, 2, pn14
    STREAM_STEP \op, \e, 3, pn15
    b 3f
1:  STREAM_MASKS
2:  STREAM_STEP \op, \e, 0, pn12
    STREAM_STORE 0, pn8
    STREAM_STEP \op, \e, 1, pn13
    STREAM_STORE 1, pn8
    STREAM_STEP \op, \e, 2, pn14
    STREAM_STORE 2, pn8
    STREAM_STEP \op, \e, 3, pn15
    STREAM_STORE 3, pn8
    add x3, x3, #STREAM_ROUND
3:  add x0, x0, #STREAM_ROUND
    add x1, x1, #STREAM_ROUND
    add x2, x2, #STREAM_ROUND
    eor w8, w8, #4
    eor w9, w9, #4
    subs x5, x5, #STREAM_ROUND
    b.ls 4f
    cmp x5, #STREAM_ROUND
    b.hs 2b
    b 1b
4:  STREAM_STORE 0, pn12
    STREAM_STORE 1, pn13
    STREAM_STORE 2, pn14
    STREAM_STORE 3, pn15
    smstop
    RESTORE_D8_D15
    ret
.endm

// Every map finds x in x0, y in x1, z in x2, out in x3, n in x4
.macro MAP_ARGUMENTS op, v, s
.ifc \op, axpy
    MAP_FACTOR \v, \s
.endif
.ifc \op, scale
    MAP_FACTOR \v, \s
.endif
.ifc \op, add
    MAP_TWO
.endif
.ifc \op, sub
    MAP_TWO
.endif
.ifc \op, mul
    MAP_TWO
.endif
.endm
.macro MAP_FACTOR v, s
    dup v31.\v, v0.\s[0]
    mov x4, x2
    mov x3, x1
.endm
.macro MAP_TWO
    mov x4, x3
    mov x3, x2
.endm

.macro MAP op, result, t, v, s, count, shift
STREAM \op, \t, \s, \shift
FUNC rk_\op\()_\t
    MAP_ARGUMENTS \op, \v, \s
    cmp x4, #STREAM_MIN >> \shift
    b.lt Lneon_\op\()_\t
    IF_FEATURE FEATURE_SME, Lstream_\op\()_\t
    b Lneon_\op\()_\t

FUNC rk_\op\()_\t\()_neon
    MAP_ARGUMENTS \op, \v, \s
Lneon_\op\()_\t:
    cmp x4, #\count
    b.lt 5f
    sub x9, x4, #\count
    lsl x9, x9, #\shift
    OPERANDS \op, LOAD_LAST
    COMPUTE \op, \v, 0, 4, 16
    mov v30.16b, v\result\().16b
    add x10, x3, x9
    subs x4, x4, #4 * \count
    b.lo 2f
1:  OPERANDS \op, LOAD_4
    COMPUTE \op, \v, 0, 4, 16
    COMPUTE \op, \v, 1, 5, 17
    COMPUTE \op, \v, 2, 6, 18
    COMPUTE \op, \v, 3, 7, 19
.if \result == 0
    stp q0, q1, [x3]
    stp q2, q3, [x3, #32]
.elseif \result == 4
    stp q4, q5, [x3]
    stp q6, q7, [x3, #32]
.else
    stp q16, q17, [x3]
    stp q18, q19, [x3, #32]
.endif
    add x3, x3, #64
    subs x4, x4, #4 * \count
    b.hs 1b
2:  adds x4, x4, #3 * \count
    b.mi 4f
3:  OPERANDS \op, LOAD_1
    COMPUTE \op, \v, 0, 4, 16
    str q\result, [x3], #16
    subs x4, x4, #\count
    b.hs 3b
4:  str q30, [x10]
    ret
5:  cmp x4, #0
    b.le 7f
6:  OPERANDS \op, LOAD_ONE \s, 1 << \shift,
    COMPUTE_ONE \op, \s
    str \s\result, [x3], #1 << \shift
    subs x4, x4, #1
    b.ne 6b
7:  ret
.endm

.irp op, scale, add, sub, mul
    MAP \op, 0, f32, 4s, s, 4, 2
    MAP \op, 0, f64, 2d, d, 2, 3
.endr
MAP axpy, 4, f32, 4s, s, 4, 2
MAP axpy, 4, f64, 2d, d, 2, 3
MAP fma, 16, f32, 4s, s, 4, 2
MAP fma, 16, f64, 2d, d, 2, 3
