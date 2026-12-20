// =========================================================================
// task_race(t0, t1, ...) & task_all(t0, t1, ...)
// =========================================================================
.Lparse_task_race:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, #0                 // count
    mov w21, #TY_INT
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    tbz w0, #14, .Ltr_err
    bic w9, w0, #TY_TASK
    cbnz w20, 3f
    mov w21, w9
    b 31f
3:
    cmp w9, w21
    b.ne .Ltr_err
31:
    // push task ptr onto stack
    mov w0, #TY_INT
    bl .Lemit_push
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Compact 16B stack slots into contiguous 8B pointer array at [sp]
    mov w22, #1
10:
    cmp w22, w20
    b.hs 11f
    // ldr x9, [sp, #(i*16)] ; str x9, [sp, #(i*8)]
    lsl w3, w22, #1
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w3, lsl #10
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w22, lsl #10
    bl .Lemit
    add w22, w22, #1
    b 10b
11:
    // mov x0, sp = 0x910003E0
    EMIT 0x910003E0
    mov w0, #1
    uxtw x1, w20
    bl .Lemit_mov64
    adrp x0, _rush_task_race@GOTPAGE
    ldr x0, [x0, _rush_task_race@GOTPAGEOFF]
    bl .Lemit_call_abs
    // Pop stack args: add sp, sp, #(count*16)
    lsl w2, w20, #4
    cbz w2, 4f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w2, lsl #10
    bl .Lemit
4:
    cmp w21, #TY_FLOAT
    b.ne 5f
    EMIT 0x9E670000             // fmov d0, x0
5:
    mov w0, w21
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltr_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.Lparse_task_all:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, #0
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    tbz w0, #14, .Lta_err
    mov w0, #TY_INT
    bl .Lemit_push
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w22, #1
10:
    cmp w22, w20
    b.hs 11f
    lsl w3, w22, #1
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w3, lsl #10
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w22, lsl #10
    bl .Lemit
    add w22, w22, #1
    b 10b
11:
    EMIT 0x910003E0             // x0 = sp
    mov w0, #1
    uxtw x1, w20
    bl .Lemit_mov64
    EMIT 0xD2800002             // x2 = NULL (no out buf needed)
    adrp x0, _rush_task_all@GOTPAGE
    ldr x0, [x0, _rush_task_all@GOTPAGEOFF]
    bl .Lemit_call_abs
    lsl w2, w20, #4
    cbz w2, 4f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w2, lsl #10
    bl .Lemit
4:
    EMIT 0xD2800000             // mov x0, #0
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lta_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// =========================================================================
// spawn fn(...) or spawn { ... }
// =========================================================================
.Lparse_spawn:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str xzr, [sp, #80]          // has_explicit_targs = 0

    bl .Ladvance                // consume 'spawn'
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.eq .Lspawn_block

    // Check if IDENT [ '<' Types '>' ] '(' (direct fn spawn)
    cmp w0, #TOK_IDENT
    b.ne .Lspawn_err
    bl .Lcur_tok
    mov x20, x0
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lspawn_err
    mov w21, w0                 // fn_idx
    bl .Ladvance                // consume name
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lspawn_lparen
    cmp w0, #TOK_LT
    b.ne .Lspawn_err
    bl .Lparse_targ_list
    cmp w0, #0
    b.lt .Lspawn_done
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x21, #6
    add x3, x3, x4
    ldr w4, [x3, #FNDEF_NTPARAMS_OFF]
    cbz w4, .Lspawn_err
    cmp w0, w4
    b.ne .Lspawn_err
    str x1, [sp, #64]
    str x2, [sp, #72]
    mov x0, #1
    str x0, [sp, #80]
.Lspawn_lparen:
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lspawn_done

    mov w22, #0                 // argc (<= 4)
    mov w23, #0                 // arg_mask
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    tbz w0, #14, 10f
    mov w25, w0
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_wants_task
    cbnz w0, 11f
    mov w0, w25
    bl .Lemit_auto_await
    b 10f
11:
    mov w0, w25
10:
    mov w25, w0
    // Reject escaping region-created values into `spawn fn(...)`
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 120f
    cmp w25, #TY_FLOAT
    b.ls 120f
    cmp w25, #TY_CHAN
    b.eq 120f
    ldp x0, x1, [sp]
    cbz x1, .Lspawn_err
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne .Lspawn_err
    mov x0, x1
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 120f
    ldr w9, [x0, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lspawn_err
120:
    mov w0, w25
    bl .Lis_shareable
    cbnz w0, 12f
    ldp x0, x1, [sp], #16
    cbz x1, 13f
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne 13f
    mov w2, #-1
    bl .Ltry_move_bare_ident
    cbnz w0, .Lspawn_err
    b 14f
13:
    bl .Lis_fresh_alloc_start
    cbz w0, .Lspawn_err
    b 14f
12:
    add sp, sp, #16
14:
    mov w0, w25
    cmp w22, #4
    b.hs .Lspawn_err
    lsl w3, w22, #4
    lsl x2, x0, x3
    orr x23, x23, x2
    bl .Lemit_push
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Zero unused arg regs x2..x5 (or first pop args into x2..x5)
    mov w24, #4
4:
    cmp w24, w22
    b.ls 5f
    sub w24, w24, #1
    // mov x_{w24+2}, #0 = 0xD2800000 | (w24+2)
    add w2, w24, #2
    movz w0, #0xD280, lsl #16
    orr w0, w0, w2
    bl .Lemit
    b 4b
5:
    mov w24, w22
6:
    cbz w24, 7f
    sub w24, w24, #1
    // ldr x_{w24+2}, [sp], #16 = 0xF84107E0 | (w24+2)
    add w2, w24, #2
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w2
    bl .Lemit
    b 6b
7:
    ldr x0, [sp, #80]
    cbnz x0, .Lspawn_explicit
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbnz w3, .Lspawn_infer
    mov w0, w21
    mov x1, x23
    mov x2, #0
    bl .Lget_or_compile_spec    // x0=spec_idx, w1=ret_ty
    b .Lspawn_chk_arity
.Lspawn_infer:
    mov w0, w21
    mov w1, w22
    mov x2, x23
    mov x3, #0
    bl .Linfer_fn_targs
    cbnz w0, .Lspawn_err
    mov x3, x1
    mov x4, x2
    b .Lspawn_compile_gen
.Lspawn_explicit:
    ldr x3, [sp, #64]
    ldr x4, [sp, #72]
.Lspawn_compile_gen:
    mov w0, w21
    mov x1, x23
    mov x2, #0
    bl .Lget_or_compile_spec_gen
.Lspawn_chk_arity:
    mov x24, x0
    mov w25, w1
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w22, w3
    b.ne .Lspawn_err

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
    tbnz w25, #14, .Lspawn_err
    orr w0, w25, #TY_TASK
    b .Lspawn_done

// A nested thunk shares the caller's function cursor. Emit a forward
// branch over its definition. Main uses a separate region and needs none.
.Lbegin_embedded:
    ldr x0, [x19, #COMP_IS_FN]
    cbz x0, 1f
    ldr x0, [x19, #COMP_FN_LEN]
    cmp x0, #MAX_CODE_WORDS
    b.hs 1f
    stp x0, x30, [sp, #-16]!
    EMIT 0x14000000
    ldp x0, x30, [sp], #16
    ret
1:
    mov x0, #-1
    ret
.Lend_embedded:
    tbnz x0, #63, 1f
    ldr x1, [x19, #COMP_FN_LEN]
    mov w2, #0
    b .Lpatch_word
1:
    ret

.Lspawn_block:
    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.hs .Lspawn_err
    // Compile anonymous block thunk receiving up to 4 captured parent locals in x0..x3
    // [0..127]=saved_state, [128..2175]=locals, [2176..2687]=caps
    sub sp, sp, #2816
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #0]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #16]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #32]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_FN_RET_TY]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x3, [x19, #COMP_LOOP_NPATCH]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #96]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    ldr w3, [x19, #COMP_LOOP_REGION_DEPTH]
    str w2, [sp, #112]
    str w3, [sp, #116]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2688]
    ldr w2, [x19, #COMP_SCOPE_DEPTH]
    ldr w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w2, [sp, #2696]
    str w3, [sp, #2700]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    // Set parent = old scope, new scope = [sp, #128..2175], cap = [sp, #2176..2687]
    ldr x2, [sp, #8]            // old scope ptr
    ldr x3, [sp, #16]           // old scope n
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_FN_RET_PATCH_PTR]
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    str xzr, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Lbegin_embedded
    str x0, [sp, #104]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    // Allocate FnSpec for thunk so ADR reloc patches automatically!
    ldr x22, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x22, #5
    add x23, x2, x3
    mov w2, #-1
    str w2, [x23, #FNSPEC_FN_OFF]
    ldr x2, [x19, #COMP_FN_LEN]
    str x2, [x23, #FNSPEC_CODE_OFF]
    add x2, x22, #1
    str x2, [x19, #COMP_NSPECS]

    // Emit thunk prologue:
    bl .Lemit_base_prologue
    // sub sp, sp, #32; stp x0, x1, [sp, #0]; stp x2, x3, [sp, #16]; mov x20, sp
    EMIT 0xD10083FF
    EMIT 0xA90007E0
    EMIT 0xA9010FE2
    EMIT 0x910003F4

    bl .Lcur_word
    mov x24, x0                 // sub sp, sp, #16 placeholder
    EMIT 0xD10043FF

    bl .Lparse_block
    mov w25, w0                 // tail_ty
    cmp w25, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E660000             // fmov x0, d0
1:
    // Epilogue
    bl .Lemit_base_epilogue

    // Patch thunk frame size
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 2f
    mov x1, #16
2:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

    ldr x0, [sp, #104]
    bl .Lend_embedded

    // Remember ncaps & cap_buf before restoring state
    ldr x24, [x19, #COMP_CAP_N]

    // Restore caller state (keep parent locals active!)
    ldp x2, x3, [sp, #0]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #16]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #32]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_FN_RET_TY]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_FN_RET_PATCH_PTR]
    str x3, [x19, #COMP_FN_RET_NPATCH]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x3, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #96]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #112]
    ldr w3, [sp, #116]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #2696]
    ldr w3, [sp, #2700]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    // Enforce Send/Sync + region non-escape across captured parent locals:
    // reject >4 captures; reject capturing region-local non-scalars; auto-move non-shareable mutable local (reject if loop-outer).
    cmp x24, #4
    b.hi .Lspawn_blk_err
    mov w20, #0
30:
    cmp x20, x24
    b.hs 3f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w0, [x2, #4]            // parent_ty
    cmp w0, #TY_FLOAT
    b.ls 301f
    cmp w0, #TY_CHAN
    b.eq 301f
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 301f
    ldr w4, [x2]                // parent_slot
    ldr x5, [x19, #COMP_SCOPE_PTR]
    lsl x6, x4, #5
    add x5, x5, x6
    ldr w9, [x5, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lspawn_blk_reg_err
301:
    bl .Lis_shareable
    cbnz w0, 31f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    lsr x9, x9, x4
    tbnz x9, #0, .Lspawn_blk_err
    ldr x5, [x19, #COMP_SCOPE_PTR]
    lsl x6, x4, #5
    add x5, x5, x6
    ldr w9, [x5, #LOC_MUT_OFF]
    orr w9, w9, #LOC_MOVED_BIT
    str w9, [x5, #LOC_MUT_OFF]
31:
    add x20, x20, #1
    b 30b

    // In caller: load captured parent locals into x2..x5 (max 4)
    cmp x24, #4
    b.ls 3f
    mov x24, #4
3:
    mov w20, #0
4:
    cmp x20, x24
    b.hs 5f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    mov w0, w4
    add w1, w20, #2
    bl .Lemit_load_local_reg
    add x20, x20, #1
    b 4b
5:
    // Zero remaining x_{k+2} up to x5
    cmp x20, #4
    b.hs 6f
    add w5, w20, #2
    movz w0, #0xD280, lsl #16
    orr w0, w0, w5
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    // mov x0, x19 = 0xAA1303E0
    EMIT 0xAA1303E0
    bl .Lcur_word
    mov x1, x22
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    EMIT 0x10000001
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs

    add sp, sp, #2816
    tbnz w25, #14, .Lspawn_err
    orr w0, w25, #TY_TASK
    b .Lspawn_done

.Lspawn_blk_reg_err:
    add sp, sp, #2816
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lspawn_done
.Lspawn_blk_err:
    add sp, sp, #2816
.Lspawn_conc_err:
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    mov w0, #TY_INT
    b .Lspawn_done
.Lspawn_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
.Lspawn_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
