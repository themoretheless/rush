// Emit a debugger safepoint if COMP_DEBUG bit 8 is set and not inside eval (bit 10).
// Input: w0 = flags (0 = statement, 1 = explicit breakpoint()), x1 = optional Token* override (0 = COMP_POS)
.Lemit_dbg_safepoint:
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 9f
    tbnz x9, #10, 9f
    cbz x1, 0f
    mov x13, x1
    b 01f
0:
    ldr x10, [x19, #COMP_POS]
    ldr x11, [x19, #COMP_USER_TOK]
    cmp x10, x11
    b.lo 9f
    ldr x12, [x19, #COMP_TOK_CNT]
    cmp x10, x12
    b.hs 9f
    ldr x13, [x19, #COMP_TOKS]
    add x13, x13, x10, lsl #5
    ldr w14, [x13, #TOK_KIND_OFF]
    cbz w14, 9f
    cmp w14, #TOK_RBRACE
    b.eq 9f
    cmp w14, #TOK_SEMI
    b.eq 9f
01:

    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0
    ldr x21, [x13, #TOK_PTR_OFF]

    ldr x14, [x19, #COMP_SRC_PTR]
    ldr x15, [x19, #COMP_SRC_LEN]
    add x15, x14, x15
    mov x22, #1
    cmp x21, x14
    b.lo 2f
    cmp x21, x15
    b.hs 2f
    ldr w22, [x13, #TOK_LINE_OFF]
2:
    ldr x9, [x19, #COMP_CUR_FN_IDX]
    cmp x9, #0
    b.lt 3f
    add x10, x19, #COMP_FNS_OFF
    add x10, x10, x9, lsl #6
    ldr x1, [x10, #FNDEF_PTR_OFF]
    ldr w2, [x10, #FNDEF_LEN_OFF]
    uxtw x2, w2
    b 4f
3:
    adrp x1, .Ls_main_sym@PAGE
    add x1, x1, .Ls_main_sym@PAGEOFF
    mov x2, #6
4:
    mov x0, x22
    ldr x3, [x19, #COMP_SCOPE_PTR]
    ldr x4, [x19, #COMP_SCOPE_N]
    uxtw x5, w20
    bl _rush_dbg_add_site
    mov x23, x0
    cmn x23, #1
    b.eq 8f                     // site table full: statement stays unhooked

    mov w0, #0
    mov x1, x23
    bl .Lemit_mov64
    EMIT 0xAA1D03E1             // mov x1, x29
    EMIT 0xAA1303E2             // mov x2, x19
    adrp x0, _rush_dbg_hook@GOTPAGE
    ldr x0, [x0, _rush_dbg_hook@GOTPAGEOFF]
    bl .Lemit_local_call
8:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
9:
    ret

// Publish compiled specializations to debugger dispatch table, or record __rush_dbg_eval__.
// Input: x19 = RushComp*
.Ldbg_post_compile:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    ldr x20, [x19, #COMP_NSPECS]
    mov x21, #0
    ldr x22, [x19, #COMP_CODE]
    ldr x23, [x19, #COMP_DEBUG]
1:
    cmp x21, x20
    b.hs 9f
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    add x24, x2, x21, lsl #5
    ldr x4, [x24, #FNSPEC_CODE_OFF]
    ldr x5, [x24, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 8f
    ldr w3, [x24, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 8f

    add x25, x22, x4, lsl #2    // code_addr
    add x6, x19, #COMP_FNS_OFF
    add x26, x6, x3, lsl #6     // FnDef*

    tbnz x23, #10, 5f
    ldr x0, [x26, #FNDEF_PTR_OFF]
    ldr w1, [x26, #FNDEF_LEN_OFF]
    uxtw x1, w1
    add x7, x19, #COMP_MASKS_OFF
    add x7, x7, x21, lsl #4
    ldp x2, x3, [x7]
    mov x4, x25
    bl _rush_dbg_publish_fn
    b 8f
5:
    ldr w6, [x26, #FNDEF_LEN_OFF]
    cmp w6, #17
    b.ne 8f
    ldr x0, [x26, #FNDEF_PTR_OFF]
    adrp x1, .Ls_dbg_eval_fn@PAGE
    add x1, x1, .Ls_dbg_eval_fn@PAGEOFF
    mov x2, #17
    bl _memcmp
    cbnz w0, 8f
    mov x0, x25
    ldr x1, [x24, #FNSPEC_RET_TY_OFF]
    bl _rush_dbg_set_eval_target
    b 9f
8:
    add x21, x21, #1
    b 1b
9:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
