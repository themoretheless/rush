// How a program comes to files, places and variables. Rules and numbers: sys.inc. Contract: docs/system.md.
//
// What a program may open is decided in the library (std/rights.rush) or, inside of a cell, by the server.
// Here are the facts the decision needs, and calls that cannot be led astray between the look and the use:
// a path is opened below an open directory in one step, and the system tells what it has opened (rt_fd_path).
#include "sys.inc"

#define X_OK 1

// What this process may open, as text; its pages can be read only once it is given
#define RIGHTS_BYTES 0x10000
#define RIGHTS_SET 0                    // 32 bits: 0 nobody has given anything, 1 it is being written, 2 done
#define RIGHTS_COUNT 8
#define RIGHTS_TEXT 16

// The other end of the channel opens things for this process
#define CHANNEL_FD 0                    // 32 bits: descriptor + 1, 0 = there is none
#define CHANNEL_LOCK 4                  // 32 bits: 0 free, 1 taken, 2 taken and somebody waits
#define CHANNEL_BROKEN 8                // 32 bits
#define CHANNEL_BYTES 16

// An answer: words of 64 bits
#define ANSWER_TEXT 0                   // address, for rt_answer_drop
#define ANSWER_BYTES 8
#define ANSWER_KIND 16                  // first byte of the message
#define ANSWER_FDS 24                   // four descriptors, -1 = none
#define ANSWER_RECORD 56
#define ANSWER_MOST 0x10000000          // more in one answer is a mistake

#define SCM_RIGHTS 1
#ifdef __ELF__
#define MSG_DONTWAIT 0x40
#define MSG_CTRUNC_BIT 3
#define CMSG_LEVEL 8
#define CMSG_TYPE 12
#define CMSG_DATA 16
#define MSG_FLAGS 48
#define MSGHDR_BYTES 64                 // it needs 56
#else
#define MSG_DONTWAIT 0x80
#define MSG_CTRUNC_BIT 5
#define CMSG_LEVEL 4
#define CMSG_TYPE 8
#define CMSG_DATA 12
#define MSG_FLAGS 44
#define MSGHDR_BYTES 48
#endif
#define CMSG_LEN 0
#define FDS_MOST 4
#define CONTROL_BYTES 32                // room for a control message with FDS_MOST descriptors
#define MSG_NAME 0
#define MSG_IOV 16
#define MSG_IOVLEN 24
#define MSG_CONTROL 32
#define MSG_CONTROLLEN 40
#define HEAD_BYTES 5                    // kind, number of bytes that follow (32 bits)

// The private directory of this process
#define PRIVATE_LOCK 0
#define PRIVATE_OWNER 4                 // 32 bits: process that made it
#define PRIVATE_PATH 8
#define PRIVATE_BYTES (8 + PATH_AREA)

#ifdef __ELF__
SHARED_ZEROS _rt__rights, RIGHTS_BYTES, 16
#else
.zerofill __DATA, __rt_rights, _rt__rights, RIGHTS_BYTES, 14
#endif
ZEROS Lchannel, CHANNEL_BYTES, 3
ZEROS Lprivate, PRIVATE_BYTES, 3
ZEROS Lhttp_plan, 8, 3

TEXTS
Lpath_variable:
    .asciz "PATH"
Lpath_usual:
    .asciz "/usr/bin:/bin:/usr/sbin:/sbin"
Lprivate_name:
    .asciz "rush-XXXXXXXXXX"
Lhere:
    .asciz "."

// ---- what the process may open ---------------------------------------------------------------------------

// rt_rights_set(text, n) -> 0, or -ERR_LOCKED: they were given before. Whoever starts the program calls this once,
// before any code of the program runs. Without it nothing is allowed. The form of the text: docs/system.md
FUNC rt_rights_set
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #(RIGHTS_BYTES - RIGHTS_TEXT)
    cmp x20, x9
    b.hi 8f
    ADDRESS x21, _rt__rights
    ldar w9, [x21]                      // not with cas: afterwards the page cannot be written
    cbnz w9, 7f
    mov w10, #1
    casal w9, w10, [x21]
    cbnz w9, 7f
    str x20, [x21, #RIGHTS_COUNT]
    add x0, x21, #RIGHTS_TEXT
    mov x1, x19
    mov x2, x20
    bl _memcpy
    mov w9, #2
    stlr w9, [x21]
    mov x0, x21
    mov x1, #RIGHTS_BYTES
    mov w2, #1                          // to read
    bl _mprotect
    CHECKED_ONCE
9:  LEAVE_6
    ret
7:  mov x0, #-ERR_LOCKED
    b 9b
8:  mov x0, #-E2BIG
    b 9b

// rt_rights(out) -> 0: address and bytes of the text; without rights the text is empty
FUNC rt_rights
    ADDRESS x9, _rt__rights
    ldar w10, [x9]
    mov x11, #0
    cmp w10, #2
    b.ne 1f
    ldr x11, [x9, #RIGHTS_COUNT]
1:  add x9, x9, #RIGHTS_TEXT
    stp x9, x11, [x0]
    mov x0, #0
    ret

// Only the in-process driver installs a transcript, before starting the
// program. The record and all its strings live until the driver returns.
// [seen, total, failed, matched, (expected bytes, size)...], all 64-bit.
FUNC rt_http_expect_set
    ADDRESS x9, Lhttp_plan
    stlr x0, [x9]
    mov x0, #0
    ret

// rt_http_match(line, n): 0 = ordinary program, 1 = exact match, -1 =
// a missing or different record. A zero length only queries the mode.
// A failure is sticky even if the application catches the client error.
FUNC rt_http_match
    ADDRESS x9, Lhttp_plan
    ldar x9, [x9]
    cbz x9, 4f
    cbz x1, 3f
    mov x10, #1
    ldaddal x10, x11, [x9]
    ldp x12, x13, [x9, #8]
    cbnz x13, 5f
    cmp x11, x12
    b.hs 5f
    add x12, x9, x11, lsl #4
    ldp x13, x14, [x12, #32]
    cmp x1, x14
    b.ne 5f
1:  ldrb w14, [x0], #1
    ldrb w15, [x13], #1
    cmp w14, w15
    b.ne 5f
    subs x1, x1, #1
    b.ne 1b
    add x9, x9, #24
    ldaddal x10, x11, [x9]
3:  mov x0, #1
    ret
4:  mov x0, #0
    ret
5:  add x9, x9, #16
    stlr x10, [x9]
    mov x0, #-1
    ret

// Explicit exit(0) bypasses the return to the in-process driver. A slot
// claimed by a concurrent client only counts after its last byte matches.
FUNC rt__http_complete
    ADDRESS x9, Lhttp_plan
    ldar x9, [x9]
    cbz x9, 1f
    add x10, x9, #24
    ldar x11, [x10]
    ldr x12, [x9, #8]
    cmp x11, x12
    b.ne 2f
    ldar x10, [x9]
    cmp x10, x12
    b.ne 2f
    ldr x10, [x9, #16]
    cbnz x10, 2f
1:  mov x0, #1
    ret
2:  mov x0, #0
    ret

// rt_bound(record, i, out) -> 1: address and bytes of the right at place i in a bound that holds now, record 0 is that of the
// innermost function with `uses`. 0 = it has no more rights, -1 = no more functions. The records: rt_uses_begin
FUNC rt_bound
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl _rt_uses
1:  cbz x0, 3f
    cbz x19, 2f
    ldr x0, [x0]
    sub x19, x19, #1
    b 1b
2:  ldr x9, [x0, #8]
    cmp x20, x9
    b.hs 4f
    add x0, x0, x20, lsl #4
    ldp x10, x11, [x0, #16]
    stp x10, x11, [x21]
    mov x0, #1
    b 5f
3:  mov x0, #-1
    b 5f
4:  mov x0, #0
5:  LEAVE_6
    ret

// ---- paths -----------------------------------------------------------------------------------------------------

// rt_path_open(directory, path, n, how) -> descriptor of a file or directory that exists. The path has any number
// of parts, but neither `..` nor a link leads out of the directory: the system refuses while it walks, ENOTCAPABLE.
// Without a directory (-1) the path begins with / and no part of it may be a link: ELOOP. New files are made with
// rt_name_open, emptying one is left to rt_fd_cut: both only when it is known what was opened
FUNC rt_path_open
    FRAME PATH_AREA
    mov x19, x0
    mov w20, w3
    mov x0, sp
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 1f
    tst w20, #(OPEN_CREATE | OPEN_NEW | OPEN_CUT)
    b.ne 2f
    orr w0, w20, #OPEN_NO_WAIT
    bl _rt__open_flags
    tbnz x0, #63, 1f
    ldrb w9, [sp]
    cbz w9, 2f
    tbnz x19, #63, 3f
    orr w2, w0, #O_RESOLVE_BENEATH
    mov x0, x19
4:  mov x1, sp
    mov x3, #0
    bl _rt__openat
    mov w1, w20
    bl _rt__only_files
1:  FRAME_END
    ret
2:  mov x0, #-EINVAL
    b 1b
3:  cmp w9, #'/'
    b.ne 2b
    orr w2, w0, #O_NOFOLLOW_ANY
    mov x0, #AT_FDCWD
    b 4b

// rt_any_open(path, n, how, mode) -> descriptor: as every other program opens it, links are followed, all kinds are
// allowed, and opening a pipe waits for its other side. For processes that may do what their user may do
FUNC rt_any_open
    FRAME PATH_AREA
    mov w20, w2
    mov x21, x3
    mov x2, x1
    mov x1, x0
    mov x0, sp
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 1f
    mov w0, w20
    bl _rt__open_flags
    tbnz x0, #63, 1f
    mov x19, x0
    bl _rt_block_begin
    mov x0, #AT_FDCWD
    mov x1, sp
    mov x2, x19
    mov x3, x21
    bl _rt__openat
    bl _rt__fd_high
    mov x19, x0
    bl _rt_block_end
    mov x0, x19
1:  FRAME_END
    ret

// rt_any_info(path, n, info, follow) -> 0: the record INFO_* is filled. follow 0: of a link itself
FUNC rt_any_info
    FRAME (STAT_BYTES + PATH_AREA)
    mov x19, x2
    mov x20, x3
    mov x2, x1
    mov x1, x0
    add x0, sp, #STAT_BYTES
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 2f
    mov x0, #AT_FDCWD
    add x1, sp, #STAT_BYTES
    mov x2, sp
    cmp x20, #0
    mov w9, #AT_SYMLINK_NOFOLLOW
    csel w3, w9, wzr, eq
    bl _rt__stat_at
    cbnz x0, 2f
    mov x0, sp
    mov x1, x19
    bl _rt__info_fill
2:  FRAME_END
    ret

// rt_link_read(directory, name, n, out, capacity) -> bytes: where a link leads, as it is written in it
FUNC rt_link_read
    FRAME (NAME_AREA + PATH_AREA)
    mov x19, x0
    mov x20, x3
    mov x21, x4
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 2f
    mov x0, x19
    mov x1, sp
    add x2, sp, #NAME_AREA
    mov x3, #(PATH_AREA - 1)
    bl _readlinkat
    cmn x0, #1
    b.eq 3f
    add x9, sp, #NAME_AREA
    strb wzr, [x9, x0]
    mov x0, x9
    mov x1, x20
    mov x2, x21
    bl _rt__text_give
2:  FRAME_END
    ret
3:  bl _rt__errno
    b 2b

// rt_real_path(path, n, out, capacity) -> bytes: the path without links, as the system would report it. What does
// not exist yet keeps its text. For the rights that a program is started with, not for deciding about a path
// that somebody can change meanwhile
FUNC rt_real_path
    FRAME (3 * PATH_AREA)
    mov x19, x2
    mov x20, x3
    mov x21, x1                         // so much of the text is looked for
    mov x22, x1
    mov x2, x1
    mov x1, x0
    mov x0, sp
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 9f
    ldrb w9, [sp]
    cmp w9, #'/'
    b.ne 8f
    add x0, sp, #PATH_AREA              // the text stays there
    mov x1, sp
    add x2, x21, #1
    bl _memcpy
1:  mov x0, sp
    add x1, sp, #(2 * PATH_AREA)
    bl _rt__real
    cbz x0, 4f
    cmn x0, #ENOENT
    b.ne 9f
    // Without its last part
2:  cbz x21, 9f
    sub x21, x21, #1
    mov x9, sp
    ldrb w10, [x9, x21]
    strb wzr, [x9, x21]
    cmp w10, #'/'
    b.ne 2b
    cbnz x21, 1b
    mov w10, #'/'
    strb w10, [sp]
    strb wzr, [sp, #1]
    b 1b
4:  add x0, sp, #(2 * PATH_AREA)
    bl _strlen
    mov x23, x0
    sub x24, x22, x21                   // the part that does not exist, with its slash
    add x9, sp, #(2 * PATH_AREA)
    cmp x23, #1                         // only the root ends with a slash
    b.ne 5f
    cbz x24, 5f
    mov x23, #0
5:  add x9, x23, x24
    cmp x9, #(PATH_AREA - 1)
    b.hi 7f
    add x0, sp, #(2 * PATH_AREA)
    add x0, x0, x23
    add x1, sp, #PATH_AREA
    add x1, x1, x21
    add x2, x24, #1
    bl _memcpy
    add x0, sp, #(2 * PATH_AREA)
    mov x1, x19
    mov x2, x20
    bl _rt__text_give
9:  FRAME_END
    ret
7:  mov x0, #-ENAMETOOLONG
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// rt_here(out, capacity) -> bytes of the path of the working directory, without links
FUNC rt_here
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x0, #AT_FDCWD
    ADDRESS x1, Lhere
    NUMBER w2, O_SEARCH | O_CLOEXEC
    mov x3, #0
    bl _rt__openat
    tbnz x0, #63, 1f
    mov x21, x0
    mov x1, x19
    mov x2, x20
    bl _rt_fd_path
    mov x22, x0
    mov x0, x21
    bl _close
    mov x0, x22
1:  LEAVE_6
    ret

// ---- the private directory ----------------------------------------------------------------------------------------

// rt_private_dir(out, capacity, make) -> bytes of the path of a directory for this process alone. It is made at the first
// call with make = 1 and removed with everything in it when the process ends; make = 0: 0 while there is none
FUNC rt_private_dir
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x23, x2
    ADDRESS x21, Lprivate
    mov x0, x21
    bl _os_unfair_lock_lock
    bl _getpid
    ldr w9, [x21, #PRIVATE_OWNER]
    cmp w9, w0
    b.eq 3f
    mov w22, w0                         // after a fork the child gets one of its own
    mov x0, #0
    cbz x23, 5f
    add x0, x21, #PRIVATE_PATH
    mov x1, #(PATH_AREA - 32)
    bl _rt__temp_dir
    cbz x0, 7f
    add x9, x21, #PRIVATE_PATH
    add x9, x9, x0                      // behind the slash the path ends with
    ADDRESS x10, Lprivate_name
    ldp x11, x12, [x10]
    stp x11, x12, [x9]
    add x0, x21, #PRIVATE_PATH
    bl _mkdtemp
    cbz x0, 6f
    ldr w9, [x21, #PRIVATE_OWNER]
    str w22, [x21, #PRIVATE_OWNER]
    cbnz w9, 3f                         // the routine that removes it was entered before the fork
    ADDRESS x0, Lprivate_remove
    bl _atexit
3:  add x0, x21, #PRIVATE_PATH
    mov x1, x19
    mov x2, x20
    bl _rt__text_give
5:  mov x22, x0
    mov x0, x21
    bl _os_unfair_lock_unlock
    mov x0, x22
    LEAVE_6
    ret
6:  bl _rt__errno
    b 5b
7:  mov x0, #-ENOENT
    b 5b

// At the end of the process
LOCAL Lprivate_remove
    ENTER_6
    ADDRESS x19, Lprivate
    bl _getpid
    ldr w9, [x19, #PRIVATE_OWNER]
    cmp w9, w0
    b.ne 1f                             // it belongs to the process this one was forked from
    add x0, x19, #PRIVATE_PATH
    bl _rt__remove_tree
1:  LEAVE_6
    ret

// ---- variables and programs -----------------------------------------------------------------------------------------

// rt_env_text(name, n, out) -> 0: address and bytes of the value of a variable, or -ENOENT
FUNC rt_env_text
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl __NSGetEnviron
    ldr x9, [x0]
    cbz x20, 4f
    mov x11, #0
6:  ldrb w12, [x19, x11]
    cmp w12, #'='                       // it would find NAME=part for a value that begins with part
    b.eq 4f
    add x11, x11, #1
    cmp x11, x20
    b.ne 6b
1:  ldr x10, [x9], #8
    cbz x10, 4f
    mov x11, #0
2:  ldrb w12, [x10, x11]
    cbz w12, 1b
    cmp x11, x20
    b.eq 3f
    ldrb w13, [x19, x11]
    cmp w12, w13
    b.ne 1b
    add x11, x11, #1
    b 2b
3:  cmp w12, #'='
    b.ne 1b
    add x0, x10, x11
    add x0, x0, #1
    str x0, [x21]
    bl _strlen
    str x0, [x21, #8]
    mov x0, #0
5:  LEAVE_6
    ret
4:  mov x0, #-ENOENT
    b 5b

// rt_env_at(i, out) -> 0: address and bytes of the variable at place i as NAME=value, or -ENOENT behind the last
FUNC rt_env_at
    ENTER_6
    mov x19, x0
    mov x20, x1
    tbnz x19, #63, 2f
    bl __NSGetEnviron
    ldr x9, [x0]
1:  ldr x10, [x9], #8
    cbz x10, 2f
    subs x19, x19, #1
    b.pl 1b
    str x10, [x20]
    mov x0, x10
    bl _strlen
    str x0, [x20, #8]
    mov x0, #0
3:  LEAVE_6
    ret
2:  mov x0, #-ENOENT
    b 3b

// rt_program_find(name, n, out, capacity) -> bytes of the path of a program. A name is looked for in the directories
// of PATH, of which only those that begin with / count; a path must begin with / itself
FUNC rt_program_find
    FRAME_10 (PATH_AREA + STAT_BYTES)
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    sub x9, x1, #1
    cmp x9, #(PATH_AREA - 2)
    b.hi 8f
    mov x9, #0
    mov w10, #0
1:  ldrb w11, [x19, x9]
    cbz w11, 8f
    cmp w11, #'/'
    csinc w10, w10, wzr, ne
    add x9, x9, #1
    cmp x9, x20
    b.ne 1b
    cbz w10, 2f
    ldrb w11, [x19]
    cmp w11, #'/'
    b.ne 8f
    mov x0, sp
    mov x1, x19
    mov x2, x20
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 9f
    bl Lprogram_test
    cbnz x0, 9f
    b 7f
2:  ADDRESS x0, Lpath_variable
    bl _getenv
    ADDRESS x9, Lpath_usual
    cmp x0, #0
    csel x23, x9, x0, eq
    mov x24, #-ENOENT
3:  // x23 = next directory of the list
    mov x25, x23
4:  ldrb w9, [x25]
    cbz w9, 5f
    cmp w9, #':'
    b.eq 5f
    add x25, x25, #1
    b 4b
5:  sub x26, x25, x23
    ldrb w9, [x23]
    cmp w9, #'/'
    b.ne 6f
    add x9, x26, x20
    cmp x9, #(PATH_AREA - 2)
    b.hi 6f
    mov x0, sp
    mov x1, x23
    mov x2, x26
    bl _memcpy
    mov x9, sp
    add x9, x9, x26
    mov w10, #'/'
    strb w10, [x9], #1
    mov x0, x9
    mov x1, x19
    mov x2, x20
    mov x3, #PATH_AREA
    bl _rt__area_fill
    cbnz x0, 9f
    bl Lprogram_test
    cbz x0, 7f
    cmn x0, #ENOENT
    b.eq 6f
    cmn x0, #ENOTDIR
    csel x24, x24, x0, eq               // it is there but cannot be started: that is told when no other is found
6:  ldrb w9, [x25]
    add x23, x25, #1
    cbnz w9, 3b
    mov x0, x24
    b 9f
7:  mov x0, sp
    mov x1, x21
    mov x2, x22
    bl _rt__text_give
9:  FRAME_10_END
    ret
8:  mov x0, #-EINVAL
    b 9b

// Of rt_program_find: the path at sp is a file this user can start? -> x0 = 0 or minus an error
LOCAL Lprogram_test
    mov x9, sp
    ENTER_6
    mov x19, x9
    mov x0, #AT_FDCWD
    mov x1, x19
    add x2, x19, #PATH_AREA
    mov w3, #0
    bl _rt__stat_at
    cbnz x0, 2f
    ldrh w0, [x19, #(PATH_AREA + STAT_MODE)]
    bl _rt__file_kind
    cmp w0, #FILE_PLAIN
    mov x0, #-EACCES
    b.ne 2f
    mov x0, x19
    mov w1, #X_OK
    bl _access
    CHECKED_ONCE
2:  LEAVE_6
    ret

// ---- the channel to a server that opens things for this process ---------------------------------------------------------
// A message is one byte that says its kind, the number of bytes that follow (32 bits, little endian) and those bytes. The
// descriptors that belong to it come with its first byte. A question is answered before the next one is sent

// rt_channel(fd) -> 0: from now on the library asks at this descriptor
FUNC rt_channel
    ADDRESS x9, Lchannel
    str wzr, [x9, #CHANNEL_BROKEN]
    add w10, w0, #1
    stlr w10, [x9]
    mov x0, #0
    ret

// rt_channel_is() -> 1: things are opened by a server
FUNC rt_channel_is
    ADDRESS x9, Lchannel
    ldar w9, [x9]
    cmp w9, #0
    cset x0, ne
    ret

// rt_ask(question, n, kind, answer) -> 0: the record ANSWER_* is filled; its text goes back with rt_answer_drop
FUNC rt_ask
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    ADDRESS x23, Lchannel
    ldr w9, [x23, #CHANNEL_FD]
    cbz w9, 8f
    lsr x9, x20, #32
    cbnz x9, 7f
    // The lock, for tasks that ask at the same time
    add x24, x23, #CHANNEL_LOCK
    mov w9, #0
    mov w10, #1
    casa w9, w10, [x24]
    cbz w9, 2f
1:  mov w9, #2
    swpa w9, w9, [x24]
    cbz w9, 2f
    mov x0, x24
    mov w1, #2
    mov x2, #-1
    bl _rt_wait
    cmp w0, #2
    b.ne 1b
    bl _sched_yield                     // the task was asked to end, but this question still belongs to its work
    b 1b
2:  ldr w9, [x23, #CHANNEL_BROKEN]
    mov x0, #-ERR_SERVER
    cbnz w9, 5f
    ldr w0, [x23, #CHANNEL_FD]
    sub w0, w0, #1
    mov x1, x19
    mov x2, x20
    mov x3, x21
    bl Lmessage_send
    cbnz x0, 4f
    ldr w0, [x23, #CHANNEL_FD]
    sub w0, w0, #1
    mov x1, #FOREVER
    mov x2, x22
    mov x3, #READY_SURE                 // half an answer would spoil all that follow
    bl Lmessage_take
    cbz x0, 5f
4:  mov w9, #1
    str w9, [x23, #CHANNEL_BROKEN]
    mov x0, #-ERR_SERVER
5:  mov x19, x0
    swpl wzr, w9, [x24]
    cmp w9, #2
    b.ne 6f
    mov x0, x24
    mov w1, #0
    bl _rt_wake
6:  mov x0, x19
9:  LEAVE_6
    ret
7:  mov x0, #-E2BIG
    b 9b
8:  mov x0, #-ERR_SERVER
    b 9b

// rt_answer_wait(fd, deadline, answer) -> 0: the same for an answer that comes later over a descriptor of its own
FUNC rt_answer_wait
    mov x3, #0
    b Lmessage_take

// rt_answer_drop(address) -> 0: the text of an answer is not needed any more
FUNC rt_answer_drop
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _free
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret

// w0 = descriptor, x1 = text, x2 = bytes, w3 = kind -> x0 = 0 or minus an error
LOCAL Lmessage_send
    FRAME 48
    mov w19, w0
    strb w3, [sp, #32]
    stur w2, [sp, #33]
    add x9, sp, #32                     // struct iovec: the head, the text
    mov x10, #HEAD_BYTES
    stp x9, x10, [sp]
    stp x1, x2, [sp, #16]
    add x20, x2, #HEAD_BYTES            // bytes that are left
1:  mov w0, w19
    mov x1, sp
    mov w2, #2
    bl _writev
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.eq 3f
    cmp x0, #0
    b.le 9f
    subs x20, x20, x0
    b.eq 8f
    // What was sent is taken off the head first
    ldp x9, x10, [sp]
    cmp x0, x10
    csel x11, x0, x10, lo
    add x9, x9, x11
    sub x10, x10, x11
    stp x9, x10, [sp]
    sub x0, x0, x11
    ldp x9, x10, [sp, #16]
    add x9, x9, x0
    sub x10, x10, x0
    stp x9, x10, [sp, #16]
    b 1b
3:  mov w0, w19
    mov x1, #(READY_WRITE | READY_SURE)
    mov x2, #FOREVER
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 9f
8:  mov x0, #0
9:  FRAME_END
    ret

// w0 = descriptor, x1 = deadline, x2 = answer to fill, x3 = 0 or READY_SURE -> x0 = 0 or minus an error
#define TAKE_MSG 0                      // frame
#define TAKE_IOV MSGHDR_BYTES
#define TAKE_CONTROL (TAKE_IOV + 16)
#define TAKE_HEAD (TAKE_CONTROL + CONTROL_BYTES)
#define TAKE_AREA (TAKE_HEAD + 16)
LOCAL Lmessage_take
    FRAME TAKE_AREA
    mov w19, w0
    mov x20, x1
    mov x21, x2
    orr x22, x3, #READY_READ
    mov x9, #-1
    stp xzr, xzr, [x21, #ANSWER_TEXT]
    str xzr, [x21, #ANSWER_KIND]
    stp x9, x9, [x21, #ANSWER_FDS]
    stp x9, x9, [x21, #(ANSWER_FDS + 16)]
    mov x23, #0                         // bytes of the head that are there
1:  stp xzr, xzr, [sp, #TAKE_MSG]
    add x9, sp, #TAKE_IOV
    mov x10, #1
    stp x9, x10, [sp, #MSG_IOV]
    add x9, sp, #TAKE_CONTROL
    mov x10, #CONTROL_BYTES
    stp x9, x10, [sp, #MSG_CONTROL]
    add x9, sp, #TAKE_HEAD
    add x9, x9, x23
    mov x10, #HEAD_BYTES
    sub x10, x10, x23
    stp x9, x10, [sp, #TAKE_IOV]
    mov w0, w19
    mov x1, sp
    mov w2, #MSG_DONTWAIT
    bl _recvmsg
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.eq 3f
    cmn x0, #ENOTSOCK
    b.eq 4f
    cmp x0, #0
    b.lt 8f
    b.eq 7f
    mov x24, x0
    bl Lfds_take
    cbnz x0, 8f
    mov x0, x24
2:  add x23, x23, x0
    cmp x23, #HEAD_BYTES
    b.lo 1b
    // The head is complete
    ldrb w9, [sp, #TAKE_HEAD]
    str x9, [x21, #ANSWER_KIND]
    ldur w23, [sp, #(TAKE_HEAD + 1)]
    mov w9, #ANSWER_MOST
    cmp w23, w9
    b.hi 7f
    add x0, x23, #1
    bl _malloc
    cbz x0, 6f
    stp x0, xzr, [x21, #ANSWER_TEXT]
5:  ldp x1, x9, [x21, #ANSWER_TEXT]
    subs x2, x23, x9
    b.eq 9f
    add x1, x1, x9
    mov w0, w19
    mov x3, x20
    mov x4, x22
    bl Lsome_read
    cmp x0, #0
    b.lt 8f
    b.eq 7f
    ldr x9, [x21, #ANSWER_BYTES]
    add x9, x9, x0
    str x9, [x21, #ANSWER_BYTES]
    b 5b
9:  mov x0, #0
10: FRAME_END
    ret
3:  mov w0, w19
    mov x1, x22
    mov x2, x20
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 8f
4:  // A pipe cannot carry descriptors, the rest is the same
    add x1, sp, #TAKE_HEAD
    add x1, x1, x23
    mov x2, #HEAD_BYTES
    sub x2, x2, x23
    mov w0, w19
    mov x3, x20
    mov x4, x22
    bl Lsome_read
    cmp x0, #0
    b.gt 2b
    b.lt 8f
7:  mov x0, #-ERR_SERVER                // it ended in the middle, or the message makes no sense
    b 8f
6:  mov x0, #-ENOMEM
8:  mov x23, x0
    ldr x0, [x21, #ANSWER_TEXT]
    bl _free
    stp xzr, xzr, [x21, #ANSWER_TEXT]
    mov x24, #0
1:  add x9, x21, #ANSWER_FDS
    ldr x0, [x9, x24, lsl #3]
    tbnz x0, #63, 2f
    bl _close
    add x9, x21, #ANSWER_FDS
    mov x10, #-1
    str x10, [x9, x24, lsl #3]
2:  add x24, x24, #1
    cmp x24, #FDS_MOST
    b.ne 1b
    mov x0, x23
    b 10b

// w0 = descriptor, x1 = to, x2 = bytes, x3 = deadline, x4 = what to wait for -> x0 = bytes read, 0 the end. The
// descriptor may wait by itself, so it is only read when something is there
LOCAL Lsome_read
    ENTER_6
    mov w19, w0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x4
1:  mov w0, w19
    mov x1, x23
    mov x2, x22
    bl _rt__wait_fd
    tbnz x0, #63, 2f
    mov w0, w19
    mov x1, x20
    mov x2, x21
    bl _read
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.eq 1b
2:  LEAVE_6
    ret

// Of Lmessage_take, in its frame: descriptors that came go to the answer -> x0 = 0 or minus an error
LOCAL Lfds_take
    mov x9, sp
    ENTER_6
    mov x19, x9
    ldr w9, [x19, #MSG_CONTROLLEN]
    cmp w9, #CMSG_DATA
    b.lo 8f
    ldr w10, [x19, #(TAKE_CONTROL + CMSG_LEN)]
    cmp w10, w9
    b.hi 7f
    ldr w11, [x19, #(TAKE_CONTROL + CMSG_LEVEL)]
    ldr w12, [x19, #(TAKE_CONTROL + CMSG_TYPE)]
    mov w13, #SOL_SOCKET
    cmp w11, w13
    b.ne 8f
    cmp w12, #SCM_RIGHTS
    b.ne 8f
    subs w10, w10, #CMSG_DATA
    b.lo 7f
    lsr w22, w10, #2                    // number of descriptors
    // recvmsg has already installed these, even when the answer is invalid.
    // Darwin fits five descriptors in 32 bytes. Never overwrite an earlier
    // batch received on another fragment of the same header.
    mov x20, #0
    cmp w22, #FDS_MOST
    b.hi 5f
    ldr x9, [x21, #ANSWER_FDS]
    tbz x9, #63, 5f
1:  cmp x20, x22
    b.eq 2f
    add x9, x19, #(TAKE_CONTROL + CMSG_DATA)
    ldrsw x0, [x9, x20, lsl #2]
    bl _rt__fd_high
    mov x23, x0
    tbnz x0, #63, 4f
    mov w1, #F_SETFD
    mov x2, #FD_CLOEXEC
    bl _rt__fcntl
    add x9, x21, #ANSWER_FDS
    str x23, [x9, x20, lsl #3]
    tbnz x0, #63, 4f
    add x20, x20, #1
    b 1b
4:  // fd_high consumed this one or the caller now owns it in ANSWER_FDS.
    add x20, x20, #1
5:  cmp x20, x22
    b.hs 7f
    add x9, x19, #(TAKE_CONTROL + CMSG_DATA)
    ldr w0, [x9, x20, lsl #2]
    bl _close
    add x20, x20, #1
    b 5b
2:  ldr w9, [x19, #MSG_FLAGS]
    tbnz w9, #MSG_CTRUNC_BIT, 7f        // more came than fit
8:  mov x0, #0
9:  LEAVE_6
    ret
7:  mov x0, #-ERR_SERVER
    b 9b

// rt_fd_adopt(fd) -> 0: a socket or pipe that somebody else has opened gets what the calls rt_io_* rely on:
// it does not wait by itself, and writing to somebody who left is an error, no signal
FUNC rt_fd_adopt
    ENTER_6
    mov x19, x0
    mov w1, #F_GETFL
    mov x2, #0
    bl _rt__fcntl
    tbnz x0, #63, 1f
    orr x2, x0, #O_NONBLOCK
    mov x0, x19
    mov w1, #F_SETFL
    bl _rt__fcntl
    tbnz x0, #63, 1f
    mov x0, x19
    bl _rt__quiet_pipe
    mov x0, #0                          // a descriptor that is only read has no use for it
1:  LEAVE_6
    ret
