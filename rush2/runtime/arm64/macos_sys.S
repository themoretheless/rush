// Files, queues of events and programs as macOS has them, below sys.S, sysnet.S, sysproc.S and door.S. linux_sys.S has
// the same routines for Linux. Rules and numbers: sys.inc
#include "sys.inc"

#ifndef __ELF__

#define F_GETPATH 50
#define F_FULLFSYNC 51
#define F_SETNOSIGPIPE 73
#define F_BARRIERFSYNC 85
#define SO_NOSIGPIPE 0x1022
#define DARWIN_TEMP 65537               // _CS_DARWIN_USER_TEMP_DIR
#define REMOVEFILE_RECURSIVE 1
#define SIG_IGN 1

#define ATTR_LIST_BYTES 24              // struct attrlist
#define ATTR_BIT_MAP_COUNT 5
#define ATTR_RETURNED 0x80000000        // which attributes an entry has; stands first
#define ATTR_NAME 0x1
#define ATTR_OBJTYPE 0x8
#define ATTR_MODTIME 0x400
#define ATTR_FILEID 0x2000000
#define ATTR_ERROR 0x20000000
#define ATTR_COMMON (ATTR_RETURNED | ATTR_NAME | ATTR_OBJTYPE | ATTR_MODTIME | ATTR_FILEID | ATTR_ERROR)
#define ATTR_FILE_DATALENGTH 0x200

// struct kevent64_s
#define EVENT_IDENT 0
#define EVENT_FILTER 8
#define EVENT_FLAGS 10
#define EVENT_FFLAGS 12
#define EVENT_DATA 16
#define EVENT_TOKEN 24
#define EVENT_BYTES 48
#define EVFILT_READ -1
#define EVFILT_WRITE -2
#define EVFILT_PROC -5
#define EVFILT_SIGNAL -6
#define EVFILT_USER -10
#define EV_ADD 0x1
#define EV_DELETE 0x2
#define EV_ONESHOT 0x10
#define EV_CLEAR 0x20
#define EV_ERROR 0x4000
#define EV_EOF 0x8000
#define NOTE_TRIGGER 0x1000000
#define EV_ADD_ONESHOT 0x11
#define NOTE_EXIT 0x80000000

#define SPAWN_SETPGROUP 0x2
#define SPAWN_SETSIGDEF 0x4
#define SPAWN_SETSIGMASK 0x8
#define SPAWN_CLOEXEC_DEFAULT 0x4000
// Signals this process may have switched off: INT QUIT PIPE TERM CHLD WINCH USR1 USR2
#define SIGNALS_DEFAULT (1 << 1 | 1 << 2 | 1 << 12 | 1 << 14 | 1 << 19 | 1 << 27 | 1 << 29 | 1 << 30)

TEXTS
Lnothing:
    .asciz "/dev/null"
Lclone_name:
    .asciz ".rush-"

CONSTANTS
Lentry_kinds: // by the object type of getattrlistbulk: 1 file, 2 directory, 3 and 4 devices, 5 link, 6 socket, 7 pipe
    .byte FILE_OTHER, FILE_PLAIN, FILE_DIRECTORY, FILE_DEVICE, FILE_DEVICE, FILE_LINK, FILE_SOCKET, FILE_PIPE

// ---- files -----------------------------------------------------------------------------------------

// x0 = directory, x1 = path with a zero, w2 = flags of the system, x3 = permission bits of a new file
// -> x0 = descriptor or minus an error. openat has a variable number of arguments: the last one is on the stack
INNER rt__openat
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
1:  ldp x0, x1, [x29, #16]
    ldp x2, x9, [x29, #32]
    and x9, x9, #0xfff
    str x9, [sp, #-16]!
    bl _openat
    mov sp, x29
    CHECKED 1b
    ldp x29, x30, [sp], #64
    ret

// x0 = descriptor, x1 = area of STAT_BYTES -> x0 = 0 or minus an error
INNER rt__stat_fd
    ENTER_6
    mov x19, x0
    mov x20, x1
1:  mov x0, x19
    mov x1, x20
    bl _fstat
    CHECKED 1b
    LEAVE_6
    ret

// x0 = directory, x1 = path, x2 = area of STAT_BYTES, w3 = 0 or AT_SYMLINK_NOFOLLOW -> x0 = 0 or minus an error
INNER rt__stat_at
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov w22, w3
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    mov w3, w22
    bl _fstatat
    CHECKED 1b
    LEAVE_6
    ret

// x0 = descriptor, x1 = area of PATH_AREA bytes: its path, with a zero -> x0 = 0 or minus an error
INNER rt__fd_name
    mov x2, x1
    mov w1, #F_GETPATH
    b _rt__fcntl

// rt_fd_sync(fd, how) -> 0. how 0: what was written before reaches the disk before anything that is written
// later; 1: it is on the disk when the call returns
FUNC rt_fd_sync
    ENTER_6
    mov x19, x0
    cmp x1, #0
    mov w9, #F_FULLFSYNC
    mov w10, #F_BARRIERFSYNC
    csel w1, w10, w9, eq
    mov x2, #0
    bl _rt__fcntl
    // Some volumes know neither. Any other failure is told: after it a second try could succeed without
    // the data being there
    cmn x0, #ENOTSUP
    b.eq 1f
    cmn x0, #ENOTTY
    b.eq 1f
    cmn x0, #EINVAL
    b.ne 2f
1:  mov x0, x19
    bl _fsync
    CHECKED 1b
2:  LEAVE_6
    ret

// x0 = directory, x1 = name, x2 = directory, x3 = new name, w4 = 1: that must be free -> x0 = 0 or minus an error
INNER rt__rename
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    lsl w23, w4, #2                     // RENAME_EXCL
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    mov w4, w23
    bl _renameatx_np
    CHECKED 1b
    LEAVE_6
    ret

// x0 = descriptor of a file, x1 = directory, x2 = name: a new file that shares its content -> x0 = 0 or minus an error
INNER rt__clone
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    mov w3, #0
    bl _fclonefileat
    CHECKED 1b
    LEAVE_6
    ret

// rt_file_clone(fd) -> descriptor of a file without a name that has the content the open one has now, whatever
// happens to that later. It costs no copying; EXDEV or ENOTSUP where the volume cannot do it
FUNC rt_file_clone
    FRAME (PATH_AREA + 48)
    mov x19, x0
    bl _rt__file_test
    cbnz x0, 9f
    mov x0, sp
    mov x1, #PATH_AREA
    bl _rt__temp_dir
    cbz x0, 8f
    mov x0, #AT_FDCWD
    mov x1, sp
    NUMBER w2, O_SEARCH | O_CLOEXEC
    mov x3, #0
    bl _rt__openat
    tbnz x0, #63, 9f
    mov x20, x0
    // .rush- and 16 random digits
    add x0, sp, #(PATH_AREA + 32)
    mov x1, #8
    bl _rt_random
    ldr x9, [sp, #(PATH_AREA + 32)]
    add x21, sp, #PATH_AREA
    ADDRESS x10, Lclone_name
    ldr w11, [x10]
    str w11, [x21]
    ldrh w11, [x10, #4]
    strh w11, [x21, #4]
    add x10, x21, #6
    mov w12, #16
1:  and w11, w9, #15
    add w11, w11, #'a'
    strb w11, [x10], #1
    lsr x9, x9, #4
    subs w12, w12, #1
    b.ne 1b
    strb wzr, [x10]
    mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _rt__clone
    cbnz x0, 7f
    mov x0, x20
    mov x1, x21
    NUMBER w2, O_CLOEXEC | O_NOFOLLOW
    mov x3, #0
    bl _rt__openat
    bl _rt__fd_high
    mov x22, x0
3:  mov x0, x20
    mov x1, x21
    mov w2, #0
    bl _unlinkat
    CHECKED 3b
    mov x0, x22
7:  mov x22, x0
    mov x0, x20
    bl _close
    mov x0, x22
9:  FRAME_END
    ret
8:  mov x0, #-ENOENT
    b 9b

// rt_dir_read(fd, out, capacity) -> number of entries, 0 = the end. An entry is ENTRY_HEAD bytes and the name,
// filled up with zeros to a multiple of 8. The order is that of the volume. . and .. are left out. The names are
// what the volume says: a damaged one may contain anything
FUNC rt_dir_read
    FRAME_10 32
    mov x19, x0
    mov x20, x1                         // where the next entry goes
    mov x9, #LIST_AREA_MIN
    cmp x2, x9
    b.lo 8f
    // The system writes into the last two thirds, from there the entries move forward. One of ours is at most
    // half longer than one of the system, so it never reaches what was not read yet
    mov x9, #3
    udiv x9, x2, x9
    and x9, x9, #-16
    add x22, x1, x9                     // entry of the system
    sub x21, x2, x9
    add x24, x22, x21
    mov w9, #ATTR_BIT_MAP_COUNT
    NUMBER w10, ATTR_COMMON
    stp w9, w10, [sp]                   // attributes of all things
    stp wzr, wzr, [sp, #8]
    mov w9, #ATTR_FILE_DATALENGTH
    stp w9, wzr, [sp, #16]
1:  mov x0, x19
    mov x1, sp
    mov x2, x22
    mov x3, x21
    mov x4, #0
    bl _getattrlistbulk
    CHECKED 1b
    cmp x0, #0
    b.le 9f
    mov x23, x0                         // entries that are left
    mov x25, x0
2:  sub x9, x24, x22
    cmp x9, #36
    b.lo 7f
    ldr w26, [x22]
    cmp x26, x9
    b.hi 7f
    cmp x26, #36
    b.lo 7f
    // What the entry has: an error, the name, then the rest in the order of the bits
    ldr w9, [x22, #4]
    ldr w10, [x22, #16]
    add x11, x22, #24
    tbz w9, #29, 1f
    add x11, x11, #4
1:  tbz w9, #0, 7f
    ldrsw x12, [x11]
    ldr w28, [x11, #4]                  // the zero at the end included
    add x27, x11, x12
    sub x12, x27, x22
    add x12, x12, x28
    cmp x12, x26
    b.hi 7f
    cmp x27, x11
    b.lo 7f
    cbz x28, 7f
    sub x28, x28, #1
    add x11, x11, #8
    mov x13, #0
    tbz w9, #3, 1f
    ldr w13, [x11], #4
1:  mov x0, #0
    mov x1, #0
    tbz w9, #10, 1f
    ldp x0, x1, [x11], #16
1:  mov x14, #0
    tbz w9, #25, 1f
    ldr x14, [x11], #8
1:  mov x15, #0
    tbz w10, #9, 1f
    ldr x15, [x11]
1:  cmp w13, #7
    csel w13, w13, wzr, ls
    ADDRESS x16, Lentry_kinds
    ldrb w13, [x16, x13]
    bl _rt__nanos                       // changes x9..x11
    stp x13, x15, [x20, #ENTRY_KIND]
    stp x0, x14, [x20, #ENTRY_MODIFIED]
    str x28, [x20, #ENTRY_NAME_BYTES]
    add x20, x20, #ENTRY_HEAD
    mov x0, x20
    mov x1, x27
    mov x2, x28
    bl _memmove
    add x20, x20, x28
3:  tst x20, #7
    b.eq 4f
    strb wzr, [x20], #1
    b 3b
4:  add x22, x22, x26
    subs x23, x23, #1
    b.ne 2b
    mov x0, x25
9:  FRAME_10_END
    ret
7:  mov x0, #-EIO
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// x0 = path, x1 = area of PATH_AREA bytes: the path without links -> x0 = 0 or minus an error, ENOENT when a part is missing
INNER rt__real
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _realpath$DARWIN_EXTSN
    cmp x0, #0
    mov x0, #0
    b.ne 1f
    bl _rt__errno
1:  ldp x29, x30, [sp], #16
    ret

// x0 = area, x1 = its bytes: the directory for files that nobody needs later -> x0 = bytes, a slash is the last one; 0 = it
// does not fit
INNER rt__temp_dir
    ENTER_6
    mov x19, x1
    mov x2, x1
    mov x1, x0
    NUMBER w0, DARWIN_TEMP
    bl _confstr
    sub x0, x0, #1
    cmp x0, x19
    csel x0, x0, xzr, lo
    LEAVE_6
    ret

// x0 = path: the directory goes away with everything in it
INNER rt__remove_tree
    mov x1, #0
    mov w2, #REMOVEFILE_RECURSIVE
    b _removefile

// ---- writing to somebody who left is an error, no signal ------------------------------------------------

// x0 = the end of a pipe to write to
INNER rt__quiet_pipe
    mov w1, #F_SETNOSIGPIPE
    mov x2, #1
    b _rt__fcntl

// x0 = socket. One whose other side has gone already refuses this
INNER rt__quiet_socket
    sub sp, sp, #32
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    mov w9, #1
    str w9, [sp]
    mov w1, #SOL_SOCKET
    mov w2, #SO_NOSIGPIPE
    mov x3, sp
    mov w4, #4
    bl _setsockopt
    ldp x29, x30, [sp, #16]
    add sp, sp, #32
    ret

// Nobody reads the output of this program any more. The signal has ended it already, unless the program does not want that
INNER rt__output_left
    ret

// ---- queues of events ---------------------------------------------------------------------------------------

// x0 = queue, x1 = who, w2 = filter, w3 = flags, w4 = flags of the filter, x5 = token -> 0 or minus an error
INNER rt__queue_change
    FRAME (EVENT_BYTES)
    mov x19, x0
    str x1, [sp, #EVENT_IDENT]
    strh w2, [sp, #EVENT_FILTER]
    strh w3, [sp, #EVENT_FLAGS]
    str w4, [sp, #EVENT_FFLAGS]
    str xzr, [sp, #EVENT_DATA]
    str x5, [sp, #EVENT_TOKEN]
    stp xzr, xzr, [sp, #32]
1:  mov x0, x19
    mov x1, sp
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov w5, #0
    mov x6, #0
    bl _kevent64
    CHECKED 1b
    FRAME_END
    ret

// rt_queue_new() -> descriptor of a queue
FUNC rt_queue_new
    ENTER_6
    bl _kqueue
    CHECKED_ONCE
    tbnz x0, #63, 1f
    bl _rt__fd_high
    tbnz x0, #63, 1f
    mov x19, x0
    mov w1, #F_SETFD
    mov x2, #FD_CLOEXEC
    bl _rt__fcntl
    mov x0, x19
    mov x1, #0
    mov w2, #EVFILT_USER
    mov w3, #(EV_ADD | EV_CLEAR)
    mov w4, #0
    mov x5, #0
    bl _rt__queue_change
    tbnz x0, #63, 2f
    mov x0, x19
1:  LEAVE_6
    ret
2:  mov x20, x0
    mov x0, x19
    bl _close
    mov x0, x20
    b 1b

// rt_queue_watch(queue, fd, what, token) -> 0. what: READY_READ, READY_WRITE, with READY_ONCE only the next time
FUNC rt_queue_watch
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x0, #0
    tbz w21, #0, 1f
    mov w2, #EVFILT_READ
    bl Lwatch
    cbnz x0, 2f
1:  tbz w21, #1, 2f
    mov w2, #EVFILT_WRITE
    bl Lwatch
2:  LEAVE_6
    ret

// Of rt_queue_watch: w2 = filter
LOCAL Lwatch
    mov x0, x19
    mov x1, x20
    mov w3, #EV_ADD
    mov w9, #(EV_ADD | EV_ONESHOT)
    tst w21, #READY_ONCE
    csel w3, w3, w9, eq
    mov w4, #0
    mov x5, x22
    b _rt__queue_change

// rt_queue_forget(queue, fd, what) -> 0. A descriptor that is closed is forgotten without this
FUNC rt_queue_forget
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    tbz w21, #0, 1f
    mov w2, #EVFILT_READ
    mov w3, #EV_DELETE
    mov w4, #0
    mov x5, #0
    bl _rt__queue_change
1:  tbz w21, #1, 2f
    mov x0, x19
    mov x1, x20
    mov w2, #EVFILT_WRITE
    mov w3, #EV_DELETE
    mov w4, #0
    mov x5, #0
    bl _rt__queue_change
2:  mov x0, #0                          // it is not watched any more, whether it was or not
    LEAVE_6
    ret

// rt_queue_wake(queue) -> 0: whoever waits for this queue gets READY_WAKE. From any thread
FUNC rt_queue_wake
    mov x1, #0
    mov w2, #EVFILT_USER
    mov w3, #0
    mov w4, #NOTE_TRIGGER
    mov x5, #0
    b _rt__queue_change

// rt_queue_signal(queue, signal, token) -> 0: this signal does not end the process any more, the queue tells it
FUNC rt_queue_signal
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov w0, w20
    mov x1, #SIG_IGN
    bl _signal
    cmn x0, #1
    b.eq 1f
    mov x0, x19
    mov x1, x20
    mov w2, #EVFILT_SIGNAL
    mov w3, #(EV_ADD | EV_CLEAR)
    mov w4, #0
    mov x5, x21
    bl _rt__queue_change
    LEAVE_6
    ret
1:  bl _rt__errno
    LEAVE_6
    ret

// rt_queue_wait(queue, out, most, deadline) -> number of events HAPPENED_*, at least one
FUNC rt_queue_wait
    FRAME_10 (QUEUE_MOST * EVENT_BYTES + 16)
    mov x19, x0
    mov x20, x1
    mov x21, x3
    cmp x2, #1
    b.lt 8f
    mov x9, #QUEUE_MOST
    cmp x2, x9
    csel x22, x2, x9, lt
    bl _rt_cancelled
    cbnz w0, 7f
1:  add x6, sp, #(QUEUE_MOST * EVENT_BYTES)
    stp xzr, xzr, [x6]                  // no waiting here
    mov x0, x19
    mov x1, #0
    mov w2, #0
    mov x3, sp
    mov w4, w22
    mov w5, #0
    bl _kevent64
    CHECKED 1b
    cbnz x0, 2f
    mov x0, x19
    mov x1, #READY_READ
    mov x2, x21
    bl _rt__wait_fd
    tbz x0, #63, 1b
2:  tbnz x0, #63, 9f
    mov x9, sp
    mov x10, x20
    mov x11, x0
3:  ldrsh w12, [x9, #EVENT_FILTER]
    ldrh w13, [x9, #EVENT_FLAGS]
    mov w14, #READY_READ
    cmn w12, #1
    b.eq 4f
    mov w14, #READY_WRITE
    cmn w12, #2
    b.eq 4f
    mov w14, #READY_SIGNAL
    cmn w12, #6
    b.eq 5f
    mov w14, #READY_WAKE
    b 5f
4:  tst w13, #(EV_EOF | EV_ERROR)
    b.eq 5f
    orr w14, w14, #READY_END
5:  ldr x15, [x9, #EVENT_TOKEN]
    stp x15, x14, [x10, #HAPPENED_TOKEN]
    ldr x15, [x9, #EVENT_DATA]
    ldr x16, [x9, #EVENT_IDENT]
    stp x15, x16, [x10, #HAPPENED_COUNT]
    add x9, x9, #EVENT_BYTES
    add x10, x10, #HAPPENED_BYTES
    subs x11, x11, #1
    b.ne 3b
9:  FRAME_10_END
    ret
7:  mov x0, #-ECANCELED
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// ---- wakers: a queue that knows nothing but rt_queue_wake ------------------------------------------------------

INNER rt__waker_new
    b _rt_queue_new

INNER rt__waker_ring
    b _rt_queue_wake

// Takes the event out of the queue, so that there is nothing to read until the next one
INNER rt__waker_calm
    FRAME (EVENT_BYTES + 16)
    add x6, sp, #EVENT_BYTES
    stp xzr, xzr, [x6]                  // no waiting here
    mov x1, #0
    mov w2, #0
    mov x3, sp
    mov w4, #1
    mov w5, #0
    bl _kevent64
    FRAME_END
    ret

// ---- facts, other programs --------------------------------------------------------------------------------------

// rt_fact(name, n, out, capacity) -> bytes: what sysctl knows about the machine, for example hw.memsize
FUNC rt_fact
    FRAME (NAME_AREA + 16)
    mov x19, x2
    str x3, [sp, #NAME_AREA]
    mov x2, x1
    mov x1, x0
    mov x0, sp
    mov x3, #NAME_AREA
    bl _rt__area_fill
    cbnz x0, 1f
    mov x0, sp
    mov x1, x19
    add x2, sp, #NAME_AREA
    mov x3, #0
    mov x4, #0
    bl _sysctlbyname
    CHECKED_ONCE
    cbnz x0, 1f
    ldr x0, [sp, #NAME_AREA]
1:  FRAME_END
    ret

#define START_ATTR 0                    // frame of rt__spawn
#define START_ACTIONS 8
#define START_SIGNALS 16
#define START_PID 24
#define START_PATH 32
#define START_AREA 48

// x0 = START_*, x1 = path of the program, x2 = arguments, x3 = variables, both lists end with 0 -> x0 = number of the new
// process or minus an error
INNER rt__spawn
    FRAME_10 START_AREA
    mov x19, x0
    str x1, [sp, #START_PATH]
    mov x22, x2
    mov x23, x3
    mov x28, sp
    add x0, x28, #START_ATTR
    bl _posix_spawnattr_init
    cbnz w0, 6f
    add x0, x28, #START_ACTIONS
    bl _posix_spawn_file_actions_init
    cbnz w0, 5f
    mov w1, #(SPAWN_SETSIGDEF | SPAWN_SETSIGMASK | SPAWN_CLOEXEC_DEFAULT)
    ldr x9, [x19, #START_HOW]
    tbz x9, #0, 1f
    orr w1, w1, #SPAWN_SETPGROUP
1:  add x0, x28, #START_ATTR
    bl _posix_spawnattr_setflags
    cbnz w0, 4f
    str wzr, [x28, #START_SIGNALS]
    add x0, x28, #START_ATTR
    add x1, x28, #START_SIGNALS
    bl _posix_spawnattr_setsigmask
    cbnz w0, 4f
    NUMBER w9, SIGNALS_DEFAULT
    str w9, [x28, #START_SIGNALS]
    add x0, x28, #START_ATTR
    add x1, x28, #START_SIGNALS
    bl _posix_spawnattr_setsigdefault
    cbnz w0, 4f
    mov w20, #0                         // its descriptors 0, 1, 2
2:  add x9, x19, #START_IN
    ldr x21, [x9, w20, uxtw #3]
    mov w1, w20
    bl Lone_descriptor
    cbnz w0, 4f
    add w20, w20, #1
    cmp w20, #3
    b.ne 2b
    ldr x1, [x19, #START_PLACE]
    tbnz x1, #63, 3f
    add x0, x28, #START_ACTIONS
    bl _posix_spawn_file_actions_addfchdir_np
    cbnz w0, 4f
3:  add x0, x28, #START_PID
    ldr x1, [x28, #START_PATH]
    add x2, x28, #START_ACTIONS
    add x3, x28, #START_ATTR
    mov x4, x22
    mov x5, x23
    bl _posix_spawn
4:  mov w20, w0
    add x0, x28, #START_ACTIONS
    bl _posix_spawn_file_actions_destroy
    mov w0, w20
5:  mov w20, w0
    add x0, x28, #START_ATTR
    bl _posix_spawnattr_destroy
    mov w0, w20
6:  neg w0, w0                          // these functions return the number of the error
    sxtw x0, w0
    cbnz x0, 7f
    ldrsw x0, [x28, #START_PID]
7:  FRAME_10_END
    ret

// w1 = descriptor 0, 1 or 2 of the new program, x21 = what it shall be, x28 = area -> w0 = 0 or an error
LOCAL Lone_descriptor
    add x0, x28, #START_ACTIONS
    cmn x21, #3
    b.eq 3f
    cmn x21, #2
    b.eq 2f
    tbnz x21, #63, 1f
    mov w2, w1
    mov w1, w21
    cmp w1, w2
    b.eq 2f
    b _posix_spawn_file_actions_adddup2
1:  ADDRESS x2, Lnothing
    mov w3, #O_RDWR
    mov w4, #0
    b _posix_spawn_file_actions_addopen
2:  b _posix_spawn_file_actions_addinherit_np
3:  mov w2, w1
    mov w1, #1
    b _posix_spawn_file_actions_adddup2

// w0 = process -> x0 = a descriptor that can be read from as soon as it has ended, or minus an error
INNER rt__proc_watch
    FRAME EVENT_BYTES
    mov w19, w0
    bl _kqueue
    CHECKED_ONCE
    tbnz x0, #63, 9f
    bl _rt__fd_high
    tbnz x0, #63, 9f
    mov x20, x0
    mov w21, #EVFILT_PROC
    NUMBER w22, NOTE_EXIT
1:  str x19, [sp]
    strh w21, [sp, #8]
    mov w9, #EV_ADD_ONESHOT
    strh w9, [sp, #10]
    str w22, [sp, #12]
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    mov x0, x20
    mov x1, sp
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov w5, #0
    mov x6, #0
    bl _kevent64
    CHECKED_ONCE
    tbz x0, #63, 2f
    cmn w21, #10
    b.eq 3f
    mov w21, #EVFILT_USER               // it has ended already: an event that happens at once
    mov w22, #NOTE_TRIGGER
    b 1b
2:  mov x0, x20
9:  FRAME_END
    ret
3:  mov x19, x0
    mov x0, x20
    bl _close
    mov x0, x19
    b 9b

#endif
