.section __TEXT,__cstring,cstring_literals
LbindInt: .asciz "\nlet %s=%lld;\n"
LbindFloat: .asciz "\nlet %s=%.17e;\n"
LhEval: .asciz "=> "
LjEval: .asciz "{\"event\":\"eval\",\"type\":\"%s\",\"value\":"
LevalError: .asciz "eval failed"
.text
// Build an isolated probe from declarations and the live scalar values.
// Do not re-run the suspended program's main or inherit its I/O permission.
LevalSource:
    movq DB_ARG(%rbx),%r12
    cmpb $0,(%r12)
    je LbadArgs
    cmpw $0x6e66,(%r12)
    jne 1f
    cmpb $32,2(%r12)
    je LpatchFunction
1:  movq DB_ACTIVE(%rbx),%rax
    movl DG_PREFIX(%rax),%r13d
    cmpq DB_LENGTH(%rbx),%r13
    ja LevalBad
    leaq DB_TEMP(%rbx),%rdi
    leaq DB_SOURCE(%rbx),%rsi
    movq %r13,%rcx
    rep movsb
    movq DB_SITE(%rbx),%r12
    movl DS_COUNT(%r12),%r14d
    addq $DS_LOCALS,%r12
LevalBinding:
    testl %r14d,%r14d
    jz LevalRun
    movl DBL_TYPE(%r12),%eax
    cmpl $TY_STR,%eax
    je LevalString
    cmpl $TY_FLOAT,%eax
    ja LevalAdvance
    callq Lslot
    movq (%rax),%r8
    leaq DB_TEMP(%rbx,%r13),%rdi
    movl $MAX_SOURCE,%r15d
    subq %r13,%r15
    movq %r15,%rsi
    movq DBL_NAME(%r12),%rcx
    leaq LbindInt(%rip),%rdx
    xorl %eax,%eax
    cmpl $TY_FLOAT,DBL_TYPE(%r12)
    jne 2f
    movq %r8,%rax
    shrq $52,%rax
    andl $2047,%eax
    cmpl $2047,%eax
    je LevalAdvance
    movq %r8,%xmm0
    leaq LbindFloat(%rip),%rdx
    movl $1,%eax
2:  callq _snprintf
    cmpl %r15d,%eax
    jae LevalBad
    addq %rax,%r13
LevalAdvance:
    addq $DBL_SIZE,%r12
    decl %r14d
    jmp LevalBinding
LevalString:
    // Direct string inspection never interpolates bytes into a new program.
    movq DBL_NAME(%r12),%rdi
    movq DB_ARG(%rbx),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz LevalAdvance
    callq Lslot
    movq (%rax),%r13
    movl $TY_STR,%r14d
    xorl %r12d,%r12d
    xorl %r15d,%r15d
    jmp LevalPrint
LevalRun:
    movq DB_ARG(%rbx),%rdi
    callq _strlen
    leaq 1(%r13,%rax),%rsi
    cmpq $MAX_SOURCE,%rsi
    ja LevalBad
    movq %rax,%rcx
    leaq DB_TEMP(%rbx,%r13),%rdi
    movb $10,(%rdi)
    incq %rdi
    movq DB_ARG(%rbx),%rsi
    rep movsb
    leaq DB_TEMP(%rbx),%rax
    subq %rax,%rdi
    movq %rdi,%rsi
    movq %rax,%rdi
    movl $32,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LevalBad
    movq %rax,%r12
    xorl %r15d,%r15d
    testl $(RX_TASKS|RX_MAY_FORK|RX_GROUP|RX_IO),FEATURES(%rax)
    jnz LevalReleaseBad
    testl $2,FEATURES(%rax)
    jz 1f
    callq _rx_arena
    testq %rax,%rax
    jz LevalReleaseBad
    movq %rax,%r15
    movl FEATURES(%r12),%eax
    movl %eax,ARENA_FEATURES(%r15)
1:  movq CODE(%r12),%rdi
    movq %r15,%rsi
    xorl %edx,%edx
    xorl %ecx,%ecx
    callq _rx_enter
    testq %rdx,%rdx
    jnz LevalReleaseBad
    movq %rax,%r13
    movl RESULT(%r12),%r14d
LevalPrint:
    movl %r14d,%edx
    callq Ltype
    movq %rax,%rsi
    leaq LjEval(%rip),%rdi
    leaq LhEval(%rip),%rax
    IS_JSON
    cmovzq %rax,%rdi
    callq Loutput
    movq %r13,%rsi
    movl %r14d,%edx
    cmpl $TY_STR,%edx
    jne 1f
    testq %r12,%r12
    jz 1f
    // The generated return epilogue checked the string before unwinding.
    callq LtrustedString
    jmp 2f
1:  callq Lrender
2:  leaq Lnewline(%rip),%rdi
    leaq LcloseObject(%rip),%rax
    IS_JSON
    cmovnzq %rax,%rdi
    callq Loutput
    callq LevalRelease
    jmp Lcommand
LevalReleaseBad:
    callq LevalRelease
LevalBad:
    leaq LevalError(%rip),%rsi
    jmp Lerror
LevalRelease:
    ENTER
    movq %r12,%rdi
    callq _rush_asm_free
    testq %r15,%r15
    jz 1f
    movq %r15,%rdi
    movl $ARENA_SIZE,%esi
    callq _munmap
1:  LEAVE
