// Bitwise & and ^ (below ==/!=, above &&)
.Lparse_bitand:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_eq
    mov w20, w0
.Lba_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_AMP
    b.ne .Lba_done
    cmp w20, #TY_INT
    b.ne .Lba_slow
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lba_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_IDENT
    b.ne .Lba_slow
    mov x21, x0
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lba_chk_loc
    ldr w0, [x0, #TOK_KIND_OFF]
    mov w1, #1
    bl .Lis_rhs_cont_tok
    cbnz w0, .Lba_slow
.Lba_chk_loc:
    mov x0, x21
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lba_slow
    cbnz w2, .Lba_slow
    mov w21, w0                 // local slot
    bl .Ladvance                // '&'
    bl .Ladvance                // ident
    mov w0, w21
    mov w1, #1
    bl .Lemit_load_local_reg
    EMIT 0x8A010000             // and x0, x0, x1
    mov w20, #TY_INT
    b .Lba_loop
.Lba_slow:
    bl .Ladvance                // '&'
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    stp x20, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_push
    bl .Lparse_eq
    bl .Lemit_auto_await
    mov w21, w0
    ldp x20, xzr, [sp], #16
    cmp w21, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E780000
1:
    cmp w20, #TY_FLOAT
    b.eq 2f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    b 3f
2:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
    EMIT 0x9E780021
3:
    EMIT 0x8A000020             // and x0, x1, x0
    mov w20, #TY_INT
    b .Lba_loop
.Lba_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lparse_bitxor:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_bitand
    mov w20, w0
.Lbx_loop:
    mov w0, #TOK_CARET
    bl .Lmatch
    cbz w0, .Lbx_done
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    stp x20, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_push
    bl .Lparse_bitand
    bl .Lemit_auto_await
    mov w21, w0
    ldp x20, xzr, [sp], #16
    cmp w21, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E780000
1:
    cmp w20, #TY_FLOAT
    b.eq 2f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    b 3f
2:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
    EMIT 0x9E780021
3:
    EMIT 0xCA000020             // eor x0, x1, x0
    mov w20, #TY_INT
    b .Lbx_loop
.Lbx_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Short-circuit && and ||
.Lparse_and:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_bitxor
    mov w20, w0
.Land_loop:
    mov w0, #TOK_AND
    bl .Lmatch
    cbz w0, .Land_done
    mov w0, w20
    bl .Lcoerce_bool_x0
    bl .Lcur_word
    mov x21, x0
    EMIT 0xB4000000             // cbz x0, false
    bl .Lparse_bitxor
    bl .Lcoerce_bool_x0
    // cmp x0, #0; cset x0, ne (normalize to 0/1)
    EMIT 0xF100001F
    EMIT 0x9A9F07E0
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #1
    bl .Lpatch_word
    mov w20, #TY_INT
    b .Land_loop
.Land_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lparse_or:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_and
    mov w20, w0
.Lor_loop:
    mov w0, #TOK_OR
    bl .Lmatch
    cbz w0, .Lor_done
    mov w0, w20
    bl .Lcoerce_bool_x0
    EMIT 0xF100001F
    EMIT 0x9A9F07E0             // normalize lhs to 0/1
    bl .Lcur_word
    mov x21, x0
    EMIT 0xB5000000             // cbnz x0, true
    bl .Lparse_and
    bl .Lcoerce_bool_x0
    EMIT 0xF100001F
    EMIT 0x9A9F07E0
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #1
    bl .Lpatch_word
    mov w20, #TY_INT
    b .Lor_loop
.Lor_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
