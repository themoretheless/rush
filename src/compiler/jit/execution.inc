.globl _rush_asm_exec
_rush_asm_exec:
    cbz x0, .Lexec_err
    // Fetch all three fields in two independent loads. Only the fast path
    // needs the cached value. The program is immutable after compilation.
    ldp x2, x4, [x0, #PROG_MODE_OFF]
    ldr x3, [x0, #PROG_BYTES_OFF]
    cmp x1, #0
    ccmp x2, #EXEC_CONSTANT, #0, ne // Z = out && mode == constant
    b.ne .Lexec_code
    stp xzr, xzr, [x1, #RES_OK_OFF] // status 0, TY_INT
    stp x4, x3, [x1, #RES_VAL_OFF]
    mov w0, #0
    ret
.Lexec_code:
    cbz x1, .Lexec_err
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // prog
    mov x20, x1                 // out RushAsmResult*

    cbnz x2, .Lexec_runtime
    // No runtime calls or shared literals. The JIT only needs its own stack.
    mov x0, #0
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
.Lexec_result:
    ldp x1, x2, [x19, #PROG_RET_TY_OFF]
    stp xzr, x1, [x20, #RES_OK_OFF]
    stp x0, x2, [x20, #RES_VAL_OFF]
    mov w0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lexec_runtime:
    stp x21, x22, [sp, #-16]!
    bl _rush_asm_exec_lock
    ldp x0, x1, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 1f
    bl _rush_symtab_set
1:
    ldr x2, [x19, #PROG_MODE_OFF]
    cmp x2, #EXEC_SERIAL
    b.ne .Lexec_group
    // Reachable calls use only local helpers. Pass a null group to
    // select single-writer allocation under the same execution lock.
    mov x0, #0
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
    mov x22, x0
    b .Lexec_reset

.Lexec_group:
    sub sp, sp, #GRP_SIZE
    mov x21, sp
    mov x0, x21
    bl _rush_group_init

    mov x0, x21
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
    mov x22, x0                 // result bits

    mov x0, x21
    bl _rush_group_cancel
    mov x0, x21
    bl _rush_group_drain
    mov x0, x21
    bl _rush_group_free_tasks
    add sp, sp, #GRP_SIZE

.Lexec_reset:
    ldr x0, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 1f
    mov x0, #0
    mov x1, #0
    bl _rush_symtab_set
1:
    bl _rush_io_regions_destroy
    bl _rush_asm_arena_reset
    bl _rush_asm_exec_unlock
    mov x0, x22
    ldp x21, x22, [sp], #16
    b .Lexec_result
.Lexec_err:
    mov w0, #-1
    ret

// Static API: int rush_asm_exec_i64_many(prog, int64_t *out, size_t n).
// Only a proven immutable integer may skip execution. Keep the normal
// per-call runtime lifetime, cancellation and locking for every other
// program. A zero-length slice does not need storage.
.globl _rush_asm_exec_i64_many
_rush_asm_exec_i64_many:
    cbz x0, .Lexec_err
    ldr x3, [x0, #PROG_RET_TY_OFF]
    cbnz x3, .Lexec_err         // TY_INT == 0
    cbz x2, .Lmany_empty
    cbz x1, .Lexec_err
    lsr x3, x2, #61
    cbnz x3, .Lexec_err         // n * sizeof(int64_t) must fit
    ldp x3, x4, [x0, #PROG_MODE_OFF]
    cmp x3, #EXEC_CONSTANT
    b.ne .Lmany_run
    mov w0, #0
    b _rush_fill_i64_words
.Lmany_empty:
    mov w0, #0
    ret
.Lmany_run:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
1:
    mov x0, x19
    add x1, sp, #48             // one RushAsmResult
    bl _rush_asm_exec
    cbnz w0, 2f
    ldr x3, [sp, #(48 + RES_VAL_OFF)]
    str x3, [x20], #8
    subs x21, x21, #1
    b.ne 1b
2:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

.globl _rush_asm_free
_rush_asm_free:
    cbz x0, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #PROG_STR_HEAD_OFF]
    bl .Lfree_str_list
    ldr x0, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 10f
    bl _free
10:
    ldr x0, [x19, #PROG_CODE_OFF]
    bl .Ljit_release
    mov x0, x19
    bl _free
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

.globl _rush_asm_eval
_rush_asm_eval:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x3                 // RushAsmResult*

    mov x9, #-1
    str x9, [x19, #RES_OK_OFF]
    str xzr, [x19, #RES_TY_OFF]
    str xzr, [x19, #RES_VAL_OFF]
    str xzr, [x19, #RES_BYTES_OFF]

    bl _rush_asm_compile
    cbz x0, 1f
    mov x20, x0
    mov x1, x19
    bl _rush_asm_exec
    mov w21, w0
    mov x0, x20
    bl _rush_asm_free
    mov w0, w21
    b 2f
1:
    mov w0, #-1
2:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int rush_asm_try_constant(const RushAsmProg *prog, int64_t *out)
// A static client can bind an immutable integer once after compilation.
// A miss leaves *out unchanged. No user code runs in this query.
.globl _rush_asm_try_constant
_rush_asm_try_constant:
    cbz x0, 1f
    cbz x1, 1f
    ldp x2, x3, [x0, #PROG_MODE_OFF]
    cmp x2, #EXEC_CONSTANT
    b.ne 1f
    str x3, [x1]
    mov w0, #1
    ret
1:
    mov w0, #0
    ret
