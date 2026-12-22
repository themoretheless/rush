// =========================================================================
// Calls of runtime routines that take numbers, buffers and strings and give
// back a number: the byte builtins a parser's loop is made of. Such a call
// is a node like a call of a program function, only its target is a row of
// the table below. It keeps x18..x29 and whatever the nest saved around it.
// =========================================================================

// Rows of 32 bytes: the routine, its name, the signature the first pass
// checks (SIGn), then the length of the name, the number of arguments and 1
// when it writes to a buffer. The clock counts as such a write as well: what
// is read after it has to be as fresh as the time itself.
#define LEAF_FN                 0
#define LEAF_NAME               8
#define LEAF_SIG                16
#define LEAF_LEN                24      // u8
#define LEAF_ARGC               25      // u8
#define LEAF_WRITES             26      // u8
#define LEAF_SIZE_LOG2          5
.macro LEAF name, routine, argc, writes, sig
.section __TEXT,__cstring,cstring_literals
Lleaf_name_\@: .ascii "\name"
Lleaf_end_\@: .byte 0
.section __DATA_CONST,__const
    .quad \routine, Lleaf_name_\@, \sig
    .byte Lleaf_end_\@ - Lleaf_name_\@, \argc, \writes, 0, 0, 0, 0, 0
.endm
.section __DATA_CONST,__const
.p2align 3
.Lleaves:
    LEAF "buf_copy", _rush_asm_buf_copy, 5, 1, SIG5(SIG_BUF, SIG_NUM, SIG_BUF, SIG_NUM, SIG_NUM)
    LEAF "u8_find_byte", _rush_asm_u8_find_byte, 4, 0, SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, SIG_NUM)
    LEAF "u8_find", _rush_asm_u8_find, 4, 0, SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, TY_STR)
    LEAF "u8_eq", _rush_asm_u8_eq, 4, 0, SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, TY_STR)
    LEAF "u8_le", _rush_asm_u8_le, 3, 0, SIG3(TY_U8_BUF, SIG_NUM, SIG_NUM)
    LEAF "u8_put_le", _rush_asm_u8_put_le, 4, 1, SIG4(TY_U8_BUF, SIG_NUM, SIG_NUM, SIG_NUM)
    LEAF "u8_write_str", _rush_asm_u8_write_str, 3, 1, SIG3(TY_U8_BUF, SIG_NUM, TY_STR)
    LEAF "u8_write_int", _rush_asm_u8_write_int, 3, 1, SIG3(TY_U8_BUF, SIG_NUM, SIG_NUM)
    LEAF "buf_fill", _rush_asm_buf_fill_i64, 2, 1, SIG2(TY_I64_BUF, SIG_NUM)
    LEAF "buf_fill", _rush_asm_buf_fill_u8, 2, 1, SIG2(TY_U8_BUF, SIG_NUM)
    LEAF "clock_ns", _rush_clock_ns, 0, 1, 0
    .quad 0
.section __TEXT,__text,regular,pure_instructions
.p2align 2

// x0 = name token -> x0 = the first row with that name, 0 = none. Leaf.
.Lirp_leaf:
    ldr w9, [x0, #TOK_LEN_OFF]
    ldr x10, [x0, #TOK_PTR_OFF]
    adrp x0, .Lleaves@PAGE
    add x0, x0, .Lleaves@PAGEOFF
1:
    ldr x11, [x0, #LEAF_FN]
    cbz x11, 4f
    ldrb w12, [x0, #LEAF_LEN]
    cmp w12, w9
    b.ne 3f
    ldr x11, [x0, #LEAF_NAME]
2:
    sub w12, w12, #1
    ldrb w13, [x10, w12, uxtw]
    ldrb w14, [x11, w12, uxtw]
    cmp w13, w14
    b.ne 3f
    cbnz w12, 2b
    ret
3:
    add x0, x0, #(1 << LEAF_SIZE_LOG2)
    b 1b
4:
    mov x0, #0
    ret

// x0 = string token -> w0 = node of the string. The first pass has made one
// with these bytes a moment ago, and strings never change. Ahead of time its
// address means nothing outside this process.
.Lirp_literal:
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, .Lir_bail
    ldr x10, [x0, #TOK_PTR_OFF]
    ldr w11, [x0, #TOK_LEN_OFF]
    ldr x0, [x19, #COMP_STR_HEAD]
1:
    cbz x0, .Lir_bail
    ldr x12, [x0, #(8 + STR_LEN_OFF)]
    cmp x12, x11
    b.ne 3f
    add x13, x0, #(8 + STR_DATA_OFF)
2:
    cbz x12, 4f
    sub x12, x12, #1
    ldrb w14, [x13, x12]
    ldrb w15, [x10, x12]
    cmp w14, w15
    b.eq 2b
3:
    ldr x0, [x0]
    b 1b
4:
    add x0, x0, #8
    b .Lir_const

// A call at the name token x20 that is neither a function of the program nor
// one of the scalar builtins
.Lipp_leaf:
    ldr x9, [x28, #IR_NARGS]
    cbnz x9, .Lir_bail
    mov x0, x20
    bl .Lirp_leaf
    cbz x0, .Lir_bail
    mov x23, x0
    bl .Ladvance
    bl .Ladvance
    ldr x21, [x23, #LEAF_SIG]
    mov x20, #0                 // the first four arguments
    mov w22, #0                 // the fifth
    mov w25, #0
1:
    ldrb w9, [x23, #LEAF_ARGC]
    cmp w25, w9
    b.hs 8f
    cbz w25, 2f
    mov w0, #TOK_COMMA
    bl .Lirp_expect
2:
    and w24, w21, #15           // what the first pass takes here
    lsr x21, x21, #4
    cmp w24, #TY_STR
    b.ne 3f
    bl .Lpeek_kind
    cmp w0, #TOK_STRING
    b.ne 3f
    bl .Lcur_tok
    bl .Lirp_literal
    mov w24, w0
    bl .Ladvance
    mov w0, w24
    b 6f
3:
    bl .Lirp_expr
    bl .Lirp_value
    bic w1, w1, #TY_CONST
    cmp w24, #SIG_NUM
    b.ne 4f
    bl .Lir_to_int              // gives up on anything but a number
    b 6f
4:
    cmp w24, #SIG_BUF
    b.ne 5f
    IS_ONE_OF w1, TY_I64_BUF, TY_F64_BUF, TY_U8_BUF, TY_F32_BUF
    b.ne .Lir_bail
    b 6f
5:
    cmp w1, w24
    b.eq 6f
    // buf_fill has a row for each kind of element
    cbnz w25, .Lir_bail
    ldr x9, [x23, #(1 << LEAF_SIZE_LOG2) + LEAF_SIG]
    and w10, w9, #15
    cmp w1, w10
    b.ne .Lir_bail
    ldr x10, [x23, #(1 << LEAF_SIZE_LOG2) + LEAF_NAME]
    ldrb w11, [x10]
    ldr x10, [x23, #LEAF_NAME]
    ldrb w10, [x10]
    cmp w10, w11
    ldr w10, [x23, #LEAF_LEN]
    ldr w11, [x23, #(1 << LEAF_SIZE_LOG2) + LEAF_LEN]
    ccmp w10, w11, #0, eq
    b.ne .Lir_bail
    add x23, x23, #(1 << LEAF_SIZE_LOG2)
    lsr x21, x9, #4
6:
    mov w0, w0
    cmp w25, #4
    b.ne 7f
    mov w22, w0
7:
    lsl w9, w25, #4
    lsl x0, x0, x9
    csel x0, xzr, x0, eq
    orr x20, x20, x0
    add w25, w25, #1
    b 1b
8:
    mov w0, #TOK_RPAREN
    bl .Lirp_expect
    ldr x9, [x28, #IR_NCALLS]
    cmp x9, #IR_MAX_CALLS
    b.hs .Lir_bail
    mov w0, #IR_CALL
    orr w0, w0, w25, lsl #16
    mov x1, x20
    adrp x2, .Lleaves@PAGE
    add x2, x2, .Lleaves@PAGEOFF
    sub x2, x23, x2
    lsr x2, x2, #LEAF_SIZE_LOG2
    orr x2, x2, #IR_CALL_LEAF
    bl .Lir_node
    IR_NODE x9, x0
    strh w22, [x9, #N_E]
    bl .Lir_pin
    ldrb w9, [x23, #LEAF_WRITES]
    cbz w9, 9f
    add x9, x28, #IR_CUR
    strh w0, [x9, #(IR_SLOT_MEM * 2)]
9:
    ldr x10, [x28, #IR_NCALLS]
    add x11, x28, #IR_CALLS
    strh w0, [x11, x10, lsl #1]
    add x10, x10, #1
    str x10, [x28, #IR_NCALLS]
    mov w22, #TY_INT
    b .Lipp_done
