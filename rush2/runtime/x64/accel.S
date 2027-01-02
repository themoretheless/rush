// x86-64 hardware kernel dispatch wrappers + macOS-only stubs (AMX / MPS / Metal).
#include "rt.inc"

#define ENOTSUP_ERR 95
#define EINVAL_ERR 22

// rt_rk_features() -> forwards to rt_x64_features()
FUNC rt_rk_features
    jmp rt_x64_features

// rt_rk_gemm_f32(args: Ptr<RkGemmArgs>) -> 0 or -errno
FUNC rt_rk_gemm_f32
    ENTER_5 48
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    mov rdi, [rbx + 0]                  // m
    mov rsi, [rbx + 8]                  // n
    mov rdx, [rbx + 16]                 // k
    mov rcx, [rbx + 64]                 // a
    mov r8,  [rbx + 24]                 // lda
    mov r9,  [rbx + 72]                 // b
    mov rax, [rbx + 32]                 // ldb
    mov [rsp + 0], rax
    mov rax, [rbx + 80]                 // c
    mov [rsp + 8], rax
    mov rax, [rbx + 40]                 // ldc
    mov [rsp + 16], rax
    mov rax, [rbx + 48]                 // beta
    mov [rsp + 24], rax
    mov rax, [rbx + 56]                 // turned
    test rax, rax
    jz 1f
    mov [rsp + 32], rax
    call rk_gemm_f32_t_avx512
    jmp 2f
1:  call rk_gemm_f32_avx512
2:  xor eax, eax
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 48
    ret

// rt_rk_gemm_f64(args: Ptr<RkGemmArgs>) -> 0 or -errno
FUNC rt_rk_gemm_f64
    ENTER_5 32
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    mov rdi, [rbx + 0]
    mov rsi, [rbx + 8]
    mov rdx, [rbx + 16]
    mov rcx, [rbx + 64]
    mov r8,  [rbx + 24]
    mov r9,  [rbx + 72]
    mov rax, [rbx + 32]
    mov [rsp + 0], rax
    mov rax, [rbx + 80]
    mov [rsp + 8], rax
    mov rax, [rbx + 40]
    mov [rsp + 16], rax
    mov rax, [rbx + 48]
    mov [rsp + 24], rax
    call rk_gemm_f64_avx512
    xor eax, eax
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 32
    ret

// rt_rk_gemv_f32(m, n, a, lda, x, y) -> 0
FUNC rt_rk_gemv_f32
    ENTER_5
    call rk_gemv_f32_avx512
    xor eax, eax
    LEAVE_5
    ret

// rt_rk_gemv_f64(m, n, a, lda, x, y) -> 0
FUNC rt_rk_gemv_f64
    ENTER_5
    call rk_gemv_f64_avx512
    xor eax, eax
    LEAVE_5
    ret

FUNC rt_rk_gemv_f16
    ENTER_5
    call rk_gemv_f16_x64
    xor eax, eax
    LEAVE_5
    ret

FUNC rt_rk_gemv_bf16
    ENTER_5
    call rk_gemv_bf16_x64
    xor eax, eax
    LEAVE_5
    ret

// Use the portable exact unpackers on this target.
FUNC rt_rk_unpack_quant
    mov rax, -ENOTSUP_ERR
    ret
FUNC rt_rk_unpack_q5_0
    mov rax, -ENOTSUP_ERR
    ret
FUNC rt_rk_gemv_q5_0
    mov rax, -ENOTSUP_ERR
    ret

// rt_rk_gemv_quant(kind, m, n, a, stride, x, y) -> 0 or -errno
//   kind: 0=q8_0, 1=q4_0, 2=q4_k, 3=q6_k
FUNC rt_rk_gemv_quant
    ENTER_5
    cmp rdi, 3
    ja 8f
    mov rax, rdi
    mov rdi, rsi                        // m
    mov rsi, rdx                        // n
    mov rdx, rcx                        // a
    mov rcx, r8                         // stride
    mov r8, r9                          // x
    mov r9, [rbp + 16]                  // y
    test rax, rax
    jz 0f
    cmp rax, 1
    je 1f
    cmp rax, 2
    je 2f
    call rk_gemv_q6_k_x64
    jmp 7f
0:  call rk_gemv_q8_0_x64
    jmp 7f
1:  call rk_gemv_q4_0_x64
    jmp 7f
2:  call rk_gemv_q4_k_x64
7:  xor eax, eax
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

// macOS-only stubs
FUNC rt_amx_available
    xor eax, eax
    ret

FUNC rt_amx_sgemm
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_mps_available
    xor eax, eax
    ret

FUNC rt_mps_matmul
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_mps_softmax
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_metal_flash_attn
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_metal_simdgroup_gemm
    mov rax, -ENOTSUP_ERR
    ret
