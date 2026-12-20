.Lparse_if:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w23, w0
    bl .Ladvance                // consume 'if'
    bl .Lpeek_kind
    cmp w0, #TOK_KW_LET
    b.ne .Lif_normal
    mov w0, w23
    bl .Lparse_if_let
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lif_normal:
    ldr x9, [x19, #COMP_EXPECTED_TY]
    sub sp, sp, #32
    str x9, [sp, #0]
    str xzr, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    bl .Lcoerce_bool_x0
    ldr x9, [sp, #0]
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lemit_cbz_or_fuse_cset
    mov x20, x0                 // patch_else
    bl .Lsave_moved_mask
    str x0, [sp, #8]            // pre_moved_mask
    bl .Lparse_block
    mov w22, w0                 // preserve the then-arm type
    mov w0, #TOK_KW_ELSE
    bl .Lmatch
    cbz w0, 1f
    bl .Lsave_moved_mask
    str x0, [sp, #16]           // then_moved_mask
    ldr x0, [sp, #8]
    bl .Lrestore_moved_mask
    ldr x9, [sp, #0]
    cbnz x9, 101f
    uxtw x9, w22
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
101:
    bl .Lcur_word
    mov x21, x0                 // patch_end
    EMIT 0x14000000             // b end
    bl .Lcur_word
    mov x1, x0
    mov x0, x20
    mov w2, #1                  // imm19
    bl .Lpatch_word
    bl .Lpeek_kind
    cmp w0, #TOK_KW_IF
    b.ne 2f
    mov w0, w23
    bl .Lparse_if
    b 3f
2:
    bl .Lparse_block
3:
    cmp w0, w22
    b.eq 5f
    orr w9, w0, #TY_CONST
    orr w10, w22, #TY_CONST
    cmp w9, w10
    b.ne 30f
    mov w22, w9
    b 5f
30:
    cbz w23, 6f
    mov x9, #-1
    RUSH_REJECT                 // cannot join different register classes
6:
    mov w22, #TY_INT
5:
    ldr x0, [sp, #16]
    bl .Lmerge_moved_mask
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #0                  // B
    bl .Lpatch_word
    b 4f
1:
    cbz w23, 7f
    cbz w22, 7f                 // false condition leaves integer zero
    mov x9, #-1
    RUSH_REJECT
7:
    mov w22, #TY_INT
    bl .Lcur_word
    mov x1, x0
    mov x0, x20
    mov w2, #1
    bl .Lpatch_word
4:
    ldr x9, [sp, #0]
    add sp, sp, #32
    str x9, [x19, #COMP_EXPECTED_TY]
    mov w0, w22
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
