// x20 points to the name token. w0 = 0 for calls, 1 for pipes, 2 for bare casts.
// Both call syntaxes share argument conversion, signature checks and returns.
.Lx_named_call:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x21, x22, [sp, #16]
    mov w21, w0
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_fn_entry
    cbz x0, .Lx_builtin
    cmp w21, #2
    b.eq .Lx_named_error
    mov x22, x0
    mov w1, w21
    bl .Lx_try_inline_call
    cbnz w0, .Lx_named_done
    mov w0, w21
    ldrh w1, [x22, #XG_FN_FLOAT_ARGS]
    bl .Lx_direct_args
    ldrh w9, [x22, #XG_FN_NPARAMS]
    cmp w0, w9
    b.ne .Lx_named_error
    cmp w0, #6
    b.hi .Lx_named_error
    x64_text .Lx_call_pre
    ldr x0, [x20, #TOK_PTR_OFF]
    ldr w1, [x20, #TOK_LEN_OFF]
    bl .Lx_putbuf
    x64_text .Lx_nl
    ldrsw x9, [x22, #XG_FN_RETSID]
    str x9, [x19, #XG_LAST_SID]
    b .Lx_named_done

.section __TEXT,__cstring,cstring_literals
.Lxb_int:   .asciz "int"
.Lxb_abs:   .asciz "abs"
.Lxb_sqrt:  .asciz "sqrt"
// Out of range saturates and NaN is zero, as fcvtzs has it on ARM64
.Lxb_trunc:
    .ascii "    movq %rax, %rcx\n    movq %rax, %xmm0\n    cvttsd2siq %xmm0, %rax\n"
    .ascii "    cmpq $1, %rax\n    jno 6f\n    ucomisd %xmm0, %xmm0\n    jnp 5f\n"
    .asciz "    xorl %eax, %eax\n    jmp 6f\n5:  sarq $63, %rcx\n    decq %rax\n    subq %rcx, %rax\n6:\n"
.Lxb_iabs:  .asciz "    cqto\n    xorq %rdx, %rax\n    subq %rdx, %rax\n"
.Lxb_fabs:  .asciz "    btrq $63, %rax\n"
.Lxb_root:  .asciz "    sqrtsd %xmm0, %xmm0\n"
.text
.p2align 2

// Check the byte length before comparing a non-NUL-terminated token.
.macro x64_builtin
    ldr w2, [x20, #TOK_LEN_OFF]
    cmp w2, #$1
    b.ne 8f
    ldr x0, [x20, #TOK_PTR_OFF]
    adrp x1, $0@PAGE
    add x1, x1, $0@PAGEOFF
    bl _memcmp
    adr x22, $2
    cbz w0, .Lx_builtin_arg
8:
.endm
.Lx_builtin:
    x64_builtin .Lxb_int, 3, .Lx_to_int
    x64_builtin .Lxf_name, 5, .Lx_to_float
    cbnz w21, .Lx_named_error
    x64_builtin .Lxb_abs, 3, .Lx_absolute
    x64_builtin .Lxb_sqrt, 4, .Lx_root
    b .Lx_named_error
.Lx_builtin_arg:
    cbnz w21, 1f
    bl .Lx_expr
1:
    cmp w21, #2
    b.eq 2f
    mov w0, #TOK_RPAREN
    bl .Lx_expect
2:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #0
    b.ge .Lx_named_error
    br x22
.Lx_to_int:
    cmp x9, #XG_F64
    b.ne .Lx_named_done
    x64_text .Lxb_trunc
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_named_done
.Lx_to_float:
    bl .Lx_promote_result
    b .Lx_named_done
.Lx_absolute:
    cmp x9, #XG_F64
    b.eq 1f
    x64_text .Lxb_iabs
    b .Lx_named_done
1:
    x64_text .Lxb_fabs
    b .Lx_named_done
.Lx_root:
    bl .Lx_promote_result
    x64_text .Lxf_return
    x64_text .Lxb_root
    x64_text .Lxf_bits
    b .Lx_named_done
.Lx_named_error:
    mov x9, #1
    str x9, [x19, #XG_ERR]
.Lx_named_done:
    ldp x21, x22, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
