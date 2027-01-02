// Serialized legacy host API for native callers. Rush 2 does not reserve
// x19 for the Rush 1 worker flag. Restrict ownership to the main thread.
// Preserve shared-entry mode selectors and all integer arguments.
.macro REQUIRE_OWNER
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    stp x11, x15, [sp, #80]
    bl _pthread_main_np
    cmp w0, #1
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    ldp x6, x7, [sp, #64]
    ldp x11, x15, [sp, #80]
    ldp x29, x30, [sp], #96
    b.ne $0
.endm

// Strings have the Rush 1 length prefix and live until this backend's
// destroy. Never retain a pointer into an autorelease pool or an ORT slot.
.data
.p2align 3
Lrk_strings: .quad 0
Lrk_empty: .quad 0, 0
.text
.p2align 2
Lrk_copy:
    cbz x0, Lrk_empty_result
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str x0, [sp, #16]
    bl _strlen
    str x0, [sp, #24]
    add x0, x0, #17
    bl _malloc
    cbz x0, 1f
    adrp x9, Lrk_strings@PAGE
    ldr x10, [x9, Lrk_strings@PAGEOFF]
    str x0, [x9, Lrk_strings@PAGEOFF]
    ldp x1, x2, [sp, #16]
    stp x10, x2, [x0], #16
    add x2, x2, #1
    bl _memcpy
    sub x0, x0, #8
    ldp x29, x30, [sp], #48
    ret
1:  ldp x29, x30, [sp], #48
Lrk_empty_result:
    adrp x0, Lrk_empty@PAGE
    add x0, x0, Lrk_empty@PAGEOFF
    ret

Lrk_clear:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
1:  adrp x9, Lrk_strings@PAGE
    ldr x0, [x9, Lrk_strings@PAGEOFF]
    cbz x0, 2f
    ldr x10, [x0]
    str x10, [x9, Lrk_strings@PAGEOFF]
    bl _free
    b 1b
2:  ldp x29, x30, [sp], #16
    ret
Lrk_denied:
    ret
