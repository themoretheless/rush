// Single-shot byte digests backed by the Darwin system library.
// Inputs and output must be different buffers. Never truncate the CC_LONG.
#include "defs.inc"
#include "lazy_imports.inc"
.text
.p2align 2
.globl _rush_io_sha256
_rush_io_sha256:
    cbnz x19, Lbad_digest
    cbz x0, Lbad_digest
    cbz x3, Lbad_digest
    cmp x0, x3
    b.eq Lbad_digest
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lbad_digest
    ldr x8, [x3, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lbad_digest
    ldr x8, [x3, #BUF_LEN_OFF]
    cmp x8, #32
    b.lo Lbad_digest
    ldr x8, [x0, #BUF_LEN_OFF]
    subs x8, x8, x1
    b.lo Lbad_digest
    cmp x8, x2
    b.lo Lbad_digest
    lsr x8, x2, #32
    cbnz x8, Lbad_digest
    ldr x0, [x0, #BUF_DATA_OFF]
    add x0, x0, x1
    mov x1, x2
    ldr x2, [x3, #BUF_DATA_OFF]
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _CC_SHA256
    ldp x29, x30, [sp], #16
    cbz x0, Lbad_digest
    mov x0, #0
    ret

.globl _rush_io_hmac256
_rush_io_hmac256:
    cbnz x19, Lbad_digest
    cbz x0, Lbad_digest
    cbz x2, Lbad_digest
    cbz x4, Lbad_digest
    cmp x0, x4
    b.eq Lbad_digest
    cmp x2, x4
    b.eq Lbad_digest
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lbad_digest
    ldr x8, [x2, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lbad_digest
    ldr x8, [x4, #BUF_ES_OFF]
    cmp x8, #1
    b.ne Lbad_digest
    ldr x8, [x0, #BUF_LEN_OFF]
    cmp x8, x1
    b.lo Lbad_digest
    ldr x8, [x2, #BUF_LEN_OFF]
    cmp x8, x3
    b.lo Lbad_digest
    ldr x8, [x4, #BUF_LEN_OFF]
    cmp x8, #32
    b.lo Lbad_digest
    ldr x5, [x4, #BUF_DATA_OFF]
    mov x4, x3
    ldr x3, [x2, #BUF_DATA_OFF]
    mov x2, x1
    ldr x1, [x0, #BUF_DATA_OFF]
    mov x0, #2                  // kCCHmacAlgSHA256
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _CCHmac
    ldp x29, x30, [sp], #16
    mov x0, #0
    ret
Lbad_digest:
    mov x0, #-22
    ret
