// x0 = identifier, x1 = byte length. Load exactly that width, including
// at the end of a mapping. Keep the length for the caller's hash path.
#define PAIR(a,b) ((a) | ((b) << 8))
.macro keyword
    movz w10, #$1
    .if $0 >= 3
        movk w10, #$2, lsl #16
    .endif
    .if $0 >= 5
        movk x10, #$3, lsl #32
        .if $0 == 8
            movk x10, #$4, lsl #48
        .endif
        cmp x9, x10
    .else
        cmp w9, w10
    .endif
    mov w0, #$5
    b.eq 9f
.endm

#define KW_2(k,a,b) keyword 2,PAIR(a,b),0,0,0,k
#define KW_3(k,a,b,c) keyword 3,PAIR(a,b),c,0,0,k
#define KW_4(k,a,b,c,d) keyword 4,PAIR(a,b),PAIR(c,d),0,0,k
#define KW_5(k,a,b,c,d,e) keyword 5,PAIR(a,b),PAIR(c,d),e,0,k
#define KW_6(k,a,b,c,d,e,f) keyword 6,PAIR(a,b),PAIR(c,d),PAIR(e,f),0,k
#define KW_8(k,a,b,c,d,e,f,g,h) keyword 8,PAIR(a,b),PAIR(c,d),PAIR(e,f),PAIR(g,h),k

.Lkw_lookup:
    cmp x1, #2
    b.lo .Lkw_ident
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
.Lkw_ident:
    mov w0, #TOK_IDENT
    ret

.macro kw_first mask
    and w10, w9, #0xFF
    sub w10, w10, #'a'
    cmp w10, #25
    b.hi .Lkw_ident
    movz w11, #((\mask) & 0xFFFF)
    .if ((\mask) >> 16) != 0
        movk w11, #((\mask) >> 16), lsl #16
    .endif
    lsr w11, w11, w10
    tbz w11, #0, .Lkw_ident
.endm

// Derive each first-letter filter from the same bytes as the comparison.
// No table reads or mask maintenance when adding a reserved word.
#define LEX_GROUP(n) .set .Lkw_mask_##n,0
#define LEX_WORD(n,k,a,...) .set .Lkw_mask_##n,.Lkw_mask_##n | (1 << ((a) - 'a'))
#define LEX_END()
#include "words.inc"
#undef LEX_GROUP
#undef LEX_WORD
#undef LEX_END

.macro kw_load n,mask
    .if \n == 8
        ldr x9, [x0]
    .elseif \n >= 4
        ldr w9, [x0]
        .if \n == 5
            ldrb w10, [x0, #4]
            orr x9, x9, x10, lsl #32
        .elseif \n == 6
            ldrh w10, [x0, #4]
            orr x9, x9, x10, lsl #32
        .endif
    .else
        ldrh w9, [x0]
        .if \n == 3
            ldrb w10, [x0, #2]
            orr w9, w9, w10, lsl #16
        .endif
    .endif
    kw_first \mask
.endm
.macro kw_end
    mov w0, #TOK_IDENT
9:
    ret
.endm
#define LEX_GROUP(n) .Lkw_##n: kw_load n,.Lkw_mask_##n
#define LEX_WORD(n,k,...) KW_##n(k,__VA_ARGS__)
#define LEX_END() kw_end
#include "words.inc"
#undef LEX_GROUP
#undef LEX_WORD
#undef LEX_END

#undef KW_8
#undef KW_6
#undef KW_5
#undef KW_4
#undef KW_3
#undef KW_2
#undef PAIR
