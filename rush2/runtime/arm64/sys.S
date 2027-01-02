// Calls of the system for the library: descriptors, names in an open directory, memory maps, the
// terminal, facts about the machine. Rules and numbers: sys.inc. Contract: docs/system.md
#include "sys.inc"

#define TCSAFLUSH 2
#define RAW_FD 0                        // what rt_term_raw remembers
#define RAW_STATE 8
#define RAW_BYTES (RAW_STATE + TERMIOS_BYTES)

#define FD_LIMIT_SURE 10240             // OPEN_MAX

#define MAP_FILE_SHARED 0x1
#define MAP_FILE_PRIVATE 0x2

TEXTS
Lzone_place:
    .asciz "/usr/share/zoneinfo/"
Lzone_link:
    .asciz "/etc/localtime"
Lzone_mark:
    .asciz "/zoneinfo/"
Lzone_variable:
    .asciz "TZ"
Lzone_none:
    .asciz "UTC"
Lstream_words:
    .asciz "a file could not be written to its end: "
Lstream_help:
    .asciz "; `f.close()?` gives this as an error: "
#define ZONE_PLACE_BYTES 20
#define ZONE_MARK_BYTES 10

// ---- shared by the files of this layer -------------------------------------------------------

// Copies a text into an area and ends it with a zero. x0 = area, x1 = text, x2 = its bytes, x3 = bytes
// of the area -> x0 = 0 or minus an error. Changes x0, x9, x10 only
INNER rt__area_fill
    cmp x2, x3
    b.hs 3f                             // a negative number of bytes is a large one here
    mov x9, #0
1:  cmp x9, x2
    b.eq 2f
    ldrb w10, [x1, x9]
    cbz w10, 4f
    strb w10, [x0, x9]
    add x9, x9, #1
    b 1b
2:  strb wzr, [x0, x9]
    mov x0, #0
    ret
3:  mov x0, #-ENAMETOOLONG
    ret
4:  mov x0, #-EINVAL
    ret

// The same for one name in a directory, x0 = area of NAME_AREA bytes: no slash, not empty, not . or ..
// Changes x0, x3, x9, x10, x11 only
INNER rt__name_fill
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x11, x0
    cbz x2, 4f
    mov x3, #NAME_AREA
    bl _rt__area_fill
    cbnz x0, 3f
    ldrb w9, [x11]
    cmp w9, #'.'
    b.ne 1f
    ldrb w9, [x11, #1]
    cbz w9, 4f                          // .
    cmp w9, #'.'
    b.ne 1f
    ldrb w9, [x11, #2]
    cbz w9, 4f                          // ..
1:  ldrb w9, [x11], #1
    cmp w9, #'/'
    b.eq 4f
    cbnz w9, 1b
    mov x0, #0
3:  ldp x29, x30, [sp], #16
    ret
4:  mov x0, #-EINVAL
    b 3b

// w0 = OPEN_* -> x0 = flags of the system or minus an error. Changes x0, x9 only
INNER rt__open_flags
    tst w0, #(OPEN_APPEND | OPEN_CREATE | OPEN_NEW | OPEN_CUT)
    b.eq 1f
    tbz w0, #1, 9f                      // these change something: without the right to write there is none
1:  mov w9, w0
    and w0, w9, #(OPEN_READ | OPEN_WRITE)
    cmp w0, #OPEN_READ
    b.eq 2f                             // O_RDONLY is 0
    cmp w0, #OPEN_WRITE
    b.eq 3f
    cbnz w0, 4f
    tbz w9, #6, 9f
    NUMBER w0, O_SEARCH                 // a directory whose names one wants to use
    b 5f
2:  mov w0, #0
    b 5f
3:  mov w0, #O_WRONLY
    b 5f
4:  mov w0, #O_RDWR
5:  orr w0, w0, #O_CLOEXEC
    tbz w9, #2, 1f
    orr w0, w0, #O_APPEND
1:  tbz w9, #3, 1f
    orr w0, w0, #O_CREAT
1:  tbz w9, #4, 1f
    orr w0, w0, #O_CREAT
    orr w0, w0, #O_EXCL
1:  tbz w9, #5, 1f
    orr w0, w0, #O_TRUNC
1:  tbz w9, #6, 1f
    orr w0, w0, #O_DIRECTORY
1:  tbz w9, #7, 1f
    orr w0, w0, #O_NOFOLLOW
1:  tbz w9, #8, 1f
    orr w0, w0, #O_NONBLOCK
1:  mov w9, #O_NOCTTY                   // a terminal that is opened by mistake does not become ours
    orr w0, w0, w9
    ret
9:  mov x0, #-EINVAL
    ret

// x0 = seconds, x1 = nanoseconds -> x0 = both in nanoseconds, at the limit of the type when they do not fit
INNER rt__nanos
    NUMBER w9, 1000000000
    smulh x10, x0, x9
    mul x11, x0, x9
    cmp x10, x11, asr #63
    b.ne 1f
    adds x11, x11, x1
    b.vs 1f
    mov x0, x11
    ret
1:  mov x9, #FOREVER
    cmp x0, #0
    cinv x0, x9, lt                     // before 1677 or after 2262
    ret

// w0 = st_mode -> x0 = FILE_*. Changes x0, x9 only
INNER rt__file_kind
    ubfx w9, w0, #12, #4
    ADDRESS x0, Lkinds
    ldrb w0, [x0, w9, uxtw]
    ret

CONSTANTS
Lkinds: // by the upper four bits of st_mode: pipe 1, character device 2, directory 4, block device 6, file 8, link 10, socket 12
    .byte FILE_OTHER, FILE_PIPE, FILE_DEVICE, FILE_OTHER, FILE_DIRECTORY, FILE_OTHER, FILE_DEVICE, FILE_OTHER
    .byte FILE_PLAIN, FILE_OTHER, FILE_LINK, FILE_OTHER, FILE_SOCKET, FILE_OTHER, FILE_OTHER, FILE_OTHER

// x0 = what rt__stat_* has filled, x1 = INFO record to fill -> x0 = 0
INNER rt__info_fill
    ENTER_6
    mov x19, x0
    mov x20, x1
    ldrh w0, [x19, #STAT_MODE]
    and w9, w0, #0xfff
    str x9, [x20, #INFO_MODE]
    bl _rt__file_kind
    str x0, [x20, #INFO_KIND]
    ldr x9, [x19, #STAT_SIZE]
    str x9, [x20, #INFO_SIZE]
    ldp x0, x1, [x19, #STAT_MTIME]
    bl _rt__nanos
    str x0, [x20, #INFO_MODIFIED]
    ldp x0, x1, [x19, #STAT_ATIME]
    bl _rt__nanos
    str x0, [x20, #INFO_ACCESSED]
    ldp x0, x1, [x19, #STAT_CTIME]
    bl _rt__nanos
    str x0, [x20, #INFO_CHANGED]
    ldp x0, x1, [x19, #STAT_BIRTH]
    bl _rt__nanos
    str x0, [x20, #INFO_CREATED]
    ldr x9, [x19, #STAT_INO]
    str x9, [x20, #INFO_ID]
    STAT_DEVICE 10, x19
    str x10, [x20, #INFO_DEVICE]
    STAT_LINKS 9, x19
    str x9, [x20, #INFO_LINKS]
    ldp w9, w10, [x19, #STAT_UID]
    stp x9, x10, [x20, #INFO_USER]
    ldr x9, [x19, #STAT_BLOCKS]
    lsl x9, x9, #9
    str x9, [x20, #INFO_ALLOCATED]
    mov x0, #0
    LEAVE_6
    ret

// ---- descriptors ------------------------------------------------------------------------------

// rt_fd_read(fd, to, n) -> bytes read, 0 = the end
FUNC rt_fd_read
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #CHUNK
    cmp x2, x9
    csel x21, x2, x9, lo
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _read
    CHECKED_LONG 1b
    LEAVE_6
    ret

// rt_fd_write(fd, from, n) -> n: everything is written, or minus an error
FUNC rt_fd_write
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, #0
1:  subs x2, x21, x22
    b.eq 2f
    mov x9, #CHUNK
    cmp x2, x9
    csel x2, x2, x9, lo
    mov x0, x19
    add x1, x20, x22
    bl _write
    CHECKED_LONG 1b
    cmp x0, #0
    b.le 3f
    add x22, x22, x0
    b 1b
2:  mov x0, x22
    LEAVE_6
    ret
3:  mov x9, #-EIO                       // nothing was written and no reason given: it would go on for ever
    csel x0, x9, x0, eq
    LEAVE_6
    ret

// rt_fd_read_at(fd, to, n, offset) -> bytes read, 0 = the end
FUNC rt_fd_read_at
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x22, x3
    mov x9, #CHUNK
    cmp x2, x9
    csel x21, x2, x9, lo
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    bl _pread
    CHECKED_LONG 1b
    LEAVE_6
    ret

// rt_fd_write_at(fd, from, n, offset) -> n: everything is written, or minus an error
FUNC rt_fd_write_at
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, #0
    mov x23, x3
1:  subs x2, x21, x22
    b.eq 2f
    mov x9, #CHUNK
    cmp x2, x9
    csel x2, x2, x9, lo
    mov x0, x19
    add x1, x20, x22
    adds x3, x23, x22
    b.vs 4f
    bl _pwrite
    CHECKED_LONG 1b
    cmp x0, #0
    b.le 3f
    add x22, x22, x0
    b 1b
2:  mov x0, x22
    LEAVE_6
    ret
3:  mov x9, #-EIO
    csel x0, x9, x0, eq
    LEAVE_6
    ret
4:  mov x0, #-EINVAL
    LEAVE_6
    ret

// rt_fd_close(fd) -> 0. The descriptor is gone even when the system reports an interruption
FUNC rt_fd_close
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _rt_channel_is
    cbz x0, 1f
    // The server holds a connection too: only this tells the other side that it has ended. A file refuses it
    ldr x0, [sp, #16]
    mov w1, #2
    bl _shutdown
1:  ldr x0, [sp, #16]
#ifdef __ELF__
    bl _rt__queue_closing
    ldr x0, [sp, #16]
#endif
    bl _close
    CHECKED_ONCE
    cmn x0, #EINTR
    csel x0, x0, xzr, ne
    ldp x29, x30, [sp], #32
    ret

// rt_fd_seek(fd, offset, from) -> place from the start; from: 0 the start, 1 the present place, 2 the end
FUNC rt_fd_seek
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp x2, #2
    b.hi 2f
    bl _lseek
    cmn x0, #1
    b.ne 1f
    bl _rt__errno
1:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 1b

// rt_fd_cut(fd, size) -> 0: the file has this size now
FUNC rt_fd_cut
    ENTER_6
    mov x19, x0
    mov x20, x1
1:  mov x0, x19
    mov x1, x20
    bl _ftruncate
    CHECKED 1b
    LEAVE_6
    ret

// x0 = descriptor, w1 = command, x2 = its argument -> as rt_fd_*. fcntl has a variable number of arguments
INNER rt__fcntl
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    str x2, [sp, #32]
1:  ldp x0, x1, [x29, #16]
    ldr x2, [x29, #32]
    str x2, [sp, #-16]!                 // macOS looks for it on the stack, Linux in x2
    bl _fcntl
    mov sp, x29
    CHECKED 1b
    ldp x29, x30, [sp], #48
    ret

// rt_fd_info(fd, info) -> 0, the record INFO_* is filled
FUNC rt_fd_info
    FRAME STAT_BYTES
    mov x20, x1
    mov x1, sp
    bl _rt__stat_fd
    cbnz x0, 2f
    mov x0, sp
    mov x1, x20
    bl _rt__info_fill
2:  FRAME_END
    ret

// rt_fd_mode(fd, mode) -> 0: permission bits of the file
FUNC rt_fd_mode
    ENTER_6
    mov x19, x0
    and x20, x1, #0xfff
1:  mov x0, x19
    mov x1, x20
    bl _fchmod
    CHECKED 1b
    LEAVE_6
    ret

// rt_fd_path(fd, out, capacity) -> bytes of the path under which the file is known now
FUNC rt_fd_path
    FRAME PATH_AREA
    mov x19, x1
    mov x20, x2
    mov x1, sp
    bl _rt__fd_name
    tbnz x0, #63, 1f
    mov x0, sp
    mov x1, x19
    mov x2, x20
    bl _rt__text_give
1:  FRAME_END
    ret

// x0 = text that ends with a zero, x1 = out, x2 = capacity -> bytes, or minus ERANGE when it does not fit
INNER rt__text_give
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl _strlen
    cmp x0, x21
    b.hi 1f
    mov x22, x0
    mov x2, x0
    mov x0, x20
    mov x1, x19
    bl _memcpy
    mov x0, x22
    LEAVE_6
    ret
1:  mov x0, #-ERANGE
    LEAVE_6
    ret

// rt_fd_is_term(fd) -> 1 a person may sit at the other end
FUNC rt_fd_is_term
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _isatty
    cmp w0, #1
    cset x0, eq
    ldp x29, x30, [sp], #16
    ret

// x0 = a new descriptor or minus an error -> the same, but never 0, 1 or 2: a program that was started
// without them must not take a file for its standard output
INNER rt__fd_high
    cmp x0, #2
    b.gt 1f
    tbnz x0, #63, 1f
    ENTER_6
    mov x19, x0
    mov w1, #F_DUPFD_CLOEXEC
    mov x2, #3
    bl _rt__fcntl
    mov x20, x0
    mov x0, x19
    bl _close
    mov x0, x20
    LEAVE_6
1:  ret

// rt_pipe(out) -> 0: two words of 64 bits, the end to read from and the end to write to. Writing when nobody
// reads any more is an error, no signal
FUNC rt_pipe
    FRAME 16
    mov x19, x0
    mov x0, sp
    bl _pipe
    CHECKED_ONCE
    cbnz x0, 9f
    ldp w20, w21, [sp]
    mov w0, w20
    bl Lprivate
    mov x20, x0
    mov w0, w21
    bl Lprivate
    mov x21, x0
    tbnz x20, #63, 7f
    tbnz x21, #63, 8f
    mov x0, x21
    bl _rt__quiet_pipe
    stp x20, x21, [x19]
    mov x0, #0
9:  FRAME_END
    ret
7:  mov x22, x20
    mov x0, x21
    b 6f
8:  mov x22, x21
    mov x0, x20
6:  tbnz x0, #63, 5f
    bl _close
5:  mov x0, x22
    b 9b

// w0 = descriptor -> x0 = the same or a higher one, closed when another program starts
LOCAL Lprivate
    ENTER_6
    sxtw x0, w0
    bl _rt__fd_high
    tbnz x0, #63, 1f
    mov x19, x0
    mov w1, #F_SETFD
    mov x2, #FD_CLOEXEC
    bl _rt__fcntl
    mov x0, x19
1:  LEAVE_6
    ret

// x0 = a new descriptor or minus an error, w1 = OPEN_* it was opened with -> the same number or a higher one when
// it is a file or a directory, otherwise it is closed: ERR_KIND. To write to a file it must have one name only,
// because the others may stand where this program has no business: ERR_NAMES. OPEN_ANY_KIND allows everything
INNER rt__only_files
    tbnz x0, #63, 9f
    FRAME STAT_BYTES
    mov w20, w1
    bl _rt__fd_high
    mov x19, x0
    tbnz x19, #63, 8f
    tbnz w20, #9, 8f
    mov x0, x19
    mov x1, sp
    bl _rt__stat_fd
    cbnz x0, 7f
    ldrh w0, [sp, #STAT_MODE]
    bl _rt__file_kind
    cmp w0, #FILE_DIRECTORY
    b.eq 8f
    cmp w0, #FILE_PLAIN
    mov x0, #-ERR_KIND
    b.ne 7f
    tbz w20, #1, 8f
    STAT_LINKS 9, sp
    mov x0, #-ERR_NAMES
    cmp w9, #1
    b.ls 8f                             // 0: it was removed meanwhile, nobody can see it any more
7:  mov x20, x0
    mov x0, x19
    bl _close
    mov x19, x20
8:  mov x0, x19
    FRAME_END
9:  ret

// rt_fd_limit(n) -> how many descriptors this process may have now: n, when it had fewer and the system allows it
FUNC rt_fd_limit
    FRAME 16
    mov x19, x0
    mov w0, #RLIMIT_NOFILE
    mov x1, sp
    bl _getrlimit
    CHECKED_ONCE
    cbnz x0, 3f
    ldp x20, x21, [sp]                  // now, at most
    cmp x19, x21
    csel x19, x19, x21, lo              // both are unsigned; "no limit" is the largest number
1:  cmp x19, x20
    b.ls 2f
    str x19, [sp]
    mov w0, #RLIMIT_NOFILE
    mov x1, sp
    bl _setrlimit
    cmp w0, #0
    csel x20, x19, x20, eq
    b.eq 2f
    mov x9, #FD_LIMIT_SURE              // the system refuses numbers that it calls possible
    cmp x19, x9
    mov x19, x9
    b.hi 1b
2:  mov x0, x20
3:  FRAME_END
    ret

// ---- streams ------------------------------------------------------------------------------------
// A descriptor with a buffer in front of it, for many small pieces. The record comes from malloc, so that closing it
// can write the rest when the task has failed already. The first error stays: everything after it is dropped

#define STREAM_FD 0
#define STREAM_USED 8                   // bytes that wait in the buffer
#define STREAM_ROOM 16
#define STREAM_ERROR 24                 // 0 or minus an error
#define STREAM_TOLD 32                  // 1: somebody has asked for the error
#define STREAM_BUFFER 48

// rt_stream_new(fd, room) -> stream. It has a descriptor of its own for the same open file; the caller keeps his
FUNC rt_stream_new
    ENTER_6
    mov x20, x1
    mov x9, #CHUNK
    cmp x1, x9
    b.hi 2f
    mov w1, #F_DUPFD_CLOEXEC
    mov x2, #3
    bl _rt__fcntl
    tbnz x0, #63, 3f
    mov x19, x0
    add x0, x20, #STREAM_BUFFER
    bl _malloc
    cbz x0, 1f
    stp x19, xzr, [x0, #STREAM_FD]
    stp x20, xzr, [x0, #STREAM_ROOM]
    str xzr, [x0, #STREAM_TOLD]
3:  LEAVE_6
    ret
1:  mov x0, x19
    bl _rt_fd_close
    mov x0, #-ENOMEM
    b 3b
2:  mov x0, #-EINVAL
    b 3b

// rt_stream_fd(stream) -> its descriptor, to read, to seek and to ask; the stream still owns it
FUNC rt_stream_fd
    tbnz x0, #63, Lstream_closed
    ldr x0, [x0, #STREAM_FD]
    ret

// rt_stream_put(stream, from, n) -> 0, or the first error of this stream
FUNC rt_stream_put
    tbnz x0, #63, Lstream_closed
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldp x9, x10, [x19, #STREAM_ROOM]
    cbnz x10, 8f
    ldr x11, [x19, #STREAM_USED]
    sub x9, x9, x11                     // free
    cmp x21, x9
    b.ls 1f
    bl _rt__stream_write
    cbnz x0, 9f
    mov x11, #0
    ldr x9, [x19, #STREAM_ROOM]
    cmp x21, x9
    b.lo 1f
    ldr x0, [x19, #STREAM_FD]           // a large piece goes past the buffer
    mov x1, x20
    mov x2, x21
    bl _rt_fd_write
    cmp x0, #0
    csel x10, x0, xzr, lt
    str x10, [x19, #STREAM_ERROR]
    b 8f
1:  add x0, x19, #STREAM_BUFFER
    add x0, x0, x11
    add x11, x11, x21
    str x11, [x19, #STREAM_USED]
    mov x1, x20
    mov x2, x21
    bl _memcpy
    mov x10, #0
8:  mov x0, x10
9:  LEAVE_6
    ret

// rt_stream_flush(stream, told) -> 0: what waits in the buffer has gone to the system, or the first error.
// told = 1: the caller tells it to somebody, so closing does not end the task because of it
FUNC rt_stream_flush
    tbnz x0, #63, Lstream_quiet          // closed already: nothing waits
    ENTER_6
    mov x19, x0
    mov x20, x1
    bl _rt__stream_write
    ldr x9, [x19, #STREAM_TOLD]
    orr x9, x9, x20
    str x9, [x19, #STREAM_TOLD]
    LEAVE_6
    ret

Lstream_closed:                         // the handle of a resource that was closed is -1
    mov x0, #-EBADF
    ret
Lstream_quiet:
    mov x0, #0
    ret

// The same for ourselves
INNER rt__stream_write
    ENTER_6
    mov x19, x0
    ldp x0, x2, [x19, #STREAM_FD]
    cbz x2, 1f
    str xzr, [x19, #STREAM_USED]
    add x1, x19, #STREAM_BUFFER
    bl _rt_fd_write
    tbz x0, #63, 1f
    str x0, [x19, #STREAM_ERROR]
    str xzr, [x19, #STREAM_TOLD]
1:  ldr x0, [x19, #STREAM_ERROR]
    LEAVE_6
    ret

// rt_stream_close(stream) -> 0 or the first error: everything is written, the descriptor and the stream are gone.
// This also runs when the owner of a stream goes away: an error nobody has asked for ends the task then
#define LOST_AREA (PATH_AREA + 512)
FUNC rt_stream_close
    FRAME LOST_AREA
    mov x19, x0
    mov x21, #0                         // bytes of the message
    bl _rt__stream_write
    mov x20, x0
    cbz x0, 1f
    ldr x9, [x19, #STREAM_TOLD]
    cbnz x9, 1f
    ADDRESS x0, Lstream_words
    mov x1, sp
    mov x2, #LOST_AREA
    bl _rt__text_give
    mov x21, x0
    neg x0, x20
    add x1, sp, x21
    mov x2, #256
    bl _rt_error_text
    cmp x0, #0
    csel x0, x0, xzr, gt
    add x21, x21, x0
    ADDRESS x0, Lstream_help
    add x1, sp, x21
    mov x2, #100
    bl _rt__text_give
    add x21, x21, x0
    ldr x0, [x19, #STREAM_FD]
    add x1, sp, x21                     // last, because a long path is cut
    mov x2, #PATH_AREA
    bl _rt_fd_path
    cmp x0, #0
    csel x0, x0, xzr, gt
    add x21, x21, x0
1:  ldr x0, [x19, #STREAM_FD]
    bl _rt_fd_close
    cmp x20, #0
    csel x20, x20, x0, ne
    mov x0, x19
    bl _free
    mov x0, sp
    mov x1, x21
    cbz x21, 2f
    bl _rt_panic                        // does not return
2:  mov x0, x20
    FRAME_END
    ret

// ---- names in an open directory ----------------------------------------------------------------
// A name is one part of a path, so none of these can leave the directory, whatever others do to it meanwhile.
// Opening does not wait for the other side of a pipe

// rt_name_open(directory, name, n, how, mode) -> descriptor. A link is never followed: ELOOP
FUNC rt_name_open
    FRAME NAME_AREA
    mov x19, x0
    mov x20, x3
    mov x21, x4
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 1f
    orr w0, w20, #(OPEN_LAST_LINK | OPEN_NO_WAIT)
    bl _rt__open_flags
    tbnz x0, #63, 1f
    mov x2, x0
    mov x0, x19
    mov x1, sp
    mov x3, x21
    bl _rt__openat
    mov w1, w20
    bl _rt__only_files
1:  FRAME_END
    ret

// rt_name_make(directory, name, n, mode) -> 0: a new directory
FUNC rt_name_make
    FRAME NAME_AREA
    mov x19, x0
    and w20, w3, #0xfff
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 2f
1:  mov x0, x19
    mov x1, sp
    mov w2, w20
    bl _mkdirat
    CHECKED 1b
2:  FRAME_END
    ret

// rt_name_rename(directory, name, n, to directory, to name, n, how) -> 0. how 0: what had the new name is
// replaced in one step, 1: the new name must be free
FUNC rt_name_rename
    FRAME (2 * NAME_AREA)
    mov x19, x0
    mov x20, x3
    mov x21, x4
    mov x22, x5
    mov x23, x6
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 2f
    add x0, sp, #NAME_AREA
    mov x1, x21
    mov x2, x22
    bl _rt__name_fill
    cbnz x0, 2f
    mov x0, x19
    mov x1, sp
    mov x2, x20
    add x3, sp, #NAME_AREA
    cmp x23, #0
    cset w4, ne
    bl _rt__rename
2:  FRAME_END
    ret

// x0 = descriptor -> x0 = 0: it is a file; otherwise minus an error. A directory would be cloned with all below it
INNER rt__file_test
    FRAME STAT_BYTES
    mov x1, sp
    bl _rt__stat_fd
    cbnz x0, 2f
    ldrh w0, [sp, #STAT_MODE]
    bl _rt__file_kind
    cmp w0, #FILE_PLAIN
    mov x0, #-ERR_KIND
    csel x0, xzr, x0, eq
2:  FRAME_END
    ret

// rt_name_clone(fd, directory, name, n) -> 0: a new file that shares its content with an open one until one of
// them changes. EXDEV or ENOTSUP where the volume cannot do it
FUNC rt_name_clone
    FRAME NAME_AREA
    mov x19, x0
    mov x20, x1
    mov x1, x2
    mov x2, x3
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 2f
    mov x0, x19
    bl _rt__file_test
    cbnz x0, 2f
    mov x0, x19
    mov x1, x20
    mov x2, sp
    bl _rt__clone
2:  FRAME_END
    ret

// rt_name_info(directory, name, n, info) -> 0. Of a link itself, not of what it leads to
FUNC rt_name_info
    FRAME (STAT_BYTES + NAME_AREA)
    mov x19, x0
    mov x20, x3
    add x0, sp, #STAT_BYTES
    bl _rt__name_fill
    cbnz x0, 2f
    mov x0, x19
    add x1, sp, #STAT_BYTES
    mov x2, sp
    mov w3, #AT_SYMLINK_NOFOLLOW
    bl _rt__stat_at
    cbnz x0, 2f
    mov x0, sp
    mov x1, x20
    bl _rt__info_fill
2:  FRAME_END
    ret

// rt_name_remove(directory, name, n, kind) -> 0. kind 0: a file or a link, 1: an empty directory
FUNC rt_name_remove
    FRAME NAME_AREA
    mov x19, x0
    cmp x3, #0
    mov w9, #AT_REMOVEDIR
    csel w20, wzr, w9, eq
    mov x0, sp
    bl _rt__name_fill
    cbnz x0, 2f
1:  mov x0, x19
    mov x1, sp
    mov w2, w20
    bl _unlinkat
    CHECKED 1b
2:  FRAME_END
    ret

// ---- files as memory ---------------------------------------------------------------------------------

// rt_file_map(fd, offset, n, how) -> address. how 0: to read, 1: to change privately, 2: changes go to the file
FUNC rt_file_map
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp x3, #2
    b.hi 2f
    mov x5, x1
    mov x1, x2
    mov x4, x0
    mov x0, #0
    cmp x3, #0
    mov w2, #3                          // to read and write
    csinc w2, w2, wzr, ne
    cmp x3, #1
    mov w9, #(MAP_FILE_SHARED | MAP_RESILIENT_MEDIA)
    mov w10, #(MAP_FILE_PRIVATE | MAP_RESILIENT_MEDIA)
    csel w3, w10, w9, eq
    bl _mmap
    cmn x0, #1
    b.ne 1f
    bl _rt__errno
1:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 1b

// rt_file_map_into(region, fd, n, out) -> 0: *out is the address of the file in memory, to read. It stays until the region ends
FUNC rt_file_map_into
    ENTER_6
    mov x19, x0
    mov x24, x3
    mov x20, x1
    mov x21, x2
    mov x0, #16
    bl _malloc
    cbz x0, 3f
    mov x22, x0
    mov x0, x20
    mov x1, #0
    mov x2, x21
    mov x3, #0
    bl _rt_file_map
    cmn x0, #4095
    b.hs 2f                             // minus an error
    stp x0, x21, [x22]
    mov x23, x0
    mov x0, x19
    ADDRESS x1, Lmap_end
    mov x2, x22
    bl _rt_region_close
    str x23, [x24]
    mov x0, #0
1:  LEAVE_6
    ret
2:  mov x23, x0
    mov x0, x22
    bl _free
    mov x0, x23
    b 1b
3:  mov x0, #-ENOMEM
    b 1b

// Closes such a mapping: x0 = record (address, bytes)
LOCAL Lmap_end
    ENTER_6
    mov x19, x0
    ldp x0, x1, [x19]
    bl _munmap
    mov x0, x19
    bl _free
    LEAVE_6
    ret

// rt_file_unmap(address, n) -> 0
FUNC rt_file_unmap
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _munmap
    CHECKED_ONCE
    ldp x29, x30, [sp], #16
    ret

// rt_file_advise(address, n, how) -> 0. how 1: used from front to back, 2: here and there, 3: soon, 4: not soon
FUNC rt_file_advise
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub x9, x2, #1
    cmp x9, #3
    b.hi 2f
    ADDRESS x10, Ladvice
    ldrb w2, [x10, x9]
    bl _madvise
    CHECKED_ONCE
1:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 1b

CONSTANTS
Ladvice:
    .byte 2, 1, 3, ADVICE_LATER

// ---- secrets --------------------------------------------------------------------------------------------
// Memory for a key or a password: its bytes are at the address that a caller gets, their number is in front of it.
// It lies outside of all regions, so that nothing copies it when a container grows, and it is overwritten at its end

#define SECRET_HEAD 16

// rt_secret_new(from, n) -> address of a copy, or of n zeros when from is 0
FUNC rt_secret_new
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #CHUNK
    cmp x1, x9
    b.hi 2f
    add x0, x1, #SECRET_HEAD
    mov x1, #1
    bl _calloc
    cbz x0, 3f
    str x20, [x0], #SECRET_HEAD
    cbz x19, 1f
    mov x21, x0
    mov x1, x19
    mov x2, x20
    bl _memcpy
    mov x0, x21
1:  LEAVE_6
    ret
2:  mov x0, #-EINVAL
    b 1b
3:  mov x0, #-ENOMEM
    b 1b

// rt_secret_close(address) -> 0. The writes are for nobody who reads them, so memset_s, which no optimiser leaves out
FUNC rt_secret_close
    ENTER_6
    sub x19, x0, #SECRET_HEAD
    ldr x1, [x19]
    add x3, x1, #SECRET_HEAD
    mov x1, x3
    mov x0, x19
    mov w2, #0
    bl _memset_s
    mov x0, x19
    bl _free
    mov x0, #0
    LEAVE_6
    ret

// rt_wipe(at, n): zeros over memory that stays in use, for keys in the frame of a function that is about to return
FUNC rt_wipe
    cmp x1, #0
    b.gt 1f
    ret
1:  mov x3, x1
    mov w2, #0
    b _memset_s

// ---- the terminal ----------------------------------------------------------------------------------------

// rt_term_size(fd) -> columns * 65536 + lines
FUNC rt_term_size
    sub sp, sp, #48
    stp x29, x30, [sp, #32]
    add x29, sp, #32
    str xzr, [sp, #16]
    add x9, sp, #16
    str x9, [sp]                        // ioctl has a variable number of arguments: macOS wants them on the
    mov x2, x9                          // stack, Linux in registers
    NUMBER x1, TIOCGWINSZ
    bl _ioctl
    CHECKED_ONCE
    cbnz x0, 1f
    ldrh w9, [sp, #16]
    ldrh w10, [sp, #18]
    orr x0, x9, x10, lsl #16
    cbz x9, 2f
    cbz x10, 2f
1:  ldp x29, x30, [sp, #32]
    add sp, sp, #48
    ret
2:  mov x0, #-ENOTTY                    // a terminal that does not know its size
    b 1b

// rt_term_raw(fd) -> handle: keys arrive one by one and are not shown. rt_term_restore(handle) ends that
FUNC rt_term_raw
    FRAME (TERMIOS_BYTES + 8)
    mov x19, x0
    mov x0, #RAW_BYTES
    bl _malloc
    cbz x0, 8f
    mov x20, x0
    str x19, [x20, #RAW_FD]
    mov x0, x19
    add x1, x20, #RAW_STATE
    bl _tcgetattr
    CHECKED_ONCE
    cbnz x0, 7f
    mov x0, sp
    add x1, x20, #RAW_STATE
    mov x2, #TERMIOS_BYTES
    bl _memcpy
    mov x0, sp
    bl _cfmakeraw
1:  mov x0, x19
    mov w1, #TCSAFLUSH
    mov x2, sp
    bl _tcsetattr
    CHECKED 1b
    cbnz x0, 7f
    mov x0, x20
9:  FRAME_END
    ret
7:  mov x19, x0
    mov x0, x20
    bl _free
    mov x0, x19
    b 9b
8:  mov x0, #-ENOMEM
    b 9b

// rt_term_restore(handle) -> 0. The handle is gone
FUNC rt_term_restore
    ENTER_6
    mov x19, x0
1:  ldr x0, [x19, #RAW_FD]
    mov w1, #TCSAFLUSH
    add x2, x19, #RAW_STATE
    bl _tcsetattr
    CHECKED 1b
    mov x20, x0
    mov x0, x19
    bl _free
    mov x0, x20
    LEAVE_6
    ret

// ---- facts ----------------------------------------------------------------------------------------------------

// rt_clock_cpu(which) -> nanoseconds of computing. which 0: of the process, 1: of this thread
FUNC rt_clock_cpu
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp x0, #0
    mov w9, #CLOCK_THREAD_CPU
    mov w10, #CLOCK_PROCESS_CPU
    csel w0, w10, w9, eq
    bl _clock_gettime_nsec_np
    ldp x29, x30, [sp], #16
    ret

// rt_error_text(code, out, capacity) -> bytes: what the system says about one of its errors
FUNC rt_error_text
    FRAME NAME_AREA
    mov x19, x1
    mov x20, x2
    strb wzr, [sp]
    mov x1, sp
    mov x2, #NAME_AREA
    bl _rt__error_words
    mov x0, sp
    mov x1, x19
    mov x2, x20
    bl _rt__text_give
    FRAME_END
    ret

// ---- time zones -----------------------------------------------------------------------------------------------
// The rules of the zones are facts of the machine like its clock, so they need the grant for time, not one for files

// rt_zone_read(name, n, out, capacity) -> bytes of the rules (TZif) of a zone such as Europe/Berlin
FUNC rt_zone_read
    FRAME (ZONE_PLACE_BYTES + 12 + NAME_AREA)
    mov x19, x2
    mov x20, x3
    ADDRESS x9, Lzone_place
    ldp x10, x11, [x9]
    ldr w12, [x9, #16]
    stp x10, x11, [sp]
    str w12, [sp, #16]
    // Letters, digits, _ + - and single slashes between: such a name cannot lead out of the directory
    sub x9, x1, #1
    cmp x9, #(NAME_AREA - 2)
    b.hi 8f
    add x9, sp, #ZONE_PLACE_BYTES
    mov w12, #'/'
1:  ldrb w10, [x0], #1
    orr w11, w10, #0x20
    sub w11, w11, #'a'
    cmp w11, #26
    b.lo 2f
    sub w11, w10, #'0'
    cmp w11, #10
    b.lo 2f
    cmp w10, #'_'
    b.eq 2f
    cmp w10, #'+'
    b.eq 2f
    cmp w10, #'-'
    b.eq 2f
    cmp w10, #'/'
    b.ne 8f
    cmp w12, #'/'
    b.eq 8f
2:  strb w10, [x9], #1
    mov w12, w10
    subs x1, x1, #1
    b.ne 1b
    cmp w12, #'/'
    b.eq 8f
    strb wzr, [x9]
    mov x0, #AT_FDCWD
    mov x1, sp
    NUMBER w2, O_CLOEXEC | O_NONBLOCK
    mov x3, #0
    bl _rt__openat
    tbnz x0, #63, 9f
    mov x21, x0
    mov x22, #0
3:  mov x0, x21
    add x1, x19, x22
    sub x2, x20, x22
    cbz x2, 5f
    bl _rt_fd_read
    cmp x0, #0
    b.le 4f
    add x22, x22, x0
    b 3b
4:  csel x22, x22, x0, eq               // the end, or an error
    b 6f
5:  mov x22, #-ERANGE                   // no zone is that large
6:  mov x0, x21
    bl _close
    mov x0, x22
9:  FRAME_END
    ret
8:  mov x0, #-EINVAL
    b 9b

// rt_zone_local(out, capacity) -> bytes of the name of the zone of this machine, or of the variable TZ, which
// may also be a rule such as CET-1CEST,M3.5.0,M10.5.0/3
FUNC rt_zone_local
    FRAME PATH_AREA
    mov x19, x0
    mov x20, x1
    ADDRESS x0, Lzone_variable
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cmp w9, #':'
    cinc x0, x0, eq
    b 2f
1:  ADDRESS x0, Lzone_link
    mov x1, sp
    mov x2, #(PATH_AREA - 1)
    bl _readlink
    cmp x0, #0
    b.le 3f
    mov x9, sp
    strb wzr, [x9, x0]
    mov x0, sp
2:  mov x21, x0
    ADDRESS x1, Lzone_mark
    bl _strstr                          // the name behind the place where the zones are
    add x9, x0, #ZONE_MARK_BYTES
    cmp x0, #0
    csel x0, x21, x9, eq
    ldrb w9, [x0]
    cbnz w9, 4f
3:  ADDRESS x0, Lzone_none
4:  mov x1, x19
    mov x2, x20
    bl _rt__text_give
    FRAME_END
    ret
