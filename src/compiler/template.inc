// io_template(record) -> record[] and io_instance(template) -> record.
// Trusted --io programs only. The template is a typed single-element
// array with private initialization data. Its ordinary element and seed
// never alias that data. Only scalar/buffer record trees are supported.
.section __TEXT,__cstring,cstring_literals
.Ls_template: .asciz "io_template"
.Ls_instance: .asciz "io_instance"
.text
.p2align 2
.Lp_record_io:
    mov x0, x20
    adrp x1, .Ls_template@PAGE
    add x1, x1, .Ls_template@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbnz w0, .Lp_make_template
    mov x0, x20
    adrp x1, .Ls_instance@PAGE
    add x1, x1, .Ls_instance@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, .Lp_user_call
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef
    bl .Lparse_expr
    tbnz w0, #14, .Lp_undef
    tbz w0, #15, .Lp_undef
    and w21, w0, #32767
    bic w21, w21, #TY_CONST
    mov w0, w21
    bl .Larr_words
    cbnz w0, .Lp_undef
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_io_instance@GOTPAGE
    ldr x0, [x0, _rush_io_instance@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lp_make_template:
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef
    bl .Lparse_expr
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_undef
    bic w0, w0, #TY_CONST
    cmp w0, #TY_STRUCT_BASE
    b.lo .Lp_undef
    mov w21, w0
    bl .Larr_words              // the runtime fills an array of references
    cbnz w0, .Lp_undef
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // ADR x1, .+8; skip over a bounded stream of small layout words.
    EMIT 0x10000041
    bl .Lcur_word
    mov x22, x0
    EMIT 0x14000000
    mov w0, w21
    mov x1, x22
    mov x2, #0
    bl .Ltemplate_descriptor
    cbz w0, .Lp_undef
    bl .Lcur_word
    mov x1, x0
    mov x0, x22
    mov w2, #0
    bl .Lpatch_word
    adrp x0, _rush_io_template@GOTPAGE
    ldr x0, [x0, _rush_io_template@GOTPAGEOFF]
    bl .Lemit_local_call
    orr w0, w21, #TY_ARRAY
    mov w1, #0
    b .Lp_done

// Word = primitive type, or 16 + field count followed by its children.
.Ltemplate_descriptor:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    cmp x22, #32
    b.hi 4f
    bl .Lcur_word
    sub x0, x0, x21
    cmp x0, #1024
    b.hi 4f
    tst w20, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.ne 4f
    cmp w20, #TY_STRUCT_BASE
    b.hs 1f
    cmp w20, #TY_FLOAT
    b.ls 2f
    cmp w20, #TY_F32_BUF
    b.eq 2f
    sub w9, w20, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF-TY_I64_BUF)
    b.hi 4f
2:
    mov w0, w20
    bl .Lemit
    b 3f
1:
    sub w9, w20, #TY_STRUCT_BASE
    ldr x10, [x19, #COMP_NSTRUCTS]
    cmp x9, x10
    b.hs 4f
    add x23, x19, #COMP_STRUCTS_OFF
    add x23, x23, x9, lsl #11
    ldr w24, [x23, #SDEF_NFIELDS_OFF]
    add x23, x23, #SDEF_FIELDS_OFF
    add w0, w24, #16
    bl .Lemit
    cbz x24, 3f
5:
    ldr w0, [x23, #SFLD_TY_OFF]
    mov x1, x21
    add x2, x22, #1
    bl .Ltemplate_descriptor
    cbz w0, 4f
    add x23, x23, #SFLD_SIZE
    subs x24, x24, #1
    b.ne 5b
3:
    mov w0, #1
    b 6f
4:
    mov w0, #0
6:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
