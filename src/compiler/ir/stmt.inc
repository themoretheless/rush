// =========================================================================
// Statements. They move the cursor, write IR_CUR and open blocks. Only
// scalar and buffer statements and plain calls are known; the rest ends the
// attempt.
// =========================================================================

// Same as .Lir_write for a name bound here
.Lir_bind:
    mov x9, #1
    lsl x9, x9, x0
    ldr x10, [x28, #IR_DECLARED]
    orr x10, x10, x9
    str x10, [x28, #IR_DECLARED]
// w0 = slot, w1 = node: the slot holds this value from here on
.Lir_write:
    add x9, x28, #IR_CUR
    strh w1, [x9, w0, uxtw #1]
    mov x9, #1
    lsl x9, x9, x0
    ldr x10, [x28, #IR_ASSIGNED]
    orr x10, x10, x9
    str x10, [x28, #IR_ASSIGNED]
    ret

.Lirp_block:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #TOK_LBRACE
    bl .Lirp_expect
1:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 2f
    bl .Lirp_stmt
    b 1b
2:
    ldp x29, x30, [sp], #16
    b .Ladvance

.Lirp_stmt:
    IR_STACK_GUARD
    IR_ENTER
    bl .Lpeek_kind
    mov w21, w0
    bl .Lcur_tok
    mov x20, x0
    cmp w21, #TOK_IDENT
    b.eq .Lips_assign
    cmp w21, #TOK_KW_IF
    b.eq .Lips_if
    cmp w21, #TOK_KW_LET
    ccmp w21, #TOK_KW_MUT, #4, ne
    b.eq .Lips_let
    cmp w21, #TOK_KW_WHILE
    b.eq .Lips_while
    cmp w21, #TOK_KW_FOR
    b.eq .Lips_for
    cmp w21, #TOK_KW_LOOP
    b.eq .Lips_loop
    IS_ONE_OF w21, TOK_KW_BREAK, TOK_KW_CONTINUE
    b.eq .Lips_leave
    cmp w21, #TOK_KW_RETURN
    b.eq .Lips_return
    b .Lir_bail
.Lips_done:
    IR_LEAVE

// name(arguments), run for what it does: its value is dropped
.Lips_call:
    bl .Lirp_expr
    bl .Lirp_value
    b .Lips_done

// let [mut] name [: type] = value
.Lips_let:
    bl .Ladvance
    cmp w21, #TOK_KW_LET
    b.ne 1f
    mov w0, #TOK_KW_MUT
    bl .Lmatch
1:
    bl .Lcur_tok
    mov x20, x0
    mov w0, #TOK_IDENT
    bl .Lirp_expect
    mov w23, #-1                // declared type
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 2f
    bl .Lpeek_next_kind         // only a plain type name
    cmp w0, #TOK_EQ
    b.ne .Lir_bail
    bl .Lparse_type
    bic w23, w0, #TY_CONST
2:
    mov w0, #TOK_EQ
    bl .Lirp_expect
    bl .Lirp_expr
    bl .Lirp_value
    mov w21, w0
    mov w22, w1
    cmn w23, #1
    b.eq 3f
    cmp w22, w23
    b.eq 3f
    cmp w23, #TY_FLOAT
    b.ne .Lir_bail
    bl .Lir_to_float
    mov w21, w0
    mov w22, #TY_FLOAT
3:
    bl .Lirp_local
    cmp w1, w22
    b.ne .Lir_bail
    mov w1, w21
    bl .Lir_bind
    b .Lips_done

// name op= value, and the same for name.field, name[index], name.field[index]
.Lips_assign:
    bl .Lpeek_next_kind
    mov w21, w0                 // operator token
    cmp w0, #TOK_LPAREN
    b.eq .Lips_call
    IS_ONE_OF w0, TOK_LBRACKET, TOK_DOT
    b.eq .Lips_place
    bl .Lis_assign_tok
    cbz w0, .Lir_bail
    bl .Lirp_bound
    mov w22, w0
    mov w23, w1
    bl .Ladvance
    bl .Ladvance
    bl .Lirp_expr
    bl .Lirp_value
    cmp w21, #TOK_EQ
    b.ne 1f
    cmp w1, w23
    b.eq 2f
    cmp w23, #TY_FLOAT          // only an int for a float variable converts
    b.ne .Lir_bail
    bl .Lir_to_float
    b 2f
1:
    cmp w23, #TY_FLOAT
    b.hi .Lir_bail
    mov w24, w0
    mov w25, w1
    mov w0, w22
    bl .Lir_read
    mov w1, w0
    mov w2, w24
    mov w3, w25
    mov w0, w21
    mov w4, w23
    bl .Lir_compound
2:
    mov w1, w0
    mov w0, w22
    bl .Lir_write
    b .Lips_done

.Lips_place:
    bl .Lirp_name
1:
    mov w22, w0
    mov w23, w1
    bl .Lpeek_kind
    mov w9, w0
    mov w0, w22
    mov w1, w23
    cmp w9, #TOK_LBRACKET
    b.eq .Lips_element
    cmp w9, #TOK_DOT
    b.ne .Lir_bail
    bl .Lirp_field
    mov w23, w1
    mov w24, w2
    bl .Lpeek_kind
    mov w21, w0
    bl .Lis_assign_tok
    cbnz w0, .Lips_field
    mov w0, w22
    mov w1, w23
    mov w2, w24
    bl .Lir_get
    b 1b

// w22 = structure, w23 = field type, w24 = its number, w21 = operator
.Lips_field:
    bl .Ladvance
    cmp w21, #TOK_EQ
    b.eq 1f
    cmp w23, #TY_FLOAT
    b.hi .Lir_bail
    // The old value is read before the right side, which may call, runs
    mov w0, w22
    mov w1, w23
    mov w2, w24
    bl .Lir_get
    mov w25, w0
1:
    bl .Lirp_expr
    bl .Lirp_value
    cmp w1, w23
    b.ne .Lir_bail
    cmp w21, #TOK_EQ
    b.eq 2f
    mov w2, w0
    mov w1, w25
    mov w3, w23
    mov w0, w21
    mov w4, w23
    bl .Lir_compound
2:
    mov w3, w0
    mov w0, w22
    mov w2, w24
    bl .Lir_put
    b .Lips_done

.Lips_element:
    bl .Lirp_index
    cmp w1, #EK_STR
    b.eq .Lir_bail
    mov w23, w1
    mov w24, w2
    mov w22, w0
    mov w20, w3                 // type of an element; TY_FLOAT = they are floats
    bl .Lpeek_kind
    mov w21, w0
    bl .Lis_assign_tok
    cbz w0, .Lir_bail
    bl .Ladvance
    bl .Lirp_expr
    bl .Lirp_value
    cmp w20, #TY_FLOAT
    b.ls 0f
    // A string, a range or a structure is stored as it is, and only by '='
    cmp w1, w20
    b.ne .Lir_bail
    cmp w21, #TOK_EQ
    b.ne .Lir_bail
    cmp w23, #EK_VAL
    b.ne 3f
    mov w4, w0
    mov w0, w22
    mov w2, w24
    mov w3, w20
    bl .Lir_set_element
    b .Lips_done
0:
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    cmp w23, #EK_REF
    ccmp w1, #TY_INT, #4, eq
    b.ne .Lir_bail              // an int[] takes nothing but an int
    cmp w21, #TOK_EQ
    b.ne 2f
    cbnz w20, 1f
    cbnz w1, .Lir_bail
    b 3f
1:
    bl .Lir_to_float
    b 3f
2:
    cbnz w20, 21f
    cbnz w1, .Lir_bail          // int element, float operand
    // The zero check belongs inside the bounds check: literals only
    IS_ONE_OF w21, TOK_SLASH_EQ, TOK_PERCENT_EQ
    b.ne 21f
    IR_NODE x9, x0
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_CONST
    b.ne .Lir_bail
21:
    mov w25, w0
    stp x1, xzr, [sp, #-16]!
    mov w0, w22
    mov w1, w23
    mov w2, w24
    bl .Lir_load
    ldp x3, xzr, [sp], #16
    mov w1, w0
    mov w2, w25
    mov w0, w21
    mov w4, w20
    bl .Lir_compound
3:
    mov w3, w0
    mov w0, w22
    mov w1, w23
    mov w2, w24
    bl .Lir_store
    b .Lips_done

// w0 = op= token, w1 = old value, w2 = operand, w3 = operand type,
// w4 = TY_INT or TY_FLOAT of the target -> w0 = new value
.Lir_compound:
    IR_ENTER
    mov w20, w0
    mov w21, w1
    mov w22, w2
    cbnz w4, 2f
    cbnz w3, .Lir_bail
    IS_ONE_OF w20, TOK_SLASH_EQ, TOK_PERCENT_EQ
    b.ne 1f
    mov w0, w22
    bl .Lir_divisor
    cmp w20, #TOK_PERCENT_EQ
    b.ne 1f
    mov w1, w21
    mov w2, w22
    bl .Lir_rem
    b 3f
1:
    sub w0, w20, #(TOK_PLUS_EQ - IR_ADD)
    sub w9, w20, #(TOK_AMP_EQ - IR_AND)
    cmp w20, #TOK_SLASH_EQ
    csel w0, w0, w9, ls
    mov w1, w21
    mov w2, w22
    bl .Lir_int
    b 3f
2:
    cmp w20, #TOK_SLASH_EQ
    b.hi .Lir_bail
    mov w0, w22
    mov w1, w3
    bl .Lir_to_float
    mov w1, w21
    bfi x1, x0, #16, #16
    sub w0, w20, #(TOK_PLUS_EQ - IR_FADD)
    orr w0, w0, #(IR_T_FP << 8)
    mov x2, #0
    bl .Lir_gvn
3:
    IR_LEAVE

// Condition at the cursor -> w0 = edges when true, w1 = edges when false,
// w2 = the tested node, or IR_JUMP when several branches decide
.Lirp_cond:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lirp_expr
    str x0, [sp, #16]
    cmp w0, #IR_JUMP
    b.ne 1f
    ldr x0, [x28, #IR_JT]
    ldr x1, [x28, #IR_JF]
    b 2f
1:
    cmp w1, #TY_FLOAT
    b.hi .Lir_bail
    bl .Lir_truth
    str x0, [sp, #16]
    bl .Lir_br
2:
    ldr x2, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lips_if:
    bl .Lirp_if
    b .Lips_done

// if condition { } [else if ... | else { }]
// Frame: [0] condition, [8] block before, [16] false edges, [24] node count,
//        [32] then block, [40] else block or 0
.Lirp_if:
    IR_STACK_GUARD
    IR_ENTER
    sub sp, sp, #48
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_KW_LET
    b.eq .Lir_bail
    bl .Lirp_cond
    ldr x9, [x28, #IR_CURBLK]
    stp x2, x9, [sp]
    ldr x9, [x28, #IR_NNODES]
    stp x1, x9, [sp, #16]
    bl .Lir_open
    ldr x9, [x28, #IR_CURBLK]
    stp x9, xzr, [sp, #32]
    bl .Lirp_block
    bl .Lir_jmp
    mov w20, w0                 // edge out of the then part
    ldr w21, [sp, #16]
    mov w0, #TOK_KW_ELSE
    bl .Lmatch
    cbz w0, 2f
    mov w0, w21
    bl .Lir_open
    ldr x9, [x28, #IR_CURBLK]
    str x9, [sp, #40]
    bl .Lpeek_kind
    cmp w0, #TOK_KW_IF
    b.ne 1f
    bl .Lirp_if
    b 11f
1:
    bl .Lirp_block
11:
    bl .Lir_jmp
    mov w21, w0                 // edge out of the else part
2:
    mov x0, sp
    mov w1, w20
    mov w2, w21
    bl .Lir_flatten
    cbnz w0, 3f
    mov w0, w20
    mov w1, w21
    bl .Lir_cat
    bl .Lir_open
3:
    add sp, sp, #48
    IR_LEAVE

// Replace a small if by selects. x0 = frame of .Lirp_if, w1 / w2 = edges
// leaving the two sides -> w0 = 1 when done.
#define FLATTEN_NODES           12
#define FLATTEN_SLOTS           3
.Lir_flatten:
    IR_ENTER
    sub sp, sp, #16
    mov x20, x0
    cbz w1, 9f
    cbz w2, 9f
    add x9, x28, #IR_EDGES
    ldr x21, [x9, w1, uxtw #3]
    ldr x22, [x9, w2, uxtw #3]
    lsr x10, x22, #48
    cbnz x10, 9f                // several edges skip the then part
    ldr w23, [x20]
    cmp w23, #IR_JUMP
    b.eq 9f
    IR_NODE x9, x23
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_CONST
    b.eq 9f
    // Each side must be the one block it started as, without effects
    ldr x9, [x20, #32]
    cmp w9, w21, uxth
    b.ne 9f
    IR_BLOCK x10, x9
    ldrh w10, [x10, #B_PINS]
    cbnz w10, 9f
    ldr x9, [x20, #40]
    cbz x9, 1f
    cmp w9, w22, uxth
    b.ne 9f
    IR_BLOCK x10, x9
    ldrh w10, [x10, #B_PINS]
    cbnz w10, 9f
1:
    // Running both sides has to be cheaper than one mispredicted branch
    ldr x9, [x20, #24]
    ldr x10, [x28, #IR_NNODES]
    sub x11, x10, x9
    cmp x11, #FLATTEN_NODES
    b.hi 9f
2:
    cmp x9, x10
    b.hs 3f
    IR_NODE x11, x9
    ldrb w11, [x11, #N_OP]
    add x9, x9, #1
    IS_ONE_OF w11, IR_DIV, IR_FDIV, IR_FSQRT
    b.ne 2b
    b 9f
3:
    ubfx x0, x21, #32, #16
    bl .Lir_snap_ptr
    mov x21, x9
    ubfx x0, x22, #32, #16
    bl .Lir_snap_ptr
    mov x22, x9
    mov w9, #0
    mov w10, #0
4:
    ldrh w11, [x21, x9, lsl #1]
    ldrh w12, [x22, x9, lsl #1]
    cmp w11, w12
    cinc w10, w10, ne
    add x9, x9, #1
    cmp x9, #IR_NSLOTS
    b.lo 4b
    cmp w10, #FLATTEN_SLOTS
    b.hi 9f
    // Commit: continue in the block before the branch
    ldr x9, [x20, #8]
    str x9, [x28, #IR_CURBLK]
    IR_BLOCK x10, x9
    strb wzr, [x10, #B_TERM]
    mov w11, #1
    ldr x9, [x20, #32]
    IR_BLOCK x10, x9
    strb w11, [x10, #B_DEAD]
    ldr x9, [x20, #40]
    cbz x9, 5f
    IR_BLOCK x10, x9
    strb w11, [x10, #B_DEAD]
5:
    mov w24, #0
6:
    ldrh w25, [x21, x24, lsl #1]
    ldrh w0, [x22, x24, lsl #1]
    cmp w25, w0
    b.eq 8f
    str x0, [sp]
    cbnz w0, 61f
    mov w0, w24
    bl .Lir_livein
    str x0, [sp]
61:
    cbnz w25, 62f
    mov w0, w24
    bl .Lir_livein
    mov w25, w0
62:
    mov w0, w24
    bl .Lir_slot_class
    mov w3, w0
    ldr x2, [sp]
    mov w1, w25
    mov w0, w23
    bl .Lir_select
    mov w25, w0
8:
    add x9, x28, #IR_CUR
    strh w25, [x9, x24, lsl #1]
    add w24, w24, #1
    cmp w24, #IR_NSLOTS
    b.lo 6b
    mov w0, #1
    b 10f
9:
    mov w0, #0
10:
    add sp, sp, #16
    IR_LEAVE

// break, continue
.Lips_leave:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbz w9, .Lir_bail           // a label on the same line
1:
    bl .Lir_jmp
    mov w1, w0
    mov x22, #IR_BRK
    mov x9, #IR_CONT
    cmp w21, #TOK_KW_BREAK
    csel x22, x22, x9, eq
    ldr x0, [x28, x22]
    bl .Lir_cat
    str x0, [x28, x22]
    mov w0, #0
    bl .Lir_open
    b .Lips_done

// return [value]
.Lips_return:
    ldr x9, [x19, #COMP_FN_RET_PATCH_PTR]
    cbz x9, .Lir_bail
    ldr x9, [x19, #COMP_REGION_DEPTH]
    ldr x10, [x19, #COMP_SCOPE_DEPTH]
    orr x9, x9, x10
    cbnz x9, .Lir_bail
    bl .Ladvance
    bl .Lpeek_kind
    IS_ONE_OF w0, TOK_EOF, TOK_RBRACE, TOK_SEMI
    b.eq 1f
    bl .Lcur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz w9, 1f
    bl .Lirp_expr
    bl .Lirp_value
    b 2f
1:
    mov x0, #0
    bl .Lir_const
    mov w1, #TY_INT
2:
    mov w22, w0
    ldr x9, [x19, #COMP_DECL_RET]
    sub w9, w9, #1
    ldr x10, [x19, #COMP_DECL_RET]
    cbnz x10, 3f
    ldr w9, [x19, #COMP_FN_RET_TY]
    bic w9, w9, #TY_CONST
    cmp w9, w1
    b.ne .Lir_bail
    b 4f
3:
    bic w9, w9, #TY_CONST
    cmp w9, w1
    b.eq 4f
    cmp w9, #TY_FLOAT
    b.ne .Lir_bail
    bl .Lir_to_float
    mov w22, w0
4:
    ldr x9, [x28, #IR_CURBLK]
    IR_BLOCK x9, x9
    strh w22, [x9, #B_COND]
    mov w10, #BT_RET
    strb w10, [x9, #B_TERM]
    mov w0, #0
    bl .Lir_open
    b .Lips_done

// Look over the loop whose header starts at the cursor
// -> x0 = slots assigned in it, w1 = memory written: 1 elements, 2 fields
.Lirp_scan:
    IR_ENTER
    sub sp, sp, #32
    ldr x21, [x19, #COMP_POS]
    ldr x22, [x19, #COMP_TOK_CNT]
    ldr x9, [x19, #COMP_TOKS]
    add x23, x9, x21, lsl #5
    mov x24, #0                 // slots
    mov w25, #0                 // brace depth of the body
    stp xzr, xzr, [sp]
    str xzr, [sp, #16]          // brace depth of a literal in the header
1:
    add x9, x21, #1
    cmp x9, x22
    b.hs .Lir_bail
    ldr w9, [x23, #TOK_KIND_OFF]
    cmp w9, #TOK_LBRACE
    b.eq 8f
    cmp w9, #TOK_RBRACE
    b.eq 4f
    cmp w9, #TOK_RBRACKET
    b.eq 3f
    cmp w9, #TOK_IDENT
    b.ne 5f
    ldur w10, [x23, #-TOK_SIZE]
    cmp w10, #TOK_DOT
    mov w9, #2
    b.eq 31f
    cmp w10, #TOK_KW_LET
    ccmp w10, #TOK_KW_MUT, #4, ne
    b.eq 2f
    ldr w0, [x23, #TOK_SIZE]
    cmp w0, #TOK_KW_IN
    b.eq 2f
    cmp w0, #TOK_LPAREN
    b.eq 7f
    bl .Lis_assign_tok
    cbz w0, 5f
2:
    mov x20, x23
    bl .Lirp_local
    mov x9, #1
    lsl x9, x9, x0
    orr x24, x24, x9
    b 5f
3:
    mov w9, #3                  // an element may be a structure kept in the array
31:
    str x9, [sp, #8]
    ldr w0, [x23, #TOK_SIZE]
    bl .Lis_assign_tok
    cbz w0, 5f
    ldp x9, x10, [sp]
    orr x9, x9, x10
    str x9, [sp]
    b 5f
4:
    cbz w25, 41f
    sub w25, w25, #1
    cbz w25, 6f
    b 5f
41:
    ldr x9, [sp, #16]
    cbz x9, .Lir_bail
    sub x9, x9, #1
    str x9, [sp, #16]
5:
    add x21, x21, #1
    add x23, x23, #TOK_SIZE
    b 1b
8:
    // The brace behind a structure's name opens a literal, which writes
    // fields; in the header it is not the body
    ldur w9, [x23, #-TOK_SIZE]
    cmp w9, #TOK_IDENT
    b.ne 82f
    sub x0, x23, #TOK_SIZE
    bl .Lfind_struct
    tbz x0, #63, 81f
    sub x0, x23, #TOK_SIZE
    bl .Lfind_gstruct
    tbnz x0, #63, 82f
81:
    ldr x9, [sp]
    orr x9, x9, #2
    str x9, [sp]
    cbnz w25, 83f
    b 84f
82:
    ldr x9, [sp, #16]
    cbnz w25, 83f
    cbz x9, 83f
84:
    ldr x9, [sp, #16]
    add x9, x9, #1
    str x9, [sp, #16]
    b 5b
83:
    add w25, w25, #1
    b 5b
7:
    // A function of the program may write whatever it can reach
    mov x0, x23
    bl .Lfind_fn
    tbnz x0, #63, 71f
    ldr x9, [sp]
    orr x9, x9, #3
    str x9, [sp]
    b 5b
71:
    // A routine of the runtime writes buffers at most
    mov x0, x23
    bl .Lirp_leaf
    cbz x0, 5b
    ldrb w10, [x0, #LEAF_WRITES]
    ldr x9, [sp]
    orr x9, x9, x10
    str x9, [sp]
    b 5b
6:
    mov x0, x24
    ldr x1, [sp]
    add sp, sp, #32
    IR_LEAVE

// Loop body, then everything that leads back to the condition, in one block
.Lirp_body:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lirp_block
    bl .Lir_jmp
    ldr x1, [x28, #IR_CONT]
    bl .Lir_cat
    bl .Lir_open
    ldp x29, x30, [sp], #16
    ret

// Close loop x23 = header: w0 = edges that repeat it, w1 = edges that leave.
// [sp] of the caller holds the edges that never entered, then IR_BRK, IR_CONT.
.Lirp_close:
    mov w2, #0
.Lirp_close_range:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w1
    mov w21, w2                 // repair an inclusive range's natural exit
    cbz w0, 1f
    add x9, x28, #IR_EDGES
    ldr x9, [x9, w0, uxtw #3]
    lsr x9, x9, #48
    cbz x9, 1f
    bl .Lir_open                // a header has exactly one back edge
    bl .Lir_jmp
1:
    mov w1, w23
    bl .Lir_loop_end
    cbz w21, 2f
    cbz w20, 2f
    mov w0, w20
    bl .Lips_for_exit
    mov w20, w0
2:
    ldr x0, [sp, #32]
    mov w1, w20
    bl .Lir_cat
    ldr x1, [x28, #IR_BRK]
    bl .Lir_cat
    ldp x9, x10, [sp, #40]
    str x9, [x28, #IR_BRK]
    str x10, [x28, #IR_CONT]
    bl .Lir_open
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// while condition { }: the condition is read twice, once as the guard in
// front and once at the bottom, so an iteration takes a single branch.
.Lips_while:
    sub sp, sp, #32
    bl .Ladvance
    bl .Lirp_scan
    mov x20, x0
    mov w21, w1
    ldr x22, [x19, #COMP_POS]
    ldr x9, [x28, #IR_BRK]
    ldr x10, [x28, #IR_CONT]
    stp x9, x10, [sp, #8]
    str xzr, [x28, #IR_BRK]
    str xzr, [x28, #IR_CONT]
    bl .Lirp_cond
    str x1, [sp]
    bl .Lir_open
    mov x0, x20
    mov w1, w21
    bl .Lir_loop_begin
    mov w23, w0
    bl .Lirp_body
    ldr x24, [x19, #COMP_POS]
    str x22, [x19, #COMP_POS]
    bl .Lirp_cond
    str x24, [x19, #COMP_POS]
    bl .Lirp_close
    add sp, sp, #32
    b .Lips_done

// loop { }
.Lips_loop:
    sub sp, sp, #32
    bl .Ladvance
    bl .Lirp_scan
    mov x20, x0
    mov w21, w1
    ldr x9, [x28, #IR_BRK]
    ldr x10, [x28, #IR_CONT]
    stp xzr, x9, [sp]
    str x10, [sp, #16]
    str xzr, [x28, #IR_BRK]
    str xzr, [x28, #IR_CONT]
    mov x0, x20
    mov w1, w21
    bl .Lir_loop_begin
    mov w23, w0
    bl .Lirp_body
    bl .Lir_jmp
    mov w1, #0
    bl .Lirp_close
    add sp, sp, #32
    b .Lips_done

// for name in a .. b { }, a ..= b, a .., irange(a, b), range_iter(a, b)
// w21 = condition code, 0 when the range has no end
.Lips_for:
    sub sp, sp, #32
    bl .Ladvance
    bl .Lirp_scan
    stp x0, x1, [sp, #-16]!
    bl .Lcur_tok
    mov x20, x0
    bl .Lirp_local
    cbnz w1, .Lir_bail
    mov w22, w0                 // slot of the variable
    bl .Ladvance
    mov w0, #TOK_KW_IN
    bl .Lirp_expect
    ldr x9, [x28, #IR_BRK]
    ldr x10, [x28, #IR_CONT]
    stp x9, x10, [sp, #24]
    str xzr, [x28, #IR_BRK]
    str xzr, [x28, #IR_CONT]
    bl .Lcur_tok
    mov x20, x0
    TOK_EQ_X20 .Ls_range_iter, 10
    cbnz w0, 1f
    TOK_EQ_X20 .Ls_irange, 6
    cbz w0, 2f
1:
    bl .Ladvance
    mov w0, #TOK_LPAREN
    bl .Lirp_expect
    mov w0, #1
    bl .Lips_bound
    mov w0, #TOK_COMMA
    bl .Lirp_expect
    mov w21, #CC_LT
    bl .Lirp_expr
    bl .Lirp_value
    cbnz w1, .Lir_bail
    mov w24, w0
    mov w0, #TOK_RPAREN
    bl .Lirp_expect
    b 4f
2:
    mov w0, #7
    bl .Lips_bound
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT_EQ
    mov w21, #CC_LE
    b.eq 3f
    cmp w0, #TOK_DOTDOT
    b.ne .Lir_bail
    mov w21, #CC_LT
3:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.eq 5f
    mov w0, #7
    bl .Lirp_binary
    bl .Lirp_value
    cbnz w1, .Lir_bail
    mov w24, w0                 // end, evaluated once
4:
    bl .Lips_for_test
    str x1, [sp, #16]
    bl .Lir_open
    b 6f
5:
    cmp w21, #CC_LT
    b.ne .Lir_bail
    mov w21, #0
    str xzr, [sp, #16]
6:
    mov w20, #0
    cmp w21, #CC_LE
    b.ne 7f
    // Keep the normal latch if end + 1 cannot overflow.
    IR_NODE x9, x24
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.ne 61f
    ldr x10, [x9, #N_IMM]
    mov x11, #0x7fffffffffffffff
    cmp x10, x11
    b.ne 7f
61:
    // Rotate the increment to the top. The back edge tests i < end
    // and still compares the induction step (needed by loop versioning).
    // start - 1 is private and wraps back to start in the first step.
    mov w20, #1
    mov w21, #CC_LT
    mov x0, #-1
    bl .Lips_for_step
7:
    ldp x0, x1, [sp], #16
    bl .Lir_loop_begin
    mov w23, w0
    cbz w20, 8f
    mov x0, #1
    bl .Lips_for_step
8:
    bl .Lirp_body
    cbnz w20, 9f
    mov x0, #1
    bl .Lips_for_step
9:
    cbz w21, 10f
    bl .Lips_for_test
    b 11f
10:
    bl .Lir_jmp
    mov w1, #0
11:
    mov w2, w20
    bl .Lirp_close_range
    add sp, sp, #32
    b .Lips_done

// Add the constant x0 to the range index, slot w22.
.Lips_for_step:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lir_const
    mov w2, w0
    add x9, x28, #IR_CUR
    ldrh w1, [x9, x22, lsl #1]
    mov w0, #IR_ADD
    bl .Lir_int
    mov w1, w0
    mov w0, w22
    ldp x29, x30, [sp], #16
    b .Lir_write

// Saturate the exposed next index at MAX on the natural exit edge w0.
// Breaks and empty ranges join later, retaining their own index.
.Lips_for_exit:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lir_open
    mov x0, #1
    bl .Lips_for_step
    mov x0, #0x7fffffffffffffff
    bl .Lir_const
    mov w2, w0
    mov w1, w24
    mov w0, #CC_EQ
    bl .Lir_icmp
    mov w1, w24
    add x9, x28, #IR_CUR
    ldrh w2, [x9, x22, lsl #1]
    mov w3, #IR_T_INT
    bl .Lir_select
    mov w1, w0
    mov w0, w22
    bl .Lir_write
    ldp x29, x30, [sp], #16
    b .Lir_jmp

// First bound of precedence w0 goes straight into the variable w22
.Lips_bound:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lirp_binary
    bl .Lirp_value
    cbnz w1, .Lir_bail
    mov w1, w0
    mov w0, w22
    ldp x29, x30, [sp], #16
    b .Lir_bind

// Variable w22 against the end w24 under condition w21 -> edges as .Lir_br
.Lips_for_test:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x9, x28, #IR_CUR
    ldrh w1, [x9, x22, lsl #1]
    mov w2, w24
    mov w0, w21
    bl .Lir_icmp
    ldp x29, x30, [sp], #16
    b .Lir_br
