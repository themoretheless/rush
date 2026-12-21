// Convert widened bytes in unused arena space. NSString copies those
// bytes synchronously. Never hand user-provided paths to the loader.
LmtString:
    pushq %rbx
    movq (%rdi),%rbx
    movq ARENA_BOUND(%r15),%rax
    subq (%r15),%rax
    cmpq %rbx,%rax
    jb 1f
    leaq 8(%rdi),%rsi
    movq (%r15),%rdi
    movq %rbx,%rcx
    callq Lnarrow
    leaq LmtStringClass(%rip),%rdi
    MT_CALL(objc_getClass)
    movq %rax,%rdi
    MT_SEND(alloc)
    movq %rax,%rdi
    movq (%r15),%rdx
    movq %rbx,%rcx
    movl $4,%r8d
    MT_SEND(string)
    // Arena allocations expect a zero-filled suffix, even on an
    // unsuccessful conversion. Wipe the temporary source in place.
    movq %rax,%rdx
    movq (%r15),%rdi
    movq %rbx,%rcx
    xorl %eax,%eax
    rep stosb
    movq %rdx,%rax
    popq %rbx
    retq
1:  xorl %eax,%eax
    popq %rbx
    retq

// rbx = prospective pipeline. Only active buffers are supported.
// Record binding indices and minimum byte widths from Metal reflection.
LmtReflect:
    pushq %r12
    pushq %r13
    pushq %r15
    subq $16,%rsp
    MT_SEND(args)
    testq %rax,%rax
    jz 3f
    movq %rax,%r12
    movq %rax,%rdi
    MT_SEND(count)
    movq %rax,(%rsp)
    xorl %r13d,%r13d
1:  cmpq (%rsp),%r13
    jae 4f
    movq %r12,%rdi
    movq %r13,%rdx
    MT_SEND(lookup)
    movq %rax,%r15
    movq %rax,%rdi
    MT_SEND(active)
    testb %al,%al
    jz 2f
    movq %r15,%rdi
    MT_SEND(kind)
    testq %rax,%rax
    jnz 3f
    movq %r15,%rdi
    MT_SEND(index)
    cmpq $MT_BINDINGS,%rax
    jae 3f
    btsq %rax,MT_MASK(%rbx)
    movq %rax,8(%rsp)
    movq %r15,%rdi
    MT_SEND(required)
    movq 8(%rsp),%rcx
    movq %rax,MT_EXTRA(%rbx,%rcx,8)
2:  incq %r13
    jmp 1b
3:  movl $1,%eax
    jmp 5f
4:  xorl %eax,%eax
5:  addq $16,%rsp
    popq %r15
    popq %r13
    popq %r12
    retq

// Local ownership ledger. Release every retained object on either path.
// 0..32: source, function name, options, library, function.
// 40..48: autoreleased error and reflection. 56: result.
LmtCompile:
    MT_FRAME
    movq %rdi,%rax
    callq LmtDevice
    testq %rax,%rax
    jz LmtInvalid
    movq %rax,%r12
    movq %rsi,%r13
    movq %rdx,%rbx
    MT_POOL
    subq $64,%rsp
    movq %rsp,%rdi
    movl $8,%ecx
    xorl %eax,%eax
    rep stosq
    movb $0,MT_MESSAGE(%r14)
    movq %r13,%rdi
    callq LmtString
    movq %rax,(%rsp)
    movq %rbx,%rdi
    callq LmtString
    movq %rax,8(%rsp)
    callq LmtReserve
    movq %rax,%rbx
    movq $-12,56(%rsp)
    testq %rbx,%rbx
    jz LmtReleaseTemps
    movq $-22,56(%rsp)
    cmpq $0,(%rsp)
    je LmtCompileError
    cmpq $0,8(%rsp)
    je LmtCompileError
    leaq LmtOptionsClass(%rip),%rdi
    MT_CALL(objc_getClass)
    movq %rax,%rdi
    MT_SEND(new)
    movq %rax,16(%rsp)
    movq %rax,%rdi
    xorl %edx,%edx
    MT_SEND(fast)
    movq MT_OBJECT(%r12),%rdi
    movq (%rsp),%rdx
    movq 16(%rsp),%rcx
    leaq 40(%rsp),%r8
    MT_SEND(library)
    testq %rax,%rax
    jz LmtCompileError
    movq %rax,24(%rsp)
    movq %rax,%rdi
    movq 8(%rsp),%rdx
    MT_SEND(function)
    testq %rax,%rax
    jz LmtCompileError
    movq %rax,32(%rsp)
    movq MT_OBJECT(%r12),%rdi
    movq %rax,%rdx
    movl $3,%ecx
    leaq 48(%rsp),%r8
    leaq 40(%rsp),%r9
    MT_SEND(pipeline)
    testq %rax,%rax
    jz LmtCompileError
    movq %rax,MT_OBJECT(%rbx)
    movq %rax,%rdi
    MT_SEND(threads)
    movq %rax,MT_SIZE(%rbx)
    movq MT_OBJECT(%rbx),%rdi
    MT_SEND(lanes)
    movq %rax,MT_AUX(%rbx)
    movq 48(%rsp),%rdi
    callq LmtReflect
    testl %eax,%eax
    jnz LmtCompileError
    movq MT_ID(%r12),%rax
    movq %rax,MT_OWNER(%rbx)
    movq $MT_PIPELINE,MT_KIND(%rbx)
    movq MT_ID(%rbx),%rax
    movq %rax,56(%rsp)
    jmp LmtReleaseTemps
LmtCompileError:
    movq 40(%rsp),%rdi
    callq LmtCapture
    movq %rbx,%rdi
    callq LmtDrop
LmtReleaseTemps:
    movl $5,%r12d
1:  decq %r12
    movq (%rsp,%r12,8),%rdi
    MT_CALL(objc_release)
    testq %r12,%r12
    jnz 1b
    movq 56(%rsp),%rax
    addq $64,%rsp
    jmp LmtPop
