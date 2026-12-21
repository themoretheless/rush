// The compiler passes the immutable image table in argument seven and
// the current Rush fault boundary in argument eight. Never expose a host
// address. An opaque PC denotes a return offset in this image only.
LtraceCapture:
    callq LtraceRange
    testq %rdx,%rdx
    jz LtraceZero
    movq 8(%rsp),%r8
    movq 16(%rsp),%r9
    movl (%r8),%r10d
    subq %r10,%r8
    movq %rbp,%rsi
    movq (%rsp),%rcx
    xorl %eax,%eax
1:  subq %r8,%rcx
    cmpq %r10,%rcx
    jae 2f
    movq %rcx,(%rdi,%rax,8)
    incq %rax
    cmpq %rdx,%rax
    jae 2f
    // rbp must ascend from the current frame towards the saved return
    // slot. Stop at a worker, an enclosing lock or a debug generation.
    cmpq %rsp,%rsi
    jbe 2f
    cmpq %r9,%rsi
    jae 2f
    testb $7,%sil
    jnz 2f
    leaq 8(%rsi),%rcx
    cmpq %r9,%rcx
    jae 2f
    movq (%rcx),%rcx
    movq (%rsi),%r11
    cmpq %rsi,%r11
    jbe 2f
    movq %r11,%rsi
    jmp 1b
2:  retq

// rdi=pcs, rsi=offset, rdx=count -> rdi=first slot, rdx=bounded count.
LtraceRange:
    testq %rdx,%rdx
    jle 1f
    movq (%rdi),%rax
    subq %rsi,%rax
    jbe 1f
    cmpq %rax,%rdx
    cmovaq %rax,%rdx
    movl $64,%eax
    cmpq %rax,%rdx
    cmovaq %rax,%rdx
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    retq
1:  xorl %edx,%edx
    retq
LtraceZero:
    xorl %eax,%eax
    retq

// rax=opaque PC, r10=compiler table -> rax=innermost matching row.
// Untrusted integers participate only in comparisons, never addressing.
LtraceFind:
    testq %rax,%rax
    jz LtraceZero
    movl (%r10),%r11d
    cmpq %r11,%rax
    jae LtraceZero
    movq %rax,%r11
    movl 4(%r10),%r9d
    addq $8,%r10
    movq %r10,%rax
1:  cmpl PC_START(%r10),%r11d
    jb 2f
    cmpl PC_END(%r10),%r11d
    jae 2f
    movl PC_START(%r10),%r8d
    cmpl PC_START(%rax),%r8d
    cmovaq %r10,%rax
2:  movl PC_LEN(%r10),%r8d
    leaq PC_NAME(%r10,%r8),%r10
    decl %r9d
    jnz 1b
    retq

// symtab_lookup(pc, name, offset, capacity, line)
LtraceLookup:
    movq 8(%rsp),%r10
    pushq %r8
    movq %rdi,%rax
    callq LtraceFind
    popq %r8
    testq %rax,%rax
    jz LtraceZero
    cmpq $0,(%r8)
    je 1f
    movq BUF_DATA(%r8),%r8
    movl PC_LINE(%rax),%edi
    movq %rdi,(%r8)
1:  testq %rcx,%rcx
    jle LtraceZero
    movq (%rsi),%rdi
    subq %rdx,%rdi
    jbe LtraceZero
    cmpq %rdi,%rcx
    cmovaq %rdi,%rcx
    movl PC_LEN(%rax),%edi
    cmpq %rdi,%rcx
    cmovaq %rdi,%rcx
    movq BUF_DATA(%rsi),%rdi
    leaq (%rdi,%rdx,8),%rdi
    leaq PC_NAME(%rax),%rsi
    movq %rcx,%rax
    jmp Lwiden

// symbolicate_pcs(pcs, offset, count, out, outOffset, outCapacity).
// Build a complete line on the stack before writing any bytes to out.
LtraceFormat:
    callq LtraceRange
    testq %rdx,%rdx
    jz LtraceZero
    testq %r9,%r9
    jle LtraceZero
    movq (%rcx),%rax
    subq %r8,%rax
    jbe LtraceZero
    cmpq %rax,%r9
    cmovaq %rax,%r9
    movq BUF_DATA(%rcx),%rax
    leaq (%rax,%r8,8),%rax
    movq 8(%rsp),%r10
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %r10,%rbx
    movq %rdi,%r12
    leaq (%rdi,%rdx,8),%r13
    movq %rax,%r14
    movq %r9,%r15
    pushq %r14
    subq $(NAME_SIZE+48),%rsp
1:  cmpq %r13,%r12
    jae 8f
    movq (%r12),%rax
    addq $8,%r12
    movq %rbx,%r10
    callq LtraceFind
    testq %rax,%rax
    jz 1b
    movl $0x74612020,(%rsp)             // "  at "
    movb $32,4(%rsp)
    leaq 5(%rsp),%rdi
    leaq PC_NAME(%rax),%rsi
    movl PC_LEN(%rax),%ecx
    rep movsb
    movl PC_LINE(%rax),%eax
    testl %eax,%eax
    jz 4f
    movl $0x696c2820,(%rdi)            // " (line "
    movl $0x0020656e,4(%rdi)
    addq $7,%rdi
    leaq (NAME_SIZE+48)(%rsp),%rsi
    xorl %ecx,%ecx
    movl $10,%r8d
2:  xorl %edx,%edx
    divl %r8d
    addb $48,%dl
    decq %rsi
    movb %dl,(%rsi)
    incl %ecx
    testl %eax,%eax
    jnz 2b
    rep movsb
    movb $41,(%rdi)
    incq %rdi
4:  movb $10,(%rdi)
    leaq 1(%rdi),%rcx
    subq %rsp,%rcx
    cmpq %rcx,%r15
    jb 8f
    subq %rcx,%r15
    movq %rsp,%rsi
    movq %r14,%rdi
    leaq (%r14,%rcx,8),%r14
    callq Lwiden
    jmp 1b
8:  addq $(NAME_SIZE+48),%rsp
    popq %rax
    subq %rax,%r14
    shrq $3,%r14
    movq %r14,%rax
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
