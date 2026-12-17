// io_map(fd, offset, size) returns a private copy-on-write view of an
// immutable, regular file range. All views are released before their arena.
// Empty buffers represent failure. A Rush buffer never owns the descriptor.
.section __DATA,__bss
.p2align 3
.Lmap_heads: .space (8 * (IO_REGION_COUNT + 1))
.Lmap_active: .space 8
.section __TEXT,__const
.p2align 3
.Lmap_empty: .quad 0,0,1
.text
.p2align 2
.globl _rush_io_map
_rush_io_map:
    cbnz x19, .Lmap_error
    lsr x8, x0, #31
    cbnz x8, .Lmap_error
    tbnz x1, #63, .Lmap_error
    cmp x2, #1
    b.lt .Lmap_error
    adds x8, x1, x2
    b.vs .Lmap_error
    stp x29, x30, [sp, #-208]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    add x1, sp, #64
    bl _fstat
    cbnz w0, .Lmap_bad
    ldrh w9, [sp, #68]
    and w9, w9, #0xf000
    cmp w9, #0x8000
    b.ne .Lmap_bad
    ldr x9, [sp, #160]
    add x10, x21, x22
    cmp x9, x10
    b.lt .Lmap_bad
    bl _getpagesize
    sub w0, w0, #1
    and x23, x21, x0
    mov x0, #48
    bl _rush_io_region_alloc
    cbz x0, .Lmap_bad
    mov x24, x0
    mov x0, #0
    add x1, x22, x23
    mov x2, #3                  // PROT_READ | PROT_WRITE
    mov x3, #2                  // MAP_PRIVATE
    mov x4, x20
    sub x5, x21, x23
    bl _mmap
    cmn x0, #1
    b.eq .Lmap_bad
    add x1, x0, x23
    stp x1, x22, [x24]
    mov x1, #1
    str x1, [x24, #16]
    add x1, x22, x23
    stp x0, x1, [x24, #24]
    adrp x9, .Lio_selected@PAGE
    ldr x10, [x9, .Lio_selected@PAGEOFF]
    adrp x9, .Lmap_heads@PAGE
    add x9, x9, .Lmap_heads@PAGEOFF
    add x9, x9, x10, lsl #3
1:
    ldaxr x11, [x9]
    str x11, [x24, #40]
    stlxr w12, x24, [x9]
    cbnz w12, 1b
    adrp x9, .Lmap_active@PAGE
    mov w10, #1
    str w10, [x9, .Lmap_active@PAGEOFF]
    mov x0, x24
    b .Lmap_done
.Lmap_bad:
    adrp x0, .Lmap_empty@PAGE
    add x0, x0, .Lmap_empty@PAGEOFF
.Lmap_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #208
    ret
.Lmap_error:
    adrp x0, .Lmap_empty@PAGE
    add x0, x0, .Lmap_empty@PAGEOFF
    ret

// io_mmap(path) -> readonly u8_buf (whole regular file via read-only MAP_PRIVATE; fd closed immediately)
.globl _rush_io_mmap
_rush_io_mmap:
    stp x29, x30, [sp, #-208]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    bl _rush_checked_path
    tbnz x0, #63, .Lmap_bad
    movz w1, #0x0100, lsl #16
    movk w1, #0x0100            // O_CLOEXEC | O_NOFOLLOW | O_RDONLY
    str xzr, [sp, #-16]!
    bl _open
    add sp, sp, #16
    tbnz w0, #31, .Lmap_bad
    mov w20, w0                 // fd
    add x1, sp, #64
    bl _fstat
    cbnz w0, .Lmm_close_bad
    ldrh w9, [sp, #68]          // st_mode
    and w9, w9, #0xf000
    cmp w9, #0x8000
    b.ne .Lmm_close_bad
    ldr x22, [sp, #160]         // st_size
    cmp x22, #1
    b.lt .Lmm_close_bad
    mov x0, #0                  // addr
    mov x1, x22                 // len
    mov x2, #1                  // PROT_READ
    mov x3, #2                  // MAP_PRIVATE
    mov x4, x20                 // fd
    mov x5, #0                  // offset
    bl _mmap
    mov x21, x0
    mov w0, w20
    bl _close
    cmn x21, #1
    b.eq .Lmap_bad
    mov x0, #48
    bl _rush_io_region_alloc
    cbz x0, .Lmm_unmap_bad
    mov x24, x0
    stp x21, x22, [x24]         // data, len
    mov x1, #1
    str x1, [x24, #BUF_ES_OFF]
    stp x21, x22, [x24, #24]    // munmap base, size
    adrp x9, .Lio_selected@PAGE
    ldr x10, [x9, .Lio_selected@PAGEOFF]
    adrp x9, .Lmap_heads@PAGE
    add x9, x9, .Lmap_heads@PAGEOFF
    add x9, x9, x10, lsl #3
1:
    ldaxr x11, [x9]
    str x11, [x24, #40]
    stlxr w12, x24, [x9]
    cbnz w12, 1b
    adrp x9, .Lmap_active@PAGE
    mov w10, #1
    str w10, [x9, .Lmap_active@PAGEOFF]
    mov x0, x24
    b .Lmap_done
.Lmm_unmap_bad:
    mov x0, x21
    mov x1, x22
    bl _munmap
    b .Lmap_bad
.Lmm_close_bad:
    mov w0, w20
    bl _close
    b .Lmap_bad

.Lmaps_release:
    adrp x9, .Lmap_heads@PAGE
    add x9, x9, .Lmap_heads@PAGEOFF
    ldr x10, [x9, x0, lsl #3]
    cbz x10, 2f
    str xzr, [x9, x0, lsl #3]
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x10
1:
    ldp x0, x1, [x19, #24]
    ldr x19, [x19, #40]
    bl _munmap
    cbnz x19, 1b
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
2:
    ret

.Lmaps_destroy:
    adrp x9, .Lmap_active@PAGE
    ldr w10, [x9, .Lmap_active@PAGEOFF]
    cbz w10, 2f
    str wzr, [x9, .Lmap_active@PAGEOFF]
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, #IO_REGION_COUNT
1:
    mov x0, x19
    bl .Lmaps_release
    subs x19, x19, #1
    b.ge 1b
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
2:
    ret
