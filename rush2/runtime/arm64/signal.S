// Faults of the machine: stack overflow and stray addresses.
//
// The handler runs on a stack of its own. It calls nothing but routines of these files that take no lock, so it
// is safe wherever the fault happened.
//
// A stack overflow is a failed check like others: the handler fills the record of the failure, as rt_trapped
// does, and changes the interrupted context: when it returns, the thread goes on in rt__unwind. That is
// possible only when no lock is held where it happened:
//   - in compiled code, and in a C function compiled code has called that has called nothing itself;
//   - in the runtime: whoever takes a lock has touched the stack below before.
// Inside of the C library the process has to end.
//
// Every other fault means that a rule of the language is broken already. If Rush code is involved there is a
// message; then the handler that was there before us decides, usually the process ends.
#include "rt.inc"

#define SIGNAL_ILL 4
#define SIGNAL_TRAP 5
#define SIGNAL_FPE 8
#define SIGNAL_SEGV 11
#define SIGNALS 32

#define GUARD_REACH 0x100000            // so far below the end of a stack it is the stack that overflowed
#define PROLOGUE_BYTES 64               // no function needs more until its frame record stands
#define SMSTOP .inst 0xD503467F

ZEROS Lformer, ACTION_BYTES * SIGNALS, 3

TEXTS
Lrescue_text:
    .asciz "fatal: stack overflow while the memory of a failed task was given back\n"

// Called once, before any other thread uses the runtime
INNER rt__signals_setup
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    sub sp, sp, #ACTION_ROOM
    ACTION_CLEAR
    ADDRESS x9, Lon_fault
    str x9, [sp, #ACTION_FN]
    // Asynchronous signals wait; a fault in the handler itself must come through
    NUMBER x10, ASYNC_SIGNALS
    MASK_STORE 10, sp, ACTION_MASK
    NUMBER w11, ONSTACK + SIGINFO + NODEFER
    str w11, [sp, #ACTION_FLAGS]
    mov w19, #(1 << SIGNAL_ILL) + (1 << SIGNAL_TRAP) + (1 << SIGNAL_FPE) + (1 << SIGNAL_BUS) + (1 << SIGNAL_SEGV)
1:  rbit w0, w19
    clz w0, w0                          // the lowest signal of the set
    ADDRESS x2, Lformer
    mov w9, #ACTION_BYTES
    umaddl x2, w0, w9, x2
    mov x1, sp
    bl _sigaction
    cbnz w0, 2f
    sub w9, w19, #1
    ands w19, w19, w9
    b.ne 1b
2:  mov sp, x29                         // without a handler faults end the process: that is safe
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = signal, x1 = siginfo_t, x2 = ucontext_t
LOCAL Lon_fault
    ADDRESS x9, _rt__machine
    ldr w9, [x9, #MACHINE_SME]
    cbz w9, 1f
    SMSTOP                              // the code that was interrupted may have been in streaming mode
1:  ENTER_10
    mov x19, x0
    mov x20, x1
    mov x21, x2
    CONTEXT_REGISTERS x22, x2
    THREAD x23, x9, Lformer_handler
    ldr x24, [x20, #INFO_ADDRESS]
    ldr x25, [x22, #MACHINE_PC]
    bl Lis_overflow
    mov w26, w0                         // 1 = the stack overflowed
    bl Lcaller
    mov x27, x0                         // caller that has no frame record, 0 = none
    add x0, x25, #1
    bl _rt__image_find
    cbz x0, 2f
    // Compiled code: it is the place of the failure. The register for the return address says something
    // only in the first instructions of a function
    bl Lat_start
    cmp x0, #0
    csel x27, x27, xzr, ne
    add x1, x25, #1                     // the tables speak of the address behind an instruction
    cbnz w26, 4f
    b 5f
2:  mov x1, #0                          // the place is the call in compiled code, the first caller we meet
    cbz w26, 3f
    bl Lin_runtime
    mov x1, #0
    cbnz x0, 4f
    ldr x0, [x22, #MACHINE_LR]          // a C function that has called nothing
    bl _rt__image_find
    mov x1, #0
    cbnz x0, 4f
3:  ldr x9, [x23, #THREAD_RUN]
    cbz x9, Lformer_handler             // no Rush code is involved
    // The process ends
5:  bl Lrecord
    mov x0, x28
    cbz w26, 6f
    b _rt__trap_exit
6:  bl _rt__trap_print
    b Lformer_handler
    // The thread goes on in rt__unwind when the handler returns
4:  bl Lrecord
    ADDRESS x9, Lland
    str x9, [x22, #MACHINE_PC]
    str x23, [x22, #MACHINE_X0]
    ldr x9, [x22, #MACHINE_SP]
    and x9, x9, #-16
    str x9, [x22, #MACHINE_SP]
    LEAVE_10
    ret

// Not ours. The former handler decides; if there was none, the fault happens again and ends the process.
// x19..x21 = what the handler was called with
LOCAL Lformer_handler
    ADDRESS x9, Lformer
    mov w10, #ACTION_BYTES
    umaddl x9, w19, w10, x9
    ldr x9, [x9, #ACTION_FN]
    cmp x9, #1                          // 0 = the default, 1 = ignore, which means nothing for a fault
    b.ls 1f
    mov x0, x19
    mov x1, x20
    mov x2, x21
    blr x9
    LEAVE_10
    ret
1:  sub sp, sp, #ACTION_ROOM
    ACTION_CLEAR
    mov x0, x19
    mov x1, sp
    mov x2, #0
    bl _sigaction
    add sp, sp, #ACTION_ROOM
    cbz w0, 2f
    bl _abort
2:  LEAVE_10
    ret

// The interrupted thread arrives here. x0 = its record
LOCAL Lland
    ADDRESS x9, _rt__machine
    ldr w9, [x9, #MACHINE_SME]
    cbz w9, 1f
    SMSTOP
1:  b _rt__unwind

// ---- questions about the fault: w19 = signal, x22 = registers, x23 = thread, x24 = address, x25 = pc -----

// -> w0 = 1: the address is right below the stack
LOCAL Lis_overflow
    mov w0, #0
    cmp w19, #SIGNAL_BUS
    ccmp w19, #SIGNAL_SEGV, #4, ne
    b.ne 1f
    add x9, x23, #THREAD_GUARD_2
    sub x9, x24, x9
    cmp x9, #PAGE_BYTES
    b.lo 2f                             // the stack for clean-up
    ldr x9, [x23, #THREAD_STACK_LOW]
    sub x9, x9, #GUARD_REACH
    sub x9, x24, x9
    cmp x9, #GUARD_REACH
    cset w0, lo
1:  ret
2:  ADDRESS x0, Lrescue_text
    b _rt__fatal

// -> x0 = return address in the register for it, 0 = the innermost frame record has the same
LOCAL Lcaller
    ldr x0, [x22, #MACHINE_LR]
    ldr x9, [x22, #MACHINE_FP]
    tst x9, #7
    b.ne 1f
    ldp x10, x11, [x23, #THREAD_STACK_LOW]
    sub x12, x9, x10
    sub x11, x11, x10
    sub x11, x11, #16
    cmp x12, x11
    b.hi 1f
    ldr x9, [x9, #8]
    cmp x9, x0
    csel x0, x0, xzr, ne
1:  ret

// x0 = information block of the image pc is in, x1 = first byte of its code -> x0 = 1: pc is among the first
// instructions of a function
LOCAL Lat_start
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub x13, x25, x1
    ldp w1, w9, [x0, #INFO_FUNCTIONS]
    add x0, x0, x9
    mov w2, #FUNCTION_ROW_BYTES
    mov w3, w13
    bl _rt__row_find
    cbz x0, 1f
    ldr w9, [x0]
    sub w9, w13, w9
    cmp w9, #PROLOGUE_BYTES
    cset x0, lo
1:  ldp x29, x30, [sp], #16
    ret

// -> x0 = 1: pc is in the runtime
LOCAL Lin_runtime
    CODE_BORDERS x9, x10
    cmp x25, x9
    ccmp x25, x10, #2, hs
    cset x0, lo
    ret

// Fills the record of the failure. x1 = the place or 0, w26 = 1 stack overflow, x27 = first caller
// -> x28 = record
LOCAL Lrecord
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    TRAP_RECORD x28, x23
    mov w9, #KIND_FAULT
    mov w10, #FORM_ADDRESS
    cmp w19, #SIGNAL_BUS
    ccmp w19, #SIGNAL_SEGV, #4, ne
    csel w10, w10, wzr, eq              // the other signals have no address
    cbz w26, 1f
    mov w9, #KIND_STACK
    mov w10, #FORM_NONE
1:  stp w9, w10, [x28, #TRAP_KIND]
    stp xzr, x24, [x28, #TRAP_SITE]
    stp xzr, x1, [x28, #TRAP_RIGHT]
    str wzr, [x28, #TRAP_TEXT_BYTES]
    mov x0, x28
    mov x1, x27
    ldr x2, [x22, #MACHINE_FP]
    mov x3, x23
    mov w4, #0
    bl _rt__trace
    ldp x29, x30, [sp], #16
    ret

// ---- streaming mode ----------------------------------------------------------------------------------------

// rt_signals_block(save): no asynchronous signal reaches this thread until rt_signals_restore(save).
// save = 8 bytes. A handler would destroy the wide registers of a streaming section
FUNC rt_signals_block
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str xzr, [x0]
    mov x2, x0
    NUMBER x9, ASYNC_SIGNALS
    str x9, [sp, #16]
    add x1, sp, #16
    mov w0, #MASK_ADD
    bl _pthread_sigmask
    ldp x29, x30, [sp], #32
    ret

FUNC rt_signals_restore
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #MASK_SET
    mov x2, #0
    bl _pthread_sigmask
    ldp x29, x30, [sp], #16
    ret
