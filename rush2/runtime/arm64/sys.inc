// Shared by the files of the system layer: sys.S, sysnet.S, sysproc.S, door.S, tls.S.
// What the library may rely on is written in docs/system.md.
//
// Rules of these files, besides those of rt.inc:
//   - a text is an address and a number of bytes. It is copied into the frame, where a zero byte
//     ends it; a zero byte inside is EINVAL, a text that does not fit is ENAMETOOLONG
//   - a result is zero or positive, or minus the number of an error: errno of the system, from
//     1000 on our own (ERR_*)
//   - a call that a signal interrupted is made again
//   - a descriptor is not inherited by other programs
//   - a deadline is a point of the clock rt_now; FOREVER = none. Whatever is past is tried once
//   - these routines decide nothing about rights: that is done in std/rights.rush. They give it calls
//     that a link, `..` or another program cannot lead astray
#include "rt.inc"

// Errors of the system that this code compares or makes
#define ENOENT 2
#define EINTR 4
#define EIO 5
#define E2BIG 7
#define EBADF 9
#define ECHILD 10
#define ENOMEM 12
#define EACCES 13
#define ENOTSOCK 38
#define EEXIST 17
#define EXDEV 18
#define ENOTDIR 20
#define EISDIR 21
#define EINVAL 22
#define ENOTTY 25
#define ERANGE 34
#define EAGAIN 35
#define EINPROGRESS 36
#define EALREADY 37
#define ENOTSUP 45
#define ECONNABORTED 53
#define EISCONN 56
#define ETIMEDOUT 60
#define ECONNREFUSED 61
#define ELOOP 62
#define ENAMETOOLONG 63
#define ECANCELED 89

// Our own
#define ERR_NO_HOST 1001                // the name of a machine that does not exist
#define ERR_LOOKUP 1002                 // names cannot be looked up now
#define ERR_LOCKED 1003                 // the rights cannot be changed any more
#define ERR_TRUST 1005                  // the certificate of the other side is not accepted
#define ERR_TLS 1006                    // another failure of a protected connection
#define ERR_KIND 1007                   // neither a file nor a directory
#define ERR_NAMES 1008                  // the file has several names, writing would change it at another place
#define ERR_SERVER 1009                 // the server that opens things for this process does not answer

#define FOREVER 0x7fffffffffffffff
#define PATH_AREA 1024                  // longest path of the system, its zero byte included
#define NAME_AREA 256                   // longest name in a directory: 255 bytes
#define CHUNK 0x40000000                // read and write take less than 2 GiB at once

// How a file is opened, bits; the library knows these numbers
#define OPEN_READ 1
#define OPEN_WRITE 2
#define OPEN_APPEND 4                   // every write goes to the end
#define OPEN_CREATE 8                   // made when it is missing
#define OPEN_NEW 16                     // must be missing
#define OPEN_CUT 32                     // what was in it goes away
#define OPEN_DIRECTORY 64
#define OPEN_LAST_LINK 128              // a link at the end of the path is an error, not followed
#define OPEN_NO_WAIT 256                // calls on it do not wait
#define OPEN_ANY_KIND 512               // also pipes, devices, sockets, files with several names

// Numbers of the system that the calls below take
#ifdef __ELF__
#define O_WRONLY 0x1
#define O_RDWR 0x2
#define O_CREAT 0x40
#define O_EXCL 0x80
#define O_NOCTTY 0x100
#define O_TRUNC 0x200
#define O_APPEND 0x400
#define O_NONBLOCK 0x800
#define O_DIRECTORY 0x4000
#define O_NOFOLLOW 0x8000
#define O_CLOEXEC 0x80000
#define O_SEARCH 0x204000               // O_PATH | O_DIRECTORY
#define O_RESOLVE_BENEATH 0x40000000    // these two are for rt__openat only
#define O_NOFOLLOW_ANY 0x80000000

#define AT_FDCWD -100
#define AT_SYMLINK_NOFOLLOW 0x100
#define AT_REMOVEDIR 0x200

#define F_SETFD 2
#define F_GETFL 3
#define F_SETFL 4
#define F_DUPFD_CLOEXEC 1030
#define FD_CLOEXEC 1

// What rt__stat_* fill: struct statx
#define STAT_NLINK 16
#define STAT_UID 20
#define STAT_GID 24
#define STAT_MODE 28
#define STAT_INO 32
#define STAT_SIZE 40
#define STAT_BLOCKS 48
#define STAT_ATIME 64
#define STAT_BIRTH 80
#define STAT_CTIME 96
#define STAT_MTIME 112
#define STAT_DEV 136
#define STAT_BYTES 256

#define TIOCGWINSZ 0x5413
#define TERMIOS_BYTES 72                // it needs 60
#define RLIMIT_NOFILE 7
#define MAP_RESILIENT_MEDIA 0           // Linux has nothing like it: SIGBUS, which ends the process
#define ADVICE_LATER 20                 // MADV_COLD: MADV_DONTNEED would lose what was changed privately
#define SOL_SOCKET 1
#else
#define O_WRONLY 0x1
#define O_RDWR 0x2
#define O_NONBLOCK 0x4
#define O_APPEND 0x8
#define O_NOFOLLOW 0x100
#define O_CREAT 0x200
#define O_TRUNC 0x400
#define O_EXCL 0x800
#define O_RESOLVE_BENEATH 0x1000
#define O_NOCTTY 0x20000
#define O_DIRECTORY 0x100000
#define O_CLOEXEC 0x1000000
#define O_NOFOLLOW_ANY 0x20000000
#define O_SEARCH 0x40100000

#define AT_FDCWD -2
#define AT_SYMLINK_NOFOLLOW 0x20
#define AT_REMOVEDIR 0x80

#define F_GETFL 3
#define F_SETFD 2
#define F_SETFL 4
#define F_DUPFD_CLOEXEC 67
#define FD_CLOEXEC 1

// What rt__stat_* fill: struct stat
#define STAT_DEV 0
#define STAT_MODE 4
#define STAT_NLINK 6
#define STAT_INO 8
#define STAT_UID 16
#define STAT_GID 20
#define STAT_ATIME 32
#define STAT_MTIME 48
#define STAT_CTIME 64
#define STAT_BIRTH 80
#define STAT_SIZE 96
#define STAT_BLOCKS 104
#define STAT_BYTES 144

#define TIOCGWINSZ 0x40087468
#define TERMIOS_BYTES 72
#define RLIMIT_NOFILE 8
#define MAP_RESILIENT_MEDIA 0x4000      // a page the disk cannot give reads as zeros
#define ADVICE_LATER 4                  // MADV_DONTNEED
#define SOL_SOCKET 0xffff
#endif
// What is told about a file: words of 64 bits
#define INFO_KIND 0                     // KIND_FILE...
#define INFO_SIZE 8
#define INFO_MODIFIED 16                // nanoseconds since 1970, at the limits of the type when it does not fit
#define INFO_ACCESSED 24
#define INFO_CHANGED 32
#define INFO_CREATED 40
#define INFO_ID 48                      // with INFO_DEVICE: which file it is, whatever its names are
#define INFO_DEVICE 56
#define INFO_LINKS 64
#define INFO_MODE 72                    // permission bits
#define INFO_USER 80
#define INFO_GROUP 88
#define INFO_ALLOCATED 96               // bytes on the disk
#define INFO_BYTES 104

#define FILE_OTHER 0
#define FILE_PLAIN 1
#define FILE_DIRECTORY 2
#define FILE_LINK 3
#define FILE_PIPE 4
#define FILE_SOCKET 5
#define FILE_DEVICE 6

// An address of the network: words of 64 bits
#define ADDR_FAMILY 0                   // 4 or 6
#define ADDR_PORT 8
#define ADDR_HOST 16                    // 16 bytes, of which IPv4 uses the first four
#define ADDR_SCOPE 32                   // number of the interface of a link-local address
#define ADDR_BYTES 40

// Entry of a directory for the library, words of 64 bits; the name follows, filled up to 8 bytes
#define ENTRY_KIND 0
#define ENTRY_SIZE 8
#define ENTRY_MODIFIED 16
#define ENTRY_ID 24
#define ENTRY_NAME_BYTES 32
#define ENTRY_HEAD 40
#define LIST_AREA_MIN 8192

// What rt_proc_start gets, words of 64 bits
#define START_PROGRAM 0                 // text: the path of the program, which begins with /
#define START_PROGRAM_BYTES 8
#define START_ARGS 16                   // texts (address, bytes) after the name of the program
#define START_ARGS_COUNT 24
#define START_ENV 32                    // texts NAME=value
#define START_ENV_COUNT 40              // -1 = the variables of this process
#define START_PLACE 48                  // open directory in which it starts, -1 = that of this process
#define START_IN 56                     // its descriptors 0, 1, 2: a descriptor of ours, or START_*
#define START_OUT 64
#define START_ERR 72
#define START_HOW 80                    // bit 0: a process group of its own, so that it ends with all it started

#define START_NOTHING -1                // reads as empty, what is written is lost
#define START_OURS -2                   // the one of this process with the same number
#define START_JOINED -3                 // of START_ERR: where the output goes

// What one waits for, bits
#define READY_READ 1
#define READY_WRITE 2
#define READY_END 4                     // the other side is gone, or an error
#define READY_ONCE 8                    // of a queue: tell it once
#define READY_SURE 64                   // of rt__wait_fd: also when the task was asked to end

// An event for the library, words of 64 bits
#define HAPPENED_TOKEN 0
#define HAPPENED_WHAT 8                 // READY_*, READY_WAKE, READY_SIGNAL
#define HAPPENED_COUNT 16               // bytes that wait, connections of a listener, number of signals
#define HAPPENED_WHO 24                 // the descriptor or the signal
#define HAPPENED_BYTES 32
#define QUEUE_MOST 64                   // events of one call
#define READY_WAKE 16
#define READY_SIGNAL 32

// Descriptors come from the C library as 32 bits, lengths as 64 bits. After the call of a function
// that reports a failure with -1: x0 = its result or minus errno. EINTR goes back to \again
.macro CHECKED again
    sxtw x0, w0
    CHECKED_LONG \again
.endm

.macro CHECKED_LONG again
    cmn x0, #1
    b.ne 7781f
    bl _rt__errno
    cmn x0, #EINTR
    b.eq \again
7781:
.endm

// The same for calls that are not made again
.macro CHECKED_ONCE
    sxtw x0, w0
    cmn x0, #1
    b.ne 7782f
    bl _rt__errno
7782:
.endm

// Frame of a routine with \area more bytes at sp and the registers x19..x24 saved. \area is a multiple
// of 16. FRAME_END undoes it
.macro FRAME area
    .if (\area) % 16
    .error "the area has to be a multiple of 16"
    .endif
    ENTER_6
    .if \area >= 4096
    sub sp, sp, #(\area / 4096), lsl #12
    .endif
    .if \area % 4096
    sub sp, sp, #(\area % 4096)
    .endif
.endm

.macro FRAME_END
    mov sp, x29
    LEAVE_6
.endm

.macro FRAME_10 area
    .if (\area) % 16
    .error "the area has to be a multiple of 16"
    .endif
    ENTER_10
    .if \area >= 4096
    sub sp, sp, #(\area / 4096), lsl #12
    .endif
    .if \area % 4096
    sub sp, sp, #(\area % 4096)
    .endif
.endm

.macro FRAME_10_END
    mov sp, x29
    LEAVE_10
.endm

// \out = number of the names of a file, or its volume, from what rt__stat_* has filled. \out is a number of a register.
// Changes x9..x11
.macro STAT_LINKS out, base
#ifdef __ELF__
    ldr w\out, [\base, #STAT_NLINK]
#else
    ldrh w\out, [\base, #STAT_NLINK]
#endif
.endm

.macro STAT_DEVICE out, base
#ifdef __ELF__
    ldp w9, w11, [\base, #STAT_DEV]     // major and minor number, packed as in st_dev
    and w\out, w11, #0xff
    lsr w11, w11, #8
    orr x\out, x\out, x11, lsl #20
    and w11, w9, #0xfff
    orr x\out, x\out, x11, lsl #8
    lsr w9, w9, #12
    orr x\out, x\out, x9, lsl #44
#else
    ldrsw x\out, [\base, #STAT_DEV]
#endif
.endm
