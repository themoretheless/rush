// =========================================================================
// Blocks. Source structure gives them directly: an edge is recorded when a
// terminator is written and resolved when its target is opened, so every
// block knows all its forward predecessors at birth and needs no later
// phi insertion. Ids ascend in layout order and every forward edge goes to
// a larger id.
// =========================================================================

// New block of the innermost open loop -> w0 = id, x9 = address
.Lir_block:
    ldr x0, [x28, #IR_NBLOCKS]
    cmp x0, #IR_MAX_BLOCKS
    b.hs .Lir_bail
    add x10, x0, #1
    str x10, [x28, #IR_NBLOCKS]
    IR_BLOCK x9, x0
    stp xzr, xzr, [x9]
    stp xzr, xzr, [x9, #16]
    stp xzr, xzr, [x9, #32]
    ldr x10, [x28, #IR_LOOP]
    strh w10, [x9, #B_LOOP]
    mov w11, #0
1:
    cbz w10, 2f
    add w11, w11, #1
    add x12, x28, #IR_LOOPS
    add x12, x12, x10, lsl #5
    ldrh w10, [x12, #L_PARENT]
    b 1b
2:
    strh w11, [x9, #B_LDEPTH]
    ret

// Copy of the current slot values -> w0 = snapshot
.Lir_snapshot:
    ldr x0, [x28, #IR_NSNAPS]
    cmp x0, #IR_MAX_SNAPS
    b.hs .Lir_bail
    add x9, x0, #1
    str x9, [x28, #IR_NSNAPS]
    add x10, x28, #IR_CUR
    b .Lir_copy_snap
// x9 = address of snapshot w0
.Lir_snap_ptr:
    mov w9, #IR_SNAP_SIZE
    umull x9, w0, w9
    add x9, x9, #IR_SNAPS
    add x9, x28, x9
    ret
.Lir_copy_snap:
    stp x29, x30, [sp, #-16]!
    bl .Lir_snap_ptr
    ldp x29, x30, [sp], #16
    b .Lir_copy_slots
// Copy a slot table x10 -> x9
.Lir_copy_slots:
    ldp q0, q1, [x10]
    ldp q2, q3, [x10, #32]
    ldp q4, q5, [x10, #64]
    ldp q6, q7, [x10, #96]
    ldr q16, [x10, #128]
    stp q0, q1, [x9]
    stp q2, q3, [x9, #32]
    stp q4, q5, [x9, #64]
    stp q6, q7, [x9, #96]
    str q16, [x9, #128]
    ret

// Edge out of the current block: w0 = which (0 or 4), w1 = snapshot -> w0 = edge
.Lir_edge:
    ldr x9, [x28, #IR_NEDGES]
    cmp x9, #IR_MAX_EDGES
    b.hs .Lir_bail
    add x10, x9, #1
    str x10, [x28, #IR_NEDGES]
    add x10, x28, #IR_EDGES
    add x10, x10, x9, lsl #3
    ldr x11, [x28, #IR_CURBLK]
    bfi x11, x0, #16, #16
    bfi x11, x1, #32, #16
    and x11, x11, #0xFFFFFFFFFFFF
    str x11, [x10]
    mov w0, w9
    ret

// Leave the current block unconditionally -> w0 = edge, 0 when unreachable
.Lir_jmp:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x10, [x28, #IR_CURBLK]
    IR_BLOCK x9, x10
    ldrb w11, [x9, #B_DEAD]
    mov w0, #0
    cbnz w11, 1f
    mov w11, #BT_JMP
    strb w11, [x9, #B_TERM]
    bl .Lir_snapshot
    mov w1, w0
    mov w0, #0
    bl .Lir_edge
1:
    ldp x29, x30, [sp], #16
    ret

// Branch on the truth value w0 -> w0 / w1 = edge taken when true / false,
// 0 for one that cannot be taken
.Lir_br:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lir_compare
    IR_NODE x9, x0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CONST
    b.ne 2f
    ldr x20, [x9, #N_IMM]
    bl .Lir_jmp
    cmp x20, #0
    csel w1, w0, wzr, eq
    csel w0, w0, wzr, ne
    b 3f
2:
    ldr x10, [x28, #IR_CURBLK]
    IR_BLOCK x9, x10
    ldrb w11, [x9, #B_DEAD]
    mov w1, #0
    cbnz w11, 4f
    strh w0, [x9, #B_COND]
    mov w11, #BT_BR
    strb w11, [x9, #B_TERM]
    bl .Lir_snapshot
    mov w20, w0
    mov w1, w0
    mov w0, #0
    bl .Lir_edge
    mov w21, w0
    mov w1, w20
    mov w0, #(B_F - B_T)
    bl .Lir_edge
    mov w1, w0
    mov w0, w21
    b 3f
4:
    mov w0, #0
3:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Join two edge lists: w0, w1 -> w0. Leaf; a list is short.
.Lir_cat:
    cbz w0, 2f
    cbz w1, 3f
    add x9, x28, #IR_EDGES
    mov w10, w0
1:
    add x11, x9, x10, lsl #3
    ldrh w10, [x11, #E_NEXT]
    cbnz w10, 1b
    strh w1, [x11, #E_NEXT]
    ret
2:
    mov w0, w1
3:
    ret

// Nearest common dominator: w0, w1 -> w0. Uses x9..x12 only.
.Lir_common_dom:
    cmp w0, w1
    b.eq 3f
    IR_BLOCK x9, x0
    IR_BLOCK x10, x1
    ldrh w11, [x9, #B_DDEPTH]
    ldrh w12, [x10, #B_DDEPTH]
    cmp w11, w12
    b.lo 1f
    ldrh w0, [x9, #B_IDOM]
    b .Lir_common_dom
1:
    ldrh w1, [x10, #B_IDOM]
    b .Lir_common_dom
3:
    ret

// Make block w0 (address x9) the immediate dominator of block w1 (address x10)
.Lir_set_idom:
    strh w0, [x10, #B_IDOM]
    ldrh w11, [x9, #B_DDEPTH]
    add w11, w11, #1
    strh w11, [x10, #B_DDEPTH]
    ret

// Resolve edge w0 to block w1 as predecessor number w2
.Lir_connect:
    add x9, x28, #IR_EDGES
    ldr x9, [x9, w0, uxtw #3]
    and w10, w9, #0xFFFF
    IR_BLOCK x10, x10
    add x10, x10, #B_T
    ubfx x11, x9, #16, #16
    add x10, x10, x11
    strh w1, [x10]
    strh w2, [x10, #2]
    ret

// Start the block reached by the edges in list w0: their slot values merge
// into IR_CUR, with a phi wherever they differ.
.Lir_open:
    IR_ENTER
    sub sp, sp, #16
    mov w20, w0
    cbnz w20, 1f
    // Nothing gets here: parse on into a block that is never emitted
    bl .Lir_block
    str x0, [x28, #IR_CURBLK]
    mov w10, #1
    strb w10, [x9, #B_DEAD]
    b .Lio_done
1:
    add x25, x28, #IR_EDGES
    ldr x21, [x25, w20, uxtw #3]
    lsr x10, x21, #48
    cbnz x10, .Lio_merge
    // One way in: a plain jump needs no block boundary at all
    ubfx x0, x21, #32, #16
    bl .Lir_snap_ptr
    mov x10, x9
    add x9, x28, #IR_CUR
    bl .Lir_copy_slots
    and w22, w21, #0xFFFF
    IR_BLOCK x23, x22
    ldrb w10, [x23, #B_TERM]
    ldrh w11, [x23, #B_LOOP]
    ldr x12, [x28, #IR_LOOP]
    cmp w10, #BT_JMP
    ccmp w11, w12, #0, eq
    b.ne 2f
    strb wzr, [x23, #B_TERM]
    str x22, [x28, #IR_CURBLK]
    b .Lio_done
2:
    bl .Lir_block
    str x0, [x28, #IR_CURBLK]
    mov w24, w0
    mov w10, #1
    strh w10, [x9, #B_NPRED]
    mov x10, x9
    mov x9, x23
    mov w0, w22
    bl .Lir_set_idom
    mov w0, w20
    mov w1, w24
    mov w2, #0
    bl .Lir_connect
    b .Lio_done

.Lio_merge:
    bl .Lir_block
    str x0, [x28, #IR_CURBLK]
    mov w24, w0
    mov x23, x9
    // Dominator, predecessor numbers and count
    mov w22, #0
    mov w21, #0
    mov w10, w20
3:
    str x10, [sp]
    mov w0, w10
    mov w1, w24
    mov w2, w22
    bl .Lir_connect
    ldr x10, [sp]
    add x9, x25, x10, lsl #3
    ldrh w1, [x9, #E_BLK]
    ldrh w10, [x9, #E_NEXT]
    mov w0, w21
    str x10, [sp]
    cbz w22, 4f
    bl .Lir_common_dom
    mov w1, w0
4:
    mov w21, w1
    add w22, w22, #1
    ldr x10, [sp]
    cbnz w10, 3b
    cmp w22, #255
    b.hi .Lir_bail
    strh w22, [x23, #B_NPRED]
    IR_BLOCK x9, x21
    mov x10, x23
    mov w0, w21
    bl .Lir_set_idom
    // Slots: the first edge's values stand unless another edge disagrees
    ldr x9, [x25, w20, uxtw #3]
    ubfx x0, x9, #32, #16
    bl .Lir_snap_ptr
    mov x10, x9
    add x9, x28, #IR_CUR
    bl .Lir_copy_slots
    mov w21, #0                 // slot
5:
    add x11, x28, #IR_CUR
    ldrh w11, [x11, x21, lsl #1]
    mov w10, w20
6:
    add x12, x25, x10, lsl #3
    ldrh w0, [x12, #E_SNAP]
    ldrh w10, [x12, #E_NEXT]
    mov w9, #IR_SNAP_SIZE
    umull x9, w0, w9
    add x9, x9, #IR_SNAPS
    add x9, x28, x9
    ldrh w9, [x9, x21, lsl #1]
    cmp w9, w11
    b.ne 7f
    cbnz w10, 6b
    b 8f
7:
    mov w0, w21
    mov w1, w22
    mov w2, w24
    bl .Lir_phi                 // w0 = phi, x1 = its operands
    add x11, x28, #IR_CUR
    strh w0, [x11, x21, lsl #1]
    str x1, [sp]
    mov w10, w20
71:
    str x10, [sp, #8]
    add x12, x25, x10, lsl #3
    ldrh w0, [x12, #E_SNAP]
    bl .Lir_snap_ptr
    ldrh w0, [x9, x21, lsl #1]
    cbnz w0, 72f
    mov w0, w21
    bl .Lir_livein
72:
    ldr x1, [sp]
    strh w0, [x1], #2
    str x1, [sp]
    ldr x10, [sp, #8]
    add x12, x25, x10, lsl #3
    ldrh w10, [x12, #E_NEXT]
    cbnz w10, 71b
8:
    add w21, w21, #1
    cmp w21, #IR_NSLOTS
    b.lo 5b
.Lio_done:
    add sp, sp, #16
    IR_LEAVE

// New phi: w0 = slot, w1 = operand count, w2 = block -> w0 = node, x1 = operands
.Lir_phi:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0
    mov w21, w1
    mov w22, w2
    ldr x23, [x28, #IR_NPHIOPS]
    add x9, x23, x21
    cmp x9, #IR_MAX_PHIOPS
    b.hs .Lir_bail
    str x9, [x28, #IR_NPHIOPS]
    bl .Lir_slot_class
    lsl w0, w0, #8
    orr w0, w0, w21, lsl #16
    orr w0, w0, #IR_PHI
    mov w1, w20
    mov x2, x23
    bl .Lir_node                // x11 = the node
    strh w22, [x11, #N_BLK]
    IR_BLOCK x9, x22
    ldrh w10, [x9, #B_PHIS]
    strh w10, [x11, #N_NEXT]
    strh w0, [x9, #B_PHIS]
    add x1, x28, #IR_PHIOPS
    add x1, x1, x23, lsl #1
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Open a loop. The current block becomes its preheader; x0 = slots assigned
// inside, w1 = memory written as .Lirp_scan tells -> w0 = header block.
.Lir_loop_begin:
    IR_ENTER
    mov x20, x0
    mov w21, w1
    ldr x22, [x28, #IR_CURBLK]
    ldr x23, [x28, #IR_NLOOPS]
    cmp x23, #IR_MAX_LOOPS
    b.hs .Lir_bail
    add x9, x23, #1
    str x9, [x28, #IR_NLOOPS]
    add x24, x28, #IR_LOOPS
    add x24, x24, x23, lsl #5
    ldr x9, [x28, #IR_LOOP]
    strh w9, [x24, #L_PARENT]
    ldr x9, [x28, #IR_NNODES]
    strh w9, [x24, #L_NODE0]
    str x23, [x28, #IR_LOOP]
    bl .Lir_block
    mov w25, w0
    strh w0, [x24, #L_HEAD]
    str x0, [x28, #IR_CURBLK]
    mov w10, #2
    strh w10, [x9, #B_NPRED]
    mov x10, x9
    IR_BLOCK x9, x22
    ldrb w11, [x9, #B_DEAD]
    strb w11, [x10, #B_DEAD]
    mov w11, #BT_JMP
    strb w11, [x9, #B_TERM]
    strh w25, [x9, #B_T]
    strh wzr, [x9, #B_TI]
    mov w0, w22
    bl .Lir_set_idom
    // One phi per assigned slot; the second operand arrives with the back edge
    mov w22, #0
1:
    cbz x20, 3f
    tbz x20, #0, 2f
    bl .Lil_header_phi
2:
    lsr x20, x20, #1
    add w22, w22, #1
    b 1b
3:
    mov w22, #IR_SLOT_MEM
    tbz w21, #0, 4f
    bl .Lil_header_phi
4:
    mov w22, #IR_SLOT_FIELDS
    tbz w21, #1, 5f
    bl .Lil_header_phi
5:
    mov w0, w25
    IR_LEAVE

// Header phi of slot w22 in block w25
.Lil_header_phi:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    mov w0, w22
    mov w1, #2
    mov w2, w25
    bl .Lir_phi
    str x1, [sp, #16]
    str x0, [sp, #24]
    add x9, x28, #IR_CUR
    ldrh w0, [x9, x22, lsl #1]
    cbnz w0, 1f
    mov w0, w22
    bl .Lir_livein
1:
    ldr x1, [sp, #16]
    strh w0, [x1]
    ldr x0, [sp, #24]
    strh w0, [x1, #2]           // itself until the back edge is known
    add x9, x28, #IR_CUR
    strh w0, [x9, x22, lsl #1]
    ldp x29, x30, [sp], #32
    ret

// Close the loop with header w1 through back edge w0 (0 = never repeats)
.Lir_loop_end:
    IR_ENTER
    mov w20, w0
    mov w21, w1
    cbz w20, 3f
    mov w2, #1
    bl .Lir_connect
    add x9, x28, #IR_EDGES
    ldr x9, [x9, w20, uxtw #3]
    ubfx x0, x9, #32, #16
    bl .Lir_snap_ptr
    mov x22, x9
    IR_BLOCK x9, x21
    ldrh w23, [x9, #B_PHIS]
1:
    cbz w23, 3f
    IR_NODE x24, x23
    ldrh w25, [x24, #N_A]
    ldrh w0, [x22, x25, lsl #1]
    cbnz w0, 2f
    mov w0, w25
    bl .Lir_livein
2:
    ldr x9, [x24, #N_IMM]
    add x10, x28, #IR_PHIOPS
    add x10, x10, x9, lsl #1
    strh w0, [x10, #2]
    ldrh w23, [x24, #N_NEXT]
    b 1b
3:
    ldr x9, [x28, #IR_LOOP]
    add x10, x28, #IR_LOOPS
    add x10, x10, x9, lsl #5
    ldr x11, [x28, #IR_NBLOCKS]
    sub w11, w11, #1
    strh w11, [x10, #L_LAST]
    ldrh w11, [x10, #L_PARENT]
    str x11, [x28, #IR_LOOP]
    IR_LEAVE
