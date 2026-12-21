// Regions borrow the arena suffix. Scopes borrow outer values until
// joining their children. Both unwind on normal and early exits.
Lscope:
    GUARD
    movq REGIONS(%rbp),%rcx
    testq %rcx,%rcx
    jz 1f
    cmpl $TOK_KW_SCOPE,REG_KIND(%rcx)
    jne _rx_reject
1:  pushq %rbx
    pushq BORROWED(%rbp)
    pushq $TOK_KW_SCOPE
    jmp LenterBlock
Lregion:
    GUARD
    testl $RX_LEASE,FEATURES(%r13)
    jnz _rx_reject
    andl $~RX_LOCAL,FEATURES(%r13)
    orl $(RX_REGION|2),FEATURES(%r13)
    movq REGIONS(%rbp),%rcx
    testq %rcx,%rcx
    jz 1f
    cmpl $TOK_KW_REGION,REG_KIND(%rcx)
    jne _rx_reject
1:  pushq %rbx
    pushq BORROWED(%rbp)
    incl ACTIVE_REGIONS(%r13)
    pushq $TOK_KW_REGION
LenterBlock:
    pushq LIVE(%rbp)
    movl DEPTH(%r13),%eax
    pushq %rax
    movl NSLOTS(%rbp),%eax
    cmpl $64,%eax
    jae _rx_reject
    incl NSLOTS(%rbp)
    pushq %rax
    pushq REGIONS(%rbp)
    movq %rsp,REGIONS(%rbp)
    cmpl $TOK_KW_SCOPE,REG_KIND(%rsp)
    je 1f
    BEGIN
    // Only the sole producer may reclaim a suffix. Other workers can
    // interleave allocations, so a shared region never rewinds the arena.
    xorl %eax,%eax
    cmpl $0,ARENA_WORKERS-ARENA_SIZE(%r9)
    jne 3f
    movq -ARENA_SIZE(%r9),%rax
3:
    END
    jmp 2f
1:  BEGIN
    movq %r13,%rax
    END
2:  callq Lstore
    callq Lblock
    callq LregionScalar
    movq REGIONS(%rbp),%rdx
    callq LrestoreRegion
    // The saved cursor is the first slot reserved by this region. Drop
    // its compiler rows once, after compiling all outgoing paths. Keep
    // moves of outer owners, but discard bits for the released suffix.
    movl REG_SLOT(%rsp),%ecx
    movl NSLOTS(%rbp),%edx
    cmpl $64,%edx
    ja _rx_reject
    subl %ecx,%edx
    jbe _rx_reject
    movl %ecx,NSLOTS(%rbp)
    movq $-1,%rax
    shlq %cl,%rax
    notq %rax
    andq %rax,MOVED(%rbp)
    andq %rax,FRESH_BUFFERS(%rbp)
    shll $4,%ecx
    leaq SLOTS(%rbp,%rcx),%rdi
    leal (%rdx,%rdx),%ecx
    xorl %eax,%eax
    rep stosq
    cmpl $TOK_KW_REGION,REG_KIND(%rsp)
    jne 1f
    decl ACTIVE_REGIONS(%r13)
1:  popq REGIONS(%rbp)
    addq $16,%rsp
    popq LIVE(%rbp)
    addq $8,%rsp
    popq BORROWED(%rbp)
    popq %rbx
    retq

// A transient reference may neither leave the region nor be installed
// into an older object. Only scalar stores and scalar results are allowed.
LregionScalar:
    cmpq $0,REGIONS(%rbp)
    je 1f
    cmpl $TY_FLOAT,%r12d
    ja LregionEscape
1:  retq

// Synchronous region helpers receive the innermost rewind cursor in r8.
// Keep this in their own frame so siblings and workers cannot interfere.
LpassRegionMark:
    movq REGIONS(%rbp),%rax
1:  testq %rax,%rax
    jz 3f
    cmpl $TOK_KW_REGION,REG_KIND(%rax)
    je 2f
    movq REG_PARENT(%rax),%rax
    jmp 1b
2:  movl REG_SLOT(%rax),%eax
    BEGIN
    .byte 0x4c,0x8b,0x85         // movq disp32(%rbp),%r8
    END
    jmp Lslot
3:  cmpw $0,FRAME_HAS_MARK(%rbp)
    je 4f
    BEGIN
    movq REGION_CALL_MARK(%rbp),%r8
    END
    retq
4:  BEGIN
    xorl %r8d,%r8d
    END
    retq

// Emit one rewind and preserve the result. Reset the used bytes before
// publishing the new cursor so repeated allocations start zero-initialized.
LrestoreRegion:
    pushq %rdx
    pushq %rcx
    pushq %r12
    movl REG_SLOT(%rdx),%eax
    cmpl $TOK_KW_SCOPE,REG_KIND(%rdx)
    je LjoinScope
    BEGIN
    movq %rax,%r8
    END
    callq Lload
    callq LclearSuffix
Lrestored:
    popq %r12
    popq %rcx
    popq %rdx
    retq
LclearSuffix:
    BEGIN
    testq %rax,%rax
    jz 1f
    leaq ARENA_DATA-ARENA_SIZE(%r9),%rdi
    cmpq %rdi,%rax
    jb 2f
    movq %rax,%rdi
    movq %rax,%rdx
    movq -ARENA_SIZE(%r9),%rcx
    subq %rdi,%rcx
    jb 2f
    shrq $3,%rcx
    xorl %eax,%eax
    rep stosq
    movq %rdx,-ARENA_SIZE(%r9)
    jmp 1f
2:  movq %r11,%rsp
    movq $-1,%rdx
    retq
1:  movq %r8,%rax
    END
    retq

// The saved head belongs to the enclosing task group. Remove only tasks
// created after this marker. A fault leaves the list for _rx_drain.
LjoinScope:
    BEGIN
    pushq %rax
    END
    callq Lload
    BEGIN
    pushq %rax
    END
    pushq %r15
    BEGIN
    cmpq (%rsp),%r13
    .byte 0x0f,0x84
    END
    callq Lhole
    pushq %rax
    BEGIN
    movq %r13,%rdi
    movq %r13,%rsi
    END
    leaq _rx_wait(%rip),%rax
    callq LhostCall
    callq LcheckHostFault
    BEGIN
    movq (%r13),%r13
    .byte 0xe9
    END
    movq 8(%rsp),%rax
    callq Lback
    popq %rax
    callq Lbind
    addq $8,%rsp
    BEGIN
    addq $8,%rsp
    popq %rax
    END
    jmp Lrestored

// A return unwinds every active region in this function. For break or
// continue unwind only the regions entered after the destination loop.
LregionReturn:
    callq LregionScalar
    movq REGIONS(%rbp),%rdx
1:  testq %rdx,%rdx
    jz 2f
    callq LrestoreRegion
    movq REG_PARENT(%rdx),%rdx
    jmp 1b
2:  retq
LregionTransfer:
    pushq %rdx
    movq REGIONS(%rbp),%rdx
1:  testq %rdx,%rdx
    jz 2f
    cmpq (%rsp),%rdx
    jae 2f
    cmpl REG_DEPTH(%rdx),%ecx
    jne _rx_reject
    callq LrestoreRegion
    decl %ecx
    movq REG_PARENT(%rdx),%rdx
    jmp 1b
2:  popq %rdx
    retq
