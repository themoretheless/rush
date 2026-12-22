// =========================================================================
// More values than registers. When the scan finds no register free, one value
// gives its own up: it is kept in a stack slot of the nest and read back in
// front of every use, so its long interval becomes many short ones. A phi is
// written there by the edges and needs no register at all. Then the scan
// starts over. A constant is made again instead, and a local that lives
// in the frame is still there; neither needs a slot.
//
// Only an attempt with ATTEMPT_SPILL does this. A value read back inside a
// loop counts as computed there, so ir/versions.inc never asks its guard, in
// front of the loop, for a register that is gone.
// =========================================================================

#define SPILL_MAX_SLOTS         64
#define SPILL_MIN_SPAN          8       // positions: spilling less than that frees nothing
#define SP_WEIGHT               N_HNEXT // u32: reads of the value, times 8 per loop around them
#define SP_NONE                 0xFFFFFFFF

// Add weight w25 to every value packed in x0. Uses x9, x10, x11.
.Lsp_weigh:
    cbz x0, 2f
    and x9, x0, #0xFFFF
    lsr x0, x0, #16
    cbz x9, .Lsp_weigh
    IR_NODE x9, x9
    ldr w10, [x9, #SP_WEIGHT]
    mov w11, #-1
    adds w10, w10, w25
    csel w10, w10, w11, cc
    str w10, [x9, #SP_WEIGHT]
    b .Lsp_weigh
2:
    ret

// w0 = block -> w0 = what one read in it costs. Uses x9.
.Lsp_depth:
    IR_BLOCK x9, x0
    ldrh w9, [x9, #B_LDEPTH]
    add w9, w9, w9, lsl #1
    mov w0, #18
    cmp w9, w0
    csel w9, w9, w0, lo
    mov w0, #1
    lsl w0, w0, w9
    ret

// Fill SP_WEIGHT of every node
.Lsp_weights:
    IR_ENTER
    ldr x9, [x28, #IR_NNODES]
    add x10, x27, #SP_WEIGHT
1:
    str wzr, [x10], #64
    subs x9, x9, #1
    b.ne 1b
    mov w20, #1
2:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x20, x9
    b.hs 9f
    IR_BLOCK x21, x20
    ldrb w9, [x21, #B_DEAD]
    cbnz w9, 8f
    mov w0, w20
    bl .Lsp_depth
    mov w25, w0
    ldrh w22, [x21, #B_HEAD]
3:
    cbz w22, 4f
    IR_NODE x0, x22
    ldrh w22, [x0, #N_NEXT]
    mov x23, x0
    bl .Lir_operands
    bl .Lsp_weigh
    mov x0, x23
    bl .Lir_operand5
    bl .Lsp_weigh
    b 3b
4:
    mov x0, x21
    bl .Lir_exit_operands
    bl .Lsp_weigh
    ldrb w9, [x21, #B_TERM]
    cmp w9, #BT_JMP
    b.lo 8f
    cmp w9, #BT_BR
    b.hi 8f
    cset w23, eq                // 1 = both edges
    mov x24, x21
5:
    ldrh w9, [x24, #B_T]
    ldrh w10, [x24, #B_TI]
    IR_BLOCK x9, x9
    ldrh w22, [x9, #B_PHIS]
6:
    cbz w22, 7f
    IR_NODE x11, x22
    ldrh w22, [x11, #N_NEXT]
    ldrh w9, [x11, #N_USES]
    cbz w9, 6b
    ldrh w10, [x24, #B_TI]
    ldr x9, [x11, #N_IMM]
    add x9, x9, x10
    add x10, x28, #IR_PHIOPS
    ldrh w0, [x10, x9, lsl #1]
    bl .Lsp_weigh
    b 6b
7:
    add x24, x24, #(B_F - B_T)
    cbz w23, 8f
    mov w23, #0
    b 5b
8:
    add w20, w20, #1
    b 2b
9:
    IR_LEAVE

// Is value w0 made again rather than kept in a slot? -> w0 = 1 for a
// constant, 2 for a local of the frame, 0 = no. Uses x9, x10.
.Lsp_cheap:
    IR_NODE x10, x0
    ldrb w9, [x10, #N_OP]
    mov w0, #1
    cmp w9, #IR_CONST
    b.eq 2f
    cmp w9, #IR_LIVEIN
    b.ne 1f
    ldr w0, [x10, #N_IMM]
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lir_home
    ldp x29, x30, [sp], #16
    cmp w0, #0
    mov w0, #2
    csel w0, w0, wzr, eq
    ret
1:
    mov w0, #0
2:
    ret

// Link node w0 into block w22 behind node w24, 0 = in front of all
.Lsp_link:
    IR_NODE x9, x0
    IR_BLOCK x10, x22
    strh w22, [x9, #N_BLK]
    add x11, x10, #B_HEAD
    cbz w24, 1f
    IR_NODE x11, x24
    add x11, x11, #N_NEXT
1:
    ldrh w12, [x11]
    strh w12, [x9, #N_NEXT]
    strh w0, [x11]
    cbnz w12, 2f
    strh w0, [x10, #B_TAIL]
2:
    mov w12, #1
    strh w12, [x9, #N_USES]
    mov w12, #(NF_LIVE | NF_SPILLED)
    strb w12, [x9, #N_FLAGS]
    ret

// w26 = value x20 read back behind node w24 of block w22, unless it has been
.Lsp_reload:
    cbnz w26, 2f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    IR_NODE x9, x20
    ldrb w0, [x9, #N_OP]
    ldr x2, [x9, #N_IMM]
    ldr x10, [x28, #IR_SPILL_SLOT]
    cmn x10, #1
    b.eq 1f
    mov w0, #IR_RELOAD
    mov x2, x10
1:
    mov x1, #0
    bl .Lir_node
    mov w26, w0
    bl .Lsp_link
    ldp x29, x30, [sp], #16
2:
    ret

// w0 = value x20 as something only a move reads (an edge, an argument, a
// result): it names the memory and never gets a register
.Lsp_memory:
    ldr x0, [x28, #IR_SPILL_NODE]
    cbnz x0, 2f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    IR_NODE x9, x20
    ldrb w0, [x9, #N_OP]
    ldr x2, [x9, #N_IMM]
    ldr x10, [x28, #IR_SPILL_SLOT]
    cmn x10, #1
    b.eq 1f
    mov w0, #IR_RELOAD
    mov x2, x10
1:
    mov x1, #0
    bl .Lir_node
    str x0, [x28, #IR_SPILL_NODE]
    IR_NODE x9, x20
    ldrh w10, [x9, #N_BLK]
    strh w10, [x11, #N_BLK]
    mov w10, #NF_SPILLED        // not NF_LIVE: it is in no block
    strb w10, [x11, #N_FLAGS]
    mov w10, #REG_NONE
    strb w10, [x11, #N_REG]
    ldp x29, x30, [sp], #16
2:
    ret

// w0 = compare read by a select or a branch, which owns no register -> w0 =
// the same, or a copy that reads w26 where the compare reads x20
.Lsp_compare:
    IR_NODE x9, x0
    ldrh w10, [x9, #N_A]
    ldrh w11, [x9, #N_B]
    cmp w10, w20
    ccmp w11, w20, #4, ne
    b.eq 1f
    ret
1:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl .Lsp_reload
    ldr x9, [sp, #16]
    IR_NODE x9, x9
    ldr w0, [x9, #N_OP]
    ldp x1, x2, [x9, #N_A]
    bl .Lir_node                // x11 = the copy
    ldrh w10, [x11, #N_A]
    cmp w10, w20
    csel w10, w26, w10, eq
    strh w10, [x11, #N_A]
    ldrh w10, [x11, #N_B]
    cmp w10, w20
    csel w10, w26, w10, eq
    strh w10, [x11, #N_B]
    ldp x29, x30, [sp], #32
    ret

// Value w0 found no register at position w1 -> w0 = 1: some value gave its
// own up, start over; 0: none can
.Lir_spill:
    IR_ENTER
    str x26, [sp, #-16]!
    mov w22, w0
    mov w23, w1
    ldr x9, [x28, #IR_SPILLED]
    cbnz x9, 0f                 // what is added later is never a candidate
    bl .Lsp_weights
0:
    // The cheapest of the values that hold a register here, or the new one
    mov w20, #0
    mov w24, #SP_NONE           // its weight
    mov w25, #32                // register
1:
    mov w26, w22
    cmp w25, #32
    b.eq 2f
    ldr x9, [x28, #IR_POOL]
    lsr x9, x9, x25
    tbz x9, #0, 4f
    add x9, x28, #IR_OWNER
    ldrh w26, [x9, w25, uxtw #1]
    cbz w26, 4f
2:
    IR_NODE x21, x26
    ldrb w9, [x21, #N_FLAGS]
    tbnz w9, #5, 4f             // NF_SPILLED
    ldp w10, w11, [x21, #N_START]
    cmp w11, w23
    b.lo 4f                     // free by now
    sub w11, w11, w10
    ldrb w9, [x21, #N_OP]
    cmp w9, #IR_PHI             // needs no register at all afterwards
    ccmp w11, #SPILL_MIN_SPAN, #2, ne
    b.lo 4f
    mov w0, w26
    bl .Lsp_cheap
    ldr w11, [x21, #SP_WEIGHT]
    cbnz w0, 3f
    ldrh w0, [x21, #N_BLK]
    bl .Lsp_depth               // it has to be stored as well
    adds w11, w11, w0
    mov w0, #-1
    csel w11, w11, w0, cc
3:
    cmp w11, w24
    b.hi 4f
    b.lo 35f
    cbz w20, 4f
    IR_NODE x9, x20             // of two equal ones the longer
    ldr w9, [x9, #N_END]
    ldr w10, [x21, #N_END]
    cmp w10, w9
    b.ls 4f
35:
    mov w20, w26
    mov w24, w11
4:
    sub w25, w25, #1
    tbz w25, #31, 1b
    mov w0, #0
    cbz w20, .Lsp_leave
    // An innermost loop of a deeper nest has been compiled on its own by now,
    // with all registers to itself: it must not lose one to the nest
    mov w9, #1
    mov w10, #0                 // deepest loop
2:
    ldr x11, [x28, #IR_NBLOCKS]
    cmp x9, x11
    b.hs 3f
    IR_BLOCK x11, x9
    ldrh w11, [x11, #B_LDEPTH]
    cmp w11, w10
    csel w10, w11, w10, hi
    add w9, w9, #1
    b 2b
3:
    cmp w10, #2
    b.lo 45f
    add w10, w10, w10, lsl #1
    lsr w10, w24, w10
    cbnz w10, .Lsp_leave
45:

    IR_NODE x21, x20
    ldrb w9, [x21, #N_FLAGS]
    orr w9, w9, #NF_SPILLED
    strb w9, [x21, #N_FLAGS]
    mov w9, #1
    str x9, [x28, #IR_SPILLED]
    mov w0, w20
    bl .Lsp_cheap
    str x0, [x28, #IR_SPILL_CHEAP]
    mov x10, #-1
    cbnz w0, 5f
    ldr x10, [x28, #IR_SPILL_SLOTS]
    cmp x10, #SPILL_MAX_SLOTS
    b.hs .Lir_bail
    add x9, x10, #1
    str x9, [x28, #IR_SPILL_SLOTS]
5:
    str x10, [x28, #IR_SPILL_SLOT]
    str xzr, [x28, #IR_SPILL_NODE]

    mov w22, #1
.Lsp_block:
    ldr x9, [x28, #IR_NBLOCKS]
    cmp x22, x9
    b.hs .Lsp_store
    IR_BLOCK x23, x22
    ldrb w9, [x23, #B_DEAD]
    cbnz w9, .Lsp_next
    mov w24, #0
    ldrh w25, [x23, #B_HEAD]
6:
    cbz w25, .Lsp_tail
    mov w26, #0
    cmp w25, w20
    b.eq 9f
    IR_NODE x9, x25
    mov w21, #N_A               // operand
    ldrb w10, [x9, #N_OP]
    ldr x11, [x28, #IR_SPILL_CHEAP]
    cmp w10, #IR_CALL
    ccmp x11, #1, #0, eq
    b.eq 9f                     // a call writes its constants itself
    cmp w10, #IR_SELECT
    b.ne 7f
    ldrh w0, [x9, #N_A]
    bl .Lsp_compare
    IR_NODE x9, x25
    strh w0, [x9, #N_A]
    mov w21, #N_B               // the compare itself needs no register
7:
    IR_NODE x9, x25
    ldrh w10, [x9, x21]
    cmp w10, w20
    b.ne 8f
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_CALL
    b.eq 75f
    bl .Lsp_reload
    mov w0, w26
    b 76f
75:
    bl .Lsp_memory
76:
    IR_NODE x9, x25
    strh w0, [x9, x21]
8:
    add w21, w21, #2
    cmp w21, #N_D
    b.ls 7b
    cmp w21, #(N_D + 2)
    mov w21, #N_E
    b.eq 7b
9:
    mov w24, w25
    IR_NODE x9, x25
    ldrh w25, [x9, #N_NEXT]
    b 6b

// What the end of the block reads: w24 = its last node
.Lsp_tail:
    mov w26, #0
    ldrb w9, [x23, #B_TERM]
    cmp w9, #BT_BR
    b.ne 1f
    ldrh w0, [x23, #B_COND]
    bl .Lsp_compare
    strh w0, [x23, #B_COND]
1:
    ldr x9, [x28, #IR_SPILL_CHEAP]
    cmp x9, #1
    b.eq .Lsp_next              // the rest takes constants as they are
    ldrb w9, [x23, #B_TERM]
    ldrh w10, [x23, #B_COND]
    cmp w9, #BT_RET
    ccmp w10, w20, #0, eq
    b.ne 2f
    bl .Lsp_memory
    strh w0, [x23, #B_COND]
2:
    ldrb w9, [x23, #B_TERM]
    cmp w9, #BT_JMP
    b.lo .Lsp_final
    cmp w9, #BT_BR
    b.hi .Lsp_final
    cset w25, eq
    mov x21, x23
3:
    ldrh w9, [x21, #B_T]
    IR_BLOCK x9, x9
    ldrh w9, [x9, #B_PHIS]
4:
    cbz w9, 6f
    IR_NODE x11, x9
    ldrh w9, [x11, #N_NEXT]
    ldr x10, [x11, #N_IMM]
    ldrh w12, [x21, #B_TI]
    add x10, x10, x12
    add x12, x28, #IR_PHIOPS
    add x10, x12, x10, lsl #1
    ldrh w12, [x10]
    cmp w12, w20
    b.ne 4b
    stp x9, x10, [sp, #-16]!
    bl .Lsp_memory
    ldp x9, x10, [sp], #16
    strh w0, [x10]
    b 4b
6:
    add x21, x21, #(B_F - B_T)
    cbz w25, .Lsp_final
    mov w25, #0
    b 3b
.Lsp_final:
    ldr x9, [x28, #IR_ENDBLK]
    cmp x22, x9
    b.ne .Lsp_next
    ldr x25, [x28, #IR_LIVEOUT]
    add x21, x28, #IR_CUR
1:
    cbz x25, .Lsp_next
    tbz x25, #0, 2f
    ldrh w9, [x21]
    cmp w9, w20
    b.ne 2f
    // The nest stores into the frame one local after another, so a value
    // that is still in the frame has to be read before
    ldr x9, [x28, #IR_SPILL_CHEAP]
    cbnz x9, 15f
    bl .Lsp_memory
    b 16f
15:
    bl .Lsp_reload
    mov w0, w26
16:
    strh w0, [x21]
2:
    lsr x25, x25, #1
    add x21, x21, #2
    b 1b
.Lsp_next:
    add w22, w22, #1
    b .Lsp_block

// Right behind its definition the value goes to the slot, which a phi keeps
// in N_PREF
.Lsp_store:
    ldr x2, [x28, #IR_SPILL_SLOT]
    cmn x2, #1
    b.eq 1f
    IR_NODE x9, x20
    strb w2, [x9, #N_PREF]
    ldrh w22, [x9, #N_BLK]
    ldrb w9, [x9, #N_OP]
    cmp w9, #IR_PHI
    b.eq 1f                     // every edge into its block does it
    mov w0, #IR_SPILL
    mov x1, x20
    bl .Lir_node
    mov w24, w20
    bl .Lsp_link
1:
    mov w0, #1
.Lsp_leave:
    ldr x26, [sp], #16
    IR_LEAVE
