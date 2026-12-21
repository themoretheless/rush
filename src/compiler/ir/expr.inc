// =========================================================================
// Expressions. Every routine returns w0 = node (or IR_JUMP) and w1 = TY_*.
// The grammar, its precedence quirks and the points where a product fuses
// into fmadd mirror jit/binary.inc: results are bit-identical. A token this
// file does not know ends the attempt, it never guesses.
// =========================================================================

// w0 = slot -> w0 = current value
.Lir_read:
    add x9, x28, #IR_CUR
    ldrh w9, [x9, w0, uxtw #1]
    cbz w9, .Lir_livein
    mov w0, w9
    ret

// x20 = name token -> w0 = slot, w1 = type without TY_CONST
.Lirp_local:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, x20
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, .Lir_bail
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Lir_bail      // moved away
    ldr w1, [x0, #LOC_TY_OFF]
    ldr w0, [x0, #LOC_SLOT_OFF]
    cmp w0, #IR_SLOT_MEM
    b.hs .Lir_bail
    bic w1, w1, #TY_CONST
    ldp x29, x30, [sp], #16
    ret

// The same for a name that is read or assigned: one that is bound further
// down meant something else to the first pass
.Lirp_bound:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lirp_local
    ldr x9, [x28, #IR_DECLARED]
    lsr x9, x9, x0
    tbz x9, #0, .Lir_bail
    ldp x29, x30, [sp], #16
    ret

// x20 = name at the cursor, consumed -> w0 = its value, w1 = its type
.Lirp_name:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    ldr x2, [x28, #IR_NARGS]
    cbnz x2, 1f
    bl .Lirp_bound
    stp x0, x1, [sp, #16]
    bl .Ladvance
    ldr x0, [sp, #16]
    bl .Lir_read
    ldr x1, [sp, #24]
    ldp x29, x30, [sp], #32
    ret
1:
    // A function written out in place knows its parameters and nothing else
    sub x2, x2, #1
    mov x0, x20
    add x1, x28, #IR_ARGS
    bl .Lfind_local_in
    cbz x0, .Lir_bail
    ldr w9, [x0, #LOC_SLOT_OFF]
    ldr w10, [x0, #LOC_TY_OFF]
    stp x9, x10, [sp, #16]
    bl .Ladvance
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Consume a token of kind w0 or give up
.Lirp_expect:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lpeek_kind
    cmp w0, w20
    b.ne .Lir_bail
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    b .Ladvance

// w0 = kind of a binary operator -> w1 = precedence, 0 for any other token
.Lirp_prec:
    sub w9, w0, #TOK_PLUS
    mov w1, #0
    cmp w9, #(TOK_SHR - TOK_PLUS)
    b.hi 1f
    adr x10, .Lirp_prec_table
    ldrb w1, [x10, w9, uxtw]
1:
    ret
.Lirp_prec_table:
    .byte 8, 8, 9, 9, 9, 0, 5, 5, 6, 6, 6, 6, 2, 1   // + - * / % = == != < <= > >= && ||
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 3, 7, 7, 0   // ... & ^ << >>
.p2align 2

// Turn a control-flow result into a 0 / 1 value; other results pass through
.Lirp_value:
    cmp w0, #IR_JUMP
    b.ne 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    ldr x20, [x28, #IR_JF]
    ldr x0, [x28, #IR_JT]
    bl .Lir_open
    mov x0, #1
    bl .Lir_leave_with
    mov w21, w0
    mov w0, w20
    bl .Lir_open
    mov x0, #0
    bl .Lir_leave_with
    mov w1, w0
    mov w0, w21
    bl .Lir_cat
    bl .Lir_open
    add x9, x28, #IR_CUR
    ldrh w0, [x9, #(IR_SLOT_TMP * 2)]
    strh wzr, [x9, #(IR_SLOT_TMP * 2)]
    cbnz w0, 2f
    mov x0, #0                  // unreachable code
    bl .Lir_const
2:
    mov w1, #TY_INT
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret
// Jump out of the current block carrying the constant x0 -> w0 = edge
.Lir_leave_with:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lir_const
    add x9, x28, #IR_CUR
    strh w0, [x9, #(IR_SLOT_TMP * 2)]
    ldp x29, x30, [sp], #16
    b .Lir_jmp

// w0 = int node -> w0 = the same number as a double
.Lir_itof:
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.eq 1f
    mov w1, w0
    mov w0, #(IR_ITOF | IR_T_FP << 8)
    mov x2, #0
    b .Lir_gvn
1:
    ldr x0, [x9, #N_IMM]
    scvtf d0, x0
    fmov x0, d0
    b .Lir_fconst

// w0 = node, w1 = TY_INT or TY_FLOAT -> w0 = float node
.Lir_to_float:
    cbz w1, .Lir_itof
    cmp w1, #TY_FLOAT
    b.ne .Lir_bail
    ret

// w0 = node, w1 = TY_INT or TY_FLOAT -> w0 = int node (toward zero, saturating)
.Lir_to_int:
    cbz w1, 1f
    cmp w1, #TY_FLOAT
    b.ne .Lir_bail
    mov w1, w0
    mov w0, #IR_FTOI
    mov x2, #0
    b .Lir_gvn
1:
    ret

// Trap unless the divisor w0 is known not to be zero
.Lir_divisor:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.eq 2f
    ldr x20, [x28, #IR_CURBLK]
    mov w1, w0
    mov w0, #IR_DIVCHK
    mov x2, x20                 // one check per divisor and block
    bl .Lir_gvn
    IR_NODE x9, x0
    ldrh w10, [x9, #N_BLK]
    cbnz w10, 2f
    strh w20, [x9, #N_BLK]
    IR_BLOCK x9, x20
    ldrh w10, [x9, #B_PINS]
    add w10, w10, #1
    strh w10, [x9, #B_PINS]
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lirp_expr:
    mov w0, #1
// Binary operators of precedence w0 and above, all left-associative except
// that the right side of a shift may hold further shifts.
.Lirp_binary:
    IR_STACK_GUARD
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str x26, [sp, #64]
    mov w24, w0
    bl .Lirp_unary
    mov w20, w0                 // left node
    mov w21, w1                 // left type
    mov w23, #0                 // last operator here was a float '*'
.Lipb_loop:
    bl .Lpeek_kind
    bl .Lirp_prec
    cbz w1, .Lipb_done
    cmp w1, w24
    b.lo .Lipb_done
    mov w22, w0                 // operator token
    mov w25, w1
    cmp w25, #2
    b.ls .Lipb_logic
    mov w0, w20
    mov w1, w21
    bl .Lirp_value
    mov w20, w0
    cmp w21, #TY_FLOAT
    b.hi .Lir_bail
    bl .Ladvance
    cmp w25, #7
    b.eq .Lipb_shift
    add w0, w25, #1
    bl .Lirp_binary
    bl .Lirp_value
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    mov w26, w0                 // right node
    orr w9, w21, w1
    cbnz w9, .Lipb_float
    cmp w25, #9
    b.hs .Lipb_int_mul
    cmp w25, #8
    b.eq .Lipb_int_add
    cmp w25, #5
    b.hs .Lipb_int_cmp
    mov w0, #IR_AND
    mov w9, #IR_XOR
    cmp w22, #TOK_AMP
    csel w0, w0, w9, eq
    b .Lipb_int_op
.Lipb_int_add:
    mov w0, #IR_ADD
    cmp w22, #TOK_PLUS
    cinc w0, w0, ne
    b .Lipb_int_op
.Lipb_int_mul:
    mov w23, #0
    cmp w22, #TOK_STAR
    mov w0, #IR_MUL
    b.eq .Lipb_int_op
    mov w0, w26
    bl .Lir_divisor
    cmp w22, #TOK_SLASH
    mov w0, #IR_DIV
    b.eq .Lipb_int_op
    mov w1, w20
    mov w2, w26
    bl .Lir_rem
    b .Lipb_int_done
.Lipb_int_cmp:
    sub w9, w22, #TOK_EQEQ
    adr x10, .Lirp_int_cc
    ldrb w0, [x10, w9, uxtw]
    mov w1, w20
    mov w2, w26
    bl .Lir_icmp
    b .Lipb_int_done
.Lipb_int_op:
    mov w1, w20
    mov w2, w26
    bl .Lir_int
.Lipb_int_done:
    mov w20, w0
    mov w21, #TY_INT
    b .Lipb_loop

.Lipb_shift:
    cbnz w21, 1f
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne 1f
    bl .Lcur_tok
    ldr x26, [x0, #TOK_VAL_OFF]
    cmp x26, #63
    b.hi 1f
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 2f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_PLUS
    b.lo 11f
    cmp w9, #TOK_PERCENT
    b.ls 1f
11:
    IS_ONE_OF w9, TOK_PIPE, TOK_DOT, TOK_LPAREN, TOK_LBRACKET, TOK_QUESTION
    b.eq 1f
2:
    bl .Ladvance
    mov x0, x26
    bl .Lir_const
    b 3f
1:
    mov w0, #7
    bl .Lirp_binary
    bl .Lirp_value
    bl .Lir_to_int
3:
    mov w26, w0
    mov w0, w20
    mov w1, w21
    bl .Lir_to_int
    mov w20, w0
    mov w0, #IR_SHL
    cmp w22, #TOK_SHL
    cinc w0, w0, ne
    b .Lipb_int_op

.Lipb_float:
    mov w0, w26
    bl .Lir_to_float            // w1 = right type
    mov w26, w0
    cmp w25, #8
    b.lo .Lipb_float_cmp
    ldr x9, [x28, #IR_FMUL]
    cbz w21, 1f
    cmp w25, #8
    ccmp x9, #1, #0, eq
    b.eq .Lipb_fuse
1:
    mov w0, w20
    mov w1, w21
    bl .Lir_to_float
    mov w20, w0
    cmp w22, #TOK_PERCENT
    b.eq .Lir_bail
    cmp w22, #TOK_STAR
    cset w23, eq
    sub w0, w22, #(TOK_PLUS - IR_FADD)
    orr w0, w0, #(IR_T_FP << 8)
    mov w1, w20
    bfi x1, x26, #16, #16
    mov x2, #0
    bl .Lir_gvn
    b .Lipb_float_done
// c + a * b and c - a * b round once
.Lipb_fuse:
    IR_NODE x9, x26
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_FMUL_
    b.ne .Lir_bail
    ldr w1, [x9, #N_A]
    bfi x1, x20, #32, #16
    cmp w22, #TOK_PLUS
    mov w0, #IR_FMADD
    cinc w0, w0, ne
    orr w0, w0, #(IR_T_FP << 8)
    mov x2, #0
    bl .Lir_gvn
.Lipb_float_done:
    mov w20, w0
    mov w21, #TY_FLOAT
    b .Lipb_loop
.Lipb_float_cmp:
    cmp w25, #5
    b.lo .Lir_bail              // & and ^ take integers
    mov w0, w20
    mov w1, w21
    bl .Lir_to_float
    sub w9, w22, #TOK_EQEQ
    adr x10, .Lirp_float_cc
    ldrb w9, [x10, w9, uxtw]
    mov w1, w0
    bfi x1, x26, #16, #16
    mov w0, #IR_FCMP
    orr w0, w0, w9, lsl #16
    mov x2, #0
    bl .Lir_gvn
    b .Lipb_int_done

.Lipb_done:
    str x23, [x28, #IR_FMUL]
    mov w0, w20
    mov w1, w21
    ldr x26, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
.Lirp_int_cc:
    .byte CC_EQ, CC_NE, CC_LT, CC_LE, CC_GT, CC_GE, 0, 0
.Lirp_float_cc:
    .byte CC_EQ, CC_NE, CC_MI, CC_LS, CC_GT, CC_GE, 0, 0

// && and ||: the right side gets its own block. When it turns out to be
// short and free of memory reads and traps the block is dissolved again and
// both truth values are combined without a branch.
.Lipb_logic:
    bl .Ladvance
    ldr x26, [x28, #IR_CURBLK]
    cmp w20, #IR_JUMP
    b.eq 1f
    mov w0, w20
    mov w1, w21
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    bl .Lir_truth
    mov w20, w0
    bl .Lir_br
    b 2f
1:
    ldr x0, [x28, #IR_JT]
    ldr x1, [x28, #IR_JF]
2:
    cmp w22, #TOK_AND           // x0 = where the right side runs, x1 = the shortcut
    b.eq 3f
    mov w9, w0
    mov w0, w1
    mov w1, w9
3:
    str x1, [sp, #72]
    bl .Lir_open
    ldr x9, [x28, #IR_CURBLK]
    ldr x10, [x28, #IR_NNODES]
    stp x9, x10, [sp, #80]
    add w0, w25, #1
    bl .Lirp_binary
    cmp w0, #IR_JUMP
    b.ne 4f
    ldr x0, [x28, #IR_JT]
    ldr x1, [x28, #IR_JF]
    b 6f
4:
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    bl .Lir_truth
    mov w21, w0
    cmp w20, #IR_JUMP
    b.eq 5f
    ldr x9, [x28, #IR_CURBLK]
    ldp x10, x11, [sp, #80]
    cmp x9, x10
    ccmp x9, x26, #4, eq
    b.eq 5f
    IR_BLOCK x10, x9
    ldrh w12, [x10, #B_PINS]
    cbnz w12, 5f
    ldr x12, [x28, #IR_NNODES]
    sub x12, x12, x11
    cmp x12, #8
    b.hi 5f
    mov w12, #1
    strb w12, [x10, #B_DEAD]
    str x26, [x28, #IR_CURBLK]
    IR_BLOCK x10, x26
    strb wzr, [x10, #B_TERM]
    mov w0, #IR_AND
    cmp w22, #TOK_AND
    cinc w0, w0, ne
    mov w1, w20
    mov w2, w21
    bl .Lir_logic
    b .Lipb_int_done
5:
    mov w0, w21
    bl .Lir_br
6:
    cmp w22, #TOK_AND
    b.ne 7f
    str x0, [x28, #IR_JT]
    ldr x0, [sp, #72]
    bl .Lir_cat
    str x0, [x28, #IR_JF]
    b 8f
7:
    str x1, [x28, #IR_JF]
    mov w1, w0
    ldr x0, [sp, #72]
    bl .Lir_cat
    str x0, [x28, #IR_JT]
8:
    mov w20, #IR_JUMP
    mov w21, #TY_INT
    b .Lipb_loop

.Lirp_unary:
    IR_STACK_GUARD
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lpeek_kind
    cmp w0, #TOK_MINUS
    b.eq 1f
    cmp w0, #TOK_BANG
    b.eq 3f
    cmp w0, #TOK_TILDE
    b.eq 5f
    bl .Lirp_primary
    b 9f
1:
    bl .Ladvance
    bl .Lirp_unary
    bl .Lirp_value
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    b.eq 2f
    mov w20, w0
    mov x0, #0
    bl .Lir_const
    mov w1, w0
    mov w2, w20
    mov w0, #IR_SUB
    bl .Lir_int
    mov w1, #TY_INT
    b 9f
2:
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    ldr x11, [x9, #N_IMM]
    cmp w10, #IR_FCONST
    b.ne 21f
    eor x0, x11, #(1 << 63)
    bl .Lir_fconst
    b 22f
21:
    mov w1, w0
    mov w0, #(IR_FNEG | IR_T_FP << 8)
    mov x2, #0
    bl .Lir_gvn
22:
    mov w1, #TY_FLOAT
    b 9f
3:
    bl .Ladvance
    bl .Lirp_unary
    cmp w0, #IR_JUMP
    b.ne 4f
    ldr x9, [x28, #IR_JT]
    ldr x10, [x28, #IR_JF]
    str x10, [x28, #IR_JT]
    str x9, [x28, #IR_JF]
    b 9f
4:
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    bl .Lir_truth
    mov w20, w0
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.eq 41f
    bl .Lir_compare
    bl .Lir_invert
    b 42f
41:
    ldr x0, [x9, #N_IMM]
    cmp x0, #0
    cset x0, eq
    bl .Lir_const
42:
    mov w1, #TY_INT
    b 9f
5:
    bl .Ladvance
    bl .Lirp_unary
    bl .Lirp_value
    cbnz w1, .Lir_bail
    mov w20, w0
    mov x0, #-1
    bl .Lir_const
    mov w2, w0
    mov w1, w20
    mov w0, #IR_XOR
    bl .Lir_int
    mov w1, #TY_INT
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lirp_primary:
    IR_ENTER
    bl .Lpeek_kind
    mov w21, w0
    bl .Lcur_tok
    mov x20, x0
    cmp w21, #TOK_IDENT
    b.eq .Lipp_ident
    bl .Ladvance
    ldr x0, [x20, #TOK_VAL_OFF]
    mov w22, #TY_INT
    cmp w21, #TOK_INT
    b.eq 1f
    cmp w21, #TOK_KW_TRUE
    mov x0, #1
    b.eq 1f
    cmp w21, #TOK_KW_FALSE
    mov x0, #0
    b.eq 1f
    cmp w21, #TOK_FLOAT
    b.eq 2f
    cmp w21, #TOK_LPAREN
    b.ne .Lir_bail
    bl .Lirp_expr
    mov w23, w0
    mov w22, w1
    mov w0, #TOK_RPAREN
    bl .Lirp_expect
    mov w0, w23
    b .Lipp_done
1:
    bl .Lir_const
    b .Lipp_done
2:
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lir_fconst
    mov w22, #TY_FLOAT
// w0 = node, w22 = type; fields and elements may follow
.Lipp_done:
    mov w23, w0
    bl .Lpeek_kind
    mov w9, w0
    mov w0, w23
    mov w1, w22
    cmp w9, #TOK_DOT
    b.eq 3f
    cmp w9, #TOK_LBRACKET
    b.eq 4f
    IS_ONE_OF w9, TOK_QUESTION, TOK_KW_AS, TOK_KW_IS
    b.eq .Lir_bail
    IR_LEAVE
3:
    bl .Lirp_field
    bl .Lir_get
    mov w22, w1
    b .Lipp_done
4:
    bl .Lirp_index
    mov w22, w3
    cmp w1, #EK_VAL
    b.eq 5f
    bl .Lir_load
    b .Lipp_done
5:
    bl .Lir_element
    b .Lipp_done

.Lipp_ident:
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lir_bail
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_LPAREN
    b.eq .Lipp_call
    cmp w9, #TOK_LBRACE
    b.eq .Lipp_brace
.Lipp_var:
    bl .Lirp_name
    mov w22, w1
    b .Lipp_done

// 'name {' opens a literal when the name is a structure's, whatever else
// it names: the first pass decides the same way
.Lipp_brace:
    ldr x9, [x28, #IR_NARGS]
    cbnz x9, .Lir_bail
    mov x0, x20
    bl .Lfind_struct
    tbz x0, #63, .Lipp_new
    mov x0, x20
    bl .Lfind_gstruct
    tbz x0, #63, .Lir_bail
    b .Lipp_var

// name { field: value, .. } with w0 = the structure's number. The memory
// comes first and zeroed, then the fields in the order they are written; a
// field named twice keeps the later value. Only an int given to a float
// field converts. A base value, a field given by a local's name alone and a
// literal in a prepared session are left to the first pass.
.Lipp_new:
    mov w21, w0
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lir_bail
    add x9, x19, #COMP_STRUCTS_OFF
    add x24, x9, x21, lsl #11
    ldr w9, [x24, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lir_bail
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lir_bail
    ldr w0, [x24, #SDEF_NFIELDS_OFF]
    bl .Lir_new
    mov w23, w0
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 3f
    bl .Lcur_tok
    mov x20, x0
    mov w0, #TOK_IDENT
    bl .Lirp_expect
    mov x0, x21
    mov x1, x20
    bl .Lfind_struct_field
    tbnz x0, #63, .Lir_bail
    mov w24, w0
    bic w25, w1, #TY_CONST
    mov w0, #TOK_COLON
    bl .Lirp_expect
    bl .Lirp_expr
    bl .Lirp_value
    cmp w1, w25
    b.eq 2f
    cmp w25, #TY_FLOAT
    b.ne .Lir_bail
    bl .Lir_to_float
2:
    mov w3, w0
    mov w0, w23
    mov w2, w24
    bl .Lir_put
    mov w0, #TOK_COMMA
    bl .Lmatch
    b 1b
3:
    bl .Ladvance
    mov w0, w23
    add w22, w21, #TY_STRUCT_BASE
    b .Lipp_done

// w0 = number of fields -> w0 = a new structure. It is a call that reads
// and writes nothing the nest can see.
.Lir_new:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x9, [x28, #IR_NCALLS]
    cmp x9, #IR_MAX_CALLS
    b.hs .Lir_bail
    mov w2, w0
    orr x2, x2, #IR_CALL_NEW
    mov w0, #IR_CALL
    mov x1, #0
    bl .Lir_node
    bl .Lir_pin
    ldr x10, [x28, #IR_NCALLS]
    add x11, x28, #IR_CALLS
    strh w0, [x11, x10, lsl #1]
    add x10, x10, #1
    str x10, [x28, #IR_NCALLS]
    ldp x29, x30, [sp], #16
    ret

// A function of the program, else one of the scalar builtins. A local of
// that name wins over both.
.Lipp_call:
    ldr x9, [x28, #IR_NARGS]
    cbnz x9, 1f                 // written out in place: the caller's locals are out of sight
    mov x0, x20
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbnz x0, .Lir_bail
1:
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #0
    b.ge .Lipp_user
    mov x0, x20
    bl .Lirp_builtin
    cbz w0, .Lir_bail
    mov w23, w0
    bl .Ladvance
    bl .Ladvance
    bl .Lirp_expr
    bl .Lirp_value
    mov w21, w0
    mov w22, w1
    mov w0, #TOK_RPAREN
    bl .Lirp_expect
    mov w0, w21
    mov w1, w22
    cmp w23, #5
    b.eq .Lipp_len
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    cmp w23, #2
    b.eq 5f
    b.hi 6f
    bl .Lir_to_int              // int(x)
    mov w22, #TY_INT
    b .Lipp_done
5:
    bl .Lir_to_float            // float(x)
    mov w22, #TY_FLOAT
    b .Lipp_done
6:
    cmp w23, #3
    b.eq 7f
    cbz w22, 8f                 // abs(int)
    mov w23, #IR_FABS
    b 71f
7:
    bl .Lir_to_float            // sqrt(x)
    mov w23, #IR_FSQRT
71:
    mov w1, w0
    orr w0, w23, #(IR_T_FP << 8)
    mov x2, #0
    bl .Lir_gvn
    mov w22, #TY_FLOAT
    b .Lipp_done
8:
    mov w1, w0
    mov w0, #IR_IABS
    mov x2, #0
    bl .Lir_gvn
    b .Lipp_done
.Lipp_len:
    mov w2, #0
    cmp w1, #TY_STR
    b.eq 9f
    bl .Lir_elem_kind           // gives up on anything but a buffer
    mov w0, w21
    mov w2, #BUF_LEN_OFF
9:
    mov w1, w2
    bl .Lir_header
    mov w22, #TY_INT
    b .Lipp_done
// x0 = name token -> w0 = the scalar builtin it names, counted from 1 in
// the order of the table, 0 = none. Leaf, uses x9..x12.
.Lirp_builtin:
    ldr w9, [x0, #TOK_LEN_OFF]
    ldr x10, [x0, #TOK_PTR_OFF]
    mov x12, #0
    mov w0, #0
1:
    cmp w9, #6                  // up to five letters packed into x12
    b.hs 4f
    cbz w9, 2f
    sub w9, w9, #1
    ldrb w11, [x10, w9, uxtw]
    orr x12, x11, x12, lsl #8
    b 1b
2:
    adr x10, .Lirp_builtins
3:
    ldr x11, [x10], #8
    cbz x11, 5f
    add w0, w0, #1
    cmp x11, x12
    b.ne 3b
4:
    ret
5:
    mov w0, #0
    ret
.p2align 3
.Lirp_builtins:
    .quad 0x746E69              // int
    .quad 0x74616F6C66          // float
    .quad 0x74727173            // sqrt
    .quad 0x736261              // abs
    .quad 0x6E656C              // len
    .quad 0
.p2align 2

// Function w0 called at the name token x20. The first pass compiled this
// very call a moment ago and left the specialization it chose. Whatever it
// did beyond passing plain values shows here as a difference and ends the
// attempt: default or generic arguments, a task, an argument it awaited or
// converted. Up to four arguments travel in x0..x3, floats as their bits.
.Lipp_user:
    ldr x9, [x28, #IR_NARGS]
    cbnz x9, .Lir_bail          // the first pass left no note for calls in another body
    mov w21, w0
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x21, lsl #6
    ldr w10, [x9, #FNDEF_ASYNC_OFF]
    ldr w11, [x9, #FNDEF_NTPARAMS_OFF]
    ldr w24, [x9, #FNDEF_NPARAMS_OFF]
    tst w10, #1                 // async
    b.ne .Lir_bail
    tst w10, #FNDEF_HAS_DEF_BIT
    ccmp w11, #0, #0, eq
    ccmp w24, #4, #2, eq
    b.hi .Lir_bail
    ldr x9, [x19, #COMP_TOKS]
    sub x9, x20, x9
    lsr x9, x9, #5
    and x10, x9, #(CALL_HINTS - 1)
    mov x11, #COMP_CALL_HINTS
    add x11, x19, x11
    add x11, x11, x10, lsl #4
    ldr w12, [x11, #HINT_TOK]
    ldrh w23, [x11, #HINT_SPEC]
    ldrh w22, [x11, #HINT_RET]  // type of the result
    ldp w13, w10, [x11, #HINT_SEQ]
    ldr x14, [x28, #IR_CALLSEQ]
    ldr x15, [x19, #COMP_SCOPE_PTR]
    cmp w12, w9
    ccmp w10, w15, #0, eq       // the same tokens compiled for another specialization
    ccmp x13, x14, #0, eq
    b.ls .Lir_bail              // not compiled as a plain call in this nest
    mov x9, #COMP_SPECS_OFF
    add x9, x19, x9
    add x9, x9, x23, lsl #5
    ldr w10, [x9, #FNSPEC_FN_OFF]
    cmp w10, w21
    b.ne .Lir_bail
    tst w22, #(TY_TASK | TY_ARRAY)
    b.ne .Lir_bail
    bl .Ladvance
    bl .Ladvance
    mov x20, #0                 // arguments
    mov w25, #0
1:
    cmp w25, w24
    b.hs 3f
    cbz w25, 2f
    mov w0, #TOK_COMMA
    bl .Lirp_expect
2:
    bl .Lirp_expr
    bl .Lirp_value
    add x9, x19, #COMP_MASKS_OFF
    add x9, x9, x23, lsl #4
    ldr x9, [x9]
    lsl w10, w25, #4
    lsr x9, x9, x10
    and w9, w9, #0xFFFF
    bic w9, w9, #TY_CONST
    cmp w9, w1                  // the type the first pass passed
    b.ne .Lir_bail
    mov w0, w0
    lsl x0, x0, x10
    orr x20, x20, x0
    add w25, w25, #1
    b 1b
3:
    mov w0, #TOK_RPAREN
    bl .Lirp_expect
    mov w0, w21
    mov w1, w24
    mov x2, x20
    mov w3, w22
    mov x4, x23
    bl .Lir_inline
    cbz w0, 35f
    mov w22, w1
    b .Lipp_done
35:
    // The first pass writes one instruction for x + c and x - c
    add x9, x19, #COMP_MASKS_OFF
    add x9, x9, x23, lsl #4
    ldr x9, [x9]
    orr x9, x9, x22
    cmp w24, #1
    ccmp x9, #0, #0, eq
    b.ne 4f
    mov x0, x23
    bl .Lspec_one_insn
    cbz w0, 4f
    mov w21, w0
    ubfx x0, x21, #10, #12
    bl .Lir_const
    mov w2, w0
    mov w1, w20
    mov w0, #IR_ADD
    tst w21, #0x40000000
    cinc w0, w0, ne             // IR_SUB
    bl .Lir_int
    mov w22, #TY_INT
    b .Lipp_done
4:
    ldr x9, [x28, #IR_NCALLS]
    cmp x9, #IR_MAX_CALLS
    b.hs .Lir_bail
    bic w22, w22, #TY_CONST
    cmp w22, #TY_FLOAT
    cset w9, eq
    mov w0, #IR_CALL
    orr w0, w0, w9, lsl #8
    orr w0, w0, w24, lsl #16
    mov x1, x20
    mov x2, x23
    bl .Lir_node
    bl .Lir_pin
    // It may have written anything it can reach
    add x9, x28, #IR_CUR
    strh w0, [x9, #(IR_SLOT_MEM * 2)]
    strh w0, [x9, #(IR_SLOT_FIELDS * 2)]
    ldr x10, [x28, #IR_NCALLS]
    add x11, x28, #IR_CALLS
    strh w0, [x11, x10, lsl #1]
    add x10, x10, #1
    str x10, [x28, #IR_NCALLS]
    b .Lipp_done

// x23 = token index -> x9 = the token, w10 = its kind; 0 and 0 past the end.
// Leaf, uses nothing else.
.Linl_tok:
    ldr x9, [x19, #COMP_TOK_CNT]
    cmp x23, x9
    b.hs 1f
    ldr x9, [x19, #COMP_TOKS]
    add x9, x9, x23, lsl #5
    ldr w10, [x9, #TOK_KIND_OFF]
    ret
1:
    mov x9, #0
    mov w10, #0
    ret

// A call of function w0, specialization x4, result of type w3, with the w1
// argument nodes packed in x2. A function that is nothing but
//
//     fn name(a, b: type, ..) -> type { return <expression> }
//
// with an expression over its parameters, numbers, fields, elements and the
// scalar builtins is written out here instead: -> w0 = node, w1 = type.
// w0 = 0: it is something else, and nothing was changed.
//
// The tokens are checked before any of them is parsed, since a token the
// parser stumbles over would cost the whole nest and a call would not.
.Lir_inline:
    IR_ENTER
    sub sp, sp, #48             // expression, cursor to return to or a token, specialization, node, type, end
    mov w20, w1
    mov x21, x2
    mov w22, w3
    str x4, [sp, #16]
    ldr x9, [x28, #IR_NOINLINE]
    cbnz x9, .Linl_no
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x0, lsl #6
    ldr x10, [x9, #FNDEF_HASH_OFF]
    ldr w11, [x9, #FNDEF_RECV_SID_OFF]
    ldr w12, [x9, #FNDEF_IMPL_TOK_OFF]
    ldr x23, [x9, #FNDEF_TOK_OFF]
    cbz x10, .Linl_no            // a lambda
    orr w11, w11, w12
    cbnz w11, .Linl_no           // a method
    add x23, x23, #1
    bl .Linl_tok
    cmp w10, #TOK_LPAREN
    b.ne .Linl_no
    add x23, x23, #1
    mov w24, #0                 // parameter
1:
    cmp w24, w20
    b.hs 4f
    bl .Linl_tok
    cmp w10, #TOK_KW_MUT
    b.ne 2f
    add x23, x23, #1
    bl .Linl_tok
2:
    cmp w10, #TOK_IDENT
    b.ne .Linl_no
    add x11, x28, #IR_ARGS
    add x11, x11, x24, lsl #5
    ldr x12, [x9, #TOK_VAL_OFF]
    ldr x13, [x9, #TOK_PTR_OFF]
    ldr w14, [x9, #TOK_LEN_OFF]
    str x12, [x11, #LOC_HASH_OFF]
    str x13, [x11, #LOC_PTR_OFF]
    str w14, [x11, #LOC_LEN_OFF]
    stp wzr, wzr, [x11, #LOC_SLOT_OFF]  // and LOC_MUT_OFF
    add x23, x23, #1
    bl .Linl_tok
    cmp w10, #TOK_COLON
    b.ne 3f
    add x23, x23, #1
    str w23, [x11, #LOC_SLOT_OFF]   // for now: where its type stands, one token
    add x23, x23, #1
    bl .Linl_tok
3:
    add w24, w24, #1
    cmp w10, #TOK_COMMA
    b.ne 1b
    add x23, x23, #1
    b 1b
4:
    bl .Linl_tok
    cmp w10, #TOK_RPAREN
    b.ne .Linl_no
    add x23, x23, #1
    bl .Linl_tok
    cmp w10, #TOK_ARROW
    b.ne 5f
    add x23, x23, #2            // the type of the result: one token
    bl .Linl_tok
5:
    cmp w10, #TOK_LBRACE
    b.ne .Linl_no
    add x23, x23, #1
    bl .Linl_tok
    cmp w10, #TOK_KW_RETURN
    b.ne .Linl_no
    add x23, x23, #1
    str x23, [sp]
    bl .Linl_tok
    cbz x9, .Linl_no
    ldr w11, [x9, #TOK_EXTRA_OFF]
    cbnz w11, .Linl_no          // a line ends behind `return`: it returns nothing
    mov w24, #0                 // tokens of the expression
    mov w25, #0                 // kind of the one before
6:
    bl .Linl_tok
    str x23, [sp, #40]
    cmp w10, #TOK_RBRACE
    b.eq 9f
    cmp w10, #TOK_SEMI
    b.eq 8f
    add w24, w24, #1
    cmp w24, #IR_INLINE_TOKENS
    b.hi .Linl_no
    cmp w10, #TOK_IDENT
    b.eq 65f
    IS_ONE_OF w10, TOK_INT, TOK_FLOAT, TOK_KW_TRUE, TOK_KW_FALSE, TOK_DOT
    b.eq 7f
    IS_ONE_OF w10, TOK_LPAREN, TOK_RPAREN, TOK_LBRACKET, TOK_RBRACKET
    b.eq 7f
    IS_ONE_OF w10, TOK_BANG, TOK_TILDE
    b.eq 7f
    sub w11, w10, #TOK_PLUS     // a binary operator the parser knows
    cmp w11, #(TOK_SHR - TOK_PLUS)
    b.hi .Linl_no
    adr x12, .Lirp_prec_table
    ldrb w12, [x12, w11, uxtw]
    cbz w12, .Linl_no
    b 7f
65:
    str x9, [sp, #8]
    add x23, x23, #1
    bl .Linl_tok
    sub x23, x23, #1
    cmp w25, #TOK_DOT
    mov w25, w10                // what follows the name
    b.ne 67f
    cmp w25, #TOK_LPAREN
    b.eq .Linl_no               // a method
    mov w10, #TOK_IDENT         // the name of a field
    b 7f
67:
    ldr x0, [sp, #8]
    add x1, x28, #IR_ARGS
    mov w2, w20
    bl .Lfind_local_in
    cmp w25, #TOK_LPAREN
    b.eq 66f
    cbz x0, .Linl_no             // not a parameter
    mov w10, #TOK_IDENT
    b 7f
66:
    cbnz x0, .Linl_no            // a parameter that is called
    ldr x0, [sp, #8]
    bl .Lfind_fn
    tbz x0, #63, .Linl_no        // a function of the program
    ldr x0, [sp, #8]
    bl .Lirp_builtin
    cbz w0, .Linl_no
    mov w10, #TOK_IDENT
7:
    mov w25, w10
    add x23, x23, #1
    b 6b
8:
    add x23, x23, #1
    bl .Linl_tok
    cmp w10, #TOK_RBRACE
    b.ne .Linl_no
9:
    cbz w24, .Linl_no
    // Parameters take the arguments, converted as the function's entry
    // code converts them: an int for a parameter declared float is widened.
    // Any other pair of types the first pass let through is one type.
    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #8]
    mov w24, #0
10:
    cmp w24, w20
    b.hs 13f
    add x25, x28, #IR_ARGS
    add x25, x25, x24, lsl #5
    ldr x9, [sp, #16]
    mov x10, #COMP_MASKS_OFF
    add x10, x19, x10
    add x10, x10, x9, lsl #4
    ldr x10, [x10]
    lsl w9, w24, #4
    lsr x10, x10, x9
    and w1, w10, #0xFFFF
    bic w1, w1, #TY_CONST       // the type the first pass passed
    tst w1, #(TY_ARRAY | TY_TASK)
    b.ne .Linl_no               // nothing an expression here can take apart
    lsr x0, x21, x9
    and w0, w0, #0xFFFF
    ldr w9, [x25, #LOC_SLOT_OFF]
    cbz w9, 12f
    cbnz w1, 12f
    stp x0, x1, [sp, #24]
    ldr x10, [x19, #COMP_TOKS]
    add x0, x10, x9, lsl #5
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Linl_no
    bl .Lirp_builtin            // the two types are named as their conversions are
    mov w9, w0
    ldp x0, x1, [sp, #24]
    cmp w9, #1
    b.eq 12f                    // int
    cmp w9, #2
    b.ne .Linl_no               // another name for one of the two
    bl .Lir_itof
    mov w1, #TY_FLOAT
12:
    str w0, [x25, #LOC_SLOT_OFF]
    str w1, [x25, #LOC_TY_OFF]
    add w24, w24, #1
    b 10b
13:
    ldr x9, [sp]
    str x9, [x19, #COMP_POS]
    add w9, w20, #1
    str x9, [x28, #IR_NARGS]
    ldr x9, [x28, #IR_INLINED]
    add x9, x9, #1
    str x9, [x28, #IR_INLINED]
    bl .Lirp_expr
    bl .Lirp_value
    str xzr, [x28, #IR_NARGS]
    ldr x9, [x19, #COMP_POS]
    ldp x10, x11, [sp, #32]     // type slot is free now; x11 = where the expression ends
    cmp x9, x11
    b.ne .Lir_bail              // the parser read it another way
    ldr x9, [sp, #8]
    str x9, [x19, #COMP_POS]
    bic w9, w22, #TY_CONST
    cmp w1, w9
    b.eq 14f
    cmp w9, #TY_FLOAT           // an int returned as the declared float is widened
    ccmp w1, #TY_INT, #0, eq
    b.ne .Lir_bail
    bl .Lir_itof
    mov w1, #TY_FLOAT
14:
    add sp, sp, #48
    IR_LEAVE
.Linl_no:
    mov w0, #0
    add sp, sp, #48
    IR_LEAVE

// w1 = buffer or array type -> w1 = EK_*, w3 = type of an element; gives
// up on other types
.Lir_elem_kind:
    tbz w1, #15, 2f
    tbnz w1, #14, .Lir_bail
    and w3, w1, #0x7FFF
    bic w3, w3, #TY_CONST
    mov w13, w0
    mov x14, x30
    mov w0, w3
    bl .Larr_words
    mov x30, x14
    cmp w0, #0
    mov w0, w13
    mov w1, #EK_VAL
    b.ne 3f
    cmp w3, #TY_FLOAT
    mov w1, #EK_REF
    cinc w1, w1, eq
3:
    ret
2:
    cmp w1, #TY_F64_BUF
    ccmp w1, #TY_F32_BUF, #4, ne
    cset w3, eq                 // TY_INT or TY_FLOAT
    cmp w1, #TY_F32_BUF
    mov w9, #EK_F32
    b.eq 1f
    subs w9, w1, #TY_I64_BUF
    b.lo .Lir_bail
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lir_bail
    cmp w9, #EK_F64             // i64, f64, u8 are consecutive; EK_F32 sits before u8
    cinc w9, w9, hi
1:
    mov w1, w9
    ret

// w0 = pointer node, w1 = header offset -> w0 = node
.Lir_header:
    mov w9, w1
    mov w1, w0
    mov w0, #IR_HDR
    orr w0, w0, w9, lsl #16
    mov x2, #0
    b .Lir_gvn

// w0 = buffer, w1 = its type, '[ index ]' at the cursor, consumed
// -> w0 = buffer, w1 = EK_*, w2 = index, w3 = type of an element
.Lirp_index:
    IR_ENTER
    mov w21, w0
    cmp w1, #TY_STR
    mov w22, #EK_STR
    mov w24, #TY_INT
    b.eq 1f
    bl .Lir_elem_kind
    mov w22, w1
    mov w24, w3
1:
    bl .Ladvance
    bl .Lirp_expr
    bl .Lirp_value
    bl .Lir_to_int
    mov w23, w0
    mov w0, #TOK_RBRACKET
    bl .Lirp_expect
    mov w0, w21
    mov w1, w22
    mov w2, w23
    mov w3, w24
    IR_LEAVE

// w0 = structure, w1 = its type, '.field' at the cursor, consumed
// -> w0 = structure, w1 = field type, w2 = field number
.Lirp_field:
    IR_ENTER
    mov w21, w0
    tst w1, #(TY_ARRAY | TY_TASK)
    b.ne .Lir_bail
    subs w22, w1, #TY_STRUCT_BASE
    b.lo .Lir_bail
    bl .Ladvance
    bl .Lcur_tok
    mov x20, x0
    ldr w23, [x0, #TOK_KIND_OFF]
    bl .Ladvance
    cmp w23, #TOK_INT
    b.eq 1f
    cmp w23, #TOK_IDENT
    b.ne .Lir_bail
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lir_bail              // a method
    mov x0, x22
    mov x1, x20
    bl .Lfind_struct_field
    tbnz x0, #63, .Lir_bail
    mov w2, w0
    b 2f
1:
    add x9, x19, #COMP_STRUCTS_OFF
    add x9, x9, x22, lsl #11
    ldr x2, [x20, #TOK_VAL_OFF]
    ldr w10, [x9, #SDEF_IS_TUPLE_OFF]
    cbz w10, .Lir_bail
    ldr w10, [x9, #SDEF_NFIELDS_OFF]
    cmp x2, x10
    b.hs .Lir_bail
    add x9, x9, x2, lsl #5
    ldr w1, [x9, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
2:
    bic w1, w1, #TY_CONST
    mov w0, w21
    IR_LEAVE

// Operands of an access: w0 = buffer, w2 = index -> x1 = data | length | index
.Lir_access:
    IR_ENTER
    mov w20, w0
    mov w21, w2
    mov w1, #BUF_DATA_OFF
    bl .Lir_header
    mov w22, w0
    mov w0, w20
    mov w1, #BUF_LEN_OFF
1:
    bl .Lir_header
    mov w1, w22
    bfi x1, x0, #16, #16
    bfi x1, x21, #32, #16
    IR_LEAVE
// The same for a string: the length, then the bytes themselves
.Lir_access_str:
    IR_ENTER
    mov w20, w0
    mov w21, w2
    mov x0, #8
    bl .Lir_const
    mov w2, w0
    mov w1, w20
    mov w0, #IR_ADD
    bl .Lir_int
    mov w22, w0
    mov w0, w20
    mov w1, #0
    b 1b

// Where element w1 of the array w0 lies; w2 = words of an element. Out of
// range it is the element x3 in front of the data: -1, the one the array
// was made with, to read, -2 to write.
.Lir_slot:
    IR_ENTER
    mov w20, w0
    mov w21, w1
    mov w22, w2
    mov x23, x3
    mov w1, #BUF_LEN_OFF
    bl .Lir_header
    mov w1, w0
    bfi x1, x21, #16, #16
    mov w0, #IR_ICMP
    orr w0, w0, #(CC_HI << 16)  // unsigned: a negative index is out of range
    mov x2, #0
    bl .Lir_gvn
    mov w24, w0
    mov x0, x23
    bl .Lir_const
    mov w2, w0
    mov w0, w24
    mov w1, w21
    mov w3, #IR_T_INT
    bl .Lir_select
    mov w24, w0
    lsl x0, x22, #3
    bl .Lir_const
    mov w2, w0
    mov w1, w24
    mov w0, #IR_MUL
    bl .Lir_int
    mov w24, w0
    mov w0, w20
    mov w1, #BUF_DATA_OFF
    bl .Lir_header
    mov w1, w0
    mov w2, w24
    mov w0, #IR_ADD
    bl .Lir_int
    IR_LEAVE

// w0 = structure type, w1 = field number -> w1 = type of the field. Leaf.
.Lir_field_type:
    sub w9, w0, #TY_STRUCT_BASE
    add x10, x19, #COMP_STRUCTS_OFF
    add x10, x10, x9, lsl #11
    add x10, x10, x1, lsl #5
    ldr w1, [x10, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
    bic w1, w1, #TY_CONST
    ret

// Read of an element kept in the array itself: a structure of its own that
// holds what the element holds now. Unless its address goes somewhere it is
// never made (.Lir_unescaped), and the fields nobody asks for are not read.
// w0 = array, w2 = index, w3 = type of an element -> w0 = node
.Lir_element:
    IR_ENTER
    mov w21, w2
    mov w22, w3
    mov w20, w0
    mov w0, w3
    bl .Larr_words
    mov w23, w0
    mov w0, w20
    mov w1, w21
    mov w2, w23
    mov x3, #-1
    bl .Lir_slot
    mov w24, w0
    mov w0, w23
    bl .Lir_new
    mov w25, w0
    mov w20, #0
1:
    mov w0, w22
    mov w1, w20
    bl .Lir_field_type
    mov w0, w24
    mov w2, w20
    bl .Lir_get
    mov w3, w0
    mov w0, w25
    mov w2, w20
    bl .Lir_put
    add w20, w20, #1
    cmp w20, w23
    b.lo 1b
    mov w0, w25
    IR_LEAVE

// Store into such an element: the words of the structure w4, one by one.
// w0 = array, w2 = index, w3 = type of an element
.Lir_set_element:
    IR_ENTER
    mov w21, w2
    mov w22, w3
    mov w25, w4
    mov w20, w0
    mov w0, w3
    bl .Larr_words
    mov w23, w0
    mov w0, w20
    mov w1, w21
    mov w2, w23
    mov x3, #-2
    bl .Lir_slot
    mov w24, w0
    mov w20, #0
1:
    mov w0, w22
    mov w1, w20
    bl .Lir_field_type
    mov w0, w25
    mov w2, w20
    bl .Lir_get
    mov w3, w0
    mov w0, w24
    mov w2, w20
    bl .Lir_put
    add w20, w20, #1
    cmp w20, w23
    b.lo 1b
    IR_LEAVE

// Node w0 (address x11) happens in the current block
.Lir_pin:
    ldr x1, [x28, #IR_CURBLK]
// ... in block x1. Uses x9, x10.
.Lir_pin_in:
    strh w1, [x11, #N_BLK]
    IR_BLOCK x9, x1
    ldrh w10, [x9, #B_PINS]
    add w10, w10, #1
    strh w10, [x9, #B_PINS]
    ret

// The read w0 is wanted in the current block: its home becomes the latest
// block that serves every reader -> w0
.Lir_set_home:
    IR_ENTER
    mov w22, w0
    IR_NODE x11, x0
    mov x23, x11
    ldrh w0, [x11, #N_BLK]
    ldr x1, [x28, #IR_CURBLK]
    cbz w0, 1f
    IR_BLOCK x9, x1
    ldrb w9, [x9, #B_DEAD]
    cbnz w9, 3f
    IR_BLOCK x9, x0
    ldrb w9, [x9, #B_DEAD]
    cbnz w9, 1f
    bl .Lir_common_dom
    strh w0, [x23, #N_BLK]
    b 3f
1:
    bl .Lir_pin_in
3:
    mov w0, w22
    IR_LEAVE

// Element read; out of range it is zero, in an array the initial element.
// w0 = buffer, w1 = EK_*, w2 = index -> w0 = node, w1 = TY_INT or TY_FLOAT,
// the register class
.Lir_load:
    IR_ENTER
    mov w20, w1
    cmp w1, #EK_STR
    b.eq 1f
    bl .Lir_access
    b 2f
1:
    mov w20, #EK_U8
    bl .Lir_access_str
2:
    sub w9, w20, #EK_F64
    cmp w9, #(EK_F32 - EK_F64)
    ccmp w20, #EK_FREF, #4, hi
    cset w21, eq                // float result
    mov w0, #IR_LOAD
    orr w0, w0, w21, lsl #8
    orr w0, w0, w20, lsl #16
    add x9, x28, #IR_CUR
    ldrh w2, [x9, #(IR_SLOT_MEM * 2)]
    bl .Lir_gvn
    bl .Lir_set_home
    mov w1, w21
    IR_LEAVE

// Element write, skipped when the index is out of range. w0 = buffer,
// w1 = EK_*, w2 = index, w3 = value of the element's register class
.Lir_store:
    IR_ENTER
    mov w20, w1
    mov w21, w3
    bl .Lir_access
    bfi x1, x21, #48, #16
    mov w0, #IR_STORE
    orr w0, w0, #(IR_T_MEM << 8)
    orr w0, w0, w20, lsl #16
    mov x2, #0
    bl .Lir_node
    bl .Lir_pin
    add x9, x28, #IR_CUR
    strh w0, [x9, #(IR_SLOT_MEM * 2)]
    IR_LEAVE

// A nested structure left out of a literal is null, and following it stops
// the program. That must neither vanish nor happen in a loop that would not
// have got there: the check stays where it was written, the reads that rely
// on it are free to move. w0 = pointer -> w0 = check that covers this block.
.Lir_nonnull:
    IR_ENTER
    mov w20, w0
    ldr x21, [x28, #IR_CURBLK]
1:
    // A loop is entered only to run its first block
    IR_BLOCK x9, x21
    ldrb w10, [x9, #B_DEAD]
    cbnz w10, 2f
    ldrh w10, [x9, #B_LOOP]
    cbz w10, 2f
    add x11, x28, #IR_LOOPS
    add x11, x11, x10, lsl #5
    ldrh w12, [x11, #L_HEAD]
    ldrh w13, [x11, #L_NODE0]
    cmp w12, w21
    ccmp w20, w13, #2, eq
    b.hs 2f
    ldrh w21, [x9, #B_IDOM]
    b 1b
2:
    ldr x22, [x28, #IR_CHECKS]
3:
    cbz x22, 6f
    IR_NODE x9, x22
    ldrh w10, [x9, #N_A]
    ldrh w11, [x9, #N_BLK]
    cmp w10, w20
    b.ne 5f
    IR_BLOCK x12, x11
    ldrh w12, [x12, #B_DDEPTH]
    mov w13, w21
4:
    IR_BLOCK x14, x13
    ldrh w15, [x14, #B_DDEPTH]
    cmp w15, w12
    b.ls 41f
    ldrh w13, [x14, #B_IDOM]
    b 4b
41:
    mov w0, w22
    cmp w13, w11
    b.eq 7f
5:
    ldr x22, [x9, #N_IMM]
    b 3b
6:
    mov w0, #IR_NULLCHK
    orr w0, w0, #(IR_T_MEM << 8)
    mov w1, w20
    ldr x2, [x28, #IR_CHECKS]
    bl .Lir_node
    str x0, [x28, #IR_CHECKS]
    mov x1, x21
    bl .Lir_pin_in
7:
    IR_LEAVE

// Field read: w0 = structure, w1 = field type, w2 = number -> w0 = node, w1 = type
.Lir_get:
    IR_ENTER
    mov w20, w0
    mov w21, w1
    mov w22, w2
    bl .Lir_nonnull
    mov w23, w0
    add x9, x28, #IR_CUR
    ldrh w24, [x9, #(IR_SLOT_FIELDS * 2)]
1:
    // Equal numbers are the only fields that can share an address
    IR_NODE x9, x24
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_PUT
    b.ne 3f
    ldrb w10, [x9, #N_AUX]
    cmp w10, w22
    b.eq 2f
    ldrh w24, [x9, #N_IMM]
    b 1b
2:
    ldrh w10, [x9, #N_A]
    cmp w10, w20
    b.ne 21f
    ldrh w0, [x9, #N_B]         // the value just written
    b 4f
21:
    // Two literals are two structures: a write to one leaves the other
    IR_NODE x11, x10
    IR_NODE x12, x20
    ldrb w13, [x11, #N_OP]
    ldrb w14, [x12, #N_OP]
    ldr x11, [x11, #N_IMM]
    ldr x12, [x12, #N_IMM]
    // ... and neither is an element of an array, whose address alone is
    // a sum or the start of the data
    cmp w13, #IR_ADD
    ccmp w13, #IR_HDR, #4, ne
    cset w15, eq
    cmp w14, #IR_ADD
    ccmp w14, #IR_HDR, #4, ne
    cset w16, eq
    cmp w15, w16
    b.ne 22f
    cmp w13, #IR_CALL
    ccmp w14, #IR_CALL, #0, eq
    b.ne 3f
    and x11, x11, x12
    tbz x11, #63, 3f            // IR_CALL_NEW
22:
    ldrh w24, [x9, #N_IMM]
    b 1b
3:
    cmp w21, #TY_FLOAT
    cset w9, eq
    mov w0, #IR_FIELD
    orr w0, w0, w9, lsl #8
    orr w0, w0, w22, lsl #16
    mov w1, w20
    orr x2, x24, x23, lsl #16
    bl .Lir_gvn
    bl .Lir_set_home
4:
    mov w1, w21
    IR_LEAVE

// Field write: w0 = structure, w2 = number, w3 = value
.Lir_put:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w1, w0
    bfi x1, x3, #16, #16
    mov w0, #IR_PUT
    orr w0, w0, #(IR_T_MEM << 8)
    orr w0, w0, w2, lsl #16
    add x9, x28, #IR_CUR
    ldrh w2, [x9, #(IR_SLOT_FIELDS * 2)]
    bl .Lir_node
    bl .Lir_pin
    add x9, x28, #IR_CUR
    strh w0, [x9, #(IR_SLOT_FIELDS * 2)]
    ldp x29, x30, [sp], #16
    ret
