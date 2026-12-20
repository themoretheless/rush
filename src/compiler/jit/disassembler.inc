// =========================================================================
// ARM64 Disassembler: void _rush_asm_disasm(const uint32_t *x0_code, size_t x1_words)
// =========================================================================
.globl _rush_asm_disasm
_rush_asm_disasm:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    mov x19, x0
    mov x20, x1
    mov x21, #0                 // idx
1:
    cmp x21, x20
    b.hs .Ldis_done
    mov w0, #1
    adrp x1, .Ls_disasm_pre@PAGE
    add x1, x1, .Ls_disasm_pre@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    lsl x1, x21, #2
    bl _rush_write_hex32

    mov w0, #1
    adrp x1, .Ls_disasm_sep@PAGE
    add x1, x1, .Ls_disasm_sep@PAGEOFF
    bl _rush_write_cstr

    ldr w22, [x19, x21, lsl #2]

    // Exact opcode checks
    movz w1, #0xD503, lsl #16
    movk w1, #0x201F
    cmp w22, w1
    b.ne 2f
    adrp x1, .Ls_mn_nop@PAGE
    add x1, x1, .Ls_mn_nop@PAGEOFF
    b .Ldis_prt
2:  movz w1, #0xD65F, lsl #16
    movk w1, #0x03C0
    cmp w22, w1
    b.ne 3f
    adrp x1, .Ls_mn_ret@PAGE
    add x1, x1, .Ls_mn_ret@PAGEOFF
    b .Ldis_prt
3:  movz w1, #0xD63F, lsl #16
    movk w1, #0x0200
    cmp w22, w1
    b.ne 4f
    adrp x1, .Ls_mn_blr16@PAGE
    add x1, x1, .Ls_mn_blr16@PAGEOFF
    b .Ldis_prt
4:  movz w1, #0xA9BF, lsl #16
    movk w1, #0x7BFD
    cmp w22, w1
    b.ne 5f
    adrp x1, .Ls_mn_stp_fp@PAGE
    add x1, x1, .Ls_mn_stp_fp@PAGEOFF
    b .Ldis_prt
5:  movz w1, #0xA8C1, lsl #16
    movk w1, #0x7BFD
    cmp w22, w1
    b.ne 6f
    adrp x1, .Ls_mn_ldp_fp@PAGE
    add x1, x1, .Ls_mn_ldp_fp@PAGEOFF
    b .Ldis_prt
6:  movz w1, #0xA9BF, lsl #16
    movk w1, #0x53F3
    cmp w22, w1
    b.ne 7f
    adrp x1, .Ls_mn_stp_19@PAGE
    add x1, x1, .Ls_mn_stp_19@PAGEOFF
    b .Ldis_prt
7:  movz w1, #0xA8C1, lsl #16
    movk w1, #0x53F3
    cmp w22, w1
    b.ne 8f
    adrp x1, .Ls_mn_ldp_19@PAGE
    add x1, x1, .Ls_mn_ldp_19@PAGEOFF
    b .Ldis_prt
8:  movz w1, #0x9100, lsl #16
    movk w1, #0x03FD
    cmp w22, w1
    b.ne 9f
    adrp x1, .Ls_mn_mov_fp@PAGE
    add x1, x1, .Ls_mn_mov_fp@PAGEOFF
    b .Ldis_prt
9:  movz w1, #0x9100, lsl #16
    movk w1, #0x03BF
    cmp w22, w1
    b.ne 10f
    adrp x1, .Ls_mn_mov_sp@PAGE
    add x1, x1, .Ls_mn_mov_sp@PAGEOFF
    b .Ldis_prt
10: movz w1, #0xAA00, lsl #16
    movk w1, #0x03F3
    cmp w22, w1
    b.ne 11f
    adrp x1, .Ls_mn_mov_19_0@PAGE
    add x1, x1, .Ls_mn_mov_19_0@PAGEOFF
    b .Ldis_prt
11: movz w1, #0xF81F, lsl #16
    movk w1, #0x0FE0
    cmp w22, w1
    b.ne 120f
    adrp x1, .Ls_mn_push_x0@PAGE
    add x1, x1, .Ls_mn_push_x0@PAGEOFF
    b .Ldis_prt
120: movz w1, #0xF841, lsl #16
    movk w1, #0x07E0
    cmp w22, w1
    b.ne 12f
    adrp x1, .Ls_mn_pop_x0@PAGE
    add x1, x1, .Ls_mn_pop_x0@PAGEOFF
    b .Ldis_prt
12: movz w1, #0xF841, lsl #16
    movk w1, #0x07E1
    cmp w22, w1
    b.ne 13f
    adrp x1, .Ls_mn_pop_x1@PAGE
    add x1, x1, .Ls_mn_pop_x1@PAGEOFF
    b .Ldis_prt
13: movz w1, #0xF841, lsl #16
    movk w1, #0x07E2
    cmp w22, w1
    b.ne 14f
    adrp x1, .Ls_mn_pop_x2@PAGE
    add x1, x1, .Ls_mn_pop_x2@PAGEOFF
    b .Ldis_prt
14: movz w1, #0xFC1F, lsl #16
    movk w1, #0x0FE0
    cmp w22, w1
    b.ne 15f
    adrp x1, .Ls_mn_push_d0@PAGE
    add x1, x1, .Ls_mn_push_d0@PAGEOFF
    b .Ldis_prt
15: movz w1, #0xFC41, lsl #16
    movk w1, #0x07E1
    cmp w22, w1
    b.ne 16f
    adrp x1, .Ls_mn_pop_d1@PAGE
    add x1, x1, .Ls_mn_pop_d1@PAGEOFF
    b .Ldis_prt
16: movz w1, #0xFC41, lsl #16
    movk w1, #0x07E2
    cmp w22, w1
    b.ne 17f
    adrp x1, .Ls_mn_pop_d2@PAGE
    add x1, x1, .Ls_mn_pop_d2@PAGEOFF
    b .Ldis_prt
17: movz w1, #0x1F40, lsl #16
    movk w1, #0x0820
    cmp w22, w1
    b.ne 18f
    adrp x1, .Ls_mn_fmadd@PAGE
    add x1, x1, .Ls_mn_fmadd@PAGEOFF
    b .Ldis_prt
18: movz w1, #0x1F40, lsl #16
    movk w1, #0x8820
    cmp w22, w1
    b.ne 19f
    adrp x1, .Ls_mn_fmsub@PAGE
    add x1, x1, .Ls_mn_fmsub@PAGEOFF
    b .Ldis_prt
19: movz w1, #0x1E60, lsl #16
    movk w1, #0x2820
    cmp w22, w1
    b.ne 20f
    adrp x1, .Ls_mn_fadd@PAGE
    add x1, x1, .Ls_mn_fadd@PAGEOFF
    b .Ldis_prt
20: movz w1, #0x1E60, lsl #16
    movk w1, #0x3820
    cmp w22, w1
    b.ne 21f
    adrp x1, .Ls_mn_fsub@PAGE
    add x1, x1, .Ls_mn_fsub@PAGEOFF
    b .Ldis_prt
21: movz w1, #0x1E60, lsl #16
    movk w1, #0x0820
    cmp w22, w1
    b.ne 22f
    adrp x1, .Ls_mn_fmul@PAGE
    add x1, x1, .Ls_mn_fmul@PAGEOFF
    b .Ldis_prt
22: movz w1, #0x1E60, lsl #16
    movk w1, #0x1820
    cmp w22, w1
    b.ne 23f
    adrp x1, .Ls_mn_fdiv@PAGE
    add x1, x1, .Ls_mn_fdiv@PAGEOFF
    b .Ldis_prt
23: movz w1, #0x9E66, lsl #16
    cmp w22, w1
    b.ne 24f
    adrp x1, .Ls_mn_fmov_xd@PAGE
    add x1, x1, .Ls_mn_fmov_xd@PAGEOFF
    b .Ldis_prt
24: movz w1, #0x9E67, lsl #16
    cmp w22, w1
    b.ne 25f
    adrp x1, .Ls_mn_fmov_dx@PAGE
    add x1, x1, .Ls_mn_fmov_dx@PAGEOFF
    b .Ldis_prt
25: movz w1, #0x9E62, lsl #16
    cmp w22, w1
    b.ne 26f
    adrp x1, .Ls_mn_scvtf@PAGE
    add x1, x1, .Ls_mn_scvtf@PAGEOFF
    b .Ldis_prt
26: movz w1, #0x8B00, lsl #16
    movk w1, #0x0020
    cmp w22, w1
    b.ne 27f
    adrp x1, .Ls_mn_add@PAGE
    add x1, x1, .Ls_mn_add@PAGEOFF
    b .Ldis_prt
27: movz w1, #0xCB00, lsl #16
    movk w1, #0x0020
    cmp w22, w1
    b.ne 28f
    adrp x1, .Ls_mn_sub@PAGE
    add x1, x1, .Ls_mn_sub@PAGEOFF
    b .Ldis_prt
28: movz w1, #0x9B00, lsl #16
    movk w1, #0x7C20
    cmp w22, w1
    b.ne 29f
    adrp x1, .Ls_mn_mul@PAGE
    add x1, x1, .Ls_mn_mul@PAGEOFF
    b .Ldis_prt
29: movz w1, #0xEB00, lsl #16
    movk w1, #0x003F
    cmp w22, w1
    b.ne 30f
    adrp x1, .Ls_mn_cmp_x1_x0@PAGE
    add x1, x1, .Ls_mn_cmp_x1_x0@PAGEOFF
    b .Ldis_prt
30:
    // Top-bits class decoding:
    lsr w1, w22, #26
    cmp w1, #0x05
    b.ne 31f
    adrp x1, .Ls_mn_b@PAGE
    add x1, x1, .Ls_mn_b@PAGEOFF
    b .Ldis_prt
31: cmp w1, #0x25
    b.ne 32f
    adrp x1, .Ls_mn_bl@PAGE
    add x1, x1, .Ls_mn_bl@PAGEOFF
    b .Ldis_prt
32: lsr w1, w22, #24
    cmp w1, #0xB4
    b.ne 33f
    adrp x1, .Ls_mn_cbz@PAGE
    add x1, x1, .Ls_mn_cbz@PAGEOFF
    b .Ldis_prt
33: cmp w1, #0xB5
    b.ne 34f
    adrp x1, .Ls_mn_cbnz@PAGE
    add x1, x1, .Ls_mn_cbnz@PAGEOFF
    b .Ldis_prt
34: cmp w1, #0x54
    b.ne 35f
    adrp x1, .Ls_mn_bcond@PAGE
    add x1, x1, .Ls_mn_bcond@PAGEOFF
    b .Ldis_prt
35: lsr w1, w22, #23
    mov w2, #0x1BF
    and w1, w1, w2
    cmp w1, #0x1A5
    b.ne 36f
    adrp x1, .Ls_mn_movimm@PAGE
    add x1, x1, .Ls_mn_movimm@PAGEOFF
    b .Ldis_prt
36:
    // Decode ldur/stur [x29, #-off] (9-bit imm)
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FE0
    and w1, w22, w2
    movz w3, #0xF840, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 361f
    adrp x1, .Ls_mn_ldur_x@PAGE
    add x1, x1, .Ls_mn_ldur_x@PAGEOFF
    b .Ldis_prt
361:
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FFF
    and w1, w22, w2
    movz w3, #0xFC40, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 362f
    adrp x1, .Ls_mn_ldur_d@PAGE
    add x1, x1, .Ls_mn_ldur_d@PAGEOFF
    b .Ldis_prt
362:
    movz w3, #0xFC00, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 363f
    adrp x1, .Ls_mn_stur_d@PAGE
    add x1, x1, .Ls_mn_stur_d@PAGEOFF
    b .Ldis_prt
363:
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FE0
    and w1, w22, w2
    movz w3, #0xF800, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 364f
    adrp x1, .Ls_mn_stur_x@PAGE
    add x1, x1, .Ls_mn_stur_x@PAGEOFF
    b .Ldis_prt
364:
    // cset x0, cond: (w22 & 0xFFFF0FFF) == 0x9A9F07E0
    movz w2, #0xFFFF, lsl #16
    movk w2, #0x0FFF
    and w1, w22, w2
    movz w3, #0x9A9F, lsl #16
    movk w3, #0x07E0
    cmp w1, w3
    b.ne 365f
    adrp x1, .Ls_mn_cset@PAGE
    add x1, x1, .Ls_mn_cset@PAGEOFF
    b .Ldis_prt
365:
    // Imm12 arith/cmp: mask 0xFFC003FF
    movz w2, #0xFFC0, lsl #16
    movk w2, #0x03FF
    and w1, w22, w2
    movz w3, #0xD100, lsl #16
    movk w3, #0x03FF            // sub sp, sp, #frame
    cmp w1, w3
    b.ne 366f
    adrp x1, .Ls_mn_sub_sp@PAGE
    add x1, x1, .Ls_mn_sub_sp@PAGEOFF
    b .Ldis_prt
366:
    movz w3, #0xD100, lsl #16
    movk w3, #0x03A9            // sub x9, x29, #off
    cmp w1, w3
    b.ne 367f
    adrp x1, .Ls_mn_sub_fp@PAGE
    add x1, x1, .Ls_mn_sub_fp@PAGEOFF
    b .Ldis_prt
367:
    movz w3, #0xD100, lsl #16   // sub x0, x0, #imm
    cmp w1, w3
    b.ne 368f
    adrp x1, .Ls_mn_sub_imm@PAGE
    add x1, x1, .Ls_mn_sub_imm@PAGEOFF
    b .Ldis_prt
368:
    movz w3, #0x9100, lsl #16   // add x0, x0, #imm
    cmp w1, w3
    b.ne 369f
    adrp x1, .Ls_mn_add_imm@PAGE
    add x1, x1, .Ls_mn_add_imm@PAGEOFF
    b .Ldis_prt
369:
    movz w3, #0xF100, lsl #16
    movk w3, #0x001F            // cmp x0, #imm
    cmp w1, w3
    b.ne 369f
    adrp x1, .Ls_mn_cmp_imm@PAGE
    add x1, x1, .Ls_mn_cmp_imm@PAGEOFF
    b .Ldis_prt
369:
    adrp x2, .Ldis_buf_tbl@PAGE
    add x2, x2, .Ldis_buf_tbl@PAGEOFF
.Ldis_bt_loop:
    ldp x3, x4, [x2], #16
    cbz x4, 37f
    cmp w22, w3
    b.ne .Ldis_bt_loop
    mov x1, x4
    b .Ldis_prt
37:
    // Generic fallback `.word 0xXXXXXXXX`
    mov w0, #1
    adrp x1, .Ls_mn_word@PAGE
    add x1, x1, .Ls_mn_word@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov w1, w22
    bl _rush_write_hex32
    b .Ldis_nl

.Ldis_prt:
    mov w0, #1
    bl _rush_write_cstr
.Ldis_nl:
    mov w0, #1
    adrp x1, .Ls_disasm_nl@PAGE
    add x1, x1, .Ls_disasm_nl@PAGEOFF
    bl _rush_write_cstr
    add x21, x21, #1
    b 1b

.Ldis_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Free linked list of string nodes starting at x0
.Lfree_str_list:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
1:
    cbz x19, 2f
    ldr x9, [x19]
    stp x9, xzr, [sp, #-16]!
    mov x0, x19
    bl _free
    ldp x19, xzr, [sp], #16
    b 1b
2:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
