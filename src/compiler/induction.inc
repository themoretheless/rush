// A unit step toward a strict signed bound cannot overflow. Replace
// while i < k { i = i + 1 } (also the descending case) with max/min.
// Work on the emitted instructions so an inlined leaf is eligible too.
// x20 = loop start, x0 = cursor just after the body, before the back edge.
// Return zero on success, otherwise the unchanged cursor.
.Lreduce_induction:
    sub x1, x0, x20
    cmp x1, #6
    b.ne 9f
    ldr x1, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [x1, #LF_NBREAK]
    cmp x2, #1
    b.ne 9f
    ldr x2, [x1, #LF_NCONT]
    cbnz x2, 9f
    ldr x1, [x19, #COMP_CODE]
    add x1, x1, x20, lsl #2
    ldp w2, w3, [x1]            // load counter, compare to immediate
    bic w4, w2, #0x1FF000
    movz w5, #0xF840, lsl #16
    movk w5, #0x03A0            // ldur x0, [x29, #off]
    cmp w4, w5
    b.ne 9f
    bic w4, w3, #0x3FFC00
    movz w5, #0xF100, lsl #16
    movk w5, #0x001F            // cmp x0, #imm12
    cmp w4, w5
    b.ne 9f
    ldr w4, [x1, #8]            // fused b.ge / b.le (unpatched)
    ldp w5, w6, [x1, #12]       // reload same counter, step
    cmp w5, w2
    b.ne 9f
    ldr w7, [x1, #20]
    eor w2, w2, #0x400000       // matching stur
    cmp w7, w2
    b.ne 9f
    movz w8, #0x5400, lsl #16
    movk w8, #0x000A            // b.ge #0
    movz w9, #0x9100, lsl #16
    movk w9, #0x0400            // add x0, x0, #1
    movz w10, #0x9A80, lsl #16
    movk w10, #0xB020           // csel x0, x1, x0, lt
    cmp w4, w8
    b.eq 1f
    movk w8, #0x000D            // b.le #0
    cmp w4, w8
    b.ne 9f
    movk w9, #0xD100, lsl #16   // sub x0, x0, #1
    movk w10, #0xC020           // csel x0, x1, x0, gt
1:
    cmp w6, w9
    b.ne 9f
    // Keep the original load and compare. Use the same immediate as the
    // selected value. Leave x0 = 0, the value of the failed loop test.
    ubfx w3, w3, #10, #12
    movz w4, #0xD280, lsl #16
    add w5, w4, #1
    orr w5, w5, w3, lsl #5      // mov x1, #bound
    stp w5, w10, [x1, #8]
    stp w7, w4, [x1, #16]
    add x2, x20, #6
    ldr x3, [x19, #COMP_IS_FN]
    cbz x3, 2f
    str x2, [x19, #COMP_FN_LEN]
    b 3f
2:
    str x2, [x19, #COMP_MAIN_LEN]
3:
    ldr x2, [x19, #COMP_REDUCTIONS]
    add x2, x2, #1
    str x2, [x19, #COMP_REDUCTIONS]
    mov x0, #0
9:
    ret
