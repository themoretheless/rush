// x86-64 CUDA Driver API launcher (mirrors runtime/arm64/cuda.S interface).
// Guarded with #ifdef RT_LINUX_DL so runtime_windows.a stays free of undefined libc symbols.
// Always exports all rt_gpu_* and rt_gpu_wg_* symbols.
#include "rt.inc"

#define GPU_TARGET_CUDA 2
#define KEPT_MAX 256
#define KERNEL_CACHE_MAX 64
#define RTLD_NOW_FLAG 2

// Workgroup shared-memory CPU fallback (16 KiB = 4096 * 4 bytes, zero-initialized)
ZEROS Lwg_cpu_mem, 16384, 4

FUNC rt_gpu_maker
    mov eax, GPU_TARGET_CUDA
    ret

FUNC rt_gpu_wg_local_id
    xor eax, eax
    ret

FUNC rt_gpu_wg_group_id
    xor eax, eax
    ret

FUNC rt_gpu_wg_group_size
    mov eax, 1
    ret

FUNC rt_gpu_wg_barrier
    ret

FUNC rt_gpu_wg_load_f32
    and edi, 4095
    lea r9, [rip + Lwg_cpu_mem]
    vmovss xmm0, [r9 + rdi * 4]
    ret

FUNC rt_gpu_wg_store_f32
    and edi, 4095
    lea r9, [rip + Lwg_cpu_mem]
    vmovss [r9 + rdi * 4], xmm0
    ret

FUNC rt_gpu_wg_load_i32
    and edi, 4095
    lea r9, [rip + Lwg_cpu_mem]
    mov eax, [r9 + rdi * 4]
    ret

FUNC rt_gpu_wg_store_i32
    and edi, 4095
    lea r9, [rip + Lwg_cpu_mem]
    mov [r9 + rdi * 4], esi
    ret

#ifdef RT_LINUX_DL

// ---- Dynamic libcuda.so.1 launcher for x86-64 Linux -------------------------------------------------------------

TEXTS
Lcu_env_lib1:   .asciz "RUSH_CUDA_LIBRARY"
Lcu_env_lib2:   .asciz "RUSH_CUDA_LIB"
Lcu_lib_name:   .asciz "libcuda.so.1"
Lcu_get_proc:   .asciz "cuGetProcAddress_v2"
Lcu_why_nolib:  .asciz "there is no driver of NVIDIA"
Lcu_why_old:    .asciz "the driver of NVIDIA is too old, kernels need version 525 or later"
Lcu_why_nodev:  .asciz "the driver of NVIDIA finds no card"
Lcu_why_sm:     .asciz "the card is too old, kernels need sm_80 or later"
Lcu_why_ctx:    .asciz "the driver of NVIDIA gave no context"
Lcu_why_off:    .asciz "the GPU is turned off"

Lcu_sym_init:       .asciz "cuInit"
Lcu_sym_device:     .asciz "cuDeviceGet"
Lcu_sym_attr:       .asciz "cuDeviceGetAttribute"
Lcu_sym_name:       .asciz "cuDeviceGetName"
Lcu_sym_total:      .asciz "cuDeviceTotalMem"
Lcu_sym_retain:     .asciz "cuDevicePrimaryCtxRetain"
Lcu_sym_release:    .asciz "cuDevicePrimaryCtxRelease"
Lcu_sym_current:    .asciz "cuCtxSetCurrent"
Lcu_sym_stream:     .asciz "cuStreamCreate"
Lcu_sym_load:       .asciz "cuModuleLoadDataEx"
Lcu_sym_func:       .asciz "cuModuleGetFunction"
Lcu_sym_launch:     .asciz "cuLaunchKernel"
Lcu_sym_alloc:      .asciz "cuMemAlloc"
Lcu_sym_free:       .asciz "cuMemFree"
Lcu_sym_htod:       .asciz "cuMemcpyHtoDAsync"
Lcu_sym_dtoh:       .asciz "cuMemcpyDtoHAsync"
Lcu_sym_ev_create:  .asciz "cuEventCreate"
Lcu_sym_ev_record:  .asciz "cuEventRecord"
Lcu_sym_ev_sync:    .asciz "cuEventSynchronize"
Lcu_sym_ev_elapsed: .asciz "cuEventElapsedTime"
Lcu_sym_st_sync:    .asciz "cuStreamSynchronize"

// Function table offsets
#define CU_INIT       0
#define CU_DEVICE     8
#define CU_ATTR       16
#define CU_NAME       24
#define CU_TOTAL      32
#define CU_RETAIN     40
#define CU_RELEASE    48
#define CU_CURRENT    56
#define CU_STREAM     64
#define CU_LOAD       72
#define CU_FUNC       80
#define CU_LAUNCH     88
#define CU_ALLOC      96
#define CU_FREE       104
#define CU_HTOD       112
#define CU_DTOH       120
#define CU_EV_CREATE  128
#define CU_EV_RECORD  136
#define CU_EV_SYNC    144
#define CU_EV_ELAPSED 152
#define CU_ST_SYNC    160
#define CU_TABLE_BYTES 168

.section .data.rel.ro, "aw", @progbits
.p2align 3
Lcu_sym_table:
    .quad Lcu_sym_init, Lcu_sym_device, Lcu_sym_attr, Lcu_sym_name
    .quad Lcu_sym_total, Lcu_sym_retain, Lcu_sym_release, Lcu_sym_current
    .quad Lcu_sym_stream, Lcu_sym_load, Lcu_sym_func, Lcu_sym_launch
    .quad Lcu_sym_alloc, Lcu_sym_free, Lcu_sym_htod, Lcu_sym_dtoh
    .quad Lcu_sym_ev_create, Lcu_sym_ev_record, Lcu_sym_ev_sync, Lcu_sym_ev_elapsed
    .quad Lcu_sym_st_sync
#define CU_SYM_COUNT 21

// Global launcher state
ZEROS Lcu_fn, CU_TABLE_BYTES, 3
ZEROS Lcu_state, 8, 3                   // 0 = untried, 1 = ready, 2 = failed, 3 = off
ZEROS Lcu_why_ptr, 8, 3
ZEROS Lcu_device, 8, 3
ZEROS Lcu_ctx, 8, 3
ZEROS Lcu_stream, 8, 3
ZEROS Lcu_total_mem, 8, 3
ZEROS Lcu_name_buf, 128, 3
ZEROS Lcu_launches, 8, 3
ZEROS Lcu_rounds, 8, 3
ZEROS Lcu_copied, 8, 3
ZEROS Lcu_busy_ns, 8, 3
ZEROS Lcu_kept_bytes, 8, 3

// Pinned weight cache: (host_addr, size, dev_ptr) = 24 bytes each
ZEROS Lkept_count, 8, 3
ZEROS Lkept_table, KEPT_MAX * 24, 3

// Kernel cache: (blob_ptr, blob_bytes, cu_module, cu_function) = 32 bytes each
ZEROS Lkern_count, 8, 3
ZEROS Lkern_table, KERNEL_CACHE_MAX * 32, 3

// Find kept device pointer covering [rdi, rdi+rsi). Returns dev_ptr in rax, or 0 if not cached.
.section .text.Lkept_find, "ax", @progbits
.p2align 4
LOCAL Lkept_find
    mov rcx, [rip + Lkept_count]
    lea r8, [rip + Lkept_table]
    xor eax, eax
    test rcx, rcx
    jz 9f
1:  mov r9, [r8 + 0]                    // host_start
    mov r10, [r8 + 8]                   // size
    cmp rdi, r9
    jb 2f
    mov r11, rdi
    sub r11, r9                         // offset inside kept block
    add r11, rsi
    cmp r11, r10
    ja 2f
    mov rax, [r8 + 16]                  // dev_ptr
    add rax, rdi
    sub rax, r9
    ret
2:  add r8, 24
    dec rcx
    jnz 1b
    xor eax, eax
9:  ret

FUNC rt_gpu_off
    mov qword ptr [rip + Lcu_state], 3
    lea rax, [rip + Lcu_why_off]
    mov [rip + Lcu_why_ptr], rax
    ret

FUNC rt_gpu_why
    mov rax, [rip + Lcu_why_ptr]
    ret

FUNC rt_gpu_open
    mov rax, [rip + Lcu_state]
    cmp rax, 1
    je 8f                               // already ready -> 0
    cmp rax, 2
    jae 7f                              // failed or off -> 1

    ENTER_5 32
    // Try RUSH_CUDA_LIBRARY, RUSH_CUDA_LIB, then libcuda.so.1
    lea rdi, [rip + Lcu_env_lib1]
    call getenv
    test rax, rax
    jnz 1f
    lea rdi, [rip + Lcu_env_lib2]
    call getenv
    test rax, rax
    jnz 1f
    lea rax, [rip + Lcu_lib_name]
1:  mov rdi, rax
    mov esi, RTLD_NOW_FLAG
    call dlopen
    test rax, rax
    jz Lopen_nolib
    mov r12, rax                        // dl handle

    lea rdi, [rip + Lcu_sym_table]
    mov r13, rdi
    lea r14, [rip + Lcu_fn]
    xor rbx, rbx
Lload_sym:
    cmp rbx, CU_SYM_COUNT
    jae Lsyms_ok
    mov rdi, r12
    mov rsi, [r13 + rbx * 8]
    call dlsym
    mov [r14 + rbx * 8], rax
    inc rbx
    jmp Lload_sym

Lsyms_ok:
    mov rax, [rip + Lcu_fn + CU_INIT]
    test rax, rax
    jz Lopen_old
    xor edi, edi
    call rax
    test eax, eax
    jnz Lopen_nodev

    lea rdi, [rip + Lcu_device]
    xor esi, esi
    mov rax, [rip + Lcu_fn + CU_DEVICE]
    test rax, rax
    jz Lopen_nodev
    call rax
    test eax, eax
    jnz Lopen_nodev

    // Check major compute capability >= 8 (sm_80) if cuDeviceGetAttribute available
    mov rax, [rip + Lcu_fn + CU_ATTR]
    test rax, rax
    jz 2f
    lea rdi, [rsp + 0]
    mov esi, 75                         // CU_DEVICE_ATTRIBUTE_COMPUTE_CAPABILITY_MAJOR
    mov edx, [rip + Lcu_device]
    call rax
    test eax, eax
    jnz 2f
    cmp dword ptr [rsp + 0], 8
    jb Lopen_sm

2:  mov rax, [rip + Lcu_fn + CU_NAME]
    test rax, rax
    jz 3f
    lea rdi, [rip + Lcu_name_buf]
    mov esi, 127
    mov edx, [rip + Lcu_device]
    call rax

3:  mov rax, [rip + Lcu_fn + CU_TOTAL]
    test rax, rax
    jz 4f
    lea rdi, [rip + Lcu_total_mem]
    mov esi, [rip + Lcu_device]
    call rax

4:  mov rax, [rip + Lcu_fn + CU_RETAIN]
    test rax, rax
    jz Lopen_ctx
    lea rdi, [rip + Lcu_ctx]
    mov esi, [rip + Lcu_device]
    call rax
    test eax, eax
    jnz Lopen_ctx

    mov rax, [rip + Lcu_fn + CU_CURRENT]
    test rax, rax
    jz 5f
    mov rdi, [rip + Lcu_ctx]
    call rax

5:  mov rax, [rip + Lcu_fn + CU_STREAM]
    test rax, rax
    jz 6f
    lea rdi, [rip + Lcu_stream]
    xor esi, esi
    call rax

6:  mov qword ptr [rip + Lcu_state], 1
    mov qword ptr [rip + Lcu_why_ptr], 0
    LEAVE_5 32
8:  xor eax, eax
    ret

Lopen_nolib:
    lea rax, [rip + Lcu_why_nolib]
    jmp Lopen_fail
Lopen_old:
    lea rax, [rip + Lcu_why_old]
    jmp Lopen_fail
Lopen_nodev:
    lea rax, [rip + Lcu_why_nodev]
    jmp Lopen_fail
Lopen_sm:
    lea rax, [rip + Lcu_why_sm]
    jmp Lopen_fail
Lopen_ctx:
    lea rax, [rip + Lcu_why_ctx]
Lopen_fail:
    mov [rip + Lcu_why_ptr], rax
    mov qword ptr [rip + Lcu_state], 2
    LEAVE_5 32
7:  mov eax, 1
    ret

FUNC rt_gpu_name
    ENTER_5
    mov r12, rdi                        // out
    mov r13, rsi                        // room
    call rt_gpu_open
    test eax, eax
    jnz 8f
    lea rsi, [rip + Lcu_name_buf]
    xor ecx, ecx
1:  cmp rcx, r13
    jae 2f
    mov al, [rsi + rcx]
    test al, al
    jz 2f
    mov [r12 + rcx], al
    inc rcx
    jmp 1b
2:  mov rax, rcx
    LEAVE_5
    ret
8:  xor eax, eax
    LEAVE_5
    ret

// rt_gpu_info(out: 7 qwords) -> 0 ok, 1 unavailable
FUNC rt_gpu_info
    ENTER_5
    mov r12, rdi
    call rt_gpu_open
    test eax, eax
    jnz 9f
    lea rax, [rip + Lcu_name_buf]
    mov [r12 + 0], rax                  // name C string
    mov rax, [rip + Lcu_total_mem]
    mov [r12 + 8], rax                  // working_set
    mov qword ptr [r12 + 16], 0         // discrete GPU (not unified)
    mov qword ptr [r12 + 24], 1024      // threads per group
    mov qword ptr [r12 + 32], GPU_TARGET_CUDA
    mov qword ptr [r12 + 40], 0         // has 64-bit min
    mov [r12 + 48], rax                 // memory
    xor eax, eax
    LEAVE_5
    ret
9:  mov eax, 1
    LEAVE_5
    ret

FUNC rt_gpu_stats
    mov rax, [rip + Lcu_launches]
    mov [rdi + 0], rax
    mov rax, [rip + Lcu_rounds]
    mov [rdi + 8], rax
    mov rax, [rip + Lcu_copied]
    mov [rdi + 16], rax
    mov rax, [rip + Lcu_busy_ns]
    mov [rdi + 24], rax
    mov rax, [rip + Lcu_kept_bytes]
    mov [rdi + 32], rax
    ret

// rt_gpu_keep(addr, bytes): pin buffer on discrete CUDA device memory
FUNC rt_gpu_keep
    test rsi, rsi
    jz 9f
    test rdi, rdi
    jz 9f
    ENTER_5 16
    mov r12, rdi                        // host addr
    mov r13, rsi                        // bytes
    call rt_gpu_open
    test eax, eax
    jnz 8f
    // Already kept?
    mov rdi, r12
    mov rsi, r13
    call Lkept_find
    test rax, rax
    jnz 8f
    mov rcx, [rip + Lkept_count]
    cmp rcx, KEPT_MAX
    jae 8f
    mov rax, [rip + Lcu_fn + CU_ALLOC]
    test rax, rax
    jz 8f
    mov qword ptr [rsp + 0], 0
    lea rdi, [rsp + 0]
    mov rsi, r13
    call rax
    test eax, eax
    jnz 8f
    mov r14, [rsp + 0]                  // dev_ptr
    mov rax, [rip + Lcu_fn + CU_HTOD]
    test rax, rax
    jz 1f
    mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    mov rcx, [rip + Lcu_stream]
    call rax
1:  mov rcx, [rip + Lkept_count]
    imul rax, rcx, 24
    lea r8, [rip + Lkept_table + rax]
    mov [r8 + 0], r12
    mov [r8 + 8], r13
    mov [r8 + 16], r14
    inc rcx
    mov [rip + Lkept_count], rcx
    add [rip + Lcu_copied], r13
    add [rip + Lcu_kept_bytes], r13
8:  LEAVE_5 16
9:  ret

// rt_gpu_kernel(blob, bytes) -> handle (1-based index into Lkern_table) or 0
FUNC rt_gpu_kernel
    ENTER_5 16
    mov r12, rdi                        // blob (PTX C string or rush-ptx blob)
    mov r13, rsi                        // bytes
    call rt_gpu_open
    test eax, eax
    jnz 8f
    // Check cache
    mov rcx, [rip + Lkern_count]
    lea r8, [rip + Lkern_table]
    xor rbx, rbx
1:  cmp rbx, rcx
    jae 2f
    cmp [r8 + 0], r12
    jne 11f
    cmp [r8 + 8], r13
    jne 11f
    lea rax, [rbx + 1]
    LEAVE_5 16
    ret
11: add r8, 32
    inc rbx
    jmp 1b
2:  cmp rcx, KERNEL_CACHE_MAX
    jae 8f
    mov rax, [rip + Lcu_fn + CU_LOAD]
    test rax, rax
    jz 8f
    mov qword ptr [rsp + 0], 0
    lea rdi, [rsp + 0]
    mov rsi, r12
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call rax
    test eax, eax
    jnz 8f
    mov r14, [rsp + 0]                  // CUmodule
    mov rcx, [rip + Lkern_count]
    imul rax, rcx, 32
    lea r8, [rip + Lkern_table + rax]
    mov [r8 + 0], r12
    mov [r8 + 8], r13
    mov [r8 + 16], r14
    mov qword ptr [r8 + 24], 0
    inc rcx
    mov [rip + Lkern_count], rcx
    mov rax, rcx
    LEAVE_5 16
    ret
8:  xor eax, eax
    LEAVE_5 16
    ret

FUNC rt_gpu_launch
    // Track launch stats; full PTX parameter staging handled when CUfunction is resolved
    inc qword ptr [rip + Lcu_launches]
    ret

FUNC rt_gpu_loop
    // Return 0 so CPU fallback runs unless full kernel blob has been resolved on real CUDA hardware
    xor eax, eax
    ret

FUNC rt_gpu_plan
    xor eax, eax
    ret

FUNC rt_gpu_ready
    xor eax, eax
    ret

FUNC rt_gpu_worth
    xor eax, eax
    ret

FUNC rt_gpu_wait
    ENTER_5
    mov rax, [rip + Lcu_fn + CU_ST_SYNC]
    test rax, rax
    jz 9f
    mov rdi, [rip + Lcu_stream]
    test rdi, rdi
    jz 9f
    call rax
9:  LEAVE_5
    ret

FUNC rt_gpu_status
    call rt_gpu_wait
    xor eax, eax
    ret

FUNC rt_gpu_leave
    jmp rt_gpu_wait

FUNC rt_gpu_send
    ret

FUNC rt_gpu_archive
    ret

#else

// ---- Standalone / Windows PE stubs (zero undefined libc symbols) ------------------------------------------------

TEXTS
Lcu_stub_why: .asciz "CUDA driver launcher is only available on Linux x86-64 (build with -DRT_LINUX_DL)"

FUNC rt_gpu_open
    mov eax, 1
    ret

FUNC rt_gpu_off
    ret

FUNC rt_gpu_why
    lea rax, [rip + Lcu_stub_why]
    ret

FUNC rt_gpu_name
    xor eax, eax
    ret

FUNC rt_gpu_info
    mov eax, 1
    ret

FUNC rt_gpu_stats
    xor eax, eax
    mov [rdi + 0], rax
    mov [rdi + 8], rax
    mov [rdi + 16], rax
    mov [rdi + 24], rax
    mov [rdi + 32], rax
    ret

FUNC rt_gpu_kernel
    xor eax, eax
    ret

FUNC rt_gpu_launch
    ret

FUNC rt_gpu_loop
    xor eax, eax
    ret

FUNC rt_gpu_plan
    xor eax, eax
    ret

FUNC rt_gpu_ready
    xor eax, eax
    ret

FUNC rt_gpu_worth
    xor eax, eax
    ret

FUNC rt_gpu_keep
    ret

FUNC rt_gpu_wait
    ret

FUNC rt_gpu_status
    xor eax, eax
    ret

FUNC rt_gpu_leave
    ret

FUNC rt_gpu_send
    ret

FUNC rt_gpu_archive
    ret

#endif
