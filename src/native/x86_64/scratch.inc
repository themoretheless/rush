// Mark direct calls whose temporary references cannot escape through
// their result, a parameter or a descendant call. Flat numeric buffers
// can export numbers only. Recursion sees the provisional zero flag.
LclassifyScratch:
    testl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
    jnz 3f
    cmpl $0,F_SCOPED(%rbx)
    jne 3f
    cmpw $0,F_TASKS(%rbx)
    jne 3f
    cmpb $0,F_LAMBDA(%rbx)
    jne 3f
    cmpl $TY_FLOAT,F_RETURN(%rbx)
    ja 3f
    movzwl F_COUNT(%rbx),%ecx
1:  decl %ecx
    js 2f
    movzwl F_ACTUAL(%rbx,%rcx,2),%eax
    cmpl $TY_FLOAT,%eax
    jbe 1b
    cmpl $TY_F32_BUF,%eax
    je 1b
    cmpl $TY_I64_BUF,%eax
    jb 3f
    cmpl $TY_STR,%eax
    jbe 1b
    jmp 3f
2:  movl FRAME_SCRATCH(%rbp),%eax
    orl $SCRATCH_SAFE,%eax
    movl %eax,F_SCRATCH(%rbx)
3:  retq

// Save the cursor after evaluating all arguments. One unbound slot
// suffices until return, when the ordinary region rewind clears the data.
LscratchCall:
    testl $(4|RX_LOCAL|RX_MAY_FORK|RX_TRACK|RX_LEASE|RX_DEBUG|RX_LOCKED),FEATURES(%r13)
    jnz LemitCall
    cmpq $0,REGIONS(%rbp)
    jne LemitCall
    movl NSLOTS(%rbp),%eax
    cmpl $64,%eax
    jae LemitCall
    BEGIN
    movq -ARENA_SIZE(%r9),%rax
    .byte 0x48,0x89,0x85
    END
    callq Lslot
    callq LemitCall
    movl NSLOTS(%rbp),%eax
    BEGIN
    movq %rax,%r8
    .byte 0x48,0x8b,0x85
    END
    callq Lslot
    jmp LclearSuffix
