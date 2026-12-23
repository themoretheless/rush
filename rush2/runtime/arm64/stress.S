// Only in the build for stress tests (-DRT_STRESS): a random time passes at the places where the order of steps
// of several threads matters, so that rare orders become frequent.
#include "rt.inc"

#ifdef RT_STRESS
// Keeps all registers and the flags
INNER rt__stress
    sub sp, sp, #192
    stp x29, x30, [sp]
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    stp x8, x9, [sp, #80]
    stp x10, x11, [sp, #96]
    stp x12, x13, [sp, #112]
    stp x14, x15, [sp, #128]
    stp x16, x17, [sp, #144]
    mrs x0, NZCV
    str x0, [sp, #160]
    mrs x0, CNTVCT_EL0
    THREAD_MARK x1
    eor x0, x0, x1, lsr #12
    movz x1, #0x7C15
    movk x1, #0x7F4A, lsl #16
    movk x1, #0x79B9, lsl #32
    movk x1, #0x9E37, lsl #48
    mul x0, x0, x1
    lsr x1, x0, #61
    cbz x1, 2f
    cmp x1, #2
    b.hi 3f
    ubfx x1, x0, #40, #11               // up to 2047 rounds
1:  isb
    subs x1, x1, #1
    b.hi 1b
    b 3f
2:  bl _sched_yield
3:  ldr x0, [sp, #160]
    msr NZCV, x0
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    ldp x6, x7, [sp, #64]
    ldp x8, x9, [sp, #80]
    ldp x10, x11, [sp, #96]
    ldp x12, x13, [sp, #112]
    ldp x14, x15, [sp, #128]
    ldp x16, x17, [sp, #144]
    ldp x29, x30, [sp]
    add sp, sp, #192
    ret
#endif
