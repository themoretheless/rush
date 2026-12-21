// x0 = RushAsmResult, w1 = CLI flags. The JIT and standalone executables
// use the same status range and JSON framing. Strings and vectors have
// already been printed by generated code while their storage was live.
.section __TEXT,__cstring,cstring_literals
.Ls_cm_ok_pre:  .asciz "{\"ok\":true,\"result\":"
.Ls_cm_ok_post: .asciz "}\n"
.Ls_nl:         .asciz "\n"

.text
.p2align 2
.Lcli_result:
    tbz w1, #2, 1f
    ldr x9, [x0, #RES_VAL_OFF]
    cmp x9, #255
    mov w0, #1
    csel w0, w9, w0, ls
    ret
1:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov w20, w1
    ldr x9, [x19, #RES_TY_OFF]
    cmp x9, #TY_CLI_PRINTED
    b.eq 5f
    tbz w20, #12, 2f
    mov w0, #1
    adrp x1, .Ls_cm_ok_pre@PAGE
    add x1, x1, .Ls_cm_ok_pre@PAGEOFF
    bl _rush_write_cstr
2:
    mov w0, #1
    ldr x9, [x19, #RES_TY_OFF]
    cmp x9, #TY_FLOAT
    b.ne 3f
    ldr d0, [x19, #RES_VAL_OFF]
    bl _rush_write_f64
    b 4f
3:
    ldr x1, [x19, #RES_VAL_OFF]
    bl _rush_write_i64
4:
    tbz w20, #12, 5f
    adrp x1, .Ls_cm_ok_post@PAGE
    add x1, x1, .Ls_cm_ok_post@PAGEOFF
    b 6f
5:
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
6:
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
