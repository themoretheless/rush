// =========================================================================
// Unary: -, !, await
// =========================================================================
#include "vector_ops.inc"
#include "impl.inc"
#include "traits.inc"
#include "lambda.inc"

.Lparse_unary:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]

    bl .Lpeek_kind
    cmp w0, #TOK_MINUS
    b.ne 1f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lemit_auto_await
    mov w20, w0
    cmp w20, #TY_FLOAT
    b.eq 11f
    cbz w20, 9f
    mov w0, w20
    bl .Ltry_op_unary
    cbnz w1, .Lu_op_done
    ldr x9, [x19, #COMP_MODULES]
    cbnz x9, 12f
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
12:
    mov w0, #5
    bl .Lvector_op
.Lu_op_done:
    mov w1, #0
    b .Lu_done
9:
    // neg x0, x0 = 0xCB0003E0
    EMIT 0xCB0003E0
    mov w0, w20
    mov w1, #0
    b .Lu_done
11:
    // fneg d0, d0 = 0x1E614000
    EMIT 0x1E614000
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lu_done
1:
    cmp w0, #TOK_BANG
    b.ne 15f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lcoerce_bool_x0
    // cmp x0, #0; cset x0, eq (0x9A9F17E0)
    EMIT 0xF100001F
    EMIT 0x9A9F17E0
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
15:
    cmp w0, #TOK_TILDE
    b.ne 2f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.eq 16f
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
16:
    EMIT 0xAA2003E0             // mvn x0, x0
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
2:
    cmp w0, #TOK_KW_AWAIT
    b.ne 3f
    bl .Ladvance
    bl .Lparse_unary
    mov w20, w0
    tbz w20, #14, 22f
    adrp x0, _rush_jit_await@GOTPAGE
    ldr x0, [x0, _rush_jit_await@GOTPAGEOFF]
    bl .Lemit_call_abs
    bic w20, w20, #TY_TASK
    cmp w20, #TY_FLOAT
    b.ne 22f
    EMIT 0x9E670000             // fmov d0, x0
22:
    mov w0, w20
    mov w1, #0
    b .Lu_done
3:
    bl .Lparse_postfix
.Lu_done:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// =========================================================================
// Unified Pipe Operator: | await | .field | [idx] | fn(...) | int | float
// =========================================================================
#include "pipe.inc"
