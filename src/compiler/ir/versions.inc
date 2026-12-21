// =========================================================================
// Two versions of an innermost loop. When every index grows linearly with
// the loop variable, one test in front of the loop proves all of them in
// range: the fast version then runs without bounds checks, and the original
// one is kept out of line for the case the proof fails. Both are written
// from the same blocks with the same registers.
//
// Plain arithmetic on f64 elements, or on f32 elements, additionally gets a
// loop that handles two elements at a time. Arithmetic is double in either
// case: f32 elements are widened on the way in and rounded on the way out,
// as in the loop it replaces. It always leaves the last few iterations to the
// fast version, which therefore sets every register the code behind the
// loop relies on.
// =========================================================================

#define FAST_SPAN_BITS          40      // an index range longer than this is left alone
#define FAST_MAX_COEF           0xFFFF
#define FAST_DEPTH              12      // operations between an index and the loop variable
#define VECTOR_MAX_PAIRS        6       // run-time overlap tests
#define VECTOR_SHIFT            2       // log2 of the elements in one round of the vector loop
#define VECTOR_MIN              (2 << VECTOR_SHIFT)
// L_FAST
#define FAST_VERSION            0       // bit: a version without bounds checks
#define FAST_VECTOR             1       // bit: and one for two elements at a time
#define FAST_F32                2       // bit: whose elements are f32

// "ls" when node \node (an address) is computed inside loop \loop
.macro IN_LOOP node, loop
    ldrh w16, [\node, #N_BLK]
    ldrh w17, [\loop, #L_HEAD]
    cmp w16, w17
    ldrh w17, [\loop, #L_LAST]
    ccmp w16, w17, #2, hs
.endm

.Lir_plan_versions:
    IR_ENTER
    str xzr, [x28, #IR_VERSIONS]
    ldr x20, [x28, #IR_NLOOPS]
1:
    sub x20, x20, #1
    cbz x20, 2f
    mov w0, w20
    bl .Liv_plan
    b 1b
2:
    IR_LEAVE

// Decide about loop w0. On success L_FAST is set and the accesses that need
// no check of their own carry NF_INRANGE.
.Liv_plan:
    IR_ENTER
    mov w20, w0
    add x21, x28, #IR_LOOPS
    add x21, x21, x20, lsl #5
    strh wzr, [x21, #L_FAST]
    ldrh w22, [x21, #L_HEAD]
    IR_BLOCK x24, x22
    ldrb w9, [x24, #B_DEAD]
    cbnz w9, .Liv_leave
    // Innermost?
    ldr x9, [x28, #IR_NLOOPS]
    add x10, x28, #IR_LOOPS
1:
    sub x9, x9, #1
    cbz x9, 2f
    add x11, x10, x9, lsl #5
    ldrh w11, [x11, #L_PARENT]
    cmp w11, w20
    b.ne 1b
    b .Liv_leave
2:
    // The block in front must fall into the loop: the guard stands there
    ldrh w25, [x24, #B_IDOM]
    IR_BLOCK x9, x25
    ldrb w10, [x9, #B_TERM]
    ldrh w11, [x9, #B_T]
    cmp w10, #BT_JMP
    ccmp w11, w22, #0, eq
    b.ne .Liv_leave
    add w9, w25, #1
3:
    cmp w9, w22
    b.hs 4f
    IR_BLOCK x10, x9
    add w9, w9, #1
    ldrb w10, [x10, #B_DEAD]
    cbnz w10, 3b
    b .Liv_leave
4:
    // The block that repeats the loop, then up from there to a test that
    // bounds the loop variable
    ldrh w23, [x21, #L_LAST]
    mov w25, w22
5:
    cmp w25, w23
    b.hi .Liv_leave
    IR_BLOCK x24, x25
    ldrb w9, [x24, #B_DEAD]
    cbnz w9, 6f
    ldrb w9, [x24, #B_TERM]
    ldrh w10, [x24, #B_T]
    ldrh w11, [x24, #B_F]
    cmp w9, #BT_JMP
    ccmp w10, w22, #0, eq
    b.eq 7f
    cmp w9, #BT_BR
    b.ne 6f
    cmp w10, w22
    ccmp w11, w22, #4, ne
    b.eq 7f
6:
    add w25, w25, #1
    b 5b
7:
    IR_BLOCK x24, x25
    ldrb w9, [x24, #B_TERM]
    cmp w9, #BT_BR
    b.ne 8f
    ldrh w9, [x24, #B_T]
    ldrh w10, [x24, #B_F]
    cmp w9, w22
    ccmp w9, w23, #2, hs
    cset w11, hi                // true leaves
    cmp w10, w22
    ccmp w10, w23, #2, hs
    cset w12, hi                // false leaves
    cmp w11, w12
    b.eq 8f
    ldrh w0, [x24, #B_COND]
    mov w1, w11
    bl .Liv_bound
    cbnz w0, 9f
8:
    cmp w25, w22
    b.eq .Liv_leave
    ldrh w25, [x24, #B_IDOM]
    b 7b
9:
    bl .Liv_accesses
    cbz w0, 10f
    mov x9, #1
    strh w9, [x21, #L_FAST]
    str x9, [x28, #IR_VERSIONS]
    IR_BLOCK x9, x22
    ldrh w9, [x9, #B_IDOM]
    IR_BLOCK x9, x9
    strh w20, [x9, #B_GUARD]
    bl .Liv_vectorizable
    b .Liv_leave
10:
    mov w0, #(NF_INRANGE | NF_GUARD)
    bl .Liv_clear
.Liv_leave:
    IR_LEAVE

// Does compare w0 (w1 = 1: the loop goes on when it is false) keep the next
// value of a loop variable below something that does not change? Fills in
// L_IND, L_STEP, L_BIAS, L_END, L_ENDIMM -> w0 = 1
.Liv_bound:
    IR_ENTER
    IR_NODE x20, x0
    ldrb w9, [x20, #N_OP]
    cmp w9, #IR_ICMP
    b.ne .Livb_no
    ldrb w22, [x20, #N_AUX]
    eor w22, w22, w1            // condition to go on
    ldrh w23, [x20, #N_A]
    ldrh w24, [x20, #N_B]
    ldrh w9, [x21, #L_HEAD]
    IR_BLOCK x9, x9
    ldrh w9, [x9, #B_PHIS]
1:
    cbz w9, .Livb_no
    IR_NODE x10, x9
    mov w25, w9
    ldrh w9, [x10, #N_NEXT]
    ldrh w11, [x10, #N_USES]
    cbz w11, 1b
    ldr x11, [x10, #N_IMM]
    add x12, x28, #IR_PHIOPS
    add x12, x12, x11, lsl #1
    ldrh w11, [x12, #2]         // value after one iteration
    cmp w11, w23
    ccmp w11, w24, #4, ne
    b.ne 1b
    IR_NODE x13, x11
    ldrb w14, [x13, #N_OP]
    ldrh w15, [x13, #N_A]
    cmp w14, #IR_ADDI
    ccmp w15, w25, #0, eq
    b.ne 1b
    ldr w14, [x13, #N_IMM]
    tbnz w14, #22, .Livb_no     // a step of 4096 and more
    lsr w14, w14, #10
    cbz w14, .Livb_no
    strh w25, [x21, #L_IND]
    strh w14, [x21, #L_STEP]
    cmp w11, w23
    b.eq 2f
    // end > next is next < end
    cmp w22, #CC_GT
    cset w10, eq
    cmp w22, #CC_GE
    ccmp w22, #CC_GT, #4, ne
    b.ne .Livb_no
    mov w24, w23
    b 3f
2:
    cmp w22, #CC_LT
    cset w10, eq
    cmp w22, #CC_LE
    ccmp w22, #CC_LT, #4, ne
    b.ne .Livb_no
3:
    strh w10, [x21, #L_BIAS]
    cbz w24, 4f
    IR_NODE x9, x24
    IN_LOOP x9, x21
    b.ls .Livb_no
    strh w24, [x21, #L_END]
    ldrb w10, [x9, #N_REG]
    cmp w10, #31
    b.lo .Livb_yes
    b.hi .Livb_no
    mov x0, #0                  // the constant zero has no register
    b 5f
4:
    ldr w9, [x20, #N_IMM]       // cmp, or cmn for a negative number
    ubfx w0, w9, #10, #12
    lsl w10, w0, #12
    tst w9, #(1 << 22)
    csel w0, w0, w10, eq
    tst w9, #(1 << 30)
    cneg x0, x0, eq
5:
    strh wzr, [x21, #L_END]
    str x0, [x21, #L_ENDIMM]
    // A handful of iterations is not worth a guard
    ldrh w9, [x21, #L_IND]
    IR_NODE x9, x9
    ldr x9, [x9, #N_IMM]
    add x10, x28, #IR_PHIOPS
    ldrh w9, [x10, x9, lsl #1]
    IR_NODE x9, x9
    ldrb w10, [x9, #N_OP]
    ldr x9, [x9, #N_IMM]
    cmp w10, #IR_CONST
    b.ne .Livb_yes
    sub x9, x0, x9
    cmp x9, #5
    b.lt .Livb_no
.Livb_yes:
    mov w0, #1
    b 6f
.Livb_no:
    mov w0, #0
6:
    IR_LEAVE

// Walk the nodes of loop x21 in order. w0 = previous node, 0 to begin
// -> w0 = next node, 0 at the end, x9 = its address. Uses x9..x11.
.Liv_next:
    cbz w0, 1f
    IR_NODE x9, x0
    ldrh w10, [x9, #N_BLK]
    ldrh w0, [x9, #N_NEXT]
    b 2f
1:
    ldrh w10, [x21, #L_HEAD]
    IR_BLOCK x9, x10
    ldrb w11, [x9, #B_DEAD]
    ldrh w0, [x9, #B_HEAD]
    cmp w11, #0
    csel w0, w0, wzr, eq
2:
    cbnz w0, 3f
    ldrh w11, [x21, #L_LAST]
    cmp w10, w11
    b.eq 4f
    add w10, w10, #1
    IR_BLOCK x9, x10
    ldrb w11, [x9, #B_DEAD]
    ldrh w0, [x9, #B_HEAD]
    cmp w11, #0
    csel w0, w0, wzr, eq
    b 2b
3:
    IR_NODE x9, x0
4:
    ret

// Remove flags w0 from every node of loop x21
.Liv_clear:
    IR_ENTER
    mvn w20, w0
    mov w0, #0
1:
    bl .Liv_next
    cbz w0, 2f
    ldrb w10, [x9, #N_FLAGS]
    and w10, w10, w20
    strb w10, [x9, #N_FLAGS]
    b 1b
2:
    IR_LEAVE

// Mark what the guard proves and the operations it repeats to do so
// -> w0 = 1 when there is something and the registers suffice
.Liv_accesses:
    IR_ENTER
    mov w20, #0
    mov w22, #0                 // accesses
1:
    mov w0, w20
    bl .Liv_next
    cbz w0, 3f
    mov w20, w0
    mov x23, x9
    ldrb w9, [x23, #N_OP]
    cmp w9, #IR_LOAD
    ccmp w9, #IR_STORE, #4, ne
    b.ne 1b
    ldrh w9, [x23, #N_A]
    IR_NODE x9, x9
    IN_LOOP x9, x21
    b.ls 1b
    ldrh w9, [x23, #N_B]
    IR_NODE x9, x9
    IN_LOOP x9, x21
    b.ls 1b
    ldrh w0, [x23, #N_C]
    mov w1, #FAST_DEPTH
    bl .Liv_coef
    cbz w1, 1b
    ldrb w9, [x23, #N_FLAGS]
    orr w9, w9, #NF_INRANGE
    strb w9, [x23, #N_FLAGS]
    ldrh w0, [x23, #N_C]
    bl .Liv_need
    add w22, w22, #1
    b 1b
3:
    cbz w22, 5f
    cmp w22, #32
    b.hi 5f
    bl .Liv_free_count
    mov w22, w0
    mov w0, #0
4:
    bl .Liv_next
    cbz w0, 6f
    ldrb w10, [x9, #N_FLAGS]
    tbz w10, #4, 4b             // NF_GUARD
    subs w22, w22, #1
    b.hs 4b
5:
    mov w0, #0
    b 7f
6:
    mov w0, #1
7:
    IR_LEAVE

// The guard needs node w0
.Liv_need:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    IR_NODE x20, x0
    ldrh w9, [x21, #L_IND]
    cmp w0, w9
    b.eq 1f
    IN_LOOP x20, x21
    b.hi 1f
    ldrb w9, [x20, #N_FLAGS]
    tbnz w9, #4, 1f
    orr w9, w9, #NF_GUARD
    strb w9, [x20, #N_FLAGS]
    ldrh w0, [x20, #N_A]
    bl .Liv_need
    ldrh w0, [x20, #N_B]
    bl .Liv_need
    ldrh w0, [x20, #N_C]
    bl .Liv_need
1:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// How much does node w0 grow when the loop variable grows by one? w1 =
// operations to look through -> x0 = factor, w1 = 1 when it has one.
// Addition, subtraction and shifts wrap alike, so the answer is exact.
.Liv_coef:
    IR_ENTER
    sub sp, sp, #16
    IR_NODE x20, x0
    mov w22, w1
    IN_LOOP x20, x21
    b.hi .Livc_zero
    ldrh w9, [x21, #L_IND]
    cmp w0, w9
    mov x0, #1
    b.eq .Livc_yes
    cbz w22, .Livc_no
    sub w22, w22, #1
    ldrb w23, [x20, #N_OP]
    ldrh w0, [x20, #N_A]
    mov w1, w22
    IS_ONE_OF w23, IR_ADDI, IR_SUBI
    b.ne 1f
    bl .Liv_coef
    b .Livc_range
1:
    cmp w23, #IR_SHLI
    b.ne 2f
    ldrb w24, [x20, #N_AUX]
    cmp w24, #16
    b.hi .Livc_no
    bl .Liv_coef
    lsl x0, x0, x24
    b .Livc_range
2:
    cmp w23, #IR_ADD
    ccmp w23, #IR_SUB, #4, ne
    b.eq 3f
    IS_ONE_OF w23, IR_MUL, IR_MADD, IR_MSUB
    b.eq 4f
    b .Livc_no
3:
    ldr w9, [x20, #N_IMM]       // shift of the second operand
    tst w9, #(3 << 22)
    b.ne .Livc_no
    ubfx w24, w9, #10, #6
    cmp w24, #16
    b.hi .Livc_no
    bl .Liv_coef
    cbz w1, .Livc_no
    mov x25, x0
    ldrh w0, [x20, #N_B]
    mov w1, w22
    bl .Liv_coef
    lsl x0, x0, x24
    b 6f
4:
    // One factor must be a small number unless neither changes
    bl .Liv_coef
    cbz w1, .Livc_no
    mov x24, x0
    ldrh w0, [x20, #N_B]
    mov w1, w22
    bl .Liv_coef
    cbz w1, .Livc_no
    ldrh w9, [x20, #N_A]
    ldrh w10, [x20, #N_B]
    IR_NODE x9, x9
    IR_NODE x10, x10
    cbz x24, 41f
    cbnz x0, .Livc_no
    mov x9, x10
    mov x0, x24
41:
    cbz x0, 5f
    ldrb w10, [x9, #N_OP]
    ldr x9, [x9, #N_IMM]
    cmp w10, #IR_CONST
    b.ne .Livc_no
    mov x10, #FAST_MAX_COEF
    cmp x9, x10
    b.hi .Livc_no
    mul x0, x0, x9
5:
    cmp w23, #IR_MUL
    b.eq .Livc_range1
    str x0, [sp]
    ldrh w0, [x20, #N_C]
    mov w1, w22
    bl .Liv_coef
    mov x25, x0
    ldr x0, [sp]
6:
    neg x9, x0
    IS_ONE_OF w23, IR_SUB, IR_MSUB
    csel x0, x9, x0, eq
    add x0, x0, x25
.Livc_range:
    cbz w1, .Livc_no
.Livc_range1:
    cmp x0, #0
    cneg x9, x0, lt
    mov x10, #FAST_MAX_COEF
    cmp x9, x10
    b.hi .Livc_no
.Livc_yes:
    mov w1, #1
    b 9f
.Livc_zero:
    mov x0, #0
    b .Livc_yes
.Livc_no:
    mov x0, #0
    mov w1, #0
9:
    add sp, sp, #16
    IR_LEAVE

// Registers without a live value where loop x21 is entered -> x0 = mask
.Liv_free_regs:
    ldrh w9, [x21, #L_HEAD]
    IR_BLOCK x9, x9
    ldr w9, [x9, #B_START]
    ldr x0, [x28, #IR_POOL]
    ldr x10, [x28, #IR_NNODES]
1:
    sub x10, x10, #1
    cbz x10, 2f
    IR_NODE x11, x10
    ldrb w12, [x11, #N_FLAGS]
    tbz w12, #0, 1b
    ldrb w12, [x11, #N_TY]
    ldrb w13, [x11, #N_REG]
    cmp w12, #IR_T_INT
    ccmp w13, #31, #2, eq
    b.hs 1b
    ldp w14, w15, [x11, #N_START]
    cmp w14, w9
    ccmp w15, w9, #0, ls
    b.lo 1b
    mov x14, #1
    lsl x14, x14, x13
    bic x0, x0, x14
    b 1b
2:
    ret

// Number of such registers
.Liv_free_count:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Liv_free_regs
    fmov d0, x0
    cnt v0.8b, v0.8b
    addv b0, v0.8b
    fmov w0, s0
    ldp x29, x30, [sp], #16
    ret

// Two elements at a time? One block, the loop variable as its only state,
// elements of one kind next to each other and nothing but arithmetic on them.
.Liv_vectorizable:
    IR_ENTER
    ldrh w9, [x21, #L_HEAD]
    ldrh w10, [x21, #L_LAST]
    ldrh w11, [x21, #L_STEP]
    cmp w9, w10
    ccmp w11, #1, #0, eq
    b.ne 9f
    IR_BLOCK x9, x9
    ldrh w9, [x9, #B_PHIS]
    ldrh w10, [x21, #L_IND]
1:
    cbz w9, 2f
    IR_NODE x11, x9
    ldrb w12, [x11, #N_TY]
    ldrh w13, [x11, #N_USES]
    cmp w9, w10
    ccmp w12, #IR_T_MEM, #4, ne
    ccmp w13, #0, #4, ne
    b.ne 9f
    ldrh w9, [x11, #N_NEXT]
    b 1b
2:
    mov w20, #0
    mov w22, #0                 // stores
    mov w24, #0                 // element kind + 1
    bl .Liv_free_count
    mov w25, w0                 // registers left for pointers
3:
    mov w0, w20
    bl .Liv_next
    cbz w0, 5f
    mov w20, w0
    mov x23, x9
    ldrb w9, [x23, #N_OP]
    ldrb w10, [x23, #N_FLAGS]
    tst w10, #(NF_INRANGE | NF_GUARD)
    cset w10, ne
    sub w25, w25, w10
    cmp w9, #IR_LOAD
    ccmp w9, #IR_STORE, #4, ne
    b.eq 4f
    cmp w9, #IR_FADD
    b.lo 31f
    cmp w9, #IR_FABS
    b.ls 3b
31:
    IS_ONE_OF w9, IR_ADD, IR_SUB, IR_MUL, IR_SHLI
    b.eq 3b
    IS_ONE_OF w9, IR_ADDI, IR_SUBI, IR_MADD, IR_MSUB
    b.eq 3b
    b 9f
4:
    cmp w9, #IR_STORE
    cinc w22, w22, eq
    ldrb w9, [x23, #N_AUX]
    ldrb w10, [x23, #N_FLAGS]
    cmp w9, #EK_F64
    ccmp w9, #EK_F32, #4, ne
    b.ne 9f
    add w9, w9, #1
    cmp w24, #0
    ccmp w24, w9, #4, ne
    b.ne 9f
    mov w24, w9
    tbz w10, #3, 9f             // NF_INRANGE
    ldrh w0, [x23, #N_C]
    mov w1, #FAST_DEPTH
    bl .Liv_coef
    cmp x0, #1
    b.eq 3b
    b 9f
5:
    cbz w22, 9f
    tbnz w25, #31, 9f
    mov w0, #0
    bl .Liv_overlaps
    cmp w0, #VECTOR_MAX_PAIRS
    b.hi 9f
    mov w9, #(1 << FAST_VERSION | 1 << FAST_VECTOR)
    mov w10, #(1 << FAST_VERSION | 1 << FAST_VECTOR | 1 << FAST_F32)
    cmp w24, #(EK_F32 + 1)
    csel w9, w10, w9, eq
    strh w9, [x21, #L_FAST]
9:
    IR_LEAVE

// w0 = log2 of the element size of vector loop x21. Leaf.
.Liv_scale:
    ldrh w0, [x21, #L_FAST]
    ubfx w0, w0, #FAST_F32, #1
    eor w0, w0, #3              // 3 or 2
    ret

// Every two accesses that could meet, one of them a write: count them, or
// with w0 = 1 write the test that sends them to the fast version when they
// do. The later one may not lie less than two elements above the earlier
// one: it would see it out of order. -> w0 = number of pairs
.Liv_overlaps:
    IR_ENTER
    mov w25, w0
    bl .Liv_scale
    mov w24, w0
    mov w22, #0                 // pairs
    mov w20, #0                 // earlier
1:
    mov w0, w20
    bl .Liv_next
    cbz w0, 5f
    mov w20, w0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_LOAD
    ccmp w10, #IR_STORE, #4, ne
    b.ne 1b
    mov w23, w20                // later
2:
    mov w0, w23
    bl .Liv_next
    cbz w0, 1b
    mov w23, w0
    mov x12, x9
    IR_NODE x13, x20
    ldrb w14, [x12, #N_OP]
    ldrb w15, [x13, #N_OP]
    cmp w14, #IR_LOAD
    ccmp w14, #IR_STORE, #4, ne
    b.ne 2b
    cmp w14, #IR_STORE
    ccmp w15, #IR_STORE, #4, ne
    b.ne 2b
    ldrh w9, [x12, #N_A]
    ldrh w10, [x13, #N_A]
    ldrh w11, [x12, #N_C]
    ldrh w14, [x13, #N_C]
    cmp w9, w10
    ccmp w11, w14, #0, eq
    b.eq 2b                     // always the same element
    add w22, w22, #1
    cbz w25, 2b
    IR_NODE x9, x9
    IR_NODE x10, x10
    IR_NODE x11, x11
    IR_NODE x14, x14
    ldrb w9, [x9, #N_REG]
    ldrb w10, [x10, #N_REG]
    ldrb w11, [x11, #N_REG]
    ldrb w14, [x14, #N_REG]
    WORD w0, 0xCB000010         // sub x16, data of the later, data of the earlier
    orr w0, w0, w9, lsl #5
    orr w0, w0, w10, lsl #16
    OUT
    WORD w0, 0x8B000210         // add x16, x16, index of the later, lsl #scale
    orr w0, w0, w24, lsl #10
    orr w0, w0, w11, lsl #16
    OUT
    WORD w0, 0xCB000210         // sub x16, x16, index of the earlier, lsl #scale
    orr w0, w0, w24, lsl #10
    orr w0, w0, w14, lsl #16
    OUT
    WORD w0, 0xD1000610         // sub x16, x16, #1
    OUT
    mov w9, #2
    lsl w9, w9, w24
    sub w9, w9, #1
    WORD w0, 0xF100021F         // cmp x16, #(two elements - 1)
    orr w0, w0, w9, lsl #10
    OUT
    mov w0, #3                  // lo
    mov w1, #0
    bl .Liv_branch
    b 2b
5:
    mov w0, w22
    IR_LEAVE

// Branch on condition w0 to the fast version of loop x21, or with w1 = 1 to
// the original one
.Liv_branch:
    mov w9, #0x54000000
    orr w0, w0, w9
.Liv_branch_word:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    ldrh w9, [x21, #L_HEAD]
    orr w1, w9, w1, lsl #14     // FIX_SLOW
    bl .Lia_fix
    ldr x0, [sp, #16]
    OUT
    ldp x29, x30, [sp], #32
    ret

// The guard of loop w0, behind the moves that enter it. x17 = last value of
// the loop variable minus the first one.
.Liv_guard:
    IR_ENTER
    sub sp, sp, #16
    bl .Lie_room
    add x21, x28, #IR_LOOPS
    add x21, x21, x0, lsl #5
    ldrh w9, [x21, #L_IND]
    IR_NODE x9, x9
    ldrb w22, [x9, #N_REG]
    ldrh w9, [x21, #L_END]
    cbz w9, 1f
    IR_NODE x9, x9
    ldrb w23, [x9, #N_REG]
    // The variable must not wrap around when it steps over the end
    ldrh w9, [x21, #L_STEP]
    ldrh w10, [x21, #L_BIAS]
    subs w9, w9, w10
    b.eq 2f
    WORD w0, 0xB100001F         // adds xzr, end, #step
    orr w0, w0, w9, lsl #10
    orr w0, w0, w23, lsl #5
    OUT
    mov w0, #6                  // vs
    mov w1, #1
    bl .Liv_branch
    b 2f
1:
    mov w0, #17
    ldr x1, [x21, #L_ENDIMM]
    bl .Lia_const
    mov w23, #17
2:
    WORD w0, 0xEB00001F         // cmp variable, end
    orr w0, w0, w22, lsl #5
    orr w0, w0, w23, lsl #16
    OUT
    ldrh w9, [x21, #L_BIAS]
    cmp w9, #0
    mov w0, #CC_GE
    mov w10, #CC_GT
    csel w0, w0, w10, ne
    mov w1, #1
    bl .Liv_branch
    WORD w0, 0xCB000011         // sub x17, end, variable
    orr w0, w0, w23, lsl #5
    orr w0, w0, w22, lsl #16
    OUT
    ldrh w9, [x21, #L_BIAS]
    cbz w9, 3f
    WORD w0, 0xD1000631         // sub x17, x17, #1
    OUT
3:
    WORD w0, 0xD368FE30         // lsr x16, x17, #bits
    OUT
    WORD w0, 0xB5000010         // cbnz x16
    mov w1, #1
    bl .Liv_branch_word
    // First value of every index, in registers nobody needs here
    bl .Liv_free_regs
    mov x24, x0
    mov w20, #0
4:
    mov w0, w20
    bl .Liv_next
    cbz w0, 5f
    mov w20, w0
    ldrb w10, [x9, #N_FLAGS]
    tbz w10, #4, 4b             // NF_GUARD
    bl .Lie_room
    IR_NODE x9, x20
    rbit x10, x24
    clz x10, x10
    sub x11, x24, #1
    and x24, x24, x11
    ldrb w11, [x9, #N_REG]
    strb w11, [x9, #N_PREF]
    strb w10, [x9, #N_REG]
    str x21, [sp]
    mov x21, x9
    bl .Lie_node
    ldr x21, [sp]
    b 4b
5:
    bl .Liv_ranges
    ldrh w9, [x21, #L_FAST]
    tbz w9, #FAST_VECTOR, 6f
    mov x0, x24
    mov w1, w22
    bl .Liv_vector_entry
6:
    mov w0, #0
7:
    bl .Liv_next
    cbz w0, 8f
    ldrb w10, [x9, #N_FLAGS]
    tbz w10, #4, 7b
    ldrb w10, [x9, #N_PREF]
    strb w10, [x9, #N_REG]
    b 7b
8:
    ldrh w9, [x21, #L_FAST]
    tbz w9, #FAST_VECTOR, 9f
    bl .Liv_vector_loop
9:
    add sp, sp, #16
    IR_LEAVE

// First access of loop x21 that shares the index and field w1 (N_A = data,
// N_B = length) of access w0 -> w0, the access itself when there is none
.Liv_same:
    IR_ENTER
    IR_NODE x20, x0
    mov w22, w1
    ldrh w23, [x20, #N_C]
    ldrh w24, [x20, x22]
    mov w0, #0
1:
    bl .Liv_next
    ldrb w10, [x9, #N_FLAGS]
    ldrh w12, [x9, #N_C]
    ldrh w13, [x9, x22]
    tbz w10, #3, 1b             // NF_INRANGE
    cmp w12, w23
    ccmp w13, w24, #0, eq
    b.ne 1b
    IR_LEAVE

// First and last index of every access against its length
.Liv_ranges:
    IR_ENTER
    mov w20, #0
1:
    mov w0, w20
    bl .Liv_next
    cbz w0, 9f
    mov w20, w0
    ldrb w10, [x9, #N_FLAGS]
    tbz w10, #3, 1b             // NF_INRANGE
    ldrh w22, [x9, #N_C]
    ldrh w23, [x9, #N_B]
    mov w1, #N_B
    bl .Liv_same
    cmp w0, w20
    b.ne 1b
    bl .Lie_room
    mov w0, w22
    mov w1, #FAST_DEPTH
    bl .Liv_coef
    mov x24, x0
    IR_NODE x9, x22
    IR_NODE x10, x23
    ldrb w22, [x9, #N_REG]
    ldrb w23, [x10, #N_REG]
    WORD w0, 0xEB00001F         // cmp first, length
    orr w0, w0, w22, lsl #5
    orr w0, w0, w23, lsl #16
    OUT
    mov w0, #2                  // hs
    mov w1, #1
    bl .Liv_branch
    cbz x24, 1b
    cmp x24, #0
    cset w25, lt
    cneg x24, x24, lt
    sub x9, x24, #1
    tst x24, x9
    b.ne 4f
    rbit x9, x24
    clz x9, x9
    WORD w0, 0x8B110010         // add or sub x16, first, x17, lsl #k
    orr w0, w0, w25, lsl #30
    orr w0, w0, w9, lsl #10
    orr w0, w0, w22, lsl #5
    OUT
    b 5f
4:
    mov w0, #16
    mov x1, x24
    bl .Lia_const
    WORD w0, 0x9B100230         // madd or msub x16, x17, x16, first
    orr w0, w0, w25, lsl #15
    orr w0, w0, w22, lsl #10
    OUT
5:
    WORD w0, 0xEB00021F         // cmp x16, length
    orr w0, w0, w23, lsl #16
    OUT
    mov w0, #2                  // hs
    mov w1, #1
    bl .Liv_branch
    b 1b
9:
    IR_LEAVE

// Is the loop long enough and free of overlaps? Then w1, the loop variable,
// moves on to what the vector loop leaves over, every access gets a pointer
// to the end of its vector elements in a register of mask x0, and x17
// becomes the distance to that end.
.Liv_vector_entry:
    IR_ENTER
    mov x24, x0
    mov w25, w1
    WORD w0, (0xF100023F | VECTOR_MIN << 10) // cmp x17, #VECTOR_MIN
    OUT
    mov w0, #3                  // lo
    mov w1, #0
    bl .Liv_branch
    mov w0, #1
    bl .Liv_overlaps
    // and x17, x17, #-(1 << VECTOR_SHIFT)
    WORD w0, (0x92400231 | (64 - VECTOR_SHIFT) << 16 | (63 - VECTOR_SHIFT) << 10)
    OUT
    mov w20, #0
1:
    mov w0, w20
    bl .Liv_next
    cbz w0, 3f
    mov w20, w0
    ldrb w10, [x9, #N_FLAGS]
    tbz w10, #3, 1b             // NF_INRANGE
    mov x22, x9
    mov w1, #N_A
    bl .Liv_same
    IR_NODE x9, x0
    ldrb w23, [x9, #N_PREF]
    cmp w0, w20
    b.ne 2f
    rbit x23, x24
    clz x23, x23
    sub x9, x24, #1
    and x24, x24, x9
    ldrh w9, [x22, #N_A]
    ldrh w10, [x22, #N_C]
    IR_NODE x9, x9
    IR_NODE x10, x10
    ldrb w9, [x9, #N_REG]
    ldrb w10, [x10, #N_REG]
    bl .Liv_scale
    mov w11, w0
    WORD w0, 0x8B000000         // add pointer, data, first index, lsl #scale
    orr w0, w0, w11, lsl #10
    orr w0, w0, w23
    orr w0, w0, w9, lsl #5
    orr w0, w0, w10, lsl #16
    OUT
    bl .Liv_scale
    mov w11, w0
    WORD w0, 0x8B110000         // add pointer, pointer, x17, lsl #scale
    orr w0, w0, w11, lsl #10
    orr w0, w0, w23
    orr w0, w0, w23, lsl #5
    OUT
2:
    strb w23, [x22, #N_PREF]
    b 1b
3:
    WORD w0, 0x8B110000         // add variable, variable, x17
    orr w0, w0, w25
    orr w0, w0, w25, lsl #5
    OUT
    bl .Liv_scale
    mov w9, w0
    WORD w0, 0xCB1103F1         // neg x17, x17, lsl #scale
    orr w0, w0, w9, lsl #10
    OUT
    IR_LEAVE

.Liv_vector_loop:
    IR_ENTER
    // Values from outside fill both halves of their register; the lower one
    // stays what it was
    mov w20, #0
1:
    mov w0, w20
    bl .Liv_next
    cbz w0, 3f
    mov w20, w0
    ldrb w10, [x9, #N_OP]
    cmp w10, #IR_LOAD
    b.eq 1b
    ldr x23, [x9, #N_A]
    bl .Lie_room
2:
    cbz x23, 1b
    and w0, w23, #0xFFFF
    lsr x23, x23, #16
    IR_NODE x9, x0
    ldrb w10, [x9, #N_TY]
    cmp w10, #IR_T_FP
    b.ne 2b
    IN_LOOP x9, x21
    b.ls 2b
    ldrb w10, [x9, #N_REG]
    WORD w0, 0x4E080400         // dup v.2d, v.d[0]
    orr w0, w0, w10
    orr w0, w0, w10, lsl #5
    OUT
    b 2b
3:
    mov w20, #0
    mov x22, x26
    mov w23, #((1 << VECTOR_SHIFT) / 2)
4:
    mov w0, w20
    bl .Liv_next
    cbz w0, 5f
    mov w20, w0
    ldrb w10, [x9, #N_TY]
    cmp w10, #IR_T_INT
    b.eq 4b                     // an index: the pointers replace it
    bl .Lie_room
    IR_NODE x0, x20
    ldrh w1, [x21, #L_FAST]
    bl .Liv_vector_node
    b 4b
5:
    mov w20, #0
    sub w23, w23, #1
    bl .Liv_scale
    mov w10, #2
    lsl w10, w10, w0
    WORD w0, 0x91000231         // add x17, x17, #(two elements); adds in the last copy
    orr w0, w0, w10, lsl #10
    cmp w23, #0
    cset w9, eq
    orr w0, w0, w9, lsl #29
    OUT
    cbnz w23, 4b
    sub x9, x22, x26
    asr x9, x9, #2
    WORD w0, 0x54000001         // b.ne
    bfi w0, w9, #5, #19
    OUT
    IR_LEAVE

// Node x0 on two elements of a loop with L_FAST = w1
.p2align 2
.Liv_words:
    .long 0x4E60D400, 0x4EE0D400, 0x6E60DC00, 0x6E60FC00 // fadd, fsub, fmul, fdiv
    .long 0x6EE1F800, 0x4E60CC00, 0x4EE0CC00            // fsqrt, fmla, fmls
    .long 0x6EE0F800, 0x4EE0F800                        // fneg, fabs
.Liv_vector_node:
    IR_ENTER
    mov x20, x0
    mov x21, x0
    str x1, [sp, #-16]!
    bl .Lia_regs
    ubfx w22, w0, #5, #5        // operands
    ubfx w23, w0, #16, #5
    ubfx w24, w0, #10, #5
    mov w25, w1                 // result
    ldr x21, [sp], #16          // L_FAST
    ldrb w9, [x20, #N_OP]
    cmp w9, #IR_LOAD
    ccmp w9, #IR_STORE, #4, ne
    b.eq 3f
    sub w10, w9, #IR_FADD
    adr x11, .Liv_words
    ldr w21, [x11, w10, uxtw #2]
    orr w21, w21, w22, lsl #5
    orr w21, w21, w23, lsl #16
    IS_ONE_OF w9, IR_FMADD, IR_FMSUB
    b.eq 1f
    orr w0, w21, w25
    OUT
    b 9f
1:
    // The multiply-add of a vector adds to its own result register
    cmp w22, w25
    ccmp w23, w25, #4, ne
    mov w20, #31
    csel w20, w20, w25, eq
    cmp w24, w25
    csel w20, w25, w20, eq
    mov w0, w20
    mov w1, w24
    bl .Liv_vector_move
    orr w0, w21, w20
    OUT
    mov w0, w25
    mov w1, w20
    bl .Liv_vector_move
    b 9f
3:
    ldrb w23, [x20, #N_PREF]
    cmp w9, #IR_LOAD
    b.ne 5f
    WORD w0, 0x3CF16800         // ldr q, [pointer, x17]
    tbz w21, #FAST_F32, 4f
    WORD w0, 0xFC716800         // ldr d, [pointer, x17]
4:
    orr w0, w0, w25
    orr w0, w0, w23, lsl #5
    OUT
    tbz w21, #FAST_F32, 9f
    WORD w0, 0x0E617800         // fcvtl v.2d, v.2s
    orr w0, w0, w25
    orr w0, w0, w25, lsl #5
    OUT
    b 9f
5:
    ldrh w9, [x20, #N_D]
    IR_NODE x9, x9
    ldrb w25, [x9, #N_REG]
    WORD w0, 0x3CB16800         // str q, [pointer, x17]
    tbz w21, #FAST_F32, 6f
    WORD w0, 0x0E61681F         // fcvtn v31.2s, v.2d
    orr w0, w0, w25, lsl #5
    OUT
    mov w25, #31
    WORD w0, 0xFC316800         // str d, [pointer, x17]
6:
    orr w0, w0, w25
    orr w0, w0, w23, lsl #5
    OUT
9:
    IR_LEAVE
// v(w1) -> v(w0)
.Liv_vector_move:
    cmp w0, w1
    b.eq 1f
    orr w0, w0, w1, lsl #5
    orr w0, w0, w1, lsl #16
    mov w1, #0x4EA00000
    movk w1, #0x1C00
    orr w0, w0, w1
    OUT
1:
    ret
