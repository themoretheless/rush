// =========================================================================
// Nodes. A node id is its creation order, so operands always come first
// (only phis refer forward). Pure nodes carry no position: .Lir_place picks
// the block later.
// =========================================================================

// New node: w0 = first word (op | ty << 8 | aux << 16), x1 = operands, x2 = imm
// -> w0 = id, x11 = node address
.Lir_node:
    ldr x9, [x28, #IR_NNODES]
    cmp x9, #IR_MAX_NODES
    b.hs .Lir_bail
    add x10, x9, #1
    str x10, [x28, #IR_NNODES]
    add x11, x27, x9, lsl #N_SIZE_LOG2
    str w0, [x11, #N_OP]
    str wzr, [x11, #N_BLK]
    stp x1, x2, [x11, #N_A]
    stp xzr, xzr, [x11, #N_HNEXT]
    stp xzr, xzr, [x11, #N_START] // interval and second operand word
    mov w0, w9
    ret

// Same arguments, but an equal node is reused -> w0 = id
.Lir_gvn:
    crc32cx w9, w0, x1
    crc32cx w9, w9, x2
    and w9, w9, #(IR_HASH_SIZE - 1)
    add x10, x28, #IR_HASH
    add x10, x10, x9, lsl #1
    ldrh w11, [x10]
1:
    cbz w11, 2f
    add x12, x27, x11, lsl #N_SIZE_LOG2
    ldr w13, [x12, #N_OP]
    ldp x14, x15, [x12, #N_A]
    cmp w13, w0
    ccmp x14, x1, #0, eq
    ccmp x15, x2, #0, eq
    b.eq 3f
    ldrh w11, [x12, #N_HNEXT]
    b 1b
2:
    stp x10, x30, [sp, #-16]!
    bl .Lir_node
    ldp x10, x30, [sp], #16
    ldrh w12, [x10]
    strh w12, [x11, #N_HNEXT]   // x11 = the new node
    strh w0, [x10]
    ret
3:
    mov w0, w11
    ret

// x0 = value -> w0 = node
.Lir_const:
    mov x2, x0
    mov w0, #IR_CONST
    mov x1, #0
    b .Lir_gvn

// x0 = bits of a double -> w0 = node
.Lir_fconst:
    mov x2, x0
    mov w0, #(IR_FCONST | IR_T_FP << 8)
    mov x1, #0
    b .Lir_gvn

// w0 = slot -> w0 = value the slot holds when the nest is entered
.Lir_livein:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w2, w0
    cmp w0, #IR_SLOT_MEM
    b.hs 1f
    bl .Lir_slot_class
    lsl w0, w0, #8
    orr w0, w0, #IR_LIVEIN
    mov x1, #0
    bl .Lir_gvn
    b 2f
1:
    mov x0, #0                  // memory and the temporary start as "nothing"
2:
    ldp x29, x30, [sp], #16
    ret

// w0 = slot -> w0 = IR_T_*; preserves x1, x2
.Lir_slot_class:
    cmp w0, #IR_SLOT_MEM
    b.hs 1f
    ldr x9, [x19, #COMP_SCOPE_PTR]
    add x9, x9, x0, lsl #5
    ldr w9, [x9, #LOC_TY_OFF]
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    cset w0, eq
    ret
1:
    cmp w0, #IR_SLOT_TMP
    mov w9, #IR_T_MEM
    csel w0, wzr, w9, eq        // the temporary is an integer
    ret

// Integer operation with folding: w0 = IR_ADD..IR_SAR, w1 = a, w2 = b -> w0 = node
.Lir_int:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0
    mov w21, w1
    mov w22, w2
.Lii_again:
    IR_NODE x9, x21
    IR_NODE x10, x22
    ldrb w11, [x9, #N_OP]
    ldrb w12, [x10, #N_OP]
    ldr x13, [x9, #N_IMM]
    ldr x14, [x10, #N_IMM]
    cmp w12, #IR_CONST
    b.eq .Lii_rhs_const
    cmp w11, #IR_CONST
    b.ne .Lii_no_const
    // Constant on the left: move it right where the operation allows
    cmp w20, #IR_ADD
    ccmp w20, #IR_MUL, #4, ne
    b.eq .Lii_swap
    cmp w20, #IR_AND
    b.lo .Lii_plain
    cmp w20, #IR_XOR
    b.hi .Lii_plain
.Lii_swap:
    mov w9, w21
    mov w21, w22
    mov w22, w9
    b .Lii_again

.Lii_no_const:
    cmp w21, w22
    b.ne 1f
    cmp w20, #IR_SUB
    ccmp w20, #IR_XOR, #4, ne
    b.eq .Lii_zero
    cmp w20, #IR_AND
    ccmp w20, #IR_OR, #4, ne
    b.eq .Lii_lhs
1:
    cmp w20, #IR_ADD
    b.ne 3f
    // (s << k) - x + y  ->  (y - x) + (s << k): one instruction less and the
    // shifted operand folds into the add.
    cmp w11, #IR_SUB
    b.eq 2f
    cmp w12, #IR_SUB
    b.ne .Lii_order
    mov w9, w21
    mov w21, w22
    mov w22, w9
    IR_NODE x9, x21
2:
    ldrh w23, [x9, #N_A]
    IR_NODE x10, x23
    ldrb w10, [x10, #N_OP]
    cmp w10, #IR_SHLI
    b.ne .Lii_order
    ldrh w2, [x9, #N_B]
    mov w1, w22
    mov w0, #IR_SUB
    bl .Lir_int
    mov w21, w0
    mov w22, w23
    b .Lii_order
3:
    cmp w20, #IR_MUL
    b.eq .Lii_order
    cmp w20, #IR_AND
    b.lo .Lii_plain
    cmp w20, #IR_XOR
    b.hi .Lii_plain
.Lii_order:
    cmp w21, w22                // commutative: one operand order per value
    b.ls .Lii_plain
    mov w9, w21
    mov w21, w22
    mov w22, w9
.Lii_plain:
    mov w0, w20
    mov w1, w21
    bfi x1, x22, #16, #16
    mov x2, #0
    bl .Lir_gvn
    b .Lii_done
.Lii_zero:
    mov x0, #0
    bl .Lir_const
    b .Lii_done
.Lii_lhs:
    mov w0, w21
.Lii_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// x14 = constant on the right, x13 = constant on the left when w11 says so
.Lii_rhs_const:
    adr x15, .Lii_table
    sub w16, w20, #IR_ADD
    ldrsw x17, [x15, w16, uxtw #2]
    add x15, x15, x17
    cmp w11, #IR_CONST
    br x15
.p2align 2
.Lii_table:
    .long .Lii_add - .Lii_table, .Lii_sub - .Lii_table
    .long .Lii_mul - .Lii_table, .Lii_div - .Lii_table
    .long .Lii_and - .Lii_table, .Lii_or - .Lii_table
    .long .Lii_xor - .Lii_table, .Lii_shl - .Lii_table
    .long .Lii_sar - .Lii_table, 0
.Lii_fold:
    bl .Lir_const               // x0 = folded value
    b .Lii_done
.Lii_add:
    add x0, x13, x14
    b.eq .Lii_fold
    cbz x14, .Lii_lhs
    cmp w11, #IR_ADD
    b.ne .Lii_plain
    ldrh w23, [x9, #N_B]        // (x + c1) + c2
    IR_NODE x15, x23
    ldrb w16, [x15, #N_OP]
    cmp w16, #IR_CONST
    b.ne .Lii_plain
    ldr x16, [x15, #N_IMM]
    ldrh w21, [x9, #N_A]
    add x0, x16, x14
    bl .Lir_const
    mov w22, w0
    b .Lii_again
.Lii_sub:
    sub x0, x13, x14
    b.eq .Lii_fold
    neg x0, x14                 // x - c -> x + -c
    bl .Lir_const
    mov w22, w0
    mov w20, #IR_ADD
    b .Lii_again
.Lii_mul:
    mul x0, x13, x14
    b.eq .Lii_fold
    cbz x14, .Lii_zero
    cmp x14, #1
    b.eq .Lii_lhs
    b.lt .Lii_plain
    sub x9, x14, #1
    clz x10, x14
    mov w11, #63
    sub w23, w11, w10           // floor(log2 c)
    tst x14, x9
    b.eq 5f                     // 2^k
    sub x10, x9, #1
    tst x9, x10
    b.eq 6f                     // 2^k + 1
    add x10, x14, #1
    tst x14, x10
    b.ne .Lii_plain
    cmp w23, #62
    b.hs .Lii_plain
    add w23, w23, #1            // 2^k - 1
    bl .Lii_shift_lhs
    mov w1, w0
    mov w2, w21
    mov w0, #IR_SUB
    bl .Lir_int
    b .Lii_done
5:
    bl .Lii_shift_lhs
    b .Lii_done
6:
    bl .Lii_shift_lhs
    mov w1, w21
    mov w2, w0
    mov w0, #IR_ADD
    bl .Lir_int
    b .Lii_done
// a << w23
.Lii_shift_lhs:
    mov w0, #IR_SHLI
    orr w0, w0, w23, lsl #16
    mov w1, w21
    mov x2, #0
    b .Lir_gvn
.Lii_div:
    cbz x14, .Lir_bail          // a literal zero divisor always stops the program
    sdiv x0, x13, x14
    b.eq .Lii_fold
    cmp x14, #1
    b.eq .Lii_lhs
    b.lt .Lii_plain
    sub x9, x14, #1
    tst x14, x9
    b.ne .Lii_reciprocal
    mov w0, #IR_DIVP2
.Lii_log2:
    rbit x9, x14
    clz x9, x9
    orr w0, w0, w9, lsl #16
    mov w1, w21
    mov x2, #0
    bl .Lir_gvn
    b .Lii_done
// a / c for c >= 3: multiply by 2^(64 + s) / c, rounded up, keep the part
// above 2^(64 + s) and add one when a is negative. With l = the bits of c,
// s = l - 2 is enough when the rounding error stays within 2^(l - 1);
// otherwise one more bit is needed, and the multiplier, now above 2^63,
// reaches the signed multiplication as M - 2^64: a is added back.
.Lii_reciprocal:
    clz x9, x14
    mov w10, #62
    sub w23, w10, w9            // s = l - 2
    mov x10, #1
    lsl x11, x10, x23           // remainder of 2^s / c
    mov x0, #0
    mov w12, #64
1:
    lsl x11, x11, #1
    lsl x0, x0, #1
    subs x13, x11, x14
    csel x11, x13, x11, hs
    cinc x0, x0, hs
    subs w12, w12, #1
    b.ne 1b
    sub x12, x14, x11           // error
    lsl x13, x10, x23
    lsl x13, x13, #1
    mov w22, #0
    cmp x12, x13
    b.ls 2f
    lsl x11, x11, #1
    lsl x0, x0, #1
    cmp x11, x14
    cinc x0, x0, hs
    add w23, w23, #1
    mov w22, #1
2:
    add x0, x0, #1
    bl .Lir_const
    mov w1, w21
    bfi x1, x0, #16, #16
    mov w0, #IR_MULH
    mov x2, #0
    bl .Lir_gvn
    cbz w22, 3f
    mov w1, w0
    mov w2, w21
    mov w0, #IR_ADD
    bl .Lir_int
3:
    mov w22, w0
    cbz w23, 4f
    mov w1, w0
    mov w0, #IR_SARI
    orr w0, w0, w23, lsl #16
    mov x2, #0
    bl .Lir_gvn
    mov w22, w0
4:
    mov w0, #(63 << 16)
    orr w0, w0, #IR_SHRI
    mov w1, w21
    mov x2, #0
    bl .Lir_gvn
    mov w2, w0
    mov w1, w22
    mov w0, #IR_ADD
    bl .Lir_int
    b .Lii_done
.Lii_and:
    and x0, x13, x14
    b.eq .Lii_fold
    cbz x14, .Lii_zero
    cmn x14, #1
    b.eq .Lii_lhs
    b .Lii_plain
.Lii_or:
    orr x0, x13, x14
    b.eq .Lii_fold
    cbz x14, .Lii_lhs
    b .Lii_plain
.Lii_xor:
    eor x0, x13, x14
    b.eq .Lii_fold
    cbz x14, .Lii_lhs
    b .Lii_plain
.Lii_shl:
    lsl x0, x13, x14
    b.eq .Lii_fold
    mov w0, #IR_SHLI
    b 7f
.Lii_sar:
    asr x0, x13, x14
    b.eq .Lii_fold
    mov w0, #IR_SARI
7:
    ands w9, w14, #63
    b.eq .Lii_lhs
    orr w0, w0, w9, lsl #16
    mov w1, w21
    mov x2, #0
    bl .Lir_gvn
    b .Lii_done

// Remainder rounding toward zero: w1 = a, w2 = b (checked for zero) -> w0 = node
.Lir_rem:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w21, w1
    mov w22, w2
    IR_NODE x10, x22
    ldrb w12, [x10, #N_OP]
    ldr x14, [x10, #N_IMM]
    cmp w12, #IR_CONST
    b.ne 1f
    cbz x14, .Lir_bail
    cmp x14, #0
    cneg x14, x14, lt           // the sign of the divisor does not matter
    tbnz x14, #63, 1f
    sub x9, x14, #1
    tst x14, x9
    b.ne 1f
    IR_NODE x9, x21
    ldrb w11, [x9, #N_OP]
    cmp w11, #IR_CONST
    b.eq 1f
    cmp x14, #1
    b.eq .Lii_zero
    mov w0, #IR_MODP2
    b .Lii_log2
1:
    mov w0, #IR_DIV
    mov w1, w21
    mov w2, w22
    bl .Lir_int
    mov w1, w0
    mov w2, w22
    mov w0, #IR_MUL
    bl .Lir_int
    mov w2, w0
    mov w1, w21
    mov w0, #IR_SUB
    bl .Lir_int
    b .Lii_done

// Compare: w0 = condition, w1 = a, w2 = b -> w0 = 0/1 node
.Lir_icmp:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0
    mov w21, w1
    mov w22, w2
    IR_NODE x9, x21
    IR_NODE x10, x22
    ldrb w11, [x9, #N_OP]
    ldrb w12, [x10, #N_OP]
    ldr x13, [x9, #N_IMM]
    ldr x14, [x10, #N_IMM]
    cmp w11, #IR_CONST
    b.ne 2f
    cmp w12, #IR_CONST
    b.ne 1f
    cmp x13, x14
    cset w1, eq
    cset w2, lt
    cset w3, gt
    b .Lic_fold
1:
    mov w9, w21                 // constant to the right
    mov w21, w22
    mov w22, w9
    cmp w20, #CC_GE
    b.lo .Lir_icmp_swapped
    mov w9, #(CC_LT + CC_GT)    // the same sum as CC_GE + CC_LE
    sub w20, w9, w20
.Lir_icmp_swapped:
    IR_NODE x9, x21
    ldrb w11, [x9, #N_OP]
    mov w12, #IR_CONST
    mov x14, x13
2:
    cmp w21, w22
    b.ne 3f
    mov w1, #1
    mov w2, #0
    mov w3, #0
    b .Lic_fold
3:
    cmp w12, #IR_CONST
    b.ne .Lic_plain
    cbnz x14, .Lic_plain
    cmp w20, #CC_NE
    b.hi .Lic_plain
    // x == 0 / x != 0: a compare already is a truth value
    cmp w11, #IR_ICMP
    ccmp w11, #IR_FCMP, #4, ne
    b.ne 4f
    mov w0, w21
    tbnz w20, #0, .Lii_done
    bl .Lir_invert
    b .Lii_done
4:
    cmp w11, #IR_AND
    ccmp w11, #IR_OR, #4, ne
    ldrb w10, [x9, #N_AUX]
    ccmp w10, #1, #0, eq
    b.ne 5f
    mov w0, w21
    tbnz w20, #0, .Lii_done
    b .Lic_plain
5:
    cmp w11, #IR_MODP2
    b.ne .Lic_plain
    // x % 2^k is zero exactly when the low k bits are
    ldrb w10, [x9, #N_AUX]
    ldrh w21, [x9, #N_A]
    mov x0, #-1
    lsl x0, x0, x10
    mvn x0, x0
    bl .Lir_const
    mov w2, w0
    mov w1, w21
    mov w0, #IR_AND
    bl .Lir_int
    mov w21, w0
.Lic_plain:
    mov w0, #IR_ICMP
    orr w0, w0, w20, lsl #16
    mov w1, w21
    bfi x1, x22, #16, #16
    mov x2, #0
    bl .Lir_gvn
    b .Lii_done
// w1 / w2 / w3 = equal / less / greater
.Lic_fold:
    cmp w20, #CC_EQ
    b.eq 5f
    cmp w20, #CC_NE
    b.ne 6f
    eor w1, w1, #1
    b 5f
6:
    orr w4, w1, w2              // <=
    orr w5, w1, w3              // >=
    cmp w20, #CC_LT
    csel w1, w2, w4, eq         // < or <=
    cmp w20, #CC_GT
    csel w1, w3, w1, eq
    cmp w20, #CC_GE
    csel w1, w5, w1, eq
5:
    uxtw x0, w1
    bl .Lir_const
    b .Lii_done

// w0 = compare node -> w0 = its negation (exact for unordered floats too)
.Lir_invert:
    IR_NODE x9, x0
    ldr w0, [x9, #N_OP]
    eor w0, w0, #(1 << 16)
    ldp x1, x2, [x9, #N_A]
    b .Lir_gvn

// Truth value: w0 = node, w1 = TY_* -> w0 = compare, 0 / 1 or a mix of those
.Lir_truth:
    IR_NODE x9, x0
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    cbnz w1, 1f
    ldrb w10, [x9, #N_OP]
    ldrb w11, [x9, #N_AUX]
    cmp w10, #IR_ICMP
    ccmp w10, #IR_FCMP, #4, ne
    b.eq 2f
    cmp w10, #IR_AND            // marked by .Lir_logic
    ccmp w10, #IR_OR, #4, ne
    ccmp w11, #1, #0, eq
    b.eq 2f
    mov x0, #0
    bl .Lir_const
    mov w2, w0
    mov w1, w20
    mov w0, #CC_NE
    bl .Lir_icmp
    b 2f
1:
    mov x0, #0
    bl .Lir_fconst
    mov w1, w20
    bfi x1, x0, #16, #16
    mov w0, #IR_FCMP
    movk w0, #CC_NE, lsl #16
    mov x2, #0
    bl .Lir_gvn
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Combine truth values without a branch: w0 = IR_AND / IR_OR, w1, w2 -> w0
.Lir_logic:
    IR_NODE x9, x1
    IR_NODE x10, x2
    ldrb w11, [x9, #N_OP]
    ldrb w12, [x10, #N_OP]
    cmp w11, #IR_CONST
    b.eq 1f
    cmp w12, #IR_CONST
    b.ne 2f
    mov w11, w1
    mov w1, w2
    mov w2, w11
    mov x9, x10
1:
    // w1 is constant: either it decides or the other side does
    ldr x9, [x9, #N_IMM]
    cmp w0, #IR_OR
    cset w10, eq
    cmp x9, x10
    csel w0, w1, w2, eq
    ret
2:
    orr w0, w0, #(1 << 16)
    bfi x1, x2, #16, #16
    mov x2, #0
    b .Lir_gvn

// w0 = truth value -> w0 = the compare a branch or select can test, or 0 / 1
.Lir_compare:
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_AND
    ccmp w10, #IR_OR, #4, ne
    b.ne 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    mov x0, #0
    bl .Lir_const
    mov w1, w20
    bfi x1, x0, #16, #16
    mov w0, #IR_ICMP
    movk w0, #CC_NE, lsl #16
    mov x2, #0
    bl .Lir_gvn
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

// w0 = truth value, w1 = result when true, w2 = when false, w3 = IR_T_* -> w0
.Lir_select:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x1, x2, [sp, #-16]!
    str x3, [sp, #-16]!
    bl .Lir_compare
    ldr x3, [sp], #16
    ldp x1, x2, [sp], #16
    mov w20, w0
    mov w21, w1
    mov w22, w2
    mov w23, w3
    cmp w21, w22
    b.eq .Lii_lhs
    IR_NODE x9, x20
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.ne 1f
    ldr x10, [x9, #N_IMM]
    cmp x10, #0
    csel w0, w21, w22, ne
    b .Lii_done
1:
    cbnz w23, 4f
    IR_NODE x11, x21
    IR_NODE x12, x22
    ldrb w13, [x11, #N_OP]
    ldrb w14, [x12, #N_OP]
    cmp w13, #IR_CONST
    ccmp w14, #IR_CONST, #0, eq
    b.ne 2f
    ldr x13, [x11, #N_IMM]
    ldr x14, [x12, #N_IMM]
    cmp x13, #1
    ccmp x14, #0, #0, eq
    mov w0, w20
    b.eq .Lii_done
    cmp x13, #0
    ccmp x14, #1, #0, eq
    b.ne 4f
    bl .Lir_invert
    b .Lii_done
2:
    // if x % 2^k == 0 { x / 2^j }, j <= k: the division is exact, so the
    // rounding toward zero disappears.
    cmp w13, #IR_DIVP2
    b.ne 4f
    ldrb w15, [x9, #N_OP]
    ldrb w16, [x9, #N_AUX]
    cmp w15, #IR_ICMP
    ccmp w16, #CC_EQ, #0, eq
    b.ne 4f
    ldrh w15, [x9, #N_B]
    IR_NODE x15, x15
    ldrb w16, [x15, #N_OP]
    ldr x15, [x15, #N_IMM]
    cmp w16, #IR_CONST
    ccmp x15, #0, #0, eq
    b.ne 4f
    ldrh w15, [x9, #N_A]
    IR_NODE x15, x15
    ldrb w16, [x15, #N_OP]
    cmp w16, #IR_AND
    b.ne 4f
    ldrh w16, [x15, #N_A]
    ldrh w17, [x11, #N_A]
    cmp w16, w17
    b.ne 4f
    ldrh w15, [x15, #N_B]
    IR_NODE x15, x15
    ldrb w16, [x15, #N_OP]
    ldr x15, [x15, #N_IMM]
    cmp w16, #IR_CONST
    b.ne 4f
    ldrb w16, [x11, #N_AUX]
    mov x1, #-1
    lsl x1, x1, x16
    orn x1, x1, x15             // every dropped bit must be known zero
    mvn x2, xzr
    lsl x2, x2, x16
    cmp x1, x2
    b.ne 4f
    mov w0, #IR_SARI
    orr w0, w0, w16, lsl #16
    mov w1, w17
    mov x2, #0
    bl .Lir_gvn
    mov w21, w0
4:
    mov w0, #IR_SELECT
    orr w0, w0, w23, lsl #8
    mov w1, w20
    bfi x1, x21, #16, #16
    bfi x1, x22, #32, #16
    mov x2, #0
    bl .Lir_gvn
    b .Lii_done
