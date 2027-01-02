// What macOS does in a way of its own, below the files of the runtime: errors, sleeping, memory, threads, facts about
// the machine. linux.S has the same routines for Linux. See os.inc.
#include "rt.inc"

#ifndef __ELF__

#define ERR_INTR 4
#define ERR_IO 5
#define ERR_NOMEM 12
#define ERR_FAULT 14
#define ERR_TIMEDOUT 60
#define CLOCK_ABSOLUTE 32               // OS_CLOCK_MACH_ABSOLUTE_TIME
#define USER_INITIATED 0x19

#define VM_ANYWHERE 1
#define VM_TAG 0xF0000000               // shown by vmmap as "app-specific tag 1"
#define READ_WRITE 3
#define INHERIT_COPY 1

#define THREAD_FACTS 3                  // THREAD_BASIC_INFO
#define FACTS_WORDS 10
#define FACTS_STATE 24
#define FACTS_BYTES 40
#define FACTS_BLOCKED 3                 // TH_STATE_WAITING

#define COUNTS_TOTAL 1                  // thread_selfcounts: instructions and cycles on all cores
#define ANY_LIBRARY -2                  // RTLD_DEFAULT

ZEROS Lcounts_fn, 8, 3
ZEROS Lmost, 8, 3                      // bytes the program may use, 0 = not known yet
ZEROS Lused, 8, 3                      // bytes that were in use before the program began (rt_memory_start)

TEXTS
Lfast_cores:
    .asciz "hw.perflevel0.logicalcpu"
Lslow_cores:
    .asciz "hw.perflevel1.logicalcpu"
Lall_cores:
    .asciz "hw.logicalcpu"
Lsme:
    .asciz "hw.optional.arm.FEAT_SME"
Lmemory:
    .asciz "hw.memsize"
Lmost_name:
    .asciz "RUSH_MEMORY_MB"
Lcounts_name:
    .asciz "thread_selfcounts"
Lt_short:
    .asciz "%.*g"

// ---- errors ----------------------------------------------------------------------------------------

// -> x0 = minus the number of the last error of this thread
INNER rt__errno
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl ___error
    ldrsw x0, [x0]
    neg x0, x0
    mov x9, #-ERR_IO
    cmp x0, #0
    csel x0, x9, x0, ge                 // a failure without a number is still one
    ldp x29, x30, [sp], #16
    ret

// w0 = number of an error, x1 = area, x2 = its bytes: what the system says about it, as a C string
INNER rt__error_words
    b _strerror_r

// ---- sleeping --------------------------------------------------------------------------------------

// x0 = address of 32 bits, w1 = value they had, x2 = nanoseconds, negative = no limit -> 1: time is over,
// 0: something else happened
INNER rt__sleep
    ENTER_6
    mov x19, x0
    mov w20, w1
    mov x21, x2
    mov x23, x2
    tbnz x21, #63, 5f
    cbz x21, 6f
    bl _rt_now
    mov x22, x0
5:  mov x0, x19
    mov w1, w20
    mov x5, x23
    mov x2, #4
    mov w3, #0
    tbnz x5, #63, 1f
    mov w4, #CLOCK_ABSOLUTE
    bl _os_sync_wait_on_address_with_timeout
    b 2f
1:  bl _os_sync_wait_on_address
2:  tbz w0, #31, 3f
    bl ___error
    ldr w9, [x0]
    cmp w9, #ERR_TIMEDOUT
    b.eq 6f
    // A transient kernel failure (including copyin on a valid page
    // after fork) is not a wake. Fault the word in here, recheck the
    // cancellation flag, and keep the original time budget. A successful
    // wake still returns immediately even if the word has not changed.
    cmp w9, #ERR_INTR
    ccmp w9, #ERR_FAULT, #4, ne
    ccmp w9, #ERR_NOMEM, #4, ne
    b.ne 3f
    bl _sched_yield
    ldar w9, [x19]
    cmp w9, w20
    b.ne 3f
    bl _rt_cancelled
    cbnz w0, 3f
    tbnz x21, #63, 5b
    bl _rt_now
    sub x9, x0, x22
    subs x23, x21, x9
    b.hi 5b
6:  mov x0, #1
    b 4f
3:  mov x0, #0
4:  LEAVE_6
    ret

// ---- memory -----------------------------------------------------------------------------------------

// x0 = bytes, x1 = alignment -> address of fresh zero memory, 0 = the system has none
INNER rt__map
    movz w4, #(VM_TAG >> 16), lsl #16
    orr w4, w4, #VM_ANYWHERE
    sub x3, x1, #1
    mov x1, #0
    b Lmap

// x0 = bytes, x1 = address where they have to begin -> that address, 0 = something is there already
INNER rt__map_at
    movz w4, #(VM_TAG >> 16), lsl #16
    mov x3, #0
    // continues

// x0 = bytes, x1 = address, x3 = mask of the alignment, w4 = flags
LOCAL Lmap
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x3, x4, [sp, #32]
    bl Lroom
    cbz x0, 1f
    ldp x0, x1, [sp, #16]
    ldp x3, x4, [sp, #32]
    bl Lmap_now
1:  ldp x29, x30, [sp], #48
    ret

// x0 = bytes -> 1 = the program may have them. A program that takes memory without end must not take the machine
// with it: what it uses may not pass a limit, RUSH_MEMORY_MB in the environment, otherwise three quarters of the memory
// of the machine. The system is asked for the use each time, because pages that were never touched do not count
LOCAL Lroom
    sub sp, sp, #240
    stp x29, x30, [sp, #208]
    stp x19, x20, [sp, #224]
    add x29, sp, #208
    mov x19, x0
    ADDRESS x20, Lmost
    ldr x9, [x20]
    cbnz x9, 3f
    ADDRESS x0, Lmost_name
    bl _getenv
    cbz x0, 1f
    mov x1, #0
    mov w2, #10
    bl _strtoull
    lsl x9, x0, #20
    cbnz x9, 2f
    // The first thread already queried physical memory. A map may also
    // precede thread setup, so keep the system query for that path.
1:  ADDRESS x0, _rt__machine
    ldr x0, [x0, #MACHINE_MEMORY]
    cbnz x0, 4f
    ADDRESS x0, Lmemory
    bl _rt__machine_fact
4:  lsr x9, x0, #2
    add x9, x9, x9, lsl #1
    mov x10, #0xC0000000                // while the compiler is young: at most 3 GiB
    cmp x9, x10
    csel x9, x9, x10, lo
2:  str x9, [x20]
3:  bl _getpid
    mov w1, #0
    mov x2, sp
    str xzr, [sp, #72]
    bl _proc_pid_rusage
    ldr x9, [sp, #72]                   // ri_phys_footprint
    ADDRESS x10, Lused
    ldr x10, [x10]
    subs x9, x9, x10                    // what the compiler had taken in the same process does not count
    csel x9, x9, xzr, hs
    ldr x10, [x20]
    adds x9, x9, x19
    ccmp x9, x10, #2, cc
    cset x0, ls
    ldp x19, x20, [sp, #224]
    ldp x29, x30, [sp, #208]
    add sp, sp, #240
    ret

// rt_memory_start(): the program begins here. `rush run` compiles in the same process, and its memory is not that of the program
FUNC rt_memory_start
    sub sp, sp, #224
    stp x29, x30, [sp, #208]
    add x29, sp, #208
    bl _getpid
    mov w1, #0
    mov x2, sp
    str xzr, [sp, #72]
    bl _proc_pid_rusage
    ldr x9, [sp, #72]
    ADDRESS x10, Lused
    str x9, [x10]
    ldp x29, x30, [sp, #208]
    add sp, sp, #224
    ret

LOCAL Lmap_now
    sub sp, sp, #48
    stp x29, x30, [sp, #32]
    add x29, sp, #32
    str x1, [sp, #16]
    mov x2, x0
    add x1, sp, #16
    mov w9, #READ_WRITE
    stp w9, w9, [sp]
    mov w9, #INHERIT_COPY
    str w9, [sp, #8]
    mov w5, #0                          // no memory object
    mov x6, #0
    mov w7, #0
    adrp x8, _mach_task_self_@GOTPAGE
    ldr x8, [x8, _mach_task_self_@GOTPAGEOFF]
    ldr w0, [x8]
    bl _mach_vm_map
    ldr x9, [sp, #16]
    cmp w0, #0
    csel x0, x9, xzr, eq
    ldp x29, x30, [sp, #32]
    add sp, sp, #48
    ret

// rt_code_flush(address, bytes): instructions were written there, the processor has to read them anew
FUNC rt_code_flush
    b _sys_icache_invalidate

// ---- facts about the machine ------------------------------------------------------------------------

// x0 = name -> value, 0 = the system does not know it
INNER rt__machine_fact
    sub sp, sp, #32
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    mov x9, #8
    stp xzr, x9, [sp]                   // the value may have 32 bits only: the rest stays zero
    mov x1, sp
    add x2, sp, #8
    mov x3, #0
    mov x4, #0
    bl _sysctlbyname
    ldr x9, [sp]
    cmp w0, #0
    csel x0, x9, xzr, eq
    ldp x29, x30, [sp, #16]
    add sp, sp, #32
    ret

.macro FACT name
    ADDRESS x0, \name
    bl _rt__machine_fact
.endm

// Fills _rt__machine
INNER rt__machine_facts
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    ADDRESS x19, _rt__machine
    FACT Lfast_cores
    mov x20, x0
    cbnz x0, 1f
    FACT Lall_cores
    cmp x0, #1
    csinc x20, x0, xzr, hs              // at least the one we run on
1:  FACT Lslow_cores
    stp w20, w0, [x19, #MACHINE_FAST]
    FACT Lsme
    str w0, [x19, #MACHINE_SME]
    FACT Lmemory
    str x0, [x19, #MACHINE_MEMORY]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// -> x0 = 1: the register that ON_SLOW_CORE of par.S reads has the number of the core
INNER rt__core_known
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str xzr, [sp, #16]
    add x0, sp, #16
    bl _pthread_cpu_number_np
    ldr x9, [sp, #16]
    mrs x10, TPIDR_EL0
    and x10, x10, #0xFFF
    cmp x9, x10
    cset x0, eq
    ldp x29, x30, [sp], #32
    ret

// ---- threads ---------------------------------------------------------------------------------------------

// -> x0, x1 = lowest address and end of the stack of this thread
INNER rt__stack_bounds
    ENTER_6
    bl _pthread_self
    mov x19, x0
    bl _pthread_get_stackaddr_np
    mov x20, x0
    mov x0, x19
    bl _pthread_get_stacksize_np
    sub x0, x20, x0
    mov x1, x20
    LEAVE_6
    ret

// x0 = attributes of a thread that will be started: it works for somebody who waits -> w0 = 0
INNER rt__attr_eager
    mov w1, #USER_INITIATED
    mov w2, #0
    b _pthread_attr_set_qos_class_np

// -> w0 = 1: we know all threads of the process, and all but this one are blocked
INNER rt__others_blocked
    ENTER_10
    sub sp, sp, #FACTS_BYTES + 24
#define FRAME_LIST FACTS_BYTES
#define FRAME_COUNT (FACTS_BYTES + 8)
#define FRAME_WORDS (FACTS_BYTES + 12)
    adrp x19, _mach_task_self_@GOTPAGE
    ldr x19, [x19, _mach_task_self_@GOTPAGEOFF]
    ldr w19, [x19]
    mov w0, w19
    add x1, sp, #FRAME_LIST
    add x2, sp, #FRAME_COUNT
    bl _task_threads
    mov w22, #0                         // the answer
    cbnz w0, 5f
    ldr x20, [sp, #FRAME_LIST]
    ldr w21, [sp, #FRAME_COUNT]
    ADDRESS x9, _rt__threads
    ldr w9, [x9, #THREADS_COUNT]
    cmp w9, w21
    cset w22, eq
    bl _pthread_self
    bl _pthread_mach_thread_np
    mov w23, w0
    mov w24, #0
1:  cmp w24, w21
    b.hs 4f
    ldr w25, [x20, w24, uxtw #2]
    add w24, w24, #1
    cbz w22, 3f
    cmp w25, w23
    b.eq 3f
    mov w9, #FACTS_WORDS
    str w9, [sp, #FRAME_WORDS]
    mov w0, w25
    mov w1, #THREAD_FACTS
    mov x2, sp
    add x3, sp, #FRAME_WORDS
    bl _thread_info
    ldr w9, [sp, #FACTS_STATE]
    cmp w0, #0
    ccmp w9, #FACTS_BLOCKED, #0, eq
    cset w22, eq
3:  mov w0, w19                         // the list came with a right to each thread
    mov w1, w25
    bl _mach_port_deallocate
    b 1b
4:  mov w0, w19
    mov x1, x20
    lsl x2, x21, #2
    bl _mach_vm_deallocate
5:  mov w0, w22
    add sp, sp, #FACTS_BYTES + 24
    LEAVE_10
    ret

// ---- time ----------------------------------------------------------------------------------------------------

// rt_cycles() -> cycles this thread has used, 0 = the machine does not tell (virtual machines). The routine of
// the system is not part of its public interface, so it is looked up when it is needed
FUNC rt_cycles
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    ADDRESS x9, Lcounts_fn
    ldr x9, [x9]
    cbnz x9, 1f
    mov x0, #ANY_LIBRARY
    ADDRESS x1, Lcounts_name
    bl _dlsym
    cbz x0, 2f
    ADDRESS x9, Lcounts_fn
    str x0, [x9]
    mov x9, x0
1:  mov w0, #COUNTS_TOTAL
    add x1, sp, #16
    stp xzr, xzr, [x1]
    mov x2, #16
    blr x9
    cbnz w0, 2f
    ldr x0, [sp, #24]
    ldp x29, x30, [sp], #48
    ret
2:  mov x0, #0
    ldp x29, x30, [sp], #48
    ret

// ---- texts of floats ---------------------------------------------------------------------------------------------

// x0 = buffer, x1 = its bytes, w2 = digits, x3 = bits of a float: as %g of C with a point, whatever the locale is
INNER rt__float_text
    sub sp, sp, #32
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    stp x2, x3, [sp]                    // a variable number of arguments: they are on the stack
    mov x2, #0                          // the locale C
    ADDRESS x3, Lt_short
    bl _snprintf_l
    ldp x29, x30, [sp, #16]
    add sp, sp, #32
    ret

// x0 = C string -> d0 = the number it says, with a point
INNER rt__float_read
    mov x1, #0
    mov x2, #0
    b _strtod_l

#endif
