// Bounded constant propagation for small, straight-line integer entry points.
// Never execute user code at compile time. Track only x0 and initialized
// frame slots. Every unrecognized instruction (including all calls and
// branches) rejects the entire optimization, including unreachable code.
// x19 = compiler, x23 = program. Called after relocation and frame patching.
.Lconstant_result:
    ldr x2, [x23, #PROG_RET_TY_OFF]
    cbnz x2, 9f
    ldr x2, [x19, #COMP_MAIN_LEN]
    sub x2, x2, #15             // exclude eight-word prologue and seven-word epilogue
    sub x3, x2, #1
    cmp x3, #63
    b.hi 9f
    ldr x1, [x19, #COMP_CODE]
    add x1, x1, #32
    add x2, x1, x2, lsl #2
    // Require the first instruction to define x0 independently of the caller.
    ldr w3, [x1]
    bic w4, w3, #0x1FFFE0
    bic w4, w4, #0x40000000
    movz w5, #0x9280, lsl #16
    cmp w4, w5
    b.ne 9f
    sub sp, sp, #256
    mov x8, #0                  // bit i set iff local at -8*(i+1) is known
1:
    ldr w3, [x1], #4
    ubfx x4, x3, #5, #16
    bic w5, w3, #0x1FFFE0
    movz w6, #0xD280, lsl #16   // movz x0
    cmp w5, w6
    b.ne 2f
    mov x0, x4
    b 7f
2:
    movz w6, #0x9280, lsl #16   // movn x0
    cmp w5, w6
    b.ne 3f
    mvn x0, x4
    b 7f
3:
    bic w5, w5, #0x600000
    movz w6, #0xF280, lsl #16   // movk x0
    cmp w5, w6
    b.ne 4f
    ubfx x5, x3, #21, #2
    lsl x5, x5, #4
    mov x6, #0xFFFF
    lsl x6, x6, x5
    bic x0, x0, x6
    lsl x4, x4, x5
    orr x0, x0, x4
    b 7f
4:
    bic w5, w3, #0x3FFC00
    ubfx x4, x3, #10, #12
    bic w6, w5, #0x40000000
    movz w7, #0x9100, lsl #16   // add/sub x0, x0, #imm
    cmp w6, w7
    b.ne 5f
    tst w3, #0x40000000
    cneg x4, x4, ne
    add x0, x0, x4
    b 7f
5:
    movz w6, #0xF100, lsl #16
    movk w6, #0x001F            // cmp x0, #bound
    cmp w5, w6
    b.ne 6f
    // Consume the full clamp from induction.inc as a single operation.
    add x5, x1, #8
    cmp x5, x2
    b.hi 8f
    ldp w5, w6, [x1], #8
    movz w7, #0xD280, lsl #16
    movk w7, #1
    orr w7, w7, w4, lsl #5
    cmp w5, w7
    b.ne 8f
    movz w7, #0x9A80, lsl #16
    movk w7, #0xB020            // csel x0, x1, x0, lt
    cmp w6, w7
    b.ne 51f
    cmp x0, x4
    csel x0, x4, x0, lt
    b 7f
51:
    movk w7, #0xC020            // csel x0, x1, x0, gt
    cmp w6, w7
    b.ne 8f
    cmp x0, x4
    csel x0, x4, x0, gt
    b 7f
6:
    bic w5, w3, #0x1FF000
    bic w5, w5, #0x400000
    movz w6, #0xF800, lsl #16
    movk w6, #0x03A0            // stur/ldur x0, [x29, #off]
    cmp w5, w6
    b.ne 8f
    sbfx x4, x3, #12, #9
    tbz x4, #63, 8f
    tst x4, #7
    b.ne 8f
    mvn x4, x4
    lsr x4, x4, #3
    cmp x4, #32
    b.hs 8f
    mov x5, #1
    lsl x5, x5, x4
    tbnz w3, #22, 61f
    str x0, [sp, x4, lsl #3]
    orr x8, x8, x5
    b 7f
61:
    tst x8, x5
    b.eq 8f
    ldr x0, [sp, x4, lsl #3]
7:
    cmp x1, x2
    b.lo 1b
    mov x1, #EXEC_CONSTANT
    stp x1, x0, [x23, #PROG_MODE_OFF]
8:
    add sp, sp, #256
9:
    ret
