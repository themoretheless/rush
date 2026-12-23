// The last bytes of an array, for kernels that work on whole blocks. Nothing outside of the
// array is touched.
#include "kernels.inc"

// x7 bytes, fewer than 64, from x6 to x5; both stay inside. Uses x8, x9, v0..v3
SHARED rk_copy_below_64
    add x8, x6, x7
    add x9, x5, x7
    tbz x7, #5, 1f
    ldp q0, q1, [x6]
    ldp q2, q3, [x8, #-32]
    stp q0, q1, [x5]
    stp q2, q3, [x9, #-32]
    ret
1:  tbz x7, #4, 2f
    ldr q0, [x6]
    ldur q1, [x8, #-16]
    str q0, [x5]
    stur q1, [x9, #-16]
    ret
2:  tbz x7, #3, 3f
    ldr d0, [x6]
    ldur d1, [x8, #-8]
    str d0, [x5]
    stur d1, [x9, #-8]
    ret
3:  tbz x7, #2, 4f
    ldr s0, [x6]
    ldur s1, [x8, #-4]
    str s0, [x5]
    stur s1, [x9, #-4]
    ret
4:  tbz x7, #1, 5f
    ldr h0, [x6]
    str h0, [x5]
5:  tbz x7, #0, 6f
    ldurb w8, [x8, #-1]
    sturb w8, [x9, #-1]
6:  ret

// x11 bytes, 1 to 15, at x10 -> x12, x13 = the 16 bytes with zeros behind them. Uses x14, x15
SHARED rk_load_below_16
    add x15, x10, x11
    mov x13, #0
    tbz x11, #3, 1f
    ldr x12, [x10]
    ldur x13, [x15, #-8]
    mvn x14, x11
    lsl x14, x14, #3                    // 8 (15 - count), modulo 64
    lsr x13, x13, #8
    lsr x13, x13, x14
    ret
1:  tbz x11, #2, 2f
    ldr w12, [x10]
    ldur w15, [x15, #-4]
    lsl x14, x11, #3
    sub x14, x14, #32
    lsl x15, x15, x14
    orr x12, x12, x15
    ret
2:  ldrb w12, [x10]                     // first, middle and last of 1 to 3
    ldurb w14, [x15, #-1]
    lsr x15, x11, #1
    ldrb w13, [x10, x15]
    lsl x15, x15, #3
    lsl x13, x13, x15
    orr x12, x12, x13
    sub x15, x11, #1
    lsl x15, x15, #3
    lsl x14, x14, x15
    orr x12, x12, x14
    mov x13, #0
    ret
