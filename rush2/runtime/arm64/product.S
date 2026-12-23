// The product of matrices as the compiler calls it for let c[i, j] = sum[k](a[i, k] * b[k, j]).
//
//   rt_product_f32(record)        m, n, k, a, lda, b, ldb, c, ldc, work, beta: eleven words, as for rk_gemm_f32
//   rt_product_f64(record)
//   rt_product_f32_work(record)   bytes of work memory, from m, n, k
//   rt_product_f64_work(record)
#include "rt.inc"

.macro PRODUCT t
FUNC rt_product_\t
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #32
    mov x8, x0
    ldp x9, x10, [x8, #64]
    ldr x11, [x8, #80]
    stp x9, x11, [sp]
    str x10, [sp, #16]
    ldp x0, x1, [x8]
    ldp x2, x3, [x8, #16]
    ldp x4, x5, [x8, #32]
    ldp x6, x7, [x8, #48]
    bl _rk_gemm_\t
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
FUNC rt_product_\t\()_work
    ldr x2, [x0, #16]
    ldp x0, x1, [x0]
    b _rk_gemm_\t\()_work
.endm
PRODUCT f32
PRODUCT f64
