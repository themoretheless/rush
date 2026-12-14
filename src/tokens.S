// Project tools use the compiler's lexer. Export offsets, never pointers.
// Each i64 contains offset:32 | length:24 | preceding newline:1 | kind:7.
// A small output returns the required word count without partial records.
#include "defs.inc"
.text
.p2align 2
.globl _rush_io_tokens
_rush_io_tokens:
    cbz x0, Ltokens_bad
    cbz x2, Ltokens_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne Ltokens_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Ltokens_bad
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi Ltokens_bad
    lsr x9, x1, #24
    cbnz x9, Ltokens_bad
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    ldr x0, [x0, #BUF_DATA_OFF]
    stp x0, x2, [sp, #16]
    add x2, sp, #32
    add x3, sp, #40
    bl _rush_lex
    cbnz w0, Ltokens_err
    ldp x8, x9, [sp, #16]
    ldp x10, x11, [sp, #32]
    ldr x12, [x9, #BUF_LEN_OFF]
    cmp x12, x11
    b.lo Ltokens_free
    ldr x9, [x9, #BUF_DATA_OFF]
    cbz x11, Ltokens_free
1:
    ldr w12, [x10, #TOK_KIND_OFF]
    ldr w13, [x10, #TOK_LEN_OFF]
    ldr x14, [x10, #TOK_PTR_OFF]
    ldr x15, [x10, #TOK_EXTRA_OFF]
    sub x14, x14, x8
    orr x12, x12, x15, lsl #7
    orr x12, x12, x13, lsl #8
    orr x12, x12, x14, lsl #32
    str x12, [x9], #8
    add x10, x10, #TOK_SIZE
    subs x11, x11, #1
    b.ne 1b
Ltokens_free:
    ldr x0, [sp, #32]
    bl _free
    ldr x0, [sp, #40]
    ldp x29, x30, [sp], #48
    ret
Ltokens_err:
    ldp x29, x30, [sp], #48
Ltokens_bad:
    mov x0, #-1
    ret
