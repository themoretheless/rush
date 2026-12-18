#include "defs.inc"

// Copy a record tree into a packed private template. No caller-provided
// memory serves as a relocation table. Pointer offsets come exclusively
// from the compiler layout and the runtime's checked allocation cursor.
// Limit payload to 65520 bytes and 2048 fixups per template.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_template
_rush_io_template:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    mov x20, x0
    mov x21, x1
    mov x0, #1
    mov x1, #18
    lsl x1, x1, #12
    bl _calloc
    cbz x0, Lt_fail
    mov x22, x0
    mov x23, #0
    add x24, x22, #0x10000
    mov x25, #0
    mov x0, x20
    bl Lt_entry
    cbz x0, Lt_free_fail
    add x23, x23, #15
    and x23, x23, #-16
    add x0, x23, #64
    add x0, x0, x25, lsl #2
    add x0, x0, #7
    lsr x0, x0, #3
    bl _rush_jit_struct_alloc
    cbz x0, Lt_free_fail
    mov x26, x0
    add x8, x26, #32
    mov x9, #1
    mov x10, #24
    stp x8, x9, [x26]
    stp x10, x20, [x26, #16]
    stp x20, x23, [x26, #32]
    stp x25, xzr, [x26, #48]
    add x0, x26, #64
    mov x1, x22
    mov x2, x23
    bl _memcpy
    add x0, x0, x23
    mov x1, x24
    lsl x2, x25, #2
    bl _memcpy
    mov x0, x22
    bl _free
    mov x0, x26
    b Lt_out
Lt_free_fail:
    mov x0, x22
    bl _free
Lt_fail:
    mov x0, x20
    mov x1, #0
    bl _rush_jit_array_alloc
Lt_out:
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// x21 advances across layout words, x22 + x23 is the next payload,
// x24 + 4*x25 is the next relocation pair. Each repeated child is copied
// independently, avoiding aliases between fields as well as instances.
Lt_entry:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x26, x27, [sp, #16]
    stp x20, x28, [sp, #32]
    cbz x0, Lt_bad
    mov x20, x0
    ldr w27, [x21], #4
    mov x26, x23
    cmp w27, #16
    b.lo Lt_buffer
    sub x27, x27, #16
    cmp x27, #0
    csinc x8, x27, xzr, ne
    add x23, x23, x8, lsl #3
    mov x9, #65520
    cmp x23, x9
    b.hi Lt_bad
    mov x28, #0
Lt_member:
    cmp x28, x27
    b.hs Lt_ok
    ldr w9, [x21]
    ldr x0, [x20, x28, lsl #3]
    add x8, x26, x28, lsl #3
    cmp w9, #TY_FLOAT
    b.hi Lt_ref
    str x0, [x22, x8]
    add x21, x21, #4
    b Lt_next
Lt_ref:
    // Empty primitive spans cannot be written. Share constant headers
    // with the correct element width instead of relocating empty bodies.
    cmp w9, #TY_STRUCT_BASE
    b.hs 1f
    cbz x0, Lt_bad
    ldr x10, [x0, #BUF_LEN_OFF]
    cbnz x10, 1f
    adrp x10, Lt_empty@PAGE
    add x10, x10, Lt_empty@PAGEOFF
    cmp w9, #TY_U8_BUF
    add x11, x10, #32
    csel x10, x11, x10, eq
    cmp w9, #TY_F32_BUF
    add x11, x10, #64
    csel x10, x11, x10, eq
    str x10, [x22, x8]
    add x21, x21, #4
    b Lt_next
1:
    cmp x25, #2048
    b.hs Lt_bad
    orr w8, w8, w23, lsl #16
    str w8, [x24, x25, lsl #2]
    add x25, x25, #1
    bl Lt_entry
    cbz x0, Lt_bad
Lt_next:
    add x28, x28, #1
    b Lt_member
Lt_buffer:
    cmp w27, #TY_U8_BUF
    mov x9, #8
    mov x10, #1
    csel x9, x10, x9, eq
    cmp w27, #TY_F32_BUF
    mov x10, #4
    csel x9, x10, x9, eq
    ldp x1, x10, [x20, #BUF_DATA_OFF]
    ldr x11, [x20, #BUF_ES_OFF]
    cmp x11, x9
    b.ne Lt_bad
    cmp x10, #0x10000
    b.hs Lt_bad
    mul x2, x10, x9
    add x8, x26, #BUF_SIZE
    add x23, x8, x2
    add x23, x23, #7
    and x23, x23, #-8
    mov x11, #65520
    cmp x23, x11
    b.hi Lt_bad
    cmp x25, #2048
    b.hs Lt_bad
    orr w11, w26, w8, lsl #16
    str w11, [x24, x25, lsl #2]
    add x25, x25, #1
    add x0, x22, x26
    stp x10, x9, [x0, #8]
    cbz x2, Lt_ok
    add x0, x0, #BUF_SIZE
    bl _memcpy
Lt_ok:
    mov x0, #1
    b Lt_return
Lt_bad:
    mov x0, #0
Lt_return:
    ldp x20, x28, [sp, #32]
    ldp x26, x27, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Serial requests usually recycle the same slab addresses. Cache only
// the pointer fixups in the private initialization bytes. Every call
// still creates fresh, writable storage. Grouped programs patch the copy.
.p2align 4
.globl _rush_image_slow
_rush_image_slow:
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #24
    b.ne Lt_seed
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    ldr x21, [x20, #40]
    mov x0, x21
    bl _rush_image_alloc
    cbz x0, Lt_oom
    add x1, x20, #64
    mov x2, x21
    cbnz x19, Lt_group
    ldp x9, x10, [x20, #48]
    cmp x10, x0
    b.eq Lt_copy
    str x0, [x20, #56]
    mov x8, x1
    bl Lt_patch
Lt_copy:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rush_image_copy
Lt_group:
    bl _memcpy
    add x1, x20, #64
    mov x2, x21
    ldr x9, [x20, #48]
    mov x8, x0
    bl Lt_patch
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
Lt_oom:
    mov x0, x20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
Lt_seed:
    ldr x0, [x0, #24]
    ret
Lt_patch:
    cbz x9, 2f
    add x10, x1, x2
1:
    ldr w11, [x10]
    add x13, x0, x11, lsr #16
    and x11, x11, #0xffff
    str x13, [x8, x11]
    add x10, x10, #4
    subs x9, x9, #1
    b.ne 1b
2:
    ret

.section __DATA_CONST,__const
.p2align 4
Lt_empty:
    .quad Lt_empty, 0, 8, 0
    .quad Lt_empty, 0, 1, 0
    .quad Lt_empty, 0, 4, 0
