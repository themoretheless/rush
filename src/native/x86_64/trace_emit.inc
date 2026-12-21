// A trace call receives a private pointer to this image's immutable table.
// Keep the patch chain inside the unfinished disp32 fields. All offsets
// are relative to the generated code, including when emitted as assembly.
LtraceArgument:
    BEGIN
    .byte 0x48,0x8d,0x05         // lea disp32(%rip), %rax
    END
    movq %r15,%rax
    subq CODE(%r13),%rax
    movl TRACE_FIXUP(%r13),%ecx
    movl %eax,TRACE_FIXUP(%r13)
    movl %ecx,%eax
    EMIT32
    BEGIN
    movq %rax,(%rsp)
    END
    retq

LtraceSeal:
    movl TRACE_FIXUP(%r13),%eax
    testl %eax,%eax
    jz 9f
    pushq %rbx
    movq CODE(%r13),%r8
1:  leaq (%r8,%rax),%rdi
    movq %r15,%rcx
    subq %rdi,%rcx
    subl $4,%ecx
    movl (%rdi),%eax
    movl %ecx,(%rdi)
    testl %eax,%eax
    jnz 1b
    // The top-level function covers the whole image. Named functions
    // may overlap their callers because bodies are emitted on first use.
    leaq 32(%r15),%rax
    cmpq LIMIT(%r13),%rax
    ja LcodeFull
    movq %r15,%r9
    movq %r15,%rax
    subq %r8,%rax
    testl $(4|RX_EMIT),FEATURES(%r13)
    jnz 6f
    movq MAP_BASE(%r13),%rcx
    movq %rax,RX_TEXT_SIZE(%rcx)
6:
    movl %eax,(%r15)
    movl $1,4(%r15)
    movl $0,8+PC_START(%r15)
    movl %eax,8+PC_END(%r15)
    movl $1,8+PC_LINE(%r15)
    movl $4,8+PC_LEN(%r15)
    movl $0x6e69616d,8+PC_NAME(%r15)   // main
    addq $(8+PC_NAME+4),%r15
    leaq FUNCTIONS(%r13),%rbx
    xorl %r10d,%r10d
2:  cmpl NFNS(%r13),%r10d
    jae 8f
    movq F_ENTRY(%rbx),%rdx
    subq %r8,%rdx
    cmpl F_CODE_END(%rbx),%edx
    jae 7f
    cmpq $MAX_CODE,%rdx
    jae 7f
    // Only compiler-owned, bounded intern rows can supply a name.
    movq (%rbx),%rsi
    movq %rsi,%rax
    movq NAME_BASE(%r13),%rcx
    subq %rcx,%rax
    cmpq $(NAME_SIZE*NAME_LIMIT),%rax
    jae 7f
    testl $(NAME_SIZE-1),%eax
    jnz 7f
    xorl %ecx,%ecx
3:  cmpb $0,(%rsi,%rcx)
    je 4f
    incl %ecx
    cmpl $NAME_SIZE,%ecx
    jb 3b
    jmp 7f
4:  testl %ecx,%ecx
    jz 7f
    leaq PC_NAME(%r15,%rcx),%rax
    cmpq LIMIT(%r13),%rax
    ja LcodeFull
    movl %edx,PC_START(%r15)
    movl F_CODE_END(%rbx),%eax
    movl %eax,PC_END(%r15)
    movl %ecx,PC_LEN(%r15)
    xorl %edx,%edx
    movq F_PARAMS(%rbx),%rax
    subq $STEP,%rax
    cmpq TOKENS(%r13),%rax
    jb 5f
    cmpq SOURCE(%r13),%rax
    jae 5f
    callq LdebugSpan
    movl 4(%rax),%edx
5:  movl %edx,PC_LINE(%r15)
    leaq PC_NAME(%r15),%rdi
    rep movsb
    movq %rdi,%r15
    incl 4(%r9)
7:  addq $FN_SIZE,%rbx
    incl %r10d
    jmp 2b
8:  popq %rbx
9:  retq
