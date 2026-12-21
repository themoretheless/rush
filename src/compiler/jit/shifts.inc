// Bitwise shifts: <<, >> (int64)
.Lparse_shift:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_add
    mov w20, w0
.Lsh_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_SHL
    b.eq 1f
    cmp w0, #TOK_SHR
    b.eq 2f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b 3f
2:
    mov w2, #1
3:
    // Fast-path: TY_INT << / >> TOK_INT (0..63) without stack push/pop
    cmp w20, #TY_INT
    b.ne .Lsh_slow
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lsh_pop_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lsh_pop_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    cmp x21, #63
    b.hi .Lsh_pop_slow
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lsh_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_SLASH
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PERCENT
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PLUS
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_MINUS
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PIPE
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_DOT
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_LPAREN
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_LBRACKET
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_QUESTION
    b.eq .Lsh_pop_slow
.Lsh_imm_ok:
    bl .Ladvance                // '<<' / '>>'
    bl .Ladvance                // TOK_INT
    ldp x2, xzr, [sp], #16
    cbz x21, 81f
    cbnz w2, .Lsh_imm_shr
    mov w3, #64
    sub w3, w3, w21             // immr = 64 - shift
    sub w4, w3, #1              // imms = 63 - shift
    movz w0, #0xD340, lsl #16   // lsl x0, x0, #shift (ubfm)
    orr w0, w0, w3, lsl #16
    orr w0, w0, w4, lsl #10
    b .Lsh_imm_emit
.Lsh_imm_shr:
    movz w0, #0x9340, lsl #16
    movk w0, #0xFC00            // asr x0, x0, #shift (sbfm)
    orr w0, w0, w21, lsl #16
.Lsh_imm_emit:
    bl .Lemit
81:
    mov w20, #TY_INT
    b .Lsh_loop
.Lsh_pop_slow:
    ldp x2, xzr, [sp], #16
.Lsh_slow:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_add              // left to right: a << b >> c is (a << b) >> c
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    cmp w21, #TY_FLOAT
    b.ne 4f
    EMIT 0x9E780000             // fcvtzs x0, d0
4:
    cmp w20, #TY_FLOAT
    b.eq 5f
    mov w0, #POP_LHS_X1
    bl .Lemit_pop_lhs
    b 6f
5:
    mov w0, #POP_LHS_D1
    bl .Lemit_pop_lhs
    EMIT 0x9E780021             // fcvtzs x1, d1
6:
    ldp x2, xzr, [sp], #16
    cbnz w2, 7f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2020            // lsl x0, x1, x0
    b 8f
7:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2820            // asr x0, x1, x0
8:
    bl .Lemit
    mov w20, #TY_INT
    b .Lsh_loop
