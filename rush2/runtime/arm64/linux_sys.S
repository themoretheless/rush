// Files, queues of events and programs as Linux has them, below sys.S, sysnet.S, sysproc.S and door.S. macos_sys.S has
// the same routines for macOS. Rules and numbers: sys.inc
//
// Most of it calls the kernel directly: a call changes x0 only and gives minus the number of an error, as Linux counts them.
// rt__error_own makes the number of macOS from it, on the way out.
#include "sys.inc"

#ifdef __ELF__

#define SYS_EVENTFD2 19
#define SYS_EPOLL_CREATE1 20
#define SYS_EPOLL_CTL 21
#define SYS_EPOLL_PWAIT 22
#define SYS_DUP3 24
#define SYS_FCNTL 25
#define SYS_IOCTL 29
#define SYS_UNLINKAT 35
#define SYS_LINKAT 37
#define SYS_FCHDIR 50
#define SYS_FCHMOD 52
#define SYS_OPENAT 56
#define SYS_CLOSE 57
#define SYS_GETDENTS64 61
#define SYS_READ 63
#define SYS_WRITE 64
#define SYS_READLINKAT 78
#define SYS_FSYNC 82
#define SYS_FDATASYNC 83
#define SYS_EXIT_GROUP 94
#define SYS_RT_SIGACTION 134
#define SYS_RT_SIGPROCMASK 135
#define SYS_SETPGID 154
#define SYS_CLONE 220
#define SYS_EXECVE 221
#define SYS_WAIT4 260
#define SYS_PRLIMIT64 261
#define SYS_RENAMEAT2 276
#define SYS_STATX 291
#define SYS_PIDFD_OPEN 434
#define SYS_CLOSE_RANGE 436
#define SYS_OPENAT2 437

// Numbers of errors before rt__error_own
#define LINUX_EPERM 1
#define LINUX_ENOENT 2
#define LINUX_EINTR 4
#define LINUX_EBADF 9
#define LINUX_EAGAIN 11
#define LINUX_EEXIST 17
#define LINUX_EXDEV 18
#define LINUX_EINVAL 22
#define LINUX_ENOSYS 38
#define LINUX_ELOOP 40
#define ENOTCAPABLE 107

#define O_PATH 0x200000
#define O_PATH_BIT 21
#define O_TMPFILE 0x404000
#define O_PATH_TAKES (O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
#define BENEATH_BIT 30                  // O_RESOLVE_BENEATH
#define RESOLVE_NO_MAGIC 2
#define RESOLVE_NO_LINKS 4
#define RESOLVE_BENEATH 8
#define BENEATH_TRIES 1000
#define LINKS_MOST 40

#define AT_EMPTY_PATH 0x1000
#define STATX_ALL 0xfff
#define STATX_BTIME_BIT 11
#define FICLONE 0x40049409
#define FIONREAD 0x541B
#define FTW_WALK 9                      // FTW_PHYS | FTW_DEPTH: links are not followed, what is inside comes first
#define SIG_IGN 1
#define SIGPIPE 13

#define EPOLL_ADD 1
#define EPOLL_DEL 2
#define EPOLL_MOD 3
#define EPOLL_IN 0x1
#define EPOLL_GONE 0x2018               // ERR HUP RDHUP
#define EPOLL_READS 0x2001              // IN RDHUP
#define EPOLL_WRITES 0x4
#define EPOLL_ONESHOT 0x40000000
#define EPOLL_EDGE 0x80000000
#define EVENTFD_FLAGS 0x80800           // EFD_CLOEXEC | EFD_NONBLOCK
#define SA_RESTART 0x10000000

.macro SYSTEM number
    mov x8, #\number
    svc #0
.endm

TEXTS
Lfd_place:
    .asciz "/proc/self/fd/"
#define FD_PLACE_BYTES 14
Lnothing:
    .asciz "/dev/null"
Lempty:
    .asciz ""
Lhere:
    .asciz "."
Lup:
    .asciz ".."
Lroot:
    .asciz "/"
Ltemp_variable:
    .asciz "TMPDIR"
Ltemp_usual:
    .asciz "/tmp"
Lfact_memory:
    .asciz "hw.memsize"
Lfact_cores:
    .asciz "hw.logicalcpu"

ZEROS Lno_openat2, 4, 2                 // 1: this kernel does not have it, or a filter around the program refuses it

INNER rt__environ
    adrp x0, :got:environ
    ldr x0, [x0, :got_lo12:environ]
    ret

// ---- files -----------------------------------------------------------------------------------------

// x0 = directory, x1 = path with a zero, w2 = flags of the system, x3 = permission bits of a new file
// -> x0 = descriptor or minus an error
INNER rt__openat
    lsr w9, w2, #BENEATH_BIT
    cbnz w9, Lopen_bound
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    and x3, x3, #0xfff
    mov x4, x0
1:  mov x0, x4
    SYSTEM SYS_OPENAT
    cmn x0, #LINUX_EINTR
    b.eq 1b
    bl _rt__error_own
    ldp x29, x30, [sp], #16
    ret

// The same with O_RESOLVE_BENEATH or O_NOFOLLOW_ANY
LOCAL Lopen_bound
    FRAME 32
    mov x19, x0
    mov x20, x1
    mov w21, w2
    ubfx w22, w2, #BENEATH_BIT, #1
    ADDRESS x9, Lno_openat2
    ldr w9, [x9]
    cbnz w9, 5f
    and w9, w21, #0x3fffffff
    NUMBER w10, O_PATH_TAKES
    and w10, w9, w10                    // this call refuses what makes no sense together
    tst w9, #O_PATH
    csel w9, w10, w9, ne
    mov x10, #RESOLVE_NO_LINKS
    mov x11, #(RESOLVE_BENEATH | RESOLVE_NO_MAGIC)
    cmp w22, #0
    csel x10, x11, x10, ne
    stp x9, xzr, [sp]                   // struct open_how
    str x10, [sp, #16]
    mov w23, #BENEATH_TRIES
1:  mov x0, x19
    mov x1, x20
    mov x2, sp
    mov x3, #24
    SYSTEM SYS_OPENAT2
    tbz x0, #63, 9f
    cmn x0, #LINUX_EINTR
    b.eq 1b
    cmn x0, #LINUX_EAGAIN               // something was renamed while it walked, so it does not know whether .. leads out
    b.ne 2f
    subs w23, w23, #1
    b.ne 1b
    b 3f
2:  cmn x0, #LINUX_EXDEV
    b.ne 4f
3:  mov x0, #-ENOTCAPABLE
    b 9f
4:  cmn x0, #LINUX_ENOSYS
    b.eq 6f
    cmn x0, #LINUX_EPERM                // filters of older containers say this
    b.eq 5f
    bl _rt__error_own
    b 9f
6:  mov w9, #1
    ADDRESS x10, Lno_openat2
    str w9, [x10]
5:  mov x0, x19
    mov x1, x20
    and w2, w21, #0x3fffffff
    mov w3, w22
    bl _rt__walk
9:  FRAME_END
    ret

// The way through a path for kernels before 5.6: one part after the other, and no call follows a link. x0 = directory,
// x1 = path, w2 = flags, w3 = 1: neither .. nor a link leads out of the directory; 0: from the root, a link is an error
// -> x0 = descriptor or minus an error
#define WALK_REST 0                     // frame: what is still to go
#define WALK_DONE PATH_AREA             // names of the directories between the first one and where we are, each with a slash
#define WALK_LINK (2 * PATH_AREA)
#define WALK_STAT (3 * PATH_AREA)
#define WALK_AREA (WALK_STAT + STAT_BYTES)
#define WALK_STEP (O_PATH | O_NOFOLLOW | O_CLOEXEC)
INNER rt__walk
    PROBE
    FRAME_10 WALK_AREA
    mov x19, x0                         // the first directory
    mov x22, x0
    mov w20, w2
    mov w21, w3
    mov x24, #0                         // bytes of WALK_DONE
    mov w25, #LINKS_MOST
    mov x9, #0
1:  ldrb w10, [x1, x9]
    strb w10, [sp, x9]
    add x9, x9, #1
    cmp x9, #PATH_AREA
    b.hi 95f
    cbnz w10, 1b
    mov x23, sp                         // where we are in the rest
    ldrb w9, [sp]
    cbnz w21, 2f
    mov x0, #AT_FDCWD
    ADDRESS x1, Lroot
    NUMBER w2, (O_PATH | O_DIRECTORY | O_CLOEXEC)
    SYSTEM SYS_OPENAT
    tbnz x0, #63, 98f
    mov x19, x0
    b 3f
2:  cmp w9, #'/'
    b.eq 96f
3:  mov x22, x19                        // the directory we are in

4:  // The next part: x26 to x27, w28 = 1: nothing comes behind it
    ldrb w9, [x23]
    cmp w9, #'/'
    b.ne 1f
    add x23, x23, #1
    b 4b
1:  cbz w9, 30f                         // it ends with a slash
    mov x26, x23
2:  ldrb w9, [x23, #1]!
    cbz w9, 3f
    cmp w9, #'/'
    b.ne 2b
3:  mov x27, x23
    cmp w9, #0
    cset w28, eq
    ldrb w9, [x26]
    cmp w9, #'.'
    b.ne 10f
    sub x10, x27, x26
    cmp x10, #1
    b.eq 5f
    cmp x10, #2
    b.ne 10f
    ldrb w9, [x26, #1]
    cmp w9, #'.'
    b.ne 10f
    // ..
    cbz w21, 7f
    cbz x24, 96f
    add x9, sp, #WALK_DONE              // the last name goes, then again from the first directory: the one we are in may have
6:  subs x24, x24, #1                   // been moved to another place meanwhile
    b.eq 8f
    add x10, x9, x24
    ldurb w10, [x10, #-1]
    cmp w10, #'/'
    b.ne 6b
8:  bl Lwalk_again
    tbnz x0, #63, 98f
5:  cbnz w28, 30f                       // . as well
    b 4b
7:  mov x0, x22
    ADDRESS x1, Lup
    bl Lwalk_into
    tbnz x0, #63, 98f
    b 5b

10: // A name
    strb wzr, [x27]
    mov x0, x22
    mov x1, x26
    NUMBER w2, WALK_STEP
    SYSTEM SYS_OPENAT
    tbnz x0, #63, 98f
    mov x9, x0
    ADDRESS x1, Lempty
    mov w2, #AT_EMPTY_PATH
    mov w3, #STATX_ALL
    add x4, sp, #WALK_STAT
    SYSTEM SYS_STATX
    tbnz x0, #63, 97f
    add x10, sp, #WALK_STAT
    ldrh w10, [x10, #STAT_MODE]
    lsr w10, w10, #12
    cmp w10, #10
    b.eq 20f                            // a link
    cbz w28, 12f
    mov x0, x9
    SYSTEM SYS_CLOSE
11: mov x0, x22                         // the last one: as it was wanted, but never through a link
    mov x1, x26
    orr w2, w20, #O_NOFOLLOW
    mov x3, #0
    SYSTEM SYS_OPENAT
    cmn x0, #LINUX_EINTR
    b.eq 11b
    cmn x0, #LINUX_ELOOP
    b.ne 98f
    subs w25, w25, #1                   // it has become one just now
    b.ne 10b
    b 98f
12: cmp w10, #4
    mov x0, #-ENOTDIR
    b.ne 97f
    bl Lwalk_step
    // Its name behind the others
    add x10, sp, #WALK_DONE
1:  cmp x24, #(PATH_AREA - 1)
    b.hs 95f
    ldrb w11, [x26], #1
    cmp w11, #0
    mov w12, #'/'
    csel w11, w11, w12, ne
    strb w11, [x10, x24]
    add x24, x24, #1
    cmp w11, w12
    b.ne 1b
    strb w12, [x27]
    b 4b

20: // A link: what it says takes its place
    mov x0, #-LINUX_ELOOP
    cbz w21, 97f
    and w10, w20, w28, lsl #15          // O_NOFOLLOW counts for the last one
    cbnz w10, 97f
    subs w25, w25, #1
    b.eq 97f
    mov x0, x9
    ADDRESS x1, Lempty
    add x2, sp, #WALK_LINK
    mov x3, #PATH_AREA
    SYSTEM SYS_READLINKAT
    tbnz x0, #63, 97f
    mov x11, x0                         // its bytes
    mov x0, x9
    SYSTEM SYS_CLOSE
    cbz x11, 94f
    add x10, sp, #WALK_LINK
    ldrb w12, [x10]
    cmp w12, #'/'
    b.eq 96f
    // The rest behind it, with its slash
    cbnz w28, 1f
    mov w12, #'/'
    strb w12, [x27]
1:  ldrb w12, [x27], #1
    cmp x11, #PATH_AREA
    b.hs 95f
    strb w12, [x10, x11]
    add x11, x11, #1
    cbnz w12, 1b
    mov x23, sp
2:  subs x11, x11, #1
    ldrb w12, [x10, x11]
    strb w12, [x23, x11]
    b.ne 2b
    b 4b

30: // The directory we are in is what was wanted
    mov x0, x22
    ADDRESS x1, Lhere
    mov w2, w20
    mov x3, #0
    SYSTEM SYS_OPENAT
    cmn x0, #LINUX_EINTR
    b.eq 30b
    b 98f
94: mov x0, #-LINUX_ENOENT
    b 98f
95: mov x23, #-ENAMETOOLONG
    b 99f
96: mov x23, #-ENOTCAPABLE
    b 99f
97: mov x23, x0                         // with the descriptor in x9
    mov x0, x9
    SYSTEM SYS_CLOSE
    mov x0, x23
98: bl _rt__error_own
    mov x23, x0
99: cmp x22, x19
    b.eq 1f
    mov x0, x22
    SYSTEM SYS_CLOSE
1:  cbnz w21, 2f
    mov x0, x19
    SYSTEM SYS_CLOSE
2:  mov x0, x23
    FRAME_10_END
    ret

// Of rt__walk: x9 = the directory we are in from now on; the one before is closed. Keeps x9 and above
LOCAL Lwalk_step
    cmp x22, x19
    b.eq 1f
    mov x0, x22
    SYSTEM SYS_CLOSE
1:  mov x22, x9
    ret

// x0 = directory, x1 = name: goes there -> x0 = 0 or minus an error of Linux
LOCAL Lwalk_into
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    NUMBER w2, (WALK_STEP | O_DIRECTORY)
    SYSTEM SYS_OPENAT
    tbnz x0, #63, 1f
    mov x9, x0
    bl Lwalk_step
    mov x0, #0
1:  ldp x29, x30, [sp], #16
    ret

// Once more from the first directory through all names of WALK_DONE -> x0 = 0 or minus an error of Linux
LOCAL Lwalk_again
    add x11, sp, #WALK_DONE
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x9, x19
    bl Lwalk_step
    add x12, x11, x24                   // end of the names
1:  cmp x11, x12
    b.eq 3f
    mov x1, x11
2:  ldrb w10, [x11], #1
    cmp w10, #'/'
    b.ne 2b
    sturb wzr, [x11, #-1]
    mov x0, x22
    bl Lwalk_into
    mov w10, #'/'
    sturb w10, [x11, #-1]
    tbz x0, #63, 1b
    b 4f
3:  mov x0, #0
4:  ldp x29, x30, [sp], #16
    ret

// x0 = descriptor, x1 = area of STAT_BYTES -> x0 = 0 or minus an error
INNER rt__stat_fd
    mov x2, x1
    ADDRESS x1, Lempty
    mov w3, #AT_EMPTY_PATH
    b _rt__stat_at

// x0 = directory, x1 = path, x2 = area of STAT_BYTES, w3 = 0 or AT_* -> x0 = 0 or minus an error
INNER rt__stat_at
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x4, x2
    mov w2, w3
    mov w3, #STATX_ALL
    SYSTEM SYS_STATX
    cbnz x0, 1f
    ldr w9, [x4]
    tbnz w9, #STATX_BTIME_BIT, 1f
    ldp x9, x10, [x4, #STAT_MTIME]      // the volume does not know when it was made: not later than its last change
    stp x9, x10, [x4, #STAT_BIRTH]
1:  bl _rt__error_own
    ldp x29, x30, [sp], #16
    ret

// x0 = descriptor, x1 = area of PATH_AREA bytes: its path, with a zero -> x0 = 0 or minus an error
INNER rt__fd_name
    FRAME (STAT_BYTES + 48)
    mov x19, x0
    mov x20, x1
    tbnz w0, #31, 8f
    ADDRESS x9, Lfd_place
    ldr x10, [x9]
    ldr w11, [x9, #8]
    ldrh w12, [x9, #12]
    str x10, [sp]
    str w11, [sp, #8]
    strh w12, [sp, #12]
    mov w0, w19
    add x1, sp, #48
    bl _rt__digits                      // x0 = the digits, x1 = their number
    add x9, sp, #FD_PLACE_BYTES
1:  ldrb w10, [x0], #1
    strb w10, [x9], #1
    subs x1, x1, #1
    b.ne 1b
    strb wzr, [x9]
    mov x0, #AT_FDCWD
    mov x1, sp
    mov x2, x20
    mov x3, #PATH_AREA
    SYSTEM SYS_READLINKAT
    cmn x0, #LINUX_ENOENT
    b.eq 8f
    bl _rt__error_own
    tbnz x0, #63, 9f
    cmp x0, #PATH_AREA
    b.hs 7f
    strb wzr, [x20, x0]
    ldrb w9, [x20]
    cmp w9, #'/'
    b.ne 8f                             // a pipe, a socket
    add x9, x20, x0
    ldurb w9, [x9, #-1]
    cmp w9, #')'
    mov x0, #0
    b.ne 9f
    // The kernel writes "(deleted)" behind the path of a file without a name
    mov x0, x19
    mov x1, sp
    bl _rt__stat_fd
    tbnz x0, #63, 9f
    ldr w9, [sp, #STAT_NLINK]
    cmp w9, #0
    mov x9, #-ENOENT
    csel x0, x9, xzr, eq
9:  FRAME_END
    ret
8:  mov x0, #-EBADF
    b 9b
7:  mov x0, #-ENAMETOOLONG
    b 9b

// rt_fd_sync(fd, how) -> 0. how 0: what was written before reaches the disk before anything that is written later. Linux
// has no weaker call for this than waiting until the data are there. 1: everything is on the disk
FUNC rt_fd_sync
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp x1, #0
    mov x9, #SYS_FSYNC
    mov x10, #SYS_FDATASYNC
    csel x8, x10, x9, eq
    mov x9, x0
1:  mov x0, x9
    svc #0
    cmn x0, #LINUX_EINTR
    b.eq 1b
    bl _rt__error_own
    ldp x29, x30, [sp], #16
    ret

// x0 = directory, x1 = name, x2 = directory, x3 = new name, w4 = 1: that must be free -> x0 = 0 or minus an error
INNER rt__rename
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x9, x0
    SYSTEM SYS_RENAMEAT2                // RENAME_NOREPLACE is 1
    cmn x0, #LINUX_EINVAL
    b.ne 1f
    cbz w4, 1f
    // This volume does not know the wish. A second name is refused as well when it is not free
    mov x0, x9
    mov w4, #0
    SYSTEM SYS_LINKAT
    cmn x0, #LINUX_EPERM                // a directory cannot have one
    mov x10, #-ENOTSUP
    csel x0, x10, x0, eq
    b.eq 2f
    cbnz x0, 1f
    mov x0, x9
    mov w2, #0
    SYSTEM SYS_UNLINKAT
1:  bl _rt__error_own
2:  ldp x29, x30, [sp], #16
    ret

// x0 = new file, x1 = descriptor of the one whose content it shall share -> x0 = 0, -EXDEV or -ENOTSUP
LOCAL Lshare
    mov x2, x1
    NUMBER w1, FICLONE
    SYSTEM SYS_IOCTL
    cbz x0, 1f
    cmn x0, #LINUX_EXDEV
    mov x9, #-ENOTSUP
    csel x0, x0, x9, eq                 // each volume has a number of its own for "no"
1:  ret

// x0 = descriptor of a file, x1 = directory, x2 = name: a new file that shares its content -> x0 = 0 or minus an error
INNER rt__clone
    FRAME STAT_BYTES
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x1, sp
    bl _rt__stat_fd
    cbnz x0, 9f
    mov x0, x20
    mov x1, x21
    NUMBER w2, (O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC)
    mov x3, #0600
    bl _rt__openat
    tbnz x0, #63, 9f
    mov x22, x0
    mov x1, x19
    bl Lshare
    mov x23, x0
    cbnz x0, 1f
    ldrh w1, [sp, #STAT_MODE]
    and w1, w1, #0777
    mov x0, x22
    SYSTEM SYS_FCHMOD
    b 2f
1:  mov x0, x20
    mov x1, x21
    mov w2, #0
    SYSTEM SYS_UNLINKAT
2:  mov x0, x22
    SYSTEM SYS_CLOSE
    mov x0, x23
9:  FRAME_END
    ret

// rt_file_clone(fd) -> descriptor of a file without a name that has the content the open one has now, whatever
// happens to that later. It costs no copying; EXDEV or ENOTSUP where the volume cannot do it
FUNC rt_file_clone
    FRAME PATH_AREA
    mov x19, x0
    bl _rt__file_test
    cbnz x0, 9f
    // It stands in the directory of the file, because the volume has to be the same. It never gets a name
    mov x0, x19
    mov x1, sp
    bl _rt__fd_name
    cbnz x0, 8f
    mov x9, sp
    mov x10, x9
1:  ldrb w11, [x9], #1
    cbz w11, 2f
    cmp w11, #'/'
    csel x10, x9, x10, eq               // behind the last slash
    b 1b
2:  strb wzr, [x10]
    mov x0, #AT_FDCWD
    mov x1, sp
    NUMBER w2, (O_TMPFILE | O_RDWR | O_CLOEXEC)
    mov x3, #0600
    bl _rt__openat
    tbnz x0, #63, 8f
    bl _rt__fd_high
    tbnz x0, #63, 9f
    mov x20, x0
    mov x1, x19
    bl Lshare
    cbz x0, 3f
    mov x21, x0
    mov x0, x20
    SYSTEM SYS_CLOSE
    mov x20, x21
3:  mov x0, x20
9:  FRAME_END
    ret
8:  mov x0, #-ENOTSUP
    b 9b

CONSTANTS
Lentry_kinds: // by d_type: 1 pipe, 2 and 6 devices, 4 directory, 8 file, 10 link, 12 socket
    .byte FILE_OTHER, FILE_PIPE, FILE_DEVICE, FILE_OTHER, FILE_DIRECTORY, FILE_OTHER, FILE_DEVICE, FILE_OTHER
    .byte FILE_PLAIN, FILE_OTHER, FILE_LINK, FILE_OTHER, FILE_SOCKET, FILE_OTHER, FILE_OTHER, FILE_OTHER

// rt_dir_read(fd, out, capacity) -> number of entries, 0 = the end. An entry is ENTRY_HEAD bytes and the name,
// filled up with zeros to a multiple of 8. The order is that of the volume. . and .. are left out. The names are
// what the volume says: a damaged one may contain anything
#define DIRENT_ID 0
#define DIRENT_BYTES 16
#define DIRENT_KIND 18
#define DIRENT_NAME 19
#define DIRENT_LEAST 24
FUNC rt_dir_read
    FRAME_10 STAT_BYTES
    mov x19, x0
    mov x20, x1                         // where the next entry goes
    mov x9, #LIST_AREA_MIN
    cmp x2, x9
    b.lo 8f
    // The system writes into the second half. One of our entries is at most twice as long as one of the system, so
    // it never reaches what was not read yet
    lsr x9, x2, #1
    and x9, x9, #-16
    add x26, x1, x9
    sub x21, x2, x9
    mov x9, #0x40000000
    cmp x21, x9
    csel x21, x21, x9, lo
    mov x25, #0
1:  mov x0, x19
    mov x1, x26
    mov x2, x21
    SYSTEM SYS_GETDENTS64
    bl _rt__error_own
    cmp x0, #0
    b.le 9f
    mov x22, x26                        // entry of the system
    add x24, x22, x0
2:  sub x9, x24, x22
    cmp x9, #DIRENT_LEAST
    b.lo 7f
    ldrh w23, [x22, #DIRENT_BYTES]
    cmp x23, x9
    b.hi 7f
    cmp x23, #DIRENT_LEAST
    b.lo 7f
    add x27, x22, #DIRENT_NAME
    mov x28, #0
3:  add x9, x28, #DIRENT_NAME
    cmp x9, x23
    b.hs 7f                             // no zero
    ldrb w9, [x27, x28]
    cbz w9, 4f
    add x28, x28, #1
    b 3b
4:  ldrb w9, [x27]
    cmp w9, #'.'
    b.ne 5f
    cmp x28, #1
    b.eq 6f
    ldrb w9, [x27, #1]
    cmp w9, #'.'
    ccmp x28, #2, #0, eq
    b.eq 6f
5:  mov x0, x19
    mov x1, x27
    mov x2, sp
    mov w3, #AT_SYMLINK_NOFOLLOW
    bl _rt__stat_at
    cmn x0, #ENOENT                     // it has gone meanwhile
    b.eq 6f
    cbz x0, 1f
    // It may not be asked: then there is only what the directory says
    ldrb w9, [x22, #DIRENT_KIND]
    and w9, w9, #15
    ADDRESS x10, Lentry_kinds
    ldrb w9, [x10, w9, uxtw]
    ldr x10, [x22, #DIRENT_ID]
    stp x9, xzr, [x20, #ENTRY_KIND]
    stp xzr, x10, [x20, #ENTRY_MODIFIED]
    b 3f
1:  ldp x0, x1, [sp, #STAT_MTIME]
    bl _rt__nanos
    mov x12, x0
    ldr x13, [sp, #STAT_INO]
    ldr x14, [sp, #STAT_SIZE]
    ldrh w0, [sp, #STAT_MODE]
    bl _rt__file_kind
    cmp w0, #FILE_PLAIN
    csel x14, x14, xzr, eq
    stp x0, x14, [x20, #ENTRY_KIND]
    stp x12, x13, [x20, #ENTRY_MODIFIED]
3:  str x28, [x20, #ENTRY_NAME_BYTES]
    add x20, x20, #ENTRY_HEAD
    mov x0, x20
    mov x1, x27
    mov x2, x28
    bl _memmove
    add x20, x20, x28
4:  tst x20, #7
    b.eq 5f
    strb wzr, [x20], #1
    b 4b
5:  add x25, x25, #1
6:  add x22, x22, x23
    cmp x22, x24
    b.lo 2b
    cbz x25, 1b                         // nothing but . and .. so far
    mov x0, x25
9:  FRAME_10_END
    ret
7:  mov x0, #-EIO
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// x0 = path, x1 = area of PATH_AREA bytes: the path without links -> x0 = 0 or minus an error, ENOENT when a part is missing
INNER rt__real
    ENTER_6
    mov x19, x1
    mov x1, #0
    bl realpath
    cbz x0, 2f
    mov x20, x0
    bl _strlen
    cmp x0, #PATH_AREA
    mov x21, #-ENAMETOOLONG
    b.hs 1f
    add x2, x0, #1
    mov x0, x19
    mov x1, x20
    bl _memcpy
    mov x21, #0
1:  mov x0, x20
    bl _free
    mov x0, x21
3:  LEAVE_6
    ret
2:  bl _rt__errno
    b 3b

// x0 = area, x1 = its bytes: the directory for files that nobody needs later -> x0 = bytes, a slash is the last one; 0 = it
// does not fit
INNER rt__temp_dir
    ENTER_6
    mov x19, x0
    mov x20, x1
    ADDRESS x0, Ltemp_variable
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cmp w9, #'/'
    b.eq 2f
1:  ADDRESS x0, Ltemp_usual
2:  mov x9, #0
3:  add x10, x9, #2
    cmp x10, x20
    b.hi 5f
    ldrb w10, [x0, x9]
    cbz w10, 4f
    strb w10, [x19, x9]
    add x9, x9, #1
    b 3b
4:  add x10, x19, x9
    ldurb w11, [x10, #-1]
    cmp w11, #'/'
    b.eq 6f
    mov w11, #'/'
    strb w11, [x10], #1
    add x9, x9, #1
6:  strb wzr, [x10]
    mov x0, x9
    b 7f
5:  mov x0, #0
7:  LEAVE_6
    ret

// x0 = path: the directory goes away with everything in it
INNER rt__remove_tree
    ADDRESS x1, Lremove_one
    mov w2, #16                         // directories open at the same time
    mov w3, #FTW_WALK
    b nftw

LOCAL Lremove_one
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl remove
    mov w0, #0                          // what cannot go stays, the rest goes on
    ldp x29, x30, [sp], #16
    ret

// ---- writing to somebody who left is an error, no signal ------------------------------------------------
// Linux knows this for a single message only. So the process ignores the signal as soon as it has a pipe or a socket, unless
// the program has said itself what it wants. A program whose standard output nobody reads any more still ends
// with the signal: rt__output_left

ZEROS Lpipe_ignored, 4, 2

INNER rt__quiet_socket
    b _rt__quiet_pipe

INNER rt__quiet_pipe
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #ACTION_ROOM
    mov w0, #SIGPIPE
    mov x1, #0
    mov x2, sp
    bl _sigaction
    cbnz w0, 1f
    ldr x9, [sp, #ACTION_FN]
    cbnz x9, 1f
    ACTION_CLEAR
    mov x9, #SIG_IGN
    str x9, [sp, #ACTION_FN]
    ADDRESS x9, Lpipe_ignored
    mov w10, #1
    str w10, [x9]
    mov w0, #SIGPIPE
    mov x1, sp
    mov x2, #0
    bl _sigaction
1:  mov x0, #0
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret

// Nobody reads the standard output. Comes back when the program had said that it does not want the signal
INNER rt__output_left
    ADDRESS x9, Lpipe_ignored
    ldr w9, [x9]
    cbnz w9, 1f
    ret
1:  stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #SIGPIPE
    mov x1, #0
    bl _signal
    mov w0, #SIGPIPE
    bl raise
    ldp x29, x30, [sp], #16
    ret

// ---- queues of events ---------------------------------------------------------------------------------------
// A queue is a descriptor of epoll. That remembers one number of 64 bits for each descriptor it watches, and one wish for both
// directions. So a table in memory has the tokens: for each queue one record, found by the number of the descriptor.
// Keep reusable records, but release shared eventfds when the last queue closes.
//
// The number that epoll gives back: the descriptor, or one of these with the signal
#define MARK_WAKE 1                     // in the upper half
#define MARK_SIGNAL 2

#define QUEUE_LIVE 4
#define QUEUE_LOCK 0
#define QUEUE_WATCHED 8                 // records WATCH_* by the number of the descriptor
#define QUEUE_ROOM 16                   // how many
#define QUEUE_SIGNALS 24                // tokens of the signals 0 to 64
#define SIGNALS_MOST 64
#define QUEUE_RECORD (QUEUE_SIGNALS + 8 * (SIGNALS_MOST + 1))

#define WATCH_TOKENS 0                  // for reading, for writing
#define WATCH_WHAT 16                   // READY_READ, READY_WRITE, and both times 4: only once
#define WATCH_RECORD 24

#define ALL_LOCK 0                      // of Lqueues
#define ALL_BELL 4                      // 32 bits: a descriptor that can always be read from
#define ALL_LIST 8                      // addresses of the queues by the number of their descriptor
#define ALL_ROOM 16
#define ALL_SIGNALS 24                  // 32 bits for each signal: descriptor that counts it, 0 = none
#define ALL_COUNT (ALL_SIGNALS + 4 * (SIGNALS_MOST + 1))
#define ALL_HANDLERS (ALL_COUNT + 4)
#define ALL_BYTES (ALL_HANDLERS + 4)
ZEROS Lqueues, ALL_BYTES, 3

// x0 = address of (list, room), x1 = place, x2 = bytes of a record -> x0 = address of the record, 0 = no memory. The list
// grows as needed, what is new is zero
LOCAL Lgrown
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldp x9, x22, [x19]
    cmp x20, x22
    b.lo 1f
    add x23, x20, #32
    lsl x23, x23, #1
    mov x0, x9
    mul x1, x23, x21
    bl realloc
    cbz x0, 2f
    stp x0, x23, [x19]
    madd x0, x22, x21, x0
    sub x2, x23, x22
    mul x2, x2, x21
    mov w1, #0
    bl _memset
    ldr x9, [x19]
1:  madd x0, x20, x21, x9
2:  LEAVE_6
    ret

// x0 = queue -> x0 = its record, 0 = it is none. Changes x9
LOCAL Lqueue_of
    ENTER_6
    mov x19, x0
    ADDRESS x20, Lqueues
    mov x0, x20
    bl _rt__lock_take
    ldp x9, x10, [x20, #ALL_LIST]
    mov x21, #0
    cmp x19, x10
    b.hs 1f
    ldr x21, [x9, x19, lsl #3]
    cbz x21, 1f
    ldr w9, [x21, #QUEUE_LIVE]
    cmp w9, #0
    csel x21, x21, xzr, ne
1:  mov x0, x20
    bl _rt__lock_give
    mov x0, x21
    LEAVE_6
    ret

// w1 = EPOLL_*, x0 = queue, x2 = descriptor, w3 = events, x4 = number to give back -> x0 = 0 or minus an error of Linux.
// Changes x5 only
LOCAL Lepoll
    sub sp, sp, #16
    str w3, [sp]
    str x4, [sp, #8]
    mov x5, x3
    mov x3, sp
    SYSTEM SYS_EPOLL_CTL
    mov x3, x5
    add sp, sp, #16
    ret

// rt_queue_new() -> descriptor of a queue
FUNC rt_queue_new
    ENTER_6
    NUMBER w0, O_CLOEXEC
    SYSTEM SYS_EPOLL_CREATE1
    bl _rt__error_own
    tbnz x0, #63, 9f
    bl _rt__fd_high
    tbnz x0, #63, 9f
    mov x19, x0
    ADDRESS x20, Lqueues
    mov x0, x20
    bl _rt__lock_take
    ldr w21, [x20, #ALL_BELL]
    cbnz w21, 1f
    mov w0, #1
    NUMBER w1, EVENTFD_FLAGS
    SYSTEM SYS_EVENTFD2
    bl _rt__error_own
    tbnz x0, #63, 7f
    bl _rt__fd_high
    tbnz x0, #63, 7f
    mov w21, w0
    str w21, [x20, #ALL_BELL]
1:  add x0, x20, #ALL_LIST
    mov x1, x19
    mov x2, #8
    bl Lgrown
    cbz x0, 6f
    mov x22, x0
    ldr x23, [x22]
    cbnz x23, 2f
    mov x0, #1
    mov x1, #QUEUE_RECORD
    bl _calloc
    cbz x0, 6f
    str x0, [x22]
    b 3f
2:  ldp x0, x2, [x23, #QUEUE_WATCHED]   // what an older queue with this number has left
    cbz x0, 3f
    mov x9, #WATCH_RECORD
    mul x2, x2, x9
    mov w1, #0
    bl _memset
3:  mov x0, x19                         // the bell is there, but rings only after rt_queue_wake
    mov w1, #EPOLL_ADD
    mov x2, x21
    mov w3, #EPOLL_ONESHOT
    mov x4, #(MARK_WAKE << 32)
    bl Lepoll
    bl _rt__error_own
    cbnz x0, 7f
    ldr x9, [x22]
    mov w10, #1
    str w10, [x9, #QUEUE_LIVE]
    ldr w9, [x20, #ALL_COUNT]
    add w9, w9, #1
    str w9, [x20, #ALL_COUNT]
    mov x0, x20
    bl _rt__lock_give
    mov x0, x19
9:  LEAVE_6
    ret
6:  mov x0, #-ENOMEM
7:  mov x22, x0
    ldr w9, [x20, #ALL_COUNT]
    cbnz w9, 8f
    ldr w0, [x20, #ALL_BELL]
    cbz w0, 8f
    str wzr, [x20, #ALL_BELL]
    SYSTEM SYS_CLOSE
8:  mov x0, x20
    bl _rt__lock_give
    mov x0, x19
    SYSTEM SYS_CLOSE
    mov x0, x22
    b 9b

// Called before close, while fd reuse is impossible. The queue owner has
// joined its users. Other queues still share the bell and signal counters.
INNER rt__queue_closing
    ADDRESS x9, Lqueues
    ldr w10, [x9, #ALL_COUNT]
    cbz w10, 9f
    ENTER_6
    mov x19, x0
    mov x20, x9
    mov x0, x20
    bl _rt__lock_take
    ldp x9, x10, [x20, #ALL_LIST]
    cmp x19, x10
    b.hs 8f
    ldr x9, [x9, x19, lsl #3]
    cbz x9, 8f
    ldr w10, [x9, #QUEUE_LIVE]
    cbz w10, 8f
    str wzr, [x9, #QUEUE_LIVE]
    ldr w10, [x20, #ALL_COUNT]
    sub w10, w10, #1
    str w10, [x20, #ALL_COUNT]
    cbnz w10, 8f
    ldr w0, [x20, #ALL_BELL]
    str wzr, [x20, #ALL_BELL]
    SYSTEM SYS_CLOSE
    add x21, x20, #ALL_SIGNALS
    mov x22, #SIGNALS_MOST
1:  ldr w0, [x21, x22, lsl #2]
    cbz w0, 3f
    str wzr, [x21, x22, lsl #2]
    dmb ish
2:  ldr w9, [x20, #ALL_HANDLERS]
    cbnz w9, 2b
    dmb ish
    SYSTEM SYS_CLOSE
3:  subs x22, x22, #1
    b.ne 1b
8:  mov x0, x20
    bl _rt__lock_give
    LEAVE_6
9:  ret

// w0 = WATCH_WHAT -> w3 = events of epoll. Changes w9
LOCAL Levents
    mov w9, #EPOLL_READS
    tst w0, #READY_READ
    csel w3, w9, wzr, ne
    orr w9, w3, #EPOLL_WRITES
    tst w0, #READY_WRITE
    csel w3, w9, w3, ne
    orr w9, w3, #EPOLL_ONESHOT
    tst w0, #12
    csel w3, w9, w3, ne
    ret

// rt_queue_watch(queue, fd, what, token) -> 0. what: READY_READ, READY_WRITE, with READY_ONCE only the next time
FUNC rt_queue_watch
    ENTER_10
    mov x19, x0
    mov x20, x1
    and w21, w2, #3
    mov x22, x3
    tst w2, #READY_ONCE
    orr w9, w21, w21, lsl #2
    csel w23, w9, w21, ne               // the new part of WATCH_WHAT
    mov x0, #0
    cbz w21, 9f
    lsr x9, x20, #31
    cbnz x9, 8f
    mov x0, x19
    bl Lqueue_of
    cbz x0, 8f
    mov x24, x0
    bl _rt__lock_take
    // First to the system: it knows whether the descriptor was closed since the last time
    mov w0, w23
    bl Levents
    mov x0, x19
    mov w1, #EPOLL_ADD
    mov x2, x20
    mov x4, x20
    bl Lepoll
    mov x25, x0
    cbz x0, 1f
    cmn x0, #LINUX_EEXIST
    b.eq 1f
    cmn x0, #LINUX_EPERM                // a file, which can always be read: there is nothing to wait for
    mov x9, #-ENOTSUP
    csel x25, x9, x0, eq
    b.eq 7f
    bl _rt__error_own
    mov x25, x0
    b 7f
1:  add x0, x24, #QUEUE_WATCHED
    mov x1, x20
    mov x2, #WATCH_RECORD
    bl Lgrown
    cbz x0, 6f
    mov x26, x0
    cbz x25, 2f
    ldr w9, [x26, #WATCH_WHAT]          // the other direction is watched already
    orr w10, w21, w21, lsl #2
    bic w9, w9, w10
    orr w23, w23, w9
2:  str w23, [x26, #WATCH_WHAT]
    tbz w21, #0, 3f
    str x22, [x26, #WATCH_TOKENS]
3:  tbz w21, #1, 4f
    str x22, [x26, #WATCH_TOKENS + 8]
4:  cbz x25, 7f
    mov w0, w23
    bl Levents
    mov x0, x19
    mov w1, #EPOLL_MOD
    mov x2, x20
    mov x4, x20
    bl Lepoll
    bl _rt__error_own
    mov x25, x0
7:  mov x0, x24
    bl _rt__lock_give
    mov x0, x25
9:  LEAVE_10
    ret
6:  mov x0, x19
    mov w1, #EPOLL_DEL
    mov x2, x20
    bl Lepoll
    mov x25, #-ENOMEM
    b 7b
8:  mov x0, #-EBADF
    b 9b

// x0 = queue, x1 = descriptor, w2 = WATCH_WHAT from now on
LOCAL Lrearm
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x4, x1
    mov w11, w2
    mov w0, w2
    bl Levents
    mov x0, x10
    mov x2, x4
    tst w11, #3
    mov w1, #EPOLL_DEL
    mov w9, #EPOLL_MOD
    csel w1, w9, w1, ne
    bl Lepoll
    ldp x29, x30, [sp], #16
    ret

// rt_queue_forget(queue, fd, what) -> 0. A descriptor that is closed is forgotten without this
FUNC rt_queue_forget
    ENTER_6
    mov x19, x0
    mov x20, x1
    and w21, w2, #3
    bl Lqueue_of
    cbz x0, 9f
    mov x22, x0
    bl _rt__lock_take
    ldp x9, x10, [x22, #QUEUE_WATCHED]
    cmp x20, x10
    b.hs 1f
    mov x10, #WATCH_RECORD
    madd x9, x20, x10, x9
    ldr w10, [x9, #WATCH_WHAT]
    orr w11, w21, w21, lsl #2
    bics w2, w10, w11
    cmp w2, w10
    b.eq 1f
    str w2, [x9, #WATCH_WHAT]
    mov x0, x19
    mov x1, x20
    bl Lrearm
1:  mov x0, x22
    bl _rt__lock_give
9:  mov x0, #0
    LEAVE_6
    ret

// rt_queue_wake(queue) -> 0: whoever waits for this queue gets READY_WAKE. From any thread
FUNC rt_queue_wake
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ADDRESS x9, Lqueues
    ldr w2, [x9, #ALL_BELL]
    mov w1, #EPOLL_MOD
    NUMBER w3, (EPOLL_ONESHOT | EPOLL_IN)
    mov x4, #(MARK_WAKE << 32)
    bl Lepoll
    bl _rt__error_own
    ldp x29, x30, [sp], #16
    ret

// rt_queue_signal(queue, signal, token) -> 0: this signal does not end the process any more, the queue tells it
FUNC rt_queue_signal
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    sub x9, x1, #1
    cmp x9, #SIGNALS_MOST
    b.hs 8f
    bl Lqueue_of
    cbz x0, 7f
    mov x22, x0
    ADDRESS x23, Lqueues
    mov x0, x23
    bl _rt__lock_take
    add x9, x23, #ALL_SIGNALS
    ldr w0, [x9, x20, lsl #2]
    cbnz w0, 1f
    mov w0, #0
    NUMBER w1, EVENTFD_FLAGS
    SYSTEM SYS_EVENTFD2
    bl _rt__error_own
    tbnz x0, #63, 1f
    bl _rt__fd_high
    tbnz x0, #63, 1f
    add x9, x23, #ALL_SIGNALS
    str w0, [x9, x20, lsl #2]
1:  sxtw x24, w0
    mov x0, x23
    bl _rt__lock_give
    mov x0, x24
    tbnz x24, #63, 9f
    sub sp, sp, #ACTION_ROOM
    ACTION_CLEAR
    ADDRESS x9, Lon_signal
    str x9, [sp, #ACTION_FN]
    NUMBER w9, (SA_RESTART | ONSTACK)
    str w9, [sp, #ACTION_FLAGS]
    mov w0, w20
    mov x1, sp
    mov x2, #0
    bl _sigaction
    add sp, sp, #ACTION_ROOM
    cbnz w0, 6f
    add x9, x22, #QUEUE_SIGNALS
    str x21, [x9, x20, lsl #3]
    mov x0, x19
    mov w1, #EPOLL_ADD
    mov x2, x24
    NUMBER w3, (EPOLL_EDGE | EPOLL_IN)
    mov x4, x20
    movk x4, #MARK_SIGNAL, lsl #32
    bl Lepoll
    cmn x0, #LINUX_EEXIST
    csel x0, xzr, x0, eq
    bl _rt__error_own
9:  LEAVE_6
    ret
6:  bl _rt__errno
    b 9b
7:  mov x0, #-EBADF
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// w0 = signal. It may interrupt anything, so it counts the signal and nothing else
LOCAL Lon_signal
    ADDRESS x9, Lqueues
    add x10, x9, #ALL_HANDLERS
    mov w11, #1
    ldaddal w11, w12, [x10]
    dmb ish
    add x9, x9, #ALL_SIGNALS
    ldr w0, [x9, w0, uxtw #2]
    cbz w0, 1f
    mov x9, #1
    str x9, [sp, #-16]!
    mov x1, sp
    mov x2, #8
    SYSTEM SYS_WRITE
    add sp, sp, #16
1:  mov w11, #-1
    ldaddal w11, w12, [x10]
    ret

// rt_queue_wait(queue, out, most, deadline) -> number of events HAPPENED_*, at least one
#define EPOLL_EVENTS 0                  // frame: struct epoll_event
#define EPOLL_AREA (16 * QUEUE_MOST / 2)
#define EPOLL_COUNT EPOLL_AREA
FUNC rt_queue_wait
    FRAME_10 (EPOLL_AREA + 16)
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
    mov x0, x19
    bl Lqueue_of
    cbz x0, 6f
    mov x23, x0
1:  mov x0, x19
    mov x1, sp
    add x2, x22, #1                     // each may be two events for us
    lsr x2, x2, #1
    mov x3, #0
    mov x4, #0
    mov x5, #8
    SYSTEM SYS_EPOLL_PWAIT
    cmn x0, #LINUX_EINTR
    b.eq 1b
    cbnz x0, 2f
    mov x0, x19
    mov x1, #READY_READ
    mov x2, x21
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 9f
2:  tbz x0, #63, 3f
    bl _rt__error_own
    b 9f
3:  mov x24, sp
    add x25, sp, x0, lsl #4
    mov x26, #0                         // events told
    mov x27, x20
    mov x0, x23
    bl _rt__lock_take
4:  ldr w28, [x24]
    ldp w10, w11, [x24, #8]
    cbnz w11, 20f
    // A descriptor
    ldp x9, x12, [x23, #QUEUE_WATCHED]
    cmp x10, x12
    b.hs 5f
    mov x12, #WATCH_RECORD
    madd x9, x10, x12, x9               // its record
    ldr w13, [x9, #WATCH_WHAT]
    mov w14, w13                        // what is left of it
    mov w15, #EPOLL_GONE
    tst w28, w15
    mov w15, #READY_END
    csel w15, w15, wzr, ne
    tbz w13, #0, 11f
    tst w28, #EPOLL_IN
    ccmp w15, #0, #0, eq
    b.eq 11f
    cmp x26, x22
    b.hs 11f
    // How much there is; a listener does not say it
    mov w12, #1
    str w12, [sp, #EPOLL_COUNT]
    mov x0, x10
    mov w1, #FIONREAD
    add x2, sp, #EPOLL_COUNT
    SYSTEM SYS_IOCTL
    ldr w12, [sp, #EPOLL_COUNT]
    ldr x0, [x9, #WATCH_TOKENS]
    orr w1, w15, #READY_READ
    stp x0, x1, [x27], #HAPPENED_COUNT
    stp x12, x10, [x27], #(HAPPENED_BYTES - HAPPENED_COUNT)
    add x26, x26, #1
    tbz w13, #2, 11f
    mov w15, #(READY_READ | READY_READ << 2)
    bic w14, w14, w15
11: tbz w13, #1, 12f
    tst w28, #EPOLL_WRITES
    b.ne 13f
    tst w28, #(EPOLL_GONE & 0x1f)       // that the other side writes no more is not our concern here
    b.eq 12f
13: cmp x26, x22
    b.hs 12f
    ldr x0, [x9, #WATCH_TOKENS + 8]
    mov w1, #READY_WRITE
    tst w28, #(EPOLL_GONE & 0x1f)
    orr w2, w1, #READY_END
    csel w1, w1, w2, eq
    mov x12, #1
    stp x0, x1, [x27], #HAPPENED_COUNT
    stp x12, x10, [x27], #(HAPPENED_BYTES - HAPPENED_COUNT)
    add x26, x26, #1
    tbz w13, #3, 12f
    mov w15, #(READY_WRITE | READY_WRITE << 2)
    bic w14, w14, w15
12: tst w13, #12
    b.eq 5f
    str w14, [x9, #WATCH_WHAT]          // epoll has switched it off as a whole
    mov x0, x19
    mov x1, x10
    mov w2, w14
    bl Lrearm
    b 5f
20: // The bell or a signal
    cmp w11, #MARK_SIGNAL
    b.eq 21f
    mov x1, #READY_WAKE
    stp xzr, x1, [x27], #HAPPENED_COUNT
    stp xzr, xzr, [x27], #(HAPPENED_BYTES - HAPPENED_COUNT)
    add x26, x26, #1
    b 5f
21: ADDRESS x9, Lqueues
    add x9, x9, #ALL_SIGNALS
    ldr w0, [x9, x10, lsl #2]
    mov x9, #1                          // another queue may have taken the number away
    str x9, [sp, #EPOLL_COUNT]
    add x1, sp, #EPOLL_COUNT
    mov x2, #8
    SYSTEM SYS_READ
    ldr x12, [sp, #EPOLL_COUNT]
    add x9, x23, #QUEUE_SIGNALS
    ldr x0, [x9, x10, lsl #3]
    mov x1, #READY_SIGNAL
    stp x0, x1, [x27], #HAPPENED_COUNT
    stp x12, x10, [x27], #(HAPPENED_BYTES - HAPPENED_COUNT)
    add x26, x26, #1
5:  add x24, x24, #16
    cmp x24, x25
    b.ne 4b
    mov x0, x23
    bl _rt__lock_give
    cbz x26, 1b
    mov x0, x26
9:  FRAME_10_END
    ret
6:  mov x0, #-EBADF
    b 9b
7:  mov x0, #-ECANCELED
    b 9b
8:  mov x0, #-EINVAL
    b 9b

// ---- wakers -----------------------------------------------------------------------------------------------------

INNER rt__waker_new
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #0
    NUMBER w1, EVENTFD_FLAGS
    SYSTEM SYS_EVENTFD2
    bl _rt__error_own
    bl _rt__fd_high
    ldp x29, x30, [sp], #16
    ret

INNER rt__waker_ring
    mov x9, #1
    str x9, [sp, #-16]!
    mov x1, sp
    mov x2, #8
    SYSTEM SYS_WRITE
    add sp, sp, #16
    ret

INNER rt__waker_calm
    sub sp, sp, #16
    mov x1, sp
    mov x2, #8
    SYSTEM SYS_READ
    add sp, sp, #16
    ret

// ---- protected connections ----------------------------------------------------------------------------------------

// rt_tls_open(...) -> -ENOTSUP: Linux has no library for this that is always there
FUNC rt_tls_open
    mov x0, #-ENOTSUP
    ret

// ---- facts, other programs --------------------------------------------------------------------------------------

// rt_fact(name, n, out, capacity) -> bytes: a fact about the machine. Linux has no names for them; it knows hw.memsize and
// hw.logicalcpu, what this process may use of them
FUNC rt_fact
    FRAME NAME_AREA
    mov x19, x2
    mov x20, x3
    mov x2, x1
    mov x1, x0
    mov x0, sp
    mov x3, #NAME_AREA
    bl _rt__area_fill
    cbnz x0, 9f
    bl _rt__thread                      // the facts are there from now on
    ADDRESS x21, _rt__machine
    mov x0, sp
    ADDRESS x1, Lfact_memory
    bl strcmp
    ldr x22, [x21, #MACHINE_MEMORY]
    cbz w0, 1f
    mov x0, sp
    ADDRESS x1, Lfact_cores
    bl strcmp
    ldr w22, [x21, #MACHINE_FAST]
    cbz w0, 1f
    mov x0, #-ENOENT
    b 9f
1:  mov x0, #-ENOMEM
    cmp x20, #8
    b.lo 9f
    str x22, [x19]
    mov x0, #8
9:  FRAME_END
    ret

// Signals this process may have switched off: INT QUIT USR1 USR2 PIPE TERM CHLD WINCH
#define SIGNALS_DEFAULT (1 << 1 | 1 << 2 | 1 << 9 | 1 << 11 | 1 << 12 | 1 << 14 | 1 << 16 | 1 << 27)
#define CLONE_LIKE_VFORK 0x4111         // CLONE_VM | CLONE_VFORK | SIGCHLD
#define MASK_BYTES 8
#define KERNEL_ACTION_BYTES 32          // struct sigaction of the kernel: function, flags, restorer, mask
#define CLOSE_MOST 0x10000

#define SPAWN_ERROR 0                   // frame: written by the child
#define SPAWN_MASK 8
#define SPAWN_NONE 16                   // an empty mask
#define SPAWN_ACTION 32
#define SPAWN_AREA (SPAWN_ACTION + KERNEL_ACTION_BYTES)

// x0 = START_*, x1 = path of the program, x2 = arguments, x3 = variables, both lists end with 0 -> x0 = number of the new
// process or minus an error. posix_spawn cannot close the descriptors nobody named, so this is our own: the child works in
// our memory while this thread waits, and it does nothing but calls of the kernel
INNER rt__spawn
    FRAME_10 SPAWN_AREA
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    str xzr, [sp, #SPAWN_ERROR]
    mov x9, #-1
    str x9, [sp, #SPAWN_NONE]
    mov w0, #MASK_SET                   // no handler of ours may run in the child
    add x1, sp, #SPAWN_NONE
    add x2, sp, #SPAWN_MASK
    mov x3, #MASK_BYTES
    SYSTEM SYS_RT_SIGPROCMASK
    str xzr, [sp, #SPAWN_NONE]
    mov x0, #CLONE_LIKE_VFORK
    mov x1, #0                          // it goes on with our stack
    mov x2, #0
    mov x3, #0
    mov x4, #0
    SYSTEM SYS_CLONE
    cbz x0, Lspawned
    mov x23, x0
    ldr x24, [sp, #SPAWN_ERROR]
    cbz x24, 2f
1:  mov x0, x23                         // it could not start: nothing of it is left
    mov x1, #0
    mov x2, #0
    mov x3, #0
    SYSTEM SYS_WAIT4
    cmn x0, #LINUX_EINTR
    b.eq 1b
    mov x23, x24
2:  mov w0, #MASK_SET
    add x1, sp, #SPAWN_MASK
    mov x2, #0
    mov x3, #MASK_BYTES
    SYSTEM SYS_RT_SIGPROCMASK
    mov x0, x23
    bl _rt__error_own
    FRAME_10_END
    ret

Lspawned:
    ldr x9, [x19, #START_HOW]
    tbz x9, #0, 1f
    mov x0, #0
    mov x1, #0
    SYSTEM SYS_SETPGID
    cbnz x0, 9f
    // Signals: ours are not handled there, and what this process has switched off works again
1:  mov w23, #1
    NUMBER w24, SIGNALS_DEFAULT
2:  mov w0, w23
    mov x1, #0
    add x2, sp, #SPAWN_ACTION
    mov x3, #MASK_BYTES
    SYSTEM SYS_RT_SIGACTION
    cbnz x0, 3f
    ldr x9, [sp, #SPAWN_ACTION]
    cbz x9, 3f
    cmp x9, #SIG_IGN
    b.ne 4f
    cmp w23, #32
    b.hi 3f
    sub w9, w23, #1
    lsr w9, w24, w9
    tbz w9, #0, 3f
4:  stp xzr, xzr, [sp, #SPAWN_ACTION]
    stp xzr, xzr, [sp, #SPAWN_ACTION + 16]
    mov w0, w23
    add x1, sp, #SPAWN_ACTION
    mov x2, #0
    mov x3, #MASK_BYTES
    SYSTEM SYS_RT_SIGACTION
3:  add w23, w23, #1
    cmp w23, #64
    b.ls 2b
    // Descriptors 0, 1, 2
    mov w23, #0
5:  add x9, x19, #START_IN
    ldr x24, [x9, w23, uxtw #3]
    cmn x24, #3                         // START_JOINED
    mov w9, #1
    csel x24, x9, x24, eq
    cmn x24, #2                         // START_OURS
    csel x24, x23, x24, eq
    tbz x24, #63, 6f
    mov x0, #AT_FDCWD
    ADDRESS x1, Lnothing
    mov w2, #O_RDWR
    mov x3, #0
    SYSTEM SYS_OPENAT
    tbnz x0, #63, 9f
    mov x24, x0
6:  cmp x24, x23
    b.eq 7f
    mov x0, x24
    mov x1, x23
    mov x2, #0
    SYSTEM SYS_DUP3
    b 8f
7:  mov x0, x23                         // it is there already and has to stay
    mov w1, #F_SETFD
    mov x2, #0
    SYSTEM SYS_FCNTL
8:  tbnz x0, #63, 9f
    add w23, w23, #1
    cmp w23, #3
    b.ne 5b
    ldr x0, [x19, #START_PLACE]
    tbnz x0, #63, 1f
    SYSTEM SYS_FCHDIR
    cbnz x0, 9f
1:  mov x0, #3
    mov w1, #0x7fffffff
    mov x2, #0
    SYSTEM SYS_CLOSE_RANGE
    cbz x0, 3f
    // A kernel before 5.9: one after the other
    mov x0, #0
    mov x1, #RLIMIT_NOFILE
    mov x2, #0
    add x3, sp, #SPAWN_ACTION
    SYSTEM SYS_PRLIMIT64
    ldr x24, [sp, #SPAWN_ACTION]
    mov x9, #CLOSE_MOST
    cmp x24, x9
    csel x24, x24, x9, lo
    mov x23, #3
2:  mov x0, x23
    SYSTEM SYS_CLOSE
    add x23, x23, #1
    cmp x23, x24
    b.lo 2b
3:  mov w0, #MASK_SET
    add x1, sp, #SPAWN_NONE
    mov x2, #0
    mov x3, #MASK_BYTES
    SYSTEM SYS_RT_SIGPROCMASK
    mov x0, x20
    mov x1, x21
    mov x2, x22
    SYSTEM SYS_EXECVE
9:  str x0, [sp, #SPAWN_ERROR]
    mov w0, #127
    SYSTEM SYS_EXIT_GROUP

// w0 = process -> x0 = a descriptor that can be read from as soon as it has ended, or minus an error. Kernels before 5.3
// do not have this: ENOTSUP
INNER rt__proc_watch
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w1, #0
    SYSTEM SYS_PIDFD_OPEN
    cmn x0, #LINUX_ENOSYS
    mov x9, #-ENOTSUP
    csel x0, x9, x0, eq
    b.eq 1f
    bl _rt__error_own
    bl _rt__fd_high
1:  ldp x29, x30, [sp], #16
    ret

#endif
