// =========================================================================
// Arithmetic operators and FMA fusion
// Each returns w0 = ty, w1 = 1 iff last op was float mul (for FMA fusion)
// =========================================================================
.Lparse_mul:
    RUSH_STACK_GUARD
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_unary
    mov w20, w0                 // lhs_ty
    mov w21, w1                 // is_fmul
.Lm_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_STAR
    b.eq .Lm_star
    cmp w0, #TOK_SLASH
    b.eq .Lm_slash
    cmp w0, #TOK_PERCENT
    b.eq .Lm_pct
    mov w0, w20
    mov w1, w21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lm_star:
    mov w2, #0
    // Fast-path: TY_INT * TOK_INT (no stack spill)
    cmp w20, #TY_INT
    b.ne .Lm_bin
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lm_star_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lm_star_slow
    ldr x4, [x0, #TOK_VAL_OFF]
    stp x4, xzr, [sp, #-16]!
    mov w0, #2
    bl .Lpeek_at
    ldp x4, xzr, [sp], #16
    cbz x0, 1f
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_PIPE
    b.eq .Lm_star_slow
1:
    stp x4, xzr, [sp, #-16]!
    bl .Ladvance                // '*'
    bl .Ladvance                // TOK_INT
    ldp x4, xzr, [sp], #16
    cmp x4, #0
    b.ne 101f
    EMIT 0xD2800000             // mov x0, #0
    b 12f
101:
    cmp x4, #1
    b.eq 12f
    cmp x4, #2
    b.ne 102f
    EMIT 0x8B000000             // add x0, x0, x0
    b 12f
102:
    cmp x4, #3
    b.ne 103f
    EMIT 0x8B000400             // add x0, x0, x0, lsl #1
    b 12f
103:
    cmp x4, #5
    b.ne 104f
    EMIT 0x8B000800             // add x0, x0, x0, lsl #2
    b 12f
104:
    cmp x4, #9
    b.ne 105f
    EMIT 0x8B000C00             // add x0, x0, x0, lsl #3
    b 12f
105:
    cmp x4, #0
    b.le 11f
    sub x5, x4, #1
    tst x4, x5
    b.ne 11f
    rbit x5, x4
    clz x5, x5                  // shift k in [2..62]
    mov w3, #64
    sub w3, w3, w5
    sub w4, w3, #1
    movz w0, #0xD340, lsl #16   // lsl x0, x0, #k (ubfm)
    orr w0, w0, w3, lsl #16
    orr w0, w0, w4, lsl #10
    bl .Lemit
    b 12f
11:
    stp x4, xzr, [sp, #-16]!
    bl .Lemit_mov_x1_x0
    ldp x1, xzr, [sp], #16
    mov w0, #0
    bl .Lemit_mov64
    EMIT 0x9B007C20             // mul x0, x1, x0
12:
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
.Lm_star_slow:
    mov w2, #0
    b .Lm_bin
.Lm_slash:
    mov w2, #1
    b .Lm_pow2
.Lm_pct:
    mov w2, #2
// int / 2^k and int % 2^k with a literal divisor work on x0 in place:
// no spill, no sdiv, no zero check. Same lookahead rule as the '*' path.
.Lm_pow2:
    cmp w20, #TY_INT
    b.ne .Lm_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lm_pow2_no
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lm_pow2_no
    ldr x4, [x0, #TOK_VAL_OFF]
    cmp x4, #0
    b.le .Lm_pow2_no
    sub x5, x4, #1
    tst x4, x5
    b.ne .Lm_pow2_no
    str x4, [sp, #8]
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lm_pow2_go
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_PIPE
    b.ne .Lm_pow2_go
.Lm_pow2_no:
    ldp x2, xzr, [sp], #16
    b .Lm_bin
.Lm_pow2_go:
    bl .Ladvance                // operator
    bl .Ladvance                // literal
    ldp x2, x4, [sp]
    rbit x5, x4
    clz x5, x5                  // k in [0..62]
    cbz w5, .Lm_pow2_one
    cmp w2, #1
    b.ne .Lm_pow2_mod
    // quotient rounds toward zero: bias a negative dividend by 2^k - 1
    str x5, [sp, #8]
    EMIT 0x937FFC09             // asr x9, x0, #63
    ldr x5, [sp, #8]
    mov w3, #64
    sub w3, w3, w5
    movz w0, #0x8B49, lsl #16   // add x0, x0, x9, lsr #(64 - k)
    orr w0, w0, w3, lsl #10
    bl .Lemit
    ldr x5, [sp, #8]
    movz w0, #0x9340, lsl #16
    movk w0, #0xFC00            // asr x0, x0, #k
    orr w0, w0, w5, lsl #16
    bl .Lemit
    b .Lm_pow2_done
.Lm_pow2_mod:
    // remainder takes the sign of the dividend
    sub w5, w5, #1
    str x5, [sp, #8]
    EMIT 0xEB0003E9             // negs x9, x0
    ldr x5, [sp, #8]
    movz w0, #0x9240, lsl #16   // and x0, x0, #(2^k - 1)
    orr w0, w0, w5, lsl #10
    bl .Lemit
    ldr x5, [sp, #8]
    movz w0, #0x9240, lsl #16
    movk w0, #0x0129            // and x9, x9, #(2^k - 1)
    orr w0, w0, w5, lsl #10
    bl .Lemit
    EMIT 0xDA894400             // csneg x0, x0, x9, mi
    b .Lm_pow2_done
.Lm_pow2_one:
    cmp w2, #1
    b.eq .Lm_pow2_done          // x / 1
    EMIT 0xD2800000             // x % 1: mov x0, #0
.Lm_pow2_done:
    add sp, sp, #16
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
.Lm_bin:
    stp x2, xzr, [sp, #-32]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #16]
    bl .Lparse_unary
    bl .Lemit_auto_await
    mov w21, w0                 // rhs_ty
    ldr x10, [sp, #16]
    mov x11, #0                 // 1 if RHS is a single non-zero TOK_INT literal
    ldr x9, [x19, #COMP_POS]
    add x12, x10, #1
    cmp x9, x12
    b.ne 0f
    ldr x9, [x19, #COMP_TOKS]
    add x9, x9, x10, lsl #5
    ldr w12, [x9, #TOK_KIND_OFF]
    cmp w12, #TOK_INT
    b.ne 0f
    ldr x12, [x9, #TOK_VAL_OFF]
    cmp x12, #0
    cset x11, ne
0:
    ldp x2, x20, [sp], #32      // w2=op, w20=lhs_ty

    orr w9, w20, w21
    cmp w9, #TY_FLOAT
    ccmp w2, #2, #0, eq
    b.eq 92f                    // a remainder takes integers, as '%=' does
    cmp w9, #TY_FLOAT
    b.ls 9f
    cbnz w2, 8f
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .La_loop
8:
    stp x2, xzr, [sp, #-16]!
    add w0, w2, #2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_binary
    ldp x2, xzr, [sp], #16
    cbnz w1, 91f
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 92f
    add w0, w2, #2
    bl .Lvector_op
91:
    mov w20, w0
    mov w21, #0
    b .Lm_loop
92:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 920f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
920:
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
9:
    // If either side is float (and not modulo), promote to f64
    cmp w2, #2
    b.eq .Lm_int_only
    cmp w20, #TY_FLOAT
    b.eq .Lm_flt
    cmp w21, #TY_FLOAT
    b.eq .Lm_flt
.Lm_int_only:
    stp x2, x11, [sp, #-16]!
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    ldp x2, x11, [sp], #16
    cbnz w2, 1f
    EMIT 0x9B007C20             // mul x0, x1, x0
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
// Emit runtime trap if integer divisor in x0 is 0 (preserves all registers on non-zero fast path).
.Lemit_div_zero_check:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lcur_word
    mov x20, x0                 // patch word index
    EMIT 0xB5000000             // cbnz x0, #0 placeholder
    adrp x0, _rush_asm_div_zero@GOTPAGE
    ldr x0, [x0, _rush_asm_div_zero@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    sub x1, x0, x20             // delta in words
    movz w0, #0xB500, lsl #16
    orr w0, w0, w1, lsl #5
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x20, lsl #2]
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

1:
    cmp w2, #1
    b.ne 2f
    cbnz x11, 10f
    bl .Lemit_div_zero_check
10:
    EMIT 0x9AC00C20             // sdiv x0, x1, x0
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
2:
    // mod: sdiv x9, x1, x0; msub x0, x9, x0, x1
    cbnz x11, 20f
    bl .Lemit_div_zero_check
20:
    EMIT 0x9AC00C29
    EMIT 0x9B008520
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop

.Lm_flt:
    // Promote rhs if int, pop lhs to d1 (or pop x1 + scvtf d1, x1)
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 3f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0x9E620021             // scvtf d1, x1
    b 4f
3:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
4:
    ldp x2, xzr, [sp], #16
    cbnz w2, 5f
    EMIT 0x1E600820             // fmul d0, d1, d0
    mov w20, #TY_FLOAT
    mov w21, #1                 // is_fmul = 1!
    b .Lm_loop
5:
    EMIT 0x1E601820             // fdiv d0, d1, d0
    mov w20, #TY_FLOAT
    mov w21, #0
    b .Lm_loop

// Add / Sub with hardware FMA fusion (c + a*b -> fmadd d0, d1, d0, d2; c - a*b -> fmsub)
.Lparse_add:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_mul
    mov w20, w0                 // lhs_ty
.La_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_PLUS
    b.eq .La_plus
    cmp w0, #TOK_MINUS
    b.eq .La_minus
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.La_plus:
    mov w2, #0
    b .La_try_imm
.La_minus:
    mov w2, #1
.La_try_imm:
    cmp w20, #TY_INT
    b.ne .La_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .La_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .La_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .La_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .La_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .La_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .La_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .La_imm_slow
.La_imm_ok:
    bl .Ladvance                // op
    bl .Ladvance                // TOK_INT
    cmp x21, #4095
    b.hi .La_imm64
    ldp x2, xzr, [sp], #16
    cbnz w2, .La_imm_sub
    movz w0, #0x9100, lsl #16   // add x0, x0, #imm12
    b .La_imm_emit
.La_imm_sub:
    movz w0, #0xD100, lsl #16   // sub x0, x0, #imm12
.La_imm_emit:
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop
.La_imm64:
    EMIT 0xAA0003E1             // mov x1, x0
    mov w0, #0
    mov x1, x21
    bl .Lemit_mov64
    ldp x2, xzr, [sp], #16
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0020            // add x0, x1, x0
    movz w1, #0xCB00, lsl #16
    movk w1, #0x0020            // sub x0, x1, x0
    cbnz w2, 1f
    b 2f
1:
    mov w0, w1
2:
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop
.La_imm_slow:
    ldp x2, xzr, [sp], #16
.La_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_mul              // w0=rhs_ty, w1=rhs_is_fmul
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16      // w2=op, w20=lhs_ty

    orr w9, w20, w21
    cmp w9, #TY_FLOAT
    b.ls 9f
    cbnz w2, 8f
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    EMIT 0xAA0003E1             // mov x1, x0
    EMIT 0xF84107E0             // ldr x0, [sp], #16
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .La_loop
8:
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_binary
    ldp x2, xzr, [sp], #16
    cbnz w1, 91f
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 92f
    mov w0, w2
    bl .Lvector_op
91:
    mov w20, w0
    mov w21, #0
    b .La_loop
92:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 920f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
920:
    mov w20, #TY_INT
    mov w21, #0
    b .La_loop
9:
    // Check FMA fusion: lhs_ty==FLOAT && rhs_ty==FLOAT && w1==1 && last_insn==0x1E600820
    cmp w1, #1
    b.ne .La_nofma
    cmp w20, #TY_FLOAT
    b.ne .La_nofma
    cmp w21, #TY_FLOAT
    b.ne .La_nofma
    stp x2, xzr, [sp, #-16]!
    bl .Llast_insn
    movz w3, #0x1E60, lsl #16
    movk w3, #0x0820
    cmp w0, w3
    b.ne .La_pop_nofma
    // FUSE!
    bl .Lunemit_one
    mov w0, #POP_LHS_D2
    bl .Lemit_pop_lhs
    ldp x2, xzr, [sp], #16
    cbnz w2, 1f
    EMIT 0x1F400820             // fmadd d0, d1, d0, d2
    mov w20, #TY_FLOAT
    b .La_loop
1:
    EMIT 0x1F408820             // fmsub d0, d1, d0, d2
    mov w20, #TY_FLOAT
    b .La_loop

.La_pop_nofma:
    ldp x2, xzr, [sp], #16
.La_nofma:
    cmp w20, #TY_FLOAT
    b.eq .La_flt
    cmp w21, #TY_FLOAT
    b.eq .La_flt
    stp x2, xzr, [sp, #-16]!
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    ldp x2, xzr, [sp], #16
    cbnz w2, 2f
    EMIT 0x8B000020             // add x0, x1, x0
    mov w20, #TY_INT
    b .La_loop
2:
    EMIT 0xCB000020             // sub x0, x1, x0
    mov w20, #TY_INT
    b .La_loop

.La_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 3f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    EMIT 0x9E620021
    b 4f
3:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
4:
    ldp x2, xzr, [sp], #16
    cbnz w2, 5f
    EMIT 0x1E602820             // fadd d0, d1, d0
    mov w20, #TY_FLOAT
    b .La_loop
5:
    EMIT 0x1E603820             // fsub d0, d1, d0
    mov w20, #TY_FLOAT
    b .La_loop
