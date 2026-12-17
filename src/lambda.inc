// Zero-cost monomorphized lambdas: `(x: T) => expr`, `(a: A, b: B) => expr`, `(x: T) => { ... }`
// Lowers each lambda to an anonymous readonly functor StructDef + direct `call(self, ...)` FnSpec
// + automatic `Fn1<T0, R>` / `Fn2<T0, T1, R>` trait registration in COMP_TIMPLS.

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_lam_call:       .asciz "call"
.Ls_lam_self:       .asciz "self"
.Ls_lam_fn1:        .asciz "Fn1"
.Ls_lam_fn2:        .asciz "Fn2"

.text
.p2align 2

// Helper: compare two tokens x0, x1 for identical identifier text -> w0 = 1 if equal, 0 otherwise
.Llam_tok_same:
    ldr x2, [x0, #TOK_VAL_OFF]
    ldr x3, [x1, #TOK_VAL_OFF]
    cmp x2, x3
    b.ne 1f
    ldr w2, [x0, #TOK_LEN_OFF]
    ldr w3, [x1, #TOK_LEN_OFF]
    cmp w2, w3
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x0, [x0, #TOK_PTR_OFF]
    ldr x1, [x1, #TOK_PTR_OFF]
    uxtw x2, w2
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

// Helper: check if token kind w0 is a binary/infix continuation token where a newline shouldn't end an expr lambda
.Llam_is_infix_cont:
    cmp w0, #TOK_PLUS
    b.eq 1f
    cmp w0, #TOK_MINUS
    b.eq 1f
    cmp w0, #TOK_STAR
    b.eq 1f
    cmp w0, #TOK_SLASH
    b.eq 1f
    cmp w0, #TOK_PERCENT
    b.eq 1f
    cmp w0, #TOK_DOT
    b.eq 1f
    cmp w0, #TOK_EQEQ
    b.eq 1f
    cmp w0, #TOK_NEQ
    b.eq 1f
    cmp w0, #TOK_LT
    b.eq 1f
    cmp w0, #TOK_LE
    b.eq 1f
    cmp w0, #TOK_GT
    b.eq 1f
    cmp w0, #TOK_GE
    b.eq 1f
    cmp w0, #TOK_AND
    b.eq 1f
    cmp w0, #TOK_OR
    b.eq 1f
    cmp w0, #TOK_FAT_ARROW
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Entered from .Lparse_primary when peek_kind == TOK_LPAREN.
// Returns w0 = 1, w1 = lambda_ty if a lambda was parsed and emitted, else w0 = 0 with COMP_POS restored.
.Ltry_parse_lambda:
    sub sp, sp, #3648
    stp x29, x30, [sp, #0]
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    // 1. Non-destructive lookahead for `(` [IDENT `:` Type [`,` IDENT `:` Type]] `)` `=>`
    ldr x20, [x19, #COMP_POS]       // start_pos
    ldr x21, [x19, #COMP_PENDING_GT]
    str x20, [sp, #96]

    bl .Ladvance                    // consume '('
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 1f
    cmp w0, #TOK_IDENT
    b.ne .Ltl_not_lambda
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_COLON
    b.ne .Ltl_not_lambda
    bl .Ladvance
    bl .Lskip_type_annot
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Ltl_not_lambda

    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.ne 1f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Ltl_not_lambda
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_COLON
    b.ne .Ltl_not_lambda
    bl .Ladvance
    bl .Lskip_type_annot
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Ltl_not_lambda
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Ltl_not_lambda
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_FAT_ARROW
    b.ne .Ltl_not_lambda

    // Matched! Rewind and parse parameters for real
    str x20, [x19, #COMP_POS]
    str x21, [x19, #COMP_PENDING_GT]

    bl .Ladvance                    // consume '('
    str wzr, [sp, #104]             // nparams = 0
    str xzr, [sp, #112]             // p0_tok = 0
    str wzr, [sp, #120]             // p0_ty = 0
    str wzr, [sp, #124]             // p1_ty = 0
    str xzr, [sp, #128]             // p1_tok = 0
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f

    bl .Lcur_tok
    str x0, [sp, #112]              // p0_tok
    bl .Ladvance                    // consume p0 name
    bl .Ladvance                    // consume ':'
    bl .Lparse_type
    str w0, [sp, #120]              // p0_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Ltl_err
    mov w9, #1
    str w9, [sp, #104]              // nparams = 1

    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.ne 2f
    bl .Ladvance                    // consume ','
    bl .Lcur_tok
    str x0, [sp, #128]              // p1_tok
    bl .Ladvance                    // consume p1 name
    bl .Ladvance                    // consume ':'
    bl .Lparse_type
    str w0, [sp, #124]              // p1_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Ltl_err
    mov w9, #2
    str w9, [sp, #104]              // nparams = 2
2:
    bl .Ladvance                    // consume ')'
    bl .Ladvance                    // consume '=>'

    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #136]              // body_start

    // 3. Scan body bounds & collect deduplicated enclosing local captures (up to 8)
    str wzr, [sp, #156]             // ncaps = 0
    mov w20, #0                     // depth_paren
    mov w21, #0                     // depth_brack
    mov w22, #0                     // depth_brace
    mov w23, #0                     // prev_kind
    mov w24, #1                     // is_first
    mov w25, #0                     // is_block

    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne .Ltl_scan_loop
    mov w25, #1
    mov w22, #1
    mov w23, w0
    mov w24, #0
    bl .Ladvance

.Ltl_scan_loop:
    bl .Lpeek_kind
    mov w26, w0                     // cur_kind
    cbz w26, .Ltl_scan_eof
    cbz w25, .Ltl_scan_expr_chk

    // Block body termination
    cmp w26, #TOK_LBRACE
    b.ne 3f
    add w22, w22, #1
    b .Ltl_scan_ident_chk
3:
    cmp w26, #TOK_RBRACE
    b.ne .Ltl_scan_ident_chk
    sub w22, w22, #1
    cbnz w22, .Ltl_scan_ident_chk
    bl .Ladvance                    // consume closing '}'
    b .Ltl_scan_done

.Ltl_scan_expr_chk:
    add w9, w20, w21
    add w9, w9, w22
    cbnz w9, .Ltl_scan_depth_upd
    cmp w26, #TOK_COMMA
    b.eq .Ltl_scan_done
    cmp w26, #TOK_RPAREN
    b.eq .Ltl_scan_done
    cmp w26, #TOK_RBRACKET
    b.eq .Ltl_scan_done
    cmp w26, #TOK_RBRACE
    b.eq .Ltl_scan_done
    cmp w26, #TOK_SEMI
    b.eq .Ltl_scan_done
    cmp w26, #TOK_PIPE
    b.eq .Ltl_scan_done
    cbnz w24, .Ltl_scan_depth_upd
    bl .Lcur_tok
    ldr x9, [x0, #TOK_EXTRA_OFF]
    cbz x9, .Ltl_scan_depth_upd
    mov w0, w23
    bl .Llam_is_infix_cont
    cbz w0, .Ltl_scan_done

.Ltl_scan_depth_upd:
    cmp w26, #TOK_LPAREN
    b.ne 31f
    add w20, w20, #1
    b .Ltl_scan_ident_chk
31:
    cmp w26, #TOK_RPAREN
    b.ne 32f
    sub w20, w20, #1
    b .Ltl_scan_ident_chk
32:
    cmp w26, #TOK_LBRACKET
    b.ne 33f
    add w21, w21, #1
    b .Ltl_scan_ident_chk
33:
    cmp w26, #TOK_RBRACKET
    b.ne 34f
    sub w21, w21, #1
    b .Ltl_scan_ident_chk
34:
    cmp w26, #TOK_LBRACE
    b.ne 35f
    add w22, w22, #1
    b .Ltl_scan_ident_chk
35:
    cmp w26, #TOK_RBRACE
    b.ne .Ltl_scan_ident_chk
    sub w22, w22, #1

.Ltl_scan_ident_chk:
    cmp w26, #TOK_IDENT
    b.ne .Ltl_scan_adv
    cmp w23, #TOK_DOT
    b.eq .Ltl_scan_adv
    cmp w23, #TOK_KW_LET
    b.eq .Ltl_scan_adv
    cmp w23, #TOK_KW_MUT
    b.eq .Ltl_scan_adv
    bl .Lpeek_next_kind
    cmp w0, #TOK_COLON
    b.eq .Ltl_scan_adv

    bl .Lcur_tok
    mov x27, x0                     // candidate ident tok
    ldr x1, [sp, #112]              // p0_tok
    cbz x1, 4f
    bl .Llam_tok_same
    cbnz w0, .Ltl_scan_adv
    ldr x1, [sp, #128]              // p1_tok
    cbz x1, 4f
    mov x0, x27
    bl .Llam_tok_same
    cbnz w0, .Ltl_scan_adv
4:
    mov x0, x27
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, .Ltl_scan_adv
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Ltl_scan_adv      // skip moved locals
    ldr w28, [x0, #LOC_SLOT_OFF]    // slot
    ldr w9, [x0, #LOC_TY_OFF]       // ty
    stp x9, xzr, [sp, #-16]!

    // Deduplicate by enclosing slot
    ldr w10, [sp, #172]             // ncaps (sp shifted by 16 -> 156+16)
    add x11, sp, #176               // caps[0] (160+16)
    mov w12, #0
41:
    cmp w12, w10
    b.hs 42f
    mov x13, #24
    mul x13, x12, x13
    add x14, x11, x13
    ldr w15, [x14, #8]              // slot
    cmp w15, w28
    b.eq 43f
    add w12, w12, #1
    b 41b
43:
    add sp, sp, #16
    b .Ltl_scan_adv
42:
    ldp x9, xzr, [sp], #16          // ty
    ldr w10, [sp, #156]             // ncaps
    cmp w10, #8
    b.hs .Ltl_scan_adv
    mov x13, #24
    mul x13, x10, x13
    add x14, sp, #160
    add x14, x14, x13
    str x27, [x14, #0]              // tok
    str w28, [x14, #8]              // slot
    str w9, [x14, #12]              // raw_ty
    add w10, w10, #1
    str w10, [sp, #156]

.Ltl_scan_adv:
    mov w23, w26
    mov w24, #0
    bl .Ladvance
    b .Ltl_scan_loop

.Ltl_scan_eof:
    cbnz w25, .Ltl_reject
.Ltl_scan_done:
    str w25, [sp, #108]             // is_block
    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #144]              // body_end

    // 4. Synthesize anonymous readonly functor StructDef (sid)
    ldr x20, [x19, #COMP_NSTRUCTS]
    cmp x20, #MAX_STRUCTS
    b.hs .Ltl_reject
    str w20, [sp, #152]             // sid
    add x21, x19, #COMP_STRUCTS_OFF
    lsl x9, x20, #11
    add x21, x21, x9                // StructDef*
    str xzr, [x21, #SDEF_HASH_OFF]
    str xzr, [x21, #SDEF_PTR_OFF]
    str wzr, [x21, #SDEF_LEN_OFF]
    ldr w22, [sp, #156]             // ncaps
    str w22, [x21, #SDEF_NFIELDS_OFF]
    str wzr, [x21, #SDEF_GEN_ID_OFF]
    str wzr, [x21, #SDEF_IS_ENUM_OFF]
    str wzr, [x21, #SDEF_VPAY_MASK_OFF]
    str wzr, [x21, #SDEF_IS_TUPLE_OFF]
    str wzr, [x21, #SDEF_IS_RECORD_OFF]
    str wzr, [x21, #SDEF_IS_MUTEX_OFF]
    str wzr, [x21, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x21, #SDEF_IS_DYN_OFF]
    str wzr, [x21, #SDEF_IS_DELEGATE_OFF]
    mov w9, #1
    str w9, [x21, #SDEF_IS_CONST_OFF]

    mov w23, #0
5:
    cmp w23, w22
    b.hs 51f
    mov x9, #24
    mul x9, x23, x9
    add x24, sp, #160
    add x24, x24, x9                // Cap*
    ldr w0, [x24, #12]              // raw_ty
    mov w1, #TY_CONST
    bl .Lpropagate_const
    str w0, [x24, #16]              // bind_ty
    ldr x25, [x24, #0]              // tok
    add x26, x21, #SDEF_FIELDS_OFF
    lsl x9, x23, #5
    add x26, x26, x9                // SFLD*
    ldr x10, [x25, #TOK_VAL_OFF]
    ldr x11, [x25, #TOK_PTR_OFF]
    ldr w12, [x25, #TOK_LEN_OFF]
    str x10, [x26, #SFLD_HASH_OFF]
    str x11, [x26, #SFLD_PTR_OFF]
    str w12, [x26, #SFLD_LEN_OFF]
    str w0, [x26, #SFLD_TY_OFF]
    str w23, [x26, #SFLD_IDX_OFF]
    str wzr, [x26, #SFLD_PRIV_OFF]
    add w23, w23, #1
    b 5b
51:
    add x9, x20, #1
    str x9, [x19, #COMP_NSTRUCTS]

    // 5. Emit closure value in enclosing code (`mov x0, #0` if 0 captures, else alloc + store)
    cbnz w22, 52f
    movz w0, #0xD280, lsl #16       // movz x0, #0 (zero cost!)
    bl .Lemit
    b 54f
52:
    mov w0, w22
    bl .Lemit_struct_alloc
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0                // str x0, [sp, #-16]!
    bl .Lemit
    mov w23, #0
53:
    cmp w23, w22
    b.hs 531f
    mov x9, #24
    mul x9, x23, x9
    add x24, sp, #160
    add x24, x24, x9
    ldr w0, [x24, #8]               // slot
    ldr w25, [x24, #12]             // raw_ty
    mov w1, w25
    bl .Lemit_load_local
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1                // ldr x1, [sp]
    bl .Lemit
    cmp w25, #TY_FLOAT
    b.eq 532f
    movz w0, #0xF900, lsl #16
    movk w0, #0x0020                // str x0, [x1, #(i*8)]
    orr w0, w0, w23, lsl #10
    bl .Lemit
    b 533f
532:
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020                // str d0, [x1, #(i*8)]
    orr w0, w0, w23, lsl #10
    bl .Lemit
533:
    add w23, w23, #1
    b 53b
531:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0                // ldr x0, [sp], #16
    bl .Lemit
54:

    // 6. Register `call` FnDef on sid & compile its FnSpec immediately
    ldr x20, [x19, #COMP_NFNS]
    cmp x20, #MAX_FNS
    b.hs .Ltl_reject
    ldr x22, [x19, #COMP_NSPECS]
    cmp x22, #MAX_SPECS
    b.hs .Ltl_reject
    str x20, [sp, #560]             // fn_idx
    str x22, [sp, #552]             // spec_idx

    add x23, x19, #COMP_FNS_OFF
    lsl x9, x20, #6
    add x23, x23, x9                // FnDef*
    str xzr, [x23, #FNDEF_HASH_OFF]
    adrp x9, .Ls_lam_call@PAGE
    add x9, x9, .Ls_lam_call@PAGEOFF
    str x9, [x23, #FNDEF_PTR_OFF]
    mov w9, #4
    str w9, [x23, #FNDEF_LEN_OFF]
    mov w9, #2                      // bit 1 = lambda FnDef
    str w9, [x23, #FNDEF_ASYNC_OFF]
    ldr x9, [sp, #96]
    str x9, [x23, #FNDEF_TOK_OFF]
    ldr w9, [sp, #104]              // nparams (1 or 2)
    add w9, w9, #1
    str w9, [x23, #FNDEF_NPARAMS_OFF]
    str wzr, [x23, #FNDEF_NTPARAMS_OFF]
    ldr w10, [sp, #152]             // sid
    add w11, w10, #1
    str w11, [x23, #FNDEF_RECV_SID_OFF]
    str xzr, [x23, #FNDEF_TPARAM_TOK_OFF]
    str wzr, [x23, #FNDEF_IMPL_NEXT_OFF]
    str wzr, [x23, #FNDEF_IMPL_TOK_OFF]

    add x9, x20, #1
    str x9, [x19, #COMP_NFNS]
    str w9, [x21, #SDEF_METHOD_HEAD_OFF]

    // Save enclosing RushComp state
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [sp, #144]              // body_end (restored into COMP_POS)
    stp x2, x3, [sp, #352]
    ldr x2, [x19, #COMP_SCOPE_PTR]
    ldr x3, [x19, #COMP_SCOPE_N]
    stp x2, x3, [sp, #368]
    ldr x2, [x19, #COMP_PARENT_PTR]
    ldr x3, [x19, #COMP_PARENT_N]
    stp x2, x3, [sp, #384]
    ldr x2, [x19, #COMP_FN_RET_TY]
    ldr x3, [x19, #COMP_FN_RET_PATCH_PTR]
    stp x2, x3, [sp, #400]
    ldr x2, [x19, #COMP_FN_RET_NPATCH]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #416]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    ldr x3, [x19, #COMP_LOOP_OUTER_MASK]
    stp x2, x3, [sp, #432]
    ldr x2, [x19, #COMP_REGION_DEPTH]
    ldr x3, [x19, #COMP_LOOP_REGION_DEPTH]
    stp x2, x3, [sp, #448]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    ldr x3, [x19, #COMP_SCOPE_DEPTH]
    stp x2, x3, [sp, #464]
    ldr x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x3, [x19, #COMP_CUR_FN_IDX]
    stp x2, x3, [sp, #480]
    ldr x2, [x19, #COMP_DECL_RET]
    ldr x3, [x19, #COMP_EXPECTED_TY]
    stp x2, x3, [sp, #496]
    ldr x2, [x19, #COMP_TENV_PTR]
    ldr x3, [x19, #COMP_TENV_N]
    str x2, [sp, #512]
    str x3, [sp, #520]
    ldr x2, [x19, #COMP_IS_GENERIC_FN]
    ldr x3, [x19, #COMP_PENDING_GT]
    str x2, [sp, #528]
    str x3, [sp, #536]

    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #552]
    str xzr, [x19, #COMP_REG_LOCALS]
    bl .Lbegin_embedded
    str x0, [sp, #544]              // embed_patch

    // Initialize FnSpec
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x22, #5
    add x24, x2, x3                 // FnSpec*
    str w20, [x24, #FNSPEC_FN_OFF]
    str wzr, [x24, #FNSPEC_NEXT_OFF]
    add w9, w22, #1
    str w9, [x23, #FNDEF_HEAD_OFF]
    ldr x9, [x19, #COMP_FN_LEN]
    str x9, [x24, #FNSPEC_CODE_OFF]
    str xzr, [x24, #FNSPEC_END_OFF]
    add x9, x22, #1
    str x9, [x19, #COMP_NSPECS]

    // Build COMP_MASKS_OFF[spec_idx]: (self_ty) | (p0_ty << 16) | (p1_ty << 32)
    ldr w9, [sp, #152]
    add w9, w9, #TY_STRUCT_BASE
    and x10, x9, #0xFFFF
    ldr w12, [sp, #104]
    cbz w12, 6f
    ldr w11, [sp, #120]             // p0_ty
    and x11, x11, #0xFFFF
    orr x10, x10, x11, lsl #16
    cmp w12, #2
    b.ne 6f
    ldr w11, [sp, #124]             // p1_ty
    and x11, x11, #0xFFFF
    orr x10, x10, x11, lsl #32
6:
    add x2, x19, #COMP_MASKS_OFF
    add x2, x2, x22, lsl #4
    stp x10, xzr, [x2]
    mov x2, #COMP_TMASKS_OFF
    add x2, x19, x2
    add x2, x2, x22, lsl #4
    stp xzr, xzr, [x2]

    // Configure fresh lambda compilation state
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]
    str x20, [x19, #COMP_CUR_FN_IDX]
    add x2, sp, #576
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    str xzr, [x19, #COMP_PARENT_PTR]
    str xzr, [x19, #COMP_PARENT_N]
    add x2, sp, #2624
    str x2, [x19, #COMP_FN_RET_PATCH_PTR]
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    str xzr, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_DECL_RET]
    str xzr, [x19, #COMP_EXPECTED_TY]
    mov x2, #TY_INT
    str x2, [x19, #COMP_FN_RET_TY]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_IS_GENERIC_FN]
    str xzr, [x19, #COMP_PENDING_GT]
    ldr x2, [sp, #136]              // body_start
    str x2, [x19, #COMP_POS]

    bl .Lemit_base_prologue
    bl .Lcur_word
    str x0, [sp, #568]              // prologue_sub_word
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF                // sub sp, sp, #16 placeholder
    bl .Lemit

    // Slot 0: self (temporary 32B dummy RushToken on stack)
    sub sp, sp, #32
    mov w9, #TOK_IDENT
    str w9, [sp, #TOK_KIND_OFF]
    mov w9, #4
    str w9, [sp, #TOK_LEN_OFF]
    adrp x9, .Ls_lam_self@PAGE
    add x9, x9, .Ls_lam_self@PAGEOFF
    str x9, [sp, #TOK_PTR_OFF]
    str xzr, [sp, #TOK_VAL_OFF]
    str xzr, [sp, #TOK_EXTRA_OFF]
    mov x0, sp
    ldr w1, [sp, #(152 + 32)]
    add w1, w1, #TY_STRUCT_BASE
    bl .Ladd_local
    add sp, sp, #32
    movz w0, #0xF81F, lsl #16
    movk w0, #0x83A0                // stur x0, [x29, #-8]
    bl .Lemit

    // Slot 1: p0 (optional, from x1)
    ldr w9, [sp, #104]
    cbz w9, 61f
    ldr x0, [sp, #112]
    ldr w1, [sp, #120]
    mov w20, w1
    mov w0, w20
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w1, w0
    ldr x0, [sp, #112]
    bl .Ladd_local
    movz w0, #0xF81F, lsl #16
    movk w0, #0x03A1                // stur x1, [x29, #-16]
    bl .Lemit

    // Slot 2: p1 (optional, from x2)
    ldr w9, [sp, #104]
    cmp w9, #2
    b.ne 61f
    ldr w0, [sp, #124]
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w1, w0
    ldr x0, [sp, #128]
    bl .Ladd_local
    movz w0, #0xF81E, lsl #16
    movk w0, #0x83A2                // stur x2, [x29, #-24]
    bl .Lemit
61:

    // Bind captured locals loaded from `[self, #(i*8)]`
    ldr w22, [sp, #156]             // ncaps
    mov w23, #0
62:
    cmp w23, w22
    b.hs 63f
    mov x9, #24
    mul x9, x23, x9
    add x25, sp, #160
    add x25, x25, x9
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local            // x0 = self
    ldr w26, [x25, #16]             // bind_ty
    cmp w26, #TY_FLOAT
    b.eq 621f
    movz w0, #0xF940, lsl #16       // ldr x0, [x0, #(i*8)]
    orr w0, w0, w23, lsl #10
    bl .Lemit
    b 622f
621:
    movz w0, #0xFD40, lsl #16       // ldr d0, [x0, #(i*8)]
    orr w0, w0, w23, lsl #10
    bl .Lemit
622:
    ldr x0, [x25, #0]
    mov w1, w26
    bl .Ladd_local
    mov w27, w0                     // cap_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x27, #5
    add x1, x1, x2
    str wzr, [x1, #LOC_MUT_OFF]
    mov w0, w27
    mov w1, w26
    bl .Lemit_store_local
    add w23, w23, #1
    b 62b
63:

    // Compile lambda body
    ldr w9, [sp, #108]              // is_block
    cbnz w9, 64f
    bl .Lparse_expr
    bl .Lemit_auto_await
    b 65f
64:
    bl .Lparse_block
65:
    mov w27, w0                     // tail_ty
    ldr x1, [x19, #COMP_FN_RET_NPATCH]
    cbnz x1, 66f
    uxtw x1, w27
    str x1, [x19, #COMP_FN_RET_TY]
66:
    bl .Lcur_word
    mov x25, x0
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    mov x4, #0
67:
    cmp x4, x3
    b.hs 68f
    ldr x0, [x2, x4, lsl #3]
    mov x1, x25
    stp x2, x3, [sp, #-32]!
    str x4, [sp, #16]
    mov w2, #0
    bl .Lpatch_word
    ldr x4, [sp, #16]
    ldp x2, x3, [sp], #32
    add x4, x4, #1
    b 67b
68:
    ldr x1, [x19, #COMP_FN_RET_TY]
    cmp x1, #TY_FLOAT
    b.ne 69f
    movz w0, #0x9E66, lsl #16       // fmov x0, d0
    bl .Lemit
69:
    bl .Lemit_base_epilogue

    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 70f
    mov x1, #16
70:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    ldr x26, [sp, #568]             // prologue_sub_word
    str w0, [x2, x26, lsl #2]

    ldr x27, [x19, #COMP_FN_RET_TY] // final ret_ty
    str x27, [x24, #FNSPEC_RET_TY_OFF]
    bl .Lcur_word
    str x0, [x24, #FNSPEC_END_OFF]

    // Restore enclosing RushComp state
    ldp x2, x3, [sp, #352]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_POS]
    ldp x2, x3, [sp, #368]
    str x2, [x19, #COMP_SCOPE_PTR]
    str x3, [x19, #COMP_SCOPE_N]
    ldp x2, x3, [sp, #384]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    ldp x2, x3, [sp, #400]
    str x2, [x19, #COMP_FN_RET_TY]
    str x3, [x19, #COMP_FN_RET_PATCH_PTR]
    ldp x2, x3, [sp, #416]
    str x2, [x19, #COMP_FN_RET_NPATCH]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldp x2, x3, [sp, #432]
    str x2, [x19, #COMP_LOOP_NPATCH]
    str x3, [x19, #COMP_LOOP_OUTER_MASK]
    ldp x2, x3, [sp, #448]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldp x2, x3, [sp, #464]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    str x3, [x19, #COMP_SCOPE_DEPTH]
    ldp x2, x3, [sp, #480]
    str x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str x3, [x19, #COMP_CUR_FN_IDX]
    ldp x2, x3, [sp, #496]
    str x2, [x19, #COMP_DECL_RET]
    str x3, [x19, #COMP_EXPECTED_TY]
    ldr x2, [sp, #512]
    ldr x3, [sp, #520]
    str x2, [x19, #COMP_TENV_PTR]
    str x3, [x19, #COMP_TENV_N]
    ldr x2, [sp, #528]
    ldr x3, [sp, #536]
    str x2, [x19, #COMP_IS_GENERIC_FN]
    str x3, [x19, #COMP_PENDING_GT]
    ldr x2, [sp, #552]
    str x2, [x19, #COMP_REG_LOCALS]
    ldr x0, [sp, #544]
    bl .Lend_embedded

    // 7. Register Fn1<T0, ret_ty> or Fn2<T0, T1, ret_ty> if trait is defined
    ldr w9, [sp, #104]              // nparams
    cbz w9, 75f
    cmp w9, #1
    b.ne 71f
    adrp x20, .Ls_lam_fn1@PAGE
    add x20, x20, .Ls_lam_fn1@PAGEOFF
    ldr w10, [sp, #120]
    and x21, x10, #0xFFFF
    and x11, x27, #0xFFFF
    orr x21, x21, x11, lsl #16
    b 72f
71:
    adrp x20, .Ls_lam_fn2@PAGE
    add x20, x20, .Ls_lam_fn2@PAGEOFF
    ldr w10, [sp, #120]
    and x21, x10, #0xFFFF
    ldr w10, [sp, #124]
    and x10, x10, #0xFFFF
    orr x21, x21, x10, lsl #16
    and x11, x27, #0xFFFF
    orr x21, x21, x11, lsl #32
72:
    ldr x22, [x19, #COMP_NTRAITS]
    mov x23, #0
73:
    cmp x23, x22
    b.hs 75f
    mov x9, #COMP_TRAITS_OFF
    add x9, x19, x9
    mov x10, #TRAIT_SIZE
    mul x10, x23, x10
    add x24, x9, x10
    ldr w11, [x24, #TRAIT_LEN_OFF]
    cmp w11, #3
    b.ne 74f
    ldr x0, [x24, #TRAIT_PTR_OFF]
    mov x1, x20
    mov x2, #3
    bl _memcmp
    cbnz w0, 74f
    mov w0, w23
    ldr w1, [sp, #152]
    add w1, w1, #1                  // sid + 1
    mov x2, x21
    mov x3, #0
    bl .Ladd_trait_impl
    b 75f
74:
    add x23, x23, #1
    b 73b
75:
    ldr w1, [sp, #152]
    add w1, w1, #TY_STRUCT_BASE
    mov w0, #1
    b .Ltl_done

.Ltl_not_lambda:
    str x20, [x19, #COMP_POS]
    str x21, [x19, #COMP_PENDING_GT]
    mov w0, #0
    mov w1, #TY_INT
    b .Ltl_done

.Ltl_reject:
    RUSH_REJECT
.Ltl_err:
    mov w0, #1
    mov w1, #TY_INT
.Ltl_done:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp, #0]
    add sp, sp, #3648
    ret

// Intern delegate StructDef `fn(params[0..nparams-1]) -> ret_ty`
// Inputs: w0 = nparams (0..4), x1 = u32* params, w2 = ret_ty
// Output: x0 = sid >= 0, or -1 on limit
.Lintern_delegate:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]

    mov w20, w0                     // nparams
    mov x21, x1                     // params_ptr
    mov w22, w2                     // ret_ty
    ldr x23, [x19, #COMP_NSTRUCTS]
    mov x0, #0                      // sid
1:
    cmp x0, x23
    b.hs 4f
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x0, #11
    add x3, x3, x4
    ldr w9, [x3, #SDEF_IS_DELEGATE_OFF]
    cbz w9, 3f
    ldr w9, [x3, #SDEF_DEL_NPARAMS_OFF]
    cmp w9, w20
    b.ne 3f
    ldr w9, [x3, #SDEF_DEL_RET_OFF]
    cmp w9, w22
    b.ne 3f
    mov w5, #0
2:
    cmp w5, w20
    b.hs 9f                         // found!
    add x6, x3, #SDEF_DEL_PARAMS_OFF
    ldr w7, [x6, x5, lsl #2]
    ldr w8, [x21, x5, lsl #2]
    cmp w7, w8
    b.ne 3f
    add w5, w5, #1
    b 2b
3:
    add x0, x0, #1
    b 1b

4:
    cmp x23, #MAX_STRUCTS
    b.hs 8f
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x23, #11
    add x3, x3, x4
    str xzr, [x3, #SDEF_HASH_OFF]
    str xzr, [x3, #SDEF_PTR_OFF]
    str wzr, [x3, #SDEF_LEN_OFF]
    str wzr, [x3, #SDEF_NFIELDS_OFF]
    str wzr, [x3, #SDEF_GEN_ID_OFF]
    str wzr, [x3, #SDEF_IS_ENUM_OFF]
    str wzr, [x3, #SDEF_VPAY_MASK_OFF]
    str wzr, [x3, #SDEF_IS_TUPLE_OFF]
    str wzr, [x3, #SDEF_IS_RECORD_OFF]
    str wzr, [x3, #SDEF_IS_MUTEX_OFF]
    str wzr, [x3, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x3, #SDEF_IS_DYN_OFF]
    mov w9, #1
    str w9, [x3, #SDEF_IS_CONST_OFF]
    str w9, [x3, #SDEF_IS_DELEGATE_OFF]
    str w22, [x3, #SDEF_DEL_RET_OFF]
    str w20, [x3, #SDEF_DEL_NPARAMS_OFF]
    mov w5, #0
5:
    cmp w5, w20
    b.hs 6f
    ldr w8, [x21, x5, lsl #2]
    add x6, x3, #SDEF_DEL_PARAMS_OFF
    str w8, [x6, x5, lsl #2]
    add w5, w5, #1
    b 5b
6:
    add x9, x23, #1
    str x9, [x19, #COMP_NSTRUCTS]
    mov x0, x23
    b 9f
8:
    mov x0, #-1
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Coerce lambda value in x0 from src_ty (w0) to delegate dst_ty (w1).
// Entered from .Ltry_coerce_to_dyn with w9 = dst_ty & ~TY_CONST, x12 = del StructDef*.
// Output: w0 = resulting ty (dst_ty), w1 = 1 if coerced else 0.
.Ltry_coerce_to_delegate:
    bic w15, w0, #TY_CONST
    cmp w15, w9
    b.eq .Ltcd_no
    tbnz w15, #15, .Ltcd_no
    tbnz w15, #14, .Ltcd_no
    cmp w15, #TY_STRUCT_BASE
    b.lo .Ltcd_no
    sub w10, w15, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Ltcd_no
    add x13, x19, #COMP_STRUCTS_OFF
    lsl x14, x10, #11
    add x13, x13, x14               // src StructDef*
    ldr w2, [x13, #SDEF_METHOD_HEAD_OFF]
    cbz w2, .Ltcd_no
    sub w2, w2, #1
    add x3, x19, #COMP_FNS_OFF
    lsl x14, x2, #6
    add x3, x3, x14                 // FnDef*
    ldr w4, [x3, #FNDEF_ASYNC_OFF]
    tbz w4, #1, .Ltcd_no            // must be lambda FnDef
    ldr w4, [x3, #FNDEF_HEAD_OFF]
    cbz w4, .Ltcd_no
    sub x4, x4, #1                  // spec_idx
    mov x5, #COMP_SPECS_OFF
    add x5, x19, x5
    lsl x14, x4, #5
    add x5, x5, x14                 // FnSpec*

    ldr w6, [x3, #FNDEF_NPARAMS_OFF]
    ldr w7, [x12, #SDEF_DEL_NPARAMS_OFF]
    add w8, w7, #1
    cmp w6, w8
    b.ne .Ltcd_no

    ldr x6, [x5, #FNSPEC_RET_TY_OFF]
    bic w6, w6, #TY_CONST
    ldr w8, [x12, #SDEF_DEL_RET_OFF]
    bic w8, w8, #TY_CONST
    cmp w6, w8
    b.ne .Ltcd_no

    add x6, x19, #COMP_MASKS_OFF
    add x6, x6, x4, lsl #4
    ldr x6, [x6]                    // mask_lo
    mov w2, #0
1:
    cmp w2, w7
    b.hs 2f
    add w8, w2, #1
    lsl w8, w8, #4
    lsr x10, x6, x8
    and w10, w10, #0xFFFF
    bic w10, w10, #TY_CONST
    add x11, x12, #SDEF_DEL_PARAMS_OFF
    ldr w11, [x11, x2, lsl #2]
    bic w11, w11, #TY_CONST
    cmp w10, w11
    b.ne .Ltcd_no
    add w2, w2, #1
    b 1b

2:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                     // src_ty
    mov w21, w1                     // dst_ty
    ldr w22, [x13, #SDEF_NFIELDS_OFF] // ncaptures
    mov x23, x4                     // spec_idx
    cbnz w22, .Ltcdel_alloc

    // Zero-alloc non-capturing delegate: tagged pointer (fn_ptr | 1).
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_ADR_X0
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16       // adr x0, 0
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400                // add x0, x0, #1
    bl .Lemit
    b .Ltcdel_done

.Ltcdel_alloc:
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0                // str x0, [sp, #-16]!
    bl .Lemit
    mov w0, #2
    bl .Lemit_struct_alloc          // 16B delegate fat obj in x0
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2                // ldr x2, [sp], #16
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0002                // str x2, [x0, #0]
    bl .Lemit
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001                // adr x1, 0
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0401                // str x1, [x0, #8]
    bl .Lemit

.Ltcdel_done:
    bic w0, w21, #TY_CONST
    mov w1, #1
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Compile call to a delegate value live in x0 (`w0 = del_ty`), starting right after `(`.
// Output: w0 = del_ret_ty (value in x0, or d0 if TY_FLOAT).
.Lcompile_delegate_call:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]

    bic w9, w0, #TY_CONST
    sub w9, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x20, x2, x3                 // del StructDef*
    ldr w21, [x20, #SDEF_DEL_NPARAMS_OFF]
    ldr w22, [x20, #SDEF_DEL_RET_OFF]

    // Push delegate fat ptr onto stack
    mov w0, #TY_INT
    bl .Lemit_push

    ldr x25, [x19, #COMP_EXPECTED_TY]
    mov w23, #0                     // arg_idx
1:
    cmp w23, w21
    b.hs 4f
    cbz w23, 2f
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lcdc_err
2:
    add x2, x20, #SDEF_DEL_PARAMS_OFF
    ldr w24, [x2, x23, lsl #2]      // expected param_ty
    uxtw x9, w24
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    str x25, [x19, #COMP_EXPECTED_TY]

    tbnz w24, #14, 21f
    tbz w0, #14, 21f
    bl .Lemit_auto_await
21:
    bic w9, w0, #TY_CONST
    bic w10, w24, #TY_CONST
    cmp w9, w10
    b.eq 3f
    cbnz w9, 22f
    cmp w10, #TY_FLOAT
    b.ne 22f
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    b 3f
22:
    mov w1, w24
    bl .Ltry_coerce_to_dyn
    cbz w1, .Lcdc_err
3:
    bl .Lemit_push
    add w23, w23, #1
    b 1b

4:
    str x25, [x19, #COMP_EXPECTED_TY]
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcdc_err

    // Pop args in reverse into x_{nparams} .. x1, then delegate fat-ptr into x0
    mov w23, w21
5:
    cbz w23, 6f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0                // ldr x_{w23}, [sp], #16
    orr w0, w0, w23
    bl .Lemit
    sub w23, w23, #1
    b 5b
6:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07F0                // ldr x16, [sp], #16
    bl .Lemit
    movz w0, #0x3700, lsl #16
    movk w0, #0x0070                // tbnz w16, #0, +12 (tagged fn_ptr)
    bl .Lemit
    movz w0, #0xA940, lsl #16
    movk w0, #0x4200                // ldp x0, x16, [x16]
    bl .Lemit
    movz w0, #0x1400, lsl #16
    movk w0, #0x0002                // b +8
    bl .Lemit
    movz w0, #0xD100, lsl #16
    movk w0, #0x0610                // sub x16, x16, #1
    bl .Lemit
    movz w0, #0xD63F, lsl #16
    movk w0, #0x0200                // blr x16
    bl .Lemit

    cmp w22, #TY_FLOAT
    b.ne 7f
    movz w0, #0x9E67, lsl #16       // fmov d0, x0
    bl .Lemit
7:
    mov w0, w22
    b .Lcdc_ret

.Lcdc_err:
    str x25, [x19, #COMP_EXPECTED_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
.Lcdc_ret:
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
