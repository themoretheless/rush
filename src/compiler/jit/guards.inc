// =========================================================================
// Compiler diagnostics and recursion guards
// =========================================================================

// Never replace the first error with a caller's position. The recursive
// compiler may finish a sibling expression before noticing a rejection.
.macro RUSH_REJECT
    str x16, [sp, #-16]!
    ldr x16, [x19, #COMP_ERR]
    cbnz x16, 99f
    ldr x16, [x19, #COMP_POS]
    add x16, x16, #1
    str x16, [x19, #COMP_ERR]
99:
    ldr x16, [sp], #16
.endm

.macro RUSH_ERR code
    str x16, [sp, #-16]!
    ldr x16, [x19, #COMP_ERR]
    cbnz x16, 99f
    ldr x16, [x19, #COMP_POS]
    add x16, x16, #1
    str x16, [x19, #COMP_ERR]
    mov x16, #\code
    str x16, [x19, #COMP_ERR_CODE]
99:
    ldr x16, [sp], #16
.endm

// Builtin signatures for .Lemit_checked_gp: SIGn(first, ..., last).
#define SIG1(a) (a)
#define SIG2(a,b) ((a) | (SIG1(b) << 4))
#define SIG3(a,b,c) ((a) | (SIG2(b,c) << 4))
#define SIG4(a,b,c,d) ((a) | (SIG3(b,c,d) << 4))
#define SIG5(a,b,c,d,e) ((a) | (SIG4(b,c,d,e) << 4))
#define SIG6(a,b,c,d,e,f) ((a) | (SIG5(b,c,d,e,f) << 4))
#define SIG7(a,b,c,d,e,f,g) ((a) | (SIG6(b,c,d,e,f,g) << 4))
#define SIG8(a,b,c,d,e,f,g,h) ((a) | (SIG7(b,c,d,e,f,g,h) << 4))
.macro LOAD_SIG value
    movz w2, #((\value) & 0xFFFF)
    movk w2, #(((\value) >> 16) & 0xFFFF), lsl #16
.endm

// Emit one fixed instruction word of generated code. Clobbers x0..x3
// like .Lemit.
.macro EMIT word
    movz w0, #(((\word) >> 16) & 0xFFFF), lsl #16
    .if ((\word) & 0xFFFF)
    movk w0, #((\word) & 0xFFFF)
    .endif
    bl .Lemit
.endm

// Opens every routine that closes a recursion cycle driven by the source
// text (expressions, statements, types, patterns, specializations). A new
// mutually recursive routine needs its own guard. Nesting depth is
// attacker-chosen, the host stack is not: below COMP_STACK_LIMIT the
// compile is abandoned with E002 instead of faulting inside the compiler.
.macro RUSH_STACK_GUARD
    stp x16, x17, [sp, #-16]!
    mov x16, sp
    ldr x17, [x19, #COMP_STACK_LIMIT]
    cmp x16, x17
    ldp x16, x17, [sp], #16
    b.lo .Lparse_too_deep
.endm
