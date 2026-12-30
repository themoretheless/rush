// Four translated rectangles in a matrix of doubles. On entry x0 points
// to the height, width, row stride in bytes, destination, four sources
// in expression order, and the scale. All five rectangles have the same
// stride. The caller has proved their extents and that no read can see
// a write. Return 0 to run the ordinary loops, 1 for a finished result.
#include "rt.inc"
.arch armv8.6-a+sme2+sme-f64f64

// The four inputs must be evaluated from the left. FMA into -0 is a
// single rounded product and retains the sign of a negative zero.
// Rotate between disjoint pairs of groups to hide the latency of ZA.
.macro ADD4 lanes
    ld1d {z0.d-z3.d}, \lanes/z, [x1, x9, lsl #3]
    ld1d {z4.d-z7.d}, \lanes/z, [x6, x9, lsl #3]
    ld1d {z8.d-z11.d}, \lanes/z, [x5, x9, lsl #3]
    ld1d {z12.d-z15.d}, \lanes/z, [x7, x9, lsl #3]
    mova za.d[w8, 0, vgx4], {z0.d-z3.d}
    fadd za.d[w8, 0, vgx4], {z4.d-z7.d}
    fadd za.d[w8, 0, vgx4], {z8.d-z11.d}
    fadd za.d[w8, 0, vgx4], {z12.d-z15.d}
    mova {z0.d-z3.d}, za.d[w8, 0, vgx4]
    mova za.d[w8, 1, vgx4], {z16.d-z19.d}
    fmla za.d[w8, 1, vgx4], {z0.d-z3.d}, {z20.d-z23.d}
    mova {z0.d-z3.d}, za.d[w8, 1, vgx4]
    // SME arithmetic can canonicalise NaNs. FMAX propagates them:
    // replay if even one result would have lost its payload.
    fmax {z24.d-z27.d}, {z24.d-z27.d}, {z0.d-z3.d}
    st1d {z0.d-z3.d}, \lanes, [x0, x9, lsl #3]
    add w8, w8, #4
.endm

FUNC rt_shifted_sum_f64
    // The product above assumes the ordinary rounding mode.
    mrs x16, fpcr
    cbnz x16, 8f
    PROBE
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    bl _rk_features
    bl _rk_sme_enter
    mov x20, x0
    cbz x20, 7f
    // A signal handler can destroy the streaming registers. Use the
    // runtime's mask for this bounded section only, restoring it before
    // releasing the token. No streaming instructions outside the mask.
    add x0, sp, #32
    bl _rt_signals_block
    cbnz w0, 6f
    stp d8, d9, [sp, #48]
    stp d10, d11, [sp, #64]
    stp d12, d13, [sp, #80]
    stp d14, d15, [sp, #96]
    ldp x11, x4, [x19]
    ldp x3, x0, [x19, #16]
    ldp x1, x6, [x19, #32]
    ldp x5, x7, [x19, #48]
    ldr x2, [x19, #64]
    smstart
    ptrue p0.d
    ptrue pn8.d
    and x14, x4, #-32
    and x15, x4, #31
    whilelt pn9.d, xzr, x15, vlx4
    mov w8, #0
    mov x13, #0x8000000000000000
    dup z16.d, x13
    dup z17.d, x13
    dup z18.d, x13
    dup z19.d, x13
    dup z20.d, x2
    dup z21.d, x2
    dup z22.d, x2
    dup z23.d, x2
    dup z24.d, #0
    dup z25.d, #0
    dup z26.d, #0
    dup z27.d, #0
1:  mov x9, #0
.p2align 5
2:  ADD4 pn8
    add x9, x9, #32
    cmp x9, x14
    b.lo 2b
    cbz x15, 3f
    ADD4 pn9
3:  add x0, x0, x3
    add x1, x1, x3
    add x6, x6, x3
    add x5, x5, x3
    add x7, x7, x3
    subs x11, x11, #1
    b.ne 1b
    fmax z24.d, p0/m, z24.d, z25.d
    fmax z26.d, p0/m, z26.d, z27.d
    fmax z24.d, p0/m, z24.d, z26.d
    fcmuo p1.d, p0/z, z24.d, z24.d
    ptest p0, p1.b
    cset w19, eq
    smstop
    ldp d8, d9, [sp, #48]
    ldp d10, d11, [sp, #64]
    ldp d12, d13, [sp, #80]
    ldp d14, d15, [sp, #96]
    add x0, sp, #32
    bl _rt_signals_restore
    cbz w0, 5f
    mov x0, x20
    bl _rk_sme_leave
    b _rt__damaged
6:  mov w19, #0
5:  mov x0, x20
    bl _rk_sme_leave
    mov x0, x19
7:  ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
8:  mov x0, #0
    ret
