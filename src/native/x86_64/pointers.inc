// Literal references are PC-relative even in the JIT. For static output
// retain only the pool displacement and register, never the host address.
LstringValue:
    movq -8(%r14),%rax
LpoolValue:
    movl $TY_STR,%r12d
    testl $RX_EMIT,FEATURES(%r13)
    jnz LpoolRef
    BEGIN
    .byte 0x48,0x8d,0x05
    END
    jmp Lback

// Pooled literals are read-only. Dynamic strings must be in a live arena.
LstringBounds:
    testl $RX_EMIT,FEATURES(%r13)
    jnz 5f
    BEGIN
    .byte 0x48,0x8d,0x0d
    END
    movq MAP_BASE(%r13),%rax
    addq $HEADER_SIZE,%rax
    callq Lback
    BEGIN
    .byte 0x4c,0x8d,0x05
    END
    movq CODE(%r13),%rax
    callq Lback
    jmp 6f
5:  movl $REF_LOW,%eax
    callq Lfixup
    movl $REF_HIGH,%eax
    callq Lfixup
6:
    BEGIN
    cmpq %rcx,%rax
    jb 1f
    cmpq %r8,%rax
    jb 2f
1:  cmpq $ARENA_SIZE,%r9
    je 3f
    leaq ARENA_DATA-ARENA_SIZE(%r9),%rcx
    cmpq %rcx,%rax
    jb 3f
    movq -ARENA_SIZE(%r9),%r8
    cmpq %r8,%rax
    jae 3f
2:  testq $7,%rax
    jnz 3f
    subq %rax,%r8
    shrq $3,%r8
    cmpq (%rax),%r8
    ja 4f
3:  movq %r11,%rsp
    movq $-1,%rdx
    retq
4:
    END
    retq

LpoolRef:
    subq MAP_BASE(%r13),%rax
    subq $HEADER_SIZE,%rax
    cmpq $REF_LOW,%rax
    jae _rx_reject
    jmp Lfixup

LhostTarget:
    orl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
    // Every transition out of generated code is conservatively effectful,
    // including diagnostics and clock_ns, which do not require --io.
    orl $RX_HOST_CALL,FEATURES(%r13)
    testl $RX_EMIT,FEATURES(%r13)
    jz Limm
    leaq _rx_spawn(%rip),%rcx
    movl $REF_SPAWN,%edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_wait(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_channel(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_call_tool(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_parallel(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_diagnostic(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_lease_buffer(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_wait_many(%rip),%rcx
    incl %edx
    cmpq %rcx,%rax
    je LrefFixed
    leaq _rx_ct_is_cancelled(%rip),%rcx
    movl $REF_CANCEL_CHECK,%edx
    cmpq %rcx,%rax
    je LrefFixed
    movl $REF_IO,%edx
    leaq _rx_io_table(%rip),%rcx
1:  cmpq $0,(%rcx)
    je 2f
    cmpq %rax,(%rcx)
    je LrefFixed
    addq $IO_SIZE,%rcx
    addl $IO_SIZE,%edx
    jmp 1b
2:  cmpl $REF_MATH,%edx
    jae _rx_reject
    movl $REF_MATH,%edx
    leaq _rx_math_table(%rip),%rcx
    jmp 1b
LrefFixed:
    movl %edx,%eax

// All these instructions are 7 bytes (REX + opcode + ModRM + disp32).
// Offsets are monotone and independent of the contents of the code stream.
Lfixup:
    cmpq LIMIT(%r13),%r15
    jae LcodeFull
    movl FIXUP_COUNT(%r13),%ecx
    cmpl $FIXUP_LIMIT,%ecx
    jae _rx_reject
    incl FIXUP_COUNT(%r13)
    movq FIXUPS(%r13),%rdi
    movq %r15,%rdx
    subq CODE(%r13),%rdx
    movl %edx,(%rdi,%rcx,8)
    movl %eax,4(%rdi,%rcx,8)
    addq $7,%r15
    retq
