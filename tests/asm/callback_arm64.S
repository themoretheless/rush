// Exercise the public RushAsmStr callback and the original raw-byte ABI
// through a single compiled program. Embedded NULs must survive both paths.
#include "../../src/compiler/defs.inc"

.section __TEXT,__const
Lsource:
    .ascii "let s = call_tool(\"t\", \"{}\"); if len(s) == 0 { 0 } else { len(s)*1000 + s[0] + s[2] }"
LsourceEnd:
.p2align 3
Lpublic:
    .quad 3
    .byte 'x',0,'y'
Llegacy:
    .byte 'a',0,'b'
.p2align 3
Linvalid:
    .quad -1

.text
.p2align 2
LpublicCallback:
    cmp x1, #1
    b.ne LnullCallback
    ldrb w8, [x0]
    cmp w8, #'t'
    b.ne LnullCallback
    cmp x3, #2
    b.ne LnullCallback
    ldrh w8, [x2]
    mov w9, #0x7d7b
    cmp w8, w9
    b.ne LnullCallback
    adrp x0, Lpublic@PAGE
    add x0, x0, Lpublic@PAGEOFF
    ret
LlegacyCallback:
    mov x8, #3
    str x8, [x4]
    adrp x0, Llegacy@PAGE
    add x0, x0, Llegacy@PAGEOFF
    ret
LlegacyEmpty:
    str xzr, [x4]
    adrp x0, Lpublic@PAGE
    add x0, x0, Lpublic@PAGEOFF
    ret
LlegacyOverflow:
    mov x8, #-2
    str x8, [x4]
    adrp x0, Llegacy@PAGE
    add x0, x0, Llegacy@PAGEOFF
    ret
LpublicOverflow:
    adrp x0, Linvalid@PAGE
    add x0, x0, Linvalid@PAGEOFF
    ret
LnullCallback:
    mov x0, #0
    ret

// Each failed case returns its ordinal as the exit status.
.macro CHECK_CALLBACK
    add w20, w20, #1
    adr x0, $0
    bl _rush_code_mode_set_handler
    mov x0, x19
    add x1, sp, #32
    bl _rush_asm_exec
    cbnz w0, Ldone
    ldr x8, [sp, #(32+RES_TY_OFF)]
    cbnz x8, Ldone
    ldr x8, [sp, #(32+RES_VAL_OFF)]
    cmp x8, #$1
    b.ne Ldone
.endm

.globl _main
_main:
    stp x29, x30, [sp, #-(32+RES_SIZE)]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x0, Lsource@PAGE
    add x0, x0, Lsource@PAGEOFF
    mov x1, #(LsourceEnd-Lsource)
    mov w2, #4096
    bl _rush_asm_compile
    mov w20, #7
    cbz x0, Lexit
    mov x19, x0
    mov w20, #0
    CHECK_CALLBACK LpublicCallback, 3241
    CHECK_CALLBACK LlegacyCallback, 3195
    CHECK_CALLBACK LlegacyEmpty, 0
    CHECK_CALLBACK LlegacyOverflow, 0
    CHECK_CALLBACK LpublicOverflow, 0
    CHECK_CALLBACK LnullCallback, 0
    mov w20, #0
Ldone:
    mov x0, #0
    bl _rush_code_mode_set_handler
    mov x0, x19
    bl _rush_asm_free
Lexit:
    mov w0, w20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #(32+RES_SIZE)
    ret
