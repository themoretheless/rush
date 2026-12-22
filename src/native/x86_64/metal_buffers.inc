// Metal receives only whole pages owned by this invocation. The public
// extent is always the requested length. A slot close cannot unmap a live
// Rush view, and no page can contain both a descriptor and GPU payload.
LmtBuffer:
    MT_FRAME
    testq %rsi,%rsi
    jle LmtInvalid
    cmpq $ARENA_OBJECT_LIMIT,%rsi
    ja LmtInvalid
    movq %rsi,%r12
    movq %rdi,%rax
    callq LmtDevice
    testq %rax,%rax
    jz LmtInvalid
    movq %rax,%r13
    movq MT_OBJECT(%r13),%rdi
    MT_SEND(maximum)
    cmpq %rax,%r12
    ja LmtInvalid
    MT_POOL
    callq LmtReserve
    testq %rax,%rax
    jz LmtFull
    movq %rax,%rbx
    movq MT_ID(%r13),%rax
    movq %rax,MT_OWNER(%rbx)
    movq %r12,MT_SIZE(%rbx)
    movq (%r15),%rdx
    addq $(MT_PAGE-1),%rdx
    andq $-MT_PAGE,%rdx
    movq %rdx,MT_AUX(%rbx)
    leaq MT_PAGE-1(%r12),%rcx
    andq $-MT_PAGE,%rcx
    movq MT_OBJECT(%r13),%rdi
    leaq (%rdx,%rcx),%r13
    cmpq ARENA_BOUND(%r15),%r13
    ja 1f
    xorl %r8d,%r8d
    xorl %r9d,%r9d
    MT_SEND(shared)
    testq %rax,%rax
    jz 1f
    movq %r13,(%r15)
    movq %rax,MT_OBJECT(%rbx)
    movq $MT_BUFFER,MT_KIND(%rbx)
    movq MT_ID(%rbx),%rax
    jmp LmtPop
1:  movq %rbx,%rdi
    callq LmtDrop
    jmp LmtFull

// Rush i64/f64 slots share the Metal pages directly. Rush u8 stores
// widened slots, so use a single staging span at command boundaries.
// Do not create incoherent aliases with different storage widths.
LmtView64:
    movl $8,%esi
    jmp LmtView
LmtView8:
    movl $1,%esi
LmtView:
    MT_FRAME
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtNullView
    cmpq $MT_BUFFER,MT_KIND(%rax)
    jne LmtNullView
    cmpq $0,MT_PENDING(%rax)
    jne LmtNullView
    movq %rax,%rbx
    movq MT_VIEW(%rbx),%rax
    testq %rax,%rax
    jz 1f
    cmpq MT_MASK(%rbx),%rsi
    jne LmtNullView
    jmp LmtReturn
1:  movq (%r15),%rax
    addq $24,%rax
    movq MT_SIZE(%rbx),%rcx
    movq MT_AUX(%rbx),%rdx
    cmpq $1,%rsi
    je 2f
    shrq $3,%rcx
    movq %rax,%rdi
    jmp 3f
2:  cmpq $(ARENA_OBJECT_LIMIT/8-3),%rcx
    ja LmtNullView
    movq %rax,%rdx
    leaq (%rax,%rcx,8),%rdi
3:  cmpq ARENA_BOUND(%r15),%rdi
    ja LmtNullView
    movq %rdi,(%r15)
    subq $8,%rax
    movq %rax,MT_VIEW(%rbx)
    movq %rsi,MT_MASK(%rbx)
    movq %rcx,(%rax)
    movq %rdx,BUF_DATA(%rax)
    movq $0,BUF_INIT(%rax)
    movq %rbx,%rdi
    callq LmtWiden
    movq MT_VIEW(%rbx),%rax
    jmp LmtReturn
LmtNullView:
    // INIT_METAL_EMPTY puts the data pointer at the arena's first cell.
    leaq ARENA_DATA-BUF_DATA(%r15),%rax
    jmp LmtReturn

// rdi = buffer. These adapters use bounded slot sizes from creation.
LmtWiden:
    cmpq $1,MT_MASK(%rdi)
    jne 1f
    movq MT_AUX(%rdi),%rsi
    movq MT_SIZE(%rdi),%rcx
    movq MT_VIEW(%rdi),%rdi
    movq BUF_DATA(%rdi),%rdi
    jmp Lwiden
1:  retq
LmtNarrow:
    cmpq $1,MT_MASK(%rdi)
    jne 1f
    movq MT_VIEW(%rdi),%rsi
    movq BUF_DATA(%rsi),%rsi
    movq MT_SIZE(%rdi),%rcx
    movq MT_AUX(%rdi),%rdi
    jmp Lnarrow
1:  retq

// (buffer, gpuOffset, u8 span, hostOffset, byteCount).
LmtUpload:
    xorl %r11d,%r11d
    jmp LmtTransfer
LmtRead:
    movl $1,%r11d
LmtTransfer:
    MT_FRAME
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtInvalid
    cmpq $MT_BUFFER,MT_KIND(%rax)
    jne LmtInvalid
    cmpq $0,MT_PENDING(%rax)
    jne LmtInvalid
    movq %rax,%rbx
    movq MT_SIZE(%rbx),%rax
    subq %rsi,%rax
    jb LmtInvalid
    cmpq %r8,%rax
    jb LmtInvalid
    SPAN(%rdx,%rcx,%r8,%rax,LmtInvalid)
    movq %r8,%r12
    addq MT_AUX(%rbx),%rsi
    movq BUF_DATA(%rdx),%rax
    leaq (%rax,%rcx,8),%r13
    // Flush host edits before a partial upload or readback.
    pushq %r11
    pushq %rsi
    movq %rbx,%rdi
    callq LmtNarrow
    popq %rsi
    popq %r11
    movq %r12,%rcx
    testl %r11d,%r11d
    jnz 1f
    movq %rsi,%rdi
    movq %r13,%rsi
    callq Lnarrow
    movq %rbx,%rdi
    callq LmtWiden
    jmp 2f
1:  movq %r13,%rdi
    callq Lwiden
2:  movq %r12,%rax
    jmp LmtReturn
