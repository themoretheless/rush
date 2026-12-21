// Compile init() and query(state,key) against the same type table. Only
// integer results can escape the query's scratch allocation lifetime.
LsessionEntries:
    xorl %ebx,%ebx
    leaq FUNCTIONS(%r13),%rdi
1:  cmpl NFNS(%r13),%ebx
    jae 4f
    cmpl $0,F_OWNER(%rdi)
    jne 3f
    movq (%rdi),%rdx
    cmpl $0x74696e69,(%rdx)
    jne 2f
    cmpb $0,4(%rdx)
    jne 3f
    movq %rdi,COMPILE_INIT(%r13)
    jmp 3f
2:  cmpl $0x72657571,(%rdx)
    jne 3f
    cmpw $0x79,4(%rdx)
    jne 3f
    movq %rdi,COMPILE_QUERY(%r13)
3:  addq $FN_SIZE,%rdi
    incl %ebx
    jmp 1b
4:  movq COMPILE_INIT(%r13),%rbx
    testq %rbx,%rbx
    jz _rx_reject
    cmpw $0,F_COUNT(%rbx)
    jne _rx_reject
    callq Lmaterialize
    movq F_ENTRY(%rbx),%rax
    movq %rax,COMPILE_INIT(%r13)
    movl F_RETURN(%rbx),%eax
    cmpl $(TYPE_LIMIT-1),%eax
    ja _rx_reject
    movq COMPILE_QUERY(%r13),%rbx
    testq %rbx,%rbx
    jz _rx_reject
    cmpw $2,F_COUNT(%rbx)
    jne _rx_reject
    testb $1,F_TYPED(%rbx)
    jz 1f
    cmpw F_TYPES(%rbx),%ax
    jne _rx_reject
1:  movw %ax,F_ACTUAL(%rbx)
    movzwl F_TYPES+2(%rbx),%eax
    testl %eax,%eax
    jz 2f
    cmpl $TY_STR,%eax
    jne _rx_reject
2:  movw %ax,F_ACTUAL+2(%rbx)
    movq %rax,COMPILE_KEY(%r13)
    callq Lmaterialize
    cmpl $TY_INT,F_RETURN(%rbx)
    jne _rx_reject
    movq F_ENTRY(%rbx),%rax
    movq %rax,COMPILE_QUERY(%r13)
    xorl %r12d,%r12d
    retq
