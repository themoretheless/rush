// x0 = specialization -> w0 = the one instruction it stands for, 0 = call it.
// Only a finished unary integer specialization whose entire body is the
// argument round trip and one add/sub immediate on x0. Leaf, uses x2..x8.
.Lspec_one_insn:
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    add x2, x2, x0, lsl #5
    ldr x3, [x2, #FNSPEC_CODE_OFF]
    ldr x4, [x2, #FNSPEC_END_OFF]
    sub x4, x4, x3
    ldr x5, [x19, #COMP_CODE]
    add x5, x5, x3, lsl #2
    cmp x4, #17                 // 7 prologue + 3 body + 7 epilogue
    b.eq 1f
    cmp x4, #18
    b.ne 2f
    ldr w6, [x5, #40]
    movz w7, #0x1400, lsl #16
    add w7, w7, #1              // explicit return branches to epilogue
    cmp w6, w7
    b.ne 2f
1:
    ldp w6, w7, [x5, #28]
    movz w8, #0xAA00, lsl #16
    movk w8, #0x03F5            // mov x21, x0
    cmp w6, w8
    b.ne 2f
    movz w8, #0xAA15, lsl #16
    movk w8, #0x03E0            // mov x0, x21
    cmp w7, w8
    b.ne 2f
    ldr w0, [x5, #36]
    bic w6, w0, #0x003FFC00     // ignore imm12
    bic w6, w6, #0x40000000     // add or sub
    movz w7, #0x9100, lsl #16
    cmp w6, w7
    b.ne 2f
    ret
2:
    mov w0, #0
    ret

.Lp_user_call:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq 10f
    bic w9, w1, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs 10f
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, 10f
    mov w21, w1                 // del_ty
    cbnz w2, 11f
    bl .Lemit_load_local
    b 12f
11:
    movz w1, #0xF940, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10     // ldr x0, [x20, #(slot*8)]
    bl .Lemit
12:
    mov w0, w21
    bl .Lcompile_delegate_call
    mov w1, #0
    b .Lp_done
10:
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_math
    mov w21, w0                 // fn_idx
.Lp_user_call_resolved:
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    mov w22, #0                 // arg_count
    mov w23, #0                 // argument types 0..3
    str xzr, [sp, #88]          // argument types 4..7
    str xzr, [sp, #120]         // mut_arg_mask = 0
.Lp_uc_args:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lp_uc_args_done
    bl .Lcapture_rhs_start
    mov x27, x0
    mov x28, x1
    bl .Lparse_expr
    mov w24, w0                 // arg_ty
    tbz w24, #14, 10f
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_wants_task
    cbnz w0, 10f
    mov w0, w24
    bl .Lemit_auto_await
    mov w24, w0
10:
    mov w0, w24
    mov w1, w21
    mov w2, w22
    ldr x3, [sp, #112]
    ldr x4, [sp, #96]
    ldr x5, [sp, #104]
    bl .Lmaybe_coerce_arg_to_dyn
    mov w24, w0
    // No-alias check for dual-mut arguments (two mut params bound to same local)
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 102f
    cbz x28, 102f
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne 102f
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_is_mut
    cbz w0, 102f
    mov x0, x28
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 102f
    ldr w9, [x0, #LOC_SLOT_OFF]
    ldr x10, [sp, #120]
    lsr x11, x10, x9
    tbnz x11, #0, .Lp_undef_alias
    mov x11, #1
    lsl x11, x11, x9
    orr x10, x10, x11
    str x10, [sp, #120]
102:
    cbz w26, 100f
    // Reject escaping region values into async fn
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 103f
    cmp w24, #TY_FLOAT
    b.ls 103f
    cmp w24, #TY_CHAN
    b.eq 103f
    cbz x28, .Lp_undef_conc
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne .Lp_undef_conc
    mov x0, x28
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 103f
    ldr w9, [x0, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lp_undef_reg
103:
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 100f
    cbz x28, 101f
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne 101f
    mov x0, x27
    mov x1, x28
    mov w2, #-1
    bl .Ltry_move_bare_ident
    cbnz w0, .Lp_undef_parsed
    b 100f
101:
    mov x0, x27
    bl .Lis_fresh_alloc_start
    cbz w0, .Lp_undef_reject
100:
    cmp w22, #8
    b.hs .Lp_undef
    lsl w3, w22, #4
    lsl x2, x24, x3
    tbnz w22, #2, 1f
    orr x23, x23, x2
    b 2f
1:
    ldr x3, [sp, #88]
    orr x3, x3, x2
    str x3, [sp, #88]
2:
    // 1-argument fast-path: keep arg0 directly in x0 (skip stack spill + pop)
    cbnz w22, .Lp_uc_push_arg
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w9, [x2, #FNDEF_ASYNC_OFF]
    tbnz w9, #4, .Lp_uc_push_arg
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Lp_uc_push_arg
    bl .Ladvance                // consume ')'
    mov w22, #1
    cmp w24, #TY_FLOAT
    b.ne .Lp_uc_call
    EMIT 0x9E660000             // fmov x0, d0
    b .Lp_uc_call

.Lp_uc_push_arg:
    mov w0, w24
    bl .Lemit_push
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lp_uc_args
.Lp_uc_args_done:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w9, [x2, #FNDEF_ASYNC_OFF]
    tbz w9, #4, .Lp_uc_pop_prep
    mov w0, w21
    mov w1, w22
    mov x2, x23
    ldr x3, [sp, #88]
    ldr x4, [sp, #112]
    ldr x5, [sp, #96]
    ldr x6, [sp, #104]
    bl .Lfill_default_args
    mov w22, w0
    mov x23, x1
    str x2, [sp, #88]
.Lp_uc_pop_prep:

    // Pop pushed args in reverse order into x0..x_{argc-1} (ldr x_i, [sp], #16 = 0xF84107E0 | i)
    mov w24, w22
.Lp_uc_pop:
    cbz w24, .Lp_uc_call
    sub w24, w24, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w24
    bl .Lemit
    b .Lp_uc_pop

.Lp_uc_call:
    ldr x0, [sp, #112]          // has_explicit_targs
    cbnz x0, .Lp_uc_explicit
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbnz w3, .Lp_uc_infer
    mov w0, w21
    mov x1, x23
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec    // x0=spec_idx, w1=ret_ty
    b .Lp_uc_compiled
.Lp_uc_infer:
    mov w0, w21
    mov w1, w22
    mov x2, x23
    ldr x3, [sp, #88]
    bl .Linfer_fn_targs         // w0 = 0/-1, x1 = targs_lo, x2 = targs_hi
    cbnz w0, .Lp_undef_reject
    mov x3, x1
    mov x4, x2
    b .Lp_uc_compile_gen
.Lp_uc_explicit:
    ldr x3, [sp, #96]
    ldr x4, [sp, #104]
.Lp_uc_compile_gen:
    mov w0, w21
    mov x1, x23
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec_gen
.Lp_uc_compiled:
    mov x24, x0
    mov w25, w1

    // Check if FnDef is async
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w22, w3
    b.ne .Lp_undef
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    cbz w26, 7f
    cmp w22, #4
    b.hi .Lp_undef
    b .Lp_uc_async
7:
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 70f
    tbnz x9, #10, 70f
    b .Lp_uc_dbg_call
70:
    // The loop backend reads these tokens again and calls what was chosen here
    ldr x9, [x19, #COMP_TOKS]
    sub x9, x20, x9
    lsr x9, x9, #5
    and x10, x9, #(CALL_HINTS - 1)
    mov x11, #COMP_CALL_HINTS
    add x11, x19, x11
    add x11, x11, x10, lsl #4
    ldr x12, [x19, #COMP_CALL_SEQ]
    add x12, x12, #1
    str x12, [x19, #COMP_CALL_SEQ]
    ldr x13, [x19, #COMP_SCOPE_PTR]
    str w9, [x11, #HINT_TOK]
    strh w24, [x11, #HINT_SPEC]
    strh w25, [x11, #HINT_RET]
    stp w12, w13, [x11, #HINT_SEQ]

    cbz w22, .Lp_uc_literal
    cmp w22, #1
    b.ne .Lp_uc_sync
    cbnz w23, .Lp_uc_sync
    cbnz w25, .Lp_uc_sync
    mov x0, x24
    bl .Lspec_one_insn
    cbz w0, .Lp_uc_sync
    bl .Lemit
    b .Lp_uc_result

// x2 = resolved FnDef. Only fold a completed, named integer function.
// Keep specialization, access checks and loop hints on the usual path.
.Lp_uc_literal:
    cbnz w25, .Lp_uc_sync
    ldr x9, [x19, #COMP_DEBUG]
    cbnz x9, .Lp_uc_sync
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lp_uc_sync
    ldr x9, [x2, #FNDEF_HASH_OFF]
    cbz x9, .Lp_uc_sync
    ldp w9, w10, [x2, #FNDEF_NTPARAMS_OFF] // type parameters and receiver
    orr w9, w9, w10
    cbnz w9, .Lp_uc_sync
    mov x9, #COMP_SPECS_OFF
    add x9, x19, x9
    add x9, x9, x24, lsl #5
    ldr x9, [x9, #FNSPEC_END_OFF]
    cbz x9, .Lp_uc_sync

    // name ( ) [-> type] { return [-] INT [;] }
    // x10 counts the remaining tokens, including the mandatory seven.
    ldr x9, [x2, #FNDEF_TOK_OFF]
    ldr x10, [x19, #COMP_TOK_CNT]
    subs x10, x10, x9
    b.lo .Lp_uc_sync
    cmp x10, #7
    b.lo .Lp_uc_sync
    ldr x11, [x19, #COMP_TOKS]
    add x11, x11, x9, lsl #5
    ldr w3, [x11, #TOK_SIZE]
    ldr w4, [x11, #(2 * TOK_SIZE)]
    cmp w3, #TOK_LPAREN
    ccmp w4, #TOK_RPAREN, #0, eq
    b.ne .Lp_uc_sync
    ldr w3, [x11, #(3 * TOK_SIZE)]
    cmp w3, #TOK_ARROW
    b.ne 1f
    sub x10, x10, #2
    cmp x10, #7
    b.lo .Lp_uc_sync
    ldr w3, [x11, #(4 * TOK_SIZE)]
    cmp w3, #TOK_IDENT
    b.ne .Lp_uc_sync
    add x11, x11, #(2 * TOK_SIZE)
    ldr w3, [x11, #(3 * TOK_SIZE)]
1:  ldr w4, [x11, #(4 * TOK_SIZE)]
    cmp w3, #TOK_LBRACE
    ccmp w4, #TOK_KW_RETURN, #0, eq
    b.ne .Lp_uc_sync
    ldr w5, [x11, #(5 * TOK_SIZE)]
    cmp w5, #TOK_MINUS
    b.ne 2f
    sub x10, x10, #1
    cmp x10, #7
    b.lo .Lp_uc_sync
    add x11, x11, #TOK_SIZE
2:  ldr w3, [x11, #(5 * TOK_SIZE)]
    cmp w3, #TOK_INT
    b.ne .Lp_uc_sync
    ldr w3, [x11, #(6 * TOK_SIZE)]
    cmp w3, #TOK_SEMI
    b.ne 3f
    cmp x10, #8
    b.lo .Lp_uc_sync
    ldr w3, [x11, #(7 * TOK_SIZE)]
3:  cmp w3, #TOK_RBRACE
    b.ne .Lp_uc_sync
    ldr x1, [x11, #(5 * TOK_SIZE + TOK_VAL_OFF)]
    cmp w5, #TOK_MINUS
    cneg x1, x1, eq
    mov w0, #0
    bl .Lemit_mov64
    b .Lp_uc_result

.Lp_uc_sync:
    // Synchronous call: bl 0 + reloc
    bl .Lcur_word
    mov x1, x24
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    EMIT 0x94000000
.Lp_uc_result:
    // Note: if ret_ty == TY_FLOAT, JIT fn already returned value in d0 AND x0!
    mov w0, w25
    mov w1, #0
    b .Lp_done

.Lp_uc_dbg_call:
    add x2, x19, #COMP_FNS_OFF
    add x2, x2, x21, lsl #6
    ldr x0, [x2, #FNDEF_PTR_OFF]
    ldr w1, [x2, #FNDEF_LEN_OFF]
    uxtw x1, w1
    add x5, x19, #COMP_MASKS_OFF
    add x5, x5, x24, lsl #4
    ldp x2, x3, [x5]
    mov w4, w22
    bl _rush_dbg_intern_fn
    cbnz x0, 1f
    RUSH_REJECT                 // debugger dispatch table is full
1:
    mov x1, x0
    mov w0, #16
    bl .Lemit_mov64
    EMIT 0xF9400210             // ldr x16, [x16]
    EMIT 0xD63F0200             // blr x16
    b .Lp_uc_result

.Lp_uc_async:
    // async fn called directly without spawn: spawns on task pool and returns TY_TASK_*
    // Move x0..x3 -> x2..x5, x0 = x19, x1 = adr fn
    // mov x5, x3; mov x4, x2; mov x3, x1; mov x2, x0
    EMIT 0xAA0303E5
    EMIT 0xAA0203E4
    EMIT 0xAA0103E3
    EMIT 0xAA0003E2
    // mov x0, x19 = 0xAA1303E0
    EMIT 0xAA1303E0
    bl .Lcur_word
    mov x1, x24
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    // adr x1, 0 = 0x10000001
    EMIT 0x10000001
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs
    tbnz w25, #14, .Lp_undef_reject
    orr w0, w25, #TY_TASK
    mov w1, #0
    b .Lp_done

// Operand of send/recv/try_recv/close: the runtime locks and walks it as
// a channel, so nothing else may be passed.
.Lparse_chan_operand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lparse_expr
    bic w9, w0, #TY_CONST
    cmp w9, #TY_CHAN
    b.eq 1f
    RUSH_ERR ERR_TYPE_MISMATCH
1:
    ldp x29, x30, [sp], #16
    ret
// UFCS method-call syntax: receiver.fn(args...) -> fn(receiver, args...)
// Shares .Lparse_primary's 128-byte frame so it can jump directly to .Lp_uc_args/.Lp_done.
.Lparse_ufcs_call:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
    mov x20, x0                 // method name tok
    mov w24, w1                 // receiver ty
    mov w27, w2                 // recv_slot (-1 if not bare local)

    cmp w24, #TY_CHAN
    b.ne .Lufcs_chk_atomic
    mov x0, x20
    adrp x1, .Ls_send@PAGE
    add x1, x1, .Ls_send@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 1f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_send_val
1:
    mov x0, x20
    adrp x1, .Ls_recv@PAGE
    add x1, x1, .Ls_recv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 2f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_recv_emit
2:
    mov x0, x20
    adrp x1, .Ls_try_recv@PAGE
    add x1, x1, .Ls_try_recv@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_try_recv_emit
3:
    mov x0, x20
    adrp x1, .Ls_close@PAGE
    add x1, x1, .Ls_close@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 4f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_close_emit
4:
    mov x0, x20
    adrp x1, .Ls_chan_cap@PAGE
    add x1, x1, .Ls_chan_cap@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 5f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_cap@GOTPAGE
    ldr x0, [x0, _rush_chan_cap@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
5:
    mov x0, x20
    adrp x1, .Ls_chan_len@PAGE
    add x1, x1, .Ls_chan_len@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 6f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_len@GOTPAGE
    ldr x0, [x0, _rush_chan_len@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
6:
    mov x0, x20
    adrp x1, .Ls_chan_limit@PAGE
    add x1, x1, .Ls_chan_limit@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 7f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_limit@GOTPAGE
    ldr x0, [x0, _rush_chan_limit@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
7:
    mov x0, x20
    adrp x1, .Ls_chan_set_limit@PAGE
    add x1, x1, .Ls_chan_set_limit@PAGEOFF
    mov w2, #14
    bl .Ltok_eq
    cbz w0, 71f
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    bl .Lparse_expr             // n
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 8f
    EMIT 0x9E780000             // fcvtzs x0, d0
8:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (ch)
    adrp x0, _rush_chan_set_limit@GOTPAGE
    ldr x0, [x0, _rush_chan_set_limit@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
71:
    mov x0, x20
    adrp x1, .Ls_send_ct@PAGE
    add x1, x1, .Ls_send_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 72f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_send_ct_val
72:
    mov x0, x20
    adrp x1, .Ls_recv_ct@PAGE
    add x1, x1, .Ls_recv_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_recv_ct_arg

.Lufcs_chk_atomic:
    cmp w24, #TY_ATOMIC_I64
    b.ne .Lufcs_chk_buf
    mov x0, x20
    adrp x1, .Ls_load@PAGE
    add x1, x1, .Ls_load@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 11f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_atomic_load_emit
11:
    mov x0, x20
    adrp x1, .Ls_store@PAGE
    add x1, x1, .Ls_store@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 12f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_store_val
12:
    mov x0, x20
    adrp x1, .Ls_add@PAGE
    add x1, x1, .Ls_add@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 13f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_add_val
13:
    mov x0, x20
    adrp x1, .Ls_sub@PAGE
    add x1, x1, .Ls_sub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 14f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_sub_val
14:
    mov x0, x20
    adrp x1, .Ls_swap@PAGE
    add x1, x1, .Ls_swap@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 15f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_swap_val
15:
    mov x0, x20
    adrp x1, .Ls_cas@PAGE
    add x1, x1, .Ls_cas@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_cas_args

.Lufcs_chk_buf:
    bic w1, w24, #TY_CONST
    cmp w1, #TY_STRUCT_BASE
    b.lo .Lufcs_chk_buf_len
    sub w2, w1, #TY_STRUCT_BASE
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x2, #11
    add x21, x3, x4
    ldr w9, [x21, #SDEF_IS_DYN_OFF]
    cbz w9, 1f
    mov w0, w24
    sub w1, w9, #1
    mov x2, x20
    b .Lcompile_dyn_call
1:
    ldr w9, [x21, #SDEF_IS_MUTEX_OFF]
    cbz w9, .Lufcs_fn
    mov x0, x20
    adrp x1, .Ls_lock@PAGE
    add x1, x1, .Ls_lock@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_conc
    ldr w23, [x21, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)] // inner_ty
    bl .Lcur_tok
    mov x22, x0                 // bind ident
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed

    bl .Lactive_locals_mask
    mov x26, x0                 // active_mask before lock binding
    mov w0, #TY_INT
    bl .Lemit_push              // [sp_rt] = m (x0 still holds m)
    adrp x0, _rush_mutex_lock@GOTPAGE
    ldr x0, [x0, _rush_mutex_lock@GOTPAGEOFF]
    bl .Lemit_local_call
    cmp w23, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E670000             // fmov d0, x0
1:
    mov x0, x22
    mov w1, w23
    bl .Ladd_local
    mov w25, w0                 // locked ident slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x25, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    orr w9, w9, #1              // LOC_MUT_BIT = 1
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w25
    mov w1, w23
    bl .Lemit_store_local

    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 2f
    bl .Lparse_block
    b 3f
2:
    bl .Lparse_expr
3:
    bl .Lemit_auto_await
    mov w21, w0                 // result_ty
    // Reject escaping non-scalars or moving inner binding out of m.lock
    cmp w21, #TY_FLOAT
    b.hi .Lp_undef_conc
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x25, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    tbnz w9, #1, .Lp_undef_conc

    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed

    mov w0, w21
    bl .Lemit_push              // [sp_rt+0] = result, [sp_rt+16] = m
    mov w0, w25
    mov w1, w23
    bl .Lemit_load_local
    cmp w23, #TY_FLOAT
    b.ne 4f
    movz w0, #0x9E66, lsl #16   // fmov x1, d0
    movk w0, #0x0001
    b 5f
4:
    movz w0, #0xAA00, lsl #16   // mov x1, x0
    movk w0, #0x03E1
5:
    bl .Lemit
    EMIT 0xF9400BE0             // ldr x0, [sp, #16] (m)
    adrp x0, _rush_mutex_unlock@GOTPAGE
    ldr x0, [x0, _rush_mutex_unlock@GOTPAGEOFF]
    bl .Lemit_local_call

    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 6f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
6:
    bl .Lemit
    EMIT 0x910043FF             // add sp, sp, #16 (drop m)

    // Retire slots allocated during m.lock (slots absent from pre-lock active_mask)
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
7:
    cmp x3, x2
    b.hs 8f
    lsr x9, x26, x3
    tbnz x9, #0, 70f
    lsl x4, x3, #5
    add x5, x1, x4
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
70:
    add x3, x3, #1
    b 7b
8:
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lufcs_chk_buf_len:
    cmp w1, #TY_RANGE
    b.eq .Lufcs_range
    cmp w1, #TY_F32_BUF
    b.eq 1f
    sub w1, w1, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lufcs_fn
1:
    mov x0, x20
    adrp x1, .Ls_len@PAGE
    add x1, x1, .Ls_len@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xF9400400             // ldr x0, [x0, #8]
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lufcs_range:
    mov x0, x20
    adrp x1, .Ls_len@PAGE
    add x1, x1, .Ls_len@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 2f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
2:
    mov x0, x20
    adrp x1, .Ls_is_empty@PAGE
    add x1, x1, .Ls_is_empty@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    EMIT 0xF100001F             // cmp x0, #0
    EMIT 0x9A9F17E0             // cset x0, eq
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    mov x0, x20
    adrp x1, .Ls_rev@PAGE
    add x1, x1, .Ls_rev@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 4f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_rev@GOTPAGE
    ldr x0, [x0, _rush_jit_range_rev@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lp_done
4:
    mov x0, x20
    adrp x1, .Ls_step@PAGE
    add x1, x1, .Ls_step@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 5f
    mov w21, #0                 // 0 = step(k)
    b 6f
5:
    mov x0, x20
    adrp x1, .Ls_contains@PAGE
    add x1, x1, .Ls_contains@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w21, #1                 // 1 = contains(x)
6:
    mov w0, #TY_INT
    bl .Lemit_push              // push range ptr
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 7f
    EMIT 0x9E780000             // fcvtzs x0, d0
7:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (range)
    cbnz w21, 8f
    adrp x0, _rush_jit_range_step@GOTPAGE
    ldr x0, [x0, _rush_jit_range_step@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lp_done
8:
    adrp x0, _rush_jit_range_contains@GOTPAGE
    ldr x0, [x0, _rush_jit_range_contains@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lufcs_fn:
    mov w0, w24
    mov x1, x20
    bl .Lfind_method
    cmp x0, #-2
    b.eq .Lp_priv
    cmp x0, #-1
    b.eq .Lufcs_free_fn
    mov w21, w0                 // fn_idx
    str x1, [sp, #96]           // targs_lo
    str x2, [sp, #104]          // targs_hi
    uxtw x3, w3
    str x3, [sp, #112]          // has_explicit_targs
    b .Lufcs_resolved
.Lufcs_free_fn:
    // Check if receiver is a struct with a delegate field matching x20
    bic w9, w24, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w0, w9, #TY_STRUCT_BASE
    uxtw x0, w0
    mov x1, x20
    bl .Lfind_struct_field      // x0 = field_idx, w1 = field_ty
    cmp x0, #0
    b.lt 10f
    bic w9, w1, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs 10f
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, 10f
    mov w21, w1                 // del_ty
    mov w22, w0                 // field_idx
    movz w0, #0xF940, lsl #16   // ldr x0, [x0, #(field_idx*8)]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w21
    bl .Lcompile_delegate_call
    b .Lp_done
10:
    str xzr, [sp, #112]         // has_explicit_targs = 0
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_undef_x20
    mov w21, w0                 // fn_idx
.Lufcs_resolved:
    str xzr, [sp, #120]         // mut_arg_mask = 0
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    cbz w26, 10f
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 10f
    cmp w24, #TY_FLOAT
    b.ls 10f
    cmp w24, #TY_CHAN
    b.eq 10f
    tbnz w27, #31, .Lp_undef_conc
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x27, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lp_undef_reg
10:
    cbz w26, 1f
    mov w0, w24
    bl .Lis_shareable
    cbz w0, .Lp_undef_conc
1:
    // Record UFCS receiver in mut_arg_mask if param 0 is `mut`
    tbnz w27, #31, 11f
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 11f
    mov w0, w21
    mov w1, #0
    bl .Lfn_param_is_mut
    cbz w0, 11f
    mov x10, #1
    lsl x10, x10, x27
    str x10, [sp, #120]
11:
    mov w0, w24
    bl .Lemit_push              // push receiver as arg 0
    mov w22, #1                 // arg_count = 1
    uxtw x23, w24               // arg 0 ty
    str xzr, [sp, #88]          // arg types 4..7 = 0
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lp_uc_args_done
    b .Lp_uc_args

.Lp_done:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #128
    ret

// Compute 1-based source line number for RushToken* x0 (0 if out of range).
.Ltok_line:
    cbz x0, 9f
    ldr x1, [x0, #TOK_PTR_OFF]
    ldr x2, [x19, #COMP_SRC_PTR]
    ldr x3, [x19, #COMP_SRC_LEN]
    add x3, x2, x3
    cmp x1, x2
    b.lo 9f
    cmp x1, x3
    b.hs 9f
    ldr w0, [x0, #TOK_LINE_OFF]
    ret
9:
    mov x0, #0
    ret
