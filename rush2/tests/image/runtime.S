// The smallest runtime an image can live with, for tests of the image writer alone.
// Contract: docs/runtime.md. One thread, 64 images, no regions.
.subsections_via_symbols

// A routine that code in memory finds by name
.macro ROUTINE name
.section __TEXT,__cstring,cstring_literals
L_\name: .asciz "\name"
.section __DATA,__rt_syms,regular,no_dead_strip
.p2align 3
.quad L_\name, _\name
.text
.p2align 4
.globl _\name
_\name:
.endm

.zerofill __DATA,__bss,_images,512,3
.zerofill __DATA,__bss,_number,8,3
.zerofill __DATA,__bss,_current,8,3     // stack pointer of the innermost rt_run
.zerofill __DATA,__bss,_saved,512,3     // x0..x30, then d0..d31

ROUTINE rt_symbol                       // name, length -> address or 0
    adrp x2, section$start$__DATA$__rt_syms@PAGE
    add x2, x2, section$start$__DATA$__rt_syms@PAGEOFF
    adrp x3, section$end$__DATA$__rt_syms@PAGE
    add x3, x3, section$end$__DATA$__rt_syms@PAGEOFF
1:  cmp x2, x3
    b.hs 4f
    ldp x4, x5, [x2], #16
    mov x6, #0
2:  cmp x6, x1
    b.eq 3f
    ldrb w7, [x0, x6]
    ldrb w8, [x4, x6]
    add x6, x6, #1
    cmp w7, w8
    b.eq 2b
    b 1b
3:  ldrb w8, [x4, x1]
    cbnz w8, 1b
    mov x0, x5
    ret
4:  mov x0, #0
    ret

ROUTINE rt_image_add
    adrp x1, _number@PAGE
    ldr x2, [x1, _number@PAGEOFF]
    adrp x3, _images@PAGE
    add x3, x3, _images@PAGEOFF
    str x0, [x3, x2, lsl #3]
    add x2, x2, #1
    str x2, [x1, _number@PAGEOFF]
    mov x0, #1
    ret

ROUTINE rt_image_remove
    adrp x1, _number@PAGE
    ldr x2, [x1, _number@PAGEOFF]
    adrp x3, _images@PAGE
    add x3, x3, _images@PAGEOFF
    sub x4, x2, #1
    ldr x5, [x3, x4, lsl #3]            // the last one takes the place of the removed one
1:  cbz x2, 2f
    sub x2, x2, #1
    ldr x6, [x3, x2, lsl #3]
    cmp x6, x0
    b.ne 1b
    str x5, [x3, x2, lsl #3]
    str x4, [x1, _number@PAGEOFF]
2:  ret

ROUTINE rt_run                          // task, function, environment -> 0 or 1
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    adrp x9, _current@PAGE
    ldr x10, [x9, _current@PAGEOFF]
    stp x10, x0, [sp, #160]
    mov x11, sp
    str x11, [x9, _current@PAGEOFF]
    mov w12, #1
    str w12, [x0, #48]
    mov x0, x2
    blr x1
    mov w0, #0
.globl _rt_left
.alt_entry _rt_left
_rt_left:
    adrp x9, _current@PAGE
    ldp x10, x1, [sp, #160]
    str x10, [x9, _current@PAGEOFF]
    add w2, w0, #2
    str w2, [x1, #48]
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp d8, d9, [sp, #96]
    ldp d10, d11, [sp, #112]
    ldp d12, d13, [sp, #128]
    ldp d14, d15, [sp, #144]
    ldp x29, x30, [sp], #192
    ret

ROUTINE rt_trapped                      // x30 = address the table of traps knows
    stp x17, x18, [sp, #-16]!
    adrp x17, _saved@PAGE
    add x17, x17, _saved@PAGEOFF
    stp x0, x1, [x17]
    stp x2, x3, [x17, #16]
    stp x4, x5, [x17, #32]
    stp x6, x7, [x17, #48]
    stp x8, x9, [x17, #64]
    stp x10, x11, [x17, #80]
    stp x12, x13, [x17, #96]
    stp x14, x15, [x17, #112]
    str x16, [x17, #128]
    stp x19, x20, [x17, #152]
    stp x21, x22, [x17, #168]
    stp x23, x24, [x17, #184]
    stp x25, x26, [x17, #200]
    stp x27, x28, [x17, #216]
    stp d0, d1, [x17, #256]
    stp d2, d3, [x17, #272]
    add sp, sp, #16
    mov x19, x17
    mov x20, x30
    mov x0, x30
    bl _find_image
    cbz x0, Lunknown
    mov x21, x0                         // block, x1 = offset in the code
    ldp w2, w3, [x21, #24]              // trap rows
    add x3, x21, x3
1:  cbz w2, Lunknown
    ldr w4, [x3], #16
    sub w2, w2, #1
    cmp w4, w1
    b.ne 1b
    sub x22, x3, #16                    // the row
    adrp x9, _current@PAGE
    ldr x9, [x9, _current@PAGEOFF]
    ldr x23, [x9, #168]
    add x23, x23, #80                   // the record
    ldr w4, [x22, #4]
    and w5, w4, #0x7fffffff
    ldp w6, w7, [x21, #48]
    add x7, x21, x7
    add x7, x7, x5, lsl #5              // the site
    ldr w8, [x7]
    stp x8, x7, [x23]
    str x20, [x23, #32]
    ldr w0, [x22, #8]
    bl _operand
    str x0, [x23, #16]
    ldr w0, [x22, #12]
    bl _operand
    str x0, [x23, #24]
    // Callers: the frame records up to the one of rt_run
    add x24, x23, #48
    mov x25, #0
    ldr w4, [x22, #4]
    tbz w4, #31, 2f
    ldr x16, [x19, #128]
    str x16, [x24]
    mov x25, #1
2:  adrp x9, _current@PAGE
    ldr x9, [x9, _current@PAGEOFF]
    mov x26, x29
3:  cmp x26, x9
    b.hs 4f
    cmp x25, #32
    b.eq 4f
    ldp x26, x27, [x26]
    str x27, [x24, x25, lsl #3]
    add x25, x25, #1
    b 3b
4:  str x25, [x23, #40]
    mov sp, x9
    mov w0, #1
    b _rt_left
Lunknown:
    brk #1

// x0 = address -> x0 = block of the image or 0, x1 = offset in its code
.p2align 4
_find_image:
    adrp x1, _number@PAGE
    ldr x2, [x1, _number@PAGEOFF]
    adrp x3, _images@PAGE
    add x3, x3, _images@PAGEOFF
1:  cbz x2, 2f
    ldr x4, [x3], #8
    sub x2, x2, #1
    ldp x5, x6, [x4, #8]
    add x5, x5, x4
    sub x1, x0, x5
    cmp x1, x6
    b.hi 1b
    mov x0, x4
    ret
2:  mov x0, #0
    ret

// w0 = where an operand is (L_* of compiler/obj.r) -> its value. Only registers and numbers
.p2align 4
_operand:
    and w1, w0, #255
    lsr w2, w0, #8
    cmp w1, #1
    b.eq 1f
    cmp w1, #2
    b.eq 2f
    cmp w1, #3
    csel x0, x2, xzr, eq
    ret
1:  ldr x0, [x19, x2, lsl #3]
    ret
2:  ldr x0, [x19, x2, lsl #3]
    sxtw x0, w0
    ret

// record, buffer, capacity -> length. Everything the block tells about the failure
ROUTINE rt_trap_text
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr x0, [x19, #32]
    bl _find_image
    mov x22, x0
    ldp w4, w5, [x22, #64]
    add x23, x22, x4                    // strings
    ldp w6, w7, [x22, #56]
    add x24, x22, x7                    // files
    ldr x8, [x19, #8]                   // site
    sub sp, sp, #96
    ldr x9, [x19]
    str x9, [sp]                        // kind
    ldr w9, [x8, #4]
    ldr w9, [x24, x9, lsl #2]
    add x9, x23, x9
    ldr w10, [x9], #4
    stp x10, x9, [sp, #8]               // file
    ldp w9, w10, [x8, #8]
    stp x9, x10, [sp, #24]              // line, column
    ldr w9, [x8, #16]
    add x9, x23, x9
    ldr w10, [x9], #4
    stp x10, x9, [sp, #40]              // text
    ldr w9, [x8, #20]
    add x9, x23, x9
    ldr w10, [x9], #4
    stp x10, x9, [sp, #56]              // name of the left operand
    ldp x9, x10, [x19, #16]
    stp x9, x10, [sp, #72]
    mov x0, x20
    mov x1, x21
    adrp x2, Lformat@PAGE
    add x2, x2, Lformat@PAGEOFF
    bl _snprintf
    add sp, sp, #96
    mov x25, x0
    add x19, x19, #40
    ldr x24, [x19], #8
Lcaller:
    cbz x24, Ltold
    sub x24, x24, #1
    ldr x0, [x19], #8
    bl _find_image
    cbz x0, Lcaller
    ldp w4, w5, [x0, #64]
    add x4, x0, x4
    // The function: the last row that starts in front of the address
    ldp w6, w7, [x0, #40]
    add x7, x0, x7
    mov x8, #0
1:  cbz w6, 2f
    ldp w9, w10, [x7]
    ldr w11, [x7, #8]
    cmp w9, w1
    csel x8, x11, x8, lo
    add x7, x7, #12
    sub w6, w6, #1
    b 1b
2:  add x8, x4, x8
    ldr w9, [x8], #4
    ldp w6, w7, [x0, #32]
    add x7, x0, x7
    mov x12, #0
3:  cbz w6, 4f
    ldp w10, w11, [x7], #12
    sub w6, w6, #1
    cmp w10, w1
    b.ne 3b
    mov w12, w11
4:  sub sp, sp, #32
    stp x9, x8, [sp]
    str x12, [sp, #16]
    add x0, x20, x25
    sub x1, x21, x25
    adrp x2, Lcalled@PAGE
    add x2, x2, Lcalled@PAGEOFF
    bl _snprintf
    add sp, sp, #32
    add x25, x25, x0
    b Lcaller
Ltold:
    mov x0, x25
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
.section __TEXT,__cstring,cstring_literals
Lformat: .asciz "error: kind %ld at %.*s:%ld:%ld, %.*s, %.*s = %ld, right = %ld\n"
Lcalled: .asciz "  called from %.*s, line %ld\n"
Lnumber: .asciz "%ld\n"
.text

ROUTINE rt_out                          // address, bytes
    mov x2, x1
    mov x1, x0
    mov w0, #1
    b _write

ROUTINE rt_err
    mov x2, x1
    mov x1, x0
    mov w0, #2
    b _write

ROUTINE rt_flush
    mov x0, #0
    ret

ROUTINE rt_test_print                   // number
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    str x0, [sp, #-16]!
    add x0, x29, #16
    mov x1, #48
    adrp x2, Lnumber@PAGE
    add x2, x2, Lnumber@PAGEOFF
    bl _snprintf
    add sp, sp, #16
    mov x1, x0
    add x0, x29, #16
    bl _rt_out
    ldp x29, x30, [sp], #64
    ret

// argc, argv, envp, apple, information block, entry
.p2align 4
.globl _rt_start
_rt_start:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x5, xzr, [sp, #16]              // { entry, result }
    sub sp, sp, #1024
    mov x0, x4
    bl _rt_image_add
    mov x0, sp
    adrp x1, _enter@PAGE
    add x1, x1, _enter@PAGEOFF
    add x2, x29, #16
    bl _rt_run
    cbnz w0, 1f
    ldr x0, [x29, #24]
    mov sp, x29
    ldp x29, x30, [sp], #32
    ret
1:  add x0, sp, #80
    sub sp, sp, #4096
    mov x1, sp
    mov x2, #4096
    bl _rt_trap_text
    mov x1, x0
    mov x0, sp
    bl _rt_err
    mov w0, #101
    mov sp, x29
    ldp x29, x30, [sp], #32
    ret

.p2align 4
_enter:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x9, [x0]
    blr x9
    str x0, [x19, #8]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Never called: must not be in any program
.p2align 4
.globl _rt_nobody
_rt_nobody:
    b _getpid
