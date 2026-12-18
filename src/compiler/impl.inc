// Scoped `impl` methods (concrete & generic) and operator overloading (`op_*`).

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_op_add:         .asciz "op_add"
.Ls_op_sub:         .asciz "op_sub"
.Ls_op_mul:         .asciz "op_mul"
.Ls_op_div:         .asciz "op_div"
.Ls_op_rem:         .asciz "op_rem"
.Ls_op_neg:         .asciz "op_neg"
.Ls_op_rmul:        .asciz "op_rmul"
.Ls_op_eq:          .asciz "op_eq"
.Ls_op_hash:        .asciz "op_hash"
.Ls_op_cmp:         .asciz "op_cmp"
.Ls_op_index:       .asciz "op_index"
.Ls_op_index_set:   .asciz "op_index_set"

.section __DATA_CONST,__const
.p2align 3
.Lop_bin_names:
    .quad .Ls_op_add, 6
    .quad .Ls_op_sub, 6
    .quad .Ls_op_mul, 6
    .quad .Ls_op_div, 6
    .quad .Ls_op_rem, 6

.text
.p2align 2

// Prescan `impl [ <T, ...> ] Type [ <T, ...> ] { (async? fn ...)* }`
// Entered from .Lprescan_fns with COMP_POS at TOK_KW_IMPL. Jumps back to .Lps_loop.
.Lps_impl:
    sub sp, sp, #128
    // [0..63] = temp tparam_toks[8], [64] = impl_tparam_tok (1-based), [68] = n_impl_tparams
    // [72] = owner_head_ptr (u64), [80] = trait_id + 1 (0 if inherent impl), [84] = recv_tag
    // [88] = timpl_ptr (u64), [96] = trait_targs_lo, [104] = trait_targs_hi, [112] = n_trait_targs
    bl .Ladvance                // consume 'impl'
    str wzr, [sp, #64]
    str wzr, [sp, #68]
    str wzr, [sp, #80]
    str xzr, [sp, #88]
    str xzr, [sp, #96]
    str xzr, [sp, #104]
    str wzr, [sp, #112]

    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lpi_target
    ldr x9, [x19, #COMP_POS]
    add w9, w9, #1              // 1-based token index of '<'
    str w9, [sp, #64]
    mov x0, sp
    bl .Lparse_tparam_list
    cmp w0, #0
    b.le .Lpi_err
    str w0, [sp, #68]

.Lpi_target:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpi_err
    bl .Lcur_tok
    mov x21, x0                 // target (or trait) token
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 10f
    ldr x22, [x19, #COMP_POS]   // save '<' pos in case this is `impl Type<T>`
    bl .Lskip_angle_block
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FOR
    b.eq 11f
    str x22, [x19, #COMP_POS]
    str xzr, [x19, #COMP_PENDING_GT]
    b .Lpi_no_for
11:
    str x22, [x19, #COMP_POS]
    str xzr, [x19, #COMP_PENDING_GT]
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.le .Lpi_err
    str w0, [sp, #112]
    str x1, [sp, #96]
    str x2, [sp, #104]
10:
    mov w0, #TOK_KW_FOR
    bl .Lmatch
    cbz w0, .Lpi_no_for
    mov x0, x21
    bl .Lfind_trait
    cmp x0, #0
    b.lt .Lpi_err
    mov w22, w0                 // trait_id
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x22, x3
    add x2, x2, x3
    ldr w9, [x2, #TRAIT_NTPARAMS_OFF]
    ldr w10, [sp, #112]
    cmp w9, w10
    b.ne .Lpi_err
    add w9, w22, #1
    str w9, [sp, #80]           // trait_id + 1
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpi_err
    bl .Lcur_tok
    mov x21, x0                 // target type token
    bl .Ladvance
.Lpi_no_for:
    ldr w9, [sp, #112]
    cbnz w9, 100f
    b 101f
100:
    ldr w9, [sp, #80]
    cbz w9, .Lpi_err
101:
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 1f
    bl .Lskip_angle_block
    ldr w9, [sp, #68]
    cbz w9, .Lpi_err            // concrete impl cannot have `<...>` on target
    b 2f
1:
    ldr w9, [sp, #68]
    cbnz w9, .Lpi_err           // generic impl`<T>` requires `Type<T>`
2:
    ldr w9, [sp, #68]
    cbnz w9, .Lpi_find_gstruct

    mov x0, x21
    bl .Lfind_struct
    cmp x0, #0
    b.lt .Lpi_err
    mov w22, w0                 // sid
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x22, #11
    add x23, x2, x3
    add x23, x23, #SDEF_METHOD_HEAD_OFF
    str x23, [sp, #72]
    add w24, w22, #1            // recv_tag = sid + 1
    b .Lpi_body

.Lpi_find_gstruct:
    mov x0, x21
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lpi_err
    mov w22, w0                 // gid
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x22, #8
    add x23, x2, x3
    ldr w9, [x23, #GSDEF_NTPARAMS_OFF]
    ldr w10, [sp, #68]
    cmp w9, w10
    b.ne .Lpi_err
    add x23, x23, #GSDEF_METHOD_HEAD_OFF
    str x23, [sp, #72]
    mov w9, #0x80000000
    orr w24, w22, w9            // recv_tag = 0x80000000 | gid

.Lpi_body:
    str w24, [sp, #84]
    ldr w9, [sp, #80]
    cbz w9, 20f
    sub w0, w9, #1
    mov w1, w24
    ldr x2, [sp, #96]
    ldr x3, [sp, #104]
    bl .Ladd_trait_impl
    cbz x0, .Lpi_err
    str x0, [sp, #88]
20:
    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lpi_err

.Lpi_method_loop:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpi_end
    cbz w0, .Lpi_err
    cmp w0, #TOK_KW_TYPE
    b.ne 30f
    ldr w9, [sp, #80]
    cbz w9, .Lpi_err            // `type X = Y` only valid inside `impl Trait for Type`
    sub w0, w9, #1
    ldr x1, [sp, #88]           // timpl_ptr
    bl .Lparse_impl_assoc_type
    cbnz w0, .Lpi_err
    b .Lpi_method_loop
30:
    mov w20, #0                 // is_async | visibility bits
    cmp w0, #TOK_IDENT
    b.ne 301f
    bl .Lpeek_pub_fn
    cbz w0, .Lpi_err
    mov w21, w0
    bl .Ladvance_pub_fn
    cmp w21, #3
    b.lo 300f
    ldr w9, [sp, #80]           // trait_id + 1 (0 if inherent impl)
    cbnz w9, .Lpi_err
    mov w20, #FNDEF_PRIV_BIT
    cmp w21, #5
    b.hs 300f
    orr w20, w20, #FNDEF_TEST_PUB_BIT
300:
    tst w21, #1
    b.ne 302f
    orr w20, w20, #1
302:
    bl .Lpeek_kind
    b 3f
301:
    cmp w0, #TOK_KW_ASYNC
    b.ne 3f
    bl .Ladvance
    mov w20, #1
    bl .Lpeek_kind
3:
    cmp w0, #TOK_KW_FN
    b.ne .Lpi_err
    bl .Ladvance                // consume 'fn'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpi_err
    bl .Lcur_tok
    mov x21, x0                 // method name tok

    // Reject duplicate method name on the same owner
    ldr x23, [sp, #72]
    ldr w22, [x23]              // 1-based head
.Lpi_dup_chk:
    cbz w22, .Lpi_dup_ok
    sub w9, w22, #1
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x9, #6
    add x2, x2, x3
    ldr x4, [x2, #FNDEF_HASH_OFF]
    ldr x5, [x21, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne .Lpi_dup_next
    ldr w4, [x2, #FNDEF_LEN_OFF]
    ldr w5, [x21, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne .Lpi_dup_next
    ldr x0, [x2, #FNDEF_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbz w0, .Lpi_err
    sub w9, w22, #1
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x9, #6
    add x2, x2, x3
.Lpi_dup_next:
    ldr w22, [x2, #FNDEF_IMPL_NEXT_OFF]
    b .Lpi_dup_chk

.Lpi_dup_ok:
    ldr x2, [x19, #COMP_NFNS]
    cmp x2, #MAX_FNS
    b.hs .Lpi_err
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x2, #6
    add x22, x3, x4             // new FnDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x22, #FNDEF_HASH_OFF]
    str x5, [x22, #FNDEF_PTR_OFF]
    str w6, [x22, #FNDEF_LEN_OFF]
    str w20, [x22, #FNDEF_ASYNC_OFF]
    ldr x7, [x19, #COMP_POS]
    str x7, [x22, #FNDEF_TOK_OFF]
    str wzr, [x22, #FNDEF_NPARAMS_OFF]
    str wzr, [x22, #FNDEF_HEAD_OFF]
    ldr w9, [sp, #68]
    str w9, [x22, #FNDEF_NTPARAMS_OFF]
    str w24, [x22, #FNDEF_RECV_SID_OFF]
    str xzr, [x22, #FNDEF_TPARAM_TOK_OFF]
    ldr w9, [sp, #64]
    str w9, [x22, #FNDEF_IMPL_TOK_OFF]

    // Link into owner's method list (scoped: NOT inserted into COMP_FN_INDEX)
    ldr x23, [sp, #72]
    ldr w9, [x23]
    str w9, [x22, #FNDEF_IMPL_NEXT_OFF]
    add x2, x2, #1
    str x2, [x19, #COMP_NFNS]
    str w2, [x23]

    bl .Ladvance                // consume method name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.eq .Lpi_err               // method-level type params not supported yet
    bl .Lskip_paren_check_def
    cbz w0, 31f
    ldr w9, [x22, #FNDEF_ASYNC_OFF]
    orr w9, w9, #FNDEF_HAS_DEF_BIT
    str w9, [x22, #FNDEF_ASYNC_OFF]
31:
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 4f
    bl .Ladvance
    bl .Lskip_type_annot
4:
    bl .Lskip_brace_block
    b .Lpi_method_loop

.Lpi_end:
    bl .Ladvance                // consume '}'
    ldr w9, [sp, #80]
    cbz w9, 5f
    sub w0, w9, #1
    ldr w1, [sp, #84]
    ldr x2, [sp, #88]
    ldr w3, [sp, #64]
    ldr w4, [sp, #68]
    bl .Lverify_trait_impl
    cbnz w0, .Lpi_err
5:
    add sp, sp, #128
    b .Lps_next

.Lpi_err:
    add sp, sp, #128
    b .Lps_limit

// Look up method by token on receiver type w0 (may have TY_CONST).
// Inputs: w0 = recv_ty, x1 = name_tok
// Outputs: x0 = fn_idx (or -1), x1 = targs_lo, x2 = targs_hi, w3 = has_targs (0/1)
.Lfind_method:
    ldr x2, [x1, #TOK_PTR_OFF]
    ldr w3, [x1, #TOK_LEN_OFF]
    mov x1, x2
    mov w2, w3
    // fall through to .Lfind_method_cstr

// Look up method by C-string/slice on receiver type w0 (may have TY_CONST).
// Inputs: w0 = recv_ty, x1 = name_ptr, w2 = name_len
// Outputs: x0 = fn_idx (or -1), x1 = targs_lo, x2 = targs_hi, w3 = has_targs (0/1)
.Lfind_method_cstr:
    bic w9, w0, #TY_CONST
    tbnz w9, #15, .Lfm_none     // TY_ARRAY
    tbnz w9, #14, .Lfm_none     // TY_TASK
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lfm_none
    sub w9, w9, #TY_STRUCT_BASE
    ldr x10, [x19, #COMP_NSTRUCTS]
    cmp x9, x10
    b.hs .Lfm_none

    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    mov x20, x1                 // target ptr
    mov w21, w2                 // target len
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x22, x2, x3             // StructDef*

    // 1. Search concrete methods on this StructDef
    ldr w23, [x22, #SDEF_METHOD_HEAD_OFF]
    mov w24, #0                 // has_targs = 0
.Lfm_walk:
    cbz w23, .Lfm_try_gen
    sub w25, w23, #1            // fn_idx
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x25, #6
    add x2, x2, x3              // FnDef*
    ldr w4, [x2, #FNDEF_LEN_OFF]
    cmp w4, w21
    b.ne .Lfm_step
    ldr x0, [x2, #FNDEF_PTR_OFF]
    mov x1, x20
    uxtw x2, w21
    bl _memcmp
    cbnz w0, .Lfm_step_reload
    // Check method visibility (FNDEF_PRIV_BIT = bit 2, FNDEF_TEST_PUB_BIT = bit 3)
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x25, #6
    add x2, x2, x3
    ldr w9, [x2, #FNDEF_ASYNC_OFF]
    tbz w9, #2, .Lfm_vis_ok
    ldr w10, [x19, #COMP_CUR_OWNER_RECV]
    cbz w10, .Lfm_chk_test
    ldr w11, [x2, #FNDEF_RECV_SID_OFF]
    cmp w10, w11
    b.eq .Lfm_vis_ok
.Lfm_chk_test:
    ldr x10, [x19, #COMP_TEST_MODE]
    cbz x10, .Lfm_priv_denied
    tbnz w9, #3, .Lfm_vis_ok
    cbnz w24, 1f
    ldr w10, [x22, #SDEF_TESTABLE_OFF]
    cbnz w10, .Lfm_vis_ok
    b 2f
1:
    ldr w10, [x22, #SDEF_GEN_ID_OFF]
    cbz w10, 2f
    sub w10, w10, #1
    add x11, x19, #COMP_GSTRUCTS_OFF
    lsl x12, x10, #8
    add x11, x11, x12
    ldr w10, [x11, #GSDEF_TESTABLE_OFF]
    cbnz w10, .Lfm_vis_ok
2:
    ldr x0, [x2, #FNDEF_TOK_OFF]
    bl .Ltok_in_testable_range
    cbnz w0, .Lfm_vis_ok
.Lfm_priv_denied:
    mov x0, #-2
    mov x1, #0
    mov x2, #0
    mov w3, #0
    b .Lfm_ret
.Lfm_vis_ok:
    mov w0, w25
    uxtw x0, w0
    cbz w24, .Lfm_ret_no_targs
    add x8, x22, #SDEF_TARGS_OFF
    ldp x1, x2, [x8]
    mov w3, #1
    b .Lfm_ret
.Lfm_ret_no_targs:
    mov x1, #0
    mov x2, #0
    mov w3, #0
    b .Lfm_ret

.Lfm_step_reload:
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x25, #6
    add x2, x2, x3
.Lfm_step:
    ldr w23, [x2, #FNDEF_IMPL_NEXT_OFF]
    b .Lfm_walk

.Lfm_try_gen:
    cbnz w24, .Lfm_miss
    ldr w9, [x22, #SDEF_GEN_ID_OFF]
    cbz w9, .Lfm_miss
    sub w9, w9, #1              // gid
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x9, #8
    add x2, x2, x3
    ldr w23, [x2, #GSDEF_METHOD_HEAD_OFF]
    mov w24, #1
    b .Lfm_walk

.Lfm_miss:
    mov x0, #-1
    mov x1, #0
    mov x2, #0
    mov w3, #0
.Lfm_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lfm_none:
    mov x0, #-1
    mov x1, #0
    mov x2, #0
    mov w3, #0
    ret

// Compile & emit direct synchronous call to operator method fn_idx.
// Runtime args must already be in x0..(x_{argc-1}) as raw 64-bit bits.
// Inputs: w0 = fn_idx, w1 = argc, x2 = arg_mask_lo, x3 = targs_lo, x4 = targs_hi, w5 = has_targs
// Output: w0 = ret_ty
.Lemit_op_call:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // fn_idx
    mov w21, w1                 // argc
    mov x1, x2                  // mask_lo
    mov x2, #0                  // mask_hi
    cbz w5, 1f
    bl .Lget_or_compile_spec_gen
    b 2f
1:
    bl .Lget_or_compile_spec
2:
    mov x22, x0                 // spec_idx
    mov w23, w1                 // ret_ty
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x20, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w21, w3
    b.ne .Leoc_bad
    ldr w3, [x2, #FNDEF_ASYNC_OFF]
    and w3, w3, #1
    cbnz w3, .Leoc_bad
    bl .Lcur_word
    mov x1, x22
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    movz w0, #0x9400, lsl #16   // bl 0
    bl .Lemit
    mov w0, w23
    b .Leoc_done
.Leoc_bad:
    RUSH_ERR ERR_ARITY
    mov w0, #TY_INT
.Leoc_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Try unary `-` operator overload (`op_neg`) on struct type w0.
// Value is live in x0.
// Output: w0 = ret_ty, w1 = 1 if handled else 0.
.Ltry_op_unary:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    adrp x1, .Ls_op_neg@PAGE
    add x1, x1, .Ls_op_neg@PAGEOFF
    mov w2, #6
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Ltou_miss
    // w0 = fn_idx, x1 = targs_lo, x2 = targs_hi, w3 = has_targs
    mov w5, w3
    mov x3, x1
    mov x4, x2
    mov w1, #1
    and x2, x20, #0xFFFF
    bl .Lemit_op_call
    mov w1, #1
    b .Ltou_done
.Ltou_miss:
    mov w0, w20
    mov w1, #0
.Ltou_done:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Try binary operator overload (`op_add/sub/mul/div/rem` or `op_rmul`).
// Prerequisite: lhs is on runtime [sp], rhs is live in x0/d0.
// Inputs: w0 = op_code (0=add,1=sub,2=mul,3=div,4=rem), w1 = lhs_ty, w2 = rhs_ty
// Output: w0 = ret_ty, w1 = 1 if handled else 0.
.Ltry_op_binary:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // op_code
    mov w21, w1                 // lhs_ty
    mov w22, w2                 // rhs_ty

    adrp x9, .Lop_bin_names@PAGE
    add x9, x9, .Lop_bin_names@PAGEOFF
    lsl x10, x20, #4
    add x9, x9, x10
    ldr x1, [x9]
    ldr x2, [x9, #8]
    mov w0, w21
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Ltob_try_rmul

    // Forward op: lhs.op_*(rhs)
    mov w23, w0                 // fn_idx
    stp x1, x2, [sp, #-16]!
    str w3, [sp, #-16]!
    cmp w22, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0001            // fmov x1, d0
    b 2f
1:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
2:
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    ldr w5, [sp], #16
    ldp x3, x4, [sp], #16
    mov w0, w23
    mov w1, #2
    and x2, x21, #0xFFFF
    and x9, x22, #0xFFFF
    orr x2, x2, x9, lsl #16
    bl .Lemit_op_call
    mov w1, #1
    b .Ltob_done

.Ltob_try_rmul:
    cmp w20, #2
    b.ne .Ltob_miss
    cmp w21, #TY_FLOAT
    b.hi .Ltob_miss
    mov w0, w22
    adrp x1, .Ls_op_rmul@PAGE
    add x1, x1, .Ls_op_rmul@PAGEOFF
    mov w2, #7
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Ltob_miss

    // Reverse mul: rhs.op_rmul(lhs); rhs is already in x0!
    mov w23, w0
    stp x1, x2, [sp, #-16]!
    str w3, [sp, #-16]!
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (raw bits of lhs)
    bl .Lemit
    ldr w5, [sp], #16
    ldp x3, x4, [sp], #16
    mov w0, w23
    mov w1, #2
    and x2, x22, #0xFFFF
    and x9, x21, #0xFFFF
    orr x2, x2, x9, lsl #16
    bl .Lemit_op_call
    mov w1, #1
    b .Ltob_done

.Ltob_miss:
    mov w0, w21
    mov w1, #0
.Ltob_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Try equality operator overload (`op_eq`) for `==` / `!=`.
// Prerequisite: lhs is on runtime [sp], rhs is live in x0/d0.
// Inputs: w0 = is_neq (0/1), w1 = lhs_ty, w2 = rhs_ty
// Output: w0 = TY_INT, w1 = 1 if handled else 0.
.Ltry_op_eq:
    bic w9, w1, #TY_CONST
    tbnz w9, #15, .Ltoe_miss_fast
    tbnz w9, #14, .Ltoe_miss_fast
    cmp w9, #TY_STRUCT_BASE
    b.lo .Ltoe_miss_fast

    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // is_neq
    mov w21, w1                 // lhs_ty
    mov w22, w2                 // rhs_ty

    mov w0, w21
    adrp x1, .Ls_op_eq@PAGE
    add x1, x1, .Ls_op_eq@PAGEOFF
    mov w2, #5
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Ltoe_miss

    mov w23, w0                 // fn_idx
    stp x1, x2, [sp, #-16]!
    str w3, [sp, #-16]!
    cmp w22, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0001            // fmov x1, d0
    b 2f
1:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
2:
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    ldr w5, [sp], #16
    ldp x3, x4, [sp], #16
    mov w0, w23
    mov w1, #2
    and x2, x21, #0xFFFF
    and x9, x22, #0xFFFF
    orr x2, x2, x9, lsl #16
    bl .Lemit_op_call
    cmp w0, #TY_INT
    b.eq 3f
    RUSH_ERR ERR_TYPE_MISMATCH
3:
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    cbnz w20, 4f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // cset x0, ne
    b 5f
4:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
5:
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #1
    b .Ltoe_done

.Ltoe_miss:
    mov w0, w21
    mov w1, #0
.Ltoe_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltoe_miss_fast:
    mov w0, w1
    mov w1, #0
    ret

// Try comparison operator overload (`op_cmp`) for `<`, `<=`, `>`, `>=`.
// Prerequisite: lhs is on runtime [sp], rhs is live in x0/d0.
// Inputs: w0 = cmp_code (0=<,1=<=,2=>,3=>=), w1 = lhs_ty, w2 = rhs_ty
// Output: w0 = TY_INT, w1 = 1 if handled, 0 if non-struct, -1 if struct missing op_cmp.
.Ltry_op_cmp:
    bic w9, w1, #TY_CONST
    tbnz w9, #15, .Ltoc_miss_fast
    tbnz w9, #14, .Ltoc_miss_fast
    cmp w9, #TY_STRUCT_BASE
    b.lo .Ltoc_miss_fast

    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // cmp_code
    mov w21, w1                 // lhs_ty
    mov w22, w2                 // rhs_ty

    mov w0, w21
    adrp x1, .Ls_op_cmp@PAGE
    add x1, x1, .Ls_op_cmp@PAGEOFF
    mov w2, #6
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Ltoc_no_method

    mov w23, w0
    stp x1, x2, [sp, #-16]!
    str w3, [sp, #-16]!
    cmp w22, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0001            // fmov x1, d0
    b 2f
1:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
2:
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    ldr w5, [sp], #16
    ldp x3, x4, [sp], #16
    mov w0, w23
    mov w1, #2
    and x2, x21, #0xFFFF
    and x9, x22, #0xFFFF
    orr x2, x2, x9, lsl #16
    bl .Lemit_op_call
    cmp w0, #TY_INT
    b.eq 3f
    RUSH_ERR ERR_TYPE_MISMATCH
3:
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    // Map w20 (0..3) -> inv_cond: 0->0xA, 1->0xC, 2->0xD, 3->0xB
    cmp w20, #0
    b.ne 10f
    mov w3, #0xA
    b 19f
10:
    cmp w20, #1
    b.ne 11f
    mov w3, #0xC
    b 19f
11:
    cmp w20, #2
    b.ne 12f
    mov w3, #0xD
    b 19f
12:
    mov w3, #0xB
19:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #1
    b .Ltoc_done

.Ltoc_no_method:
    mov w0, #TY_INT
    mov w1, #-1
.Ltoc_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltoc_miss_fast:
    mov w0, w1
    mov w1, #0
    ret

// Compile `recv[idx]` via `op_index(self, idx)`.
// Entered with COMP_POS at '[' and runtime receiver in x0.
// Input: w0 = recv_ty_orig (may include TY_CONST)
// Output: w0 = ret_ty (const-propagated if recv was const)
.Lcompile_op_index_get:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov w20, w0                 // recv_ty_orig

    adrp x1, .Ls_op_index@PAGE
    add x1, x1, .Ls_op_index@PAGEOFF
    mov w2, #8
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lcoig_err
    mov w21, w0                 // fn_idx
    mov x22, x1                 // targs_lo
    mov x23, x2                 // targs_hi
    mov w24, w3                 // has_targs

    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]! (push receiver)
    bl .Lemit
    bl .Ladvance                // consume '['
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w25, w0                 // idx_ty
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    cbnz w0, .Lcoig_ret_int

    cmp w25, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0001            // fmov x1, d0
    b 2f
1:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
2:
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (pop receiver)
    bl .Lemit

    mov w0, w21
    mov w1, #2
    and x2, x20, #0xFFFF
    and x9, x25, #0xFFFF
    orr x2, x2, x9, lsl #16
    mov x3, x22
    mov x4, x23
    mov w5, w24
    bl .Lemit_op_call
    mov w1, w20
    bl .Lpropagate_const
    b .Lcoig_done

.Lcoig_err:
    RUSH_ERR ERR_FIELD
.Lcoig_ret_int:
    mov w0, #TY_INT
.Lcoig_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Compile `recv[idx] = val` via `op_index_set(mut self, idx, val)`.
// Entered with COMP_POS at '[' and runtime receiver in x0.
// Inputs: w0 = recv_ty (without TY_CONST), w1 = assign_op
// Output: w0 = ret_ty
.Lcompile_op_index_set:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]
    mov w20, w0                 // recv_ty
    cmp w1, #TOK_EQ
    b.ne .Lcois_reject

    adrp x1, .Ls_op_index_set@PAGE
    add x1, x1, .Ls_op_index_set@PAGEOFF
    mov w2, #12
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lcois_reject
    mov w21, w0                 // fn_idx
    mov x22, x1                 // targs_lo
    mov x23, x2                 // targs_hi
    mov w24, w3                 // has_targs

    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]! (push receiver)
    bl .Lemit
    bl .Ladvance                // consume '['
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w25, w0                 // idx_ty
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    cbnz w0, .Lcois_ret_int
    mov w0, w25
    bl .Lemit_push              // push idx
    bl .Ladvance                // consume '='

    ldr x9, [x19, #COMP_LVAL_RDEPTH]
    str x9, [sp, #-16]!
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w26, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w26
    bl .Lemit_auto_await
    mov w26, w0
    ldr x9, [sp], #16           // root_rdepth
    ldr x10, [x19, #COMP_REGION_DEPTH]
    cmp x9, x10
    b.hs 1f
    cmp w26, #TY_FLOAT
    b.hi .Lcois_reg_err
1:
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 2f
    cmp w26, #TY_FLOAT
    b.hi .Lcois_reject
2:
    cmp w26, #TY_FLOAT
    b.ne 3f
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0002            // fmov x2, d0
    b 4f
3:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0
4:
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (pop idx)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (pop receiver)
    bl .Lemit

    mov w0, w21
    mov w1, #3
    and x2, x20, #0xFFFF
    and x9, x25, #0xFFFF
    orr x2, x2, x9, lsl #16
    and x9, x26, #0xFFFF
    orr x2, x2, x9, lsl #32
    mov x3, x22
    mov x4, x23
    mov w5, w24
    bl .Lemit_op_call
    b .Lcois_done

.Lcois_reg_err:
    RUSH_ERR ERR_REGION_ESCAPE
    b .Lcois_ret_int
.Lcois_reject:
    RUSH_REJECT
.Lcois_ret_int:
    mov w0, #TY_INT
.Lcois_done:
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Builtin `hash(x) -> int` for int, float, str, and structs implementing `op_hash`.
// Entered from .Lparse_primary after '(' is consumed; jumps to .Lp_done or .Lp_undef.
.Lcompile_builtin_hash:
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcb_undef

    bic w9, w21, #TY_CONST
    cbz w9, .Lcbh_int
    cmp w9, #TY_FLOAT
    b.eq .Lcbh_flt
    cmp w9, #TY_STR
    b.eq .Lcbh_str
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lcb_undef
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcb_undef

    mov w0, w21
    adrp x1, .Ls_op_hash@PAGE
    add x1, x1, .Ls_op_hash@PAGEOFF
    mov w2, #7
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lcb_undef
    // w0 = fn_idx, x1 = targs_lo, x2 = targs_hi, w3 = has_targs
    mov x4, x2                  // targs_hi
    mov w5, w3                  // has_targs
    mov x3, x1                  // targs_lo
    mov w1, #1                  // argc = 1
    and x2, x21, #0xFFFF        // arg_mask_lo
    bl .Lemit_op_call
    cmp w0, #TY_INT
    b.ne .Lcb_undef
    b .Lcb_ret_int

.Lcbh_flt:
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
    movz w0, #0xAB00, lsl #16
    movk w0, #0x001F            // adds xzr, x0, x0 (canonicalize -0.0 == +0.0)
    bl .Lemit
    movz w0, #0x9A80, lsl #16
    movk w0, #0x03E0            // csel x0, xzr, x0, eq
    bl .Lemit
.Lcbh_int:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x5FE0            // crc32cx w0, wzr, x0
    bl .Lemit
    b .Lcb_ret_int

.Lcbh_str:
    adrp x0, _rush_asm_str_hash@GOTPAGE
    ldr x0, [x0, _rush_asm_str_hash@GOTPAGEOFF]
    bl .Lemit_local_call
    b .Lcb_ret_int

// Builtin `eq(a, b) -> int` for int, float, str, and structs implementing `op_eq`.
// Entered from .Lparse_primary after '(' is consumed; jumps to .Lp_done or .Lp_undef.
.Lcompile_builtin_eq:
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w21, w0
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lcb_undef
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcb_undef

    bic w9, w21, #TY_CONST
    bic w10, w22, #TY_CONST
    cmp w9, w10
    b.ne .Lcb_undef

    cbz w9, .Lcbe_int
    cmp w9, #TY_FLOAT
    b.eq .Lcbe_flt
    cmp w9, #TY_STR
    b.eq .Lcbe_str
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lcb_undef
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcb_undef

    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (rhs)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (lhs)
    bl .Lemit
    mov w0, w21
    adrp x1, .Ls_op_eq@PAGE
    add x1, x1, .Ls_op_eq@PAGEOFF
    mov w2, #5
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lcb_undef
    mov x4, x2                  // targs_hi
    mov w5, w3                  // has_targs
    mov x3, x1                  // targs_lo
    mov w1, #2                  // argc = 2
    and x2, x21, #0xFFFF
    and x9, x22, #0xFFFF
    orr x2, x2, x9, lsl #16
    bl .Lemit_op_call
    cmp w0, #TY_INT
    b.ne .Lcb_undef
    b .Lcb_ret_int

.Lcbe_int:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    movz w0, #0xEB00, lsl #16
    movk w0, #0x003F            // cmp x1, x0
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
    b .Lcb_ret_int

.Lcbe_flt:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1            // ldr d1, [sp], #16
    bl .Lemit
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2020            // fcmp d1, d0
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
    b .Lcb_ret_int

.Lcbe_str:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_asm_str_eq@GOTPAGE
    ldr x0, [x0, _rush_asm_str_eq@GOTPAGEOFF]
    bl .Lemit_local_call

.Lcb_ret_int:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lcb_undef:
    b .Lp_undef
