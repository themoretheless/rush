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

.Lkw_2:
    ldrh w9, [x0]
    kw_first 0x121
    KW_2(TOK_KW_FN,'f','n')
    KW_2(TOK_KW_IF,'i','f')
    KW_2(TOK_KW_IN,'i','n')
    KW_2(TOK_KW_AS,'a','s')
    KW_2(TOK_KW_IS,'i','s')
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_3:
    ldrh w9, [x0]
    ldrb w10, [x0, #2]
    orr w9, w9, w10, lsl #16
    kw_first 0x1828
    KW_3(TOK_KW_LET,'l','e','t')
    KW_3(TOK_KW_MUT,'m','u','t')
    KW_3(TOK_KW_FOR,'f','o','r')
    KW_3(TOK_KW_DYN,'d','y','n')
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_4:
    ldr w9, [x0]
    kw_first 0x80910
    KW_4(TOK_KW_ELSE,'e','l','s','e')
    KW_4(TOK_KW_TRUE,'t','r','u','e')
    KW_4(TOK_KW_ENUM,'e','n','u','m')
    KW_4(TOK_KW_IMPL,'i','m','p','l')
    KW_4(TOK_KW_TYPE,'t','y','p','e')
    KW_4(TOK_KW_LOOP,'l','o','o','p')
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_5:
    ldr w9, [x0]
    ldrb w10, [x0, #4]
    orr x9, x9, x10, lsl #32
    kw_first 0x4C1023
    KW_5(TOK_KW_ASYNC,'a','s','y','n','c')
    KW_5(TOK_KW_AWAIT,'a','w','a','i','t')
    KW_5(TOK_KW_SPAWN,'s','p','a','w','n')
    KW_5(TOK_KW_WHILE,'w','h','i','l','e')
    KW_5(TOK_KW_BREAK,'b','r','e','a','k')
    KW_5(TOK_KW_FALSE,'f','a','l','s','e')
    KW_5(TOK_KW_MATCH,'m','a','t','c','h')
    KW_5(TOK_KW_SCOPE,'s','c','o','p','e')
    KW_5(TOK_KW_TRAIT,'t','r','a','i','t')
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_6:
    ldr w9, [x0]
    ldrh w10, [x0, #4]
    orr x9, x9, x10, lsl #32
    kw_first 0x60000
    KW_6(TOK_KW_RETURN,'r','e','t','u','r','n')
    KW_6(TOK_KW_STRUCT,'s','t','r','u','c','t')
    KW_6(TOK_KW_REGION,'r','e','g','i','o','n')
    mov w0, #TOK_IDENT
9:
    ret

.Lkw_8:
    ldr x9, [x0]
    kw_first 0x20004
    KW_8(TOK_KW_READONLY,'r','e','a','d','o','n','l','y')
    KW_8(TOK_KW_CONTINUE,'c','o','n','t','i','n','u','e')
    mov w0, #TOK_IDENT
9:
    ret

#undef KW_8
#undef KW_6
#undef KW_5
#undef KW_4
#undef KW_3
#undef KW_2
#undef PAIR
