// Direct cuBLAS runtime bindings for x86-64.
// Assembles standalone for PE/Windows runtime (returns 0 / -ENOTSUP) and with -DRT_LINUX_DL
// for Linux x86-64 dynamic loading via dlopen/dlsym (RUSH_CUBLAS_LIB / libcublas.so.12).
#include "rt.inc"

#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define MAX_CUBLAS_HANDLES 32

#ifndef RT_LINUX_DL

FUNC rt_cublas_available
    xor eax, eax
    ret

FUNC rt_cublas_create
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cublas_destroy
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cublas_set_math_mode
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cublas_gemm_ex
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cublas_gemm_strided_batched_ex
    mov rax, -ENOTSUP_ERR
    ret

#else

#define RTLD_NOW_FLAG 2

TEXTS
Lcbl_env:           .asciz "RUSH_CUBLAS_LIB"
Lcbl_paths:
    .asciz "libcublas.so.12"
    .asciz "libcublas.so.11"
    .asciz "libcublas.so"
    .byte 0
Lcbl_sym_create:    .asciz "cublasCreate_v2"
Lcbl_sym_destroy:   .asciz "cublasDestroy_v2"
Lcbl_sym_math:      .asciz "cublasSetMathMode"
Lcbl_sym_gemm:      .asciz "cublasGemmEx"
Lcbl_sym_batched:   .asciz "cublasGemmStridedBatchedEx"

ZEROS Lcbl_lock, 8, 3
ZEROS Lcbl_tried, 8, 3
ZEROS Lcbl_create_fn, 8, 3
ZEROS Lcbl_destroy_fn, 8, 3
ZEROS Lcbl_math_fn, 8, 3
ZEROS Lcbl_gemm_fn, 8, 3
ZEROS Lcbl_batched_fn, 8, 3
ZEROS Lcbl_handles, MAX_CUBLAS_HANDLES * 8, 3

INNER rt__cbl_init
    ENTER_5
1:  mov eax, 1
    xchg dword ptr [rip + Lcbl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  cmp qword ptr [rip + Lcbl_tried], 0
    jne 8f
    mov qword ptr [rip + Lcbl_tried], 1
    xor r12, r12
    lea rdi, [rip + Lcbl_env]
    call getenv@PLT
    test rax, rax
    jz 3f
    cmp byte ptr [rax], 0
    je 3f
    mov rdi, rax
    mov esi, RTLD_NOW_FLAG
    call dlopen@PLT
    mov r12, rax
3:  test r12, r12
    jnz 5f
    lea r13, [rip + Lcbl_paths]
4:  cmp byte ptr [r13], 0
    je 8f
    mov rdi, r13
    mov esi, RTLD_NOW_FLAG
    call dlopen@PLT
    mov r12, rax
    test r12, r12
    jnz 5f
    mov rdi, r13
    call strlen@PLT
    lea r13, [r13 + rax + 1]
    jmp 4b
5:  mov rdi, r12
    lea rsi, [rip + Lcbl_sym_create]
    call dlsym@PLT
    mov [rip + Lcbl_create_fn], rax
    mov rdi, r12
    lea rsi, [rip + Lcbl_sym_destroy]
    call dlsym@PLT
    mov [rip + Lcbl_destroy_fn], rax
    mov rdi, r12
    lea rsi, [rip + Lcbl_sym_math]
    call dlsym@PLT
    mov [rip + Lcbl_math_fn], rax
    mov rdi, r12
    lea rsi, [rip + Lcbl_sym_gemm]
    call dlsym@PLT
    mov [rip + Lcbl_gemm_fn], rax
    mov rdi, r12
    lea rsi, [rip + Lcbl_sym_batched]
    call dlsym@PLT
    mov [rip + Lcbl_batched_fn], rax
8:  mov dword ptr [rip + Lcbl_lock], 0
    xor eax, eax
    cmp qword ptr [rip + Lcbl_gemm_fn], 0
    setne al
    LEAVE_5
    ret

INNER rt__cbl_get
    lea rax, [rdi - 1]
    cmp rax, MAX_CUBLAS_HANDLES
    jae 1f
    lea rcx, [rip + Lcbl_handles]
    mov rax, [rcx + rax * 8]
    ret
1:  xor eax, eax
    ret

FUNC rt_cublas_available
    ENTER_5
    call rt__cbl_init
    LEAVE_5
    ret

FUNC rt_cublas_create
    ENTER_5 16
    call rt__cbl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lcbl_create_fn]
    test r12, r12
    jz 7f
    mov qword ptr [rsp], 0
    mov rdi, rsp
    call r12
    test eax, eax
    jnz 6f
    mov r13, [rsp]
    test r13, r13
    jz 7f
1:  mov eax, 1
    xchg dword ptr [rip + Lcbl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r14, [rip + Lcbl_handles]
    xor ecx, ecx
3:  cmp ecx, MAX_CUBLAS_HANDLES
    jae 4f
    cmp qword ptr [r14 + rcx * 8], 0
    je 5f
    inc ecx
    jmp 3b
4:  mov dword ptr [rip + Lcbl_lock], 0
    mov rax, -EMFILE_ERR
    jmp 9f
5:  mov [r14 + rcx * 8], r13
    mov dword ptr [rip + Lcbl_lock], 0
    lea rax, [rcx + 1]
    jmp 9f
6:  movsxd rax, eax
    neg rax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
9:  LEAVE_5 16
    ret

FUNC rt_cublas_destroy
    ENTER_5
    lea r12, [rdi - 1]
    cmp r12, MAX_CUBLAS_HANDLES
    jae 8f
1:  mov eax, 1
    xchg dword ptr [rip + Lcbl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r13, [rip + Lcbl_handles]
    mov r14, [r13 + r12 * 8]
    mov qword ptr [r13 + r12 * 8], 0
    mov dword ptr [rip + Lcbl_lock], 0
    test r14, r14
    jz 7f
    mov r15, [rip + Lcbl_destroy_fn]
    test r15, r15
    jz 7f
    mov rdi, r14
    call r15
    movsxd rax, eax
    neg rax
    jmp 9f
7:  xor eax, eax
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_cublas_set_math_mode
    ENTER_5
    mov r12, rsi
    call rt__cbl_get
    test rax, rax
    jz 8f
    mov r13, [rip + Lcbl_math_fn]
    test r13, r13
    jz 7f
    mov rdi, rax
    mov esi, r12d
    call r13
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_cublas_gemm_ex
    ENTER_5 112
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__cbl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lcbl_gemm_fn]
    test r12, r12
    jz 7f
    mov rdi, [rbx + 0]
    call rt__cbl_get
    test rax, rax
    jz 8f
    // SysV x64: rdi=h, esi=ta, edx=tb, ecx=m, r8d=n, r9d=k, stack: 13 args
    mov rdi, rax
    mov esi, [rbx + 8]
    mov edx, [rbx + 16]
    mov ecx, [rbx + 24]
    mov r8d, [rbx + 32]
    mov r9d, [rbx + 40]
    mov rax, [rbx + 120]                // alpha
    mov [rsp + 0], rax
    mov rax, [rbx + 136]                // A
    mov [rsp + 8], rax
    mov eax, [rbx + 48]                 // Atype
    mov [rsp + 16], rax
    mov eax, [rbx + 72]                 // lda
    mov [rsp + 24], rax
    mov rax, [rbx + 144]                // B
    mov [rsp + 32], rax
    mov eax, [rbx + 56]                 // Btype
    mov [rsp + 40], rax
    mov eax, [rbx + 80]                 // ldb
    mov [rsp + 48], rax
    mov rax, [rbx + 128]                // beta
    mov [rsp + 56], rax
    mov rax, [rbx + 152]                // C
    mov [rsp + 64], rax
    mov eax, [rbx + 64]                 // Ctype
    mov [rsp + 72], rax
    mov eax, [rbx + 88]                 // ldc
    mov [rsp + 80], rax
    mov eax, [rbx + 96]                 // computeType
    mov [rsp + 88], rax
    mov eax, [rbx + 104]                // algo
    mov [rsp + 96], rax
    call r12
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 112
    ret

FUNC rt_cublas_gemm_strided_batched_ex
    ENTER_5 144
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__cbl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lcbl_batched_fn]
    test r12, r12
    jz 7f
    mov rdi, [rbx + 0]
    call rt__cbl_get
    test rax, rax
    jz 8f
    mov rdi, rax
    mov esi, [rbx + 8]
    mov edx, [rbx + 16]
    mov ecx, [rbx + 24]
    mov r8d, [rbx + 32]
    mov r9d, [rbx + 40]
    mov rax, [rbx + 144]                // alpha
    mov [rsp + 0], rax
    mov rax, [rbx + 160]                // A
    mov [rsp + 8], rax
    mov eax, [rbx + 48]                 // Atype
    mov [rsp + 16], rax
    mov eax, [rbx + 72]                 // lda
    mov [rsp + 24], rax
    mov rax, [rbx + 96]                 // strideA
    mov [rsp + 32], rax
    mov rax, [rbx + 168]                // B
    mov [rsp + 40], rax
    mov eax, [rbx + 56]                 // Btype
    mov [rsp + 48], rax
    mov eax, [rbx + 80]                 // ldb
    mov [rsp + 56], rax
    mov rax, [rbx + 104]                // strideB
    mov [rsp + 64], rax
    mov rax, [rbx + 152]                // beta
    mov [rsp + 72], rax
    mov rax, [rbx + 176]                // C
    mov [rsp + 80], rax
    mov eax, [rbx + 64]                 // Ctype
    mov [rsp + 88], rax
    mov eax, [rbx + 88]                 // ldc
    mov [rsp + 96], rax
    mov rax, [rbx + 112]                // strideC
    mov [rsp + 104], rax
    mov eax, [rbx + 120]                // batchCount
    mov [rsp + 112], rax
    mov eax, [rbx + 128]                // computeType
    mov [rsp + 120], rax
    mov eax, [rbx + 136]                // algo
    mov [rsp + 128], rax
    call r12
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 144
    ret

#endif
