// Emit JSON module reflection summary (`--inspect-json`) to stdout (fd 1).
// Input: x19 = RushComp*
.Lemit_inspect_json:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    mov w0, #1
    adrp x1, .Ls_insp_0@PAGE
    add x1, x1, .Ls_insp_0@PAGEOFF
    bl _rush_write_cstr

    ldr x20, [x19, #COMP_NSTRUCTS]
    ldr x21, [x19, #COMP_SRC_PTR]
    ldr x9, [x19, #COMP_SRC_LEN]
    add x22, x21, x9            // src_end
    mov x23, #0                 // s
    mov w24, #0                 // first_emitted = 0
1:
    cmp x23, x20
    b.hs 2f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x25, x2, x3             // sdef
    ldr w9, [x25, #SDEF_IS_ENUM_OFF]
    ldr w10, [x25, #SDEF_IS_TUPLE_OFF]
    ldr w11, [x25, #SDEF_IS_RECORD_OFF]
    ldr w12, [x25, #SDEF_GEN_ID_OFF]
    orr w9, w9, w10
    orr w9, w9, w11
    orr w9, w9, w12
    cbnz w9, 19f
    ldr x9, [x25, #SDEF_PTR_OFF]
    cmp x9, x21
    b.lo 19f
    cmp x9, x22
    b.hs 19f
    cbz w24, 10f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
10:
    mov w24, #1
    mov w0, #1
    adrp x1, .Ls_insp_1@PAGE
    add x1, x1, .Ls_insp_1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x25, #SDEF_PTR_OFF]
    ldr w2, [x25, #SDEF_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_2@PAGE
    add x1, x1, .Ls_insp_2@PAGEOFF
    bl _rush_write_cstr

    ldr w26, [x25, #SDEF_NFIELDS_OFF]
    mov x27, #0                 // f
11:
    cmp x27, x26
    b.hs 12f
    cbz x27, 13f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
13:
    mov w0, #1
    adrp x1, .Ls_insp_quote@PAGE
    add x1, x1, .Ls_insp_quote@PAGEOFF
    bl _rush_write_cstr
    add x4, x25, #SDEF_FIELDS_OFF
    lsl x5, x27, #5
    add x4, x4, x5
    mov w0, #1
    ldr x1, [x4, #SFLD_PTR_OFF]
    ldr w2, [x4, #SFLD_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_quote@PAGE
    add x1, x1, .Ls_insp_quote@PAGEOFF
    bl _rush_write_cstr
    add x27, x27, #1
    b 11b
12:
    mov w0, #1
    adrp x1, .Ls_insp_rbr@PAGE
    add x1, x1, .Ls_insp_rbr@PAGEOFF
    bl _rush_write_cstr
19:
    add x23, x23, #1
    b 1b
2:
    mov w0, #1
    adrp x1, .Ls_insp_3@PAGE
    add x1, x1, .Ls_insp_3@PAGEOFF
    bl _rush_write_cstr

    ldr x20, [x19, #COMP_NFNS]
    ldr x21, [x19, #COMP_USER_TOK]
    mov x23, #0
    mov w24, #0
3:
    cmp x23, x20
    b.hs 4f
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x23, #6
    add x25, x2, x3             // fndef
    ldr x9, [x25, #FNDEF_TOK_OFF]
    cmp x9, x21
    b.lo 39f
    ldr x9, [x25, #FNDEF_PTR_OFF]
    ldr w10, [x25, #FNDEF_LEN_OFF]
    cbz x9, 39f
    cbz w10, 39f
    cbz w24, 30f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
30:
    mov w24, #1
    mov w0, #1
    adrp x1, .Ls_insp_1@PAGE
    add x1, x1, .Ls_insp_1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x25, #FNDEF_PTR_OFF]
    ldr w2, [x25, #FNDEF_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_4@PAGE
    add x1, x1, .Ls_insp_4@PAGEOFF
    bl _rush_write_cstr
    ldr w9, [x25, #FNDEF_ASYNC_OFF]
    and w9, w9, #1
    adrp x1, .Ls_insp_false@PAGE
    add x1, x1, .Ls_insp_false@PAGEOFF
    cbz w9, 31f
    adrp x1, .Ls_insp_true@PAGE
    add x1, x1, .Ls_insp_true@PAGEOFF
31:
    mov w0, #1
    bl _rush_write_cstr
39:
    add x23, x23, #1
    b 3b
4:
    mov w0, #1
    adrp x1, .Ls_insp_end@PAGE
    add x1, x1, .Ls_insp_end@PAGEOFF
    bl _rush_write_cstr

    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
