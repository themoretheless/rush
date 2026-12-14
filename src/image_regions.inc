// Only called by io_instance, with a nonzero 16-byte aligned, bounded
// payload. On a reset no value can be observed until a full overwrite.
// One 4 KiB page per used region handles small hot records. Larger
// records and spillover use the ordinary allocator. On lease release and program teardown the extra slab is freed.
.p2align 4
.globl _rush_image_alloc
_rush_image_alloc:
    cbnz x19, _rush_asm_arena_alloc
    adrp x8, .Lio_selected@PAGE
    ldr x9, [x8, .Lio_selected@PAGEOFF]
    cbz x9, .Laa_serial
    adrp x8, .Lio_images@PAGE
    add x8, x8, .Lio_images@PAGEOFF
    add x8, x8, x9, lsl #4
    ldp x10, x11, [x8]
    add x12, x11, x0
    cmp x12, #4096
    b.hi .Lreg_dispatch
    cbz x10, .Limage_first
    str x12, [x8, #8]
    add x0, x10, x11
    ret
.Limage_first:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x8, x9, [sp, #16]
    str x12, [sp, #32]
    mov x0, #4096
    bl _malloc
    ldp x8, x9, [sp, #16]
    ldr x12, [sp, #32]
    ldp x29, x30, [sp], #48
    cbz x0, 1f
    stp x0, x12, [x8]
    adrp x10, .Lio_image_high@PAGE
    ldr x11, [x10, .Lio_image_high@PAGEOFF]
    cmp x11, x9
    csel x11, x11, x9, hs
    str x11, [x10, .Lio_image_high@PAGEOFF]
    ret
1:
    mov x0, x12
    b .Lreg_dispatch
.Limage_release:
    adrp x8, .Lio_images@PAGE
    add x8, x8, .Lio_images@PAGEOFF
    add x8, x8, x0, lsl #4
    ldr x0, [x8]
    cbz x0, 1f
    stp xzr, xzr, [x8]
    b _free
1:
    ret
.Limages_destroy:
    adrp x9, .Lio_image_high@PAGE
    ldr x10, [x9, .Lio_image_high@PAGEOFF]
    cbz x10, 2f
    str xzr, [x9, .Lio_image_high@PAGEOFF]
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x10
1:
    mov x0, x20
    bl .Limage_release
    subs x20, x20, #1
    b.ne 1b
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
2:
    ret

// Already-relocated serial template at the next free address. The copy
// is still unconditional, so caller mutations cannot escape the region.
.p2align 4
.globl _rush_io_instance
_rush_io_instance:
    cbnz x19, .Lgoto_image_slow
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #24
    b.ne .Lgoto_image_slow
    adrp x8, .Lio_selected@PAGE
    ldr x9, [x8, .Lio_selected@PAGEOFF]
    adrp x8, .Lio_images@PAGE
    add x8, x8, .Lio_images@PAGEOFF
    add x8, x8, x9, lsl #4
    ldr x2, [x0, #40]
    ldr x10, [x0, #56]
    ldp x11, x12, [x8]
    cbz x11, .Lgoto_image_slow
    add x13, x11, x12
    cmp x13, x10
    b.ne .Lgoto_image_slow
    add x12, x12, x2
    cmp x12, #4096
    b.hi .Lgoto_image_slow
    str x12, [x8, #8]
    add x1, x0, #64
    mov x0, x13
.globl _rush_image_copy
_rush_image_copy:
    mov x8, x0
    cmp x2, #256
    b.lo 2f
.p2align 4
1:
    ldp q0, q1, [x1]
    ldp q2, q3, [x1, #32]
    ldp q4, q5, [x1, #64]
    ldp q6, q7, [x1, #96]
    ldp q16, q17, [x1, #128]
    ldp q18, q19, [x1, #160]
    ldp q20, q21, [x1, #192]
    ldp q22, q23, [x1, #224]
    stp q0, q1, [x8]
    stp q2, q3, [x8, #32]
    stp q4, q5, [x8, #64]
    stp q6, q7, [x8, #96]
    stp q16, q17, [x8, #128]
    stp q18, q19, [x8, #160]
    stp q20, q21, [x8, #192]
    stp q22, q23, [x8, #224]
    add x8, x8, #256
    add x1, x1, #256
    sub x2, x2, #256
    cmp x2, #256
    b.hs 1b
2:
    tbz x2, #7, 2f
    ldp q0, q1, [x1]
    ldp q2, q3, [x1, #32]
    ldp q4, q5, [x1, #64]
    ldp q6, q7, [x1, #96]
    stp q0, q1, [x8]
    stp q2, q3, [x8, #32]
    stp q4, q5, [x8, #64]
    stp q6, q7, [x8, #96]
    add x8, x8, #128
    add x1, x1, #128
2:
    tbz x2, #6, 3f
    ldp q0, q1, [x1], #32
    ldp q2, q3, [x1], #32
    stp q0, q1, [x8], #32
    stp q2, q3, [x8], #32
3:
    tbz x2, #5, 4f
    ldp q0, q1, [x1], #32
    stp q0, q1, [x8], #32
4:
    tbz x2, #4, 5f
    ldr q0, [x1]
    str q0, [x8]
5:
    ret
.Lgoto_image_slow:
    b _rush_image_slow
