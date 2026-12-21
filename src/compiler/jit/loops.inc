// Patch all loop jump words in array x0 (x1 count) to branch target word x2.
.Lpatch_loop_list:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, #0
1:
    cmp x23, x21
    b.hs 2f
    ldr x5, [x20, x23, lsl #3]
    lsr x0, x5, #1
    mov x1, x22
    and w2, w5, #1
    bl .Lpatch_word
    add x23, x23, #1
    b 1b
2:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Resolve enclosing LoopFrame* matching x0_label_tok (or innermost if x0 == 0).
.Lfind_loop_frame:
    cbnz x0, 1f
    ldr x0, [x19, #COMP_LOOP_PATCH_PTR]
    ret
1:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x21, x0                 // target label_tok
    ldr w22, [x21, #TOK_LEN_OFF]
    ldr x23, [x21, #TOK_VAL_OFF]
    ldr x20, [x19, #COMP_LOOP_PATCH_PTR]
2:
    cbz x20, 4f
    ldr x9, [x20, #LF_LABEL_TOK]
    cbz x9, 3f
    ldr w10, [x9, #TOK_LEN_OFF]
    cmp w10, w22
    b.ne 3f
    ldr x10, [x9, #TOK_VAL_OFF]
    cmp x10, x23
    b.ne 3f
    ldr x0, [x9, #TOK_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w22
    bl _memcmp
    cbz w0, 4f
3:
    ldr x20, [x20, #LF_PREV]
    b 2b
4:
    mov x0, x20
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Emit `break [label]` (w0=0) or `continue [label]` (w0=1).
.Lemit_loop_jump:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // is_continue
    ldr x21, [x19, #COMP_POS]   // orig_pos
    bl .Ladvance                // consume 'break' or 'continue'
    mov x22, #0                 // label_tok = 0
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 1f                 // newline before ident -> starts next stmt
    mov x22, x0
    ldr x21, [x19, #COMP_POS]
    bl .Ladvance                // consume same-line label ident
1:
    mov x0, x22
    bl .Lfind_loop_frame
    cbnz x0, 2f
    ldr x23, [x19, #COMP_POS]
    str x21, [x19, #COMP_POS]
    cbnz x22, 10f
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    b 11f
10:
    mov x0, #-1
    RUSH_ERR ERR_UNDEFINED
11:
    str x23, [x19, #COMP_POS]
    b 9f
2:
    mov x21, x0                 // target LoopFrame*
    ldr w0, [x19, #COMP_REGION_DEPTH]
    ldr w1, [x21, #LF_REGION_DEPTH]
    subs w0, w0, w1
    b.le 3f
    bl .Lemit_leave_regions
3:
    ldr w0, [x19, #COMP_SCOPE_DEPTH]
    ldr w1, [x21, #LF_SCOPE_DEPTH]
    subs w0, w0, w1
    b.le 4f
    bl .Lemit_leave_scopes
4:
    cbnz w20, 5f
    add x22, x21, #LF_BREAK_PATCHES
    add x23, x21, #LF_NBREAK
    b 6f
5:
    add x22, x21, #LF_CONT_PATCHES
    add x23, x21, #LF_NCONT
6:
    ldr x3, [x23]
    cmp x3, #LF_MAX_PATCHES
    b.lo 7f
    mov x0, #-1
    RUSH_REJECT
    b 9f
7:
    bl .Lcur_word
    lsl x0, x0, #1              // is_imm19=0 (B)
    str x0, [x22, x3, lsl #3]
    add x3, x3, #1
    str x3, [x23]
    EMIT 0x14000000
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// The three loops: x0 = label_tok or 0. Some paths skip a loop's body
// (.Lparse_guarded_loop).
.Lparse_while:
    adr x9, .Lwhile_loop
    b .Lparse_guarded_loop
.Lparse_loop:
    adr x9, .Lloop_loop
    b .Lparse_guarded_loop
.Lparse_for:
    adr x9, .Lfor_loop
    b .Lparse_guarded_loop

// x0 = label_tok or 0
.Lwhile_loop:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #LF_SIZE
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Ladvance                // consume 'while'
    bl .Lcur_word
    mov x20, x0                 // loop_top
    bl .Lparse_expr
    bl .Lcoerce_bool_x0
    bl .Lemit_cbz_or_fuse_cset
    // Record (word<<1)|1 in LoopFrame break patch list
    lsl x1, x0, #1
    orr x1, x1, #1
    ldr x3, [sp, #LF_NBREAK]
    str x1, [sp, #LF_BREAK_PATCHES]
    add x3, x3, #1
    str x3, [sp, #LF_NBREAK]

    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    stp x9, xzr, [sp, #-16]!
    mov x9, #1
    str x9, [x19, #COMP_BLOCK_DISCARD]
    bl .Lparse_block
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_BLOCK_DISCARD]

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x20
    bl .Lpatch_loop_list

    bl .Lcur_word
    bl .Lreduce_induction
    cbz x0, 2f
    sub x1, x20, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    // Patch all loop exits/breaks
    bl .Lcur_word
    mov x21, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    mov x2, x21
    bl .Lpatch_loop_list
2:
    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    add sp, sp, #LF_SIZE
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = label_tok or 0
.Lloop_loop:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #LF_SIZE
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Ladvance                // consume 'loop'
    bl .Lcur_word
    mov x20, x0                 // loop_top
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    stp x9, xzr, [sp, #-16]!
    mov x9, #1
    str x9, [x19, #COMP_BLOCK_DISCARD]
    bl .Lparse_block
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_BLOCK_DISCARD]

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x20
    bl .Lpatch_loop_list

    bl .Lcur_word
    sub x1, x20, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1              // b loop_top
    bl .Lemit

    bl .Lcur_word
    mov x21, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    mov x2, x21
    bl .Lpatch_loop_list

    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    add sp, sp, #LF_SIZE
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = label_tok or 0
.Lfor_loop:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x24, x25, [sp, #32]
    stp x26, x27, [sp, #48]
    sub sp, sp, #656
    str x22, [sp, #576]
    str x23, [sp, #584]
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]

    bl .Ladvance                // consume 'for'
    bl .Lcur_tok
    mov x20, x0                 // iter var tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_KW_IN
    bl .Lexpect
    bl .Lcur_tok
    mov x21, x0
    adrp x1, .Ls_range_iter@PAGE
    add x1, x1, .Ls_range_iter@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lfor_ok
    mov x0, x21
    adrp x1, .Ls_irange@PAGE
    add x1, x1, .Ls_irange@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, .Lfor_iterable
.Lfor_ok:
    bl .Ladvance
    mov w0, #TOK_LPAREN
    bl .Lexpect
    bl .Lparse_expr             // start
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    bl .Lkeep_after_loop
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // end
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TOK_RPAREN
    bl .Lexpect
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    // Entry guard: skip loop body if start >= end
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = i
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = end
    EMIT 0xEB01001F             // cmp x0, x1
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    EMIT 0x5400000A             // b.ge exit

    bl .Lcur_word
    mov x23, x0                 // loop_top (inside body)

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    EMIT 0x91000400             // add x0, x0, #1
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = end
    EMIT 0xEB01001F             // cmp x0, x1

    EMIT 0x5400000B             // b.lt loop_top
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word

.Lfor_patch_exits:
    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    bl .Lpatch_loop_list
.Lfor_done:
    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x22, [sp, #576]
    ldr x23, [sp, #584]
    add sp, sp, #656
    ldp x26, x27, [sp, #48]
    ldp x24, x25, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

.Lfor_iterable:
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 1f
    cmp w0, #TOK_CARET
    b.ne 2f
1:
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w24, w0
    b .Lfor_chk_range_ty
2:
    bl .Lparse_shift
    bl .Lemit_auto_await
    mov w24, w0                 // iterable_ty or range start_ty
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 3f
    cmp w0, #TOK_DOTDOT_EQ
    b.ne .Lfor_chk_range_ty
3:
    mov w26, w0                 // TOK_DOTDOT or TOK_DOTDOT_EQ
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 4f
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_LBRACE
    b.eq .Lfor_open_end
    cmp w1, #TOK_CARET
    b.eq .Lfor_err
4:
    mov w0, w26
    b .Lfor_range
.Lfor_chk_range_ty:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lfor_ty_range
    tbnz w24, #14, .Lfor_err    // reject TY_TASK
    tbnz w24, #15, .Lfor_arr
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F32_BUF
    b.eq .Lfor_arr
    sub w10, w9, #TY_I64_BUF
    cmp w10, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Lfor_arr
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lfor_err

    // Optional `.iter()` call on collections (e.g. Vec<T>, Map<K, V>, Set<T>, Deque<T>)
    mov w0, w24
    adrp x1, .Ls_iter@PAGE
    add x1, x1, .Ls_iter@PAGEOFF
    mov w2, #4
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt 10f
    mov w5, w3
    mov x3, x1
    mov x4, x2
    mov w1, #1
    and x2, x24, #0xFFFF
    bl .Lemit_op_call
    mov w24, w0
    bic w9, w24, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lfor_err
10:
    // Require `has_next(self) -> int` and `next(mut self) -> Elem`
    mov w0, w24
    adrp x1, .Ls_has_next@PAGE
    add x1, x1, .Ls_has_next@PAGEOFF
    mov w2, #8
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lfor_err
    str w0, [sp, #592]
    str w3, [sp, #596]
    str x1, [sp, #600]
    str x2, [sp, #608]

    mov w0, w24
    adrp x1, .Ls_next@PAGE
    add x1, x1, .Ls_next@PAGEOFF
    mov w2, #4
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lfor_err
    str w0, [sp, #616]
    str w3, [sp, #620]
    str x1, [sp, #624]
    str x2, [sp, #632]

    mov x0, #0
    mov w1, w24
    bl .Ladd_local
    mov w21, w0                 // slot_it
    mov w1, w24
    bl .Lemit_store_local

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    ldr w0, [sp, #592]
    mov w1, #1
    and x2, x24, #0xFFFF
    ldr x3, [sp, #600]
    ldr x4, [sp, #608]
    ldr w5, [sp, #596]
    bl .Lemit_op_call
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1              // is_imm19 = 1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    EMIT 0xB4000000             // cbz x0, exit

    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    ldr w0, [sp, #616]
    mov w1, #1
    and x2, x24, #0xFFFF
    ldr x3, [sp, #624]
    ldr x4, [sp, #632]
    ldr w5, [sp, #620]
    bl .Lemit_op_call
    mov w25, w0                 // elem_ty
    mov x0, x20
    mov w1, w25
    bl .Ladd_local
    mov w27, w0                 // slot_var
    mov w1, w25
    bl .Lemit_store_local

    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lparse_block

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x23
    bl .Lpatch_loop_list

    bl .Lcur_word
    mov x22, x0
    EMIT 0x14000000             // b loop_top
    mov x0, x22
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits

.Lfor_arr:
    tbz w24, #15, 20f
    and w0, w24, #0x7FFF
    mov w1, w24
    bl .Lpropagate_const
    mov w25, w0
    b 22f
20:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F64_BUF
    b.eq 205f
    cmp w9, #TY_F32_BUF
    b.ne 21f
205:
    mov w25, #TY_FLOAT
    b 22f
21:
    mov w25, #TY_INT
22:
    mov x0, #0
    mov w1, w24
    bl .Ladd_local
    mov w21, w0                 // slot_arr
    mov w1, w24
    bl .Lemit_store_local
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    EMIT 0xF9400400             // ldr x0, [x0, #8] (len)
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    EMIT 0xD2800000             // movz x0, #0
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w26, w0                 // slot_idx
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov x0, x20
    mov w1, w25
    bl .Ladd_local
    mov w27, w0                 // slot_var
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    EMIT 0xEB01001F             // cmp x0, x1
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    EMIT 0x5400000A             // b.ge exit

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    EMIT 0xF9400001             // ldr x1, [x0] (data ptr)
    mov w0, w26
    mov w1, #2
    bl .Lemit_load_local_reg    // x2 = idx
    cmp w25, #TY_FLOAT
    b.eq 23f
    bic w9, w24, #TY_CONST
    cmp w9, #TY_U8_BUF
    b.eq 24f
    tbz w24, #15, 221f
    and w0, w24, #0x7FFF
    bl .Larr_words
    cbz w0, 221f
    // The loop variable is a structure of its own: the body may store
    // into the array
    mov w1, #0
    bl .Larr_emit_address
    and w0, w24, #0x7FFF
    bl .Larr_words
    bl .Larr_emit_copy
    b 251f
221:
    movz w0, #0xF862, lsl #16
    movk w0, #0x7820            // ldr x0, [x1, x2, lsl #3]
    b 25f
23:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F32_BUF
    b.eq 235f
    movz w0, #0xFC62, lsl #16
    movk w0, #0x7820            // ldr d0, [x1, x2, lsl #3]
    b 25f
235:
    EMIT 0xBC627820             // ldr s0, [x1, x2, lsl #2]
    movz w0, #0x1E22, lsl #16
    movk w0, #0xC000            // fcvt d0, s0
    b 25f
24:
    movz w0, #0x3862, lsl #16
    movk w0, #0x6820            // ldrb w0, [x1, x2]
25:
    bl .Lemit
251:
    mov w0, w27
    mov w1, w25
    bl .Lemit_store_local

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local
    EMIT 0x91000400             // add x0, x0, #1
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    EMIT 0xEB01001F             // cmp x0, x1
    EMIT 0x5400000B             // b.lt loop_top
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word
    b .Lfor_patch_exits

.Lfor_err:
    mov x0, #-1
    RUSH_REJECT
    b .Lfor_done

// Compare the current x0 against the saved upper bound (slot w22).
.Lfor_range_cmp:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    EMIT 0xEB01001F             // cmp x0, x1
    ldp x29, x30, [sp], #16
    ret

.Lfor_range:
    cmp w24, #TY_INT
    b.ne .Lfor_err
    cmp w0, #TOK_DOTDOT_EQ
    cset w26, eq                // 0 = .., 1 = ..=
    bl .Ladvance                // consume '..' or '..='
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    bl .Lkeep_after_loop
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lparse_shift
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Lfor_err
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    bl .Lfor_range_cmp
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A            // b.ge
    movz w1, #0x5400, lsl #16
    movk w1, #0x000C            // b.gt
    cbnz w26, 30f
    b 31f
30:
    mov w0, w1
31:
    bl .Lemit

    bl .Lcur_word
    mov x23, x0                 // loop_top
    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    // Inclusive ranges repeat if i < end, even at INT64_MAX. The
    // increment and store preserve NZCV until the single back branch.
    cbz w26, 32f
    bl .Lfor_range_cmp
32:
    EMIT 0x91000400             // add x0, x0, #1
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    cbnz w26, 33f
    bl .Lfor_range_cmp
33:
    EMIT 0x5400000B             // b.lt loop_top
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word
    cbz w26, .Lfor_patch_exits
    // On natural exit only, saturate the observable next value at MAX.
    EMIT 0xF1000409             // subs x9, x0, #1
    EMIT 0x9A806120             // csel x0, x9, x0, vs
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    b .Lfor_patch_exits

// Zero-alloc open-ended range loop: for i in start.. { ... }
.Lfor_open_end:
    cmp w24, #TY_INT
    b.ne .Lfor_err
    cmp w26, #TOK_DOTDOT_EQ
    b.ne 1f
    bl .Ladvance
    RUSH_ERR ERR_SYNTAX
    b .Lfor_done
1:
    bl .Ladvance                // consume '..'
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    bl .Lkeep_after_loop
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lcur_word
    mov x23, x0                 // loop_top
    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    EMIT 0x91000400             // add x0, x0, #1
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lcur_word
    mov x22, x0
    EMIT 0x14000000             // b loop_top
    mov x0, x22
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits

// General Range value loop: for i in r { ... } (supports .step, .rev, open-end)
.Lfor_ty_range:
    mov w0, #TY_INT
    bl .Lemit_push              // [sp] = RushAsmRange*
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w21, w0                 // slot_cur
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_step
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w26, w0                 // slot_rem
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov w27, w0                 // slot_i

    EMIT 0xF94003E1             // ldr x1, [sp, #0] (r)
    EMIT 0xF9400820             // ldr x0, [x1, #16] (step)
    mov w0, w22
    mov w1, #TY_INT
    bl .Lemit_store_local
    EMIT 0xF94003E1             // ldr x1, [sp, #0] (r)
    EMIT 0xF9400020             // ldr x0, [x1, #0] (start)
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (r)

    // Compute remaining count in x0
    EMIT 0xF9400C01             // ldr x1, [x0, #24] (flags)
    EMIT 0xD28001C2             // movz x2, #0xE (OPEN_START | FROM_END_START | FROM_END_END)
    EMIT 0xEA02003F             // tst x1, x2
    EMIT 0x54000060             // b.eq +12
    EMIT 0xD2800000             // mov x0, #0
    bl .Lcur_word
    str x0, [sp, #592]          // patch_rem_zero
    EMIT 0x14000000             // b after_rem

    EMIT 0xD2800202             // movz x2, #16 (RNG_OPEN_END)
    EMIT 0xEA02003F             // tst x1, x2
    bl .Lcur_word
    str x0, [sp, #600]          // patch_not_open
    EMIT 0x54000000             // b.eq not_open
    EMIT 0x92800000             // movn x0, #0
    EMIT 0xD341FC00             // lsr x0, x0, #1 (INT64_MAX)
    bl .Lcur_word
    str x0, [sp, #608]          // patch_rem_inf
    EMIT 0x14000000             // b after_rem

    bl .Lcur_word
    mov x1, x0
    ldr x0, [sp, #600]
    mov w2, #1
    bl .Lpatch_word
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs

    bl .Lcur_word
    mov x24, x0                 // after_rem
    ldr x0, [sp, #592]
    mov x1, x24
    mov w2, #0
    bl .Lpatch_word
    ldr x0, [sp, #608]
    mov x1, x24
    mov w2, #0
    bl .Lpatch_word
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local        // rem
    EMIT 0xF100001F             // cmp x0, #0
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    EMIT 0x5400000D             // b.le exit

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // cur
    mov w0, w27
    mov w1, #TY_INT
    bl .Lemit_store_local       // i = cur

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = cur
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = step
    EMIT 0x8B010000             // add x0, x0, x1
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = rem
    EMIT 0xD1000400             // sub x0, x0, #1
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    mov x24, x0
    EMIT 0x14000000             // b loop_top
    mov x0, x24
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits
