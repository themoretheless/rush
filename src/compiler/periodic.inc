// Exact integer reduction for [map(t => t * a + b)] [filter(t => t % d ==/!= 0)].
// Check whole stages including the parameter spelling. Captures, nested expressions,
// other operators and non-integer literals always use the normal compiler.
// x0 = Stage*, x19 = compiler. Return body token pointer or zero.
.Lperiod_body:
    ldr x4, [x0, #STG_BODY_TOK_OFF]
    add x5, x4, #5
    ldr x6, [x19, #COMP_TOK_CNT]
    cmp x5, x6
    b.hs 9f
    ldr x5, [x19, #COMP_TOKS]
    add x5, x5, x4, lsl #5
    ldr w6, [x5, #TOK_KIND_OFF]
    cmp w6, #TOK_IDENT
    b.ne 9f
    ldr w6, [x5, #(2*TOK_SIZE)]
    cmp w6, #TOK_INT
    b.ne 9f
    ldr w6, [x5, #(4*TOK_SIZE)]
    cmp w6, #TOK_INT
    b.ne 9f
    ldr w6, [x5, #(5*TOK_SIZE)]
    cmp w6, #TOK_RPAREN
    b.ne 9f
    ldr x1, [x0, #STG_PARAM_PTR_OFF]
    ldr w2, [x0, #STG_PARAM_LEN_OFF]
    mov x0, x5
    stp x5, x30, [sp, #-16]!
    bl .Ltok_eq
    ldp x5, x30, [sp], #16
    cmp w0, #0
    csel x0, x5, xzr, ne
    ret
9:
    mov x0, #0
    ret

// Return a success-branch patch site, -2 for a folded value, or -1 on mismatch. No emission until fully matched.
.Lemit_periodic:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    stp x25, x26, [sp, #32]
    stp x27, x1, [sp, #48]
    str x2, [sp, #64]           // main cursor before emitting bounds
    mov x23, x0                 // first stage
    mov x24, #1                 // scale
    mov x25, #0                 // bias
    mov x26, #1                 // period
    mov x27, x22                // bit 0: count, bit 1: keep nonmultiples
    cmp x20, #2
    b.hi 8f
    cbz x20, 3f
    ldr x1, [x23, #STG_KIND_OFF]
    cmp x1, #1
    b.ne 1f
    bl .Lperiod_body
    cbz x0, 8f
    ldr w1, [x0, #TOK_SIZE]
    cmp w1, #TOK_STAR
    b.ne 8f
    ldr w1, [x0, #(3*TOK_SIZE)]
    cmp w1, #TOK_PLUS
    b.ne 8f
    ldr x24, [x0, #(2*TOK_SIZE+TOK_VAL_OFF)]
    ldr x25, [x0, #(4*TOK_SIZE+TOK_VAL_OFF)]
    tbnz x24, #63, 8f
    tbnz x25, #63, 8f
    cmp x20, #1
    b.eq 3f
    add x23, x23, #STG_SIZE
    b 2f
1:
    cmp x20, #1
    b.ne 8f
2:
    ldr x1, [x23, #STG_KIND_OFF]
    cmp x1, #2
    b.ne 8f
    mov x0, x23
    bl .Lperiod_body
    cbz x0, 8f
    ldr w1, [x0, #TOK_SIZE]
    cmp w1, #TOK_PERCENT
    b.ne 8f
    ldr x1, [x0, #(4*TOK_SIZE+TOK_VAL_OFF)]
    cbnz x1, 8f
    ldr x26, [x0, #(2*TOK_SIZE+TOK_VAL_OFF)]
    // Bound compile-time residue analysis.
    cbz x26, 8f
    cmp x26, #256
    b.hi 8f
    ldr w1, [x0, #(3*TOK_SIZE)]
    cmp w1, #TOK_EQEQ
    b.eq 3f
    cmp w1, #TOK_NEQ
    b.ne 8f
    orr x27, x27, #2
3:
    // Solve a*i+b == 0 mod d once. The residues repeat on the first
    // return to b%d. Within that cycle, zero occurs at most once.
    // Reduce both operands before stepping to avoid overflow.
    udiv x6, x24, x26
    msub x6, x6, x26, x24
    udiv x7, x25, x26
    msub x7, x7, x26, x25
    mov x8, x7
    mov x9, #0
    mov x10, #-1
5:
    cmp x8, #0
    csel x10, x9, x10, eq
    add x8, x8, x6
    subs x11, x8, x26
    csel x8, x11, x8, hs
    add x9, x9, #1
    cmp x8, x7
    b.ne 5b
    mov x26, x9                 // minimal step
    tbnz x10, #63, 6f
    orr x27, x27, x10, lsl #2   // first index in bits 2+
    b 7f
6:
    // No solutions: complement a progression containing every index.
    mov x26, #1
    eor x27, x27, #2
7:
    // Use the same checked reduction for constant bounds. Its fallback
    // preserves the original loop for short or overflowing ranges.
    ldr x6, [sp, #56]
    cbz x6, 4f
    ldr w7, [x6, #TOK_KIND_OFF]
    cmp w7, #TOK_INT
    b.ne 4f
    ldr w7, [x6, #(2*TOK_SIZE+TOK_KIND_OFF)]
    cmp w7, #TOK_INT
    b.ne 4f
    ldr x3, [x6, #TOK_VAL_OFF]
    ldr x4, [x6, #(2*TOK_SIZE+TOK_VAL_OFF)]
    mov x0, x27
    mov x1, x24
    mov x2, x25
    mov x5, x26
    bl .Lperiod_reduce
    cbz x1, 4f
    // The two inputs are bare literals. For main the chunk lives in a
    // separate region, so discard the unused bound pushes and pops.
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 10f
    ldr x1, [sp, #64]
    str x1, [x19, #COMP_MAIN_LEN]
10:
    mov x1, x0
    mov w0, #0
    bl .Lemit_mov64
    mov x0, #-2
    b 9f
4:
    mov w0, #1
    mov x1, x24
    bl .Lemit_mov64
    mov w0, #2
    mov x1, x25
    bl .Lemit_mov64
    mov w0, #5
    mov x1, x26
    bl .Lemit_mov64
    mov w0, #0
    mov x1, x27
    bl .Lemit_mov64
    adr x0, .Lperiod_reduce
    bl .Lemit_pure_call_abs
    bl .Lcur_word
    mov x23, x0
    movz w0, #0xB500, lsl #16   // cbnz x1, post_call
    movk w0, #1
    bl .Lemit
    mov x0, x23
    b 9f
8:
    mov x0, #-1
9:
    ldp x23, x24, [sp, #16]
    ldp x25, x26, [sp, #32]
    ldr x27, [sp, #48]
    ldp x29, x30, [sp], #80
    ret

// Preserve x3=start and x4=end on fallback. x1=a, x2=b, x5=step.
// x0 holds the first matching index and the count/complement flags.
// The modular solution is valid only while the affine map does not wrap.
.private_extern _rush_period_reduce
_rush_period_reduce:
.Lperiod_reduce:
    tbnz x3, #63, 9f
    cmp x4, x3
    b.le 9f
    sub x6, x4, x3
    cmp x6, x5, lsl #2
    b.lo 9f
    sub x7, x4, #1
    umulh x8, x7, x1
    cbnz x8, 9f
    mul x7, x7, x1
    adds x7, x7, x2
    b.cs 9f
    tbnz x7, #63, 9f

    madd x2, x3, x1, x2
    cmp x5, #1
    b.ne 5f
    // A constant predicate selects either the entire range or nothing.
    mov x9, #0
    tbnz x0, #1, 4f
    tbnz x0, #0, 6f
    b 2f
5:
    // Offset to the next matching index, then its progression length.
    lsr x8, x0, #2
    cbz x3, 1f
    udiv x9, x3, x5
    msub x9, x9, x5, x3
    subs x8, x8, x9
    add x10, x8, x5
    csel x8, x10, x8, lo
1:
    sub x9, x6, #1
    sub x9, x9, x8
    udiv x9, x9, x5
    add x9, x9, #1
    tbnz x0, #0, 3f
    // Sum k terms as k*first + stride*k*(k-1)/2. Halve the even
    // factor before multiplication to retain wrapping i64 semantics.
    madd x8, x8, x1, x2
    mul x10, x1, x5
    sub x11, x9, #1
    lsr x12, x9, #1
    tst x9, #1
    csel x11, x11, x9, eq
    mul x11, x11, x12
    mul x9, x9, x8
    madd x9, x11, x10, x9
    tbz x0, #1, 4f
2:
    // First and last are nonnegative i64, so their sum fits in u64.
    // If the length is odd the endpoint sum is even.
    add x7, x7, x2
    lsr x11, x6, #1
    lsr x12, x7, #1
    tst x6, #1
    csel x6, x11, x6, eq
    csel x7, x7, x12, eq
    mul x6, x6, x7
    b 6f
3:
    tbz x0, #1, 4f
6:
    sub x9, x6, x9
4:
    mov x0, x9
    mov x1, #1
    ret
9:
    mov x1, #0
    ret
