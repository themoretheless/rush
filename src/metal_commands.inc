// Shared memory is owned by Metal, never by a Rush request region.
// Copy boundaries are explicit so no command can observe a reset arena.
.globl _rush_io_mtl_buffer
_rush_io_mtl_buffer:
    cbnz x19, Lmt_bad
    cbz x1, Lmt_bad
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
    stp x21, x0, [x20, #32]
    ldr x9, [x22]
    mov x8, #2
    stp x8, x9, [x20, #8]
    ldr x27, [x20]
    b Lmt_pop

// (buffer, buffer_offset, bytes, host_offset, len) -> count or -22
.globl _rush_io_mtl_upload
_rush_io_mtl_upload:
    mov x11, #0
    b Lmt_transfer
.globl _rush_io_mtl_read
_rush_io_mtl_read:
    mov x11, #1
Lmt_transfer:
    cbnz x19, Lmt_bad
    cbz x2, Lmt_bad
    stp x29, x30, [sp, #-16]!
    bl Lmt_find
    ldp x29, x30, [sp], #16
    cbz x0, Lmt_bad
    ldr x8, [x0, #8]
    cmp x8, #2
    b.ne Lmt_bad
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
    bl _memcpy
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
    mov x0, #31
    mov x1, #8
    bl _calloc
    cbz x0, Lmt_invalid
    mov x22, x0
    str x0, [x20, #56]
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
    cmp x0, #31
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

.globl _rush_io_mtl_compile
_rush_io_mtl_compile:
    cbnz x19, Lmt_bad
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
.globl _rush_io_mtl_dispatch_async
_rush_io_mtl_dispatch_async:
    mov x15, #1
    b Lmt_run_common

.globl _rush_io_mtl_run
_rush_io_mtl_run:
    mov x15, #0
Lmt_run_common:
    cbnz x19, Lmt_bad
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
    cmp x22, #31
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
    add x24, x24, #1
    b 1b
2:
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-5
    adrp x9, Lmt_message@PAGE
    strb wzr, [x9, Lmt_message@PAGEOFF]
    ldr x0, [x23, #40]
    MTL_SEND command
    cbz x0, Lmt_pop
    mov x25, x0
    MTL_SEND encoder
    cbz x0, Lmt_pop
    mov x26, x0
    ldr x2, [x20, #24]
    MTL_SEND state
    mov x24, #0
3:
    cmp x24, x22
    b.hs 4f
    ldr x0, [x21, x24, lsl #3]
    bl Lmt_find
    ldr x2, [x0, #24]
    mov x0, x26
    mov x3, #0
    mov x4, x24
    MTL_SEND bind
    add x24, x24, #1
    b 3b
4:
    mov x0, x26
    add x2, sp, #96
    add x3, sp, #128
    MTL_SEND dispatch
    mov x0, x26
    MTL_SEND finish
    mov x0, x25
    MTL_SEND commit
    ldr x9, [sp, #152]
    cbnz x9, Lmt_run_async_ret
    mov x0, x25
    MTL_SEND wait
    mov x0, x25
    MTL_SEND status
    cmp x0, #4
    b.ne 5f
    mov x27, #0
    b Lmt_pop
Lmt_run_async_ret:
    bl Lmt_reserve
    cbz x0, Lmt_pop
    mov x24, x0                     // fence slot*
    mov x0, x25
    MTL_SEND retain                 // keep commandBuffer alive past autorelease pool pop
    mov x8, #4                      // kind = 4 (async fence)
    ldr x9, [x20, #16]              // owner = dev_id
    stp x8, x9, [x24, #8]
    str x25, [x24, #24]             // object = MTLCommandBuffer*
    ldr x27, [x24]                  // return fence_id > 0
    b Lmt_pop
5:
    mov x0, x25
    MTL_SEND error
    bl Lmt_capture
    b Lmt_pop

// (fence_id) -> 0 on GPU completion, negative on error
.globl _rush_io_mtl_wait
_rush_io_mtl_wait:
    cbnz x19, Lmt_bad
    MTL_SAVE
    bl Lmt_find
    cbz x0, Lmt_invalid
    mov x20, x0
    ldr x8, [x20, #8]
    cmp x8, #4                      // kind == async fence
    b.ne Lmt_invalid
    ldr x25, [x20, #24]             // MTLCommandBuffer*
    stp xzr, xzr, [x20, #0]
    stp xzr, xzr, [x20, #16]
    bl Lcall_objc_autoreleasePoolPush
    mov x28, x0
    mov x27, #-5
    mov x0, x25
    MTL_SEND wait
    mov x0, x25
    MTL_SEND status
    cmp x0, #4
    b.ne 6f
    mov x27, #0
    b 7f
6:
    mov x0, x25
    MTL_SEND error
    bl Lmt_capture
7:
    mov x0, x25
    bl Lcall_objc_release
    b Lmt_pop


// Zero-copy Unified Memory views over MTLResourceStorageModeShared buffers.
// Returns a RushBuf* whose data pointer points directly to [MTLBuffer contents].
// (buffer_id) -> RushBuf* (or NULL on invalid handle)
.globl _rush_io_mtl_view_i64
.globl _rush_io_mtl_view_f64
_rush_io_mtl_view_i64:
_rush_io_mtl_view_f64:
    mov x11, #8
    b Lmt_view_common

.globl _rush_io_mtl_view_u8
_rush_io_mtl_view_u8:
    mov x11, #1

Lmt_view_common:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x22, x11                    // elem_size (8 or 1)
    bl Lmt_find
    cbz x0, Lmt_view_null
    ldr x8, [x0, #8]
    cmp x8, #2                      // kind == buffer
    b.ne Lmt_view_null
    ldp x20, x21, [x0, #32]         // x20 = byte_size, x21 = contents ptr
    cbz x21, Lmt_view_null
    mov x0, #BUF_SIZE
    bl _malloc
    cbz x0, Lmt_view_null
    str x21, [x0, #BUF_DATA_OFF]    // zero-copy unified CPU/GPU pointer!
    cmp x22, #8
    b.ne 1f
    lsr x20, x20, #3                // byte_size / 8
1:
    str x20, [x0, #BUF_LEN_OFF]
    str x22, [x0, #BUF_ES_OFF]
    b Lmt_view_ret
Lmt_view_null:
    mov x0, #0
Lmt_view_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
