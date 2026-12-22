// =========================================================================
// Compiler: Primary, Pipe, Unary, Mul, Add, Cmp, Eq, And, Or, Assign
// =========================================================================

// .Lparse_primary -> returns w0 = ty, w1 = 0
.Lparse_primary:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne 1f
    bl .Lcur_tok
    mov x21, x0
    ldr x20, [x0, #TOK_VAL_OFF]
    bl .Ladvance
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Lp_int_ok
    ldr x10, [x21, #TOK_PTR_OFF]
    ldr w11, [x21, #TOK_LEN_OFF]
    add x10, x10, x11
    ldr x12, [x0, #TOK_PTR_OFF]
    cmp x10, x12
    b.ne .Lp_int_ok
    RUSH_ERR ERR_NUM_SUFFIX
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_int_ok:
    mov w0, #0                  // x0
    mov x1, x20
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
1:
    cmp w0, #TOK_FLOAT
    b.ne 2f
    bl .Lcur_tok
    mov x21, x0
    ldr x20, [x0, #TOK_VAL_OFF] // ieee754 bits
    bl .Ladvance
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Lp_flt_ok
    ldr x10, [x21, #TOK_PTR_OFF]
    ldr w11, [x21, #TOK_LEN_OFF]
    add x10, x10, x11
    ldr x12, [x0, #TOK_PTR_OFF]
    cmp x10, x12
    b.ne .Lp_flt_ok
    RUSH_ERR ERR_NUM_SUFFIX
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
.Lp_flt_ok:
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64
    // fmov d0, x0 = 0x9E670000
    EMIT 0x9E670000
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
2:
    cmp w0, #TOK_KW_TRUE
    b.ne 3f
    bl .Ladvance
    mov w0, #0
    mov x1, #1
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    cmp w0, #TOK_KW_FALSE
    b.ne 4f
    bl .Ladvance
    mov w0, #0
    mov x1, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
4:
    cmp w0, #TOK_LPAREN
    b.ne 5f
    bl .Ltry_parse_lambda
    cbz w0, 41f
    mov w0, w1
    mov w1, #0
    b .Lp_done
41:
    bl .Ladvance
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w20, w0
    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.eq .Lp_tuple_lit
    add sp, sp, #16
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w20
    mov w1, #0
    b .Lp_done
5:
    cmp w0, #TOK_LBRACE
    b.ne 6f
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 51f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne 51f
    mov w0, #2
    bl .Lpeek_at
    cbz x0, 51f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_COLON
    b.eq .Lp_record_lit
51:
    bl .Lparse_block
    mov w1, #0
    b .Lp_done
6:
    cmp w0, #TOK_KW_SPAWN
    b.ne 61f
    bl .Lparse_spawn
    mov w1, #0
    b .Lp_done
61:
    cmp w0, #TOK_KW_REGION
    b.ne 62f
    bl .Lparse_region
    mov w1, #0
    b .Lp_done
62:
    cmp w0, #TOK_KW_SCOPE
    b.ne 7f
    bl .Lparse_scope
    mov w1, #0
    b .Lp_done
7:
    cmp w0, #TOK_KW_IF
    b.ne 71f
    mov w0, #1                  // expression: both arms must agree
    bl .Lparse_if
    mov w1, #0
    b .Lp_done
71:
    cmp w0, #TOK_KW_MATCH
    b.ne 72f
    mov w0, #1                  // expression: all arms must agree
    bl .Lparse_match
    mov w1, #0
    b .Lp_done
72:
    cmp w0, #TOK_KW_DYN
    b.ne 8f
    bl .Ladvance
    b .Lp_dyn_expr
8:
    cmp w0, #TOK_STRING
    b.ne 9f
    // Allocate heap node [next:8B, len:8B, bytes..., NUL] linked at COMP_STR_HEAD
    bl .Lcur_tok
    mov x20, x0                 // str tok
    ldr x0, [x20, #TOK_PTR_OFF]
    ldr w1, [x20, #TOK_LEN_OFF]
    bl .Lemit_str_lit_bytes
    b.ne .Lp_str_oom
    bl .Ladvance
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
.Lp_str_oom:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
// Shared helper: allocate RushStr node from (x0_ptr, w1_len), link in COMP_STR_HEAD,
// emit literal load in x0; returns eq (w0 = 0) on success, ne (w0 != 0) on OOM.
.Lemit_str_lit_bytes:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0                 // src ptr
    uxtw x21, w1                // len
    add x0, x21, #17            // 8(next) + 8(len) + len + 1(nul)
    bl _malloc
    cbz x0, 1f
    ldr x1, [x19, #COMP_STR_HEAD]
    str x1, [x0]
    str x0, [x19, #COMP_STR_HEAD]
    add x22, x0, #8             // RushAsmStr*
    str x21, [x22, #STR_LEN_OFF]
    cbz x21, 2f
    add x0, x22, #STR_DATA_OFF
    mov x1, x20
    mov x2, x21
    bl _memcpy
2:
    add x0, x22, #STR_DATA_OFF
    strb wzr, [x0, x21]
    mov w0, #0
    mov x1, x22
    bl .Lemit_literal
    mov w0, #0
    cmp w0, #0
    b 3f
1:
    mov w0, #1
    cmp w0, #0
3:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
9:
    cmp w0, #TOK_IDENT
    b.eq .Lp_ident

    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_ident:
    str xzr, [sp, #112]         // has_explicit_targs = 0
    bl .Lcur_tok
    mov x20, x0                 // ident token
    bl .Lpeek_next_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lp_call
    cmp w0, #TOK_LBRACKET
    b.eq .Lp_ident_bracket
    cmp w0, #TOK_LT
    b.eq .Lp_ident_angle
    cmp w0, #TOK_DOT
    b.eq .Lp_ident_dot
    cmp w0, #TOK_LBRACE
    b.ne .Lp_var
    mov x0, x20
    bl .Lfind_struct
    cmp x0, #0
    b.ge .Lp_struct_lit
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lp_gstruct_lit_inferred
    b .Lp_var

.Lp_ident_dot:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    mov x0, x20
    bl .Lfind_struct
    cmp x0, #0
    b.lt 1f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lp_enum_ctor
    b .Lp_var
1:
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lp_var
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    ldr w9, [x2, #GSDEF_IS_ENUM_OFF]
    cbnz w9, .Lp_genum_ctor_inferred
    b .Lp_var

.Lp_ident_angle:
    // Local variables cannot be instantiated with '<Types>', so 'a < b' stays a comparison
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    // Compile-time reflection builtins: size_of<T>(), field_count<T>(), field_name<T>(idx)
    mov x0, x20
    adrp x1, .Ls_size_of@PAGE
    add x1, x1, .Ls_size_of@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lp_refl_size_of
    mov x0, x20
    adrp x1, .Ls_field_count@PAGE
    add x1, x1, .Ls_field_count@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbnz w0, .Lp_refl_field_count
    mov x0, x20
    adrp x1, .Ls_field_name@PAGE
    add x1, x1, .Ls_field_name@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lp_refl_field_name
    b .Lp_angle_user
.Lp_refl_size_of:
    mov w22, #0
    b .Lp_refl_common
.Lp_refl_field_count:
    mov w22, #1
    b .Lp_refl_common
.Lp_refl_field_name:
    mov w22, #2
.Lp_refl_common:
    bl .Ladvance                // consume builtin name
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo
    cmp w0, #1
    b.ne .Lp_undef_reject
    and w21, w1, #0xFFFF        // target type
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    cmp w22, #2
    b.eq .Lp_refl_do_fname
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    bic w9, w21, #TY_CONST
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_refl_not_struct
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lp_refl_not_struct
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w1, [x2, #SDEF_NFIELDS_OFF]
    uxtw x1, w1
    cbnz w22, 1f
    lsl x1, x1, #3              // nfields * 8 bytes
    b 1f
.Lp_refl_not_struct:
    mov x1, #8
    cbz w22, 1f
    mov x1, #0
1:
    mov w0, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_refl_do_fname:
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne .Lp_undef_reject
    bl .Lcur_tok
    ldr x23, [x0, #TOK_VAL_OFF] // idx
    bl .Ladvance
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    bic w9, w21, #TY_CONST
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_undef_reject
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_NFIELDS_OFF]
    cmp x23, x9
    b.hs .Lp_undef_reject
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x23, #5
    add x4, x4, x5
    ldr x0, [x4, #SFLD_PTR_OFF]
    ldr w1, [x4, #SFLD_LEN_OFF]
    bl .Lemit_str_lit_bytes
    b.ne .Lp_str_oom
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
.Lp_angle_user:
    // Generic struct explicit instantiation: Name<Types> { ... }
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lp_gstruct_lit_explicit
    // Generic function explicit instantiation: name<Types>(...)
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_var
    mov w21, w0                 // fn_idx
    bl .Ladvance                // consume fn name
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.lt .Lp_undef_parsed
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x21, #6
    add x3, x3, x4
    ldr w4, [x3, #FNDEF_NTPARAMS_OFF]
    cbz w4, .Lp_undef_reject
    cmp w0, w4
    b.ne .Lp_undef_reject
    str x1, [sp, #96]
    str x2, [sp, #104]
    mov x0, #1
    str x0, [sp, #112]
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    b .Lp_user_call_resolved

.Lp_ident_bracket:
    // Local variable indexing (e.g. arr[0]) takes precedence over buffer literals
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    mov x0, x20
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 1f
    mov w21, #TY_I64_BUF
    mov x22, #8
    b .Lp_buf_lit
1:
    mov x0, x20
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 15f
    mov w21, #TY_F64_BUF
    mov x22, #8
    b .Lp_buf_lit
15:
    mov x0, x20
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 2f
    mov w21, #TY_F32_BUF
    mov x22, #4
    b .Lp_buf_lit
2:
    mov x0, x20
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, .Lp_var
    mov w21, #TY_U8_BUF
    mov x22, #1
.Lp_buf_lit:
    bl .Ladvance                // consume buf type ident
    bl .Ladvance                // consume '['
    mov w23, #0                 // elem count
.Lp_bl_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.eq .Lp_bl_alloc
    cbz w0, .Lp_undef_reject
    cmp w23, #4095
    b.hs .Lp_undef_reject
    bl .Lparse_expr
    tbz w0, #14, 3f
    bl .Lemit_auto_await
3:
    cmp w21, #TY_F64_BUF
    b.eq 4f
    cmp w21, #TY_F32_BUF
    b.eq 4f
    cbnz w0, .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    b 5f
4:
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef_reject
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    bl .Lemit_push
5:
    add w23, w23, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lp_bl_loop
.Lp_bl_alloc:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    mov w0, #0
    uxtw x1, w23
    bl .Lemit_mov64
    mov w0, #1
    mov x1, x22
    bl .Lemit_mov64
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 6f
    adrp x0, _rush_region_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_region_buf_alloc@GOTPAGEOFF]
    b 7f
6:
    adrp x0, _rush_jit_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_alloc@GOTPAGEOFF]
7:
    bl .Lemit_local_call
    cbz w23, 9f
    // ldr x1, [x0, #0] = 0xF9400001 (buf->data; NULL if alloc failed)
    EMIT 0xF9400001
    mov w24, w23
8:
    cbz w24, 9f
    sub w24, w24, #1
    cmp w21, #TY_F64_BUF
    b.eq .Lp_bl_flt
    cmp w21, #TY_F32_BUF
    b.eq .Lp_bl_f32
    // ldr x2, [sp], #16 = 0xF84107E2
    EMIT 0xF84107E2
    // cbz x1, #8 = 0xB4000041 (guard NULL buf->data on OOM)
    EMIT 0xB4000041
    cmp w21, #TY_U8_BUF
    b.eq .Lp_bl_u8
    // str x2, [x1, #(idx*8)] = 0xF9000022 | (idx << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x0022
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_u8:
    // strb w2, [x1, #idx] = 0x39000022 | (idx << 10)
    movz w0, #0x3900, lsl #16
    movk w0, #0x0022
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_flt:
    // ldr d0, [sp], #16 = 0xFC4107E0
    EMIT 0xFC4107E0
    // cbz x1, #8 = 0xB4000041
    EMIT 0xB4000041
    // str d0, [x1, #(idx*8)] = 0xFD000020 | (idx << 10)
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_f32:
    // ldr d0, [sp], #16 = 0xFC4107E0
    EMIT 0xFC4107E0
    // cbz x1, #12 = 0xB4000061 (skip fcvt + str on OOM)
    EMIT 0xB4000061
    // fcvt s0, d0 = 0x1E624000
    EMIT 0x1E624000
    // str s0, [x1, #(idx*4)] = 0xBD000020 | (idx << 10)
    movz w0, #0xBD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
9:
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lp_var:

    // Variable reference
    bl .Ladvance
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq .Lp_undef
    mov w21, w0                 // slot or cap_idx
    mov w22, w1                 // ty
    cbnz w2, .Lp_cap_load
    mov w0, w21
    mov w1, w22
    bl .Lemit_load_local
    mov w0, w22
    mov w1, #0
    b .Lp_done
.Lp_cap_load:
    cmp w22, #TY_FLOAT
    b.eq 1f
    // ldr x0, [x20, #(cap_idx*8)] = 0xF9400280 | (cap_idx << 10)
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w0, w22
    mov w1, #0
    b .Lp_done
1:
    // ldr d0, [x20, #(cap_idx*8)] = 0xFD400280 | (cap_idx << 10)
    movz w0, #0xFD40, lsl #16
    movk w0, #0x0280
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w0, w22
    mov w1, #0
    b .Lp_done

.Lp_undef_x20:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x9, [x19, #COMP_TOKS]
    cmp x20, x9
    b.lo .Lp_undef
    sub x0, x20, x9
    lsr x0, x0, #5
    add x0, x0, #1
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_UNDEFINED
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_undef:
    // The missing variable's token was just consumed.
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x0, [x19, #COMP_POS]
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_UNDEFINED
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_priv:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x0, [x19, #COMP_POS]
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_PRIVATE
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_undef_alias:
    mov x0, #-1
    RUSH_ERR ERR_MUT_ALIAS
    b .Lp_undef_parsed
.Lp_undef_reg:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    b .Lp_undef_parsed
.Lp_undef_conc:
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b .Lp_undef_parsed
.Lp_undef_reject:
    mov x0, #-1
    RUSH_REJECT
.Lp_undef_parsed:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

// Struct constructor: Name { field: expr, ... } (x0 = struct_id >= 0)
.Lp_struct_lit:
    mov x21, x0                 // struct_id
    bl .Ladvance                // consume struct name
    bl .Ladvance                // consume '{'
.Lp_struct_lit_after_lbrace:
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lpsl_err
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.ne .Lpsl_no_base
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
    add w9, w21, #TY_STRUCT_BASE
    cmp w0, w9
    b.ne .Lp_undef

// Entry from generics.inc when base expression of matching generic struct is already parsed (x0 = runtime ptr, x21 = sid, x22 = StructDef*)
.Lp_struct_lit_from_base:
    // Reject cloning external stdlib structs with private fields unless opened for tests
    ldr x9, [x22, #SDEF_BODY_TOK_OFF]
    ldr x10, [x19, #COMP_USER_TOK]
    cmp x9, x10
    b.hs 2f
    ldr x9, [x19, #COMP_POS]
    cmp x9, x10
    b.lo 2f
    ldr w9, [x22, #SDEF_TESTABLE_OFF]
    cbnz w9, 2f
    ldr w10, [x22, #SDEF_GEN_ID_OFF]
    cbz w10, 10f
    sub w10, w10, #1
    add x11, x19, #COMP_GSTRUCTS_OFF
    lsl x12, x10, #8
    add x11, x11, x12
    ldr w9, [x11, #GSDEF_TESTABLE_OFF]
    cbnz w9, 2f
10:
    ldr x0, [x22, #SDEF_BODY_TOK_OFF]
    bl .Ltok_in_testable_range
    cbnz w0, 2f
    ldr w23, [x22, #SDEF_NFIELDS_OFF]
    add x4, x22, #SDEF_FIELDS_OFF
    mov w24, #0
1:
    cmp w24, w23
    b.hs 2f
    ldr w9, [x4, #SFLD_PRIV_OFF]
    tbz w9, #0, 11f
    tbz w9, #2, .Lp_priv
    ldr x10, [x19, #COMP_TEST_MODE]
    cbz x10, .Lp_priv
11:
    add x4, x4, #SFLD_SIZE
    add w24, w24, #1
    b 1b
2:
    // Spill base_ptr, allocate new struct, pop base_ptr into x1, copy all fields, push new_ptr
    EMIT 0xF81F0FE0             // str x0, [sp, #-16]!
    ldr w0, [x22, #SDEF_NFIELDS_OFF]
    bl .Lemit_struct_alloc
    EMIT 0xF84107E1             // ldr x1, [sp], #16
    ldr w24, [x22, #SDEF_NFIELDS_OFF]
    mov w23, #0
3:
    cmp w23, w24
    b.hs 4f
    movz w0, #0xF940, lsl #16
    movk w0, #0x0022
    orr w0, w0, w23, lsl #10    // ldr x2, [x1, #(i*8)]
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0002
    orr w0, w0, w23, lsl #10    // str x2, [x0, #(i*8)]
    bl .Lemit
    add w23, w23, #1
    b 3b
4:
    EMIT 0xF81F0FE0             // str x0, [sp, #-16]! (push new_ptr)
    mov w27, #-1                // every field comes from the base value
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpsl_done
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lpsl_err
    b .Lpsl_loop

// Shared helper for struct field shorthand `Type { x, y }`:
// x0 = field_tok -> emits load & move of same-named local/capture, returns w0 = ty or -1
.Lload_shorthand_field:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.eq 0f
    cmp w0, #TOK_RBRACE
    b.ne 9f
0:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq 9f
    mov w21, w1
    cbnz w2, 1f
    mov w1, w21
    bl .Lemit_load_local
    b 2f
1:
    cmp w21, #TY_FLOAT
    b.eq 3f
    movz w1, #0xF940, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10
    bl .Lemit
    b 2f
3:
    movz w1, #0xFD40, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10
    bl .Lemit
2:
    mov x0, x20
    mov w1, #-1
    bl .Ltry_move_ident_tok
    mov w0, w21
    b 4f
9:
    mov w0, #-1
4:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lpsl_no_base:
    mov w27, #0                 // bit i = field i has an initializer
    ldr w0, [x22, #SDEF_NFIELDS_OFF]
    bl .Lemit_struct_alloc
    // Push struct pointer onto [sp, #-16]! so nested calls cannot clobber it
    EMIT 0xF81F0FE0
.Lpsl_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpsl_done
    cbz w0, .Lpsl_err
    bl .Lcur_tok
    mov x23, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov x0, x21
    mov x1, x23
    bl .Lfind_struct_field      // x0 = idx, w1 = field_ty
    cmp x0, #0
    b.lt .Lpsl_err
    mov w24, w0                 // field_idx
    mov w25, w1                 // field_ty
    mov w9, #1
    lsl w9, w9, w24
    orr w27, w27, w9
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 10f
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w26, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    b 710f
10:
    mov x0, x23
    bl .Lload_shorthand_field
    cmp w0, #-1
    b.eq .Lpsl_err
    mov w26, w0
710:
    tbnz w25, #14, 71f
    tbz w26, #14, 71f
    mov w0, w26
    bl .Lemit_auto_await
    mov w26, w0
71:
    ldr x9, [x19, #COMP_MODULES]
    cbnz x9, 7f
    ldr w9, [x22, #SDEF_GEN_ID_OFF]
    cbnz w9, 7f
    ldr x9, [x19, #COMP_IS_GENERIC_FN]
    cbz x9, 8f
7:
    cmp w25, w26
    b.eq 1f
    orr w9, w26, #TY_CONST
    cmp w9, w25
    b.eq 1f
    cmp w25, #TY_FLOAT
    b.ne 72f
    cbnz w26, 72f
    b 1f
72:
    mov w0, w26
    mov w1, w25
    bl .Ltry_coerce_to_dyn
    cbz w1, .Lpsl_err
    mov w26, w0
    b 1f
8:
    cmp w25, w26
    b.eq 1f
    mov w0, w26
    mov w1, w25
    bl .Ltry_coerce_to_dyn
    cbz w1, 81f
    mov w26, w0
    b 1f
81:
    orr w9, w26, #TY_CONST
    cmp w9, w25
    b.eq 1f
    // A reference field holds its own type only: every later read of the
    // field dereferences it as that type.
    cmp w25, #TY_FLOAT
    b.ls 82f
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpsl_err
82:
    orr w9, w25, w26
    tst w9, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.eq 1f
    b .Lpsl_err
1:
    cmp w25, #TY_FLOAT
    b.eq .Lpsl_flt
    // ldr x1, [sp] = 0xF94003E1
    EMIT 0xF94003E1
    // str x0, [x1, #(idx*8)] = 0xF9000020 | (idx << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b .Lpsl_comma
.Lpsl_flt:
    mov w0, w26
    bl .Lcoerce_d0
    EMIT 0xF94003E1
    // str d0, [x1, #(idx*8)] = 0xFD000020 | (idx << 10)
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
.Lpsl_comma:
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lpsl_loop
.Lpsl_err:
    // Pop struct ptr cleanly and flag err
    EMIT 0xF84107E0
    b .Lp_undef
.Lpsl_done:
    // A field left out is zero. Handles and dyn receivers dereference their
    // value on first use, so require an initializer before emitting the record.
    ldr w23, [x22, #SDEF_NFIELDS_OFF]
    add x4, x22, #SDEF_FIELDS_OFF
    mov w24, #0
1:
    cmp w24, w23
    b.hs 3f
    lsr w9, w27, w24
    tbnz w9, #0, 2f
    ldr w9, [x4, #SFLD_TY_OFF]
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lpsl_missing
    bic w9, w9, #TY_CONST
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs 4f
    add x11, x19, #COMP_STRUCTS_OFF
    add x11, x11, x10, lsl #11
    ldr w10, [x11, #SDEF_IS_DYN_OFF]
    cbnz w10, .Lpsl_missing
    b 2f
4:
    sub w10, w9, #TY_ATOMIC_I64
    cmp w10, #(TY_RANGE - TY_ATOMIC_I64)
    b.hi 2f
    cmp w9, #TY_CLI_PRINTED
    b.ne .Lpsl_missing
2:
    add x4, x4, #SFLD_SIZE
    add w24, w24, #1
    b 1b
.Lpsl_missing:
    RUSH_ERR ERR_FIELD
    b .Lpsl_err
3:
    bl .Ladvance                // consume '}'
    // ldr x0, [sp], #16 = 0xF84107E0
    EMIT 0xF84107E0
    add w0, w21, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done
