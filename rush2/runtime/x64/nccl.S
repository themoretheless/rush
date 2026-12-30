// Direct NCCL multi-GPU collective runtime bindings for x86-64.
// Assembles standalone for PE/Windows runtime (returns 0 / -ENOTSUP) and with -DRT_LINUX_DL
// for Linux x86-64 dynamic loading via dlopen/dlsym (RUSH_NCCL_LIB / libnccl.so.2).
#include "rt.inc"

#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define MAX_NCCL_COMMS 64

#ifndef RT_LINUX_DL

FUNC rt_nccl_available
    xor eax, eax
    ret

FUNC rt_nccl_version
    xor eax, eax
    ret

FUNC rt_nccl_unique_id
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_comm_init_rank
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_comm_init_all
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_comm_destroy
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_group_start
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_group_end
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_all_reduce
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_broadcast
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_all_gather
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_reduce_scatter
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_send
    mov rax, -ENOTSUP_ERR
    ret

FUNC rt_nccl_recv
    mov rax, -ENOTSUP_ERR
    ret

#else

#define RTLD_NOW_FLAG 2

TEXTS
Lncl_env:           .asciz "RUSH_NCCL_LIB"
Lncl_paths:
    .asciz "libnccl.so.2"
    .asciz "libnccl.so"
    .byte 0
Lncl_sym_ver:       .asciz "ncclGetVersion"
Lncl_sym_uid:       .asciz "ncclGetUniqueId"
Lncl_sym_init_r:    .asciz "ncclCommInitRank"
Lncl_sym_init_a:    .asciz "ncclCommInitAll"
Lncl_sym_destroy:   .asciz "ncclCommDestroy"
Lncl_sym_gstart:    .asciz "ncclGroupStart"
Lncl_sym_gend:      .asciz "ncclGroupEnd"
Lncl_sym_ar:        .asciz "ncclAllReduce"
Lncl_sym_bcast:     .asciz "ncclBroadcast"
Lncl_sym_ag:        .asciz "ncclAllGather"
Lncl_sym_rs:        .asciz "ncclReduceScatter"
Lncl_sym_send:      .asciz "ncclSend"
Lncl_sym_recv:      .asciz "ncclRecv"

ZEROS Lncl_lock, 8, 3
ZEROS Lncl_tried, 8, 3
ZEROS Lncl_ver_fn, 8, 3
ZEROS Lncl_uid_fn, 8, 3
ZEROS Lncl_init_r_fn, 8, 3
ZEROS Lncl_init_a_fn, 8, 3
ZEROS Lncl_destroy_fn, 8, 3
ZEROS Lncl_gstart_fn, 8, 3
ZEROS Lncl_gend_fn, 8, 3
ZEROS Lncl_ar_fn, 8, 3
ZEROS Lncl_bcast_fn, 8, 3
ZEROS Lncl_ag_fn, 8, 3
ZEROS Lncl_rs_fn, 8, 3
ZEROS Lncl_send_fn, 8, 3
ZEROS Lncl_recv_fn, 8, 3
ZEROS Lncl_comms, MAX_NCCL_COMMS * 8, 3

.macro XNCL_LOAD sym, dst
    mov rdi, r12
    lea rsi, [rip + \sym]
    call dlsym@PLT
    mov [rip + \dst], rax
.endm

INNER rt__ncl_init
    ENTER_5
1:  mov eax, 1
    xchg dword ptr [rip + Lncl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  cmp qword ptr [rip + Lncl_tried], 0
    jne 8f
    mov qword ptr [rip + Lncl_tried], 1
    xor r12, r12
    lea rdi, [rip + Lncl_env]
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
    lea r13, [rip + Lncl_paths]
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
5:  XNCL_LOAD Lncl_sym_ver, Lncl_ver_fn
    XNCL_LOAD Lncl_sym_uid, Lncl_uid_fn
    XNCL_LOAD Lncl_sym_init_r, Lncl_init_r_fn
    XNCL_LOAD Lncl_sym_init_a, Lncl_init_a_fn
    XNCL_LOAD Lncl_sym_destroy, Lncl_destroy_fn
    XNCL_LOAD Lncl_sym_gstart, Lncl_gstart_fn
    XNCL_LOAD Lncl_sym_gend, Lncl_gend_fn
    XNCL_LOAD Lncl_sym_ar, Lncl_ar_fn
    XNCL_LOAD Lncl_sym_bcast, Lncl_bcast_fn
    XNCL_LOAD Lncl_sym_ag, Lncl_ag_fn
    XNCL_LOAD Lncl_sym_rs, Lncl_rs_fn
    XNCL_LOAD Lncl_sym_send, Lncl_send_fn
    XNCL_LOAD Lncl_sym_recv, Lncl_recv_fn
8:  mov dword ptr [rip + Lncl_lock], 0
    xor eax, eax
    cmp qword ptr [rip + Lncl_ar_fn], 0
    setne al
    LEAVE_5
    ret

INNER rt__ncl_store
    ENTER_5
    mov r12, rdi
1:  mov eax, 1
    xchg dword ptr [rip + Lncl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r13, [rip + Lncl_comms]
    xor ecx, ecx
3:  cmp ecx, MAX_NCCL_COMMS
    jae 4f
    cmp qword ptr [r13 + rcx * 8], 0
    je 5f
    inc ecx
    jmp 3b
4:  mov dword ptr [rip + Lncl_lock], 0
    mov rax, -EMFILE_ERR
    jmp 9f
5:  mov [r13 + rcx * 8], r12
    mov dword ptr [rip + Lncl_lock], 0
    lea rax, [rcx + 1]
9:  LEAVE_5
    ret

INNER rt__ncl_get
    lea rax, [rdi - 1]
    cmp rax, MAX_NCCL_COMMS
    jae 1f
    lea rcx, [rip + Lncl_comms]
    mov rax, [rcx + rax * 8]
    ret
1:  xor eax, eax
    ret

FUNC rt_nccl_available
    ENTER_5
    call rt__ncl_init
    LEAVE_5
    ret

FUNC rt_nccl_version
    ENTER_5 16
    call rt__ncl_init
    test rax, rax
    jz 1f
    mov r12, [rip + Lncl_ver_fn]
    test r12, r12
    jz 1f
    mov dword ptr [rsp], 0
    mov rdi, rsp
    call r12
    test eax, eax
    jnz 1f
    movsxd rax, dword ptr [rsp]
    jmp 2f
1:  xor eax, eax
2:  LEAVE_5 16
    ret

FUNC rt_nccl_unique_id
    ENTER_5
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lncl_uid_fn]
    test r12, r12
    jz 7f
    mov rdi, rbx
    call r12
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_comm_init_rank
    ENTER_5 144
    mov r12, rdi                        // nranks
    mov r13, rsi                        // uid_128 ptr
    mov r14, rdx                        // rank
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov r15, [rip + Lncl_init_r_fn]
    test r15, r15
    jz 7f
    // SysV x64: 128-byte ncclUniqueId is passed by value on stack (MEMORY class)
    mov qword ptr [rsp + 128], 0
    mov rdi, rsp
    mov rsi, r13
    mov edx, 128
    call memcpy@PLT
    lea rdi, [rsp + 128]
    mov esi, r12d
    mov edx, r14d
    call r15
    test eax, eax
    jnz 6f
    mov rdi, [rsp + 128]
    call rt__ncl_store
    jmp 9f
6:  movsxd rax, eax
    neg rax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
9:  LEAVE_5 144
    ret

FUNC rt_nccl_comm_init_all
    ENTER_5 16
    mov r12, rdi                        // ndev
    mov r13, rsi                        // devs
    mov r14, rdx                        // out_handles
    cmp r12, 1
    jl 8f
    cmp r12, MAX_NCCL_COMMS
    ja 8f
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov r15, [rip + Lncl_init_a_fn]
    test r15, r15
    jz 7f
    lea rdi, [r12 * 8]
    call malloc@PLT
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rdi, rbx
    mov esi, r12d
    mov rdx, r13
    call r15
    test eax, eax
    jnz 6f
    xor r15, r15
1:  cmp r15, r12
    jae 2f
    mov rdi, [rbx + r15 * 8]
    call rt__ncl_store
    mov [r14 + r15 * 8], rax
    inc r15
    jmp 1b
2:  mov rdi, rbx
    call free@PLT
    xor eax, eax
    jmp 9f
6:  movsxd r15, eax
    mov rdi, rbx
    call free@PLT
    mov rax, r15
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 16
    ret

FUNC rt_nccl_comm_destroy
    ENTER_5
    lea r12, [rdi - 1]
    cmp r12, MAX_NCCL_COMMS
    jae 8f
1:  mov eax, 1
    xchg dword ptr [rip + Lncl_lock], eax
    test eax, eax
    jz 2f
    pause
    jmp 1b
2:  lea r13, [rip + Lncl_comms]
    mov r14, [r13 + r12 * 8]
    mov qword ptr [r13 + r12 * 8], 0
    mov dword ptr [rip + Lncl_lock], 0
    test r14, r14
    jz 7f
    mov r15, [rip + Lncl_destroy_fn]
    test r15, r15
    jz 7f
    mov rdi, r14
    call r15
    movsxd rax, eax
    jmp 9f
7:  xor eax, eax
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_group_start
    ENTER_5
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lncl_gstart_fn]
    test r12, r12
    jz 7f
    call r12
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_group_end
    ENTER_5
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov r12, [rip + Lncl_gend_fn]
    test r12, r12
    jz 7f
    call r12
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_all_reduce
    ENTER_5 16
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r9, rax
    mov rdi, [rbx + 32]
    mov rsi, [rbx + 40]
    mov rdx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov rax, [rbx + 48]
    mov [rsp + 0], rax
    call qword ptr [rip + Lncl_ar_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 16
    ret

FUNC rt_nccl_broadcast
    ENTER_5 16
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r9, rax
    mov rdi, [rbx + 32]
    mov rsi, [rbx + 40]
    mov rdx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov rax, [rbx + 48]
    mov [rsp + 0], rax
    call qword ptr [rip + Lncl_bcast_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 16
    ret

FUNC rt_nccl_all_gather
    ENTER_5
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r8, rax
    mov rdi, [rbx + 32]
    mov rsi, [rbx + 40]
    mov rdx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r9, [rbx + 48]
    call qword ptr [rip + Lncl_ag_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_reduce_scatter
    ENTER_5 16
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r9, rax
    mov rdi, [rbx + 32]
    mov rsi, [rbx + 40]
    mov rdx, [rbx + 8]
    mov ecx, [rbx + 16]
    mov r8d, [rbx + 24]
    mov rax, [rbx + 48]
    mov [rsp + 0], rax
    call qword ptr [rip + Lncl_rs_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5 16
    ret

FUNC rt_nccl_send
    ENTER_5
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r8, rax
    mov rdi, [rbx + 32]
    mov rsi, [rbx + 8]
    mov edx, [rbx + 16]
    mov ecx, [rbx + 24]
    mov r9, [rbx + 48]
    call qword ptr [rip + Lncl_send_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

FUNC rt_nccl_recv
    ENTER_5
    test rdi, rdi
    jz 8f
    mov rbx, rdi
    call rt__ncl_init
    test rax, rax
    jz 7f
    mov rdi, [rbx + 0]
    call rt__ncl_get
    test rax, rax
    jz 8f
    mov r8, rax
    mov rdi, [rbx + 40]
    mov rsi, [rbx + 8]
    mov edx, [rbx + 16]
    mov ecx, [rbx + 24]
    mov r9, [rbx + 48]
    call qword ptr [rip + Lncl_recv_fn]
    movsxd rax, eax
    jmp 9f
7:  mov rax, -ENOTSUP_ERR
    jmp 9f
8:  mov rax, -EINVAL_ERR
9:  LEAVE_5
    ret

#endif
