// =========================================================================
// Postfix: .field, [idx]
// =========================================================================
.Lparse_postfix:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    ldr x23, [x19, #COMP_POS]   // start_pos
    mov x24, #0
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    mov x24, x0                 // start_tok
1:
    bl .Lparse_primary
    mov w20, w0                 // cur_ty
    mov w21, w1                 // is_fmul
    mov w9, #-1
    cbz x24, 2f
    ldr x10, [x19, #COMP_POS]
    add x11, x23, #1
    cmp x10, x11
    b.ne 2f
    mov x0, x24
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    mov w9, #-1
    cbz x0, 2f
    ldr w9, [x0, #LOC_SLOT_OFF]
2:
    mov w23, w9                 // recv_slot (-1 if not bare local)
    b .Lpf_loop

// Continue postfix chain (.field / [idx]) on an already-evaluated value in x0/d0 (w0 = cur_ty)
.Lparse_postfix_cont:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov w20, w0
    mov w21, #0
    mov w23, #-1
.Lpf_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq .Lpf_dot
    cmp w0, #TOK_LBRACKET
    b.eq 99f
    cmp w0, #TOK_KW_AS
    b.eq .Lpf_as
    cmp w0, #TOK_KW_IS
    b.eq .Lpf_is
    cmp w0, #TOK_QUESTION
    b.eq .Lpf_try
    cmp w0, #TOK_LPAREN
    b.eq .Lpf_call_delegate
.Lpf_done:
    mov w0, w20
    mov w1, w21
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
99:
    mov w23, #-1
    b .Lpf_index
.Lpf_try:
    bl .Ladvance                // consume '?'
    mov w0, w20
    bl .Lemit_try_op
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_call_delegate:
    bic w9, w20, #TY_CONST
    tbnz w9, #15, .Lpf_done
    tbnz w9, #14, .Lpf_done
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lpf_done
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Lpf_done
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, .Lpf_done
    bl .Ladvance                // consume '('
    mov w0, w20
    bl .Lcompile_delegate_call
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_as:
    mov w0, w20
    mov w1, #0
    b 1f
.Lpf_is:
    mov w0, w20
    mov w1, #2
1:
    bl .Lcompile_dyn_as
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_dot:
    mov w24, w23                // save recv_slot for UFCS check
    mov w23, #-1
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    tbnz w20, #15, .Lpf_err
    mov w21, #0
    bl .Ladvance                // consume '.'
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.eq .Lpf_tuple_idx
    bl .Lcur_tok
    mov x22, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Lpf_field_read
    bl .Ladvance                // consume '('
    mov x0, x22
    mov w1, w20
    mov w2, w24
    bl .Lparse_ufcs_call
    mov w20, w0
    b .Lpf_loop
.Lpf_tuple_idx:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lpf_err
    bl .Lcur_tok
    ldr x22, [x0, #TOK_VAL_OFF] // idx
    bic w9, w20, #TY_CONST
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_TUPLE_OFF]
    cbz w9, .Lpf_err
    ldr w9, [x2, #SDEF_NFIELDS_OFF]
    cmp x22, x9
    b.hs .Lpf_err
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x22, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]  // elem ty
    mov w1, w20
    bl .Lpropagate_const
    mov w20, w0
    bl .Ladvance                // consume int idx
    b .Lpf_load_idx
.Lpf_field_read:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lpf_range_field
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lpf_err
    sub w0, w9, #TY_STRUCT_BASE
    uxtw x0, w0
    mov x1, x22
    bl .Lfind_struct_field      // x0 = field_idx, w1 = field_ty
    cmp x0, #0
    b.lt .Lpf_field_err
    mov w22, w0                 // field_idx
    mov w0, w1
    mov w1, w20
    bl .Lpropagate_const
    mov w20, w0                 // new ty
    b .Lpf_load_idx
.Lpf_range_field:
    mov x0, x22
    adrp x1, .Ls_start@PAGE
    add x1, x1, .Ls_start@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 1f
    mov w22, #0
    b 3f
1:
    mov x0, x22
    adrp x1, .Ls_end@PAGE
    add x1, x1, .Ls_end@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 2f
    mov w22, #1
    b 3f
2:
    mov x0, x22
    adrp x1, .Ls_step@PAGE
    add x1, x1, .Ls_step@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 21f
    RUSH_ERR ERR_FIELD
    b .Lpf_done
21:
    mov w22, #2
3:
    mov w20, #TY_INT
    b .Lpf_load_idx
.Lpf_load_idx:
    cmp w20, #TY_FLOAT
    b.eq 1f
    // ldr x0, [x0, #(idx*8)] = 0xF9400000 | (idx << 10)
    movz w0, #0xF940, lsl #16
    orr w0, w0, w22, lsl #10
    bl .Lemit
    b .Lpf_loop
1:
    // ldr d0, [x0, #(idx*8)] = 0xFD400000 | (idx << 10)
    movz w0, #0xFD40, lsl #16
    orr w0, w0, w22, lsl #10
    bl .Lemit
    b .Lpf_loop

.Lpf_index:
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    and w9, w20, #TY_CONST
    str w9, [sp, #40]
    bic w20, w20, #TY_CONST
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    cmp w20, #TY_F32_BUF
    b.eq 1f
    sub w1, w20, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpf_err
1:
    tbnz w20, #15, .Lpf_idx_builtin
    tbnz w20, #14, .Lpf_idx_builtin
    cmp w20, #TY_STRUCT_BASE
    b.hs 2f
    // The inline load dereferences its receiver as a buffer header: a
    // number, channel or range here would be read as an address.
    cmp w20, #TY_STR
    b.eq .Lpf_idx_builtin
    cmp w20, #TY_F32_BUF
    b.eq .Lpf_idx_builtin
    sub w1, w20, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Lpf_idx_builtin
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpf_err
2:
    ldr w9, [sp, #40]
    orr w0, w20, w9
    bl .Lcompile_op_index_get
    mov w20, w0
    b .Lpf_loop

// Read-only lookahead starting right after '[': returns w0 = 1 if '..' or '..=' occurs at depth 0 before ']'
.Lhas_dotdot_in_brackets:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #0                 // delta
    mov w21, #0                 // depth
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, 8f
    ldr w2, [x0, #TOK_KIND_OFF]
    cbz w2, 8f
    cbnz w21, 2f
    cmp w2, #TOK_RBRACKET
    b.eq 8f
    cmp w2, #TOK_DOTDOT
    b.eq 9f
    cmp w2, #TOK_DOTDOT_EQ
    b.eq 9f
2:
    cmp w2, #TOK_LBRACKET
    b.eq 3f
    cmp w2, #TOK_LPAREN
    b.eq 3f
    cmp w2, #TOK_LBRACE
    b.eq 3f
    cmp w2, #TOK_RBRACKET
    b.eq 4f
    cmp w2, #TOK_RPAREN
    b.eq 4f
    cmp w2, #TOK_RBRACE
    b.eq 4f
    b 5f
3:
    add w21, w21, #1
    b 5f
4:
    sub w21, w21, #1
5:
    add w20, w20, #1
    b 1b
8:
    mov w0, #0
    b 10f
9:
    mov w0, #1
10:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lpf_idx_builtin:
    mov w21, #0
    bl .Ladvance                // consume '['
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lpf_idx_slow
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lpf_idx_slow
    cmp w0, #TOK_CARET
    b.ne 100f
    bl .Lhas_dotdot_in_brackets
    cbnz w0, .Lpf_idx_slow
    // Single from-end index [^k]
    mov w0, #TY_INT
    bl .Lemit_push              // push container ptr
    bl .Ladvance                // consume '^'
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpf_idx_type_err
    cmp w0, #TY_FLOAT
    b.ne 101f
    EMIT 0x9E780000             // fcvtzs x0, d0
101:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    EMIT 0xAA0003E2             // mov x2, x0 (k)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (container)
    cmp w20, #TY_STR
    b.ne 102f
    // str[^k]: ldr x3, [x1, #0]; add x1, x1, #8; sub x2, x3, x2; ...
    EMIT 0xF9400023             // ldr x3, [x1, #0]
    EMIT 0x91002021             // add x1, x1, #8
    EMIT 0xCB020062             // sub x2, x3, x2
    b .Lpf_idx_str_load
102:
    EMIT 0xA9400C21             // ldp x1, x3, [x1]
    EMIT 0xCB020062             // sub x2, x3, x2
    b .Lpf_idx_chk
100:
    cmp w20, #TY_STR
    b.eq .Lpf_idx_slow
    // Zero-push fast path for buf[local] or buf[imm16] (x0 = buf already live!)
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpf_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_RBRACKET
    b.ne .Lpf_idx_slow
    mov w0, #0
    bl .Lpeek_at
    cbz x0, .Lpf_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.eq .Lpf_idx_try_loc
    cmp w1, #TOK_INT
    b.ne .Lpf_idx_slow
    ldr x22, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x22, x1
    b.hi .Lpf_idx_slow
    bl .Ladvance                // consume int
    bl .Ladvance                // consume ']'
    EMIT 0xA9400C01             // ldp x1, x3, [x0]
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002            // movz x2, #imm16
    orr w0, w0, w22, lsl #5
    bl .Lemit
    b .Lpf_idx_chk
.Lpf_idx_try_loc:
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lpf_idx_slow
    cbnz w2, .Lpf_idx_slow
    mov w22, w0                 // idx slot
    bl .Ladvance                // consume ident
    bl .Ladvance                // consume ']'
    EMIT 0xA9400C01             // ldp x1, x3, [x0]
    mov w0, w22
    mov w1, #2
    bl .Lemit_load_local_reg    // ldur x2, [x29, #-off]
    b .Lpf_idx_chk

.Lpf_idx_slow:
    mov w0, #TY_INT
    bl .Lemit_push              // push container ptr
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lpf_slice_range
    cmp w9, #TY_FLOAT
    b.hi .Lpf_idx_type_err
    cmp w0, #TY_FLOAT
    b.ne 2f
    EMIT 0x9E780000             // fcvtzs x0, d0
2:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    // x2 = idx, x1 = container
    EMIT 0xAA0003E2             // mov x2, x0
    EMIT 0xF84107E1             // ldr x1, [sp], #16
    cmp w20, #TY_STR
    b.ne 21f
    EMIT 0xF9400023             // ldr x3, [x1, #0]
    EMIT 0x91002021             // add x1, x1, #8
.Lpf_idx_str_load:
    EMIT 0xD2800000             // mov x0, #0
    EMIT 0xEB03005F             // cmp x2, x3
    EMIT 0x54000042             // b.hs +8
    EMIT 0x38626820             // ldrb w0, [x1, x2]
    mov w20, #TY_INT
    mov w21, #0
    b .Lpf_loop
21:
    // ldp x1, x3, [x1] (x1 = data, x3 = len)
    EMIT 0xA9400C21
.Lpf_idx_chk:
    tbz w20, #15, 1f
    and w0, w20, #32767
    bl .Larr_words
    cbnz w0, .Lpf_idx_value
    and w9, w20, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF85F, lsl #16
    movk w0, #0x8020            // ldur x0, [x1,#-8], initial reference
    b 4f
1:
    cmp w20, #TY_F64_BUF
    b.eq 3f
    cmp w20, #TY_F32_BUF
    b.eq 3f
    movz w0, #0xD280, lsl #16
    b 4f
3:
    tbz w20, #15, 31f
    movz w0, #0xFC5F, lsl #16
    movk w0, #0x8020            // ldur d0, [x1,#-8], initial float element
    b 4f
31:
    movz w0, #0x9E67, lsl #16
    movk w0, #0x03E0            // fmov d0, xzr
4:
    bl .Lemit
    EMIT 0xEB03005F             // cmp x2, x3
    movz w0, #0x5400, lsl #16
    movk w0, #0x0042            // b.hs +8 (skip 1 load on OOB)
    cmp w20, #TY_F32_BUF
    b.ne 40f
    movz w0, #0x5400, lsl #16
    movk w0, #0x0062            // b.hs +12 (skip ldr s0 + fcvt on OOB)
40:
    bl .Lemit
    cmp w20, #TY_F64_BUF
    b.eq 5f
    cmp w20, #TY_F32_BUF
    b.eq 51f
    cmp w20, #TY_U8_BUF
    b.eq 6f
    tbz w20, #15, 41f
    and w9, w20, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 5f
41:
    // ldr x0, [x1, x2, lsl #3] = 0xF8627820
    EMIT 0xF8627820
    tbz w20, #15, 7f
    and w0, w20, #32767
    ldr w1, [sp, #40]
    bl .Lpropagate_const
    mov w20, w0
    b .Lpf_loop
7:
    mov w20, #TY_INT
    b .Lpf_loop
5:
    // ldr d0, [x1, x2, lsl #3] = 0xFC627820
    EMIT 0xFC627820
    mov w20, #TY_FLOAT
    b .Lpf_loop
51:
    // ldr s0, [x1, x2, lsl #2] = 0xBC627820; fcvt d0, s0 = 0x1E22C000
    EMIT 0xBC627820
    EMIT 0x1E22C000
    mov w20, #TY_FLOAT
    b .Lpf_loop
6:
    // ldrb w0, [x1, x2] = 0x38626820
    EMIT 0x38626820
    mov w20, #TY_INT
    b .Lpf_loop
// An array that holds its structures: the element is found where it lies
.Lpf_idx_value:
    bl .Larr_emit_read
    bl .Larr_field_follows
    b.ne 1f
    and w0, w20, #32767
    bl .Larr_words
    bl .Larr_emit_copy
1:
    and w0, w20, #32767
    ldr w1, [sp, #40]
    bl .Lpropagate_const
    mov w20, w0
    b .Lpf_loop
.Lpf_field_err:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x9, [x19, #COMP_TOKS]
    cmp x22, x9
    b.lo .Lpf_err
    sub x0, x22, x9
    lsr x0, x0, #5
    add x0, x0, #1
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_FIELD
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov x0, #-1
    b .Lpf_done
.Lpf_err:
    mov x0, #-1
    RUSH_ERR ERR_FIELD
    // Stop at the first invalid postfix, even if '[' is still current.
    b .Lpf_done
.Lpf_idx_type_err:
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpf_done

.Lpf_slice_range:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0 (range)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (container)
    cmp w20, #TY_STR
    b.eq 1f
    tbnz w20, #15, 2f
    cmp w20, #TY_F32_BUF
    b.eq 3f
    sub w1, w20, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpf_idx_type_err
3:
    adrp x0, _rush_jit_buf_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_slice_range@GOTPAGEOFF]
    bl .Lemit_local_call
    ldr w9, [sp, #40]
    orr w20, w20, w9
    mov w21, #0
    b .Lpf_loop
1:
    adrp x0, _rush_jit_str_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_str_slice_range@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .Lpf_loop
2:
    and w0, w20, #32767
    bl .Larr_words
    cbz w0, 21f
    mov w1, #2
    bl .Larr_emit_count
    adrp x0, _rush_jit_varray_slice@GOTPAGE
    ldr x0, [x0, _rush_jit_varray_slice@GOTPAGEOFF]
    b 22f
21:
    adrp x0, _rush_jit_arr_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_arr_slice_range@GOTPAGEOFF]
22:
    bl .Lemit_local_call
    ldr w9, [sp, #40]
    orr w20, w20, w9
    mov w21, #0
    b .Lpf_loop
