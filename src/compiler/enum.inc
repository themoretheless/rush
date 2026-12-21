// Discriminated Unions (enum + match) for Rush ARM64 JIT/AOT compiler:
// - Concrete enums (`enum Color { Red, Green }`) & payload variants (`Circle(float)`)
// - Generic enums (`enum Option<T> { None, Some(T) }`, `enum Result<T, E> { Ok(T), Err(E) }`)
// - Runtime object layout (16B): [0] = tag (u64), [8] = payload (i64 / f64 / ptr)
// - Exhaustive `match` expression & statement codegen

// Find variant x1_tok on enum x0_sid -> x0 = tag (0..31 or -1), w1 = payload_ty, w2 = has_payload (0/1)
.Lfind_enum_variant:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x1                 // variant tok
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x24, x2, x3             // StructDef*
    ldr w9, [x24, #SDEF_IS_ENUM_OFF]
    cbz w9, 3f
    ldr w21, [x24, #SDEF_NFIELDS_OFF]
    add x22, x24, #SDEF_FIELDS_OFF
    mov x23, #0
1:
    cmp x23, x21
    b.hs 3f
    lsl x3, x23, #5
    add x4, x22, x3
    ldr x5, [x4, #SFLD_HASH_OFF]
    ldr x6, [x20, #TOK_VAL_OFF]
    cmp x5, x6
    b.ne 2f
    ldr w5, [x4, #SFLD_LEN_OFF]
    ldr w6, [x20, #TOK_LEN_OFF]
    cmp w5, w6
    b.ne 2f
    stp x4, xzr, [sp, #-16]!
    ldr x0, [x4, #SFLD_PTR_OFF]
    ldr x1, [x20, #TOK_PTR_OFF]
    uxtw x2, w5
    bl _memcmp
    ldp x4, xzr, [sp], #16
    cbnz w0, 2f
    ldr w0, [x4, #SFLD_IDX_OFF]
    ldr w1, [x4, #SFLD_TY_OFF]
    ldr w9, [x24, #SDEF_VPAY_MASK_OFF]
    lsr w9, w9, w0
    and w2, w9, #1
    b 4f
2:
    add x23, x23, #1
    b 1b
3:
    mov x0, #-1
    mov w1, #0
    mov w2, #0
4:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Enum constructor: Enum.Variant or Enum.Variant(expr) (x0 = sid >= 0)
.Lp_enum_ctor:
    mov x21, x0                 // sid
    bl .Ladvance                // consume enum name
    bl .Ladvance                // consume '.'
.Lp_enum_ctor_after_dot:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lec_reject
    bl .Lcur_tok
    mov x22, x0                 // variant tok
    bl .Ladvance
    mov x0, x21
    mov x1, x22
    bl .Lfind_enum_variant      // x0 = tag, w1 = payload_ty, w2 = has_payload
    cmp x0, #0
    b.lt .Lec_reject
    mov w23, w0                 // tag
    mov w24, w1                 // payload_ty
    mov w25, w2                 // has_payload

    mov w0, #2
    bl .Lemit_struct_alloc      // ptr in x0
    // movz x1, #tag = 0xD2800001 | (tag << 5)
    movz w0, #0xD280, lsl #16
    movk w0, #0x0001
    orr w0, w0, w23, lsl #5
    bl .Lemit
    // str x1, [x0, #0] = 0xF9000001
    EMIT 0xF9000001

    cbnz w25, .Lec_with_payload
    // str xzr, [x0, #8] = 0xF900041F
    EMIT 0xF900041F
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lec_reject
    add w0, w21, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lec_with_payload:
    // str x0, [sp, #-16]! = 0xF81F0FE0
    EMIT 0xF81F0FE0
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lec_err_done
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    add w10, w24, #1
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    mov w26, w0
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    tbnz w24, #14, 1f
    tbz w26, #14, 1f
    mov w0, w26
    bl .Lemit_auto_await
    mov w26, w0
1:
    cmp w24, w26
    b.eq 2f
    orr w9, w26, #TY_CONST
    cmp w9, w24
    b.eq 2f
    cmp w24, #TY_FLOAT
    b.ne .Lec_reject
    cbnz w26, .Lec_reject
2:
    cmp w24, #TY_FLOAT
    b.eq .Lec_flt
    // ldr x1, [sp], #16 = 0xF84107E1
    EMIT 0xF84107E1
    // str x0, [x1, #8] = 0xF9000420
    EMIT 0xF9000420
    b 3f
.Lec_flt:
    mov w0, w26
    bl .Lcoerce_d0
    // ldr x1, [sp], #16 = 0xF84107E1
    EMIT 0xF84107E1
    // str d0, [x1, #8] = 0xFD000420
    EMIT 0xFD000420
3:
    // mov x0, x1 = 0xAA0103E0
    EMIT 0xAA0103E0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lec_err_done
    add w0, w21, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lec_reject:
    mov x0, #-1
    RUSH_REJECT
.Lec_err_done:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

// Find variant x1_tok on generic enum template w0_gid -> x0 = tag (or -1), x1 = payload_ty_tok_pos (or -1)
.Lfind_genum_variant:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]

    mov w20, w0                 // gid
    mov x21, x1                 // variant tok
    ldr x26, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_PENDING_GT]
    str x2, [sp, #72]
    str xzr, [x19, #COMP_PENDING_GT]

    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x20, #8
    add x2, x2, x3
    ldr x3, [x2, #GSDEF_BODY_TOK_OFF]
    str x3, [x19, #COMP_POS]

    mov w0, #TOK_LBRACE
    bl .Lmatch
    cbz w0, .Lfgev_miss
    mov w22, #0                 // tag
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lfgev_miss
    cbz w0, .Lfgev_miss
    cmp w0, #TOK_IDENT
    b.ne .Lfgev_miss
    bl .Lcur_tok
    mov x23, x0
    mov w24, #0                 // matched flag
    ldr x4, [x23, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne 2f
    ldr w4, [x23, #TOK_LEN_OFF]
    ldr w5, [x21, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne 2f
    ldr x0, [x23, #TOK_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbnz w0, 2f
    mov w24, #1
2:
    bl .Ladvance                // consume variant name
    mov x25, #-1                // payload_ty_tok_pos (-1 = unit)
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 3f
    ldr x25, [x19, #COMP_POS]
    bl .Lskip_type_annot
    mov w0, #TOK_RPAREN
    bl .Lmatch
    cbz w0, .Lfgev_miss
3:
    cbz w24, 4f
    mov w0, w22
    mov x1, x25
    b .Lfgev_ret
4:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b 1b
.Lfgev_miss:
    mov x0, #-1
    mov x1, #-1
.Lfgev_ret:
    str x26, [x19, #COMP_POS]
    ldr x2, [sp, #72]
    str x2, [x19, #COMP_PENDING_GT]
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Inferred generic enum constructor: Option.Some(42) (x0 = gid >= 0)
.Lp_genum_ctor_inferred:
    mov w21, w0                 // gid
    bl .Ladvance                // consume enum name
    bl .Ladvance                // consume '.'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lec_reject
    bl .Lcur_tok
    mov x22, x0                 // variant tok
    bl .Ladvance
    mov w0, w21
    mov x1, x22
    bl .Lfind_genum_variant     // x0 = tag, x1 = pay_ty_tok_pos
    cmp x0, #0
    b.lt .Lec_reject
    mov w23, w0                 // tag
    mov x24, x1                 // pay_ty_tok_pos

    // Check COMP_EXPECTED_TY for matching generic enum instance -> x26 = exp_sid (or -1)
    mov x26, #-1
    ldr x9, [x19, #COMP_EXPECTED_TY]
    cbz x9, 71f
    sub x9, x9, #1
    tbnz x9, #14, 71f
    tbnz x9, #15, 71f
    bic x9, x9, #TY_CONST
    cmp x9, #TY_STRUCT_BASE
    b.lt 71f
    sub x10, x9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x10, #11
    add x2, x2, x3
    ldr w11, [x2, #SDEF_GEN_ID_OFF]
    add w12, w21, #1
    cmp w11, w12
    b.ne 71f
    mov x26, x10                // matching expected sid
71:
    // Unit variant (e.g. Option.None): allowed iff matching expected sid exists
    cmp x24, #0
    b.ge 72f
    cmp x26, #0
    b.lt .Lec_reject
    mov w0, #2
    bl .Lemit_struct_alloc
    movz w0, #0xD280, lsl #16
    movk w0, #0x0001
    orr w0, w0, w23, lsl #5
    bl .Lemit
    EMIT 0xF9000001
    EMIT 0xF900041F
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lec_reject
    add w0, w26, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

72:
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x21, #8
    add x22, x2, x3             // GStructDef*

    mov w0, #2
    bl .Lemit_struct_alloc
    movz w0, #0xD280, lsl #16
    movk w0, #0x0001
    orr w0, w0, w23, lsl #5
    bl .Lemit
    EMIT 0xF9000001
    // str x0, [sp, #-16]!
    EMIT 0xF81F0FE0

    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lec_err_done

    // Propagate expected payload type if matching expected sid was found
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, x26, [sp, #-16]!
    mov x10, #0
    cmp x26, #0
    b.lt 73f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x26, #11
    add x2, x2, x3
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x23, #5
    add x4, x4, x5
    ldr w10, [x4, #SFLD_TY_OFF]
    add x10, x10, #1
73:
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    mov w25, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldp x9, x26, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]

    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lec_err_done

    tbz w25, #14, 1f
    ldr x2, [x19, #COMP_TOKS]
    lsl x3, x24, #5
    add x0, x2, x3
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.ne 0f
    adrp x1, .Ls_Task@PAGE
    add x1, x1, .Ls_Task@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
0:
    mov w0, w25
    bl .Lemit_auto_await
    mov w25, w0
1:
    // Compiler stack scratch [0..31]=inferred[8], [32..48]=saved TENV/PENDING_GT, [56]=saved COMP_POS
    sub sp, sp, #64
    mov x0, #-1
    stp x0, x0, [sp, #0]
    stp x0, x0, [sp, #16]
    ldr x2, [x19, #COMP_POS]
    ldr x4, [x19, #COMP_TENV_PTR]
    ldr x5, [x19, #COMP_TENV_N]
    ldr x6, [x19, #COMP_PENDING_GT]
    str x4, [sp, #32]
    str x5, [sp, #40]
    str x6, [sp, #48]
    str x2, [sp, #56]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_PENDING_GT]
    str x24, [x19, #COMP_POS]

    mov w0, w25
    add x1, x22, #GSDEF_TPARAM_TOKS_OFF
    ldr w2, [x22, #GSDEF_NTPARAMS_OFF]
    mov x3, sp
    bl .Lunify_type_pattern     // w0 = 0 ok / -1 err, w1 = concrete payload ty
    mov w27, w1

    ldr x2, [sp, #56]
    ldr x4, [sp, #32]
    ldr x5, [sp, #40]
    ldr x6, [sp, #48]
    str x2, [x19, #COMP_POS]
    str x4, [x19, #COMP_TENV_PTR]
    str x5, [x19, #COMP_TENV_N]
    str x6, [x19, #COMP_PENDING_GT]
    cbnz w0, .Lpgei_reject

    ldr w3, [x22, #GSDEF_NTPARAMS_OFF]
    // Fill missing type params (and int->float widening) from expected sid x26 if present
    cmp x26, #0
    b.lt 200f
    add x7, x19, #COMP_STRUCTS_OFF
    lsl x8, x26, #11
    add x7, x7, x8
    add x7, x7, #SDEF_TARGS_OFF
    ldp x8, x9, [x7]            // exp_lo, exp_hi
    mov w4, #0
201:
    cmp w4, w3
    b.hs 200f
    and w6, w4, #3
    lsl w6, w6, #4
    cmp w4, #4
    csel x10, x8, x9, lo
    lsr x10, x10, x6
    and w10, w10, #0xFFFF       // exp_targ[w4]
    ldr w5, [sp, x4, lsl #2]
    cmn w5, #1
    b.eq 202f
    cbnz w5, 203f               // check int->float widening
    cmp w10, #TY_FLOAT
    b.ne 203f
202:
    str w10, [sp, x4, lsl #2]
203:
    add w4, w4, #1
    b 201b
200:
    mov x1, #0
    mov x2, #0
    mov w4, #0
2:
    cmp w4, w3
    b.hs 4f
    ldr w5, [sp, x4, lsl #2]
    cmn w5, #1
    b.eq .Lpgei_reject
    and x5, x5, #0xFFFF
    and w6, w4, #3
    lsl w6, w6, #4
    lsl x5, x5, x6
    tbnz w4, #2, 3f
    orr x1, x1, x5
    b 31f
3:
    orr x2, x2, x5
31:
    add w4, w4, #1
    b 2b
4:
    add sp, sp, #64
    mov w0, w21
    bl .Linstantiate_gstruct    // x0 = sid or -1
    cmp x0, #0
    b.lt .Lec_err_done
    mov x21, x0                 // sid
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x2, x2, x3
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x23, #5
    add x4, x4, x5
    ldr w27, [x4, #SFLD_TY_OFF] // actual concrete payload ty

    cmp w27, #TY_FLOAT
    b.eq 5f
    EMIT 0xF84107E1             // ldr x1, [sp], #16
    EMIT 0xF9000420             // str x0, [x1, #8]
    b 6f
5:
    mov w0, w25
    bl .Lcoerce_d0
    EMIT 0xF84107E1
    EMIT 0xFD000420             // str d0, [x1, #8]
6:
    EMIT 0xAA0103E0             // mov x0, x1
    add w0, w21, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lpgei_reject:
    add sp, sp, #64
    b .Lec_reject

// Helper: check if token x0 is "_" -> w0 = 1 if "_", else 0
.Lis_wildcard_tok:
    ldr w9, [x0, #TOK_LEN_OFF]
    cmp w9, #1
    b.ne 1f
    ldr x9, [x0, #TOK_PTR_OFF]
    ldrb w9, [x9]
    cmp w9, #'_'
    cset w0, eq
    ret
1:
    mov w0, #0
    ret

// Retire match-arm locals [x0 .. COMP_SCOPE_N-1] by clearing their names
// without decrementing COMP_SCOPE_N (which sizes sub sp, sp, #frame).
.Lretire_match_locals:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
1:
    cmp x0, x2
    b.hs 2f
    lsl x3, x0, #5
    add x4, x1, x3
    str xzr, [x4, #LOC_HASH_OFF]
    str wzr, [x4, #LOC_LEN_OFF]
    add x0, x0, #1
    b 1b
2:
    ret

// Recursive pattern compiler for match & if-let (supports nested patterns like Some(Ok(x))).
// w0 = expected_ty, w1 = val_slot, x2 = fail_patches_ptr, x3 = fail_n_ptr, w4 = depth
// Returns w0 = 0 ok / -1 err, w1 = kind (0=full-variant, 1=irrefutable _/var, 2=nested-refutable), w2 = top_tag (-1 if irref)
.Lcompile_pattern:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    mov w20, w0                 // expected_ty
    mov w21, w1                 // val_slot
    mov x22, x2                 // fail_patches_ptr
    mov x23, x3                 // fail_n_ptr
    mov w24, w4                 // depth
    str wzr, [sp, #88]          // pat_is_mut = 0

    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lcp_tuple
    cmp w0, #TOK_KW_IS
    b.eq .Lcp_dyn_is
    cmp w0, #TOK_KW_MUT
    b.ne 1f
    cbz w24, .Lcp_err
    bl .Ladvance                // consume 'mut'
    mov w9, #1
    str w9, [sp, #88]
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lcp_err
    bl .Lcur_tok
    mov x25, x0
    bl .Ladvance
    mov x0, x25
    bl .Lis_wildcard_tok
    cbnz w0, .Lcp_err
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq .Lcp_err
    cmp w0, #TOK_LPAREN
    b.eq .Lcp_err
    b .Lcp_bind_val
1:
    cmp w0, #TOK_IDENT
    b.ne .Lcp_err
    bl .Lcur_tok
    mov x25, x0                 // first tok
    bl .Ladvance
    mov x0, x25
    bl .Lis_wildcard_tok
    cbz w0, .Lcp_not_wild
    mov w0, #0
    mov w1, #1
    mov w2, #-1
    b .Lcp_ret

.Lcp_tuple:
    cbz w24, .Lcp_err           // bare tuple at top level of enum match is invalid
    tbnz w20, #15, .Lcp_err
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lcp_err
    sub w26, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x26, #11
    add x27, x2, x3             // StructDef*
    ldr w9, [x27, #SDEF_IS_TUPLE_OFF]
    cbz w9, .Lcp_err
    bl .Ladvance                // consume '('
    ldr w28, [x27, #SDEF_NFIELDS_OFF]
    mov w26, #0                 // idx
    mov w25, #1                 // overall_kind = 1 (irrefutable unless nested refutable)
.Lcp_tup_loop:
    cmp w26, w28
    b.hs .Lcp_tup_end
    add x4, x27, #SDEF_FIELDS_OFF
    lsl x5, x26, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]  // elem_ty
    mov w1, w20
    bl .Lpropagate_const
    mov w9, w0
    stp x9, x27, [sp, #-16]!    // preserve elem_ty & sdef temporarily
    mov x0, #0
    mov w1, w9
    bl .Ladd_local
    mov w10, w0                 // elem_slot
    stp x10, x25, [sp, #-16]!
    mov w1, w20
    mov w0, w21
    bl .Lemit_load_local
    ldr x9, [sp, #16]           // elem_ty
    cmp w9, #TY_FLOAT
    b.eq 1f
    movz w0, #0xF940, lsl #16
    orr w0, w0, w26, lsl #10    // ldr x0, [x0, #(idx*8)]
    bl .Lemit
    b 2f
1:
    movz w0, #0xFD40, lsl #16
    orr w0, w0, w26, lsl #10    // ldr d0, [x0, #(idx*8)]
    bl .Lemit
2:
    ldr x10, [sp, #0]           // elem_slot
    ldr x9, [sp, #16]           // elem_ty
    mov w0, w10
    mov w1, w9
    bl .Lemit_store_local
    ldp x10, x25, [sp], #16
    ldp x9, x27, [sp], #16
    mov w0, w9
    mov w1, w10
    mov x2, x22
    mov x3, x23
    add w4, w24, #1
    stp x25, x27, [sp, #-16]!
    bl .Lcompile_pattern
    ldp x25, x27, [sp], #16
    cbnz w0, .Lcp_err
    cmp w1, #1
    mov w9, #2
    csel w25, w25, w9, eq
    add w26, w26, #1
    cmp w26, w28
    b.hs .Lcp_tup_loop
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lcp_err
    b .Lcp_tup_loop
.Lcp_tup_end:
    mov w0, #TOK_COMMA
    bl .Lmatch
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcp_err
    mov w0, #0
    mov w1, w25
    mov w2, #-1
    b .Lcp_ret

.Lcp_not_wild:
    // Determine if expected_ty is an enum
    tbnz w20, #15, .Lcp_non_enum
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lcp_non_enum
    sub w26, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x26, #11
    add x27, x2, x3             // StructDef*
    ldr w9, [x27, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lcp_enum

.Lcp_non_enum:
    cbz w24, .Lcp_err           // non-enum at depth 0 cannot bind a match pattern directly
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq .Lcp_err
    cmp w0, #TOK_LPAREN
    b.eq .Lcp_err
    b .Lcp_bind_val

.Lcp_enum:
    // Optional qualifier EnumName.Variant
    mov w28, #0                 // saw_dot = 0
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.ne .Lcp_unqual
    mov w28, #1
    ldr x9, [x27, #SDEF_HASH_OFF]
    ldr x10, [x25, #TOK_VAL_OFF]
    cmp x9, x10
    b.ne .Lcp_err
    ldr w9, [x27, #SDEF_LEN_OFF]
    ldr w10, [x25, #TOK_LEN_OFF]
    cmp w9, w10
    b.ne .Lcp_err
    ldr x0, [x27, #SDEF_PTR_OFF]
    ldr x1, [x25, #TOK_PTR_OFF]
    uxtw x2, w9
    bl _memcmp
    cbnz w0, .Lcp_err
    bl .Ladvance                // consume '.'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lcp_err
    bl .Lcur_tok
    mov x25, x0                 // variant tok
    bl .Ladvance

.Lcp_unqual:
    mov w0, w26                 // enum_sid
    mov x1, x25
    bl .Lfind_enum_variant      // x0 = tag, w1 = pay_ty, w2 = has_pay
    cmp x0, #0
    b.lt .Lcp_not_variant
    mov w26, w0                 // tag
    mov w28, w2                 // has_pay
    mov w0, w1
    mov w1, w20
    bl .Lpropagate_const
    mov w27, w0                 // pay_ty

    // Emit tag check: load val_slot -> x0, ldr x0, [x0, #0], cmp x0, #tag, b.ne fail
    ldr w9, [x23]               // fail_n
    cmp w9, #16
    b.hs .Lcp_err
    mov w0, w21
    mov w1, w20
    bl .Lemit_load_local
    EMIT 0xF9400000             // ldr x0, [x0, #0]
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    orr w0, w0, w26, lsl #10    // cmp x0, #tag
    bl .Lemit
    ldr w9, [x23]
    bl .Lcur_word
    str x0, [x22, x9, lsl #3]
    add w9, w9, #1
    str w9, [x23]
    EMIT 0x54000001             // b.ne #0

    cbz w28, .Lcp_unit
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lcp_err
    // Allocate anonymous pay_slot for inner payload and load [ptr + 8] into it
    mov x0, #0
    mov w1, w27
    bl .Ladd_local
    mov w28, w0                 // pay_slot
    mov w0, w21
    mov w1, w20
    bl .Lemit_load_local
    cmp w27, #TY_FLOAT
    b.eq 1f
    EMIT 0xF9400400             // ldr x0, [x0, #8]
    b 2f
1:
    EMIT 0xFD400400             // ldr d0, [x0, #8]
2:
    mov w0, w28
    mov w1, w27
    bl .Lemit_store_local

    mov w0, w27
    mov w1, w28
    mov x2, x22
    mov x3, x23
    add w4, w24, #1
    bl .Lcompile_pattern
    cbnz w0, .Lcp_err
    mov w25, w1                 // sub_kind
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcp_err
    cmp w25, #1
    mov w9, #0
    mov w10, #2
    csel w1, w9, w10, eq        // full-variant iff sub-pattern is irrefutable
    mov w0, #0
    mov w2, w26
    b .Lcp_ret

.Lcp_unit:
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lcp_err
    mov w0, #0
    mov w1, #0
    mov w2, w26
    b .Lcp_ret

.Lcp_not_variant:
    // At depth > 0 without qualifier or '(', an unknown ident binds as variable
    cbz w24, .Lcp_err
    cbnz w28, .Lcp_err
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lcp_err

.Lcp_bind_val:
    ldr w9, [sp, #88]
    cbnz w9, 1f
    mov w0, w20
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w20, w0
1:
    mov x0, x25
    mov w1, w20
    bl .Ladd_local
    mov w26, w0                 // bind_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x26, #5
    add x1, x1, x2
    ldr w9, [sp, #88]
    ldr w10, [x19, #COMP_REGION_DEPTH]
    orr w9, w9, w10, lsl #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w21
    mov w1, w20
    bl .Lemit_load_local
    mov w0, w26
    mov w1, w20
    bl .Lemit_store_local
    mov w0, #0
    mov w1, #1
    mov w2, #-1
    b .Lcp_ret

.Lcp_dyn_is:
    bl .Ladvance                // consume 'is'
    // Verify expected_ty (minus TY_CONST) is a `dyn Trait`
    bic w9, w20, #TY_CONST
    tbnz w9, #15, .Lcp_err
    tbnz w9, #14, .Lcp_err
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcp_err
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Lcp_err
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DYN_OFF]
    cbz w14, .Lcp_err
    sub w25, w14, #1            // trait_id

    // Parse concrete target struct type
    bl .Lparse_type
    mov w26, w0                 // dst_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcp_err
    bic w9, w26, #TY_CONST
    tbnz w9, #15, .Lcp_err
    tbnz w9, #14, .Lcp_err
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcp_err
    sub w27, w9, #TY_STRUCT_BASE // concrete_sid
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x27, x11
    b.hs .Lcp_err
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x27, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DYN_OFF]
    cbnz w14, .Lcp_err

    // Ensure concrete struct implements trait_id and get vtable Spec
    mov w0, w25
    mov w1, w27
    bl .Lget_or_emit_vtable     // x0 = vt_spec_idx or -1
    cmp x0, #0
    b.lt .Lcp_err
    mov x25, x0                 // vt_spec_idx

    ldr w9, [x23]               // fail_n
    cmp w9, #16
    b.hs .Lcp_err

    mov w0, w21                 // val_slot
    mov w1, w20                 // expected_ty
    bl .Lemit_load_local        // x0 = dyn fat ptr
    EMIT 0xF9400402             // ldr x2, [x0, #8]
    bl .Lcur_word
    mov x1, x25
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    EMIT 0x10000001             // adr x1, 0
    EMIT 0xEB01005F             // cmp x2, x1
    ldr w9, [x23]
    bl .Lcur_word
    str x0, [x22, x9, lsl #3]
    add w9, w9, #1
    str w9, [x23]
    EMIT 0x54000001             // b.ne #0

    // Optional binding identifier after type: `is Type var` or `is Type _`
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    mov x25, x0                 // bind_tok
    bl .Ladvance
    mov x0, x25
    bl .Lis_wildcard_tok
    cbnz w0, 1f

    EMIT 0xF9400000             // ldr x0, [x0, #0]
    mov w0, w26
    mov w1, w20
    bl .Lpropagate_const
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w27, w0                 // bind_ty
    mov x0, x25
    mov w1, w27
    bl .Ladd_local
    mov w28, w0                 // bind_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x28, #5
    add x1, x1, x2
    ldr w10, [x19, #COMP_REGION_DEPTH]
    lsl w9, w10, #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w28
    mov w1, w27
    bl .Lemit_store_local
1:
    mov w0, #0
    mov w1, #2                  // refutable pattern
    mov w2, #-1
    b .Lcp_ret

.Lcp_err:
    mov w0, #-1
    mov w1, #0
    mov w2, #-1
.Lcp_ret:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Match expression / statement: match expr { Variant => body, ... }
// w0 = is_expr (1 = expression, 0 = statement) -> returns w0 = result ty
// w0 = is_expr. Each arm runs on some paths only (.Lparse_guarded).
.Lparse_match:
    adr x9, .Lmatch_arms
    b .Lparse_guarded
.Lmatch_arms:
    stp x29, x30, [sp, #-512]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
    str w0, [sp, #96]           // is_expr
    str wzr, [sp, #100]         // seen_mask
    str wzr, [sp, #104]         // has_wildcard
    mov w9, #-1
    str w9, [sp, #116]          // result_ty = -1
    str wzr, [sp, #120]         // narms = 0

    ldr x9, [x19, #COMP_EXPECTED_TY]
    str x9, [sp, #488]          // save orig COMP_EXPECTED_TY (frame size 512 -> #496 wait use #488!)
    str xzr, [x19, #COMP_EXPECTED_TY]
    bl .Ladvance                // consume 'match'
    bl .Lparse_expr
    mov w20, w0                 // scrut_ty
    ldr x9, [sp, #488]
    str x9, [x19, #COMP_EXPECTED_TY]
    tbz w20, #14, 1f
    bl .Lemit_auto_await
    mov w20, w0
1:
    tbnz w20, #15, .Lm_reject
    bic w9, w20, #TY_CONST
    cbz w9, .Lm_int_setup
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lm_reject
    sub w21, w9, #TY_STRUCT_BASE
    str w21, [sp, #108]         // enum_sid
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_ENUM_OFF]
    ldr w10, [x22, #SDEF_IS_DYN_OFF]
    orr w9, w9, w10
    cbz w9, .Lm_reject

    ldr x9, [x19, #COMP_SCOPE_N]
    str x9, [sp, #128]          // pre_scope_n
    mov x0, #0                  // anonymous temp slot
    mov w1, w20
    bl .Ladd_local
    str w0, [sp, #112]          // scrut_slot
    ldr x9, [x19, #COMP_SCOPE_N]
    str x9, [sp, #136]          // base_scope_n
    mov w1, w20
    bl .Lemit_store_local

    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lm_err_restore
    bl .Lsave_moved_mask
    str x0, [sp, #496]
    str x0, [sp, #504]

.Lm_arm_loop:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lm_arms_end
    cbz w0, .Lm_reject_restore
    ldr w9, [sp, #104]
    cbnz w9, .Lm_reject_restore // unreachable arm after '_'
    ldr w9, [sp, #120]
    cmp w9, #26
    b.hs .Lm_reject_restore
    ldr x0, [sp, #496]
    bl .Lrestore_moved_mask

    str wzr, [sp, #144]         // arm_fail_n = 0
    mov w0, w20
    ldr w1, [sp, #112]
    add x2, sp, #360            // arm_fail_patches[16] at [360..487]
    add x3, sp, #144            // &arm_fail_n
    mov w4, #0                  // depth = 0
    bl .Lcompile_pattern        // w0 = err, w1 = kind, w2 = top_tag
    cbnz w0, .Lm_reject_restore

    cmp w1, #1
    b.ne .Lm_chk_tag
    mov w9, #1
    str w9, [sp, #104]          // has_wildcard = 1
    b .Lm_after_pat
.Lm_chk_tag:
    cmp w2, #0
    b.lt .Lm_after_pat          // open/dyn pattern has no enum tag bit
    ldr w9, [sp, #100]
    mov w10, #1
    lsl w10, w10, w2
    tst w9, w10
    b.ne .Lm_reject_restore     // top-level variant already fully covered
    cbnz w1, .Lm_after_pat      // nested-refutable (kind=2): don't mark full coverage
    orr w9, w9, w10
    str w9, [sp, #100]

.Lm_after_pat:
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    cbnz w0, .Lm_err_restore
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 5f
    bl .Lparse_block
    b 6f
5:
    bl .Lparse_expr
6:
    mov w24, w0                 // arm_ty
    ldr x0, [sp, #136]
    bl .Lretire_match_locals    // hide arm locals without shrinking COMP_SCOPE_N
    ldr x0, [x19, #COMP_BLOCK_PRE]
    bl .Lundeclare_outside      // the next arm has none of this one's
    bl .Lsave_moved_mask
    ldr x9, [sp, #504]
    orr x9, x9, x0
    str x9, [sp, #504]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lm_err_restore

    ldr w10, [sp, #116]
    cmp w10, #-1
    b.ne 61f
    str w24, [sp, #116]
    ldr x9, [sp, #488]
    cbnz x9, 7f
    uxtw x9, w24
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
    b 7f
61:
    cmp w24, w10
    b.eq 7f
    orr w9, w24, #TY_CONST
    orr w11, w10, #TY_CONST
    cmp w9, w11
    b.ne 62f
    str w9, [sp, #116]
    b 7f
62:
    ldr w9, [sp, #96]           // is_expr
    cbnz w9, .Lm_reject_restore
    mov w10, #TY_INT
    str w10, [sp, #116]
7:
    // Emit jump to match end
    ldr w25, [sp, #120]
    add x26, sp, #152
    bl .Lcur_word
    str x0, [x26, x25, lsl #3]
    add w25, w25, #1
    str w25, [sp, #120]
    EMIT 0x14000000             // b end

    // Patch all arm fail branches to next arm start
    bl .Lcur_word
    mov x25, x0
    ldr w26, [sp, #144]
    add x27, sp, #360
    mov w24, #0
8:
    cmp w24, w26
    b.hs 81f
    ldr x0, [x27, x24, lsl #3]
    mov x1, x25
    mov w2, #1                  // imm19
    bl .Lpatch_word
    add w24, w24, #1
    b 8b
81:
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lm_arm_loop

.Lm_arms_end:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lm_err_restore

    // Exhaustiveness check
    ldr w9, [sp, #104]          // has_wildcard
    cbnz w9, 9f
    ldr w9, [x22, #SDEF_IS_DYN_OFF]
    cbnz w9, .Lm_reject_restore // dyn Trait match requires `_` fallback arm
    ldr w10, [x22, #SDEF_NFIELDS_OFF]
    mov x11, #1
    lsl x11, x11, x10
    sub x11, x11, #1
    ldr w12, [sp, #100]
    uxtw x12, w12
    cmp x12, x11
    b.ne .Lm_reject_restore
9:
    // Patch all arm end jumps to current code offset
    bl .Lcur_word
    mov x25, x0
    ldr w26, [sp, #120]
    add x27, sp, #152
    mov w24, #0
10:
    cmp w24, w26
    b.hs 11f
    ldr x0, [x27, x24, lsl #3]
    mov x1, x25
    mov w2, #0
    bl .Lpatch_word
    add w24, w24, #1
    b 10b
11:
    ldr x0, [sp, #504]
    bl .Lrestore_moved_mask
    ldr x9, [sp, #488]
    str x9, [x19, #COMP_EXPECTED_TY]
    ldr x0, [sp, #128]
    bl .Lretire_match_locals
    ldr w0, [sp, #116]
    cmp w0, #-1
    b.ne .Lm_done
.Lm_ret_int:
    mov w0, #TY_INT
    b .Lm_done

.Lm_reject_restore:
    ldr x9, [sp, #488]
    str x9, [x19, #COMP_EXPECTED_TY]
    ldr x0, [sp, #128]
    bl .Lretire_match_locals
.Lm_reject:
    mov x0, #-1
    RUSH_REJECT
.Lm_err_restore:
    ldr x9, [sp, #488]
    str x9, [x19, #COMP_EXPECTED_TY]
    ldr x0, [sp, #128]
    bl .Lretire_match_locals
    mov w0, #TY_INT
.Lm_done:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp]
    add sp, sp, #512
    ret

// Integer & range match arms sharing .Lparse_match frame
.Lm_int_setup:
    ldr x9, [x19, #COMP_SCOPE_N]
    str x9, [sp, #128]          // pre_scope_n
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    str w0, [sp, #112]          // scrut_slot
    ldr x9, [x19, #COMP_SCOPE_N]
    str x9, [sp, #136]          // base_scope_n
    mov w1, #TY_INT
    bl .Lemit_store_local

    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lm_err_restore
    bl .Lsave_moved_mask
    str x0, [sp, #496]
    str x0, [sp, #504]

.Lm_int_arm_loop:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lm_int_arms_end
    cbz w0, .Lm_reject_restore
    ldr w9, [sp, #104]          // has_wildcard
    cbnz w9, .Lm_reject_restore
    ldr w9, [sp, #120]          // narms
    cmp w9, #26
    b.hs .Lm_reject_restore
    ldr x0, [sp, #496]
    bl .Lrestore_moved_mask

    str wzr, [sp, #144]         // n_hits = 0
    mov x24, #0                 // bind_tok = 0 (0 = none)

.Lm_int_pat_next:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.eq .Lm_ip_ident
    cmp w0, #TOK_DOTDOT
    b.eq .Lm_ip_open_start
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lm_ip_open_start
    bl .Lmi_parse_signed_int
    cbz w1, .Lm_reject_restore
    mov x21, x0                 // lo
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lm_ip_range_after_lo
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lm_ip_range_after_lo
    // Exact integer literal pattern: scrut == lo
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, #1
    mov x1, x21
    bl .Lemit_mov64
    EMIT 0xEB01001F             // cmp x0, x1
    movz w22, #0x5400, lsl #16  // b.eq
    b .Lm_ip_emit_hit_imm19

.Lm_ip_ident:
    bl .Lcur_tok
    mov x21, x0
    ldr w9, [x21, #TOK_LEN_OFF]
    cmp w9, #1
    b.ne 1f
    ldr x10, [x21, #TOK_PTR_OFF]
    ldrb w11, [x10]
    cmp w11, #'_'
    b.ne 1f
    bl .Ladvance                // consume '_'
    b 2f
1:
    ldr w9, [sp, #144]
    cbnz w9, .Lm_reject_restore // binding pattern cannot follow '|'
    bl .Lpeek_next_kind
    cmp w0, #TOK_FAT_ARROW
    b.ne .Lm_reject_restore
    mov x24, x21                // bind_tok
    bl .Ladvance                // consume ident
2:
    mov w9, #1
    str w9, [sp, #104]          // has_wildcard = 1
    ldr w9, [sp, #144]
    cmp w9, #16
    b.hs .Lm_reject_restore
    bl .Lcur_word
    lsl x10, x0, #1             // is_imm19 = 0 (unconditional b)
    add x11, sp, #360
    str x10, [x11, x9, lsl #3]
    add w9, w9, #1
    str w9, [sp, #144]
    EMIT 0x14000000             // b body
    b .Lm_int_pat_after_alt

.Lm_ip_open_start:
    cmp w0, #TOK_DOTDOT_EQ
    cset w22, eq                // 1 = ..=, 0 = ..
    bl .Ladvance                // consume '..' or '..='
    bl .Lmi_parse_signed_int
    cbz w1, .Lm_reject_restore
    mov x21, x0                 // hi
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, #1
    mov x1, x21
    bl .Lemit_mov64
    EMIT 0xEB01001F             // cmp x0, x1
    movz w0, #0x5400, lsl #16
    movk w0, #0x000B            // b.lt
    movz w1, #0x5400, lsl #16
    movk w1, #0x000D            // b.le
    cmp w22, #0
    csel w22, w1, w0, ne
    b .Lm_ip_emit_hit_imm19

.Lm_ip_range_after_lo:
    cmp w0, #TOK_DOTDOT_EQ
    cset w22, eq                // 1 = ..=, 0 = ..
    bl .Ladvance                // consume '..' or '..='
    bl .Lpeek_kind
    cmp w0, #TOK_FAT_ARROW
    b.eq 1f
    cmp w0, #TOK_PIPE
    b.ne 2f
1:
    cbnz w22, .Lm_reject_restore // reject open-ended lo..=
    // Open-ended lo..
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, #1
    mov x1, x21
    bl .Lemit_mov64
    EMIT 0xEB01001F             // cmp x0, x1
    movz w22, #0x5400, lsl #16
    movk w22, #0x000A           // b.ge
    b .Lm_ip_emit_hit_imm19
2:
    bl .Lmi_parse_signed_int
    cbz w1, .Lm_reject_restore
    mov x23, x0                 // hi
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, #1
    mov x1, x21
    bl .Lemit_mov64
    EMIT 0xEB01001F             // cmp x0, x1 (lo)
    bl .Lcur_word
    mov x25, x0                 // next_alt_patch (if scrut < lo)
    EMIT 0x5400000B             // b.lt next_alt
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, #1
    mov x1, x23
    bl .Lemit_mov64
    EMIT 0xEB01001F             // cmp x0, x1 (hi)
    movz w0, #0x5400, lsl #16
    movk w0, #0x000B            // b.lt
    movz w1, #0x5400, lsl #16
    movk w1, #0x000D            // b.le
    cmp w22, #0
    csel w22, w1, w0, ne
    ldr w9, [sp, #144]
    cmp w9, #16
    b.hs .Lm_reject_restore
    bl .Lcur_word
    lsl x10, x0, #1
    orr x10, x10, #1            // is_imm19 = 1
    add x11, sp, #360
    str x10, [x11, x9, lsl #3]
    add w9, w9, #1
    str w9, [sp, #144]
    mov w0, w22
    bl .Lemit
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1
    bl .Lpatch_word
    b .Lm_int_pat_after_alt

.Lm_ip_emit_hit_imm19:
    ldr w9, [sp, #144]
    cmp w9, #16
    b.hs .Lm_reject_restore
    bl .Lcur_word
    lsl x10, x0, #1
    orr x10, x10, #1            // is_imm19 = 1
    add x11, sp, #360
    str x10, [x11, x9, lsl #3]
    add w9, w9, #1
    str w9, [sp, #144]
    mov w0, w22
    bl .Lemit

.Lm_int_pat_after_alt:
    mov w0, #TOK_PIPE
    bl .Lmatch
    cbz w0, .Lm_int_pat_done
    ldr w9, [sp, #104]
    cbnz w9, .Lm_reject_restore // nothing allowed after '_' or binding '|'
    b .Lm_int_pat_next

.Lm_int_pat_done:
    bl .Lcur_word
    mov x25, x0                 // miss_patch (b next_arm)
    EMIT 0x14000000

    // Patch all hit branches to body start
    bl .Lcur_word
    mov x21, x0                 // body_start
    ldr w22, [sp, #144]
    add x23, sp, #360
    mov w26, #0
1:
    cmp w26, w22
    b.hs 2f
    ldr x10, [x23, x26, lsl #3]
    lsr x0, x10, #1
    and w2, w10, #1
    mov x1, x21
    bl .Lpatch_word
    add w26, w26, #1
    b 1b
2:
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    cbnz w0, .Lm_err_restore

    cbz x24, 3f
    mov x0, x24
    mov w1, #TY_INT
    bl .Ladd_local
    mov w26, w0
    ldr w0, [sp, #112]
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local
3:
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 4f
    bl .Lparse_block
    b 5f
4:
    bl .Lparse_expr
5:
    bl .Lemit_auto_await
    mov w24, w0                 // arm_ty
    ldr x0, [sp, #136]
    bl .Lretire_match_locals
    ldr x0, [x19, #COMP_BLOCK_PRE]
    bl .Lundeclare_outside
    bl .Lsave_moved_mask
    ldr x9, [sp, #504]
    orr x9, x9, x0
    str x9, [sp, #504]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lm_err_restore

    ldr w10, [sp, #116]
    cmp w10, #-1
    b.ne 61f
    str w24, [sp, #116]
    ldr x9, [sp, #488]
    cbnz x9, 7f
    uxtw x9, w24
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
    b 7f
61:
    cmp w24, w10
    b.eq 7f
    orr w9, w24, #TY_CONST
    orr w11, w10, #TY_CONST
    cmp w9, w11
    b.ne 62f
    str w9, [sp, #116]
    b 7f
62:
    ldr w9, [sp, #96]           // is_expr
    cbnz w9, .Lm_reject_restore
    mov w10, #TY_INT
    str w10, [sp, #116]
7:
    // Emit jump to match end
    ldr w26, [sp, #120]
    add x27, sp, #152
    bl .Lcur_word
    str x0, [x27, x26, lsl #3]
    add w26, w26, #1
    str w26, [sp, #120]
    EMIT 0x14000000

    // Patch miss_patch to next arm start
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #0
    bl .Lpatch_word

    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lm_int_arm_loop

.Lm_int_arms_end:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lm_err_restore
    ldr w9, [sp, #104]
    cbnz w9, 9b
    ldr w10, [sp, #116]
    cmp w10, #TY_FLOAT
    b.eq 1f
    movz w0, #0xD280, lsl #16   // mov x0, #0
    b 2f
1:
    movz w0, #0x9E67, lsl #16
    movk w0, #0x03E0            // fmov d0, xzr
2:
    bl .Lemit
    b 9b

// Parse optional '-' + TOK_INT -> x0 = signed value, w1 = 1 on ok / 0 on fail
.Lmi_parse_signed_int:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, #0                 // neg flag
    bl .Lpeek_kind
    cmp w0, #TOK_MINUS
    b.ne 1f
    mov w20, #1
    bl .Ladvance
    bl .Lpeek_kind
1:
    cmp w0, #TOK_INT
    b.ne 9f
    bl .Lcur_tok
    ldr x0, [x0, #TOK_VAL_OFF]
    cbz w20, 2f
    neg x0, x0
2:
    stp x0, xzr, [sp, #-16]!
    bl .Ladvance
    ldp x0, xzr, [sp], #16
    mov w1, #1
    b 10f
9:
    mov x0, #0
    mov w1, #0
10:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// if let Pattern = expr { ... } [else ...] (w0 = is_expr) -> returns w0 = result ty
// w0 = is_expr. The pattern may fail (.Lparse_guarded).
.Lparse_if_let:
    adr x9, .Lif_let_arms
    b .Lparse_guarded
.Lif_let_arms:
    stp x29, x30, [sp, #-240]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #232]
    str w0, [sp, #64]           // is_expr
    str wzr, [sp, #68]          // fail_n = 0
    ldr x9, [x19, #COMP_EXPECTED_TY]
    str x9, [sp, #208]          // orig_expected_ty

    bl .Ladvance                // consume 'let'
    ldr x20, [x19, #COMP_POS]   // pat_start
    mov w21, #0                 // paren_depth
1:
    bl .Lpeek_kind
    cbz w0, .Lil_reject
    cmp w0, #TOK_LBRACE
    b.eq .Lil_reject
    cmp w0, #TOK_SEMI
    b.eq .Lil_reject
    cmp w0, #TOK_LPAREN
    b.ne 2f
    add w21, w21, #1
    b 4f
2:
    cmp w0, #TOK_RPAREN
    b.ne 3f
    cbz w21, .Lil_reject
    sub w21, w21, #1
    b 4f
3:
    cmp w0, #TOK_EQ
    b.eq 5f
4:
    bl .Ladvance
    b 1b
5:
    cbnz w21, .Lil_reject
    bl .Ladvance                // consume '='

    str xzr, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    mov w21, w0                 // scrut_ty
    ldr x9, [sp, #208]
    str x9, [x19, #COMP_EXPECTED_TY]
    tbz w21, #14, 6f
    bl .Lemit_auto_await
    mov w21, w0
6:
    tbnz w21, #15, .Lil_reject
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lil_reject
    sub w9, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    ldr w10, [x2, #SDEF_IS_DYN_OFF]
    orr w9, w9, w10
    cbz w9, .Lil_reject

    ldr x22, [x19, #COMP_POS]   // after_expr
    ldr x23, [x19, #COMP_SCOPE_N] // pre_scope_n
    mov x0, #0
    mov w1, w21
    bl .Ladd_local
    mov w24, w0                 // scrut_slot
    ldr x25, [x19, #COMP_SCOPE_N] // base_scope_n
    mov w1, w21
    bl .Lemit_store_local

    str x20, [x19, #COMP_POS]
    mov w0, w21
    mov w1, w24
    add x2, sp, #80             // fail_patches[16] at [80..207]
    add x3, sp, #68             // &fail_n
    mov w4, #0
    bl .Lcompile_pattern
    cbnz w0, .Lil_reject_rest
    bl .Lpeek_kind
    cmp w0, #TOK_EQ
    b.ne .Lil_reject_rest
    str x22, [x19, #COMP_POS]
    bl .Lsave_moved_mask
    str x0, [sp, #216]
    bl .Lparse_block
    mov w20, w0                 // then_ty
    mov x0, x25
    bl .Lretire_match_locals
    ldr x0, [x19, #COMP_BLOCK_PRE]
    bl .Lundeclare_outside      // the else-arm has no bindings
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lil_err_rest

    mov w0, #TOK_KW_ELSE
    bl .Lmatch
    cbz w0, .Lil_no_else
    bl .Lsave_moved_mask
    str x0, [sp, #224]
    ldr x0, [sp, #216]
    bl .Lrestore_moved_mask

    ldr x9, [sp, #208]
    cbnz x9, 70f
    uxtw x9, w20
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
70:
    bl .Lcur_word
    mov x21, x0                 // patch_end
    EMIT 0x14000000             // b end

    bl .Lcur_word
    mov x22, x0
    ldr w24, [sp, #68]
    add x25, sp, #80
    mov w26, #0
7:
    cmp w26, w24
    b.hs 71f
    ldr x0, [x25, x26, lsl #3]
    mov x1, x22
    mov w2, #1
    bl .Lpatch_word
    add w26, w26, #1
    b 7b
71:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_IF
    b.ne 8f
    ldr w0, [sp, #64]
    bl .Lparse_if
    b 9f
8:
    bl .Lparse_block
9:
    cmp w0, w20
    b.eq 91f
    orr w9, w0, #TY_CONST
    orr w10, w20, #TY_CONST
    cmp w9, w10
    b.ne 90f
    mov w20, w9
    b 91f
90:
    ldr w9, [sp, #64]
    cbnz w9, .Lil_reject_rest
    mov w20, #TY_INT
91:
    ldr x0, [sp, #224]
    bl .Lmerge_moved_mask
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #0
    bl .Lpatch_word
    b .Lil_ok

.Lil_no_else:
    ldr w9, [sp, #64]
    cbz w9, 92f
    cbnz w20, .Lil_reject_rest
92:
    mov w20, #TY_INT
    bl .Lcur_word
    mov x22, x0
    ldr w24, [sp, #68]
    add x25, sp, #80
    mov w26, #0
93:
    cmp w26, w24
    b.hs .Lil_ok
    ldr x0, [x25, x26, lsl #3]
    mov x1, x22
    mov w2, #1
    bl .Lpatch_word
    add w26, w26, #1
    b 93b

.Lil_ok:
    ldr x9, [sp, #208]
    str x9, [x19, #COMP_EXPECTED_TY]
    mov x0, x23
    bl .Lretire_match_locals
    mov w0, w20
    b .Lil_done

.Lil_reject_rest:
    ldr x9, [sp, #208]
    str x9, [x19, #COMP_EXPECTED_TY]
    mov x0, x23
    bl .Lretire_match_locals
.Lil_reject:
    mov x0, #-1
    RUSH_REJECT
.Lil_err_rest:
    ldr x9, [sp, #208]
    str x9, [x19, #COMP_EXPECTED_TY]
    mov x0, x23
    bl .Lretire_match_locals
    mov w0, #TY_INT
.Lil_done:
    ldr x26, [sp, #232]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #240
    ret

// Can a failure of the enum type w0 stand for one of type w1? The types are
// the same, or instances of one generic enum whose variants agree in every
// payload but that of the success, variant w2. -> w0 = 1 if so
.Lsame_failure:
    eor w9, w0, w1
    tst w9, #~TY_CONST
    b.eq 8f
    bic w9, w0, #TY_CONST
    bic w10, w1, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    ccmp w10, #TY_STRUCT_BASE, #0, hs
    b.lo 9f
    cmp w10, #(TY_STRUCT_BASE + MAX_STRUCTS)
    b.hs 9f
    sub w9, w9, #TY_STRUCT_BASE
    sub w10, w10, #TY_STRUCT_BASE
    add x11, x19, #COMP_STRUCTS_OFF
    add x9, x11, x9, lsl #11
    add x10, x11, x10, lsl #11
    ldr w11, [x9, #SDEF_GEN_ID_OFF]
    ldr w12, [x10, #SDEF_GEN_ID_OFF]
    cbz w11, 9f
    cmp w11, w12
    b.ne 9f
    ldr w11, [x9, #SDEF_NFIELDS_OFF]
    add x9, x9, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)
    add x10, x10, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)
    mov w12, #0
1:
    cmp w12, w11
    b.hs 8f
    ldr w13, [x9], #32
    ldr w14, [x10], #32
    cmp w12, w2
    add w12, w12, #1
    b.eq 1b
    cmp w13, w14
    b.eq 1b
9:
    mov w0, #0
    ret
8:
    mov w0, #1
    ret

// =========================================================================
// Postfix Try Operator (`expr?` and `expr | ?`):
// Unwraps Ok(v) / Some(v) from a DU enum; otherwise early-returns the DU
// value (Err(e) / None) from the enclosing function.
// Input:  w0 = expr_ty (must be DU enum with Ok or Some variant, inside fn)
// Output: w0 = unwrapped payload type
// =========================================================================
.Lemit_try_op:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    mov w20, w0                 // full enum_ty
    // Must be inside a function
    ldr x9, [x19, #COMP_IS_FN]
    cbz x9, .Ltry_err
    // Must be a DU enum (strip TY_CONST bit 13)
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lo .Ltry_err
    sub w9, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x21, x2, x3             // StructDef*
    ldr w9, [x21, #SDEF_IS_ENUM_OFF]
    cbz w9, .Ltry_err

    // Find "Ok" or "Some" variant on StructDef*
    ldr w22, [x21, #SDEF_NFIELDS_OFF]
    add x23, x21, #SDEF_FIELDS_OFF
    mov w24, #0                 // i
.Ltry_find_v:
    cmp w24, w22
    b.hs .Ltry_err
    lsl x3, x24, #5
    add x25, x23, x3            // StructField*
    ldr w9, [x25, #SFLD_LEN_OFF]
    ldr x10, [x25, #SFLD_PTR_OFF]
    cmp w9, #2
    b.ne 1f
    ldrb w11, [x10, #0]
    cmp w11, #'O'
    b.ne 1f
    ldrb w11, [x10, #1]
    cmp w11, #'k'
    b.eq .Ltry_found
1:
    cmp w9, #4
    b.ne 2f
    ldrb w11, [x10, #0]
    cmp w11, #'S'
    b.ne 2f
    ldrb w11, [x10, #1]
    cmp w11, #'o'
    b.ne 2f
    ldrb w11, [x10, #2]
    cmp w11, #'m'
    b.ne 2f
    ldrb w11, [x10, #3]
    cmp w11, #'e'
    b.eq .Ltry_found
2:
    add w24, w24, #1
    b .Ltry_find_v

.Ltry_found:
    // x25 = matching StructField* (Ok or Some)
    ldr w22, [x25, #SFLD_IDX_OFF] // ok_tag
    ldr w23, [x25, #SFLD_TY_OFF] // ok_payload_ty

    // The body returns this value unchanged when it is a failure
    ldr x1, [x19, #COMP_DECL_RET]
    sub w1, w1, #1
    ldr x9, [x19, #COMP_DECL_RET]
    cbnz x9, 2f
    ldr w1, [x19, #COMP_FN_RET_TY]
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    cbnz x9, 2f
    str x20, [x19, #COMP_FN_RET_TY]
    b 3f
2:
    mov w0, w20
    mov w2, w24
    bl .Lsame_failure
    cbz w0, .Ltry_err
3:
    // Emit: ldr x9, [x0, #0] (0xF9400009)
    movz w0, #0x0009
    movk w0, #0xF940, lsl #16
    bl .Lemit
    // Emit: cmp x9, #ok_tag (0xF100013F | (ok_tag << 10))
    movz w0, #0x013F
    movk w0, #0xF100, lsl #16
    orr w0, w0, w22, lsl #10
    bl .Lemit
    // Emit placeholder: b.eq <ok_label> (0x54000000)
    bl .Lcur_word
    mov x24, x0                 // beq_word_idx
    EMIT 0x54000000

    // Early-return path (x0 already holds Err/None DU ptr):
    // Leave open regions / scopes if any
    ldr w0, [x19, #COMP_REGION_DEPTH]
    cbz w0, 4f
    bl .Lemit_leave_regions
4:
    ldr w0, [x19, #COMP_SCOPE_DEPTH]
    cbz w0, 5f
    bl .Lemit_leave_scopes
5:
    // Emit: b <fn_epilogue> and record in COMP_FN_RET_PATCH_PTR
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    bl .Lcur_word
    str x0, [x2, x3, lsl #3]
    add x3, x3, #1
    str x3, [x19, #COMP_FN_RET_NPATCH]
    EMIT 0x14000000

    // Patch b.eq target to here (.Lok)
    bl .Lcur_word
    sub x1, x0, x24             // delta words
    and w1, w1, #0x7FFFF
    movz w0, #0x5400, lsl #16
    orr w0, w0, w1, lsl #5
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

    // .Lok: ldr x0, [x0, #8] (0xF9400400)
    movz w0, #0x0400
    movk w0, #0xF940, lsl #16
    bl .Lemit
    cmp w23, #TY_FLOAT
    b.ne 6f
    // fmov d0, x0 (0x9E670000)
    EMIT 0x9E670000
6:
    mov w0, w23                 // return unwrapped payload type
    b .Ltry_ret

.Ltry_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
.Ltry_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
