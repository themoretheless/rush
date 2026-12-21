#include "field_assign.inc"

.Lpe_chk_idx_assign:
    ldr x25, [x19, #COMP_POS]
    bl .Lcur_tok
    mov x20, x0                 // var tok
    bl .Ladvance                // ident
    bl .Lskip_brack_block       // [ ... ]
    bl .Lpeek_kind
    mov w21, w0
    bl .Lis_assign_tok
    cbnz w0, .Lpe_idx_assign_w21
    str x25, [x19, #COMP_POS]
    b .Lpe_or

.Lpe_idx_assign:
    mov w21, w0                 // op kind
.Lpe_idx_assign_w21:
    // Rewind to '[' (ident + 1)
    add x1, x25, #1
    str x1, [x19, #COMP_POS]
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq .Lpe_err
    mov w22, w0                 // slot
    mov w23, w1                 // var_ty (TY_I64_BUF/F64_BUF/U8_BUF)
    tbnz w23, #13, .Lpe_imm_err
    tbnz w23, #14, .Lpe_err
    cmp w23, #TY_ATOMIC_I64
    b.eq .Lpe_err
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w23, #TY_F32_BUF
    b.eq 1f
    sub w3, w23, #TY_I64_BUF
    cmp w3, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpe_err
1:
    tbnz w23, #15, .Lpe_idx_ref
    cmp w23, #TY_STRUCT_BASE
    b.hs .Lpe_idx_ref
    // The inline store writes through its receiver as a buffer header.
    cmp w23, #TY_F32_BUF
    b.eq 2f
    sub w3, w23, #TY_I64_BUF
    cmp w3, #(TY_U8_BUF - TY_I64_BUF)
    b.ls 2f
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpe_err
2:
    cbnz w2, .Lpe_idx_captured

    // Fast Path A1/A2: buf[ident] op rhs OR buf[imm16] op rhs (rhs has no assign ops)
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lpe_idx_try_b
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_RBRACKET
    b.ne .Lpe_idx_try_b
    mov w0, #4
    bl .Lhas_assign_before_stmt
    cbnz w0, .Lpe_idx_slow
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpe_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.eq .Lpe_idx_fast_a1
    cmp w1, #TOK_INT
    b.ne .Lpe_idx_try_b
    ldr x25, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x25, x1
    b.hi .Lpe_idx_try_b
    mov x24, #-1
    b .Lpe_idx_eval_rhs_a
.Lpe_idx_fast_a1:
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lpe_idx_try_b
    cbnz w2, .Lpe_idx_try_b
    mov x24, x0                 // idx local slot
.Lpe_idx_eval_rhs_a:
    bl .Ladvance                // '['
    bl .Ladvance                // ident / int
    bl .Ladvance                // ']'
    bl .Ladvance                // assign_op
    bl .Lparse_expr             // rhs in x0/d0
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lpe_err
    // A buffer in persistent state can hold numbers only, never a
    // reference to a temporary that disappears after the call.
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_err
1:
    cmp w23, #TY_F64_BUF
    b.eq 51f
    cmp w23, #TY_F32_BUF
    b.eq 51f
    cmp w0, #TY_FLOAT
    b.ne 52f
    EMIT 0x9E780000             // fcvtzs x0, d0
    b 52f
51:
    bl .Lcoerce_d0
52:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = buf
    tbnz x24, #63, 53f
    mov w0, w24
    mov w1, #2
    bl .Lemit_load_local_reg    // x2 = idx
    b .Lpe_idx_have_x1_x2
53:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002            // movz x2, #imm16
    orr w0, w0, w25, lsl #5
    bl .Lemit
    b .Lpe_idx_have_x1_x2

.Lpe_idx_try_b:
    // Fast Path B: buf[expr] op imm16 stmt_end (e.g. cnts[wings[k]] += 1)
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpe_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_CARET
    b.eq .Lpe_idx_slow
    bl .Lcheck_idx_imm_rhs
    cbz w0, .Lpe_idx_slow
    mov x24, x1
    bl .Ladvance                // '['
    bl .Lparse_expr             // idx in x0
    cmp w0, #TY_FLOAT
    b.ne 54f
    EMIT 0x9E780000             // fcvtzs x0, d0
54:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    bl .Ladvance                // assign_op
    bl .Ladvance                // TOK_INT
    EMIT 0xAA0003E2             // mov x2, x0
    movz w0, #0xD280, lsl #16
    orr w0, w0, w24, lsl #5     // movz x0, #imm16
    bl .Lemit
    cmp w23, #TY_F64_BUF
    b.eq 550f
    cmp w23, #TY_F32_BUF
    b.ne 55f
550:
    EMIT 0x9E620000             // scvtf d0, x0
55:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = buf
    b .Lpe_idx_have_x1_x2

.Lpe_idx_ref:
    cbz w2, .Lpe_idx_slow
.Lpe_idx_captured:
    // A task or pipeline body: the number is a place in the captured values
    // at x20, not a slot of this frame. Region values are never captured.
    str xzr, [x19, #COMP_LVAL_RDEPTH]
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280            // ldr x0, [x20, #(capture * 8)]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    b .Lpe_idx_loaded

.Lpe_idx_slow:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    str x9, [x19, #COMP_LVAL_RDEPTH]
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
.Lpe_idx_loaded:
    tbnz w23, #13, .Lpe_imm_err
    tbnz w23, #15, .Lpe_idx_builtin
    tbnz w23, #14, .Lpe_idx_builtin
    cmp w23, #TY_STRUCT_BASE
    b.lo .Lpe_idx_builtin
    mov w0, w23
    mov w1, w21
    bl .Lcompile_op_index_set
    b .Lpe_ret
.Lpe_idx_builtin:
    mov w21, w21                // clear upper bit 32 (is_from_end)
    mov w0, #TY_INT
    bl .Lemit_push              // [sp] = buf
    bl .Ladvance                // consume '['
    bl .Lpeek_kind
    cmp w0, #TOK_CARET
    b.ne 90f
    mov x9, #1
    lsl x9, x9, #32
    orr x21, x21, x9
    bl .Ladvance                // consume '^'
90:
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpe_err
    cmp w0, #TY_FLOAT
    b.ne 10f
    EMIT 0x9E780000             // fcvtzs x0, d0
10:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    mov w0, #TY_INT
    bl .Lemit_push              // [sp,#0] = idx, [sp,#16] = buf
    bl .Ladvance                // consume assign op
    ldr x9, [x19, #COMP_LVAL_RDEPTH]
    str x9, [sp, #-16]!
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w24, w0                 // rhs_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [sp], #16           // root_rdepth
    ldr x10, [x19, #COMP_REGION_DEPTH]
    cmp x9, x10
    b.hs 81f
    cmp w24, #TY_FLOAT
    b.hi .Lpe_reg_err
81:
    mov w0, w24
    tbz w23, #15, 8f
    and w9, w23, #32767
    bic w10, w9, #TY_CONST
    cmp w10, #TY_FLOAT
    b.ne 810f
    cmp w24, #TY_FLOAT
    b.eq 8f
    cbz w24, 8f                 // TY_INT widens to TY_FLOAT for float[]
    b .Lpe_err
810:
    cbz w10, 811f               // int[] allows = and numeric compound ops with int RHS
    cmp w21, #TOK_EQ
    b.ne .Lpe_err
811:
    cmp w9, w24
    b.eq 8f
    stp x9, x0, [sp, #-16]!
    mov w0, w24
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbz w1, 812f
    mov w24, w0
    add sp, sp, #16
    b 8f
812:
    add sp, sp, #16
    b .Lpe_err
8:
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lpe_err
    // A buffer in persistent state can hold numbers only, never a
    // reference to a temporary that disappears after the call.
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_err
1:
    cmp w23, #TY_F64_BUF
    b.eq 11f
    cmp w23, #TY_F32_BUF
    b.eq 11f
    tbz w23, #15, 111f
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 11f
111:
    cmp w24, #TY_FLOAT
    b.ne 12f
    EMIT 0x9E780000             // fcvtzs x0, d0
    b 12f
11:
    mov w0, w24
    bl .Lcoerce_d0
12:
    // Pop idx -> x2, buf -> x1 (without touching x0/d0!)
    // ldr x2, [sp], #16 (0xF84107E2); ldr x1, [sp], #16 (0xF84107E1)
    EMIT 0xF84107E2
    EMIT 0xF84107E1
    tbz x21, #32, .Lpe_idx_have_x1_x2
    mov w21, w21                // clear bit 32
    EMIT 0xF9400423             // ldr x3, [x1, #8] (len)
    EMIT 0xCB020062             // sub x2, x3, x2 (len - k)
.Lpe_idx_have_x1_x2:
    // Bounds check: ldp x1, x3, [x1] (0xA9400C21); cmp x2, x3 (0xEB03005F); b.hs skip
    EMIT 0xA9400C21
    EMIT 0xEB03005F
    bl .Lcur_word
    mov x25, x0                 // patch_oob
    EMIT 0x54000002             // b.hs
    cmp w21, #TOK_EQ
    b.eq .Lpe_idx_store
    // Compound op on buffer elem: load old elem into x4 / d1 and combine with rhs x0 / d0
    cmp w23, #TY_F64_BUF
    b.eq .Lpe_idx_cmpd_f
    cmp w23, #TY_F32_BUF
    b.eq .Lpe_idx_cmpd_f
    tbz w23, #15, 121f
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq .Lpe_idx_cmpd_f
121:
    cmp w23, #TY_U8_BUF
    b.eq 13f
    movz w0, #0xF862, lsl #16
    movk w0, #0x7824            // ldr x4, [x1, x2, lsl #3]
    b 14f
13:
    movz w0, #0x3862, lsl #16
    movk w0, #0x6824            // ldrb w4, [x1, x2]
14:
    bl .Lemit
    cmp w21, #TOK_PLUS_EQ
    b.ne 15f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0080            // add x0, x4, x0
    b 18f
15:
    cmp w21, #TOK_MINUS_EQ
    b.ne 16f
    movz w0, #0xCB00, lsl #16
    movk w0, #0x0080            // sub x0, x4, x0
    b 18f
16:
    cmp w21, #TOK_STAR_EQ
    b.ne 17f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C80            // mul x0, x4, x0
    b 18f
17:
    cmp w21, #TOK_SLASH_EQ
    b.ne 171f
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C80            // sdiv x0, x4, x0
    b 18f
171:
    cmp w21, #TOK_PERCENT_EQ
    b.ne 172f
    // %= : sdiv x5, x4, x0; msub x0, x5, x0, x4
    bl .Lemit_div_zero_check
    EMIT 0x9AC00C85
    movz w0, #0x9B00, lsl #16
    movk w0, #0x90A0
    b 18f
172:
    cmp w21, #TOK_AMP_EQ
    b.ne 173f
    movz w0, #0x8A00, lsl #16
    movk w0, #0x0080            // and x0, x4, x0
    b 18f
173:
    cmp w21, #TOK_PIPE_EQ
    b.ne 174f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x0080            // orr x0, x4, x0
    b 18f
174:
    cmp w21, #TOK_CARET_EQ
    b.ne 175f
    movz w0, #0xCA00, lsl #16
    movk w0, #0x0080            // eor x0, x4, x0
    b 18f
175:
    cmp w21, #TOK_SHL_EQ
    b.ne 176f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2080            // lsl x0, x4, x0
    b 18f
176:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2880            // asr x0, x4, x0
18:
    bl .Lemit
    b .Lpe_idx_store

.Lpe_idx_cmpd_f:
    cmp w23, #TY_F32_BUF
    b.eq 122f
    EMIT 0xFC627821             // ldr d1, [x1, x2, lsl #3]
    b 123f
122:
    EMIT 0xBC627821             // ldr s1, [x1, x2, lsl #2]
    EMIT 0x1E22C021             // fcvt d1, s1
123:
    bl .Lemit_float_compound

.Lpe_idx_store:
    cmp w23, #TY_F64_BUF
    b.eq 31f
    cmp w23, #TY_F32_BUF
    b.eq 315f
    tbz w23, #15, 301f
    and w0, w23, #32767
    bl .Larr_words
    cbz w0, 300f
    bl .Larr_emit_store
    b 33f
300:
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 31f
301:
    cmp w23, #TY_U8_BUF
    b.eq 32f
    EMIT 0xF8227820             // str x0, [x1, x2, lsl #3]
    b 33f
31:
    EMIT 0xFC227820             // str d0, [x1, x2, lsl #3]
    b 33f
315:
    EMIT 0x1E624002             // fcvt s2, d0 (preserves d0!)
    EMIT 0xBC227822             // str s2, [x1, x2, lsl #2]
    b 33f
32:
    EMIT 0x38226820             // strb w0, [x1, x2]
33:
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1                  // imm19
    bl .Lpatch_word
    tbz w23, #15, 9f
    and w0, w23, #32767
    b .Lpe_ret
9:
    cmp w23, #TY_F64_BUF
    b.eq 91f
    cmp w23, #TY_F32_BUF
    b.eq 91f
    mov w0, #TY_INT
    b .Lpe_ret
91:
    mov w0, #TY_FLOAT
    b .Lpe_ret

.Lpe_assign:
    mov w21, w0                 // op kind
.Lpe_assign_w21:
    bl .Lcur_tok
    mov x20, x0                 // var tok
    bl .Ladvance                // ident
    bl .Ladvance                // op
    mov x0, x20
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, .Lpe_captured
    ldr w22, [x0, #LOC_SLOT_OFF] // slot
    ldr w23, [x0, #LOC_TY_OFF]  // var_ty
    ldr w9, [x0, #LOC_MUT_OFF]
    tbz w9, #0, .Lpe_imm_err
    cmp w21, #TOK_EQ
    b.eq .Lpe_eq
    tbnz w9, #1, .Lpe_moved_err
    tbz w9, #2, .Lpe_declared
    mov x1, x20
    bl .Lundeclared_use         // a compound op reads the old value
.Lpe_declared:
    // For TY_INT compound ops, try imm12 fast-path or evaluate RHS first to avoid stack push/pop.
    cbnz w23, .Lpe_load_then_compound
    cmp w21, #TOK_PLUS_EQ
    b.eq 5f
    cmp w21, #TOK_MINUS_EQ
    b.ne .Lpe_compound_int
5:
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne .Lpe_compound_int
    bl .Lpeek_next_kind
    bl .Lis_stmt_end_tok
    cbz w0, .Lpe_compound_int
    bl .Lcur_tok
    ldr x24, [x0, #TOK_VAL_OFF]
    cmp x24, #4095
    b.hi .Lpe_compound_int
    bl .Ladvance
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 51f
    cmp w22, #6
    b.hs 51f
    add w2, w22, #21
    movz w0, #0x9100, lsl #16   // add xR, xR, #imm12
    movz w1, #0xD100, lsl #16   // sub xR, xR, #imm12
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w24, lsl #10
    orr w0, w0, w2, lsl #5
    orr w0, w0, w2
    mov w24, w2                 // save reg across .Lemit
    bl .Lemit
    ldr x9, [sp, #72]           // COMP_STMT_DISCARD
    cbnz x9, 515f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, xR
    orr w0, w0, w24, lsl #16
    bl .Lemit
515:
    mov w0, #TY_INT
    b .Lpe_ret
51:
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movz w1, #0xD100, lsl #16
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w24, lsl #10
    b 4f
.Lpe_compound_int:
    mov w0, #0
    bl .Lhas_assign_before_stmt
    cbnz w0, .Lpe_load_then_compound
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lpe_num_err
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 52f
    cmp w22, #6
    b.hs 52f
    cmp w21, #TOK_PLUS_EQ
    b.eq 53f
    cmp w21, #TOK_MINUS_EQ
    b.ne 52f
53:
    add w2, w22, #21
    movz w0, #0x8B00, lsl #16   // add xR, xR, x0
    movz w1, #0xCB00, lsl #16   // sub xR, xR, x0
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w2, lsl #5
    orr w0, w0, w2
    mov w24, w2                 // save reg across .Lemit
    bl .Lemit
    ldr x9, [sp, #72]           // COMP_STMT_DISCARD
    cbnz x9, 535f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, xR
    orr w0, w0, w24, lsl #16
    bl .Lemit
535:
    mov w0, #TY_INT
    b .Lpe_ret
52:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    b .Lpe_int_op
.Lpe_load_then_compound:
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
.Lpe_compound:
    mov w0, w23
    bl .Lemit_push
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w24, w0                 // rhs_ty
    orr w9, w23, w24
    cmp w9, #TY_FLOAT
    b.ls 9f
    cmp w21, #TOK_PLUS_EQ
    b.ne 89f
    bic w9, w23, #TY_CONST
    cmp w9, #TY_STR
    b.ne 89f
    bic w9, w24, #TY_CONST
    cmp w9, #TY_STR
    b.ne 89f
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_STR
    b 990f
89:
    cmp w23, #TY_STRUCT_BASE
    b.lo .Lpe_err
    cmp w21, #TOK_PERCENT_EQ
    b.gt .Lpe_err
    cmp w21, #TOK_PERCENT_EQ
    b.eq 91f
    sub w0, w21, #TOK_PLUS_EQ
    b 92f
91:
    mov w0, #4
92:
    mov w1, w23
    mov w2, w24
    bl .Ltry_op_binary
    cbnz w1, 93f
    cmp w21, #TOK_PERCENT_EQ
    b.eq .Lpe_err
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, .Lpe_err
    sub w0, w21, #TOK_PLUS_EQ
    mov w20, w23
    mov w21, w24
    bl .Lvector_op
    b 94f
93:
    bic w9, w0, #TY_CONST
    bic w10, w23, #TY_CONST
    cmp w9, w10
    b.ne .Lpe_err
94:
    mov w0, w22
    mov w1, w23
    bl .Lemit_store_local
    mov w0, w23
    b .Lpe_ret
9:
    cmp w23, #TY_FLOAT
    b.eq .Lpe_cflt
    cbnz w24, .Lpe_mixed_err
    // int compound
    EMIT 0xF84107E1
.Lpe_int_op:
    cmp w21, #TOK_PLUS_EQ
    b.ne 1f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0020
    b 4f
1:
    cmp w21, #TOK_MINUS_EQ
    b.ne 2f
    movz w0, #0xCB00, lsl #16
    movk w0, #0x0020
    b 4f
2:
    cmp w21, #TOK_STAR_EQ
    b.ne 3f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C20
    b 4f
3:
    cmp w21, #TOK_SLASH_EQ
    b.ne 31f
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C20
    b 4f
31:
    cmp w21, #TOK_PERCENT_EQ
    b.ne 32f
    // %= : sdiv x2, x1, x0; msub x0, x2, x0, x1
    bl .Lemit_div_zero_check
    EMIT 0x9AC00C22
    movz w0, #0x9B00, lsl #16
    movk w0, #0x8440
    b 4f
32:
    cmp w21, #TOK_AMP_EQ
    b.ne 33f
    movz w0, #0x8A00, lsl #16
    movk w0, #0x0020            // and x0, x1, x0
    b 4f
33:
    cmp w21, #TOK_PIPE_EQ
    b.ne 34f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x0020            // orr x0, x1, x0
    b 4f
34:
    cmp w21, #TOK_CARET_EQ
    b.ne 35f
    movz w0, #0xCA00, lsl #16
    movk w0, #0x0020            // eor x0, x1, x0
    b 4f
35:
    cmp w21, #TOK_SHL_EQ
    b.ne 36f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2020            // lsl x0, x1, x0
    b 4f
36:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2820            // asr x0, x1, x0
4:
    bl .Lemit
    mov w0, w22
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TY_INT
    b .Lpe_ret

.Lpe_cflt:
    mov w0, w24
    bl .Lcoerce_d0
    EMIT 0xFC4107E1
    bl .Lemit_float_compound
    mov w0, w22
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    mov w0, #TY_FLOAT
    b .Lpe_ret

.Lpe_eq:
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w24, w0
    ldp x0, x1, [sp], #16
    mov w2, w22
    bl .Ltry_move_bare_ident
    mov w0, w24
    tbnz w23, #14, 91f
    tbz w0, #14, 91f
    bl .Lemit_auto_await
91:
    tbz w23, #13, 92f
    cmp w0, w23
    b.eq 93f
    orr w9, w0, #TY_CONST
    cmp w9, w23
    b.ne .Lpe_err
93:
    mov w0, w23
    b 9f
92:
    mov w1, w23
    bl .Ltry_coerce_to_dyn
    cbnz w1, 94f
    tbnz w0, #13, .Lpe_err
    // A local has one static type per slot, whatever path reached this
    // statement: assigning a number to a buffer (or back) inside a branch
    // would leave the other paths indexing the wrong kind of value.
    cmp w23, w0
    b.eq 9f
    orr w9, w23, w0
    cmp w9, #TY_FLOAT
    b.hi .Lpe_mixed_err
    // An int and a float. The type stays the declared one: an int is
    // converted for a float variable, a float does not fit an int one.
    cbz w23, .Lpe_mixed_err
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
9:
990:
    // Reject assigning region-local reference into an outer variable.
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    ldr x10, [x19, #COMP_REGION_DEPTH]
    cmp w9, w10
    b.hs 94f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_reg_err
94:
    mov w23, w0
    // Update local entry type in COMP_SCOPE_PTR
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    str w23, [x1, #LOC_TY_OFF]
    ldr w9, [x1, #LOC_MUT_OFF]
    bic w9, w9, #LOC_MOVED_BIT
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w22
    mov w1, w23
    bl .Lemit_store_local
    mov w0, w23
    b .Lpe_ret

.Lpe_captured:
    // A task or pipeline body holds copies of what it captured: elements and
    // fields can be written through them, the variable itself cannot.
    mov x0, x20
    bl .Lresolve_local
    cmn w1, #1
    b.eq .Lpe_err
.Lpe_imm_err:
    mov x0, #-1
    RUSH_ERR ERR_IMMUTABLE
    mov w0, #TY_INT
    b .Lpe_ret
.Lpe_moved_err:
    mov x0, #-1
    RUSH_ERR ERR_USE_AFTER_MOVE
    mov w0, #TY_INT
    b .Lpe_ret
.Lpe_reg_err:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lpe_ret
// w0 = type of a value meant for an int variable
.Lpe_num_err:
    cmp w0, #TY_FLOAT
    b.ne .Lpe_err
// The error names the value, which is the token before the cursor
.Lpe_mixed_err:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpe_err
    ldr x9, [x19, #COMP_POS]
    str x9, [x19, #COMP_ERR]
    mov x9, #ERR_TYPE_MISMATCH
    str x9, [x19, #COMP_ERR_CODE]
.Lpe_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    b .Lpe_ret

.Lpe_or:
    bl .Lparse_or
.Lpe_ret:
    ldr x9, [sp, #64]
    str x9, [x19, #COMP_BLOCK_DISCARD]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
