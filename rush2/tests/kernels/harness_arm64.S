// uint64_t checked_call(void *fn, const uint64_t ints[16], double floats[8], uint64_t *result)
// Calls fn with x0..x7 and eight more words on the stack from ints and v0..v7 from floats
// (16 bytes each), and looks whether it kept what a C function has to keep.
// result[0] = x0, floats[0] = q0 of the call. Returns 0 or the number of the first broken rule:
// 19..28 = xN, 108..115 = dN, 200 = streaming mode or ZA left on, 201 = FPCR changed.
.arch armv8.6-a+sme2
.text
.p2align 4
#ifdef __ELF__
.globl checked_call
checked_call:
#else
.globl _checked_call
_checked_call:
#endif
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
    stp x2, x3, [sp, #160]
    mov x16, x0
    mov x17, x1
    ldp q0, q1, [x2]
    ldp q2, q3, [x2, #32]
    ldp q4, q5, [x2, #64]
    ldp q6, q7, [x2, #96]
    sub sp, sp, #64
    ldp x8, x9, [x17, #64]
    stp x8, x9, [sp]
    ldp x8, x9, [x17, #80]
    stp x8, x9, [sp, #16]
    ldp x8, x9, [x17, #96]
    stp x8, x9, [sp, #32]
    ldp x8, x9, [x17, #112]
    stp x8, x9, [sp, #48]
.irp r, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28
    mov x\r, #0x1234
    movk x\r, #\r, lsl #48
.endr
.irp r, 8, 9, 10, 11, 12, 13, 14, 15
    mov x9, #0x4321
    movk x9, #\r, lsl #48
    fmov d\r, x9
.endr
    ldp x0, x1, [x17]
    ldp x2, x3, [x17, #16]
    ldp x4, x5, [x17, #32]
    ldp x6, x7, [x17, #48]
    blr x16
    add sp, sp, #64
    ldp x9, x10, [x29, #160]
    str q0, [x9]
    str x0, [x10]
.irp r, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28
    mov x9, #0x1234
    movk x9, #\r, lsl #48
    mov x0, #\r
    cmp x9, x\r
    b.ne 9f
.endr
.irp r, 8, 9, 10, 11, 12, 13, 14, 15
    mov x9, #0x4321
    movk x9, #\r, lsl #48
    fmov x10, d\r
    mov x0, #100 + \r
    cmp x9, x10
    b.ne 9f
.endr
#ifdef __ELF__
    adrp x9, _rk_feature_word
    ldr x9, [x9, :lo12:_rk_feature_word]
#else
    adrp x9, _rk_feature_word@PAGE
    ldr x9, [x9, _rk_feature_word@PAGEOFF]
#endif
    tbz x9, #0, 1f
    mrs x9, SVCR
    mov x0, #200
    cbnz x9, 9f
1:  mrs x9, FPCR
    mov x0, #201
    cbnz x9, 9f
    mov x0, #0
9:  ldp x19, x20, [x29, #16]
    ldp x21, x22, [x29, #32]
    ldp x23, x24, [x29, #48]
    ldp x25, x26, [x29, #64]
    ldp x27, x28, [x29, #80]
    ldp d8, d9, [x29, #96]
    ldp d10, d11, [x29, #112]
    ldp d12, d13, [x29, #128]
    ldp d14, d15, [x29, #144]
    mov sp, x29
    ldp x29, x30, [sp], #176
    ret
