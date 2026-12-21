#include "defs.inc"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// void _rush_write_buf(int fd, const void *buf, size_t len)
.globl _rush_write_buf
_rush_write_buf:
    b _write

// void _rush_write_cstr(int fd, const char *s)
.globl _rush_write_cstr
_rush_write_cstr:
    cbz x1, .Lwc_done
    mov x9, x1
.Lwc_len:
    ldrb w10, [x9], #1
    cbnz w10, .Lwc_len
    sub x2, x9, x1
    sub x2, x2, #1
    cbz x2, .Lwc_done
    b _write
.Lwc_done:
    ret

// void _rush_write_json_str(int fd, const void *buf, size_t len)
// Writes the bytes as the inside of a JSON string: quote and backslash
// escaped, \n \r \t by name, every other control byte as \u00XX. Output
// goes out in chunks, never a system call per byte.
.globl _rush_write_json_str
_rush_write_json_str:
    cbz x1, .Lwj_ret
    cbz x2, .Lwj_ret
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    sub sp, sp, #WRITE_CHUNK_BYTES
    mov w19, w0                 // fd
    mov x20, x1                 // cursor
    add x21, x1, x2             // end
    mov x22, #0                 // bytes in the chunk
.Lwj_loop:
    cmp x20, x21
    b.hs .Lwj_flush
    ldrb w9, [x20], #1
    cmp w9, #'"'
    b.eq .Lwj_escape_self
    cmp w9, #'\\'
    b.eq .Lwj_escape_self
    cmp w9, #' '
    b.lo .Lwj_control
    strb w9, [sp, x22]
    add x22, x22, #1
    b .Lwj_check
.Lwj_control:
    mov w10, #'n'
    cmp w9, #10
    b.eq .Lwj_escape_named
    mov w10, #'r'
    cmp w9, #13
    b.eq .Lwj_escape_named
    mov w10, #'t'
    cmp w9, #9
    b.eq .Lwj_escape_named
    mov w10, #'\\'
    strb w10, [sp, x22]
    add x22, x22, #1
    mov w10, #'u'
    strb w10, [sp, x22]
    add x22, x22, #1
    mov w10, #'0'
    strb w10, [sp, x22]
    add x22, x22, #1
    strb w10, [sp, x22]
    add x22, x22, #1
    lsr w10, w9, #4             // 0 or 1 for a control byte
    add w10, w10, #'0'
    strb w10, [sp, x22]
    add x22, x22, #1
    and w10, w9, #15
    add w11, w10, #'0'
    add w12, w10, #('a' - 10)
    cmp w10, #10
    csel w10, w11, w12, lo
    strb w10, [sp, x22]
    add x22, x22, #1
    b .Lwj_check
.Lwj_escape_self:
    mov w10, w9
.Lwj_escape_named:
    mov w11, #'\\'
    strb w11, [sp, x22]
    add x22, x22, #1
    strb w10, [sp, x22]
    add x22, x22, #1
.Lwj_check:
    cmp x22, #(WRITE_CHUNK_BYTES - 8) // room for the longest escape
    b.lo .Lwj_loop
    mov w0, w19
    mov x1, sp
    mov x2, x22
    bl _write
    mov x22, #0
    b .Lwj_loop
.Lwj_flush:
    cbz x22, .Lwj_done
    mov w0, w19
    mov x1, sp
    mov x2, x22
    bl _write
.Lwj_done:
    add sp, sp, #WRITE_CHUNK_BYTES
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
.Lwj_ret:
    ret

// void _rush_write_terminal_text(int fd, const void *buf, size_t len)
// Echoes untrusted text to a terminal. A control byte could start an
// escape sequence, so each is shown as '?'; a tab is kept, which leaves
// every column where it was.
.globl _rush_write_terminal_text
_rush_write_terminal_text:
    cbz x1, .Lwt_ret
    cbz x2, .Lwt_ret
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    sub sp, sp, #WRITE_CHUNK_BYTES
    mov w19, w0                 // fd
    mov x20, x1                 // cursor
    add x21, x1, x2             // end
    mov x22, #0                 // bytes in the chunk
.Lwt_loop:
    cmp x20, x21
    b.hs .Lwt_flush
    ldrb w9, [x20], #1
    cmp w9, #9
    b.eq .Lwt_keep
    cmp w9, #' '
    b.lo .Lwt_mask
    cmp w9, #127
    b.ne .Lwt_keep
.Lwt_mask:
    mov w9, #'?'
.Lwt_keep:
    strb w9, [sp, x22]
    add x22, x22, #1
    cmp x22, #WRITE_CHUNK_BYTES
    b.lo .Lwt_loop
    mov w0, w19
    mov x1, sp
    mov x2, x22
    bl _write
    mov x22, #0
    b .Lwt_loop
.Lwt_flush:
    cbz x22, .Lwt_done
    mov w0, w19
    mov x1, sp
    mov x2, x22
    bl _write
.Lwt_done:
    add sp, sp, #WRITE_CHUNK_BYTES
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
.Lwt_ret:
    ret

// void _rush_write_u64(int fd, uint64_t val)
.globl _rush_write_u64
_rush_write_u64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x9, sp, #48
    mov x10, #10
    cbnz x1, .Lwu_loop
    mov w11, #'0'
    strb w11, [x9, #-1]!
    b .Lwu_emit
.Lwu_loop:
    udiv x11, x1, x10
    msub x12, x11, x10, x1
    add w12, w12, #'0'
    strb w12, [x9, #-1]!
    mov x1, x11
    cbnz x1, .Lwu_loop
.Lwu_emit:
    add x10, sp, #48
    sub x2, x10, x9
    mov x1, x9
    bl _write
    ldp x29, x30, [sp], #48
    ret

// void _rush_write_i64(int fd, int64_t val)
.globl _rush_write_i64
_rush_write_i64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x9, sp, #48
    mov x10, #10
    mov x13, #0                 // is_neg
    cmp x1, #0
    b.ge .Lwi_pos
    mov x13, #1
    neg x1, x1                  // safe for INT64_MIN since we loop on unsigned udiv
.Lwi_pos:
    cbnz x1, .Lwi_loop
    mov w11, #'0'
    strb w11, [x9, #-1]!
    b .Lwi_emit
.Lwi_loop:
    udiv x11, x1, x10
    msub x12, x11, x10, x1
    add w12, w12, #'0'
    strb w12, [x9, #-1]!
    mov x1, x11
    cbnz x1, .Lwi_loop
    cbz x13, .Lwi_emit
    mov w11, #'-'
    strb w11, [x9, #-1]!
.Lwi_emit:
    add x10, sp, #48
    sub x2, x10, x9
    mov x1, x9
    bl _write
    ldp x29, x30, [sp], #48
    ret

// void _rush_write_f64(int fd, double val)
.globl _rush_write_f64
_rush_write_f64:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // fd
    fmov x9, d0
    // Check NaN/Inf via exponent bits [62:52] == 0x7FF
    lsr x10, x9, #52
    and x10, x10, #0x7FF
    cmp x10, #0x7FF
    b.ne .Lwf_finite
    lsl x11, x9, #12
    cbnz x11, .Lwf_nan
    tst x9, #(1 << 63)
    b.eq .Lwf_pinf
    adrp x1, .Lstr_ninf@PAGE
    add x1, x1, .Lstr_ninf@PAGEOFF
    mov x0, x19
    bl _rush_write_cstr
    b .Lwf_done
.Lwf_pinf:
    adrp x1, .Lstr_inf@PAGE
    add x1, x1, .Lstr_inf@PAGEOFF
    mov x0, x19
    bl _rush_write_cstr
    b .Lwf_done
.Lwf_nan:
    adrp x1, .Lstr_nan@PAGE
    add x1, x1, .Lstr_nan@PAGEOFF
    mov x0, x19
    bl _rush_write_cstr
    b .Lwf_done
.Lwf_finite:
    mov x20, #0                 // is_neg
    fcmp d0, #0.0
    b.ge .Lwf_nonneg
    mov x20, #1
    fabs d0, d0
.Lwf_nonneg:
    fmov x9, d0
    ubfx x10, x9, #52, #11      // -0.0 still has its sign here
    cmp x10, #(1023 + 63)
    b.ge .Lwf_huge
    frintz d1, d0               // integer part
    fcvtzs x9, d1               // integer u64 (fits standard prints)
    fsub d2, d0, d1             // frac [0, 1)
    adrp x10, .Lconst_1e6@PAGE
    ldr d3, [x10, .Lconst_1e6@PAGEOFF]
    fmul d2, d2, d3
    frintn d2, d2
    fcvtzs x10, d2              // frac in [0..1000000]
    movz x11, #0x4240
    movk x11, #0x000F, lsl #16
    cmp x10, x11
    b.lt .Lwf_no_carry
    sub x10, x10, x11
    add x9, x9, #1
.Lwf_no_carry:
    // Single stack buffer layout: sp+32..sp+79 (48 bytes).
    // Write integer digits backwards from sp+64; optional '.' + frac forwards from sp+64.
    add x11, sp, #64            // start pointer (moves backward)
    mov x12, #10
    cbnz x9, .Lwf_iloop
    mov w13, #'0'
    strb w13, [x11, #-1]!
    b .Lwf_isign
.Lwf_iloop:
    udiv x13, x9, x12
    msub x14, x13, x12, x9
    add w14, w14, #'0'
    strb w14, [x11, #-1]!
    mov x9, x13
    cbnz x9, .Lwf_iloop
.Lwf_isign:
    cbz x20, .Lwf_frac
    mov w13, #'-'
    strb w13, [x11, #-1]!
.Lwf_frac:
    add x13, sp, #64            // end pointer
    cbz x10, .Lwf_emit
    mov w14, #'.'
    strb w14, [x13], #1
    mov x15, x13                // base of frac digits (sp+65)
    movz x16, #0x86A0
    movk x16, #0x0001, lsl #16
    mov x17, #0
.Lwf_floop:
    udiv x9, x10, x16
    msub x10, x9, x16, x10
    add w9, w9, #'0'
    strb w9, [x15, x17]
    add x17, x17, #1
    cmp w9, #'0'
    b.eq .Lwf_fzero
    add x13, x15, x17
.Lwf_fzero:
    udiv x16, x16, x12
    cmp x17, #6
    b.lt .Lwf_floop
.Lwf_emit:
    mov x0, x19
    mov x1, x11
    sub x2, x13, x11
    bl _write
.Lwf_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// 2^63 and above: a whole number written out in full. x9 = bits, x10 =
// exponent, x20 = sign. The value is kept in limbs of nine digits.
.equ HUGE_LIMBS, 36
.equ HUGE_TEXT, (HUGE_LIMBS * 4)
.equ HUGE_FRAME, (HUGE_TEXT + 336)      // 36 * 9 digits and a sign
.Lwf_huge:
    sub sp, sp, #HUGE_FRAME
    mov x11, #0
1:
    str wzr, [sp, x11, lsl #2]
    add x11, x11, #1
    cmp x11, #HUGE_LIMBS
    b.lo 1b
    and x9, x9, #0xFFFFFFFFFFFFF
    orr x9, x9, #0x10000000000000
    sub x10, x10, #(1023 + 52)  // value = x9 * 2^x10
    movz x12, #0xCA00
    movk x12, #0x3B9A, lsl #16  // 10^9
    udiv x13, x9, x12
    msub x14, x13, x12, x9
    str w14, [sp]
    str w13, [sp, #4]
2:
    // Multiply by up to 2^29 at a time: limb * 2^29 + carry fits a word
    mov x13, #29
    cmp x10, x13
    csel x13, x10, x13, lo
    sub x10, x10, x13
    mov x11, #0
    mov x14, #0                 // carry
3:
    ldr w15, [sp, x11, lsl #2]
    lsl x15, x15, x13
    add x15, x15, x14
    udiv x14, x15, x12
    msub x15, x14, x12, x15
    str w15, [sp, x11, lsl #2]
    add x11, x11, #1
    cmp x11, #HUGE_LIMBS
    b.lo 3b
    cbnz x10, 2b
    // Digits backwards from the end of the frame, then drop leading zeros
    add x16, sp, #HUGE_FRAME
    mov x1, x16
    mov x11, #0
    mov x12, #10
4:
    ldr w9, [sp, x11, lsl #2]
    mov x13, #9
5:
    udiv x14, x9, x12
    msub x15, x14, x12, x9
    add w15, w15, #'0'
    strb w15, [x1, #-1]!
    mov x9, x14
    sub x13, x13, #1
    cbnz x13, 5b
    add x11, x11, #1
    cmp x11, #HUGE_LIMBS
    b.lo 4b
6:
    ldrb w9, [x1], #1
    cmp w9, #'0'
    b.eq 6b
    sub x1, x1, #1
    cbz x20, 7f
    mov w9, #'-'
    strb w9, [x1, #-1]!
7:
    mov x0, x19
    sub x2, x16, x1
    bl _write
    add sp, sp, #HUGE_FRAME
    b .Lwf_done

// void _rush_write_hex32(int fd, uint32_t val)
.globl _rush_write_hex32
_rush_write_hex32:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    add x9, sp, #16
    mov w10, #28
    adrp x11, .Lhex_tbl@PAGE
    add x11, x11, .Lhex_tbl@PAGEOFF
.Lwh_loop:
    lsr w12, w1, w10
    and w12, w12, #0xF
    ldrb w13, [x11, x12]
    strb w13, [x9], #1
    subs w10, w10, #4
    b.ge .Lwh_loop
    add x1, sp, #16
    mov x2, #8
    bl _write
    ldp x29, x30, [sp], #32
    ret

// uint64_t _rush_now_ns(void)
.globl _rush_now_ns
_rush_now_ns:
    mov w0, #SYS_CLOCK_MONOTONIC_RAW
    b _clock_gettime_nsec_np

// char *_rush_read_file(const char *path, size_t *out_len)
.globl _rush_read_file
_rush_read_file:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x1                 // out_len
    // Non-blocking open: a FIFO with no writer fails the seek below
    // instead of hanging the compiler. Regular files are unaffected.
    mov w1, #(SYS_O_RDONLY | SYS_O_NONBLOCK)
    bl _open
    cmp w0, #0
    b.lt .Lrf_fail
    mov w20, w0                 // fd
    mov w0, w20
    mov x1, #0
    mov w2, #SYS_SEEK_END
    bl _lseek
    cmp x0, #0
    b.lt .Lrf_close_fail
    mov x21, x0                 // size
    mov w0, w20
    mov x1, #0
    mov w2, #SYS_SEEK_SET
    bl _lseek
    add x0, x21, #1
    bl _malloc
    cbz x0, .Lrf_close_fail
    mov x22, x0                 // buf
    mov x23, #0                 // total bytes read
    cbz x21, .Lrf_eof
.Lrf_read_loop:
    mov w0, w20
    add x1, x22, x23
    sub x2, x21, x23
    bl _read
    cmp x0, #0
    b.gt .Lrf_got
    b.eq .Lrf_eof
    // retry on EINTR (4)
    bl ___error
    ldr w9, [x0]
    cmp w9, #4
    b.eq .Lrf_read_loop
    b .Lrf_free_fail
.Lrf_got:
    add x23, x23, x0
    cmp x23, x21
    b.lt .Lrf_read_loop
.Lrf_eof:
    strb wzr, [x22, x23]
    cbz x19, .Lrf_ok
    str x23, [x19]
.Lrf_ok:
    mov w0, w20
    bl _close
    mov x0, x22
    b .Lrf_ret
.Lrf_free_fail:
    mov x0, x22
    bl _free
.Lrf_close_fail:
    mov w0, w20
    bl _close
.Lrf_fail:
    mov x0, #0
.Lrf_ret:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// char *_rush_read_stdin(size_t *out_len)
// Reads fd 0 until EOF (capped at 64 MiB) into a NUL-terminated malloc buffer.
.globl _rush_read_stdin
_rush_read_stdin:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x0                 // out_len
    mov x20, #4096              // cap
    mov x21, #0                 // len
    add x0, x20, #1
    bl _malloc
    cbz x0, .Lrs_fail
    mov x22, x0                 // buf
.Lrs_loop:
    sub x2, x20, x21            // avail
    cbnz x2, .Lrs_read
    // Grow buffer (cap max 64 MiB)
    movz x23, #0x0400, lsl #16  // 64 MiB
    cmp x20, x23
    b.hs .Lrs_free_fail
    lsl x20, x20, #1
    cmp x20, x23
    csel x20, x23, x20, hi
    mov x0, x22
    add x1, x20, #1
    bl _realloc
    cbz x0, .Lrs_free_fail
    mov x22, x0
    sub x2, x20, x21
.Lrs_read:
    mov w0, #0                  // stdin
    add x1, x22, x21
    bl _read
    cmp x0, #0
    b.gt .Lrs_got
    b.eq .Lrs_eof
    // retry on EINTR (4)
    bl ___error
    ldr w9, [x0]
    cmp w9, #4
    b.eq .Lrs_loop
    b .Lrs_free_fail
.Lrs_got:
    add x21, x21, x0
    b .Lrs_loop
.Lrs_eof:
    strb wzr, [x22, x21]
    cbz x19, 1f
    str x21, [x19]
1:
    mov x0, x22
    b .Lrs_ret
.Lrs_free_fail:
    mov x0, x22
    bl _free
.Lrs_fail:
    mov x0, #0
.Lrs_ret:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// static int sysctl_i32(const char *name)
.Lsysctl_i32:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str wzr, [sp, #16]
    mov x1, #4
    str x1, [sp, #24]
    add x1, sp, #16             // oldp
    add x2, sp, #24             // oldlenp
    mov x3, #0                  // newp
    mov x4, #0                  // newlen
    bl _sysctlbyname
    cbnz w0, .Lsi_zero
    ldr w0, [sp, #16]
    b .Lsi_ret
.Lsi_zero:
    mov w0, #0
.Lsi_ret:
    ldp x29, x30, [sp], #32
    ret

// void _rush_isa_report(void)
.globl _rush_isa_report
_rush_isa_report:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    // Header
    mov w0, #1
    adrp x1, .Lisa_hdr@PAGE
    add x1, x1, .Lisa_hdr@PAGEOFF
    bl _rush_write_cstr

    // CPU brand
    mov x9, #64
    str x9, [sp, #32]
    strb wzr, [sp, #40]
    adrp x0, .Lsys_brand@PAGE
    add x0, x0, .Lsys_brand@PAGEOFF
    add x1, sp, #40
    add x2, sp, #32
    mov x3, #0
    mov x4, #0
    bl _sysctlbyname
    mov w0, #1
    add x1, sp, #40
    bl _rush_write_cstr

    mov w0, #1
    adrp x1, .Lisa_nl_cores@PAGE
    add x1, x1, .Lisa_nl_cores@PAGEOFF
    bl _rush_write_cstr

    adrp x0, .Lsys_ncpu@PAGE
    add x0, x0, .Lsys_ncpu@PAGEOFF
    bl .Lsysctl_i32
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64

    mov w0, #1
    adrp x1, .Lisa_feat_neon@PAGE
    add x1, x1, .Lisa_feat_neon@PAGEOFF
    bl _rush_write_cstr
    adrp x0, .Lsys_neon@PAGE
    add x0, x0, .Lsys_neon@PAGEOFF
    bl .Lsysctl_i32
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64

    mov w0, #1
    adrp x1, .Lisa_feat_lse@PAGE
    add x1, x1, .Lisa_feat_lse@PAGEOFF
    bl _rush_write_cstr
    adrp x0, .Lsys_lse@PAGE
    add x0, x0, .Lsys_lse@PAGEOFF
    bl .Lsysctl_i32
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64

    mov w0, #1
    adrp x1, .Lisa_feat_crc@PAGE
    add x1, x1, .Lisa_feat_crc@PAGEOFF
    bl _rush_write_cstr
    adrp x0, .Lsys_crc@PAGE
    add x0, x0, .Lsys_crc@PAGEOFF
    bl .Lsysctl_i32
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64

    mov w0, #1
    adrp x1, .Lisa_feat_sme@PAGE
    add x1, x1, .Lisa_feat_sme@PAGEOFF
    bl _rush_write_cstr
    adrp x0, .Lsys_sme@PAGE
    add x0, x0, .Lsys_sme@PAGEOFF
    bl .Lsysctl_i32
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64

    mov w0, #1
    adrp x1, .Lisa_end@PAGE
    add x1, x1, .Lisa_end@PAGEOFF
    bl _rush_write_cstr

    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret

.section __TEXT,__const
.p2align 3
.Lconst_1e6:
    .double 1000000.0
.Lhex_tbl:
    .ascii "0123456789abcdef"
.Lstr_minus:
    .asciz "-"
.Lstr_dot:
    .asciz "."
.Lstr_inf:
    .asciz "inf"
.Lstr_ninf:
    .asciz "-inf"
.Lstr_nan:
    .asciz "nan"
.Lisa_hdr:
    .asciz "Rush Pure-ASM ISA Report (100% ARM64 .S)\n  cpu:        "
.Lisa_nl_cores:
    .asciz "\n  cores:      "
.Lisa_feat_neon:
    .asciz "\n  ISA:        NEON="
.Lisa_feat_lse:
    .asciz " LSE="
.Lisa_feat_crc:
    .asciz " CRC32="
.Lisa_feat_sme:
    .asciz " SME="
.Lisa_end:
    .asciz " FMA=1 MAP_JIT=1\n"
.Lsys_brand:
    .asciz "machdep.cpu.brand_string"
.Lsys_ncpu:
    .asciz "hw.ncpu"
.Lsys_neon:
    .asciz "hw.optional.neon"
.Lsys_lse:
    .asciz "hw.optional.arm.FEAT_LSE"
.Lsys_crc:
    .asciz "hw.optional.arm.FEAT_CRC32"
.Lsys_sme:
    .asciz "hw.optional.arm.FEAT_SME"

.Lstr_assert_hdr:
    .asciz "assertion failed at line "
.Lstr_colon_sp:
    .asciz ": "
.Lstr_assert_l:
    .asciz "  left:  "
.Lstr_assert_r:
    .asciz "\n  right: "
.Lstr_nl:
    .asciz "\n"
.Lstr_quote:
    .asciz "\""
.Lstr_dbg_l:
    .asciz "[line "
.Lstr_dbg_m:
    .asciz "] "
.Lstr_dbg_eq:
    .asciz " = "
.Lstr_dbg_buf0:
    .asciz "<buf len="
.Lstr_dbg_buf1:
    .asciz ">\n"
.Lstr_dbg_caret:
    .asciz "^"
.Lstr_dbg_dotdot:
    .asciz ".."
.Lstr_dbg_dotdot_eq:
    .asciz "..="
.Lstr_dbg_step0:
    .asciz ".step("
.Lstr_dbg_step1:
    .asciz ")"
.Lstr_dbg_rev:
    .asciz ".rev()"
.Lstr_dbg_null:
    .asciz "null\n"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Helper: write RushAsmStr* x0 to stderr (fd 2); w1 = 1 quotes string
.Lwrite_rush_str_stderr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov w20, w1
    cbz w20, 1f
    mov w0, #2
    adrp x1, .Lstr_quote@PAGE
    add x1, x1, .Lstr_quote@PAGEOFF
    bl _rush_write_cstr
1:
    cbz x19, 2f
    ldr x2, [x19, #STR_LEN_OFF]
    cbz x2, 2f
    mov w0, #2
    add x1, x19, #STR_DATA_OFF
    bl _rush_write_buf
2:
    cbz w20, 3f
    mov w0, #2
    adrp x1, .Lstr_quote@PAGE
    add x1, x1, .Lstr_quote@PAGEOFF
    bl _rush_write_cstr
3:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Helper: write "assertion failed at line <line>: <expr>\n" to stderr
.Lwrite_assert_hdr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // line
    mov x20, x1                 // expr str
    mov w0, #2
    adrp x1, .Lstr_assert_hdr@PAGE
    add x1, x1, .Lstr_assert_hdr@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x19
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Lstr_colon_sp@PAGE
    add x1, x1, .Lstr_colon_sp@PAGEOFF
    bl _rush_write_cstr
    mov x0, x20
    mov w1, #0
    bl .Lwrite_rush_str_stderr
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Helper: write "[line <line>] <expr> = " to stderr
.Lwrite_dbg_hdr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // line
    mov x20, x1                 // expr str
    mov w0, #2
    adrp x1, .Lstr_dbg_l@PAGE
    add x1, x1, .Lstr_dbg_l@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x19
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Lstr_dbg_m@PAGE
    add x1, x1, .Lstr_dbg_m@PAGEOFF
    bl _rush_write_cstr
    mov x0, x20
    mov w1, #0
    bl .Lwrite_rush_str_stderr
    mov w0, #2
    adrp x1, .Lstr_dbg_eq@PAGE
    add x1, x1, .Lstr_dbg_eq@PAGEOFF
    bl _rush_write_cstr
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_assert_fail
_rush_asm_assert_fail:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lwrite_assert_hdr
    mov w0, #1
    bl _exit

.section __TEXT,__cstring,cstring_literals
.Lstr_div_zero: .asciz "runtime error: integer division by zero\n"
.section __TEXT,__text,regular,pure_instructions
.p2align 2
.globl _rush_asm_div_zero
_rush_asm_div_zero:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #2
    adrp x1, .Lstr_div_zero@PAGE
    add x1, x1, .Lstr_div_zero@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    bl _exit

.globl _rush_asm_assert_eq_i64
_rush_asm_assert_eq_i64:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x1                 // lhs
    mov x20, x2                 // rhs
    mov x1, x3                  // expr
    bl .Lwrite_assert_hdr
    mov w0, #2
    adrp x1, .Lstr_assert_l@PAGE
    add x1, x1, .Lstr_assert_l@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x19
    bl _rush_write_i64
    mov w0, #2
    adrp x1, .Lstr_assert_r@PAGE
    add x1, x1, .Lstr_assert_r@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x20
    bl _rush_write_i64
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    bl _exit

.globl _rush_asm_assert_eq_f64
_rush_asm_assert_eq_f64:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp d0, d1, [sp, #16]       // [16]=rhs, [24]=lhs
    bl .Lwrite_assert_hdr
    mov w0, #2
    adrp x1, .Lstr_assert_l@PAGE
    add x1, x1, .Lstr_assert_l@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr d0, [sp, #24]
    bl _rush_write_f64
    mov w0, #2
    adrp x1, .Lstr_assert_r@PAGE
    add x1, x1, .Lstr_assert_r@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr d0, [sp, #16]
    bl _rush_write_f64
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    bl _exit

.globl _rush_asm_assert_eq_str
_rush_asm_assert_eq_str:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // line
    mov x20, x1                 // lhs
    mov x21, x2                 // rhs
    mov x22, x3                 // expr
    mov x0, x20
    mov x1, x21
    bl _rush_asm_str_eq
    cbz x0, 1f
    mov x0, #1
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
1:
    mov x0, x19
    mov x1, x22
    bl .Lwrite_assert_hdr
    mov w0, #2
    adrp x1, .Lstr_assert_l@PAGE
    add x1, x1, .Lstr_assert_l@PAGEOFF
    bl _rush_write_cstr
    mov x0, x20
    mov w1, #1
    bl .Lwrite_rush_str_stderr
    mov w0, #2
    adrp x1, .Lstr_assert_r@PAGE
    add x1, x1, .Lstr_assert_r@PAGEOFF
    bl _rush_write_cstr
    mov x0, x21
    mov w1, #1
    bl .Lwrite_rush_str_stderr
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    bl _exit

.globl _rush_asm_dbg_i64
_rush_asm_dbg_i64:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x1                 // val
    mov x1, x2                  // expr
    bl .Lwrite_dbg_hdr
    mov w0, #2
    mov x1, x19
    bl _rush_write_i64
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_dbg_f64
_rush_asm_dbg_f64:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str d0, [sp, #16]
    bl .Lwrite_dbg_hdr
    mov w0, #2
    ldr d0, [sp, #16]
    bl _rush_write_f64
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    ldr d0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_dbg_str
_rush_asm_dbg_str:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x1                 // str
    mov x1, x2                  // expr
    bl .Lwrite_dbg_hdr
    mov x0, x19
    mov w1, #1
    bl .Lwrite_rush_str_stderr
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_dbg_buf
_rush_asm_dbg_buf:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x1                 // buf
    mov x1, x2                  // expr
    bl .Lwrite_dbg_hdr
    mov w0, #2
    adrp x1, .Lstr_dbg_buf0@PAGE
    add x1, x1, .Lstr_dbg_buf0@PAGEOFF
    bl _rush_write_cstr
    mov x1, #0
    cbz x19, 1f
    ldr x1, [x19, #BUF_LEN_OFF]
1:
    mov w0, #2
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Lstr_dbg_buf1@PAGE
    add x1, x1, .Lstr_dbg_buf1@PAGEOFF
    bl _rush_write_cstr
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_dbg_range
_rush_asm_dbg_range:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x1                 // range ptr
    mov x1, x2                  // expr
    bl .Lwrite_dbg_hdr
    cbnz x19, 1f
    mov w0, #2
    adrp x1, .Lstr_dbg_null@PAGE
    add x1, x1, .Lstr_dbg_null@PAGEOFF
    bl _rush_write_cstr
    b 9f
1:
    ldp x20, x21, [x19, #RNG_START_OFF] // start, end
    ldr x22, [x19, #RNG_FLAGS_OFF] // flags
    tbnz x22, #3, 2f            // RNG_OPEN_START
    tbz x22, #1, 11f            // RNG_FROM_END_START
    mov w0, #2
    adrp x1, .Lstr_dbg_caret@PAGE
    add x1, x1, .Lstr_dbg_caret@PAGEOFF
    bl _rush_write_cstr
11:
    mov w0, #2
    mov x1, x20
    bl _rush_write_i64
2:
    tbnz x22, #0, 3f            // RNG_INCL_BIT
    adrp x1, .Lstr_dbg_dotdot@PAGE
    add x1, x1, .Lstr_dbg_dotdot@PAGEOFF
    b 31f
3:
    adrp x1, .Lstr_dbg_dotdot_eq@PAGE
    add x1, x1, .Lstr_dbg_dotdot_eq@PAGEOFF
31:
    mov w0, #2
    bl _rush_write_cstr
    tbnz x22, #4, 4f            // RNG_OPEN_END
    tbz x22, #2, 41f            // RNG_FROM_END_END
    mov w0, #2
    adrp x1, .Lstr_dbg_caret@PAGE
    add x1, x1, .Lstr_dbg_caret@PAGEOFF
    bl _rush_write_cstr
41:
    mov w0, #2
    mov x1, x21
    bl _rush_write_i64
4:
    ldr x20, [x19, #RNG_STEP_OFF]
    cmp x20, #1
    b.eq 5f
    mov w0, #2
    adrp x1, .Lstr_dbg_step0@PAGE
    add x1, x1, .Lstr_dbg_step0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x20
    bl _rush_write_i64
    mov w0, #2
    adrp x1, .Lstr_dbg_step1@PAGE
    add x1, x1, .Lstr_dbg_step1@PAGEOFF
    bl _rush_write_cstr
5:
    tbz x22, #5, 6f             // RNG_REV_BIT
    mov w0, #2
    adrp x1, .Lstr_dbg_rev@PAGE
    add x1, x1, .Lstr_dbg_rev@PAGEOFF
    bl _rush_write_cstr
6:
    mov w0, #2
    adrp x1, .Lstr_nl@PAGE
    add x1, x1, .Lstr_nl@PAGEOFF
    bl _rush_write_cstr
9:
    mov x0, x19
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
