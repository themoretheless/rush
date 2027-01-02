// Single-owner Rush 1 compatibility entry points, separate from the task scheduler.
#ifdef __APPLE__
#include "packed.inc"
#include "packed_host.inc"
// Emit these entries in a contiguous __DATA_CONST,__const table.
// Link-time local functions call through the resolved pointer.
.macro HOST_SYMBOL
.section __TEXT,__cstring,cstring_literals
Llib_name_$0:
    .asciz "$0"
.section __DATA,__bss
.p2align 3
Llib_fn_$0: .space 8
.text
.p2align 2
Lcall_$0:
    adrp x16, Llib_fn_$0@PAGE
    ldr x16, [x16, Llib_fn_$0@PAGEOFF]
    br x16
.section __DATA_CONST,__const
    .quad Llib_name_$0, Llib_fn_$0
.endm

#ifndef RUSH_ORT_DYLIB
#define RUSH_ORT_DYLIB "/opt/homebrew/lib/libonnxruntime.1.dylib"
#endif
// Byte offsets in the stable OrtApi v24 prefix (64-bit function pointers).
.set ort_CreateEnv, 24
.set ort_ReleaseEnv, 736
.set ort_ReleaseStatus, 744
.set ort_CreateSessionOptions, 80
.set ort_SetIntraOpNumThreads, 192
.set ort_SessionOptionsSetEpSelectionPolicy, 2440
.set ort_SetSessionGraphOptimizationLevel, 184
.set ort_ReleaseSessionOptions, 800
.set ort_CreateSession, 56
.set ort_ReleaseSession, 760
.set ort_SessionGetInputCount, 240
.set ort_SessionGetOutputCount, 248
.set ort_SessionGetInputName, 288
.set ort_SessionGetOutputName, 296
.set ort_GetAllocatorWithDefaultOptions, 624
.set ort_AllocatorFree, 608
.set ort_CreateCpuMemoryInfo, 552
.set ort_ReleaseMemoryInfo, 752
.set ort_CreateTensorWithDataAsOrtValue, 392
.set ort_ReleaseValue, 768
.set ort_Run, 72
.set ort_GetTensorMutableData, 408
.set ort_GetTensorTypeAndShape, 520
.set ort_GetDimensionsCount, 488
.set ort_GetDimensions, 496
.set ort_GetTensorElementType, 480
.set ort_ReleaseTensorTypeAndShapeInfo, 792
.set ort_GetTensorShapeElementCount, 512
.set ort_GetErrorMessage, 16

.macro ORT_CALL
    ldr x16, [x28, #ort_$0]
    blr x16
.endm
.macro ORT_TRY
    ORT_CALL $0
    cbnz x0, $1
.endm
.section __TEXT,__cstring,cstring_literals
Lort_path: .asciz RUSH_ORT_DYLIB
Lort_id: .asciz "Rush"
.section __DATA,__bss
.p2align 3
Lort_lib: .space 8
Lort_api: .space 8
Lort_next: .space 8
// 64 x 128 bytes: id, environment, session, memory info, allocator,
// input count, input names[8], output name, unused.
Lort_sessions: .space 8192
.section __DATA_CONST,__const
.p2align 3
Lort_symbols:
    HOST_SYMBOL OrtGetApiBase
    .quad 0

.text
.p2align 2
Lort_init:
    adrp x9, Lort_api@PAGE
    ldr x0, [x9, Lort_api@PAGEOFF]
    cbnz x0, 2f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, Lort_path@PAGE
    add x0, x0, Lort_path@PAGEOFF
    adrp x1, Lort_symbols@PAGE
    add x1, x1, Lort_symbols@PAGEOFF
    adrp x2, Lort_lib@PAGE
    add x2, x2, Lort_lib@PAGEOFF
    bl _rk_host_library
    cbnz x0, 1f
    bl Lcall_OrtGetApiBase
    cbz x0, 1f
    ldr x16, [x0]
    mov w0, #24
    blr x16
    adrp x9, Lort_api@PAGE
    str x0, [x9, Lort_api@PAGEOFF]
    ldp x29, x30, [sp], #16
    ret
1:
    mov x0, #0
    ldp x29, x30, [sp], #16
2:
    ret

// x0 = generation + slot, returns x0 = slot or NULL
Lort_find:
    cbz x0, 1f
    adrp x9, Lort_sessions@PAGE
    add x9, x9, Lort_sessions@PAGEOFF
    and x10, x0, #63
    add x9, x9, x10, lsl #7
    ldr x10, [x9]
    cmp x0, x10
    csel x0, x9, xzr, eq
1:
    ret

// Called on close, initialization failure and runtime teardown.
Lort_drop:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x28, [sp, #32]
    mov x19, x0
    adrp x9, Lort_api@PAGE
    ldr x28, [x9, Lort_api@PAGEOFF]
    mov x20, #48
1:
    ldr x1, [x19, x20]
    cbz x1, 2f
    ldr x0, [x19, #32]
    ORT_CALL AllocatorFree
    cbz x0, 2f
    ORT_CALL ReleaseStatus
2:
    add x20, x20, #8
    cmp x20, #112
    b.ls 1b
    ldr x0, [x19, #16]
    cbz x0, 3f
    ORT_CALL ReleaseSession
3:
    ldr x0, [x19, #24]
    cbz x0, 4f
    ORT_CALL ReleaseMemoryInfo
4:
    ldr x0, [x19, #8]
    cbz x0, 5f
    ORT_CALL ReleaseEnv
5:
    mov x0, x19
    mov x1, #128
    bl _bzero
    ldr x28, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    mov x0, #0
    ret

.globl _rk_ort_destroy
_rk_ort_destroy:
    REQUIRE_OWNER Lrk_denied
    stp x29, x30, [sp, #-16]!
    bl Lrk_clear
    ldp x29, x30, [sp], #16
    adrp x9, Lort_api@PAGE
    ldr x9, [x9, Lort_api@PAGEOFF]
    cbz x9, 3f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x19, Lort_sessions@PAGE
    add x19, x19, Lort_sessions@PAGEOFF
    mov x20, #64
1:
    ldr x9, [x19]
    cbz x9, 2f
    mov x0, x19
    bl Lort_drop
2:
    add x19, x19, #128
    subs x20, x20, #1
    b.ne 1b
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
3:
    ret

.globl _rk_io_ort_close
_rk_io_ort_close:
    REQUIRE_OWNER Lort_bad
    stp x29, x30, [sp, #-16]!
    bl Lort_find
    ldp x29, x30, [sp], #16
    cbnz x0, Lort_drop
Lort_bad:
    mov x0, #-22
    ret

.globl _rk_io_ort_name
_rk_io_ort_name:
    REQUIRE_OWNER 1f
    stp x29, x30, [sp, #-16]!
    bl Lort_find
    ldp x29, x30, [sp], #16
    cbz x0, 1f
    ldr x9, [x0, #40]
    cmp x1, x9
    b.hs 1f
    add x0, x0, #48
    ldr x0, [x0, x1, lsl #3]
    cbz x0, 1f
    b Lrk_copy
1:
    mov x0, #0
    b Lrk_empty_result

// io_ort_open(path, cpu_threads, output_index)
.globl _rk_io_ort_open
_rk_io_ort_open:
    REQUIRE_OWNER Lort_bad
    sub x9, x1, #1
    cmp x9, #63
    b.hi Lort_bad
    tbnz x2, #63, Lort_bad
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x27, x28, [sp, #64]
    stp xzr, xzr, [sp, #80]
    mov x20, x1
    mov x21, x2
    bl Lrk_path
    tbnz x0, #63, Lort_open_return
    mov x19, x0
    bl Lort_init
    mov x28, x0
    mov x0, #-2
    cbz x28, Lort_open_return
    adrp x9, Lort_next@PAGE
    add x9, x9, Lort_next@PAGEOFF
    ldr x27, [x9]
    adrp x10, Lort_sessions@PAGE
    add x10, x10, Lort_sessions@PAGEOFF
    mov x11, #64
1:
    add x27, x27, #1
    and x12, x27, #63
    add x22, x10, x12, lsl #7
    ldr x12, [x22]
    cbz x12, 2f
    subs x11, x11, #1
    b.ne 1b
    mov x0, #-24
    b Lort_open_return
2:
    str x27, [x9]
    mov w0, #3
    adrp x1, Lort_id@PAGE
    add x1, x1, Lort_id@PAGEOFF
    add x2, x22, #8
    ORT_TRY CreateEnv, Lort_open_error
    add x0, sp, #80
    ORT_TRY CreateSessionOptions, Lort_open_error
    ldr x0, [sp, #80]
    mov w1, #5                  // OrtExecutionProviderDevicePolicy_MAX_EFFICIENCY
    ORT_TRY SessionOptionsSetEpSelectionPolicy, Lort_open_error
    ldr x0, [sp, #80]
    mov w1, w20
    ORT_TRY SetIntraOpNumThreads, Lort_open_error
    ldr x0, [sp, #80]
    mov w1, #3                  // ORT_ENABLE_LAYOUT
    ORT_TRY SetSessionGraphOptimizationLevel, Lort_open_error
    ldr x0, [x22, #8]
    mov x1, x19
    ldr x2, [sp, #80]
    add x3, x22, #16
    ORT_TRY CreateSession, Lort_open_error
    add x0, x22, #32
    ORT_TRY GetAllocatorWithDefaultOptions, Lort_open_error
    ldr x0, [x22, #16]
    add x1, x22, #40
    ORT_TRY SessionGetInputCount, Lort_open_error
    ldr x23, [x22, #40]
    sub x9, x23, #1
    cmp x9, #7
    b.hi Lort_open_invalid
    mov x24, #0
3:
    ldr x0, [x22, #16]
    mov x1, x24
    ldr x2, [x22, #32]
    add x3, x22, #48
    add x3, x3, x24, lsl #3
    ORT_TRY SessionGetInputName, Lort_open_error
    add x24, x24, #1
    cmp x24, x23
    b.lo 3b
    ldr x0, [x22, #16]
    add x1, sp, #88
    ORT_TRY SessionGetOutputCount, Lort_open_error
    ldr x9, [sp, #88]
    cmp x21, x9
    b.hs Lort_open_invalid
    ldr x0, [x22, #16]
    mov x1, x21
    ldr x2, [x22, #32]
    add x3, x22, #112
    ORT_TRY SessionGetOutputName, Lort_open_error
    mov w0, #1
    mov w1, #0
    add x2, x22, #24
    ORT_TRY CreateCpuMemoryInfo, Lort_open_error
    str x27, [x22]
    b Lort_open_done
Lort_open_error:
    ORT_CALL ReleaseStatus
Lort_open_invalid:
    mov x0, x22
    bl Lort_drop
    mov x27, #-22
Lort_open_done:
    ldr x0, [sp, #80]
    cbz x0, 4f
    ORT_CALL ReleaseSessionOptions
4:
    mov x0, x27
Lort_open_return:
    ldp x27, x28, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret

// io_ort_run(handle, rows, tokens, inputs:i64_buf, output:u8_buf)
// Inputs are contiguous in io_ort_name order. Return 2*channels + tokenwise.
// A negative result leaves the caller's output bytes unchanged.
.globl _rk_io_ort_run
_rk_io_ort_run:
    REQUIRE_OWNER Lort_bad
    cbz x3, Lort_bad
    cbz x4, Lort_bad
    ldr x9, [x3, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lort_bad
    ldr x9, [x4, #BUF_ES_OFF]
    cmp x9, #1
    b.ne Lort_bad
    sub x9, x1, #1
    lsr x9, x9, #16
    cbnz x9, Lort_bad
    sub x9, x2, #1
    lsr x9, x9, #16
    cbnz x9, Lort_bad
    stp x29, x30, [sp, #-240]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x4
    mov x26, #-22
    bl Lort_find
    cbz x0, Lort_run_return
    mov x19, x0
    ldr x9, [x19, #40]
    mul x24, x20, x21
    mul x10, x24, x9
    ldr x11, [x22, #BUF_LEN_OFF]
    cmp x10, x11
    b.hi Lort_run_return
    adrp x9, Lort_api@PAGE
    ldr x28, [x9, Lort_api@PAGEOFF]
    ldr x22, [x22, #BUF_DATA_OFF]
    lsl x24, x24, #3
    stp xzr, xzr, [sp, #96]
    stp xzr, xzr, [sp, #112]
    stp xzr, xzr, [sp, #128]
    stp xzr, xzr, [sp, #144]
    stp xzr, xzr, [sp, #160]
    stp x20, x21, [sp, #176]
    mov x25, #0
Lort_make_value:
    ldr x0, [x19, #24]
    madd x1, x25, x24, x22
    mov x2, x24
    add x3, sp, #176
    mov x4, #2
    mov w5, #7                  // ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64
    add x6, sp, #96
    add x6, x6, x25, lsl #3
    ORT_TRY CreateTensorWithDataAsOrtValue, Lort_run_error
    add x25, x25, #1
    ldr x9, [x19, #40]
    cmp x25, x9
    b.lo Lort_make_value
    ldr x0, [x19, #16]
    mov x1, #0
    add x2, x19, #48
    add x3, sp, #96
    mov x4, x25
    add x5, x19, #112
    mov x6, #1
    add x7, sp, #160
    ORT_TRY Run, Lort_run_error
    ldr x0, [sp, #160]
    cbz x0, Lort_run_free
    add x1, sp, #168
    ORT_TRY GetTensorTypeAndShape, Lort_run_error
    ldr x0, [sp, #168]
    add x1, sp, #200
    ORT_TRY GetDimensionsCount, Lort_run_error
    ldr x25, [sp, #200]
    sub x9, x25, #2
    cmp x9, #1
    b.hi Lort_run_free
    ldr x0, [sp, #168]
    add x1, sp, #208
    ORT_TRY GetTensorElementType, Lort_run_error
    ldr w9, [sp, #208]
    cmp w9, #1                  // ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
    b.ne Lort_run_free
    ldr x0, [sp, #168]
    add x1, sp, #176
    mov x2, x25
    ORT_TRY GetDimensions, Lort_run_error
    ldp x9, x27, [sp, #176]
    cmp x9, x20
    b.ne Lort_run_free
    cmp x25, #2
    b.eq 1f
    cmp x27, x21
    b.ne Lort_run_free
    mul x20, x20, x21
    ldr x27, [sp, #192]
1:
    sub x9, x27, #1
    lsr x9, x9, #20
    cbnz x9, Lort_run_free
    mul x24, x27, x20
    ldr x0, [sp, #168]
    add x1, sp, #224
    ORT_TRY GetTensorShapeElementCount, Lort_run_error
    ldr x9, [sp, #224]
    cmp x9, x24
    b.ne Lort_run_free
    lsl x24, x24, #2
    ldr x9, [x23, #BUF_LEN_OFF]
    cmp x24, x9
    b.hi Lort_run_short
    ldr x0, [sp, #160]
    add x1, sp, #216
    ORT_TRY GetTensorMutableData, Lort_run_error
    ldr x1, [sp, #216]
    cbz x1, Lort_run_free
    ldr x0, [x23, #BUF_DATA_OFF]
    mov x2, x24
    bl _memcpy
    sub x26, x25, #2
    add x26, x26, x27, lsl #1
    b Lort_run_free
Lort_run_short:
    mov x26, #-34
    b Lort_run_free
Lort_run_error:
    ORT_CALL ReleaseStatus
    mov x26, #-5
Lort_run_free:
    ldr x0, [sp, #168]
    cbz x0, 2f
    ORT_CALL ReleaseTensorTypeAndShapeInfo
2:
    mov x25, #96
3:
    ldr x0, [sp, x25]
    cbz x0, 4f
    ORT_CALL ReleaseValue
4:
    add x25, x25, #8
    cmp x25, #160
    b.ls 3b
Lort_run_return:
    mov x0, x26
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #240
    ret

.text
.p2align 2
Lrk_path:
    cbz x0, Lort_bad
    ldr x9, [x0], #8
    cbz x9, Lort_bad
    mov x10, x0
1:
    ldrb w11, [x10], #1
    cbz w11, Lort_bad
    subs x9, x9, #1
    b.ne 1b
    ldrb w11, [x10]
    cbnz w11, Lort_bad
    ret
#endif
