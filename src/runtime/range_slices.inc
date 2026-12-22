// Local helper: (x0_first, x1_step, x2_count) _rush_range_resolve(const RushAsmRange *x0_r, int64_t x1_len)
// Guarantees every index first + i*step for 0 <= i < count is strictly within [0, len).
.Lrange_resolve:
    cbz x0, .Lrz_empty
    cmp x1, #0
    b.le .Lrz_empty
    ldp x9, x10, [x0, #RNG_START_OFF]
    ldp x11, x12, [x0, #RNG_STEP_OFF]
    cbz x11, .Lrz_empty
    tst x12, #0x1E
    b.eq .Lrz_closed
    // Branch A: unbound / open / from-end range against container len x1
    tbz x12, #3, 1f             // RNG_OPEN_START
    mov x13, #0                 // s = 0
    b 2f
1:
    tbz x12, #1, 11f            // RNG_FROM_END_START
    sub x13, x1, x9             // s = len - start
    b 2f
11:
    mov x13, x9                 // s = start
2:
    tbz x12, #4, 3f             // RNG_OPEN_END
    mov x14, x1                 // e = len
    b 4f
3:
    tbz x12, #2, 31f            // RNG_FROM_END_END
    sub x14, x1, x10            // e = len - end
    b 32f
31:
    mov x14, x10                // e = end
32:
    tbz x12, #0, 4f             // RNG_INCL_BIT
    add x14, x14, #1            // e += 1
4:
    cmp x13, #0
    csel x13, xzr, x13, lt      // clamp s >= 0
    cmp x13, x1
    csel x13, x1, x13, gt       // clamp s <= len
    cmp x14, x13
    csel x14, x13, x14, lt      // clamp e >= s
    cmp x14, x1
    csel x14, x1, x14, gt       // clamp e <= len
    sub x15, x14, x13           // n = e - s
    cmp x15, #0
    b.le .Lrz_empty
    tbnz x11, #63, 5f
    // step > 0
    sub x16, x15, #1
    udiv x2, x16, x11
    add x2, x2, #1              // count = (n - 1) / step + 1
    tbnz x12, #5, 41f           // RNG_REV_BIT
    mov x0, x13                 // first = s
    mov x1, x11                 // step
    ret
41:
    sub x16, x2, #1
    madd x0, x16, x11, x13      // last = s + (count - 1) * step
    neg x1, x11                 // -step
    ret
5:
    // step < 0 (ast = -step)
    neg x16, x11
    sub x17, x15, #1
    udiv x2, x17, x16
    add x2, x2, #1              // count = (n - 1) / ast + 1
    sub x14, x14, #1            // e - 1
    tbnz x12, #5, 51f           // RNG_REV_BIT
    mov x0, x14                 // first = e - 1
    mov x1, x11                 // step (< 0)
    ret
51:
    sub x17, x2, #1
    msub x0, x17, x16, x14      // first = (e - 1) - (count - 1) * ast
    mov x1, x16                 // ast (> 0)
    ret
.Lrz_closed:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x9                 // first = start
    mov x21, x11                // step
    mov x22, x1                 // len
    bl _rush_jit_range_len
    mov x23, x0                 // count
    cbz x23, 9f
    sub x9, x23, #1
    madd x10, x9, x21, x20      // last = first + (count - 1) * step
    tbnz x21, #63, 7f
    // step > 0
    tbnz x10, #63, 9f           // last < 0
    cmp x20, x22
    b.ge 9f                     // first >= len
    tbz x20, #63, 6f
    // first < 0: k = (-first - 1) / step + 1
    neg x11, x20
    sub x11, x11, #1
    udiv x11, x11, x21
    add x11, x11, #1
    madd x20, x11, x21, x20
    sub x23, x23, x11
6:
    cmp x10, x22
    b.lt 8f
    // last >= len: k = (last - len) / step + 1
    sub x11, x10, x22
    udiv x11, x11, x21
    add x11, x11, #1
    sub x23, x23, x11
    b 8f
7:
    // step < 0 (ast = -step)
    tbnz x20, #63, 9f           // first < 0
    cmp x10, x22
    b.ge 9f                     // last >= len
    neg x12, x21                // ast
    cmp x20, x22
    b.lt 71f
    // first >= len: k = (first - len) / ast + 1
    sub x11, x20, x22
    udiv x11, x11, x12
    add x11, x11, #1
    msub x20, x11, x12, x20
    sub x23, x23, x11
71:
    tbz x10, #63, 8f
    // last < 0: k = (-last - 1) / ast + 1
    neg x11, x10
    sub x11, x11, #1
    udiv x11, x11, x12
    add x11, x11, #1
    sub x23, x23, x11
8:
    cmp x23, #0
    b.le 9f
    mov x0, x20
    mov x1, x21
    mov x2, x23
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
.Lrz_empty:
    mov x0, #0
    mov x1, #1
    mov x2, #0
    ret

// RushAsmBuf *_rush_jit_buf_slice_range(const RushAsmBuf *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_buf_slice_range
_rush_jit_buf_slice_range:
    cbz x0, .Lbsr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov x20, x0                 // src
    ldr x21, [x20, #BUF_DATA_OFF]
    ldr x22, [x20, #BUF_ES_OFF]
    mov x0, x1                  // r
    ldr x1, [x20, #BUF_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    mov x23, x0                 // first
    mov x24, x1                 // step
    mov x25, x2                 // count
    cbz x25, 1f
    cmp x24, #1
    b.ne 2f
1:
    // Zero-copy slice
    madd x21, x23, x22, x21     // src.data + first * es
    mov x0, #4
    bl _rush_jit_struct_alloc
    cbz x0, .Lbsr_oom
    str x21, [x0, #BUF_DATA_OFF]
    str x25, [x0, #BUF_LEN_OFF]
    str x22, [x0, #BUF_ES_OFF]
    b .Lbsr_ret
2:
    // Allocating stepped / reversed slice
    mov x0, x25
    mov x1, x22
    bl _rush_jit_buf_alloc
    cbz x0, .Lbsr_oom
    ldr x9, [x0, #BUF_LEN_OFF]
    cbz x9, .Lbsr_oom
    ldr x10, [x0, #BUF_DATA_OFF] // dst data
    mov x11, #0                 // i = 0
    cmp x22, #1
    b.eq 3f
    cmp x22, #4
    b.eq 4f
    // es == 8
    madd x12, x23, x22, x21     // cur_src = src + first * 8
    lsl x13, x24, #3            // byte_step = step * 8
8:
    ldr x14, [x12]
    str x14, [x10], #8
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 8b
    b .Lbsr_ret
3:
    // es == 1
    add x12, x21, x23
    mov x13, x24
30:
    ldrb w14, [x12]
    strb w14, [x10], #1
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 30b
    b .Lbsr_ret
4:
    // es == 4
    add x12, x21, x23, lsl #2
    lsl x13, x24, #2
40:
    ldr w14, [x12]
    str w14, [x10], #4
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 40b
    b .Lbsr_ret
.Lbsr_oom:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
.Lbsr_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lbsr_empty:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

// RushAsmStr *_rush_jit_str_slice_range(const RushAsmStr *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_str_slice_range
_rush_jit_str_slice_range:
    cbz x0, .Lssr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // src
    mov x0, x1                  // r
    ldr x1, [x20, #STR_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    cbz x2, .Lssr_oom
    mov x21, x0                 // first
    mov x22, x1                 // step
    mov x23, x2                 // count
    add x0, x23, #16
    lsr x0, x0, #3
    bl _rush_jit_struct_alloc
    cbz x0, .Lssr_oom
    mov x24, x0
    str x23, [x24, #STR_LEN_OFF]
    cmp x22, #1
    b.ne 1f
    add x0, x24, #STR_DATA_OFF
    add x1, x20, #STR_DATA_OFF
    add x1, x1, x21
    mov x2, x23
    bl _memcpy
    b 2f
1:
    add x9, x20, #STR_DATA_OFF
    add x9, x9, x21
    add x10, x24, #STR_DATA_OFF
    mov x11, #0
3:
    ldrb w12, [x9]
    strb w12, [x10], #1
    add x9, x9, x22
    add x11, x11, #1
    cmp x11, x23
    b.lt 3b
2:
    add x9, x24, x23
    strb wzr, [x9, #STR_DATA_OFF]
    mov x0, x24
    b .Lssr_ret
.Lssr_oom:
    adrp x0, _g_empty_str@PAGE
    add x0, x0, _g_empty_str@PAGEOFF
.Lssr_ret:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lssr_empty:
    adrp x0, _g_empty_str@PAGE
    add x0, x0, _g_empty_str@PAGEOFF
    ret

// RushAsmBuf *_rush_jit_arr_slice_range(const RushAsmBuf *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_arr_slice_range
_rush_jit_arr_slice_range:
    cbz x0, .Lasr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // src
    mov x0, x1                  // r
    ldr x1, [x20, #BUF_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    mov x21, x0                 // first
    mov x22, x1                 // step
    mov x23, x2                 // count
    mov x0, x23
    mov x1, #8
    bl _rush_jit_buf_alloc
    ldr x9, [x0, #BUF_ES_OFF]
    cbz x9, .Lasr_ret
    ldr x9, [x20, #24]
    str x9, [x0, #24]           // preserve default sentinel at [data, #-8]
    mov x9, #16
    str x9, [x0, #BUF_ES_OFF]   // array element tag
    cbz x23, .Lasr_ret
    ldr x9, [x20, #BUF_DATA_OFF]
    add x9, x9, x21, lsl #3
    ldr x10, [x0, #BUF_DATA_OFF]
    lsl x11, x22, #3
    mov x12, #0
1:
    ldr x13, [x9]
    str x13, [x10], #8
    add x9, x9, x11
    add x12, x12, #1
    cmp x12, x23
    b.lt 1b
.Lasr_ret:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lasr_empty:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret
