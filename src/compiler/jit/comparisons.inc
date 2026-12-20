// Comparisons: <, <=, >, >=, ==, != (helper takes w2=is_eq_level)
.Lparse_cmp:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_pipe
    mov w20, w0
.Lc_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.eq 1f
    cmp w0, #TOK_LE
    b.eq 2f
    cmp w0, #TOK_GT
    b.eq 3f
    cmp w0, #TOK_GE
    b.eq 4f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b .Lc_try_imm
2:
    mov w2, #1
    b .Lc_try_imm
3:
    mov w2, #2
    b .Lc_try_imm
4:
    mov w2, #3
.Lc_try_imm:
    cmp w20, #TY_INT
    b.ne .Lc_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lc_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lc_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lc_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PLUS
    b.eq .Lc_imm_slow
    cmp w3, #TOK_MINUS
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SHL
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SHR
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .Lc_imm_slow
    cmp w3, #TOK_DOTDOT
    b.eq .Lc_imm_slow
    cmp w3, #TOK_DOTDOT_EQ
    b.eq .Lc_imm_slow
.Lc_imm_ok:
    bl .Ladvance
    bl .Ladvance
    cmp x21, #4095
    b.hi .Lc_imm64
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #imm12
    orr w0, w0, w21, lsl #10
    bl .Lemit
    b .Lc_imm_set
.Lc_imm64:
    bl .Lemit_mov_x1_x0
    mov w0, #0
    mov x1, x21
    bl .Lemit_mov64
    EMIT 0xEB00003F             // cmp x1, x0
.Lc_imm_set:
    ldp x2, xzr, [sp], #16
    cmp w2, #0
    b.ne 30f
    mov w3, #0xA
    b 39f
30: cmp w2, #1
    b.ne 31f
    mov w3, #0xC
    b 39f
31: cmp w2, #2
    b.ne 32f
    mov w3, #0xD
    b 39f
32: mov w3, #0xB
39:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w20, #TY_INT
    b .Lc_loop
.Lc_imm_slow:
    ldp x2, xzr, [sp], #16
.Lc_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_pipe
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_cmp
    ldp x2, xzr, [sp], #16
    cbz w1, 9f
    cmp w1, #0
    b.gt 91f
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 91f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
91:
    mov w20, #TY_INT
    b .Lc_loop
9:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    stp x2, xzr, [sp, #-16]!
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    adrp x0, _rush_asm_str_eq@GOTPAGE
    ldr x0, [x0, _rush_asm_str_eq@GOTPAGEOFF]
    bl .Lemit_local_call
    ldp x2, xzr, [sp], #16
    cbz w2, 91f
    EMIT 0xF100001F             // cmp x0, #0
    EMIT 0x9A9F17E0             // cset x0, eq
91:
    mov w20, #TY_INT
    b .Le_loop
90:
    cmp w20, #TY_FLOAT
    b.eq .Lc_flt
    cmp w21, #TY_FLOAT
    b.eq .Lc_flt
    stp x2, xzr, [sp, #-16]!
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0xEB00003F             // cmp x1, x0
    ldp x2, xzr, [sp], #16
    // Map w2 (0..3) -> inv_cond: 0->0xA, 1->0xC, 2->0xD, 3->0xB
    cmp w2, #0
    b.ne 10f
    mov w3, #0xA
    b 19f
10:
    cmp w2, #1
    b.ne 11f
    mov w3, #0xC
    b 19f
11:
    cmp w2, #2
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
    mov w20, #TY_INT
    b .Lc_loop

.Lc_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 20f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0x9E620021
    b 21f
20:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
21:
    EMIT 0x1E602020             // fcmp d1, d0
    ldp x2, xzr, [sp], #16
    cmp w2, #0
    b.ne 22f
    mov w3, #0x5
    b 29f
22:
    cmp w2, #1
    b.ne 23f
    mov w3, #0x8
    b 29f
23:
    cmp w2, #2
    b.ne 24f
    mov w3, #0xD
    b 29f
24:
    mov w3, #0xB
29:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w20, #TY_INT
    b .Lc_loop

.Lparse_eq:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_cmp
    mov w20, w0
.Le_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_EQEQ
    b.eq 1f
    cmp w0, #TOK_NEQ
    b.eq 2f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b .Le_try_imm
2:
    mov w2, #1
.Le_try_imm:
    cmp w20, #TY_INT
    b.ne .Le_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Le_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Le_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    cmp x21, #4095
    b.hi .Le_imm_slow
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Le_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Le_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .Le_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .Le_imm_slow
    cmp w3, #TOK_PLUS
    b.eq .Le_imm_slow
    cmp w3, #TOK_MINUS
    b.eq .Le_imm_slow
    cmp w3, #TOK_LT
    b.eq .Le_imm_slow
    cmp w3, #TOK_LE
    b.eq .Le_imm_slow
    cmp w3, #TOK_GT
    b.eq .Le_imm_slow
    cmp w3, #TOK_GE
    b.eq .Le_imm_slow
    cmp w3, #TOK_SHL
    b.eq .Le_imm_slow
    cmp w3, #TOK_SHR
    b.eq .Le_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .Le_imm_slow
.Le_imm_ok:
    bl .Ladvance
    bl .Ladvance
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #imm12
    orr w0, w0, w21, lsl #10
    bl .Lemit
    ldp x2, xzr, [sp], #16
.Le_emit_cset:
    cbnz w2, 43f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    b 44f
43:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // cset x0, ne
44:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop
.Le_imm_slow:
    // [sp] already holds w2 (0 for ==, 1 for !=); .Lpeek_at clobbers x1/x2!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Le_pop_bin
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_IDENT
    b.ne .Le_pop_bin
    mov x21, x0
    mov w0, #2
    bl .Lpeek_at
    cbz x0, 41f
    ldr w0, [x0, #TOK_KIND_OFF]
    mov w1, #0
    bl .Lis_rhs_cont_tok
    cbnz w0, .Le_pop_bin
41:
    mov x0, x21
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Le_pop_bin
    cbnz w2, .Le_pop_bin
    mov w21, w0                 // local slot
    bl .Ladvance                // op
    bl .Ladvance                // ident
    mov w0, w21
    mov w1, #1
    bl .Lemit_load_local_reg
    EMIT 0xEB01001F             // cmp x0, x1
    ldp x2, xzr, [sp], #16
    b .Le_emit_cset
.Le_pop_bin:
    ldp x2, xzr, [sp], #16
.Le_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_cmp
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_eq
    ldp x2, xzr, [sp], #16
    cbz w1, 9f
    mov w20, #TY_INT
    b .Le_loop
9:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    stp x2, xzr, [sp, #-16]!
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    adrp x0, _rush_asm_str_eq@GOTPAGE
    ldr x0, [x0, _rush_asm_str_eq@GOTPAGEOFF]
    bl .Lemit_local_call
    ldp x2, xzr, [sp], #16
    cbz w2, 91f
    EMIT 0xF100001F             // cmp x0, #0
    EMIT 0x9A9F17E0             // cset x0, eq
91:
    mov w20, #TY_INT
    b .Le_loop
90:
    cmp w20, #TY_FLOAT
    b.eq .Le_flt
    cmp w21, #TY_FLOAT
    b.eq .Le_flt
    stp x2, xzr, [sp, #-16]!
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0xEB00003F
    ldp x2, xzr, [sp], #16
    cbnz w2, 3f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    b 4f
3:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // cset x0, ne
4:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop
.Le_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 5f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0x9E620021
    b 6f
5:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
6:
    EMIT 0x1E602020
    ldp x2, xzr, [sp], #16
    cbnz w2, 7f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0
    b 8f
7:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
8:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop
