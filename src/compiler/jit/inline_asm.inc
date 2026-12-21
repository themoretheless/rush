// =========================================================================
// Inline Assembly Mini-Assembler for ARM64:
// int .Lasm_emit_str_arm64(const char *x0_ptr, uint32_t w1_len) -> 0 ok, -1 err
// =========================================================================
.Lasm_parse_u64:
    // x0=p, x1=end -> x0=val, x1=next_p
    mov x2, #0
    cmp x0, x1
    b.hs 9f
    // Check 0x / 0X prefix
    ldrb w3, [x0]
    cmp w3, #'0'
    b.ne 2f
    add x4, x0, #1
    cmp x4, x1
    b.hs 2f
    ldrb w3, [x4]
    cmp w3, #'x'
    b.eq 1f
    cmp w3, #'X'
    b.ne 2f
1:
    add x0, x0, #2
11:
    cmp x0, x1
    b.hs 9f
    ldrb w3, [x0]
    cmp w3, #'0'
    b.lo 9f
    cmp w3, #'9'
    b.ls 12f
    cmp w3, #'a'
    b.lo 13f
    cmp w3, #'f'
    b.hi 9f
    sub w3, w3, #('a' - 10)
    b 14f
13:
    cmp w3, #'A'
    b.lo 9f
    cmp w3, #'F'
    b.hi 9f
    sub w3, w3, #('A' - 10)
    b 14f
12:
    sub w3, w3, #'0'
14:
    lsl x2, x2, #4
    orr x2, x2, x3
    add x0, x0, #1
    b 11b
2:
    cmp x0, x1
    b.hs 9f
    ldrb w3, [x0]
    cmp w3, #'0'
    b.lo 9f
    cmp w3, #'9'
    b.hi 9f
    mov x4, #10
    mul x2, x2, x4
    sub w3, w3, #'0'
    add x2, x2, x3
    add x0, x0, #1
    b 2b
9:
    mov x1, x0
    mov x0, x2
    ret

// x0=s, x1=slen, x2=lit, x3=litlen -> w0=1 if exact match else 0
.Lasm_eq:
    cmp x1, x3
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x2
    mov x2, x3
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

// x0=s, x1=slen, x2=pfx, x3=pfxlen -> w0=1 if starts with pfx else 0
.Lasm_pfx:
    cmp x1, x3
    b.lo 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x2
    mov x2, x3
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

#ifdef RUSH_CROSS_X64
// Four-byte instruction, byte count, up to eleven bytes of spelling.
.const
.p2align 4
.Lasm_aliases:
.macro unary_entry word, n, name
    .long \word
    .byte \n
    .ascii "\name"
    .balign 16
.endm
#define UNARY(op,name,n,word) unary_entry word,n,name
#include "../inline_unary.inc"
#undef UNARY
.Lasm_alias_end:
.text
#endif
.Lasm_emit_str_arm64:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    mov x20, x0                 // cur
    add x21, x0, w1, uxtw       // end

.Lasm64_loop:
    // Skip whitespace and ';'
    cmp x20, x21
    b.hs .Lasm64_ok
    ldrb w9, [x20]
    cmp w9, #' '
    b.eq 1f
    cmp w9, #'\t'
    b.eq 1f
    cmp w9, #'\n'
    b.eq 1f
    cmp w9, #'\r'
    b.eq 1f
    cmp w9, #';'
    b.ne 2f
1:
    add x20, x20, #1
    b .Lasm64_loop
2:
    mov x22, x20                // stmt start
3:
    cmp x20, x21
    b.hs 4f
    ldrb w9, [x20]
    cmp w9, #';'
    b.eq 4f
    cmp w9, #'\n'
    b.eq 4f
    add x20, x20, #1
    b 3b
4:
    mov x23, x20                // stmt end (trim trailing spaces)
5:
    cmp x23, x22
    b.ls 6f
    sub x9, x23, #1
    ldrb w10, [x9]
    cmp w10, #' '
    b.eq 51f
    cmp w10, #'\t'
    b.eq 51f
    cmp w10, #'\r'
    b.ne 6f
51:
    mov x23, x9
    b 5b
6:
    sub x24, x23, x22           // stmt len
    cbz x24, .Lasm64_loop

#ifdef RUSH_CROSS_X64
    // Keep the five unary spellings accepted by earlier x86 hosts.
    // Never pass the program string to an external assembler.
    adrp x25, .Lasm_aliases@PAGE
    add x25, x25, .Lasm_aliases@PAGEOFF
.Lasm_alias_next:
    mov x0, x22
    mov x1, x24
    add x2, x25, #5
    ldrb w3, [x25, #4]
    bl .Lasm_eq
    cbz w0, .Lasm_alias_miss
    ldr w0, [x25]
    bl .Lemit
    b .Lasm64_loop
.Lasm_alias_miss:
    add x25, x25, #16
    adrp x9, .Lasm_alias_end@PAGE
    add x9, x9, .Lasm_alias_end@PAGEOFF
    cmp x25, x9
    b.lo .Lasm_alias_next
#endif
    // Check `.word <val>`
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_word@PAGE
    add x2, x2, .Ls_asm_word@PAGEOFF
    mov x3, #5
    bl .Lasm_pfx
    cbz w0, .Lasm64_chk_nop
    add x0, x22, #5
.Lasm64_word_sp:
    cmp x0, x23
    b.hs .Lasm64_err
    ldrb w9, [x0]
    cmp w9, #' '
    b.eq 7f
    cmp w9, #'\t'
    b.ne 8f
7:
    add x0, x0, #1
    b .Lasm64_word_sp
8:
    mov x1, x23
    bl .Lasm_parse_u64
    bl .Lemit
    b .Lasm64_loop

.Lasm64_chk_nop:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_nop@PAGE
    add x2, x2, .Ls_asm_nop@PAGEOFF
    mov x3, #3
    bl .Lasm_eq
    cbz w0, 10f
    movz w0, #0x201F
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
10:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_dmb@PAGE
    add x2, x2, .Ls_asm_dmb@PAGEOFF
    mov x3, #7
    bl .Lasm_eq
    cbz w0, 11f
    movz w0, #0x3BBF
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
11:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_isb@PAGE
    add x2, x2, .Ls_asm_isb@PAGEOFF
    mov x3, #3
    bl .Lasm_eq
    cbz w0, 12f
    movz w0, #0x3FDF
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
12:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_yield@PAGE
    add x2, x2, .Ls_asm_yield@PAGEOFF
    mov x3, #5
    bl .Lasm_eq
    cbz w0, 13f
    movz w0, #0x203F
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
13:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_cntvct@PAGE
    add x2, x2, .Ls_asm_cntvct@PAGEOFF
    mov x3, #6
    bl .Lasm_eq
    cbnz w0, 131f
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mrs_cnt@PAGE
    add x2, x2, .Ls_asm_mrs_cnt@PAGEOFF
    mov x3, #18
    bl .Lasm_eq
    cbz w0, 14f
131:
    movz w0, #0xE040
    movk w0, #0xD53B, lsl #16
    bl .Lemit
    b .Lasm64_loop
14:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_add_r@PAGE
    add x2, x2, .Ls_asm_add_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 15f
    movz w0, #0x0000
    movk w0, #0x8B01, lsl #16
    bl .Lemit
    b .Lasm64_loop
15:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_sub_r@PAGE
    add x2, x2, .Ls_asm_sub_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 16f
    movz w0, #0x0000
    movk w0, #0xCB01, lsl #16
    bl .Lemit
    b .Lasm64_loop
16:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mul_r@PAGE
    add x2, x2, .Ls_asm_mul_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 17f
    movz w0, #0x7C00
    movk w0, #0x9B01, lsl #16
    bl .Lemit
    b .Lasm64_loop
17:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_and_r@PAGE
    add x2, x2, .Ls_asm_and_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 18f
    movz w0, #0x0000
    movk w0, #0x8A01, lsl #16
    bl .Lemit
    b .Lasm64_loop
18:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_orr_r@PAGE
    add x2, x2, .Ls_asm_orr_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 19f
    movz w0, #0x0000
    movk w0, #0xAA01, lsl #16
    bl .Lemit
    b .Lasm64_loop
19:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_eor_r@PAGE
    add x2, x2, .Ls_asm_eor_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 20f
    movz w0, #0x0000
    movk w0, #0xCA01, lsl #16
    bl .Lemit
    b .Lasm64_loop
20:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_neg@PAGE
    add x2, x2, .Ls_asm_neg@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 21f
    movz w0, #0x03E0
    movk w0, #0xCB00, lsl #16
    bl .Lemit
    b .Lasm64_loop
21:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_rbit@PAGE
    add x2, x2, .Ls_asm_rbit@PAGEOFF
    mov x3, #11
    bl .Lasm_eq
    cbz w0, 22f
    movz w0, #0x0000
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
22:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_clz@PAGE
    add x2, x2, .Ls_asm_clz@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 23f
    movz w0, #0x1000
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
23:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_rev@PAGE
    add x2, x2, .Ls_asm_rev@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 24f
    movz w0, #0x0C00
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
24:
    // mov x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mov_i@PAGE
    add x2, x2, .Ls_asm_mov_i@PAGEOFF
    mov x3, #9
    bl .Lasm_pfx
    cbz w0, 25f
    add x0, x22, #9
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFFF
    movz w0, #0xD280, lsl #16
    orr w0, w0, w9, lsl #5
    bl .Lemit
    b .Lasm64_loop
25:
    // add x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_add_i@PAGE
    add x2, x2, .Ls_asm_add_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 26f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFF
    movz w0, #0x9100, lsl #16
    orr w0, w0, w9, lsl #10
    bl .Lemit
    b .Lasm64_loop
26:
    // sub x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_sub_i@PAGE
    add x2, x2, .Ls_asm_sub_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 27f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFF
    movz w0, #0xD100, lsl #16
    orr w0, w0, w9, lsl #10
    bl .Lemit
    b .Lasm64_loop
27:
    // lsl x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_lsl_i@PAGE
    add x2, x2, .Ls_asm_lsl_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 28f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #63
    mov w10, #64
    sub w10, w10, w9
    and w10, w10, #63           // immr = (64 - shift) & 63
    mov w11, #63
    sub w11, w11, w9            // imms = 63 - shift
    movz w0, #0xD340, lsl #16
    orr w0, w0, w10, lsl #16
    orr w0, w0, w11, lsl #10
    bl .Lemit
    b .Lasm64_loop
28:
    // lsr x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_lsr_i@PAGE
    add x2, x2, .Ls_asm_lsr_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, .Lasm64_err
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #63
    movz w0, #0xFC00
    movk w0, #0xD340, lsl #16
    orr w0, w0, w9, lsl #16
    bl .Lemit
    b .Lasm64_loop

.Lasm64_ok:
    mov w0, #0
    b .Lasm64_ret
.Lasm64_err:
    mov w0, #-1
.Lasm64_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
