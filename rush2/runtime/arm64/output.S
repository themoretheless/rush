// Standard output, standard error, standard input.
//
// Output is collected in a buffer that all threads share, under a lock. It is written when it is full, at
// rt_flush, before standard input is read, when a task fails, at the end, and at line ends when a
// person is watching (a terminal). An error is remembered: rt_flush tells it, and the program ends with status 1.
#include "rt.inc"

#define OUT_LOCK 0                      // 32 bits each
#define OUT_KIND 4                      // 0 = not looked yet, 1 = a file or a pipe, 2 = a terminal
#define OUT_USED 8
#define OUT_ERROR 16                    // the first error number
#define OUT_BUFFER 32
#define OUT_ROOM 65536

#define ERR_INTR 4
#define ERR_PIPE 32
#define ERR_AGAIN 35
#define POLL_OUT 4

SHARED_ZEROS _rt__output, OUT_BUFFER + OUT_ROOM, 7

// w0 = file, x1 = address, x2 = bytes: writes all of it -> w0 = 0, or the number of the error
LOCAL Lwrite
    ENTER_6
    mov w19, w0
    mov x20, x1
    mov x21, x2
1:  cbz x21, 8f
    mov w0, w19
    mov x1, x20
    mov x2, #0x40000000                 // the system refuses 2 GiB and more
    cmp x21, x2
    csel x2, x21, x2, lo
    bl _write
    tbnz x0, #63, 2f
    add x20, x20, x0
    sub x21, x21, x0
    b 1b
2:  bl _rt__errno
    neg w0, w0
    cmp w0, #ERR_INTR
    b.eq 1b
    cmp w0, #ERR_AGAIN
    b.ne 3f
    // The other side reads slowly and the file does not wait by itself
    mov w9, w19
    movk x9, #POLL_OUT, lsl #32
    str x9, [sp, #-16]!                 // struct pollfd
    mov x0, sp
    mov w1, #1
    mov w2, #-1
    bl _poll
    add sp, sp, #16
    b 1b
3:  cmp w0, #ERR_PIPE
    b.ne 9f
    mov w22, w0
    bl _rt__output_left
    mov w0, w22
    b 9f
8:  mov w0, #0
9:  LEAVE_6
    ret

// x19 = output, its lock is held: writes what the buffer has
LOCAL Lout_write
    ldr x2, [x19, #OUT_USED]
    cbnz x2, 1f
    ret
1:  stp x29, x30, [sp, #-16]!
    mov x29, sp
    str xzr, [x19, #OUT_USED]           // also when it fails: the same bytes would fail again
    mov w0, #1
    add x1, x19, #OUT_BUFFER
    bl Lwrite
    bl Lout_error
    ldp x29, x30, [sp], #16
    ret

// w0 = 0 or the number of an error, x19 = output
LOCAL Lout_error
    ldr x9, [x19, #OUT_ERROR]
    cmp x9, #0
    csel x9, x0, x9, eq
    str x9, [x19, #OUT_ERROR]
    ret

// rt_out(address, bytes): standard output
FUNC rt_out
    cmp x1, #0
    b.gt 1f
    ret
1:  PROBE
    ENTER_6
    mov x20, x0
    mov x21, x1
    ADDRESS x19, _rt__output
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w22, [x19, #OUT_KIND]
    cbnz w22, 2f
    mov w0, #1
    bl _isatty
    cmp w0, #0
    cinc w22, w0, ne
    csinc w22, w22, wzr, ne
    str w22, [x19, #OUT_KIND]
2:  ldr x0, [x19, #OUT_USED]
    mov x9, #OUT_ROOM
    sub x9, x9, x0
    cmp x21, x9
    b.ls 3f
    bl Lout_write
    mov x0, #0
    mov x9, #OUT_ROOM
    cmp x21, x9
    b.lo 3f
    mov w0, #1                          // more than the buffer holds: no need to copy it
    mov x1, x20
    mov x2, x21
    bl Lwrite
    bl Lout_error
    b 5f
3:  add x9, x0, x21
    str x9, [x19, #OUT_USED]
    add x9, x19, #OUT_BUFFER
    add x0, x9, x0
    mov x1, x20
    mov x2, x21
    bl _memcpy
    cmp w22, #2
    b.ne 5f
4:  sub x21, x21, #1                    // is there the end of a line?
    ldrb w9, [x20, x21]
    cmp w9, #'\n'
    b.eq 6f
    cbnz x21, 4b
    b 5f
6:  bl Lout_write
5:  mov x0, x19
    bl _os_unfair_lock_unlock
    LEAVE_6
    ret

// rt_flush() -> 0, or the number of the first error of standard output
FUNC rt_flush
    PROBE
    ENTER_6
    ADDRESS x19, _rt__output
    mov x0, x19
    bl _os_unfair_lock_lock
    bl Lout_write
    ldr x20, [x19, #OUT_ERROR]
    mov x0, x19
    bl _os_unfair_lock_unlock
    mov x0, x20
    LEAVE_6
    ret

// rt_err(address, bytes): standard error, at once
FUNC rt_err
    mov x2, x1
    mov x1, x0
    mov w0, #2
    b Lwrite

// rt_in(address, bytes) -> bytes read from standard input, 0 = its end, negative = - number of the error
FUNC rt_in
    ENTER_6
    mov x20, x0
    mov x21, x1
    bl _rt_flush
    bl _rt_block_begin
1:  mov w0, #0
    mov x1, x20
    mov x2, #0x40000000
    cmp x21, x2
    csel x2, x21, x2, lo
    bl _read
    mov x19, x0
    tbz x19, #63, 2f
    bl _rt__errno
    mov x19, x0
    cmn x19, #ERR_INTR
    b.eq 1b
2:  bl _rt_block_end
    mov x0, x19
    LEAVE_6
    ret

// ---- tests of the back ends -------------------------------------------------------------------------------

ZEROS Ltest_region, REGION_BYTES, 4

// rt_test_print(number): the number and a line end
FUNC rt_test_print
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x1, sp, #16
    bl _rt__digits
    b Ltest_line

// rt_test_print_f64(number): its bits as 16 hexadecimal digits and a line end
FUNC rt_test_print_f64
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    fmov x0, d0
    add x1, sp, #16
    bl _rt__hex
LOCAL Ltest_line
    mov w9, #'\n'
    strb w9, [x0, x1]                   // the texts end at sp + 36 at the latest
    add x1, x1, #1
    bl _rt_out
    ldp x29, x30, [sp], #48
    ret

// rt_test_alloc(bytes) -> address of zero memory in the region of the task. Outside of tasks there is one
// region for all
FUNC rt_test_alloc
    ENTER_6
    mov x20, x0
    bl _rt__thread
    ldr x9, [x0, #THREAD_TASK]
    ADDRESS x0, Ltest_region
    cmp x9, #0
    csel x0, x9, x0, ne                 // TASK_REGION is 0
    mov x1, x20
    mov x2, #16
    bl _rt_region_more
    mov x19, x0
    mov x1, x20
    bl _bzero
    mov x0, x19
    LEAVE_6
    ret
