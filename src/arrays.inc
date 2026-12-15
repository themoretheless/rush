// Typed reference arrays use the high bit of the 16-bit specialization
// type. Primitive buffers remain packed and keep their existing ABI.
.Lp_array:
    // A prepared session must not retain per-query struct references.
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w22, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w22
    bl .Lemit_auto_await
    cmp w0, #TY_STRUCT_BASE
    b.lo .Lp_undef
    cmp w0, #TY_TASK
    b.hs .Lp_undef
    orr w21, w0, #TY_ARRAY
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xf841, lsl #16
    movk w0, #0x07e1               // pop length to x1, x0 = initializer
    bl .Lemit
    adrp x0, _rush_jit_array_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_array_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done
