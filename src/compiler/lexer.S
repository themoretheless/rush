#include "defs.inc"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// static uint32_t classify_keyword(const char *x0_s, size_t x1_len) -> w0 = kind
// Leaf, zero-memcmp, exact-width loads; preserves x1..x8, x19..x28.
.Lkw_lookup:
    cmp x1, #2
    b.eq .Lkw_2
    cmp x1, #3
    b.eq .Lkw_3
    cmp x1, #4
    b.eq .Lkw_4
    cmp x1, #5
    b.eq .Lkw_5
    cmp x1, #6
    b.eq .Lkw_6
    cmp x1, #8
    b.eq .Lkw_8
    mov w0, #TOK_IDENT
    ret

.Lkw_2:
    ldrh w9, [x0]
    movz w10, #('f' | ('n' << 8))
    cmp w9, w10
    mov w0, #TOK_KW_FN
    b.eq 9f
    movz w10, #('i' | ('f' << 8))
    cmp w9, w10
    mov w0, #TOK_KW_IF
    b.eq 9f
    movz w10, #('i' | ('n' << 8))
    cmp w9, w10
    mov w0, #TOK_KW_IN
    b.eq 9f
    movz w10, #('a' | ('s' << 8))
    cmp w9, w10
    mov w0, #TOK_KW_AS
    b.eq 9f
    movz w10, #('i' | ('s' << 8))
    cmp w9, w10
    mov w0, #TOK_KW_IS
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_3:
    ldrh w9, [x0]
    ldrb w10, [x0, #2]
    orr w9, w9, w10, lsl #16
    movz w10, #('l' | ('e' << 8))
    movk w10, #'t', lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_LET
    b.eq 9f
    movz w10, #('m' | ('u' << 8))
    movk w10, #'t', lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_MUT
    b.eq 9f
    movz w10, #('f' | ('o' << 8))
    movk w10, #'r', lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_FOR
    b.eq 9f
    movz w10, #('d' | ('y' << 8))
    movk w10, #'n', lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_DYN
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_4:
    ldr w9, [x0]
    movz w10, #('e' | ('l' << 8))
    movk w10, #('s' | ('e' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_ELSE
    b.eq 9f
    movz w10, #('t' | ('r' << 8))
    movk w10, #('u' | ('e' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_TRUE
    b.eq 9f
    movz w10, #('e' | ('n' << 8))
    movk w10, #('u' | ('m' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_ENUM
    b.eq 9f
    movz w10, #('i' | ('m' << 8))
    movk w10, #('p' | ('l' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_IMPL
    b.eq 9f
    movz w10, #('t' | ('y' << 8))
    movk w10, #('p' | ('e' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_TYPE
    b.eq 9f
    movz w10, #('l' | ('o' << 8))
    movk w10, #('o' | ('p' << 8)), lsl #16
    cmp w9, w10
    mov w0, #TOK_KW_LOOP
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_5:
    ldr w9, [x0]
    ldrb w10, [x0, #4]
    orr x9, x9, x10, lsl #32
    movz x10, #('a' | ('s' << 8))
    movk x10, #('y' | ('n' << 8)), lsl #16
    movk x10, #'c', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_ASYNC
    b.eq 9f
    movz x10, #('a' | ('w' << 8))
    movk x10, #('a' << 0 | ('i' << 8)), lsl #16
    movk x10, #'t', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_AWAIT
    b.eq 9f
    movz x10, #('s' | ('p' << 8))
    movk x10, #('a' | ('w' << 8)), lsl #16
    movk x10, #'n', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_SPAWN
    b.eq 9f
    movz x10, #('w' | ('h' << 8))
    movk x10, #('i' | ('l' << 8)), lsl #16
    movk x10, #'e', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_WHILE
    b.eq 9f
    movz x10, #('b' | ('r' << 8))
    movk x10, #('e' | ('a' << 8)), lsl #16
    movk x10, #'k', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_BREAK
    b.eq 9f
    movz x10, #('f' | ('a' << 8))
    movk x10, #('l' | ('s' << 8)), lsl #16
    movk x10, #'e', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_FALSE
    b.eq 9f
    movz x10, #('m' | ('a' << 8))
    movk x10, #('t' | ('c' << 8)), lsl #16
    movk x10, #'h', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_MATCH
    b.eq 9f
    movz x10, #('s' | ('c' << 8))
    movk x10, #('o' | ('p' << 8)), lsl #16
    movk x10, #'e', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_SCOPE
    b.eq 9f
    movz x10, #('t' | ('r' << 8))
    movk x10, #('a' | ('i' << 8)), lsl #16
    movk x10, #'t', lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_TRAIT
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_6:
    ldr w9, [x0]
    ldrh w10, [x0, #4]
    orr x9, x9, x10, lsl #32
    movz x10, #('r' | ('e' << 8))
    movk x10, #('t' | ('u' << 8)), lsl #16
    movk x10, #('r' | ('n' << 8)), lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_RETURN
    b.eq 9f
    movz x10, #('s' | ('t' << 8))
    movk x10, #('r' | ('u' << 8)), lsl #16
    movk x10, #('c' | ('t' << 8)), lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_STRUCT
    b.eq 9f
    movz x10, #('r' | ('e' << 8))
    movk x10, #('g' | ('i' << 8)), lsl #16
    movk x10, #('o' | ('n' << 8)), lsl #32
    cmp x9, x10
    mov w0, #TOK_KW_REGION
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_8:
    ldr x9, [x0]
    movz x10, #('r' | ('e' << 8))
    movk x10, #('a' | ('d' << 8)), lsl #16
    movk x10, #('o' | ('n' << 8)), lsl #32
    movk x10, #('l' | ('y' << 8)), lsl #48
    cmp x9, x10
    mov w0, #TOK_KW_READONLY
    b.eq 9f
    movz x10, #('c' | ('o' << 8))
    movk x10, #('n' | ('t' << 8)), lsl #16
    movk x10, #('i' | ('n' << 8)), lsl #32
    movk x10, #('u' | ('e' << 8)), lsl #48
    cmp x9, x10
    mov w0, #TOK_KW_CONTINUE
    b.eq 9f
    mov w0, #TOK_IDENT
9:
    ret

// int _rush_lex(const char *x0_src, size_t x1_len, RushToken **x2_out_toks, size_t *x3_out_cnt)
// Registers across loop:
// x19=src, x20=len, x21=pos, x22=toks_buf, x23=tok_cnt, x24=tok_cap,
// x25=saw_nl, x26=out_toks_ptr, x27=out_cnt_ptr
.globl _rush_lex
_rush_lex:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]

    mov x19, x0                 // src
    mov x20, x1                 // len
    mov x21, #0                 // pos
    mov x23, #0                 // count
    lsr x24, x20, #2
    add x24, x24, #64           // proportional initial cap (min 64)
    mov x25, #1
    lsl x25, x25, #32           // cur_line=1 (hi32) | saw_nl=0 (lo32)
    mov x26, x2                 // out_toks
    mov x27, x3                 // out_cnt

    lsl x0, x24, #5             // cap * 32
    bl _malloc
    cbz x0, .Llex_err
    mov x22, x0

    // Skip optional Unix shebang line (`#!...`), leaving '\n' so cur_line advances to 2.
    cmp x20, #2
    b.lo .Llex_next
    ldrb w9, [x19, #0]
    cmp w9, #35                 // '#'
    b.ne .Llex_next
    ldrb w9, [x19, #1]
    cmp w9, #33                 // '!'
    b.ne .Llex_next
    mov x21, #2
.Llex_shebang:
    cmp x21, x20
    b.hs .Llex_next
    ldrb w9, [x19, x21]
    cmp w9, #10                 // '\n'
    b.eq .Llex_next
    add x21, x21, #1
    b .Llex_shebang

.Llex_next:
    // Inline scalar whitespace skip with single-pass newline/line tracking
    cmp x21, x20
    b.hs .Llex_eof_emit
.Llex_ws_loop:
    ldrb w10, [x19, x21]
    cmp w10, #' '
    b.eq .Llex_ws_adv
    cmp w10, #10
    b.eq .Llex_ws_nl
    cmp w10, #9
    b.eq .Llex_ws_adv
    cmp w10, #13
    b.ne .Llex_chk_comment
.Llex_ws_adv:
    add x21, x21, #1
    cmp x21, x20
    b.lo .Llex_ws_loop
    b .Llex_eof_emit
.Llex_ws_nl:
    mov x11, #1
    add x25, x25, x11, lsl #32
    orr x25, x25, #1
    add x21, x21, #1
    cmp x21, x20
    b.lo .Llex_ws_loop
    b .Llex_eof_emit

.Llex_chk_comment:
    add x9, x21, #1
    cmp x9, x20
    b.hs .Llex_eof_chk
    ldrb w10, [x19, x21]
    cmp w10, #'/'
    b.ne .Llex_eof_chk
    ldrb w11, [x19, x9]
    cmp w11, #'/'
    b.ne .Llex_blk_cmt
    add x21, x21, #2
.Llex_line_cmt:
    cmp x21, x20
    b.hs .Llex_eof_chk
    ldrb w10, [x19, x21]
    cmp w10, #10
    b.eq .Llex_next
    add x21, x21, #1
    b .Llex_line_cmt

.Llex_blk_cmt:
    cmp w11, #'*'
    b.ne .Llex_eof_chk
    add x21, x21, #2
.Llex_bc_loop:
    add x9, x21, #1
    cmp x9, x20
    b.hs .Llex_err_free
    ldrb w10, [x19, x21]
    cmp w10, #10
    b.ne .Llex_bc_star
    mov x11, #1
    add x25, x25, x11, lsl #32
    orr x25, x25, #1
.Llex_bc_star:
    cmp w10, #'*'
    b.ne .Llex_bc_adv
    ldrb w11, [x19, x9]
    cmp w11, #'/'
    b.ne .Llex_bc_adv
    add x21, x21, #2
    b .Llex_next
.Llex_bc_adv:
    add x21, x21, #1
    b .Llex_bc_loop

.Llex_eof_chk:
    cmp x21, x20
    b.lo .Llex_token
.Llex_eof_emit:
    // Emit TOK_EOF
    mov w0, #TOK_EOF
    mov w1, #0
    add x2, x19, x21
    mov x3, #0
    bl .Lemit_tok
    str x22, [x26]
    str x23, [x27]
    mov w0, #0
    b .Llex_ret

.Llex_token:
    ldrb w9, [x19, x21]
    // Ident / Keyword [A-Za-z_]
    sub w10, w9, #'a'
    cmp w10, #25
    b.ls .Llex_ident
    sub w10, w9, #'A'
    cmp w10, #25
    b.ls .Llex_ident
    cmp w9, #'_'
    b.eq .Llex_ident

    // Number [0-9]
    sub w10, w9, #'0'
    cmp w10, #9
    b.ls .Llex_number

    // String literal "..."
    cmp w9, #'"'
    b.eq .Llex_string

    // Two-character or single-character punctuation/operators
    add x10, x21, #1
    mov w11, #0
    cmp x10, x20
    b.hs .Llex_one_ch
    ldrb w11, [x19, x10]

.Llex_one_ch:
    cmp w9, #'('
    b.ne .Lp_rparen
    mov w0, #TOK_LPAREN
    b .Lemit_punct1
.Lp_rparen:
    cmp w9, #')'
    b.ne .Lp_lbrace
    mov w0, #TOK_RPAREN
    b .Lemit_punct1
.Lp_lbrace:
    cmp w9, #'{'
    b.ne .Lp_rbrace
    mov w0, #TOK_LBRACE
    b .Lemit_punct1
.Lp_rbrace:
    cmp w9, #'}'
    b.ne .Lp_lbrack
    mov w0, #TOK_RBRACE
    b .Lemit_punct1
.Lp_lbrack:
    cmp w9, #'['
    b.ne .Lp_rbrack
    mov w0, #TOK_LBRACKET
    b .Lemit_punct1
.Lp_rbrack:
    cmp w9, #']'
    b.ne .Lp_comma
    mov w0, #TOK_RBRACKET
    b .Lemit_punct1
.Lp_comma:
    cmp w9, #','
    b.ne .Lp_semi
    mov w0, #TOK_COMMA
    b .Lemit_punct1
.Lp_semi:
    cmp w9, #';'
    b.ne .Lp_colon
    mov w0, #TOK_SEMI
    b .Lemit_punct1
.Lp_colon:
    cmp w9, #':'
    b.ne .Lp_question
    mov w0, #TOK_COLON
    b .Lemit_punct1
.Lp_question:
    cmp w9, #'?'
    b.ne .Lp_pipe
    mov w0, #TOK_QUESTION
    b .Lemit_punct1
.Lp_pipe:
    cmp w9, #'|'
    b.ne .Lp_plus
    cmp w11, #'|'
    b.eq .Lemit_or
    cmp w11, #'='
    mov w0, #TOK_PIPE_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_PIPE
    b .Lemit_punct1
.Lemit_or:
    mov w0, #TOK_OR
    b .Lemit_punct2
.Lp_plus:
    cmp w9, #'+'
    b.ne .Lp_minus
    cmp w11, #'='
    mov w0, #TOK_PLUS_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_PLUS
    b .Lemit_punct1
.Lp_minus:
    cmp w9, #'-'
    b.ne .Lp_star
    cmp w11, #'='
    mov w0, #TOK_MINUS_EQ
    b.eq .Lemit_punct2
    cmp w11, #'>'
    mov w0, #TOK_ARROW
    b.eq .Lemit_punct2
    mov w0, #TOK_MINUS
    b .Lemit_punct1
.Lp_star:
    cmp w9, #'*'
    b.ne .Lp_slash
    cmp w11, #'='
    mov w0, #TOK_STAR_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_STAR
    b .Lemit_punct1
.Lp_slash:
    cmp w9, #'/'
    b.ne .Lp_pct
    cmp w11, #'='
    mov w0, #TOK_SLASH_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_SLASH
    b .Lemit_punct1
.Lp_pct:
    cmp w9, #'%'
    b.ne .Lp_eq
    cmp w11, #'='
    mov w0, #TOK_PERCENT_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_PERCENT
    b .Lemit_punct1
.Lp_eq:
    cmp w9, #'='
    b.ne .Lp_bang
    cmp w11, #'='
    mov w0, #TOK_EQEQ
    b.eq .Lemit_punct2
    cmp w11, #'>'
    mov w0, #TOK_FAT_ARROW
    b.eq .Lemit_punct2
    mov w0, #TOK_EQ
    b .Lemit_punct1
.Lp_bang:
    cmp w9, #'!'
    b.ne .Lp_lt
    cmp w11, #'='
    mov w0, #TOK_NEQ
    b.eq .Lemit_punct2
    mov w0, #TOK_BANG
    b .Lemit_punct1
.Lp_lt:
    cmp w9, #'<'
    b.ne .Lp_gt
    cmp w11, #'='
    mov w0, #TOK_LE
    b.eq .Lemit_punct2
    cmp w11, #'<'
    b.ne 1f
    add x13, x21, #2
    cmp x13, x20
    b.hs 2f
    ldrb w12, [x19, x13]
    cmp w12, #'='
    b.ne 2f
    mov w0, #TOK_SHL_EQ
    b .Lemit_punct3
2:
    mov w0, #TOK_SHL
    b .Lemit_punct2
1:
    mov w0, #TOK_LT
    b .Lemit_punct1
.Lp_gt:
    cmp w9, #'>'
    b.ne .Lp_amp
    cmp w11, #'='
    mov w0, #TOK_GE
    b.eq .Lemit_punct2
    cmp w11, #'>'
    b.ne 1f
    add x13, x21, #2
    cmp x13, x20
    b.hs 2f
    ldrb w12, [x19, x13]
    cmp w12, #'='
    b.ne 2f
    mov w0, #TOK_SHR_EQ
    b .Lemit_punct3
2:
    mov w0, #TOK_SHR
    b .Lemit_punct2
1:
    mov w0, #TOK_GT
    b .Lemit_punct1
.Lp_amp:
    cmp w9, #'&'
    b.ne .Lp_caret
    cmp w11, #'&'
    mov w0, #TOK_AND
    b.eq .Lemit_punct2
    cmp w11, #'='
    mov w0, #TOK_AMP_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_AMP
    b .Lemit_punct1
.Lp_caret:
    cmp w9, #'^'
    b.ne .Lp_dot
    cmp w11, #'='
    mov w0, #TOK_CARET_EQ
    b.eq .Lemit_punct2
    mov w0, #TOK_CARET
    b .Lemit_punct1
.Lp_dot:
    cmp w9, #'.'
    b.ne .Lp_tilde
    cmp w11, #'.'
    b.ne 1f
    add x13, x21, #2
    cmp x13, x20
    b.hs 2f
    ldrb w12, [x19, x13]
    cmp w12, #'='
    b.ne 2f
    mov w0, #TOK_DOTDOT_EQ
    b .Lemit_punct3
2:
    mov w0, #TOK_DOTDOT
    b .Lemit_punct2
1:
    mov w0, #TOK_DOT
    b .Lemit_punct1
.Lp_tilde:
    cmp w9, #'~'
    b.ne .Llex_err_free
    mov w0, #TOK_TILDE
    b .Lemit_punct1

.Lemit_punct1:
    mov w1, #1
    add x2, x19, x21
    mov x3, #0
    add x21, x21, #1
    b .Lemit_tok_next

.Lemit_punct2:
    mov w1, #2
    add x2, x19, x21
    mov x3, #0
    add x21, x21, #2
    b .Lemit_tok_next

.Lemit_punct3:
    mov w1, #3
    add x2, x19, x21
    mov x3, #0
    add x21, x21, #3
    b .Lemit_tok_next

.Llex_string:
    add x9, x21, #1             // start of chars
    mov x10, x9                 // cur
    mov x12, #0                 // raw newlines inside literal
.Lstr_loop:
    cmp x10, x20
    b.hs .Llex_err_free
    ldrb w11, [x19, x10]
    cmp w11, #'"'
    b.eq .Lstr_end
    cmp w11, #'\\'
    b.ne .Lstr_chk_nl
    add x10, x10, #1
    cmp x10, x20
    b.hs .Llex_err_free
    ldrb w11, [x19, x10]
    cmp w11, #'\n'
    cinc x12, x12, eq
    add x10, x10, #1
    b .Lstr_loop
.Lstr_chk_nl:
    cmp w11, #'\n'
    cinc x12, x12, eq
    add x10, x10, #1
    b .Lstr_loop
.Lstr_end:
    mov w0, #TOK_STRING
    sub x1, x10, x9             // len (w1)
    add x2, x19, x9             // ptr
    mov x3, #0
    add x21, x10, #1            // advance past closing quote
    cmp x23, x24
    b.hs 1f
    add x9, x22, x23, lsl #5
    str w0, [x9, #TOK_KIND_OFF]
    str w1, [x9, #TOK_LEN_OFF]
    str x2, [x9, #TOK_PTR_OFF]
    str x3, [x9, #TOK_VAL_OFF]
    str x25, [x9, #TOK_EXTRA_OFF]
    bic x25, x25, #1
    add x23, x23, #1
    add x25, x25, x12, lsl #32
    b .Llex_next
1:
    str x12, [sp, #96]
    bl .Lemit_tok
    ldr x12, [sp, #96]
    add x25, x25, x12, lsl #32
    b .Llex_next

// Optimized ident: first check for single-char identifiers using direct comparison
// then fall through to NEON scan for multi-char ids
.Llex_ident:
    // Fast path: if the first char after ' looks like it could be a single char ident
    ldrb w10, [x19, x21]
    // Common single-char tokens that start ident: _ already handled earlier
    // Check if next char is alphanumeric or underscore
    cmp w10, #'_'
    beq .Llex_one_char_ident    // underscore is always an ident
    // Check if it's a letter (a-z, A-Z)
    sub w11, w10, #'a'
    cmp w11, #25
    b.ls .Llex_one_char_ident   // a-z -> single char ident (likely operator or short ident)
    sub w11, w10, #'A'
    cmp w11, #25
    b.ls .Llex_one_char_ident   // A-Z -> single char ident
    // Not a single char, fall through to NEON scan
    mov x0, x19
    mov x1, x20
    add x2, x21, #1
    bl _rush_simd_scan_ident
    mov x28, x0                 // end
    add x0, x19, x21            // ptr
    sub x1, x28, x21            // tok_len
    bl .Lkw_lookup              // w0 = kind (preserves x1)
    cmp w0, #TOK_IDENT
    b.ne .Llex_kw_emit
    str x1, [sp, #96]
    add x0, x19, x21
    bl _rush_crc32_hash
    mov x3, x0                  // TOK_VAL_OFF = CRC32 hash
    mov w0, #TOK_IDENT
    ldr x1, [sp, #96]
    add x2, x19, x21
    mov x21, x28
    b .Lemit_tok_next
.Llex_one_char_ident:
    // Single character identifier (or operator that looks like one)
    // e.g. after a backtick or in certain contexts
    // Just emit as ident with length 1
    mov w1, #1
    add x2, x19, x21
    mov x3, #0
    add x21, x21, #1
    b .Lemit_tok_next

.Llex_number:
    mov x9, x21                 // cur
    add x14, x21, #1
    cmp x14, x20
    b.hs .Lnum_dec
    ldrb w12, [x19, x21]
    cmp w12, #'0'
    b.ne .Lnum_dec
    ldrb w12, [x19, x14]
    orr w15, w12, #0x20
    cmp w15, #'x'
    b.eq .Lnum_hex
    cmp w15, #'b'
    b.ne .Lnum_dec
    // Binary integer literal: 0b[01_]+
    add x9, x21, #2
    mov x10, #0
    mov x14, #0                 // digit count
.Lnum_bin_loop:
    cmp x9, x20
    b.hs .Lnum_rad_done
    ldrb w12, [x19, x9]
    cmp w12, #'_'
    b.eq 1f
    sub w13, w12, #'0'
    cmp w13, #1
    b.hi .Lnum_rad_done
    lsl x10, x10, #1
    orr x10, x10, x13
    add x14, x14, #1
1:
    add x9, x9, #1
    b .Lnum_bin_loop

.Lnum_hex:
    // Hexadecimal integer literal: 0x[0-9a-fA-F_]+
    add x9, x21, #2
    mov x10, #0
    mov x14, #0                 // digit count
.Lnum_hex_loop:
    cmp x9, x20
    b.hs .Lnum_rad_done
    ldrb w12, [x19, x9]
    cmp w12, #'_'
    b.eq 3f
    sub w13, w12, #'0'
    cmp w13, #9
    b.ls 2f
    orr w15, w12, #0x20
    sub w13, w15, #'a'
    cmp w13, #5
    b.hi .Lnum_rad_done
    add w13, w13, #10
2:
    lsl x10, x10, #4
    orr x10, x10, x13
    add x14, x14, #1
3:
    add x9, x9, #1
    b .Lnum_hex_loop

.Lnum_rad_done:
    cbz x14, .Llex_err_free
    b .Lnum_int_done

.Lnum_dec:
    mov x10, #0                 // int accum
    mov x11, #10
.Lnum_int_loop:
    cmp x9, x20
    b.hs .Lnum_int_done
    ldrb w12, [x19, x9]
    cmp w12, #'_'
    beq .Lnum_skip
    // normal digit path
    sub w13, w12, #'0'
    cmp w13, #9
    b.hs .Lnum_chk_dot
    mul x10, x10, x11
    add x10, x10, w13
    add x9, x9, #1
    b .Lnum_int_loop
.Lnum_skip:
    add x9, x9, #1
    b .Lnum_int_loop
.Lnum_chk_dot:
    cmp w12, #'.'
    b.ne .Lnum_chk_int_exp
    add x14, x9, #1
    cmp x14, x20
    b.hs .Lnum_int_done
    ldrb w15, [x19, x14]
    sub w15, w15, #'0'
    cmp w15, #9
    b.hi .Lnum_int_done
    // Float literal: scan remaining digits + optional exponent
    mov x9, x14
.Lnum_frac_loop:
    cmp x9, x20
    b.hs .Lnum_parse_f64
    ldrb w12, [x19, x9]
    cmp w12, #'_'
    b.ne 1f
    add x9, x9, #1
    b .Lnum_frac_loop
1:
    sub w13, w12, #'0'
    cmp w13, #9
    b.hi .Lnum_chk_frac_exp
    add x9, x9, #1
    b .Lnum_frac_loop
.Lnum_chk_int_exp:
    mov w15, #0
    b .Lnum_try_exp
.Lnum_chk_frac_exp:
    mov w15, #1
.Lnum_try_exp:
    orr w13, w12, #0x20
    cmp w13, #'e'
    b.ne .Lnum_exp_fail
    add x14, x9, #1
    cmp x14, x20
    b.hs .Lnum_exp_fail
    ldrb w12, [x19, x14]
    cmp w12, #'+'
    b.eq 0f
    cmp w12, #'-'
    b.ne 1f
0:
    add x14, x14, #1
1:
    cmp x14, x20
    b.hs .Lnum_exp_fail
    ldrb w12, [x19, x14]
    sub w13, w12, #'0'
    cmp w13, #9
    b.hi .Lnum_exp_fail
    mov x9, x14
.Lnum_exp_loop:
    cmp x9, x20
    b.hs .Lnum_parse_f64
    ldrb w12, [x19, x9]
    cmp w12, #'_'
    b.eq 2f
    sub w13, w12, #'0'
    cmp w13, #9
    b.hi .Lnum_parse_f64
2:
    add x9, x9, #1
    b .Lnum_exp_loop
.Lnum_exp_fail:
    cbnz w15, .Lnum_parse_f64
    b .Lnum_int_done
.Lnum_parse_f64:
    sub x28, x9, x21            // slen
    cmp x28, #63
    b.hi .Llex_err_free
    sub sp, sp, #80
    mov x10, #0
    mov x11, #0
.Lnum_copy_f64:
    cmp x10, x28
    b.hs .Lnum_copy_done
    add x12, x21, x10
    ldrb w13, [x19, x12]
    cmp w13, #'_'
    b.eq 1f
    strb w13, [sp, x11]
    add x11, x11, #1
1:
    add x10, x10, #1
    b .Lnum_copy_f64
.Lnum_copy_done:
    strb wzr, [sp, x11]
    mov x0, sp
    mov x1, #0
    bl _strtod
    add sp, sp, #80
    fmov x3, d0                 // f64 bit pattern
    mov w0, #TOK_FLOAT
    mov w1, w28
    add x2, x19, x21
    add x21, x21, x28
    b .Lemit_tok_next

.Lnum_int_done:
    mov w0, #TOK_INT
    sub x1, x9, x21
    add x2, x19, x21
    mov x3, x10
    mov x21, x9
    b .Lemit_tok_next

// Inline zero-spill token emit fast path -> jumps to .Llex_next
.Lemit_tok_next:
    cmp x23, x24
    b.hs .Lemit_grow_next
    add x9, x22, x23, lsl #5
    str w0, [x9, #TOK_KIND_OFF]
    str w1, [x9, #TOK_LEN_OFF]
    str x2, [x9, #TOK_PTR_OFF]
    str x3, [x9, #TOK_VAL_OFF]
    str x25, [x9, #TOK_EXTRA_OFF]
    bic x25, x25, #1
    add x23, x23, #1
    b .Llex_next
.Lemit_grow_next:
    str w0, [sp, #96]
    str w1, [sp, #100]
    str x2, [sp, #104]
    mov x28, x3
    lsl x24, x24, #1
    mov x0, x22
    lsl x1, x24, #5
    bl _realloc
    cbz x0, .Llex_err_free
    mov x22, x0
    ldr w0, [sp, #96]
    ldr w1, [sp, #100]
    ldr x2, [sp, #104]
    mov x3, x28
    add x9, x22, x23, lsl #5
    str w0, [x9, #TOK_KIND_OFF]
    str w1, [x9, #TOK_LEN_OFF]
    str x2, [x9, #TOK_PTR_OFF]
    str x3, [x9, #TOK_VAL_OFF]
    str x25, [x9, #TOK_EXTRA_OFF]
    bic x25, x25, #1
    add x23, x23, #1
    b .Llex_next

// static void emit_tok(w0=kind, w1=len, x2=ptr, x3=val_or_hash) using x22..x25 (for EOF / str overflow)
.Lemit_tok:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x28, [sp, #32]
    mov w19, w0
    mov w20, w1
    mov x21, x2
    mov x28, x3

    cmp x23, x24
    b.lo .Let_write
    lsl x24, x24, #1
    mov x0, x22
    lsl x1, x24, #5
    bl _realloc
    cbnz x0, 9f
    // The previous allocation survives realloc failure. Abort before
    // the next token can use the inflated capacity on that allocation.
    ldp x21, x28, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    b .Llex_err_free
9:
    mov x22, x0
.Let_write:
    add x9, x22, x23, lsl #5
    str w19, [x9, #TOK_KIND_OFF]
    str w20, [x9, #TOK_LEN_OFF]
    str x21, [x9, #TOK_PTR_OFF]
    str x28, [x9, #TOK_VAL_OFF]
    str x25, [x9, #TOK_EXTRA_OFF] // writes saw_nl (lo32) + line (hi32)
    bic x25, x25, #1            // consume saw_nl, preserve cur_line
    add x23, x23, #1
    ldp x21, x28, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.Llex_err_free:
    mov x0, x22
    bl _free
.Llex_err:
    mov w0, #-1
.Llex_ret:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
