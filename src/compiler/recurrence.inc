// Reduce pure decreasing integer recurrences after relocation. Work with
// resolved branches, not names: two syntactically alike calls can dispatch
// to different functions or different specializations of the same function.
//
//   if n <= k { return n }           or  if n < k { return n }
//   return f(n-a) + f(n-b)
//
// An optional 'if n <= cutoff' may enclose the two statements or just the
// second one. Calls below that cutoff cannot leave the guarded region.
// Keep everything outside the region (including spawn/await) unchanged.
.Lreduce_recurrences:
    ldr x1, [x19, #COMP_NSPECS]
    cbz x1, 9f
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, #COMP_SPECS_OFF
    add x20, x19, x20
    add x21, x20, x1, lsl #5
    ldr x22, [x19, #COMP_FN_LEN]
    mov x1, #1
    str x1, [x19, #COMP_IS_FN]
1:
    ldr w1, [x20, #FNSPEC_FN_OFF]
    cmp w1, #MAX_FNS
    b.hs 2f                     // skip embedded thunks
    add x3, x19, #COMP_SPECS_OFF
    sub x3, x20, x3
    add x4, x19, #COMP_MASKS_OFF
    add x4, x4, x3, lsr #1
    ldr x2, [x4]                // 32-byte spec, 16-byte mask
    cbnz x2, 2f                 // unary integer specialization only
    add x3, x19, #COMP_FNS_OFF
    add x3, x3, x1, lsl #6
    ldr w4, [x3, #FNDEF_NPARAMS_OFF]
    cmp w4, #1
    b.ne 2f
    ldr x4, [x20, #FNSPEC_RET_TY_OFF]
    cbnz x4, 2f
    bl .Lreduce_self_calls
2:
    add x20, x20, #FNSPEC_SIZE
    cmp x20, x21
    b.lo 1b
    str x22, [x19, #COMP_FN_LEN]
    str xzr, [x19, #COMP_IS_FN]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
9:
    ret

// Match the entire path from the argument spill to both returns. Check
// every instruction, both positive decrements, and both exact BL targets.
// x1 = entry, x2 = epilogue, x3 = pattern cursor, x4 = base bound.
.Lreduce_self_calls:
    ldr x0, [x19, #COMP_CODE]
    ldr x1, [x20, #FNSPEC_CODE_OFF]
    ldr x2, [x20, #FNSPEC_END_OFF]
    add x1, x0, x1, lsl #2
    add x2, x0, x2, lsl #2
    sub x2, x2, #28
    add x3, x1, #32             // 7 prologue words + register-local argument move
    add x5, x3, #60
    cmp x5, x2
    b.hi 9f
    ldur w5, [x3, #-4]
    movz w6, #0xAA00, lsl #16
    movk w6, #0x03F5            // mov x21, x0
    cmp w5, w6
    b.ne 9f
    movz w6, #0xAA15, lsl #16
    movk w6, #0x03E0            // mov x0, x21
    mov x7, #0                  // seen base case
    mov x8, #0                  // enclosing guard exit, if present
    movz w9, #0x5400, lsl #16
    movk w9, #0x000C            // b.gt
    movz w10, #0xF100, lsl #16
    movk w10, #0x001F           // cmp x0, #imm12
1:
    ldp w11, w12, [x3]
    cmp w11, w6
    b.ne 9f
    bic w13, w12, #0x3FFC00
    cmp w13, w10
    b.ne 3f
    ldr w13, [x3, #8]
    bic w14, w13, #0xFFFFE0
    sub w15, w9, #2             // b.ge: written with '<'
    cmp w14, w15
    cset x16, eq
    ccmp w14, w9, #4, ne
    b.ne 9f
    sbfx x14, x13, #5, #19
    add x14, x3, x14, lsl #2
    add x14, x14, #8
    add x3, x3, #12
    add x13, x3, #8
    cmp x14, x13
    b.ne 2f
    cbnz x7, 9f
    mov x7, #1
    ubfx x4, x12, #10, #12
    subs x4, x4, x16
    b.lt 9f
    ldp w11, w12, [x3], #8
    cmp w11, w6
    b.ne 9f
    sub x13, x2, x3
    lsr x13, x13, #2
    add w13, w13, #1
    movz w15, #0x1400, lsl #16
    orr w13, w13, w15           // b epilogue
    cmp w12, w13
    b.ne 9f
    b 1b
2:
    cbnz x8, 9f
    mov x8, x14
    // Enough space for both tests and the entire return expression?
    add x13, x1, #104
    cmp x13, x2
    b.hi 9f
    b 1b
3:
    cbz x7, 9f
    add x13, x3, #40
    cbz x8, 4f
    cmp x8, x13
    b.ne 9f
4:
    // x3 points at the load in f(n-a). The second call is four words later.
    movz w9, #0xD100, lsl #16   // sub x0, x0, #imm12
    mov x10, #0
5:
    add x11, x3, x10, lsl #4
    ldp w12, w13, [x11]
    cmp w12, w6
    b.ne 9f
    bic w12, w13, #0x3FFC00
    cmp w12, w9
    b.ne 9f
    ubfx x13, x13, #10, #12
    sub x12, x13, #1
    cmp x12, #63
    b.hi 9f
    ldr w12, [x11, #8]
    sub x14, x1, x11
    sub x14, x14, #8
    ubfx x14, x14, #2, #26
    movz w15, #0x9400, lsl #16
    orr w14, w14, w15
    cmp w12, w14
    b.ne 9f
    cbnz x10, 6f
    mov x5, x13                 // a
    mov x10, #1
    b 5b
6:
    ldr w9, [x3, #12]
    movz w10, #0xF81F, lsl #16
    movk w10, #0x0FE0           // str x0, [sp, #-16]!
    cmp w9, w10
    b.ne 9f
    ldp w9, w10, [x3, #28]
    movz w11, #0xF841, lsl #16
    movk w11, #0x07E1           // ldr x1, [sp], #16
    cmp w9, w11
    b.ne 9f
    movz w11, #0x8B00, lsl #16
    movk w11, #0x0020           // add x0, x1, x0
    cmp w10, w11
    b.ne 9f
    ldr w9, [x3, #36]
    add x10, x3, #36
    sub x11, x2, x10
    lsr x11, x11, #2
    movz w15, #0x1400, lsl #16
    orr w11, w11, w15
    cmp w9, w11
    b.ne 9f

    // Original load + 3 movz + at most 5 words for the helper call.
    // Fill any gap with nops and retain the original return branch.
    stp x23, x30, [sp, #-16]!
    sub x23, x10, x0
    lsr x23, x23, #2
    sub x9, x23, #8
    str x9, [x19, #COMP_FN_LEN]
    movz w9, #0xD280, lsl #16
    add w9, w9, #1
    orr w0, w9, w4, lsl #5
    bl .Lemit
    add w9, w9, #1
    orr w0, w9, w5, lsl #5
    bl .Lemit
    add w9, w9, #1
    orr w0, w9, w13, lsl #5
    bl .Lemit
    adr x0, .Lsum_recurrence
    bl .Lemit_pure_call_abs
7:
    ldr x9, [x19, #COMP_FN_LEN]
    cmp x9, x23
    b.hs 8f
    EMIT 0xD503201F
    b 7b
8:
    ldp x23, x30, [sp], #16
9:
    ret

// x0=n > x1=k, x2=a and x3=b in 1..64. f(i)=i for i<=k.
// A fixed-size stack ring holds the last max(a,b) values. Reads precede
// the write for lag 64. All additions preserve wrapping i64 semantics.
.private_extern _rush_sum_recurrence
_rush_sum_recurrence:
.Lsum_recurrence:
    sub sp, sp, #512
    cmp x2, x3
    csel x4, x2, x3, hi
    sub x4, x1, x4
1:
    add x4, x4, #1
    and x5, x4, #63
    str x4, [sp, x5, lsl #3]
    cmp x4, x1
    b.ne 1b
2:
    add x4, x4, #1
    sub x5, x4, x2
    sub x6, x4, x3
    and x5, x5, #63
    and x6, x6, #63
    ldr x7, [sp, x5, lsl #3]
    ldr x8, [sp, x6, lsl #3]
    and x5, x4, #63
    add x7, x7, x8
    str x7, [sp, x5, lsl #3]
    cmp x4, x0
    b.ne 2b
    mov x0, x7
    add sp, sp, #512
    ret
