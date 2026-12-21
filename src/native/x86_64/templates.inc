// A template is a typed array. Its public seed and element remain separate
// from a private snapshot one word before the data pointer. Ordinary arrays
// point just beyond the length and slices point into earlier allocations.
LtemplateLookup:
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 9f
    movq 8(%r14),%rdx
    movabsq $0x6c706d65745f6f69,%rax  // io_templ
    cmpq %rax,(%rdx)
    jne 1f
    cmpl $0x00657461,8(%rdx)
    je Lsnapshot
1:  movabsq $0x6174736e695f6f69,%rax  // io_insta
    cmpq %rax,(%rdx)
    jne 9f
    cmpl $0x0065636e,8(%rdx)
    je Linstance
9:  clc
    retq

LtemplateInput:
    testl $RX_IO,FEATURES(%r13)
    jz _rx_reject
    testl $4,FEATURES(%r13)
    jnz _rx_reject
    addq $(2*STEP),%r14
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    retq
Linstance:
    callq LtemplateInput
    andl $~TY_CONST,%r12d
    callq LvalidateBuffer
    subl $ARRAY_BASE,%r12d
    callq LstructLayout
    BEGIN
    leaq 16(%rax),%rcx
    cmpq BUF_DATA(%rax),%rcx
    jne 1f
    movq 8(%rax),%rax
    jmp 2f
1:  movq BUF_INIT(%rax),%rax
2:
    END
    // A regular array or an oversized snapshot has only a seed. Clone
    // that too, so a mutable instance cannot alias a readonly source.
    xorl %eax,%eax
    callq LwalkTemplate
    stc
    retq

Lsnapshot:
    callq LtemplateInput
    callq LstructLayout
    BEGIN
    pushq %rax
    movl $2,%eax
    END
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    movl $LEASE_ARRAY,%eax
    callq LtrackedAlloc
    jmp 2f
1:  callq LallocateBuffer
2:  BEGIN
    popq %rcx
    movq %rcx,BUF_INIT(%rax)
    movq %rcx,16(%rax)
    movq $0,(%rax)
    pushq %rax
    movq %rcx,%rax
    xorl %esi,%esi
    END
    // Compute the same logical packed size as ARM64 before copying.
    movl $1,%eax
    callq LwalkTemplate
    BEGIN
    cmpq $65520,%rsi
    .byte 0x0f,0x87
    END
    callq Lhole
    pushq %rax
    BEGIN
    movq (%rsp),%rax
    movq BUF_INIT(%rax),%rax
    END
    xorl %eax,%eax
    callq LwalkTemplate
    BEGIN
    movq (%rsp),%rcx
    movq %rax,8(%rcx)
    addq $8,BUF_DATA(%rcx)
    movq $1,(%rcx)
    END
    popq %rax
    callq Lbind
    BEGIN
    popq %rax
    END
    addl $ARRAY_BASE,%r12d
    stc
    retq

// Mode 1 measures a template, 0 clones it, -1 clones a mutex payload.
// One bounded traversal emits both measurement and cloning. Compile-time
// layouts alone determine which words to follow. Scalars are copied by
// LcopyShape. No relocation table or temporary host allocation is needed.
LwalkTemplate:
    pushq %rbx
    pushq %rax
    pushq $256
    pushq $33
    movq %rsp,%rbx
    cmpl $0,16(%rbx)
    jge 1f
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $ARRAY_BASE,%eax
    jb 1f
    callq LtemplateBuffer
    jmp 2f
1:  callq LtemplateNode
2:  addq $24,%rsp
    popq %rbx
    retq
LtemplateNode:
    GUARD
    decl (%rbx)
    js _rx_reject
    decl 8(%rbx)
    js _rx_reject
    callq LstructLayout
    cmpl $TOK_KW_DYN,ST_KIND(%rdi)
    je LtemplateDynNode
    cmpl $0,ST_KIND(%rdi)
    jne _rx_reject
    // In a mutex, a nullable self field may form a chain. Reuse this
    // node's code with a decreasing depth instead of unrolling the type.
    pushq %rdi
    cmpl $0,16(%rbx)
    jge 9f
    BEGIN
    movl $32,%ecx
    .byte 0xe8
    .long 5
    END
    callq Ljump
    popq %rdi
    pushq %rax
    pushq %rdi
    BEGIN
    testq %rax,%rax
    jnz 1f
    retq
1:  decl %ecx
    js 2f
    cmpq %r10,%rsp
    ja 3f
2:  movq %r11,%rsp
    movq $-1,%rdx
    retq
3:  pushq %rcx
    END
9:  cmpl $0,16(%rbx)
    jle 1f
    callq LvalidateReference
    movq (%rsp),%rdi
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
    BEGIN
    movq (%rax),%rcx
    cmpq $1,%rcx
    adcq $0,%rcx
    leaq (%rsi,%rcx,8),%rsi
    END
    jmp 2f
1:  callq LcopyShape
2:  BEGIN
    pushq %rax
    END
    pushq $0
3:  movq 8(%rsp),%rdi
    movl (%rsp),%eax
    cmpl ST_COUNT(%rdi),%eax
    jae 7f
    incl (%rsp)
    shll $4,%eax
    movl ST_FIELDS+8(%rdi,%rax),%ecx
    cmpl $TY_FLOAT,%ecx
    jbe 3b
    cmpl $0,16(%rbx)
    jge 8f
    movl %ecx,%eax
    callq LmakeReadonly
    cmpl %ecx,%eax
    je 3b                           // immutable or synchronized handle
8:  pushq %r12
    movl %ecx,%r12d
    BEGIN
    movq (%rsp),%rax
    .byte 0x48,0x8b,0x80
    END
    movl 8(%rsp),%eax
    shll $3,%eax
    EMIT32
    cmpl $TY_STRUCT_BASE,%r12d
    jb 4f
    cmpl $0,16(%rbx)
    jge 8f
    cmpl $ARRAY_BASE,%r12d
    jae 4f
    cmpl (%rsp),%r12d
    jne 8f
    BEGIN
    movl 8(%rsp),%ecx
    .byte 0xe8
    END
    movq 24(%rsp),%rax
    addq $4,%rax
    callq Lback
    jmp 5f
8:  callq LtemplateNode
    jmp 5f
4:  decl 8(%rbx)
    js _rx_reject
    callq LtemplateBuffer
5:  popq %r12
    cmpl $0,16(%rbx)
    jg 3b
    movl (%rsp),%eax
    decl %eax
    callq LstoreFixedSlot
    jmp 3b
7:  addq $16,%rsp
    BEGIN
    popq %rax
    END
    cmpl $0,16(%rbx)
    jge 1f
    BEGIN
    popq %rcx
    retq
    END
    popq %rax
    callq Lbind
1:  incl (%rbx)
    retq
LtemplateBuffer:
    cmpl $0,16(%rbx)
    jge 4f
    leal -ARRAY_BASE(%r12),%eax
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%eax
    jae 4f
    // Copy array slots, never alias a mutable object behind one.
    movl %eax,%ecx
    callq LmakeReadonly
    cmpl %ecx,%eax
    jne LtemplateDynArray
    jmp 1f
4:
    cmpl $TY_F32_BUF,%r12d
    je 1f
    leal -TY_I64_BUF(%r12),%eax
    cmpl $(TY_U8_BUF-TY_I64_BUF),%eax
    ja _rx_reject
1:
LcloneBuffer:
    callq LvalidateSpan
    cmpl $0,16(%rbx)
    jle 3f
    BEGIN
    movq (%rax),%rcx
    END
    cmpl $TY_U8_BUF,%r12d
    je 2f
    cmpl $TY_F32_BUF,%r12d
    je 1f
    BEGIN
    shlq $3,%rcx
    END
    jmp 2f
1:  BEGIN
    shlq $2,%rcx
    END
2:  BEGIN
    testq %rcx,%rcx
    jz 1f
    leaq 39(%rsi,%rcx),%rsi
    andq $-8,%rsi
1:
    END
    retq
3:  BEGIN
    pushq %rax
    END
    testl $RX_VIEWS,FEATURES(%r13)
    jz 4f
    BEGIN
    movq %rax,%rdi
    END
    callq LrefreshView
4:  BEGIN
    movq (%rsp),%rax
    movq (%rax),%rax
    END
    testl $RX_TRACK,FEATURES(%r13)
    je 5f
    callq LtrackedTyped
    jmp 6f
5:  callq LallocateBuffer
6:  BEGIN
    popq %rsi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rax),%rdi
    movq (%rax),%rcx
    rep movsq
    END
    retq

#include "templates_dyn.inc"
