// One-shot IETF ChaCha20-Poly1305 using libsodium. No key material or
// nonce generation is owned by this ABI. The final sixteen bytes are the tag.
// io_aead(open,key,nonce,aad,source,offset,n,dest) -> length or -errno
#include "defs.inc"
#include "host_lib.inc"
#ifndef RUSH_SODIUM_DYLIB
#define RUSH_SODIUM_DYLIB "/opt/homebrew/opt/libsodium/lib/libsodium.dylib"
#endif
.section __TEXT,__cstring,cstring_literals
.Laead_env:   .asciz "RUSH_SODIUM_DYLIB"
.Laead_path: .asciz RUSH_SODIUM_DYLIB
.Laead_path2: .asciz "/usr/local/opt/libsodium/lib/libsodium.dylib"
.Laead_path3: .asciz "libsodium.dylib"
.section __DATA_CONST,__const
.p2align 3
.Laead_paths:
    .quad .Laead_path
    .quad .Laead_path2
    .quad .Laead_path3
    .quad 0
.section __DATA,__bss
.p2align 3
.Laead_lib: .space 8
.section __DATA_CONST,__const
.p2align 3
.Laead_symbols:
    HOST_SYMBOL sodium_init
    HOST_SYMBOL crypto_aead_chacha20poly1305_ietf_encrypt
    HOST_SYMBOL crypto_aead_chacha20poly1305_ietf_decrypt
    .quad 0
.text
.p2align 2
.macro BLOB_ARG
    cbz $0, .Laead_bad
    cmp $0, x7
    b.eq .Laead_bad
    ldr x9, [$0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Laead_bad
.endm
.globl _rush_io_aead
_rush_io_aead:
    cbnz x19, .Laead_bad
    cmp x0, #1
    b.hi .Laead_bad
    BLOB_ARG x1
    BLOB_ARG x2
    BLOB_ARG x3
    BLOB_ARG x4
    cbz x7, .Laead_bad
    ldr x9, [x7, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Laead_bad
    ldr x9, [x1, #BUF_LEN_OFF]
    cmp x9, #32
    b.ne .Laead_bad
    ldr x9, [x2, #BUF_LEN_OFF]
    cmp x9, #12
    b.ne .Laead_bad
    ldr x9, [x4, #BUF_LEN_OFF]
    subs x9, x9, x5
    b.lo .Laead_bad
    cmp x6, x9
    b.hi .Laead_bad
    lsr x9, x6, #32
    cbnz x9, .Laead_bad
    add x9, x6, #16
    sub x9, x9, x0, lsl #5
    ldr x10, [x7, #BUF_LEN_OFF]
    cmp x9, x10
    b.hi .Laead_bad
    // Keep the ninth argument and the returned byte count on the stack.
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #96
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    str x9, [sp, #80]
    adrp x0, .Laead_env@PAGE
    add x0, x0, .Laead_env@PAGEOFF
    adrp x1, .Laead_paths@PAGE
    add x1, x1, .Laead_paths@PAGEOFF
    adrp x2, .Laead_symbols@PAGE
    add x2, x2, .Laead_symbols@PAGEOFF
    adrp x3, .Laead_lib@PAGE
    add x3, x3, .Laead_lib@PAGEOFF
    bl _rush_host_library_list
    cbnz x0, .Laead_done
    bl Lcall_sodium_init
    tbnz w0, #31, .Laead_error
    ldp x8, x9, [sp, #16]
    ldr x9, [x9, #BUF_DATA_OFF]
    str x9, [sp]
    ldp x7, x10, [sp, #32]
    ldr x7, [x7, #BUF_DATA_OFF]
    ldp x11, x12, [sp, #48]
    ldr x11, [x11, #BUF_DATA_OFF]
    add x11, x11, x12
    ldp x12, x0, [sp, #64]
    ldr x0, [x0, #BUF_DATA_OFF]
    // Empty Rush buffers have a null data pointer. Supply a valid
    // pointer for a zero-length result so open always checks the tag.
    add x1, sp, #8
    add x9, sp, #88
    cmp x0, #0
    csel x0, x9, x0, eq
    cbnz x8, .Laead_open
    mov x2, x11
    mov x3, x12
    ldp x4, x5, [x10]
    mov x6, #0
    bl Lcall_crypto_aead_chacha20poly1305_ietf_encrypt
    b .Laead_check
.Laead_open:
    mov x2, #0
    mov x3, x11
    mov x4, x12
    ldp x5, x6, [x10]
    bl Lcall_crypto_aead_chacha20poly1305_ietf_decrypt
.Laead_check:
    cbnz w0, .Laead_error
    ldr x0, [sp, #8]
    ldr x9, [sp, #80]
    cmp x0, x9
    b.eq .Laead_done
.Laead_error:
    mov x0, #-5
.Laead_done:
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
.Laead_bad:
    mov x0, #-22
    ret
