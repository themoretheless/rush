// Parse one statement; returns w0 = last expr ty
.Lparse_stmt:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Lskip_semis

    bl .Lpeek_kind
    // Skip struct / enum / fn / async fn declarations (already prescanned)
    cmp w0, #TOK_KW_STRUCT
    b.eq .Lps_skip_struct
    cmp w0, #TOK_KW_ENUM
    b.ne 0f
.Lps_skip_struct:
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 01f
    bl .Lskip_angle_block
01:
    bl .Lskip_brace_block
    mov w0, #TY_INT
    b .Lpst_done
0:
    cmp w0, #TOK_KW_TRAIT
    b.ne 00f
    bl .Ladvance
    bl .Ladvance
.Lpst_trait_skip:
    bl .Lpeek_kind
    cbz w0, 01b
    cmp w0, #TOK_LBRACE
    b.eq 01b
    bl .Ladvance
    b .Lpst_trait_skip
00:
    cmp w0, #TOK_KW_IMPL
    b.ne 02f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 03f
    bl .Lskip_angle_block
03:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 031f
    ldr x9, [x19, #COMP_POS]
    stp x9, xzr, [sp, #-16]!
    bl .Lskip_angle_block
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FOR
    b.eq 032f
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_POS]
    str xzr, [x19, #COMP_PENDING_GT]
    b 04f
032:
    add sp, sp, #16
031:
    mov w0, #TOK_KW_FOR
    bl .Lmatch
    cbz w0, 04f
    bl .Ladvance
04:
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 01b
    bl .Lskip_angle_block
    b 01b
02:
    cmp w0, #TOK_KW_FN
    b.eq .Lps_skip_fn
    cmp w0, #TOK_IDENT
    b.ne 102f
    ldr x9, [x19, #COMP_IS_FN]
    cbnz x9, 1021f
    bl .Lpeek_testable_type
    cbz w0, 1021f
    bl .Ladvance
    bl .Ladvance
    mov w0, #TY_INT
    b .Lpst_done
1021:
    bl .Lpeek_pub_fn
    cbz w0, .Lpst_not_decl
    bl .Ladvance_pub_fn
    b .Lps_skip_fn
102:
    cmp w0, #TOK_KW_ASYNC
    b.ne 1f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_FN
    b.ne 1f
    bl .Ladvance
.Lps_skip_fn:
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 101f
    bl .Lskip_angle_block
101:
    bl .Lskip_paren_block
    mov w0, #TOK_ARROW
    bl .Lmatch
    cbz w0, 10f
    bl .Lskip_type_annot
10:
    bl .Lskip_brace_block
    mov w0, #TY_INT
    b .Lpst_done

1:
    // Skip top-level `readonly struct ...` without emitting a safepoint
    cmp w0, #TOK_KW_READONLY
    b.ne 10f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_STRUCT
    b.ne 10f
    bl .Ladvance                // consume 'readonly'
    b .Lps_skip_struct
.Lpst_not_decl:
    bl .Lpeek_kind
10:
    ldr x9, [x19, #COMP_DEBUG]
    cbz x9, 11f
    mov w0, #0
    mov x1, #0
    bl .Lemit_dbg_safepoint
    bl .Lpeek_kind
11:
    cmp w0, #TOK_KW_LET
    b.eq .Lps_let_kw
    cmp w0, #TOK_KW_MUT
    b.eq .Lps_mut_kw
    b 2f
.Lps_mut_kw:
    bl .Ladvance
    mov w9, #1
    b .Lps_let
.Lps_let_kw:
    bl .Ladvance
    mov w0, #TOK_KW_MUT
    bl .Lmatch                  // allow `let mut x = ...`
    mov w9, w0
.Lps_let:
    str w9, [sp, #48]
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 10f
    ldr w0, [sp, #48]
    bl .Lparse_let_tuple
    b .Lpst_done
10:
    cmp w0, #TOK_LBRACE
    b.ne 102f
    ldr w0, [sp, #48]
    bl .Lparse_let_record
    b .Lpst_done
102:
    bl .Lcur_tok
    mov x20, x0
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w23, #0
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 11f
    bl .Lparse_type
    mov w22, w0                 // decl_ty
    mov w23, #1
11:
    mov w0, #TOK_EQ
    bl .Lexpect
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    mov x10, #0
    cbz w23, 111f
    uxtw x10, w22
    add x10, x10, #1
111:
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    mov w21, w0                 // expr ty
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    cbz w23, 12f
    tbnz w22, #14, 14f
    tbz w21, #14, 14f
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0
14:
    cmp w21, w22
    b.eq 12f
    ldr w9, [sp, #64]           // is_mut (offset shifted by 16B rhs stack pair)
    cbnz w9, 120f
    mov w0, w22
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w22, w0
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    cmp w0, w22
    b.ne 121f
    mov w21, w22
    b 12f
120:
    orr w9, w21, #TY_CONST
    cmp w9, w22
    b.ne 121f
    mov w21, w22
    b 12f
121:
    cbnz w21, 122f
    cmp w22, #TY_FLOAT
    b.ne 122f
    bl .Lcoerce_d0
    mov w21, #TY_FLOAT
    b 12f
122:
    mov w0, w21
    mov w1, w22
    bl .Ltry_coerce_to_dyn
    cbz w1, 13f
    mov w21, w0
    b 12f
13:
    mov x0, #-1
    RUSH_REJECT
12:
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr w9, [sp, #48]
    cbnz w9, 15f
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w21, w0
15:
    mov x0, x20
    mov w1, w21
    bl .Ladd_local              // w0 = slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x0, #5
    add x1, x1, x2
    ldr w9, [sp, #48]
    ldr w10, [x19, #COMP_REGION_DEPTH]
    orr w9, w9, w10, lsl #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w1, w21
    bl .Lemit_store_local
    mov w0, w21
    b .Lpst_done

2:
    cmp w0, #TOK_KW_IF
    b.ne 21f
    mov w0, #0                  // statement: branch values may differ
    bl .Lparse_if
    b .Lpst_done
21:
    cmp w0, #TOK_KW_MATCH
    b.ne 3f
    mov w0, #0                  // statement: arm types may differ
    bl .Lparse_match
    b .Lpst_done
3:
    IS_ONE_OF w0, TOK_KW_WHILE, TOK_KW_FOR, TOK_KW_LOOP
    b.ne 5f
    bl .Lir_loop
    mov w0, #TY_INT
    b .Lpst_done
5:
    cmp w0, #TOK_KW_BREAK
    b.ne 55f
    mov w0, #0
    bl .Lemit_loop_jump
    mov w0, #TY_INT
    b .Lpst_exit
55:
    cmp w0, #TOK_KW_CONTINUE
    b.ne 6f
    mov w0, #1
    bl .Lemit_loop_jump
    mov w0, #TY_INT
    b .Lpst_exit

6:
    cmp w0, #TOK_KW_RETURN
    b.ne 7f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 61f
    cmp w0, #TOK_SEMI
    b.eq 61f
    cbz w0, 61f
    bl .Lcur_tok
    ldr w1, [x0, #TOK_EXTRA_OFF]
    cbnz x1, 61f                // newline after `return`
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    ldr x10, [x19, #COMP_DECL_RET]
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    b 62f
61:
    EMIT 0xD2800000
    mov w0, #TY_INT
62:
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    cbz x2, .Lpst_done
    bl .Lvalidate_return
    mov w21, w0
    ldr w9, [x19, #COMP_SCOPE_DEPTH]
    cbz w9, 620f
    tbnz w21, #14, 629f         // reject returning TY_TASK across active scope
620:
    ldr w10, [x19, #COMP_REGION_DEPTH]
    cbz w10, 6201f
    cmp w21, #TY_FLOAT
    b.ls 622f
    mov x3, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    b 63f
629:
    mov x3, #-1
    RUSH_ERR ERR_SCOPE_ESCAPE
    b 63f
6201:
    cbz w9, 621f
622:
    mov w0, w21
    bl .Lemit_push
    ldr w0, [x19, #COMP_REGION_DEPTH]
    cbz w0, 6221f
    bl .Lemit_leave_regions
6221:
    ldr w0, [x19, #COMP_SCOPE_DEPTH]
    cbz w0, 6222f
    bl .Lemit_leave_scopes
6222:
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 623f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
623:
    bl .Lemit
621:
    // Update COMP_FN_RET_TY and emit a branch to the shared epilogue.
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    cbz x3, 1f
    cmp x3, #MAX_RETURNS
    b.hs 2f
    ldr x3, [x19, #COMP_FN_RET_TY]
    cmp w3, w21
    b.eq 1f
2:
    mov x3, #-1
    RUSH_REJECT
1:
    uxtw x3, w21
    str x3, [x19, #COMP_FN_RET_TY]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    cmp x3, #MAX_RETURNS
    b.lo 64f
    mov x3, #-1
    RUSH_REJECT
    b 63f
64:
    bl .Lcur_word
    str x0, [x2, x3, lsl #3]
    add x3, x3, #1
    str x3, [x19, #COMP_FN_RET_NPATCH]
    EMIT 0x14000000
63:
    mov w0, w21
    b .Lpst_exit

7:
    cmp w0, #TOK_IDENT
    b.ne 75f
    bl .Lpeek_next_kind
    cmp w0, #TOK_COLON
    b.ne 75f
    bl .Lcur_tok
    mov x20, x0                 // label_tok
    bl .Ladvance                // consume label ident
    bl .Ladvance                // consume ':'
    bl .Lpeek_kind
    cmp w0, #TOK_KW_WHILE
    b.ne 71f
    mov x0, x20
    bl .Lparse_while
    mov w0, #TY_INT
    b .Lpst_done
71:
    cmp w0, #TOK_KW_FOR
    b.ne 715f
    mov x0, x20
    bl .Lparse_for
    mov w0, #TY_INT
    b .Lpst_done
715:
    cmp w0, #TOK_KW_LOOP
    b.ne 72f
    mov x0, x20
    bl .Lparse_loop
    mov w0, #TY_INT
    b .Lpst_done
72:
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    mov w0, #TY_INT
    b .Lpst_done
75:
    // `name = value` as a statement assigns the local on every path through
    // its block, so it declares it once the value is compiled.
    str xzr, [sp, #56]
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 76f
    bl .Lpeek_next_kind
    cmp w0, #TOK_EQ
    b.ne 76f
    bl .Lcur_tok
    str x0, [sp, #56]
76:
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    str x9, [x19, #COMP_STMT_DISCARD]
    bl .Lparse_expr
    str xzr, [x19, #COMP_STMT_DISCARD]
    ldr x9, [sp, #56]
    cbz x9, .Lpst_done
    ldr x10, [x19, #COMP_ERR]
    cbnz x10, .Lpst_done
    stp x0, x1, [sp, #-16]!
    mov x0, x9
    bl .Ldeclare_assigned
    ldp x0, x1, [sp], #16
    b .Lpst_done

// The rest of the block cannot be reached: return, break, continue.
.Lpst_exit:
    mov x9, #1
    str x9, [x19, #COMP_FLOW_EXIT]
.Lpst_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
