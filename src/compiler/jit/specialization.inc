// Heuristic scan inside function body tokens from cur pos: returns w0 = 1 if TOK_FLOAT present
// Leaf, read-only (does not mutate COMP_POS).
.Lfn_hint_float:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
1:
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.eq 2f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
2:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
3:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.ne 4f
    add w6, w6, #1
    b 7f
4:
    cmp w5, #TOK_RBRACE
    b.ne 5f
    sub w6, w6, #1
    b 7f
5:
    cmp w5, #TOK_FLOAT
    b.ne 7f
    mov w0, #1
    ret
7:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 3b
8:
    mov w0, #0
    ret

// Search only the specializations of this function. The list is
// published before descending into the body, including recursive calls.
// x1 and x2 each hold four 16-bit argument type IDs; x3 and x4 hold
// concrete generic type arguments (zero for non-generic functions).
.Lget_or_compile_spec:
    mov x3, #0
    mov x4, #0
.Lget_or_compile_spec_gen:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x15, x2
    mov x16, x3
    mov x17, x4
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x0, lsl #6
    ldr w13, [x9, #FNDEF_ASYNC_OFF] // bit 1 = lambda FnDef
    movz x14, #0xDFFF
    movk x14, #0xDFFF, lsl #16
    movk x14, #0xDFFF, lsl #32
    movk x14, #0xDFFF, lsl #48
    ldr w9, [x9, #FNDEF_HEAD_OFF]
1:
    cbz w9, 2f
    sub w9, w9, #1
    add x10, x19, #COMP_SPECS_OFF
    add x10, x10, x9, lsl #5
    add x11, x19, #COMP_MASKS_OFF
    add x11, x11, x9, lsl #4
    ldp x6, x7, [x11]
    tbnz w13, #1, 10f
    cmp x6, x1
    ccmp x7, x15, #0, eq
    b.ne 3f
    b 11f
10:
    and x6, x6, x14
    and x7, x7, x14
    and x8, x1, x14
    cmp x6, x8
    b.ne 3f
    and x8, x15, x14
    cmp x7, x8
    b.ne 3f
11:
    mov x12, #COMP_TMASKS_OFF
    add x12, x19, x12
    add x12, x12, x9, lsl #4
    ldp x6, x7, [x12]
    cmp x6, x16
    ccmp x7, x17, #0, eq
    b.ne 3f
    mov x0, x9
    ldr x1, [x10, #FNSPEC_RET_TY_OFF]
    ldp x29, x30, [sp], #16
    ret
3:
    ldr w9, [x10, #FNSPEC_NEXT_OFF]
    b 1b

2:
    // Allocate stack frame: saved_regs+state[0..255], locals[256..2303], ret_patches[2304..3327], TypeEnv[3328..3583], region+scope_save[3584..3631] = 3632B
    sub sp, sp, #3632
    stp x20, x21, [sp, #0]
    stp x22, x23, [sp, #16]
    stp x24, x25, [sp, #32]
    stp x26, x27, [sp, #48]

    mov w20, w0                 // fn_idx
    mov x21, x1                 // args 0..3
    str x15, [sp, #168]         // args 4..7
    str x16, [sp, #184]         // targs_lo
    str x17, [sp, #192]         // targs_hi
    ldr x2, [x19, #COMP_TENV_PTR]
    ldr x3, [x19, #COMP_TENV_N]
    ldr x4, [x19, #COMP_IS_GENERIC_FN]
    ldr x5, [x19, #COMP_PENDING_GT]
    str x2, [sp, #200]
    str x3, [sp, #208]
    str x4, [sp, #216]
    str x5, [sp, #224]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #232]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    ldr w3, [x19, #COMP_LOOP_REGION_DEPTH]
    str w2, [sp, #3584]
    str w3, [sp, #3588]
    ldr w2, [x19, #COMP_PAR_BORROW_RO]
    str w2, [sp, #3592]
    ldr w2, [x19, #COMP_SCOPE_DEPTH]
    ldr w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w2, [sp, #3600]
    str w3, [sp, #3604]
    ldr x2, [x19, #COMP_CUR_FN_IDX]
    str x2, [sp, #3608]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #3616]
    sxtw x2, w20
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [x19, #COMP_CUR_OWNER_RECV]
    str w2, [sp, #3596]
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x20, lsl #6
    ldr w3, [x9, #FNDEF_ASYNC_OFF]
    ldr w4, [x9, #FNDEF_RECV_SID_OFF]
    tbz w3, #1, 101f
    cbnz w4, 102f
101:
    str w4, [x19, #COMP_CUR_OWNER_RECV]
102:
    str xzr, [x19, #COMP_PENDING_GT]

    ldr x22, [x19, #COMP_NSPECS]
    cmp x22, #MAX_SPECS
    b.hs .Lgcs_err

    // Save RushComp compiler state, including the enclosing annotation.
    ldr x2, [x19, #COMP_DECL_RET]
    str x2, [sp, #176]
    str xzr, [x19, #COMP_DECL_RET]
    ldr x2, [x19, #COMP_POS]
    ldr x3, [x19, #COMP_IS_FN]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_SCOPE_PTR]
    ldr x3, [x19, #COMP_SCOPE_N]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_PARENT_PTR]
    ldr x3, [x19, #COMP_PARENT_N]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_FN_RET_TY]
    ldr x3, [x19, #COMP_FN_RET_PATCH_PTR]
    stp x2, x3, [sp, #112]
    ldr x2, [x19, #COMP_FN_RET_NPATCH]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #128]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    ldr x3, [x19, #COMP_FN_LEN]
    stp x2, x3, [sp, #144]

    // Setup FnDef pointer
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x20, #6
    add x23, x2, x3             // FnDef*

    // Share the function cursor. A branch skips the entire nested definition
    // when control returns to its parent, including any nested callees.
    bl .Lbegin_embedded
    str x0, [sp, #160]
    ldr x25, [x19, #COMP_FN_LEN]

    // Initialize FnSpec slot before compiling body (enables recursion!)
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x22, #5
    add x24, x2, x3             // FnSpec*
    str w20, [x24, #FNSPEC_FN_OFF]
    add x2, x19, #COMP_MASKS_OFF
    add x2, x2, x22, lsl #4
    ldr x3, [sp, #168]
    stp x21, x3, [x2]
    mov x2, #COMP_TMASKS_OFF
    add x2, x19, x2
    add x2, x2, x22, lsl #4
    ldr x3, [sp, #184]
    ldr x4, [sp, #192]
    stp x3, x4, [x2]
    ldr w2, [x23, #FNDEF_HEAD_OFF]
    str w2, [x24, #FNSPEC_NEXT_OFF]
    add w2, w22, #1
    str w2, [x23, #FNDEF_HEAD_OFF]
    str x25, [x24, #FNSPEC_CODE_OFF]
    str xzr, [x24, #FNSPEC_END_OFF] // recursive calls cannot inline unfinished code
    add x2, x22, #1
    str x2, [x19, #COMP_NSPECS]

    // Jump pos to FnDef tok_idx
    ldr x2, [x23, #FNDEF_TOK_OFF]
    str x2, [x19, #COMP_POS]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]
    // Not in tasks, and not in lambdas, which are the functions without a name:
    // bit 1 marks them too, but a public function carries the same bit.
    ldr w9, [x23, #FNDEF_ASYNC_OFF]
    ldr x10, [x23, #FNDEF_HASH_OFF]
    tst w9, #1
    ccmp x10, #0, #4, eq
    cset x9, ne
    ldr x10, [x19, #COMP_DEBUG]
    tbz x10, #8, 91f
    mov x9, #0
91:
    str x9, [x19, #COMP_REG_LOCALS]

    // Tentative return type (only inspect body for float if no arg hint; explicit -> Type overrides below)
    bl .Lfn_hint_float
    cbnz w0, .Lgcs_tent_flt
    mov x2, #TY_INT
    b .Lgcs_set_tent
.Lgcs_tent_flt:
    mov x2, #TY_FLOAT
.Lgcs_set_tent:
    str x2, [x24, #FNSPEC_RET_TY_OFF]
    str x2, [x19, #COMP_FN_RET_TY]

    // New empty scope on stack [sp, #256..2303] and ret_patches at [sp, #2304..3327]
    add x2, sp, #256
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    str xzr, [x19, #COMP_PARENT_PTR]
    str xzr, [x19, #COMP_PARENT_N]
    add x2, sp, #2304
    str x2, [x19, #COMP_FN_RET_PATCH_PTR]
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    str xzr, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Ladvance                // consume fn name, optional '<TypeParams>', and '('
    ldr w27, [x23, #FNDEF_NTPARAMS_OFF]
    cbnz w27, .Lgcs_setup_tenv
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_IS_GENERIC_FN]
    b .Lgcs_tenv_ready
.Lgcs_setup_tenv:
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbz w9, 90f
    ldr x10, [x19, #COMP_POS]
    str x10, [sp, #240]
    sub w9, w9, #1
    uxtw x9, w9
    str x9, [x19, #COMP_POS]
90:
    bl .Ladvance                // consume '<'
    add x25, sp, #3328
    mov w26, #0
.Lgcs_tenv_loop:
    cmp w26, w27
    b.hs .Lgcs_tenv_end
    bl .Lcur_tok
    ldr x5, [x0, #TOK_VAL_OFF]
    ldr x6, [x0, #TOK_PTR_OFF]
    ldr w7, [x0, #TOK_LEN_OFF]
    lsl x8, x26, #5
    add x8, x25, x8
    str x5, [x8, #TENV_HASH_OFF]
    str x6, [x8, #TENV_PTR_OFF]
    str w7, [x8, #TENV_LEN_OFF]
    and w9, w26, #3
    lsl w9, w9, #4
    ldr x10, [sp, #184]
    ldr x11, [sp, #192]
    cmp w26, #4
    csel x10, x10, x11, lo
    lsr x10, x10, x9
    and w10, w10, #0xFFFF
    str w10, [x8, #TENV_TY_OFF]
    bl .Ladvance
    bl .Lskip_tparam_bound
    mov w0, #TOK_COMMA
    bl .Lmatch
    add w26, w26, #1
    b .Lgcs_tenv_loop
.Lgcs_tenv_end:
    bl .Lexpect_gt
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbz w9, 91f
    ldr x10, [sp, #240]
    str x10, [x19, #COMP_POS]
91:
    str x25, [x19, #COMP_TENV_PTR]
    uxtw x2, w27
    str x2, [x19, #COMP_TENV_N]
    mov x2, #1
    str x2, [x19, #COMP_IS_GENERIC_FN]
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbnz w9, 92f
    ldr x0, [x23, #FNDEF_TOK_OFF]
    add x0, x0, #1
    b 93f
92:
    sub w0, w9, #1
    uxtw x0, w0
93:
    ldr x1, [sp, #184]
    ldr x2, [sp, #192]
    bl .Lcheck_tparam_bounds
    cbz w0, 94f
    RUSH_REJECT
94:
.Lgcs_tenv_ready:
    mov w0, #TOK_LPAREN
    bl .Lexpect

    // Emit function prologue:
    bl .Lemit_base_prologue
    // Record sub sp placeholder offset in x26
    bl .Lcur_word
    mov x26, x0
    // sub sp, sp, #16 = 0xD10043FF
    EMIT 0xD10043FF

    // Parse params (x0..x7) and store into local slots 0..7
    str wzr, [sp, #252]         // has_seen_default = 0
    mov w27, #0                 // param idx
.Lgcs_param_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lgcs_params_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    str w0, [sp, #240]          // param_is_mut
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.eq 5f
    ldr w9, [sp, #240]
    cbz w9, .Lgcs_params_done
    mov x1, #-1
    RUSH_REJECT
    b .Lgcs_params_done
5:
    bl .Lcur_tok
    cmp w27, #8
    b.lo 6f
    mov x1, #-1
    RUSH_REJECT
    b .Lgcs_params_done
6:
    lsl w2, w27, #4
    ldr x1, [sp, #168]
    cmp w27, #4
    csel x1, x21, x1, lo
    lsr x1, x1, x2
    and w1, w1, #65535
    bl .Ladd_local              // w0 = slot
    mov w25, w0
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w9, [sp, #240]
    str w9, [x3, #LOC_MUT_OFF]
    // Optional ': type' annotation
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbnz w0, .Lgcs_has_annot
    // Unannotated param: readonly unless `mut`
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    ldr w11, [sp, #240]
    cbnz w11, 61f
    mov w0, w4
    mov w1, #TY_CONST
    bl .Lpropagate_const
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    str w0, [x3, #LOC_TY_OFF]
    b 4f
61:
    tbnz w4, #13, 41f
    b 4f
.Lgcs_has_annot:
    bl .Lparse_type
    str w0, [sp, #244]          // decl_ty
    // Rush passes the raw bits of each argument in a general register.
    // Widen an actual integer before storing it as a binary64 parameter.
    // Reinterpreting the integer bits would silently produce a subnormal.
    ldr w11, [sp, #240]
    cbz w11, .Lgcs_ro_annot
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    cmp w4, w0
    b.eq 4f
    orr w9, w4, #TY_CONST
    cmp w9, w0
    b.ne 40f
    str w0, [x3, #LOC_TY_OFF]
    b 4f
.Lgcs_ro_annot:
    mov w1, #TY_CONST
    bl .Lpropagate_const
    str w0, [sp, #248]          // eff_decl
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w0, [x3, #LOC_TY_OFF]
    mov w1, #TY_CONST
    bl .Lpropagate_const        // eff_arg
    ldr w12, [sp, #248]
    cmp w0, w12
    b.ne 420f
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    str w12, [x3, #LOC_TY_OFF]
    b 4f
420:
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    ldr w0, [sp, #244]
40:
    cbnz w4, 41f
    cmp w0, #TY_FLOAT
    b.ne 41f
    str w0, [x3, #LOC_TY_OFF]
    movz w0, #0x9E62, lsl #16   // scvtf d0, xN
    orr w0, w0, w27, lsl #5
    bl .Lemit
    movz w0, #0x9E66, lsl #16   // fmov xN, d0
    orr w0, w0, w27
    bl .Lemit
    b 4f
41:
    // Position the diagnostic in the caller, never in embedded source.
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 4f
    ldr x9, [sp, #64]
    cbz x9, 42f
    str x9, [x19, #COMP_ERR]
    add x9, x27, #1
    str x9, [x19, #COMP_PARAM_ERR]
    mov x9, #ERR_TYPE_MISMATCH
    str x9, [x19, #COMP_ERR_CODE]
    add w9, w0, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w4, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    b 4f
42:
    RUSH_REJECT
4:
    // Emit store param register x_{w27} into x_{21+w25} (when COMP_REG_LOCALS) or [x29, #-off]
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 43f
    cmp w25, #6
    b.hs 43f
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    cmp w4, #TY_FLOAT
    b.eq 43f
    add w2, w25, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{21+slot}, x_{w27}
    orr w0, w0, w27, lsl #16
    orr w0, w0, w2
    bl .Lemit
    b .Lgcs_pstore_done
43:
    mov w0, w25
    mov w1, w27
    bl .Lemit_slot_access
.Lgcs_pstore_done:

    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 70f
    mov w9, #1
    str w9, [sp, #252]
    bl .Lskip_default_expr
    b 71f
70:
    ldr w9, [sp, #252]
    cbz w9, 71f
    RUSH_ERR ERR_SYNTAX
71:
    add w27, w27, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lgcs_param_loop

.Lgcs_params_done:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Optional '-> type'
    mov w0, #TOK_ARROW
    bl .Lmatch
    cbz w0, 6f
    bl .Lparse_type
    uxtw x0, w0
    str x0, [x24, #FNSPEC_RET_TY_OFF]
    str x0, [x19, #COMP_FN_RET_TY]
    add x0, x0, #1
    str x0, [x19, #COMP_DECL_RET]
6:
    str w27, [x23, #FNDEF_NPARAMS_OFF]

    // An empty session body would return the incoming x0 unchanged.
    // In query(), x0 can be the address of the persistent data.
    ldr x27, [x19, #COMP_FN_LEN]
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    ldr x10, [x19, #COMP_DECL_RET]
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_body             // w0 = tail expr ty (or TY_INT)
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lvalidate_return
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 6f
    ldr x1, [x19, #COMP_FN_LEN]
    cmp x1, x27
    b.ne 6f
    mov x1, #-1
    RUSH_REJECT
6:
    mov w27, w0                 // tail_ty

    // If implicit tail is float while no explicit return, or explicit return set COMP_FN_RET_TY:
    ldr x1, [x19, #COMP_FN_RET_NPATCH]
    cbnz x1, 7f
    mov w1, w27
    uxtw x1, w1
    str x1, [x19, #COMP_FN_RET_TY]
7:
    // Reject inconsistent fallthrough and explicit return types when
    // publishing typed session entries.
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 8f
    ldr x1, [x19, #COMP_FN_RET_TY]
    cmp w1, w27
    b.eq 8f
    mov x1, #-1
    RUSH_REJECT
8:
    // Fn epilogue target (BEFORE fmov x0, d0 so explicit returns also populate x0!)
    bl .Lcur_word
    mov x25, x0
    // Patch all return branches to x25
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    mov x4, #0
9:
    cmp x4, x3
    b.hs 10f
    ldr x0, [x2, x4, lsl #3]
    mov x1, x25
    stp x2, x3, [sp, #-32]!
    str x4, [sp, #16]
    mov w2, #0                  // B
    bl .Lpatch_word
    ldr x4, [sp, #16]
    ldp x2, x3, [sp], #32
    add x4, x4, #1
    b 9b
10:
    // If return type is TY_FLOAT, ensure x0 also holds f64 bits (fmov x0, d0 = 0x9E660000)
    ldr x1, [x19, #COMP_FN_RET_TY]
    cmp x1, #TY_FLOAT
    b.ne 8f
    EMIT 0x9E660000
8:
    // Emit epilogue: mov sp, x29; ldp x19, x20, [sp], #16; ldp x29, x30, [sp], #16; ret
    bl .Lemit_base_epilogue

    // Patch prologue frame size: ((nlocals * 8 + 15) & ~15), min 16
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 11f
    mov x1, #16
11:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x26, lsl #2]

    // Record final ret_ty & code_end on FnSpec
    ldr x27, [x19, #COMP_FN_RET_TY]
    str x27, [x24, #FNSPEC_RET_TY_OFF]
    bl .Lcur_word
    str x0, [x24, #FNSPEC_END_OFF]

    // Restore caller RushComp state
    ldr x2, [sp, #176]
    str x2, [x19, #COMP_DECL_RET]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_POS]
    str x3, [x19, #COMP_IS_FN]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_SCOPE_PTR]
    str x3, [x19, #COMP_SCOPE_N]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    ldp x2, x3, [sp, #112]
    str x2, [x19, #COMP_FN_RET_TY]
    str x3, [x19, #COMP_FN_RET_PATCH_PTR]
    ldp x2, x3, [sp, #128]
    str x2, [x19, #COMP_FN_RET_NPATCH]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldp x2, x3, [sp, #144]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #200]
    ldr x3, [sp, #208]
    ldr x4, [sp, #216]
    ldr x5, [sp, #224]
    str x2, [x19, #COMP_TENV_PTR]
    str x3, [x19, #COMP_TENV_N]
    str x4, [x19, #COMP_IS_GENERIC_FN]
    str x5, [x19, #COMP_PENDING_GT]
    ldr x2, [sp, #232]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #3584]
    ldr w3, [sp, #3588]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #3592]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #3600]
    ldr w3, [sp, #3604]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #3608]
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [sp, #3596]
    str w2, [x19, #COMP_CUR_OWNER_RECV]
    ldr x2, [sp, #3616]
    str x2, [x19, #COMP_REG_LOCALS]
    ldr x0, [sp, #160]
    bl .Lend_embedded

    mov x0, x22                 // spec_idx
    mov x1, x27                 // ret_ty
    ldp x20, x21, [sp, #0]
    ldp x22, x23, [sp, #16]
    ldp x24, x25, [sp, #32]
    ldp x26, x27, [sp, #48]
    add sp, sp, #3632
    ldp x29, x30, [sp], #16
    ret

.Lgcs_err:
    mov x0, #-1
    RUSH_REJECT
    ldr x2, [sp, #200]
    ldr x3, [sp, #208]
    ldr x4, [sp, #216]
    ldr x5, [sp, #224]
    str x2, [x19, #COMP_TENV_PTR]
    str x3, [x19, #COMP_TENV_N]
    str x4, [x19, #COMP_IS_GENERIC_FN]
    str x5, [x19, #COMP_PENDING_GT]
    ldr w2, [sp, #3584]
    ldr w3, [sp, #3588]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #3592]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #3600]
    ldr w3, [sp, #3604]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #3608]
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [sp, #3596]
    str w2, [x19, #COMP_CUR_OWNER_RECV]
    ldr x2, [sp, #3616]
    str x2, [x19, #COMP_REG_LOCALS]
    mov x0, #0
    mov x1, #TY_INT
    ldp x20, x21, [sp, #0]
    ldp x22, x23, [sp, #16]
    ldp x24, x25, [sp, #32]
    ldp x26, x27, [sp, #48]
    add sp, sp, #3632
    ldp x29, x30, [sp], #16
    ret
