// Ranges: a..b, a..=b, a.., ..b, ..=b, .., ^a..^b
.Lis_range_end_stop:
    cmp w0, #TOK_RBRACKET
    b.eq 1f
    cmp w0, #TOK_RPAREN
    b.eq 1f
    cmp w0, #TOK_COMMA
    b.eq 1f
    cmp w0, #TOK_SEMI
    b.eq 1f
    cmp w0, #TOK_NEWLINE
    b.eq 1f
    cmp w0, #TOK_RBRACE
    b.eq 1f
    cmp w0, #TOK_LBRACE
    b.eq 1f
    cmp w0, #TOK_PIPE
    b.eq 1f
    cbz w0, 1f
    cmp w0, #TOK_COLON
    b.eq 1f
    cmp w0, #TOK_FAT_ARROW
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

.Lparse_range:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lpr_open_start
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lpr_open_start_incl
    cmp w0, #TOK_CARET
    b.eq .Lpr_from_end_start

    bl .Lparse_shift
    mov w20, w0
    mov w21, w1                 // is_fmul
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 2f
    mov w0, w20
    mov w1, w21
    b .Lpr_done
1:
    mov w21, #0
    b 3f
2:
    mov w21, #RNG_INCL_BIT
3:
    mov w0, w20
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 4f
    EMIT 0x9E780000             // fcvtzs x0, d0
4:
    mov w0, #TY_INT
    bl .Lemit_push
    bl .Ladvance
    mov w20, w21
    b .Lpr_parse_end

.Lpr_from_end_start:
    bl .Ladvance                // consume '^'
    bl .Lparse_shift
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E780000             // fcvtzs x0, d0
1:
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 2f
    cmp w0, #TOK_DOTDOT_EQ
    b.ne .Lpr_syn_err
    mov w20, #(RNG_FROM_END_START | RNG_INCL_BIT)
    b 3f
2:
    mov w20, #RNG_FROM_END_START
3:
    mov w0, #TY_INT
    bl .Lemit_push
    bl .Ladvance
    b .Lpr_parse_end

.Lpr_open_start_incl:
    mov w20, #RNG_OPEN_START
    orr w20, w20, #RNG_INCL_BIT
    b 1f
.Lpr_open_start:
    mov w20, #RNG_OPEN_START
1:
    bl .Ladvance
.Lpr_parse_end:
    bl .Lpeek_kind
    bl .Lis_range_end_stop
    cbnz w0, 10f
    bl .Lcur_tok
    cbz x0, .Lpr_has_end
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbz x9, .Lpr_has_end
    // Newline ended the line right after '..' / '..=': reject '..=' on that '..=' token
    tbz w20, #0, 10f
    ldr x9, [x19, #COMP_POS]
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
    b .Lpr_syn_err
10:
    tbnz w20, #0, .Lpr_syn_err
    orr w20, w20, #RNG_OPEN_END
    movz w0, #0xD280, lsl #16   // mov x0, #0
    tbnz w20, #3, 1f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (start)
1:
    bl .Lemit
    EMIT 0xD2800001             // mov x1, #0
    b .Lpr_call_new

.Lpr_has_end:
    bl .Lpeek_kind
    cmp w0, #TOK_CARET
    b.ne 1f
    orr w20, w20, #RNG_FROM_END_END
    bl .Ladvance
1:
    bl .Lparse_shift
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 2f
    EMIT 0x9E780000             // fcvtzs x0, d0
2:
    EMIT 0xAA0003E1             // mov x1, x0 (end)
    movz w0, #0xD280, lsl #16   // mov x0, #0
    tbnz w20, #3, 3f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (start)
3:
    bl .Lemit
.Lpr_call_new:
    EMIT 0xD2800022             // mov x2, #1
    movz w0, #0xD280, lsl #16
    movk w0, #0x0003            // mov x3, #flags
    orr w0, w0, w20, lsl #5
    bl .Lemit
    adrp x0, _rush_jit_range_new@GOTPAGE
    ldr x0, [x0, _rush_jit_range_new@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lpr_done
.Lpr_syn_err:
    RUSH_ERR ERR_SYNTAX
    mov w0, #TY_INT
    mov w1, #0
    b .Lpr_done
.Lpr_type_err:
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
.Lpr_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
