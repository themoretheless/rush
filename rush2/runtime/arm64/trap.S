// A failed check: the record of the failure and the list of callers.
//
// The cold code of a check is one instruction, bl _rt_trapped. Everything else about it stands in
// the tables of the image: what was checked, where in the source, and in which registers the operands are.
#include "rt.inc"

// All registers as they were at the check
#define CONTEXT_X 0
#define CONTEXT_SP 248
#define CONTEXT_D 256
#define CONTEXT_BYTES 512

// Where an operand is: kind + (number << 8), L_* in compiler/obj.r
#define PLACE_X 1
#define PLACE_W 2
#define PLACE_CONST 3
#define PLACE_STACK 4
#define PLACE_D 5
#define PLACE_S 6
#define PLACE_STACK_W 7
#define PLACE_STACK_D 8
#define PLACE_STACK_S 9

// Called by compiled code, only with bl. Does not return
FUNC rt_trapped
    sub sp, sp, #CONTEXT_BYTES
    stp x0, x1, [sp, #CONTEXT_X]
    stp x2, x3, [sp, #CONTEXT_X + 16]
    stp x4, x5, [sp, #CONTEXT_X + 32]
    stp x6, x7, [sp, #CONTEXT_X + 48]
    stp x8, x9, [sp, #CONTEXT_X + 64]
    stp x10, x11, [sp, #CONTEXT_X + 80]
    stp x12, x13, [sp, #CONTEXT_X + 96]
    stp x14, x15, [sp, #CONTEXT_X + 112]
    stp x16, x17, [sp, #CONTEXT_X + 128]
    stp x18, x19, [sp, #CONTEXT_X + 144]
    stp x20, x21, [sp, #CONTEXT_X + 160]
    stp x22, x23, [sp, #CONTEXT_X + 176]
    stp x24, x25, [sp, #CONTEXT_X + 192]
    stp x26, x27, [sp, #CONTEXT_X + 208]
    stp x28, x29, [sp, #CONTEXT_X + 224]
    str x30, [sp, #CONTEXT_X + 240]
    stp d0, d1, [sp, #CONTEXT_D]
    stp d2, d3, [sp, #CONTEXT_D + 16]
    stp d4, d5, [sp, #CONTEXT_D + 32]
    stp d6, d7, [sp, #CONTEXT_D + 48]
    stp d8, d9, [sp, #CONTEXT_D + 64]
    stp d10, d11, [sp, #CONTEXT_D + 80]
    stp d12, d13, [sp, #CONTEXT_D + 96]
    stp d14, d15, [sp, #CONTEXT_D + 112]
    stp d16, d17, [sp, #CONTEXT_D + 128]
    stp d18, d19, [sp, #CONTEXT_D + 144]
    stp d20, d21, [sp, #CONTEXT_D + 160]
    stp d22, d23, [sp, #CONTEXT_D + 176]
    stp d24, d25, [sp, #CONTEXT_D + 192]
    stp d26, d27, [sp, #CONTEXT_D + 208]
    stp d28, d29, [sp, #CONTEXT_D + 224]
    stp d30, d31, [sp, #CONTEXT_D + 240]
    add x9, sp, #CONTEXT_BYTES
    str x9, [sp, #CONTEXT_SP]
    mov x20, sp
    mov x21, x30
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x22, x19
    mov w9, #KIND_OTHER                 // what is known when there are no tables
    stp w9, wzr, [x22, #TRAP_KIND]
    stp xzr, xzr, [x22, #TRAP_SITE]
    stp xzr, x21, [x22, #TRAP_RIGHT]
    str wzr, [x22, #TRAP_TEXT_BYTES]
    mov x26, #0                         // first caller, when the function has no frame record
    mov x0, x21
    bl _rt__image_find
    cbz x0, 1f
    mov x23, x0
    sub x3, x21, x1
    ldp w1, w9, [x23, #INFO_TRAPS]
    add x0, x23, x9
    mov w2, #TRAP_ROW_BYTES
    mov x24, x3
    bl _rt__row_find
    cbz x0, 1f
    ldp w9, w10, [x0]                   // offset, site + (leaf << 31)
    cmp w9, w24
    b.ne 1f
    ldp w24, w25, [x0, #8]              // places of the operands
    tst w10, #0x80000000
    ldr x9, [x20, #CONTEXT_X + 8 * 16]
    csel x26, x9, xzr, ne
    and w10, w10, #0x7FFFFFFF
    ldp w11, w9, [x23, #INFO_SITES]
    cmp w10, w11
    b.hs 1f
    add x9, x23, x9
    add x9, x9, x10, lsl #5             // SITE_ROW_BYTES
    ldrh w10, [x9, #SITE_KIND]
    str w10, [x22, #TRAP_KIND]
    str x9, [x22, #TRAP_SITE]
    mov w0, w24
    bl Loperand
    str x0, [x22, #TRAP_LEFT]
    mov w24, w1
    mov w0, w25
    bl Loperand
    str x0, [x22, #TRAP_RIGHT]
    orr w9, w24, w1, lsl #4
    str w9, [x22, #TRAP_FORMS]
1:  mov x0, x22
    mov x1, x26
    mov x2, x29
    mov x3, x19
    mov w4, #0
    bl _rt__trace
    mov x0, x19
    b _rt__unwind

// w0 = place of an operand, x20 = the registers -> x0 = value, w1 = its form
LOCAL Loperand
    and w9, w0, #0xFF
    lsr w10, w0, #8
    cmp w9, #PLACE_CONST
    b.eq 3f
    cmp w9, #PLACE_W
    b.hi 4f
    cbz w9, 9f
    mov w1, #FORM_SIGNED
    cmp w10, #31                        // the zero register
    b.hs 2f
    ldr x0, [x20, w10, uxtw #3]
    cmp w9, #PLACE_W
    b.ne 1f
    sxtw x0, w0
1:  ret
2:  mov x0, #0
    ret
3:  sbfx x0, x0, #8, #24
    mov w1, #FORM_SIGNED
    ret
4:  cmp w9, #PLACE_D
    b.eq 5f
    cmp w9, #PLACE_S
    b.eq 5f
    add x11, x20, #CONTEXT_BYTES        // sp at the check
    add x11, x11, x10
    cmp w9, #PLACE_STACK
    b.eq 6f
    cmp w9, #PLACE_STACK_W
    b.eq 7f
    b 8f
5:  add x11, x20, #CONTEXT_D
    add x11, x11, x10, lsl #3
    cmp w10, #31
    b.hi 9f
    b 8f
6:  ldr x0, [x11]
    mov w1, #FORM_SIGNED
    ret
7:  ldrsw x0, [x11]
    mov w1, #FORM_SIGNED
    ret
    // Floats: kinds with an odd distance have 32 bits
8:  mov w1, #FORM_FLOAT
    cmp w9, #PLACE_S
    b.eq 1f
    cmp w9, #PLACE_STACK_S
    b.eq 1f
    cmp w9, #PLACE_STACK_S
    b.hi 9f
    ldr x0, [x11]
    ret
1:  ldr s0, [x11]
    fcvt d0, s0
    fmov x0, d0
    ret
9:  mov x0, #0
    mov w1, #FORM_NONE
    ret

// A routine of the runtime cannot do what compiled code asked for. x0 = kind, x1 = left, x2 = right
// value, w3 = their forms; x29 = the frame record of the routine: the first return address in a
// known image is the place of the failure. Does not return
INNER rt__raise
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov w23, w3
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x24, x19
    stp w20, w23, [x24, #TRAP_KIND]
    stp xzr, x21, [x24, #TRAP_SITE]
    stp x22, xzr, [x24, #TRAP_RIGHT]
    str wzr, [x24, #TRAP_TEXT_BYTES]
    mov x0, x24
    mov x1, #0
    mov x2, x29
    mov x3, x19
    mov w4, #0
    bl _rt__trace
    mov x0, x19
    b _rt__unwind

// x0 = C string: the calling task fails with this text. Does not return
INNER rt__raise_text
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _strlen
    mov x1, x0
    ldr x0, [sp, #16]
    b _rt_panic

// rt_panic(text, bytes): the calling task fails with this text, cut to TRAP_TEXT_MAX bytes. Does not return
FUNC rt_panic
    ENTER_6
    mov x20, x0
    mov x21, x1
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x22, x19
    mov w9, #KIND_OTHER
    stp w9, wzr, [x22, #TRAP_KIND]
    stp xzr, xzr, [x22, #TRAP_SITE]
    stp xzr, xzr, [x22, #TRAP_RIGHT]
    mov x0, x20
    mov x1, x21
    mov x2, #TRAP_TEXT_MAX
    bl _rt__text_cut
    str w0, [x22, #TRAP_TEXT_BYTES]
    mov x2, x0
    add x0, x22, #TRAP_TEXT
    mov x1, x20
    bl _memcpy
    b Lraised

// rt_fail(site, left, right): as a failed check with this row of an information block; for checks that ran
// somewhere else, on the GPU. The row may stand in a small block of its own (SITE_BLOCK). Does not return
FUNC rt_fail
    ENTER_6
    mov x20, x0
    mov x21, x1
    mov x22, x2
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x9, x19
    ldrh w10, [x20, #SITE_KIND]
    mov w11, #FORM_SIGNED + (FORM_SIGNED << 4)
    stp w10, w11, [x9, #TRAP_KIND]
    ldr w10, [x20, #SITE_BLOCK]
    cmp w10, #0
    cinc x20, x20, ne
    stp x20, x21, [x9, #TRAP_SITE]
    stp x22, xzr, [x9, #TRAP_RIGHT]
    str wzr, [x9, #TRAP_TEXT_BYTES]
    mov x22, x9
    // continues

// x19 = thread, x22 = record
LOCAL Lraised
    mov x0, x22
    mov x1, #0
    mov x2, x29
    mov x3, x19
    mov w4, #0
    bl _rt__trace
    mov x0, x19
    b _rt__unwind

// The calling task is failing already, but this failed before it: a kernel that was launched earlier. x0 = row of its site,
// x1, x2 = operands. The record says that instead; what called what stays
INNER rt__fail_instead
    ENTER_6
    mov x20, x0
    mov x21, x1
    mov x22, x2
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x9, x19
    ldrh w10, [x20, #SITE_KIND]
    mov w11, #FORM_SIGNED + (FORM_SIGNED << 4)
    stp w10, w11, [x9, #TRAP_KIND]
    ldr w10, [x20, #SITE_BLOCK]
    cmp w10, #0
    cinc x20, x20, ne
    stp x20, x21, [x9, #TRAP_SITE]
    str x22, [x9, #TRAP_RIGHT]
    str wzr, [x9, #TRAP_TEXT_BYTES]
    LEAVE_6
    ret

// rt_trap_pass(trap): the calling task fails with the record of another one, the task it waited for.
// Does not return
FUNC rt_trap_pass
    ENTER_6
    mov x20, x0
    bl _rt__thread
    mov x19, x0
    TRAP_RECORD x0, x19
    mov x1, x20
    mov x2, #TRAP_BYTES
    bl _memmove
    mov x0, x19
    b _rt__unwind

// ---- callers --------------------------------------------------------------------------------------

// Walks the frame records up to the run frame and notes return addresses in known images. The
// others belong to the runtime and to C functions between compiled ones. Nothing in the chain is
// believed: a record has to lie further out than the one before, inside of the same stack.
// Safe in signal handlers.
// x0 = record; TRAP_PC = 0: the first address is the place of the failure, not a caller
// x1 = return address that comes before all records, 0 = none
// x2 = innermost frame record, x3 = record of the thread, w4 = callers the record has already
INNER rt__trace
    ENTER_10
    mov x19, x0
    mov x20, x2
    mov w21, w4                         // callers so far
    mov x22, #0                         // the record before
    ldr x24, [x3, #THREAD_RUN]
    ldr x23, [x3, #THREAD_STACK_HIGH]
    sub x9, x2, x3
    cmp x9, #THREAD_BYTES
    b.hs 1f
    add x23, x3, #THREAD_BYTES          // it cleans up on its other stack
1:  sub x23, x23, #16
    mov x25, #1                         // borders of the image found last: none
    mov x26, #0
    mov x0, x1
    cbnz x0, 3f
2:  cmp x20, x24
    b.eq 7f
    tst x20, #7
    b.ne 7f
    cmp x20, x22
    b.ls 7f
    cmp x20, x23
    b.hi 7f
    mov x22, x20
    ldp x20, x0, [x22]
3:  cmp x0, x25
    ccmp x0, x26, #2, hi
    b.ls 4f
    mov x27, x0
    bl _rt__image_find
    cbz x0, 2b
    mov x25, x1
    mov x26, x2
    mov x0, x27
4:  ldr x9, [x19, #TRAP_PC]
    cbnz x9, 5f
    str x0, [x19, #TRAP_PC]
    b 2b
5:  sub x9, x21, #TRAP_INNER
    and x9, x9, #TRAP_OUTER - 1
    add x9, x9, #TRAP_INNER
    cmp x21, #TRAP_INNER
    csel x9, x21, x9, lo
    add x10, x19, #TRAP_CALLERS
    str x0, [x10, x9, lsl #3]
    add x21, x21, #1
    b 2b
7:  str w21, [x19, #TRAP_DEPTH]
    LEAVE_10
    ret

// x0 = record of a failure nobody handles: writes the message and ends the process
INNER rt__trap_exit
    ENTER_6
    mov x19, x0
    bl _rt_flush
    mov x0, x19
    bl _rt__trap_print
    mov w0, #FAILED_STATUS
    bl __exit

// x0 = record: writes the message to standard error
INNER rt__trap_print
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #MESSAGE_BYTES
    mov x1, sp
    mov x2, #MESSAGE_BYTES
    bl _rt_trap_text
    mov x1, x0
    mov x0, sp
    bl _rt_err
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
