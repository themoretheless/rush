// Parse `region { ... }` -> returns w0 = scalar result ty (TY_INT or TY_FLOAT)
// What it declares ends with it (.Lparse_guarded).
.Lparse_region:
    adr x9, .Lregion_body
    b .Lparse_guarded
.Lregion_body:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    bl .Ladvance                // consume 'region'
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cmp x9, #16
    b.hs .Lpr_err
    adrp x0, _rush_scoped_region_enter@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_enter@GOTPAGEOFF]
    bl .Lemit_local_call
    ldr x20, [x19, #COMP_REGION_DEPTH]
    add x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]

    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w21, #TY_INT            // tail_ty
1:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 2f
    cbz w0, 2f
    mov w22, #0
    cmp w0, #TOK_KW_LET
    cset w22, eq
    cmp w0, #TOK_KW_MUT
    b.ne 10f
    mov w22, #1
10:
    bl .Lreserve_island
    bl .Lparse_stmt
    cbnz w22, 11f
    mov w21, w0
    b 12f
11:
    mov w21, #TY_INT
12:
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 2f
    b 1b
2:
    mov w0, #TOK_RBRACE
    bl .Lexpect

    // Escape check: trailing value cannot exceed TY_FLOAT (scalars only)
    cmp w21, #TY_FLOAT
    b.hi .Lpr_escape

    // Preserve scalar return value across _rush_scoped_region_leave
    mov w0, w21
    bl .Lemit_push
    adrp x0, _rush_scoped_region_leave@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_leave@GOTPAGEOFF]
    bl .Lemit_local_call
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 3f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
3:
    bl .Lemit

    // Retire locals allocated at this region depth
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
4:
    cmp x3, x2
    b.hs 5f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w9, [x5, #LOC_MUT_OFF]
    lsr w10, w9, #8
    cmp w10, w20
    b.ne 6f
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
6:
    add x3, x3, #1
    b 4b
5:
    sub x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]
    mov w0, w21
.Lpr_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lpr_escape:
    sub x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpr_err
    ldr x9, [x19, #COMP_POS]
    cbz x9, .Lpr_err
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
.Lpr_err:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lpr_ret

// Emit w0 calls to: mov x0, x19; bl _rush_scope_leave; mov x19, x0
.Lemit_leave_scopes:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
1:
    cbz w20, 2f
    EMIT 0xAA1303E0             // mov x0, x19
    adrp x0, _rush_scope_leave@GOTPAGE
    ldr x0, [x0, _rush_scope_leave@GOTPAGEOFF]
    bl .Lemit_call_abs
    EMIT 0xAA0003F3             // mov x19, x0
    sub w20, w20, #1
    b 1b
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
