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
    str x25, [x19, #COMP_POS]
    bl .Lparse_primary
    mov w23, w0
.Lfield_next:
    tst w23, #(TY_ARRAY | TY_TASK | TY_CONST)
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
    mov w24, w2                 // is_readonly
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq 1f
    cmp w0, #TOK_LBRACKET
    b.ne .Lfield_write
1:
    mov w25, w0
    movz w0, #0xf940, lsl #16  // ldr x0, [x0, #offset]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    cmp w25, #TOK_DOT
    b.eq .Lfield_next
    tbnz w23, #14, .Lpe_err
    tbnz w23, #15, .Lpe_idx_loaded
    sub w0, w23, #TY_I64_BUF
    cmp w0, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpe_err
    b .Lpe_idx_loaded
.Lfield_read:
    str x25, [x19, #COMP_POS]
    b .Lpe_or

.Lfield_write:
    cbnz w24, .Lpe_err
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
    movz w0, #0xf940, lsl #16
    b 7f
6:
    cmp w21, #TOK_PERCENT_EQ
    b.eq .Lpe_err
    movz w0, #0xfd40, lsl #16   // ldr d0, [x0, #offset]
7:
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w23
    bl .Lemit_push
1:
    bl .Lparse_expr
    tbnz w23, #14, 91f
    tbz w0, #14, 91f
    bl .Lemit_auto_await
91:
    cmp w0, w23
    b.eq 92f
    orr w9, w0, #TY_CONST
    cmp w9, w23
    b.ne .Lpe_err
92:
    cmp w21, #TOK_EQ
    b.eq 4f
    cmp w23, #TY_FLOAT
    b.ne 8f
    movz w0, #0xfc41, lsl #16
    movk w0, #0x07e1           // pop old value into d1
    bl .Lemit
    bl .Lemit_float_compound
    b 4f
8:
    movz w0, #0xf841, lsl #16
    movk w0, #0x07e1           // pop old value into x1
    bl .Lemit
    cmp w21, #TOK_PLUS_EQ
    b.eq 2f
    cmp w21, #TOK_MINUS_EQ
    b.ne .Lpe_err
    movz w0, #0xcb00, lsl #16
    b 3f
2:
    movz w0, #0x8b00, lsl #16
3:
    movk w0, #0x0020
    bl .Lemit
4:
    movz w0, #0xf841, lsl #16
    movk w0, #0x07e1           // pop struct pointer into x1
    bl .Lemit
    movz w0, #0xf900, lsl #16
    cmp w23, #TY_FLOAT
    b.ne 5f
    movz w0, #0xfd00, lsl #16
5:
    orr w0, w0, #0x20          // str x0/d0, [x1, #offset]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w23
    b .Lpe_ret
