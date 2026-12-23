// Other programs: starting, waiting, signals. Rules and numbers: sys.inc
#include "sys.inc"

#define MOST_BYTES 0x100000             // of all texts together, the limit of the system
#define MOST_TEXTS 0x10000

// What stands for a program that was started: its number and these bits
#define PROCESS_GROUP 32                // it leads a group: signals go to all it started
#define PROCESS_SERVER 33               // the server started it for us, the number is one of the server

#define P_PID 1
#define WNOHANG 0x01
#define WEXITED 0x04
#ifdef __ELF__
#define WNOWAIT 0x1000000
#define SIGINFO_PID 16
#define SIGINFO_STATUS 24
#define SIGINFO_BYTES 128
#else
#define WNOWAIT 0x20
#define SIGINFO_PID 12
#define SIGINFO_STATUS 20
#define SIGINFO_BYTES 112
#endif
#define SIGINFO_CODE 8
#define CLD_EXITED 1
#define SIGKILL 9
#define ENDED_SIGNAL 256                // added to the number of the signal that ended a program

// x0 = first of the texts (address, bytes), x1 = their number, x2 = bytes counted so far
// -> x0 = bytes with these, x1 = 0 or minus an error. Changes x0..x3, x9, x10
LOCAL Lcount_texts
    mov x9, #MOST_TEXTS
    cmp x1, x9
    b.hi 3f
    mov x9, #MOST_BYTES
1:  cbz x1, 2f
    ldr x10, [x0, #8]
    cmp x10, x9
    b.hi 3f
    add x2, x2, x10
    add x2, x2, #9                      // the zero and the address
    cmp x2, x9
    b.hi 3f
    add x0, x0, #16
    sub x1, x1, #1
    b 1b
2:  mov x0, x2
    mov x1, #0
    ret
3:  mov x1, #-E2BIG
    ret

// Copies texts and notes their addresses. x0 = texts, x1 = number, x2 = list of addresses, x3 = memory for the texts
// -> x0 = 0 or minus an error, x2 and x3 behind what was written. The size was checked before
LOCAL Lput_texts
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x4, x0
    mov x5, x1
    mov x6, x3
1:  cbz x5, 2f
    str x6, [x2], #8
    mov x0, x6
    ldr x1, [x4]
    ldr x7, [x4, #8]
    mov x9, #0
3:  cmp x9, x7
    b.eq 4f
    ldrb w10, [x1, x9]
    cbz w10, 5f                         // it would end the text early
    strb w10, [x0, x9]
    add x9, x9, #1
    b 3b
4:  strb wzr, [x0, x9]
    add x6, x0, x9
    add x6, x6, #1
    add x4, x4, #16
    sub x5, x5, #1
    b 1b
2:  str xzr, [x2], #8
    mov x3, x6
    mov x0, #0
6:  ldp x29, x30, [sp], #16
    ret
5:  mov x0, #-EINVAL
    b 6b

// rt_proc_start(start) -> the program, for the calls below. It sees 0, 1, 2 as given and no other descriptor of
// ours, no blocked signals, and only its own arguments: nothing is read by a shell
FUNC rt_proc_start
    FRAME_10 PATH_AREA
    mov x19, x0
    ldp x1, x2, [x19, #START_PROGRAM]
    mov x0, sp
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 9f
    ldrb w9, [sp]
    cmp w9, #'/'
    b.ne 5f                             // names are looked for by rt_program_find
    // One block: list of arguments, list of variables, texts
    ldp x0, x1, [x19, #START_ARGS]
    ldr x2, [x19, #START_PROGRAM_BYTES]
    add x2, x2, #32
    bl Lcount_texts
    mov x20, x0
    cbnz x1, 8f
    ldr x1, [x19, #START_ENV_COUNT]
    cmn x1, #1
    b.eq 3f
    ldr x0, [x19, #START_ENV]
    mov x2, x20
    bl Lcount_texts
    cbnz x1, 8f
3:  bl _malloc
    cbz x0, 7f
    mov x22, x0                         // the block, which begins with the list of arguments
    ldr x9, [x19, #START_ARGS_COUNT]
    add x23, x22, x9, lsl #3
    add x23, x23, #16                   // list of variables
    ldr x9, [x19, #START_ENV_COUNT]
    cmn x9, #1
    b.ne 2f
    bl __NSGetEnviron
    ldr x23, [x0]
    ldr x9, [x19, #START_ARGS_COUNT]
    add x3, x22, x9, lsl #3
    add x3, x3, #16
    b 6f
2:  ldr x0, [x19, #START_ENV]
    mov x1, x9
    mov x2, x23
    add x3, x23, x9, lsl #3
    add x3, x3, #8
    bl Lput_texts
    cbnz x0, 4f
6:  add x0, x19, #START_PROGRAM         // the name of the program stands first among its arguments
    mov x1, #1
    mov x2, x22
    bl Lput_texts
    cbnz x0, 4f
    ldp x0, x1, [x19, #START_ARGS]
    add x2, x22, #8
    bl Lput_texts
    cbnz x0, 4f
    mov x0, x19
    mov x1, sp
    mov x2, x22
    mov x3, x23
    bl _rt__spawn
    tbnz x0, #63, 4f
    ldr x9, [x19, #START_HOW]
    and x9, x9, #1
    orr x0, x0, x9, lsl #PROCESS_GROUP
4:  mov x20, x0
    mov x0, x22
    bl _free
    mov x0, x20
9:  FRAME_10_END
    ret
8:  mov x0, x1
    b 9b
7:  mov x0, #-ENOMEM
    b 9b
5:  mov x0, #-EINVAL
    b 9b

// x0 = process, w1 = 0 or WNOHANG -> x0 = its status, ENDED_SIGNAL + signal, or minus an error: EAGAIN, it still
// runs. The system keeps the answer until rt_proc_end, so its number belongs to nobody else until then
LOCAL Lended
    FRAME SIGINFO_BYTES
    mov w19, w0
    orr w20, w1, #WEXITED
    orr w20, w20, #WNOWAIT
1:  str wzr, [sp, #SIGINFO_PID]         // stays 0 when it runs
    mov w0, #P_PID
    mov w1, w19
    mov x2, sp
    mov w3, w20
    bl _waitid
    CHECKED 1b
    tbnz x0, #63, 2f
    ldr w9, [sp, #SIGINFO_PID]
    mov x0, #-EAGAIN
    cbz w9, 2f
    ldr w10, [sp, #SIGINFO_CODE]
    ldrb w0, [sp, #SIGINFO_STATUS]
    cmp w10, #CLD_EXITED
    b.eq 2f
    add x0, x0, #ENDED_SIGNAL
2:  FRAME_END
    ret

// x0 = process -> x0 the same, or minus EINVAL when it is none of ours: 0, 1 and negative numbers mean others
LOCAL Lours
    tbnz x0, #PROCESS_SERVER, 1f
    cmp w0, #1
    b.le 1f
    ret
1:  mov x0, #-EINVAL
    ret

// rt_proc_watch(process) -> a descriptor that can be read from as soon as the program has ended
FUNC rt_proc_watch
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lours
    tbnz x0, #63, 1f
    mov w0, w0
    bl _rt__proc_watch
1:  ldp x29, x30, [sp], #16
    ret

// rt_proc_wait(process, deadline) -> its status, or ENDED_SIGNAL + the signal that ended it. It may be asked again
FUNC rt_proc_wait
    ENTER_6
    mov x20, x1
    bl Lours
    tbnz x0, #63, 9f
    mov x19, x0
    mov w1, #WNOHANG
    bl Lended
    cmn x0, #EAGAIN
    b.ne 9f
    mov x0, x19
    bl _rt_proc_watch
    tbnz x0, #63, 9f
    mov x21, x0
    mov x1, #READY_READ
    mov x2, x20
    bl _rt__wait_fd
    mov x22, x0
    mov x0, x21
    bl _close
    mov x0, x22
    tbnz x0, #63, 9f
    mov x0, x19
    mov w1, #0                          // the queue tells it a moment before the status can be fetched
    bl Lended
9:  LEAVE_6
    ret

// rt_proc_signal(process, signal) -> 0. A program that has ended gets nothing, and nobody else instead of it
FUNC rt_proc_signal
    tbnz x0, #PROCESS_SERVER, Lask_signal
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lours
    tbnz x0, #63, 1f
    tst x0, #(1 << PROCESS_GROUP)
    cneg w0, w0, ne
    bl _kill
    CHECKED_ONCE
1:  ldp x29, x30, [sp], #16
    ret

// The same through the server: the question `kill NUMBER SIGNAL`
LOCAL Lask_signal
    FRAME 128                           // the answer, from 64 the question, from 96 room for digits
    mov w19, w0
    mov w20, w1
    NUMBER w9, 0x6c6c696b               // kill
    str w9, [sp, #64]
    strb wzr, [sp, #68]
    add x21, sp, #69
    mov w22, #2
1:  mov x0, x19
    add x1, sp, #96
    bl _rt__digits
    mov x9, #0
2:  ldrb w10, [x0, x9]
    strb w10, [x21], #1
    add x9, x9, #1
    cmp x9, x1
    b.ne 2b
    mov x19, x20
    subs w22, w22, #1
    b.eq 3f
    strb wzr, [x21], #1
    b 1b
3:  add x0, sp, #64
    sub x1, x21, x0
    mov w2, #'Q'
    mov x3, sp
    bl _rt_ask
    cbnz x0, 4f
    ldr x0, [sp]
    bl _rt_answer_drop
    mov x0, #0
4:  FRAME_END
    ret

// rt_proc_end(process) -> 0: when it still runs it is killed with all it started, and nothing of it is left
FUNC rt_proc_end
    ENTER_6
    mov x19, x0
    tbnz x0, #PROCESS_SERVER, 1f
    bl Lours
    tbnz x0, #63, 3f
    mov w1, #WNOHANG
    bl Lended
    cmn x0, #EAGAIN
    b.ne 2f
1:  mov x0, x19
    mov x1, #SIGKILL
    bl _rt_proc_signal
    tbnz x19, #PROCESS_SERVER, 3f
2:  mov w0, w19
    mov x1, #0
    mov w2, #0
    bl _waitpid
    CHECKED 2b
3:  mov x0, #0
    LEAVE_6
    ret

// rt_proc_id() -> number of this process
FUNC rt_proc_id
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _getpid
    sxtw x0, w0
    ldp x29, x30, [sp], #16
    ret
