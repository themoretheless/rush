// Serial regions for prepared JIT entry points only. The JIT reserves x19
// for the selected region in place of the ordinary program's task group.
// No global allocator state is borrowed or published.
.globl _rush_region_buf_alloc
_rush_region_buf_alloc:
    mov x2, x19
    adr x16, .Lregion_alloc
    b .Lba_region

.globl _rush_region_struct_alloc
_rush_region_struct_alloc:
    mov x2, x19
    lsl x0, x0, #3

// x0 = requested byte count, x2 = region. All returned bytes start at zero.
.Lregion_alloc:
    cmp x0, #0
    csinc x0, x0, xzr, ne
    mov x9, #0x40000000
    cmp x0, x9
    b.hi .Lregion_bad
    add x0, x0, #15
    and x0, x0, #-16
    ldp x9, x10, [x2, #REGION_PRIMARY]
    add x11, x10, x0
    cmp x11, #REGION_CAPACITY
    b.hi .Lregion_extra
    cbz x9, .Lregion_first
    str x11, [x2, #REGION_USED]
    add x0, x9, x10
    ret

.Lregion_first:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x2, x11, [sp, #16]
    mov x0, #1
    mov x1, #REGION_CAPACITY
    bl _calloc
    ldp x2, x11, [sp, #16]
    cbz x0, 1f
    stp x0, x11, [x2, #REGION_PRIMARY]
1:
    ldp x29, x30, [sp], #32
    ret

.Lregion_extra:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x2, x0, [sp, #16]
    add x1, x0, #16
    mov x0, #1
    bl _calloc
    ldp x2, x10, [sp, #16]
    cbz x0, 1f
    ldr x9, [x2, #REGION_EXTRA]
    // Cumulative allocated payload in the spare word of each header.
    cbz x9, 2f
    ldr x11, [x9, #8]
    add x10, x10, x11
2:
    stp x9, x10, [x0]
    str x0, [x2, #REGION_EXTRA]
    add x0, x0, #16
1:
    ldp x29, x30, [sp], #32
    ret
.Lregion_bad:
    mov x0, #0
    ret

// x0 = region. The next query may reuse only the cleared primary slab.
.globl _rush_region_reset
_rush_region_reset:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldp x0, x2, [x19, #REGION_PRIMARY]
    cbz x2, .Lregion_release
    str xzr, [x19, #REGION_USED]
    mov w1, #0
    bl _memset
    b .Lregion_release

// x0 = region. Called only by the owner at the end of the session.
.globl _rush_region_destroy
_rush_region_destroy:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #REGION_PRIMARY]
    bl _free
.Lregion_release:
    ldr x0, [x19, #REGION_EXTRA]
    str xzr, [x19, #REGION_EXTRA]
1:
    cbz x0, 2f
    ldr x19, [x0]
    bl _free
    mov x0, x19
    b 1b
2:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
