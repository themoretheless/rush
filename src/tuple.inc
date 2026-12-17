// Tuples ((a, b), (T1, T2), t.0, t.1) and tuple destructuring (let (a, b) = expr)
// Reuse StructDef with SDEF_IS_TUPLE_OFF = 1 and structural interning (.Lintern_tuple).

// Find or create tuple StructDef for u32 elem_tys[nelems] at x0, w1 = nelems (2..8) -> x0 = sid (or -1)
.Lintern_tuple:
    cmp w1, #2
    b.lo .Lit_bad
    cmp w1, #8
    b.hi .Lit_bad
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // elem_tys ptr
    mov w21, w1                 // nelems

    ldr x22, [x19, #COMP_NSTRUCTS]
    mov x23, #0                 // sid
1:
    cmp x23, x22
    b.hs .Lit_create
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3             // StructDef*
    ldr w9, [x24, #SDEF_IS_TUPLE_OFF]
    cbz w9, 2f
    ldr w9, [x24, #SDEF_NFIELDS_OFF]
    cmp w9, w21
    b.ne 2f
    add x4, x24, #SDEF_FIELDS_OFF
    mov w5, #0
3:
    cmp w5, w21
    b.hs .Lit_found
    lsl x6, x5, #5
    add x8, x4, x6
    ldr w7, [x8, #SFLD_TY_OFF]
    ldr w9, [x20, x5, lsl #2]
    cmp w7, w9
    b.ne 2f
    add w5, w5, #1
    b 3b
2:
    add x23, x23, #1
    b 1b

.Lit_found:
    mov x0, x23
    b .Lit_done

.Lit_create:
    cmp x22, #MAX_STRUCTS
    b.hs .Lit_fail
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x22, #11
    add x24, x2, x3
    str xzr, [x24, #SDEF_HASH_OFF]
    str xzr, [x24, #SDEF_PTR_OFF]
    str wzr, [x24, #SDEF_LEN_OFF]
    str wzr, [x24, #SDEF_GEN_ID_OFF]
    str wzr, [x24, #SDEF_IS_ENUM_OFF]
    str wzr, [x24, #SDEF_VPAY_MASK_OFF]
    mov w9, #1
    str w9, [x24, #SDEF_IS_TUPLE_OFF]
    str wzr, [x24, #SDEF_IS_RECORD_OFF]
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
    add x8, x4, x6
    str xzr, [x8, #SFLD_HASH_OFF]
    str xzr, [x8, #SFLD_PTR_OFF]
    str wzr, [x8, #SFLD_LEN_OFF]
    ldr w9, [x20, x5, lsl #2]
    str w9, [x8, #SFLD_TY_OFF]
    str w5, [x8, #SFLD_IDX_OFF]
    str wzr, [x8, #SFLD_PRIV_OFF]
    add w5, w5, #1
    b 4b
5:
    mov x0, x22
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
    b .Lit_done

.Lit_fail:
    mov x0, #-1
.Lit_done:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lit_bad:
    mov x0, #-1
    ret

// Tuple literal: entered from .Lparse_primary TOK_LPAREN after e0, w20 = ty0, peek == TOK_COMMA
.Lp_tuple_lit:
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    sub sp, sp, #48             // [0..31] = u32 elem_tys[8]
    str w20, [sp]
    mov w21, #1                 // nelems
    // Push e0 onto JIT stack
    cmp w20, #TY_FLOAT
    b.eq 1f
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    bl .Lemit
    b .Ltup_loop
1:
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0            // str d0, [sp, #-16]!
    bl .Lemit

.Ltup_loop:
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Ltup_end
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Ltup_end
    cmp w21, #8
    b.hs .Ltup_reject
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w22, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Ltup_err
    str w22, [sp, x21, lsl #2]
    add w21, w21, #1
    cmp w22, #TY_FLOAT
    b.eq 2f
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0
    bl .Lemit
    b .Ltup_loop
2:
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0
    bl .Lemit
    b .Ltup_loop

.Ltup_end:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Ltup_err
    cmp w21, #2
    b.lo .Ltup_reject
    mov x0, sp
    mov w1, w21
    bl .Lintern_tuple
    cmp x0, #0
    b.lt .Ltup_reject
    mov x22, x0                 // sid

    mov w0, w21
    bl .Lemit_struct_alloc      // ptr in x0
    // Pop elements in reverse i = nelems-1 .. 0
    mov w23, w21
.Ltup_store:
    cbz w23, .Ltup_done
    sub w23, w23, #1
    ldr w24, [sp, x23, lsl #2]
    cmp w24, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0001
    orr w0, w0, w23, lsl #10    // str x1, [x0, #(i*8)]
    bl .Lemit
    b .Ltup_store
3:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E0            // ldr d0, [sp], #16
    bl .Lemit
    movz w0, #0xFD00, lsl #16
    orr w0, w0, w23, lsl #10    // str d0, [x0, #(i*8)]
    bl .Lemit
    b .Ltup_store

.Ltup_done:
    add sp, sp, #48
    add w0, w22, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done
.Ltup_reject:
    add sp, sp, #48
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Ltup_err:
    add sp, sp, #48
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

// Recursive tuple destructuring for `let (a, b) = expr` (w0 = tup_ty, w1 = tup_slot, w2 = is_mut)
// Returns w0 = 0 ok / -1 err
.Ldestructure_tuple:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str w2, [sp, #80]           // is_mut

    mov w20, w0                 // tup_ty
    mov w21, w1                 // tup_slot
    tbnz w20, #15, .Ldt_err
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Ldt_err
    sub w9, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_TUPLE_OFF]
    cbz w9, .Ldt_err
    ldr w23, [x22, #SDEF_NFIELDS_OFF]

    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Ldt_err
    mov w24, #0                 // idx
.Ldt_loop:
    cmp w24, w23
    b.hs .Ldt_end
    add x4, x22, #SDEF_FIELDS_OFF
    lsl x5, x24, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]  // elem_ty
    mov w1, w20
    bl .Lpropagate_const
    mov w25, w0

    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Ldt_ident
    // Nested tuple destructure
    mov x0, #0
    mov w1, w25
    bl .Ladd_local
    mov w26, w0                 // sub_slot
    mov w0, w21
    mov w1, w20
    bl .Lemit_load_local
    movz w0, #0xF940, lsl #16
    orr w0, w0, w24, lsl #10    // ldr x0, [x0, #(idx*8)]
    bl .Lemit
    mov w0, w26
    mov w1, w25
    bl .Lemit_store_local
    mov w0, w25
    mov w1, w26
    ldr w2, [sp, #80]
    bl .Ldestructure_tuple
    cbnz w0, .Ldt_err
    b .Ldt_next

.Ldt_ident:
    cmp w0, #TOK_IDENT
    b.ne .Ldt_err
    bl .Lcur_tok
    mov x26, x0                 // var tok
    bl .Ladvance
    mov x0, x26
    bl .Lis_wildcard_tok
    cbnz w0, .Ldt_next
    mov x0, x26
    mov w1, w25
    bl .Ladd_local
    mov w27, w0                 // bind_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x27, #5
    add x1, x1, x2
    ldr w9, [sp, #80]
    ldr w10, [x19, #COMP_REGION_DEPTH]
    orr w9, w9, w10, lsl #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w21
    mov w1, w20
    bl .Lemit_load_local
    cmp w25, #TY_FLOAT
    b.eq 1f
    movz w0, #0xF940, lsl #16
    orr w0, w0, w24, lsl #10    // ldr x0, [x0, #(idx*8)]
    bl .Lemit
    b 2f
1:
    movz w0, #0xFD40, lsl #16
    orr w0, w0, w24, lsl #10    // ldr d0, [x0, #(idx*8)]
    bl .Lemit
2:
    mov w0, w27
    mov w1, w25
    bl .Lemit_store_local

.Ldt_next:
    add w24, w24, #1
    cmp w24, w23
    b.hs .Ldt_loop
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Ldt_err
    b .Ldt_loop

.Ldt_end:
    mov w0, #TOK_COMMA
    bl .Lmatch                  // optional trailing comma
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Ldt_err
    mov w0, #0
    b .Ldt_done

.Ldt_err:
    mov w0, #-1
.Ldt_done:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Parse `let/mut (a, b, ...) = expr` (w0 = is_mut) -> returns rhs_ty
.Lparse_let_tuple:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str w0, [sp, #48]           // is_mut

    ldr x20, [x19, #COMP_POS]   // pat_start
    bl .Lskip_paren_block
    mov w0, #TOK_EQ
    bl .Lexpect
    cbnz w0, .Lplt_err
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w21, w0                 // rhs_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lplt_err
    tbz w21, #14, 1f
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0
1:
    ldr w9, [sp, #48]
    cbnz w9, 2f
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w21, w0
2:
    ldr x22, [x19, #COMP_POS]   // after_rhs
    mov x0, #0
    mov w1, w21
    bl .Ladd_local
    mov w23, w0                 // tup_slot
    mov w1, w21
    bl .Lemit_store_local

    str x20, [x19, #COMP_POS]
    mov w0, w21
    mov w1, w23
    ldr w2, [sp, #48]
    bl .Ldestructure_tuple
    cbnz w0, .Lplt_reject
    str x22, [x19, #COMP_POS]
    mov w0, w21
    b .Lplt_done

.Lplt_reject:
    mov x0, #-1
    RUSH_REJECT
.Lplt_err:
    mov w0, #TY_INT
.Lplt_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
