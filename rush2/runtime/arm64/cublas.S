// Direct cuBLAS runtime bindings loaded lazily via dlopen (zero toolkit dependency at compile time).
// Supports RUSH_CUBLAS_LIB / RUSH_CUDA_LIB overrides for testing and custom library paths.
// Assembles cleanly for both arm64-apple-macos14 and aarch64-linux-gnu.
#include "sys.inc"

#define RTLD_NOW_FLAG 2
#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define MAX_CUBLAS_HANDLES 32

TEXTS
Lcbl_env:
    .asciz "RUSH_CUBLAS_LIB"
Lcbl_paths:
#ifdef __ELF__
    .asciz "libcublas.so.12"
    .asciz "libcublas.so.11"
    .asciz "libcublas.so"
#else
    .asciz "libcublas.dylib"
#endif
    .byte 0

Lcbl_sym_create:    .asciz "cublasCreate_v2"
Lcbl_sym_destroy:   .asciz "cublasDestroy_v2"
Lcbl_sym_math:      .asciz "cublasSetMathMode"
Lcbl_sym_gemm:      .asciz "cublasGemmEx"
Lcbl_sym_batched:   .asciz "cublasGemmStridedBatchedEx"

Lcbl_cuda_env:      .asciz "RUSH_CUDA_LIB"
Lcbl_cuda_paths:
#ifdef __ELF__
    .asciz "libcuda.so.1"
    .asciz "libcuda.so"
#endif
    .byte 0
Lcbl_cu_init:       .asciz "cuInit"
Lcbl_cu_devget:     .asciz "cuDeviceGet"
Lcbl_cu_ctxret:     .asciz "cuDevicePrimaryCtxRetain"
Lcbl_cu_ctxset:     .asciz "cuCtxSetCurrent"
Lcbl_cu_alloc:      .asciz "cuMemAlloc_v2"
Lcbl_cu_free:       .asciz "cuMemFree_v2"
Lcbl_cu_htod:       .asciz "cuMemcpyHtoD_v2"
Lcbl_cu_dtoh:       .asciz "cuMemcpyDtoH_v2"

Lcbl_direct_env:    .asciz "RUSH_CUBLAS_HOST_DIRECT"

ZEROS _rt__cbl_lock, 16, 3
ZEROS _rt__cbl_tried, 8, 3
ZEROS _rt__cbl_create_fn, 8, 3
ZEROS _rt__cbl_destroy_fn, 8, 3
ZEROS _rt__cbl_math_fn, 8, 3
ZEROS _rt__cbl_gemm_fn, 8, 3
ZEROS _rt__cbl_batched_fn, 8, 3
ZEROS _rt__cbl_cu_alloc_fn, 8, 3
ZEROS _rt__cbl_cu_free_fn, 8, 3
ZEROS _rt__cbl_cu_htod_fn, 8, 3
ZEROS _rt__cbl_cu_dtoh_fn, 8, 3
ZEROS _rt__cbl_cu_direct, 8, 3
ZEROS _rt__cbl_handles, MAX_CUBLAS_HANDLES * 8, 3

LOCAL Lcbl_try_open
    // x0 = list of asciz strings ending with \0 -> x0 = dlopen handle or 0
    ENTER_6
    mov x19, x0
1:  ldrb w9, [x19]
    cbz w9, 8f
    mov x0, x19
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    cbnz x0, 9f
    mov x0, x19
    bl _strlen
    add x19, x19, x0
    add x19, x19, #1
    b 1b
8:  mov x0, #0
9:  LEAVE_6
    ret

LOCAL Lcbl_init
    ENTER_6
    ADDRESS x19, _rt__cbl_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__cbl_tried
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #1
    str x10, [x9]

    ADDRESS x0, Lcbl_direct_env
    bl _getenv
    cbz x0, 0f
    ldrb w9, [x0]
    cmp w9, #49                         // '1'
    b.ne 0f
    ADDRESS x9, _rt__cbl_cu_direct
    mov x10, #1
    str x10, [x9]

0:  mov x20, #0
    ADDRESS x0, Lcbl_env
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cbz w9, 1f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x20, x0
1:  cbnz x20, 2f
    ADDRESS x0, Lcbl_paths
    bl Lcbl_try_open
    mov x20, x0
    cbz x20, 8f

2:  mov x0, x20
    ADDRESS x1, Lcbl_sym_create
    bl _dlsym
    ADDRESS x9, _rt__cbl_create_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Lcbl_sym_destroy
    bl _dlsym
    ADDRESS x9, _rt__cbl_destroy_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Lcbl_sym_math
    bl _dlsym
    ADDRESS x9, _rt__cbl_math_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Lcbl_sym_gemm
    bl _dlsym
    ADDRESS x9, _rt__cbl_gemm_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Lcbl_sym_batched
    bl _dlsym
    ADDRESS x9, _rt__cbl_batched_fn
    str x0, [x9]

    // Optional libcuda loader for host-pointer staging
    mov x21, #0
    ADDRESS x0, Lcbl_cuda_env
    bl _getenv
    cbz x0, 3f
    ldrb w9, [x0]
    cbz w9, 3f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x21, x0
3:  cbnz x21, 4f
    ADDRESS x0, Lcbl_cuda_paths
    bl Lcbl_try_open
    mov x21, x0
    cbz x21, 8f
4:  mov x0, x21
    ADDRESS x1, Lcbl_cu_alloc
    bl _dlsym
    ADDRESS x9, _rt__cbl_cu_alloc_fn
    str x0, [x9]
    mov x0, x21
    ADDRESS x1, Lcbl_cu_free
    bl _dlsym
    ADDRESS x9, _rt__cbl_cu_free_fn
    str x0, [x9]
    mov x0, x21
    ADDRESS x1, Lcbl_cu_htod
    bl _dlsym
    ADDRESS x9, _rt__cbl_cu_htod_fn
    str x0, [x9]
    mov x0, x21
    ADDRESS x1, Lcbl_cu_dtoh
    bl _dlsym
    ADDRESS x9, _rt__cbl_cu_dtoh_fn
    str x0, [x9]

8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__cbl_gemm_fn
    ldr x0, [x9]
    cmp x0, #0
    cset x0, ne
    LEAVE_6
    ret

// x0 = handle (1..MAX) -> x0 = raw cublasHandle_t or 0
LOCAL Lcbl_get
    sub x9, x0, #1
    cmp x9, #MAX_CUBLAS_HANDLES
    b.hs 1f
    ADDRESS x10, _rt__cbl_handles
    ldr x0, [x10, x9, lsl #3]
    ret
1:  mov x0, #0
    ret

// x0 = cublas dtype enum -> bytes per element (1, 2, 4, 8)
LOCAL Lcbl_elem_bytes
    cmp w0, #0                          // CUDA_R_32F
    b.eq 4f
    cmp w0, #1                          // CUDA_R_64F
    b.eq 8f
    cmp w0, #2                          // CUDA_R_16F
    b.eq 2f
    cmp w0, #14                         // CUDA_R_16BF
    b.eq 2f
    cmp w0, #28                         // CUDA_R_8F_E4M3
    b.eq 1f
    cmp w0, #29                         // CUDA_R_8F_E5M2
    b.eq 1f
    cmp w0, #3                          // CUDA_R_8I
    b.eq 1f
    cmp w0, #10                         // CUDA_R_32I
    b.eq 4f
4:  mov x0, #4
    ret
8:  mov x0, #8
    ret
2:  mov x0, #2
    ret
1:  mov x0, #1
    ret

FUNC rt_cublas_available
    ENTER_6
    bl Lcbl_init
    LEAVE_6
    ret

// rt_cublas_create() -> handle (1..32) or -errno
FUNC rt_cublas_create
    FRAME 16
    bl Lcbl_init
    cbz x0, Lcbl_cr_notsup
    ADDRESS x9, _rt__cbl_create_fn
    ldr x16, [x9]
    cbz x16, Lcbl_cr_notsup
    str xzr, [sp, #0]
    mov x0, sp
    blr x16
    cbnz w0, Lcbl_cr_err
    ldr x20, [sp, #0]
    cbz x20, Lcbl_cr_notsup

    ADDRESS x19, _rt__cbl_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__cbl_handles
    mov x22, #0
1:  cmp x22, #MAX_CUBLAS_HANDLES
    b.hs 2f
    ldr x9, [x21, x22, lsl #3]
    cbz x9, 3f
    add x22, x22, #1
    b 1b
2:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__cbl_destroy_fn
    ldr x16, [x9]
    cbz x16, 4f
    mov x0, x20
    blr x16
4:  mov x0, #-EMFILE_ERR
    b Lcbl_cr_ret
3:  str x20, [x21, x22, lsl #3]
    mov x0, x19
    bl _os_unfair_lock_unlock
    add x0, x22, #1
    b Lcbl_cr_ret
Lcbl_cr_err:
    sxtw x0, w0
    neg x0, x0
    b Lcbl_cr_ret
Lcbl_cr_notsup:
    mov x0, #-ENOTSUP_ERR
Lcbl_cr_ret:
    FRAME_END
    ret

// rt_cublas_destroy(handle) -> 0 or -errno
FUNC rt_cublas_destroy
    ENTER_6
    sub x19, x0, #1
    cmp x19, #MAX_CUBLAS_HANDLES
    b.hs 8f
    ADDRESS x20, _rt__cbl_lock
    mov x0, x20
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__cbl_handles
    ldr x22, [x21, x19, lsl #3]
    str xzr, [x21, x19, lsl #3]
    mov x0, x20
    bl _os_unfair_lock_unlock
    cbz x22, 7f
    ADDRESS x9, _rt__cbl_destroy_fn
    ldr x16, [x9]
    cbz x16, 7f
    mov x0, x22
    blr x16
    sxtw x0, w0
    neg x0, x0
    b 9f
7:  mov x0, #0
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

// rt_cublas_set_math_mode(handle, mode) -> cublasStatus or -errno
FUNC rt_cublas_set_math_mode
    ENTER_6
    mov x19, x1
    bl Lcbl_get
    cbz x0, 8f
    ADDRESS x9, _rt__cbl_math_fn
    ldr x16, [x9]
    cbz x16, 7f
    mov x1, x19
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

// CuBlasGemmExArgs layout:
//   [0] handle, [8] trans_a, [16] trans_b, [24] m, [32] n, [40] k
//   [48] a_type, [56] b_type, [64] c_type, [72] lda, [80] ldb, [88] ldc
//   [96] compute_type, [104] algo, [112] host_pointers
//   [120] alpha, [128] beta, [136] a, [144] b, [152] c
// rt_cublas_gemm_ex(args) -> 0 (CUBLAS_STATUS_SUCCESS), positive cublasStatus, or -errno
FUNC rt_cublas_gemm_ex
    FRAME_10 144
    cbz x0, Lcbl_g_einval
    mov x19, x0
    bl Lcbl_init
    cbz x0, Lcbl_g_notsup
    ADDRESS x9, _rt__cbl_gemm_fn
    ldr x16, [x9]
    cbz x16, Lcbl_g_notsup
    str x16, [sp, #96]                  // save fn ptr

    ldr x0, [x19, #0]
    bl Lcbl_get
    cbz x0, Lcbl_g_einval
    str x0, [sp, #104]                  // raw handle

    ldr x20, [x19, #136]                // a ptr
    ldr x21, [x19, #144]                // b ptr
    ldr x22, [x19, #152]                // c ptr
    str xzr, [sp, #112]                 // devA (0 if not staged)
    str xzr, [sp, #120]                 // devB
    str xzr, [sp, #128]                 // devC

    ldr x9, [x19, #112]                 // host_pointers
    cbz x9, Lcbl_g_call
    ADDRESS x9, _rt__cbl_cu_direct
    ldr x9, [x9]
    cbnz x9, Lcbl_g_call
    ADDRESS x9, _rt__cbl_cu_alloc_fn
    ldr x23, [x9]
    cbz x23, Lcbl_g_call                // no libcuda: pass host pointers directly (e.g. mock)
    ADDRESS x9, _rt__cbl_cu_htod_fn
    ldr x24, [x9]
    cbz x24, Lcbl_g_call

    // Stage A, B, C onto device memory
    ldr w0, [x19, #48]
    bl Lcbl_elem_bytes
    ldr x9, [x19, #24]                  // m
    ldr x10, [x19, #40]                 // k
    mul x25, x9, x10
    mul x25, x25, x0                    // bytes A
    add x0, sp, #112
    mov x1, x25
    blr x23
    cbnz w0, Lcbl_g_err
    ldr x0, [sp, #112]
    mov x1, x20
    mov x2, x25
    blr x24
    cbnz w0, Lcbl_g_free
    ldr x20, [sp, #112]

    ldr w0, [x19, #56]
    bl Lcbl_elem_bytes
    ldr x9, [x19, #40]                  // k
    ldr x10, [x19, #32]                 // n
    mul x25, x9, x10
    mul x25, x25, x0                    // bytes B
    add x0, sp, #120
    mov x1, x25
    blr x23
    cbnz w0, Lcbl_g_free
    ldr x0, [sp, #120]
    mov x1, x21
    mov x2, x25
    blr x24
    cbnz w0, Lcbl_g_free
    ldr x21, [sp, #120]

    ldr w0, [x19, #64]
    bl Lcbl_elem_bytes
    ldr x9, [x19, #24]                  // m
    ldr x10, [x19, #32]                 // n
    mul x26, x9, x10
    mul x26, x26, x0                    // bytes C (saved in x26)
    add x0, sp, #128
    mov x1, x26
    blr x23
    cbnz w0, Lcbl_g_free
    ldr x0, [sp, #128]
    mov x1, x22
    mov x2, x26
    blr x24
    cbnz w0, Lcbl_g_free
    ldr x22, [sp, #128]

Lcbl_g_call:
    ldr x0, [sp, #104]                  // handle
    ldr w1, [x19, #8]                   // transa
    ldr w2, [x19, #16]                  // transb
    ldr w3, [x19, #24]                  // m
    ldr w4, [x19, #32]                  // n
    ldr w5, [x19, #40]                  // k
    ldr x6, [x19, #120]                 // alpha
    mov x7, x20                         // A
    ldr w9, [x19, #48]                  // Atype
    ldr w10, [x19, #72]                 // lda
    mov x11, x21                        // B
    ldr w12, [x19, #56]                 // Btype
    ldr w13, [x19, #80]                 // ldb
    ldr x14, [x19, #128]                // beta
    mov x15, x22                        // C
    ldr w17, [x19, #64]                 // Ctype
    ldr w23, [x19, #88]                 // ldc
    ldr w24, [x19, #96]                 // computeType
    ldr w25, [x19, #104]                // algo
#ifdef __ELF__
    str w9, [sp, #0]
    str w10, [sp, #8]
    str x11, [sp, #16]
    str w12, [sp, #24]
    str w13, [sp, #32]
    str x14, [sp, #40]
    str x15, [sp, #48]
    str w17, [sp, #56]
    str w23, [sp, #64]
    str w24, [sp, #72]
    str w25, [sp, #80]
#else
    stp w9, w10, [sp, #0]
    str x11, [sp, #8]
    stp w12, w13, [sp, #16]
    stp x14, x15, [sp, #24]
    stp w17, w23, [sp, #40]
    stp w24, w25, [sp, #48]
#endif
    ldr x16, [sp, #96]
    blr x16
    sxtw x27, w0                        // save status

    ldr x9, [sp, #128]
    cbz x9, Lcbl_g_done_free
    ADDRESS x10, _rt__cbl_cu_dtoh_fn
    ldr x16, [x10]
    cbz x16, Lcbl_g_done_free
    ldr x0, [x19, #152]                 // host C
    mov x1, x9                          // dev C
    mov x2, x26                         // bytes C
    blr x16

Lcbl_g_done_free:
    ADDRESS x10, _rt__cbl_cu_free_fn
    ldr x16, [x10]
    cbz x16, 4f
    ldr x0, [sp, #112]
    cbz x0, 1f
    blr x16
1:  ldr x0, [sp, #120]
    cbz x0, 2f
    blr x16
2:  ldr x0, [sp, #128]
    cbz x0, 4f
    blr x16
4:  mov x0, x27
    b Lcbl_g_ret

Lcbl_g_free:
    sxtw x27, w0
    b Lcbl_g_done_free
Lcbl_g_err:
    sxtw x0, w0
    b Lcbl_g_ret
Lcbl_g_einval:
    mov x0, #-EINVAL_ERR
    b Lcbl_g_ret
Lcbl_g_notsup:
    mov x0, #-ENOTSUP_ERR
Lcbl_g_ret:
    FRAME_10_END
    ret

// CuBlasBatchedArgs layout:
//   [0] handle, [8] trans_a, [16] trans_b, [24] m, [32] n, [40] k
//   [48] a_type, [56] b_type, [64] c_type, [72] lda, [80] ldb, [88] ldc
//   [96] stride_a, [104] stride_b, [112] stride_c, [120] batch_count
//   [128] compute_type, [136] algo
//   [144] alpha, [152] beta, [160] a, [168] b, [176] c
FUNC rt_cublas_gemm_strided_batched_ex
    FRAME_10 128
    cbz x0, Lcbl_b_einval
    mov x19, x0
    bl Lcbl_init
    cbz x0, Lcbl_b_notsup
    ADDRESS x9, _rt__cbl_batched_fn
    ldr x16, [x9]
    cbz x16, Lcbl_b_notsup
    str x16, [sp, #120]

    ldr x0, [x19, #0]
    bl Lcbl_get
    cbz x0, Lcbl_b_einval

    ldr w1, [x19, #8]
    ldr w2, [x19, #16]
    ldr w3, [x19, #24]
    ldr w4, [x19, #32]
    ldr w5, [x19, #40]
    ldr x6, [x19, #144]                 // alpha
    ldr x7, [x19, #160]                 // A
    ldr w9, [x19, #48]                  // Atype
    ldr w10, [x19, #72]                 // lda
    ldr x11, [x19, #96]                 // strideA
    ldr x12, [x19, #168]                // B
    ldr w13, [x19, #56]                 // Btype
    ldr w14, [x19, #80]                 // ldb
    ldr x15, [x19, #104]                // strideB
    ldr x17, [x19, #152]                // beta
    ldr x20, [x19, #176]                // C
    ldr w21, [x19, #64]                 // Ctype
    ldr w22, [x19, #88]                 // ldc
    ldr x23, [x19, #112]                // strideC
    ldr w24, [x19, #120]                // batchCount
    ldr w25, [x19, #128]                // computeType
    ldr w26, [x19, #136]                // algo
#ifdef __ELF__
    str w9, [sp, #0]
    str w10, [sp, #8]
    str x11, [sp, #16]
    str x12, [sp, #24]
    str w13, [sp, #32]
    str w14, [sp, #40]
    str x15, [sp, #48]
    str x17, [sp, #56]
    str x20, [sp, #64]
    str w21, [sp, #72]
    str w22, [sp, #80]
    str x23, [sp, #88]
    str w24, [sp, #96]
    str w25, [sp, #104]
    str w26, [sp, #112]
#else
    stp w9, w10, [sp, #0]
    stp x11, x12, [sp, #8]
    stp w13, w14, [sp, #24]
    str x15, [sp, #32]
    stp x17, x20, [sp, #40]
    stp w21, w22, [sp, #56]
    str x23, [sp, #64]
    str w24, [sp, #72]
    stp w25, w26, [sp, #76]
#endif
    ldr x16, [sp, #120]
    blr x16
    sxtw x0, w0
    b Lcbl_b_ret
Lcbl_b_einval:
    mov x0, #-EINVAL_ERR
    b Lcbl_b_ret
Lcbl_b_notsup:
    mov x0, #-ENOTSUP_ERR
Lcbl_b_ret:
    FRAME_10_END
    ret
