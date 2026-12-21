// The returns of a body with a frame of its own: the main program, a task,
// the body of a parallel loop, a stage of a pipeline. Functions and lambdas
// keep the same list in the frame of their compiler.
//
// A frame of returns, RETS_SIZE bytes on the caller's stack:
#define RETS_PTR                0       // COMP_FN_RET_PATCH_PTR, COMP_FN_RET_NPATCH
#define RETS_TY                 16      // COMP_FN_RET_TY, COMP_DECL_RET
#define RETS_EXPECTED           32      // COMP_EXPECTED_TY
#define RETS_SP_WORD            40      // last word that resets sp, 0 if there is none
#define RETS_LIST               48      // MAX_RETURNS words to patch
#define RETS_SIZE               (RETS_LIST + MAX_RETURNS * 8)

// x0 = frame of returns: what follows is a body with no declared type
.Lopen_returns:
    ldr x9, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x10, [x19, #COMP_FN_RET_NPATCH]
    stp x9, x10, [x0, #RETS_PTR]
    ldr x9, [x19, #COMP_FN_RET_TY]
    ldr x10, [x19, #COMP_DECL_RET]
    stp x9, x10, [x0, #RETS_TY]
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [x0, #RETS_EXPECTED]
    add x9, x0, #RETS_LIST
    str x9, [x19, #COMP_FN_RET_PATCH_PTR]
.Lreset_returns:
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    mov x9, #TY_INT
    str x9, [x19, #COMP_FN_RET_TY]
    str xzr, [x19, #COMP_DECL_RET]
    str xzr, [x19, #COMP_EXPECTED_TY]
    ret

// x0 = frame of returns: back to the body around
.Lclose_returns:
    ldp x9, x10, [x0, #RETS_PTR]
    str x9, [x19, #COMP_FN_RET_PATCH_PTR]
    str x10, [x19, #COMP_FN_RET_NPATCH]
    ldp x9, x10, [x0, #RETS_TY]
    str x9, [x19, #COMP_FN_RET_TY]
    str x10, [x19, #COMP_DECL_RET]
    ldr x9, [x0, #RETS_EXPECTED]
    str x9, [x19, #COMP_EXPECTED_TY]
    ret

// The body ends here with a value of type w0. x1 = 1 if no path gets this
// far, so that only the returns say what the type is. -> w0 = type
.Lsettle_returns:
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    cbz x9, 1f
    cbnz x1, 2f
    b .Lvalidate_return
2:
    ldr w0, [x19, #COMP_FN_RET_TY]
1:
    ret

// Send every return of the body here
.Lland_returns:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    bl .Lcur_word
    mov x20, x0
    ldr x21, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x22, [x19, #COMP_FN_RET_NPATCH]
1:
    cbz x22, 2f
    ldr x0, [x21], #8
    mov x1, x20
    mov w2, #0
    bl .Lpatch_word
    sub x22, x22, #1
    b 1b
2:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// The same where the frame lives on: a return may leave an expression half
// done, with operands on the stack. x0 = frame of returns
.Lland_returns_inside:
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    cbz x9, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    bl .Lland_returns
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    bl .Lcur_word
    ldr x9, [x20, #RETS_SP_WORD]
    str x0, [x20, #RETS_SP_WORD]
    mov w0, w9                  // sub sp, x29, #size once the size is known,
    bl .Lemit                   // until then the word before it
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

// Set the frame size of the body: x0 = word of its `sub sp, sp, #size`,
// x1 = RETS_SP_WORD of its returns or 0
.Lpatch_frame:
    ldr x9, [x19, #COMP_SCOPE_N]
    mov x10, #2
    cmp x9, #2
    csel x9, x9, x10, hi
    lsl x9, x9, #3
    add x9, x9, #15
    and x9, x9, #~15
    movz w10, #0xD100, lsl #16
    movk w10, #0x03FF
    orr w10, w10, w9, lsl #10
    ldr x11, [x19, #COMP_CODE]
    str w10, [x11, x0, lsl #2]
    and w10, w10, #~0x40
1:
    cbz x1, 2f
    ldr w9, [x11, x1, lsl #2]
    str w10, [x11, x1, lsl #2]
    mov w1, w9
    b 1b
2:
    ret
