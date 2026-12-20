// x0 = current token ptr (or last EOF token)
.Lcur_tok:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    sub x1, x2, #1
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    add x0, x0, x1
    ret

// w0 = current token kind
.Lpeek_kind:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    mov w0, #TOK_EOF
    ret
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    ldr w0, [x0, x1]
    ret

// x0 = token at (pos + w0_delta), NULL if out of range
.Lpeek_at:
    ldr x1, [x19, #COMP_POS]
    add x1, x1, w0, uxtw
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    mov x0, #0
    ret
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    add x0, x0, x1
    ret

// w0 = kind at (pos + 1)
.Lpeek_next_kind:
    ldr x1, [x19, #COMP_POS]
    add x1, x1, #1
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 1f
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    ldr w0, [x0, x1]
    ret
1:
    mov w0, #TOK_EOF
    ret

.Ladvance:
    ldr x0, [x19, #COMP_POS]
    ldr x1, [x19, #COMP_TOK_CNT]
    cmp x0, x1
    b.hs 1f
    add x0, x0, #1
    str x0, [x19, #COMP_POS]
1:
    ret

// w0 = expected kind -> w0 = 1 matched & advanced, 0 otherwise
.Lmatch:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 2f
    ldr x3, [x19, #COMP_TOKS]
    lsl x4, x1, #5
    ldr w5, [x3, x4]
    cmp w5, w0
    b.ne 1f
    add x1, x1, #1
    str x1, [x19, #COMP_POS]
    mov w0, #1
    ret
2:
    cmp w0, #TOK_EOF
    cset w0, eq
    ret
1:
    mov w0, #0
    ret

// w0 = expected kind -> records the failure if missing, returns 0 ok / -1 err
.Lexpect:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lmatch
    cbnz w0, 1f
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    mov w0, #-1
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ldp x29, x30, [sp], #16
    ret

.Lskip_semis:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 3f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
1:
    ldr w5, [x4]
    cmp w5, #TOK_SEMI
    b.ne 2f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    cmp x1, x2
    b.lo 1b
2:
    str x1, [x19, #COMP_POS]
3:
    ret

// Leaf byte-equality helper: x0=a, x1=b, x2=len -> w0=1 if equal, 0 if not.
// Uses only x0..x5.
.Lbytes_eq:
    cmp x2, #8
    b.lo 4f
1:
    ldr x3, [x0], #8
    ldr x4, [x1], #8
    cmp x3, x4
    b.ne 9f
    sub x2, x2, #8
    cmp x2, #8
    b.hs 1b
4:
    tbz x2, #2, 2f
    ldr w3, [x0], #4
    ldr w4, [x1], #4
    cmp w3, w4
    b.ne 9f
2:
    tbz x2, #1, 3f
    ldrh w3, [x0], #2
    ldrh w4, [x1], #2
    cmp w3, w4
    b.ne 9f
3:
    tbz x2, #0, 8f
    ldrb w3, [x0]
    ldrb w4, [x1]
    cmp w3, w4
    b.ne 9f
8:
    mov w0, #1
    ret
9:
    mov w0, #0
    ret

// w0 = 1 iff token x20 spells \str (\len bytes), with .Ltok_eq's result and
// clobbers. A length mismatch, the usual outcome in the builtin dispatch
// chain, is rejected without the call.
.macro TOK_EQ_X20 str, len
    ldr w3, [x20, #TOK_LEN_OFF]
    mov w0, #0
    cmp w3, #\len
    b.ne 96f
    mov x0, x20
    adrp x1, \str\()@PAGE
    add x1, x1, \str\()@PAGEOFF
    mov w2, #\len
    bl .Ltok_eq
96:
.endm

// w0 = tok_eq_cstr(x0_tok, x1_cstr, w2_len) -> 1 eq, 0 ne
.Ltok_eq:
    ldr w3, [x0, #TOK_LEN_OFF]
    cmp w3, w2
    b.ne 1f
    ldr x0, [x0, #TOK_PTR_OFF]
    uxtw x2, w2
    b .Lbytes_eq
1:
    mov w0, #0
    ret
