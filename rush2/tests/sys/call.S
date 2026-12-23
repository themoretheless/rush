#include "rt.inc"
// sys_call(fn, seven arguments) -> x0 of fn. Every call of the harness goes through here: the registers that the C convention
// keeps have known contents before and are compared afterwards.
.arch armv8.5-a
.text
.p2align 4
PUBLIC sys_call
    stp x29, x30, [sp, #-176]!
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
    str x0, [sp, #160]
    mov x9, #0x5AA5
    movk x9, #0x1234, lsl #48
    .irp n, 19,20,21,22,23,24,25,26,27,28
    add x\n, x9, #\n
    .endr
    .irp n, 8,9,10,11,12,13,14,15
    add x10, x9, #(\n + 100)
    fmov d\n, x10
    .endr
    mov x16, x0
    mov x0, x1
    mov x1, x2
    mov x2, x3
    mov x3, x4
    mov x4, x5
    mov x5, x6
    mov x6, x7
    blr x16
    mov x9, #0x5AA5
    movk x9, #0x1234, lsl #48
    mov x12, #0
    .irp n, 19,20,21,22,23,24,25,26,27,28
    add x10, x9, #\n
    eor x10, x10, x\n
    orr x12, x12, x10
    .endr
    .irp n, 8,9,10,11,12,13,14,15
    add x10, x9, #(\n + 100)
    fmov x11, d\n
    eor x10, x10, x11
    orr x12, x12, x10
    .endr
    mov x10, sp
    eor x10, x10, x29
    orr x12, x12, x10
    mov sp, x29
    cbnz x12, 9f
1:  ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp d8, d9, [sp, #96]
    ldp d10, d11, [sp, #112]
    ldp d12, d13, [sp, #128]
    ldp d14, d15, [sp, #144]
    ldp x29, x30, [sp], #176
    ret
9:  str x0, [sp, #168]
    ldr x0, [sp, #160]
#ifdef __ELF__
    bl sys_call_spoiled
#else
    bl _sys_call_spoiled
#endif
    ldr x0, [sp, #168]
    b 1b

CONSTANTS
.p2align 3
PUBLIC sys_task_bytes
    .quad TASK_BYTES
PUBLIC sys_task_trap
    .quad TASK_TRAP
