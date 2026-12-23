// What a cell leaves for the program that has compiled it (compiler/whole.r, compiler/vars.r, std/incell.rush)
.subsections_via_symbols
.text

// (text, bytes): keeps a copy, at most 1 MiB
.p2align 4
.globl _rt_cell_show
_rt_cell_show:
    mov x2, #1048576
    b 7f
// The same for a picture, which may be larger
.globl _rt_cell_view
_rt_cell_view:
    mov x2, #6291456
7:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x21, x1
    mov x20, x2
    cmp x1, x20
    csel x20, x1, x20, lt
    add x0, x20, #1
    bl _malloc
    cbz x0, 1f
    adrp x9, _cell_shown@PAGE
    add x9, x9, _cell_shown@PAGEOFF
    str x0, [x9]
    str x20, [x9, #8]
    str x21, [x9, #16]
    mov x1, x19
    mov x2, x20
    bl _memcpy
1:  ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Address of three words: the text, its bytes, how many there were; the words are 0 when nothing was shown
.p2align 4
.globl _rt_cell_shown
_rt_cell_shown:
    adrp x0, _cell_shown@PAGE
    add x0, x0, _cell_shown@PAGEOFF
    ret

// A bench as the entry of a program: calls it as often as was said in front of the sample, and ends when it gives an error
.p2align 4
.globl _rt_cell_repeat
_rt_cell_repeat:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x9, _cell_rounds@PAGE
    add x9, x9, _cell_rounds@PAGEOFF
    ldp x19, x20, [x9]
    mov x0, #0
1:  cbz x19, 2f
    sub x19, x19, #1
    blr x20
    cbz x0, 1b
2:  ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// (rounds, address of the bench)
.p2align 4
.globl _rt_cell_rounds
_rt_cell_rounds:
    adrp x9, _cell_rounds@PAGE
    add x9, x9, _cell_rounds@PAGEOFF
    stp x0, x1, [x9]
    ret
.zerofill __DATA,__bss,_cell_rounds,16,3
.text

// Samples for a profile. The timer of the process sends SIGPROF; the handler writes down where the processor was
.p2align 4
_cell_sample:
    ldr x9, [x2, #48]                   // the registers: 16 bytes about the fault, x0 to x28, fp, lr, sp, pc
    ldr x9, [x9, #272]
    adrp x10, _cell_samples@PAGE
    add x10, x10, _cell_samples@PAGEOFF
1:  ldxr x11, [x10]
    cmp x11, #8192
    b.ge 2f
    add x12, x11, #1
    stxr w13, x12, [x10]
    cbnz w13, 1b
    add x10, x10, #8
    str x9, [x10, x11, lsl #3]
    ret
2:  clrex
    ret

// (microseconds between two samples, 0 = the end) -> address of the number of samples, behind it the samples
.p2align 4
.globl _rt_cell_profile
_rt_cell_profile:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    str x19, [sp, #64]
    mov x19, x0
    cbz x0, 1f
    adrp x10, _cell_samples@PAGE
    str xzr, [x10, _cell_samples@PAGEOFF]
    adrp x9, _cell_sample@PAGE
    add x9, x9, _cell_sample@PAGEOFF
    str x9, [sp, #16]
    mov x9, #0x4200000000               // no other signal is held back; SA_SIGINFO + SA_RESTART
    str x9, [sp, #24]
    mov w0, #27
    add x1, sp, #16
    mov x2, #0
    bl _sigaction
1:  stp xzr, x19, [sp, #16]
    stp xzr, x19, [sp, #32]
    mov w0, #2
    add x1, sp, #16
    mov x2, #0
    bl _setitimer
    adrp x0, _cell_samples@PAGE
    add x0, x0, _cell_samples@PAGEOFF
    ldr x19, [sp, #64]
    ldp x29, x30, [sp], #80
    ret
.zerofill __DATA,__bss,_cell_samples,65544,3
.text

// Nothing: the optimiser cannot know that, so what is computed for it stays
.p2align 4
.globl _rt_cell_hold
_rt_cell_hold:
    ret

// Forgets the text of the cell before
.p2align 4
.globl _rt_cell_begin
_rt_cell_begin:
    adrp x9, _cell_shown@PAGE
    add x9, x9, _cell_shown@PAGEOFF
    ldr x0, [x9]
    stp xzr, xzr, [x9]
    str xzr, [x9, #16]
    b _free

// Variables of a session: for each number its place and the region of what it refers to, then the two that this cell makes
.macro SLOT reg, i
    adrp x9, _cell_slots@PAGE
    add x9, x9, _cell_slots@PAGEOFF
    add \reg, x9, \i, lsl #5
.endm

// (number) -> an empty region that belongs to no task: bit 0 of its total, docs/runtime.md section 1
.p2align 4
.globl _rt_cell_region
_rt_cell_region:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    mov x0, #1
    mov x1, #64
    bl _calloc
    cbz x0, 9f
    mov x10, #1
    str x10, [x0, #32]
    SLOT x11, x19
    str x0, [x11, #24]
9:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// (number, bytes) -> the new place of its value
.p2align 4
.globl _rt_cell_new
_rt_cell_new:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    add x0, x1, #16
    mov x1, #1
    bl _calloc
    SLOT x11, x19
    str x0, [x11, #16]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// (number) -> the place of the value it has
.p2align 4
.globl _rt_cell_old
_rt_cell_old:
    SLOT x11, x0
    ldr x0, [x11]
    ret

// The cell has ended well: new values take the place of the old ones
.p2align 4
.globl _rt_cell_commit
_rt_cell_commit:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    SLOT x19, xzr
    mov x20, #1024
1:  ldr x9, [x19, #16]
    cbz x9, 4f
    ldr x0, [x19, #8]
    cbz x0, 2f
    bl _rt_region_free
    ldr x0, [x19, #8]
    bl _free
2:  ldr x0, [x19]
    bl _free
    ldp x9, x10, [x19, #16]
    stp x9, x10, [x19]
    stp xzr, xzr, [x19, #16]
4:  add x19, x19, #32
    subs x20, x20, #1
    b.ne 1b
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.zerofill __DATA,__bss,_cell_shown,24,3
.zerofill __DATA,__bss,_cell_slots,32768,3
