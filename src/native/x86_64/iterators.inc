// The iterator is evaluated once and retained in an unnameable slot.
// Use normal method lookup and argument checks for the optional iter()
// and the required has_next() and next(). Continue rechecks has_next().
LforIterator:
    movl %r12d,%edx
    movl $OP_ITER,%eax
    callq LopResolve
    testq %rax,%rax
    jz 1f
    callq LopCallUnary
1:  callq LstructLayout
    leaq LforIterator(%rip),%rax
    movl $1,%edx
    callq Ldeclare
    movl %eax,%ebx
    callq Lstore
    movq %r15,8(%rsp)
    movl $OP_HAS_NEXT,%edx
    callq LiteratorCall
    testl %r12d,%r12d
    jnz _rx_reject
    callq Lfalse
    movl $0,(%rax)
    movq %rax,16(%rsp)
    movl $OP_NEXT,%edx
    callq LiteratorCall
    testl $TASK_TYPE,%r12d
    jnz _rx_reject
    jmp LforBind
LiteratorCall:
    pushq %rdx
    movl %ebx,%eax
    callq Lload
    popq %rax
    movl %r12d,%edx
    callq LopResolve
    jmp LopCallUnary
