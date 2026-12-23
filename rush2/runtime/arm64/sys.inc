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

#include "../system.inc"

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
