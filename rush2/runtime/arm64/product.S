// The product of matrices as the compiler calls it for let c[i, j] = sum[k](a[i, k] * b[k, j]).
//
//   rt_product_f32(record)        m, n, k, a, lda, b, ldb, c, ldc, work, beta: eleven words, as for rk_gemm_f32
//   rt_product_f64(record)
//   rt_product_f32_work(record)   bytes of work memory, from m, n, k
//   rt_product_f64_work(record)
#include "rt.inc"

// The same entry handles normal and transposed products. A nonzero
// workspace size admits streaming instructions in the kernel. Change
// the mask at most once around a product, including all its panels.
.macro PRODUCT t
FUNC rt_product_\t
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    sub sp, sp, #48
    mov x19, x0
    mov x20, #0
    bl _rk_features
    tbz x0, #0, 1f
    ldp x0, x1, [x19]
    ldr x2, [x19, #16]
    bl _rk_gemm_\t\()_work
    cbz x0, 1f
    add x20, sp, #32
    mov x0, x20
    bl _rt_signals_block
    cbnz w0, 99f
1:  ldp x9, x10, [x19, #64]
.ifc \t, f32_t
    // The twelfth word holds transA and transB in bits 0 and 1.
    ldp x11, x12, [x19, #80]
    stp x10, x12, [sp, #16]
.else
    ldr x11, [x19, #80]
    str x10, [sp, #16]
.endif
    stp x9, x11, [sp]
    ldp x0, x1, [x19]
    ldp x2, x3, [x19, #16]
    ldp x4, x5, [x19, #32]
    ldp x6, x7, [x19, #48]
    bl _rk_gemm_\t
    cbz x20, 2f
    mov x0, x20
    bl _rt_signals_restore
    cbnz w0, 99f
2:  mov sp, x29
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
    DAMAGED

FUNC rt_product_\t\()_work
    ldr x2, [x0, #16]
    ldp x0, x1, [x0]
    b _rk_gemm_\t\()_work
.endm
PRODUCT f32
PRODUCT f64
PRODUCT f32_t

// rt_product_gemv_f32 / f64(record): [0]=m, [8]=k, [16]=a, [24]=lda, [32]=x, [40]=y
.macro PRODUCT_GEMV t
FUNC rt_product_gemv_\t
    // Share selection of the kernel and signal protection with sys.
    ldp x4, x5, [x0, #32]
    ldp x2, x3, [x0, #16]
    ldp x0, x1, [x0]
    b _rt_rk_gemv_\t
.endm
PRODUCT_GEMV f32
PRODUCT_GEMV f64

// rt_axpy_f32(x, y, n, a_bits) / rt_axpy_f64(x, y, n, a_bits): y[i] = a*x[i] + y[i]
// rt_scale_f32(x, out, n, a_bits) / rt_scale_f64(x, out, n, a_bits): out[i] = a*x[i]
// For small vectors two mask changes cost more than the work. Call
// the NEON-only entries directly. Never fall through to automatic
// streaming dispatch on an unprotected thread.
.macro VEC_MAP_SCALAR op, t, dst, src, threshold
FUNC rt_\op\()_\t
    cmp x2, #\threshold
    b.lt 2f
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    bl _rk_features
    tbz x0, #0, 1f
    add x0, sp, #48
    bl _rt_signals_block
    cbnz w0, 1f
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    fmov \dst, \src
    bl _rk_\op\()_\t
    add x0, sp, #48
    bl _rt_signals_restore
    cbnz w0, 99f
    ldp x29, x30, [sp], #64
    ret
1:  ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x29, x30, [sp], #64
2:  fmov \dst, \src
    b _rk_\op\()_\t\()_neon
    DAMAGED
.endm
VEC_MAP_SCALAR axpy, f32, s0, w3, 12288
VEC_MAP_SCALAR axpy, f64, d0, x3, 4096
VEC_MAP_SCALAR scale, f32, s0, w3, 8192
VEC_MAP_SCALAR scale, f64, d0, x3, 8192

// rt_dot_add_f32_lanes(x, y, n, lanes) / rt_dot_add_f64_lanes(x, y, n, lanes)
.macro VEC_DOT_LANES t, bytes, threshold
FUNC rt_dot_add_\t\()_lanes
    cmp x2, #0
    b.le 9f
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    str x19, [sp, #16]
    stp x0, x1, [sp, #32]
    str x2, [sp, #48]
    mov x19, x3
    sub sp, sp, #\bytes
    cmp x2, #\threshold
    b.lt 1f
    bl _rk_features
    tbz x0, #0, 1f
    add x0, x29, #24
    bl _rt_signals_block
    cbnz w0, 1f
    ldp x0, x1, [x29, #32]
    ldr x2, [x29, #48]
    mov x3, sp
    bl _rk_dot_\t\()_lanes
    add x0, x29, #24
    bl _rt_signals_restore
    cbnz w0, 99f
    b 2f
1:  ldp x0, x1, [x29, #32]
    ldr x2, [x29, #48]
    mov x3, sp
    bl _rk_dot_\t\()_lanes_neon
2:  mov x0, x19
    mov x1, sp
    bl _rk_lanes_add_\t
    mov sp, x29
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #64
9:  ret
    DAMAGED
.endm
VEC_DOT_LANES f32, 128, 20480
VEC_DOT_LANES f64, 256, 8192

// rt_exp_sub_lanes_f32(x, out, n, top_bits, lanes)
FUNC rt_exp_sub_lanes_f32
    fmov s0, w3
    mov x3, x4
    b _rk_exp_sub_lanes_f32
