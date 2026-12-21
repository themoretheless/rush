// Generics subsystem for Rush ARM64 JIT/AOT compiler:
// - Generic struct & fn/async fn templates ([T, U], up to 8 type params)
// - Recursive type annotation parser (.Lparse_type)
// - Monomorphized struct instantiation (.Linstantiate_gstruct)
// - Structural type unification & inference (.Lunify_type_pattern, .Linfer_fn_targs)
// - Explicit & inferred generic struct literals

// Look up generic struct template token x0 -> returns x0 = gstruct_id (or -1)
.Lfind_gstruct:
    add x1, x19, #COMP_GSTRUCT_INDEX
    mov w2, #511
    add x3, x19, #COMP_GSTRUCTS_OFF
    mov w4, #8
    b .Llookup_name

// Resolve type param token x0 in active TypeEnv -> returns w0 = 1, w1 = ty (or w0 = 0, w1 = 0)
.Lresolve_tparam:
    ldr x2, [x19, #COMP_TENV_N]
    cbz x2, 9f
    ldr x1, [x19, #COMP_TENV_PTR]
    cbz x1, 9f
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // tok
    mov x21, x1                 // tenv ptr
    mov x22, x2                 // count
    mov x23, #0                 // i
1:
    cmp x23, x22
    b.hs 8f
    lsl x3, x23, #5             // TENV_SIZE = 32
    add x24, x21, x3
    ldr x4, [x24, #TENV_HASH_OFF]
    ldr x5, [x20, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne 2f
    ldr w4, [x24, #TENV_LEN_OFF]
    ldr w5, [x20, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne 2f
    ldr x0, [x24, #TENV_PTR_OFF]
    ldr x1, [x20, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbnz w0, 2f
    mov w0, #1
    ldr w1, [x24, #TENV_TY_OFF]
    b 7f
2:
    add x23, x23, #1
    b 1b
8:
    mov w0, #0
    mov w1, #0
7:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
9:
    mov w0, #0
    mov w1, #0
    ret

// Skip one type annotation: Ident followed by zero or more balanced [...] blocks
// Match '>' or split one '>' from TOK_SHR via COMP_PENDING_GT -> w0 = 1/0
.Lmatch_gt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x9, [x19, #COMP_PENDING_GT]
    cbz x9, 1f
    sub x9, x9, #1
    str x9, [x19, #COMP_PENDING_GT]
    mov w0, #1
    b 9f
1:
    bl .Lpeek_kind
    cmp w0, #TOK_GT
    b.ne 2f
    bl .Ladvance
    mov w0, #1
    b 9f
2:
    cmp w0, #TOK_SHR
    b.ne 3f
    bl .Ladvance
    mov x9, #1
    str x9, [x19, #COMP_PENDING_GT]
    mov w0, #1
    b 9f
3:
    mov w0, #0
9:
    ldp x29, x30, [sp], #16
    ret

// Expect '>' (or split TOK_SHR) -> w0 = 0 ok / -1 error
.Lexpect_gt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lmatch_gt
    cbz w0, 1f
    mov w0, #0
    b 9f
1:
    RUSH_REJECT
    mov w0, #-1
9:
    ldp x29, x30, [sp], #16
    ret

// Skip balanced < ... > starting at cur pos, splitting TOK_SHR via COMP_PENDING_GT
.Lskip_angle_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 9f
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 9f
    bl .Ladvance
    mov w20, #1
1:
    cbz w20, 9f
    ldr x9, [x19, #COMP_PENDING_GT]
    cbz x9, 2f
    sub x9, x9, #1
    str x9, [x19, #COMP_PENDING_GT]
    sub w20, w20, #1
    b 1b
2:
    bl .Lpeek_kind
    cbz w0, 9f
    cmp w0, #TOK_LT
    b.ne 3f
    add w20, w20, #1
    bl .Ladvance
    b 1b
3:
    cmp w0, #TOK_GT
    b.ne 4f
    sub w20, w20, #1
    bl .Ladvance
    b 1b
4:
    cmp w0, #TOK_SHR
    b.ne 5f
    bl .Ladvance
    cmp w20, #1
    b.hi 41f
    mov w20, #0
    mov x9, #1
    str x9, [x19, #COMP_PENDING_GT]
    b 1b
41:
    sub w20, w20, #2
    b 1b
5:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lskip_type_annot:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
02:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.ne 03f
    bl .Ladvance
    b 02b
03:
    cmp w0, #TOK_KW_DYN
    b.ne 04f
    bl .Ladvance
    b 02b
04:
    cmp w0, #TOK_KW_FN
    b.ne 041f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 9f
    bl .Lskip_paren_block
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 1f
    bl .Ladvance
    b 02b
041:
    cmp w0, #TOK_LPAREN
    b.ne 01f
    bl .Lskip_paren_block
    b 1f
01:
    cmp w0, #TOK_LBRACE
    b.ne 0f
    bl .Lskip_brace_block
    b 1f
0:
    cmp w0, #TOK_IDENT
    b.ne 9f
    bl .Ladvance
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 9f
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 1f
    bl .Lskip_angle_block
1:
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 9f
    bl .Lpeek_kind
    cmp w0, #TOK_COLON
    b.ne 11f
    bl .Lpeek_next_kind
    cmp w0, #TOK_COLON
    b.ne 11f
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 9f
    bl .Ladvance
    b 1b
11:
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne 9f
    bl .Lskip_brack_block
    b 1b
9:
    ldp x29, x30, [sp], #16
    ret

// Parse '<' P0 (',' P1)* '>' into u64[8] at x0 -> w0 = count (1..8) or -1 on error
.Lparse_tparam_list:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov x20, x0                 // out u64[8]
    mov w21, #0                 // count
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lptl_reject
    mov w0, #TOK_LT
    bl .Lexpect
    cbnz w0, .Lptl_err
1:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptl_reject
    cmp w21, #8
    b.hs .Lptl_reject
    ldr x22, [x19, #COMP_POS]
    bl .Lcur_tok
    mov x23, x0
    // Reject duplicate type parameter names in the same parameter list
    mov w24, #0
2:
    cmp w24, w21
    b.hs 4f
    ldr x0, [x20, x24, lsl #3]
    ldr x1, [x19, #COMP_TOKS]
    lsl x0, x0, #5
    add x25, x1, x0
    ldr x2, [x25, #TOK_VAL_OFF]
    ldr x3, [x23, #TOK_VAL_OFF]
    cmp x2, x3
    b.ne 3f
    ldr w2, [x25, #TOK_LEN_OFF]
    ldr w3, [x23, #TOK_LEN_OFF]
    cmp w2, w3
    b.ne 3f
    ldr x0, [x25, #TOK_PTR_OFF]
    ldr x1, [x23, #TOK_PTR_OFF]
    uxtw x2, w2
    bl _memcmp
    cbz w0, .Lptl_reject
3:
    add w24, w24, #1
    b 2b
4:
    str x22, [x20, x21, lsl #3]
    add w21, w21, #1
    bl .Ladvance
    bl .Lskip_tparam_bound
    cbnz w0, .Lptl_reject
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
    bl .Lexpect_gt
    cbnz w0, .Lptl_err
    mov w0, w21
    b .Lptl_done
.Lptl_reject:
    mov x0, #-1
    RUSH_REJECT
.Lptl_err:
    mov w0, #-1
.Lptl_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Parse '<' Type (',' Type)* '>' -> w0 = count (1..8) or -1, x1 = targs_lo, x2 = targs_hi
.Lparse_targ_list:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, #0                 // count
    mov x21, #0                 // targs_lo
    mov x22, #0                 // targs_hi
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lptal_reject
    mov w0, #TOK_LT
    bl .Lexpect
    cbnz w0, .Lptal_err
1:
    cmp w20, #8
    b.hs .Lptal_reject
    bl .Lparse_type
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lptal_err
    and x0, x0, #0xFFFF
    and w3, w20, #3
    lsl w3, w3, #4
    lsl x2, x0, x3
    tbnz w20, #2, 2f
    orr x21, x21, x2
    b 3f
2:
    orr x22, x22, x2
3:
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
    bl .Lexpect_gt
    cbnz w0, .Lptal_err
    mov w0, w20
    mov x1, x21
    mov x2, x22
    b .Lptal_done
.Lptal_reject:
    mov x0, #-1
    RUSH_REJECT
.Lptal_err:
    mov w0, #-1
    mov x1, #0
    mov x2, #0
.Lptal_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Parse full recursive type annotation starting at COMP_POS (advances PAST type) -> w0 = TY_*
.Lparse_type:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]

    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.ne 0f
    bl .Ladvance
    bl .Lparse_type
    mov w21, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    tbnz w21, #13, .Lpt_err_after
    tbnz w21, #14, .Lpt_err_after
    tbnz w21, #15, 1f
    cmp w21, #TY_STRUCT_BASE
    b.hs 1f
    cmp w21, #TY_F32_BUF
    b.eq 1f
    sub w9, w21, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpt_err_after
1:
    orr w21, w21, #TY_CONST
    b .Lpt_ret_w21
0:
    cmp w0, #TOK_LPAREN
    b.eq .Lpt_tuple
    cmp w0, #TOK_LBRACE
    b.eq .Lpt_record
    cmp w0, #TOK_KW_FN
    b.eq .Lpt_delegate
    cmp w0, #TOK_KW_DYN
    b.ne 01f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpt_err_after
    bl .Lcur_tok
    bl .Lfind_trait
    cmp x0, #0
    b.lt .Lpt_err_after
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x0, x3
    add x2, x2, x3
    ldr w0, [x2, #TRAIT_DYN_SID_OFF]
    add w21, w0, #TY_STRUCT_BASE
    ldr w9, [x2, #TRAIT_NTPARAMS_OFF]
    cbnz w9, .Lpt_err_after
    bl .Ladvance
    b .Lpt_opt_array
01:
    cmp w0, #TOK_IDENT
    b.ne .Lpt_err
    bl .Lcur_tok
    mov x20, x0                 // type ident tok
    bl .Ladvance

    // 1. Active type parameter in TypeEnv
    mov x0, x20
    bl .Lresolve_tparam
    cbz w0, .Lpt_chk_prim
    mov w21, w1
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_ret_w21
    bl .Lpeek_kind
    cmp w0, #TOK_COLON
    b.ne 100f
    bl .Lpeek_next_kind
    cmp w0, #TOK_COLON
    b.ne 100f
    bl .Ladvance                // ':'
    bl .Ladvance                // ':'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpt_err_after
    bl .Lcur_tok
    mov x1, x0
    mov w0, w21
    bl .Lresolve_assoc_type
    cmp w0, #0
    b.lt .Lpt_err_after
    mov w21, w0
    bl .Ladvance                // consume assoc ident
100:
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne .Lpt_ret_w21
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.ne .Lpt_err_after
    bl .Ladvance
    tst w21, #(TY_ARRAY | TY_TASK)
    b.ne .Lpt_err_after
    bic w21, w21, #TY_CONST
    cbz w21, 101f
    cmp w21, #TY_FLOAT
    b.eq 101f
    cmp w21, #TY_STR
    b.eq 101f
    cmp w21, #TY_RANGE
    b.eq 101f
    cmp w21, #TY_STRUCT_BASE
    b.lo .Lpt_err_after
101:
    orr w21, w21, #TY_ARRAY
    b .Lpt_ret_w21

.Lpt_chk_prim:
    mov x0, x20
    adrp x1, .Ls_int@PAGE
    add x1, x1, .Ls_int@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, .Lpt_is_int
    mov x0, x20
    adrp x1, .Ls_i64@PAGE
    add x1, x1, .Ls_i64@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, .Lpt_is_int
    mov x0, x20
    adrp x1, .Ls_bool@PAGE
    add x1, x1, .Ls_bool@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, .Lpt_is_int
    mov x0, x20
    adrp x1, .Ls_float@PAGE
    add x1, x1, .Ls_float@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, .Lpt_is_flt
    mov x0, x20
    adrp x1, .Ls_f64@PAGE
    add x1, x1, .Ls_f64@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, .Lpt_is_flt
    mov x0, x20
    adrp x1, .Ls_num@PAGE
    add x1, x1, .Ls_num@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, .Lpt_is_flt
    mov x0, x20
    adrp x1, .Ls_number@PAGE
    add x1, x1, .Ls_number@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, .Lpt_is_flt
    mov x0, x20
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lpt_is_ibuf
    mov x0, x20
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lpt_is_fbuf
    mov x0, x20
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lpt_is_f32buf
    mov x0, x20
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, .Lpt_is_ubuf
    mov x0, x20
    adrp x1, .Ls_str@PAGE
    add x1, x1, .Ls_str@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, .Lpt_is_str
    mov x0, x20
    adrp x1, .Ls_Range@PAGE
    add x1, x1, .Ls_Range@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, .Lpt_is_range
    mov x0, x20
    adrp x1, .Ls_atomic_i64@PAGE
    add x1, x1, .Ls_atomic_i64@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lpt_is_atomic
    mov x0, x20
    adrp x1, .Ls_chan@PAGE
    add x1, x1, .Ls_chan@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, .Lpt_is_chan

    // Task[T] type constructor (nested Task[Task[...]] and Task[...][] rejected)
    mov x0, x20
    adrp x1, .Ls_Task@PAGE
    add x1, x1, .Ls_Task@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lpt_chk_mutex_type
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_err_after
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lpt_err_after
    bl .Ladvance
    bl .Lparse_type
    mov w21, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    bl .Lexpect_gt
    cbnz w0, .Lpt_err_ret_int
    tbnz w21, #14, .Lpt_err_after
    orr w21, w21, #TY_TASK
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_ret_w21
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.eq .Lpt_err_after
    b .Lpt_ret_w21

.Lpt_chk_mutex_type:
    // Mutex<T> type constructor
    mov x0, x20
    adrp x1, .Ls_Mutex_type@PAGE
    add x1, x1, .Ls_Mutex_type@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lpt_chk_gstruct_start
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_err_after
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lpt_err_after
    bl .Ladvance
    bl .Lparse_type
    mov w21, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    bl .Lexpect_gt
    cbnz w0, .Lpt_err_ret_int
    tbnz w21, #14, .Lpt_err_after
    ldr x22, [x19, #COMP_NSTRUCTS]
    mov x23, #0
1:
    cmp x23, x22
    b.hs 2f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x4, x2, x3
    ldr w9, [x4, #SDEF_IS_MUTEX_OFF]
    cbz w9, 10f
    ldr w9, [x4, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
    cmp w9, w21
    b.eq 3f
10:
    add x23, x23, #1
    b 1b
2:
    cmp x22, #MAX_STRUCTS
    b.hs .Lpt_err_after
    mov x23, x22
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x4, x2, x3
    str xzr, [x4, #SDEF_HASH_OFF]
    adrp x9, .Ls_mutex@PAGE
    add x9, x9, .Ls_mutex@PAGEOFF
    str x9, [x4, #SDEF_PTR_OFF]
    mov w9, #5
    str w9, [x4, #SDEF_LEN_OFF]
    mov w9, #1
    str w9, [x4, #SDEF_NFIELDS_OFF]
    str wzr, [x4, #SDEF_GEN_ID_OFF]
    str wzr, [x4, #SDEF_IS_ENUM_OFF]
    str wzr, [x4, #SDEF_VPAY_MASK_OFF]
    str wzr, [x4, #SDEF_IS_TUPLE_OFF]
    str w9, [x4, #SDEF_IS_CONST_OFF]
    str wzr, [x4, #SDEF_IS_RECORD_OFF]
    str w9, [x4, #SDEF_IS_MUTEX_OFF]
    str wzr, [x4, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x4, #SDEF_IS_DYN_OFF]
    str wzr, [x4, #SDEF_IS_DELEGATE_OFF]
    str w21, [x4, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
3:
    add w21, w23, #TY_STRUCT_BASE
    b .Lpt_opt_array

.Lpt_chk_gstruct_start:
    // 2. Generic struct instantiation: GStruct<Type1, ...>
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lpt_chk_struct
    mov w22, w0                 // gstruct_id
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_err_after
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lpt_err_after         // bare generic struct name is invalid in type pos
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.lt .Lpt_err_ret_int
    add x3, x19, #COMP_GSTRUCTS_OFF
    lsl x4, x22, #8
    add x3, x3, x4
    ldr w4, [x3, #GSDEF_NTPARAMS_OFF]
    cmp w0, w4
    b.ne .Lpt_err_after
    mov w0, w22
    bl .Linstantiate_gstruct    // x0 = sid or -1
    cmp x0, #0
    b.lt .Lpt_err_ret_int
    add w21, w0, #TY_STRUCT_BASE
    b .Lpt_opt_array

.Lpt_chk_struct:
    // 3. Concrete struct: StructName or StructName[]
    mov x0, x20
    bl .Lfind_struct
    cmp x0, #0
    b.lt .Lpt_err_after         // unknown type name
    add w21, w0, #TY_STRUCT_BASE

.Lpt_opt_array:
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_ret_w21
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne .Lpt_ret_w21
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.ne .Lpt_err_after
    bl .Ladvance
    orr w21, w21, #TY_ARRAY
    b .Lpt_ret_w21

.Lpt_is_int:
    mov w21, #TY_INT
    b .Lpt_prim_arr_ok
.Lpt_is_flt:
    mov w21, #TY_FLOAT
    b .Lpt_prim_arr_ok
.Lpt_is_ibuf:
    mov w21, #TY_I64_BUF
    b .Lpt_prim_no_arr
.Lpt_is_fbuf:
    mov w21, #TY_F64_BUF
    b .Lpt_prim_no_arr
.Lpt_is_f32buf:
    mov w21, #TY_F32_BUF
    b .Lpt_prim_no_arr
.Lpt_is_ubuf:
    mov w21, #TY_U8_BUF
    b .Lpt_prim_no_arr
.Lpt_is_str:
    mov w21, #TY_STR
    b .Lpt_prim_arr_ok
.Lpt_is_range:
    mov w21, #TY_RANGE
.Lpt_prim_arr_ok:
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_ret_w21
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne .Lpt_ret_w21
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.ne .Lpt_err_after
    bl .Ladvance
    orr w21, w21, #TY_ARRAY
    b .Lpt_ret_w21
.Lpt_is_atomic:
    mov w21, #TY_ATOMIC_I64
    b .Lpt_prim_no_arr
.Lpt_is_chan:
    mov w21, #TY_CHAN
.Lpt_prim_no_arr:
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lpt_ret_w21
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.eq .Lpt_err_after
.Lpt_ret_w21:
    mov w0, w21
    b .Lpt_done
.Lpt_err_after:
    // COMP_POS is right after the consumed bad token -> 1-based error index = COMP_POS
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, .Lpt_err_ret_int
    ldr x0, [x19, #COMP_POS]
    str x0, [x19, #COMP_ERR]
    b .Lpt_err_ret_int
.Lpt_err:
    mov x0, #-1
    RUSH_REJECT
.Lpt_err_ret_int:
    mov w0, #TY_INT
    b .Lpt_done
.Lpt_tuple:
    bl .Ladvance                // consume '('
    mov w22, #0                 // count
.Lpt_tup_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lpt_tup_end
    cmp w22, #8
    b.hs .Lpt_err_after
    bl .Lparse_type
    mov w21, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    add x23, sp, #48
    str w21, [x23, x22, lsl #2]
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lpt_tup_loop
.Lpt_tup_end:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpt_err_ret_int
    cmp w22, #2
    b.lo .Lpt_err_after
    add x0, sp, #48
    mov w1, w22
    bl .Lintern_tuple
    cmp x0, #0
    b.lt .Lpt_err_after
    add w21, w0, #TY_STRUCT_BASE
    b .Lpt_opt_array

.Lpt_delegate:
    bl .Ladvance                // consume 'fn'
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lpt_err_ret_int
    mov w22, #0                 // nparams (0..4)
.Lpt_del_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lpt_del_end
    cmp w22, #4
    b.hs .Lpt_err_after
    bl .Lparse_type
    mov w21, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    add x23, sp, #48
    str w21, [x23, x22, lsl #2]
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lpt_del_loop
.Lpt_del_end:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpt_err_ret_int
    mov w0, #TOK_ARROW
    bl .Lexpect
    cbnz w0, .Lpt_err_ret_int
    bl .Lparse_type
    mov w2, w0                  // ret_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_err_ret_int
    mov w0, w22
    add x1, sp, #48
    bl .Lintern_delegate
    cmp x0, #0
    b.lt .Lpt_err_after
    add w21, w0, #TY_STRUCT_BASE
    b .Lpt_opt_array

.Lpt_record:
    bl .Ladvance                // consume '{'
    sub sp, sp, #272            // [0..255] = SFLD[8]
    mov w22, #0                 // nfields
.Lpt_rec_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpt_rec_end
    cmp w22, #8
    b.hs .Lpt_rec_err
    cmp w0, #TOK_IDENT
    b.ne .Lpt_rec_err
    bl .Lcur_tok
    mov x23, x0                 // field name tok
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lexpect
    cbnz w0, .Lpt_rec_err2
    bl .Lparse_type
    mov w21, w0                 // field ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpt_rec_err2
    lsl x3, x22, #5
    add x4, sp, x3
    ldr x5, [x23, #TOK_VAL_OFF]
    ldr x6, [x23, #TOK_PTR_OFF]
    ldr w7, [x23, #TOK_LEN_OFF]
    str x5, [x4, #SFLD_HASH_OFF]
    str x6, [x4, #SFLD_PTR_OFF]
    str w7, [x4, #SFLD_LEN_OFF]
    str w21, [x4, #SFLD_TY_OFF]
    str w22, [x4, #SFLD_IDX_OFF]
    str wzr, [x4, #SFLD_PRIV_OFF]
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lpt_rec_loop
.Lpt_rec_end:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lpt_rec_err2
    cbz w22, .Lpt_rec_err
    mov x0, sp
    mov w1, w22
    bl .Lintern_record
    add sp, sp, #272
    cmp x0, #0
    b.lt .Lpt_err_after
    add w21, w0, #TY_STRUCT_BASE
    b .Lpt_opt_array
.Lpt_rec_err:
    add sp, sp, #272
    b .Lpt_err_after
.Lpt_rec_err2:
    add sp, sp, #272
    b .Lpt_err_ret_int

.Lpt_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Instantiate or look up monomorphized StructDef for (w0 = gstruct_id, x1 = targs_lo, x2 = targs_hi)
// Returns x0 = sid >= 0, or -1 on error
.Linstantiate_gstruct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    mov w20, w0                 // gstruct_id
    mov x21, x1                 // targs_lo
    mov x22, x2                 // targs_hi
    add x23, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x20, #8
    add x23, x23, x3            // GStructDef*

    // Check existing instantiations on GSDEF_HEAD_OFF
    ldr w3, [x23, #GSDEF_HEAD_OFF]
1:
    cbz w3, 2f
    sub w3, w3, #1
    add x4, x19, #COMP_STRUCTS_OFF
    lsl x5, x3, #11
    add x4, x4, x5
    add x8, x4, #SDEF_TARGS_OFF
    ldp x6, x7, [x8]
    cmp x6, x21
    ccmp x7, x22, #0, eq
    b.ne 3f
    mov x0, x3
    b .Ligs_ret_early
3:
    ldr w3, [x4, #SDEF_NEXT_INST_OFF]
    b 1b

2:
    // Recursion guard & StructDef table capacity check
    ldr x0, [x23, #GSDEF_TOK_OFF]
    mov x1, x21
    mov x2, x22
    bl .Lcheck_tparam_bounds
    cbz w0, 21f
    RUSH_REJECT
    b .Ligs_reject_early
21:
    ldr x9, [x19, #COMP_INST_DEPTH]
    cmp x9, #32
    b.hs .Ligs_reject_early
    ldr x24, [x19, #COMP_NSTRUCTS]
    cmp x24, #MAX_STRUCTS
    b.hs .Ligs_reject_early

    // Allocate stack frame: [0..15]=x26,x27, [16..47]=saved POS/TENV_PTR/TENV_N/PENDING_GT, [48..303]=TypeEnv[8], [304]=fld_flags
    sub sp, sp, #320
    stp x26, x27, [sp, #0]
    ldr x2, [x19, #COMP_POS]
    ldr x3, [x19, #COMP_TENV_PTR]
    ldr x4, [x19, #COMP_TENV_N]
    ldr x5, [x19, #COMP_PENDING_GT]
    str x2, [sp, #16]
    str x3, [sp, #24]
    str x4, [sp, #32]
    str x5, [sp, #40]
    str xzr, [x19, #COMP_PENDING_GT]

    add x9, x9, #1
    str x9, [x19, #COMP_INST_DEPTH]

    // Pre-publish StructDef[sid] BEFORE parsing fields to allow self/mutual recursion
    add x2, x24, #1
    str x2, [x19, #COMP_NSTRUCTS]
    add x25, x19, #COMP_STRUCTS_OFF
    lsl x3, x24, #11
    add x25, x25, x3            // StructDef*

    ldr x4, [x23, #GSDEF_HASH_OFF]
    ldr x5, [x23, #GSDEF_PTR_OFF]
    ldr w6, [x23, #GSDEF_LEN_OFF]
    str x4, [x25, #SDEF_HASH_OFF]
    str x5, [x25, #SDEF_PTR_OFF]
    str w6, [x25, #SDEF_LEN_OFF]
    add w4, w20, #1
    str w4, [x25, #SDEF_GEN_ID_OFF]
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    str w9, [x25, #SDEF_IS_ENUM_OFF]
    str wzr, [x25, #SDEF_VPAY_MASK_OFF]
    str wzr, [x25, #SDEF_IS_TUPLE_OFF]
    str wzr, [x25, #SDEF_IS_RECORD_OFF]
    str wzr, [x25, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x25, #SDEF_IS_DYN_OFF]
    str wzr, [x25, #SDEF_IS_DELEGATE_OFF]
    ldr w9, [x23, #GSDEF_IS_CONST_OFF]
    str w9, [x25, #SDEF_IS_CONST_OFF]
    ldr w9, [x23, #GSDEF_TESTABLE_OFF]
    str w9, [x25, #SDEF_TESTABLE_OFF]
    ldr x9, [x23, #GSDEF_BODY_TOK_OFF]
    str x9, [x25, #SDEF_BODY_TOK_OFF]
    ldr w26, [x23, #GSDEF_NTPARAMS_OFF]
    str w26, [x25, #SDEF_NTARGS_OFF]
    str wzr, [x25, #SDEF_NFIELDS_OFF]
    add x8, x25, #SDEF_TARGS_OFF
    stp x21, x22, [x8]
    ldr w4, [x23, #GSDEF_HEAD_OFF]
    str w4, [x25, #SDEF_NEXT_INST_OFF]
    add w4, w24, #1
    str w4, [x23, #GSDEF_HEAD_OFF]

    // Build TypeEnv[0..ntparams-1] at [sp, #48]
    add x2, sp, #48
    mov w3, #0
.Ligs_tenv_loop:
    cmp w3, w26
    b.hs .Ligs_tenv_done
    add x4, x23, #GSDEF_TPARAM_TOKS_OFF
    ldr x4, [x4, x3, lsl #3]
    ldr x5, [x19, #COMP_TOKS]
    lsl x4, x4, #5
    add x4, x5, x4
    ldr x5, [x4, #TOK_VAL_OFF]
    ldr x6, [x4, #TOK_PTR_OFF]
    ldr w7, [x4, #TOK_LEN_OFF]
    lsl x8, x3, #5
    add x8, x2, x8
    str x5, [x8, #TENV_HASH_OFF]
    str x6, [x8, #TENV_PTR_OFF]
    str w7, [x8, #TENV_LEN_OFF]
    and w9, w3, #3
    lsl w9, w9, #4
    cmp w3, #4
    csel x10, x21, x22, lo
    lsr x10, x10, x9
    and w10, w10, #0xFFFF
    str w10, [x8, #TENV_TY_OFF]
    add w3, w3, #1
    b .Ligs_tenv_loop
.Ligs_tenv_done:
    str x2, [x19, #COMP_TENV_PTR]
    uxtw x26, w26
    str x26, [x19, #COMP_TENV_N]
    ldr x2, [x23, #GSDEF_BODY_TOK_OFF]
    str x2, [x19, #COMP_POS]

    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Ligs_cleanup_err
.Ligs_fld_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Ligs_fld_end
    cbz w0, .Ligs_fld_reject
    str wzr, [sp, #304]
    ldr w9, [x25, #SDEF_IS_ENUM_OFF]
    cbnz w9, 1f
    bl .Lparse_field_mods
    str w0, [sp, #304]
    bl .Lpeek_kind
1:
    cmp w0, #TOK_IDENT
    b.ne .Ligs_fld_reject
    bl .Lcur_tok
    mov x26, x0                 // field name tok
    bl .Ladvance
    ldr w9, [x25, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Ligs_enum_var
    mov w0, #TOK_COLON
    bl .Lmatch
    mov w27, #TY_INT
    cbz w0, .Ligs_fld_store
    bl .Lparse_type
    mov w27, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Ligs_cleanup_err
    b .Ligs_fld_store
.Ligs_enum_var:
    mov w27, #TY_INT
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Ligs_fld_store
    ldr w3, [x25, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Ligs_fld_reject
    ldr w9, [x25, #SDEF_VPAY_MASK_OFF]
    mov w10, #1
    lsl w10, w10, w3
    orr w9, w9, w10
    str w9, [x25, #SDEF_VPAY_MASK_OFF]
    bl .Lparse_type
    mov w27, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Ligs_cleanup_err
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Ligs_cleanup_err
    b .Ligs_fld_store
.Ligs_fld_store:
    ldr w3, [x25, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Ligs_fld_reject
    add x4, x25, #SDEF_FIELDS_OFF
    lsl x5, x3, #5
    add x4, x4, x5
    ldr x6, [x26, #TOK_VAL_OFF]
    ldr x7, [x26, #TOK_PTR_OFF]
    ldr w8, [x26, #TOK_LEN_OFF]
    str x6, [x4, #SFLD_HASH_OFF]
    str x7, [x4, #SFLD_PTR_OFF]
    str w8, [x4, #SFLD_LEN_OFF]
    str w27, [x4, #SFLD_TY_OFF]
    str w3, [x4, #SFLD_IDX_OFF]
    ldr w9, [sp, #304]
    str w9, [x4, #SFLD_PRIV_OFF]
    add w3, w3, #1
    str w3, [x25, #SDEF_NFIELDS_OFF]
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Ligs_fld_loop
.Ligs_fld_end:
    bl .Ladvance                // consume '}'
    mov x0, x24                 // sid
    b .Ligs_cleanup
.Ligs_fld_reject:
    mov x0, #-1
    RUSH_REJECT
.Ligs_cleanup_err:
    mov x0, #-1
.Ligs_cleanup:
    ldr x9, [x19, #COMP_INST_DEPTH]
    sub x9, x9, #1
    str x9, [x19, #COMP_INST_DEPTH]
    ldr x2, [sp, #16]
    ldr x3, [sp, #24]
    ldr x4, [sp, #32]
    ldr x5, [sp, #40]
    str x2, [x19, #COMP_POS]
    str x3, [x19, #COMP_TENV_PTR]
    str x4, [x19, #COMP_TENV_N]
    str x5, [x19, #COMP_PENDING_GT]
    ldp x26, x27, [sp, #0]
    add sp, sp, #320
    b .Ligs_ret_early
.Ligs_reject_early:
    mov x0, #-1
    RUSH_REJECT
    mov x0, #-1
.Ligs_ret_early:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Find field x1_tok on generic template w0_gid -> x0 = field_idx (or -1), x1 = field_ty_tok_pos (or -1)
.Lfind_gstruct_field:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]

    mov w20, w0                 // gstruct_id
    mov x21, x1                 // field_tok
    ldr x26, [x19, #COMP_POS]   // saved COMP_POS
    ldr x2, [x19, #COMP_PENDING_GT]
    str x2, [sp, #72]
    str xzr, [x19, #COMP_PENDING_GT]

    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x20, #8
    add x2, x2, x3
    ldr x3, [x2, #GSDEF_BODY_TOK_OFF]
    str x3, [x19, #COMP_POS]

    mov w0, #TOK_LBRACE
    bl .Lmatch
    cbz w0, .Lfgf_miss
    mov w22, #0                 // field_idx
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lfgf_miss
    cbz w0, .Lfgf_miss
    bl .Lparse_field_mods
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfgf_miss
    cmp w0, #TOK_IDENT
    b.ne .Lfgf_miss
    bl .Lcur_tok
    mov x23, x0
    // Compare x23 vs x21
    mov w24, #0
    ldr x4, [x23, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne 2f
    ldr w4, [x23, #TOK_LEN_OFF]
    ldr w5, [x21, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne 2f
    ldr x0, [x23, #TOK_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbnz w0, 2f
    mov w24, #1
2:
    bl .Ladvance                // consume field name
    mov w0, #TOK_COLON
    bl .Lmatch
    mov x25, #-1
    cbz w0, 3f
    ldr x25, [x19, #COMP_POS]   // field_ty_tok_pos
    bl .Lskip_type_annot
3:
    cbz w24, 4f
    mov w0, w22
    mov x1, x25
    b .Lfgf_done
4:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b 1b
.Lfgf_miss:
    mov x0, #-1
    mov x1, #-1
.Lfgf_done:
    str x26, [x19, #COMP_POS]
    ldr x2, [sp, #72]
    str x2, [x19, #COMP_PENDING_GT]
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Check if parameter w1 of FnDef[w0] has type annotation starting with 'Task' -> w0 = 1/0
.Lfn_param_wants_task:
    mov w2, #0
    b .Lfn_param_query

// Check if parameter w1 of FnDef[w0] is declared 'mut' -> w0 = 1/0
.Lfn_param_is_mut:
    mov w2, #1

// w0 = fn_idx, w1 = param_idx, w2 = mode (0=wants Task, 1=is mut) -> w0 = 1/0
.Lfn_param_query:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]
    mov w20, w0                 // fn_idx
    mov w21, w1                 // param_idx
    mov w26, w2                 // mode
    ldr x22, [x19, #COMP_POS]
    ldr x23, [x19, #COMP_PENDING_GT]
    mov w25, #0                 // res = 0

    str xzr, [x19, #COMP_PENDING_GT]
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x20, #6
    add x4, x4, x5
    ldr x5, [x4, #FNDEF_TOK_OFF]
    add x5, x5, #1
    str x5, [x19, #COMP_POS]

    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 0f
    bl .Lskip_angle_block
    str xzr, [x19, #COMP_PENDING_GT]
0:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lfpwt_done
    mov w24, #0                 // i
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lfpwt_done
    cbz w0, .Lfpwt_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    cbz w26, 10f
    cmp w24, w21
    b.ne 10f
    mov w25, w0
    b .Lfpwt_done
10:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfpwt_done
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbnz w26, 2f
    cmp w24, w21
    b.ne 2f
    cbz w0, .Lfpwt_done
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfpwt_done
    bl .Lcur_tok
    adrp x1, .Ls_Task@PAGE
    add x1, x1, .Ls_Task@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    mov w25, w0
    b .Lfpwt_done
2:
    cbz w0, 3f
    bl .Lskip_type_annot
3:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 31f
    bl .Lskip_default_expr
31:
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
.Lfpwt_done:
    str x22, [x19, #COMP_POS]
    str x23, [x19, #COMP_PENDING_GT]
    mov w0, w25
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Unify type syntax at COMP_POS against actual_ty (w0).
// Inputs: w0=actual_ty, x1=tparam_toks (u64[8]), w2=ntparams, x3=inferred (u32[8])
// Output: w0=0 ok / -1 mismatch, w1=expected concrete ty (or -1 if polymorphic)
.Lunify_type_pattern:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    mov w20, w0                 // actual_ty
    mov x21, x1                 // tparam_toks
    mov w22, w2                 // ntparams
    mov x23, x3                 // inferred
    ldr x24, [x19, #COMP_POS]   // start_pos

    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lutp_fail
    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.eq .Lutp_const
    cmp w0, #TOK_LPAREN
    b.eq .Lutp_tuple
    cmp w0, #TOK_LBRACE
    b.eq .Lutp_rec
    cmp w0, #TOK_IDENT
    b.ne .Lutp_fail
    bl .Lcur_tok
    mov x25, x0                 // ident tok
    bl .Ladvance
    b .Lutp_ident
.Lutp_const:
    bl .Ladvance
    tbnz w20, #14, .Lutp_fail
    bic w9, w20, #TY_CONST
    tbnz w9, #15, 10f
    cmp w9, #TY_STRUCT_BASE
    b.hs 10f
    cmp w9, #TY_F32_BUF
    b.eq 10f
    sub w10, w9, #TY_I64_BUF
    cmp w10, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lutp_fail
10:
    mov w0, w9
    mov x1, x21
    mov w2, w22
    mov x3, x23
    bl .Lunify_type_pattern
    cbnz w0, .Lutp_fail
    cmn w1, #1
    b.eq 11f
    orr w1, w1, #TY_CONST
11:
    mov w0, #0
    b .Lutp_ret
.Lutp_tuple:
    tbnz w20, #13, .Lutp_fail
    tbnz w20, #15, .Lutp_fail
    tbnz w20, #14, .Lutp_fail
    cmp w20, #TY_STRUCT_BASE
    b.lt .Lutp_fail
    sub w26, w20, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x26, #11
    add x27, x2, x3
    ldr w9, [x27, #SDEF_IS_TUPLE_OFF]
    cbz w9, .Lutp_fail
    bl .Ladvance                // consume '('
    ldr w28, [x27, #SDEF_NFIELDS_OFF]
    mov w26, #0                 // i
.Lutp_tup_loop:
    cmp w26, w28
    b.hs .Lutp_tup_end
    add x4, x27, #SDEF_FIELDS_OFF
    lsl x5, x26, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]
    mov x1, x21
    mov w2, w22
    mov x3, x23
    bl .Lunify_type_pattern
    cbnz w0, .Lutp_fail
    add w26, w26, #1
    cmp w26, w28
    b.hs .Lutp_tup_loop
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lutp_fail
    b .Lutp_tup_loop
.Lutp_tup_end:
    mov w0, #TOK_COMMA
    bl .Lmatch
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lutp_fail
    mov w0, #0
    mov w1, w20
    b .Lutp_ret

.Lutp_rec:
    tbnz w20, #13, .Lutp_fail
    tbnz w20, #15, .Lutp_fail
    tbnz w20, #14, .Lutp_fail
    cmp w20, #TY_STRUCT_BASE
    b.lt .Lutp_fail
    sub w26, w20, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x26, #11
    add x27, x2, x3
    ldr w9, [x27, #SDEF_IS_RECORD_OFF]
    cbz w9, .Lutp_fail
    bl .Ladvance                // consume '{'
    ldr w28, [x27, #SDEF_NFIELDS_OFF]
    mov w26, #0                 // i
.Lutp_rec_loop:
    cmp w26, w28
    b.hs .Lutp_rec_end
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lutp_fail
    bl .Lcur_tok
    mov x25, x0                 // pattern field tok
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lexpect
    cbnz w0, .Lutp_fail
    add x4, x27, #SDEF_FIELDS_OFF
    lsl x5, x26, #5
    add x4, x4, x5
    ldr x9, [x4, #SFLD_HASH_OFF]
    ldr x10, [x25, #TOK_VAL_OFF]
    cmp x9, x10
    b.ne .Lutp_fail
    ldr w9, [x4, #SFLD_LEN_OFF]
    ldr w10, [x25, #TOK_LEN_OFF]
    cmp w9, w10
    b.ne .Lutp_fail
    stp x4, xzr, [sp, #-16]!
    ldr x0, [x4, #SFLD_PTR_OFF]
    ldr x1, [x25, #TOK_PTR_OFF]
    uxtw x2, w9
    bl _memcmp
    ldp x4, xzr, [sp], #16
    cbnz w0, .Lutp_fail
    ldr w0, [x4, #SFLD_TY_OFF]
    mov x1, x21
    mov w2, w22
    mov x3, x23
    bl .Lunify_type_pattern
    cbnz w0, .Lutp_fail
    add w26, w26, #1
    cmp w26, w28
    b.hs .Lutp_rec_loop
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lutp_fail
    b .Lutp_rec_loop
.Lutp_rec_end:
    mov w0, #TOK_COMMA
    bl .Lmatch
    mov w0, #TOK_RBRACE
    bl .Lexpect
    cbnz w0, .Lutp_fail
    mov w0, #0
    mov w1, w20
    b .Lutp_ret

.Lutp_ident:

    // Case A: ident matches one of tparam_toks[0..ntparams-1]
    mov w26, #0
.Lutp_tp_loop:
    cmp w26, w22
    b.hs .Lutp_chk_gstruct
    ldr x0, [x21, x26, lsl #3]
    ldr x1, [x19, #COMP_TOKS]
    lsl x0, x0, #5
    add x27, x1, x0
    ldr x4, [x27, #TOK_VAL_OFF]
    ldr x5, [x25, #TOK_VAL_OFF]
    cmp x4, x5
    b.ne .Lutp_tp_next
    ldr w4, [x27, #TOK_LEN_OFF]
    ldr w5, [x25, #TOK_LEN_OFF]
    cmp w4, w5
    b.ne .Lutp_tp_next
    ldr x0, [x27, #TOK_PTR_OFF]
    ldr x1, [x25, #TOK_PTR_OFF]
    uxtw x2, w4
    bl _memcmp
    cbnz w0, .Lutp_tp_next

    // Matched type param w26; check optional '[]'
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 1f
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne 1f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.ne .Lutp_fail
    bl .Ladvance
    tbnz w20, #14, .Lutp_fail
    tbz w20, #15, .Lutp_fail
    and w27, w20, #0x7FFF
    bic w27, w27, #TY_CONST
    cbz w27, 2f
    cmp w27, #TY_FLOAT
    b.eq 2f
    cmp w27, #TY_STR
    b.eq 2f
    cmp w27, #TY_STRUCT_BASE
    b.lo .Lutp_fail
    b 2f
1:
    mov w27, w20
2:
    ldr w9, [x23, x26, lsl #2]
    cmn w9, #1
    b.ne 3f
    str w27, [x23, x26, lsl #2]
    b 4f
3:
    cmp w9, w27
    b.ne .Lutp_fail
4:
    mov w0, #0
    mov w1, #-1
    b .Lutp_ret
.Lutp_tp_next:
    add w26, w26, #1
    b .Lutp_tp_loop

.Lutp_chk_gstruct:
    // Task<Pattern>
    mov x0, x25
    adrp x1, .Ls_Task@PAGE
    add x1, x1, .Ls_Task@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lutp_gstruct_body
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lutp_fail
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lutp_fail
    bl .Ladvance
    tbz w20, #14, .Lutp_fail
    bic w0, w20, #TY_TASK
    mov x1, x21
    mov w2, w22
    mov x3, x23
    bl .Lunify_type_pattern
    cbnz w0, .Lutp_fail
    bl .Lmatch_gt
    cbz w0, .Lutp_fail
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 7f
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.eq .Lutp_fail
7:
    mov w0, #0
    mov w1, #-1
    b .Lutp_ret

.Lutp_gstruct_body:
    // Case B: ident is a generic struct GStruct<...>
    mov x0, x25
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lutp_concrete
    mov w26, w0                 // gid
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, .Lutp_fail
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lutp_fail
    ldr x0, [x19, #COMP_POS]
    add x0, x0, #1
    str x0, [sp, #88]           // after_lt
    bl .Lskip_angle_block
    mov w28, #0                 // is_arr = 0
    ldr x9, [x19, #COMP_PENDING_GT]
    cbnz x9, 1f
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne 1f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.ne .Lutp_fail
    bl .Ladvance
    mov w28, #1
1:
    ldr x0, [x19, #COMP_POS]
    ldr x1, [x19, #COMP_PENDING_GT]
    str x0, [sp, #96]           // end_pos
    str x1, [sp, #120]          // end_pending_gt
    tbnz w20, #13, .Lutp_fail
    tbnz w20, #14, .Lutp_fail
    cbz w28, 2f
    tbz w20, #15, .Lutp_fail
    and w20, w20, #0x7FFF
    b 3f
2:
    tbnz w20, #15, .Lutp_fail
3:
    cmp w20, #TY_STRUCT_BASE
    b.lo .Lutp_fail
    sub w27, w20, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x27, #11
    add x27, x2, x3             // StructDef*
    ldr w4, [x27, #SDEF_GEN_ID_OFF]
    add w5, w26, #1
    cmp w4, w5
    b.ne .Lutp_fail

    ldr x0, [sp, #88]
    str x0, [x19, #COMP_POS]    // rewind to first type arg inside '<'
    str xzr, [x19, #COMP_PENDING_GT]
    add x8, x27, #SDEF_TARGS_OFF
    ldp x0, x1, [x8]
    str x0, [sp, #104]          // targs_lo
    str x1, [sp, #112]          // targs_hi
    ldr w28, [x27, #SDEF_NTARGS_OFF]
    mov w26, #0                 // j
4:
    cmp w26, w28
    b.hs 5f
    and w4, w26, #3
    lsl w4, w4, #4
    ldr x5, [sp, #104]
    ldr x6, [sp, #112]
    cmp w26, #4
    csel x5, x5, x6, lo
    lsr x5, x5, x4
    and w0, w5, #0xFFFF
    mov x1, x21
    mov w2, w22
    mov x3, x23
    bl .Lunify_type_pattern
    cbnz w0, .Lutp_fail
    add w26, w26, #1
    cmp w26, w28
    b.hs 5f
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lutp_fail
    b 4b
5:
    bl .Lmatch_gt
    cbz w0, .Lutp_fail
    ldr x0, [sp, #96]
    ldr x1, [sp, #120]
    str x0, [x19, #COMP_POS]    // end_pos (after '>' / '>>' or '[]')
    str x1, [x19, #COMP_PENDING_GT]
    mov w0, #0
    mov w1, #-1
    b .Lutp_ret

.Lutp_concrete:
    // Case C: concrete / primitive type annotation
    str x24, [x19, #COMP_POS]
    str xzr, [x19, #COMP_PENDING_GT]
    bl .Lparse_type
    mov w26, w0                 // expected_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lutp_fail
    cmp w20, w26
    b.eq 6f
    orr w9, w20, #TY_CONST
    cmp w9, w26
    b.eq 6f
    cbnz w20, .Lutp_fail
    cmp w26, #TY_FLOAT
    b.ne .Lutp_fail
6:
    mov w0, #0
    mov w1, w26
    b .Lutp_ret

.Lutp_fail:
    mov w0, #-1
    mov w1, #-1
.Lutp_ret:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #128
    ret

// Infer type arguments for generic fn call:
// Inputs: w0=fn_idx, w1=argc, x2=arg_mask_lo, x3=arg_mask_hi
// Output: w0=0 ok / -1 err, x1=targs_lo, x2=targs_hi
.Linfer_fn_targs:
    stp x29, x30, [sp, #-224]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    // [80..143]=tparam_toks[8], [144..175]=inferred[8], [176]=COMP_POS, [184]=TENV_PTR, [192]=TENV_N, [200]=lo, [208]=hi, [216]=PENDING_GT
    mov w20, w0
    mov w21, w1
    str x2, [sp, #200]
    str x3, [sp, #208]
    ldr x4, [x19, #COMP_POS]
    ldr x5, [x19, #COMP_TENV_PTR]
    ldr x6, [x19, #COMP_TENV_N]
    ldr x7, [x19, #COMP_PENDING_GT]
    str x4, [sp, #176]
    str x5, [sp, #184]
    str x6, [sp, #192]
    str x7, [sp, #216]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_PENDING_GT]

    mov x0, #-1
    stp x0, x0, [sp, #144]
    stp x0, x0, [sp, #160]

    add x4, x19, #COMP_FNS_OFF
    lsl x5, x20, #6
    add x4, x4, x5
    ldr x5, [x4, #FNDEF_TOK_OFF]
    add x5, x5, #1
    str x5, [x19, #COMP_POS]
    add x0, sp, #80
    bl .Lparse_tparam_list
    cmp w0, #0
    b.le .Lift_err
    mov w22, w0                 // ntparams

    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lift_err
    mov w23, #0                 // param idx
.Lift_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lift_params_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    mov w24, w0                 // param_is_mut
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lift_err
    cmp w23, w21
    b.hs .Lift_err
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lift_next_param
    and w4, w23, #3
    lsl w4, w4, #4
    ldr x5, [sp, #200]
    ldr x6, [sp, #208]
    cmp w23, #4
    csel x5, x5, x6, lo
    lsr x5, x5, x4
    and w25, w5, #0xFFFF
    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.eq 10f
    cbz w24, 11f
    tbnz w25, #13, .Lift_err
    b 10f
11:
    bic w25, w25, #TY_CONST
10:
    mov w0, w25
    add x1, sp, #80
    mov w2, w22
    add x3, sp, #144
    bl .Lunify_type_pattern
    cbnz w0, .Lift_err
.Lift_next_param:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 12f
    bl .Lskip_default_expr
12:
    add w23, w23, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lift_loop

.Lift_params_done:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lift_err
    cmp w23, w21
    b.ne .Lift_err

    // Pack inferred[0..ntparams-1] and reject any unbound type param (-1)
    mov x1, #0
    mov x2, #0
    mov w4, #0
1:
    cmp w4, w22
    b.hs 4f
    add x5, sp, #144
    ldr w6, [x5, x4, lsl #2]
    cmn w6, #1
    b.eq .Lift_err
    and x6, x6, #0xFFFF
    and w7, w4, #3
    lsl w7, w7, #4
    lsl x6, x6, x7
    tbnz w4, #2, 2f
    orr x1, x1, x6
    b 3f
2:
    orr x2, x2, x6
3:
    add w4, w4, #1
    b 1b
4:
    mov w0, #0
    b .Lift_done
.Lift_err:
    mov w0, #-1
    mov x1, #0
    mov x2, #0
.Lift_done:
    ldr x4, [sp, #176]
    ldr x5, [sp, #184]
    ldr x6, [sp, #192]
    ldr x7, [sp, #216]
    str x4, [x19, #COMP_POS]
    str x5, [x19, #COMP_TENV_PTR]
    str x6, [x19, #COMP_TENV_N]
    str x7, [x19, #COMP_PENDING_GT]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #224
    ret

// Explicit generic struct literal: Name<Type1, ...> { field: expr, ... }
// Entered from .Lp_ident_angle with x0 = gstruct_id >= 0, x20 = ident tok
.Lp_gstruct_lit_explicit:
    mov w21, w0                 // gstruct_id
    bl .Ladvance                // consume struct name
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.lt .Lp_undef_parsed
    add x3, x19, #COMP_GSTRUCTS_OFF
    lsl x4, x21, #8
    add x3, x3, x4
    ldr w4, [x3, #GSDEF_NTPARAMS_OFF]
    cmp w0, w4
    b.ne .Lp_undef_reject
    mov w0, w21
    bl .Linstantiate_gstruct    // x0 = sid or -1
    cmp x0, #0
    b.lt .Lp_undef_parsed
    mov x21, x0                 // sid
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbz w9, 1f
    mov w0, #TOK_DOT
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    b .Lp_enum_ctor_after_dot
1:
    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    b .Lp_struct_lit_after_lbrace

// Inferred generic struct literal: Name { field: expr, ... }
// Entered from .Lp_ident with x0 = gstruct_id >= 0, x20 = ident tok
.Lp_gstruct_lit_inferred:
    mov w21, w0                 // gstruct_id
    bl .Ladvance                // consume struct name
    bl .Ladvance                // consume '{'
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.ne 0f
    bl .Ladvance                // consume '..'
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr             // w0 = base_ty, runtime x0 = base_ptr
    mov w23, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w23
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lp_undef
    tbz w0, #14, 1f
    bl .Lemit_auto_await
1:
    tst w0, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.ne .Lp_undef
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lp_undef
    sub w23, w0, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_GEN_ID_OFF]
    add w10, w21, #1
    cmp w9, w10
    b.ne .Lp_undef
    mov x21, x23                // sid
    b .Lp_struct_lit_from_base
0:
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x21, #8
    add x22, x2, x3             // GStructDef*
    ldr w0, [x22, #GSDEF_NFIELDS_OFF]
    bl .Lemit_struct_alloc
    // Push struct pointer onto [sp, #-16]! so nested calls cannot clobber it
    EMIT 0xF81F0FE0

    // Compiler stack scratch: [0..31]=inferred[8], [32]=saved TENV_PTR,
    // [40]=saved TENV_N, [48]=saved PENDING_GT, [56]=initialized fields
    sub sp, sp, #64
    str wzr, [sp, #56]
    mov x0, #-1
    stp x0, x0, [sp, #0]
    stp x0, x0, [sp, #16]
.Lpgli_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpgli_done
    cbz w0, .Lpgli_err
    bl .Lcur_tok
    mov x23, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lpgli_err
    mov w0, w21
    mov x1, x23
    bl .Lfind_gstruct_field     // x0 = idx, x1 = field_ty_tok_pos
    cmp x0, #0
    b.lt .Lpgli_err
    mov w24, w0                 // field_idx
    mov x25, x1                 // field_ty_tok_pos
    mov w9, #1
    lsl w9, w9, w24
    ldr w10, [sp, #56]
    orr w10, w10, w9
    str w10, [sp, #56]
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lpgli_shorthand
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w26, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    b .Lpgli_chk_err
.Lpgli_shorthand:
    mov x0, x23
    bl .Lload_shorthand_field
    cmp w0, #-1
    b.eq .Lpgli_err
    mov w26, w0
.Lpgli_chk_err:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpgli_err
    tbz w26, #14, 91f
    cmp x25, #0
    b.lt 90f
    ldr x2, [x19, #COMP_TOKS]
    lsl x3, x25, #5
    add x0, x2, x3
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.ne 90f
    adrp x1, .Ls_Task@PAGE
    add x1, x1, .Ls_Task@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 91f
90:
    mov w0, w26
    bl .Lemit_auto_await
    mov w26, w0
91:

    mov w27, w26                // store_ty
    cmp x25, #0
    b.lt .Lpgli_store
    ldr x28, [x19, #COMP_POS]   // save COMP_POS
    ldr x4, [x19, #COMP_TENV_PTR]
    ldr x5, [x19, #COMP_TENV_N]
    ldr x6, [x19, #COMP_PENDING_GT]
    str x4, [sp, #32]
    str x5, [sp, #40]
    str x6, [sp, #48]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_PENDING_GT]
    str x25, [x19, #COMP_POS]
    mov w0, w26
    add x1, x22, #GSDEF_TPARAM_TOKS_OFF
    ldr w2, [x22, #GSDEF_NTPARAMS_OFF]
    mov x3, sp
    bl .Lunify_type_pattern
    str x28, [x19, #COMP_POS]
    ldr x4, [sp, #32]
    ldr x5, [sp, #40]
    ldr x6, [sp, #48]
    str x4, [x19, #COMP_TENV_PTR]
    str x5, [x19, #COMP_TENV_N]
    str x6, [x19, #COMP_PENDING_GT]
    cbnz w0, .Lpgli_err
    cmp w1, #TY_FLOAT
    b.ne .Lpgli_store
    mov w27, #TY_FLOAT

.Lpgli_store:
    cmp w27, #TY_FLOAT
    b.eq .Lpgli_flt
    EMIT 0xF94003E1             // ldr x1, [sp]
    movz w0, #0xF900, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10    // str x0, [x1, #(idx*8)]
    bl .Lemit
    b .Lpgli_comma
.Lpgli_flt:
    mov w0, w26
    bl .Lcoerce_d0
    EMIT 0xF94003E1             // ldr x1, [sp]
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10    // str d0, [x1, #(idx*8)]
    bl .Lemit
.Lpgli_comma:
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lpgli_loop

.Lpgli_done:
    // Verify all type params were inferred and pack into (x1, x2)
    ldr w3, [x22, #GSDEF_NTPARAMS_OFF]
    mov x1, #0
    mov x2, #0
    mov w4, #0
1:
    cmp w4, w3
    b.hs 4f
    ldr w5, [sp, x4, lsl #2]
    cmn w5, #1
    b.eq .Lpgli_err_reject
    and x5, x5, #0xFFFF
    and w6, w4, #3
    lsl w6, w6, #4
    lsl x5, x5, x6
    tbnz w4, #2, 2f
    orr x1, x1, x5
    b 3f
2:
    orr x2, x2, x5
3:
    add w4, w4, #1
    b 1b
4:
    mov w0, w21
    bl .Linstantiate_gstruct    // x0 = sid or -1
    cmp x0, #0
    b.lt .Lpgli_err_parsed
    mov x21, x0
    ldr w27, [sp, #56]
    add sp, sp, #64
    add x22, x19, #COMP_STRUCTS_OFF
    add x22, x22, x21, lsl #11
    b .Lpsl_done                // apply the same checks as explicit literals

.Lpgli_err_reject:
    mov x0, #-1
    RUSH_REJECT
.Lpgli_err_parsed:
    bl .Ladvance                // consume '}'
    add sp, sp, #64
    EMIT 0xF84107E0
    b .Lp_undef_parsed
.Lpgli_err:
    add sp, sp, #64
    b .Lpsl_err
