// Emit string literal from source token span [x0_start_pos, x1_end_pos). Preserves d0/d1.
.Lemit_src_span_lit:
    cmp x1, x0
    b.le 1f
    ldr x9, [x19, #COMP_TOKS]
    lsl x2, x0, #5
    add x2, x9, x2
    ldr x10, [x2, #TOK_PTR_OFF]
    ldr w12, [x2, #TOK_KIND_OFF]
    cmp w12, #TOK_STRING
    b.ne 2f
    sub x10, x10, #1
2:
    sub x3, x1, #1
    lsl x3, x3, #5
    add x3, x9, x3
    ldr x11, [x3, #TOK_PTR_OFF]
    ldr w12, [x3, #TOK_LEN_OFF]
    add x11, x11, x12
    ldr w12, [x3, #TOK_KIND_OFF]
    cmp w12, #TOK_STRING
    b.ne 3f
    add x11, x11, #1
3:
    subs x12, x11, x10
    b.ls 1f
    cmp x12, #256
    b.hi 1f
    mov x0, x10
    mov w1, w12
    b .Lemit_str_lit_bytes
1:
    mov x0, #0
    mov w1, #0
    b .Lemit_str_lit_bytes

// assert(cond[, msg_str]) (x0 = fn_tok) -> w0 = TY_INT
.Lparse_assert:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // cond_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    bl .Lcoerce_bool_x0
    ldr x22, [x19, #COMP_POS]   // cond_end_pos

    bl .Lcur_word
    mov x23, x0                 // patch_pass (cbnz x0, pass)
    EMIT 0xB5000000

    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, 1f
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_STR
    b.eq 2f
    RUSH_ERR ERR_TYPE_MISMATCH
    b 2f
1:
    mov x0, x21
    mov x1, x22
    bl .Lemit_src_span_lit
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0 (msg)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_fail@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_fail@GOTPAGEOFF]
    bl .Lemit_local_call

    bl .Lcur_word
    mov x1, x0
    mov x0, x23
    mov w2, #1
    bl .Lpatch_word
    EMIT 0xD2800020             // movz x0, #1
    mov w0, #TY_INT
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// assert_eq(lhs, rhs) (x0 = fn_tok) -> w0 = TY_INT
.Lparse_assert_eq:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // args_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // lhs_ty
    mov w0, w22
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w23, w0                 // rhs_ty
    ldr x24, [x19, #COMP_POS]   // args_end_pos
    mov w0, #TOK_RPAREN
    bl .Lexpect

    orr w9, w22, w23
    cbz w9, .Laeq_int
    cmp w9, #TY_FLOAT
    b.ls .Laeq_flt
    bic w9, w22, #TY_CONST
    cmp w9, #TY_STR
    b.ne .Laeq_err
    bic w9, w23, #TY_CONST
    cmp w9, #TY_STR
    b.ne .Laeq_err

    // str == str
    mov w0, #TY_INT
    bl .Lemit_push              // [sp,#0]=rhs, [sp,#16]=lhs
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit
    EMIT 0xAA0003E3             // mov x3, x0 (expr)
    EMIT 0xF84107E2             // ldr x2, [sp], #16 (rhs)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (lhs)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_str@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_str@GOTPAGEOFF]
    bl .Lemit_local_call
    b .Laeq_ok

.Laeq_int:
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (lhs)
    EMIT 0xEB00003F             // cmp x1, x0
    bl .Lcur_word
    mov x25, x0                 // patch_pass (b.eq)
    EMIT 0x54000000
    EMIT 0xA9BF03E1             // stp x1, x0, [sp, #-16]! (lhs, rhs)
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit
    EMIT 0xAA0003E3             // mov x3, x0 (expr)
    EMIT 0xA8C10BE1             // ldp x1, x2, [sp], #16 (lhs, rhs)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_i64@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1
    bl .Lpatch_word
    EMIT 0xD2800020             // movz x0, #1
    b .Laeq_ok

.Laeq_flt:
    mov w0, w23
    bl .Lcoerce_d0              // d0 = rhs
    cmp w22, #TY_FLOAT
    b.eq 1f
    EMIT 0xF84107E1             // ldr x1, [sp], #16
    EMIT 0x9E620021             // scvtf d1, x1
    b 2f
1:
    EMIT 0xFC4107E1             // ldr d1, [sp], #16
2:
    EMIT 0x1E602020             // fcmp d1, d0
    bl .Lcur_word
    mov x25, x0
    EMIT 0x54000000             // b.eq pass
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit      // preserves d0/d1
    EMIT 0xAA0003E1             // mov x1, x0 (expr)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_f64@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1
    bl .Lpatch_word
    EMIT 0xD2800020             // movz x0, #1
    b .Laeq_ok

.Laeq_err:
    RUSH_ERR ERR_TYPE_MISMATCH
.Laeq_ok:
    mov w0, #TY_INT
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// dbg(expr) (x0 = fn_tok) -> w0 = expr_ty
.Lparse_dbg:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // expr_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // orig_ty (with TY_CONST)
    ldr x23, [x19, #COMP_POS]   // expr_end_pos
    mov w0, #TOK_RPAREN
    bl .Lexpect

    bic w9, w22, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq .Ldbg_flt
    cbz w9, .Ldbg_i64
    cmp w9, #TY_STR
    b.eq .Ldbg_str
    cmp w9, #TY_RANGE
    b.eq .Ldbg_range
    cmp w9, #TY_F32_BUF
    b.eq .Ldbg_buf
    sub w10, w9, #TY_I64_BUF
    cmp w10, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Ldbg_buf
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Ldbg_done

.Ldbg_i64:
    adrp x0, _rush_asm_dbg_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_i64@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_str:
    adrp x0, _rush_asm_dbg_str@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_str@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_range:
    adrp x0, _rush_asm_dbg_range@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_range@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_buf:
    adrp x0, _rush_asm_dbg_buf@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_buf@GOTPAGEOFF]
.Ldbg_gp:
    stp x0, xzr, [sp, #-16]!
    mov w0, #TY_INT
    bl .Lemit_push
    mov x0, x21
    mov x1, x23
    bl .Lemit_src_span_lit
    EMIT 0xAA0003E2             // mov x2, x0 (expr)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (val)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    ldp x0, xzr, [sp], #16
    bl .Lemit_local_call
    b .Ldbg_done

.Ldbg_flt:
    mov x0, x21
    mov x1, x23
    bl .Lemit_src_span_lit      // preserves d0
    EMIT 0xAA0003E1             // mov x1, x0 (expr)
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_dbg_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_f64@GOTPAGEOFF]
    bl .Lemit_local_call

.Ldbg_done:
    mov w0, w22
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
