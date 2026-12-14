// =========================================================================
// Unified Pipe Operator: expr | stage | ...
// Stages:
//   | await
//   | .field(.field|[idx])*
//   | [idx](.field|[idx])*
//   | int / float / int() / float()
//   | fn / fn() / fn(arg1, ...) / fn<Types>(arg1, ...)
// =========================================================================
.Lparse_pipe:
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    bl .Lparse_unary
    mov w20, w0                 // cur_ty
    mov w21, w1                 // is_fmul

.Lpp_loop:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpp_done
    bl .Lpeek_kind
    cmp w0, #TOK_PIPE
    b.ne .Lpp_done
    bl .Ladvance                // consume '|'
    mov w21, #0

    bl .Lpeek_kind
    cmp w0, #TOK_KW_AWAIT
    b.eq .Lpp_await
    cmp w0, #TOK_DOT
    b.eq .Lpp_postfix
    cmp w0, #TOK_LBRACKET
    b.eq .Lpp_postfix
    cmp w0, #TOK_IDENT
    b.eq .Lpp_call
    b .Lpp_err

.Lpp_await:
    tbz w20, #14, .Lpp_err      // require Task<T> (bit 14 set)
    bl .Ladvance                // consume 'await'
    adrp x0, _rush_jit_await@GOTPAGE
    ldr x0, [x0, _rush_jit_await@GOTPAGEOFF]
    bl .Lemit_call_abs
    bic w20, w20, #TY_TASK
    cmp w20, #TY_FLOAT
    b.ne .Lpp_loop
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
    b .Lpp_loop

.Lpp_postfix:
    mov w0, w20
    bl .Lparse_postfix_cont
    mov w20, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpp_done
    b .Lpp_loop

.Lpp_call:
    bl .Lcur_tok
    mov x28, x0                 // ident token
    bl .Ladvance                // consume ident

    // Builtin cast: | int / | int()
    mov x0, x28
    adrp x1, .Ls_int@PAGE
    add x1, x1, .Ls_int@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lpp_chk_float
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 1f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpp_done
1:
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    cmp w20, #TY_FLOAT
    b.hi .Lpp_err
    cmp w20, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
2:
    mov w20, #TY_INT
    b .Lpp_loop

.Lpp_chk_float:
    // Builtin cast: | float / | float()
    mov x0, x28
    adrp x1, .Ls_float@PAGE
    add x1, x1, .Ls_float@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lpp_user_fn
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 1f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpp_done
1:
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    cmp w20, #TY_FLOAT
    b.hi .Lpp_err
    mov w0, w20
    bl .Lcoerce_d0
    mov w20, #TY_FLOAT
    b .Lpp_loop

.Lpp_user_fn:
    mov x0, x28
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lpp_err
    mov w22, w0                 // fn_idx
    str xzr, [sp, #112]         // has_explicit_targs = 0

    // Optional explicit generic type args: only when FnDef is generic and '<Ident'
    // where Ident is NOT a local variable (so '42 | id < 50' and '42 | id < lim' stay cmp)
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x22, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbz w3, .Lpp_prep_args
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lpp_prep_args
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpp_prep_args
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_IDENT
    b.ne .Lpp_prep_args
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lpp_prep_args

    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.lt .Lpp_done
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x22, #6
    add x3, x3, x4
    ldr w4, [x3, #FNDEF_NTPARAMS_OFF]
    cmp w0, w4
    b.ne .Lpp_err
    str x1, [sp, #96]
    str x2, [sp, #104]
    mov x0, #1
    str x0, [sp, #112]

.Lpp_prep_args:
    tbz w20, #14, 10f
    mov w0, w22
    mov w1, #0
    bl .Lfn_param_wants_task
    cbnz w0, 10f
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
10:
    mov w23, #1                 // argc = 1 (piped LHS is arg0)
    and x24, x20, #0xFFFF       // arg_types_lo
    str xzr, [sp, #88]          // arg_types_hi = 0

    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Lpp_single_arg
    bl .Ladvance                // consume '('
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Lpp_has_extra_args
    bl .Ladvance                // consume ')'
    b .Lpp_single_arg

.Lpp_has_extra_args:
    mov w0, w20
    bl .Lemit_push              // push arg0
.Lpp_extra_args:
    bl .Lparse_expr
    mov w25, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpp_done
    tbz w25, #14, 10f
    mov w0, w22
    mov w1, w23
    bl .Lfn_param_wants_task
    cbnz w0, 10f
    mov w0, w25
    bl .Lemit_auto_await
    mov w25, w0
10:
    cmp w23, #8
    b.hs .Lpp_err
    and x2, x25, #0xFFFF
    lsl w3, w23, #4
    lsl x2, x2, x3
    tbnz w23, #2, 1f
    orr x24, x24, x2
    b 2f
1:
    ldr x3, [sp, #88]
    orr x3, x3, x2
    str x3, [sp, #88]
2:
    mov w0, w25
    bl .Lemit_push
    add w23, w23, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lpp_extra_args

    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpp_done

    // Pop argc args into x0..x_{argc-1} (ldr x_i, [sp], #16 = 0xF84107E0 | i)
    mov w25, w23
.Lpp_pop_args:
    cbz w25, .Lpp_do_call
    sub w25, w25, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w25
    bl .Lemit
    b .Lpp_pop_args

.Lpp_single_arg:
    cmp w20, #TY_FLOAT
    b.ne .Lpp_do_call
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit

.Lpp_do_call:
    ldr x0, [sp, #112]
    cbnz x0, .Lpp_explicit
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x22, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbnz w3, .Lpp_infer
    mov w0, w22
    mov x1, x24
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec    // x0=spec_idx, w1=ret_ty
    b .Lpp_compiled

.Lpp_infer:
    mov w0, w22
    mov w1, w23
    mov x2, x24
    ldr x3, [sp, #88]
    bl .Linfer_fn_targs
    cbnz w0, .Lpp_err
    mov x3, x1
    mov x4, x2
    b .Lpp_compile_gen

.Lpp_explicit:
    ldr x3, [sp, #96]
    ldr x4, [sp, #104]
.Lpp_compile_gen:
    mov w0, w22
    mov x1, x24
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec_gen

.Lpp_compiled:
    mov x26, x0                 // spec_idx
    mov w27, w1                 // ret_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpp_done

    add x2, x19, #COMP_FNS_OFF
    lsl x3, x22, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w23, w3
    b.ne .Lpp_err
    ldr w25, [x2, #FNDEF_ASYNC_OFF]
    cbz w25, .Lpp_sync
    cmp w23, #4
    b.hi .Lpp_err

    // async fn pipe: mov x5,x3; mov x4,x2; mov x3,x1; mov x2,x0; mov x0,x19; adr x1; call _rush_jit_spawn
    movz w0, #0xAA03, lsl #16
    movk w0, #0x03E5
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E4
    bl .Lemit
    movz w0, #0xAA01, lsl #16
    movk w0, #0x03E3
    bl .Lemit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2
    bl .Lemit
    movz w0, #0xAA13, lsl #16   // mov x0, x19
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x26
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16   // adr x1, 0
    movk w0, #0x0001
    bl .Lemit
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs
    tbnz w27, #14, .Lpp_err
    orr w20, w27, #TY_TASK
    b .Lpp_after_call

.Lpp_sync:
    bl .Lcur_word
    mov x1, x26
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    movz w0, #0x9400, lsl #16   // bl 0
    bl .Lemit
    mov w20, w27
.Lpp_after_call:
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq .Lpp_postfix
    cmp w0, #TOK_LBRACKET
    b.eq .Lpp_postfix
    b .Lpp_loop

.Lpp_err:
    mov x0, #-1
    RUSH_REJECT
    mov w20, #TY_INT
    mov w21, #0

.Lpp_done:
    mov w0, w20
    mov w1, w21
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #160
    ret
