// Copy the low four bits of x10 bytes, without a call or overread.
// x9 is the source, x11 the destination. Both advance. Clobbers x12.
.macro RUSH_COPY_SMALL
    tbz x10, #3, 1f
    ldr x12, [x9], #8
    str x12, [x11], #8
1:
    tbz x10, #2, 2f
    ldr w12, [x9], #4
    str w12, [x11], #4
2:
    tbz x10, #1, 3f
    ldrh w12, [x9], #2
    strh w12, [x11], #2
3:
    tbz x10, #0, 4f
    ldrb w12, [x9]
    strb w12, [x11]
4:
.endm

// int64_t _rush_asm_u8_write_str(RushAsmBuf *x0_b, int64_t x1_off, RushAsmStr *x2_s)
.globl _rush_asm_u8_write_str
_rush_asm_u8_write_str:
    cbz x0, .Lws_err
    cbz x2, .Lws_err
    tbnz x1, #63, .Lws_err
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi .Lws_err
    ldr x10, [x2, #STR_LEN_OFF]
    sub x9, x9, x1
    cmp x10, x9
    b.hi .Lws_err
    ldr x11, [x0, #BUF_DATA_OFF]
    add x11, x11, x1
    add x9, x2, #STR_DATA_OFF
    cmp x10, #16
    b.hs .Lws_large
    RUSH_COPY_SMALL
    mov x0, x10
    ret
.Lws_large:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x10
    mov x0, x11
    mov x1, x9
    mov x2, x10
    bl _memcpy
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lws_err:
    mov x0, #-1
    ret

// int64_t _rush_asm_u8_write_int(RushAsmBuf *x0_b, int64_t x1_off, int64_t x2_val)
.globl _rush_asm_u8_write_int
_rush_asm_u8_write_int:
    cbz x0, .Lwi_err
    tbnz x1, #63, .Lwi_err
    ldr x3, [x0, #BUF_LEN_OFF]
    cmp x1, x3
    b.hs .Lwi_err
    sub x3, x3, x1
    // At most two digit pairs, with enough room for any of them.
    // Unsigned comparison sends negatives to the signed path too.
    adrp x5, .Ldecimal_pairs@PAGE
    add x5, x5, .Ldecimal_pairs@PAGEOFF
    mov x6, #100
    mov x12, #10000
    cmp x2, x12
    ccmp x3, #4, #0, lo
    b.lo .Lwi_long
    ldr x4, [x0, #BUF_DATA_OFF]
    add x4, x4, x1
    cmp w2, w6
    b.lo .Lwi_one_pair
    udiv w7, w2, w6
    msub w8, w7, w6, w2
    ldrh w8, [x5, x8, lsl #1]
    ldrh w9, [x5, x7, lsl #1]
    cmp w7, #10
    b.lo .Lwi_three
    orr w9, w9, w8, lsl #16
    str w9, [x4]
    mov w0, #4
    ret
.Lwi_three:
    lsr w9, w9, #8
    strb w9, [x4]
    strh w8, [x4, #1]
    mov w0, #3
    ret
.Lwi_one_pair:
    ldrh w9, [x5, x2, lsl #1]
    cmp w2, #10
    b.lo .Lwi_one
    strh w9, [x4]
    mov w0, #2
    ret
.Lwi_one:
    lsr w9, w9, #8
    strb w9, [x4]
    mov w0, #1
    ret

.Lwi_long:
    // Format into scratch space first. A short destination must stay intact.
    sub sp, sp, #32
    add x9, sp, #32
    mov x4, x2
    cmp x2, #0
    cneg x2, x2, lt             // unsigned magnitude, including INT64_MIN
    // Emit zero-padded groups of four before the leading 1..4 digits.
    cmp x2, x12
    b.lo .Lwi_leading
1:
    udiv x7, x2, x12
    msub x8, x7, x12, x2
    udiv w13, w8, w6
    msub w8, w13, w6, w8
    ldrh w13, [x5, x13, lsl #1]
    ldrh w8, [x5, x8, lsl #1]
    orr w8, w13, w8, lsl #16
    str w8, [x9, #-4]!
    mov x2, x7
    cmp x2, x12
    b.hs 1b
.Lwi_leading:
    cmp x2, x6
    b.lo 2f
    udiv w7, w2, w6
    msub w8, w7, w6, w2
    ldrh w8, [x5, x8, lsl #1]
    strh w8, [x9, #-2]!
    mov x2, x7
2:
    cmp x2, #10
    b.lo 3f
    ldrh w8, [x5, x2, lsl #1]
    strh w8, [x9, #-2]!
    b 4f
3:
    add w8, w2, #'0'
    strb w8, [x9, #-1]!
4:
    tbz x4, #63, 5f
    mov w8, #'-'
    strb w8, [x9, #-1]!
5:
    add x10, sp, #32
    sub x10, x10, x9
    cmp x10, x3
    b.hi .Lwi_err_sp
    ldr x11, [x0, #BUF_DATA_OFF]
    add x11, x11, x1
    tbz x10, #4, 6f             // at most 20 bytes with the sign
    ldr q0, [x9], #16
    str q0, [x11], #16
6:
    RUSH_COPY_SMALL
    mov x0, x10
    add sp, sp, #32
    ret
.Lwi_err_sp:
    add sp, sp, #32
.Lwi_err:
    mov x0, #-1
    ret

.section __TEXT,__const
.p2align 1
.Ldecimal_pairs:
    .ascii "0001020304050607080910111213141516171819"
    .ascii "2021222324252627282930313233343536373839"
    .ascii "4041424344454647484950515253545556575859"
    .ascii "6061626364656667686970717273747576777879"
    .ascii "8081828384858687888990919293949596979899"
