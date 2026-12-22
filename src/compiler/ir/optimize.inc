// =========================================================================
// Graph passes: drop redundant phis, count uses, choose instructions, and
// give every floating node the cheapest block that still dominates its uses.
// =========================================================================

// x0 = node address -> x0 = the (up to four) values it reads, packed as u16.
// A select reads the operands of its compare: flags never outlive one node.
// A call writes constants into the argument registers itself. Phi operands
// belong to the edges and are not listed. Gaps are zero. Uses x9, x10.
.Lir_operands:
    ldrb w9, [x0, #N_OP]
    ldr x10, [x0, #N_A]
    cmp w9, #IR_PHI
    b.eq 1f
    cmp w9, #IR_CALL
    b.eq 3f
    cmp w9, #IR_SELECT
    mov x0, x10
    b.eq 2f
    ret
1:
    mov x0, #0
    ret
2:
    and w9, w10, #0xFFFF
    IR_NODE x9, x9
    ldr w9, [x9, #N_A]          // both compare operands
    lsr x10, x10, #16
    orr x0, x9, x10, lsl #32
    ret
3:
    mov w0, #4
4:
    and x9, x10, #0xFFFF
    IR_NODE x9, x9
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_FCONST          // IR_CONST, IR_FCONST, and no argument at all
    b.hi 5f
    and x10, x10, #~0xFFFF
5:
    ror x10, x10, #16
    subs w0, w0, #1
    b.ne 4b
    mov x0, x10
    ret

// x0 = node address -> x0 = its fifth operand unless that is a constant
.Lir_operand5:
    ldrh w9, [x0, #N_E]
    IR_NODE x10, x9
    ldrb w10, [x10, #N_OP]
    cmp w10, #IR_FCONST
    csel x0, xzr, x9, ls
    ret

// Same for the terminator of the block at x0; constants to return need no register
.Lir_exit_operands:
    ldrb w9, [x0, #B_TERM]
    ldrh w10, [x0, #B_COND]
    mov x0, #0
    cmp w9, #BT_BR
    b.eq 1f
    cmp w9, #BT_RET
    b.ne 2f
    IR_NODE x9, x10
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_FCONST          // IR_CONST, IR_FCONST
    csel x0, x0, x10, ls
2:
    ret
1:
    IR_NODE x9, x10
    ldr w0, [x9, #N_A]
    ret

// Follow replacements: w0 -> w0. Uses x9, x10.
.Lir_resolve:
    IR_NODE x9, x0
    ldrh w10, [x9, #N_FWD]
    cbz w10, 1f
    sub w0, w10, #1
    b .Lir_resolve
1:
    ret

// A phi whose operands are all one value (or itself) is that value
.Lir_simplify:
    IR_ENTER
1:
    mov w20, #1                 // node
    mov w21, #0                 // something changed
2:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 6f
    IR_NODE x22, x20
    ldrb w9, [x22, #N_OP]
    ldrh w10, [x22, #N_FWD]
    cmp w9, #IR_PHI
    ccmp w10, #0, #0, eq
    b.ne 5f
    ldrb w23, [x22, #N_AUX]
    ldr x9, [x22, #N_IMM]
    add x24, x28, #IR_PHIOPS
    add x24, x24, x9, lsl #1
    mov w25, #-1
3:
    ldrh w0, [x24]
    bl .Lir_resolve
    strh w0, [x24], #2
    cmp w0, w20
    ccmp w0, w25, #4, ne
    b.eq 4f
    cmn w25, #1
    b.ne 5f                     // two different values
    mov w25, w0
4:
    subs w23, w23, #1
    b.ne 3b
    cmn w25, #1
    csel w25, wzr, w25, eq      // only itself: never executed
    add w25, w25, #1
    strh w25, [x22, #N_FWD]
    mov w21, #1
5:
    add w20, w20, #1
    b 2b
6:
    cbnz w21, 1b
    // Rewrite every reference
    mov w20, #1
7:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 10f
    IR_NODE x22, x20
    ldrb w9, [x22, #N_OP]
    cmp w9, #IR_PHI
    b.eq 9f
    IS_READ w9
    b.hi 71f
    ldrh w0, [x22, #N_IMM]
    bl .Lir_resolve
    strh w0, [x22, #N_IMM]
71:
    mov w23, #N_A
8:
    ldrh w0, [x22, x23]
    cbz w0, 81f
    bl .Lir_resolve
    strh w0, [x22, x23]
81:
    add w23, w23, #2
    cmp w23, #N_D
    b.ls 8b
    ldrh w0, [x22, #N_E]
    cbz w0, 9f
    bl .Lir_resolve
    strh w0, [x22, #N_E]
9:
    add w20, w20, #1
    b 7b
10:
    mov w20, #1
11:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 12f
    IR_BLOCK x22, x20
    ldrh w0, [x22, #B_COND]
    bl .Lir_resolve
    strh w0, [x22, #B_COND]
    add w20, w20, #1
    b 11b
12:
    add x22, x28, #IR_CUR
    mov w20, #0
13:
    ldrh w0, [x22, x20, lsl #1]
    bl .Lir_resolve
    strh w0, [x22, x20, lsl #1]
    add w20, w20, #1
    cmp w20, #IR_SLOT_MEM
    b.lo 13b
    IR_LEAVE

// Count one use of w0 and queue it when it is the first. x26 = top of the
// worklist. Uses x9..x11.
.Lir_use:
    cbz w0, 1f
    IR_NODE x9, x0
    ldrh w10, [x9, #N_USES]
    add w10, w10, #1
    strh w10, [x9, #N_USES]
    ldrb w11, [x9, #N_FLAGS]
    tbnz w11, #0, 1f
    orr w11, w11, #NF_LIVE
    strb w11, [x9, #N_FLAGS]
    strh w0, [x26], #2
1:
    ret

// Use the values packed in x20
.Lir_use_packed:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
1:
    cbz x20, 2f
    and w0, w20, #0xFFFF
    lsr x20, x20, #16
    bl .Lir_use
    b 1b
2:
    ldp x29, x30, [sp], #16
    ret

// Use w0 unless it is a constant, which an edge or a store to a home slot
// writes directly
.Lir_use_moved:
    IR_NODE x9, x0
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_FCONST
    b.hi .Lir_use
    ret

// Mark what the program can observe and count uses
.Lir_mark:
    IR_ENTER
    stp x26, xzr, [sp, #-16]!
    add x26, x28, #IR_STACK
    mov w21, #1
1:
    ldr x9, [x28, #IR_NNODES]
    cmp x21, x9
    b.hs 3f
    IR_NODE x22, x21
    strh wzr, [x22, #N_USES]
    ldrb w9, [x22, #N_FLAGS]
    and w9, w9, #~NF_LIVE
    strb w9, [x22, #N_FLAGS]
    ldrb w9, [x22, #N_OP]
    IS_PINNED w9
    b.hi 2f
    ldrh w9, [x22, #N_BLK]
    IR_BLOCK x9, x9
    ldrb w9, [x9, #B_DEAD]
    cbnz w9, 2f
    strh w21, [x26], #2         // roots have no use of their own
2:
    add w21, w21, #1
    b 1b
3:
    mov w21, #1
4:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x21, x9
    b.hs 5f
    IR_BLOCK x0, x21
    add w21, w21, #1
    ldrb w9, [x0, #B_DEAD]
    cbnz w9, 4b
    bl .Lir_exit_operands
    mov x20, x0
    bl .Lir_use_packed
    b 4b
5:
    ldr x21, [x28, #IR_LIVEOUT]
    mov w22, #0
6:
    cbz x21, 8f
    tbz x21, #0, 7f
    add x9, x28, #IR_CUR
    ldrh w0, [x9, x22, lsl #1]
    bl .Lir_use_moved
7:
    lsr x21, x21, #1
    add w22, w22, #1
    b 6b
8:
    // Transitive uses
    add x9, x28, #IR_STACK
    cmp x26, x9
    b.eq 11f
    ldrh w21, [x26, #-2]!
    IR_NODE x22, x21
    ldrb w9, [x22, #N_FLAGS]
    orr w9, w9, #NF_LIVE
    strb w9, [x22, #N_FLAGS]
    ldrb w9, [x22, #N_OP]
    cmp w9, #IR_PHI
    b.eq 9f
    mov x0, x22
    bl .Lir_operands
    mov x20, x0
    bl .Lir_use_packed
    mov x0, x22
    bl .Lir_operand5
    mov x20, x0
    bl .Lir_use_packed
    b 8b
9:
    ldrb w23, [x22, #N_AUX]
    ldr x9, [x22, #N_IMM]
    add x24, x28, #IR_PHIOPS
    add x24, x24, x9, lsl #1
10:
    ldrh w0, [x24], #2
    bl .Lir_use_moved
    subs w23, w23, #1
    b.ne 10b
    b 8b
11:
    ldp x26, xzr, [sp], #16
    IR_LEAVE

// A literal whose address reaches nothing but its own field writes and null
// checks is memory nobody can read: what was read from it, .Lir_get answered
// with the value written. The allocation, the writes and the checks go, and
// what they kept alive is marked again. Runs behind .Lir_mark, which tells
// which readers count.
.Lir_unescaped:
    IR_ENTER
    mov w24, #0                 // something went
    mov w20, #0
1:
    add w20, w20, #1
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 6f
    IR_NODE x22, x20
    ldrb w9, [x22, #N_OP]
    ldrb w10, [x22, #N_FLAGS]
    ldr x11, [x22, #N_IMM]
    cmp w9, #IR_CALL
    b.ne 1b
    tbz w10, #0, 1b             // NF_LIVE
    tbz x11, #63, 1b            // IR_CALL_NEW
    mov w0, w20
    bl .Lir_captured
    cbnz w0, 1b
    mov w23, #0
2:
    add w23, w23, #1
    ldr x9, [x28, #IR_NNODES]
    cmp x23, x9
    b.hs 3f
    IR_NODE x0, x23
    ldrb w9, [x0, #N_OP]
    ldrh w10, [x0, #N_A]
    cmp w9, #IR_PUT
    ccmp w9, #IR_NULLCHK, #4, ne
    ccmp w10, w20, #0, eq
    b.ne 2b
    bl .Lir_drop
    b 2b
3:
    mov x0, x22
    bl .Lir_drop
    // It is not one of the calls a value may have to outlast
    ldr x9, [x28, #IR_NCALLS]
    add x10, x28, #IR_CALLS
    mov x11, #0
    mov x12, #0
4:
    cmp x11, x9
    b.hs 5f
    ldrh w13, [x10, x11, lsl #1]
    add x11, x11, #1
    cmp w13, w20
    b.eq 4b
    strh w13, [x10, x12, lsl #1]
    add x12, x12, #1
    b 4b
5:
    str x12, [x28, #IR_NCALLS]
    mov w24, #1
    b 1b
6:
    cbz w24, 7f
    bl .Lir_mark
7:
    IR_LEAVE

// Node x0 does nothing from now on: an unused zero. Leaf.
.Lir_drop:
    mov w9, #IR_CONST
    str w9, [x0, #N_OP]         // IR_T_INT, no aux, no flags
    str xzr, [x0, #N_A]
    str xzr, [x0, #N_IMM]
    ret

// Does a live node, the end of a block or a variable behind the nest see
// the address of structure w0, other than to write a field of it or to
// check it? -> w0 = 1 when one does
.Lir_captured:
    IR_ENTER
    mov w21, w0
    mov w22, #1
1:
    ldr x9, [x28, #IR_NNODES]
    cmp x22, x9
    b.hs 5f
    IR_NODE x23, x22
    add w22, w22, #1
    ldrb w9, [x23, #N_FLAGS]
    tbz w9, #0, 1b              // NF_LIVE
    ldrb w9, [x23, #N_OP]
    cmp w9, #IR_NULLCHK
    b.eq 1b
    cmp w9, #IR_PHI
    b.eq 3f
    cmp w9, #IR_PUT
    b.ne 2f
    ldrh w10, [x23, #N_B]       // stored somewhere as a value
    cmp w10, w21
    b.eq 9f
    b 1b
2:
    mov x0, x23
    bl .Lir_operands
    bl .Lir_among
    b.eq 9f
    mov x0, x23
    bl .Lir_operand5
    bl .Lir_among
    b.eq 9f
    b 1b
3:
    ldrb w10, [x23, #N_AUX]
    ldr x9, [x23, #N_IMM]
    add x11, x28, #IR_PHIOPS
    add x11, x11, x9, lsl #1
4:
    ldrh w12, [x11], #2
    cmp w12, w21
    b.eq 9f
    subs w10, w10, #1
    b.ne 4b
    b 1b
5:
    mov w22, #1
6:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x22, x9
    b.hs 7f
    IR_BLOCK x0, x22
    add w22, w22, #1
    ldrb w9, [x0, #B_DEAD]
    cbnz w9, 6b
    bl .Lir_exit_operands
    bl .Lir_among
    b.eq 9f
    b 6b
7:
    ldr x22, [x28, #IR_LIVEOUT]
    add x23, x28, #IR_CUR
8:
    cbz x22, 10f
    ldrh w9, [x23], #2
    tst x22, #1
    lsr x22, x22, #1
    b.eq 8b
    cmp w9, w21
    b.ne 8b
9:
    mov w0, #1
    IR_LEAVE
10:
    mov w0, #0
    IR_LEAVE

// Z set when w21 is one of the values packed in x0. Leaf, uses x9, x10.
.Lir_among:
    mov w9, #4
1:
    and w10, w0, #0xFFFF
    cmp w10, w21
    b.eq 2f
    lsr x0, x0, #16
    subs w9, w9, #1
    b.ne 1b
    cmp w21, #0                 // no node is number zero
2:
    ret

// x0 = value -> w0 = N:immr:imms in place for a logical instruction,
// w1 = 1 when encodable. One run of ones, possibly wrapping around.
.Lir_logical_imm:
    mov w1, #0
    cbz x0, 2f
    cmn x0, #1
    b.eq 2f
    and x9, x0, x0, lsr #63
    and x9, x9, #1              // both ends set: look at the run of zeros
    cmp x9, #0
    csinv x10, x0, x0, eq
    rbit x11, x10
    clz x11, x11                // first bit of the run
    lsr x12, x10, x11
    add x13, x12, #1
    tst x12, x13
    b.ne 2f
    clz x12, x12
    mov w13, #64
    sub w12, w13, w12           // its length
    cbz x9, 1f
    add w11, w11, w12
    sub w12, w13, w12
1:
    sub w11, w13, w11
    and w11, w11, #63
    sub w12, w12, #1
    mov w0, #0x400000
    orr w0, w0, w11, lsl #16
    orr w0, w0, w12, lsl #10
    mov w1, #1
2:
    ret

// x0 = value -> w0 = imm12 and shift in place for add/sub/cmp, w1 = 1 when
// encodable as such, 2 when the negated value is
.Lir_arith_imm:
    mov w1, #1
    tbz x0, #63, 1f
    neg x0, x0
    mov w1, #2
1:
    lsr x9, x0, #12
    cbz x9, 2f
    lsr x10, x9, #12
    cbnz x10, 3f
    tst x0, #0xFFF
    b.ne 3f
    mov w0, #0x400000
    orr w0, w0, w9, lsl #10
    ret
2:
    lsl w0, w0, #10
    ret
3:
    mov w1, #0
    ret

// Instruction selection, users before operands. A node absorbed by its only
// user is left without uses.
.Lir_select_insns:
    IR_ENTER
    ldr x20, [x28, #IR_NNODES]
.Lis_next:
    sub w20, w20, #1
    cbz w20, .Lis_done
    IR_NODE x21, x20
    ldrb w22, [x21, #N_OP]
    cmp w22, #IR_ICMP
    b.eq .Lis_icmp
    cmp w22, #IR_FCMP
    b.eq .Lis_fcmp
    ldrh w9, [x21, #N_USES]
    cbz w9, .Lis_next
    ldrh w23, [x21, #N_A]
    ldrh w24, [x21, #N_B]
    IR_NODE x23, x23
    IR_NODE x24, x24            // operand addresses
    cmp w22, #IR_ADD
    b.eq .Lis_add
    cmp w22, #IR_SUB
    b.eq .Lis_sub
    cmp w22, #IR_SELECT
    b.eq .Lis_select
    cmp w22, #IR_AND
    b.lo .Lis_next
    cmp w22, #IR_XOR
    b.ls .Lis_logic
    cmp w22, #IR_SHLI
    b.lo .Lis_next
    cmp w22, #IR_SHRI
    b.hi .Lis_next
    ldrb w9, [x21, #N_AUX]
    b.lo 1f
    lsl w9, w9, #16             // shift right logical: immr
    b 2f
1:
    cmp w22, #IR_SARI
    b.eq 3f
    mov w10, #63
    sub w10, w10, w9            // shift left: imms = 63 - k, immr = 64 - k
    add w9, w10, #1
    lsl w9, w9, #16
    orr w9, w9, w10, lsl #10
    b 2f
3:
    lsl w9, w9, #16
2:
    str x9, [x21, #N_IMM]
    b .Lis_next

.Lis_add:
    ldrb w9, [x24, #N_OP]
    ldrb w10, [x23, #N_OP]      // register 31 means sp next to an immediate
    cmp w10, #IR_CONST
    ccmp w9, #IR_CONST, #0, ne
    b.ne 1f
    ldr x0, [x24, #N_IMM]
    bl .Lir_arith_imm
    cbz w1, 1f
    str x0, [x21, #N_IMM]
    strh wzr, [x21, #N_B]
    mov w9, #(IR_ADDI - 1)
    add w9, w9, w1
    strb w9, [x21, #N_OP]
    b .Lis_next
1:
    mov w25, #IR_MADD
    mov x0, x24
    bl .Lis_absorbs_mul
    b.eq .Lis_mul_rhs
    mov x0, x23
    bl .Lis_absorbs_mul
    b.ne .Lis_shifted
    ldrh w9, [x21, #N_B]        // product on the left: swap
    ldrh w10, [x21, #N_A]
    strh w9, [x21, #N_A]
    strh w10, [x21, #N_B]
    mov x24, x23
.Lis_mul_rhs:
    ldrh w9, [x21, #N_A]
    ldr w10, [x24, #N_A]
    str w10, [x21, #N_A]
    strh w9, [x21, #N_C]
    strb w25, [x21, #N_OP]
    strh wzr, [x24, #N_USES]
    b .Lis_next
.Lis_sub:
    mov w25, #IR_MSUB
    mov x0, x24
    bl .Lis_absorbs_mul
    b.eq .Lis_mul_rhs
    b .Lis_shift_rhs
.Lis_logic:
    ldrb w9, [x24, #N_OP]
    cmp w9, #IR_CONST
    b.ne .Lis_shifted
    ldr x0, [x24, #N_IMM]
    cmn x0, #1
    ccmp w22, #IR_XOR, #0, eq
    b.ne 1f
    ldrh w9, [x21, #N_A]
    strh wzr, [x21, #N_A]
    strh w9, [x21, #N_B]
    mov w9, #IR_MVN
    strb w9, [x21, #N_OP]
    b .Lis_next
1:
    bl .Lir_logical_imm
    cbz w1, .Lis_shifted
    str x0, [x21, #N_IMM]
    strh wzr, [x21, #N_B]
    add w9, w22, #(IR_ANDI - IR_AND)
    strb w9, [x21, #N_OP]
    b .Lis_next
// The second operand of add, sub and the logical group can carry a constant
// shift; a commutative operation offers both sides.
.Lis_shifted:
    mov x0, x24
    bl .Lis_absorbs_shift
    b.ls .Lis_shift_found
    mov x0, x23
    bl .Lis_absorbs_shift
    b.hi .Lis_next
    ldrh w9, [x21, #N_B]
    strh w9, [x21, #N_A]
    mov x24, x23
    b .Lis_shift_found
.Lis_shift_rhs:
    mov x0, x24
    bl .Lis_absorbs_shift
    b.hi .Lis_next
.Lis_shift_found:
    ldrb w9, [x24, #N_OP]
    ldrb w10, [x24, #N_AUX]
    cmp w9, #IR_SARI            // field: 0 = lsl, 1 = lsr, 2 = asr
    mov w11, #2
    csinc w11, w11, wzr, eq
    cmp w9, #IR_SHLI
    csel w11, wzr, w11, eq
    lsl w10, w10, #10
    orr w10, w10, w11, lsl #22
    str x10, [x21, #N_IMM]
    ldrh w9, [x24, #N_A]
    strh w9, [x21, #N_B]
    strh wzr, [x24, #N_USES]
    b .Lis_next

// Z set when x0 is a product used once
.Lis_absorbs_mul:
    ldrb w9, [x0, #N_OP]
    ldrh w10, [x0, #N_USES]
    cmp w9, #IR_MUL
    ccmp w10, #1, #0, eq
    ret
// "ls" when x0 is a shift by a constant used once
.Lis_absorbs_shift:
    ldrb w9, [x0, #N_OP]
    ldrh w10, [x0, #N_USES]
    sub w9, w9, #IR_SHLI
    cmp w10, #1
    ccmp w9, #(IR_SHRI - IR_SHLI), #2, eq
    ret

// A value one larger than another one comes free with the select
.Lis_select:
    cbz w23, .Lis_next
    ldrb w9, [x21, #N_TY]
    cbnz w9, .Lis_next
    ldrh w24, [x21, #N_C]
    IR_NODE x0, x24
    bl .Lis_is_increment
    b.ne 1f
    strh w0, [x21, #N_C]
    mov w9, #1
    strb w9, [x21, #N_AUX]
    b .Lis_next
1:
    ldrh w23, [x21, #N_B]
    IR_NODE x0, x23
    bl .Lis_is_increment
    b.ne .Lis_next
    strh w24, [x21, #N_B]
    strh w0, [x21, #N_C]
    mov w9, #3                  // also test the opposite condition
    strb w9, [x21, #N_AUX]
    b .Lis_next
// x0 = node address: Z set when it is x + 1 used once, then w0 = x
.Lis_is_increment:
    ldrb w9, [x0, #N_OP]
    ldrh w10, [x0, #N_USES]
    cmp w9, #IR_ADD
    ccmp w10, #1, #0, eq
    b.ne 1f
    ldrh w9, [x0, #N_B]
    IR_NODE x9, x9
    ldrb w10, [x9, #N_OP]
    ldr x9, [x9, #N_IMM]
    cmp w10, #IR_CONST
    ccmp x9, #1, #0, eq
    b.ne 1f
    strh wzr, [x0, #N_USES]
    ldrh w0, [x0, #N_A]
1:
    ret

// Compares keep the whole instruction except its registers in N_IMM
.Lis_icmp:
    ldrh w23, [x21, #N_A]
    ldrh w24, [x21, #N_B]
    IR_NODE x23, x23
    IR_NODE x24, x24
    ldrb w9, [x24, #N_OP]
    cmp w9, #IR_CONST
    b.ne .Lis_icmp_reg
    ldr x0, [x24, #N_IMM]
    cbnz x0, 1f
    ldrb w9, [x23, #N_OP]
    ldrh w10, [x23, #N_USES]
    cmp w9, #IR_AND
    ccmp w10, #1, #0, eq
    b.ne 1f
    // (a & b) against zero: tst
    strh wzr, [x23, #N_USES]
    ldr w25, [x23, #N_A]
    str w25, [x21, #N_A]
    lsr w9, w25, #16
    IR_NODE x9, x9
    ldrb w10, [x9, #N_OP]
    ldr x0, [x9, #N_IMM]
    cmp w10, #IR_CONST
    b.ne 2f
    bl .Lir_logical_imm
    cbz w1, 2f
    mov w9, #0xF2000000
    movk w9, #0x001F
    orr w9, w9, w0
    strh wzr, [x21, #N_B]
    b .Lis_compare
2:
    mov w9, #0xEA000000
    movk w9, #0x001F
    b .Lis_compare
1:
    ldrb w9, [x23, #N_OP]
    cmp w9, #IR_CONST           // register 31 means sp next to an immediate
    b.eq .Lis_icmp_reg
    ldr x0, [x24, #N_IMM]
    bl .Lir_arith_imm
    cbz w1, .Lis_icmp_reg
    mov w9, #0xF1000000         // cmp, or cmn for a negative constant
    mov w10, #0xB1000000
    cmp w1, #1
    csel w9, w9, w10, eq
    movk w9, #0x001F
    orr w9, w9, w0
    strh wzr, [x21, #N_B]
    b .Lis_compare
.Lis_icmp_reg:
    mov w9, #0xEB000000
    movk w9, #0x001F
    b .Lis_compare
.Lis_fcmp:
    ldrh w24, [x21, #N_B]
    IR_NODE x24, x24
    ldrb w9, [x24, #N_OP]
    ldr x10, [x24, #N_IMM]
    cmp w9, #IR_FCONST
    ccmp x10, #0, #0, eq
    mov w9, #0x1E600000
    movk w9, #0x2000
    b.ne .Lis_compare
    orr w9, w9, #8              // fcmp d, #0.0
    strh wzr, [x21, #N_B]
.Lis_compare:
    str x9, [x21, #N_IMM]
    b .Lis_next
.Lis_done:
    IR_LEAVE

// Deeper (in the dominator tree) of blocks w0 and w1 -> w0. Uses x9..x12.
.Lir_deeper:
    IR_BLOCK x9, x0
    IR_BLOCK x10, x1
    ldrh w11, [x9, #B_DDEPTH]
    ldrh w12, [x10, #B_DDEPTH]
    cmp w11, w12
    csel w0, w0, w1, hs
    ret

// Node w0 is needed in block w1
.Lir_needed_in:
    cbz w0, 2f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    IR_NODE x20, x0
    ldrh w0, [x20, #N_LATE]
    cbz w0, 1f
    bl .Lir_common_dom
    mov w1, w0
1:
    strh w1, [x20, #N_LATE]
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
2:
    ret

// The values packed in x24 are needed in block w25
.Lir_need_packed:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
1:
    cbz x24, 2f
    and w0, w24, #0xFFFF
    lsr x24, x24, #16
    mov w1, w25
    bl .Lir_needed_in
    b 1b
2:
    ldp x29, x30, [sp], #16
    ret

// w0 = predecessor, w1 = successor, w2 = predecessor number: the values
// this edge carries into phis are needed at the end of w0
.Lir_need_edge:
    IR_ENTER
    mov w20, w0
    mov w21, w2
    IR_BLOCK x9, x1
    ldrh w22, [x9, #B_PHIS]
1:
    cbz w22, 3f
    IR_NODE x23, x22
    ldrh w22, [x23, #N_NEXT]
    ldrh w9, [x23, #N_USES]
    cbz w9, 1b
    ldr x9, [x23, #N_IMM]
    add x9, x9, w21, uxtw
    add x10, x28, #IR_PHIOPS
    ldrh w0, [x10, x9, lsl #1]
    mov w1, w20
    bl .Lir_needed_in
    b 1b
3:
    IR_LEAVE

// Choose blocks for floating nodes and chain every block's nodes in id order
.Lir_place:
    IR_ENTER
    // Earliest block: where the last operand becomes available
    mov w20, #1
1:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 5f
    IR_NODE x21, x20
    strh wzr, [x21, #N_LATE]
    ldrb w9, [x21, #N_OP]
    ldrh w22, [x21, #N_BLK]
    cmp w9, #IR_PHI
    b.eq 4f
    IS_PINNED w9
    b.ls 4f
    mov w22, #1
    IS_READ w9
    b.hi 2f
    ldrh w10, [x21, #N_IMM]     // after the last write that may reach it
    cbz x10, 2f
    IR_NODE x10, x10
    ldrh w22, [x10, #N_BLK]
2:
    mov x0, x21
    bl .Lir_operands
    mov x23, x0
3:
    cbz x23, 4f
    and w0, w23, #0xFFFF
    lsr x23, x23, #16
    cbz w0, 3b
    IR_NODE x9, x0
    ldrh w0, [x9, #N_EARLY]
    mov w1, w22
    bl .Lir_deeper
    mov w22, w0
    b 3b
4:
    strh w22, [x21, #N_EARLY]
    add w20, w20, #1
    b 1b
5:
    // Uses fixed in a block: terminators, edges, home slots, pinned nodes
    mov w20, #1
6:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 8f
    mov w25, w20
    IR_BLOCK x21, x20
    add w20, w20, #1
    strh wzr, [x21, #B_HEAD]
    strh wzr, [x21, #B_TAIL]
    ldrb w9, [x21, #B_DEAD]
    cbnz w9, 6b
    mov x0, x21
    bl .Lir_exit_operands
    mov x24, x0
    bl .Lir_need_packed
    ldrb w22, [x21, #B_TERM]
    cmp w22, #BT_JMP
    b.lo 6b
    cmp w22, #BT_BR
    b.hi 6b
    mov w0, w25
    ldrh w1, [x21, #B_T]
    ldrh w2, [x21, #B_TI]
    bl .Lir_need_edge
    cmp w22, #BT_BR
    b.ne 6b
    mov w0, w25
    ldrh w1, [x21, #B_F]
    ldrh w2, [x21, #B_FI]
    bl .Lir_need_edge
    b 6b
8:
    ldr x21, [x28, #IR_LIVEOUT]
    mov w22, #0
    ldr x25, [x28, #IR_ENDBLK]
9:
    cbz x21, 11f
    tbz x21, #0, 10f
    add x9, x28, #IR_CUR
    ldrh w0, [x9, x22, lsl #1]
    mov w1, w25
    bl .Lir_needed_in
10:
    lsr x21, x21, #1
    add w22, w22, #1
    b 9b
11:
    // Users come after operands, so walking down settles every user first
    ldr x20, [x28, #IR_NNODES]
12:
    sub w20, w20, #1
    cbz w20, 18f
    IR_NODE x21, x20
    ldrb w22, [x21, #N_OP]
    ldrh w25, [x21, #N_BLK]
    cmp w22, #IR_PHI
    b.eq 12b
    IS_PINNED w22
    b.hi 13f
    IR_BLOCK x9, x25
    ldrb w9, [x9, #B_DEAD]
    cbnz w9, 12b
    b 17f
13:
    ldrh w9, [x21, #N_USES]
    cbz w9, 12b
    IS_READ w22                 // a read never moves below its home
    b.ls 14f
    ldrh w25, [x21, #N_LATE]
14:
    // Up the dominator tree to the shallowest loop, as late as possible
    ldrh w23, [x21, #N_EARLY]
    mov w10, w25
    IR_BLOCK x9, x25
    ldrh w11, [x9, #B_LDEPTH]
15:
    cmp w10, w23
    b.eq 16f
    ldrh w10, [x9, #B_IDOM]
    cbz w10, .Lir_bail
    IR_BLOCK x9, x10
    ldrh w12, [x9, #B_LDEPTH]
    cmp w12, w11
    b.hs 15b
    mov w11, w12
    mov w25, w10
    b 15b
16:
    strh w25, [x21, #N_BLK]
17:
    mov x0, x21
    bl .Lir_operands
    mov x24, x0
    bl .Lir_need_packed
    mov x0, x21
    bl .Lir_operand5
    mov x24, x0
    bl .Lir_need_packed
    b 12b
18:
    // A field read behind its null check needs no test of its own, and in the
    // same block it is the check. Both blocks dominate the home of the read.
    mov w20, #1
181:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 183f
    IR_NODE x21, x20
    add w20, w20, #1
    ldrb w9, [x21, #N_OP]
    ldrb w10, [x21, #N_FLAGS]
    cmp w9, #IR_FIELD
    b.ne 181b
    tbz w10, #0, 181b
    ldrh w11, [x21, #(N_IMM + 2)]
    IR_NODE x11, x11
    ldrh w12, [x21, #N_BLK]
    ldrh w13, [x11, #N_BLK]
    IR_BLOCK x14, x12
    IR_BLOCK x15, x13
    ldrh w14, [x14, #B_DDEPTH]
    ldrh w15, [x15, #B_DDEPTH]
    cmp w14, w15
    b.lo 181b
    orr w10, w10, #NF_DIRECT
    strb w10, [x21, #N_FLAGS]
    cmp w12, w13
    b.ne 181b
    ldrb w10, [x11, #N_FLAGS]
    and w10, w10, #~NF_LIVE
    strb w10, [x11, #N_FLAGS]
    b 181b
183:
    // Per-block lists
    mov w20, #1
19:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 21f
    IR_NODE x21, x20
    ldrb w9, [x21, #N_OP]
    ldrb w10, [x21, #N_FLAGS]
    cmp w9, #IR_PHI
    b.eq 20f
    tbz w10, #0, 20f
    ldrh w11, [x21, #N_BLK]
    IR_BLOCK x11, x11
    strh wzr, [x21, #N_NEXT]
    ldrh w12, [x11, #B_TAIL]
    strh w20, [x11, #B_TAIL]
    cbz w12, 191f
    IR_NODE x12, x12
    strh w20, [x12, #N_NEXT]
    b 20f
191:
    strh w20, [x11, #B_HEAD]
20:
    add w20, w20, #1
    b 19b
21:
    IR_LEAVE

#define WAIT_DEPTH              8       // levels of logic between a test and a read
// A loop may wait for another thread: while flag[0] == 0 { }. Reading the
// flag once would wait forever, so a nest is given up when a loop ends up
// with no test that can change, or leaves on memory read outside it alone.
.Lir_check_waits:
    IR_ENTER
    mov w20, #1
    ldr x9, [x28, #IR_NLOOPS]
    add x10, x28, #IR_LOOPS
1:
    strh wzr, [x10, #L_VARIES]
    add x10, x10, #32
    subs x9, x9, #1
    b.ne 1b
2:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 6f
    IR_BLOCK x21, x20
    add w20, w20, #1
    ldrb w9, [x21, #B_TERM]
    ldrb w10, [x21, #B_DEAD]
    cmp w9, #BT_BR
    ccmp w10, #0, #0, eq
    b.ne 2b
    ldrh w25, [x21, #B_LOOP]
3:
    cbz w25, 2b
    add x24, x28, #IR_LOOPS
    add x24, x24, x25, lsl #5
    ldrh w10, [x24, #L_HEAD]
    ldrh w11, [x24, #L_LAST]
    ldrh w25, [x24, #L_PARENT]
    ldrh w22, [x21, #B_COND]
    IR_NODE x12, x22
    bl .Lir_varies
    cbz w0, 4f
    strh w0, [x24, #L_VARIES]
4:
    // Forward out of the loop on either side
    ldrh w14, [x21, #B_T]
    ldrh w15, [x21, #B_F]
    cmp w14, w11
    ccmp w15, w11, #2, ls
    b.ls 3b
    mov w14, #WAIT_DEPTH
    bl .Lir_check_read
    b 3b
6:
    ldr x20, [x28, #IR_NLOOPS]
7:
    sub x20, x20, #1
    cbz x20, 8f
    add x9, x28, #IR_LOOPS
    add x9, x9, x20, lsl #5
    ldrh w10, [x9, #L_HEAD]
    ldrh w11, [x9, #L_VARIES]
    IR_BLOCK x10, x10
    ldrb w10, [x10, #B_DEAD]
    orr w10, w10, w11
    cbnz w10, 7b
    b .Lir_bail
8:
    IR_LEAVE

// Operands of node x12 computed in blocks w10..w11 -> w0 = 1 for A | 2 for B
.Lir_varies:
    ldrh w15, [x12, #N_A]
    ldrh w16, [x12, #N_B]
    IR_NODE x15, x15
    IR_NODE x16, x16
    ldrh w15, [x15, #N_BLK]
    ldrh w16, [x16, #N_BLK]
    cmp w15, w10
    ccmp w15, w11, #2, hs
    cset w0, ls
    cmp w16, w10
    ccmp w16, w11, #2, hs
    cset w16, ls
    orr w0, w0, w16, lsl #1
    ret

// Give up when the truth value x12 depends only on memory read outside the
// blocks w10..w11. A changing value against such a limit is fine. w14 =
// levels of logic still to look through.
.Lir_check_read:
    ldrb w15, [x12, #N_OP]
    IS_READ w15
    b.hi 1f
    ldrh w15, [x12, #N_BLK]
    cmp w15, w10
    ccmp w15, w11, #2, hs
    b.hi .Lir_bail
    ret
1:
    IS_ONE_OF w15, IR_AND, IR_OR, IR_XOR, IR_ICMP, IR_FCMP
    b.ne 4f
    cbz w14, .Lir_bail
    stp x12, x30, [sp, #-32]!
    mov w9, #3                  // operands to look at
    cmp w15, #IR_XOR
    b.ls 2f
    bl .Lir_varies
    mov w9, #3
    cmp w0, #0
    csel w9, w9, w0, eq
2:
    stp x14, x9, [sp, #16]
    sub w14, w14, #1
    tbz w9, #0, 3f
    ldrh w12, [x12, #N_A]
    IR_NODE x12, x12
    bl .Lir_check_read
3:
    ldp x14, x9, [sp, #16]
    sub w14, w14, #1
    ldr x12, [sp]
    tbz w9, #1, 31f
    ldrh w12, [x12, #N_B]
    IR_NODE x12, x12
    bl .Lir_check_read
31:
    ldr x14, [sp, #16]
    ldp x12, x30, [sp], #32
4:
    ret
