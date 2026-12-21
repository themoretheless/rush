#define PAR_RETS                2752    // the returns of the body
#define PAR_FRAME               (PAR_RETS + RETS_SIZE)

// =========================================================================
// par_for(start, end, i => { ... })
// =========================================================================
.Lparse_par_for:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    bl .Lparse_expr             // start
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // end
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect

    // [0..127]=saved_regs+state, [128..2175]=locals, [2176..2687]=caps
    sub sp, sp, #PAR_FRAME
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]

    bl .Lcur_tok
    mov x20, x0                 // loop var tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect

    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.lo .Lpar_for_scope
    mov x2, #-1
    RUSH_REJECT
    b .Lpar_for_done
.Lpar_for_scope:
    // Save state at [sp, #48..127]
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    str x2, [sp, #112]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #2688]
    ldr x2, [x19, #COMP_REGION_DEPTH]
    str x2, [sp, #2696]
    ldr x2, [x19, #COMP_LOOP_REGION_DEPTH]
    str x2, [sp, #2704]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2712]
    ldr x2, [x19, #COMP_SCOPE_DEPTH]
    str x2, [sp, #2720]
    ldr x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str x2, [sp, #2728]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    ldr x2, [sp, #56]           // COMP_SCOPE_PTR
    ldr x3, [sp, #64]           // COMP_SCOPE_N
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    mov x2, #1
    str x2, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    add x0, sp, #PAR_RETS
    bl .Lopen_returns
    bl .Lbegin_embedded
    str x0, [sp, #120]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    ldr x21, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x21, #5
    add x2, x2, x3
    mov w3, #-1
    str w3, [x2, #FNSPEC_FN_OFF]
    ldr x3, [x19, #COMP_FN_LEN]
    str x3, [x2, #FNSPEC_CODE_OFF]
    add x3, x21, #1
    str x3, [x19, #COMP_NSPECS]

    // Chunk prologue
    bl .Lemit_base_prologue
    EMIT 0xAA0003F4             // mov x20, x0 (env)
    bl .Lcur_word
    mov x22, x0                 // sub sp placeholder
    EMIT 0xD10043FF

    // slot 0 = i (loop var), slot 1 = end
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local

    EMIT 0xAA0103E0
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_store_local
    EMIT 0xAA0203E0
    mov w0, #1
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local
    EMIT 0xD10043A9
    EMIT 0xF9400121
    EMIT 0xEB01001F
    bl .Lcur_word
    mov x24, x0
    EMIT 0x5400000A

    // Body: block or expr
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1f
    bl .Lparse_body
    b 2f
1:
    bl .Lparse_body_expr
2:
    add x0, sp, #PAR_RETS
    bl .Lland_returns_inside    // the iteration is over
    // i += 1
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local
    EMIT 0x91000400
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    sub x1, x23, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    bl .Lcur_word
    mov x1, x0
    mov x0, x24
    mov w2, #1
    bl .Lpatch_word

    EMIT 0xD2800000
    bl .Lemit_base_epilogue

    mov x0, x22
    ldr x1, [sp, #(PAR_RETS + RETS_SP_WORD)]
    bl .Lpatch_frame

    ldr x0, [sp, #120]
    bl .Lend_embedded
    add x0, sp, #PAR_RETS
    bl .Lclose_returns

    ldr x25, [x19, #COMP_CAP_N]

    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [sp, #112]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr x2, [sp, #2696]
    str x2, [x19, #COMP_REGION_DEPTH]
    ldr x2, [sp, #2704]
    str x2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2712]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr x2, [sp, #2720]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    ldr x2, [sp, #2728]
    str x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    mov x20, #0
40:
    cmp x20, x25
    b.hs 41f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w0, [x2, #4]            // parent_ty
    bl .Lis_shareable
    cbnz w0, 42f
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b 41f
42:
    add x20, x20, #1
    b 40b
41:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    EMIT 0xF84107E4             // end -> x4
    EMIT 0xF84107E3             // start -> x3

    mov x26, #0
    cbz x25, 4f
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
5:
    cmp x20, x25
    b.hs 6f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldp w0, w2, [x2]            // slot and type in the parent
    mov w1, #9
    bl .Lemit_load_typed_reg
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    EMIT 0x910003E2
    b 7f
4:
    EMIT 0xD2800002
7:
    EMIT 0xAA1303E0
    bl .Lcur_word
    mov x1, x21
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    EMIT 0x10000001
    movz w0, #0xD280, lsl #16
    movk w0, #0x0005
    orr w0, w0, #(PAR_KIND_FOR << 5)
    bl .Lemit
    adrp x0, _rush_par_range_exec@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec@GOTPAGEOFF]
    bl .Lemit_call_abs
    cbz x26, 8f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
.Lpar_for_done:
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #PAR_FRAME
    mov w0, #TY_INT
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse `par_chunks_mut(buf, chunk_size, chunk => { ... })`
// Runtime trampoline passes (user_env, &sub_buf) to embedded thunk.
.Lparse_par_chunks_mut:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #PAR_FRAME
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]

    // 1. Parse mutable buffer expr; detect bare local slot for alias check
    bl .Lcapture_rhs_start
    mov x24, x0                 // start_pos
    mov x25, x1                 // start_tok
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // buf_ty
    tbz w22, #13, 10f
    mov x0, #-1
    RUSH_ERR ERR_IMMUTABLE
    b .Lpcm_done
10:
    cmp w22, #TY_F32_BUF
    b.eq 11f
    sub w9, w22, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.ls 11f
    mov x0, #-1
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpcm_done
11:
    mov w23, #-1                // buf_slot = -1
    cbz x25, 12f
    ldr x9, [x19, #COMP_POS]
    add x10, x24, #1
    cmp x9, x10
    b.ne 12f
    mov x0, x25
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 12f
    ldr w23, [x0, #LOC_SLOT_OFF]
12:
    mov w0, w22
    bl .Lemit_push              // [sp_rt] = buf

    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbz w0, 13f
    mov x0, #-1
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpcm_done
13:
    mov w0, #TY_INT
    bl .Lemit_push              // [sp_rt+0] = chunk_size, [sp_rt+16] = buf
    mov w0, #TOK_COMMA
    bl .Lexpect

    bl .Lcur_tok
    mov x20, x0                 // chunk ident tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect

    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.lo .Lpcm_scope
    mov x2, #-1
    RUSH_REJECT
    b .Lpcm_done
.Lpcm_scope:
    // Save state at [sp, #48..127] and [sp, #2688..2728]
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    str x2, [sp, #112]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #2688]
    ldr x2, [x19, #COMP_REGION_DEPTH]
    str x2, [sp, #2696]
    ldr x2, [x19, #COMP_LOOP_REGION_DEPTH]
    str x2, [sp, #2704]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2712]
    ldr x2, [x19, #COMP_SCOPE_DEPTH]
    str x2, [sp, #2720]
    ldr x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str x2, [sp, #2728]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    ldr x2, [sp, #56]           // old COMP_SCOPE_PTR
    ldr x3, [sp, #64]           // old COMP_SCOPE_N
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    mov x2, #1
    str x2, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    add x0, sp, #PAR_RETS
    bl .Lopen_returns
    bl .Lbegin_embedded
    str x0, [sp, #120]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    ldr x21, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x21, #5
    add x2, x2, x3
    mov w3, #-1
    str w3, [x2, #FNSPEC_FN_OFF]
    ldr x3, [x19, #COMP_FN_LEN]
    str x3, [x2, #FNSPEC_CODE_OFF]
    add x3, x21, #1
    str x3, [x19, #COMP_NSPECS]

    // Thunk ABI: int64_t thunk(void *x0_env, RushBuf *x1_chunk_buf)
    bl .Lemit_base_prologue
    EMIT 0xAA0003F4             // mov x20, x0 (env)
    bl .Lcur_word
    mov x24, x0                 // sub sp placeholder
    EMIT 0xD10043FF

    mov x0, x20
    mov w1, w22                 // mutable buf_ty
    bl .Ladd_local
    // Mark chunk local as mut (bit 0)
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr w9, [x1, #LOC_MUT_OFF]
    orr w9, w9, #1
    str w9, [x1, #LOC_MUT_OFF]
    EMIT 0xAA0103E0             // mov x0, x1
    mov w0, #0
    mov w1, w22
    bl .Lemit_store_local

    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1f
    bl .Lparse_body
    b 2f
1:
    bl .Lparse_body_expr
2:
    bl .Lland_returns
    EMIT 0xD2800000
    bl .Lemit_base_epilogue

    mov x0, x24
    mov x1, #0
    bl .Lpatch_frame

    ldr x0, [sp, #120]
    bl .Lend_embedded
    add x0, sp, #PAR_RETS
    bl .Lclose_returns

    ldr x25, [x19, #COMP_CAP_N]

    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [sp, #112]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr x2, [sp, #2696]
    str x2, [x19, #COMP_REGION_DEPTH]
    ldr x2, [sp, #2704]
    str x2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2712]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr x2, [sp, #2720]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    ldr x2, [sp, #2728]
    str x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    // Verify all parent captures are shareable and do not alias the split buffer slot
    mov x20, #0
40:
    cmp x20, x25
    b.hs 41f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w9, [x2, #0]            // parent_slot
    cmp w23, #0
    b.lt 401f
    cmp w9, w23
    b.ne 401f
    mov x0, #-1
    RUSH_ERR ERR_MUT_ALIAS
    b 41f
401:
    ldr w0, [x2, #4]            // parent_ty
    bl .Lis_shareable
    cbnz w0, 42f
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b 41f
42:
    add x20, x20, #1
    b 40b
41:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Pop chunk_size -> x4, buf -> x3 BEFORE pushing capture env
    EMIT 0xF84107E4             // ldr x4, [sp], #16
    EMIT 0xF84107E3             // ldr x3, [sp], #16

    mov x26, #0
    cbz x25, 4f
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
5:
    cmp x20, x25
    b.hs 6f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldp w0, w2, [x2]            // slot and type in the parent
    mov w1, #9
    bl .Lemit_load_typed_reg
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    EMIT 0x910003E2             // mov x2, sp
    b 7f
4:
    EMIT 0xD2800002             // mov x2, #0
7:
    EMIT 0xAA1303E0             // mov x0, x19 (group)
    bl .Lcur_word
    mov x1, x21
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    EMIT 0x10000001             // adr x1, thunk
    adrp x0, _rush_par_chunks_mut@GOTPAGE
    ldr x0, [x0, _rush_par_chunks_mut@GOTPAGEOFF]
    bl .Lemit_call_abs
    cbz x26, 8f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
.Lpcm_done:
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #PAR_FRAME
    mov w0, #TY_INT
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse w0_expected_argc GP args, pop into x0..x_{n-1}, call x1_fn.
// w2 = signature: one nibble per argument, low nibble first, either a
// value type (TY_*) or an argument class (SIG_*). Every helper that
// dereferences an argument names its type here, so a number can never
// reach the runtime as a buffer or string address.
.Lemit_checked_gp:
    stp x29, x30, [sp, #-64]!
    str x24, [sp, #48]
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    lsr w9, w0, #16
    str w9, [sp, #56]
    and w20, w0, #255           // expected argc
    mov w23, w2
    mov x21, x1                 // target fn ptr
    bl .Lcur_word
    mov x24, x0
    mov w22, #0                 // parsed count
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr w9, [sp, #56]
    lsr w9, w9, w22
    tbz w9, #0, 11f
    tbz w0, #13, 11f
    mov x1, #-1
    RUSH_REJECT
11:
    cbz w23, .Lgp_coerce        // past the signature: a plain number slot
    and w1, w23, #15
    lsr w23, w23, #4
    bic w9, w0, #TY_CONST
    cmp w1, #SIG_NUM
    b.eq .Lgp_num
    cmp w1, #SIG_BUF
    b.eq .Lgp_any_buf
    cmp w1, #SIG_BUF64
    b.eq .Lgp_buf64
    cmp w9, w1
    b.eq .Lgp_typed
    b .Lgp_invalid_ref
.Lgp_any_buf:
    cmp w9, #TY_F32_BUF
    b.eq .Lgp_typed
    cmp w9, #TY_U8_BUF
    b.eq .Lgp_typed
.Lgp_buf64:
    cmp w9, #TY_I64_BUF
    b.eq .Lgp_typed
    cmp w9, #TY_F64_BUF
    b.ne .Lgp_invalid_ref
.Lgp_typed:
    bl .Lemit_push
    b .Lgp_arg_done
.Lgp_num:
    cmp w9, #TY_FLOAT
    b.hi .Lgp_invalid_ref
    mov w0, w9
.Lgp_coerce:
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lgp_invalid_ref
    cmp w0, #TY_FLOAT
    b.ne 10f
    EMIT 0x9E780000             // fcvtzs x0, d0
    b 10f
.Lgp_invalid_ref:
    RUSH_ERR ERR_TYPE_MISMATCH
10:
    mov w0, #TY_INT
    bl .Lemit_push
.Lgp_arg_done:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w22, w20
    b.eq 3f
    mov x0, #-1
    RUSH_REJECT
    b 5f
3:
    cbz w20, 5f
    bl .Lcur_word
    bl .Lgp_compact_args
    cbnz w0, 5f
    mov w22, w20
4:
    cbz w22, 5f
    sub w22, w22, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w22
    bl .Lemit
    b 4b
5:
    mov x0, x21
    bl .Lemit_local_call
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldr x24, [sp, #48]
    ldp x29, x30, [sp], #64
    ret

// Lower pure local/field loads and small constants into the final GP
// argument registers. Verify the complete expression first. Anything
// with calls, conversions, relocations, branches or side effects keeps
// the original left-to-right stack evaluation.
.Lgp_compact_args:
    cmp w20, #8
    b.hi .Lgp_keep
    cmp x0, x24
    b.ls .Lgp_keep
    ldr x1, [x19, #COMP_CODE]
    add x2, x1, x24, lsl #2
    add x3, x1, x0, lsl #2
    mov x4, x2
    mov w5, #0
    movz w6, #0xF81F, lsl #16
    movk w6, #0x0FE0            // push x0
    movz w7, #0xF840, lsl #16
    movk w7, #0x03A0            // ldur x0, [x29, #simm9]
    mov w8, #0xF9400000         // ldr x0, [x0, #imm12*8]
    mov w9, #0xD2800000         // movz x0, #imm16
.Lgp_load:
    cmp x4, x3
    b.hs .Lgp_keep
    ldr w10, [x4], #4
    bic w11, w10, #0x1FF000
    cmp w11, w7
    b.eq .Lgp_field
    bic w11, w10, #0x1FFFE0
    cmp w11, w9
    b.ne .Lgp_keep
.Lgp_field:
    cmp x4, x3
    b.hs .Lgp_keep
    ldr w10, [x4], #4
    cmp w10, w6
    b.eq .Lgp_next_arg
    bic w11, w10, #0x3FFC00
    cmp w11, w8
    b.eq .Lgp_field
    b .Lgp_keep
.Lgp_next_arg:
    add w5, w5, #1
    cmp w5, w20
    b.lo .Lgp_load
    cmp x4, x3
    b.ne .Lgp_keep
    mov w5, #0
    mov x4, x2
.Lgp_write:
    ldr w10, [x4], #4
    orr w10, w10, w5
    str w10, [x2], #4
.Lgp_deref:
    ldr w10, [x4], #4
    cmp w10, w6
    b.eq .Lgp_step
    orr w10, w10, w5
    orr w10, w10, w5, lsl #5
    str w10, [x2], #4
    b .Lgp_deref
.Lgp_step:
    add w5, w5, #1
    cmp w5, w20
    b.lo .Lgp_write
    sub x0, x0, x20
    ldr x1, [x19, #COMP_IS_FN]
    cbz x1, 1f
    str x0, [x19, #COMP_FN_LEN]
    b 2f
1:
    str x0, [x19, #COMP_MAIN_LEN]
2:
    mov w0, #1
    ret
.Lgp_keep:
    mov w0, #0
    ret

// Check if type w0 is inherently deeply immutable (scalars, str, chan, atomic_i64,
// or readonly structs / enums / tuples whose reachable fields are all inherently immutable).
// Returns w0 = 1 if inherently immutable, 0 otherwise.
.Lis_inherently_immutable:
    mov w1, #16
.Lis_inherently_immutable_rec:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov w20, w0
    mov w21, w1
    tst w20, #(TY_ARRAY | TY_TASK)
    b.ne .Lii_no
    bic w20, w20, #TY_CONST
    cmp w20, #TY_STRUCT_BASE
    b.hs .Lii_struct
    cmp w20, #TY_F32_BUF
    b.eq .Lii_no
    sub w9, w20, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Lii_no
    b .Lii_yes
.Lii_struct:
    cbz w21, .Lii_no
    sub w9, w20, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_MUTEX_OFF]
    cbnz w9, .Lii_yes
    ldr w9, [x22, #SDEF_IS_CONST_OFF]
    ldr w10, [x22, #SDEF_IS_ENUM_OFF]
    ldr w11, [x22, #SDEF_IS_TUPLE_OFF]
    orr w9, w9, w10
    orr w9, w9, w11
    cbz w9, .Lii_no
    ldr w23, [x22, #SDEF_NFIELDS_OFF]
    ldr w25, [x22, #SDEF_VPAY_MASK_OFF]
    mov w24, #0
1:
    cmp w24, w23
    b.hs .Lii_yes
    ldr w9, [x22, #SDEF_IS_ENUM_OFF]
    cbz w9, 2f
    lsr w10, w25, w24
    tbz w10, #0, 3f             // skip unit variant
2:
    add x4, x22, #SDEF_FIELDS_OFF
    lsl x5, x24, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]
    tbnz w0, #13, 3f            // already TY_CONST
    sub w1, w21, #1
    bl .Lis_inherently_immutable_rec
    cbz w0, .Lii_no
3:
    add w24, w24, #1
    b 1b
.Lii_yes:
    mov w0, #1
    b .Lii_ret
.Lii_no:
    mov w0, #0
.Lii_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Check if type w0 is safe to share/copy without moving (TY_CONST or inherently immutable).
// TY_TASK (bit 14) is single-owner unless impossible; always non-shareable.
.Lis_shareable:
    tbnz w0, #14, 1f
    tbnz w0, #13, 2f
    b .Lis_inherently_immutable
1:
    mov w0, #0
    ret
2:
    mov w0, #1
    ret

// Propagate TY_CONST from container type w1 onto inner type w0.
// Only non-inherently-immutable reference types get TY_CONST (scalars, Vec3,
// chan, atomic_i64, Task, and already-const types stay unchanged).
.Lpropagate_const:
    tbz w1, #13, 9f
    tbnz w0, #13, 9f
    tbnz w0, #14, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lis_inherently_immutable
    cbnz w0, 1f
    orr w0, w20, #TY_CONST
    b 2f
1:
    mov w0, w20
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret
