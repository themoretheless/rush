// Host I/O for trusted --io programs on Darwin arm64. No global current file.
// Descriptor functions return the POSIX result or a negative errno.
#include "defs.inc"
#include "lazy_imports.inc"
// Darwin sys/fcntl.h and sys/errno.h (the SDK headers also emit C types).
#define EINVAL 22
#define O_CLOEXEC 0x01000000
#define O_CREAT 0x00000200
#define O_DIRECTORY 0x00100000
#define O_EXCL 0x00000800
#define O_EXLOCK 0x00000020
#define O_NOFOLLOW 0x00000100
#define O_NONBLOCK 0x00000004
#define O_RDONLY 0x0000
#define O_RDWR 0x0002
#define O_SHLOCK 0x00000010

.section __DATA,__bss
.p2align 3
.Largc: .space 8
.Largv: .space 8
.Lsource_path: .space 8
.section __TEXT,__const
.p2align 3
.Lempty: .quad 0, 0
.text
.p2align 2
.globl _rush_io_args
_rush_io_args:
    adrp x9, .Largc@PAGE
    str x0, [x9, .Largc@PAGEOFF]
    adrp x9, .Largv@PAGE
    str x1, [x9, .Largv@PAGEOFF]
    ret

.globl _rush_io_argc
_rush_io_argc:
    adrp x9, .Largc@PAGE
    ldr x0, [x9, .Largc@PAGEOFF]
    ret

.globl _rush_io_set_source
_rush_io_set_source:
    adrp x9, .Lsource_path@PAGE
    str x0, [x9, .Lsource_path@PAGEOFF]
    ret

.globl _rush_io_source
_rush_io_source:
    adrp x9, .Lsource_path@PAGE
    ldr x0, [x9, .Lsource_path@PAGEOFF]
    cbz x0, .Lempty_string
    b .Lcopy_c_string

.globl _rush_io_arg
_rush_io_arg:
    adrp x9, .Largc@PAGE
    ldr x9, [x9, .Largc@PAGEOFF]
    cmp x0, x9
    b.hs .Lempty_string
    adrp x9, .Largv@PAGE
    ldr x9, [x9, .Largv@PAGEOFF]
    ldr x0, [x9, x0, lsl #3]
.globl _rush_copy_c_string
_rush_copy_c_string:
.Lcopy_c_string:
    stp x0, x30, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, x30, [sp], #16
    b .Lcopy_string

.globl _rush_io_string
_rush_io_string:
    cbz x0, .Lempty_string
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lempty_string
    ldr x9, [x0, #BUF_LEN_OFF]
    subs x9, x9, x1
    b.lo .Lempty_string
    cmp x2, x9
    b.hi .Lempty_string
    ldr x0, [x0, #BUF_DATA_OFF]
    add x0, x0, x1
    mov x1, x2
.Lcopy_string:
    cbz x1, .Lempty_string
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    add x0, x1, #9
    bl _rush_io_region_alloc
    cbz x0, 1f
    ldp x1, x2, [sp, #16]
    str x2, [x0], #8
    strb wzr, [x0, x2]
    bl _memcpy
    sub x0, x0, #8
    ldp x29, x30, [sp], #48
    ret
1:
    ldp x29, x30, [sp], #48
.Lempty_string:
    adrp x0, .Lempty@PAGE
    add x0, x0, .Lempty@PAGEOFF
    ret

.Linvalid:
    mov x0, #-EINVAL
    ret
.Lresult32:
    sxtw x0, w0
.Lresult:
    cmn x0, #1
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl ___error
    ldr w0, [x0]
    neg x0, x0
    ldp x29, x30, [sp], #16
1:
    ret

// Reject an embedded NUL rather than opening an unexpected path prefix.
.globl _rush_checked_path
_rush_checked_path:
.Lpath:
    cbz x0, .Linvalid
    ldr x9, [x0], #8
    cbz x9, .Linvalid
    mov x10, x0
1:
    ldrb w11, [x10], #1
    cbz w11, .Linvalid
    subs x9, x9, #1
    b.ne 1b
    ldrb w11, [x10]
    cbnz w11, .Linvalid
    ret

// Canonical name of an existing path. The returned string belongs to the
// selected region. Never expose a null or an unterminated string to the JIT.
.globl _rush_io_realpath
_rush_io_realpath:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    mov x1, #0
    bl _realpath
    cbz x0, 1f
    str x0, [sp, #16]
    bl .Lcopy_c_string
    str x0, [sp, #24]
    ldr x0, [sp, #16]
    bl _free
    ldr x0, [sp, #24]
    ldp x29, x30, [sp], #32
    ret
1:
    ldp x29, x30, [sp], #32
    b .Lempty_string

// 0 read, 1 locked read-write/create, 2 create-new, 3 shared read,
// 4 directory, 5 read-write/create, 6 exclusive lock probe (no create). Never truncate implicitly. Do not follow a final symlink.
.globl _rush_io_open
_rush_io_open:
    cmp x1, #6
    b.hi .Linvalid
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 2f
    adr x9, .Lflags
    ldr w1, [x9, x1, lsl #2]
    stp x0, x1, [sp, #16]
.Lopen_retry:
    ldp x0, x1, [sp, #16]
    mov w9, #0600
    str x9, [sp, #-16]!
    bl _open
    add sp, sp, #16
    bl .Lresult32
    cmn x0, #4
    b.eq .Lopen_retry
2:
    ldp x29, x30, [sp], #32
    ret
.Lflags:
    .long O_CLOEXEC | O_NOFOLLOW | O_RDONLY
    .long O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK
    .long O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_EXCL | O_RDWR
    .long O_CLOEXEC | O_NOFOLLOW | O_RDONLY | O_SHLOCK | O_NONBLOCK
    .long O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY | O_RDONLY
    .long O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_RDWR
    .long O_CLOEXEC | O_NOFOLLOW | O_RDONLY | O_EXLOCK | O_NONBLOCK

.globl _rush_io_mkdir
_rush_io_mkdir:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    mov w1, #0700
    bl _mkdir
    bl .Lresult32
1:
    ldp x29, x30, [sp], #16
    ret

.globl _rush_io_rename
_rush_io_rename:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    str x0, [sp, #16]
    mov x0, x1
    bl .Lpath
    tbnz x0, #63, 1f
    mov x1, x0
    ldr x0, [sp, #16]
    bl _rename
    bl .Lresult32
1:
    ldp x29, x30, [sp], #32
    ret

.macro FD_GUARD
    lsr x9, x0, #31
    cbnz x9, .Linvalid
.endm
.macro FD_CALL
    FD_GUARD
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl $0
    ldp x29, x30, [sp], #16
    b .Lresult32
.endm
.globl _rush_io_close
_rush_io_close:
    FD_CALL _close
.globl _rush_io_sync
_rush_io_sync:
    FD_CALL _fsync
.globl _rush_io_truncate
_rush_io_truncate:
    tbnz x1, #63, .Linvalid
    FD_CALL _ftruncate
.globl _rush_io_seek
_rush_io_seek:
    FD_GUARD
    cmp x2, #2
    b.hi .Linvalid
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _lseek
    ldp x29, x30, [sp], #16
    b .Lresult

// A short read/write is visible to the caller. Retry EINTR without changing
// the span. Offset and length are unsigned-checked before forming a pointer.
.globl _rush_io_pread
_rush_io_pread:
    tbnz x4, #63, .Linvalid
    mov x5, x4
    adrp x4, _pread@GOTPAGE
    ldr x4, [x4, _pread@GOTPAGEOFF]
    b .Ltransfer
.globl _rush_io_read
_rush_io_read:
    mov x5, #0
    adrp x4, _read@GOTPAGE
    ldr x4, [x4, _read@GOTPAGEOFF]
    b .Ltransfer
.globl _rush_io_write
_rush_io_write:
    mov x5, #0
    adrp x4, _write@GOTPAGE
    ldr x4, [x4, _write@GOTPAGEOFF]
.Ltransfer:
    FD_GUARD
    cbz x1, .Linvalid
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Linvalid
    ldr x9, [x1, #BUF_LEN_OFF]
    subs x9, x9, x2
    b.lo .Linvalid
    cmp x3, x9
    b.hi .Linvalid
    ldr x1, [x1, #BUF_DATA_OFF]
    add x1, x1, x2
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x3, x4, [sp, #32]
    str x5, [sp, #48]
1:
    ldp x0, x1, [sp, #16]
    ldp x2, x4, [sp, #32]
    ldr x3, [sp, #48]
    blr x4
    bl .Lresult
    cmn x0, #EINTR
    b.eq 1b
    ldp x29, x30, [sp], #64
    ret

.globl _rush_io_now_ms
_rush_io_now_ms:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #0
    bl _clock_gettime_nsec_np
    movz x1, #0x4240
    movk x1, #15, lsl #16
    udiv x0, x0, x1
    ldp x29, x30, [sp], #16
    ret

// GP helper ABI passes f64 arguments as bits. Return doubles in d0.
.globl _rush_io_bits
_rush_io_bits:
    ret
.globl _rush_io_double
_rush_io_double:
    fmov d0, x0
    ret
.globl _rush_io_bits32
_rush_io_bits32:
    fmov d0, x0
    fcvt s0, d0
    fmov w0, s0
    ret
.globl _rush_io_float32
_rush_io_float32:
    fmov s0, w0
    fcvt d0, s0
    ret
.globl _rush_io_parse
_rush_io_parse:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    cbz x0, 1f
    ldr x9, [x0], #8
    cbz x9, 1f
    add x9, x0, x9
    str x9, [sp, #24]
    add x1, sp, #16
    bl _strtod
    ldp x9, x10, [sp, #16]
    cmp x9, x10
    b.eq 2f
1:
    mov x9, #0x7FF8000000000000
    fmov d0, x9
2:
    ldp x29, x30, [sp], #32
    ret

.globl _rush_io_format
_rush_io_format:
    cbz x0, .Linvalid
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Linvalid
    ldr x9, [x0, #BUF_LEN_OFF]
    subs x9, x9, x1
    b.lo .Linvalid
    cmp x9, #32
    b.lo .Linvalid
    ldr x0, [x0, #BUF_DATA_OFF]
    add x0, x0, x1
    mov x1, #32
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    str x2, [sp, #-16]!
    adr x2, .Lfmt
    bl _snprintf
    add sp, sp, #16
    ldp x29, x30, [sp], #16
    sxtw x0, w0
    ret
.Lfmt: .asciz "%.17g"
.p2align 2
.globl _rush_io_mulhi
_rush_io_mulhi:
    umulh x0, x0, x1
    ret

.globl _rush_io_umod
_rush_io_umod:
    udiv x9, x0, x1
    msub x0, x9, x1, x0
    ret

.globl _rush_io_asin
_rush_io_asin:
    fmov d0, x0
    b _asin

.globl _rush_io_ln
_rush_io_ln:
    fmov d0, x0
    b _log

.globl _rush_io_ticks
_rush_io_ticks:
    mov w0, #4                  // CLOCK_MONOTONIC_RAW, nanoseconds
    b _clock_gettime_nsec_np

.globl _rush_io_ln32
_rush_io_ln32:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    fmov d0, x0
    fcvt s0, d0
    bl _logf
    fcvt d0, s0
    ldp x29, x30, [sp], #16
    ret

.globl _rush_io_ln1p32
_rush_io_ln1p32:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    fmov d0, x0
    fcvt s0, d0
    bl _log1pf
    fcvt d0, s0
    ldp x29, x30, [sp], #16
    ret

// io_compare(a, offset, b, offset, n) uses unsigned byte ordering.
// Bounds are checked by subtraction so negative and wrapping spans fail.
.globl _rush_io_compare
_rush_io_compare:
    cbz x0, 4f
    cbz x2, 4f
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne 4f
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #1
    b.ne 4f
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    ldp x10, x11, [x2, #BUF_DATA_OFF]
    subs x9, x9, x4
    b.lo 4f
    subs x11, x11, x4
    b.lo 4f
    cmp x1, x9
    b.hi 4f
    cmp x3, x11
    b.hi 4f
    cbz x4, 3f
    add x0, x8, x1
    add x1, x10, x3
    mov x2, x4
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _memcmp
    ldp x29, x30, [sp], #16
    cmp w0, #0
    cset x0, gt
    csinv x0, x0, xzr, ge
    ret
3:
    mov x0, #0
    ret
4:
    mov x0, #-2
    ret

.globl _rush_io_cpu_ns
_rush_io_cpu_ns:
    mov w0, #16                 // CLOCK_THREAD_CPUTIME_ID
    b _clock_gettime_nsec_np

.text
.p2align 2
.globl _rush_io_isatty
_rush_io_isatty:
    lsr x9, x0, #31
    cbnz x9, 1f
    b _isatty
1:
    mov x0, #0
    ret

.globl _rush_io_unlink
_rush_io_unlink:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    bl _unlink
    bl .Lresult32
1:
    ldp x29, x30, [sp], #16
    ret

.globl _rush_io_rmdir
_rush_io_rmdir:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    bl _rmdir
    bl .Lresult32
1:
    ldp x29, x30, [sp], #16
    ret

// Shortest significant precision that round-trips through the system
// decimal conversion. The caller chooses fixed/scientific presentation.
// (u8_buf, offset, f64) -> byte length, buffer must have 32 bytes left.
.globl _rush_io_short32
_rush_io_short32:
    mov x10, #9
    b .Lshortest
.globl _rush_io_shortest
_rush_io_shortest:
    mov x10, #17
.Lshortest:
    cbz x0, .Linvalid
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Linvalid
    ldr x9, [x0, #BUF_LEN_OFF]
    subs x9, x9, x1
    b.lo .Linvalid
    cmp x9, #32
    b.lo .Linvalid
    ldr x0, [x0, #BUF_DATA_OFF]
    add x0, x0, x1
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    mov x20, x2
    mov x21, #1
    mov x22, x10
    str x10, [sp, #64]
1:
    add x23, x21, x22
    lsr x23, x23, #1
    mov x0, x19
    mov x1, #32
    adr x2, .Lshort_fmt
    stp x23, x20, [sp, #-16]!
    bl _snprintf
    add sp, sp, #16
    mov x24, x0
    cmp x21, x22
    b.hs 3f
    mov x0, x19
    mov x1, #0
    ldr x9, [sp, #64]
    cmp x9, #9
    b.ne 4f
    bl _strtof
    fcvt d0, s0
    b 5f
4:
    bl _strtod
5:
    fmov x9, d0
    cmp x9, x20
    b.ne 2f
    mov x22, x23
    b 1b
2:
    add x21, x23, #1
    b 1b
3:
    sxtw x0, w24
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Lshort_fmt: .asciz "%.*g"
.p2align 2

// Directory records are [d_type:u8, name:NUL-terminated]. No DIR* or
// struct stat pointer escapes into generated code. Darwin arm64 offsets.
.text
.p2align 2
.globl _rush_io_listdir
_rush_io_listdir:
    cbz x1, .Linvalid
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Linvalid
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    ldr x19, [x1, #BUF_DATA_OFF]
    ldr x20, [x1, #BUF_LEN_OFF]
    mov x1, #4
    bl _rush_io_open
    tbnz x0, #63, 6f
    mov x21, x0
    bl _fdopendir
    cbnz x0, 1f
    mov x0, #-1
    bl .Lresult
    mov x22, x0
    mov x0, x21
    bl _close
    mov x0, x22
    b 6f
1:
    mov x21, x0
    mov x22, #0
    bl ___error
    mov x23, x0
2:
    str wzr, [x23]
    mov x0, x21
    bl _readdir
    cbz x0, 4f
    ldrh w24, [x0, #18]
    ldrb w9, [x0, #20]
    add x1, x0, #21
    cmp x24, #2
    b.hi 3f
    ldrb w10, [x1]
    cmp w10, #46
    b.ne 3f
    cmp x24, #1
    b.eq 2b
    ldrb w10, [x1, #1]
    cmp w10, #46
    b.eq 2b
3:
    add x24, x24, #2
    sub x10, x20, x22
    cmp x24, x10
    b.hi 7f
    add x0, x19, x22
    strb w9, [x0], #1
    sub x2, x24, #1
    bl _memcpy
    add x22, x22, x24
    b 2b
4:
    ldr w9, [x23]
    cbz w9, 5f
    neg x22, x9
5:
    mov x0, x21
    bl _closedir
    cbnz w0, 8f
    mov x0, x22
6:
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x29, x30, [sp], #80
    ret
7:
    mov x22, #-34               // ERANGE, retry with more capacity
    b 5b
8:
    bl .Lresult32
    b 6b

// io_stat(path, 0=size, 1=mode, 2=mtime seconds, 3=inode). lstat
// deliberately reports a final symlink itself.
.globl _rush_io_stat
_rush_io_stat:
    cmp x1, #3
    b.hi .Linvalid
    stp x29, x30, [sp, #-176]!
    mov x29, sp
    str x1, [sp, #16]
    bl .Lpath
    tbnz x0, #63, 3f
    add x1, sp, #32
    bl _lstat
    cbnz w0, 2f
    ldr x9, [sp, #16]
    ldr x0, [sp, #128]
    cbz x9, 3f
    ldrh w0, [sp, #36]
    cmp x9, #1
    b.eq 3f
    ldr x0, [sp, #80]
    cmp x9, #2
    b.eq 3f
    ldr x0, [sp, #40]
    b 3f
2:
    bl .Lresult32
3:
    ldp x29, x30, [sp], #176
    ret

// As with io_arg, return a region-owned copy. Missing or invalid names
// produce the empty string.
.globl _rush_io_env
_rush_io_env:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lpath
    tbnz x0, #63, 1f
    bl _getenv
    cbz x0, 1f
    str x0, [sp, #16]
    bl _strlen
    mov x1, x0
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    b .Lcopy_string
1:
    ldp x29, x30, [sp], #32
    b .Lempty_string

// Fresh process-local identity, independent of wall time, address reuse
// and the resolution of the host monotonic clock. Zero stays reserved.
.section __DATA,__bss
.p2align 3
.Lserial_counter: .space 8
.text
.p2align 2
.globl _rush_io_serial
_rush_io_serial:
    adrp x8, .Lserial_counter@PAGE
    add x8, x8, .Lserial_counter@PAGEOFF
    mov x9, #1
1:
    ldadd x9, x0, [x8]
    adds x0, x0, #1
    b.eq 1b
    ret
