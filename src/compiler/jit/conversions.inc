// =========================================================================
// Helper to ensure x0 or d0 conversion
// =========================================================================
// Module programs must not treat a mismatched scalar result as a reference.
// Apply the same integer widening used for parameters to explicit and
// implicit returns. Unannotated functions infer a consistent result type.
.Lvalidate_return:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, 0f
    sub w9, w9, #1
    tbnz w9, #14, 0f
    tbz w0, #14, 0f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lemit_auto_await
    ldp x29, x30, [sp], #16
0:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, .Lvr_after_dyn
    sub w9, w9, #1
    orr w10, w0, #TY_CONST
    cmp w10, w9
    b.ne 00f
    mov w0, w9
    b .Lvr_after_dyn
00:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x9, x0, [sp, #-16]!
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbnz w1, .Lvr_dyn_ok
    ldp x9, x0, [sp], #16
    ldp x29, x30, [sp], #16
    tbz w0, #13, .Lvr_after_dyn
    tbz w9, #13, 4f
    b .Lvr_after_dyn
.Lvr_dyn_ok:
    add sp, sp, #16
    ldp x29, x30, [sp], #16
.Lvr_after_dyn:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, 01f
    sub w9, w9, #1
    b 2f
01:
    ldr x9, [x19, #COMP_MODULES]
    ldr x10, [x19, #COMP_IS_GENERIC_FN]
    orr x11, x9, x10
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    cbz x9, 3f
    ldr w9, [x19, #COMP_FN_RET_TY]
    cbnz x11, 2f
    eor w10, w0, w9
    tst w10, #~TY_CONST         // a script may mix `let` and `mut` containers
    b.eq 3f
2:
    cmp w0, w9
    b.eq 3f
    orr w10, w0, #TY_CONST
    cmp w10, w9
    b.ne 20f
    mov w0, w9
    b 3f
20:
    cbnz w0, 21f
    cmp w9, #TY_FLOAT
    b.ne 21f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcoerce_d0
    ldp x29, x30, [sp], #16
    mov w0, #TY_FLOAT
    b 3f
21:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x9, x0, [sp, #-16]!
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbnz w1, 210f
    ldp x9, x0, [sp], #16
    ldp x29, x30, [sp], #16
    b 4f
210:
    add sp, sp, #16
    ldp x29, x30, [sp], #16
3:
    ret
4:
    ldr x10, [x19, #COMP_ERR]
    cbnz x10, 49f
    add w10, w9, #1
    str x10, [x19, #COMP_ERR_EXP_TY]
    add w10, w0, #1
    str x10, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
49:
    ret

// If w0 has TY_TASK (bit 14), emit _rush_jit_await, clear bit 14, and fmov d0, x0 if TY_FLOAT.
// Fast-path when non-Task: single tbz + ret (preserves w1, e.g. is_fmul).
.Lemit_auto_await:
    tbz w0, #14, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bic w20, w0, #TY_TASK
    adrp x0, _rush_jit_await@GOTPAGE
    ldr x0, [x0, _rush_jit_await@GOTPAGEOFF]
    bl .Lemit_call_abs
    cmp w20, #TY_FLOAT
    b.ne 2f
    EMIT 0x9E670000             // fmov d0, x0
2:
    mov w0, w20
    mov w1, #0
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

// Ensure current top value is float d0 if cur_ty==TY_INT -> emits scvtf d0, x0
.Lcoerce_d0:
    cmp w0, #TY_FLOAT
    b.eq 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    EMIT 0x9E620000
    ldp x29, x30, [sp], #16
1:
    ret

// Ensure x0 holds value as bool/int (auto-await if Task, if TY_FLOAT -> fcmp d0, #0.0; cset x0, ne)
.Lcoerce_bool_x0:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lemit_auto_await
    cmp w0, #TY_FLOAT
    b.ne 1f
    // fcmp d0, #0.0 = 0x1E602008
    EMIT 0x1E602008
    // cset x0, ne = 0x9A9F07E0
    EMIT 0x9A9F07E0
1:
    ldp x29, x30, [sp], #16
    ret
