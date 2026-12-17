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
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_undef
    bic w9, w0, #TY_CONST
    cbz w9, 1f                  // TY_INT
    cmp w9, #TY_FLOAT
    b.eq 1f
    cmp w9, #TY_STR
    b.eq 1f
    cmp w9, #TY_RANGE
    b.eq 1f
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lp_undef
1:
    orr w21, w9, #TY_ARRAY
    mov w22, w9
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w22, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
2:
    movz w0, #0xf841, lsl #16
    movk w0, #0x07e1               // pop length to x1, x0 = initializer
    bl .Lemit
    adrp x0, _rush_jit_array_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_array_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lp_array_copy:
    // array_copy(dst: T[], doff: int, src: T[], soff: int, cnt: int) -> int
    bl .Lparse_expr
    bl .Lemit_auto_await
    tbz w0, #15, .Larr_undef
    tbnz w0, #13, .Larr_undef
    tbnz w0, #14, .Larr_undef
    and w21, w0, #0x7FFF
    bic w21, w21, #TY_CONST
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    tbz w0, #15, .Larr_undef
    tbnz w0, #14, .Larr_undef
    and w9, w0, #0x7FFF
    bic w9, w9, #TY_CONST
    cmp w9, w21
    b.ne .Larr_undef
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E4            // mov x4, x0 (cnt)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E3            // ldr x3, [sp], #16 (soff)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2            // ldr x2, [sp], #16 (src)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (doff)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (dst)
    bl .Lemit
    adrp x0, _rush_jit_array_copy@GOTPAGE
    ldr x0, [x0, _rush_jit_array_copy@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Larr_undef:
    b .Lp_undef
