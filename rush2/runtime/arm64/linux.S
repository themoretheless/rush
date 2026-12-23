// What Linux does in a way of its own, below the files of the runtime: errors, sleeping, locks, memory, threads, facts
// about the machine. macos.S has the same routines for macOS. See os.inc.
//
// Calls of the kernel are made directly where the C library has no function for them or has it only in newer versions.
// Their numbers and forms never change. A program needs nothing that glibc 2.17 does not have, the first one for ARM64.
#include "rt.inc"

#ifdef __ELF__

#define SYS_OPENAT 56
#define SYS_CLOSE 57
#define SYS_GETDENTS64 61
#define SYS_READ 63
#define SYS_FUTEX 98
#define SYS_SCHED_GETAFFINITY 123
#define SYS_GETTID 178
#define SYS_SYSINFO 179
#define SYS_GETRANDOM 278

#define ERR_IO 5
#define LINUX_EINTR 4
#define LINUX_ETIMEDOUT 110
#define HERE -100                       // AT_FDCWD
#define READ_ONLY 0x80000               // O_RDONLY | O_CLOEXEC

#define FUTEX_WAIT 0x80                 // for the threads of this process only
#define FUTEX_WAKE 0x81

#define READ_WRITE 3
#define MAP_FRESH 0x22                  // MAP_PRIVATE | MAP_ANONYMOUS
#define MAP_NOT_OVER 0x100000           // MAP_FIXED_NOREPLACE

#define AT_HWCAP 16
#define AT_HWCAP2 26
#define HWCAP2_SME_BIT 23
// What the generated code and the kernels use without asking: FP ASIMD AES PMULL SHA2 CRC32 ATOMICS ASIMDDP
#define HWCAP_NEEDED 0x1001DB
#define ONLINE 84                       // _SC_NPROCESSORS_ONLN
#define LC_ALL_MASK 8127

// The record of this thread: macro THREAD
.section .tbss,"awT",@nobits
.p2align 3
.type _rt__own, %tls_object
.globl _rt__own
.hidden _rt__own
_rt__own:
.zero 8

CONSTANTS
// The numbers of errors that differ, by the number of Linux: that of macOS, 0 = the same up to 34 and none above
Lerrors:
    .byte 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 35, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29
    .byte 30, 31, 32, 33, 34, 11, 63, 77, 78, 66, 62, 0, 91, 90, 0, 0, 0, 0, 0, 0
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 99, 96, 101, 98, 0, 0, 0, 97, 0, 0          // 50
    .byte 0, 100, 95, 0, 94, 84, 0, 0, 0, 0, 0, 0, 0, 0, 92, 0, 0, 68, 38, 39       // 70
    .byte 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59 // 90
    .byte 60, 61, 64, 65, 37, 36, 70, 0, 0, 0, 0, 0, 69, 0, 0, 89, 0, 0, 0, 0       // 110
    .byte 105, 104                                                                  // 130
#define ERRORS 132

TEXTS
Lold_processor:
    .asciz "fatal: this processor is too old for the program, it needs ARMv8.2 with dot products and encryption\n"
Lcore_limit:
    .asciz "/sys/fs/cgroup/cpu.max"
Lmemory_limit:
    .asciz "/sys/fs/cgroup/memory.max"
Lthreads_place:
    .asciz "/proc/self/task"
Lthread_state:
    .asciz "/stat"
Lt_short:
    .asciz "%.*g"
Lt_plain:
    .asciz "C"

// ---- errors ----------------------------------------------------------------------------------------

// -> x0 = minus the number of the last error of this thread, as macOS counts them
INNER rt__errno
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl __errno_location
    ldrsw x0, [x0]
    neg x0, x0
    mov x9, #-ERR_IO
    cmp x0, #0
    csel x0, x9, x0, ge                 // a failure without a number is still one
    ldp x29, x30, [sp], #16
    b _rt__error_own

// x0 = result of a call of the kernel: minus the number of an error becomes that of macOS, anything else stays. An
// error that macOS does not have is its number + ERRNO_OWN. Changes x9, x10 only
INNER rt__error_own
    cmn x0, #4095
    b.lo 2f
    neg w9, w0
    cmp w9, #ERRORS
    b.hs 1f
    ADDRESS x10, Lerrors
    ldrb w10, [x10, w9, uxtw]
    cbz w10, 1f
    neg x0, x10
    ret
1:  add w9, w9, #ERRNO_OWN
    neg x0, x9
2:  ret

// w0 = number of an error, x1 = area, x2 = its bytes: what the system says about it, as a C string
INNER rt__error_words
    subs w9, w0, #ERRNO_OWN
    b.lo 1f
    cmp w9, #ERRNO_OWN
    csel w0, w9, w0, lo
    b 3f
1:  ADDRESS x10, Lerrors
    mov w9, #0
2:  ldrb w11, [x10, w9, uxtw]
    cmp w11, w0
    b.eq 4f
    add w9, w9, #1
    cmp w9, #ERRORS
    b.lo 2b
3:  b __xpg_strerror_r
4:  mov w0, w9
    b __xpg_strerror_r

// ---- sleeping --------------------------------------------------------------------------------------

// x0 = address of 32 bits, w1 = value they had, x2 = nanoseconds, negative = no limit -> 1: time is over,
// 0: something else happened
INNER rt__sleep
    sub sp, sp, #16
    mov x3, #0
    tbnz x2, #63, 1f
    NUMBER x9, 1000000000
    udiv x10, x2, x9
    msub x11, x10, x9, x2
    stp x10, x11, [sp]                  // struct timespec
    mov x3, sp
1:  mov w2, w1
    mov w1, #FUTEX_WAIT
    mov x8, #SYS_FUTEX
    svc #0
    cmn x0, #LINUX_ETIMEDOUT
    cset x0, eq
    add sp, sp, #16
    ret

// x0 = address of 32 bits: one of those that sleep there goes on, or all -> w0 = 0: there was one
INNER rt__wake_one
    mov w2, #1
    b Lwake

INNER rt__wake_all
    mov w2, #0x7fffffff
LOCAL Lwake
    mov w1, #FUTEX_WAKE
    mov x8, #SYS_FUTEX
    svc #0
    cmp x0, #0
    csetm w0, le
    ret

// ---- locks -------------------------------------------------------------------------------------------
// 32 bits: 0 = free, 1 = taken, 2 = taken and somebody may sleep. Whoever has slept takes it as 2, because others
// may still do

#define LOCK_LOOKS 100

INNER rt__lock_take
    mov w1, #0
    mov w2, #1
    casa w1, w2, [x0]
    cbnz w1, 1f
    ret
1:  mov w3, #LOCK_LOOKS                 // these locks are held for some hundred instructions
2:  isb
    ldr w1, [x0]
    cbnz w1, 3f
    casa w1, w2, [x0]
    cbz w1, 5f
3:  subs w3, w3, #1
    b.ne 2b
    mov x4, x0
4:  mov w2, #2
    mov w1, #2
    swpa w1, w1, [x4]
    cbz w1, 5f
    mov x0, x4
    mov w1, #FUTEX_WAIT
    mov x3, #0
    mov x8, #SYS_FUTEX
    svc #0
    b 4b
5:  ret

INNER rt__lock_give
    swpl wzr, w1, [x0]
    cmp w1, #2
    b.eq 1f
    ret
1:  mov w1, #FUTEX_WAKE
    mov w2, #1
    mov x8, #SYS_FUTEX
    svc #0
    ret

// ---- memory -----------------------------------------------------------------------------------------

// x0 = bytes, x1 = alignment -> address of fresh zero memory, 0 = the system has none. The kernel puts maps side by side,
// so memory of a size that is a multiple of the alignment usually is aligned when the one before was
INNER rt__map
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x1, x0
    bl Lfresh
    cbz x0, 9f
    sub x9, x20, #1
    tst x0, x9
    b.eq 9f
    mov x1, x19
    bl _munmap
    add x21, x19, x20
    cmp x21, x19
    mov x0, #0
    b.lo 9f                             // more than there can be
    mov x1, x21
    bl Lfresh
    cbz x0, 9f
    // What is too much at both ends goes back
    add x22, x0, x20
    sub x22, x22, #1
    neg x9, x20
    and x22, x22, x9                    // the memory we want
    add x23, x0, x21                    // the end of all
    subs x1, x22, x0
    b.eq 1f
    bl _munmap
1:  add x0, x22, x19
    subs x1, x23, x0
    b.eq 2f
    bl _munmap
2:  mov x0, x22
9:  LEAVE_6
    ret

// x1 = bytes -> x0 = address or 0
LOCAL Lfresh
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, #0
    mov w2, #READ_WRITE
    mov w3, #MAP_FRESH
    mov w4, #-1
    mov x5, #0
    bl _mmap
    cmn x0, #1
    csel x0, x0, xzr, ne
    ldp x29, x30, [sp], #16
    ret

// x0 = bytes, x1 = address where they have to begin -> that address, 0 = something is there already
INNER rt__map_at
    ENTER_6
    mov x19, x1
    mov x20, x0
    mov x0, x19
    mov x1, x20
    mov w2, #READ_WRITE
    NUMBER w3, MAP_FRESH | MAP_NOT_OVER
    mov w4, #-1
    mov x5, #0
    bl _mmap
    cmp x0, x19
    b.eq 9f
    cmn x0, #1
    b.eq 8f
    mov x1, x20                         // an old kernel takes the address as a wish only
    bl _munmap
8:  mov x0, #0
9:  LEAVE_6
    ret

// rt_code_flush(address, bytes): instructions were written there, the processor has to read them anew. The memory can still
// be written; afterwards it is made executable
FUNC rt_code_flush
    add x1, x0, x1
    mrs x2, CTR_EL0
    mov w3, #4
    ubfx w4, w2, #16, #4
    lsl w4, w3, w4                      // the smallest line of the caches for data, and for instructions
    and w5, w2, #15
    lsl w5, w3, w5
    sub x6, x4, #1
    bic x6, x0, x6
1:  dc cvau, x6
    add x6, x6, x4
    cmp x6, x1
    b.lo 1b
    dsb ish
    sub x6, x5, #1
    bic x6, x0, x6
2:  ic ivau, x6
    add x6, x6, x5
    cmp x6, x1
    b.lo 2b
    dsb ish
    isb
    ret

// Overwrites as memset_s: x0 = address, x1 = its room, w2 = byte, x3 = how many. No compiler sees this call, so none
// leaves it out
INNER rt__wipe
    mov w1, w2
    mov x2, x3
    b _memset

// ---- facts about the machine ------------------------------------------------------------------------

// Called when the first thread uses the runtime, before any code of the program: old processors would stop somewhere with an illegal instruction
INNER rt__processor_test
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, #AT_HWCAP
    bl getauxval
    NUMBER w9, HWCAP_NEEDED
    bics wzr, w9, w0
    b.ne 1f
    ldp x29, x30, [sp], #16
    ret
1:  ADDRESS x0, Lold_processor
    b _rt__fatal

// x0 = path of a file with one or two numbers, x1 = area of 64 bytes -> x0, x1 = the numbers, -1 = there is none, because the
// file does not exist or says "max"
LOCAL Lnumbers
    ENTER_6
    mov x19, x1
    mov x1, x0
    mov x0, #HERE
    mov w2, #READ_ONLY
    mov w3, #0
    mov x8, #SYS_OPENAT
    svc #0
    mov x21, #-1
    mov x22, #-1
    tbnz x0, #63, 9f
    mov x20, x0
    mov x1, x19
    mov x2, #63
    mov x8, #SYS_READ
    svc #0
    cmp x0, #0
    csel x0, x0, xzr, gt
    strb wzr, [x19, x0]
    mov x0, x20
    mov x8, #SYS_CLOSE
    svc #0
    bl Lnumber
    mov x21, x0
    bl Lnumber
    mov x22, x0
9:  mov x0, x21
    mov x1, x22
    LEAVE_6
    ret

// x19 = text -> x0 = the number there, x19 behind the character that ends it. Changes x9, x10
LOCAL Lnumber
    mov x0, #-1
    mov x10, #10
1:  ldrb w9, [x19]
    sub w9, w9, #'0'
    cmp w9, #9
    b.hi 2f
    cmp x0, #0
    csel x0, x0, xzr, ge
    madd x0, x0, x10, x9
    add x19, x19, #1
    b 1b
2:  ldrb w9, [x19]
    cbz w9, 3f
    add x19, x19, #1
3:  ret

// Fills _rt__machine. Which cores are slower than others is not looked for: they count as fast ones
INNER rt__machine_facts
    ENTER_6
    bl _rt__processor_test
    sub sp, sp, #128
    ADDRESS x19, _rt__machine
    mov x0, #0                          // this thread
    mov x1, #128
    mov x2, sp
    mov x8, #SYS_SCHED_GETAFFINITY
    svc #0
    mov w20, #0
    cmp x0, #0
    b.le 2f
    mov x9, sp
    add x10, sp, x0
1:  ldr d0, [x9], #8
    cnt v0.8b, v0.8b
    addv b0, v0.8b
    fmov w11, s0
    add w20, w20, w11
    cmp x9, x10
    b.lo 1b
2:  cbnz w20, 3f
    mov w0, #ONLINE
    bl sysconf
    mov w20, w0
3:  // A container may use less: so many microseconds in each period
    ADDRESS x0, Lcore_limit
    mov x1, sp
    bl Lnumbers
    cmp x0, #0
    b.le 4f
    cmp x1, #0
    b.le 4f
    add x0, x0, x1
    sub x0, x0, #1
    udiv x0, x0, x1
    cmp x0, x20
    csel w20, w0, w20, lo
4:  cmp w20, #1
    csinc w20, w20, wzr, ge
    stp w20, wzr, [x19, #MACHINE_FAST]
    mov x0, #AT_HWCAP2
    bl getauxval
    ubfx x0, x0, #HWCAP2_SME_BIT, #1
    str w0, [x19, #MACHINE_SME]
    mov x0, sp
    mov x8, #SYS_SYSINFO
    svc #0
    mov x20, #0
    cbnz x0, 5f
    ldr x9, [sp, #32]                   // memory in units
    ldr w10, [sp, #104]
    mul x20, x9, x10
5:  ADDRESS x0, Lmemory_limit
    mov x1, sp
    bl Lnumbers
    cmp x0, x20                         // unsigned: -1 is no limit
    csel x20, x0, x20, lo
    str x20, [x19, #MACHINE_MEMORY]
    add sp, sp, #128
    LEAVE_6
    ret

// -> x0 = 0: no register says on which core this thread runs
INNER rt__core_known
    mov x0, #0
    ret

// ---- threads ---------------------------------------------------------------------------------------------
#define ATTR_AREA 64                    // pthread_attr_t

// -> x0, x1 = lowest address and end of the stack of this thread
INNER rt__stack_bounds
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    sub sp, sp, #ATTR_AREA
    bl pthread_self
    mov x1, sp
    bl pthread_getattr_np
    cbnz w0, 1f
    mov x0, sp
    add x1, x29, #16
    add x2, x29, #24
    bl pthread_attr_getstack
    mov x0, sp
    bl _pthread_attr_destroy
    ldp x0, x1, [x29, #16]
    add x1, x0, x1
2:  mov sp, x29
    ldp x29, x30, [sp], #32
    ret
    // The main thread, and the files of the system in which the library looks are not there. It is an ordinary one then
1:  add x1, x29, #0x100000
    sub x0, x29, #0x600000
    b 2b

// x0 = attributes of a thread that will be started: it works for somebody who waits -> w0 = 0. There is nothing to say
INNER rt__attr_eager
    mov w0, #0
    ret

// Functions of the static part of the C library: they are not in libc.so.6
INNER rt__atfork
    ADDRESS x3, __dso_handle
    b __register_atfork

INNER rt__atexit
    mov x1, #0
    ADDRESS x2, __dso_handle
    b __cxa_atexit

// -> w0 = 1: we know all threads of the process, and all but this one are blocked. The kernel tells the state of each in
// /proc/self/task/NUMBER/stat behind the name in parentheses, which may itself have parentheses
#define BLOCKED_NAMES 1024              // frame: entries of the directory
#define BLOCKED_PATH BLOCKED_NAMES      // 64 bytes, path of one thread or what its file says
#define BLOCKED_AREA (BLOCKED_NAMES + 64)
INNER rt__others_blocked
    ENTER_10
    sub sp, sp, #BLOCKED_AREA
    mov w28, #0                         // the answer
    mov x8, #SYS_GETTID
    svc #0
    mov x27, x0
    mov x0, #HERE
    ADDRESS x1, Lthreads_place
    mov w2, #READ_ONLY
    mov w3, #0
    mov x8, #SYS_OPENAT
    svc #0
    tbnz x0, #63, 9f
    mov x19, x0
    mov w20, #0                         // threads there are
1:  mov x0, x19
    mov x1, sp
    mov x2, #BLOCKED_NAMES
    mov x8, #SYS_GETDENTS64
    svc #0
    tbnz x0, #63, 8f
    cbz x0, 5f
    mov x21, sp
    add x22, sp, x0
2:  add x23, x21, #19                   // name of the entry: a number, or . and ..
    ldrb w9, [x23]
    cmp w9, #'.'
    b.eq 4f
    add w20, w20, #1
    mov x24, #0
    mov x10, #10
3:  ldrb w9, [x23], #1
    cbz w9, 3f
    sub w9, w9, #'0'
    madd x24, x24, x10, x9
    b 3b
3:  cmp x24, x27
    b.eq 4f
    add x0, x21, #19
    bl Lis_blocked
    cbz w0, 8f
4:  ldrh w9, [x21, #16]
    add x21, x21, x9
    cmp x21, x22
    b.lo 2b
    b 1b
5:  ADDRESS x9, _rt__threads
    ldr w9, [x9, #THREADS_COUNT]
    cmp w9, w20
    cset w28, eq
8:  mov x0, x19
    mov x8, #SYS_CLOSE
    svc #0
9:  mov w0, w28
    add sp, sp, #BLOCKED_AREA
    LEAVE_10
    ret

// Of rt__others_blocked, in its frame: x0 = number of a thread as text -> w0 = 1: it sleeps
LOCAL Lis_blocked
    add x9, sp, #BLOCKED_PATH
    mov x11, x9
    ADDRESS x10, Lthreads_place
1:  ldrb w12, [x10], #1
    cbz w12, 1f
    strb w12, [x9], #1
    b 1b
1:  mov w12, #'/'
    strb w12, [x9], #1
2:  ldrb w12, [x0], #1
    cbz w12, 2f
    strb w12, [x9], #1
    b 2b
2:  ADDRESS x10, Lthread_state
3:  ldrb w12, [x10], #1
    strb w12, [x9], #1
    cbnz w12, 3b
    mov x0, #HERE
    mov x1, x11
    mov w2, #READ_ONLY
    mov w3, #0
    mov x8, #SYS_OPENAT
    svc #0
    tbnz x0, #63, 9f
    mov x13, x0
    mov x1, x11
    mov x2, #64
    mov x8, #SYS_READ
    svc #0
    mov x14, x0
    mov x0, x13
    mov x8, #SYS_CLOSE
    svc #0
    cmp x14, #0
    b.le 9f
4:  subs x14, x14, #1                   // the last parenthesis, then a space and the state
    b.lo 9f
    ldrb w12, [x11, x14]
    cmp w12, #')'
    b.ne 4b
    add x14, x14, #2
    cmp x14, #64
    b.hs 9f
    ldrb w12, [x11, x14]
    cmp w12, #'S'
    cset w0, eq
    ret
9:  mov w0, #0
    ret

// ---- time, random numbers ------------------------------------------------------------------------------

// w0 = clock -> x0 = its nanoseconds
INNER rt__clock
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    add x1, sp, #16
    bl clock_gettime
    ldp x9, x10, [sp, #16]
    NUMBER w11, 1000000000
    madd x0, x9, x11, x10
    ldp x29, x30, [sp], #32
    ret

// rt_cycles() -> 0: the kernel lets a thread count its cycles only when the machine is set up for it
FUNC rt_cycles
    mov x0, #0
    ret

// x0 = address, x1 = bytes, at most 256 -> w0 = 0: they are filled with random numbers
INNER rt__entropy
    mov x3, x0
    mov x4, x1
1:  mov x0, x3
    mov x1, x4
    mov w2, #0
    mov x8, #SYS_GETRANDOM
    svc #0
    cmn x0, #LINUX_EINTR
    b.eq 1b
    cmp x0, #0
    b.le 2f
    add x3, x3, x0
    subs x4, x4, x0
    b.hi 1b
    mov w0, #0
    ret
2:  mov w0, #-1
    ret

// ---- texts of floats ---------------------------------------------------------------------------------------------
// The functions for one locale are not everywhere, so this thread changes to C for a moment

// -> x0 = the locale of this thread so far
LOCAL Lplain
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #LC_ALL_MASK
    ADDRESS x1, Lt_plain
    mov x2, #0
    bl newlocale                        // always the same object, nothing to give back
    ldp x29, x30, [sp], #16
    b uselocale

// x0 = buffer, x1 = its bytes, w2 = digits, x3 = bits of a float: as %g of C with a point, whatever the locale is
INNER rt__float_text
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov w21, w2
    mov x22, x3
    bl Lplain
    mov x23, x0
    mov x0, x19
    mov x1, x20
    ADDRESS x2, Lt_short
    mov w3, w21
    fmov d0, x22
    bl snprintf
    mov x0, x23
    bl uselocale
    LEAVE_6
    ret

// x0 = C string -> d0 = the number it says, with a point
INNER rt__float_read
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl Lplain
    ldr x9, [sp, #16]
    str x0, [sp, #16]
    mov x0, x9
    mov x1, #0
    bl strtod
    str d0, [sp, #24]
    ldr x0, [sp, #16]
    bl uselocale
    ldr d0, [sp, #24]
    ldp x29, x30, [sp], #32
    ret

#endif
