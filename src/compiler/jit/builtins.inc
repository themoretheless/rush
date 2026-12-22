.Lp_call:
    bl .Ladvance                // consume name
    bl .Ladvance                // consume '('

    // Check builtins first:
    TOK_EQ_X20 .Ls_range_iter, 10
    cbz w0, 1f
    bl .Lparse_pipeline_after_range
    mov w1, #0
    b .Lp_done
1:
    TOK_EQ_X20 .Ls_buf_iter, 8
    cbz w0, 2f
    mov w0, #0
    b 3f
2:
    TOK_EQ_X20 .Ls_tensor_iter, 11
    cbz w0, 2f
    mov w0, #6
3:
    bl .Lparse_pipeline_after_buf
    mov w1, #0
    b .Lp_done
2:
    TOK_EQ_X20 .Ls_par_for, 7
    cbz w0, .Lp_chk_par_chunks_mut
    bl .Lparse_par_for
    mov w1, #0
    b .Lp_done

.Lp_chk_par_chunks_mut:
    TOK_EQ_X20 .Ls_par_chunks_mut, 14
    cbz w0, .Lp_chk_mutex
    bl .Lparse_par_chunks_mut
    mov w1, #0
    b .Lp_done

.Lp_chk_mutex:
    TOK_EQ_X20 .Ls_mutex, 5
    cbz w0, .Lp_chk_breakpoint
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_reject
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w21, w0                 // inner_ty (preserve pre-await or auto-await?)
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0                 // resolved inner_ty
    tbnz w21, #14, .Lp_undef_reject
    cmp w21, #TY_FLOAT
    b.ne 10f
    EMIT 0x9E660000             // fmov x0, d0
10:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    // Find or allocate StructDef with SDEF_IS_MUTEX_OFF=1 and field[0].ty=w21
    ldr x22, [x19, #COMP_NSTRUCTS]
    mov x23, #0
11:
    cmp x23, x22
    b.hs 12f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3
    ldr w9, [x24, #SDEF_IS_MUTEX_OFF]
    cbz w9, 110f
    ldr w9, [x24, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
    cmp w9, w21
    b.eq 13f
110:
    add x23, x23, #1
    b 11b
12:
    cmp x22, #MAX_STRUCTS
    b.hs .Lp_undef_reject
    mov x23, x22
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3
    str xzr, [x24, #SDEF_HASH_OFF]
    adrp x9, .Ls_mutex@PAGE
    add x9, x9, .Ls_mutex@PAGEOFF
    str x9, [x24, #SDEF_PTR_OFF]
    mov w9, #5
    str w9, [x24, #SDEF_LEN_OFF]
    mov w9, #1
    str w9, [x24, #SDEF_NFIELDS_OFF]
    str wzr, [x24, #SDEF_GEN_ID_OFF]
    str wzr, [x24, #SDEF_IS_ENUM_OFF]
    str wzr, [x24, #SDEF_VPAY_MASK_OFF]
    str wzr, [x24, #SDEF_IS_TUPLE_OFF]
    str w9, [x24, #SDEF_IS_CONST_OFF]
    str wzr, [x24, #SDEF_IS_RECORD_OFF]
    str w9, [x24, #SDEF_IS_MUTEX_OFF]
    str wzr, [x24, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x24, #SDEF_IS_DYN_OFF]
    str wzr, [x24, #SDEF_IS_DELEGATE_OFF]
    str w21, [x24, #SDEF_FIELDS_OFF + SFLD_TY_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
13:
    adrp x0, _rush_mutex_alloc@GOTPAGE
    ldr x0, [x0, _rush_mutex_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    add w0, w23, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lp_chk_breakpoint:
    TOK_EQ_X20 .Ls_asm, 3
    cbz w0, .Lp_chk_breakpoint_real
    ldr x9, [x19, #COMP_CODE_MODE]
    cbnz x9, .Lp_undef_reject

    // asm("..." [, in0 [, in1]])
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_STRING
    b.ne .Lp_undef_reject
    mov x21, x0                 // str Token*
    bl .Ladvance
    // Check optional in0
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lp_asm_emit
    bl .Lparse_expr
    bl .Lemit_auto_await
    // Check optional in1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lp_asm_emit
    // Push in0: str x0, [sp, #-16]! (0xF81F0FE0)
    movz w0, #0x0FE0
    movk w0, #0xF81F, lsl #16
    bl .Lemit
    bl .Lparse_expr
    bl .Lemit_auto_await
    // mov x1, x0 (0xAA0003E1); ldr x0, [sp], #16 (0xF84107E0)
    movz w0, #0x03E1
    movk w0, #0xAA00, lsl #16
    bl .Lemit
    movz w0, #0x07E0
    movk w0, #0xF841, lsl #16
    bl .Lemit
.Lp_asm_emit:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    ldr x0, [x21, #TOK_PTR_OFF]
    ldr w1, [x21, #TOK_LEN_OFF]
    bl .Lasm_emit_str_arm64
    cbnz w0, .Lp_undef_reject
    // hand-written instructions may use any register: operators enclosing
    // this point keep their lhs on the stack (see .Lemit_pop_lhs)
    bl .Lcur_word
    ldr x1, [x19, #COMP_IS_FN]
    mov x2, #COMP_ASM_END_MAIN
    mov x3, #COMP_ASM_END_FN
    cmp x1, #0
    csel x2, x2, x3, eq
    str x0, [x19, x2]
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_breakpoint_real:
    TOK_EQ_X20 .Ls_breakpoint, 10
    cbz w0, .Lp_chk_panic
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 1f
    tbnz x9, #10, 1f
    mov w0, #1
    mov x1, x20
    bl .Lemit_dbg_safepoint
1:
    EMIT 0xD2800000
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_panic:
    TOK_EQ_X20 .Ls_panic, 5
    cbz w0, .Lp_chk_type_name
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_STR
    b.ne .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    adrp x0, _rush_panic@GOTPAGE
    ldr x0, [x0, _rush_panic@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_type_name:
    TOK_EQ_X20 .Ls_type_name, 9
    cbz w0, .Lp_chk_atomic
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w21, w0                 // expr_ty
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    // Format type name into 160B stack buffer [sp..sp+159]
    sub sp, sp, #160
    mov x22, sp                 // buf_start
    mov x23, sp                 // cur
    mov w24, #0                 // has_arr_bracket
    tbz w21, #13, 1f
    adrp x1, .Ls_readonly_pre@PAGE
    add x1, x1, .Ls_readonly_pre@PAGEOFF
    mov x0, x23
    mov x2, #9
    bl _memcpy
    add x23, x23, #9
    bic w21, w21, #TY_CONST
1:
    tbz w21, #15, 2f
    adrp x1, .Ls_array@PAGE
    add x1, x1, .Ls_array@PAGEOFF
    mov x0, x23
    mov x2, #5
    bl _memcpy
    add x23, x23, #5
    mov w9, #'['
    strb w9, [x23], #1
    mov w24, #1
    bic w21, w21, #TY_ARRAY
2:
    cmp w21, #TY_INT
    b.ne 3f
    adrp x1, .Ls_int@PAGE
    add x1, x1, .Ls_int@PAGEOFF
    mov x2, #3
    b 8f
3:
    cmp w21, #TY_FLOAT
    b.ne 4f
    adrp x1, .Ls_float@PAGE
    add x1, x1, .Ls_float@PAGEOFF
    mov x2, #5
    b 8f
4:
    cmp w21, #TY_ATOMIC_I64
    b.ne 41f
    adrp x1, .Ls_atomic_i64@PAGE
    add x1, x1, .Ls_atomic_i64@PAGEOFF
    mov x2, #10
    b 8f
41:
    cmp w21, #TY_CHAN
    b.ne 42f
    adrp x1, .Ls_chan@PAGE
    add x1, x1, .Ls_chan@PAGEOFF
    mov x2, #4
    b 8f
42:
    cmp w21, #TY_I64_BUF
    b.ne 43f
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov x2, #7
    b 8f
43:
    cmp w21, #TY_F64_BUF
    b.ne 435f
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov x2, #7
    b 8f
435:
    cmp w21, #TY_F32_BUF
    b.ne 44f
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov x2, #7
    b 8f
44:
    cmp w21, #TY_U8_BUF
    b.ne 45f
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov x2, #6
    b 8f
45:
    cmp w21, #TY_STR
    b.ne 46f
    adrp x1, .Ls_str@PAGE
    add x1, x1, .Ls_str@PAGEOFF
    mov x2, #3
    b 8f
46:
    cmp w21, #TY_RANGE
    b.ne 47f
    adrp x1, .Ls_Range@PAGE
    add x1, x1, .Ls_Range@PAGEOFF
    mov x2, #5
    b 8f
47:
    cmp w21, #TY_STRUCT_BASE
    b.lt 47f
    sub w0, w21, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr x1, [x2, #SDEF_PTR_OFF]
    ldr w2, [x2, #SDEF_LEN_OFF]
    uxtw x2, w2
    cbz x1, 47f
    cbz x2, 47f
    cmp x2, #64
    b.ls 8f
    mov x2, #64
    b 8f
47:
    adrp x1, .Ls_struct@PAGE
    add x1, x1, .Ls_struct@PAGEOFF
    mov x2, #6
8:
    mov x0, x23
    stp x2, xzr, [sp, #-16]!
    bl _memcpy
    ldp x2, xzr, [sp], #16
    add x23, x23, x2
    cbz w24, 9f
    mov w9, #']'
    strb w9, [x23], #1
9:
    mov x0, x22
    sub x1, x23, x22
    bl .Lemit_str_lit_bytes
    add sp, sp, #160
    b.ne .Lp_str_oom
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done

.Lp_chk_atomic:
    TOK_EQ_X20 .Ls_atomic_i64, 10
    cbz w0, .Lp_chk_atomic_load
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_reject
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_atomic_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_atomic_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_ATOMIC_I64
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_load:
    TOK_EQ_X20 .Ls_atomic_load, 11
    cbz w0, .Lp_chk_atomic_store
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_atomic_load_emit:
    EMIT 0xC8DFFC00             // ldar x0, [x0]
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_store:
    TOK_EQ_X20 .Ls_atomic_store, 12
    cbz w0, .Lp_chk_atomic_add
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_store_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    EMIT 0xC89FFC01             // stlr x1, [x0]
    EMIT 0xAA0103E0             // mov x0, x1
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_add:
    TOK_EQ_X20 .Ls_atomic_add, 10
    cbz w0, .Lp_chk_atomic_sub
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_add_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    EMIT 0xF8E10002             // ldaddal x1, x2, [x0]
    EMIT 0xAA0203E0             // mov x0, x2
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_sub:
    TOK_EQ_X20 .Ls_atomic_sub, 10
    cbz w0, .Lp_chk_atomic_swap
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_sub_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xCB0103E1             // neg x1, x1
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    EMIT 0xF8E10002             // ldaddal x1, x2, [x0]
    EMIT 0xAA0203E0             // mov x0, x2
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_swap:
    TOK_EQ_X20 .Ls_atomic_swap, 11
    cbz w0, .Lp_chk_atomic_cas
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_swap_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    EMIT 0xF8E18002             // swpal x1, x2, [x0]
    EMIT 0xAA0203E0             // mov x0, x2
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_cas:
    TOK_EQ_X20 .Ls_atomic_cas, 10
    cbz w0, 3f
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_cas_args:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E2             // mov x2, x0 (desired)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (expected)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (atomic ptr)
    EMIT 0xAA0103E3             // mov x3, x1
    EMIT 0xC8E1FC02             // casal x1, x2, [x0]
    EMIT 0xEB03003F             // cmp x1, x3
    EMIT 0x9A9F17E0             // cset x0, eq
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    TOK_EQ_X20 .Ls_chan, 4
    cbz w0, 3f
    // chan(cap?)
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne 21f
    mov w0, #0
    mov x1, #16
    bl .Lemit_mov64
    b 22f
21:
    bl .Lparse_expr
22:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_create@GOTPAGE
    ldr x0, [x0, _rush_chan_create@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_CHAN
    mov w1, #0
    b .Lp_done
3:
    TOK_EQ_X20 .Ls_send, 4
    cbz w0, 4f
    // send(ch, val)
    bl .Lparse_chan_operand
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_send_val:
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 31f
    // fmov x1, d0 = 0x9E660001
    EMIT 0x9E660001
    b 32f
31:
    // mov x1, x0 = 0xAA0003E1
    EMIT 0xAA0003E1
32:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // ldr x0, [sp], #16 = 0xF84107E0
    EMIT 0xF84107E0
    adrp x0, _rush_chan_send@GOTPAGE
    ldr x0, [x0, _rush_chan_send@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
4:
    TOK_EQ_X20 .Ls_recv, 4
    cbz w0, 5f
    // recv(ch) -> blocking recv returning val
    bl .Lparse_chan_operand
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_recv_emit:
    // sub sp, sp, #16 = 0xD10043FF; zero slot so closed recv returns 0
    EMIT 0xD10043FF
    // str xzr, [sp] = 0xF90003FF
    EMIT 0xF90003FF
    // mov x1, sp = 0x910003E1
    EMIT 0x910003E1
    // mov x2, #1 = 0xD2800022
    EMIT 0xD2800022
    adrp x0, _rush_chan_recv@GOTPAGE
    ldr x0, [x0, _rush_chan_recv@GOTPAGEOFF]
    bl .Lemit_call_abs
    // ldr x0, [sp], #16 = 0xF84107E0
    EMIT 0xF84107E0
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
5:
    TOK_EQ_X20 .Ls_try_recv, 8
    cbz w0, 6f
    bl .Lparse_chan_operand
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_try_recv_emit:
    EMIT 0xD10043FF
    EMIT 0x910003E1
    // mov x2, #0 = 0xD2800002
    EMIT 0xD2800002
    adrp x0, _rush_chan_recv@GOTPAGE
    ldr x0, [x0, _rush_chan_recv@GOTPAGEOFF]
    bl .Lemit_call_abs
    // cmp x0, #0; ldr x9, [sp], #16; csinv x0, x9, xzr, ne -> returns -1 if empty
    EMIT 0xF100001F
    EMIT 0xF84107E9
    // csinv x0, x9, xzr, ne = 0xDA9F1120
    EMIT 0xDA9F1120
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
6:
    TOK_EQ_X20 .Ls_close, 5
    cbz w0, 7f
    bl .Lparse_chan_operand
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_close_emit:
    adrp x0, _rush_chan_close@GOTPAGE
    ldr x0, [x0, _rush_chan_close@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #0
    mov x1, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
7:
    TOK_EQ_X20 .Ls_chan_cap, 8
    cbz w0, 71f
    mov w0, #1
    adrp x1, _rush_chan_cap@GOTPAGE
    ldr x1, [x1, _rush_chan_cap@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
71:
    TOK_EQ_X20 .Ls_chan_len, 8
    cbz w0, 72f
    mov w0, #1
    adrp x1, _rush_chan_len@GOTPAGE
    ldr x1, [x1, _rush_chan_len@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
72:
    TOK_EQ_X20 .Ls_chan_limit, 10
    cbz w0, 73f
    mov w0, #1
    adrp x1, _rush_chan_limit@GOTPAGE
    ldr x1, [x1, _rush_chan_limit@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
73:
    TOK_EQ_X20 .Ls_chan_set_limit, 14
    cbz w0, 74f
    mov w0, #2
    adrp x1, _rush_chan_set_limit@GOTPAGE
    ldr x1, [x1, _rush_chan_set_limit@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
74:
    TOK_EQ_X20 .Ls_send_ct, 7
    cbz w0, 75f
    bl .Lparse_expr
    cmp w0, #TY_CHAN
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_send_ct_val:
    bl .Lparse_expr             // val
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 741f
    EMIT 0x9E660000             // fmov x0, d0
741:
    mov w0, #TY_INT
    bl .Lemit_push              // push val
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // ct
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E2             // mov x2, x0 (ct)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (val)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (ch)
    adrp x0, _rush_chan_send_ct@GOTPAGE
    ldr x0, [x0, _rush_chan_send_ct@GOTPAGEOFF]
    bl .Lemit_call_abs
    b .Lp_gp_return
75:
    TOK_EQ_X20 .Ls_recv_ct, 7
    cbz w0, 76f
    bl .Lparse_expr
    cmp w0, #TY_CHAN
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_recv_ct_arg:
    bl .Lparse_expr             // ct
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E2             // mov x2, x0 (ct)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (ch)
    EMIT 0xD10043FF             // sub sp, sp, #16
    EMIT 0xF90003FF             // str xzr, [sp]
    EMIT 0x910003E1             // mov x1, sp
    adrp x0, _rush_chan_recv_ct@GOTPAGE
    ldr x0, [x0, _rush_chan_recv_ct@GOTPAGEOFF]
    bl .Lemit_call_abs
    EMIT 0xB100081F             // cmn x0, #2
    EMIT 0xF84107E9             // ldr x9, [sp], #16
    EMIT 0x92800020             // mov x0, #-2
    EMIT 0x9A890000             // csel x0, x0, x9, eq
    b .Lp_gp_return
76:
    TOK_EQ_X20 .Ls_clock_ns, 8
    cbz w0, 77f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_clock_ns@GOTPAGE
    ldr x0, [x0, _rush_clock_ns@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    b .Lp_gp_return
77:
    TOK_EQ_X20 .Ls_num_threads, 11
    cbz w0, 8f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_num_threads@GOTPAGE
    ldr x0, [x0, _rush_num_threads@GOTPAGEOFF]
    bl .Lemit_call_abs
    // uxtw x0, w0 = 0xD3407C00 (or ubfm x0, x0, #0, #31 = 0xD3407C00)
    EMIT 0xD3407C00
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
8:
    TOK_EQ_X20 .Ls_task_race, 9
    cbz w0, 9f
    bl .Lparse_task_race
    mov w1, #0
    b .Lp_done
9:
    TOK_EQ_X20 .Ls_task_all, 8
    cbz w0, 10f
    bl .Lparse_task_all
    mov w1, #0
    b .Lp_done
10:
    TOK_EQ_X20 .Ls_int, 3
    cbz w0, 11f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_FLOAT
    b.ne 101f
    // fcvtzs x0, d0 = 0x9E780000
    EMIT 0x9E780000
101:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
11:
    TOK_EQ_X20 .Ls_float, 5
    cbz w0, 12f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w21
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
12:
    TOK_EQ_X20 .Ls_sqrt, 4
    cbz w0, 13f
    bl .Lparse_expr
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w21
    bl .Lcoerce_d0
    // fsqrt d0, d0 = 0x1E61C000
    EMIT 0x1E61C000
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
13:
    TOK_EQ_X20 .Ls_abs, 3
    cbz w0, 14f
    bl .Lparse_expr
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_FLOAT
    b.ne 131f
    // fabs d0, d0 = 0x1E60C000
    EMIT 0x1E60C000
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
131:
    // cmp x0, #0; cneg x0, x0, lt (csneg x0, x0, x0, ge = 0xDA80A400)
    EMIT 0xF100001F
    EMIT 0xDA80A400
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
14:
    TOK_EQ_X20 .Ls_array, 5
    cbnz w0, .Lp_array
    TOK_EQ_X20 .Ls_array_copy, 10
    cbnz w0, .Lp_array_copy
    TOK_EQ_X20 .Ls_i64_buf, 7
    cbz w0, 15f
    mov w21, #TY_I64_BUF
    mov x22, #8
    b .Lp_buf_ctor
15:
    TOK_EQ_X20 .Ls_f64_buf, 7
    cbz w0, 155f
    mov w21, #TY_F64_BUF
    mov x22, #8
    b .Lp_buf_ctor
155:
    TOK_EQ_X20 .Ls_f32_buf, 7
    cbz w0, 16f
    mov w21, #TY_F32_BUF
    mov x22, #4
    b .Lp_buf_ctor
16:
    TOK_EQ_X20 .Ls_u8_buf, 6
    cbz w0, 17f
    mov w21, #TY_U8_BUF
    mov x22, #1
.Lp_buf_ctor:
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 141f
    EMIT 0x9E780000             // fcvtzs x0, d0
141:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, #1
    mov x1, x22
    bl .Lemit_mov64
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    adrp x0, _rush_region_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_region_buf_alloc@GOTPAGEOFF]
    b 2f
1:
    adrp x0, _rush_jit_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_alloc@GOTPAGEOFF]
2:
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done
17:
    TOK_EQ_X20 .Ls_len, 3
    cbz w0, 18f
    bl .Lpipe_view_kind
    cbz w0, 170f
    bl .Lpeek_next_kind
    cmp w0, #TOK_RPAREN
    b.ne 170f
    bl .Ladvance                // exact len(batch)
    bl .Ladvance
    EMIT 0xF85F83A0             // ldur x0, [x29, #-8]
    b 172f
170:
    bl .Lparse_expr
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_STR
    b.ne 171f
    // ldr x0, [x0, #0] = 0xF9400000
    EMIT 0xF9400000
    b 172f
171:
    bic w9, w21, #TY_CONST
    cmp w9, #TY_RANGE
    b.ne 1715f
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    b 172f
1715:
    bl .Lcheck_buf_receiver
    // ldr x0, [x0, #8] = 0xF9400400
    EMIT 0xF9400400
172:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
18:
    TOK_EQ_X20 .Ls_buf_fill, 8
    cbz w0, 19f
    bl .Lparse_expr
    mov w21, w0                 // buf ty
    tst w21, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.ne .Lp_undef
    bl .Lcheck_buf_receiver
    mov w0, #TY_INT
    bl .Lemit_push              // push buf ptr
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    mov w22, w0                 // val ty
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    cmp w22, #TY_FLOAT
    b.ls 1f
    mov x1, #-1
    RUSH_REJECT
1:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_F64_BUF
    b.eq 181f
    cmp w21, #TY_F32_BUF
    b.eq 181f
    cmp w22, #TY_FLOAT
    b.ne 182f
    EMIT 0x9E780000             // fcvtzs x0, d0
182:
    // mov x1, x0 = 0xAA0003E1; ldr x0, [sp], #16 = 0xF84107E0
    EMIT 0xAA0003E1
    EMIT 0xF84107E0
    cmp w21, #TY_U8_BUF
    b.eq 183f
    adrp x0, _rush_asm_buf_fill_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_i64@GOTPAGEOFF]
    b 184f
183:
    adrp x0, _rush_asm_buf_fill_u8@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_u8@GOTPAGEOFF]
    b 184f
181:
    mov w0, w22
    bl .Lcoerce_d0
    EMIT 0xF84107E0
    cmp w21, #TY_F32_BUF
    b.eq 1815f
    adrp x0, _rush_asm_buf_fill_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_f64@GOTPAGEOFF]
    b 184f
1815:
    adrp x0, _rush_asm_buf_fill_f32@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_f32@GOTPAGEOFF]
184:
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
19:
    TOK_EQ_X20 .Ls_hash, 4
    cbnz w0, .Lcompile_builtin_hash
    TOK_EQ_X20 .Ls_eq, 2
    cbnz w0, .Lcompile_builtin_eq
    TOK_EQ_X20 .Ls_hash_i64, 8
    cbz w0, 20f
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 191f
    EMIT 0x9E780000
191:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Inline ARM64 CRC32C: crc32cx w0, wzr, x0 = 0x9AC05FE0
    EMIT 0x9AC05FE0
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
20:
    TOK_EQ_X20 .Ls_str_hash, 8
    cbz w0, 201f
    mov w0, #1
    adrp x1, _rush_asm_str_hash@GOTPAGE
    ldr x1, [x1, _rush_asm_str_hash@GOTPAGEOFF]
    LOAD_SIG SIG1(TY_STR)
    b .Lp_gp_checked
201:
    TOK_EQ_X20 .Ls_str_eq, 6
    cbz w0, 21f
    mov w0, #2
    adrp x1, _rush_asm_str_eq@GOTPAGE
    ldr x1, [x1, _rush_asm_str_eq@GOTPAGEOFF]
    mov w2, #0x88
    bl .Lemit_checked_gp
    b .Lp_gp_return
21:
    TOK_EQ_X20 .Ls_u8_hash, 7
    cbz w0, 22f
    mov w0, #3
    adrp x1, _rush_asm_u8_hash@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_hash@GOTPAGEOFF]
    LOAD_SIG SIG3(TY_U8_BUF, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
22:
    TOK_EQ_X20 .Ls_u8_crc32c, 9
    cbz w0, .Lp_crc_legacy
    adrp x1, _rush_asm_u8_crc32c@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_crc32c@GOTPAGEOFF]
    b .Lp_crc_emit
.Lp_crc_legacy:
    TOK_EQ_X20 .Ls_u8_crc32, 8
    cbz w0, .Lp_after_crc
    adrp x1, _rush_asm_u8_crc32@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_crc32@GOTPAGEOFF]
.Lp_crc_emit:
    mov w0, #4
    mov w2, #TY_U8_BUF
    movk w2, #1, lsl #16
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_after_crc:
    TOK_EQ_X20 .Ls_u8_le, 5
    cbz w0, .Lp_check_put_le
    mov w0, #3
    adrp x1, _rush_asm_u8_le@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_le@GOTPAGEOFF]
    mov w2, #(TY_U8_BUF | (1 << 12))
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_check_put_le:
    TOK_EQ_X20 .Ls_u8_put_le, 9
    cbz w0, .Lp_after_le
    mov w0, #4
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_u8_put_le@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_put_le@GOTPAGEOFF]
    mov w2, #TY_U8_BUF
    movk w2, #1, lsl #16
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_after_le:
    TOK_EQ_X20 .Ls_u8_eq, 5
    cbz w0, 23f
    mov w0, #4
    adrp x1, _rush_asm_u8_eq@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_eq@GOTPAGEOFF]
    LOAD_SIG SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, TY_STR)
    b .Lp_gp_checked
23:
    TOK_EQ_X20 .Ls_u8_count_records, 16
    cbz w0, .Lp_check_gram
    mov w0, #4
    adrp x1, _rush_asm_u8_count_records@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_count_records@GOTPAGEOFF]
    mov w2, #((TY_STR << 12) | TY_U8_BUF)
    b .Lp_checked_gp
.Lp_check_gram:
    TOK_EQ_X20 .Ls_u8_gram_add, 11
    cbz w0, .Lp_check_u8_find
    mov w0, #8
    movk w0, #0xE0, lsl #16
    adrp x1, _rush_asm_u8_gram_add@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_gram_add@GOTPAGEOFF]
    movz w2, #TY_U8_BUF
    movk w2, #(TY_I64_BUF * 0x1110), lsl #16
.Lp_checked_gp:
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_check_u8_find:
    TOK_EQ_X20 .Ls_u8_find, 7
    cbz w0, 24f
    mov w0, #4
    adrp x1, _rush_asm_u8_find@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_find@GOTPAGEOFF]
    LOAD_SIG SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, TY_STR)
    b .Lp_gp_checked
24:
    TOK_EQ_X20 .Ls_u8_find_byte, 12
    cbz w0, 25f
    mov w0, #4
    adrp x1, _rush_asm_u8_find_byte@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_find_byte@GOTPAGEOFF]
    LOAD_SIG SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
25:
    TOK_EQ_X20 .Ls_u8_write_str, 12
    cbz w0, 26f
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_u8_write_str@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_write_str@GOTPAGEOFF]
    LOAD_SIG SIG3(TY_U8_BUF, SIG_NUM, TY_STR)
    b .Lp_gp_checked
26:
    TOK_EQ_X20 .Ls_u8_write_int, 12
    cbz w0, .Lp_chk_capture_pcs
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_u8_write_int@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_write_int@GOTPAGEOFF]
    LOAD_SIG SIG3(TY_U8_BUF, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
.Lp_chk_capture_pcs:
    TOK_EQ_X20 .Ls_capture_pcs, 11
    cbz w0, .Lp_chk_symbolicate_pcs
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_capture_pcs@GOTPAGE
    ldr x1, [x1, _rush_asm_capture_pcs@GOTPAGEOFF]
    LOAD_SIG SIG3(TY_I64_BUF, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
.Lp_chk_symbolicate_pcs:
    TOK_EQ_X20 .Ls_symbolicate_pcs, 15
    cbz w0, .Lp_chk_symtab_lookup
    mov w0, #6
    movk w0, #8, lsl #16
    adrp x1, _rush_asm_symbolicate_pcs@GOTPAGE
    ldr x1, [x1, _rush_asm_symbolicate_pcs@GOTPAGEOFF]
    LOAD_SIG SIG6(TY_I64_BUF, SIG_NUM, SIG_NUM, TY_U8_BUF, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
.Lp_chk_symtab_lookup:
    TOK_EQ_X20 .Ls_symtab_lookup, 13
    cbz w0, 27f
    mov w0, #5
    movk w0, #18, lsl #16
    adrp x1, _rush_asm_symtab_lookup@GOTPAGE
    ldr x1, [x1, _rush_asm_symtab_lookup@GOTPAGEOFF]
    LOAD_SIG SIG5(SIG_NUM, TY_U8_BUF, SIG_NUM, SIG_NUM, TY_I64_BUF)
    b .Lp_gp_checked
27:
    TOK_EQ_X20 .Ls_buf_copy, 8
    cbz w0, 28f
    mov w0, #5
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_buf_copy@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_copy@GOTPAGEOFF]
    LOAD_SIG SIG5(SIG_BUF, SIG_NUM, SIG_BUF, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
28:
    TOK_EQ_X20 .Ls_buf_gather, 10
    cbz w0, 29f
    mov w0, #4
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_buf_gather@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather@GOTPAGEOFF]
    LOAD_SIG SIG4(SIG_BUF64, SIG_BUF64, TY_I64_BUF, SIG_NUM)
    b .Lp_gp_checked
29:
    TOK_EQ_X20 .Ls_buf_gather2, 11
    cbz w0, 290f
    mov w0, #5
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_buf_gather2@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather2@GOTPAGEOFF]
    LOAD_SIG SIG5(SIG_BUF64, SIG_BUF64, TY_I64_BUF, TY_I64_BUF, SIG_NUM)
    b .Lp_gp_checked
290:
    TOK_EQ_X20 .Ls_buf_gather_join3, 16
    cbz w0, 291f
    mov w0, #8
    movk w0, #7, lsl #16
    adrp x1, _rush_asm_buf_gather_join3@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather_join3@GOTPAGEOFF]
    LOAD_SIG SIG8(SIG_BUF64, SIG_BUF64, SIG_BUF64, SIG_BUF64, SIG_BUF64, SIG_BUF64, TY_I64_BUF, TY_I64_BUF)
    b .Lp_gp_checked
291:
    TOK_EQ_X20 .Ls_u8_ht_lookup, 12
    cbz w0, 30f
    mov w0, #7
    adrp x1, _rush_asm_u8_ht_lookup@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_ht_lookup@GOTPAGEOFF]
    LOAD_SIG SIG7(TY_I64_BUF, TY_I64_BUF, TY_U8_BUF, TY_I64_BUF, TY_I64_BUF, TY_STR, SIG_NUM)
    b .Lp_gp_checked
30:
    TOK_EQ_X20 .Ls_f64_filter_gt, 13
    cbz w0, 31f
    mov w0, #3
    movk w0, #4, lsl #16
    mov w2, #0x516
    adrp x1, _rush_asm_f64_filter_gt@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_filter_gt@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
31:
    TOK_EQ_X20 .Ls_f64_scatter_add, 15
    cbz w0, 32f
    mov w0, #4
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_f64_scatter_add@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_scatter_add@GOTPAGEOFF]
    LOAD_SIG SIG4(TY_F64_BUF, TY_I64_BUF, TY_F64_BUF, SIG_NUM)
    b .Lp_gp_checked
32:
    TOK_EQ_X20 .Ls_f64_matmul, 10
    cbz w0, 3201f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #6
    orr w0, w0, #(4 << 16)
    adrp x1, _rush_asm_f64_matmul@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_matmul@GOTPAGEOFF]
    LOAD_SIG SIG6(TY_F64_BUF, TY_F64_BUF, TY_F64_BUF, SIG_NUM, SIG_NUM, SIG_NUM)
    b .Lp_gp_checked
3201:
    TOK_EQ_X20 .Ls_vec4_dot_many, 13
    cbz w0, 3202f
    mov w0, #4
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_vec4_dot_many@GOTPAGE
    ldr x1, [x1, _rush_asm_vec4_dot_many@GOTPAGEOFF]
    LOAD_SIG SIG4(TY_F64_BUF, TY_F64_BUF, TY_F64_BUF, SIG_NUM)
    b .Lp_gp_checked
3202:
    TOK_EQ_X20 .Ls_vec4_dot4, 9
    cbz w0, 321f
    mov w0, #3
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_vec4_dot4@GOTPAGE
    ldr x1, [x1, _rush_asm_vec4_dot4@GOTPAGEOFF]
    LOAD_SIG SIG3(TY_F64_BUF, TY_F64_BUF, TY_F64_BUF)
    b .Lp_gp_checked
321:
    TOK_EQ_X20 .Ls_f32_dot, 7
    cbz w0, 322f
    mov w0, #2
    mov w2, #0xAA
    adrp x1, _rush_asm_f32_dot@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_dot@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
322:
    TOK_EQ_X20 .Ls_f32_matmul, 10
    cbz w0, 3221f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #6
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_matmul@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_matmul@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3221:
    TOK_EQ_X20 .Ls_f32_matvec, 10
    cbz w0, 3222f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3222:
    TOK_EQ_X20 .Ls_q8_0_matvec, 11
    cbz w0, 3223f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAA7
    adrp x1, _rush_asm_q8_0_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_q8_0_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3223:
    TOK_EQ_X20 .Ls_q4_0_matvec, 11
    cbz w0, 3224f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAA7
    adrp x1, _rush_asm_q4_0_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_q4_0_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3224:
    TOK_EQ_X20 .Ls_f32_rms_norm, 12
    cbz w0, 3225f
    mov w0, #4
    orr w0, w0, #(8 << 16)
    movz w2, #0xA1AA
    adrp x1, _rush_asm_f32_rms_norm@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_rms_norm@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3225:
    TOK_EQ_X20 .Ls_f32_softmax, 11
    cbz w0, 3226f
    mov w0, #2
    orr w0, w0, #(2 << 16)
    mov w2, #0xAA
    adrp x1, _rush_asm_f32_softmax@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_softmax@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3226:
    TOK_EQ_X20 .Ls_f32_swiglu, 10
    cbz w0, 3227f
    mov w0, #3
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_swiglu@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_swiglu@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3227:
    TOK_EQ_X20 .Ls_f32_axpy, 8
    cbz w0, 3228f
    mov w0, #3
    orr w0, w0, #(1 << 16)
    mov w2, #0x1AA
    adrp x1, _rush_asm_f32_axpy@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_axpy@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3228:
    TOK_EQ_X20 .Ls_f32_rope, 8
    cbz w0, 3229f
    mov w0, #6
    orr w0, w0, #(1 << 16)
    movz w2, #0x000A
    movk w2, #0x1, lsl #16      // 0x01000A
    adrp x1, _rush_asm_f32_rope@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_rope@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3229:
    TOK_EQ_X20 .Ls_u8_as_f32, 9
    cbz w0, 32291f
    mov w21, #TY_F32_BUF
    adrp x23, _rush_asm_u8_as_f32@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_f32@GOTPAGEOFF]
    b .Lp_u8_as_typed
32291:
    TOK_EQ_X20 .Ls_u8_as_f64, 9
    cbz w0, 32292f
    mov w21, #TY_F64_BUF
    adrp x23, _rush_asm_u8_as_f64@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_f64@GOTPAGEOFF]
    b .Lp_u8_as_typed
32292:
    TOK_EQ_X20 .Ls_u8_as_i64, 9
    cbz w0, 323f
    mov w21, #TY_I64_BUF
    adrp x23, _rush_asm_u8_as_i64@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_i64@GOTPAGEOFF]
.Lp_u8_as_typed:
    bl .Lparse_expr
    bl .Lemit_auto_await
    and w22, w0, #TY_CONST
    bic w9, w0, #TY_CONST
    cmp w9, #TY_U8_BUF
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E780000             // fcvtzs x0, d0
1:
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 2f
    EMIT 0x9E780000             // fcvtzs x0, d0
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E2             // mov x2, x0 (count)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (byte_off)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (u8_buf)
    mov x0, x23
    bl .Lemit_local_call
    orr w0, w21, w22
    mov w1, #0
    b .Lp_done
323:
    TOK_EQ_X20 .Ls_assert, 6
    cbz w0, 324f
    mov x0, x20
    bl .Lparse_assert
    mov w1, #0
    b .Lp_done
324:
    TOK_EQ_X20 .Ls_assert_eq, 9
    cbz w0, 325f
    mov x0, x20
    bl .Lparse_assert_eq
    mov w1, #0
    b .Lp_done
325:
    TOK_EQ_X20 .Ls_dbg, 3
    cbz w0, .Lp_chk_code_mode
    mov x0, x20
    bl .Lparse_dbg
    mov w1, #0
    b .Lp_done
.Lp_gp_checked:
    bl .Lemit_checked_gp
.Lp_gp_return:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_code_mode:
    TOK_EQ_X20 .Ls_str_from_u8, 11
    cbz w0, 33f
    mov w0, #3
    mov w2, #0x1007
    adrp x1, _rush_asm_u8_to_str@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_to_str@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
33:
    TOK_EQ_X20 .Ls_call_tool, 9
    cbz w0, 34f
    mov w0, #2
    mov w2, #0x188
    adrp x1, _rush_code_mode_call_tool@GOTPAGE
    ldr x1, [x1, _rush_code_mode_call_tool@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
34:
    TOK_EQ_X20 .Ls_tool_input, 10
    cbz w0, .Lp_io
    mov w0, #0
    mov w2, #1
    adrp x1, _rush_code_mode_input@GOTPAGE
    ldr x1, [x1, _rush_code_mode_input@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done

#include "modules.inc"
#include "math.inc"
#include "io_builtins.inc"
