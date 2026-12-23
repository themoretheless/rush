// Which registers does a routine leave alone? regs_check calls it with a different number in each register and
// compares afterwards.
.arch armv8.5-a
#include "os.inc"
.text

#define X_AT 96                         // x0..x30 after the call
#define V_AT 352                        // v0..v31 after the call
#define FRAME 880

.macro NUMBER_X n
    mov x\n, #0x1000 + \n
    movk x\n, #0x55AA, lsl #48
.endm
.macro NUMBER_V n
    mov w16, #0x70 + \n
    dup v\n\().16b, w16
.endm
.macro COMPARE_X n
    ldr x9, [sp, #X_AT + 8 * \n]
    mov x10, #0x1000 + \n
    movk x10, #0x55AA, lsl #48
    cmp x9, x10
    b.ne 9f
.endm

// regs_check(fn, args, all) -> 0, or 1 + number of the first register x, 101 + number of the first register v that is
// different. args = x0..x3 for fn; it gets back x0. all = 1: everything but x0..x3, x16, x17, x30 has to stay;
// 0: what the C convention keeps
.p2align 4
PUBLIC regs_check
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    sub sp, sp, #FRAME
    stp d8, d9, [sp, #16]
    stp d10, d11, [sp, #32]
    stp d12, d13, [sp, #48]
    stp d14, d15, [sp, #64]
    stp x1, x2, [sp]
    str x0, [sp, #80]
    .irp n, 4,5,6,7,8,9,10,11,12,13,14,15,19,20,21,22,23,24,25,26,27,28
    NUMBER_X \n
    .endr
    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    NUMBER_V \n
    .endr
    ldr x16, [sp]
    ldp x0, x1, [x16]
    ldp x2, x3, [x16, #16]
    ldr x17, [sp, #80]
    blr x17
    .irp n, 0,2,4,6,8,10,12,14,16
    str x\n, [sp, #X_AT + 8 * \n]
    .endr
    .irp n, 1,3,5,7,9,11,13,15,17
    str x\n, [sp, #X_AT + 8 * \n]
    .endr
    .irp n, 19,20,21,22,23,24,25,26,27,28
    str x\n, [sp, #X_AT + 8 * \n]
    .endr
    add x9, sp, #V_AT
    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    str q\n, [x9], #16
    .endr
    ldr x9, [sp]
    str x0, [x9]
    .irp n, 19,20,21,22,23,24,25,26,27,28
    mov x0, #1 + \n
    COMPARE_X \n
    .endr
    ldr x11, [sp, #8]
    // The lower halves of v8..v15
    mov w12, #8
1:  add x13, sp, #V_AT
    add x13, x13, w12, uxtw #4
    ldr x9, [x13]
    add w14, w12, #0x70
    dup v0.8b, w14
    fmov x10, d0
    add w0, w12, #101
    cmp x9, x10
    b.ne 9f
    add w12, w12, #1
    cmp w12, #16
    b.lo 1b
    cbz x11, 8f
    .irp n, 4,5,6,7,8,9,10,11,12,13,14,15
    mov x0, #1 + \n
    COMPARE_X \n
    .endr
    mov w12, #0
2:  add x13, sp, #V_AT
    add x13, x13, w12, uxtw #4
    ldp x9, x15, [x13]
    add w14, w12, #0x70
    dup v0.8b, w14
    fmov x10, d0
    add w0, w12, #101
    cmp x9, x10
    b.ne 9f
    cmp x15, x10
    b.ne 9f
    add w12, w12, #1
    cmp w12, #32
    b.lo 2b
8:  mov x0, #0
9:  ldp d8, d9, [sp, #16]
    ldp d10, d11, [sp, #32]
    ldp d12, d13, [sp, #48]
    ldp d14, d15, [sp, #64]
    add sp, sp, #FRAME
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp x29, x30, [sp], #96
    ret

// regs_spoil(env): writes over all registers a function has to keep and then fails: calls code_main(env), which
// must not come back
.p2align 4
PUBLIC regs_spoil
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    .irp n, 19,20,21,22,23,24,25,26,27,28
    mov x\n, #-1
    .endr
    .irp n, 8,9,10,11,12,13,14,15
    movi v\n\().16b, #0xFF
    .endr
    bl _code_main
    brk #1

// regs_c_fault(): a C function that calls another one and then reads a bad address
.p2align 4
PUBLIC regs_c_fault
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _getpid
    mov x0, #0
    str x0, [x0]
    ldp x29, x30, [sp], #16
    ret
