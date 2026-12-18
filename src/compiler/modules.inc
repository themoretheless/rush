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
.section __DATA,__data
.p2align 3
.Lstd_cache_lock:
    .long 0
.Lstd_atexit_done:
    .long 0
.p2align 3
// 9 entries * 32B: [0]=ready, [8]=toks_ptr, [16]=tok_cnt_no_eof, [24]=ct_buf
.Lstd_cache:
    .space (9 * 32)
.text
.p2align 2
// Thread-safe lazy cache for expanded & lexed std modules.
// Input: x0 = mod_idx (0..8), x1 = Lstd_modules entry*.
// Output: x0 = toks_ptr (or 0 on failure), x1 = tok_cnt (excluding EOF).
.Lstd_get_cached:
    adrp x9, .Lstd_cache@PAGE
    add x9, x9, .Lstd_cache@PAGEOFF
    add x9, x9, x0, lsl #5
    ldar x10, [x9]
    cbz x10, .Lsgc_slow
    ldp x0, x1, [x9, #8]
    ret
.Lsgc_slow:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x9
    mov x20, x1

    adrp x21, .Lstd_cache_lock@PAGE
    add x21, x21, .Lstd_cache_lock@PAGEOFF
    mov w10, #1
1:
    ldaxr w11, [x21]
    cbnz w11, 2f
    stlxr w12, w10, [x21]
    cbnz w12, 1b
    b 3f
2:
    clrex
    yield
    b 1b
3:
    ldar x10, [x19]
    cbnz x10, .Lsgc_hit_locked

    ldr x0, [x20, #8]
    ldr w1, [x20, #16]
    mov x22, x0
    mov x23, x1
    cbz x1, 4f
    sub x12, x1, #1
    ldrb w13, [x0, x12]
    cbnz w13, 4f
    mov x1, x12
4:
    bl _rush_comptime_expand
    mov x24, #0
    cmp x0, x22
    b.eq 5f
    mov x24, x0
    b 6f
5:
    mov x1, x23
6:
    add x2, sp, #64
    add x3, sp, #72
    bl _rush_lex
    cbnz w0, .Lsgc_err

    ldp x0, x1, [sp, #64]
    sub x1, x1, #1
    stp x0, x1, [x19, #8]
    str x24, [x19, #24]
    mov x10, #1
    stlr x10, [x19]
    adrp x9, .Lstd_atexit_done@PAGE
    ldr w10, [x9, .Lstd_atexit_done@PAGEOFF]
    cbnz w10, .Lsgc_unlock
    mov w10, #1
    str w10, [x9, .Lstd_atexit_done@PAGEOFF]
    adrp x0, .Lstd_cache_fini@PAGE
    add x0, x0, .Lstd_cache_fini@PAGEOFF
    mov x1, #0
    adrp x2, ___dso_handle@PAGE
    add x2, x2, ___dso_handle@PAGEOFF
    bl ___cxa_atexit

.Lsgc_hit_locked:
    ldp x0, x1, [x19, #8]
    b .Lsgc_unlock

.Lsgc_err:
    cbz x24, 7f
    mov x0, x24
    bl _free
7:
    mov x0, #0
    mov x1, #0

.Lsgc_unlock:
    stp x0, x1, [sp, #64]
    stlr wzr, [x21]
    ldp x0, x1, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

.Lstd_cache_fini:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    adrp x19, .Lstd_cache@PAGE
    add x19, x19, .Lstd_cache@PAGEOFF
    mov x20, #9
1:
    ldp x21, x0, [x19]
    cbz x21, 2f
    str xzr, [x19]
    cbz x0, 3f
    bl _free
3:
    ldr x0, [x19, #24]
    cbz x0, 4f
    bl _free
4:
    str xzr, [x19, #8]
    str xzr, [x19, #16]
    str xzr, [x19, #24]
2:
    add x19, x19, #32
    subs x20, x20, #1
    b.ne 1b
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.text
.p2align 2
.Lload_modules:
    stp x29, x30, [sp, #-320]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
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
    ldr w9, [x0, #TOK_EXTRA_OFF]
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
    ldr w9, [x21, #TOK_EXTRA_OFF]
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
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, .Lstd_scan
    b .Lstd_unknown
.Lstd_scanned:
    ldr x23, [x19, #COMP_POS]
    str xzr, [x19, #COMP_POS]
    cbz x20, .Lstd_ok
    str x20, [x19, #COMP_MODULES]
    adrp x21, Lstd_modules@PAGE
    add x21, x21, Lstd_modules@PAGEOFF
    mov x22, #0                 // mod_idx
    mov x24, #0                 // matched module count
    mov x25, #0                 // total module tokens
.Lstd_collect:
    ldr x9, [x21]
    cbz x9, .Lstd_merge
    ldr w9, [x21, #24]
    tst w20, w9
    b.eq .Lstd_collect_next
    mov x0, x22
    mov x1, x21
    bl .Lstd_get_cached
    cbz x0, .Lstd_fail
    add x10, sp, #96
    mov x11, #24
    madd x10, x24, x11, x10
    ldr w9, [x21, #24]
    str x0, [x10, #0]
    str x1, [x10, #8]
    str x9, [x10, #16]
    add x24, x24, #1
    adds x25, x25, x1
    b.cs .Lstd_fail
    lsr x12, x25, #59
    cbnz x12, .Lstd_fail
.Lstd_collect_next:
    add x21, x21, #32
    add x22, x22, #1
    b .Lstd_collect

.Lstd_merge:
    cbz x24, .Lstd_ok
    ldr x9, [x19, #COMP_TOK_CNT]
    sub x21, x9, x23            // user token count (after `use ...`)
    adds x22, x25, x21          // total token count
    b.cs .Lstd_fail
    lsr x9, x22, #59
    cbnz x9, .Lstd_fail
    lsl x0, x22, #5
    bl _malloc
    cbz x0, .Lstd_fail
    mov x27, x0                 // new_toks
    mov x28, #0                 // dst token offset
.Lstd_copy_loop:
    sub x24, x24, #1
    add x10, sp, #96
    mov x11, #24
    madd x10, x24, x11, x10
    ldp x1, x2, [x10, #0]
    mov x20, x2                 // tok_cnt
    add x0, x27, x28, lsl #5
    lsl x2, x20, #5
    bl _memcpy
    add x10, sp, #96
    mov x11, #24
    madd x10, x24, x11, x10
    ldr x9, [x10, #16]
    tst w26, w9
    b.eq 10f
    ldr x9, [x19, #COMP_NTESTABLE_RANGES]
    cmp x9, #16
    b.hs 10f
    add x10, x19, #COMP_TESTABLE_RANGES
    lsl x11, x9, #4
    add x10, x10, x11
    add x12, x28, x20
    stp x28, x12, [x10]
    add x9, x9, #1
    str x9, [x19, #COMP_NTESTABLE_RANGES]
10:
    add x28, x28, x20
    cbnz x24, .Lstd_copy_loop

    add x0, x27, x28, lsl #5
    ldr x1, [x19, #COMP_TOKS]
    add x1, x1, x23, lsl #5
    lsl x2, x21, #5
    bl _memcpy
    ldr x0, [x19, #COMP_TOKS]
    bl _free
    str x27, [x19, #COMP_TOKS]
    str x22, [x19, #COMP_TOK_CNT]
    ldr x9, [x19, #COMP_USER_TOK]
    add x9, x9, x25
    str x9, [x19, #COMP_USER_TOK]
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
.Lstd_fail:
    mov w0, #-1
.Lstd_return:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #320
    ret
