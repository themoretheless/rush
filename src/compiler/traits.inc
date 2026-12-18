// Traits, static bounds (`<T: Trait>`), and `dyn Trait` jump-table vtables.

#define MAX_TRAITS          64
#define TRAIT_SIZE          1024
#define MAX_TRAIT_METHODS   15
#define TMETH_SIZE          48
#define MAX_TRAIT_ASSOC     4
#define TASSOC_SIZE         24
#define MAX_TRAIT_SUPERS    8

#define TRAIT_HASH_OFF      0       // u64
#define TRAIT_PTR_OFF       8       // u64
#define TRAIT_LEN_OFF       16      // u32
#define TRAIT_NMETHODS_OFF  20      // u32
#define TRAIT_DYN_SID_OFF   24      // u32 (hidden dyn Trait StructDef id)
#define TRAIT_HAS_MUT_OFF   28      // u32 (1 iff any method takes mut self)
#define TRAIT_NTPARAMS_OFF  32      // u32 (generic trait param count, 0..4)
#define TRAIT_NASSOC_OFF    36      // u32 (associated types count, 0..4)
#define TRAIT_TPARAM_TOK_OFF 40     // u64 (token index of '<' on generic trait)
#define TRAIT_ASSOC_OFF     48      // 4 * 24B = 96B (ends at 144)
#define TRAIT_METHODS_OFF   160     // 15 * 48B = 720B (ends at 880)
#define TRAIT_NSUPERS_OFF   880     // u32 (supertrait count, 0..8)
#define TRAIT_SUPERS_OFF    884     // u32[8] (supertrait ids, ends at 916)

#define TASSOC_HASH_OFF     0       // u64
#define TASSOC_PTR_OFF      8       // u64
#define TASSOC_LEN_OFF      16      // u32

#define TMETH_HASH_OFF      0       // u64
#define TMETH_PTR_OFF       8       // u64
#define TMETH_LEN_OFF       16      // u32
#define TMETH_NPARAMS_OFF   20      // u16 (including self)
#define TMETH_MUT_SELF_OFF  22      // u16 (1 if mut self)
#define TMETH_SIG_TOK_OFF   24      // u64 (token index of '(')
#define TMETH_DEFAULT_TOK_OFF 32    // u64 (token index of method name if default body exists, else 0)

#define MAX_TRAIT_IMPLS     256
#define TIMPL_SIZE          64
#define TIMPL_TRAIT_ID_OFF  0       // u32
#define TIMPL_TAG_OFF       4       // u32 (sid+1 or 0x80000000|gid)
#define TIMPL_VT_SPEC_OFF   8       // u32 (vt spec_idx+1, or 0)
#define TIMPL_ASSOC_MASK_OFF 12     // u32 bitmask of bound assoc types
#define TIMPL_TARGS_LO_OFF  16      // u64
#define TIMPL_TARGS_HI_OFF  24      // u64
#define TIMPL_ASSOC_TYS_OFF 32      // u32[4] concrete TY_* for assoc types 0..3

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_trait_self:     .asciz "self"
.Ls_downcast_err:   .asciz "downcast failed"
.Ls_option_name:    .asciz "Option"

.text
.p2align 2

// Find trait by token x0 -> trait_id (0..n-1) or -1
.Lfind_trait:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    ldr x20, [x0, #TOK_VAL_OFF]
    ldr x21, [x0, #TOK_PTR_OFF]
    ldr w22, [x0, #TOK_LEN_OFF]
    ldr x23, [x19, #COMP_NTRAITS]
    mov x0, #0
    mov x9, #COMP_TRAITS_OFF
    add x9, x19, x9
1:
    cmp x0, x23
    b.hs .Lft_none
    mov x10, #TRAIT_SIZE
    mul x10, x0, x10
    add x10, x9, x10
    ldr x11, [x10, #TRAIT_HASH_OFF]
    cmp x11, x20
    b.ne 2f
    ldr w12, [x10, #TRAIT_LEN_OFF]
    cmp w12, w22
    b.ne 2f
    stp x0, x9, [sp, #-16]!
    mov x0, x21
    ldr x1, [x10, #TRAIT_PTR_OFF]
    uxtw x2, w22
    bl _memcmp
    mov w11, w0
    ldp x0, x9, [sp], #16
    cbz w11, .Lft_done
2:
    add x0, x0, #1
    b 1b
.Lft_none:
    mov x0, #-1
.Lft_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Compute target_tag for type w0 (0 if non-struct/array/task, sid+1, or 0x80000000|gid).
// Also supports checking dyn Trait StructDef via caller.
// Prescan `trait Name { (fn m(mut? self, ...) (-> Ret)?;)* }`
// Entered from .Lprescan_fns with COMP_POS at TOK_KW_TRAIT. Jumps to .Lps_next or .Lps_limit.
.Lps_trait:
    sub sp, sp, #64
    // [sp, 0..31] saved callee-like temps (we return directly to .Lps_next/.Lps_limit using parser loop regs?
    // Prescan doesn't require preserving x20..x28 across .Lps_next, so use frame locals cleanly)
    bl .Ladvance                // consume 'trait'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    bl .Lcur_tok
    mov x21, x0                 // trait name tok
    bl .Lfind_trait
    cmp x0, #0
    b.ge .Lptr_limit            // duplicate trait

    ldr x22, [x19, #COMP_NTRAITS]
    cmp x22, #MAX_TRAITS
    b.hs .Lptr_limit
    mov x3, #COMP_TRAITS_OFF
    add x3, x19, x3
    mov x4, #TRAIT_SIZE
    mul x4, x22, x4
    add x23, x3, x4             // TraitDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x23, #TRAIT_HASH_OFF]
    str x5, [x23, #TRAIT_PTR_OFF]
    str w6, [x23, #TRAIT_LEN_OFF]
    str wzr, [x23, #TRAIT_NMETHODS_OFF]
    str wzr, [x23, #TRAIT_DYN_SID_OFF]
    str wzr, [x23, #TRAIT_HAS_MUT_OFF]
    str wzr, [x23, #TRAIT_NTPARAMS_OFF]
    str wzr, [x23, #TRAIT_NASSOC_OFF]
    str xzr, [x23, #TRAIT_TPARAM_TOK_OFF]
    str wzr, [x23, #TRAIT_NSUPERS_OFF]

    bl .Ladvance                // consume trait name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lptr_chk_supers
    ldr x9, [x19, #COMP_POS]
    str x9, [x23, #TRAIT_TPARAM_TOK_OFF]
    mov x0, sp
    bl .Lparse_tparam_list
    cmp w0, #0
    b.le .Lptr_limit
    str w0, [x23, #TRAIT_NTPARAMS_OFF]
.Lptr_chk_supers:
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lptr_expect_lbrace
.Lptr_super_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    bl .Lcur_tok
    bl .Lfind_trait
    cmp x0, #0
    b.lt .Lptr_limit
    ldr w9, [x23, #TRAIT_NSUPERS_OFF]
    cmp w9, #MAX_TRAIT_SUPERS
    b.hs .Lptr_limit
    add x10, x23, #TRAIT_SUPERS_OFF
    str w0, [x10, x9, lsl #2]
    add w9, w9, #1
    str w9, [x23, #TRAIT_NSUPERS_OFF]
    bl .Ladvance                // consume supertrait name
    mov w0, #TOK_PLUS
    bl .Lmatch
    cbnz w0, .Lptr_super_loop
.Lptr_expect_lbrace:
    mov w0, #TOK_LBRACE
    bl .Lexpect
    cbnz w0, .Lptr_limit

.Lptr_meth_loop:
    mov w0, #TOK_SEMI
    bl .Lmatch
    cbnz w0, .Lptr_meth_loop
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lptr_end
    cbz w0, .Lptr_limit
    cmp w0, #TOK_KW_TYPE
    b.ne 0f
    bl .Ladvance                // consume 'type'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    bl .Lcur_tok
    ldr w25, [x23, #TRAIT_NASSOC_OFF]
    cmp w25, #MAX_TRAIT_ASSOC
    b.hs .Lptr_limit
    add w9, w25, #1
    str w9, [x23, #TRAIT_NASSOC_OFF]
    add x26, x23, #TRAIT_ASSOC_OFF
    mov x9, #TASSOC_SIZE
    mul x9, x25, x9
    add x26, x26, x9
    ldr x4, [x0, #TOK_VAL_OFF]
    ldr x5, [x0, #TOK_PTR_OFF]
    ldr w6, [x0, #TOK_LEN_OFF]
    str x4, [x26, #TASSOC_HASH_OFF]
    str x5, [x26, #TASSOC_PTR_OFF]
    str w6, [x26, #TASSOC_LEN_OFF]
    bl .Ladvance                // consume assoc type name
    b .Lptr_meth_loop
0:
    cmp w0, #TOK_KW_FN
    b.ne .Lptr_limit
    bl .Ladvance                // consume 'fn'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #0]            // name_tok_pos for default method
    bl .Lcur_tok
    mov x24, x0                 // method name tok
    ldr w25, [x23, #TRAIT_NMETHODS_OFF]
    cmp w25, #MAX_TRAIT_METHODS
    b.hs .Lptr_limit
    add w9, w25, #1
    str w9, [x23, #TRAIT_NMETHODS_OFF]
    add x26, x23, #TRAIT_METHODS_OFF
    mov x9, #TMETH_SIZE
    mul x9, x25, x9
    add x26, x26, x9            // TraitMethod*
    ldr x4, [x24, #TOK_VAL_OFF]
    ldr x5, [x24, #TOK_PTR_OFF]
    ldr w6, [x24, #TOK_LEN_OFF]
    str x4, [x26, #TMETH_HASH_OFF]
    str x5, [x26, #TMETH_PTR_OFF]
    str w6, [x26, #TMETH_LEN_OFF]
    str xzr, [x26, #TMETH_DEFAULT_TOK_OFF]

    bl .Ladvance                // consume method name
    ldr x9, [x19, #COMP_POS]
    str x9, [x26, #TMETH_SIG_TOK_OFF]
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lptr_limit

    // Expect `mut? self`
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    strh w0, [x26, #TMETH_MUT_SELF_OFF]
    cbz w0, 1f
    mov w9, #1
    str w9, [x23, #TRAIT_HAS_MUT_OFF]
1:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    bl .Lcur_tok
    adrp x1, .Ls_trait_self@PAGE
    add x1, x1, .Ls_trait_self@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lptr_limit
    bl .Ladvance                // consume 'self'
    mov w27, #1                 // argc

.Lptr_param_loop:
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lptr_params_done
    cmp w27, #8
    b.hs .Lptr_limit
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lptr_limit
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lexpect
    cbnz w0, .Lptr_limit
    bl .Lskip_type_annot
    add w27, w27, #1
    b .Lptr_param_loop

.Lptr_params_done:
    strh w27, [x26, #TMETH_NPARAMS_OFF]
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lptr_limit
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 2f
    bl .Ladvance
    bl .Lskip_type_annot
2:
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne .Lptr_meth_loop
    ldr x9, [sp, #0]
    str x9, [x26, #TMETH_DEFAULT_TOK_OFF]
    bl .Lskip_brace_block
    b .Lptr_meth_loop

.Lptr_end:
    bl .Ladvance                // consume '}'
    // Allocate hidden StructDef for `dyn Trait`
    ldr x24, [x19, #COMP_NSTRUCTS]
    cmp x24, #MAX_STRUCTS
    b.hs .Lptr_limit
    add x25, x19, #COMP_STRUCTS_OFF
    lsl x9, x24, #11
    add x25, x25, x9
    str xzr, [x25, #SDEF_HASH_OFF]
    str xzr, [x25, #SDEF_PTR_OFF]
    str wzr, [x25, #SDEF_LEN_OFF]
    str wzr, [x25, #SDEF_NFIELDS_OFF]
    str wzr, [x25, #SDEF_GEN_ID_OFF]
    str wzr, [x25, #SDEF_IS_ENUM_OFF]
    str wzr, [x25, #SDEF_VPAY_MASK_OFF]
    str wzr, [x25, #SDEF_IS_TUPLE_OFF]
    str wzr, [x25, #SDEF_IS_RECORD_OFF]
    str wzr, [x25, #SDEF_IS_MUTEX_OFF]
    str wzr, [x25, #SDEF_METHOD_HEAD_OFF]
    add w9, w22, #1             // trait_id + 1
    str w9, [x25, #SDEF_IS_DYN_OFF]
    str wzr, [x25, #SDEF_IS_DELEGATE_OFF]
    ldr w9, [x23, #TRAIT_HAS_MUT_OFF]
    eor w9, w9, #1              // is_const = 1 if no mut self method
    str w9, [x25, #SDEF_IS_CONST_OFF]
    str w24, [x23, #TRAIT_DYN_SID_OFF]
    add x9, x24, #1
    str x9, [x19, #COMP_NSTRUCTS]
    add x22, x22, #1
    str x22, [x19, #COMP_NTRAITS]
    add sp, sp, #64
    b .Lps_next

.Lptr_limit:
    add sp, sp, #64
    b .Lps_limit

// Register (w0 = trait_id, w1 = target_tag, x2 = targs_lo, x3 = targs_hi) in COMP_TIMPLS_OFF.
// Returns x0 = TraitImpl* on success, or 0 on capacity/duplicate.
.Ladd_trait_impl:
    ldr x4, [x19, #COMP_NTIMPLS]
    mov x5, #COMP_TIMPLS_OFF
    add x5, x19, x5
    mov x6, #0
1:
    cmp x6, x4
    b.hs 2f
    lsl x7, x6, #6
    add x8, x5, x7
    ldr w9, [x8, #TIMPL_TRAIT_ID_OFF]
    ldr w10, [x8, #TIMPL_TAG_OFF]
    cmp w9, w0
    ccmp w10, w1, #0, eq
    b.ne 11f
    ldr x11, [x8, #TIMPL_TARGS_LO_OFF]
    ldr x12, [x8, #TIMPL_TARGS_HI_OFF]
    cmp x11, x2
    ccmp x12, x3, #0, eq
    b.ne 11f
    mov x0, #0                  // duplicate impl Trait for Type
    ret
11:
    add x6, x6, #1
    b 1b
2:
    cmp x4, #MAX_TRAIT_IMPLS
    b.hs 3f
    lsl x7, x4, #6
    add x8, x5, x7
    str w0, [x8, #TIMPL_TRAIT_ID_OFF]
    str w1, [x8, #TIMPL_TAG_OFF]
    str wzr, [x8, #TIMPL_VT_SPEC_OFF]
    str wzr, [x8, #TIMPL_ASSOC_MASK_OFF]
    str x2, [x8, #TIMPL_TARGS_LO_OFF]
    str x3, [x8, #TIMPL_TARGS_HI_OFF]
    str xzr, [x8, #TIMPL_ASSOC_TYS_OFF]
    str xzr, [x8, #(TIMPL_ASSOC_TYS_OFF + 8)]
    add x4, x4, #1
    str x4, [x19, #COMP_NTIMPLS]
    mov x0, x8
    ret
3:
    mov x0, #0
    ret

// Parse `type AssocName = ConcreteType` inside `impl Trait for Type`.
// Inputs: w0 = trait_id, x1 = timpl_ptr. Returns w0 = 0 ok, -1 err.
.Lparse_impl_assoc_type:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // trait_id
    mov x21, x1                 // timpl_ptr
    bl .Ladvance                // consume 'type'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 8f
    bl .Lcur_tok
    mov x22, x0                 // assoc name tok
    bl .Ladvance
    mov w0, #TOK_EQ
    bl .Lexpect
    cbnz w0, 8f
    bl .Lparse_type
    mov w23, w0                 // concrete ty

    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x20, x3
    add x2, x2, x3              // TraitDef*
    ldr w3, [x2, #TRAIT_NASSOC_OFF]
    add x4, x2, #TRAIT_ASSOC_OFF
    mov w5, #0
1:
    cmp w5, w3
    b.hs 8f
    mov x6, #TASSOC_SIZE
    mul x6, x5, x6
    add x6, x4, x6
    stp x2, x3, [sp, #-16]!
    stp x4, x5, [sp, #-16]!
    mov x0, x22
    ldr x1, [x6, #TASSOC_PTR_OFF]
    ldr w2, [x6, #TASSOC_LEN_OFF]
    bl .Ltok_eq
    ldp x4, x5, [sp], #16
    ldp x2, x3, [sp], #16
    cbnz w0, 2f
    add w5, w5, #1
    b 1b
2:
    add x6, x21, #TIMPL_ASSOC_TYS_OFF
    str w23, [x6, x5, lsl #2]
    ldr w7, [x21, #TIMPL_ASSOC_MASK_OFF]
    mov w8, #1
    lsl w8, w8, w5
    orr w7, w7, w8
    str w7, [x21, #TIMPL_ASSOC_MASK_OFF]
    mov w0, #0
    b 9f
8:
    mov w0, #-1
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Resolve `T::Item` where w0 = concrete_ty (bound to T), x1 = assoc ident token.
// Output: w0 = concrete assoc TY_* or -1.
.Lresolve_assoc_type:
    bic w9, w0, #TY_CONST
    tbnz w9, #15, .Lrat_err
    tbnz w9, #14, .Lrat_err
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lrat_err
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    sub w20, w9, #TY_STRUCT_BASE // sid
    mov x21, x1                  // assoc name tok
    add w22, w20, #1             // concrete tag
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x20, #11
    add x3, x3, x4
    ldr w23, [x3, #SDEF_GEN_ID_OFF]
    cbz w23, 1f
    sub w23, w23, #1
    mov w9, #0x80000000
    orr w23, w23, w9             // generic template tag
1:
    ldr x24, [x19, #COMP_NTIMPLS]
    mov x25, #0
2:
    cmp x25, x24
    b.hs .Lrat_fail
    mov x8, #COMP_TIMPLS_OFF
    add x8, x19, x8
    lsl x9, x25, #6
    add x8, x8, x9               // TraitImpl*
    ldr w10, [x8, #TIMPL_TAG_OFF]
    cmp w10, w22
    b.eq 3f
    cbz w23, 21f
    cmp w10, w23
    b.ne 21f
3:
    ldr w11, [x8, #TIMPL_TRAIT_ID_OFF]
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x11, x3
    add x2, x2, x3               // TraitDef*
    ldr w3, [x2, #TRAIT_NASSOC_OFF]
    cbz w3, 21f
    add x4, x2, #TRAIT_ASSOC_OFF
    mov w5, #0
4:
    cmp w5, w3
    b.hs 21f
    mov x6, #TASSOC_SIZE
    mul x6, x5, x6
    add x6, x4, x6
    stp x3, x4, [sp, #-16]!
    stp x5, x8, [sp, #-16]!
    mov x0, x21
    ldr x1, [x6, #TASSOC_PTR_OFF]
    ldr w2, [x6, #TASSOC_LEN_OFF]
    bl .Ltok_eq
    ldp x5, x8, [sp], #16
    ldp x3, x4, [sp], #16
    cbnz w0, 5f
    add w5, w5, #1
    b 4b
5:
    ldr w9, [x8, #TIMPL_ASSOC_MASK_OFF]
    lsr w9, w9, w5
    tbz w9, #0, 21f
    add x6, x8, #TIMPL_ASSOC_TYS_OFF
    ldr w0, [x6, x5, lsl #2]
    b .Lrat_done
21:
    add x25, x25, #1
    b 2b
.Lrat_fail:
    mov w0, #-1
.Lrat_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lrat_err:
    mov w0, #-1
    ret

// Check if concrete_ty w0 implements trait_id w1 with trait args x2=targs_lo, x3=targs_hi.
// Returns w0 = 1 or 0.
.Lcheck_type_impls_trait:
    bic w9, w0, #TY_CONST
    tbnz w9, #15, .Lctit_no
    tbnz w9, #14, .Lctit_no
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lctit_no
    sub w4, w9, #TY_STRUCT_BASE // sid
    ldr x10, [x19, #COMP_NSTRUCTS]
    cmp x4, x10
    b.hs .Lctit_no
    add x5, x19, #COMP_STRUCTS_OFF
    lsl x6, x4, #11
    add x5, x5, x6              // StructDef*
    // If dyn Trait itself, check SDEF_IS_DYN_OFF == trait_id + 1 (when targs == 0)
    ldr w6, [x5, #SDEF_IS_DYN_OFF]
    cbz w6, 1f
    sub w6, w6, #1
    cmp w6, w1
    ccmp x2, #0, #0, eq
    ccmp x3, #0, #0, eq
    cset w0, eq
    ret
1:
    ldr w6, [x5, #SDEF_GEN_ID_OFF]
    add w5, w4, #1              // concrete tag = sid + 1
    cbz w6, 2f
    sub w6, w6, #1
    mov w7, #0x80000000
    orr w6, w6, w7              // generic template tag
2:
    ldr x7, [x19, #COMP_NTIMPLS]
    mov x8, #COMP_TIMPLS_OFF
    add x8, x19, x8
    mov x9, #0
3:
    cmp x9, x7
    b.hs .Lctit_no
    lsl x10, x9, #6
    add x11, x8, x10
    ldr w12, [x11, #TIMPL_TRAIT_ID_OFF]
    cmp w12, w1
    b.ne 4f
    ldr w13, [x11, #TIMPL_TAG_OFF]
    cmp w13, w5
    b.eq 31f
    cbz w6, 4f
    cmp w13, w6
    b.ne 4f
31:
    ldr x14, [x11, #TIMPL_TARGS_LO_OFF]
    ldr x15, [x11, #TIMPL_TARGS_HI_OFF]
    cmp x14, x2
    ccmp x15, x3, #0, eq
    b.eq .Lctit_yes
4:
    add x9, x9, #1
    b 3b
.Lctit_yes:
    mov w0, #1
    ret
.Lctit_no:
    mov w0, #0
    ret

// Verify associated types + every method declared in trait_id w0 on recv_tag w1,
// x2 = timpl_ptr, w3 = impl_tok, w4 = n_impl_tparams.
// Injects default methods when missing on owner. Returns w0 = 0 ok, -1 missing/mismatch.
.Lverify_trait_impl:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str w3, [sp, #80]           // impl_tok
    str w4, [sp, #84]           // n_impl_tparams

    mov w20, w0                 // trait_id
    mov w21, w1                 // target_tag
    mov x27, x2                 // timpl_ptr
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x20, x3
    add x22, x2, x3             // TraitDef*

    // Verify all associated types bound
    ldr w9, [x22, #TRAIT_NASSOC_OFF]
    mov w10, #1
    lsl w10, w10, w9
    sub w10, w10, #1
    ldr w11, [x27, #TIMPL_ASSOC_MASK_OFF]
    cmp w11, w10
    b.ne .Lvti_fail

    ldr w23, [x22, #TRAIT_NMETHODS_OFF]
    mov w24, #0                 // m

    // Get owner_head_ptr (store at [sp, #88]) & method_head
    tbnz w21, #31, 1f
    sub w9, w21, #1
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x2, x2, x3
    add x2, x2, #SDEF_METHOD_HEAD_OFF
    str x2, [sp, #88]
    ldr w25, [x2]
    b 2f
1:
    mov w9, #0x7FFFFFFF
    and w9, w21, w9
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x9, #8
    add x2, x2, x3
    add x2, x2, #GSDEF_METHOD_HEAD_OFF
    str x2, [sp, #88]
    ldr w25, [x2]
2:
.Lvti_meth_loop:
    cmp w24, w23
    b.hs .Lvti_ok
    add x26, x22, #TRAIT_METHODS_OFF
    mov x9, #TMETH_SIZE
    mul x9, x24, x9
    add x26, x26, x9            // TraitMethod*
    ldr x0, [x26, #TMETH_HASH_OFF]
    ldr x1, [x26, #TMETH_PTR_OFF]
    ldr w2, [x26, #TMETH_LEN_OFF]

    mov w27, w25                // walk owner's method list
3:
    cbz w27, .Lvti_try_default
    sub w9, w27, #1             // fn_idx
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x9, #6
    add x3, x3, x4              // FnDef*
    ldr x5, [x3, #FNDEF_HASH_OFF]
    cmp x5, x0
    b.ne 4f
    ldr w6, [x3, #FNDEF_LEN_OFF]
    cmp w6, w2
    b.ne 4f
    stp x0, x1, [sp, #-16]!
    stp x2, x3, [sp, #-16]!
    mov x0, x1
    ldr x1, [x3, #FNDEF_PTR_OFF]
    uxtw x2, w2
    bl _memcmp
    mov w7, w0
    ldp x2, x3, [sp], #16
    ldp x0, x1, [sp], #16
    cbz w7, .Lvti_found_meth
4:
    ldr w27, [x3, #FNDEF_IMPL_NEXT_OFF]
    b 3b

.Lvti_try_default:
    ldr x9, [x26, #TMETH_DEFAULT_TOK_OFF]
    cbz x9, .Lvti_fail
    ldr x2, [x19, #COMP_NFNS]
    cmp x2, #MAX_FNS
    b.hs .Lvti_fail
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x2, #6
    add x3, x3, x4              // new FnDef*
    ldr x4, [x26, #TMETH_HASH_OFF]
    ldr x5, [x26, #TMETH_PTR_OFF]
    ldr w6, [x26, #TMETH_LEN_OFF]
    str x4, [x3, #FNDEF_HASH_OFF]
    str x5, [x3, #FNDEF_PTR_OFF]
    str w6, [x3, #FNDEF_LEN_OFF]
    str wzr, [x3, #FNDEF_ASYNC_OFF]
    str x9, [x3, #FNDEF_TOK_OFF]
    str wzr, [x3, #FNDEF_NPARAMS_OFF]
    str wzr, [x3, #FNDEF_HEAD_OFF]
    ldr w9, [sp, #84]           // n_impl_tparams
    str w9, [x3, #FNDEF_NTPARAMS_OFF]
    str w21, [x3, #FNDEF_RECV_SID_OFF]
    str xzr, [x3, #FNDEF_TPARAM_TOK_OFF]
    ldr w9, [sp, #80]           // impl_tok
    str w9, [x3, #FNDEF_IMPL_TOK_OFF]
    ldr x4, [sp, #88]           // owner_head_ptr
    ldr w5, [x4]
    str w5, [x3, #FNDEF_IMPL_NEXT_OFF]
    add x2, x2, #1
    str x2, [x19, #COMP_NFNS]
    str w2, [x4]
    mov w25, w2                 // update local head
    add w24, w24, #1
    b .Lvti_meth_loop

.Lvti_found_meth:
    // Check param count in FnDef matches TMETH_NPARAMS_OFF
    sub w0, w27, #1             // fn_idx
    bl .Lcount_fn_sig_params    // returns w0 = param count
    ldrh w1, [x26, #TMETH_NPARAMS_OFF]
    cmp w0, w1
    b.ne .Lvti_fail
    add w24, w24, #1
    b .Lvti_meth_loop

.Lvti_ok:
    // Verify all declared supertraits are already implemented on target_tag w21
    ldr w23, [x22, #TRAIT_NSUPERS_OFF]
    mov w24, #0
.Lvti_sup_loop:
    cmp w24, w23
    b.hs .Lvti_pass
    add x2, x22, #TRAIT_SUPERS_OFF
    ldr w1, [x2, x24, lsl #2]
    mov w0, w21
    bl .Lcheck_tag_impls_trait
    cbz w0, .Lvti_fail
    add w24, w24, #1
    b .Lvti_sup_loop
.Lvti_pass:
    mov w0, #0
    b .Lvti_done
.Lvti_fail:
    mov w0, #-1
.Lvti_done:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// Check if target_tag w0 (sid+1 or 0x80000000|gid) implements trait_id w1.
// Returns w0 = 1 or 0.
.Lcheck_tag_impls_trait:
    mov w2, #0                  // optional generic template tag
    tbnz w0, #31, 1f
    sub w3, w0, #1              // sid
    add x4, x19, #COMP_STRUCTS_OFF
    lsl x5, x3, #11
    add x4, x4, x5
    ldr w3, [x4, #SDEF_GEN_ID_OFF]
    cbz w3, 1f
    sub w3, w3, #1
    mov w4, #0x80000000
    orr w2, w3, w4
1:
    ldr x3, [x19, #COMP_NTIMPLS]
    mov x4, #COMP_TIMPLS_OFF
    add x4, x19, x4
    mov x5, #0
2:
    cmp x5, x3
    b.hs 4f
    lsl x6, x5, #6
    add x7, x4, x6
    ldr w8, [x7, #TIMPL_TRAIT_ID_OFF]
    cmp w8, w1
    b.ne 3f
    ldr w9, [x7, #TIMPL_TAG_OFF]
    cmp w9, w0
    b.eq 5f
    cbz w2, 3f
    cmp w9, w2
    b.eq 5f
3:
    add x5, x5, #1
    b 2b
4:
    mov w0, #0
    ret
5:
    mov w0, #1
    ret

// Count parameter count of FnDef index w0 from its token stream.
.Lcount_fn_sig_params:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    ldr x20, [x19, #COMP_POS]
    ldr x21, [x19, #COMP_PENDING_GT]
    str xzr, [x19, #COMP_PENDING_GT]
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x0, #6
    add x2, x2, x3
    ldr x4, [x2, #FNDEF_TOK_OFF]
    add x4, x4, #1
    str x4, [x19, #COMP_POS]
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 1f
    bl .Lskip_angle_block
1:
    mov w22, #0
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 9f
2:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 9f
    cbz w0, 9f
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 9f
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 3f
    bl .Lskip_type_annot
3:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 2b
9:
    str x20, [x19, #COMP_POS]
    str x21, [x19, #COMP_PENDING_GT]
    mov w0, w22
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Skip optional `: Trait1 [+ Trait2 ...]` after a type param ident at COMP_POS.
// Returns w0 = 0 on ok, -1 on syntax error.
.Lskip_tparam_bound:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 9f
1:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 8f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 2f
    bl .Lskip_angle_block
2:
    mov w0, #TOK_PLUS
    bl .Lmatch
    cbnz w0, 1b
9:
    mov w0, #0
    ldp x29, x30, [sp], #16
    ret
8:
    mov w0, #-1
    ldp x29, x30, [sp], #16
    ret

// Verify trait bounds on `<T [: Bound (+ Bound)*] ...>` at tparam_tok x0 against targs_lo x1, targs_hi x2.
// Output: w0 = 0 ok, -1 if a bound fails (does NOT emit RUSH_REJECT itself; caller rejects).
.Lcheck_tparam_bounds:
    cbz x0, .Lctb_ret_ok        // no tparams
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]

    ldr x20, [x19, #COMP_POS]
    ldr x21, [x19, #COMP_PENDING_GT]
    str xzr, [x19, #COMP_PENDING_GT]
    mov x22, x1                 // targs_lo
    mov x23, x2                 // targs_hi
    str x0, [x19, #COMP_POS]
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne .Lctb_ok
    bl .Ladvance                // consume '<'
    mov w24, #0                 // param index
.Lctb_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lctb_ok
    bl .Ladvance                // consume T
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lctb_next_param
    // Extract actual_ty for param w24
    and w9, w24, #3
    lsl w9, w9, #4
    cmp w24, #4
    csel x10, x22, x23, lo
    lsr x10, x10, x9
    and w25, w10, #0xFFFF       // concrete_ty
.Lctb_bound_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lctb_fail
    bl .Lcur_tok
    bl .Lfind_trait
    cmp x0, #0
    b.lt .Lctb_fail
    mov w26, w0                 // trait_id
    bl .Ladvance                // consume trait name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 1f
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.le .Lctb_fail
    mov x3, x2
    mov x2, x1
    mov w9, w0
    b 2f
1:
    mov x2, #0
    mov x3, #0
    mov w9, #0
2:
    mov x4, #COMP_TRAITS_OFF
    add x4, x19, x4
    mov x5, #TRAIT_SIZE
    mul x5, x26, x5
    add x4, x4, x5
    ldr w10, [x4, #TRAIT_NTPARAMS_OFF]
    cmp w9, w10
    b.ne .Lctb_fail
    mov w1, w26                 // trait_id
    mov w0, w25                 // concrete_ty
    bl .Lcheck_type_impls_trait
    cbz w0, .Lctb_fail
    mov w0, #TOK_PLUS
    bl .Lmatch
    cbnz w0, .Lctb_bound_loop
.Lctb_next_param:
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lctb_loop
.Lctb_ok:
    mov w0, #0
    b .Lctb_done
.Lctb_fail:
    mov w0, #-1
.Lctb_done:
    str x20, [x19, #COMP_POS]
    str x21, [x19, #COMP_PENDING_GT]
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Lctb_ret_ok:
    mov w0, #0
    ret

// Emit or lookup vtable jump table Spec for (w0 = trait_id, w1 = concrete_sid).
// Output: x0 = vt_spec_idx or -1 on error.
.Lget_or_emit_vtable:
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
    // [sp, 96..159] = method_spec[0..14] (u32[16])

    mov w20, w0                 // trait_id
    mov w21, w1                 // concrete_sid
    add w22, w21, #1            // concrete tag = sid + 1

    // 1. Check existing TIMPL entry with tag == w22 and trait == w20
    ldr x23, [x19, #COMP_NTIMPLS]
    mov x24, #COMP_TIMPLS_OFF
    add x24, x19, x24
    mov x25, #-1                // existing_entry_ptr or -1
    mov x9, #0
1:
    cmp x9, x23
    b.hs 2f
    lsl x10, x9, #6
    add x11, x24, x10
    ldr w12, [x11, #TIMPL_TRAIT_ID_OFF]
    ldr w13, [x11, #TIMPL_TAG_OFF]
    cmp w12, w20
    ccmp w13, w22, #0, eq
    b.ne 11f
    ldr x14, [x11, #TIMPL_TARGS_LO_OFF]
    ldr x15, [x11, #TIMPL_TARGS_HI_OFF]
    cmp x14, #0
    ccmp x15, #0, #0, eq
    b.ne 11f
    ldr w14, [x11, #TIMPL_VT_SPEC_OFF]
    cbz w14, 10f
    sub w0, w14, #1
    b .Lgvt_done
10:
    mov x25, x11
    b 2f
11:
    add x9, x9, #1
    b 1b

2:
    // Verify concrete_sid implements trait_id
    add w0, w21, #TY_STRUCT_BASE
    mov w1, w20
    mov x2, #0
    mov x3, #0
    bl .Lcheck_type_impls_trait
    cbz w0, .Lgvt_err

    // Compile each method m = 0 .. nmethods-1
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x20, x3
    add x23, x2, x3             // TraitDef*
    ldr w24, [x23, #TRAIT_NMETHODS_OFF]
    mov w26, #0                 // m

.Lgvt_compile_loop:
    cmp w26, w24
    b.hs .Lgvt_emit_table
    add x27, x23, #TRAIT_METHODS_OFF
    mov x9, #TMETH_SIZE
    mul x9, x26, x9
    add x27, x27, x9            // TraitMethod*
    add w0, w21, #TY_STRUCT_BASE
    ldr x1, [x27, #TMETH_PTR_OFF]
    ldr w2, [x27, #TMETH_LEN_OFF]
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lgvt_err
    // x0 = fn_idx, x1 = targs_lo, x2 = targs_hi, w3 = has_targs
    stp x0, x1, [sp, #160]
    stp x2, x3, [sp, #176]

    // Parse param types from TMETH_SIG_TOK_OFF to build mask_lo / mask_hi
    ldr x9, [x19, #COMP_POS]
    ldr x10, [x19, #COMP_PENDING_GT]
    sub sp, sp, #32
    str x9, [sp, #0]
    str x10, [sp, #8]
    str xzr, [x19, #COMP_PENDING_GT]
    ldr x9, [x27, #TMETH_SIG_TOK_OFF]
    add x9, x9, #1
    str x9, [x19, #COMP_POS]
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Ladvance                // skip 'self'
    add w9, w21, #TY_STRUCT_BASE
    ldrh w10, [x27, #TMETH_MUT_SELF_OFF]
    cbnz w10, 3f
    mov w0, w9
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w9, w0
3:
    uxtw x28, w9                // mask_lo (arg0)
    str xzr, [sp, #16]          // mask_hi
    mov w27, #1                 // param index
4:
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, 5f
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Ladvance                // param name
    mov w0, #TOK_COLON
    bl .Ladvance                // ':'
    bl .Lparse_type
    lsl w10, w27, #4
    and w10, w10, #48
    uxtw x11, w0
    lsl x11, x11, x10
    cmp w27, #4
    b.hs 41f
    orr x28, x28, x11
    b 42f
41:
    ldr x12, [sp, #16]
    orr x12, x12, x11
    str x12, [sp, #16]
42:
    add w27, w27, #1
    b 4b
5:
    ldr x9, [sp, #0]
    ldr x10, [sp, #8]
    str x9, [x19, #COMP_POS]
    str x10, [x19, #COMP_PENDING_GT]
    ldr x2, [sp, #16]           // mask_hi
    add sp, sp, #32

    ldp x0, x3, [sp, #160]      // x0 = fn_idx, x3 = targs_lo
    ldp x4, x5, [sp, #176]      // x4 = targs_hi, w5 = has_targs
    mov x1, x28                 // mask_lo
    cbz w5, 6f
    bl .Lget_or_compile_spec_gen
    b 7f
6:
    bl .Lget_or_compile_spec
7:
    add x9, sp, #96
    str w0, [x9, x26, lsl #2]   // method_spec[m]
    add w26, w26, #1
    b .Lgvt_compile_loop

.Lgvt_emit_table:
    ldr x26, [x19, #COMP_NSPECS]
    mov x9, #8192
    cmp x26, x9
    b.hs .Lgvt_err
    add x9, x26, #1
    str x9, [x19, #COMP_NSPECS]

    ldr x27, [x19, #COMP_IS_FN]
    bl .Lbegin_embedded
    str x0, [sp, #88]
    mov x9, #1
    str x9, [x19, #COMP_IS_FN]
    ldr x28, [x19, #COMP_FN_LEN] // start_word

    mov x9, #COMP_SPECS_OFF
    add x9, x19, x9
    lsl x10, x26, #5
    add x9, x9, x10             // Spec*
    mov w10, #-1
    str w10, [x9, #FNSPEC_FN_OFF]
    str wzr, [x9, #FNSPEC_NEXT_OFF]
    str x28, [x9, #FNSPEC_CODE_OFF]
    str xzr, [x9, #FNSPEC_RET_TY_OFF]

    // Ensure at least 1 word if trait has 0 methods
    cbnz w24, 8f
    movz w0, #0xD65F, lsl #16
    movk w0, #0x03C0            // ret
    bl .Lemit
    b 82f
8:
    mov w9, #0                  // m
81:
    cmp w9, w24
    b.hs 82f
    stp x9, xzr, [sp, #-16]!
    bl .Lcur_word
    ldr x9, [sp, #0]
    add x10, sp, #112           // +16 because of temp push above sp+96
    ldr w1, [x10, x9, lsl #2]
    mov w2, #RELOC_B
    bl .Ladd_reloc
    movz w0, #0x1400, lsl #16   // b 0
    bl .Lemit
    ldp x9, xzr, [sp], #16
    add w9, w9, #1
    b 81b
82:
    ldr x9, [x19, #COMP_FN_LEN]
    ldr x10, [x19, #COMP_FN_HIGH]
    cmp x9, x10
    csel x10, x9, x10, hi
    str x10, [x19, #COMP_FN_HIGH]
    mov x11, #COMP_SPECS_OFF
    add x11, x19, x11
    lsl x12, x26, #5
    add x11, x11, x12
    str x9, [x11, #FNSPEC_END_OFF]
    ldr x0, [sp, #88]
    bl .Lend_embedded
    str x27, [x19, #COMP_IS_FN]

    // Record vt_spec_idx+1 on TIMPL entry
    add w14, w26, #1
    cmp x25, #-1
    b.eq 9f
    str w14, [x25, #TIMPL_VT_SPEC_OFF]
    mov x0, x26
    b .Lgvt_done
9:
    ldr x2, [x19, #COMP_NTIMPLS]
    cmp x2, #MAX_TRAIT_IMPLS
    b.hs .Lgvt_err
    mov x3, #COMP_TIMPLS_OFF
    add x3, x19, x3
    lsl x4, x2, #6
    add x3, x3, x4
    str w20, [x3, #TIMPL_TRAIT_ID_OFF]
    str w22, [x3, #TIMPL_TAG_OFF]
    str w14, [x3, #TIMPL_VT_SPEC_OFF]
    str wzr, [x3, #TIMPL_ASSOC_MASK_OFF]
    str xzr, [x3, #TIMPL_TARGS_LO_OFF]
    str xzr, [x3, #TIMPL_TARGS_HI_OFF]
    str xzr, [x3, #TIMPL_ASSOC_TYS_OFF]
    str xzr, [x3, #(TIMPL_ASSOC_TYS_OFF + 8)]
    add x2, x2, #1
    str x2, [x19, #COMP_NTIMPLS]
    mov x0, x26
    b .Lgvt_done

.Lgvt_err:
    mov x0, #-1
.Lgvt_done:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #192
    ret

// Try to coerce live value in x0 from src_ty (w0) to dyn dst_ty (w1).
// Output: w0 = resulting ty (dst_ty preserving TY_CONST from src_ty), w1 = 1 if coerced else 0.
.Ltry_coerce_to_dyn:
    bic w9, w1, #TY_CONST
    tbnz w9, #15, .Ltcd_no
    tbnz w9, #14, .Ltcd_no
    cmp w9, #TY_STRUCT_BASE
    b.lo .Ltcd_no
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Ltcd_no
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DYN_OFF]
    cbnz w14, 1f
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbnz w14, .Ltry_coerce_to_delegate
    b .Ltcd_no
1:
    sub w14, w14, #1            // trait_id

    bic w15, w0, #TY_CONST
    cmp w15, w9
    b.eq .Ltcd_no               // already same dyn Trait type
    tbnz w15, #15, .Ltcd_no
    tbnz w15, #14, .Ltcd_no
    cmp w15, #TY_STRUCT_BASE
    b.lo .Ltcd_no

    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // src_ty
    mov w21, w1                 // dst_ty
    mov w22, w14                // trait_id
    sub w23, w15, #TY_STRUCT_BASE // concrete_sid

    mov w0, w22
    mov w1, w23
    bl .Lget_or_emit_vtable     // x0 = vt_spec_idx or -1
    cmp x0, #0
    b.lt .Ltcd_fail
    mov x23, x0                 // vt_spec_idx

    // Push concrete struct ptr x0, alloc 16B fat obj, pop x2 -> [x0,#0], adr x1, vt -> [x0,#8]
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    bl .Lemit
    mov w0, #0
    mov x1, #16
    bl .Lemit_mov64
    adrp x0, _rush_jit_struct_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_struct_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2            // ldr x2, [sp], #16
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0002            // str x2, [x0, #0]
    bl .Lemit
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001            // adr x1, 0
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0401            // str x1, [x0, #8]
    bl .Lemit

    and w9, w20, #TY_CONST
    orr w0, w21, w9
    mov w1, #1
    b .Ltcd_done
.Ltcd_fail:
    mov w0, w20
    mov w1, #0
.Ltcd_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltcd_no:
    mov w1, #0
    ret

// Parse `dyn Trait(expr)` primary expression. Entered from .Lparse_primary after TOK_KW_DYN matched.
.Lp_dyn_expr:
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Ldyn_undef
    bl .Lcur_tok
    bl .Lfind_trait
    cmp x0, #0
    b.lt .Ldyn_undef
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x0, x3
    add x2, x2, x3
    ldr w21, [x2, #TRAIT_DYN_SID_OFF]
    add w21, w21, #TY_STRUCT_BASE // dyn_ty
    bl .Ladvance                // consume trait name
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Ldyn_undef
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, w21
    b.eq 1f
    mov w1, w21
    bl .Ltry_coerce_to_dyn
    cbz w1, .Ldyn_undef
    b 2f
1:
    mov w21, w0
2:
    mov w22, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Ldyn_undef
    mov w0, w22
    mov w1, #0
    b .Lp_done
.Ldyn_undef:
    b .Lp_undef

// Return resolved parameter type for call argument if known (non-generic fn OR explicit/method targs).
// Inputs: w0 = fn_idx, w1 = param_idx, x2 = has_explicit_targs, x3 = targs_lo, x4 = targs_hi
// Output: w0 = param_ty or -1 if unresolved/polymorphic/OOB.
.Lget_fn_param_ty:
    add x5, x19, #COMP_FNS_OFF
    lsl x6, x0, #6
    add x5, x5, x6
    ldr w6, [x5, #FNDEF_NTPARAMS_OFF]
    cbz w6, 1f
    cbnz x2, 1f
    mov w0, #-1
    ret
1:
    stp x29, x30, [sp, #-368]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    // [sp, 64..319] = TypeEnv[8], [sp, 320..367] = saved state
    ldr x20, [x19, #COMP_POS]
    ldr x21, [x19, #COMP_PENDING_GT]
    ldr x22, [x19, #COMP_TENV_PTR]
    ldr x23, [x19, #COMP_TENV_N]
    str x20, [sp, #320]
    str x21, [sp, #328]
    str x22, [sp, #336]
    str x23, [sp, #344]
    str xzr, [x19, #COMP_PENDING_GT]

    mov w24, w1                 // target param_idx
    mov x25, x5                 // FnDef*

    // Populate TypeEnv if ntparams > 0
    cbz w6, .Lgfpt_seek_fn
    ldr w9, [x25, #FNDEF_IMPL_TOK_OFF]
    cbnz w9, 2f
    ldr x9, [x25, #FNDEF_TOK_OFF]
    add x9, x9, #1
    b 3f
2:
    sub w9, w9, #1
    uxtw x9, w9
3:
    str x9, [x19, #COMP_POS]
    bl .Ladvance                // '<'
    add x10, sp, #64
    mov w21, #0                 // loop index (callee-saved)
    mov w20, w6                 // ntparams (callee-saved)
    stp x3, x4, [sp, #352]
4:
    cmp w21, w20
    b.hs 5f
    bl .Lcur_tok
    ldr x12, [x0, #TOK_VAL_OFF]
    ldr x13, [x0, #TOK_PTR_OFF]
    ldr w14, [x0, #TOK_LEN_OFF]
    add x10, sp, #64
    lsl x15, x21, #5
    add x15, x10, x15
    str x12, [x15, #TENV_HASH_OFF]
    str x13, [x15, #TENV_PTR_OFF]
    str w14, [x15, #TENV_LEN_OFF]
    ldp x3, x4, [sp, #352]
    and w12, w21, #3
    lsl w12, w12, #4
    cmp w21, #4
    csel x13, x3, x4, lo
    lsr x13, x13, x12
    and w13, w13, #0xFFFF
    str w13, [x15, #TENV_TY_OFF]
    bl .Ladvance
    bl .Lskip_tparam_bound
    mov w0, #TOK_COMMA
    bl .Lmatch
    add w21, w21, #1
    b 4b
5:
    add x10, sp, #64
    str x10, [x19, #COMP_TENV_PTR]
    uxtw x6, w20
    str x6, [x19, #COMP_TENV_N]
    b .Lgfpt_seek_params

.Lgfpt_seek_fn:
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
.Lgfpt_seek_params:
    ldr x9, [x25, #FNDEF_TOK_OFF]
    add x9, x9, #1
    str x9, [x19, #COMP_POS]
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 6f
    bl .Lskip_angle_block
6:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lgfpt_none
    mov w22, #0                 // i
7:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lgfpt_none
    cbz w0, .Lgfpt_none
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lgfpt_none
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cmp w22, w24
    b.ne 8f
    cbz w0, .Lgfpt_none
    bl .Lparse_type
    b .Lgfpt_done
8:
    cbz w0, 81f
    bl .Lskip_type_annot
81:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 82f
    bl .Lskip_default_expr
82:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 7b
.Lgfpt_none:
    mov w0, #-1
.Lgfpt_done:
    ldr x20, [sp, #320]
    ldr x21, [sp, #328]
    ldr x22, [sp, #336]
    ldr x23, [sp, #344]
    str x20, [x19, #COMP_POS]
    str x21, [x19, #COMP_PENDING_GT]
    str x22, [x19, #COMP_TENV_PTR]
    str x23, [x19, #COMP_TENV_N]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #368
    ret

// Coerce live arg in x0 (w0 = actual_ty) to param w2's dyn Trait if param expects dyn Trait.
// Inputs: w0 = actual_ty, w1 = fn_idx, w2 = param_idx, x3 = has_explicit_targs, x4 = targs_lo, x5 = targs_hi
// Output: w0 = updated actual_ty
.Lmaybe_coerce_arg_to_dyn:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0                 // actual_ty
    mov w0, w1
    mov w1, w2
    mov x2, x3
    mov x3, x4
    mov x4, x5
    bl .Lget_fn_param_ty
    cmp w0, #0
    b.lt 1f
    mov w1, w0
    mov w0, w20
    bl .Ltry_coerce_to_dyn
    mov w20, w0
1:
    mov w0, w20
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Dynamic dispatch call on dyn Trait receiver in x0 (w0 = recv_ty, w1 = trait_id, x2 = method tok).
// Entered from .Lparse_ufcs_call (frame already has saved regs; jumps to .Lp_done or .Lp_undef).
.Lcompile_dyn_call:
    mov w24, w0                 // recv_ty
    mov w22, w1                 // trait_id
    mov x21, x2                 // method tok
    mov x2, #COMP_TRAITS_OFF
    add x2, x19, x2
    mov x3, #TRAIT_SIZE
    mul x3, x22, x3
    add x23, x2, x3             // TraitDef*
    ldr w25, [x23, #TRAIT_NMETHODS_OFF]
    mov w26, #0                 // m_idx
1:
    cmp w26, w25
    b.hs .Lcdc_undef
    add x27, x23, #TRAIT_METHODS_OFF
    mov x9, #TMETH_SIZE
    mul x9, x26, x9
    add x27, x27, x9            // TraitMethod*
    mov x0, x21
    ldr x1, [x27, #TMETH_PTR_OFF]
    ldr w2, [x27, #TMETH_LEN_OFF]
    bl .Ltok_eq
    cbnz w0, 2f
    add w26, w26, #1
    b 1b
2:
    // Check mut_self against TY_CONST on receiver
    ldrh w9, [x27, #TMETH_MUT_SELF_OFF]
    cbz w9, 21f
    tbnz w24, #13, .Lcdc_undef
21:
    // Allocate temp buffer on stack: [0..31] param_tys[8], [32] ret_ty, [36] expected_nparams, [40..55] saved pos/pgt
    sub sp, sp, #64
    ldr x9, [x19, #COMP_POS]
    ldr x10, [x19, #COMP_PENDING_GT]
    stp x9, x10, [sp, #40]
    str xzr, [x19, #COMP_PENDING_GT]
    ldr x9, [x27, #TMETH_SIG_TOK_OFF]
    add x9, x9, #1
    str x9, [x19, #COMP_POS]
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Ladvance                // skip 'self'
    mov w28, #1                 // param index
3:
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, 4f
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Ladvance
    bl .Lparse_type
    str w0, [sp, w28, uxtw #2]
    add w28, w28, #1
    b 3b
4:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w9, #TY_INT
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 5f
    bl .Ladvance
    bl .Lparse_type
    mov w9, w0
5:
    str w9, [sp, #32]           // ret_ty
    str w28, [sp, #36]          // expected_nparams
    ldp x9, x10, [sp, #40]
    str x9, [x19, #COMP_POS]
    str x10, [x19, #COMP_PENDING_GT]

    // Push receiver x0 (slot 0 on runtime stack)
    mov w0, #TY_INT
    bl .Lemit_push
    mov w24, #1                 // arg_count = 1
    ldr w28, [sp, #36]          // expected_nparams

6:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 7f
    cmp w24, w28
    b.hs .Lcdc_undef_sp
    ldr w25, [sp, w24, uxtw #2] // expected arg_ty
    bl .Lparse_expr
    tbnz w25, #14, 61f
    tbz w0, #14, 61f
    bl .Lemit_auto_await
61:
    // Type check / coerce to expected arg_ty
    bic w9, w0, #TY_CONST
    bic w10, w25, #TY_CONST
    cmp w9, w10
    b.eq 63f
    cbnz w0, 62f
    cmp w10, #TY_FLOAT
    b.ne 62f
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    b 63f
62:
    mov w1, w25
    bl .Ltry_coerce_to_dyn
    cbz w1, .Lcdc_undef_sp
63:
    bl .Lemit_push
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 6b
7:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lcdc_undef_sp
    cmp w24, w28
    b.ne .Lcdc_undef_sp

    // Pop args in reverse into x_{argc-1} .. x0
8:
    cbz w24, 9f
    sub w24, w24, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w24
    bl .Lemit
    b 8b
9:
    // ldp x0, x16, [x0] = 0xA9404000
    movz w0, #0xA940, lsl #16
    movk w0, #0x4000
    bl .Lemit
    cbz w26, 91f
    movz w0, #0x9100, lsl #16
    movk w0, #0x0210
    lsl w9, w26, #2
    orr w0, w0, w9, lsl #10     // add x16, x16, #(m * 4)
    bl .Lemit
91:
    // blr x16 = 0xD63F0200
    movz w0, #0xD63F, lsl #16
    movk w0, #0x0200
    bl .Lemit

    ldr w0, [sp, #32]           // ret_ty
    add sp, sp, #64
    mov w1, #0
    b .Lp_done

.Lcdc_undef_sp:
    add sp, sp, #64
.Lcdc_undef:
    b .Lp_undef

// Downcast or type-check `dyn Trait` receiver in x0 via `as Type`, `as? Type`, or `is Type`.
// Input: w0 = src_ty, w1 = mode (0 = as/as?, 2 = is).
// Output: w0 = dst_ty (`as`), Option<dst_ty> (`as?`), or TY_INT (`is`), propagating TY_CONST.
.Lcompile_dyn_as:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    mov w20, w0                 // src_ty
    mov w21, w1                 // mode: 0 = as, 1 = as?, 2 = is
    bl .Ladvance                // consume 'as' or 'is'
    cmp w21, #2
    b.eq 1f
    bl .Lpeek_kind
    cmp w0, #TOK_QUESTION
    b.ne 1f
    bl .Ladvance                // consume '?'
    mov w21, #1
1:
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0

    // Verify src_ty (minus TY_CONST) is a `dyn Trait`
    bic w9, w20, #TY_CONST
    tbnz w9, #15, .Lcda_mismatch
    tbnz w9, #14, .Lcda_mismatch
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcda_mismatch
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Lcda_mismatch
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DYN_OFF]
    cbz w14, .Lcda_mismatch
    sub w22, w14, #1            // trait_id

    // Parse target concrete struct type
    bl .Lparse_type
    mov w23, w0                 // dst_ty
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcda_err_ret

    bic w9, w23, #TY_CONST
    tbnz w9, #15, .Lcda_mismatch
    tbnz w9, #14, .Lcda_mismatch
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lcda_mismatch
    sub w24, w9, #TY_STRUCT_BASE // concrete_sid
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x24, x11
    b.hs .Lcda_mismatch
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x24, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DYN_OFF]
    cbnz w14, .Lcda_mismatch

    // Ensure target concrete struct implements trait_id and get vtable Spec
    mov w0, w22
    mov w1, w24
    bl .Lget_or_emit_vtable     // x0 = vt_spec_idx or -1
    cmp x0, #0
    b.lt .Lcda_mismatch
    mov x25, x0                 // vt_spec_idx

    cmp w21, #2
    b.eq .Lcda_is
    cbnz w21, .Lcda_opt

    // `expr as Type`: check [x0, #8] == vt_ptr, else _rush_panic("downcast failed")
    movz w0, #0xF940, lsl #16
    movk w0, #0x0402            // ldr x2, [x0, #8]
    bl .Lemit
    bl .Lcur_word
    mov x1, x25
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001            // adr x1, 0
    bl .Lemit
    movz w0, #0xEB01, lsl #16
    movk w0, #0x005F            // cmp x2, x1
    bl .Lemit
    bl .Lcur_word
    mov x26, x0                 // patch word for b.eq
    movz w0, #0x5400, lsl #16   // b.eq #0
    bl .Lemit

    adrp x0, .Ls_downcast_err@PAGE
    add x0, x0, .Ls_downcast_err@PAGEOFF
    mov w1, #15
    bl .Lemit_str_lit_bytes
    b.ne .Lcda_err_ret
    adrp x0, _rush_panic@GOTPAGE
    ldr x0, [x0, _rush_panic@GOTPAGEOFF]
    bl .Lemit_local_call

    bl .Lcur_word
    mov x1, x0
    mov x0, x26
    mov w2, #1                  // imm19
    bl .Lpatch_word
    movz w0, #0xF940, lsl #16   // ldr x0, [x0, #0]
    bl .Lemit

    mov w0, w23
    mov w1, w20
    bl .Lpropagate_const
    b .Lcda_ret

.Lcda_is:
    // `expr is Type`: check [x0, #8] == vt_ptr -> int 1 or 0
    movz w0, #0xF940, lsl #16
    movk w0, #0x0402            // ldr x2, [x0, #8]
    bl .Lemit
    bl .Lcur_word
    mov x1, x25
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001            // adr x1, 0
    bl .Lemit
    movz w0, #0xEB01, lsl #16
    movk w0, #0x005F            // cmp x2, x1
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
    mov w0, #TY_INT
    b .Lcda_ret

.Lcda_opt:
    // `expr as? Type`: find generic enum `Option` in COMP_GSTRUCTS
    ldr x27, [x19, #COMP_NGSTRUCTS]
    mov x26, #0
2:
    cmp x26, x27
    b.hs .Lcda_no_opt
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x26, #8
    add x2, x2, x3
    ldr w9, [x2, #GSDEF_IS_ENUM_OFF]
    cbz w9, 3f
    ldr w9, [x2, #GSDEF_NTPARAMS_OFF]
    cmp w9, #1
    b.ne 3f
    ldr w9, [x2, #GSDEF_LEN_OFF]
    cmp w9, #6
    b.ne 3f
    ldr x0, [x2, #GSDEF_PTR_OFF]
    adrp x1, .Ls_option_name@PAGE
    add x1, x1, .Ls_option_name@PAGEOFF
    mov x2, #6
    bl _memcmp
    cbz w0, 4f
3:
    add x26, x26, #1
    b 2b

4:
    mov w0, w26
    bic w1, w23, #TY_CONST
    and x1, x1, #0xFFFF
    mov x2, #0
    bl .Linstantiate_gstruct
    cmp x0, #0
    b.lt .Lcda_err_ret
    add w24, w0, #TY_STRUCT_BASE // opt_ty

    // Allocate Option<Type> (16B): save fat ptr x0, alloc, check [x3, #8] == vt_ptr
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    bl .Lemit
    mov w0, #2
    bl .Lemit_struct_alloc
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E3            // ldr x3, [sp], #16
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0462            // ldr x2, [x3, #8]
    bl .Lemit
    bl .Lcur_word
    mov x1, x25
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001            // adr x1, 0
    bl .Lemit
    movz w0, #0xEB01, lsl #16
    movk w0, #0x005F            // cmp x2, x1
    bl .Lemit
    bl .Lcur_word
    mov x26, x0                 // patch word for b.ne
    movz w0, #0x5400, lsl #16
    movk w0, #0x0001            // b.ne #0
    bl .Lemit

    // Match -> Option.Some(data_ptr): [x0, #0] = 1, [x0, #8] = [x3, #0]
    movz w0, #0xD280, lsl #16
    movk w0, #0x0021            // movz x1, #1
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0001            // str x1, [x0, #0]
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0062            // ldr x2, [x3, #0]
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0402            // str x2, [x0, #8]
    bl .Lemit
    bl .Lcur_word
    mov x27, x0                 // patch word for b
    movz w0, #0x1400, lsl #16   // b #0
    bl .Lemit

    // Mismatch -> Option.None: [x0, #0] = 0, [x0, #8] = 0
    bl .Lcur_word
    mov x1, x0
    mov x0, x26
    mov w2, #1                  // imm19
    bl .Lpatch_word
    movz w0, #0xF900, lsl #16
    movk w0, #0x001F            // str xzr, [x0, #0]
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x041F            // str xzr, [x0, #8]
    bl .Lemit

    bl .Lcur_word
    mov x1, x0
    mov x0, x27
    mov w2, #0                  // B
    bl .Lpatch_word

    mov w0, w24
    mov w1, w20
    bl .Lpropagate_const
    b .Lcda_ret

.Lcda_no_opt:
    RUSH_ERR ERR_UNDEFINED
    b .Lcda_err_ret
.Lcda_mismatch:
    RUSH_ERR ERR_TYPE_MISMATCH
.Lcda_err_ret:
    mov w0, #TY_INT
.Lcda_ret:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
