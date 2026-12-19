// Call sites use the same exact symbols in JIT and AOT. The compiler's
// program-local table is only enabled by 'use math' or a dependent module.
.macro RUSH_MATH
.section __TEXT,__cstring,cstring_literals
Lscalar_$0: .asciz "math_$0"
Lscalar_end_$0:
.section __DATA_CONST,__const
    .quad Lscalar_$0, _rush_math_$0
    .long Lscalar_end_$0-Lscalar_$0-6, $1
.endm
.section __DATA_CONST,__const
.p2align 3
.Lscalar_entries:
#include "math_functions.inc"
    .quad 0

.text
.p2align 2
// Return the entry for a call token, or zero.
.Lscalar_lookup:
    ldr x1, [x19, #COMP_MODULES]
    cbz x1, 4f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    adrp x21, .Lscalar_entries@PAGE
    add x21, x21, .Lscalar_entries@PAGEOFF
1:
    ldr x1, [x21]
    cbz x1, 2f
    add x1, x1, #5
    ldr w2, [x21, #16]
    mov x0, x20
    bl .Ltok_eq
    cbnz w0, 3f
    add x21, x21, #24
    b 1b
2:
    mov x21, #0
3:
    mov x0, x21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
4:
    mov x0, #0
    ret

.Lp_math:
    mov x0, x20
    bl .Lscalar_lookup
    cbz x0, .Lp_undef_x20
    mov x21, x0
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
    bl .Lcoerce_d0
    ldr w1, [x21, #20]
    cmp w1, #1
    b.eq 1f
    mov w0, #TY_FLOAT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
    bl .Lcoerce_d0
    movz w0, #0x1e60, lsl #16
    movk w0, #0x4001             // fmov d1, d0
    bl .Lemit
    movz w0, #0xfc41, lsl #16
    movk w0, #0x07e0             // ldr d0, [sp], #16
    bl .Lemit
1:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    ldr x0, [x21, #8]
    bl .Lemit_pure_call_abs
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
