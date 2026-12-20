// Parse `scope { ... }`: structured concurrency barrier that waits all inner spawns,
// temporarily borrows outer mut locals as deep readonly, and restores them on exit.
// What it declares ends with it (.Lparse_guarded).
.Lparse_scope:
    adr x9, .Lscope_body
    b .Lparse_guarded
.Lscope_body:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    sub sp, sp, #304
    stp x20, x21, [sp, #256]
    stp x22, x23, [sp, #272]
    str x24, [sp, #288]

    bl .Ladvance                // consume 'scope'
    ldr x9, [x19, #COMP_SCOPE_DEPTH]
    cmp x9, #16
    b.hs .Lpsc_err

    // x19 = _rush_scope_enter(x19)
    EMIT 0xAA1303E0
    adrp x0, _rush_scope_enter@GOTPAGE
    ldr x0, [x0, _rush_scope_enter@GOTPAGEOFF]
    bl .Lemit_call_abs
    EMIT 0xAA0003F3

    ldr x20, [x19, #COMP_SCOPE_DEPTH]
    add x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]

    // Snapshot LOC_TY_OFF[0..old_n-1] and temporarily propagate TY_CONST
    ldr x23, [x19, #COMP_SCOPE_N]
    mov x24, #0
1:
    cmp x24, x23
    b.hs 2f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x4, x24, #5
    add x5, x1, x4
    ldr x9, [x5, #LOC_HASH_OFF]
    ldr w10, [x5, #LOC_LEN_OFF]
    orr x9, x9, x10
    cbnz x9, 10f
    mov w9, #-1                 // retired slot sentinel
    str w9, [sp, x24, lsl #2]
    b 11f
10:
    ldr w0, [x5, #LOC_TY_OFF]
    str w0, [sp, x24, lsl #2]
    mov w1, #TY_CONST
    bl .Lpropagate_const
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x4, x24, #5
    add x5, x1, x4
    str w0, [x5, #LOC_TY_OFF]
11:
    add x24, x24, #1
    b 1b
2:

    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w21, #TY_INT            // tail_ty
3:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 4f
    cbz w0, 4f
    mov w22, #0
    cmp w0, #TOK_KW_LET
    cset w22, eq
    cmp w0, #TOK_KW_MUT
    b.ne 30f
    mov w22, #1
30:
    bl .Lreserve_island
    bl .Lparse_stmt
    cbnz w22, 31f
    mov w21, w0
    b 32f
31:
    mov w21, #TY_INT
32:
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 4f
    b 3b
4:
    mov w0, #TOK_RBRACE
    bl .Lexpect

    // Reject returning an unawaited Task out of scope
    tbnz w21, #14, .Lpsc_escape

    // Preserve tail value across x19 = _rush_scope_leave(x19)
    mov w0, w21
    bl .Lemit_push
    EMIT 0xAA1303E0
    adrp x0, _rush_scope_leave@GOTPAGE
    ldr x0, [x0, _rush_scope_leave@GOTPAGEOFF]
    bl .Lemit_call_abs
    EMIT 0xAA0003F3
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 5f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
5:
    bl .Lemit

    // Restore outer LOC_TY_OFF[0..old_n-1] and retire inner locals
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
6:
    cmp x3, x2
    b.hs 7f
    lsl x4, x3, #5
    add x5, x1, x4
    cmp x3, x23
    b.hs 60f
    ldr w9, [sp, x3, lsl #2]
    cmn w9, #1
    b.eq 60f
    str w9, [x5, #LOC_TY_OFF]
    b 61f
60:
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
61:
    add x3, x3, #1
    b 6b
7:
    sub x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]
    mov w0, w21
.Lpsc_ret:
    ldr x24, [sp, #288]
    ldp x22, x23, [sp, #272]
    ldp x20, x21, [sp, #256]
    add sp, sp, #304
    ldp x29, x30, [sp], #32
    ret
.Lpsc_escape:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    mov x3, #0
8:
    cmp x3, x23
    b.hs 9f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w9, [sp, x3, lsl #2]
    cmn w9, #1
    b.eq 80f
    str w9, [x5, #LOC_TY_OFF]
    b 81f
80:
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
81:
    add x3, x3, #1
    b 8b
9:
    sub x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpsc_err
    ldr x9, [x19, #COMP_POS]
    cbz x9, .Lpsc_err
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
.Lpsc_err:
    mov x0, #-1
    RUSH_ERR ERR_SCOPE_ESCAPE
    mov w0, #TY_INT
    b .Lpsc_ret
