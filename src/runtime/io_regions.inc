// Optional single-owner allocation regions for --io services. JIT execution
// holds the runtime execution lock, and a grouped program (x19 != 0) can
// never select or release an arena. Zero is the program's ordinary region.
// Region reset invalidates every reference allocated there. It is the
// responsibility of the trusted host program to keep those references local.
.section __DATA,__bss
.p2align 3
.Lio_selected: .space 8
// Separate storage for full-overwrite copies. Never hand uncleared bytes
// to normal zero-initialized allocations. The slot is lazily allocated.
.Lio_images: .space (16 * 2048)
.Lio_image_high: .space 8
#define IO_REGION_COUNT 2047
.Lio_regions: .space (REGION_SIZE * IO_REGION_COUNT)
// 0 = free, 0xffff = manually selected, 0x8000 = interior, otherwise
// the number of aligned, consecutive regions reserved by one owner.
.Lio_claims: .space (2 * (IO_REGION_COUNT + 1))
.text
.p2align 2
.globl _rush_io_region
_rush_io_region:
    cbnz x19, .Lreg_invalid
    cmp x0, #IO_REGION_COUNT
    b.hi .Lreg_invalid
    adrp x8, .Lio_selected@PAGE
    add x8, x8, .Lio_selected@PAGEOFF
    ldr x9, [x8]
    str x0, [x8]
    cbz x0, 1f
    adrp x10, .Lio_claims@PAGE
    add x10, x10, .Lio_claims@PAGEOFF
    ldrh w11, [x10, x0, lsl #1]
    cbnz w11, 1f
    mov w11, #-1
    strh w11, [x10, x0, lsl #1]
1:
    mov x0, x9
    ret

// A request loop can explicitly rewind its current nonzero region.
// Keep its claim until the caller leaves and releases it. As with reset,
// all buffers, records and maps owned by the region are invalidated.
.globl _rush_io_rewind
_rush_io_rewind:
    cbnz x19, .Lreg_invalid
    cbz x0, .Lreg_invalid
    adrp x8, .Lio_selected@PAGE
    ldr x9, [x8, .Lio_selected@PAGEOFF]
    cmp x0, x9
    b.ne .Lreg_invalid
    sub x1, x0, #1
    b .Lreg_empty
.globl _rush_io_reset
_rush_io_reset:
    cbnz x19, .Lreg_invalid
    sub x1, x0, #1
    cmp x1, #IO_REGION_COUNT
    b.hs .Lreg_invalid
    adrp x8, .Lio_selected@PAGE
    ldr x9, [x8, .Lio_selected@PAGEOFF]
    cmp x0, x9
    b.eq .Lreg_invalid
    adrp x10, .Lio_claims@PAGE
    add x10, x10, .Lio_claims@PAGEOFF
    ldrsh w11, [x10, x0, lsl #1]
    cmn w11, #1
    b.ne 1f
    strh wzr, [x10, x0, lsl #1]
1:
.Lreg_empty:
    adrp x8, .Lio_images@PAGE
    add x8, x8, .Lio_images@PAGEOFF
    add x8, x8, x0, lsl #4
    str xzr, [x8, #8]
    adrp x8, .Lmap_heads@PAGE
    add x8, x8, .Lmap_heads@PAGEOFF
    ldr x9, [x8, x0, lsl #3]
    cbz x9, 2f
    stp x1, x30, [sp, #-16]!
    bl .Lmaps_release
    ldp x1, x30, [sp], #16
2:
    adrp x8, .Lio_regions@PAGE
    add x8, x8, .Lio_regions@PAGEOFF
    mov x9, #REGION_SIZE
    madd x0, x1, x9, x8
    ldp x8, x9, [x0, #REGION_USED]
    orr x8, x8, x9
    cbnz x8, 3f
    mov x0, #0
    ret
3:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rush_region_reset
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret
.Lreg_invalid:
    mov x0, #-22
    ret

.globl _rush_io_region_alloc
_rush_io_region_alloc:
    adrp x9, .Lio_selected@PAGE
    ldr x9, [x9, .Lio_selected@PAGEOFF]
    cbz x9, _rush_asm_arena_alloc
    b .Lreg_alloc
.Lreg_dispatch:
    adrp x9, .Lio_selected@PAGE
    ldr x9, [x9, .Lio_selected@PAGEOFF]
    cbz x9, .Laa_serial
.Lreg_alloc:
    sub x9, x9, #1
    adrp x10, .Lio_regions@PAGE
    add x10, x10, .Lio_regions@PAGEOFF
    mov x11, #REGION_SIZE
    madd x2, x9, x11, x10
    b .Lregion_alloc

.globl _rush_io_regions_destroy
_rush_io_regions_destroy:
    adrp x9, .Lio_selected@PAGE
    str xzr, [x9, .Lio_selected@PAGEOFF]
    stp x29, x30, [sp, #-16]!
    bl _rush_mtl_destroy
    bl _rush_ort_destroy
    bl .Lmaps_destroy
    bl .Limages_destroy
    adrp x0, .Lio_claims@PAGE
    add x0, x0, .Lio_claims@PAGEOFF
    mov x1, #4096
    bl _bzero
    ldp x29, x30, [sp], #16
    adrp x8, .Lio_regions@PAGE
    add x8, x8, .Lio_regions@PAGEOFF
    mov x11, #IO_REGION_COUNT
    mov x12, x8
3:
    ldr x9, [x12]
    ldr x10, [x12, #REGION_EXTRA]
    orr x9, x9, x10
    cbnz x9, 4f
    add x12, x12, #REGION_SIZE
    subs x11, x11, #1
    b.ne 3b
    ret
4:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x8
    mov x20, #IO_REGION_COUNT
1:
    mov x0, x19
    bl _rush_region_destroy
    stp xzr, xzr, [x19]
    add x19, x19, #REGION_SIZE
    subs x20, x20, #1
    b.ne 1b
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
2:
    ret

#include "mapping.inc"
#include "image_regions.inc"
#include "lease.inc"
