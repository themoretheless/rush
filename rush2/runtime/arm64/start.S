// The beginning and the end of a program, and what it can ask the system.
#include "rt.inc"

#define ARGS_COUNT 0
#define ARGS_LIST 8

#define ENTROPY_MAX 256
#define WORDS_BYTES 128                 // what the system says about an error
#define ASK_FLAGS 1                     // F_GETFD

ZEROS Largs, 16, 3

TEXTS
Loutput_text:
    .asciz "error: standard output could not be written: "
Lhttp_incomplete:
    .asciz "error: incomplete or unexpected HTTP transcript at exit\n"
Lend_text:
    .asciz "\n"
Lrandom_text:
    .asciz "the system gave no random numbers"
Lnothing_path:
    .asciz "/dev/null"
Lno_files_text:
    .asciz "fatal: the standard files are closed and /dev/null cannot be opened\n"
Lall_rights:
    .asciz "all"

// The image writer lets a program begin with a branch to this routine: x0..x3 = what the system passes to main,
// x4 = information block, x5 = entry, fn() -> int. The value it returns is the status. Such a program may open
// whatever its user may, unless somebody has said something else before
FUNC rt_start
    ENTER_10
    sub sp, sp, #TASK_BYTES + 16
    ADDRESS x9, Largs
    stp x0, x1, [x9]
    mov x19, x5
    mov x20, x4
    bl Lfiles_open
    ADDRESS x0, Lall_rights
    mov x1, #3
    bl _rt_rights_set
    mov x0, x20
    bl _rt_image_add
    movi v0.2d, #0
    stp q0, q0, [sp]                    // the task begins with an empty region
    stp q0, q0, [sp, #32]
    str x19, [sp, #TASK_BYTES]
    mov x0, sp
    ADDRESS x1, Lenter
    add x2, sp, #TASK_BYTES
    bl _rt_run
    cbnz x0, 2f
    mov x0, sp                          // resources of the task are closed, its memory is given back
    ADDRESS x1, Lleave
    bl Lguarded
    cbnz x0, 2f
    ldr w19, [sp, #TASK_BYTES + 8]
1:  mov w0, w19
    bl Loutput_end
    add sp, sp, #TASK_BYTES + 16
    LEAVE_10
    ret
2:  bl _rt_flush
    add x0, sp, #TASK_TRAP
    bl _rt__trap_print
    mov w19, #FAILED_STATUS
    b 1b

// rt_proc_exit(status): the process ends now. Output is written, resources stay open. Does not return
FUNC rt_proc_exit
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Loutput_end
    tst w0, #255
    b.ne 1f
    bl _rt__http_complete
    cbnz x0, 2f
    ADDRESS x0, Lhttp_incomplete
    bl Lsay
    mov w0, #1
1:  bl _exit
2:  mov w0, #0
    b 1b

// A file that is opened by the program must not become its standard output by chance: numbers 0 to 2 that are free
// are taken by a file that has nothing to read, and writing to it is an error as it was before
LOCAL Lfiles_open
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov w19, #0
1:  mov w0, w19
    mov w1, #ASK_FLAGS
    bl _fcntl
    tbz w0, #31, 2f
    ADDRESS x0, Lnothing_path
    mov w1, #0                          // to read
    bl _open
    cmp w0, w19                         // the lowest free number, all below are taken
    b.ne 3f
2:  add w19, w19, #1
    cmp w19, #3
    b.lo 1b
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
3:  ADDRESS x0, Lno_files_text
    b _rt__fatal

// w0 = status -> w0 = status of a program that has written all its output
LOCAL Loutput_end
    ENTER_6
    mov w19, w0
    bl _rt_flush
    cbz x0, 1f
    mov w20, w0
    bl Loutput_error
    cmp w19, #0
    csinc w19, w19, wzr, ne             // a program that lost its output has not succeeded
1:  mov w0, w19
    LEAVE_6
    ret

// x0 = task, x1 = function: runs it with the task as argument; a failure goes to the record of the task
LOCAL Lguarded
    mov x2, #0
    mov x3, #0
    add x4, x0, #TASK_TRAP
    mov x5, #0
    mov x6, #0
    mov x7, #0
    mov x9, x0
    mov x0, x1
    mov x1, x9
    b _rt__guard

LOCAL Lleave
    b _rt_region_free

// x0 = address of (entry, place for its value)
LOCAL Lenter
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x9, [x0]
    blr x9
    str x0, [x19, #8]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// w20 = number of an error
LOCAL Loutput_error
    stp x29, x30, [sp, #-WORDS_BYTES - 16]!
    mov x29, sp
    ADDRESS x0, Loutput_text
    bl Lsay
    mov w0, w20
    add x1, sp, #16
    mov x2, #WORDS_BYTES
    strb wzr, [x1]
    bl _rt__error_words
    add x0, sp, #16
    bl Lsay
    ADDRESS x0, Lend_text
    bl Lsay
    ldp x29, x30, [sp], #WORDS_BYTES + 16
    ret

// x0 = C string: to standard error
LOCAL Lsay
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _strlen
    mov x1, x0
    ldr x0, [sp, #16]
    bl _rt_err
    ldp x29, x30, [sp], #32
    ret

// ---- arguments ----------------------------------------------------------------------------------------------

// rt_args(count, list): what rt_argc and rt_argv say; for programs that the compiler runs in its own process
FUNC rt_args
    ADDRESS x9, Largs
    stp x0, x1, [x9]
    ret

FUNC rt_argc
    ADDRESS x9, Largs
    ldrsw x0, [x9, #ARGS_COUNT]
    ret

// rt_argv(i) -> C string, 0 = there is no such argument
FUNC rt_argv
    ADDRESS x9, Largs
    ldrsw x10, [x9, #ARGS_COUNT]
    ldr x9, [x9, #ARGS_LIST]
    cmp x0, x10
    b.hs 1f
    ldr x0, [x9, x0, lsl #3]
    ret
1:  mov x0, #0
    ret

// rt_env(name) -> C string, 0 = not set. The name is a C string
FUNC rt_env
    b _getenv

// ---- time ------------------------------------------------------------------------------------------------------

// rt_now() -> nanoseconds, never backwards; stands still while the machine sleeps
FUNC rt_now
    mov w0, #CLOCK_STEADY
    b _clock_gettime_nsec_np

// rt_wall() -> nanoseconds since 1970
FUNC rt_wall
    mov w0, #CLOCK_WALL
    b _clock_gettime_nsec_np

// ---- random numbers -------------------------------------------------------------------------------------------------

// rt_random(address, bytes): from the system, good enough for keys. The task fails when it gives none
FUNC rt_random
    ENTER_6
    mov x19, x0
    mov x20, x1
1:  cmp x20, #0
    b.le 2f
    mov x21, #ENTROPY_MAX
    cmp x20, x21
    csel x21, x20, x21, lo
    mov x0, x19
    mov x1, x21
    bl _getentropy
    cbnz w0, 3f
    add x19, x19, x21
    sub x20, x20, x21
    b 1b
2:  LEAVE_6
    ret
3:  ADDRESS x0, Lrandom_text
    b _rt__raise_text
