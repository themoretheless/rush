// L-values rooted in a local pointer struct. Look ahead without emitting
// anything so a normal dotted read still goes through the postfix parser.
.Lpe_fields:
    ldr x25, [x19, #COMP_POS]
    bl .Ladvance
1:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfield_read
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq 1b
    cmp w0, #TOK_LBRACKET
    b.ne 2f
    bl .Lskip_brack_block
    bl .Lpeek_kind
2:
    mov w21, w0
    bl .Lis_assign_tok
    cbz w0, .Lfield_read
    // Determine root local region depth before advancing past base ident.
    ldr x0, [x19, #COMP_TOKS]
    add x0, x0, x25, lsl #5
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    mov w9, #0
    cbz x0, 21f
    ldr w9, [x0, #LOC_MUT_OFF]
    lsr w9, w9, #8
21:
    str x9, [x19, #COMP_LVAL_RDEPTH]
    str x25, [x19, #COMP_POS]
    bl .Lparse_primary
    mov w23, w0
.Lfield_next:
    tst w23, #TY_CONST
    b.ne .Lpe_imm_err
    tst w23, #(TY_ARRAY | TY_TASK)
    b.ne .Lpe_err
    cmp w23, #TY_STRUCT_BASE
    b.lt .Lpe_err
    bl .Ladvance
    bl .Lcur_tok
    mov x1, x0
    sub w0, w23, #TY_STRUCT_BASE
    bl .Lfind_struct_field
    tbnz x0, #63, .Lpe_err
    mov w22, w0
    mov w23, w1
    ldr w9, [x19, #COMP_LVAL_RDEPTH]
    and w24, w2, #1
    orr w24, w24, w9, lsl #8    // bit 0 = is_readonly, bits 8..15 = root region depth
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq 1f
    cmp w0, #TOK_LBRACKET
    b.ne .Lfield_write
1:
    mov w25, w0
    movz w0, #0xF940, lsl #16   // ldr x0, [x0, #offset]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    cmp w25, #TOK_DOT
    b.eq .Lfield_next
    tbnz w23, #14, .Lpe_err
    lsr w9, w24, #8
    str x9, [x19, #COMP_LVAL_RDEPTH]
    tbnz w23, #15, .Lpe_idx_loaded
    cmp w23, #TY_STRUCT_BASE
    b.hs .Lpe_idx_loaded
    cmp w23, #TY_F32_BUF
    b.eq .Lpe_idx_loaded
    sub w0, w23, #TY_I64_BUF
    cmp w0, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpe_err
    b .Lpe_idx_loaded
.Lfield_read:
    str x25, [x19, #COMP_POS]
    b .Lpe_or

.Lfield_write:
    tbnz w24, #0, .Lpe_err
    // Prepared sessions cannot retain pointers into a temporary query arena.
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lpe_err
    bl .Ladvance
    mov w0, #TY_INT
    bl .Lemit_push
    cmp w21, #TOK_EQ
    b.eq 1f
    cmp w23, #TY_FLOAT
    b.eq 6f
    cbnz w23, .Lpe_err
    movz w0, #0xF940, lsl #16
    b 7f
6:
    cmp w21, #TOK_PLUS_EQ
    b.eq 61f
    cmp w21, #TOK_MINUS_EQ
    b.eq 61f
    cmp w21, #TOK_STAR_EQ
    b.eq 61f
    cmp w21, #TOK_SLASH_EQ
    b.ne .Lpe_err
61:
    movz w0, #0xFD40, lsl #16   // ldr d0, [x0, #offset]
7:
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w23
    bl .Lemit_push
1:
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w25, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w25
    tbnz w23, #14, 91f
    tbz w0, #14, 91f
    bl .Lemit_auto_await
91:
    // Reject escaping region-allocated reference into an outer struct field.
    ldr x9, [x19, #COMP_REGION_DEPTH]
    lsr w10, w24, #8
    cmp w10, w9
    b.hs 90f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_reg_err
90:
    cmp w0, w23
    b.eq 92f
    orr w9, w0, #TY_CONST
    cmp w9, w23
    b.ne 93f
    b 92f
93:
    orr w9, w0, w23
    cmp w9, #TY_FLOAT
    b.hi 94f
    // An int and a float follow the rule for variables (.Lpe_eq)
    cbz w23, .Lpe_mixed_err
    bl .Lcoerce_d0
    b 92f
94:
    mov w1, w23
    bl .Ltry_coerce_to_dyn
    cbz w1, .Lpe_err
92:
    cmp w21, #TOK_EQ
    b.eq 4f
    cmp w23, #TY_FLOAT
    b.ne 8f
    EMIT 0xFC4107E1             // pop old value into d1
    bl .Lemit_float_compound
    b 4f
8:
    EMIT 0xF84107E1             // pop old value into x1
    cmp w21, #TOK_PLUS_EQ
    b.eq 2f
    cmp w21, #TOK_MINUS_EQ
    b.ne 30f
    movz w0, #0xCB00, lsl #16
    b 3f
2:
    movz w0, #0x8B00, lsl #16
    b 3f
30:
    cmp w21, #TOK_STAR_EQ
    b.ne 31f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C20
    b 32f
31:
    cmp w21, #TOK_SLASH_EQ
    b.ne 33f
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C20
    b 32f
33:
    cmp w21, #TOK_PERCENT_EQ
    b.ne 34f
    bl .Lemit_div_zero_check
    EMIT 0x9AC00C22             // sdiv x2, x1, x0
    movz w0, #0x9B00, lsl #16
    movk w0, #0x8440            // msub x0, x2, x0, x1
    b 32f
34:
    cmp w21, #TOK_AMP_EQ
    b.ne 35f
    movz w0, #0x8A00, lsl #16
    b 3f
35:
    cmp w21, #TOK_PIPE_EQ
    b.ne 36f
    movz w0, #0xAA00, lsl #16
    b 3f
36:
    cmp w21, #TOK_CARET_EQ
    b.ne 37f
    movz w0, #0xCA00, lsl #16
    b 3f
37:
    cmp w21, #TOK_SHL_EQ
    b.ne 38f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2020            // lsl x0, x1, x0
    b 32f
38:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2820            // asr x0, x1, x0
    b 32f
3:
    movk w0, #0x0020
32:
    bl .Lemit
4:
    EMIT 0xF84107E1             // pop struct pointer into x1
    movz w0, #0xF900, lsl #16
    cmp w23, #TY_FLOAT
    b.ne 5f
    movz w0, #0xFD00, lsl #16
5:
    orr w0, w0, #0x20           // str x0/d0, [x1, #offset]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w23
    b .Lpe_ret
