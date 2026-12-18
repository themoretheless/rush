// Reserve a power-of-two block above a caller's scratch range. Services
// using fixed region numbers continue to work. No worker may lease, reset
// or release the serial owner's memory.
.text
.p2align 2
.globl _rush_io_lease
_rush_io_lease:
    cbnz x19, .Lreg_invalid
    sub x9, x0, #1
    cmp x9, #2047
    b.hs .Lreg_invalid
    sub x9, x1, #1
    cmp x9, #1024
    b.hs .Lreg_invalid
    tst x1, x9
    b.ne .Lreg_invalid
    adrp x8, .Lio_claims@PAGE
    add x8, x8, .Lio_claims@PAGEOFF
    mov x2, #2048
1:
    sub x2, x2, x1
    cmp x2, x0
    b.lo 4f
    mov x3, x2
    add x4, x2, x1
2:
    ldrh w9, [x8, x3, lsl #1]
    cbnz w9, 1b
    add x3, x3, #1
    cmp x3, x4
    b.lo 2b
    mov w9, #0x8000
3:
    sub x3, x3, #1
    strh w9, [x8, x3, lsl #1]
    cmp x3, x2
    b.hi 3b
    strh w1, [x8, x2, lsl #1]
    mov x0, x2
    ret
4:
    mov x0, #-28
    ret

// Release an entire lease, including its mappings and retained slabs.
// An active lease, interior ID, unleased region or double release is invalid.
.globl _rush_io_release
_rush_io_release:
    cbnz x19, .Lreg_invalid
    cmp x0, #2047
    b.hi .Lreg_invalid
    adrp x8, .Lio_claims@PAGE
    add x8, x8, .Lio_claims@PAGEOFF
    ldrh w9, [x8, x0, lsl #1]
    cbz w9, .Lreg_invalid
    tbnz w9, #15, .Lreg_invalid
    adrp x10, .Lio_selected@PAGE
    ldr x10, [x10, .Lio_selected@PAGEOFF]
    sub x10, x10, x0
    cmp x10, x9
    b.lo .Lreg_invalid
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    add x21, x0, x9
    mov x22, x8
    sub x10, x0, #1
    adrp x23, .Lio_regions@PAGE
    add x23, x23, .Lio_regions@PAGEOFF
    mov x11, #REGION_SIZE
    madd x23, x10, x11, x23
1:
    mov x0, x20
    bl .Lmaps_release
    mov x0, x20
    bl .Limage_release
    mov x0, x23
    bl _rush_region_destroy
    stp xzr, xzr, [x23]
    strh wzr, [x22, x20, lsl #1]
    add x20, x20, #1
    add x23, x23, #REGION_SIZE
    cmp x20, x21
    b.lo 1b
    ldp x20, x21, [sp, #16]
    ldp x22, x23, [sp, #32]
    ldp x29, x30, [sp], #48
    mov x0, #0
    ret

// Logical bump allocation in an IO region, including overflow chunks.
// Excludes unused slab capacity, allocator headers and mapped files.
.globl _rush_io_used
_rush_io_used:
    cbnz x19, .Lreg_invalid
    sub x9, x0, #1
    cmp x9, #2047
    b.hs .Lreg_invalid
    adrp x10, .Lio_regions@PAGE
    add x10, x10, .Lio_regions@PAGEOFF
    mov x11, #REGION_SIZE
    madd x9, x9, x11, x10
    adrp x8, .Lio_images@PAGE
    add x8, x8, .Lio_images@PAGEOFF
    add x8, x8, x0, lsl #4
    ldr x8, [x8, #8]
    ldp x0, x10, [x9, #REGION_USED]
    add x0, x0, x8
    cbz x10, 1f
    ldr x11, [x10, #8]
    add x0, x0, x11
1:
    ret
