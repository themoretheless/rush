.Laa_serial:
    cbz x0, _rush_asm_arena_alloc
    cmp x0, #0x40000
    b.hi _rush_asm_arena_alloc
    add x0, x0, #15
    and x0, x0, #-16
    adrp x9, _g_arena_prim_used@PAGE
    ldr x11, [x9, _g_arena_prim_used@PAGEOFF]
    add x12, x11, x0
    mov x13, #ARENA_SLAB_BYTES
    cmp x12, x13
    b.hi 1f
    str x12, [x9, _g_arena_prim_used@PAGEOFF]
    adrp x10, _g_arena_primary@PAGE
    add x10, x10, _g_arena_primary@PAGEOFF
    add x0, x10, x11
    adrp x14, _g_arena_prim_dirty@PAGE
    ldr x14, [x14, _g_arena_prim_dirty@PAGEOFF]
    ARENA_ZERO_PREFIX x11, x12, x14
    ret
1:
    adrp x9, _g_arena_ovf_base@PAGE
    add x9, x9, _g_arena_ovf_base@PAGEOFF
    ldp x10, x11, [x9]
    ldr x13, [x9, #16]
    add x12, x11, x0
    cmp x12, x13
    b.hi .Laa_slow
    str x12, [x9, #8]
    add x0, x10, x11
    ldr x14, [x9, #24]          // _g_arena_ovf_dirty
    ARENA_ZERO_PREFIX x11, x12, x14
    ret
