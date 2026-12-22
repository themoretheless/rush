// =========================================================================
// Registers. Blocks are laid out in id order and every value gets one live
// interval over that line, stretched to the end of each loop it is live
// through. A single scan then hands out registers. A nest that needs more
// than there are is tried again with values in stack slots (ir/spill.inc).
// A call saves and restores what it would lose (.Lia_call).
// =========================================================================

// Positions: a block start, two per node (operands read at p, result
// written at p + 1), and a block end where terminator and edges read.
.Lir_number:
    IR_ENTER
    mov w20, #1                 // block
    mov w21, #2                 // position
1:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 6f
    IR_BLOCK x22, x20
    add w20, w20, #1
    str w21, [x22, #B_START]
    str w21, [x22, #B_END]
    ldrb w9, [x22, #B_DEAD]
    cbnz w9, 1b
    ldrh w23, [x22, #B_PHIS]
2:
    cbz w23, 3f
    IR_NODE x24, x23
    stp w21, w21, [x24, #N_START]
    mov w9, #REG_NONE
    strb w9, [x24, #N_REG]
    ldrh w23, [x24, #N_NEXT]
    b 2b
3:
    ldrh w23, [x22, #B_HEAD]
4:
    add w21, w21, #2
    cbz w23, 5f
    IR_NODE x24, x23
    add w9, w21, #1
    stp w9, w9, [x24, #N_START]
    mov w9, #REG_NONE
    strb w9, [x24, #N_REG]
    ldrh w23, [x24, #N_NEXT]
    b 4b
5:
    str w21, [x22, #B_END]
    add w21, w21, #2
    b 1b
6:
    IR_LEAVE

// Value w0 is read at position w1 of block w2. Leaf, uses x9..x14.
.Lir_touch:
    cbz w0, 4f
    IR_NODE x9, x0
    ldrh w10, [x9, #N_BLK]
    IR_BLOCK x11, x2
    ldrh w11, [x11, #B_LOOP]
1:
    // Loops around the read that do not contain the definition repeat it
    cbz w11, 3f
    add x12, x28, #IR_LOOPS
    add x12, x12, x11, lsl #5
    ldrh w13, [x12, #L_HEAD]
    ldrh w14, [x12, #L_LAST]
    cmp w10, w13
    ccmp w10, w14, #2, hs
    b.ls 3f
    IR_BLOCK x13, x14
    ldr w13, [x13, #B_END]
    cmp w13, w1
    csel w1, w13, w1, hi
    ldrh w11, [x12, #L_PARENT]
    b 1b
3:
    ldr w12, [x9, #N_END]
    cmp w12, w1
    csel w12, w12, w1, hs
    str w12, [x9, #N_END]
4:
    ret

// Values packed in x24 are read at position w25 of block w20
.Lir_touch_packed:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
1:
    cbz x24, 2f
    and w0, w24, #0xFFFF
    lsr x24, x24, #16
    mov w1, w25
    mov w2, w20
    bl .Lir_touch
    b 1b
2:
    ldp x29, x30, [sp], #16
    ret

// Edge from block w0 (its end is position w3) into block w1 as predecessor
// w2: phi operands are read there and would like the register of their phi
.Lir_touch_edge:
    IR_ENTER
    mov w20, w0
    mov w21, w3
    mov w25, w2
    IR_BLOCK x9, x1
    ldrh w22, [x9, #B_PHIS]
    cmp w1, w0
    cset w24, ls                // back edge
1:
    cbz w22, 4f
    mov w9, w22
    IR_NODE x23, x22
    ldrh w22, [x23, #N_NEXT]
    ldrh w10, [x23, #N_USES]
    cbz w10, 1b
    ldr x10, [x23, #N_IMM]
    add x10, x10, w25, uxtw
    add x11, x28, #IR_PHIOPS
    ldrh w0, [x11, x10, lsl #1]
    IR_NODE x10, x0
    ldrb w11, [x10, #N_OP]
    cmp w11, #IR_FCONST
    b.ls 1b
    ldrh w11, [x10, #N_HINT]
    cbnz w24, 2f
    cbnz w11, 3f
2:
    strh w9, [x10, #N_HINT]
3:
    mov w1, w21
    mov w2, w20
    bl .Lir_touch
    b 1b
4:
    IR_LEAVE

.Lir_intervals:
    IR_ENTER
    mov w20, #1
1:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 5f
    IR_BLOCK x21, x20
    ldrb w9, [x21, #B_DEAD]
    cbnz w9, 4f
    ldrh w22, [x21, #B_HEAD]
2:
    cbz w22, 3f
    IR_NODE x0, x22
    ldrh w22, [x0, #N_NEXT]
    ldr w25, [x0, #N_START]
    sub w25, w25, #1
    mov x23, x0
    bl .Lir_operands
    mov x24, x0
    bl .Lir_touch_packed
    mov x0, x23
    bl .Lir_call_tail
    mov x24, x0
    bl .Lir_touch_packed
    b 2b
3:
    ldr w25, [x21, #B_END]
    mov x0, x21
    bl .Lir_exit_operands
    mov x24, x0
    bl .Lir_touch_packed
    ldrb w23, [x21, #B_TERM]
    cmp w23, #BT_JMP
    b.lo 4f
    cmp w23, #BT_BR
    b.hi 4f
    mov w0, w20
    ldrh w1, [x21, #B_T]
    ldrh w2, [x21, #B_TI]
    mov w3, w25
    bl .Lir_touch_edge
    cmp w23, #BT_BR
    b.ne 4f
    mov w0, w20
    ldrh w1, [x21, #B_F]
    ldrh w2, [x21, #B_FI]
    mov w3, w25
    bl .Lir_touch_edge
4:
    add w20, w20, #1
    b 1b
5:
    // Final values are read at the end of the block that leaves the nest
    ldr x20, [x28, #IR_ENDBLK]
    cbz x20, 9f
    IR_BLOCK x21, x20
    ldr w25, [x21, #B_END]
    ldr x21, [x28, #IR_LIVEOUT]
    mov w22, #0
6:
    cbz x21, 9f
    tbz x21, #0, 8f
    add x9, x28, #IR_CUR
    ldrh w23, [x9, w22, uxtw #1]
    IR_NODE x24, x23
    ldrb w9, [x24, #N_OP]
    cmp w9, #IR_FCONST
    b.ls 8f
    mov w0, w22
    bl .Lir_home
    cbz w0, 7f
    add w0, w0, #1
    strb w0, [x24, #N_PREF]
7:
    mov w0, w23
    mov w1, w25
    mov w2, w20
    bl .Lir_touch
8:
    lsr x21, x21, #1
    add w22, w22, #1
    b 6b
9:
    IR_LEAVE

// w0 = slot -> w0 = register the surrounding code keeps it in, 0 = its frame
// slot. Leaf, uses x9.
.Lir_home:
    ldr x9, [x19, #COMP_REG_LOCALS]
    cmp x9, #0
    ccmp w0, #6, #2, ne
    b.hs 1f
    ldr x9, [x19, #COMP_SCOPE_PTR]
    add x9, x9, x0, lsl #5
    ldr w9, [x9, #LOC_TY_OFF]
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 1f
    add w0, w0, #21
    ret
1:
    mov w0, #0
    ret

#ifndef IR_FREE_REGS
#define IR_FREE_REGS            0xFFFF  // x0..x15; make test-loop-registers leaves five
#endif
// Registers the nest may use
.Lir_fill_pool:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #IR_FREE_REGS
    str xzr, [x28, #IR_KEEP]
    str xzr, [x28, #(IR_KEEP + 8)]
    str xzr, [x28, #IR_SAVED]
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 26f
    mov w21, #0
1:
    // x21..x26: a local that is only read stays where it is
    ldr x9, [x28, #IR_SCOPE0]
    cmp x21, x9
    b.hs 2f
    mov w0, w21
    bl .Lir_home
    cbz w0, 2f
    ldr x9, [x28, #IR_ASSIGNED]
    lsr x9, x9, x21
    tbz x9, #0, 25f
2:
    add w9, w21, #21
    mov x10, #1
    lsl x10, x10, x9
    orr x20, x20, x10
    ldr x9, [x28, #IR_LIVEOUT]
    lsr x9, x9, x21
    tbz x9, #0, 25f
    ldr x9, [x28, #IR_KEEP]
    orr x9, x9, x10
    str x9, [x28, #IR_KEEP]
25:
    add w21, w21, #1
    cmp w21, #6
    b.lo 1b
    b 3f
26:
    // Outside a function x21..x26 belong to whatever surrounds the loop. A
    // nest with calls borrows them: nothing else outlasts a call for free.
    // One that ran out of registers does the same.
    ldr x9, [x28, #IR_NCALLS]
    ldr x10, [x28, #IR_ATTEMPT]
    and x10, x10, #ATTEMPT_BORROW
    orr x9, x9, x10
    cbz x9, 3f
    orr x20, x20, #0x07E00000
    mov x9, #1
    str x9, [x28, #IR_SAVED]
3:
    mov w9, #0xFF               // d0..d7, d16..d30; the ABI owns d8..d15
    movk w9, #0x7FFF, lsl #16
    stp x20, x9, [x28, #IR_POOL]
    add x9, x28, #IR_OWNER
    mov w10, #(128 / 32)
4:
    stp xzr, xzr, [x9], #32
    stp xzr, xzr, [x9, #-16]
    subs w10, w10, #1
    b.ne 4b
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// w0 = class, w1 = position -> x0 = mask of registers free from there on.
// Leaf, uses x9..x15.
.Lir_free_regs:
    add x9, x28, #IR_POOL
    ldr x9, [x9, w0, uxtw #3]
    add x10, x28, #IR_OWNER
    add x10, x10, x0, lsl #6
    mov x0, x9
1:
    cbz x9, 3f
    rbit x11, x9
    clz x11, x11
    sub x12, x9, #1
    and x9, x9, x12
    ldrh w12, [x10, x11, lsl #1]
    cbz w12, 1b
    IR_NODE x12, x12
    ldr w12, [x12, #N_END]
    cmp w12, w1
    b.lo 1b
    mov x12, #1
    lsl x12, x12, x11
    bic x0, x0, x12
    b 1b
3:
    ret

// Give value w0, written at position w1, a register -> w0 = the register, or
// -1 when some value lost its own and the scan has to start over
.Lir_assign:
    IR_ENTER
    mov w20, w0
    mov w25, w1
    IR_NODE x21, x0
    ldrb w22, [x21, #N_TY]      // class
    mov w0, w22
    bl .Lir_free_regs
    mov x23, x0
    cbz x23, 35f
    // 1. the register of the phi it flows into, through up to four joins
    ldrh w9, [x21, #N_HINT]
    mov w10, #4
1:
    cbz w9, 2f
    IR_NODE x11, x9
    ldrb w24, [x11, #N_REG]
    cmp w24, #REG_NONE
    b.eq 15f
    lsr x12, x23, x24
    tbnz x12, #0, .Lia_take
15:
    ldrh w9, [x11, #N_HINT]
    subs w10, w10, #1
    b.ne 1b
2:
    // 2. the home its final value has to reach
    ldrb w24, [x21, #N_PREF]
    cbz w24, 3f
    sub w24, w24, #1
    lsr x12, x23, x24
    tbnz x12, #0, .Lia_take
3:
    // 3. a variable's own home
    ldrb w9, [x21, #N_OP]
    cmp w9, #IR_PHI
    ccmp w22, #IR_T_INT, #0, eq
    b.ne 31f
    ldrh w0, [x21, #N_A]
    cmp w0, #IR_SLOT_MEM
    b.hs 31f
    bl .Lir_home
    cbz w0, 31f
    mov w24, w0
    lsr x12, x23, x24
    tbnz x12, #0, .Lia_take
31:
    // 4. x21..x26 when it has to outlast a call, which keeps only those
    mov x9, #0x07E00000
    ands x9, x23, x9
    ccmp w22, #IR_T_INT, #0, ne
    b.ne 33f
    ldr x10, [x28, #IR_NCALLS]
    ldp w11, w12, [x21, #N_START]
    add x13, x28, #IR_CALLS
32:
    cbz x10, 33f
    sub x10, x10, #1
    ldrh w14, [x13, x10, lsl #1]
    IR_NODE x14, x14
    ldr w14, [x14, #N_START]
    cmp w11, w14
    ccmp w14, w12, #2, lo
    b.hi 32b
    ldr x10, [x28, #IR_KEEP]
    bics x10, x9, x10
    csel x9, x9, x10, eq
    rbit x9, x9
    clz x24, x9
    b .Lia_take
33:
    ldrb w9, [x21, #N_OP]
    cmp w9, #IR_PHI
    b.ne 6f
4:
    // 5. the register of one of its operands
    ldrb w10, [x21, #N_AUX]
    ldr x11, [x21, #N_IMM]
    add x12, x28, #IR_PHIOPS
    add x11, x12, x11, lsl #1
5:
    ldrh w9, [x11], #2
    IR_NODE x9, x9
    ldrb w13, [x9, #N_OP]
    ldrb w24, [x9, #N_REG]
    cmp w13, #IR_FCONST
    ccmp w24, #31, #2, hi       // not allocated yet
    b.hs 55f
    lsr x12, x23, x24
    tbnz x12, #0, .Lia_take
55:
    subs w10, w10, #1
    b.ne 5b
6:
    // 6. any, sparing those a loop value or a final value will come back to
    add x9, x28, #IR_KEEP
    ldr x9, [x9, w22, uxtw #3]
    bics x9, x23, x9
    csel x9, x23, x9, eq
    rbit x9, x9
    clz x24, x9
.Lia_take:
    strb w24, [x21, #N_REG]
    add x9, x28, #IR_OWNER
    add x9, x9, x22, lsl #6
    strh w20, [x9, x24, lsl #1]
    mov w0, w24
    IR_LEAVE
35:
    cmp w22, #IR_T_INT
    cset w9, eq
    str x9, [x28, #IR_SHORT]
    cbz w9, .Lir_bail
    ldr x9, [x28, #IR_ATTEMPT]
    tbz x9, #2, .Lir_bail       // ATTEMPT_SPILL
    mov w0, w20
    mov w1, w25
    bl .Lir_spill
    cbz w0, .Lir_bail
    mov w0, #-1
    IR_LEAVE

// The scan
.Lir_allocate:
    IR_ENTER
.Lra_scan:
    bl .Lir_number
    bl .Lir_intervals
    bl .Lir_fill_pool
    // Locals that arrive in a register are there from the start
    mov w20, #1
1:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 3f
    IR_NODE x21, x20
    ldrb w9, [x21, #N_OP]
    ldrb w10, [x21, #N_FLAGS]
    cmp w9, #IR_LIVEIN
    b.ne 2f
    tbz w10, #0, 2f
    ldr w22, [x21, #N_IMM]
    mov w0, w22
    bl .Lir_home
    cbz w0, 2f
    strb w0, [x21, #N_REG]
    ldr x9, [x28, #IR_ASSIGNED]
    lsr x9, x9, x22
    tbz x9, #0, 2f
    add x9, x28, #IR_OWNER
    strh w20, [x9, w0, uxtw #1]
2:
    add w20, w20, #1
    b 1b
3:
    mov w20, #1
4:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 9f
    IR_BLOCK x21, x20
    ldrb w9, [x21, #B_DEAD]
    cbnz w9, 8f
    // Is this a loop header?
    ldrh w9, [x21, #B_LOOP]
    add x10, x28, #IR_LOOPS
    add x10, x10, x9, lsl #5
    ldrh w10, [x10, #L_HEAD]
    cmp w9, #0
    ccmp w10, w20, #0, ne
    cset w25, eq
    ldrh w22, [x21, #B_PHIS]
5:
    cbz w22, 6f
    mov w0, w22
    IR_NODE x23, x22
    ldrh w22, [x23, #N_NEXT]
    ldrh w9, [x23, #N_USES]
    cbz w9, 5b
    ldrb w9, [x23, #N_FLAGS]
    tbnz w9, #5, 5b             // NF_SPILLED: the edges write its slot
    ldr w1, [x21, #B_START]
    bl .Lir_assign
    tbnz w0, #31, .Lra_scan
    cbz w25, 5b
    ldrb w9, [x23, #N_TY]
    add x10, x28, #IR_KEEP
    add x10, x10, x9, lsl #3
    ldr x11, [x10]
    mov x12, #1
    lsl x12, x12, x0
    orr x11, x11, x12
    str x11, [x10]
    b 5b
6:
    ldrh w22, [x21, #B_HEAD]
7:
    cbz w22, 8f
    mov w0, w22
    IR_NODE x23, x22
    ldrh w22, [x23, #N_NEXT]
    ldrb w9, [x23, #N_OP]
    ldrb w10, [x23, #N_REG]
    ldr x11, [x23, #N_IMM]
    cmp w10, #REG_NONE
    b.ne 7b                     // arrived in a register
    cmp w9, #IR_CALL
    b.eq 76f
    IS_PINNED w9
    b.ls 7b
    cmp w9, #IR_SPILL
    b.eq 7b
    cmp w9, #IR_CONST
    ccmp x11, #0, #0, eq
    b.ne 75f
    mov w9, #31                 // zero is xzr
    strb w9, [x23, #N_REG]
    b 7b
75:
    ldr w1, [x23, #N_START]
    bl .Lir_assign
    tbnz w0, #31, .Lra_scan
    b 7b
76:
    ldrh w9, [x23, #N_USES]     // the only pinned node with a value
    cbnz w9, 75b
    b 7b
8:
    add w20, w20, #1
    b 4b
9:
    IR_LEAVE
