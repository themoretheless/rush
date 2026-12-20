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
    sub sp, sp, #48
    str x9, [sp, #0]
    str xzr, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    bl .Lcoerce_bool_x0
    ldr x9, [sp, #0]
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lemit_cbz_or_fuse_cset
    mov x20, x0                 // patch_else
    ldr x9, [x19, #COMP_FLOW_EXIT]
    str x9, [sp, #40]           // whether this point can be reached
    bl .Lsave_moved_mask
    str x0, [sp, #8]            // pre_moved_mask
    bl .Lparse_block
    mov w22, w0                 // preserve the then-arm type
    ldr x9, [x19, #COMP_BLOCK_END]
    str x9, [sp, #24]           // then_declared
    mov w0, #TOK_KW_ELSE
    bl .Lmatch
    cbz w0, 1f
    ldr x9, [x19, #COMP_RETYPED]
    str x9, [sp, #32]           // retyped before the else-arm
    str xzr, [x19, #COMP_RETYPED]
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
    // What both arms of a statement declared is declared from here on. An
    // arm that cannot fall through declares everything; a local the
    // else-arm gave another type is not the one the then-arm left. An
    // expression may sit where only some paths evaluate it, and joins nothing.
    ldr x10, [x19, #COMP_RETYPED]
    ldr x9, [sp, #32]
    orr x9, x9, x10
    str x9, [x19, #COMP_RETYPED]
    ldr x9, [sp, #40]
    str x9, [x19, #COMP_FLOW_EXIT]  // an else-if may have ended every path of its own
    cbnz w23, 51f
    ldr x0, [x19, #COMP_BLOCK_END]
    ldr x9, [sp, #24]
    cmn x9, #1
    b.eq 50f
    and x0, x0, x9
    bic x0, x0, x10
50:
    cmn x0, #1
    b.ne 53f
    mov x9, #1
    str x9, [x19, #COMP_FLOW_EXIT]
    b 51f
53:
    bl .Ldeclare_mask
51:
    bl .Ldeclared_mask
    str x0, [x19, #COMP_BLOCK_END]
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
    bl .Ldeclared_mask          // an else-if hands this to the if before it
    str x0, [x19, #COMP_BLOCK_END]
4:
    ldr x9, [sp, #0]
    add sp, sp, #48
    str x9, [x19, #COMP_EXPECTED_TY]
    mov w0, w22
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
