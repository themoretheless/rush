// Optional Metal compute backend for trusted --io programs on Apple
// Silicon. No ObjC pointers cross the ABI. All entry points are serial,
// and submissions finish before the caller can reuse a shared buffer.
#include "defs.inc"
#include "host_lib.inc"

.macro MTL_SELECTOR
.section __TEXT,__cstring,cstring_literals
Lms_name_$0: .asciz "$1"
.section __DATA,__bss
.p2align 3
Lms_value_$0: .space 8
.section __DATA_CONST,__const
    .quad Lms_name_$0, Lms_value_$0
.endm
.macro MTL_SEND
    adrp x1, Lms_value_$0@PAGE
    ldr x1, [x1, Lms_value_$0@PAGEOFF]
    bl Lcall_objc_msgSend
.endm
.macro MTL_SAVE
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
.endm
.macro MTL_RETURN
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp x29, x30, [sp], #160
    ret
.endm
.macro MTL_RESOLVE
    adrp x0, $0@PAGE
    add x0, x0, $0@PAGEOFF
    adrp x1, $1@PAGE
    add x1, x1, $1@PAGEOFF
    adrp x2, $2@PAGE
    add x2, x2, $2@PAGEOFF
    bl _rush_host_library
    cbnz x0, Lmt_init_done
.endm

.section __TEXT,__cstring,cstring_literals
Lmt_objc_path: .asciz "/usr/lib/libobjc.A.dylib"
Lmt_foundation_path: .asciz "/System/Library/Frameworks/Foundation.framework/Foundation"
Lmt_path: .asciz "/System/Library/Frameworks/Metal.framework/Metal"
Lmt_options_class: .asciz "MTLCompileOptions"
Lmt_string_class: .asciz "NSString"
.section __DATA,__bss
.p2align 4
Lmt_objc: .space 8
Lmt_foundation: .space 8
Lmt_lib: .space 8
Lmt_ready: .space 8
Lmt_generation: .space 8
Lmt_message: .space 2048
// 2048 slots of 64 bytes. [id,kind,owner,object,size,queue|bytes|lanes,
// required buffer mask, minimum binding sizes].
Lmt_slots: .space 131072
.section __DATA_CONST,__const
.p2align 3
Lmt_objc_api:
    HOST_SYMBOL sel_registerName
    HOST_SYMBOL objc_getClass
    HOST_SYMBOL objc_msgSend
    HOST_SYMBOL objc_release
    HOST_SYMBOL objc_autoreleasePoolPush
    HOST_SYMBOL objc_autoreleasePoolPop
    .quad 0
Lmt_foundation_api:
    .quad 0
Lmt_api:
    HOST_SYMBOL MTLCreateSystemDefaultDevice
    .quad 0
Lmt_selectors:
    MTL_SELECTOR new, new
    MTL_SELECTOR fast, setFastMathEnabled:
    MTL_SELECTOR alloc, alloc
    MTL_SELECTOR string, initWithBytes:length:encoding:
    MTL_SELECTOR utf8, UTF8String
    MTL_SELECTOR description, localizedDescription
    MTL_SELECTOR name, name
    MTL_SELECTOR working, recommendedMaxWorkingSetSize
    MTL_SELECTOR maximum, maxBufferLength
    MTL_SELECTOR unified, hasUnifiedMemory
    MTL_SELECTOR queue, newCommandQueue
    MTL_SELECTOR buffer, newBufferWithLength:options:
    MTL_SELECTOR bytes, contents
    MTL_SELECTOR library, newLibraryWithSource:options:error:
    MTL_SELECTOR function, newFunctionWithName:
    MTL_SELECTOR pipeline, newComputePipelineStateWithFunction:options:reflection:error:
    MTL_SELECTOR threads, maxTotalThreadsPerThreadgroup
    MTL_SELECTOR lanes, threadExecutionWidth
    MTL_SELECTOR args, arguments
    MTL_SELECTOR count, count
    MTL_SELECTOR lookup, objectAtIndex:
    MTL_SELECTOR active, isActive
    MTL_SELECTOR kind, type
    MTL_SELECTOR index, index
    MTL_SELECTOR required, bufferDataSize
    MTL_SELECTOR command, commandBuffer
    MTL_SELECTOR encoder, computeCommandEncoder
    MTL_SELECTOR state, setComputePipelineState:
    MTL_SELECTOR bind, setBuffer:offset:atIndex:
    MTL_SELECTOR dispatch, dispatchThreads:threadsPerThreadgroup:
    MTL_SELECTOR finish, endEncoding
    MTL_SELECTOR commit, commit
    MTL_SELECTOR wait, waitUntilCompleted
    MTL_SELECTOR status, status
    MTL_SELECTOR error, error
    MTL_SELECTOR retain, retain
    .quad 0

.text
.p2align 2
Lmt_init:
    adrp x9, Lmt_ready@PAGE
    ldr x9, [x9, Lmt_ready@PAGEOFF]
    cbnz x9, 3f
    stp x29, x30, [sp, #-32]!
    stp x20, x21, [sp, #16]
    MTL_RESOLVE Lmt_objc_path, Lmt_objc_api, Lmt_objc
    MTL_RESOLVE Lmt_foundation_path, Lmt_foundation_api, Lmt_foundation
    MTL_RESOLVE Lmt_path, Lmt_api, Lmt_lib
    adrp x20, Lmt_selectors@PAGE
    add x20, x20, Lmt_selectors@PAGEOFF
1:
    ldr x0, [x20]
    cbz x0, 2f
    ldr x21, [x20, #8]
    bl Lcall_sel_registerName
    str x0, [x21]
    add x20, x20, #16
    b 1b
2:
    adrp x9, Lmt_ready@PAGE
    mov x10, #1
    str x10, [x9, Lmt_ready@PAGEOFF]
    mov x0, #0
Lmt_init_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
3:
    mov x0, #0
    ret

// Reserve before creating native resources. KIND is published last.
// The generation rejects stale handles even when an address is reused.
Lmt_reserve:
    adrp x0, Lmt_slots@PAGE
    add x0, x0, Lmt_slots@PAGEOFF
    mov x8, #0
1:
    ldr x9, [x0]
    cbz x9, 2f
    add x8, x8, #1
    add x0, x0, #64
    cmp x8, #2048
    b.lo 1b
    mov x0, #0
    ret
2:
    adrp x9, Lmt_generation@PAGE
    ldr x10, [x9, Lmt_generation@PAGEOFF]
    add x10, x10, #1
    str x10, [x9, Lmt_generation@PAGEOFF]
    orr x8, x8, x10, lsl #11
    stp x8, xzr, [x0]
    stp xzr, xzr, [x0, #16]
    stp xzr, xzr, [x0, #32]
    stp xzr, xzr, [x0, #48]
    ret

Lmt_find:
    cbz x0, 1f
    adrp x9, Lmt_slots@PAGE
    add x9, x9, Lmt_slots@PAGEOFF
    and x10, x0, #2047
    add x9, x9, x10, lsl #6
    ldr x10, [x9]
    cmp x10, x0
    csel x0, x9, xzr, eq
1:
    ret
Lmt_device:
    mov x12, x30
    bl Lmt_find
    cbz x0, 1f
    ldr x10, [x0, #8]
    cmp x10, #1
    csel x0, x0, xzr, eq
1:
    ret x12
Lmt_drop:
    stp x20, x30, [sp, #-16]!
    mov x20, x0
    ldr x9, [x20, #8]
    cmp x9, #1
    b.ne 1f
    ldr x0, [x20, #40]
    bl Lcall_objc_release
1:
    ldr x0, [x20, #56]
    cbz x0, 2f
    bl _free
2:
    ldr x0, [x20, #24]
    bl Lcall_objc_release
    stp xzr, xzr, [x20]
    ldp x20, x30, [sp], #16
    ret
// x0 is a device ID, or 0 on shutdown. Drop children before queues.
Lmt_children:
    stp x29, x30, [sp, #-48]!
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x20, x0
    adrp x21, Lmt_slots@PAGE
    add x21, x21, Lmt_slots@PAGEOFF
    mov x22, #2048
1:
    ldp x8, x9, [x21]
    cbz x8, 2f
    cmp x9, #1
    b.eq 2f
    cbz x20, 3f
    ldr x10, [x21, #16]
    cmp x10, x20
    b.ne 2f
3:
    mov x0, x21
    bl Lmt_drop
2:
    add x21, x21, #64
    subs x22, x22, #1
    b.ne 1b
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.globl _rush_mtl_destroy
_rush_mtl_destroy:
    adrp x9, Lmt_ready@PAGE
    ldr x9, [x9, Lmt_ready@PAGEOFF]
    cbz x9, 3f
    MTL_SAVE
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x0, #0
    bl Lmt_children
    adrp x20, Lmt_slots@PAGE
    add x20, x20, Lmt_slots@PAGEOFF
    mov x21, #2048
1:
    ldr x9, [x20]
    cbz x9, 2f
    mov x0, x20
    bl Lmt_drop
2:
    add x20, x20, #64
    subs x21, x21, #1
    b.ne 1b
    mov x0, x28
    bl Lcall_objc_autoreleasePoolPop
    MTL_RETURN
3:
    ret

.globl _rush_io_mtl_open
_rush_io_mtl_open:
    cbnz x19, Lmt_bad
    MTL_SAVE
    bl Lmt_init
    cbnz x0, Lmt_unavailable
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-19
    bl Lmt_reserve
    cbz x0, Lmt_pop
    mov x20, x0
    bl Lcall_MTLCreateSystemDefaultDevice
    cbz x0, Lmt_forget
    str x0, [x20, #24]
    MTL_SEND queue
    cbz x0, Lmt_release
    str x0, [x20, #40]
    ldr x0, [x20, #24]
    MTL_SEND working
    str x0, [x20, #32]
    mov x9, #1
    str x9, [x20, #8]
    ldr x27, [x20]
    b Lmt_pop
Lmt_unavailable:
    mov x0, #-19
    MTL_RETURN
Lmt_release:
    ldr x0, [x20, #24]
    bl Lcall_objc_release
Lmt_forget:
    str xzr, [x20]
Lmt_pop:
    mov x0, x28
    bl Lcall_objc_autoreleasePoolPop
    mov x0, x27
    MTL_RETURN
Lmt_bad:
    mov x0, #-22
    ret
Lmt_invalid:
    mov x0, #-22
    MTL_RETURN

.globl _rush_io_mtl_close
_rush_io_mtl_close:
    cbnz x19, Lmt_bad
    MTL_SAVE
    bl Lmt_find
    cbz x0, Lmt_invalid
    mov x20, x0
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    ldr x9, [x20, #8]
    cmp x9, #1
    b.ne 1f
    ldr x0, [x20]
    bl Lmt_children
1:
    mov x0, x20
    bl Lmt_drop
    mov x27, #0
    b Lmt_pop

.globl _rush_io_mtl_name
_rush_io_mtl_name:
    cbnz x19, Lmt_empty
    MTL_SAVE
    bl Lmt_device
    cbz x0, 1f
    ldr x20, [x0, #24]
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x0, x20
    MTL_SEND name
    MTL_SEND utf8
    bl _rush_copy_c_string
    mov x27, x0
    b Lmt_pop
1:
    ldp x29, x30, [sp], #160
Lmt_empty:
    mov x0, #0
    b _rush_io_string
.globl _rush_io_mtl_error
_rush_io_mtl_error:
    cbnz x19, Lmt_empty
    adrp x0, Lmt_message@PAGE
    add x0, x0, Lmt_message@PAGEOFF
    b _rush_copy_c_string
Lmt_capture:
    cbz x0, 1f
    stp x29, x30, [sp, #-16]!
    MTL_SEND description
    MTL_SEND utf8
    mov x1, x0
    adrp x0, Lmt_message@PAGE
    add x0, x0, Lmt_message@PAGEOFF
    mov x2, #2048
    bl _strlcpy
    ldp x29, x30, [sp], #16
1:
    ret
.globl _rush_io_mtl_info
_rush_io_mtl_info:
    cbnz x19, Lmt_bad
    stp x1, x30, [sp, #-16]!
    bl Lmt_find
    ldp x1, x30, [sp], #16
    cbz x0, Lmt_bad
    ldr x9, [x0, #8]
    cbz x1, 1f
    cmp x1, #1
    b.eq 2f
    cmp x1, #2
    b.eq 3f
    cmp x1, #3
    b.eq 4f
    cmp x1, #5
    b.eq 5f
    cmp x1, #4
    b.ne Lmt_bad
    ldr x0, [x0, #16]
    ret
1:
    mov x0, x9
    ret
2:
    ldr x0, [x0, #32]
    ret
3:
    cmp x9, #1
    b.ne Lmt_bad
    ldr x0, [x0, #24]
    adrp x1, Lms_value_maximum@PAGE
    ldr x1, [x1, Lms_value_maximum@PAGEOFF]
    b Lcall_objc_msgSend
4:
    cmp x9, #3
    b.ne Lmt_bad
    ldr x0, [x0, #40]
    ret

5:
    cmp x9, #1
    b.ne Lmt_bad
    ldr x0, [x0, #24]
    adrp x1, Lms_value_unified@PAGE
    ldr x1, [x1, Lms_value_unified@PAGEOFF]
    b Lcall_objc_msgSend

#include "metal_commands.inc"
