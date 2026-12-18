// Standard modules are Rush source embedded in the compiler. 'use' is
// contextual at file start. This never opens a path or grants I/O.
// Entries are in reverse dependency order because we prepend declarations.
.section __TEXT,__cstring,cstring_literals
Lstd_use: .asciz "use"
Lstd_testable: .asciz "testable"
Lstd_testable_err: .asciz "rush-asm: testable use requires --test\n"
Lstd_unknown: .asciz "rush-asm: expected use math, gfx2d, gfx3d, llm, airbug, collections, json, result or linq on its own line\n"
.macro STD_MODULE
.section __TEXT,__cstring,cstring_literals
Lstd_name_$0: .asciz "$0"
.section __TEXT,__const
Lstd_begin_$0:
    .incbin "std/$0.r"
    .if $2 == 1
        .incbin "std/tensor.r"
        .incbin "std/pipe.r"
    .elseif $2 == 4
        .incbin "std/transform3.r"
        .incbin "std/mesh.r"
    .elseif $2 == 8
        .incbin "std/kv.r"
        .incbin "std/gguf.r"
    .endif
Lstd_end_$0:
    .byte 0
.section __DATA_CONST,__const
    .quad Lstd_name_$0, Lstd_begin_$0
    .long Lstd_end_$0-Lstd_begin_$0, $1, $2, $3
.endm
.section __DATA_CONST,__const
.p2align 3
Lstd_modules:
    STD_MODULE gfx3d, 5, 4, 7
    STD_MODULE gfx2d, 5, 2, 3
    STD_MODULE llm,   3, 8, 9
    STD_MODULE math,  4, 1, 1
    STD_MODULE airbug, 6, 16, 16
    STD_MODULE linq, 4, 256, 416
    STD_MODULE collections, 11, 32, 32
    STD_MODULE json, 4, 64, 64
    STD_MODULE result, 6, 128, 128
    .quad 0
.text
.p2align 2
.Lload_modules:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    mov x20, #0
    mov x26, #0                 // own module bits imported with `testable use`
    mov w27, #0                 // current statement has `testable` prefix
.Lstd_scan:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lstd_scanned
    mov w27, #0
    bl .Lcur_tok
    adrp x1, Lstd_testable@PAGE
    add x1, x1, Lstd_testable@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, .Lstd_check_use
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lstd_scanned
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Lstd_scanned
    ldr x9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, .Lstd_scanned
    adrp x1, Lstd_use@PAGE
    add x1, x1, Lstd_use@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lstd_scanned
    ldr x9, [x19, #COMP_TEST_MODE]
    cbz x9, .Lstd_testable_fail
    bl .Ladvance                // consume 'testable'
    mov w27, #1
    b .Lstd_after_use_check
.Lstd_check_use:
    bl .Lcur_tok
    adrp x1, Lstd_use@PAGE
    add x1, x1, Lstd_use@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lstd_scanned
.Lstd_after_use_check:
    bl .Lpeek_next_kind
    cmp w0, #TOK_IDENT
    b.ne .Lstd_scanned
    bl .Ladvance
    bl .Lcur_tok
    mov x21, x0
    ldr x9, [x21, #TOK_EXTRA_OFF]
    cbnz x9, .Lstd_unknown
    adrp x22, Lstd_modules@PAGE
    add x22, x22, Lstd_modules@PAGEOFF
1:
    ldr x1, [x22]
    cbz x1, .Lstd_unknown
    ldr w2, [x22, #20]
    mov x0, x21
    bl .Ltok_eq
    cbnz w0, 2f
    add x22, x22, #32
    b 1b
2:
    ldr w9, [x22, #28]
    orr w20, w20, w9
    cbz w27, 21f
    ldr w9, [x22, #24]
    orr w26, w26, w9
21:
    bl .Ladvance
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    cbz w9, .Lstd_scanned
    cmp w9, #TOK_SEMI
    b.eq .Lstd_scan
    ldr x9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, .Lstd_scan
    b .Lstd_unknown
.Lstd_scanned:
    ldr x23, [x19, #COMP_POS]
    str xzr, [x19, #COMP_POS]
    cbz x20, .Lstd_ok
    str x20, [x19, #COMP_MODULES]
    adrp x21, Lstd_modules@PAGE
    add x21, x21, Lstd_modules@PAGEOFF
.Lstd_next:
    ldr x9, [x21]
    cbz x9, .Lstd_ok
    ldr w9, [x21, #24]
    tst w20, w9
    b.eq .Lstd_skip
    ldr x0, [x21, #8]
    ldr w1, [x21, #16]
    mov x14, x0
    mov x15, x1
    cbz x1, 13f
    sub x12, x1, #1
    ldrb w13, [x0, x12]
    cbnz w13, 13f
    mov x1, x12
13:
    stp x14, x15, [sp, #-16]!
    bl _rush_comptime_expand
    ldp x14, x15, [sp], #16
    cmp x0, x14
    b.eq 14f
    ldr x9, [x19, #COMP_MOD_CT_COUNT]
    cmp x9, #16
    b.hs 15f
    add x10, x19, #COMP_MOD_CT_BUFS
    str x0, [x10, x9, lsl #3]
    add x9, x9, #1
    str x9, [x19, #COMP_MOD_CT_COUNT]
    b 15f
14:
    mov x1, x15
15:
    add x2, sp, #80
    add x3, sp, #88
    bl _rush_lex
    cbnz w0, .Lstd_fail
    // Keep the original token pointers for byte offsets in diagnostics.
    // Exclude the imported EOF, retain the single EOF in the user source.
    ldr x24, [sp, #88]
    sub x24, x24, #1
    ldr x25, [x19, #COMP_TOK_CNT]
    sub x25, x25, x23
    adds x22, x25, x24
    b.cs .Lstd_free_fail
    lsr x9, x22, #59
    cbnz x9, .Lstd_free_fail
    lsl x0, x22, #5
    bl _malloc
    cbz x0, .Lstd_free_fail
    mov x22, x0
    ldr x1, [sp, #80]
    lsl x2, x24, #5
    bl _memcpy
    add x0, x22, x24, lsl #5
    ldr x1, [x19, #COMP_TOKS]
    add x1, x1, x23, lsl #5
    lsl x2, x25, #5
    bl _memcpy
    ldr x0, [sp, #80]
    bl _free
    ldr x0, [x19, #COMP_TOKS]
    bl _free
    add x25, x25, x24
    str x22, [x19, #COMP_TOKS]
    str x25, [x19, #COMP_TOK_CNT]
    ldr x9, [x19, #COMP_USER_TOK]
    add x9, x9, x24
    str x9, [x19, #COMP_USER_TOK]
    ldr x9, [x19, #COMP_NTESTABLE_RANGES]
    cbz x9, 10f
    add x10, x19, #COMP_TESTABLE_RANGES
11:
    ldp x11, x12, [x10]
    add x11, x11, x24
    add x12, x12, x24
    stp x11, x12, [x10], #16
    subs x9, x9, #1
    b.ne 11b
10:
    ldr w9, [x21, #24]
    tst w26, w9
    b.eq 12f
    ldr x9, [x19, #COMP_NTESTABLE_RANGES]
    cmp x9, #16
    b.hs 12f
    add x10, x19, #COMP_TESTABLE_RANGES
    lsl x11, x9, #4
    add x10, x10, x11
    stp xzr, x24, [x10]
    add x9, x9, #1
    str x9, [x19, #COMP_NTESTABLE_RANGES]
12:
    mov x23, #0
.Lstd_skip:
    add x21, x21, #32
    b .Lstd_next
.Lstd_ok:
    mov w0, #0
    b .Lstd_return
.Lstd_unknown:
    mov w0, #2
    adrp x1, Lstd_unknown@PAGE
    add x1, x1, Lstd_unknown@PAGEOFF
    bl _rush_write_cstr
    b .Lstd_fail
.Lstd_testable_fail:
    mov w0, #2
    adrp x1, Lstd_testable_err@PAGE
    add x1, x1, Lstd_testable_err@PAGEOFF
    bl _rush_write_cstr
    b .Lstd_fail
.Lstd_free_fail:
    ldr x0, [sp, #80]
    bl _free
.Lstd_fail:
    mov w0, #-1
.Lstd_return:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
