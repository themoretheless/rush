// ONNX Runtime C API v24 loaded on demand for local neural embeddings (std/ort.rush).
// Blocking calls run inside rt_block_begin/rt_block_end so other tasks continue on the pool.
#include "sys.inc"

// Byte offsets in the stable OrtApi v24 prefix (64-bit function pointers).
.set ort_GetErrorMessage, 16
.set ort_CreateEnv, 24
.set ort_CreateSession, 56
.set ort_Run, 72
.set ort_CreateSessionOptions, 80
.set ort_SetSessionGraphOptimizationLevel, 184
.set ort_SetIntraOpNumThreads, 192
.set ort_SessionGetInputCount, 240
.set ort_SessionGetOutputCount, 248
.set ort_SessionGetInputName, 288
.set ort_SessionGetOutputName, 296
.set ort_CreateTensorWithDataAsOrtValue, 392
.set ort_GetTensorMutableData, 408
.set ort_GetTensorElementType, 480
.set ort_GetDimensionsCount, 488
.set ort_GetDimensions, 496
.set ort_GetTensorShapeElementCount, 512
.set ort_GetTensorTypeAndShape, 520
.set ort_CreateCpuMemoryInfo, 552
.set ort_AllocatorFree, 608
.set ort_GetAllocatorWithDefaultOptions, 624
.set ort_ReleaseEnv, 736
.set ort_ReleaseStatus, 744
.set ort_ReleaseMemoryInfo, 752
.set ort_ReleaseSession, 760
.set ort_ReleaseValue, 768
.set ort_ReleaseTensorTypeAndShapeInfo, 792
.set ort_ReleaseSessionOptions, 800
.set ort_SessionOptionsSetEpSelectionPolicy, 2440

#define RTLD_NOW_FLAG 2

.macro ORT_CALL name
    ldr x16, [x28, #ort_\name]
    blr x16
.endm
.macro ORT_TRY name, label
    ORT_CALL \name
    cbnz x0, \label
.endm

TEXTS
Lort_env:
    .asciz "RUSH_ORT_DYLIB"
Lort_paths:
#ifdef __ELF__
    .asciz "libonnxruntime.so.1"
    .asciz "libonnxruntime.so"
#else
    .asciz "/opt/homebrew/lib/libonnxruntime.1.dylib"
    .asciz "/usr/local/lib/libonnxruntime.1.dylib"
    .asciz "libonnxruntime.1.dylib"
#endif
    .byte 0
Lort_sym:
    .asciz "OrtGetApiBase"
Lort_id:
    .asciz "Rush"

ZEROS _rt__ort_lock, 16, 3              // lock
ZEROS _rt__ort_api, 8, 3                // OrtApi*
ZEROS _rt__ort_next, 8, 3               // monotonic handle counter
// 64 x 128 bytes:
//   [0]  id (0 = free)
//   [8]  OrtEnv*
//   [16] OrtSession*
//   [24] OrtMemoryInfo*
//   [32] OrtAllocator*
//   [40] input_count
//   [48..104] input names[8]
//   [112] output name
//   [120] unused
ZEROS _rt__ort_sessions, 8192, 3

// Must be called with _rt__ort_lock held -> x0 = OrtApi* or 0
LOCAL Lort_init_locked
    ENTER_6
    ADDRESS x9, _rt__ort_api
    ldr x0, [x9]
    cbnz x0, 9f
    mov x24, #0
    ADDRESS x0, Lort_env
    bl _getenv
    cbz x0, 2f
    ldrb w9, [x0]
    cbz w9, 2f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x24, x0
    cbnz x24, 4f
2:  ADDRESS x21, Lort_paths
3:  ldrb w9, [x21]
    cbz w9, 8f
    mov x0, x21
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x24, x0
    cbnz x24, 4f
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    b 3b
4:  mov x0, x24
    ADDRESS x1, Lort_sym
    bl _dlsym
    cbz x0, 8f
    blr x0                              // OrtGetApiBase()
    cbz x0, 8f
    ldr x16, [x0]                       // base->GetApi
    mov w0, #24
    blr x16
    cbz x0, 8f
    ADDRESS x9, _rt__ort_api
    str x0, [x9]
    b 9f
8:  mov x0, #0
9:  LEAVE_6
    ret

// x0 = handle -> x0 = slot or 0 (call with lock held or slot pinned)
LOCAL Lort_find
    cbz x0, 1f
    ADDRESS x9, _rt__ort_sessions
    and x10, x0, #63
    add x9, x9, x10, lsl #7
    ldr x10, [x9]
    cmp x0, x10
    csel x0, x9, xzr, eq
1:  ret

// x0 = slot, x28 = OrtApi* (releases ORT objects and zeroes slot)
LOCAL Lort_drop
    ENTER_6
    mov x19, x0
    mov x20, #48
1:  ldr x1, [x19, x20]
    cbz x1, 2f
    ldr x0, [x19, #32]
    cbz x0, 2f
    ORT_CALL AllocatorFree
    cbz x0, 2f
    ORT_CALL ReleaseStatus
2:  add x20, x20, #8
    cmp x20, #112
    b.ls 1b
    ldr x0, [x19, #16]
    cbz x0, 3f
    ORT_CALL ReleaseSession
3:  ldr x0, [x19, #24]
    cbz x0, 4f
    ORT_CALL ReleaseMemoryInfo
4:  ldr x0, [x19, #8]
    cbz x0, 5f
    ORT_CALL ReleaseEnv
5:  mov x0, x19
    mov w1, #0
    mov x2, #128
    bl _memset
    mov x0, #0
    LEAVE_6
    ret

// rt_ort_open(path_cstr, cpu_threads, output_index) -> handle (>0) or minus errno
FUNC rt_ort_open
    FRAME_10 32
    // [sp, #0]  OrtSessionOptions*
    // [sp, #8]  output_count
    cbz x0, Lort_open_einval
    sub x9, x1, #1
    cmp x9, #63
    b.hi Lort_open_einval
    tbnz x2, #63, Lort_open_einval
    mov x19, x0                         // path
    mov x20, x1                         // cpu_threads
    mov x21, x2                         // output_index
    stp xzr, xzr, [sp]

    ADDRESS x25, _rt__ort_lock
    mov x0, x25
    bl _os_unfair_lock_lock
    bl Lort_init_locked
    mov x28, x0
    cbz x28, Lort_open_no_lib
    ADDRESS x9, _rt__ort_next
    ldr x27, [x9]
    ADDRESS x10, _rt__ort_sessions
    mov x11, #64
1:  add x27, x27, #1
    and x12, x27, #63
    add x22, x10, x12, lsl #7
    ldr x12, [x22]
    cbz x12, 2f
    subs x11, x11, #1
    b.ne 1b
    mov x0, x25
    bl _os_unfair_lock_unlock
    mov x0, #-24
    b Lort_open_ret
2:  str x27, [x9]
    mov x9, #-1                         // reserve slot while initializing
    str x9, [x22]
    mov x0, x25
    bl _os_unfair_lock_unlock

    bl _rt_block_begin
    mov w0, #3                          // ORT_LOGGING_LEVEL_ERROR
    ADDRESS x1, Lort_id
    add x2, x22, #8
    ORT_TRY CreateEnv, Lort_open_err
    mov x0, sp
    ORT_TRY CreateSessionOptions, Lort_open_err
    ldr x0, [sp]
    mov w1, #5                          // OrtExecutionProviderDevicePolicy_MAX_EFFICIENCY
    ORT_TRY SessionOptionsSetEpSelectionPolicy, Lort_open_err
    ldr x0, [sp]
    mov w1, w20
    ORT_TRY SetIntraOpNumThreads, Lort_open_err
    ldr x0, [sp]
    mov w1, #3                          // ORT_ENABLE_LAYOUT
    ORT_TRY SetSessionGraphOptimizationLevel, Lort_open_err
    ldr x0, [x22, #8]
    mov x1, x19
    ldr x2, [sp]
    add x3, x22, #16
    ORT_TRY CreateSession, Lort_open_err
    add x0, x22, #32
    ORT_TRY GetAllocatorWithDefaultOptions, Lort_open_err
    ldr x0, [x22, #16]
    add x1, x22, #40
    ORT_TRY SessionGetInputCount, Lort_open_err
    ldr x23, [x22, #40]
    sub x9, x23, #1
    cmp x9, #7
    b.hi Lort_open_bad
    mov x24, #0
3:  ldr x0, [x22, #16]
    mov x1, x24
    ldr x2, [x22, #32]
    add x3, x22, #48
    add x3, x3, x24, lsl #3
    ORT_TRY SessionGetInputName, Lort_open_err
    add x24, x24, #1
    cmp x24, x23
    b.lo 3b
    ldr x0, [x22, #16]
    add x1, sp, #8
    ORT_TRY SessionGetOutputCount, Lort_open_err
    ldr x9, [sp, #8]
    cmp x21, x9
    b.hs Lort_open_bad
    ldr x0, [x22, #16]
    mov x1, x21
    ldr x2, [x22, #32]
    add x3, x22, #112
    ORT_TRY SessionGetOutputName, Lort_open_err
    mov w0, #1                          // OrtDeviceAllocator
    mov w1, #0                          // OrtMemTypeDefault
    add x2, x22, #24
    ORT_TRY CreateCpuMemoryInfo, Lort_open_err
    stlr x27, [x22]
    b Lort_open_done
Lort_open_err:
    ORT_CALL ReleaseStatus
Lort_open_bad:
    mov x0, x22
    bl Lort_drop
    mov x27, #-22
Lort_open_done:
    ldr x0, [sp]
    cbz x0, 4f
    ORT_CALL ReleaseSessionOptions
4:  bl _rt_block_end
    mov x0, x27
    b Lort_open_ret
Lort_open_no_lib:
    mov x0, x25
    bl _os_unfair_lock_unlock
    mov x0, #-2
    b Lort_open_ret
Lort_open_einval:
    mov x0, #-22
Lort_open_ret:
    FRAME_10_END
    ret

// rt_ort_name(handle, index, out_buf, out_room) -> byte length or -1
FUNC rt_ort_name
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, #-1
    ADDRESS x24, _rt__ort_lock
    mov x0, x24
    bl _os_unfair_lock_lock
    mov x0, x19
    bl Lort_find
    cbz x0, 8f
    ldr x9, [x0, #40]
    cmp x20, x9
    b.hs 8f
    add x9, x0, #48
    ldr x19, [x9, x20, lsl #3]
    cbz x19, 8f
    mov x0, x19
    bl _strlen
    mov x23, x0
    cbz x21, 8f
    cbz x22, 8f
    cmp x0, x22
    csel x2, x0, x22, lo
    mov x0, x21
    mov x1, x19
    bl _memcpy
8:  mov x0, x24
    bl _os_unfair_lock_unlock
    mov x0, x23
    LEAVE_6
    ret

// rt_ort_run(handle, rows, tokens, inputs_ptr, inputs_len, out_ptr, out_len)
// -> 2*channels + tokenwise (0 or 1), or minus errno (-22 bad arg, -34 short out, -5 ORT err)
FUNC rt_ort_run
    FRAME_10 144
    // [sp, #0..63]   input OrtValue*[8]
    // [sp, #64]      output OrtValue*
    // [sp, #72]      OrtTensorTypeAndShapeInfo*
    // [sp, #80..103] dims[3]
    // [sp, #104]     dims_count
    // [sp, #112]     elem_type (i32)
    // [sp, #120]     data_ptr
    // [sp, #128]     elem_count
    cbz x3, Lort_run_einval
    cbz x5, Lort_run_einval
    sub x9, x1, #1
    lsr x9, x9, #16
    cbnz x9, Lort_run_einval
    sub x9, x2, #1
    lsr x9, x9, #16
    cbnz x9, Lort_run_einval
    mov x20, x1                         // rows
    mov x21, x2                         // tokens
    mov x22, x3                         // inputs_ptr
    mov x23, x4                         // inputs_len (i64 count)
    mov x24, x5                         // out_ptr
    mov x25, x6                         // out_len (bytes)
    mov x26, #-22

    ADDRESS x9, _rt__ort_lock
    str x9, [sp, #136]
    mov x19, x0
    mov x0, x9
    bl _os_unfair_lock_lock
    mov x0, x19
    bl Lort_find
    mov x19, x0
    ADDRESS x9, _rt__ort_api
    ldr x28, [x9]
    ldr x0, [sp, #136]
    bl _os_unfair_lock_unlock
    cbz x19, Lort_run_ret
    cbz x28, Lort_run_ret

    ldr x9, [x19, #40]                  // input_count
    mul x27, x20, x21
    mul x10, x27, x9
    cmp x10, x23
    b.hi Lort_run_ret
    lsl x27, x27, #3                    // bytes per input tensor

    stp xzr, xzr, [sp, #0]
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    stp xzr, xzr, [sp, #48]
    stp xzr, xzr, [sp, #64]
    stp x20, x21, [sp, #80]

    bl _rt_block_begin
    mov x23, #0
Lort_mk_in:
    ldr x0, [x19, #24]                  // meminfo
    madd x1, x23, x27, x22
    mov x2, x27
    add x3, sp, #80
    mov x4, #2
    mov w5, #7                          // ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64
    add x6, sp, #0
    add x6, x6, x23, lsl #3
    ORT_TRY CreateTensorWithDataAsOrtValue, Lort_run_err
    add x23, x23, #1
    ldr x9, [x19, #40]
    cmp x23, x9
    b.lo Lort_mk_in

    ldr x0, [x19, #16]                  // session
    mov x1, #0                          // run_options
    add x2, x19, #48                    // input_names
    add x3, sp, #0                      // input_values
    mov x4, x23                         // input_count
    add x5, x19, #112                   // output_names
    mov x6, #1                          // output_count
    add x7, sp, #64                     // output_values
    ORT_TRY Run, Lort_run_err

    ldr x0, [sp, #64]
    cbz x0, Lort_run_free
    add x1, sp, #72
    ORT_TRY GetTensorTypeAndShape, Lort_run_err
    ldr x0, [sp, #72]
    add x1, sp, #104
    ORT_TRY GetDimensionsCount, Lort_run_err
    ldr x23, [sp, #104]
    sub x9, x23, #2
    cmp x9, #1
    b.hi Lort_run_free
    ldr x0, [sp, #72]
    add x1, sp, #112
    ORT_TRY GetTensorElementType, Lort_run_err
    ldr w9, [sp, #112]
    cmp w9, #1                          // ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
    b.ne Lort_run_free
    ldr x0, [sp, #72]
    add x1, sp, #80
    mov x2, x23
    ORT_TRY GetDimensions, Lort_run_err
    ldp x9, x27, [sp, #80]
    cmp x9, x20
    b.ne Lort_run_free
    cmp x23, #2
    b.eq 1f
    cmp x27, x21
    b.ne Lort_run_free
    mul x20, x20, x21
    ldr x27, [sp, #96]
1:  sub x9, x27, #1
    lsr x9, x9, #20
    cbnz x9, Lort_run_free
    mul x21, x27, x20                   // expected elem count
    ldr x0, [sp, #72]
    add x1, sp, #128
    ORT_TRY GetTensorShapeElementCount, Lort_run_err
    ldr x9, [sp, #128]
    cmp x9, x21
    b.ne Lort_run_free
    lsl x21, x21, #2                    // bytes
    cmp x21, x25
    b.hi Lort_run_short
    ldr x0, [sp, #64]
    add x1, sp, #120
    ORT_TRY GetTensorMutableData, Lort_run_err
    ldr x1, [sp, #120]
    cbz x1, Lort_run_free
    mov x0, x24
    mov x2, x21
    bl _memcpy
    sub x26, x23, #2
    add x26, x26, x27, lsl #1
    b Lort_run_free
Lort_run_short:
    mov x26, #-34
    b Lort_run_free
Lort_run_err:
    ORT_CALL ReleaseStatus
    mov x26, #-5
Lort_run_free:
    ldr x0, [sp, #72]
    cbz x0, 2f
    ORT_CALL ReleaseTensorTypeAndShapeInfo
2:  mov x23, #0
3:  ldr x0, [sp, x23]
    cbz x0, 4f
    ORT_CALL ReleaseValue
4:  add x23, x23, #8
    cmp x23, #64
    b.ls 3b
    bl _rt_block_end
    b Lort_run_ret
Lort_run_einval:
    mov x26, #-22
Lort_run_ret:
    mov x0, x26
    FRAME_10_END
    ret

// rt_ort_close(handle) -> 0 or -22
FUNC rt_ort_close
    ENTER_10
    mov x19, x0
    ADDRESS x20, _rt__ort_lock
    mov x0, x20
    bl _os_unfair_lock_lock
    mov x0, x19
    bl Lort_find
    mov x21, x0
    ADDRESS x9, _rt__ort_api
    ldr x28, [x9]
    cbz x21, 8f
    mov x9, #-1                         // keep slot reserved until Lort_drop zeroes it
    str x9, [x21]
    mov x0, x20
    bl _os_unfair_lock_unlock
    bl _rt_block_begin
    mov x0, x21
    bl Lort_drop
    bl _rt_block_end
    mov x0, #0
    LEAVE_10
    ret
8:  mov x0, x20
    bl _os_unfair_lock_unlock
    mov x0, #-22
    LEAVE_10
    ret
