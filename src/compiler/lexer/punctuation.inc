// w9 is the current byte, w11 the next byte or zero at the end of input.
.macro lex_head byte
    cmp w9, #\byte
    b.ne 9f
.endm
.macro lex_one kind
    mov w0, #\kind
    b .Lemit_punct1
9:
.endm
.macro lex_pair byte,kind
    cmp w11, #\byte
    mov w0, #\kind
    b.eq .Lemit_punct2
.endm
.macro lex_chain byte,kind,last,extended
    cmp w11, #\byte
    b.ne 8f
    add x13, x21, #2
    cmp x13, x20
    b.hs 7f
    ldrb w12, [x19, x13]
    cmp w12, #\last
    b.ne 7f
    mov w0, #\extended
    b .Lemit_punct3
7:
    mov w0, #\kind
    b .Lemit_punct2
8:
.endm
#define LEX_HEAD(a) lex_head a
#define LEX_ONE(k,p) lex_one k
#define LEX_PAIR(b,k,p) lex_pair b,k
#define LEX_CHAIN(b,k,p,c,t,q) lex_chain b,k,c,t
#include "operators.inc"
#undef LEX_CHAIN
#undef LEX_PAIR
#undef LEX_ONE
#undef LEX_HEAD
    b .Llex_err_free
