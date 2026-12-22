#include "defs.inc"
#include "lexer/literals.inc"
.section __TEXT,__text,regular,pure_instructions
.p2align 2
#include "lexer/keywords.inc"

// Shared token layout for punctuation, identifiers, numbers, strings and EOF.
// x25 packs saw_nl in bit zero and the one-based line in the high word.
.macro store_token
    add x9, x22, x23, lsl #5
    str w0, [x9, #TOK_KIND_OFF]
    str w1, [x9, #TOK_LEN_OFF]
    str x2, [x9, #TOK_PTR_OFF]
    str x3, [x9, #TOK_VAL_OFF]
    str x25, [x9, #TOK_EXTRA_OFF]
    bic x25, x25, #1
    add x23, x23, #1
.endm

// int _rush_lex(src, len, out_tokens, out_count)
// x19 source, x20 length, x21 cursor, x22 tokens, x23 count, x24 capacity,
// x26 and x27 output pointers. SIMD scanning belongs to kernels/simd.S.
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
    // Token lengths and source lines must fit the public 32-bit fields.
    lsr x9, x20, #32
    cbnz x9, .Llex_err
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

    // String literal "\""
    cmp w9, #LEX_QUOTE
    b.eq .Llex_string

    // Read the second byte only when present. A chain guards its third.
    add x10, x21, #1
    mov w11, #0
    cmp x10, x20
    b.hs .Llex_one_ch
    ldrb w11, [x19, x10]

.Llex_one_ch:
#include "lexer/punctuation.inc"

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
.macro lex_string_read
    cmp x10, x20
    b.hs .Llex_err_free
    ldrb w11, [x19, x10]
    add x10, x10, #1
.endm
.macro lex_string_end byte, label
    cmp w11, #\byte
    b.eq \label
.endm
.macro lex_string_plain byte, label
    cmp w11, #\byte
    b.ne \label
.endm
.macro lex_string_save
.endm
.macro lex_string_append
    cmp w11, #10
    cinc x12, x12, eq
.endm
.macro lex_string_repeat label
    b \label
.endm
#include "lexer/quoted.inc"
    mov w0, #TOK_STRING
    sub x1, x10, x9
    sub x1, x1, #1              // exclude closing quote
    add x2, x19, x9             // ptr
    mov x3, #0
    mov x21, x10
    cmp x23, x24
    b.hs 1f
    store_token
    add x25, x25, x12, lsl #32
    b .Llex_next
1:
    str x12, [sp, #96]
    bl .Lemit_tok
    ldr x12, [sp, #96]
    add x25, x25, x12, lsl #32
    b .Llex_next

.Llex_ident:
    add x28, x21, #1
    cmp x28, x20
    b.hs .Llex_ident1
    ldrb w10, [x19, x28]
    sub w11, w10, #'a'
    cmp w11, #25
    b.ls .Llex_ident_long
    sub w11, w10, #'A'
    cmp w11, #25
    b.ls .Llex_ident_long
    sub w11, w10, #'0'
    cmp w11, #9
    b.ls .Llex_ident_long
    cmp w10, #'_'
    b.eq .Llex_ident_long
.Llex_ident1:
#ifdef RUSH_CROSS_X64
    add x0, x19, x21
    mov x1, #1
    bl _rush_crc32_hash
    mov x3, x0
#else
    // Inline exact _rush_crc32_hash for 1-byte identifier (never a keyword)
    mvn w10, wzr
    movz x11, #0x79B9
    movk x11, #0x9E37, lsl #16
    eor x11, x11, #1
    crc32cx w10, w10, x11
    ldrb w12, [x19, x21]
    crc32cb w10, w10, w12
    mvn w3, w10
    orr x3, x3, x3, lsl #32
#endif
    mov w0, #TOK_IDENT
    mov x1, #1
    add x2, x19, x21
    mov x21, x28
    b .Lemit_tok_next
.Llex_ident_long:
    mov x0, x19
    mov x1, x20
    add x2, x21, #2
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
.Llex_kw_emit:
    add x2, x19, x21
    mov x3, #0
    mov x21, x28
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
.macro lex_radix_prefix suffix, base, shift
    cmp w15, #\suffix
    b.eq .Lnum_radix_\base
.endm
    lex_radices lex_radix_prefix
    b .Lnum_dec

.macro lex_radix_body suffix, base, shift
.Lnum_radix_\base:
    add x9, x21, #2
    mov x10, #0
    mov x14, #0                 // separators do not count as digits
1:  cmp x9, x20
    b.hs .Lnum_rad_done
    ldrb w12, [x19, x9]
    cmp w12, #LEX_SEPARATOR
    b.eq 3f
    sub w13, w12, #'0'
    cmp w13, #9
    .if \base == 16
        b.ls 2f
        orr w15, w12, #0x20
        sub w13, w15, #'a'
        cmp w13, #5
        b.hi .Lnum_rad_done
        add w13, w13, #10
    .else
        b.hi .Lnum_rad_done
        cmp w13, #\base
        b.hs .Llex_err_free
    .endif
2:  lsl x10, x10, #\shift
    orr x10, x10, x13
    add x14, x14, #1
3:  add x9, x9, #1
    b 1b
.endm
    lex_radices lex_radix_body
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
    cmp w12, #LEX_SEPARATOR
    b.ne 1f
    add x9, x9, #1
    b .Lnum_int_loop
1:
    sub w13, w12, #'0'
    cmp w13, #9
    b.hi .Lnum_chk_dot
    madd x10, x10, x11, x13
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
    cmp w12, #LEX_SEPARATOR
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
    cmp w13, #LEX_EXPONENT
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
    cmp w12, #LEX_SEPARATOR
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
    cmp x28, #LEX_FLOAT_MAX
    b.hi .Llex_err_free
#ifndef RUSH_CROSS_X64
    // Exact IEEE-754 fast path for decimal literals without exponent (<= 15 digits).
    // Both significand and 10^frac fit exactly in binary64 (< 2^53), so fdiv matches strtod.
    cmp x28, #20
    b.hi .Lnum_strtod_fallback
    mov x10, #0                 // significand
    mov x11, #0                 // total digits
    mov x12, #0                 // frac digits
    mov x13, #0                 // offset 0..slen
    mov w14, #0                 // seen_dot
    mov x17, #10
.Lnum_fast_loop:
    cmp x13, x28
    b.hs .Lnum_fast_done
    add x15, x21, x13
    ldrb w16, [x19, x15]
    add x13, x13, #1
    cmp w16, #LEX_SEPARATOR
    b.eq .Lnum_fast_loop
    cmp w16, #'.'
    b.ne 1f
    mov w14, #1
    b .Lnum_fast_loop
1:
    sub w15, w16, #'0'
    cmp w15, #9
    b.hi .Lnum_strtod_fallback
    madd x10, x10, x17, x15
    add x11, x11, #1
    add x12, x12, x14
    b .Lnum_fast_loop
.Lnum_fast_done:
    cmp x11, #15
    b.hi .Lnum_strtod_fallback
    cmp x12, #15
    b.hi .Lnum_strtod_fallback
    scvtf d0, x10
    adrp x13, .Lpow10_f64@PAGE
    add x13, x13, .Lpow10_f64@PAGEOFF
    ldr d1, [x13, x12, lsl #3]
    fdiv d0, d0, d1
    fmov x3, d0
    b .Lnum_emit_f64
.Lnum_strtod_fallback:
#endif
    sub sp, sp, #80
    mov x10, #0
    mov x11, #0
.Lnum_copy_f64:
    cmp x10, x28
    b.hs .Lnum_copy_done
    add x12, x21, x10
    ldrb w13, [x19, x12]
    cmp w13, #LEX_SEPARATOR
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
.Lnum_emit_f64:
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

// No spills on ordinary tokens. All growth goes through one cold path.
.Lemit_tok_next:
    cmp x23, x24
    b.hs .Lemit_grow_next
    store_token
    b .Llex_next
.Lemit_grow_next:
    bl .Lemit_tok
    b .Llex_next

.Lemit_tok:
    cmp x23, x24
    b.lo .Let_write
    // Doubling capacity and multiplying by TOK_SIZE must not wrap.
    lsr x9, x24, #58
    cbnz x9, .Llex_err_free
    stp x0, x1, [sp, #-48]!
    stp x2, x3, [sp, #16]
    str x30, [sp, #32]
    mov x0, x22
    lsl x1, x24, #6
    bl _realloc
    mov x9, x0
    ldr x30, [sp, #32]
    ldp x2, x3, [sp, #16]
    ldp x0, x1, [sp], #48
    cbz x9, .Llex_err_free
    mov x22, x9
    lsl x24, x24, #1
.Let_write:
    store_token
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

#ifndef RUSH_CROSS_X64
.section __TEXT,__const
.p2align 3
.Lpow10_f64:
    .double 1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7
    .double 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15
#endif
