// =========================================================================
// Symbol Table: Locals, Captures, FnDef, FnSpec
// =========================================================================

// Find token x0_tok in locals array (x1_arr, x2_count), searching top-down
// Returns x0 = LocalEntry* or 0 (leaf, zero stack frame)
.Lfind_local_in:
    cbz x2, 3f
    ldr x6, [x0, #TOK_VAL_OFF]
    ldr w7, [x0, #TOK_LEN_OFF]
    ldr x8, [x0, #TOK_PTR_OFF]
    lsl x9, x2, #5
    add x9, x1, x9
1:
    sub x9, x9, #LOC_SIZE
    ldr x10, [x9, #LOC_HASH_OFF]
    cmp x10, x6
    b.ne 2f
    ldr w10, [x9, #LOC_LEN_OFF]
    cmp w10, w7
    b.ne 2f
    ldr x11, [x9, #LOC_PTR_OFF]
    mov x12, x8
    uxtw x13, w7
    cmp x13, #8
    b.lo 4f
11:
    ldr x14, [x11], #8
    ldr x15, [x12], #8
    cmp x14, x15
    b.ne 2f
    sub x13, x13, #8
    cmp x13, #8
    b.hs 11b
4:
    tbz x13, #2, 5f
    ldr w14, [x11], #4
    ldr w15, [x12], #4
    cmp w14, w15
    b.ne 2f
5:
    tbz x13, #1, 6f
    ldrh w14, [x11], #2
    ldrh w15, [x12], #2
    cmp w14, w15
    b.ne 2f
6:
    tbz x13, #0, 7f
    ldrb w14, [x11]
    ldrb w15, [x12]
    cmp w14, w15
    b.ne 2f
7:
    mov x0, x9
    ret
2:
    cmp x9, x1
    b.ne 1b
3:
    mov x0, #0
    ret

// Helpers for flow-sensitive move/freeze tracking over up to 64 locals.
// Return x0 = bitmask of active (non-retired) slots in current scope.
.Lactive_locals_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, #0
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr x6, [x5, #LOC_HASH_OFF]
    cbnz x6, 3f
    ldr w6, [x5, #LOC_LEN_OFF]
    cbz w6, 4f
3:
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
4:
    add x3, x3, #1
    b 1b
2:
    ret

// Return x0 = bitmask of LOC_MOVED_BIT across current scope [0..COMP_SCOPE_N-1].
.Lsave_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, #0
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w6, [x5, #LOC_MUT_OFF]
    tbz w6, #1, 3f
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
3:
    add x3, x3, #1
    b 1b
2:
    ret

// Restore LOC_MOVED_BIT across current scope from bitmask x0 (preserving LOC_MUT_BIT).
.Lrestore_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w6, [x5, #LOC_MUT_OFF]
    bic w6, w6, #LOC_MOVED_BIT
    lsr x7, x0, x3
    and w7, w7, #1
    orr w6, w6, w7, lsl #1
    str w6, [x5, #LOC_MUT_OFF]
    add x3, x3, #1
    b 1b
2:
    ret

// OR LOC_MOVED_BIT across current scope with bitmask x0 (preserving existing bits).
.Lmerge_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    lsr x7, x0, x3
    tbz x7, #0, 3f
    ldr w6, [x5, #LOC_MUT_OFF]
    orr w6, w6, #LOC_MOVED_BIT
    str w6, [x5, #LOC_MUT_OFF]
3:
    add x3, x3, #1
    b 1b
2:
    ret

// Flow-sensitive declarations. A local can be read only where every path
// has declared it. Where a block, a loop, a match or an if-let ends, what it
// declared is undeclared again (LOC_UNDECL_BIT): the name and the slot stay,
// a read is E015. What both arms of an if/else statement declare is declared
// after it.

// Return x0 = bitmask of the slots declared on every path to this point,
// all ones where the point cannot be reached.
.Ldeclared_mask:
    ldr x0, [x19, #COMP_FLOW_EXIT]
    cbnz x0, 4f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 3f
    add x5, x1, x3, lsl #5
    ldr x6, [x5, #LOC_HASH_OFF]
    ldr w7, [x5, #LOC_LEN_OFF]
    orr x6, x6, x7
    cbz x6, 2f                  // retired
    ldr w6, [x5, #LOC_MUT_OFF]
    tbnz w6, #2, 2f
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
2:
    add x3, x3, #1
    b 1b
3:
    ret
4:
    mov x0, #-1
    ret

// Undeclare every local outside bitmask x0. A slot that took a name over
// for another type (COMP_SHADOWS) is retired, so the name is its owner's again.
.Lundeclare_outside:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x4, [x19, #COMP_SHADOWS]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 3f
    lsr x7, x0, x3
    tbnz x7, #0, 2f
    add x5, x1, x3, lsl #5
    ldr w6, [x5, #LOC_MUT_OFF]
    orr w6, w6, #LOC_UNDECL_BIT
    str w6, [x5, #LOC_MUT_OFF]
    lsr x7, x4, x3
    tbz x7, #0, 2f
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
    mov x7, #1
    lsl x7, x7, x3
    bic x4, x4, x7
2:
    add x3, x3, #1
    b 1b
3:
    str x4, [x19, #COMP_SHADOWS]
    ret

// Declare the locals in bitmask x0.
.Ldeclare_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 3f
    lsr x7, x0, x3
    tbz x7, #0, 2f
    add x5, x1, x3, lsl #5
    ldr w6, [x5, #LOC_MUT_OFF]
    bic w6, w6, #LOC_UNDECL_BIT
    str w6, [x5, #LOC_MUT_OFF]
2:
    add x3, x3, #1
    b 1b
3:
    ret

// w0 = slot of a loop counter that is stored before the loop's first test:
// it is declared after the loop as well. Keeps w0.
.Lkeep_after_loop:
    ldr x9, [x19, #COMP_LOOP_KEEP]
    mov x10, #1
    lsl x10, x10, x0
    orr x9, x9, x10
    str x9, [x19, #COMP_LOOP_KEEP]
    ret

// Declare the local named by token x0, if there is one: a statement has
// just assigned it on every path through its block.
.Ldeclare_assigned:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 1f
    ldr w9, [x0, #LOC_MUT_OFF]
    bic w9, w9, #LOC_UNDECL_BIT
    str w9, [x0, #LOC_MUT_OFF]
1:
    ldp x29, x30, [sp], #16
    ret

// A use of a local that some path has not declared: x1 = its name token.
// Keeps x0. Code that cannot be reached uses nothing.
.Lundeclared_use:
    ldr x9, [x19, #COMP_FLOW_EXIT]
    cbnz x9, 2f
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 2f
    ldr x9, [x19, #COMP_TOKS]
    sub x9, x1, x9
    lsr x9, x9, #5
    ldr x10, [x19, #COMP_TOK_CNT]
    cmp x9, x10
    b.lo 1f
    ldr x9, [x19, #COMP_POS]    // not a token of the source
1:
    add x9, x9, #1
    str x9, [x19, #COMP_ERR]
    mov x9, #ERR_UNDECLARED
    str x9, [x19, #COMP_ERR_CODE]
2:
    ret

// A construct that some paths skip, parsed by x9 with x0 as its argument:
// a loop (.Lparse_guarded_loop), a match, an if-let, a scope. What it
// declares is undeclared again where it ends, except the counters a loop
// handed to .Lkeep_after_loop. Returns what the parser returns in w0.
.Lparse_guarded_loop:
    mov x10, #1
    b 0f
.Lparse_guarded:
    mov x10, #0
0:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]
    mov x22, x9
    mov x23, x10
    mov x24, x0
    ldr x25, [x19, #COMP_FLOW_EXIT]
    ldr x21, [x19, #COMP_BLOCK_PRE]
    ldr x26, [x19, #COMP_LOOP_KEEP]
    str xzr, [x19, #COMP_LOOP_KEEP]
    bl .Ldeclared_mask
    mov x20, x0                 // declared before it
    str x20, [x19, #COMP_BLOCK_PRE]
    mov x0, x24
    blr x22
    mov w24, w0
    str x21, [x19, #COMP_BLOCK_PRE]
    str x25, [x19, #COMP_FLOW_EXIT]
    ldr x0, [x19, #COMP_LOOP_KEEP]
    str x26, [x19, #COMP_LOOP_KEEP]
    cmp x23, #0
    csel x0, x0, xzr, ne
    orr x0, x0, x20
    bl .Lundeclare_outside
    bl .Ldeclared_mask          // for an if/else this is an arm of
    str x0, [x19, #COMP_BLOCK_END]
    mov w0, w24
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Capture rhs expression start: returns x0 = start COMP_POS, x1 = cur_tok if TOK_IDENT else 0
.Lcapture_rhs_start:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    mov x1, x0
    b 2f
1:
    mov x1, #0
2:
    ldr x0, [x19, #COMP_POS]
    ldp x29, x30, [sp], #16
    ret

// Auto-move a bare non-shareable identifier parsed between x0_start_pos and COMP_POS.
// x0 = start_pos, x1 = start_tok (or 0), w2 = skip_slot (-1 or dest slot) -> w0 = 0 ok / -1 err
.Ltry_move_bare_ident:
    cbz x1, .Ltmbi_fast_ok
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne .Ltmbi_fast_ok
    mov x0, x1
    mov w1, w2
// Move non-shareable local or captured identifier token x0 (w1 = skip_slot or -1).
.Ltry_move_ident_tok:
    cbz x0, .Ltmbi_fast_ok
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0                 // ident tok
    mov w21, w1                 // skip_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Ltmbi_parent
    mov x22, x0                 // LocalEntry*
    ldr w23, [x22, #LOC_SLOT_OFF]
    cmn w21, #1
    b.eq 1f
    cmp w23, w21
    b.eq .Ltmbi_ok
1:
    ldr w0, [x22, #LOC_TY_OFF]
    bl .Lis_shareable
    cbnz w0, .Ltmbi_ok
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    lsr x9, x9, x23
    tbnz x9, #0, .Ltmbi_err
    ldr w9, [x22, #LOC_MUT_OFF]
    orr w9, w9, #LOC_MOVED_BIT
    str w9, [x22, #LOC_MUT_OFF]
    b .Ltmbi_ok
.Ltmbi_parent:
    ldr x1, [x19, #COMP_PARENT_PTR]
    cbz x1, .Ltmbi_ok
    ldr x2, [x19, #COMP_PARENT_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Ltmbi_ok
    ldr w23, [x0, #LOC_SLOT_OFF]
    ldr w0, [x0, #LOC_TY_OFF]
    bl .Lis_shareable
    cbnz w0, .Ltmbi_ok
    ldr x5, [x19, #COMP_CAP_PTR]
    ldr x6, [x19, #COMP_CAP_N]
    mov x7, #0
2:
    cmp x7, x6
    b.hs .Ltmbi_ok
    lsl x8, x7, #4
    add x9, x5, x8
    ldr w10, [x9, #0]
    cmp w10, w23
    b.eq 3f
    add x7, x7, #1
    b 2b
3:
    mov w10, #1
    str w10, [x9, #12]
    b .Ltmbi_ok
.Ltmbi_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #-1
    b .Ltmbi_ret
.Ltmbi_ok:
    mov w0, #0
.Ltmbi_ret:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltmbi_fast_ok:
    mov w0, #0
    ret

// Check if expression starting at tok_idx x0 is a freshly allocated container/constructor literal.
// Returns w0 = 1 if fresh allocation, 0 otherwise. Does not modify COMP_POS.
.Lis_fresh_alloc_start:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    ldr x20, [x19, #COMP_TOKS]
    ldr x21, [x19, #COMP_TOK_CNT]
    cmp x0, x21
    b.hs .Lifa_no
    lsl x9, x0, #5
    add x22, x20, x9            // tok0
    ldr w9, [x22, #TOK_KIND_OFF]
    cmp w9, #TOK_LBRACE
    b.ne 1f
    // Fresh record literal: `{ ident : ... }`
    add x10, x0, #2
    cmp x10, x21
    b.hs .Lifa_no
    add x11, x22, #TOK_SIZE
    ldr w9, [x11, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Lifa_no
    add x11, x11, #TOK_SIZE
    ldr w9, [x11, #TOK_KIND_OFF]
    cmp w9, #TOK_COLON
    b.eq .Lifa_yes
    b .Lifa_no
1:
    cmp w9, #TOK_LPAREN
    b.ne 2f
    // Fresh tuple literal iff top-level comma inside balanced parens
    add x10, x0, #1
    mov w11, #1                 // paren depth
10:
    cmp x10, x21
    b.hs .Lifa_no
    lsl x12, x10, #5
    ldr w13, [x20, x12]
    cmp w13, #TOK_LPAREN
    b.ne 11f
    add w11, w11, #1
    b 19f
11:
    cmp w13, #TOK_RPAREN
    b.ne 12f
    sub w11, w11, #1
    cbz w11, .Lifa_no
    b 19f
12:
    cmp w13, #TOK_COMMA
    b.ne 19f
    cmp w11, #1
    b.eq .Lifa_yes
19:
    add x10, x10, #1
    b 10b
2:
    cmp w9, #TOK_IDENT
    b.ne .Lifa_no
    add x10, x0, #1
    cmp x10, x21
    b.hs .Lifa_no
    add x11, x22, #TOK_SIZE
    ldr w21, [x11, #TOK_KIND_OFF]
    cmp w21, #TOK_LPAREN
    b.ne 3f
    mov x0, x22
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_array@PAGE
    add x1, x1, .Ls_array@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    b .Lifa_no
3:
    cmp w21, #TOK_LBRACE
    b.eq 4f
    cmp w21, #TOK_LT
    b.ne 5f
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lifa_yes
    b .Lifa_no
4:
    mov x0, x22
    bl .Lfind_struct
    cmp x0, #0
    b.ge .Lifa_yes
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lifa_yes
    b .Lifa_no
5:
    cmp w21, #TOK_DOT
    b.ne .Lifa_no
    mov x0, x22
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbnz x0, .Lifa_no
    mov x0, x22
    bl .Lfind_struct
    cmp x0, #0
    b.lt 6f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lifa_yes
    b .Lifa_no
6:
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lifa_no
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    ldr w9, [x2, #GSDEF_IS_ENUM_OFF]
    cbnz w9, .Lifa_yes
.Lifa_no:
    mov w0, #0
    b .Lifa_ret
.Lifa_yes:
    mov w0, #1
.Lifa_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Add or update local in current scope: x0_tok (can be NULL for anonymous), w1_ty -> returns w0 = slot
.Ladd_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    mov w21, w1
    cbz x20, 1f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, 1f
    ldr w9, [x0, #LOC_TY_OFF]
    cmp w9, w21
    b.eq 10f
    // The name gets another type. Code on the paths around this statement
    // was compiled for the old one, so a local they can still read keeps
    // its slot and the name moves to a new slot above it. A local nobody
    // can read here changes in place; an if/else must not then take it
    // for declared by both arms.
    ldr w10, [x0, #LOC_SLOT_OFF]
    mov x11, #1
    lsl x11, x11, x10
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #2, .Lal_retype
    ldr x12, [x19, #COMP_BLOCK_PRE]
    tst x12, x11
    b.ne .Lal_shadow
.Lal_retype:
    ldr x12, [x19, #COMP_RETYPED]
    orr x12, x12, x11
    str x12, [x19, #COMP_RETYPED]
10:
    str w21, [x0, #LOC_TY_OFF]
    ldr w9, [x19, #COMP_REGION_DEPTH]
    lsl w9, w9, #8
    str w9, [x0, #LOC_MUT_OFF]
    ldr w0, [x0, #LOC_SLOT_OFF]
    b .Lal_clear_outer
.Lal_shadow:
    ldr x12, [x19, #COMP_SHADOW_SEQ]
    add x12, x12, #1
    str x12, [x19, #COMP_SHADOW_SEQ]
    // .Lfind_local_in takes the highest match, so the new slot is the top one
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x1, [x19, #COMP_SCOPE_PTR]
    mov x13, #1                 // takes the name over
    b .Lal_grow
1:
    mov x13, #0
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x1, [x19, #COMP_SCOPE_PTR]
    // Reuse any retired slot (LOC_HASH_OFF == 0 && LOC_LEN_OFF == 0) before growing COMP_SCOPE_N
    mov x7, #0
.Lal_scan:
    cmp x7, x2
    b.hs .Lal_grow
    lsl x3, x7, #5
    add x8, x1, x3
    ldr x9, [x8, #LOC_HASH_OFF]
    cbnz x9, .Lal_scan_next
    ldr w9, [x8, #LOC_LEN_OFF]
    cbnz w9, .Lal_scan_next
    mov x2, x7
    mov x1, x8
    mov w7, #1                  // reused = 1
    b .Lal_prep
.Lal_scan_next:
    add x7, x7, #1
    b .Lal_scan
.Lal_grow:
    cmp x2, #MAX_LOCALS
    b.hs 3f
    lsl x3, x2, #5
    add x1, x1, x3
    mov w7, #0                  // reused = 0
.Lal_prep:
    cbz x20, .Lal_anon
    ldr x4, [x20, #TOK_VAL_OFF]
    ldr x5, [x20, #TOK_PTR_OFF]
    ldr w6, [x20, #TOK_LEN_OFF]
    b .Lal_fill
.Lal_anon:
    mov x4, #1                  // active anon sentinel (retired slots have hash=0, len=0)
    mov x5, #0
    mov w6, #0
.Lal_fill:
    str x4, [x1, #LOC_HASH_OFF]
    str x5, [x1, #LOC_PTR_OFF]
    str w6, [x1, #LOC_LEN_OFF]
    str w21, [x1, #LOC_TY_OFF]
    str w2, [x1, #LOC_SLOT_OFF]
    ldr w9, [x19, #COMP_REGION_DEPTH]
    lsl w9, w9, #8
    str w9, [x1, #LOC_MUT_OFF]
    ldr x9, [x19, #COMP_SHADOWS]
    mov x10, #1
    lsl x10, x10, x2
    bic x9, x9, x10
    lsl x10, x13, x2
    orr x9, x9, x10
    str x9, [x19, #COMP_SHADOWS]
    cbnz w7, 11f
    add x3, x2, #1
    str x3, [x19, #COMP_SCOPE_N]
11:
    mov w0, w2
.Lal_clear_outer:
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    mov x10, #1
    lsl x10, x10, x0
    bic x9, x9, x10
    str x9, [x19, #COMP_LOOP_OUTER_MASK]
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
3:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #0
    b 2b

// Resolve local x0_tok for read (local OR parent capture):
// Returns w0 = slot_or_cap_idx, w1 = ty, w2 = is_capture (0=local, 1=cap), or w1 = -1 if missing
.Lresolve_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 1f
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Lres_miss
    tbz w9, #2, 5f
    mov x1, x20
    bl .Lundeclared_use
5:
    ldr w1, [x0, #LOC_TY_OFF]
    ldr w0, [x0, #LOC_SLOT_OFF]
    mov w2, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    // Try parent scope capture
    ldr x1, [x19, #COMP_PARENT_PTR]
    cbz x1, .Lres_miss
    ldr x2, [x19, #COMP_PARENT_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Lres_miss
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Lres_miss
    tbz w9, #2, 6f
    mov x1, x20
    bl .Lundeclared_use
6:
    ldr w3, [x0, #LOC_SLOT_OFF] // parent slot
    ldr w4, [x0, #LOC_TY_OFF]   // parent ty
    ldr x9, [x19, #COMP_PAR_BORROW_RO]
    cbz x9, 10f
    mov w21, w3
    mov w0, w4
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w4, w0
    mov w3, w21
10:
    // Search COMP_CAP_PTR for existing capture with parent slot w3
    ldr x5, [x19, #COMP_CAP_PTR]
    ldr x6, [x19, #COMP_CAP_N]
    mov x7, #0
2:
    cmp x7, x6
    b.hs 3f
    lsl x8, x7, #4              // CapEntry = 16B: [0]=parent_slot(u32), [4]=ty(u32), [8]=cap_slot(u32)
    ldr w9, [x5, x8]
    cmp w9, w3
    b.ne 4f
    add x9, x5, x8
    ldr w10, [x9, #12]
    cbnz w10, .Lres_miss
    mov w0, w7
    mov w1, w4
    mov w2, #1
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
4:
    add x7, x7, #1
    b 2b
3:
    cmp x6, #32
    b.hs .Lres_miss
    lsl x8, x6, #4
    add x9, x5, x8
    str w3, [x9, #0]
    str w4, [x9, #4]
    str w6, [x9, #8]
    str wzr, [x9, #12]
    add x7, x6, #1
    str x7, [x19, #COMP_CAP_N]
    mov w0, w6
    mov w1, w4
    mov w2, #1
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lres_miss:
    mov w0, #0
    mov w1, #-1
    mov w2, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Input: x0 = tok_idx. Output: w0 = 1 iff COMP_TEST_MODE != 0 and [start, end) contains tok_idx.
// Leaf helper: preserves x19 and all callee-saved registers; clobbers x9..x12.
.Ltok_in_testable_range:
    ldr x9, [x19, #COMP_TEST_MODE]
    cbz x9, 9f
    ldr x9, [x19, #COMP_NTESTABLE_RANGES]
    cbz x9, 9f
    add x10, x19, #COMP_TESTABLE_RANGES
1:
    ldp x11, x12, [x10], #16
    cmp x0, x11
    b.lo 2f
    cmp x0, x12
    b.lo 8f
2:
    subs x9, x9, #1
    b.ne 1b
9:
    mov w0, #0
    ret
8:
    mov w0, #1
    ret

// Both definition headers start with {hash, text, length}. Use separate
// open-address directories, at most half full. IDs are one-based in the
// buckets. Equal hashes still require equal spelling. The first definition
// wins, just like walking the declaration list in source order.
.Lfind_struct:
    add x1, x19, #COMP_STRUCT_INDEX
    mov w2, #1023
    add x3, x19, #COMP_STRUCTS_OFF
    mov w4, #11
    b .Llookup_name
.Lfind_fn:
    add x1, x19, #COMP_FN_INDEX
    mov w2, #16383
    add x3, x19, #COMP_FNS_OFF
    mov w4, #6
.Llookup_name:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    mov x20, x0
    mov x24, x1
    mov w25, w2
    mov x26, x3
    mov w27, w4
    ldr x23, [x20, #TOK_VAL_OFF]
    // The lexer hash repeats its CRC32 in both halves, so folding the halves
    // together cancels to zero. The low word is already the full CRC.
    mov w21, w23
1:
    and w21, w21, w25
    ldr w22, [x24, x21, lsl #2]
    cbz w22, 3f
    sub w22, w22, #1
    lsl x5, x22, x27
    add x5, x26, x5
    ldr x4, [x5, #FNDEF_HASH_OFF]
    cmp x4, x23
    b.ne 2f
    ldr w2, [x5, #FNDEF_LEN_OFF]
    ldr w6, [x20, #TOK_LEN_OFF]
    cmp w2, w6
    b.ne 2f
    ldr x0, [x5, #FNDEF_PTR_OFF]
    ldr x1, [x20, #TOK_PTR_OFF]
    uxtw x2, w2
    bl .Lbytes_eq
    cbz w0, 2f
    cmp w27, #6
    b.ne .Lln_match
    lsl x5, x22, #6
    add x5, x26, x5
    ldr w9, [x5, #FNDEF_ASYNC_OFF]
    tbnz w9, #1, .Lln_match     // FNDEF_PUB_BIT set -> visible everywhere
    tbz w9, #3, 21f
    ldr x10, [x19, #COMP_TEST_MODE]
    cbnz x10, .Lln_match        // pub(test) fn -> visible under --test
21:
    ldr x10, [x19, #COMP_USER_TOK]
    ldr x11, [x5, #FNDEF_TOK_OFF]
    cmp x11, x10
    b.hs .Lln_match             // user-defined fn -> visible
    ldr x9, [x19, #COMP_TOKS]
    cmp x20, x9
    b.lo .Lln_match
    sub x9, x20, x9
    lsr x9, x9, #5
    ldr x11, [x19, #COMP_TOK_CNT]
    cmp x9, x11
    b.hs .Lln_match
    cmp x9, x10
    b.lo .Lln_match
    ldr x0, [x5, #FNDEF_TOK_OFF]
    bl .Ltok_in_testable_range
    cbnz w0, .Lln_match
    b 2f                        // private stdlib fn called from user code -> hide
.Lln_match:
    mov x0, x22
    b 4f
2:
    add w21, w21, #1
    b 1b
3:
    mov x0, #-1
4:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// x0: lexer hash, x1: buckets, w2: mask, w3: index + 1.
// The home slot is the low CRC32 word, the same one .Llookup_name probes from.
.Lindex_name:
1:
    and w0, w0, w2
    ldr w4, [x1, x0, lsl #2]
    cbz w4, 2f
    add w0, w0, #1
    b 1b
2:
    str w3, [x1, x0, lsl #2]
    ret

// Find field x1_tok on struct x0_sid -> returns x0 = field_idx (or -1), w1 = field_ty, w2 = is_readonly
.Lfind_struct_field:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x1                 // field tok
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    mov x24, x2                 // StructDef*
    ldr w9, [x24, #SDEF_IS_ENUM_OFF]
    cbnz w9, 3f                 // enums do not expose struct fields via '.'
    ldr w9, [x24, #SDEF_IS_TUPLE_OFF]
    cbnz w9, 3f                 // tuples use numeric .0/.1, not named fields
    ldr w21, [x2, #SDEF_NFIELDS_OFF]
    add x22, x2, #SDEF_FIELDS_OFF
    mov x23, #0
    ldr x11, [x20, #TOK_VAL_OFF]
    ldr w12, [x20, #TOK_LEN_OFF]
    ldr x13, [x20, #TOK_PTR_OFF]
1:
    cmp x23, x21
    b.hs 3f
    lsl x3, x23, #5
    add x4, x22, x3
    ldr x5, [x4, #SFLD_HASH_OFF]
    cmp x5, x11
    b.ne 2f
    ldr w5, [x4, #SFLD_LEN_OFF]
    cmp w5, w12
    b.ne 2f
    mov x9, x4
    ldr x0, [x4, #SFLD_PTR_OFF]
    mov x1, x13
    uxtw x2, w5
    bl .Lbytes_eq
    mov x4, x9
    cbz w0, 2f
    ldr w9, [x4, #SFLD_PRIV_OFF]
    tbz w9, #0, 5f
    tbz w9, #2, 51f
    ldr x10, [x19, #COMP_TEST_MODE]
    cbnz x10, 5f
51:
    ldr x10, [x19, #COMP_USER_TOK]
    ldr x11, [x24, #SDEF_BODY_TOK_OFF]
    cmp x11, x10
    b.hs 5f
    ldr x9, [x19, #COMP_TOKS]
    sub x9, x20, x9
    lsr x9, x9, #5
    cmp x9, x10
    b.lo 5f
    ldr w10, [x24, #SDEF_TESTABLE_OFF]
    cbnz w10, 5f
    ldr w10, [x24, #SDEF_GEN_ID_OFF]
    cbz w10, 52f
    sub w10, w10, #1
    add x11, x19, #COMP_GSTRUCTS_OFF
    lsl x12, x10, #8
    add x11, x11, x12
    ldr w10, [x11, #GSDEF_TESTABLE_OFF]
    cbnz w10, 5f
52:
    ldr x0, [x24, #SDEF_BODY_TOK_OFF]
    bl .Ltok_in_testable_range
    cbz w0, 3f
5:
    ldr w1, [x4, #SFLD_TY_OFF]
    ldr w0, [x4, #SFLD_IDX_OFF]
    ldr w2, [x24, #SDEF_IS_CONST_OFF]
    ldr w9, [x4, #SFLD_PRIV_OFF]
    ubfx w9, w9, #1, #1
    orr w2, w2, w9
    b 4f
2:
    add x23, x23, #1
    b 1b
3:
    mov x0, #-1
    mov w1, #TY_INT
    mov w2, #0
4:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
