// A function body, a block (.Lparse_body) or an expression
// (.Lparse_body_expr): its flow state is its own, and every call runs it,
// so what it declares is conditional on nothing. Returns what they return.
.Lparse_body:
    mov x9, #1
    b 0f
.Lparse_body_expr:
    mov x9, #0
0:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    ldr x10, [x19, #COMP_FLOW_EXIT]
    ldr x11, [x19, #COMP_BLOCK_PRE]
    stp x10, x11, [sp, #16]
    ldr x10, [x19, #COMP_RETYPED]
    ldr x11, [x19, #COMP_SHADOWS]
    stp x10, x11, [sp, #32]
    str xzr, [x19, #COMP_FLOW_EXIT]
    str xzr, [x19, #COMP_BLOCK_PRE]
    str xzr, [x19, #COMP_RETYPED]
    str xzr, [x19, #COMP_SHADOWS]
    cbz x9, 1f
    mov x9, #1
    bl .Lparse_block_as
    b 2f
1:
    bl .Lparse_expr
2:
    ldp x10, x11, [sp, #16]
    str x10, [x19, #COMP_FLOW_EXIT]
    str x11, [x19, #COMP_BLOCK_PRE]
    ldp x10, x11, [sp, #32]
    str x10, [x19, #COMP_RETYPED]
    str x11, [x19, #COMP_SHADOWS]
    ldp x29, x30, [sp], #48
    ret

// Parse '{ stmt* }' -> returns w0 = last stmt ty
// The paths around a block skip its declarations: they end with it, and
// COMP_BLOCK_END tells an if/else what its arm had declared.
// .Lparse_block_as with x9 = 1 is the block of .Lparse_body.
.Lparse_block:
    mov x9, #0
.Lparse_block_as:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x24, x9
    ldr x23, [x19, #COMP_FLOW_EXIT]
    ldr x22, [x19, #COMP_BLOCK_PRE]
    mov x21, #-1
    cbnz x24, 0f
    bl .Ldeclared_mask
    mov x21, x0                 // declared before the block
    str x21, [x19, #COMP_BLOCK_PRE]
0:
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
    bl .Ldeclared_mask
    str x0, [x19, #COMP_BLOCK_END]
    cbnz x24, 3f
    and x0, x0, x21
    bl .Lundeclare_outside
    str x22, [x19, #COMP_BLOCK_PRE]
    str x23, [x19, #COMP_FLOW_EXIT]
3:
    mov w0, w20
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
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
