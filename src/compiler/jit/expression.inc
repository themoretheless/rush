// Skip balanced [ ... ] starting at cur pos
.Lskip_brack_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne 9f
    bl .Ladvance
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lpeek_kind
    cbz w0, 9f
    cmp w0, #TOK_LBRACKET
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RBRACKET
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Assignment: ident (= | += | -= | *= | /= | %=) expr  OR  ident[idx] (= | += | -= | *= | /= | %=) expr
.Lparse_expr:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    ldr x10, [x19, #COMP_STMT_DISCARD]
    stp x9, x10, [sp, #64]
    str xzr, [x19, #COMP_BLOCK_DISCARD]
    str xzr, [x19, #COMP_STMT_DISCARD]

    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpe_or
    bl .Lpeek_next_kind
    cmp w0, #TOK_LBRACKET
    b.eq .Lpe_chk_idx_assign
    cmp w0, #TOK_DOT
    b.eq .Lpe_fields
    mov w21, w0
    bl .Lis_assign_tok
    cbnz w0, .Lpe_assign_w21
    b .Lpe_or
