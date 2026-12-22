// Test the lexer independently of the parser. Dense punctuation forces
// buffer growth before the keyword, comment and literal tests.
#include "../../src/compiler/defs.inc"
.section __TEXT,__const
Lsource:
    .rept 256
    .ascii "x+"
    .endr
Ledge:
    .ascii "fn if in as is let mut for dyn else true enum impl type loop "
    .ascii "async await spawn while break false match scope trait "
    .ascii "return struct region readonly continue continued "
    .ascii "( ) { } [ ] , ; : ? | || |= + += - -= -> * *= / /= % %= "
    .ascii "= == => ! != < <= << <<= > >= >> >>= & && &= ^ ^= . .. ..= ~ "
LedgeEnd:
    .ascii "/* comment\n */ 0xfF && 1_9.0e+1 // line\n\"a\nb\" END"
Lend:
Lkinds:
    .rept 256
    .byte TOK_IDENT,TOK_PLUS
    .endr
    .byte TOK_KW_FN,TOK_KW_IF,TOK_KW_IN,TOK_KW_AS,TOK_KW_IS
    .byte TOK_KW_LET,TOK_KW_MUT,TOK_KW_FOR,TOK_KW_DYN
    .byte TOK_KW_ELSE,TOK_KW_TRUE,TOK_KW_ENUM,TOK_KW_IMPL,TOK_KW_TYPE,TOK_KW_LOOP
    .byte TOK_KW_ASYNC,TOK_KW_AWAIT,TOK_KW_SPAWN,TOK_KW_WHILE,TOK_KW_BREAK
    .byte TOK_KW_FALSE,TOK_KW_MATCH,TOK_KW_SCOPE,TOK_KW_TRAIT
    .byte TOK_KW_RETURN,TOK_KW_STRUCT,TOK_KW_REGION,TOK_KW_READONLY
    .byte TOK_KW_CONTINUE,TOK_IDENT
    .byte TOK_LPAREN,TOK_RPAREN,TOK_LBRACE,TOK_RBRACE,TOK_LBRACKET,TOK_RBRACKET
    .byte TOK_COMMA,TOK_SEMI,TOK_COLON,TOK_QUESTION,TOK_PIPE,TOK_OR,TOK_PIPE_EQ
    .byte TOK_PLUS,TOK_PLUS_EQ,TOK_MINUS,TOK_MINUS_EQ,TOK_ARROW,TOK_STAR,TOK_STAR_EQ
    .byte TOK_SLASH,TOK_SLASH_EQ,TOK_PERCENT,TOK_PERCENT_EQ,TOK_EQ,TOK_EQEQ,TOK_FAT_ARROW
    .byte TOK_BANG,TOK_NEQ,TOK_LT,TOK_LE,TOK_SHL,TOK_SHL_EQ,TOK_GT,TOK_GE,TOK_SHR,TOK_SHR_EQ
    .byte TOK_AMP,TOK_AND,TOK_AMP_EQ,TOK_CARET,TOK_CARET_EQ,TOK_DOT,TOK_DOTDOT,TOK_DOTDOT_EQ,TOK_TILDE
    .byte TOK_INT,TOK_AND,TOK_FLOAT,TOK_STRING,TOK_IDENT,TOK_EOF
LkindsEnd:
.text
.p2align 2
.globl _main
_main:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #48]
    mov w19, #1
    adrp x0, Lsource@PAGE
    add x0, x0, Lsource@PAGEOFF
    mov x1, #(Lend-Lsource)
    add x2, sp, #32
    add x3, sp, #40
    bl _rush_lex
    cbnz w0, Ldone
    ldp x20, x9, [sp, #32]
    cmp x9, #(LkindsEnd-Lkinds)
    b.ne Lrelease
    adrp x10, Lkinds@PAGE
    add x10, x10, Lkinds@PAGEOFF
    mov x11, x20
1:  ldrb w12, [x10], #1
    ldr w13, [x11, #TOK_KIND_OFF]
    cmp w13, w12
    b.ne Lrelease
    add x11, x11, #TOK_SIZE
    subs x9, x9, #1
    b.ne 1b
    ldur x9, [x11, #(TOK_VAL_OFF-6*TOK_SIZE)]
    cmp x9, #255
    b.ne Lrelease
    ldur d0, [x11, #(TOK_VAL_OFF-4*TOK_SIZE)]
    mov x9, #190
    scvtf d1, x9
    fcmp d0, d1
    b.ne Lrelease
    ldur w9, [x11, #(TOK_LINE_OFF-2*TOK_SIZE)]
    cmp w9, #4
    b.ne Lrelease
    mov w19, #0
Lrelease:
    mov x0, x20
    bl _free
    cbnz w19, Ldone

    // End every prefix of the spelling fixture at an unreadable page.
    // The empty input starts on the guard itself. No sentinel is provided.
    mov w19, #1
    bl _getpagesize
    mov w21, w0
    cmp x21, #(LedgeEnd-Ledge)
    b.lo Ldone
    mov x0, #0
    lsl x1, x21, #1
    mov w2, #0
    mov w3, #0x1002
    mov w4, #-1
    mov x5, #0
    bl _mmap
    cmn x0, #1
    b.eq Ldone
    mov x20, x0
    mov x1, x21
    mov w2, #3
    bl _mprotect
    cbnz w0, Lunmap
    mov x22, #0
Lprefix:
    add x0, x20, x21
    sub x0, x0, x22
    adrp x1, Ledge@PAGE
    add x1, x1, Ledge@PAGEOFF
    mov x2, x22
    bl _memcpy
    mov x1, x22
    add x2, sp, #32
    add x3, sp, #40
    bl _rush_lex
    cbnz w0, Lunmap
    ldr x0, [sp, #32]
    bl _free
    add x22, x22, #1
    cmp x22, #(LedgeEnd-Ledge)
    b.ls Lprefix
    mov w19, #0
Lunmap:
    mov x0, x20
    lsl x1, x21, #1
    bl _munmap
    orr w19, w19, w0
Ldone:
    mov w0, w19
    ldp x21, x22, [sp, #48]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
