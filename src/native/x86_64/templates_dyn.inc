// A mutex must not retain a mutable object reachable through a packed
// dyn receiver. Restrict the dispatch to concrete implementations of
// this exact trait and reuse the ordinary bounded record copier.
LtemplateDynNode:
    cmpl $0,16(%rbx)
    jge _rx_reject
    callq LtemplateDynCopy
    incl (%rbx)
    retq
LtemplateDynCopy:
    pushq %r12
    pushq (%rdi)
    BEGIN
    .byte 0xe8
    .long 5
    END
    callq Ljump
    pushq %rax
    pushq $0
1:  movl (%rsp),%eax
    cmpl TI_COUNT(%r13),%eax
    jae 2f
    incl (%rsp)
    imull $TI_SIZE,%eax,%eax
    leaq TI_TABLE(%r13,%rax),%rdi
    movq TI_TRAIT(%rdi),%rax
    cmpq 16(%rsp),%rax
    jne 1b
    movl TI_SELF(%rdi),%r12d
    BEGIN
    .byte 0x3c                      // cmp tag,%al
    END
    movb %r12b,(%r15)
    incq %r15
    BEGIN
    .byte 0x0f,0x85
    END
    callq Lhole
    pushq %rax
    BEGIN
    shrq $8,%rax
    leaq -ARENA_SIZE(%r9,%rax),%rax
    END
    callq LtemplateNode
    BEGIN
    subq %r9,%rax
    addq $ARENA_SIZE,%rax
    shlq $8,%rax
    .byte 0x0c                      // or tag,%al
    END
    movb %r12b,(%r15)
    incq %r15
    BEGIN
    retq
    END
    popq %rax
    callq Lbind
    jmp 1b
2:  BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    addq $8,%rsp
    popq %rax
    callq Lbind
    addq $8,%rsp
    popq %r12
    retq

// First clone the private array slots. Then replace each packed offset
// in that copy, leaving the source intact even if a later check fails.
LtemplateDynArray:
    movl %ecx,%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae _rx_reject
    imull $STRUCT_SIZE,%eax,%eax
    leaq STRUCTS(%r13,%rax),%rdi
    cmpl $TOK_KW_DYN,ST_KIND(%rdi)
    jne _rx_reject
    pushq %rdi
    callq LcloneBuffer
    BEGIN
    pushq %rax
    pushq $0
    END
    pushq %r15
    BEGIN
    movq 8(%rsp),%rax
    movq (%rsp),%rcx
    cmpq (%rax),%rcx
    .byte 0x0f,0x83
    END
    callq Lhole
    pushq %rax
    BEGIN
    movq BUF_DATA(%rax),%rax
    movq (%rax,%rcx,8),%rax
    END
    movq 16(%rsp),%rdi
    callq LtemplateDynCopy
    BEGIN
    movq 8(%rsp),%rdi
    movq BUF_DATA(%rdi),%rdi
    movq (%rsp),%rcx
    movq %rax,(%rdi,%rcx,8)
    incq (%rsp)
    .byte 0xe9
    END
    movq 8(%rsp),%rax
    callq Lback
    popq %rax
    callq Lbind
    addq $16,%rsp
    BEGIN
    addq $8,%rsp
    popq %rax
    END
    retq
