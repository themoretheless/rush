// Optional Zstandard frames. Never allocate from a frame's size hint.
// The caller supplies a bounded destination and chooses the compression
// level. Builtins are only available to trusted single-owner --io programs.
#include "defs.inc"
#include "host_lib.inc"
#ifndef RUSH_ZSTD_DYLIB
#define RUSH_ZSTD_DYLIB "/opt/homebrew/opt/zstd/lib/libzstd.1.dylib"
#endif
.section __TEXT,__cstring,cstring_literals
.Lz_path: .asciz RUSH_ZSTD_DYLIB
.section __DATA,__bss
.p2align 3
.Lz_lib: .space 8
.section __DATA_CONST,__const
.p2align 3
.Lz_symbols:
    HOST_SYMBOL ZSTD_compress
    HOST_SYMBOL ZSTD_decompress
    HOST_SYMBOL ZSTD_decompressBound
    HOST_SYMBOL ZSTD_getFrameContentSize
    HOST_SYMBOL ZSTD_isError
    .quad 0
.text
.p2align 2
// io_zstd(op,src,start,n,dest): 0 size, 1 decode, 2..20 level 1..19, 21 decoded upper bound
.globl _rush_io_zstd
_rush_io_zstd:
    cbnz x19, .Lz_invalid
    cmp x0, #21
    b.hi .Lz_invalid
    cbz x1, .Lz_invalid
    cbz x4, .Lz_invalid
    cmp x1, x4
    b.eq .Lz_invalid
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lz_invalid
    ldr x9, [x4, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lz_invalid
    ldr x9, [x1, #BUF_LEN_OFF]
    subs x9, x9, x2
    b.lo .Lz_invalid
    cmp x3, x9
    b.hi .Lz_invalid
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    ldr x20, [x1, #BUF_DATA_OFF]
    add x20, x20, x2
    mov x21, x3
    mov x22, x4
    adrp x0, .Lz_path@PAGE
    add x0, x0, .Lz_path@PAGEOFF
    adrp x1, .Lz_symbols@PAGE
    add x1, x1, .Lz_symbols@PAGEOFF
    adrp x2, .Lz_lib@PAGE
    add x2, x2, .Lz_lib@PAGEOFF
    bl _rush_host_library
    cbnz x0, 4f
    cmp x19, #21
    b.ne 5f
    mov x0, x20
    mov x1, x21
    bl Lcall_ZSTD_decompressBound
    b 6f
5:
    cbnz x19, 1f
    mov x0, x20
    mov x1, x21
    bl Lcall_ZSTD_getFrameContentSize
6:
    tbz x0, #63, 4f
    mov x0, #-22
    b 4f
1:
    ldp x0, x1, [x22]
    mov x2, x20
    mov x3, x21
    subs w4, w19, #1
    b.eq 2f
    bl Lcall_ZSTD_compress
    b 3f
2:
    bl Lcall_ZSTD_decompress
3:
    mov x19, x0
    bl Lcall_ZSTD_isError
    mov x9, #-22
    cmp w0, #0
    csel x0, x19, x9, eq
4:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lz_invalid:
    mov x0, #-22
    ret

// Single-member gzip. The caller bounds both sides of the conversion.
// Darwin LP64 z_stream is 112 bytes. zlib also checks that at init.
// io_gzip(1,src,offset,n,dst) decodes. Modes 2..10 encode levels 1..9.
.section __TEXT,__cstring,cstring_literals
.Lgz_path: .asciz "/usr/lib/libz.1.dylib"
.section __DATA,__bss
.p2align 3
.Lgz_lib: .space 8
.section __DATA_CONST,__const
.p2align 3
.Lgz_symbols:
    HOST_SYMBOL zlibVersion
    HOST_SYMBOL inflateInit2_
    HOST_SYMBOL inflate
    HOST_SYMBOL inflateEnd
    HOST_SYMBOL deflateInit2_
    HOST_SYMBOL deflate
    HOST_SYMBOL deflateEnd
    .quad 0
.text
.p2align 2
.globl _rush_io_gzip
_rush_io_gzip:
    cbnz x19, .Lz_invalid
    sub x9, x0, #1
    cmp x9, #9
    b.hi .Lz_invalid
    cbz x1, .Lz_invalid
    cbz x4, .Lz_invalid
    cmp x1, x4
    b.eq .Lz_invalid
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lz_invalid
    ldr x9, [x4, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lz_invalid
    ldp x10, x9, [x1]
    subs x9, x9, x2
    b.lo .Lz_invalid
    cmp x3, x9
    b.hi .Lz_invalid
    add x10, x10, x2
    ldp x11, x12, [x4]
    cbz x12, .Lz_invalid
    orr x9, x3, x12
    lsr x9, x9, #32
    cbnz x9, .Lz_invalid
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    stp x10, x3, [sp, #32]
    stp xzr, x11, [sp, #48]
    stp x12, xzr, [sp, #64]
    stp xzr, xzr, [sp, #80]
    stp xzr, xzr, [sp, #96]
    stp xzr, xzr, [sp, #112]
    stp xzr, xzr, [sp, #128]
    adrp x0, .Lgz_path@PAGE
    add x0, x0, .Lgz_path@PAGEOFF
    adrp x1, .Lgz_symbols@PAGE
    add x1, x1, .Lgz_symbols@PAGEOFF
    adrp x2, .Lgz_lib@PAGE
    add x2, x2, .Lgz_lib@PAGEOFF
    bl _rush_host_library
    cbnz x0, .Lgz_exit
    bl Lcall_zlibVersion
    mov x6, x0
    add x0, sp, #32
    subs w1, w19, #1
    b.eq .Lgz_decode
    mov w2, #8
    mov w3, #31
    mov w4, #8
    mov w5, #0
    mov w7, #112
    bl Lcall_deflateInit2_
    cbnz w0, .Lgz_failed
    add x0, sp, #32
    mov w1, #4
    bl Lcall_deflate
    mov w20, w0
    add x0, sp, #32
    bl Lcall_deflateEnd
    b .Lgz_finish
.Lgz_decode:
    mov w1, #31
    mov x2, x6
    mov w3, #112
    bl Lcall_inflateInit2_
    cbnz w0, .Lgz_failed
    add x0, sp, #32
    mov w1, #4
    bl Lcall_inflate
    mov w20, w0
    add x0, sp, #32
    bl Lcall_inflateEnd
.Lgz_finish:
    cbnz w0, .Lgz_failed
    cmp w20, #1
    b.ne .Lgz_failed
    ldr w9, [sp, #40]
    cbnz w9, .Lgz_failed
    ldr x0, [sp, #72]
    b .Lgz_exit
.Lgz_failed:
    mov x0, #-22
.Lgz_exit:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #144
    ret
