// Rush Compile-Time Macro & Reflection Expansion Pass (Pure ARM64 Assembly, Zero C Dependencies)
//
// Supports:
//   - `comptime fn Name(P0, P1, ...) { ... }` + `Name!(arg0, arg1, ...)`
//   - `$Param` and `${Param}_suffix` identifier/type splicing
//   - `comptime for f in @fields(T) { ... ${f.name} ... ${f.type} ... }`
//   - `@name(T)` -> `"TypeName"`
//   - `@size_of(T)` -> `nfields * 8` (or `8` for scalars)
//
// Signature:
//   (char *x0_new_src, size_t x1_new_len) _rush_comptime_expand(const char *x0_src, size_t x1_len)
//   If no `comptime` keyword is present, returns (x0_src, x1_len) with zero allocations.

.section __TEXT,__cstring,cstring_literals
.Lct_kw_comptime: .asciz "comptime"
.Lct_kw_fn:       .asciz "fn"
.Lct_kw_struct:   .asciz "struct"
.Lct_kw_for:      .asciz "for"
.Lct_kw_in:       .asciz "in"
.Lct_kw_pub:      .asciz "pub"
.Lct_kw_readonly: .asciz "readonly"
.Lct_at_fields:   .asciz "@fields"
.Lct_at_name:     .asciz "@name"
.Lct_at_sizeof:   .asciz "@size_of"
.Lct_at_default:  .asciz "@default"
.Lct_dot_name:    .asciz ".name"
.Lct_dot_type:    .asciz ".type"
.Lct_quote_ch:    .asciz "\""
.Lct_def_0:       .asciz "0"
.Lct_def_00:      .asciz "0.0"
.Lct_def_str:     .asciz "\"\""
.Lct_ty_float:    .asciz "float"
.Lct_ty_f64:      .asciz "f64"
.Lct_ty_f32:      .asciz "f32"
.Lct_ty_str:      .asciz "str"
.Lct_nm_db:       .asciz "derive_builder"
.Lct_nm_db_as:    .asciz "derive_builder_as"
.Lct_nm_db_with:  .asciz "derive_builder_with"
.Lct_nm_db_def:   .asciz "derive_builder_default"
.Lct_p_T:         .asciz "T"
.Lct_p_P:         .asciz "P"
.Lct_p_R:         .asciz "R"
.Lct_p_B:         .asciz "B"
.Lct_body_db:
    .asciz "pub fn ${T}_builder(seed: $T) -> $T { return $T { comptime for f in @fields(T) { ${f.name}: seed.${f.name}, } } }\ncomptime for f in @fields(T) {\n  pub fn ${T}_with_${f.name}(mut b: $T, v: ${f.type}) -> $T { b.${f.name} = v; return b }\n}\npub fn ${T}_build(mut b: $T) -> $T { return b }\n"
.Lct_body_db_as:
    .asciz "pub fn ${P}_builder(seed: $T) -> $T { return $T { comptime for f in @fields(T) { ${f.name}: seed.${f.name}, } } }\ncomptime for f in @fields(T) {\n  pub fn ${P}_with_${f.name}(mut b: $T, v: ${f.type}) -> $T { b.${f.name} = v; return b }\n}\npub fn ${P}_build(mut b: $T) -> $T { return b }\n"
.Lct_body_db_with:
    .asciz "pub fn ${P}_from(seed: $T) -> $T { return $T { comptime for f in @fields(T) { ${f.name}: seed.${f.name}, } } }\ncomptime for f in @fields(T) {\n  pub fn ${P}_with_${f.name}(mut b: $T, v: ${f.type}) -> $T { b.${f.name} = v; return b }\n}\npub fn ${P}_build(mut b: $T) -> $R { return $B(b) }\n"
.Lct_body_db_def:
    .asciz "pub fn ${P}_builder() -> $T { return $T { comptime for f in @fields(T) { ${f.name}: @default(f.type), } } }\ncomptime for f in @fields(T) {\n  pub fn ${P}_with_${f.name}(mut b: $T, v: ${f.type}) -> $T { b.${f.name} = v; return b }\n}\npub fn ${P}_build(mut b: $T) -> $T { return b }\n"

// Macro descriptor layout (192 bytes each, up to 128 macros = 24576 bytes):
#define CT_M_NAME_PTR   0
#define CT_M_NAME_LEN   8
#define CT_M_BODY_PTR   16
#define CT_M_BODY_LEN   24
#define CT_M_NPARAMS    32
#define CT_M_PPTRS      40
#define CT_M_PLENS      104
#define CT_M_SIZE       192
#define CT_MAX_MACROS   128
#define CT_MAX_PARAMS   8

// Struct descriptor layout (2072 bytes each, up to 256 structs):
//   0: name_ptr (8), 8: name_len (8), 16: nfields (8)
//  24: fields[64], each 32B: [0]=fname_ptr, [8]=fname_len, [16]=fty_ptr, [24]=fty_len
#define CT_S_NAME_PTR   0
#define CT_S_NAME_LEN   8
#define CT_S_NFIELDS    16
#define CT_S_FIELDS     24
#define CT_F_NAME_PTR   0
#define CT_F_NAME_LEN   8
#define CT_F_TY_PTR     16
#define CT_F_TY_LEN     24
#define CT_F_SIZE       32
#define CT_S_SIZE       2072
#define CT_MAX_STRUCTS  256
#define CT_MAX_FIELDS   64

// Expander state (allocated via calloc, freed before return):
#define CT_SRC          0
#define CT_LEN          8
#define CT_POS          16
#define CT_OUT          24
#define CT_OUT_LEN      32
#define CT_OUT_CAP      40
#define CT_NMACROS      48
#define CT_NARGS        56
#define CT_ARG_PTRS     64
#define CT_ARG_LENS     128
#define CT_STRUCTS_PTR  192
#define CT_NSTRUCTS     200
// Active `comptime for` loop variable binding (0 if none):
#define CT_LOOP_VAR_PTR 208
#define CT_LOOP_VAR_LEN 216
#define CT_LOOP_FN_PTR  224
#define CT_LOOP_FN_LEN  232
#define CT_LOOP_FT_PTR  240
#define CT_LOOP_FT_LEN  248
#define CT_MACROS       256
// Source offset where the not-yet-copied verbatim span starts.
#define CT_COPY_FROM    24832
#define CT_STATE_SIZE   24840

// Main-loop byte classes: 0 = plain, 1 = [A-Za-z0-9_], 2 = '"', 3 = '/'.
#define CT_CLS_IDENT 1
#define CT_CLS_QUOTE 2
.section __TEXT,__const
.Lct_class:
    .fill 34, 1, 0
    .byte CT_CLS_QUOTE
    .fill 12, 1, 0
    .byte 3
    .fill 10, 1, CT_CLS_IDENT
    .fill 7, 1, 0
    .fill 26, 1, CT_CLS_IDENT
    .fill 4, 1, 0
    .byte CT_CLS_IDENT
    .byte 0
    .fill 26, 1, CT_CLS_IDENT
    .fill 133, 1, 0

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Helper: is_ident_char(w0) -> w0 (1 if [A-Za-z0-9_], else 0)
.Lct_is_ident:
    cmp w0, #'_'
    b.eq 1f
    sub w1, w0, #'0'
    cmp w1, #10
    b.lo 1f
    orr w1, w0, #0x20
    sub w1, w1, #'a'
    cmp w1, #26
    b.lo 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Helper: append bytes (x0=ptr, x1=len) to state->out (x19=state)
.Lct_append:
    cbz x1, .Lct_append_done
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x20, x0
    mov x21, x1

    ldr x2, [x19, #CT_OUT_LEN]
    add x3, x2, x21
    ldr x4, [x19, #CT_OUT_CAP]
    add x5, x3, #1
    cmp x5, x4
    b.ls 1f
    lsl x4, x4, #1
    cmp x4, x5
    csel x4, x5, x4, lo
    str x4, [x19, #CT_OUT_CAP]
    ldr x0, [x19, #CT_OUT]
    mov x1, x4
    bl _realloc
    cbz x0, 2f
    str x0, [x19, #CT_OUT]
1:
    ldr x0, [x19, #CT_OUT]
    ldr x2, [x19, #CT_OUT_LEN]
    add x0, x0, x2
    mov x1, x20
    mov x2, x21
    bl _memcpy
    ldr x2, [x19, #CT_OUT_LEN]
    add x2, x2, x21
    str x2, [x19, #CT_OUT_LEN]
    ldr x0, [x19, #CT_OUT]
    strb wzr, [x0, x2]
2:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
.Lct_append_done:
    ret

// Helper: append the pending verbatim source span [CT_COPY_FROM, x0) to state->out.
.Lct_flush_to:
    ldr x9, [x19, #CT_COPY_FROM]
    ldr x10, [x19, #CT_SRC]
    sub x1, x0, x9
    add x0, x10, x9
    b .Lct_append

// Helper: append unsigned decimal integer x0 to state->out
.Lct_append_u64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x9, sp, #40             // end of 24B scratch buf on stack
    mov x10, x9
    mov x11, #10
    cbnz x0, 1f
    sub x10, x10, #1
    mov w12, #'0'
    strb w12, [x10]
    b 2f
1:
    cbz x0, 2f
    udiv x12, x0, x11
    msub x13, x12, x11, x0
    add w13, w13, #'0'
    sub x10, x10, #1
    strb w13, [x10]
    mov x0, x12
    b 1b
2:
    mov x0, x10
    sub x1, x9, x10
    bl .Lct_append
    ldp x29, x30, [sp], #48
    ret

// Helper: skip spaces in x19 state (updates CT_POS)
.Lct_skip_ws:
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
1:
    cmp x10, x11
    b.hs 2f
    ldrb w0, [x9, x10]
    cmp w0, #' '
    b.eq 3f
    cmp w0, #'\t'
    b.eq 3f
    cmp w0, #'\r'
    b.eq 3f
    cmp w0, #'\n'
    b.eq 3f
    b 2f
3:
    add x10, x10, #1
    b 1b
2:
    str x10, [x19, #CT_POS]
    ret

// Helper: fast check if "comptime" or "derive_builder" appears anywhere in (x0=src, x1=len) -> w0 (1/0)
// Uses NEON 16B/step scan for 'c' and 'd' + 64-bit word match.
.Lct_has_comptime:
    cmp x1, #8
    b.lo 4f
    movi v1.16b, #'c'
    movi v2.16b, #'d'
    movz x7, #('c' | ('o' << 8))
    movk x7, #('m' | ('p' << 8)), lsl #16
    movk x7, #('t' | ('i' << 8)), lsl #32
    movk x7, #('m' | ('e' << 8)), lsl #48
    mov x3, #0
.Lct_hc_vec:
    add x9, x3, #16
    cmp x9, x1
    b.hi .Lct_hc_scalar
    add x10, x0, x3
    ld1 {v0.16b}, [x10]
    cmeq v3.16b, v0.16b, v1.16b
    cmeq v4.16b, v0.16b, v2.16b
    orr v3.16b, v3.16b, v4.16b
    shrn v5.8b, v3.8h, #4
    fmov x11, d5
    cbnz x11, .Lct_hc_vec_hit
    mov x3, x9
    b .Lct_hc_vec
.Lct_hc_vec_hit:
    rbit x12, x11
    clz x13, x12
    lsr x13, x13, #2
    add x4, x3, x13
    ldrb w5, [x0, x4]
    cmp w5, #'c'
    b.ne .Lct_hc_vec_d
    add x14, x4, #8
    cmp x14, x1
    b.hi .Lct_hc_vec_next
    ldr x6, [x0, x4]
    cmp x6, x7
    b.eq 7f
    b .Lct_hc_vec_next
.Lct_hc_vec_d:
    add x14, x4, #14
    cmp x14, x1
    b.hi .Lct_hc_vec_next
    add x6, x0, x4
    ldr x14, [x6]
    movz x15, #('d' | ('e' << 8))
    movk x15, #('r' | ('i' << 8)), lsl #16
    movk x15, #('v' | ('e' << 8)), lsl #32
    movk x15, #('_' | ('b' << 8)), lsl #48
    cmp x14, x15
    b.ne .Lct_hc_vec_next
    ldr w14, [x6, #8]
    movz w15, #('u' | ('i' << 8))
    movk w15, #('l' | ('d' << 8)), lsl #16
    cmp w14, w15
    b.ne .Lct_hc_vec_next
    ldrh w14, [x6, #12]
    movz w15, #('e' | ('r' << 8))
    cmp w14, w15
    b.eq 7f
.Lct_hc_vec_next:
    mov x14, #0xF
    lsl x15, x13, #2
    lsl x14, x14, x15
    bic x11, x11, x14
    cbnz x11, .Lct_hc_vec_hit
    mov x3, x9
    b .Lct_hc_vec

.Lct_hc_scalar:
1:
    cmp x3, x1
    b.hs 4f
    ldrb w5, [x0, x3]
    cmp w5, #'c'
    b.eq 2f
    cmp w5, #'d'
    b.eq 5f
    add x3, x3, #1
    b 1b
2:
    add x4, x3, #8
    cmp x4, x1
    b.hi 3f
    ldr x6, [x0, x3]
    cmp x6, x7
    b.eq 7f
    b 3f
5:
    add x4, x3, #14
    cmp x4, x1
    b.hi 3f
    add x6, x0, x3
    ldr x14, [x6]
    movz x15, #('d' | ('e' << 8))
    movk x15, #('r' | ('i' << 8)), lsl #16
    movk x15, #('v' | ('e' << 8)), lsl #32
    movk x15, #('_' | ('b' << 8)), lsl #48
    cmp x14, x15
    b.ne 3f
    ldr w14, [x6, #8]
    movz w15, #('u' | ('i' << 8))
    movk w15, #('l' | ('d' << 8)), lsl #16
    cmp w14, w15
    b.ne 3f
    ldrh w14, [x6, #12]
    movz w15, #('e' | ('r' << 8))
    cmp w14, w15
    b.eq 7f
3:
    add x3, x3, #1
    b 1b
7:
    mov w0, #1
    ret
4:
    mov w0, #0
    ret

// Helper: match keyword at CT_POS (x0=kw_ptr, x1=kw_len) -> w0 (1 if matched & followed by non-ident)
.Lct_match_kw:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    mov x21, x1

    ldr x9, [x19, #CT_POS]
    ldr x10, [x19, #CT_LEN]
    add x11, x9, x21
    cmp x11, x10
    b.hi .Lct_mkw_no

    ldr x0, [x19, #CT_SRC]
    add x0, x0, x9
    mov x1, x20
    mov x2, x21
    bl _memcmp
    cbnz w0, .Lct_mkw_no

    ldr x9, [x19, #CT_POS]
    ldr x10, [x19, #CT_LEN]
    add x11, x9, x21
    cmp x11, x10
    b.hs .Lct_mkw_yes
    ldr x12, [x19, #CT_SRC]
    ldrb w0, [x12, x11]
    bl .Lct_is_ident
    cbnz w0, .Lct_mkw_no
.Lct_mkw_yes:
    mov w0, #1
    b .Lct_mkw_ret
.Lct_mkw_no:
    mov w0, #0
.Lct_mkw_ret:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Helper: parse identifier at CT_POS -> x0=ptr, x1=len (updates CT_POS)
.Lct_parse_ident:
    ldr x9, [x19, #CT_POS]
    ldr x10, [x19, #CT_LEN]
    ldr x11, [x19, #CT_SRC]
    mov x12, x9
1:
    cmp x12, x10
    b.hs 2f
    ldrb w0, [x11, x12]
    cmp w0, #'_'
    b.eq 3f
    sub w1, w0, #'0'
    cmp w1, #10
    b.lo 3f
    orr w1, w0, #0x20
    sub w1, w1, #'a'
    cmp w1, #26
    b.hs 2f
3:
    add x12, x12, #1
    b 1b
2:
    str x12, [x19, #CT_POS]
    add x0, x11, x9
    sub x1, x12, x9
    ret

// Helper: find macro by (x0=name_ptr, x1=name_len) -> x0=macro_ptr or 0
.Lct_find_macro:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    ldr x22, [x19, #CT_NMACROS]
    mov x23, #0
1:
    cmp x23, x22
    b.hs 3f
    mov x9, #CT_M_SIZE
    mul x9, x23, x9
    add x9, x19, x9
    add x9, x9, #CT_MACROS
    ldr x10, [x9, #CT_M_NAME_LEN]
    cmp x10, x21
    b.ne 2f
    ldr x0, [x9, #CT_M_NAME_PTR]
    mov x1, x20
    mov x2, x21
    bl _memcmp
    cbnz w0, 2f
    mov x9, #CT_M_SIZE
    mul x9, x23, x9
    add x0, x19, x9
    add x0, x0, #CT_MACROS
    b 4f
2:
    add x23, x23, #1
    b 1b
3:
    mov x0, #0
4:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Helper: find struct by (x0=name_ptr, x1=name_len) -> x0=struct_ptr or 0
.Lct_find_struct:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    ldr x22, [x19, #CT_NSTRUCTS]
    mov x23, #0
1:
    cmp x23, x22
    b.hs 3f
    ldr x9, [x19, #CT_STRUCTS_PTR]
    mov x10, #CT_S_SIZE
    madd x9, x23, x10, x9
    ldr x10, [x9, #CT_S_NAME_LEN]
    cmp x10, x21
    b.ne 2f
    ldr x0, [x9, #CT_S_NAME_PTR]
    mov x1, x20
    mov x2, x21
    bl _memcmp
    cbnz w0, 2f
    ldr x9, [x19, #CT_STRUCTS_PTR]
    mov x10, #CT_S_SIZE
    madd x0, x23, x10, x9
    b 4f
2:
    add x23, x23, #1
    b 1b
3:
    mov x0, #0
4:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Helper: resolve macro parameter (x0=macro_ptr, x1=ident_ptr, x2=ident_len) -> (x0=arg_ptr, x1=arg_len)
// If not a macro parameter, returns (ident_ptr, ident_len).
.Lct_resolve_param:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    ldr x23, [x20, #CT_M_NPARAMS]
    mov x15, #0
1:
    cmp x15, x23
    b.hs 3f
    add x9, x20, #CT_M_PLENS
    ldr x10, [x9, x15, lsl #3]
    cmp x10, x22
    b.ne 2f
    add x9, x20, #CT_M_PPTRS
    ldr x0, [x9, x15, lsl #3]
    mov x1, x21
    mov x2, x22
    stp x15, xzr, [sp, #-16]!
    bl _memcmp
    ldp x15, xzr, [sp], #16
    cbnz w0, 2f
    ldr x9, [x19, #CT_NARGS]
    cmp x15, x9
    b.hs 3f
    add x9, x19, #CT_ARG_PTRS
    ldr x0, [x9, x15, lsl #3]
    add x9, x19, #CT_ARG_LENS
    ldr x1, [x9, x15, lsl #3]
    b 4f
2:
    add x15, x15, #1
    b 1b
3:
    mov x0, x21
    mov x1, x22
4:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Helper: record `struct Name { f1: T1, ... }` starting at CT_POS (without consuming it from output!).
// Saves and restores CT_POS.
.Lct_record_struct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]

    ldr x20, [x19, #CT_POS]     // saved pos
    ldr x9, [x19, #CT_NSTRUCTS]
    cmp x9, #CT_MAX_STRUCTS
    b.hs .Lct_rs_done

    add x10, x20, #6                // skip "struct"
    str x10, [x19, #CT_POS]
    bl .Lct_skip_ws
    bl .Lct_parse_ident
    cbz x1, .Lct_rs_done
    mov x21, x0                 // sname_ptr
    mov x22, x1                 // sname_len

    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_rs_done
    ldrb w0, [x9, x10]
    cmp w0, #'{'
    b.ne .Lct_rs_done
    add x10, x10, #1
    str x10, [x19, #CT_POS]

    ldr x9, [x19, #CT_STRUCTS_PTR]
    ldr x10, [x19, #CT_NSTRUCTS]
    mov x11, #CT_S_SIZE
    madd x24, x10, x11, x9      // x24 = StructRec*
    str x21, [x24, #CT_S_NAME_PTR]
    str x22, [x24, #CT_S_NAME_LEN]
    str xzr, [x24, #CT_S_NFIELDS]

.Lct_rs_field_loop:
    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_rs_finish
    ldrb w0, [x9, x10]
    cmp w0, #'}'
    b.eq .Lct_rs_finish

    bl .Lct_parse_ident
    cbz x1, .Lct_rs_finish
    mov x21, x0                 // fname_ptr
    mov x22, x1                 // fname_len

    // Skip optional `pub` / `readonly` field modifiers
    cmp x22, #3
    b.ne 10f
    adrp x1, .Lct_kw_pub@PAGE
    add x1, x1, .Lct_kw_pub@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbnz w0, 11f
    bl .Lct_skip_ws
    b .Lct_rs_field_loop
10:
    cmp x22, #8
    b.ne 11f
    mov x0, x21
    adrp x1, .Lct_kw_readonly@PAGE
    add x1, x1, .Lct_kw_readonly@PAGEOFF
    mov x2, #8
    bl _memcmp
    cbnz w0, 11f
    bl .Lct_skip_ws
    b .Lct_rs_field_loop
11:

    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_rs_finish
    ldrb w0, [x9, x10]
    cmp w0, #':'
    b.ne .Lct_rs_finish
    add x10, x10, #1
    str x10, [x19, #CT_POS]

    bl .Lct_skip_ws
    bl .Lct_parse_ident         // fty_ptr, fty_len
    ldr x12, [x24, #CT_S_NFIELDS]
    cmp x12, #CT_MAX_FIELDS
    b.hs 1f
    mov x13, #CT_F_SIZE
    mul x13, x12, x13
    add x13, x24, x13
    add x13, x13, #CT_S_FIELDS
    str x21, [x13, #CT_F_NAME_PTR]
    str x22, [x13, #CT_F_NAME_LEN]
    str x0, [x13, #CT_F_TY_PTR]
    str x1, [x13, #CT_F_TY_LEN]
    add x12, x12, #1
    str x12, [x24, #CT_S_NFIELDS]
1:
    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_rs_finish
    ldrb w0, [x9, x10]
    cmp w0, #','
    b.ne .Lct_rs_field_loop
    add x10, x10, #1
    str x10, [x19, #CT_POS]
    b .Lct_rs_field_loop

.Lct_rs_finish:
    ldr x10, [x19, #CT_NSTRUCTS]
    add x10, x10, #1
    str x10, [x19, #CT_NSTRUCTS]

.Lct_rs_done:
    str x20, [x19, #CT_POS]
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Helper: expand slice (x0=macro_ptr, x1=body_ptr, x2=body_len) using state's args & optional loop var.
.Lct_expand_slice:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    mov x20, x0                 // macro_ptr
    mov x21, x1                 // body_ptr
    mov x22, x2                 // body_len
    mov x23, #0                 // i

.Lct_exp_loop:
    cmp x23, x22
    b.hs .Lct_exp_done
    ldrb w9, [x21, x23]

    // 1. Check `comptime for <var> in @fields(<Param>) { ... }`
    cmp w9, #'c'
    b.ne .Lct_exp_chk_at
    sub x10, x22, x23
    cmp x10, #12
    b.lo .Lct_exp_lit
    add x0, x21, x23
    adrp x1, .Lct_kw_comptime@PAGE
    add x1, x1, .Lct_kw_comptime@PAGEOFF
    mov x2, #8
    bl _memcmp
    cbnz w0, .Lct_exp_lit
    // Scan past "comptime" + ws + "for" + ws + <var> + ws + "in" + ws + "@fields(" + <T> + ")" + ws + "{"
    add x24, x23, #8
    bl .Lct_slice_skip_ws
    sub x10, x22, x24
    cmp x10, #3
    b.lo .Lct_exp_lit
    add x0, x21, x24
    adrp x1, .Lct_kw_for@PAGE
    add x1, x1, .Lct_kw_for@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbnz w0, .Lct_exp_lit
    add x24, x24, #3
    bl .Lct_slice_skip_ws
    // Parse loop var name
    mov x25, x24                // var_start
1:
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    bl .Lct_is_ident
    cbz w0, 2f
    add x24, x24, #1
    b 1b
2:
    sub x26, x24, x25           // var_len
    cbz x26, .Lct_exp_lit
    bl .Lct_slice_skip_ws
    // Expect "in"
    add x0, x21, x24
    adrp x1, .Lct_kw_in@PAGE
    add x1, x1, .Lct_kw_in@PAGEOFF
    mov x2, #2
    bl _memcmp
    cbnz w0, .Lct_exp_lit
    add x24, x24, #2
    bl .Lct_slice_skip_ws
    // Expect "@fields"
    add x0, x21, x24
    adrp x1, .Lct_at_fields@PAGE
    add x1, x1, .Lct_at_fields@PAGEOFF
    mov x2, #7
    bl _memcmp
    cbnz w0, .Lct_exp_lit
    add x24, x24, #7
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'('
    b.ne .Lct_exp_lit
    add x24, x24, #1
    bl .Lct_slice_skip_ws
    // Parse type param name inside @fields(T)
    mov x27, x24                // ty_start
3:
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    bl .Lct_is_ident
    cbz w0, 4f
    add x24, x24, #1
    b 3b
4:
    sub x13, x24, x27           // ty_len
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #')'
    b.ne .Lct_exp_lit
    add x24, x24, #1
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'{'
    b.ne .Lct_exp_lit
    add x24, x24, #1            // loop_body_start
    mov x14, x24
    mov x15, #1                 // brace depth
5:
    cmp x24, x22
    b.hs 6f
    ldrb w0, [x21, x24]
    cmp w0, #'{'
    b.ne 7f
    add x15, x15, #1
    add x24, x24, #1
    b 5b
7:
    cmp w0, #'}'
    b.ne 8f
    sub x15, x15, #1
    cbz x15, 6f
    add x24, x24, #1
    b 5b
8:
    add x24, x24, #1
    b 5b
6:
    sub x15, x24, x14           // loop_body_len
    cmp x24, x22
    b.hs 9f
    add x24, x24, #1                // skip closing '}'
9:
    // Resolve type parameter T -> struct name, then find struct
    stp x14, x15, [sp, #-32]!
    stp x25, x26, [sp, #16]
    mov x0, x20
    add x1, x21, x27
    mov x2, x13
    bl .Lct_resolve_param
    bl .Lct_find_struct
    ldp x25, x26, [sp, #16]
    ldp x14, x15, [sp], #32
    cbz x0, .Lct_for_advance    // unknown struct -> expand 0 times

    // Iterate fields of struct x0
    mov x27, x0                 // StructRec*
    add x9, x21, x25
    str x9, [x19, #CT_LOOP_VAR_PTR]
    str x26, [x19, #CT_LOOP_VAR_LEN]
    ldr x25, [x27, #CT_S_NFIELDS]
    mov x26, #0
.Lct_for_iter:
    cmp x26, x25
    b.hs .Lct_for_end
    mov x9, #CT_F_SIZE
    mul x9, x26, x9
    add x9, x27, x9
    add x9, x9, #CT_S_FIELDS
    ldr x10, [x9, #CT_F_NAME_PTR]
    ldr x11, [x9, #CT_F_NAME_LEN]
    str x10, [x19, #CT_LOOP_FN_PTR]
    str x11, [x19, #CT_LOOP_FN_LEN]
    ldr x10, [x9, #CT_F_TY_PTR]
    ldr x11, [x9, #CT_F_TY_LEN]
    str x10, [x19, #CT_LOOP_FT_PTR]
    str x11, [x19, #CT_LOOP_FT_LEN]

    stp x14, x15, [sp, #-16]!
    mov x0, x20
    add x1, x21, x14
    mov x2, x15
    bl .Lct_expand_slice
    ldp x14, x15, [sp], #16

    add x26, x26, #1
    b .Lct_for_iter

.Lct_for_end:
    str xzr, [x19, #CT_LOOP_VAR_PTR]
    str xzr, [x19, #CT_LOOP_VAR_LEN]
.Lct_for_advance:
    mov x23, x24
    b .Lct_exp_loop

    // 2. Check `@name(T)` and `@size_of(T)`
.Lct_exp_chk_at:
    cmp w9, #'@'
    b.ne .Lct_exp_chk_dollar
    sub x10, x22, x23
    cmp x10, #7
    b.lo .Lct_exp_lit
    // Check @name(
    add x0, x21, x23
    adrp x1, .Lct_at_name@PAGE
    add x1, x1, .Lct_at_name@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbnz w0, .Lct_exp_chk_sizeof
    add x24, x23, #5
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'('
    b.ne .Lct_exp_lit
    add x24, x24, #1
    bl .Lct_slice_skip_ws
    mov x25, x24
1:
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    bl .Lct_is_ident
    cbz w0, 2f
    add x24, x24, #1
    b 1b
2:
    sub x26, x24, x25
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #')'
    b.ne .Lct_exp_lit
    add x24, x24, #1
    // Emit `"<resolved T>"`
    adrp x0, .Lct_quote_ch@PAGE
    add x0, x0, .Lct_quote_ch@PAGEOFF
    mov x1, #1
    bl .Lct_append
    mov x0, x20
    add x1, x21, x25
    mov x2, x26
    bl .Lct_resolve_param
    bl .Lct_append
    adrp x0, .Lct_quote_ch@PAGE
    add x0, x0, .Lct_quote_ch@PAGEOFF
    mov x1, #1
    bl .Lct_append
    mov x23, x24
    b .Lct_exp_loop

.Lct_exp_chk_sizeof:
    sub x10, x22, x23
    cmp x10, #10
    b.lo .Lct_exp_lit
    add x0, x21, x23
    adrp x1, .Lct_at_sizeof@PAGE
    add x1, x1, .Lct_at_sizeof@PAGEOFF
    mov x2, #8
    bl _memcmp
    cbnz w0, .Lct_exp_chk_default
    add x24, x23, #8
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'('
    b.ne .Lct_exp_lit
    add x24, x24, #1
    bl .Lct_slice_skip_ws
    mov x25, x24
1:
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    bl .Lct_is_ident
    cbz w0, 2f
    add x24, x24, #1
    b 1b
2:
    sub x26, x24, x25
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #')'
    b.ne .Lct_exp_lit
    add x24, x24, #1
    mov x0, x20
    add x1, x21, x25
    mov x2, x26
    bl .Lct_resolve_param
    bl .Lct_find_struct
    cbz x0, 3f
    ldr x0, [x0, #CT_S_NFIELDS]
    lsl x0, x0, #3              // nfields * 8
    b 4f
3:
    mov x0, #8
4:
    bl .Lct_append_u64
    mov x23, x24
    b .Lct_exp_loop

.Lct_exp_chk_default:
    sub x10, x22, x23
    cmp x10, #10
    b.lo .Lct_exp_lit
    add x0, x21, x23
    adrp x1, .Lct_at_default@PAGE
    add x1, x1, .Lct_at_default@PAGEOFF
    mov x2, #8
    bl _memcmp
    cbnz w0, .Lct_exp_lit
    add x24, x23, #8
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'('
    b.ne .Lct_exp_lit
    add x24, x24, #1
    bl .Lct_slice_skip_ws
    mov x25, x24
1:
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #'.'
    b.eq 10f
    bl .Lct_is_ident
    cbz w0, 2f
10:
    add x24, x24, #1
    b 1b
2:
    sub x26, x24, x25
    bl .Lct_slice_skip_ws
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w0, [x21, x24]
    cmp w0, #')'
    b.ne .Lct_exp_lit
    add x24, x24, #1

    // Resolve <loop_var>.type or macro parameter
    ldr x9, [x19, #CT_LOOP_VAR_LEN]
    cbz x9, 3f
    add x10, x9, #5
    cmp x26, x10
    b.ne 3f
    ldr x0, [x19, #CT_LOOP_VAR_PTR]
    add x1, x21, x25
    mov x2, x9
    bl _memcmp
    cbnz w0, 3f
    ldr x9, [x19, #CT_LOOP_VAR_LEN]
    add x0, x21, x25
    add x0, x0, x9
    adrp x1, .Lct_dot_type@PAGE
    add x1, x1, .Lct_dot_type@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbnz w0, 3f
    ldr x25, [x19, #CT_LOOP_FT_PTR]
    ldr x26, [x19, #CT_LOOP_FT_LEN]
    b 4f
3:
    mov x0, x20
    add x1, x21, x25
    mov x2, x26
    bl .Lct_resolve_param
    mov x25, x0
    mov x26, x1
4:
    cmp x26, #5
    b.ne 5f
    mov x0, x25
    adrp x1, .Lct_ty_float@PAGE
    add x1, x1, .Lct_ty_float@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbz w0, 7f
5:
    cmp x26, #3
    b.ne 8f
    mov x0, x25
    adrp x1, .Lct_ty_f64@PAGE
    add x1, x1, .Lct_ty_f64@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbz w0, 7f
    mov x0, x25
    adrp x1, .Lct_ty_f32@PAGE
    add x1, x1, .Lct_ty_f32@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbz w0, 7f
    mov x0, x25
    adrp x1, .Lct_ty_str@PAGE
    add x1, x1, .Lct_ty_str@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbz w0, 9f
    b 8f
7:
    adrp x0, .Lct_def_00@PAGE
    add x0, x0, .Lct_def_00@PAGEOFF
    mov x1, #3
    b 11f
9:
    adrp x0, .Lct_def_str@PAGE
    add x0, x0, .Lct_def_str@PAGEOFF
    mov x1, #2
    b 11f
8:
    adrp x0, .Lct_def_0@PAGE
    add x0, x0, .Lct_def_0@PAGEOFF
    mov x1, #1
11:
    bl .Lct_append
    mov x23, x24
    b .Lct_exp_loop

    // 3. Check `$Param`, `${Param}`, `${f.name}`, `${f.type}`
.Lct_exp_chk_dollar:
    cmp w9, #'$'
    b.ne .Lct_exp_lit

    add x24, x23, #1
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w9, [x21, x24]
    mov x25, #0                 // braced = 0
    cmp w9, #'{'
    b.ne 1f
    mov x25, #1
    add x24, x24, #1
1:
    mov x26, x24                // ident_start
2:
    cmp x24, x22
    b.hs 3f
    ldrb w0, [x21, x24]
    bl .Lct_is_ident
    cbz w0, 3f
    add x24, x24, #1
    b 2b
3:
    sub x27, x24, x26           // ident_len
    cbz x27, .Lct_exp_lit

    // Check loop var `${f.name}` / `${f.type}`
    ldr x9, [x19, #CT_LOOP_VAR_LEN]
    cmp x9, x27
    b.ne .Lct_exp_try_param
    cbz x9, .Lct_exp_try_param
    ldr x0, [x19, #CT_LOOP_VAR_PTR]
    add x1, x21, x26
    mov x2, x27
    bl _memcmp
    cbnz w0, .Lct_exp_try_param
    // Check ".name" or ".type"
    sub x10, x22, x24
    cmp x10, #5
    b.lo .Lct_exp_try_param
    add x0, x21, x24
    adrp x1, .Lct_dot_name@PAGE
    add x1, x1, .Lct_dot_name@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbnz w0, .Lct_exp_chk_ftype
    add x24, x24, #5
    cbz x25, 4f
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w9, [x21, x24]
    cmp w9, #'}'
    b.ne .Lct_exp_lit
    add x24, x24, #1
4:
    ldr x0, [x19, #CT_LOOP_FN_PTR]
    ldr x1, [x19, #CT_LOOP_FN_LEN]
    bl .Lct_append
    mov x23, x24
    b .Lct_exp_loop

.Lct_exp_chk_ftype:
    add x0, x21, x24
    adrp x1, .Lct_dot_type@PAGE
    add x1, x1, .Lct_dot_type@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbnz w0, .Lct_exp_try_param
    add x24, x24, #5
    cbz x25, 5f
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w9, [x21, x24]
    cmp w9, #'}'
    b.ne .Lct_exp_lit
    add x24, x24, #1
5:
    ldr x0, [x19, #CT_LOOP_FT_PTR]
    ldr x1, [x19, #CT_LOOP_FT_LEN]
    bl .Lct_append
    mov x23, x24
    b .Lct_exp_loop

.Lct_exp_try_param:
    cbz x25, 6f
    cmp x24, x22
    b.hs .Lct_exp_lit
    ldrb w9, [x21, x24]
    cmp w9, #'}'
    b.ne .Lct_exp_lit
    add x24, x24, #1
6:
    ldr x14, [x20, #CT_M_NPARAMS]
    mov x15, #0
7:
    cmp x15, x14
    b.hs .Lct_exp_lit
    add x9, x20, #CT_M_PLENS
    ldr x10, [x9, x15, lsl #3]
    cmp x10, x27
    b.ne 8f
    add x9, x20, #CT_M_PPTRS
    ldr x0, [x9, x15, lsl #3]
    add x1, x21, x26
    mov x2, x27
    stp x14, x15, [sp, #-16]!
    bl _memcmp
    ldp x14, x15, [sp], #16
    cbnz w0, 8f
    ldr x9, [x19, #CT_NARGS]
    cmp x15, x9
    b.hs 9f
    add x9, x19, #CT_ARG_PTRS
    ldr x0, [x9, x15, lsl #3]
    add x9, x19, #CT_ARG_LENS
    ldr x1, [x9, x15, lsl #3]
    bl .Lct_append
9:
    mov x23, x24
    b .Lct_exp_loop
8:
    add x15, x15, #1
    b 7b

.Lct_exp_lit:
    add x0, x21, x23
    mov x1, #1
    bl .Lct_append
    add x23, x23, #1
    b .Lct_exp_loop

.Lct_exp_done:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Small helper for `.Lct_expand_slice`: skip whitespace in (x21, x22) advancing x24
.Lct_slice_skip_ws:
1:
    cmp x24, x22
    b.hs 2f
    ldrb w0, [x21, x24]
    cmp w0, #' '
    b.eq 3f
    cmp w0, #'\t'
    b.eq 3f
    cmp w0, #'\r'
    b.eq 3f
    cmp w0, #'\n'
    b.eq 3f
    b 2f
3:
    add x24, x24, #1
    b 1b
2:
    ret

// Main entry: (x0=new_src, x1=new_len) _rush_comptime_expand(x0=src, x1=len)
.globl _rush_comptime_expand
_rush_comptime_expand:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]

    mov x20, x0
    mov x21, x1

    // Fast path: no "comptime" anywhere -> return unchanged
    bl .Lct_has_comptime
    cbnz w0, 1f
    mov x0, x20
    mov x1, x21
    b .Lct_ret
1:
    mov x0, #1
    mov x1, #CT_STATE_SIZE
    bl _calloc
    cbz x0, .Lct_fallback
    mov x19, x0
    str x20, [x19, #CT_SRC]
    str x21, [x19, #CT_LEN]

    // Allocate struct reflection table
    mov x0, #CT_MAX_STRUCTS
    mov x1, #CT_S_SIZE
    bl _calloc
    cbz x0, .Lct_free_fallback
    str x0, [x19, #CT_STRUCTS_PTR]

    // Allocate initial output buffer (2 * len + 4096)
    lsl x22, x21, #1
    add x22, x22, #4096
    mov x0, x22
    bl _malloc
    cbz x0, .Lct_free_structs_fallback
    str x0, [x19, #CT_OUT]
    str xzr, [x19, #CT_OUT_LEN]
    str x22, [x19, #CT_OUT_CAP]
    strb wzr, [x0]

    // Register built-in derive_builder macros (1..3 params)
    adrp x0, .Lct_nm_db@PAGE
    add x0, x0, .Lct_nm_db@PAGEOFF
    adrp x1, .Lct_body_db@PAGE
    add x1, x1, .Lct_body_db@PAGEOFF
    mov x2, #1
    bl .Lct_reg_builtin_builder

    adrp x0, .Lct_nm_db_as@PAGE
    add x0, x0, .Lct_nm_db_as@PAGEOFF
    adrp x1, .Lct_body_db_as@PAGE
    add x1, x1, .Lct_body_db_as@PAGEOFF
    mov x2, #2
    bl .Lct_reg_builtin_builder

    adrp x0, .Lct_nm_db_with@PAGE
    add x0, x0, .Lct_nm_db_with@PAGEOFF
    adrp x1, .Lct_body_db_with@PAGE
    add x1, x1, .Lct_body_db_with@PAGEOFF
    mov x2, #4
    bl .Lct_reg_builtin_builder

    adrp x0, .Lct_nm_db_def@PAGE
    add x0, x0, .Lct_nm_db_def@PAGEOFF
    adrp x1, .Lct_body_db_def@PAGE
    add x1, x1, .Lct_body_db_def@PAGEOFF
    mov x2, #2
    bl .Lct_reg_builtin_builder

// Verbatim text is not copied as it is scanned: the loop only advances and
// the span is appended in one piece before a comptime fn or a macro call.
// x20 = src, x21 = len, x22 = pos, x11 = class table (valid between helper calls).
.Lct_resume:
    ldr x9, [x19, #CT_POS]
    str x9, [x19, #CT_COPY_FROM]
.Lct_main_loop:
    ldr x22, [x19, #CT_POS]
    adrp x11, .Lct_class@PAGE
    add x11, x11, .Lct_class@PAGEOFF
.Lct_scan:
    cmp x22, x21
    b.hs .Lct_finish
    ldrb w0, [x20, x22]
    ldrb w1, [x11, x0]
    cbnz w1, .Lct_special
.Lct_one:
    add x22, x22, #1
    b .Lct_scan

.Lct_special:
    cmp w1, #CT_CLS_IDENT
    b.eq .Lct_ident
    cmp w1, #CT_CLS_QUOTE
    b.eq .Lct_str
    // '/': a // comment runs through its newline, a lone slash is plain
    add x10, x22, #1
    cmp x10, x21
    b.hs .Lct_one
    ldrb w1, [x20, x10]
    cmp w1, #'/'
    b.ne .Lct_one
1:
    cmp x22, x21
    b.hs .Lct_scan
    ldrb w1, [x20, x22]
    add x22, x22, #1
    cmp w1, #'\n'
    b.ne 1b
    b .Lct_scan

.Lct_str:
    add x22, x22, #1
1:
    cmp x22, x21
    b.hs .Lct_scan
    ldrb w1, [x20, x22]
    cmp w1, #'\\'
    b.ne 3f
    add x22, x22, #2
    b 1b
3:
    add x22, x22, #1
    cmp w1, #'"'
    b.ne 1b
    b .Lct_scan

.Lct_ident:
    mov x12, x22                // run start
    add x13, x22, #1
1:
    cmp x13, x21
    b.hs 2f
    ldrb w1, [x20, x13]
    ldrb w1, [x11, x1]
    cmp w1, #CT_CLS_IDENT
    b.ne 2f
    add x13, x13, #1
    b 1b
2:
    sub x14, x13, x12           // run length; x13 = run end
    cmp x14, #6
    b.eq .Lct_ident_6
    cmp x14, #8
    b.eq .Lct_ident_8
.Lct_ident_other:
    // name!( ... ) is a macro call when the name is a known macro
    add x15, x13, #1
    cmp x15, x21
    b.hs .Lct_ident_plain
    ldrb w1, [x20, x13]
    cmp w1, #'!'
    b.ne .Lct_ident_plain
    ldrb w1, [x20, x15]
    cmp w1, #'('
    b.eq .Lct_chk_macro_call
.Lct_ident_plain:
    mov x22, x13
    b .Lct_scan

.Lct_ident_6:
    add x9, x20, x12
    ldr w1, [x9]
    ldrh w2, [x9, #4]
    movz w3, #('s' | ('t' << 8))
    movk w3, #('r' | ('u' << 8)), lsl #16
    cmp w1, w3
    b.ne .Lct_ident_other
    movz w4, #('c' | ('t' << 8))
    cmp w2, w4
    b.ne .Lct_ident_other
    // Record `struct Name { ... }` definitions for @fields(T) / @size_of(T)
    str x12, [x19, #CT_POS]
    mov x23, x13
    bl .Lct_record_struct
    str x23, [x19, #CT_POS]
    b .Lct_main_loop

.Lct_ident_8:
    ldr x1, [x20, x12]
    movz x3, #('c' | ('o' << 8))
    movk x3, #('m' | ('p' << 8)), lsl #16
    movk x3, #('t' | ('i' << 8)), lsl #32
    movk x3, #('m' | ('e' << 8)), lsl #48
    cmp x1, x3
    b.ne .Lct_ident_other
    mov x24, x12
    str x13, [x19, #CT_POS]
    bl .Lct_skip_ws
    adrp x0, .Lct_kw_fn@PAGE
    add x0, x0, .Lct_kw_fn@PAGEOFF
    mov x1, #2
    bl .Lct_match_kw
    cbnz w0, 1f
    add x9, x24, #8             // plain `comptime` keyword stays verbatim
    str x9, [x19, #CT_POS]
    b .Lct_main_loop
1:
    mov x0, x24
    bl .Lct_flush_to

.Lct_parse_comptime_fn:
    ldr x9, [x19, #CT_POS]
    add x9, x9, #2
    str x9, [x19, #CT_POS]
    bl .Lct_skip_ws

    bl .Lct_parse_ident
    mov x22, x0
    mov x23, x1
    ldr x9, [x19, #CT_NMACROS]
    cmp x9, #CT_MAX_MACROS
    b.hs .Lct_resume
    mov x10, #CT_M_SIZE
    mul x10, x9, x10
    add x24, x19, x10
    add x24, x24, #CT_MACROS
    str x22, [x24, #CT_M_NAME_PTR]
    str x23, [x24, #CT_M_NAME_LEN]
    str xzr, [x24, #CT_M_NPARAMS]

    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_resume
    ldrb w0, [x9, x10]
    cmp w0, #'('
    b.ne .Lct_resume
    add x10, x10, #1
    str x10, [x19, #CT_POS]

.Lct_param_loop:
    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_resume
    ldrb w0, [x9, x10]
    cmp w0, #')'
    b.eq .Lct_param_done
    bl .Lct_parse_ident
    // A parameter list entry that is not a bare identifier (a type
    // annotation, stray punctuation) is not a comptime fn header; without
    // this the loop would never advance.
    cbz x1, .Lct_resume
    ldr x12, [x24, #CT_M_NPARAMS]
    cmp x12, #CT_MAX_PARAMS
    b.hs 1f
    add x13, x24, #CT_M_PPTRS
    str x0, [x13, x12, lsl #3]
    add x13, x24, #CT_M_PLENS
    str x1, [x13, x12, lsl #3]
    add x12, x12, #1
    str x12, [x24, #CT_M_NPARAMS]
1:
    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_resume
    ldrb w0, [x9, x10]
    cmp w0, #','
    b.ne .Lct_param_loop
    add x10, x10, #1
    str x10, [x19, #CT_POS]
    b .Lct_param_loop

.Lct_param_done:
    add x10, x10, #1
    str x10, [x19, #CT_POS]
    bl .Lct_skip_ws

    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_resume
    ldrb w0, [x9, x10]
    cmp w0, #'{'
    b.ne .Lct_resume
    add x10, x10, #1
    mov x22, x10
    mov x12, #1
.Lct_body_scan:
    cmp x10, x11
    b.hs .Lct_body_end
    ldrb w0, [x9, x10]
    cmp w0, #'{'
    b.ne 1f
    add x12, x12, #1
    add x10, x10, #1
    b .Lct_body_scan
1:
    cmp w0, #'}'
    b.ne 2f
    sub x12, x12, #1
    cbz x12, .Lct_body_end
    add x10, x10, #1
    b .Lct_body_scan
2:
    add x10, x10, #1
    b .Lct_body_scan
.Lct_body_end:
    add x0, x9, x22
    sub x1, x10, x22
    str x0, [x24, #CT_M_BODY_PTR]
    str x1, [x24, #CT_M_BODY_LEN]
    cmp x10, x11
    b.hs 1f
    add x10, x10, #1
1:
    str x10, [x19, #CT_POS]
    ldr x9, [x19, #CT_NMACROS]
    add x9, x9, #1
    str x9, [x19, #CT_NMACROS]
    b .Lct_resume

.Lct_chk_macro_call:               // x12 = name start, x13 = name end, "!(" follows
    add x22, x20, x12
    sub x23, x13, x12
    str x13, [x19, #CT_POS]

    mov x0, x22
    mov x1, x23
    bl .Lct_find_macro
    cbz x0, .Lct_main_loop
    mov x24, x0
    sub x0, x22, x20
    bl .Lct_flush_to

    ldr x9, [x19, #CT_POS]
    add x9, x9, #2
    str x9, [x19, #CT_POS]
    str xzr, [x19, #CT_NARGS]

.Lct_arg_loop:
    bl .Lct_skip_ws
    ldr x9, [x19, #CT_SRC]
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs .Lct_arg_done
    ldrb w0, [x9, x10]
    cmp w0, #')'
    b.eq .Lct_arg_done

    mov x22, x10
    mov x12, #0
1:
    cmp x10, x11
    b.hs 2f
    ldrb w0, [x9, x10]
    cmp w0, #'('
    b.ne 3f
    add x12, x12, #1
    add x10, x10, #1
    b 1b
3:
    cmp w0, #')'
    b.ne 4f
    cbz x12, 2f
    sub x12, x12, #1
    add x10, x10, #1
    b 1b
4:
    cmp w0, #','
    b.ne 5f
    cbz x12, 2f
5:
    add x10, x10, #1
    b 1b
2:
    mov x23, x10
6:
    cmp x23, x22
    b.ls 7f
    sub x13, x23, #1
    ldrb w0, [x9, x13]
    cmp w0, #' '
    b.eq 8f
    cmp w0, #'\t'
    b.eq 8f
    cmp w0, #'\r'
    b.eq 8f
    cmp w0, #'\n'
    b.eq 8f
    b 7f
8:
    mov x23, x13
    b 6b
7:
    ldr x14, [x19, #CT_NARGS]
    cmp x14, #CT_MAX_PARAMS
    b.hs 9f
    add x15, x9, x22
    add x13, x19, #CT_ARG_PTRS
    str x15, [x13, x14, lsl #3]
    sub x15, x23, x22
    add x13, x19, #CT_ARG_LENS
    str x15, [x13, x14, lsl #3]
    add x14, x14, #1
    str x14, [x19, #CT_NARGS]
9:
    str x10, [x19, #CT_POS]
    cmp x10, x11
    b.hs .Lct_arg_done
    ldrb w0, [x9, x10]
    cmp w0, #','
    b.ne .Lct_arg_done
    add x10, x10, #1
    str x10, [x19, #CT_POS]
    b .Lct_arg_loop

.Lct_arg_done:
    ldr x10, [x19, #CT_POS]
    ldr x11, [x19, #CT_LEN]
    cmp x10, x11
    b.hs 1f
    add x10, x10, #1
    str x10, [x19, #CT_POS]
1:
    mov x0, x24
    ldr x1, [x24, #CT_M_BODY_PTR]
    ldr x2, [x24, #CT_M_BODY_LEN]
    bl .Lct_expand_slice
    b .Lct_resume

.Lct_finish:
    mov x0, x22
    bl .Lct_flush_to
    ldr x20, [x19, #CT_OUT]
    ldr x21, [x19, #CT_OUT_LEN]
    ldr x0, [x19, #CT_STRUCTS_PTR]
    bl _free
    mov x0, x19
    bl _free
    mov x0, x20
    mov x1, x21
    b .Lct_ret

.Lct_free_structs_fallback:
    ldr x0, [x19, #CT_STRUCTS_PTR]
    bl _free
.Lct_free_fallback:
    mov x0, x19
    bl _free
.Lct_fallback:
    mov x0, x20
    mov x1, x21
.Lct_ret:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Helper: register a built-in builder macro (x0=name_cstr, x1=body_cstr, x2=nparams 1..3 for T[, P[, B]])
.Lct_reg_builtin_builder:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0                 // name_cstr
    mov x21, x1                 // body_cstr
    mov x22, x2                 // nparams

    ldr x9, [x19, #CT_NMACROS]
    cmp x9, #CT_MAX_MACROS
    b.hs 9f
    mov x10, #CT_M_SIZE
    madd x23, x9, x10, x19
    add x23, x23, #CT_MACROS

    str x20, [x23, #CT_M_NAME_PTR]
    mov x0, x20
    bl _strlen
    str x0, [x23, #CT_M_NAME_LEN]

    str x21, [x23, #CT_M_BODY_PTR]
    mov x0, x21
    bl _strlen
    str x0, [x23, #CT_M_BODY_LEN]

    str x22, [x23, #CT_M_NPARAMS]
    add x10, x23, #CT_M_PPTRS
    add x11, x23, #CT_M_PLENS
    mov x12, #1

    adrp x0, .Lct_p_T@PAGE
    add x0, x0, .Lct_p_T@PAGEOFF
    str x0, [x10, #0]
    str x12, [x11, #0]

    cmp x22, #2
    b.lo 8f
    adrp x0, .Lct_p_P@PAGE
    add x0, x0, .Lct_p_P@PAGEOFF
    str x0, [x10, #8]
    str x12, [x11, #8]

    cmp x22, #4
    b.lo 8f
    adrp x0, .Lct_p_R@PAGE
    add x0, x0, .Lct_p_R@PAGEOFF
    str x0, [x10, #16]
    str x12, [x11, #16]
    adrp x0, .Lct_p_B@PAGE
    add x0, x0, .Lct_p_B@PAGEOFF
    str x0, [x10, #24]
    str x12, [x11, #24]
8:
    ldr x9, [x19, #CT_NMACROS]
    add x9, x9, #1
    str x9, [x19, #CT_NMACROS]
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
