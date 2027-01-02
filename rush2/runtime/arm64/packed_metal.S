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


#define MTL_LIMIT 2048
#define MTL_BINDINGS 31
#define MTL_PAGE 16384
#define MTL_BUFFER_LIMIT (256*1024*1024)
#define MTL_BUDGET (1024*1024*1024)
#define MTL_VIEW_LIMIT (MTL_BUDGET/MTL_PAGE)
#define MTL_VIEW_BYTES 32
#define MTL_PENDING 48
#define MTL_VIEW 56
#define MTL_FRAME (160+256)

.macro MTL_PAGE_BYTES
    mov $2, #(MTL_PAGE-1)
    add $0, $1, $2
    and $0, $0, #-MTL_PAGE
.endm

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
    stp x29, x30, [sp, #-MTL_FRAME]!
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
    ldp x29, x30, [sp], #MTL_FRAME
    ret
.endm
.macro MTL_RESOLVE
    adrp x0, $0@PAGE
    add x0, x0, $0@PAGEOFF
    adrp x1, $1@PAGE
    add x1, x1, $1@PAGEOFF
    adrp x2, $2@PAGE
    add x2, x2, $2@PAGEOFF
    bl _rk_host_library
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
Lmt_count: .space 8
Lmt_free: .space 8
Lmt_used: .space 8
Lmt_view_count: .space 8
Lmt_message: .space 2048
// [id,kind,owner,object,size,queue|bytes|lanes,mask|pending,bindings|view].
// Each pipeline or fence borrows its slot's own 256-byte binding table.
Lmt_slots: .space MTL_LIMIT*64
Lmt_bindings: .space MTL_LIMIT*256
// One RushBuf plus the owning MTLBuffer per viewed allocation. Closing
// a handle never invalidates its views. Only execution teardown reuses them.
Lmt_views: .space MTL_VIEW_LIMIT*MTL_VIEW_BYTES
Lmt_empty_bytes: .space 16
.section __DATA_CONST,__const
.p2align 3
Lmt_empty_view: .quad Lmt_empty_bytes, 0, 0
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
    adrp x9, Lmt_generation@PAGE
    ldr x10, [x9, Lmt_generation@PAGEOFF]
    add x10, x10, #1
    lsr x11, x10, #52
    cbnz x11, 3f
    adrp x11, Lmt_free@PAGE
    ldr x0, [x11, Lmt_free@PAGEOFF]
    adrp x12, Lmt_slots@PAGE
    add x12, x12, Lmt_slots@PAGEOFF
    cbz x0, 1f
    ldr x8, [x0, #16]
    str x8, [x11, Lmt_free@PAGEOFF]
    sub x8, x0, x12
    lsr x8, x8, #6
    b 2f
1:
    adrp x11, Lmt_count@PAGE
    ldr x8, [x11, Lmt_count@PAGEOFF]
    cmp x8, #MTL_LIMIT
    b.hs 3f
    add x0, x12, x8, lsl #6
    add x12, x8, #1
    str x12, [x11, Lmt_count@PAGEOFF]
2:
    str x10, [x9, Lmt_generation@PAGEOFF]
    orr x8, x8, x10, lsl #11
    stp x8, xzr, [x0]
    stp xzr, xzr, [x0, #16]
    stp xzr, xzr, [x0, #32]
    stp xzr, xzr, [x0, #48]
    ret
3:
    mov x0, #0
    ret

// x0 = unpublished or retired slot. Reuse only through Lmt_reserve.
Lmt_discard:
    adrp x9, Lmt_free@PAGE
    ldr x10, [x9, Lmt_free@PAGEOFF]
    stp xzr, xzr, [x0]
    str x10, [x0, #16]
    str x0, [x9, Lmt_free@PAGEOFF]
    ret

Lmt_binding_table:
    ldr x8, [x0]
    and x8, x8, #(MTL_LIMIT-1)
    adrp x9, Lmt_bindings@PAGE
    add x9, x9, Lmt_bindings@PAGEOFF
    add x9, x9, x8, lsl #8
    str x9, [x0, #56]
    mov x0, x9
    ret

Lmt_find:
    cbz x0, 1f
    adrp x9, Lmt_slots@PAGE
    add x9, x9, Lmt_slots@PAGEOFF
    and x10, x0, #(MTL_LIMIT-1)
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
    b 2f
1:
    cmp x9, #2
    b.ne 2f
    ldr x8, [x20, #MTL_VIEW]
    cbnz x8, 3f
    ldr x8, [x20, #32]
    MTL_PAGE_BYTES x8, x8, x9
    adrp x9, Lmt_used@PAGE
    ldr x10, [x9, Lmt_used@PAGEOFF]
    sub x10, x10, x8
    str x10, [x9, Lmt_used@PAGEOFF]
2:
    ldr x0, [x20, #24]
    bl Lcall_objc_release
3:
    mov x0, x20
    ldp x20, x30, [sp], #16
    b Lmt_discard
// x0 is a device ID, or 0 on shutdown. Drain every fence before
// releasing buffers. Owner zero also includes the command queues.
Lmt_children:
    stp x29, x30, [sp, #-48]!
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x23, #4
4:
    adrp x22, Lmt_count@PAGE
    ldr x22, [x22, Lmt_count@PAGEOFF]
    cbz x22, 5f
    adrp x21, Lmt_slots@PAGE
    add x21, x21, Lmt_slots@PAGEOFF
1:
    ldr x9, [x21, #8]
    cmp x9, x23
    b.ne 2f
    cbz x20, 3f
    ldr x10, [x21, #16]
    cmp x10, x20
    b.ne 2f
3:
    mov x0, x21
    cmp x23, #4
    b.ne 6f
    bl Lmt_complete
    b 2f
6:
    bl Lmt_drop
2:
    add x21, x21, #64
    subs x22, x22, #1
    b.ne 1b
    subs x23, x23, #1
    b.ne 4b
5:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.globl _rk_mtl_destroy
_rk_mtl_destroy:
    REQUIRE_OWNER Lrk_denied
    stp x29, x30, [sp, #-16]!
    bl Lrk_clear
    ldp x29, x30, [sp], #16
    adrp x9, Lmt_count@PAGE
    ldr x9, [x9, Lmt_count@PAGEOFF]
    cbz x9, 3f
    MTL_SAVE
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x0, #0
    bl Lmt_children
    adrp x20, Lmt_views@PAGE
    add x20, x20, Lmt_views@PAGEOFF
    adrp x21, Lmt_view_count@PAGE
    ldr x21, [x21, Lmt_view_count@PAGEOFF]
    cbz x21, 2f
1:
    ldr x0, [x20, #BUF_SIZE]
    bl Lcall_objc_release
    add x20, x20, #MTL_VIEW_BYTES
    subs x21, x21, #1
    b.ne 1b
2:
    adrp x9, Lmt_count@PAGE
    str xzr, [x9, Lmt_count@PAGEOFF]
    adrp x9, Lmt_free@PAGE
    str xzr, [x9, Lmt_free@PAGEOFF]
    adrp x9, Lmt_view_count@PAGE
    str xzr, [x9, Lmt_view_count@PAGEOFF]
    adrp x9, Lmt_used@PAGE
    str xzr, [x9, Lmt_used@PAGEOFF]
    adrp x9, Lmt_message@PAGE
    strb wzr, [x9, Lmt_message@PAGEOFF]
    mov x0, x28
    bl Lcall_objc_autoreleasePoolPop
    MTL_RETURN
3:
    ret

.globl _rk_io_mtl_open
_rk_io_mtl_open:
    REQUIRE_OWNER Lmt_bad
    MTL_SAVE
    bl Lmt_init
    cbnz x0, Lmt_unavailable
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-12
    bl Lmt_reserve
    cbz x0, Lmt_pop
    mov x27, #-19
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
    mov x0, x20
    bl Lmt_discard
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

.globl _rk_io_mtl_close
_rk_io_mtl_close:
    REQUIRE_OWNER Lmt_bad
    MTL_SAVE
    bl Lmt_find
    cbz x0, Lmt_invalid
    mov x20, x0
    ldr x9, [x20, #8]
    cmp x9, #4
    b.eq Lmt_wait_fence
    cmp x9, #2
    b.ne 2f
    ldr x8, [x20, #MTL_PENDING]
    cbnz x8, Lmt_invalid
2:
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

.globl _rk_io_mtl_name
_rk_io_mtl_name:
    REQUIRE_OWNER Lmt_empty
    MTL_SAVE
    bl Lmt_device
    cbz x0, 1f
    ldr x20, [x0, #24]
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x0, x20
    MTL_SEND name
    MTL_SEND utf8
    bl Lrk_copy
    mov x27, x0
    b Lmt_pop
1:
    ldp x29, x30, [sp], #MTL_FRAME
Lmt_empty:
    mov x0, #0
    b Lrk_empty_result
.globl _rk_io_mtl_error
_rk_io_mtl_error:
    REQUIRE_OWNER Lmt_empty
    adrp x0, Lmt_message@PAGE
    add x0, x0, Lmt_message@PAGEOFF
    b Lrk_copy
Lmt_capture:
    cbz x0, 1f
    stp x29, x30, [sp, #-16]!
    MTL_SEND description
    MTL_SEND utf8
    cbz x0, 2f
    mov x1, x0
    adrp x0, Lmt_message@PAGE
    add x0, x0, Lmt_message@PAGEOFF
    mov x2, #2048
    bl _strlcpy
2:
    ldp x29, x30, [sp], #16
1:
    ret
.globl _rk_io_mtl_info
_rk_io_mtl_info:
    REQUIRE_OWNER Lmt_bad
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

// Shared memory is owned by Metal, never by a Rush request region.
// Copy boundaries are explicit so no command can observe a reset arena.
.globl _rk_io_mtl_buffer
_rk_io_mtl_buffer:
    REQUIRE_OWNER Lmt_bad
    cbz x1, Lmt_bad
    mov x9, #MTL_BUFFER_LIMIT
    cmp x1, x9
    b.hi Lmt_bad
    MTL_SAVE
    mov x21, x1
    bl Lmt_device
    cbz x0, Lmt_invalid
    mov x22, x0
    ldr x0, [x22, #24]
    MTL_SEND maximum
    cmp x21, x0
    b.hi Lmt_invalid
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-12
    MTL_PAGE_BYTES x23, x21, x9
    adrp x9, Lmt_used@PAGE
    ldr x9, [x9, Lmt_used@PAGEOFF]
    add x23, x23, x9
    mov x9, #MTL_BUDGET
    cmp x23, x9
    b.hi Lmt_pop
    bl Lmt_reserve
    cbz x0, Lmt_pop
    mov x20, x0
    ldr x0, [x22, #24]
    mov x2, x21
    mov x3, #0
    MTL_SEND buffer
    cbz x0, Lmt_forget
    str x0, [x20, #24]
    MTL_SEND bytes
    cbz x0, Lmt_release
    adrp x9, Lmt_used@PAGE
    str x23, [x9, Lmt_used@PAGEOFF]
    stp x21, x0, [x20, #32]
    ldr x9, [x22]
    mov x8, #2
    stp x8, x9, [x20, #8]
    ldr x27, [x20]
    b Lmt_pop

// (buffer, buffer_offset, bytes, host_offset, len) -> count or -22
.globl _rk_io_mtl_upload
_rk_io_mtl_upload:
    mov x11, #0
    b Lmt_transfer
.globl _rk_io_mtl_read
_rk_io_mtl_read:
    mov x11, #1
Lmt_transfer:
    REQUIRE_OWNER Lmt_bad
    cbz x2, Lmt_bad
    stp x29, x30, [sp, #-16]!
    bl Lmt_find
    ldp x29, x30, [sp], #16
    cbz x0, Lmt_bad
    ldr x8, [x0, #8]
    cmp x8, #2
    b.ne Lmt_bad
    ldr x8, [x0, #MTL_PENDING]
    cbnz x8, Lmt_bad
    ldp x8, x9, [x0, #32]
    subs x8, x8, x1
    b.lo Lmt_bad
    cmp x4, x8
    b.hi Lmt_bad
    ldr x8, [x2, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lmt_bad
    ldp x10, x8, [x2]
    subs x8, x8, x3
    b.lo Lmt_bad
    cmp x4, x8
    b.hi Lmt_bad
    add x9, x9, x1
    add x10, x10, x3
    cmp x11, #1
    csel x0, x10, x9, eq
    csel x1, x9, x10, eq
    mov x2, x4
    stp x4, x30, [sp, #-16]!
    cbz x2, 1f
    bl _memmove
1:
    ldp x0, x30, [sp], #16
    ret

// Convert a counted Rush string without accepting implicit C truncation.
Lmt_ns_string:
    stp x20, x30, [sp, #-16]!
    mov x20, x0
    adrp x0, Lmt_string_class@PAGE
    add x0, x0, Lmt_string_class@PAGEOFF
    bl Lcall_objc_getClass
    MTL_SEND alloc
    add x2, x20, #STR_DATA_OFF
    ldr x3, [x20, #STR_LEN_OFF]
    mov x4, #4
    MTL_SEND string
    ldp x20, x30, [sp], #16
    ret

// Accept only active storage/constant buffer bindings. Save alignment-
// independent minimum byte counts for a later bounds check at dispatch.
// x0 = retained slot, x1 = autoreleased pipeline reflection.
Lmt_reflect:
    MTL_SAVE
    mov x20, x0
    mov x21, x1
    bl Lmt_binding_table
    mov x22, x0
    // A recycled fence table can contain native slot pointers. Clear
    // all entries, including gaps left by inactive shader arguments.
    movi v0.16b, #0
    mov x8, #8
4:
    stp q0, q0, [x0], #32
    subs x8, x8, #1
    b.ne 4b
    mov x0, x21
    MTL_SEND args
    cbz x0, Lmt_invalid
    mov x21, x0
    MTL_SEND count
    mov x23, x0
    mov x24, #0
    mov x25, #0
1:
    cmp x24, x23
    b.hs 3f
    mov x0, x21
    mov x2, x24
    MTL_SEND lookup
    mov x26, x0
    MTL_SEND active
    tbz w0, #0, 2f
    mov x0, x26
    MTL_SEND kind
    cbnz x0, Lmt_invalid
    mov x0, x26
    MTL_SEND index
    cmp x0, #MTL_BINDINGS
    b.hs Lmt_invalid
    mov x27, x0
    mov x8, #1
    lsl x8, x8, x27
    orr x25, x25, x8
    mov x0, x26
    MTL_SEND required
    str x0, [x22, x27, lsl #3]
2:
    add x24, x24, #1
    b 1b
3:
    str x25, [x20, #48]
    mov x0, #0
    MTL_RETURN

.globl _rk_io_mtl_compile
_rk_io_mtl_compile:
    REQUIRE_OWNER Lmt_bad
    cbz x1, Lmt_bad
    cbz x2, Lmt_bad
    MTL_SAVE
    mov x22, x1
    mov x23, x2
    bl Lmt_device
    cbz x0, Lmt_invalid
    mov x21, x0
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-12
    bl Lmt_reserve
    cbz x0, Lmt_pop
    mov x20, x0
    mov x24, #0
    mov x25, #0
    mov x26, #0
    mov x27, #-22
    adrp x9, Lmt_message@PAGE
    strb wzr, [x9, Lmt_message@PAGEOFF]
    stp xzr, xzr, [sp, #96]
    mov x0, x22
    bl Lmt_ns_string
    mov x22, x0
    mov x0, x23
    bl Lmt_ns_string
    mov x23, x0
    cbz x22, Lmt_compile_error
    cbz x23, Lmt_compile_error
    adrp x0, Lmt_options_class@PAGE
    add x0, x0, Lmt_options_class@PAGEOFF
    bl Lcall_objc_getClass
    MTL_SEND new
    mov x26, x0
    mov x2, #0
    MTL_SEND fast
    ldr x0, [x21, #24]
    mov x2, x22
    mov x3, x26
    add x4, sp, #96
    MTL_SEND library
    cbz x0, Lmt_compile_error
    mov x24, x0
    mov x2, x23
    MTL_SEND function
    cbz x0, Lmt_compile_error
    mov x25, x0
    ldr x0, [x21, #24]
    mov x2, x25
    mov x3, #3
    add x4, sp, #104
    add x5, sp, #96
    MTL_SEND pipeline
    cbz x0, Lmt_compile_error
    str x0, [x20, #24]
    MTL_SEND threads
    str x0, [x20, #32]
    ldr x0, [x20, #24]
    MTL_SEND lanes
    str x0, [x20, #40]
    mov x0, x20
    ldr x1, [sp, #104]
    bl Lmt_reflect
    cbnz x0, Lmt_compile_error
    mov x8, #3
    ldr x9, [x21]
    stp x8, x9, [x20, #8]
    ldr x27, [x20]
    b Lmt_compile_drop
Lmt_compile_error:
    ldr x0, [sp, #96]
    bl Lmt_capture
    mov x0, x20
    bl Lmt_drop
Lmt_compile_drop:
    mov x0, x22
    bl Lcall_objc_release
    mov x0, x23
    bl Lcall_objc_release
    mov x0, x24
    bl Lcall_objc_release
    mov x0, x25
    bl Lcall_objc_release
    mov x0, x26
    bl Lcall_objc_release
    b Lmt_pop

// (pipeline, buffer_ids, threads_x, threads_y, threads_z, group_width).
// AAPCS64 passes each 24-byte MTLSize by address. Check all resources,
// including the device owner, before creating a command buffer.
.globl _rk_io_mtl_dispatch_async
_rk_io_mtl_dispatch_async:
    mov x15, #1
    b Lmt_run_common

.globl _rk_io_mtl_run
_rk_io_mtl_run:
    mov x15, #0
Lmt_run_common:
    REQUIRE_OWNER Lmt_bad
    cbz x1, Lmt_bad
    cbz x2, Lmt_bad
    cbz x3, Lmt_bad
    cbz x4, Lmt_bad
    cbz x5, Lmt_bad
    orr x9, x2, x3
    orr x9, x9, x4
    lsr x9, x9, #31
    cbnz x9, Lmt_bad
    mul x9, x2, x3
    lsr x10, x9, #31
    cbnz x10, Lmt_bad
    mul x9, x9, x4
    lsr x10, x9, #31
    cbnz x10, Lmt_bad
    MTL_SAVE
    str x15, [sp, #152]
    stp x2, x3, [sp, #96]
    str x4, [sp, #112]
    mov x9, #1
    stp x5, x9, [sp, #128]
    str x9, [sp, #144]
    ldp x21, x22, [x1]
    cmp x22, #MTL_BINDINGS
    b.hi Lmt_invalid
    bl Lmt_find
    cbz x0, Lmt_invalid
    mov x20, x0
    ldr x8, [x20, #8]
    cmp x8, #3
    b.ne Lmt_invalid
    ldr x9, [x20, #32]
    cmp x5, x9
    b.hi Lmt_invalid
    ldr x8, [x20, #48]
    lsr x8, x8, x22
    cbnz x8, Lmt_invalid
    ldr x0, [x20, #16]
    bl Lmt_device
    cbz x0, Lmt_invalid
    mov x23, x0
    // Read the caller's IDs exactly once. Only private, checked slots
    // are used to encode a command and later retire its bindings.
    add x26, sp, #160
    mov x24, #0
1:
    cmp x24, x22
    b.hs 2f
    ldr x0, [x21, x24, lsl #3]
    bl Lmt_find
    cbz x0, Lmt_invalid
    ldp x8, x9, [x0, #8]
    cmp x8, #2
    b.ne Lmt_invalid
    ldr x8, [x23]
    cmp x8, x9
    b.ne Lmt_invalid
    ldr x8, [x20, #56]
    ldr x9, [x8, x24, lsl #3]
    ldr x10, [x0, #32]
    cmp x9, x10
    b.hi Lmt_invalid
    ldr x8, [x0, #MTL_PENDING]
    cbnz x8, Lmt_invalid
    str x0, [x26, x24, lsl #3]
    add x24, x24, #1
    b 1b
2:
    // Synchronous work borrows the private snapshot even at capacity.
    // Async must have a durable fence before issuing work to Metal.
    ldr x21, [sp, #152]
    cbz x21, 3f
    bl Lmt_reserve
    cbz x0, Lmt_queue_full
    mov x21, x0
    ldr x9, [x23]
    str x9, [x21, #16]
    str x22, [x21, #32]
    bl Lmt_binding_table
3:
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-5
    adrp x9, Lmt_message@PAGE
    strb wzr, [x9, Lmt_message@PAGEOFF]
    ldr x0, [x23, #40]
    MTL_SEND command
    cbz x0, Lmt_encode_error
    mov x25, x0
    MTL_SEND encoder
    cbz x0, Lmt_encode_error
    mov x23, x0
    ldr x2, [x20, #24]
    MTL_SEND state
    mov x24, #0
4:
    cmp x24, x22
    b.hs 6f
    ldr x8, [x26, x24, lsl #3]
    cbz x21, 5f
    ldr x9, [x21, #56]
    str x8, [x9, x24, lsl #3]
    // Aliased arguments each own one pending reference.
    ldr x9, [x8, #MTL_PENDING]
    add x9, x9, #1
    str x9, [x8, #MTL_PENDING]
5:
    ldr x2, [x8, #24]
    mov x0, x23
    mov x3, #0
    mov x4, x24
    MTL_SEND bind
    add x24, x24, #1
    b 4b
6:
    mov x0, x23
    add x2, sp, #96
    add x3, sp, #128
    MTL_SEND dispatch
    mov x0, x23
    MTL_SEND finish
    cbz x21, 7f
    mov x0, x25
    MTL_SEND retain
    str x25, [x21, #24]
    mov x8, #4
    str x8, [x21, #8]
7:
    mov x0, x25
    MTL_SEND commit
    cbz x21, 8f
    ldr x27, [x21]
    b Lmt_pop
8:
    mov x0, x25
    bl Lmt_wait_command
    mov x27, x0
    b Lmt_pop
Lmt_queue_full:
    mov x0, #-12
    MTL_RETURN
Lmt_encode_error:
    cbz x21, Lmt_pop
    mov x0, x21
    bl Lmt_discard
    b Lmt_pop

// A failed command still needs to release all pending references.
Lmt_wait_command:
    stp x20, x30, [sp, #-16]!
    mov x20, x0
    MTL_SEND wait
    mov x0, x20
    MTL_SEND status
    cmp x0, #4
    b.eq 1f
    mov x0, x20
    MTL_SEND error
    bl Lmt_capture
    mov x0, #-5
    b 2f
1:
    mov x0, #0
2:
    ldp x20, x30, [sp], #16
    ret

// x0 = fence slot. Called under an autorelease pool by wait, close
// and shutdown, before any buffer slots can be reused.
Lmt_complete:
    stp x20, x30, [sp, #-32]!
    str x21, [sp, #16]
    mov x20, x0
    ldr x0, [x20, #24]
    MTL_SEND status
    mov x21, #0
    cmp x0, #4
    b.eq 1f
    ldr x0, [x20, #24]
    bl Lmt_wait_command
    mov x21, x0
1:
    ldr x8, [x20, #32]
    ldr x9, [x20, #56]
    cbz x8, 3f
2:
    ldr x10, [x9], #8
    ldr x11, [x10, #MTL_PENDING]
    sub x11, x11, #1
    str x11, [x10, #MTL_PENDING]
    subs x8, x8, #1
    b.ne 2b
3:
    mov x0, x20
    bl Lmt_drop
    mov x0, x21
    ldr x21, [sp, #16]
    ldp x20, x30, [sp], #32
    ret

.globl _rk_io_mtl_wait
_rk_io_mtl_wait:
    REQUIRE_OWNER Lmt_bad
    MTL_SAVE
    bl Lmt_find
    cbz x0, Lmt_invalid
    mov x20, x0
    ldr x8, [x20, #8]
    cmp x8, #4
    b.ne Lmt_invalid
Lmt_wait_fence:
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x0, x20
    bl Lmt_complete
    mov x27, x0
    b Lmt_pop

// The first view takes ownership of the slot's MTLBuffer until teardown.
// i64 and f64 share a descriptor. Reject incompatible element widths.
.globl _rk_io_mtl_view_i64
.globl _rk_io_mtl_view_f64
_rk_io_mtl_view_i64:
_rk_io_mtl_view_f64:
    mov x11, #8
    b Lmt_view_common

.globl _rk_io_mtl_view_u8
_rk_io_mtl_view_u8:
    mov x11, #1
Lmt_view_common:
    REQUIRE_OWNER Lmt_view_null
    stp x29, x30, [sp, #-16]!
    bl Lmt_find
    ldp x29, x30, [sp], #16
    cbz x0, Lmt_view_null
    ldr x8, [x0, #8]
    cmp x8, #2
    b.ne Lmt_view_null
    ldr x8, [x0, #MTL_PENDING]
    cbnz x8, Lmt_view_null
    ldr x8, [x0, #MTL_VIEW]
    cbz x8, 1f
    ldr x9, [x8, #BUF_ES_OFF]
    cmp x9, x11
    b.ne Lmt_view_null
    mov x0, x8
    ret
1:
    adrp x9, Lmt_view_count@PAGE
    ldr x10, [x9, Lmt_view_count@PAGEOFF]
    cmp x10, #MTL_VIEW_LIMIT
    b.hs Lmt_view_null
    adrp x8, Lmt_views@PAGE
    add x8, x8, Lmt_views@PAGEOFF
    add x8, x8, x10, lsl #5
    add x10, x10, #1
    str x10, [x9, Lmt_view_count@PAGEOFF]
    ldp x9, x10, [x0, #32]
    cmp x11, #8
    lsr x12, x9, #3
    csel x9, x12, x9, eq
    stp x10, x9, [x8]
    ldr x12, [x0, #24]
    stp x11, x12, [x8, #BUF_ES_OFF]
    str x8, [x0, #MTL_VIEW]
    mov x0, x8
    ret
Lmt_view_null:
    // len() reads the header directly, including on a failed lookup.
    adrp x0, Lmt_empty_view@PAGE
    add x0, x0, Lmt_empty_view@PAGEOFF
    ret
#endif
