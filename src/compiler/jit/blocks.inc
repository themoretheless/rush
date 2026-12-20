// Parse '{ stmt* }' -> returns w0 = last stmt ty
.Lparse_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w20, #TY_INT
1:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 2f
    cbz w0, 2f
    bl .Lreserve_island
    bl .Lparse_stmt
    mov w20, w0
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 2f
    b 1b
2:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    mov w0, w20
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit w0 calls to _rush_scoped_region_leave
.Lemit_leave_regions:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
1:
    cbz w20, 2f
    adrp x0, _rush_scoped_region_leave@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_leave@GOTPAGEOFF]
    bl .Lemit_local_call
    sub w20, w20, #1
    b 1b
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
