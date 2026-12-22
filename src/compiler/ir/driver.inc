// =========================================================================
// Entry point. .Lir_loop compiles the loop at the cursor with the one-pass
// generator and then tries to replace its words. The first pass has already
// reported every error and fixed the types of all locals, so this one only
// ever has to decide between "understood completely" and "leave it".
// =========================================================================

// Frame of .Lir_loop below its saved registers
#define D_WORD                  0       // first code word of the loop
#define D_NPATCH                8       // counters the replaced words advanced
#define D_AOT_COUNT             16
#define D_NRELOCS               24
#define D_ISLANDS               32
#define D_REDUCTIONS            40
#define D_SCOPE                 48
#define D_POS                   56
#define D_FN_HIGH               64
#define D_SHADOWS               72
#define D_TYPES                 80      // u32[64]
#define D_CALLSEQ               336     // plain calls and specializations before the loop
#define D_NSPECS                344
#define D_SIZE                  352

// Unlabelled loop statement at the cursor; w0 = its keyword token
.Lir_loop:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    sub sp, sp, #D_SIZE
    mov w20, w0
    bl .Lcur_word
    str x0, [sp, #D_WORD]
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    ldr x10, [x19, #COMP_AOT_COUNT]
    stp x9, x10, [sp, #D_NPATCH]
    ldr x9, [x19, #COMP_NRELOCS]
    ldr x10, [x19, #COMP_ISLAND_COUNT]
    stp x9, x10, [sp, #D_NRELOCS]
    ldr x9, [x19, #COMP_REDUCTIONS]
    ldr x10, [x19, #COMP_SCOPE_N]
    stp x9, x10, [sp, #D_REDUCTIONS]
    ldr x9, [x19, #COMP_POS]
    ldr x11, [x19, #COMP_FN_HIGH]
    stp x9, x11, [sp, #D_POS]
    ldr x9, [x19, #COMP_SHADOW_SEQ]
    str x9, [sp, #D_SHADOWS]
    ldr x9, [x19, #COMP_CALL_SEQ]
    ldr x11, [x19, #COMP_NSPECS]
    stp x9, x11, [sp, #D_CALLSEQ]
    ldr x11, [x19, #COMP_SCOPE_PTR]
    add x12, sp, #D_TYPES
1:
    cbz x10, 2f
    sub x10, x10, #1
    add x9, x11, x10, lsl #5
    ldr w9, [x9, #LOC_TY_OFF]
    cmp x10, #64
    b.hs 1b
    str w9, [x12, x10, lsl #2]
    b 1b
2:
    mov x0, #0                  // no label
    cmp w20, #TOK_KW_FOR
    b.eq 3f
    cmp w20, #TOK_KW_LOOP
    b.eq 4f
    bl .Lparse_while
    b 5f
3:
    bl .Lparse_for
    b 5f
4:
    bl .Lparse_loop
5:
#ifdef IR_OFF                   // the reference compiler of make test-loop-registers
    b .Lil_leave
#endif
    // Where the replacement is allowed at all
    ldr x9, [x19, #COMP_ERR]
    ldr x10, [x19, #COMP_DEBUG]
    ldr x11, [x19, #COMP_SESSION]
    orr x9, x9, x10
    orr x9, x9, x11
    cbnz x9, .Lil_leave
    ldr x9, [x19, #COMP_IS_FN]
    cbnz x9, 6f
55:
    // A program that ends with the loop returns whatever the loop left in x0
    mov w20, #0
56:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, .Lil_leave
    ldr w9, [x0, #TOK_KIND_OFF]
    cbz w9, .Lil_leave          // end of the source
    add w20, w20, #1
    IS_ONE_OF w9, TOK_RBRACE, TOK_SEMI
    b.eq 56b
6:
    ldr x9, [x19, #COMP_ISLAND_COUNT]
    ldr x10, [sp, #D_ISLANDS]
    cmp x9, x10
    b.ne .Lil_leave
    ldr x9, [x19, #COMP_REDUCTIONS]
    ldr x10, [sp, #D_REDUCTIONS]
    cmp x9, x10
    b.ne .Lil_leave
    // A name the loop took over for another type is retired by now: the
    // second parse would find the outer variable under it.
    ldr x9, [x19, #COMP_SHADOW_SEQ]
    ldr x10, [sp, #D_SHADOWS]
    cmp x9, x10
    b.ne .Lil_leave
    ldr x9, [x19, #COMP_SCOPE_N]
    cmp x9, #64
    b.hi .Lil_leave
    ldr x10, [sp, #D_SCOPE]
    ldr x11, [x19, #COMP_SCOPE_PTR]
    add x12, sp, #D_TYPES
7:
    cbz x10, 8f
    sub x10, x10, #1
    add x9, x11, x10, lsl #5
    ldr w9, [x9, #LOC_TY_OFF]
    ldr w13, [x12, x10, lsl #2]
    cmp w9, w13
    b.eq 7b
    b .Lil_leave
8:
    mov w0, #0
.Lil_again:
    bl .Lil_start
    bl .Lirp_stmt
    ldr x9, [x19, #COMP_POS]
    ldr x10, [x28, #IR_POS_END]
    cmp x9, x10
    b.ne .Lir_bail
    ldr x9, [x28, #IR_CURBLK]
    IR_BLOCK x10, x9
    ldrb w11, [x10, #B_DEAD]
    cbnz w11, 9f
    mov w11, #BT_END
    strb w11, [x10, #B_TERM]
    str x9, [x28, #IR_ENDBLK]
9:
    bl .Lir_find_liveout
    bl .Lir_simplify
    bl .Lir_mark
    bl .Lir_unescaped
    bl .Lir_select_insns
    bl .Lir_mark
    bl .Lir_place
    bl .Lir_check_waits
    bl .Lir_allocate
    bl .Lir_plan_versions
    bl .Lir_emit
    bl .Lir_commit
    ldr x9, [x19, #COMP_DISASM]
    ldr x10, [x28, #IR_SPILLED]
    tst x9, x10
    b.eq .Lil_leave
    ldr x0, [sp, #D_POS]
    bl .Lil_line_col
    cbz x0, .Lil_leave
    mov x22, x0
    mov x23, x1
    adrp x1, .Ls_loop_at@PAGE
    add x1, x1, .Ls_loop_at@PAGEOFF
    bl .Lil_write_place
    mov w0, #1
    adrp x1, .Ls_loop_spilled@PAGE
    add x1, x1, .Ls_loop_spilled@PAGEOFF
    bl _rush_write_cstr
.Lil_leave:
    add sp, sp, #D_SIZE
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Not a nest for this backend: whatever was understood so far is dropped.
// Reached by a branch from any depth.
.Lir_bail:
    ldr x9, [x28, #IR_SP]
    mov sp, x9
    ldr x9, [x28, #IR_POS_END]
    ldr x21, [x19, #COMP_POS]   // how far this attempt got
    str x9, [x19, #COMP_POS]
    ldr x0, [x28, #IR_ATTEMPT]
    ldr x9, [x28, #IR_SHORT]
    ldr x10, [x19, #COMP_REG_LOCALS]
    cbz x9, 1f
    cbnz x10, .Lil_spill               // a function has them in the pool already
    tbnz w0, #1, .Lil_spill
    orr w0, w0, #ATTEMPT_BORROW
    b .Lil_again
.Lil_spill:
    tbnz w0, #2, 1f
    orr w0, w0, #ATTEMPT_SPILL
    b .Lil_again
1:
    ldr x9, [x28, #IR_INLINED]
    cbz x9, .Lil_report
    // A function written out in place may be what did not fit: once more,
    // with every call left a call
    mov w0, #ATTEMPT_NOINLINE
    b .Lil_again

// --disasm says which loops stayed with the first pass and where the last
// attempt stopped. x21 = its cursor.
.Lil_report:
    ldr x9, [x19, #COMP_DISASM]
    cbz x9, .Lil_leave
    ldr x0, [sp, #D_POS]
    bl .Lil_line_col
    cbz x0, .Lil_leave          // a loop of a library module
    mov x22, x0
    mov x23, x1
    adrp x1, .Ls_loop_at@PAGE
    add x1, x1, .Ls_loop_at@PAGEOFF
    bl .Lil_write_place
    ldr x9, [x28, #IR_POS_END]
    cmp x21, x9
    b.hs 1f
    mov x0, x21
    bl .Lil_line_col
    cbz x0, 1f
    mov x22, x0
    mov x23, x1
    adrp x1, .Ls_loop_stop@PAGE
    add x1, x1, .Ls_loop_stop@PAGEOFF
    bl .Lil_write_place
    adrp x1, .Ls_disasm_nl@PAGE
    add x1, x1, .Ls_disasm_nl@PAGEOFF
    b 2f
1:
    adrp x1, .Ls_loop_fit@PAGE
    add x1, x1, .Ls_loop_fit@PAGEOFF
2:
    mov w0, #1
    bl _rush_write_cstr
    b .Lil_leave

// x1 = text, then x22 ":" x23
.Lil_write_place:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x22
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Ls_loop_colon@PAGE
    add x1, x1, .Ls_loop_colon@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x23
    bl _rush_write_u64
    ldp x29, x30, [sp], #16
    ret

// x0 = token index -> x0 = line, x1 = column in the program's own source,
// or x0 = 0 for a token that comes from somewhere else
.Lil_line_col:
    ldr x9, [x19, #COMP_TOKS]
    add x9, x9, x0, lsl #5
    ldr x10, [x9, #TOK_PTR_OFF]
    ldr x9, [x19, #COMP_SRC_PTR]
    ldr x11, [x19, #COMP_SRC_LEN]
    sub x10, x10, x9            // byte offset
    mov x0, #0
    cmp x10, x11
    b.hs 3f
    mov x0, #1
    mov x1, #1
1:
    cbz x10, 3f
    ldrb w12, [x9], #1
    sub x10, x10, #1
    cmp w12, #'\n'
    b.eq 2f
    and w12, w12, #0xC0
    cmp w12, #0x80              // continuation bytes take no column
    cinc x1, x1, ne
    b 1b
2:
    add x0, x0, #1
    mov x1, #1
    b 1b
3:
    ret

// Empty graph with an entry block, cursor back at the loop. The caller's
// frame is where .Lir_bail returns to. w0 = ATTEMPT_* flags.
.Lil_start:
    add x28, x19, #COMP_IR_OFF
    add x27, x28, #IR_NODES
    str xzr, [x28, #IR_INLINED]
    str x0, [x28, #IR_ATTEMPT]
    str xzr, [x28, #IR_SHORT]
    str xzr, [x28, #IR_SPILLED]
    str xzr, [x28, #IR_SPILL_SLOTS]
    str xzr, [x28, #IR_PUSHED]
    mov x9, sp
    str x9, [x28, #IR_SP]
    stp x29, x30, [sp, #-16]!
    add x10, x9, #D_SIZE
    ldr x11, [x19, #COMP_POS]
    str x11, [x28, #IR_POS_END]
    ldr x11, [x9, #D_POS]
    str x11, [x19, #COMP_POS]
    ldr x11, [x9, #D_CALLSEQ]
    str x11, [x28, #IR_CALLSEQ]
    str xzr, [x28, #IR_NCALLS]
    str xzr, [x28, #IR_NARGS]
    ldr x11, [x9, #D_SCOPE]
    str x11, [x28, #IR_SCOPE0]
    mov x12, #-1
    lsl x12, x12, x11
    cmp x11, #64
    csel x12, xzr, x12, eq
    mvn x12, x12                // locals that already have a value
    str x12, [x28, #IR_DECLARED]
    // Ids start at 1: zero means "none" everywhere
    mov x9, #1
    stp x9, x9, [x28, #IR_NNODES]
    stp x9, x9, [x28, #IR_NSNAPS]
    stp xzr, x9, [x28, #IR_NPHIOPS]
    stp xzr, xzr, [x28, #IR_CURBLK]
    stp xzr, xzr, [x28, #IR_JT]
    stp xzr, xzr, [x28, #IR_FMUL]
    stp xzr, xzr, [x28, #IR_CONT]
    stp xzr, xzr, [x28, #IR_LIVEOUT]
    str xzr, [x28, #IR_CHECKS]
    movi v0.2d, #0
    add x9, x28, #IR_CUR
    mov w10, #(IR_SNAP_SIZE / 32)
1:
    stp q0, q0, [x9], #32
    subs w10, w10, #1
    b.ne 1b
    add x9, x28, #IR_HASH
    mov w10, #(IR_HASH_SIZE * 2 / 64)
2:
    stp q0, q0, [x9]
    stp q0, q0, [x9, #32]
    add x9, x9, #64
    subs w10, w10, #1
    b.ne 2b
    bl .Lir_block
    str x0, [x28, #IR_CURBLK]
    ldp x29, x30, [sp], #16
    ret

// Which assigned locals must reach their home. Those that existed before the
// loop always do. A name first bound inside it stays visible to the rest of
// the function, so the tokens that follow are searched for it.
#define LIVEOUT_WINDOW          4096    // tokens searched before assuming a use
.Lir_find_liveout:
    IR_ENTER
    stp x26, xzr, [sp, #-16]!
    ldr x21, [x28, #IR_DECLARED]
    ldr x9, [x28, #IR_SCOPE0]
    mov x10, #-1
    lsl x10, x10, x9
    cmp x9, #64
    csel x10, xzr, x10, eq      // locals of the loop
    ldr x9, [x28, #IR_ASSIGNED]
    and x22, x9, x10            // candidates
    bic x21, x9, x10            // known to live on
    ldr x9, [x28, #IR_POS_END]
    ldr x10, [x19, #COMP_TOKS]
    add x20, x10, x9, lsl #5
    mov w23, #0                 // brace depth relative to the loop
    mov w24, #0                 // lowest so far
    mov w25, #LIVEOUT_WINDOW
    mov w26, #0                 // a jump may skip what follows
1:
    cbz x22, .Lfl_done
    ldr w9, [x20, #TOK_KIND_OFF]
    cbz w9, .Lfl_done
    subs w25, w25, #1
    b.eq .Lfl_all
    cmp w9, #TOK_IDENT
    b.eq 4f
    cmp w9, #TOK_LBRACE
    cinc w23, w23, eq
    cmp w9, #TOK_RBRACE
    csetm w10, eq
    add w23, w23, w10
    cmp w23, w24
    csel w24, w23, w24, lt
    IS_ONE_OF w9, TOK_KW_BREAK, TOK_KW_CONTINUE
    csinc w26, w26, wzr, ne
    cmp w9, #TOK_STRING
    b.eq 6f
    cmp w9, #TOK_KW_FN
    b.ne 2f
    ldr w10, [x20, #TOK_SIZE]
    ldr x11, [x19, #COMP_IS_FN]
    cmp w10, #TOK_IDENT
    ccmp x11, #0, #4, eq
    b.ne .Lfl_done              // the next function has names of its own
2:
    add x20, x20, #TOK_SIZE
    b 1b
4:
    ldur w9, [x20, #-TOK_SIZE]
    cmp w9, #TOK_DOT
    b.eq 2b                     // a field
    mov x0, x20
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 2b
    ldr w10, [x0, #LOC_SLOT_OFF]
    mov x11, #1
    lsl x11, x11, x10
    tst x22, x11
    b.eq 2b
    ldur w9, [x20, #-TOK_SIZE]
    ldr w10, [x20, #TOK_SIZE]
    cmp w9, #TOK_KW_LET
    ccmp w9, #TOK_KW_MUT, #4, ne
    ccmp w10, #TOK_KW_IN, #4, ne
    b.ne 5f
    // Bound again: always before later reads when no jump gets around it
    cmp w23, w24
    ccmp w26, #0, #0, eq
    b.ne 2b
    bic x22, x22, x11
    b 2b
5:
    orr x21, x21, x11
    bic x22, x22, x11
    b 2b
6:
    // Interpolated names are part of the text
    ldr w10, [x20, #TOK_LEN_OFF]
    ldr x11, [x20, #TOK_PTR_OFF]
7:
    cbz w10, 2b
    sub w10, w10, #1
    ldrb w12, [x11, w10, uxtw]
    cmp w12, #'{'
    b.ne 7b
.Lfl_all:
    orr x21, x21, x22
.Lfl_done:
    str x21, [x28, #IR_LIVEOUT]
    // What a dead local of the loop holds on entry is nobody's business
    mov w20, #1
8:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 9f
    IR_NODE x10, x20
    add w20, w20, #1
    ldrb w9, [x10, #N_OP]
    cmp w9, #IR_LIVEIN
    b.ne 8b
    ldr x9, [x10, #N_IMM]
    ldr x11, [x28, #IR_SCOPE0]
    cmp x9, x11
    b.lo 8b
    lsr x12, x21, x9
    tbnz x12, #0, 8b
    ldrb w9, [x10, #N_TY]
    add w9, w9, #IR_CONST       // IR_FCONST for a float
    strb w9, [x10, #N_OP]
    str xzr, [x10, #N_IMM]
    b 8b
9:
    ldp x26, xzr, [sp], #16
    IR_LEAVE

// Put the finished words where the first version starts. x26 = their end,
// sp = the frame of .Lir_loop.
//
// A function the first pass compiled on the way lies inside the first
// version, or left its own records behind. Then that version stays as it
// is, its first word becomes a jump, and the new one follows it.
.Lir_commit:
    mov x24, sp
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x9, x28, #IR_OUT
    sub x20, x26, x9
    lsr x20, x20, #2            // length in words
    ldr x21, [x24, #D_WORD]     // where the new words go
    ldr x22, [x24, #D_NPATCH]   // records the first version leaves behind
    ldr x27, [x24, #D_NRELOCS]
    ldr x9, [x19, #COMP_NSPECS]
    ldr x10, [x24, #D_NSPECS]
    subs x26, x9, x10           // 0 = the first version goes
    b.eq 1f
    // Nothing may still want to patch the word that becomes the jump
    ldr x9, [x19, #COMP_NRELOCS]
    mov x10, #COMP_RELOCS_OFF
    add x10, x19, x10
11:
    cmp x27, x9
    b.hs 12f
    add x11, x10, x27, lsl #5
    ldr x11, [x11, #RELOC_PATCH_OFF]
    add x27, x27, #1
    cmp x11, x21
    b.ne 11b
    b .Lir_bail
12:
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    ldr x10, [x19, #COMP_FN_RET_PATCH_PTR]
13:
    cmp x22, x9
    b.hs 14f
    ldr x11, [x10, x22, lsl #3]
    add x22, x22, #1
    cmp x11, x21
    b.ne 13b
    b .Lir_bail
14:
    bl .Lcur_word
    mov x21, x0
1:
    // Everything that can fail is checked before the first word moves
    ldr x9, [x19, #COMP_IS_FN]
    mov w10, #FN_REGION_START_WORD
    mov w11, #MAX_CODE_WORDS
    cmp x9, #0
    csel w10, w10, w11, eq
    add x9, x21, x20
    add x9, x9, #64
    cmp x9, x10
    b.hs .Lir_bail
    ldr x23, [x28, #IR_NFIX]
    add x25, x28, #IR_FIX
    mov x9, #0
    mov x12, x22
    mov x13, x27
2:
    cmp x9, x23
    b.hs 3f
    add x10, x25, x9, lsl #3
    ldr w10, [x10, #4]
    mov w11, #FIX_RET
    cmp w10, w11
    cinc x12, x12, eq
    add x13, x13, x10, lsr #16  // FIX_CALL
    add x9, x9, #1
    b 2b
3:
    cmp x12, #MAX_RETURNS
    b.hi .Lir_bail
    cmp x13, #MAX_RELOCS
    b.hi .Lir_bail
    cbz x26, 4f
    ldr x0, [x24, #D_WORD]
    mov x1, x21
    mov w2, #0
    bl .Lpatch_word
    b 5f
4:
    str x22, [x19, #COMP_FN_RET_NPATCH]
    ldr x9, [x24, #D_AOT_COUNT]
    str x9, [x19, #COMP_AOT_COUNT]
    str x27, [x19, #COMP_NRELOCS]
    ldr x9, [x19, #COMP_IS_FN]
    mov x10, #COMP_MAIN_LEN
    mov x11, #COMP_FN_LEN
    cmp x9, #0
    csel x10, x10, x11, eq
    str x21, [x19, x10]
    ldr x9, [x24, #D_FN_HIGH]   // the first version leaves nothing behind
    str x9, [x19, #COMP_FN_HIGH]
5:
    add x26, x28, #IR_OUT
3:
    cbz x20, 4f
    ldr w0, [x26], #4
    sub x20, x20, #1
    lsr w9, w0, #16
    ldr x10, [x19, #COMP_AOT]
    cmp w9, #AOT_CALL
    ccmp x10, #0, #4, eq
    b.ne 31f
    bl .Lemit
    b 3b
31:
    // No instruction looks like this word: .Lia_helper left it
    and w10, w0, #0xFFFF
    adrp x0, _rush_jit_struct_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_struct_alloc@GOTPAGEOFF]
    cbz w10, 32f
    sub w10, w10, #1
    adrp x0, .Lleaves@PAGE
    add x0, x0, .Lleaves@PAGEOFF
    lsl w10, w10, #LEAF_SIZE_LOG2
    ldr x0, [x0, w10, uxtw]
32:
    bl .Laot_call
    b 3b
4:
    ldr x9, [x28, #IR_TRAP]
    cbz x9, 5f
    bl .Lcur_word
    str x0, [x28, #IR_TRAP]
    adrp x0, _rush_asm_div_zero@GOTPAGE
    ldr x0, [x0, _rush_asm_div_zero@GOTPAGEOFF]
    bl .Lemit_local_call
5:
    cbz x23, 8f
    sub x23, x23, #1
    ldr x9, [x25], #8
    lsr x10, x9, #32
    ubfx x9, x9, #2, #30
    add x0, x21, x9             // word of the branch
    tbnz w10, #16, 75f          // FIX_CALL
    mov w11, #FIX_END
    subs w10, w10, w11
    b.lo 5b                     // between blocks: done already
    b.eq 7f
    cmp w10, #(FIX_TRAP - FIX_END)
    b.eq 6f
    ldr x10, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x11, [x19, #COMP_FN_RET_NPATCH]
    str x0, [x10, x11, lsl #3]
    add x11, x11, #1
    str x11, [x19, #COMP_FN_RET_NPATCH]
    b 5b
75:
    and x1, x10, #0xFFFF
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    b 5b
6:
    ldr x1, [x28, #IR_TRAP]
    mov w2, #1
    bl .Lpatch_word
    b 5b
7:
    str x0, [sp, #-16]!
    bl .Lcur_word
    mov x1, x0
    ldr x0, [sp], #16
    mov w2, #0
    bl .Lpatch_word
    b 5b
8:
    // Peepholes of the one-pass generator stop here
    bl .Lcur_word
    ldr x9, [x19, #COMP_IS_FN]
    cbnz x9, 9f
    str x0, [x19, #COMP_ASM_END_MAIN]
    str x0, [x19, #COMP_BR_TARGET_MAIN]
    b 10f
9:
    str x0, [x19, #COMP_ASM_END_FN]
    str x0, [x19, #COMP_BR_TARGET_FN]
10:
    // A loop that ends a block is its value: zero, as after a failed test
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.ne 11f
    EMIT 0xD2800000             // mov x0, #0
11:
    ldp x29, x30, [sp], #16
    ret
