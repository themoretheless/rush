// Anonymous Structural Records ({ name: "Alex", age: 25 }, { name: str, age: int })
// and Record Destructuring (`let { name, age } = r`, `let { name: n } = r`).
// Reuses StructDef with SDEF_IS_RECORD_OFF = 1 and structural interning (.Lintern_record).

// Find or create record StructDef for SFLD[nfields] at x0, w1 = nfields (1..8) -> x0 = sid (or -1)
.Lintern_record:
    cmp w1, #1
    b.lo .Lir_bad
    cmp w1, #8
    b.hi .Lir_bad
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]
    mov x20, x0                 // fields SFLD[8]
    mov w21, w1                 // nfields

    ldr x22, [x19, #COMP_NSTRUCTS]
    mov x23, #0                 // sid
1:
    cmp x23, x22
    b.hs .Lir_create
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3             // StructDef*
    ldr w9, [x24, #SDEF_IS_RECORD_OFF]
    cbz w9, 2f
    ldr w9, [x24, #SDEF_NFIELDS_OFF]
    cmp w9, w21
    b.ne 2f
    mov w25, #0                 // i
3:
    cmp w25, w21
    b.hs .Lir_found
    lsl x6, x25, #5
    add x7, x24, #SDEF_FIELDS_OFF
    add x7, x7, x6              // cand SFLD*
    add x8, x20, x6             // target SFLD*
    ldr w9, [x7, #SFLD_TY_OFF]
    ldr w10, [x8, #SFLD_TY_OFF]
    cmp w9, w10
    b.ne 2f
    ldr x9, [x7, #SFLD_HASH_OFF]
    ldr x10, [x8, #SFLD_HASH_OFF]
    cmp x9, x10
    b.ne 2f
    ldr w9, [x7, #SFLD_LEN_OFF]
    ldr w10, [x8, #SFLD_LEN_OFF]
    cmp w9, w10
    b.ne 2f
    stp x7, x8, [sp, #-16]!
    ldr x0, [x7, #SFLD_PTR_OFF]
    ldr x1, [x8, #SFLD_PTR_OFF]
    uxtw x2, w9
    bl _memcmp
    ldp x7, x8, [sp], #16
    cbnz w0, 2f
    add w25, w25, #1
    b 3b
2:
    add x23, x23, #1
    b 1b

.Lir_found:
    mov x0, x23
    b .Lir_done

.Lir_create:
    cmp x22, #MAX_STRUCTS
    b.hs .Lir_fail
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x22, #11
    add x24, x2, x3
    str xzr, [x24, #SDEF_HASH_OFF]
    str xzr, [x24, #SDEF_PTR_OFF]
    str wzr, [x24, #SDEF_LEN_OFF]
    str wzr, [x24, #SDEF_GEN_ID_OFF]
    str wzr, [x24, #SDEF_IS_ENUM_OFF]
    str wzr, [x24, #SDEF_VPAY_MASK_OFF]
    str wzr, [x24, #SDEF_IS_TUPLE_OFF]
    mov w9, #1
    str w9, [x24, #SDEF_IS_RECORD_OFF]
    str wzr, [x24, #SDEF_IS_CONST_OFF]
    str wzr, [x24, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x24, #SDEF_IS_DYN_OFF]
    str wzr, [x24, #SDEF_IS_DELEGATE_OFF]
    str w21, [x24, #SDEF_NFIELDS_OFF]
    add x4, x24, #SDEF_FIELDS_OFF
    mov w5, #0
4:
    cmp w5, w21
    b.hs 5f
    lsl x6, x5, #5
    add x7, x4, x6
    add x8, x20, x6
    ldp x9, x10, [x8, #0]
    stp x9, x10, [x7, #0]
    ldp x9, x10, [x8, #16]
    stp x9, x10, [x7, #16]
    str w5, [x7, #SFLD_IDX_OFF]
    str wzr, [x7, #SFLD_PRIV_OFF]
    add w5, w5, #1
    b 4b
5:
    mov x0, x22
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
    b .Lir_done

.Lir_fail:
    mov x0, #-1
.Lir_done:
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Lir_bad:
    mov x0, #-1
    ret

// Record literal: entered from .Lparse_primary TOK_LBRACE when tok[+1]=IDENT, tok[+2]=COLON
.Lp_record_lit:
    bl .Ladvance                // consume '{'
    sub sp, sp, #272            // [0..255] = SFLD[8]
    mov w21, #0                 // nfields
.Lprl_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lprl_end
    cbz w0, .Lprl_err
    cmp w21, #8
    b.hs .Lprl_reject
    cmp w0, #TOK_IDENT
    b.ne .Lprl_reject
    bl .Lcur_tok
    mov x22, x0                 // field name tok
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lexpect
    cbnz w0, .Lprl_err

    // Reject duplicate field names in record literal
    mov w23, #0
1:
    cmp w23, w21
    b.hs 2f
    lsl x3, x23, #5
    add x24, sp, x3
    ldr x4, [x24, #SFLD_HASH_OFF]
    ldr x5, [x22, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne 11f
    ldr w4, [x24, #SFLD_LEN_OFF]
    ldr w5, [x22, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne 11f
    ldr x0, [x24, #SFLD_PTR_OFF]
    ldr x1, [x22, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbz w0, .Lprl_reject
11:
    add w23, w23, #1
    b 1b
2:
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w23, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lprl_err

    lsl x3, x21, #5
    add x24, sp, x3
    ldr x4, [x22, #TOK_VAL_OFF]
    ldr x5, [x22, #TOK_PTR_OFF]
    ldr w6, [x22, #TOK_LEN_OFF]
    str x4, [x24, #SFLD_HASH_OFF]
    str x5, [x24, #SFLD_PTR_OFF]
    str w6, [x24, #SFLD_LEN_OFF]
    str w23, [x24, #SFLD_TY_OFF]
    str w21, [x24, #SFLD_IDX_OFF]
    str wzr, [x24, #SFLD_PRIV_OFF]
    add w21, w21, #1

    cmp w23, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    bl .Lemit
    b 4f
3:
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0            // str d0, [sp, #-16]!
    bl .Lemit
4:
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lprl_loop
    b .Lprl_end

.Lprl_end:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lprl_err
    cbz w21, .Lprl_reject
    mov x0, sp
    mov w1, w21
    bl .Lintern_record
    cmp x0, #0
    b.lt .Lprl_reject
    mov x22, x0                 // sid

    mov w0, w21
    bl .Lemit_struct_alloc      // ptr in x0
    mov w23, w21
.Lprl_store:
    cbz w23, .Lprl_done
    sub w23, w23, #1
    lsl x3, x23, #5
    add x24, sp, x3
    ldr w24, [x24, #SFLD_TY_OFF]
    cmp w24, #TY_FLOAT
    b.eq 5f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0001
    orr w0, w0, w23, lsl #10    // str x1, [x0, #(i*8)]
    bl .Lemit
    b .Lprl_store
5:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E0            // ldr d0, [sp], #16
    bl .Lemit
    movz w0, #0xFD00, lsl #16
    orr w0, w0, w23, lsl #10    // str d0, [x0, #(i*8)]
    bl .Lemit
    b .Lprl_store

.Lprl_done:
    add sp, sp, #272
    add w0, w22, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done
.Lprl_reject:
    add sp, sp, #272
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lprl_err:
    add sp, sp, #272
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

// Record / Struct destructuring: `let/mut { name, age: a } = expr` (w0 = is_mut) -> returns rhs_ty
.Lparse_let_record:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str w0, [sp, #80]           // is_mut

    ldr x20, [x19, #COMP_POS]   // pat_start
    bl .Lskip_brace_block
    mov w0, #TOK_EQ
    bl .Lexpect
    cbnz w0, .Lplr_err
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w21, w0                 // rhs_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lplr_err
    tbz w21, #14, 1f
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0
1:
    tbnz w21, #15, .Lplr_reject
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lplr_reject
    sub w25, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x25, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lplr_reject
    ldr w9, [x2, #SDEF_IS_TUPLE_OFF]
    cbnz w9, .Lplr_reject
    ldr w9, [sp, #80]
    cbnz w9, 11f
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w21, w0
11:

    ldr x22, [x19, #COMP_POS]   // after_rhs
    mov x0, #0
    mov w1, w21
    bl .Ladd_local
    mov w23, w0                 // rec_slot
    mov w1, w21
    bl .Lemit_store_local

    str x20, [x19, #COMP_POS]
    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lplr_err
.Lplr_fld:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lplr_end
    cbz w0, .Lplr_reject
    cmp w0, #TOK_IDENT
    b.ne .Lplr_reject
    bl .Lcur_tok
    mov x24, x0                 // field tok
    bl .Ladvance
    mov x26, x24                // bind tok defaults to field tok
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 2f
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lplr_reject
    bl .Lcur_tok
    mov x26, x0                 // alias tok
    bl .Ladvance
2:
    mov w0, w25                 // sid
    mov x1, x24
    bl .Lfind_struct_field      // x0 = field_idx, w1 = field_ty
    cmp x0, #0
    b.lt .Lplr_reject
    mov w24, w0                 // field_idx
    mov w0, w1
    mov w1, w21
    bl .Lpropagate_const
    mov w27, w0                 // field_ty

    mov x0, x26
    bl .Lis_wildcard_tok
    cbnz w0, 4f
    mov x0, x26
    mov w1, w27
    bl .Ladd_local
    mov w26, w0                 // bind_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x26, #5
    add x1, x1, x2
    ldr w9, [sp, #80]
    ldr w10, [x19, #COMP_REGION_DEPTH]
    orr w9, w9, w10, lsl #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w23
    mov w1, w21
    bl .Lemit_load_local
    cmp w27, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF940, lsl #16
    orr w0, w0, w24, lsl #10    // ldr x0, [x0, #(idx*8)]
    bl .Lemit
    b 31f
3:
    movz w0, #0xFD40, lsl #16
    orr w0, w0, w24, lsl #10    // ldr d0, [x0, #(idx*8)]
    bl .Lemit
31:
    mov w0, w26
    mov w1, w27
    bl .Lemit_store_local
4:
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lplr_fld

.Lplr_end:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lplr_err
    str x22, [x19, #COMP_POS]
    mov w0, w21
    b .Lplr_done

.Lplr_reject:
    mov x0, #-1
    RUSH_REJECT
.Lplr_err:
    mov w0, #TY_INT
.Lplr_done:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
