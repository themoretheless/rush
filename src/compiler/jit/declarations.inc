// Skip balanced { ... } starting at cur pos (if at '{', advances past matching '}')
.Lskip_brace_block:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 9f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
    ldr w5, [x4]
    cmp w5, #TOK_LBRACE
    b.ne 9f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
1:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.ne 2f
    add w6, w6, #1
    b 3f
2:
    cmp w5, #TOK_RBRACE
    b.ne 3f
    sub w6, w6, #1
3:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
8:
    str x1, [x19, #COMP_POS]
9:
    ret

// Skip balanced ( ... ) starting at cur pos; returns w0 = 1 if any '=' at paren depth 1.
.Lskip_paren_check_def:
    mov w0, #0
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 9f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
    ldr w5, [x4]
    cmp w5, #TOK_LPAREN
    b.ne 9f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
1:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LPAREN
    b.ne 2f
    add w6, w6, #1
    b 3f
2:
    cmp w5, #TOK_RPAREN
    b.ne 21f
    sub w6, w6, #1
    b 3f
21:
    cmp w6, #1
    b.ne 3f
    cmp w5, #TOK_EQ
    b.ne 3f
    mov w0, #1
3:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
8:
    str x1, [x19, #COMP_POS]
9:
    ret

// Skip default argument expression after '=', stopping before ',' or ')' at delimiter depth 0.
.Lskip_default_expr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, #0
1:
    bl .Lpeek_kind
    cbz w0, 9f
    cbnz w20, 2f
    cmp w0, #TOK_COMMA
    b.eq 9f
    cmp w0, #TOK_RPAREN
    b.eq 9f
2:
    cmp w0, #TOK_LPAREN
    b.eq 3f
    cmp w0, #TOK_LBRACKET
    b.eq 3f
    cmp w0, #TOK_LBRACE
    b.eq 3f
    cmp w0, #TOK_RPAREN
    b.eq 4f
    cmp w0, #TOK_RBRACKET
    b.eq 4f
    cmp w0, #TOK_RBRACE
    b.ne 5f
4:
    cbz w20, 5f
    sub w20, w20, #1
    b 5f
3:
    add w20, w20, #1
5:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse remaining default argument expressions at call site for FnDef[w0] after explicit argc in w1.
// Inputs: w0=fn_idx, w1=argc, x2=arg_mask_lo, x3=arg_mask_hi, x4=has_explicit_targs, x5=targs_lo, x6=targs_hi
// Outputs: w0=new_argc, x1=new_arg_mask_lo, x2=new_arg_mask_hi
.Lfill_default_args:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    // [80]=COMP_POS, [88]=COMP_PENDING_GT, [96]=COMP_SCOPE_N, [104]=COMP_PARENT_N
    mov w20, w0                 // fn_idx
    mov w21, w1                 // argc
    mov x22, x2                 // arg_mask_lo
    mov x23, x3                 // arg_mask_hi
    mov x25, x4                 // has_explicit_targs
    mov x26, x5                 // targs_lo
    mov x27, x6                 // targs_hi

    ldr x9, [x19, #COMP_POS]
    ldr x10, [x19, #COMP_PENDING_GT]
    ldr x11, [x19, #COMP_SCOPE_N]
    ldr x12, [x19, #COMP_PARENT_N]
    stp x9, x10, [sp, #80]
    stp x11, x12, [sp, #96]

    str xzr, [x19, #COMP_PENDING_GT]
    add x9, x19, #COMP_FNS_OFF
    lsl x10, x20, #6
    add x9, x9, x10
    ldr x10, [x9, #FNDEF_TOK_OFF]
    add x10, x10, #1
    str x10, [x19, #COMP_POS]

    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 0f
    bl .Lskip_angle_block
    str xzr, [x19, #COMP_PENDING_GT]
0:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lfda_done
    mov w24, #0                 // param_idx
.Lfda_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lfda_done
    cbz w0, .Lfda_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfda_done
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 1f
    bl .Lskip_type_annot
1:
    cmp w24, w21
    b.hs .Lfda_need
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, .Lfda_next
    bl .Lskip_default_expr
    b .Lfda_next
.Lfda_need:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, .Lfda_done
    cmp w21, #8
    b.hs .Lfda_done
    // The default expression is compiled inline at the call site. It must
    // not see the caller's locals, yet any temporary it allocates (a match
    // scrutinee, a block local) needs a frame slot above them. So the
    // scope keeps its size and the caller's names are hidden for the
    // duration; emptying the scope instead would hand out the caller's
    // own slots.
    ldr x0, [x29, #96]
    bl .Ltoggle_local_names
    str xzr, [x19, #COMP_PARENT_N]
    bl .Lparse_expr
    bl .Lemit_auto_await
    stp x0, x1, [sp, #-16]!
    ldr x0, [x29, #96]
    bl .Ltoggle_local_names
    ldr x0, [x29, #96]
    bl .Lretire_match_locals    // the temporaries die with the expression
    ldp x0, x1, [sp], #16
    ldr x12, [x29, #104]
    str x12, [x19, #COMP_PARENT_N]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lfda_done
    mov w1, w20
    mov w2, w21
    mov x3, x25
    mov x4, x26
    mov x5, x27
    bl .Lmaybe_coerce_arg_to_dyn
    mov w9, w0
    and x10, x9, #0xFFFF
    lsl w11, w21, #4
    lsl x10, x10, x11
    tbnz w21, #2, 2f
    orr x22, x22, x10
    b 3f
2:
    orr x23, x23, x10
3:
    mov w0, w9
    bl .Lemit_push
    add w21, w21, #1
.Lfda_next:
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lfda_loop
.Lfda_done:
    // COMP_SCOPE_N is left as it is: it sizes the frame and may have grown
    ldr x12, [sp, #104]
    str x12, [x19, #COMP_PARENT_N]
    ldp x9, x10, [sp, #80]
    str x9, [x19, #COMP_POS]
    str x10, [x19, #COMP_PENDING_GT]
    mov w0, w21
    mov x1, x22
    mov x2, x23
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
// Flip the first x0 locals of the current scope between visible and hidden.
// A hidden entry keeps its slot (it is neither retired nor reusable) but its
// hash can no longer equal an identifier's, whose two halves are identical.
.Ltoggle_local_names:
    cbz x0, 2f
    ldr x1, [x19, #COMP_SCOPE_PTR]
1:
    ldr x2, [x1, #LOC_HASH_OFF]
    eor x2, x2, #0x8000000000000000
    str x2, [x1], #LOC_SIZE
    subs x0, x0, #1
    b.ne 1b
2:
    ret
.Lskip_paren_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 9f
    bl .Ladvance
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lpeek_kind
    cbz w0, 9f
    cmp w0, #TOK_LPAREN
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RPAREN
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse optional field modifiers ('pub', 'pub(test)', 'priv', 'readonly' in any order)
// -> w0 = SFLD_PRIV_BIT | SFLD_CONST_BIT | SFLD_TEST_PUB_BIT (private by default)
.Lparse_field_mods:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #SFLD_PRIV_BIT
1:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.ne 2f
    orr w20, w20, #SFLD_CONST_BIT
    bl .Ladvance
    b 1b
2:
    cmp w0, #TOK_IDENT
    b.ne 9f
    bl .Lcur_tok
    adrp x1, .Ls_pub@PAGE
    add x1, x1, .Ls_pub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 5f
    ldr x21, [x19, #COMP_POS]
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 4f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 29f
    bl .Lcur_tok
    adrp x1, .Ls_test@PAGE
    add x1, x1, .Ls_test@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 29f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne 29f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.eq 3f
    cmp w0, #TOK_KW_READONLY
    b.eq 3f
29:
    str x21, [x19, #COMP_POS]
    b 9f
3:
    orr w20, w20, #SFLD_PRIV_BIT
    orr w20, w20, #SFLD_TEST_PUB_BIT
    b 1b
4:
    cmp w0, #TOK_IDENT
    b.eq 41f
    cmp w0, #TOK_KW_READONLY
    b.eq 41f
    str x21, [x19, #COMP_POS]
    b 9f
41:
    bic w20, w20, #SFLD_PRIV_BIT
    bic w20, w20, #SFLD_TEST_PUB_BIT
    b 1b
5:
    bl .Lcur_tok
    adrp x1, .Ls_priv@PAGE
    add x1, x1, .Ls_priv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 9f
    bl .Lpeek_next_kind
    cmp w0, #TOK_IDENT
    b.eq 51f
    cmp w0, #TOK_KW_READONLY
    b.ne 9f
51:
    orr w20, w20, #SFLD_PRIV_BIT
    bic w20, w20, #SFLD_TEST_PUB_BIT
    bl .Ladvance
    b 1b
9:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Check if current token starts a visibility-prefixed fn without advancing COMP_POS.
// Returns w0: 0=no, 1='pub fn', 2='pub async fn', 3='pub(test) fn', 4='pub(test) async fn',
//             5='priv fn', 6='priv async fn'.
.Lpeek_pub_fn:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    ldr x20, [x19, #COMP_POS]
    bl .Lcur_tok
    adrp x1, .Ls_pub@PAGE
    add x1, x1, .Ls_pub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lppf_try_priv
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Lppf_pub_check_fn
    bl .Ladvance                // consume '('
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lppf_no
    bl .Lcur_tok
    adrp x1, .Ls_test@PAGE
    add x1, x1, .Ls_test@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lppf_no
    bl .Ladvance                // consume 'test'
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Lppf_no
    bl .Ladvance                // consume ')'
    mov w21, #3
    b .Lppf_check_fn_or_async
.Lppf_pub_check_fn:
    mov w21, #1
    b .Lppf_check_fn_or_async
.Lppf_try_priv:
    bl .Lcur_tok
    adrp x1, .Ls_priv@PAGE
    add x1, x1, .Ls_priv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lppf_no
    bl .Ladvance                // consume 'priv'
    mov w21, #5
.Lppf_check_fn_or_async:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FN
    b.ne .Lppf_async
    str x20, [x19, #COMP_POS]
    mov w0, w21
    b .Lppf_done
.Lppf_async:
    cmp w0, #TOK_KW_ASYNC
    b.ne .Lppf_no
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FN
    b.ne .Lppf_no
    str x20, [x19, #COMP_POS]
    add w0, w21, #1
    b .Lppf_done
.Lppf_no:
    str x20, [x19, #COMP_POS]
    mov w0, #0
.Lppf_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Advance past visibility/[async] prefix returned by .Lpeek_pub_fn (w0 = 1..6), leaving COMP_POS at 'fn'.
.Ladvance_pub_fn:
    mov w9, #1
    cmp w0, #3
    b.eq 1f
    cmp w0, #4
    b.ne 2f
1:
    mov w9, #4
2:
    tst w0, #1
    csinc w9, w9, w9, ne
    ldr x10, [x19, #COMP_POS]
    uxtw x9, w9
    add x10, x10, x9
    str x10, [x19, #COMP_POS]
    ret

// Returns w0 = 1 iff current token is 'testable' followed on the same line by TOK_IDENT.
.Lpeek_testable_type:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_tok
    adrp x1, .Ls_testable@PAGE
    add x1, x1, .Ls_testable@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 1f
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 1f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne 1f
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 1f
    mov w0, #1
    b 2f
1:
    mov w0, #0
2:
    ldp x29, x30, [sp], #16
    ret

// Pre-scan all top-level struct, fn, and async fn definitions (2 passes:
// Pass 1 registers struct/gstruct/fn names; Pass 2 resolves concrete struct field types)
.Lprescan_fns:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    str xzr, [x19, #COMP_POS]
.Lps_next:
1:
    bl .Lpeek_kind
    cbz w0, .Lps_pass2
    cmp w0, #TOK_LBRACE
    b.ne 2f
    bl .Lskip_brace_block
    b 1b
2:
    cmp w0, #TOK_KW_TRAIT
    b.eq .Lps_trait
    cmp w0, #TOK_KW_IMPL
    b.eq .Lps_impl
    cmp w0, #TOK_KW_STRUCT
    b.ne 21f
    mov w24, #0                 // bit 0 = is_enum, bit 1 = is_const
    b .Lps_struct
21:
    cmp w0, #TOK_KW_ENUM
    b.ne 211f
    mov w24, #1                 // is_enum = 1
    b .Lps_struct
211:
    cmp w0, #TOK_KW_READONLY
    b.ne 22f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_STRUCT
    b.ne 4f
    bl .Ladvance                // consume 'readonly'
    mov w24, #2                 // is_const = 1, is_enum = 0
    b .Lps_struct
22:
    mov w20, #0                 // is_async | pub bit
    cmp w0, #TOK_IDENT
    b.ne 221f
    bl .Lpeek_testable_type
    cbz w0, 2201f
    bl .Ladvance                // consume 'testable'
    ldr x9, [x19, #COMP_NTESTABLE_TYPES]
    cmp x9, #64
    b.hs .Lps_limit
    ldr x10, [x19, #COMP_POS]
    add x11, x19, #COMP_TESTABLE_TYPES
    str x10, [x11, x9, lsl #3]
    add x9, x9, #1
    str x9, [x19, #COMP_NTESTABLE_TYPES]
    bl .Ladvance                // consume TypeName
    b 1b
2201:
    bl .Lpeek_pub_fn
    cbz w0, 4f
    mov w21, w0
    bl .Ladvance_pub_fn
    cmp w21, #3
    b.hs 220f
    mov w20, #FNDEF_PUB_BIT
    b 2202f
220:
    cmp w21, #5
    b.hs 2202f
    mov w20, #FNDEF_TEST_PUB_BIT
2202:
    tst w21, #1
    b.ne .Lps_fn
    orr w20, w20, #1
    b .Lps_fn
221:
    cmp w0, #TOK_KW_ASYNC
    b.ne 3f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_FN
    b.ne 4f
    mov w20, #1
    bl .Ladvance
    b .Lps_fn
3:
    cmp w0, #TOK_KW_FN
    b.eq .Lps_fn
4:
    bl .Ladvance
    b 1b
.Lps_struct:
    bl .Ladvance                // consume 'struct'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1b
    bl .Lcur_tok
    mov x21, x0                 // struct name tok
    bl .Lfind_gstruct
    cmp x0, #-1
    b.eq 10f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
10:
    mov x0, x21
    bl .Lfind_struct
    cmp x0, #-1
    b.eq 11f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
11:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.eq .Lps_gstruct
    // Concrete struct: register StructDef and defer field type resolution to Pass 2
    ldr x22, [x19, #COMP_NSTRUCTS]
    cmp x22, #MAX_STRUCTS
    b.hs .Lps_limit
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x22, #11
    add x23, x3, x4             // StructDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x23, #SDEF_HASH_OFF]
    str x5, [x23, #SDEF_PTR_OFF]
    str w6, [x23, #SDEF_LEN_OFF]
    str wzr, [x23, #SDEF_NFIELDS_OFF]
    str wzr, [x23, #SDEF_GEN_ID_OFF]
    and w9, w24, #1
    str w9, [x23, #SDEF_IS_ENUM_OFF]
    str wzr, [x23, #SDEF_VPAY_MASK_OFF]
    str wzr, [x23, #SDEF_IS_TUPLE_OFF]
    str wzr, [x23, #SDEF_IS_RECORD_OFF]
    str wzr, [x23, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x23, #SDEF_IS_DYN_OFF]
    str wzr, [x23, #SDEF_IS_DELEGATE_OFF]
    lsr w9, w24, #1
    str w9, [x23, #SDEF_IS_CONST_OFF]
    str wzr, [x23, #SDEF_TESTABLE_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
    mov x0, x4
    add x1, x19, #COMP_STRUCT_INDEX
    mov w2, #1023
    mov w3, w22
    bl .Lindex_name
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1b
    ldr x0, [x19, #COMP_POS]
    str x0, [x23, #SDEF_BODY_TOK_OFF]
    bl .Lskip_brace_block
    b 1b

.Lps_gstruct:
    // Generic struct template: struct Name[T, ...] { ... }
    mov x0, x21
    bl .Lfind_struct
    cmp x0, #-1
    b.ne .Lps_limit
    ldr x22, [x19, #COMP_NGSTRUCTS]
    cmp x22, #MAX_GSTRUCTS
    b.hs .Lps_limit
    add x3, x19, #COMP_GSTRUCTS_OFF
    lsl x4, x22, #8
    add x23, x3, x4             // GStructDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x23, #GSDEF_HASH_OFF]
    str x5, [x23, #GSDEF_PTR_OFF]
    str w6, [x23, #GSDEF_LEN_OFF]
    str wzr, [x23, #GSDEF_HEAD_OFF]
    str wzr, [x23, #GSDEF_METHOD_HEAD_OFF]
    and w9, w24, #1
    str w9, [x23, #GSDEF_IS_ENUM_OFF]
    lsr w9, w24, #1
    str w9, [x23, #GSDEF_IS_CONST_OFF]
    str wzr, [x23, #GSDEF_TESTABLE_OFF]
    ldr x9, [x19, #COMP_POS]
    str x9, [x23, #GSDEF_TOK_OFF]
    add x0, x23, #GSDEF_TPARAM_TOKS_OFF
    bl .Lparse_tparam_list
    cmp w0, #0
    b.le .Lps_done
    str w0, [x23, #GSDEF_NTPARAMS_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NGSTRUCTS]
    ldr x0, [x21, #TOK_VAL_OFF]
    add x1, x19, #COMP_GSTRUCT_INDEX
    mov w2, #511
    mov w3, w22
    bl .Lindex_name
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne .Lps_limit
    ldr x0, [x19, #COMP_POS]
    str x0, [x23, #GSDEF_BODY_TOK_OFF]
    bl .Ladvance                // consume '{'
    mov w22, #0                 // field count
.Lps_gs_cnt:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lps_gs_end
    cbz w0, .Lps_limit
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbnz w9, 119f
    bl .Lparse_field_mods
    bl .Lpeek_kind
119:
    cmp w0, #TOK_IDENT
    b.ne .Lps_limit
    bl .Ladvance
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbnz w9, 120f
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 12f
    bl .Lskip_type_annot
    b 12f
120:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 12f
    bl .Lskip_type_annot
    mov w0, #TOK_RPAREN
    bl .Lmatch
    cbz w0, .Lps_limit
12:
    add w22, w22, #1
    cmp w22, #MAX_SFIELDS
    b.hi .Lps_limit
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lps_gs_cnt
.Lps_gs_end:
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbz w9, 121f
    cbz w22, .Lps_limit
121:
    str w22, [x23, #GSDEF_NFIELDS_OFF]
    bl .Ladvance                // consume '}'
    b 1b

.Lps_limit:
    mov x1, #-1
    RUSH_REJECT
    b .Lps_done
.Lps_fn:
    bl .Ladvance                // consume 'fn'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1b
    bl .Lcur_tok                // fn name tok
    mov x21, x0
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 10f
    mov x0, x21
    bl .Lfind_fn
    cmp x0, #-1
    b.ne .Lps_skip_dup_fn
10:
    mov x0, x21
    bl .Lfind_fn
    cmp x0, #-1
    b.eq 101f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
101:
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 11f
    mov x0, x21
    bl .Lscalar_lookup
    cbz x0, 11f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
11:
    ldr x2, [x19, #COMP_NFNS]
    cmp x2, #MAX_FNS
    b.hs .Lps_limit
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x2, #6
    add x24, x3, x4             // FnDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x24, #FNDEF_HASH_OFF]
    str x5, [x24, #FNDEF_PTR_OFF]
    str w6, [x24, #FNDEF_LEN_OFF]
    str w20, [x24, #FNDEF_ASYNC_OFF]
    str wzr, [x24, #FNDEF_NTPARAMS_OFF]
    str wzr, [x24, #FNDEF_RECV_SID_OFF]
    str wzr, [x24, #FNDEF_IMPL_NEXT_OFF]
    str wzr, [x24, #FNDEF_IMPL_TOK_OFF]
    ldr x7, [x19, #COMP_POS]
    str x7, [x24, #FNDEF_TOK_OFF] // index of name token
    add x2, x2, #1
    str x2, [x19, #COMP_NFNS]
    mov x0, x4
    add x1, x19, #COMP_FN_INDEX
    mov w3, w2
    mov w2, #16383
    bl .Lindex_name

    bl .Ladvance                // name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 41f
    ldr x0, [x19, #COMP_POS]
    str x0, [x24, #FNDEF_TPARAM_TOK_OFF]
    sub sp, sp, #64
    mov x0, sp
    bl .Lparse_tparam_list
    add sp, sp, #64
    cmp w0, #0
    b.le .Lps_done
    str w0, [x24, #FNDEF_NTPARAMS_OFF]
41:
    bl .Lskip_paren_check_def   // (params)
    cbz w0, 42f
    ldr w9, [x24, #FNDEF_ASYNC_OFF]
    orr w9, w9, #FNDEF_HAS_DEF_BIT
    str w9, [x24, #FNDEF_ASYNC_OFF]
42:
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW          // optional -> type
    b.ne 5f
    bl .Ladvance
    bl .Lskip_type_annot
5:
    bl .Lskip_brace_block       // { body }
    b 1b

.Lps_skip_dup_fn:
    bl .Ladvance                // name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 42f
    bl .Lskip_angle_block
42:
    bl .Lskip_paren_block       // (params)
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 52f
    bl .Ladvance
    bl .Lskip_type_annot
52:
    bl .Lskip_brace_block
    b 1b

.Lps_pass2:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    // Save N0 before Pass 2 because generic field types may instantiate new StructDefs
    ldr x20, [x19, #COMP_NSTRUCTS]
    mov x21, #0
.Lps2_loop:
    cmp x21, x20
    b.hs .Lps_tt_start
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x23, x2, x3             // StructDef*
    ldr x0, [x23, #SDEF_BODY_TOK_OFF]
    str x0, [x19, #COMP_POS]
    mov w0, #TOK_LBRACE
    bl .Lmatch
    cbz w0, .Lps2_next
.Lps2_fld:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lps2_next
    cbz w0, .Lps2_next
    str wzr, [sp, #56]
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbnz w9, 122f
    bl .Lparse_field_mods
    str w0, [sp, #56]
    bl .Lpeek_kind
122:
    cmp w0, #TOK_IDENT
    b.eq .Lps2_name
    cmp w0, #TOK_SEMI
    b.eq .Lps2_adv
    RUSH_ERR ERR_SYNTAX
    b .Lps_limit
.Lps2_name:
    bl .Lcur_tok
    mov x22, x0                 // field / variant name tok
    bl .Ladvance
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lps2_enum_var
    mov w0, #TOK_COLON
    bl .Lmatch
    mov w24, #TY_INT
    cbz w0, .Lps2_store
    bl .Lparse_type
    mov w24, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    b .Lps2_store
.Lps2_enum_var:
    // Reject duplicate variant names on same enum
    mov x0, x21
    mov x1, x22
    bl .Lfind_enum_variant
    cmp x0, #0
    b.ge .Lps_limit
    mov w24, #TY_INT
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lps2_store
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Lps_limit
    ldr w9, [x23, #SDEF_VPAY_MASK_OFF]
    mov w10, #1
    lsl w10, w10, w3
    orr w9, w9, w10
    str w9, [x23, #SDEF_VPAY_MASK_OFF]
    bl .Lparse_type
    mov w24, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    mov w0, #TOK_RPAREN
    bl .Lmatch
    cbz w0, .Lps_limit
    b .Lps2_store
.Lps2_store:
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Lps_limit
    add x4, x23, #SDEF_FIELDS_OFF
    lsl x5, x3, #5
    add x4, x4, x5
    ldr x6, [x22, #TOK_VAL_OFF]
    ldr x7, [x22, #TOK_PTR_OFF]
    ldr w8, [x22, #TOK_LEN_OFF]
    str x6, [x4, #SFLD_HASH_OFF]
    str x7, [x4, #SFLD_PTR_OFF]
    str w8, [x4, #SFLD_LEN_OFF]
    str w24, [x4, #SFLD_TY_OFF]
    str w3, [x4, #SFLD_IDX_OFF]
    ldr w9, [sp, #56]
    str w9, [x4, #SFLD_PRIV_OFF]
    add w3, w3, #1
    str w3, [x23, #SDEF_NFIELDS_OFF]
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lps2_fld
.Lps2_adv:
    bl .Ladvance
    b .Lps2_fld
.Lps2_next:
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbz w9, 1f
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cbz w3, .Lps_limit          // empty enum is invalid
1:
    add x21, x21, #1
    b .Lps2_loop

.Lps_tt_start:
    // Resolve `testable TypeName` directives after all structs/gstructs are registered
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    ldr x20, [x19, #COMP_NTESTABLE_TYPES]
    cbz x20, .Lps_done
    mov x21, #0
.Lps_tt_loop:
    cmp x21, x20
    b.hs .Lps_done
    add x9, x19, #COMP_TESTABLE_TYPES
    ldr x22, [x9, x21, lsl #3]  // tok_idx of TypeName
    ldr x9, [x19, #COMP_TEST_MODE]
    cbnz x9, 1f
    str x22, [x19, #COMP_POS]
    RUSH_ERR ERR_PRIVATE
    b .Lps_done
1:
    ldr x9, [x19, #COMP_TOKS]
    lsl x10, x22, #5
    add x23, x9, x10            // tok*
    mov x0, x23
    bl .Lfind_struct
    cmp x0, #0
    b.lt 2f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    mov w9, #1
    str w9, [x2, #SDEF_TESTABLE_OFF]
    b 9f
2:
    mov x0, x23
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt 3f
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    mov w9, #1
    str w9, [x2, #GSDEF_TESTABLE_OFF]
    b 9f
3:
    str x22, [x19, #COMP_POS]
    RUSH_ERR ERR_UNDEFINED
    b .Lps_done
9:
    add x21, x21, #1
    b .Lps_tt_loop

.Lps_done:
    str xzr, [x19, #COMP_POS]
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
