// Hardware matrix/vector kernel wrappers (SME/NEON rk_* kernels + Apple AMX via Accelerate.framework).
// Assembles cleanly for both arm64-apple-macos14 and aarch64-linux-gnu.
#include "sys.inc"

#define RTLD_NOW_FLAG 2
#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define ENOMEM_ERR 12

#ifndef __ELF__
TEXTS
Laccel_path:
    .asciz "/System/Library/Frameworks/Accelerate.framework/Accelerate"
Laccel_sgemm:
    .asciz "cblas_sgemm"
Laccel_dgemm:
    .asciz "cblas_dgemm"

ZEROS _rt__amx_lock, 16, 3
ZEROS _rt__amx_sgemm_fn, 8, 3
ZEROS _rt__amx_dgemm_fn, 8, 3
ZEROS _rt__amx_tried, 8, 3
#endif

// ---- Apple SME / NEON rk_* wrappers -------------------------------------------------------------------------------

// rt_rk_features() -> feature bits (bit 0 = SME, bit 1 = BF16, bit 2 = I8MM, bit 3 = SHA512)
FUNC rt_rk_features
    ENTER_6
    bl _rk_features
    LEAVE_6
    ret

// RkGemmArgs layout:
//   [0]  m, [8] n, [16] k, [24] lda, [32] ldb, [40] ldc
//   [48] beta (0 or 1), [56] turned (bit0=transA, bit1=transB)
//   [64] a, [72] b, [80] c
// rt_rk_gemm_T(args: Ptr<RkGemmArgs>) -> 0 or -errno. Convert the
// library layout to the same record as generated products, so both
// enter streaming mode with identical signal protection.
.macro GEMM t
FUNC rt_rk_gemm_\t
    FRAME 96
    cbz x0, 7f
    ldp x8, x9, [x0]
    cmp x8, #1
    b.lt 6f
    cmp x9, #1
    b.lt 6f
    ldp x10, x12, [x0, #16]             // k, lda
    ldp x14, x16, [x0, #32]             // ldb, ldc
    ldp x17, x20, [x0, #48]             // beta, turned
    ldp x11, x13, [x0, #64]             // a, b
    ldr x15, [x0, #80]                  // c
    stp x8, x9, [sp]
    stp x10, x11, [sp, #16]
    stp x12, x13, [sp, #32]
    stp x14, x15, [sp, #48]
    str x16, [sp, #64]
    stp x17, x20, [sp, #80]
    mov x0, sp
.ifc \t, f32
    cmp x10, #1
    csel x20, x20, xzr, ge
    cbz x20, 1f
    bl _rt_product_f32_t_work
    b 2f
.endif
1:  bl _rt_product_\t\()_work
2:  cbz x0, 3f
    bl _malloc
    cbz x0, 8f
3:  mov x19, x0
    str x19, [sp, #72]
    mov x0, sp
.ifc \t, f32
    cbz x20, 4f
    bl _rt_product_f32_t
    b 5f
.endif
4:  bl _rt_product_\t
5:  cbz x19, 6f
    mov x0, x19
    bl _free
6:  mov x0, #0
    b 9f
7:  mov x0, #-EINVAL_ERR
    b 9f
8:  mov x0, #-ENOMEM_ERR
9:  FRAME_END
    ret
.endm
GEMM f32
GEMM f64

// rt_rk_gemv_T(m, n, a, lda, x, y) -> 0. Both tensor calls and
// compiler-generated products reach this entry. On receiving a signal
// in streaming mode, macOS loses the upper parts of the Z registers.
// Cover the entire product. For short rows and small matrices NEON is
// faster than changing the thread mask twice.
.macro GEMV t, threshold
FUNC rt_rk_gemv_\t
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    bl _rk_features
    tbz x0, #0, 1f
    ldp x8, x9, [sp, #16]
    mul x10, x8, x9
    cmp x10, #\threshold
    b.lo 1f
    add x0, sp, #64
    bl _rt_signals_block
    cbnz w0, 1f
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    bl _rk_gemv_\t
    add x0, sp, #64
    bl _rt_signals_restore
    cbnz w0, 99f
    b 2f
1:  ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    bl _rk_gemv_\t\()_neon
2:  mov x0, #0
    ldp x29, x30, [sp], #80
    ret
    DAMAGED
.endm
GEMV f32, 8192
GEMV f64, 4096
GEMV f16, 4096
GEMV bf16, 4096

// rt_rk_gemv_quant(kind, m, n, a, stride, x, y) -> 0 or -errno
//   kind: 0=q8_0, 1=q4_0, 2=q4_k, 3=q6_k
FUNC rt_rk_gemv_quant
    FRAME 16
    mov x19, x0                         // kind
    mov x20, x1                         // m
    mov x21, x2                         // n
    mov x22, x3                         // a
    mov x23, x4                         // stride
    mov x24, x5                         // x
    str x6, [sp, #0]                    // save y
    cmp x20, #1
    b.lt Lrkq_ok
    cmp x21, #1
    b.lt Lrkq_ok
    cmp x19, #3
    b.hi Lrkq_einval
    bl _rk_features

    cmp x19, #2
    b.hs Lrkq_256
    mov x0, x21
    bl _rk_act32_bytes
    cbz x0, Lrkq_ok
    bl _malloc
    cbz x0, Lrkq_enomem
    str x0, [sp, #8]
    mov x2, x0
    mov x0, x24
    mov x1, x21
    bl _rk_act32

    mov x0, x20
    mov x1, x21
    mov x2, x22
    mov x3, x23
    ldr x4, [sp, #8]
    ldr x5, [sp, #0]
    cbnz x19, 1f
    bl _rk_gemv_q8_0
    b Lrkq_free
1:  bl _rk_gemv_q4_0
    b Lrkq_free

Lrkq_256:
    mov x0, x21
    bl _rk_act256_bytes
    cbz x0, Lrkq_ok
    bl _malloc
    cbz x0, Lrkq_enomem
    str x0, [sp, #8]
    mov x2, x0
    mov x0, x24
    mov x1, x21
    bl _rk_act256

    mov x0, x20
    mov x1, x21
    mov x2, x22
    mov x3, x23
    ldr x4, [sp, #8]
    ldr x5, [sp, #0]
    cmp x19, #2
    b.ne 2f
    bl _rk_gemv_q4_k
    b Lrkq_free
2:  bl _rk_gemv_q6_k

Lrkq_free:
    ldr x0, [sp, #8]
    bl _free
Lrkq_ok:
    mov x0, #0
    b Lrkq_ret
Lrkq_einval:
    mov x0, #-EINVAL_ERR
    b Lrkq_ret
Lrkq_enomem:
    mov x0, #-ENOMEM_ERR
Lrkq_ret:
    FRAME_END
    ret

// ---- Apple AMX via Accelerate.framework ---------------------------------------------------------------------------

#ifndef __ELF__
LOCAL Lamx_init
    ENTER_6
    ADDRESS x19, _rt__amx_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__amx_tried
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #1
    str x10, [x9]
    ADDRESS x0, Laccel_path
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    cbz x0, 8f
    mov x20, x0
    ADDRESS x1, Laccel_sgemm
    bl _dlsym
    ADDRESS x9, _rt__amx_sgemm_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Laccel_dgemm
    bl _dlsym
    ADDRESS x9, _rt__amx_dgemm_fn
    str x0, [x9]
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__amx_sgemm_fn
    ldr x0, [x9]
    LEAVE_6
    ret
#endif

// rt_amx_available() -> 1 if Accelerate cblas_sgemm loaded, else 0
FUNC rt_amx_available
#ifdef __ELF__
    mov x0, #0
    ret
#else
    ENTER_6
    bl Lamx_init
    cmp x0, #0
    cset x0, ne
    LEAVE_6
    ret
#endif

// AmxGemmArgs layout:
//   [0]  trans_a, [8] trans_b, [16] m, [24] n, [32] k
//   [40] lda, [48] ldb, [56] ldc
//   [64] alpha (f32), [72] beta (f32)
//   [80] a, [88] b, [96] c
// rt_amx_sgemm(args: Ptr<AmxGemmArgs>) -> 0 or -errno
FUNC rt_amx_sgemm
#ifdef __ELF__
    mov x0, #-ENOTSUP_ERR
    ret
#else
    FRAME 32
    cbz x0, Lamx_einval
    mov x19, x0
    bl Lamx_init
    cbz x0, Lamx_notsup
    mov x16, x0

    ldr x9, [x19, #0]                   // trans_a
    cmp x9, #0
    mov w1, #111                        // CblasNoTrans
    mov w10, #112                       // CblasTrans
    csel w1, w10, w1, ne

    ldr x9, [x19, #8]                   // trans_b
    cmp x9, #0
    mov w2, #111
    csel w2, w10, w2, ne

    mov w0, #101                        // CblasRowMajor
    ldr w3, [x19, #16]                  // M
    ldr w4, [x19, #24]                  // N
    ldr w5, [x19, #32]                  // K
    ldr s0, [x19, #64]                  // alpha
    ldr x6, [x19, #80]                  // A
    ldr w7, [x19, #40]                  // lda
    ldr s1, [x19, #72]                  // beta
    ldr x9, [x19, #88]                  // B
    ldr w10, [x19, #48]                 // ldb
    ldr x11, [x19, #96]                 // C
    ldr w12, [x19, #56]                 // ldc
    str x9, [sp, #0]
    str w10, [sp, #8]
    str x11, [sp, #16]
    str w12, [sp, #24]
    blr x16
    mov x0, #0
    b Lamx_ret
Lamx_einval:
    mov x0, #-EINVAL_ERR
    b Lamx_ret
Lamx_notsup:
    mov x0, #-ENOTSUP_ERR
Lamx_ret:
    FRAME_END
    ret
#endif
