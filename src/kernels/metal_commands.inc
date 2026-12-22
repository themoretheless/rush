// Shared memory is owned by Metal, never by a Rush request region.
// Copy boundaries are explicit so no command can observe a reset arena.
.globl _rush_io_mtl_buffer
_rush_io_mtl_buffer:
    cbnz x19, Lmt_bad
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

.globl _rush_io_mtl_wait
_rush_io_mtl_wait:
    cbnz x19, Lmt_bad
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
    cbnz x19, Lmt_view_null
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
