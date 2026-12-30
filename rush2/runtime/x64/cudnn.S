// Direct cuDNN runtime bindings for x86-64.
// Assembles standalone for PE/Windows runtime (returns 0 / -ENOTSUP) and with -DRT_LINUX_DL
// for Linux x86-64 dynamic loading via dlopen/dlsym (RUSH_CUDNN_LIB / libcudnn.so.9).
#include "rt.inc"

#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define MAX_CUDNN_HANDLES 32

#ifndef RT_LINUX_DL

FUNC rt_cudnn_available
    xor eax, eax
    ret

FUNC rt_cudnn_version
    xor eax, eax
    ret

FUNC rt_cudnn_create
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_destroy
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_conv2d_forward
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_conv2d_bwd_data
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_conv2d_bwd_filter
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_softmax_forward
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_cudnn_activation_forward
    mov rax, -ENOTSUP_ERR
    ret

#else

#define RTLD_NOW_FLAG 2

TEXTS
Lcdn_env:           .asciz "RUSH_CUDNN_LIB"
Lcdn_paths:
    .asciz "libcudnn.so.9"
    .asciz "libcudnn.so.8"
    .asciz "libcudnn.so"
    .byte 0
Lcdn_sym_ver:       .asciz "cudnnGetVersion"
Lcdn_sym_create:    .asciz "cudnnCreate"
Lcdn_sym_destroy:   .asciz "cudnnDestroy"
Lcdn_sym_cr_ten:    .asciz "cudnnCreateTensorDescriptor"
Lcdn_sym_st_ten:    .asciz "cudnnSetTensor4dDescriptor"
Lcdn_sym_ds_ten:    .asciz "cudnnDestroyTensorDescriptor"
Lcdn_sym_cr_flt:    .asciz "cudnnCreateFilterDescriptor"
Lcdn_sym_st_flt:    .asciz "cudnnSetFilter4dDescriptor"
Lcdn_sym_ds_flt:    .asciz "cudnnDestroyFilterDescriptor"
Lcdn_sym_cr_cnv:    .asciz "cudnnCreateConvolutionDescriptor"
Lcdn_sym_st_cnv:    .asciz "cudnnSetConvolution2dDescriptor"
Lcdn_sym_mt_cnv:    .asciz "cudnnSetConvolutionMathType"
Lcdn_sym_ds_cnv:    .asciz "cudnnDestroyConvolutionDescriptor"
Lcdn_sym_fwd:       .asciz "cudnnConvolutionForward"
Lcdn_sym_bwdd:      .asciz "cudnnConvolutionBackwardData"
Lcdn_sym_bwdf:      .asciz "cudnnConvolutionBackwardFilter"
Lcdn_sym_sm_fwd:    .asciz "cudnnSoftmaxForward"
Lcdn_sym_cr_act:    .asciz "cudnnCreateActivationDescriptor"
Lcdn_sym_st_act:    .asciz "cudnnSetActivationDescriptor"
Lcdn_sym_ds_act:    .asciz "cudnnDestroyActivationDescriptor"
Lcdn_sym_act_fwd:   .asciz "cudnnActivationForward"

ZEROS Lcdn_lock, 8, 3
ZEROS Lcdn_tried, 8, 3
ZEROS Lcdn_ver_fn, 8, 3
ZEROS Lcdn_create_fn, 8, 3
ZEROS Lcdn_destroy_fn, 8, 3
ZEROS Lcdn_cr_ten_fn, 8, 3
ZEROS Lcdn_st_ten_fn, 8, 3
ZEROS Lcdn_ds_ten_fn, 8, 3
ZEROS Lcdn_cr_flt_fn, 8, 3
ZEROS Lcdn_st_flt_fn, 8, 3
ZEROS Lcdn_ds_flt_fn, 8, 3
ZEROS Lcdn_cr_cnv_fn, 8, 3
ZEROS Lcdn_st_cnv_fn, 8, 3
ZEROS Lcdn_mt_cnv_fn, 8, 3
ZEROS Lcdn_ds_cnv_fn, 8, 3
ZEROS Lcdn_fwd_fn, 8, 3
ZEROS Lcdn_bwdd_fn, 8, 3
ZEROS Lcdn_bwdf_fn, 8, 3
ZEROS Lcdn_sm_fwd_fn, 8, 3
ZEROS Lcdn_cr_act_fn, 8, 3
ZEROS Lcdn_st_act_fn, 8, 3
ZEROS Lcdn_ds_act_fn, 8, 3
ZEROS Lcdn_act_fwd_fn, 8, 3
ZEROS Lcdn_handles, MAX_CUDNN_HANDLES * 8, 3

.macro XCDN_LOAD sym, dst
    mov rdi, r12
    lea rsi, [rip + \sym]
    call dlsym@PLT
    mov [rip + \dst], rax
.endm

INNER rt__cdn_init
    ENTER_5
1:  mov eax, 1
    xchg dword ptr [rip + Lcdn_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  cmp qword ptr [rip + Lcdn_tried], 0
    jne 8f
    mov qword ptr [rip + Lcdn_tried], 1
    xor r12, r12
    lea rdi, [rip + Lcdn_env]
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
    lea r13, [rip + Lcdn_paths]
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
5:  XCDN_LOAD Lcdn_sym_ver, Lcdn_ver_fn
    XCDN_LOAD Lcdn_sym_create, Lcdn_create_fn
    XCDN_LOAD Lcdn_sym_destroy, Lcdn_destroy_fn
    XCDN_LOAD Lcdn_sym_cr_ten, Lcdn_cr_ten_fn
    XCDN_LOAD Lcdn_sym_st_ten, Lcdn_st_ten_fn
    XCDN_LOAD Lcdn_sym_ds_ten, Lcdn_ds_ten_fn
    XCDN_LOAD Lcdn_sym_cr_flt, Lcdn_cr_flt_fn
    XCDN_LOAD Lcdn_sym_st_flt, Lcdn_st_flt_fn
    XCDN_LOAD Lcdn_sym_ds_flt, Lcdn_ds_flt_fn
    XCDN_LOAD Lcdn_sym_cr_cnv, Lcdn_cr_cnv_fn
    XCDN_LOAD Lcdn_sym_st_cnv, Lcdn_st_cnv_fn
    XCDN_LOAD Lcdn_sym_mt_cnv, Lcdn_mt_cnv_fn
    XCDN_LOAD Lcdn_sym_ds_cnv, Lcdn_ds_cnv_fn
    XCDN_LOAD Lcdn_sym_fwd, Lcdn_fwd_fn
    XCDN_LOAD Lcdn_sym_bwdd, Lcdn_bwdd_fn
    XCDN_LOAD Lcdn_sym_bwdf, Lcdn_bwdf_fn
    XCDN_LOAD Lcdn_sym_sm_fwd, Lcdn_sm_fwd_fn
    XCDN_LOAD Lcdn_sym_cr_act, Lcdn_cr_act_fn
    XCDN_LOAD Lcdn_sym_st_act, Lcdn_st_act_fn
    XCDN_LOAD Lcdn_sym_ds_act, Lcdn_ds_act_fn
    XCDN_LOAD Lcdn_sym_act_fwd, Lcdn_act_fwd_fn
8:  mov dword ptr [rip + Lcdn_lock], 0
    xor eax, eax
    cmp qword ptr [rip + Lcdn_create_fn], 0
    setne al
    LEAVE_5
    ret

INNER rt__cdn_get
    lea rax, [rdi - 1]
    cmp rax, MAX_CUDNN_HANDLES
    jae 1f
    lea rcx, [rip + Lcdn_handles]
    mov rax, [rcx + rax * 8]
    ret
1:  xor eax, eax
    ret

FUNC rt_cudnn_available
    ENTER_5
    call rt__cdn_init
    LEAVE_5
    ret

FUNC rt_cudnn_version
    ENTER_5
    call rt__cdn_init
    test rax, rax
    jz 1f
    mov r12, [rip + Lcdn_ver_fn]
    test r12, r12
    jz 1f
    call r12
    jmp 2f
1:  xor eax, eax
2:  LEAVE_5
    ret

FUNC rt_cudnn_create
    ENTER_5 16
    call rt__cdn_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lcdn_create_fn]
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
    xchg dword ptr [rip + Lcdn_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r14, [rip + Lcdn_handles]
    xor ecx, ecx
3:  cmp ecx, MAX_CUDNN_HANDLES
    jae 4f
    cmp qword ptr [r14 + rcx * 8], 0
    je 5f
    inc ecx
    jmp 3b
4:  mov dword ptr [rip + Lcdn_lock], 0
    mov rax, -EMFILE_ERR
    jmp 9f
5:  mov [r14 + rcx * 8], r13
    mov dword ptr [rip + Lcdn_lock], 0
    lea rax, [rcx + 1]
    jmp 9f
6:  movsxd rax, eax
    neg rax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
9:  LEAVE_5 16
    ret

FUNC rt_cudnn_destroy
    ENTER_5
    lea r12, [rdi - 1]
    cmp r12, MAX_CUDNN_HANDLES
    jae 8f
1:  mov eax, 1
    xchg dword ptr [rip + Lcdn_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r13, [rip + Lcdn_handles]
    mov r14, [r13 + r12 * 8]
    mov qword ptr [r13 + r12 * 8], 0
    mov dword ptr [rip + Lcdn_lock], 0
    test r14, r14
    jz 7f
    mov r15, [rip + Lcdn_destroy_fn]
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

INNER rt__cdn_conv
    ENTER_5 128
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    mov r12, rsi                        // mode: 0=fwd, 1=bwd_data, 2=bwd_filter
    call rt__cdn_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__cdn_get
    test rax, rax
    jz 8f
    mov r13, rax                        // raw handle
    mov qword ptr [rsp + 64], 0         // xDesc
    mov qword ptr [rsp + 72], 0         // wDesc
    mov qword ptr [rsp + 80], 0         // yDesc
    mov qword ptr [rsp + 88], 0         // convDesc

    lea rdi, [rsp + 64]
    call qword ptr [rip + Lcdn_cr_ten_fn]
    test eax, eax
    jnz 6f
    lea rdi, [rsp + 80]
    call qword ptr [rip + Lcdn_cr_ten_fn]
    test eax, eax
    jnz 6f
    lea rdi, [rsp + 72]
    call qword ptr [rip + Lcdn_cr_flt_fn]
    test eax, eax
    jnz 6f
    lea rdi, [rsp + 88]
    call qword ptr [rip + Lcdn_cr_cnv_fn]
    test eax, eax
    jnz 6f

    mov rdi, [rsp + 64]
    mov esi, [rbx + 208]
    mov edx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov r9d, [rbx + 32]
    mov eax, [rbx + 40]
    mov [rsp + 0], rax
    call qword ptr [rip + Lcdn_st_ten_fn]
    test eax, eax
    jnz 6f

    mov rdi, [rsp + 80]
    mov esi, [rbx + 208]
    mov edx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 48]
    mov r9d, [rbx + 72]
    mov eax, [rbx + 80]
    mov [rsp + 0], rax
    call qword ptr [rip + Lcdn_st_ten_fn]
    test eax, eax
    jnz 6f

    mov rdi, [rsp + 72]
    mov esi, [rbx + 8]
    mov edx, [rbx + 208]
    mov ecx, [rbx + 48]
    mov r8d, [rbx + 24]
    mov r9d, [rbx + 56]
    mov eax, [rbx + 64]
    mov [rsp + 0], rax
    call qword ptr [rip + Lcdn_st_flt_fn]
    test eax, eax
    jnz 6f

    mov rdi, [rsp + 88]
    mov esi, [rbx + 88]
    mov edx, [rbx + 96]
    mov ecx, [rbx + 104]
    mov r8d, [rbx + 112]
    mov r9d, [rbx + 120]
    mov eax, [rbx + 128]
    mov [rsp + 0], rax
    mov qword ptr [rsp + 8], 1
    mov eax, [rbx + 8]
    mov [rsp + 16], rax
    call qword ptr [rip + Lcdn_st_cnv_fn]
    test eax, eax
    jnz 6f

    cmp qword ptr [rip + Lcdn_mt_cnv_fn], 0
    je 1f
    mov rdi, [rsp + 88]
    mov esi, [rbx + 144]
    call qword ptr [rip + Lcdn_mt_cnv_fn]
1:
    mov rdi, r13
    mov rsi, [rbx + 160]
    cmp r12, 1
    je 2f
    cmp r12, 2
    je 3f
    mov rdx, [rsp + 64]
    mov rcx, [rbx + 176]
    mov r8, [rsp + 72]
    mov r9, [rbx + 184]
    mov r10, [rsp + 88]
    mov [rsp + 0], r10
    mov eax, [rbx + 136]
    mov [rsp + 8], rax
    mov rax, [rbx + 200]
    mov [rsp + 16], rax
    mov rax, [rbx + 152]
    mov [rsp + 24], rax
    mov rax, [rbx + 168]
    mov [rsp + 32], rax
    mov r10, [rsp + 80]
    mov [rsp + 40], r10
    mov rax, [rbx + 192]
    mov [rsp + 48], rax
    call qword ptr [rip + Lcdn_fwd_fn]
    jmp 4f
2:  mov rdx, [rsp + 72]
    mov rcx, [rbx + 184]
    mov r8, [rsp + 80]
    mov r9, [rbx + 192]
    mov r10, [rsp + 88]
    mov [rsp + 0], r10
    mov eax, [rbx + 136]
    mov [rsp + 8], rax
    mov rax, [rbx + 200]
    mov [rsp + 16], rax
    mov rax, [rbx + 152]
    mov [rsp + 24], rax
    mov rax, [rbx + 168]
    mov [rsp + 32], rax
    mov r10, [rsp + 64]
    mov [rsp + 40], r10
    mov rax, [rbx + 176]
    mov [rsp + 48], rax
    call qword ptr [rip + Lcdn_bwdd_fn]
    jmp 4f
3:  mov rdx, [rsp + 64]
    mov rcx, [rbx + 176]
    mov r8, [rsp + 80]
    mov r9, [rbx + 192]
    mov r10, [rsp + 88]
    mov [rsp + 0], r10
    mov eax, [rbx + 136]
    mov [rsp + 8], rax
    mov rax, [rbx + 200]
    mov [rsp + 16], rax
    mov rax, [rbx + 152]
    mov [rsp + 24], rax
    mov rax, [rbx + 168]
    mov [rsp + 32], rax
    mov r10, [rsp + 72]
    mov [rsp + 40], r10
    mov rax, [rbx + 184]
    mov [rsp + 48], rax
    call qword ptr [rip + Lcdn_bwdf_fn]
4:  movsxd r14, eax
    jmp 5f
6:  movsxd r14, eax
5:  mov rdi, [rsp + 64]
    test rdi, rdi
    jz 51f
    call qword ptr [rip + Lcdn_ds_ten_fn]
51: mov rdi, [rsp + 80]
    test rdi, rdi
    jz 52f
    call qword ptr [rip + Lcdn_ds_ten_fn]
52: mov rdi, [rsp + 72]
    test rdi, rdi
    jz 53f
    call qword ptr [rip + Lcdn_ds_flt_fn]
53: mov rdi, [rsp + 88]
    test rdi, rdi
    jz 54f
    call qword ptr [rip + Lcdn_ds_cnv_fn]
54: mov rax, r14
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 128
    ret

FUNC rt_cudnn_conv2d_forward
    xor esi, esi
    jmp rt__cdn_conv

FUNC rt_cudnn_conv2d_bwd_data
    mov esi, 1
    jmp rt__cdn_conv

FUNC rt_cudnn_conv2d_bwd_filter
    mov esi, 2
    jmp rt__cdn_conv

FUNC rt_cudnn_softmax_forward
    ENTER_5 48
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__cdn_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__cdn_get
    test rax, rax
    jz 8f
    mov r12, rax
    mov qword ptr [rsp + 32], 0
    lea rdi, [rsp + 32]
    call qword ptr [rip + Lcdn_cr_ten_fn]
    test eax, eax
    jnz 6f
    mov rdi, [rsp + 32]
    mov esi, [rbx + 104]
    mov edx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov r9d, [rbx + 32]
    mov eax, [rbx + 40]
    mov [rsp + 0], rax
    call qword ptr [rip + Lcdn_st_ten_fn]
    test eax, eax
    jnz 6f
    mov rdi, r12
    mov esi, [rbx + 48]
    mov edx, [rbx + 56]
    mov rcx, [rbx + 72]
    mov r8, [rsp + 32]
    mov r9, [rbx + 88]
    mov rax, [rbx + 80]
    mov [rsp + 0], rax
    mov rax, [rsp + 32]
    mov [rsp + 8], rax
    mov rax, [rbx + 96]
    mov [rsp + 16], rax
    call qword ptr [rip + Lcdn_sm_fwd_fn]
6:  movsxd r13, eax
    mov rdi, [rsp + 32]
    test rdi, rdi
    jz 1f
    call qword ptr [rip + Lcdn_ds_ten_fn]
1:  mov rax, r13
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 48
    ret

FUNC rt_cudnn_activation_forward
    ENTER_5 48
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__cdn_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__cdn_get
    test rax, rax
    jz 8f
    mov r12, rax
    mov qword ptr [rsp + 32], 0
    mov qword ptr [rsp + 40], 0
    lea rdi, [rsp + 32]
    call qword ptr [rip + Lcdn_cr_ten_fn]
    test eax, eax
    jnz 6f
    lea rdi, [rsp + 40]
    call qword ptr [rip + Lcdn_cr_act_fn]
    test eax, eax
    jnz 6f
    mov rdi, [rsp + 32]
    mov esi, [rbx + 104]
    mov edx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov r9d, [rbx + 32]
    mov eax, [rbx + 40]
    mov [rsp + 0], rax
    call qword ptr [rip + Lcdn_st_ten_fn]
    test eax, eax
    jnz 6f
    mov rdi, [rsp + 40]
    mov esi, [rbx + 48]
    xor edx, edx
    movsd xmm0, [rbx + 64]
    call qword ptr [rip + Lcdn_st_act_fn]
    test eax, eax
    jnz 6f
    mov rdi, r12
    mov rsi, [rsp + 40]
    mov rdx, [rbx + 72]
    mov rcx, [rsp + 32]
    mov r8, [rbx + 88]
    mov r9, [rbx + 80]
    mov rax, [rsp + 32]
    mov [rsp + 0], rax
    mov rax, [rbx + 96]
    mov [rsp + 8], rax
    call qword ptr [rip + Lcdn_act_fwd_fn]
6:  movsxd r13, eax
    mov rdi, [rsp + 32]
    test rdi, rdi
    jz 1f
    call qword ptr [rip + Lcdn_ds_ten_fn]
1:  mov rdi, [rsp + 40]
    test rdi, rdi
    jz 2f
    call qword ptr [rip + Lcdn_ds_act_fn]
2:  mov rax, r13
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 48
    ret

#endif
