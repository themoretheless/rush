// =========================================================================
// Machine words. The nest is written to IR_OUT first and reaches the code
// buffer only when it is complete, so giving up never leaves half a loop.
// x26 = write cursor. x16, x17 and d31 are scratch inside one node.
// =========================================================================

// Branch targets that are not blocks
#define FIX_END                 0xFFFD  // behind the nest
#define FIX_TRAP                0xFFFE  // division by zero
#define FIX_RET                 0xFFFF  // the epilogue
#define FIX_CALL                0x10000 // + specialization: a call, resolved with the program's other calls
// Kinds of out-of-line code
#define STUB_ZERO_INT           0
#define STUB_ZERO_FP            1
#define STUB_EDGE               2
#define STUB_FILL_INT           3       // register = result | data << 5
#define STUB_FILL_FP            4
#define FIX_SLOW                0x4000  // block number: the copy in the original version
#define MOVE_CONST              0x100   // the source of a move is its immediate
#define MOVE_SLOT               64      // + stack slot: a move from or to a spilled value
#define MOVE_FRAME              0x101   // the source is the frame slot in the immediate

.macro OUT
    str w0, [x26], #4
.endm

// 32-bit constant
.macro WORD reg, value
    movz \reg, #((\value) & 0xFFFF)
    movk \reg, #((\value) >> 16), lsl #16
.endm

// One instruction: word | N_IMM | registers. Zero = written by hand below.
.p2align 2
.Lia_words:
    .long 0, 0, 0, 0, 0                                 // none, const, fconst, livein, phi
    .long 0x8B000000, 0xCB000000, 0x9B007C00, 0x9AC00C00 // add, sub, mul, sdiv
    .long 0x8A000000, 0xAA000000, 0xCA000000            // and, orr, eor
    .long 0x9AC02000, 0x9AC02800                        // lslv, asrv
    .long 0xD3400000, 0x9340FC00, 0xD340FC00            // lsl, asr, lsr by a constant
    .long 0, 0, 0                                       // divp2, modp2, iabs
    .long 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0               // icmp .. call
    .long 0x1E602800, 0x1E603800, 0x1E600800, 0x1E601800 // fadd, fsub, fmul, fdiv
    .long 0x1E61C000, 0x1F400000, 0x1F408000            // fsqrt, fmadd, fmsub
    .long 0x1E614000, 0x1E60C000                        // fneg, fabs
    .long 0x9E620000, 0x9E780000                        // scvtf, fcvtzs
    .long 0x91000000, 0xD1000000                        // add, sub immediate
    .long 0x92000000, 0xB2000000, 0xD2000000            // and, orr, eor immediate
    .long 0xAA2003E0, 0x9B000000, 0x9B008000            // mvn, madd, msub
    .long 0x9B407C00                                    // smulh
    .long 0, 0                                          // reload, spill

// x21 = node -> w0 = registers of operands A, B, C in place, w1 = its own
.Lia_regs:
    ldrh w9, [x21, #N_A]
    ldrh w10, [x21, #N_B]
    ldrh w11, [x21, #N_C]
    IR_NODE x9, x9
    IR_NODE x10, x10
    IR_NODE x11, x11
    ldrb w9, [x9, #N_REG]
    ldrb w10, [x10, #N_REG]
    ldrb w11, [x11, #N_REG]
    lsl w0, w9, #5
    orr w0, w0, w10, lsl #16
    orr w0, w0, w11, lsl #10
    ldrb w1, [x21, #N_REG]
    ret

// Remember that the word about to be written branches to block w1 (or FIX_*)
.Lia_fix:
    ldr x9, [x28, #IR_ORIGINAL]
    cbz x9, 1f
    add x10, x28, #IR_LOOPS
    add x10, x10, x9, lsl #5
    ldrh w11, [x10, #L_HEAD]
    ldrh w10, [x10, #L_LAST]
    cmp w1, w11
    ccmp w1, w10, #2, hs
    b.hi 1f
    orr w1, w1, #FIX_SLOW
1:
    ldr x9, [x28, #IR_NFIX]
    cmp x9, #IR_MAX_FIX
    b.hs .Lir_bail
    add x10, x9, #1
    str x10, [x28, #IR_NFIX]
    add x10, x28, #IR_FIX
    add x10, x10, x9, lsl #3
    add x11, x28, #IR_OUT
    sub x11, x26, x11
    stp w11, w1, [x10]
    ret

// Code kept out of line, 16 bytes: branch site, return offset or predecessor
// block, kind or edge selector, register
// w1..w3 = second to fourth word; the site is the word about to be written
.Lia_stub:
    ldr x9, [x28, #IR_NSTUBS]
    cmp x9, #IR_MAX_STUBS
    b.hs .Lir_bail
    add x10, x9, #1
    str x10, [x28, #IR_NSTUBS]
    add x10, x28, #IR_STUBS
    add x10, x10, x9, lsl #4
    add x11, x28, #IR_OUT
    sub x11, x26, x11
    stp w11, w1, [x10]
    stp w2, w3, [x10, #8]
    ret

// Point the branch at byte offset w0 to byte offset w1
.Lia_patch:
    add x9, x28, #IR_OUT
    ldr w10, [x9, w0, uxtw]
    sub w11, w1, w0
    asr w11, w11, #2
    ubfx w12, w10, #26, #5
    cmp w12, #5
    b.eq 2f                     // b
    ubfx w12, w10, #25, #6
    cmp w12, #0x1B
    b.eq 1f                     // tbz, tbnz
    bfi w10, w11, #5, #19
    str w10, [x9, w0, uxtw]
    ret
1:
    sbfx w12, w11, #0, #14
    cmp w12, w11
    b.ne .Lir_bail
    bfi w10, w11, #5, #14
    str w10, [x9, w0, uxtw]
    ret
2:
    bfi w10, w11, #0, #26
    str w10, [x9, w0, uxtw]
    ret

// Integer constant x1 -> register w0
.Lia_const:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov x21, x1
    // Number of halfwords that are not all zeros / all ones
    mov w2, #0
    mov w3, #0
    mov w4, #4
1:
    and w5, w1, #0xFFFF
    cmp w5, #0
    cinc w2, w2, ne
    mov w6, #0xFFFF
    cmp w5, w6
    cinc w3, w3, ne
    lsr x1, x1, #16
    subs w4, w4, #1
    b.ne 1b
    cmp w2, w3
    csel w9, w2, w3, ls
    cmp w9, #2
    b.lo 2f
    mov x0, x21
    bl .Lir_logical_imm
    cbz w1, 2f
    mov w9, #0xB2000000         // orr xd, xzr, #imm
    orr w9, w9, #0x3E0
    orr w0, w0, w9
    orr w0, w0, w20
    OUT
    b 9f
2:
    cmp w2, w3                  // .Lir_logical_imm keeps w2, w3
    csetm x4, hi                // x4 = -1: start from all ones with movn
    eor x5, x21, x4
    mov w6, #0                  // halfword
    mov w7, #0                  // first word written
3:
    and w8, w5, #0xFFFF
    cbz w8, 5f
    cbnz w7, 4f
    mov w0, #0xD2800000         // movz
    cmp x4, #0
    mov w9, #0x92800000         // movn
    csel w0, w0, w9, eq
    mov w7, #1
    b 45f
4:
    mov w0, #0xF2800000         // movk takes the value itself
    eor w8, w8, w4
    and w8, w8, #0xFFFF
45:
    orr w0, w0, w8, lsl #5
    orr w0, w0, w6, lsl #21
    orr w0, w0, w20
    OUT
5:
    lsr x5, x5, #16
    add w6, w6, #1
    cmp w6, #4
    b.lo 3b
    cbnz w7, 9f
    mov w0, #0xD2800000         // 0 or -1
    cmp x4, #0
    mov w9, #0x92800000
    csel w0, w0, w9, eq
    orr w0, w0, w20
    OUT
9:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Double with bits x1 -> register w0
.Lia_fconst:
    cbz x1, 1f
    lsl x9, x1, #16
    cbnz x9, 2f
    ubfx x9, x1, #54, #9        // the eight-bit immediates of fmov
    cmp w9, #0x100
    mov w10, #0xFF
    ccmp w9, w10, #4, ne
    b.ne 2f
    ubfx x10, x1, #48, #6
    ubfx x11, x1, #54, #1
    orr w10, w10, w11, lsl #6
    lsr x11, x1, #63
    orr w10, w10, w11, lsl #7
    mov w9, #0x1E600000
    orr w9, w9, #0x1000
    orr w9, w9, w10, lsl #13
    orr w0, w0, w9
    OUT
    ret
1:
    mov w9, #0x2F000000
    movk w9, #0xE400            // movi dd, #0
    orr w0, w0, w9
    OUT
    ret
2:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov w0, #16
    bl .Lia_const
    ldr x9, [sp, #16]
    mov w0, #0x9E670000
    orr w0, w0, #(16 << 5)      // fmov dd, x16
    orr w0, w0, w9
    OUT
    ldp x29, x30, [sp], #32
    ret

// Queue a move into register w0 (+ 32 for a float one, or MOVE_SLOT + stack
// slot) from value w1. What was spilled is read from memory directly.
.Lia_move:
    IR_NODE x9, x1
    ldrb w10, [x9, #N_OP]
    ldrb w11, [x9, #N_REG]
    ldrb w12, [x9, #N_TY]
    ldr x13, [x9, #N_IMM]
    add w11, w11, w12, lsl #5
    cmp w10, #IR_FCONST
    mov w12, #MOVE_CONST
    csel w11, w12, w11, ls
    ldrb w12, [x9, #N_REG]
    cmp w12, #REG_NONE
    b.ne 2f
    cmp w10, #IR_LIVEIN
    b.eq 3f
    cmp w10, #IR_RELOAD
    b.ne 2f
    add w11, w13, #MOVE_SLOT
    b 2f
3:
    mov w11, #MOVE_FRAME
2:
    cmp w11, w0
    b.eq 1f
    ldr x10, [x28, #IR_NMOVES]
    add x12, x10, #1
    str x12, [x28, #IR_NMOVES]
    add x12, x28, #IR_MOVES
    add x12, x12, x10, lsl #4
    stp w0, w11, [x12]
    str x13, [x12, #8]
1:
    ret

// Queue the moves of an edge: w0 = block, w1 = 0 for B_T, 4 for B_F
// -> w0 = their number
.Lia_edge_moves:
    IR_ENTER
    str xzr, [x28, #IR_NMOVES]
    IR_BLOCK x9, x0
    add x9, x9, w1, uxtw
    ldrh w10, [x9, #B_T]
    ldrh w21, [x9, #B_TI]
    IR_BLOCK x10, x10
    ldrh w20, [x10, #B_PHIS]
1:
    cbz w20, 2f
    IR_NODE x22, x20
    ldrh w20, [x22, #N_NEXT]
    ldrh w9, [x22, #N_USES]
    cbz w9, 1b
    ldr x9, [x22, #N_IMM]
    add x9, x9, x21
    add x10, x28, #IR_PHIOPS
    ldrh w1, [x10, x9, lsl #1]
    ldrb w0, [x22, #N_REG]
    ldrb w9, [x22, #N_TY]
    add w0, w0, w9, lsl #5
    ldrb w9, [x22, #N_FLAGS]
    tbz w9, #5, 15f             // NF_SPILLED: it lives in its slot
    ldrb w0, [x22, #N_PREF]
    add w0, w0, #MOVE_SLOT
15:
    bl .Lia_move
    b 1b
2:
    ldr x0, [x28, #IR_NMOVES]
    IR_LEAVE

// Write the queued moves as if they happened at once
.Lia_resolve_moves:
    IR_ENTER
    ldr x20, [x28, #IR_NMOVES]
    add x21, x28, #IR_MOVES
1:
    // A place nobody still reads can be written
    mov w22, #0
    mov w25, #-1                // some blocked move
2:
    cmp w22, w20
    b.hs 5f
    add x9, x21, x22, lsl #4
    ldp w23, w24, [x9]
    cmp w24, #MOVE_CONST
    b.hs 4f                     // reads no place: last
    mov w10, #0
3:
    cmp w10, w20
    b.hs 6f
    add x11, x21, x10, lsl #4
    ldr w11, [x11, #4]
    add w10, w10, #1
    cmp w11, w23
    b.ne 3b
    mov w25, w23
4:
    add w22, w22, #1
    b 2b
6:
    mov w0, w23
    mov w1, w24
    bl .Lia_mov
    sub w20, w20, #1            // the last record takes its place
    add x9, x21, x22, lsl #4
    add x10, x21, x20, lsl #4
    ldp x11, x12, [x10]
    stp x11, x12, [x9]
    b 1b
5:
    cmn w25, #1
    b.eq 8f
    // Only cycles are left: free one place through the scratch register
    and w24, w25, #(MOVE_SLOT | 32)
    mov w9, #16
    mov w10, #(31 + 32)
    cmp w24, #32
    csel w24, w10, w9, eq
    mov w0, w24
    mov w1, w25
    bl .Lia_mov
    mov w10, #0
7:
    cmp w10, w20
    b.hs 1b
    add x11, x21, x10, lsl #4
    ldr w12, [x11, #4]
    cmp w12, w25
    csel w12, w24, w12, eq
    str w12, [x11, #4]
    add w10, w10, #1
    b 7b
8:
    // Constants and locals of the frame
    cbz w20, 9f
    sub w20, w20, #1
    add x9, x21, x20, lsl #4
    ldp w23, w24, [x9]
    ldr x1, [x9, #8]
    mov w22, w23
    tbz w23, #6, 81f
    mov w22, #16                // to a stack slot: through the scratch register
81:
    mov w0, w22
    cmp w24, #MOVE_FRAME
    b.eq 83f
    tbnz w22, #5, 82f
    bl .Lia_const
    b 84f
82:
    and w0, w0, #31
    bl .Lia_fconst
    b 8b
83:
    mov w0, w1
    orr w1, w22, #SLOT_LOAD     // only integers are spilled
    bl .Lia_slot
84:
    tbz w23, #6, 8b
    mov w0, w23
    mov w1, #16
    bl .Lia_mov
    b 8b
9:
    IR_LEAVE

// Place w1 -> place w0: a register, + 32 for a float one, or MOVE_SLOT + a
// stack slot. x17 carries a value from slot to slot.
.Lia_mov:
    orr w9, w0, w1
    tbz w9, #6, 3f
    mov w10, w0
    mov w11, w1
    mov w12, #17                // the register of this load or store
    tbz w11, #6, 1f
    tst w10, #MOVE_SLOT
    csel w12, w10, w12, eq
    mov w0, #0xF9400000         // ldr xt, [sp, #(8 * slot)]
    orr w0, w0, #0x3E0
    ldr w9, [x28, #IR_PUSHED]
    sub w11, w11, #MOVE_SLOT
    add w9, w9, w11
    orr w0, w0, w9, lsl #10
    orr w0, w0, w12
    OUT
    tbz w10, #6, 2f
    mov w11, w12
1:
    mov w0, #0xF9000000         // str xt, [sp, #(8 * slot)]
    orr w0, w0, #0x3E0
    ldr w9, [x28, #IR_PUSHED]
    sub w10, w10, #MOVE_SLOT
    add w9, w9, w10
    orr w0, w0, w9, lsl #10
    orr w0, w0, w11
    OUT
2:
    ret
3:
    tbnz w0, #5, 1f
    lsl w9, w1, #16
    orr w9, w9, w0
    mov w0, #0xAA000000
    orr w0, w0, #0x3E0
    orr w0, w0, w9
    OUT
    ret
1:
    and w0, w0, #31
    and w1, w1, #31
    orr w0, w0, w1, lsl #5
    mov w9, #0x1E600000
    orr w9, w9, #0x4000
    orr w0, w0, w9
    OUT
    ret

// Stack slots of the nest: x0 = sub or add sp, sp, #0 -> that word with their
// size, sp stays aligned
.Lia_slots:
    ldr x9, [x28, #IR_SPILL_SLOTS]
    cbz x9, 1f
    add x9, x9, #1
    and x9, x9, #~1
    orr w0, w0, w9, lsl #13     // 8 bytes each, imm12 starts at bit 10
    OUT
1:
    ret

// Give back the slots, and x21..x26 where the nest borrowed them (IR_SAVED)
.Lia_unsave:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    WORD w0, 0x910003FF         // add sp, sp, #0
    bl .Lia_slots
    ldp x29, x30, [sp], #16
    ldr x9, [x28, #IR_SAVED]
    cbz x9, 1f
    WORD w0, 0xA8C16BF9         // ldp x25, x26, [sp], #16
    OUT
    WORD w0, 0xA8C163F7         // ldp x23, x24, [sp], #16
    OUT
    WORD w0, 0xA8C15BF5         // ldp x21, x22, [sp], #16
    OUT
1:
    ret

// Call the routine of the runtime at x0, the way the first pass does: by
// its address, or ahead of time as a word that .Lir_commit hands to the
// table of names, which has room for it only once the nest is certain:
// w1 = 0 for .Lir_new, else 1 + the row of .Lleaves
.Lia_helper:
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #16
    bl .Lia_const
    WORD w0, 0xD63F0200         // blr x16
    OUT
    ldp x29, x30, [sp], #16
    ret
1:
    movz w0, #AOT_CALL, lsl #16
    orr w0, w0, w1
    OUT
    ret

// Does node x22 hold a value the call at position w24 would lose: live on
// both sides of it, in a register a callee is free to use? -> w0 = the
// register, + 32 for a float one, or -1. Leaf, uses x9..x12.
.Lia_kept:
    ldrb w9, [x22, #N_FLAGS]
    ldrb w0, [x22, #N_REG]
    ldrb w10, [x22, #N_TY]
    ldp w11, w12, [x22, #N_START]
    tbz w9, #0, 2f              // NF_LIVE
    cmp w11, w24
    ccmp w24, w12, #2, lo
    b.hi 2f
    cmp w10, #IR_T_FP
    b.eq 1f
    b.hi 2f
    cmp w0, #18                 // x21..x26 come back, zero and no register need nothing
    b.hs 2f
    ret
1:
    cmp w0, #31
    b.hi 2f
    add w0, w0, #32
    ret
2:
    mov w0, #-1
    ret

// The call x21. What must outlast it waits on the stack, 16 bytes each to
// keep sp aligned. The arguments go to x0..x7 as if at once, a float as its
// bits; the result comes back in x0, a float one in d0 as well.
.Lia_call:
    IR_ENTER
    ldr w24, [x21, #N_START]
    mov w25, #0xF81F0000
    movk w25, #0x0FE0           // str xt, [sp, #-16]!
    mov w20, #1
1:
    ldr x9, [x28, #IR_NNODES]
    cmp x20, x9
    b.hs 2f
    IR_NODE x22, x20
    add w20, w20, #1
    bl .Lia_kept
    tbnz w0, #31, 1b
    and w9, w0, #31
    lsr w10, w0, #5
    orr w0, w25, w9
    orr w0, w0, w10, lsl #26    // dt
    OUT
    ldr x9, [x28, #IR_PUSHED]
    add x9, x9, #2
    str x9, [x28, #IR_PUSHED]
    b 1b
2:
    str xzr, [x28, #IR_NMOVES]
    ldrb w23, [x21, #N_AUX]
    mov w20, #0
3:
    cmp w20, w23
    b.hs 5f
    bl .Lia_arg
    b.eq 4f                     // a float in a register: below
    mov w0, w20
    bl .Lia_move
4:
    add w20, w20, #1
    b 3b
5:
    bl .Lia_resolve_moves
    str xzr, [x28, #IR_PUSHED]
    mov w20, #0
6:
    cmp w20, w23
    b.hs 8f
    bl .Lia_arg
    ldrb w12, [x9, #N_REG]
    b.ne 7f
    movz w0, #0x9E66, lsl #16   // fmov xd, dn
    orr w0, w0, w12, lsl #5
    orr w0, w0, w20
    OUT
7:
    add w20, w20, #1
    b 6b
8:
    ldr x1, [x21, #N_IMM]
    tbz x1, #63, 81f
    mov w0, #0xD2800000         // mov x0, #fields
    orr w0, w0, w1, lsl #5
    OUT
    adrp x0, _rush_jit_struct_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_struct_alloc@GOTPAGEOFF]
    mov w1, #0
    bl .Lia_helper
    b 82f
81:
    tbz x1, #62, 83f            // IR_CALL_LEAF
    adrp x0, .Lleaves@PAGE
    add x0, x0, .Lleaves@PAGEOFF
    lsl w9, w1, #LEAF_SIZE_LOG2
    ldr x0, [x0, w9, uxtw]
    add w1, w1, #1
    bl .Lia_helper
    b 82f
83:
    orr w1, w1, #FIX_CALL
    bl .Lia_fix
    movz w0, #0x9400, lsl #16   // bl
    OUT
82:
    ldrb w9, [x21, #N_REG]
    ldrb w10, [x21, #N_TY]
    cmp w9, #31
    b.hs 9f                     // nobody reads the result
    cbz w9, 9f                  // wanted where it is
    add w0, w9, w10, lsl #5
    lsl w1, w10, #5
    bl .Lia_mov
9:
    mov w25, #0xF8410000
    movk w25, #0x07E0           // ldr xt, [sp], #16
    ldr x20, [x28, #IR_NNODES]
10:
    sub w20, w20, #1
    cbz w20, 11f
    IR_NODE x22, x20
    bl .Lia_kept
    tbnz w0, #31, 10b
    and w9, w0, #31
    lsr w10, w0, #5
    orr w0, w25, w9
    orr w0, w0, w10, lsl #26
    OUT
    b 10b
11:
    IR_LEAVE

// Argument w20 of the call x21 -> w1 = its node, x9 its address, eq when it
// is a float in a register. Leaf.
.Lia_arg:
    add x9, x21, #N_A
    add x10, x21, #(N_E - 8)    // index 4 starts the second word
    cmp w20, #4
    csel x9, x9, x10, lo
    ldrh w1, [x9, x20, lsl #1]
    IR_NODE x9, x1
    ldrb w10, [x9, #N_OP]
    ldrb w11, [x9, #N_TY]
    cmp w10, #IR_FCONST
    ccmp w11, #IR_T_FP, #0, hi
    ret

// Access the frame slot w0: w1 = register | SLOT_LOAD | SLOT_FP
.Lia_slot:
    add w9, w0, #1
    lsl w9, w9, #3              // offset below x29
    cmp w9, #256
    b.hi 1f
    neg w9, w9
    and w9, w9, #0x1FF
    mov w0, #0xF8000000
    movk w0, #0x03A0
    orr w0, w0, w1
    orr w0, w0, w9, lsl #12
    OUT
    ret
1:
    mov w0, #0xD1000000
    movk w0, #0x03B1            // sub x17, x29, #offset
    orr w0, w0, w9, lsl #10
    OUT
    mov w0, #0xF9000000
    movk w0, #0x0220            // [x17]
    orr w0, w0, w1
    OUT
    ret

// Compare node x22 with condition w23 and leave the branch word in w0: the
// caller records where it goes and writes it
.Lia_test:
    ldr w10, [x22, #N_IMM]
    ldrh w11, [x22, #N_A]
    ldrh w12, [x22, #N_B]
    IR_NODE x11, x11
    IR_NODE x12, x12
    ldrb w11, [x11, #N_REG]
    ldrb w12, [x12, #N_REG]
    cmp w23, #CC_NE
    b.hi 2f
    mov w13, #0xF1000000        // cmp x, #0
    orr w13, w13, #0x1F
    cmp w10, w13
    b.ne 1f
    mov w0, #0xB4000000         // cbz, cbnz
    orr w0, w0, w23, lsl #24
    orr w0, w0, w11
    ret
1:
    and w13, w10, #0xFFC0FFFF
    mov w14, #0xF2400000        // tst x, #(1 << n)
    orr w14, w14, #0x1F
    cmp w13, w14
    b.ne 2f
    ubfx w13, w10, #16, #6
    neg w13, w13
    and w13, w13, #63
    mov w0, #0x36000000         // tbz, tbnz
    orr w0, w0, w23, lsl #24
    and w14, w13, #31
    orr w0, w0, w14, lsl #19
    lsr w14, w13, #5
    orr w0, w0, w14, lsl #31
    orr w0, w0, w11
    ret
2:
    orr w0, w10, w11, lsl #5
    orr w0, w0, w12, lsl #16
    OUT
    mov w0, #0x54000000
    orr w0, w0, w23
    ret

// Where a branch to block w0 really ends up: empty blocks are skipped
.Lia_target:
    IR_ENTER
    mov w20, w0
    mov w23, #8
1:
    IR_BLOCK x21, x20
    ldrb w9, [x21, #B_TERM]
    ldrh w10, [x21, #B_HEAD]
    ldrh w11, [x21, #B_GUARD]
    cmp w9, #BT_JMP
    ccmp w10, #0, #0, eq
    ccmp w11, #0, #0, eq
    b.ne 2f
    mov w0, w20
    mov w1, #0
    bl .Lia_edge_moves
    cbnz w0, 2f
    ldrh w20, [x21, #B_T]
    subs w23, w23, #1
    b.ne 1b
2:
    mov w0, w20
    IR_LEAVE

// Go on with block w0; w24 = the block that follows in memory
.Lia_goto:
    cmp w0, w24
    b.eq 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lia_target
    mov w1, w0
    bl .Lia_fix
    mov w0, #0x14000000
    OUT
    ldp x29, x30, [sp], #16
1:
    ret

// Take edge w1 (0 or 4) of block w0
.Lia_take_edge:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    IR_BLOCK x9, x0
    add x9, x9, w1, uxtw
    ldrh w9, [x9, #B_T]
    str x9, [sp, #16]
    bl .Lia_edge_moves
    bl .Lia_resolve_moves
    ldr x0, [sp, #16]
    bl .Lia_goto
    ldp x29, x30, [sp], #32
    ret

// Code of every block, the original versions of fast loops, the stubs, then
// the distances between them
.Lir_emit:
    IR_ENTER
    add x26, x28, #IR_OUT
    str xzr, [x28, #IR_NFIX]
    str xzr, [x28, #IR_NSTUBS]
    str xzr, [x28, #IR_TRAP]
    str xzr, [x28, #IR_ORIGINAL]
    ldr x9, [x28, #IR_NBLOCKS]
    str x9, [x28, #IR_STOP]
    ldr x9, [x28, #IR_SAVED]
    cbz x9, 1f
    WORD w0, 0xA9BF5BF5         // stp x21, x22, [sp, #-16]!
    OUT
    WORD w0, 0xA9BF63F7         // stp x23, x24, [sp, #-16]!
    OUT
    WORD w0, 0xA9BF6BF9         // stp x25, x26, [sp, #-16]!
    OUT
1:
    WORD w0, 0xD10003FF         // sub sp, sp, #0
    bl .Lia_slots
    mov w20, #1
.Lie_block:
    ldr x9, [x28, #IR_STOP]
    cmp x20, x9
    b.hs .Lie_pass
    bl .Lie_room
    IR_BLOCK x25, x20
    ldrb w9, [x25, #B_DEAD]
    cbnz w9, .Lie_next
    add x9, x28, #IR_OUT
    sub x9, x26, x9
    ldr x10, [x28, #IR_ORIGINAL]
    cmp x10, #0
    add x11, x25, #B_WORD
    add x12, x25, #B_SLOW
    csel x11, x11, x12, eq
    str w9, [x11]
    ldrh w23, [x25, #B_HEAD]
1:
    cbz w23, 2f
    IR_NODE x21, x23
    ldrh w23, [x21, #N_NEXT]
    bl .Lie_node
    bl .Lie_room
    b 1b
2:
    // The next block with code
    mov w24, w20
3:
    add w24, w24, #1
    ldr x9, [x28, #IR_STOP]
    cmp x24, x9
    b.hs 4f
    IR_BLOCK x9, x24
    ldrb w9, [x9, #B_DEAD]
    cbnz w9, 3b
    b 5f
4:
    mov w24, #0
5:
    ldrb w9, [x25, #B_TERM]
    cmp w9, #BT_BR
    b.eq .Lie_branch
    cmp w9, #BT_RET
    b.eq .Lie_return
    cmp w9, #BT_END
    b.eq .Lie_end
    cmp w9, #BT_JMP
    b.ne .Lir_bail
    mov w0, w20
    mov w1, #0
    bl .Lia_take_edge
    ldrh w0, [x25, #B_GUARD]
    cbz w0, .Lie_next
    bl .Liv_guard
.Lie_next:
    add w20, w20, #1
    b .Lie_block

// Next loop that still lacks its original version
.Lie_pass:
    ldr x9, [x28, #IR_ORIGINAL]
1:
    add x9, x9, #1
    ldr x10, [x28, #IR_NLOOPS]
    cmp x9, x10
    b.hs .Lie_stubs
    add x10, x28, #IR_LOOPS
    add x10, x10, x9, lsl #5
    ldrh w11, [x10, #L_FAST]
    cbz w11, 1b
    str x9, [x28, #IR_ORIGINAL]
    ldrh w20, [x10, #L_HEAD]
    ldrh w11, [x10, #L_LAST]
    add w11, w11, #1
    str x11, [x28, #IR_STOP]
    b .Lie_block

// One side continues in line, the conditional branch takes the other one.
// Moves of a side that repeats the loop stay in line too: out of line they
// would cost a second taken branch per iteration.
.Lie_branch:
    ldrh w22, [x25, #B_COND]
    IR_NODE x22, x22
    ldrb w23, [x22, #N_AUX]
    ldrh w9, [x25, #B_T]
    mov w21, #0                 // edge the branch takes
    cmp w9, w24
    b.eq 1f
    cmp w9, w20
    b.hi 2f
    mov w0, w20
    mov w1, #0
    bl .Lia_edge_moves
    cbz w0, 2f
1:
    mov w21, #(B_F - B_T)
    eor w23, w23, #1
2:
    bl .Lia_test
    mov w23, w0
    mov w0, w20
    mov w1, w21
    bl .Lia_edge_moves
    cbz w0, 3f
    mov w1, w20
    mov w2, #STUB_EDGE
    ldr x9, [x28, #IR_ORIGINAL]
    orr w3, w21, w9, lsl #8
    bl .Lia_stub
    b 4f
3:
    add x9, x25, x21
    ldrh w0, [x9, #B_T]
    bl .Lia_target
    mov w1, w0
    bl .Lia_fix
4:
    mov w0, w23
    OUT
    mov w0, w20
    eor w1, w21, #(B_F - B_T)
    bl .Lia_take_edge
    b .Lie_next

.Lie_return:
    str xzr, [x28, #IR_NMOVES]
    ldrh w1, [x25, #B_COND]
    IR_NODE x9, x1
    ldrb w0, [x9, #N_TY]
    lsl w0, w0, #5              // x0 or d0
    bl .Lia_move
    bl .Lia_resolve_moves
    bl .Lia_unsave              // what the return jumps to need not be an epilogue
    mov w1, #FIX_RET
    bl .Lia_fix
    mov w0, #0x14000000
    OUT
    b .Lie_next

// Leave the nest: frame slots first, then the registers of the other locals
.Lie_end:
    ldr x21, [x28, #IR_LIVEOUT]
    str xzr, [x28, #IR_NMOVES]
    mov w22, #0
1:
    cbz x21, 7f
    tbz x21, #0, 6f
    add x9, x28, #IR_CUR
    ldrh w23, [x9, x22, lsl #1]
    cbz w23, 6f                 // only unreachable code wrote it
    mov w0, w22
    bl .Lir_home
    cbz w0, 2f
    mov w1, w23
    bl .Lia_move
    b 6f
2:
    IR_NODE x9, x23
    ldrb w10, [x9, #N_OP]
    ldrb w1, [x9, #N_REG]
    ldrb w11, [x9, #N_TY]
    ldr x12, [x9, #N_IMM]
    cmp w10, #IR_LIVEIN
    ccmp x12, x22, #0, eq
    b.eq 6f                     // still there
    orr w1, w1, w11, lsl #26    // SLOT_FP
    cmp w10, #IR_RELOAD
    b.ne 25f
    ldrb w11, [x9, #N_REG]
    cmp w11, #REG_NONE
    b.eq 3f                     // read where it is
25:
    cmp w10, #IR_FCONST
    b.hi 4f
    mov w1, #31
    cbz x12, 4f
    mov w0, #16
    mov x1, x12
    bl .Lia_const
    mov w1, #16
    b 4f
3:
    mov w0, #16
    add w1, w12, #MOVE_SLOT
    bl .Lia_mov
    mov w1, #16
4:
    mov w0, w22
    bl .Lia_slot
6:
    lsr x21, x21, #1
    add w22, w22, #1
    b 1b
7:
    bl .Lia_resolve_moves
    bl .Lia_unsave
    ldr x9, [x28, #IR_NSTUBS]   // does anything follow the last block?
    ldp x10, x11, [x28, #IR_TRAP]
    orr x9, x9, x10
    orr x9, x9, x11
    cbnz x9, 8f
    cbz w24, .Lie_next
8:
    mov w1, #FIX_END
    bl .Lia_fix
    mov w0, #0x14000000
    OUT
    b .Lie_next

.Lie_stubs:
    mov w20, #0
1:
    str xzr, [x28, #IR_ORIGINAL]
    ldr x9, [x28, #IR_NSTUBS]
    cmp x20, x9
    b.hs 4f
    bl .Lie_room
    add x21, x28, #IR_STUBS
    add x21, x21, x20, lsl #4
    add w20, w20, #1
    add x9, x28, #IR_OUT
    sub x1, x26, x9
    ldr w0, [x21]
    bl .Lia_patch
    ldp w23, w22, [x21, #4]
    ldr w25, [x21, #12]
    cmp w22, #STUB_EDGE
    b.eq 3f
    mov w9, #0xD2800000         // mov xd, #0
    mov w10, #0x2F000000
    movk w10, #0xE400           // movi dd, #0
    cmp w22, #STUB_ZERO_INT
    csel w0, w9, w10, eq
    cmp w22, #STUB_FILL_INT
    b.lo 2f
    WORD w9, 0xF85F8000         // ldur xd, [xn, #-8]
    orr w10, w9, #0x04000000    // ldur dd, [xn, #-8]
    csel w0, w9, w10, eq
2:
    orr w0, w0, w25
    OUT
    add x9, x28, #IR_OUT
    sub x9, x26, x9
    sub w9, w23, w9
    asr w9, w9, #2
    mov w0, #0x14000000
    bfi w0, w9, #0, #26
    OUT
    b 1b
3:
    mov w24, #0
    lsr w9, w25, #8
    str x9, [x28, #IR_ORIGINAL]
    mov w0, w23
    and w1, w25, #0xFF
    bl .Lia_take_edge
    b 1b
4:
    // Branches between blocks
    mov w20, #0
5:
    ldr x9, [x28, #IR_NFIX]
    cmp x20, x9
    b.hs 6f
    add x9, x28, #IR_FIX
    ldr x10, [x9, x20, lsl #3]
    add w20, w20, #1
    mov w0, w10
    lsr x10, x10, #32
    tbnz w10, #15, 5b
    tbnz w10, #16, 5b
    tst w10, #FIX_SLOW
    and x10, x10, #(FIX_SLOW - 1)
    IR_BLOCK x9, x10
    ldp w1, w10, [x9, #B_WORD]
    csel w1, w1, w10, eq
    bl .Lia_patch
    b 5b
6:
    IR_LEAVE

// The longest sequence between two calls is an edge: 66 constants of 5 words
.Lie_room:
    add x9, x28, #(IR_BYTES - 0x1000)
    cmp x26, x9
    b.hs .Lir_bail
    ret

// Node x21
.Lie_node:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x22, x23, [sp, #16]
    bl .Lia_regs                // w0 = operand fields, w1 = result
    ldrb w9, [x21, #N_OP]
    adr x10, .Lia_words
    ldr w11, [x10, w9, uxtw #2]
    cbz w11, 1f
    ldr w10, [x21, #N_IMM]
    orr w0, w0, w11
    orr w0, w0, w10
    orr w0, w0, w1
    OUT
    b .Lie_done
1:
    mov w22, w1
    ldr x1, [x21, #N_IMM]
    cmp w9, #IR_LIVEIN
    b.eq .Lie_livein
    b.hi 2f
    cmp w22, #31
    b.eq .Lie_done              // zero needs no code
    mov w0, w22
    cmp w9, #IR_CONST
    b.ne 11f
    bl .Lia_const
    b .Lie_done
11:
    bl .Lia_fconst
    b .Lie_done
2:
    ldrb w23, [x21, #N_AUX]
    cmp w9, #IR_LOAD
    b.eq .Lie_load
    cmp w9, #IR_STORE
    b.eq .Lie_store
    cmp w9, #IR_FIELD
    b.eq .Lie_field
    cmp w9, #IR_PUT
    b.eq .Lie_put
    cmp w9, #IR_NULLCHK
    b.eq .Lie_null
    cmp w9, #IR_SELECT
    b.eq .Lie_select
    cmp w9, #IR_HDR
    b.eq .Lie_header
    cmp w9, #IR_DIVCHK
    b.eq .Lie_divisor
    cmp w9, #IR_CALL
    b.eq .Lie_call
    cmp w9, #IR_RELOAD
    b.hs .Lie_spill
    cmp w9, #IR_DIVP2
    b.eq .Lie_div_pow2
    cmp w9, #IR_MODP2
    b.eq .Lie_rem_pow2
    cmp w9, #IR_IABS
    b.eq .Lie_abs
    cmp w9, #IR_ICMP
    ccmp w9, #IR_FCMP, #4, ne
    b.ne .Lir_bail
    // Truth value of a compare: cset
    ldr w10, [x21, #N_IMM]
    orr w0, w0, w10
    OUT
    mov w0, #0x9A9F0000
    movk w0, #0x07E0
    eor w23, w23, #1
    orr w0, w0, w23, lsl #12
    orr w0, w0, w22
    OUT
.Lie_done:
    ldp x22, x23, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lie_call:
    bl .Lia_call
    b .Lie_done

// Stack slot N_IMM: read into the result, or write operand A
.Lie_spill:
    ubfx w10, w0, #5, #5
    csel w10, w22, w10, eq      // flags of the compare with IR_RELOAD
    mov w0, #0xF9400000         // ldr xt, [sp, #(8 * slot)]
    mov w9, #0xF9000000         // str
    csel w0, w0, w9, eq
    orr w0, w0, #0x3E0
    orr w0, w0, w1, lsl #10
    orr w0, w0, w10
    OUT
    b .Lie_done

.Lie_livein:
    mov w0, w1
    mov w23, w1
    bl .Lir_home
    cbnz w0, .Lie_done          // its register is the value
    ldrb w9, [x21, #N_TY]
    orr w1, w22, w9, lsl #26
    orr w1, w1, #SLOT_LOAD
    mov w0, w23
    bl .Lia_slot
    b .Lie_done

// A read that moved in front of its null check gives zero for null: nobody
// looks at it then. A buffer that was never made counts as empty.
.Lie_header:
    lsr w23, w23, #3
    ubfx w10, w0, #5, #5        // pointer
    mov w11, #0
    b 1f
.Lie_field:
    ubfx w10, w0, #5, #5
    cmp w10, #31                // register 31 would be sp
    b.eq .Lir_bail
    ldrb w11, [x21, #N_TY]
    ldrb w12, [x21, #N_FLAGS]
    tbnz w12, #2, 4f            // NF_DIRECT
1:
    cbnz w11, 2f
    cmp w10, w22
    b.eq 3f                     // null itself is the zero
    mov w0, #0xD2800000         // mov xd, #0
    orr w0, w0, w22
    OUT
    b 3f
2:
    mov w0, #0x2F000000
    movk w0, #0xE400            // movi dd, #0
    orr w0, w0, w22
    OUT
3:
    mov w0, #0xB4000000
    orr w0, w0, #0x40           // cbz pointer, .+8
    orr w0, w0, w10
    OUT
4:
    mov w0, #0xF9400000         // ldr xd or dd, [pointer, #(8 * number)]
    orr w0, w0, w11, lsl #26
    orr w0, w0, w23, lsl #10
    orr w0, w0, w10, lsl #5
    orr w0, w0, w22
    OUT
    b .Lie_done

// Faults on null exactly like the access it stands for
.Lie_null:
    ubfx w10, w0, #5, #5
    cmp w10, #31
    b.eq .Lir_bail
    mov w0, #0xF9400000
    orr w0, w0, #31             // ldr xzr, [pointer]
    orr w0, w0, w10, lsl #5
    OUT
    b .Lie_done

.Lie_put:
    ubfx w10, w0, #5, #5
    cmp w10, #31
    b.eq .Lir_bail
    ubfx w12, w0, #16, #5
    ldrh w9, [x21, #N_B]
    IR_NODE x9, x9
    ldrb w11, [x9, #N_TY]
    mov w0, #0xF9000000         // str xt or dt, [pointer, #(8 * number)]
    orr w0, w0, w11, lsl #26
    orr w0, w0, w23, lsl #10
    orr w0, w0, w10, lsl #5
    orr w0, w0, w12
    OUT
    b .Lie_done

.Lie_divisor:
    mov w1, #FIX_TRAP
    str x1, [x28, #IR_TRAP]
    ubfx w22, w0, #5, #5
    bl .Lia_fix
    mov w0, #0xB4000000
    orr w0, w0, w22
    OUT
    b .Lie_done

// Rounds toward zero: add divisor - 1 to a negative dividend first
.Lie_div_pow2:
    ubfx w10, w0, #5, #5
    cmp w23, #1
    b.eq 1f
    mov w0, #0x93400000
    movk w0, #0xFC10
    orr w0, w0, #(63 << 16)     // asr x16, x, #63
    orr w0, w0, w10, lsl #5
    OUT
    mov w9, #64
    sub w9, w9, w23
    mov w0, #0x8B500000
    orr w0, w0, #16             // add x16, x, x16, lsr #(64 - k)
    orr w0, w0, w9, lsl #10
    orr w0, w0, w10, lsl #5
    OUT
    b 2f
1:
    mov w0, #0x8B400000
    movk w0, #0xFC10            // add x16, x, x, lsr #63
    orr w0, w0, w10, lsl #5
    orr w0, w0, w10, lsl #16
    OUT
2:
    mov w0, #0x93400000
    movk w0, #0xFE00            // asr xd, x16, #k
    orr w0, w0, w23, lsl #16
    orr w0, w0, w22
    OUT
    b .Lie_done

// Low bits of the magnitude with the sign of the dividend
.Lie_rem_pow2:
    ubfx w10, w0, #5, #5
    mov w0, #0xEB000000
    movk w0, #0x03F0            // negs x16, x
    orr w0, w0, w10, lsl #16
    OUT
    sub w9, w23, #1
    lsl w9, w9, #10
    mov w0, #0x92400000
    movk w0, #0x0011            // and x17, x, #(2^k - 1)
    orr w0, w0, w9
    orr w0, w0, w10, lsl #5
    OUT
    mov w0, #0x92400000
    movk w0, #0x0210            // and x16, x16, #(2^k - 1)
    orr w0, w0, w9
    OUT
    mov w0, #0xDA900000
    movk w0, #0x4620            // csneg xd, x17, x16, mi
    orr w0, w0, w22
    OUT
    b .Lie_done

.Lie_abs:
    ubfx w10, w0, #5, #5
    mov w0, #0xF1000000
    orr w0, w0, #0x1F           // cmp x, #0
    orr w0, w0, w10, lsl #5
    OUT
    mov w0, #0xDA800000
    movk w0, #0x5400            // csneg xd, x, x, pl
    orr w0, w0, w10, lsl #5
    orr w0, w0, w10, lsl #16
    orr w0, w0, w22
    OUT
    b .Lie_done

// Compare, then csel, csinc or fcsel
.Lie_select:
    ldrh w9, [x21, #N_A]
    IR_NODE x9, x9
    ldrb w11, [x9, #N_AUX]
    ldr w12, [x9, #N_IMM]
    ldrh w13, [x9, #N_A]
    ldrh w14, [x9, #N_B]
    IR_NODE x13, x13
    IR_NODE x14, x14
    ldrb w13, [x13, #N_REG]
    ldrb w14, [x14, #N_REG]
    orr w0, w12, w13, lsl #5
    orr w0, w0, w14, lsl #16
    OUT
    ldrh w13, [x21, #N_B]
    ldrh w14, [x21, #N_C]
    IR_NODE x13, x13
    IR_NODE x14, x14
    ldrb w13, [x13, #N_REG]
    ldrb w14, [x14, #N_REG]
    lsr w9, w23, #1
    eor w11, w11, w9            // both sides were swapped
    and w9, w23, #1
    ldrb w10, [x21, #N_TY]
    mov w12, #0x9A800000
    orr w12, w12, w9, lsl #10
    mov w9, #0x1E600000
    orr w9, w9, #0xC00
    cmp w10, #IR_T_FP
    csel w0, w9, w12, eq
    orr w0, w0, w11, lsl #12
    orr w0, w0, w13, lsl #5
    orr w0, w0, w14, lsl #16
    orr w0, w0, w22
    OUT
    b .Lie_done

// Bounds check shared by both directions: index against length; the branch
// word stays in w0. x13 = data, w14 = index, in place for an access.
.Lie_bounds:
    ubfx w9, w0, #5, #5         // data
    ubfx w10, w0, #16, #5       // length
    ubfx w11, w0, #10, #5       // index
    lsl w13, w9, #5
    orr w13, w13, w11, lsl #16
    mov w0, #0xEB000000
    orr w0, w0, #0x1F
    orr w0, w0, w10, lsl #16
    orr w0, w0, w11, lsl #5
    OUT
    mov w0, #0x54000000
    orr w0, w0, #2              // b.hs
    ret
.p2align 2
.Lie_accesses:
    .long 0xF8207800, 0xFC207800, 0xBC207800, 0x38206800
    .long 0, 0xF8207800, 0xFC207800

// Z set when access x21 has to test its index
.Lie_checked:
    ldrb w9, [x21, #N_FLAGS]
    ldr x10, [x28, #IR_ORIGINAL]
    tst w9, #NF_INRANGE
    ccmp x10, #0, #0, ne
    cset w9, eq
    cmp w9, #0
    ret

.Lie_load:
    mov w11, w0
    bl .Lie_checked
    mov w0, w11
    b.eq 1f
    ubfx w13, w0, #5, #5
    ubfx w11, w0, #10, #5
    lsl w13, w13, #5
    orr w13, w13, w11, lsl #16
    b 2f
1:
    bl .Lie_bounds
    str w13, [sp, #-16]!
    str w0, [sp, #4]
    cmp w23, #EK_F32
    mov w1, #8
    mov w9, #12
    csel w1, w9, w1, eq         // bytes from the branch to the next node
    add x9, x28, #IR_OUT
    sub x9, x26, x9
    add w1, w1, w9
    ldrb w2, [x21, #N_TY]
    mov w3, w22
    cmp w23, #EK_REF
    b.lo 11f
    add w2, w2, #STUB_FILL_INT  // an array answers with its initial element
    ldr w9, [sp]
    and w9, w9, #0x3E0
    orr w3, w3, w9
11:
    bl .Lia_stub
    ldr w0, [sp, #4]
    OUT
    ldr w13, [sp], #16
2:
    adr x9, .Lie_accesses
    ldr w0, [x9, x23, lsl #2]
    orr w0, w0, #0x00400000
    orr w0, w0, w13
    orr w0, w0, w22
    OUT
    cmp w23, #EK_F32
    b.ne .Lie_done
    mov w0, #0x1E220000
    movk w0, #0xC000            // fcvt dd, sd
    orr w0, w0, w22, lsl #5
    orr w0, w0, w22
    OUT
    b .Lie_done

.Lie_store:
    ldrh w9, [x21, #N_D]
    IR_NODE x9, x9
    ldrb w22, [x9, #N_REG]
    cmp w23, #EK_F32
    b.ne 1f
    mov w9, w0
    mov w0, #0x1E620000
    movk w0, #0x401F            // fcvt s31, dn
    orr w0, w0, w22, lsl #5
    OUT
    mov w0, w9
    mov w22, #31
1:
    mov w11, w0
    bl .Lie_checked
    mov w0, w11
    b.eq 2f
    ubfx w13, w0, #5, #5
    ubfx w11, w0, #10, #5
    lsl w13, w13, #5
    orr w13, w13, w11, lsl #16
    b 3f
2:
    bl .Lie_bounds
    orr w0, w0, #0x40           // over the store
    OUT
3:
    adr x9, .Lie_accesses
    ldr w0, [x9, x23, lsl #2]
    orr w0, w0, w13
    orr w0, w0, w22
    OUT
    b .Lie_done
