Linvalid:
    movq $-22,%rax
    retq
LbyteError:
    movq $-1,%rax
    retq
Lfill:
    movq (%rdi),%rdx
    movq BUF_DATA(%rdi),%rdi
    movq %rsi,%rax
    movq %rdx,%rcx
    rep stosq
    movq %rdx,%rax
    retq
Lcopy:
    SPAN(%rdi,%rsi,%r8,%rax,LbyteError)
    SPAN(%rdx,%rcx,%r8,%rax,LbyteError)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq BUF_DATA(%rdx),%rdx
    leaq (%rdx,%rcx,8),%rsi
    leaq (,%r8,8),%rdx
    pushq %r8
    callq _memmove
    popq %rax
    retq
LwriteStr:
    movq (%rdx),%rax
    SPAN(%rdi,%rsi,%rax,%rcx,LbyteError)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    leaq 8(%rdx),%rsi
    movq %rax,%rcx
    rep movsq
    retq
Leq:
    cmpq (%rcx),%rdx
    jne 2f
    SPAN(%rdi,%rsi,%rdx,%rax,2f)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    leaq 8(%rcx),%rsi
    movq %rdx,%rcx
    xorl %eax,%eax
    repe cmpsq
    sete %al
    retq
2:  xorl %eax,%eax
    retq
Lcompare:
    SPAN(%rdi,%rsi,%r8,%rax,2f)
    SPAN(%rdx,%rcx,%r8,%rax,2f)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rdx),%rdx
    leaq (%rdx,%rcx,8),%rdi
    movq %r8,%rcx
    xorl %eax,%eax
    repe cmpsq
    je 1f
    sbbl %eax,%eax
    orl $1,%eax
    cltq
1:  retq
2:  movq $-2,%rax
    retq
LvalidateLE:
    SPAN(%rdi,%rsi,%rdx,%rax,2f)
    cmpq $8,%rdx
    je 1f
    cmpq $4,%rdx
    je 1f
    cmpq $2,%rdx
    jne 2f
1:  movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    clc
    retq
2:  stc
    retq
Lle:
    callq LvalidateLE
    jc LbyteError
    xorl %eax,%eax
1:  shlq $8,%rax
    orb -8(%rdi,%rdx,8),%al
    decq %rdx
    jnz 1b
    retq
LputLe:
    callq LvalidateLE
    jc LbyteError
    leaq (%rsi,%rdx),%rax
1:  movzbl %cl,%esi
    movq %rsi,(%rdi)
    shrq $8,%rcx
    addq $8,%rdi
    decq %rdx
    jnz 1b
    retq
// Reflected CRC-32 and CRC-32C, independent of optional SSE4.2.
Lcrc32:
    movl $0xedb88320,%r8d
    jmp Lcrc
Lcrc32c:
    movl $0x82f63b78,%r8d
Lcrc:
    SPAN(%rdi,%rsi,%rdx,%rax,LbyteError)
    movl %ecx,%eax
    notl %eax
    testq %rdx,%rdx
    jz 3f
    movq BUF_DATA(%rdi),%rdi
1:  xorb (%rdi,%rsi,8),%al
    movl $8,%ecx
2:  movl %eax,%r9d
    andl $1,%r9d
    negl %r9d
    andl %r8d,%r9d
    shrl %eax
    xorl %r9d,%eax
    decl %ecx
    jne 2b
    incq %rsi
    decq %rdx
    jne 1b
3:  notl %eax
    retq

// Clamp signed endpoints before deriving addresses. Search [start,end)
// in widened slots. Candidate starts leave room for the entire needle.
LfindByte:
    movzbl %cl,%eax
    xorl %r9d,%r9d
    movl $1,%r11d
    jmp LfindWindow
Lfind:
    movq (%rcx),%r11
    leaq 8(%rcx),%r9
    testq %r11,%r11
    jz LfindWindow
    movq (%r9),%rax
LfindWindow:
    xorl %r8d,%r8d
    testq %rsi,%rsi
    cmovsq %r8,%rsi
    cmpq (%rdi),%rdx
    cmovgq (%rdi),%rdx
    cmpq %rsi,%rdx
    jl LbyteError
    subq %rsi,%rdx
    subq %r11,%rdx
    jb LbyteError
    testq %r11,%r11
    jnz 1f
    movq %rsi,%rax
    retq
1:  movq BUF_DATA(%rdi),%r8
    leaq (%r8,%rsi,8),%rdi
    leaq 1(%rdx),%rcx
    decq %r11
2:  repne scasq
    jne LbyteError
    movq %r11,%rdx
    testq %rdx,%rdx
    jz 4f
3:  movq (%r9,%rdx,8),%rsi
    cmpq %rsi,-8(%rdi,%rdx,8)
    jne 5f
    decq %rdx
    jne 3b
4:  leaq -8(%rdi),%rax
    subq %r8,%rax
    shrq $3,%rax
    retq
5:  testq %rcx,%rcx
    jnz 2b
    jmp LbyteError
