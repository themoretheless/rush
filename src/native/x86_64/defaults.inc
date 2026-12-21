// A default is a token span relative to the signature. Zero means required.
// Only a declaration's '=' token owns its end pointer. This also lets
// materialization skip the expression without parsing it a second time.
LindexDefault:
    movq %r14,%rdi
    NEXT
    movq %r14,%rdx
    subq F_PARAMS(%rbx),%rdx
    movl %edx,F_DEFAULTS(%rbx,%rcx,4)
    xorl %edx,%edx
    subq $MAX_DEPTH,%rsp
1:  movl (%r14),%eax
    testl %eax,%eax
    jz _rx_reject
    testl %edx,%edx
    jnz 2f
    cmpl $TOK_COMMA,%eax
    je 5f
    cmpl $TOK_RPAREN,%eax
    je 5f
2:  subl $TOK_LPAREN,%eax
    cmpl $(TOK_RBRACKET-TOK_LPAREN),%eax
    ja 4f
    testl $1,%eax
    jnz 3f
    cmpl $MAX_DEPTH,%edx
    jae _rx_reject
    incl %eax
    movb %al,(%rsp,%rdx)
    incl %edx
    jmp 4f
3:  decl %edx
    js _rx_reject
    cmpb %al,(%rsp,%rdx)
    jne _rx_reject
4:  NEXT
    jmp 1b
5:  addq $MAX_DEPTH,%rsp
    leaq STEP(%rdi),%rax
    cmpq %rax,%r14
    je _rx_reject
    movq %r14,8(%rdi)
    retq

// Resolve omitted arguments in declaration scope. Hide caller bindings
// while reserving their runtime slots for the lifetime of this expression.
LdefaultArg:
    // Defaults are evaluated in a separate compiler frame.
    orl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
    GUARD
    movl F_DEFAULTS(%rbx,%rcx,4),%eax
    testl %eax,%eax
    jz LargumentError
    pushq %r14
    pushq %rbp
    addq F_PARAMS(%rbx),%rax
    movq %rax,%r14
    pushq (-STEP+8)(%r14)
    movl NSLOTS(%rbp),%edx
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    callq Lframe
    movl %edx,NSLOTS(%rbp)
    callq Lexpr
    cmpl $-1,RETTYPE(%rbp)
    jne _rx_reject
    addq $FRAME_SIZE,%rsp
    popq %rax
    cmpq %rax,%r14
    jne _rx_reject
    popq %rbp
    popq %r14
    orl $CALL_BARE,CALL_FLAGS(%rsp)
    jmp Larg
