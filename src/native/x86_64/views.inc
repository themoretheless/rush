// A byte-backed view carries a checked pointer to the first widened byte
// in BUF_INIT. Low bits 1 and 2 denote four and eight bytes respectively.
// Scalar accesses go directly to the backing store. Bulk calls use the
// view's own widened slots, refreshed and committed at the call boundary.
LviewLookup:
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    cmpl $0x615f3875,(%rdx)        // u8_a
    jne 1f
    cmpw $0x5f73,4(%rdx)           // s_
    jne 1f
    movl $TY_F32_BUF,%eax
    cmpl $0x00323366,6(%rdx)
    je LbyteView
    movl $TY_F64_BUF,%eax
    cmpl $0x00343666,6(%rdx)
    je LbyteView
    movl $TY_I64_BUF,%eax
    cmpl $0x00343669,6(%rdx)
    je LbyteView
1:  clc
    retq
LbyteView:
    pushq %rax
    addq $(2*STEP),%r14
    callq Lexpr
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_U8_BUF,%eax
    jne _rx_reject
    callq LvalidateSpan
    andl $TY_CONST,%r12d
    orl %r12d,(%rsp)
    callq LviewBound
    callq LviewBound
    REQUIRE(TOK_RPAREN)
    popq %r12
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_F32_BUF,%eax
    je 1f
    BEGIN
    movl $2,%edi
    movl $3,%ecx
    END
    jmp 2f
1:  BEGIN
    movl $1,%edi
    movl $2,%ecx
    END
2:  BEGIN
    popq %rsi
    popq %rdx
    movq (%rdx),%r8
    subq %rsi,%r8
    jb 1f
    shrq %cl,%r8
    cmpq %rax,%r8
    jb 1f
    addq BUF_DATA(%rdx),%rdi
    leaq (%rdi,%rsi,8),%rdi
    jmp 2f
1:  xorl %eax,%eax
    xorl %edi,%edi
2:
    END
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    pushq %rdi
    END
    movl $LEASE_VIEW,%eax
    callq LtrackedAlloc
    BEGIN
    popq %rdi
    END
    jmp 2f
1:  callq LallocateBuffer
2:  BEGIN
    movq %rdi,BUF_INIT(%rax)
    END
    stc
    retq
LviewBound:
    REQUIRE(TOK_COMMA)
    BEGIN
    pushq %rax
    END
    jmp LboundExpr

// The lexer enables the following templates only for programs containing
// a typed-view constructor. Ordinary buffers keep the direct indexed path.
LviewAddress:
    BEGIN
    popq %rcx
    xorl %edx,%edx
    cmpq (%rcx),%rax
    jae 2f
    movq BUF_INIT(%rcx),%rdi
    testq %rdi,%rdi
    jz 1f
    shlq $2,%rax
    testb $1,%dil
    jnz 3f
    addq %rax,%rax
    jmp 3f
1:  movq BUF_DATA(%rcx),%rdi
3:  leaq (%rdi,%rax,8),%rdx
2:  movq %rdx,%rax
    END
    retq

// rdi is a tagged byte pointer. Both templates advance to the next value
// and preserve the loop counter in r8. VIEW_WRITE uses rsi for bytes.
.macro VIEW_READ
    movl $(8),%ecx
    movq %rdi,%rdx
    andq $-8,%rdx
    testb $(1),%dil
    jz 80f
    movl $(4),%ecx
80: leaq (%rdi,%rcx,8),%rdi
    xorl %eax,%eax
81: shlq $(8),%rax
    orb -8(%rdx,%rcx,8),%al
    decq %rcx
    jnz 81b
    testb $(1),%dil
    jz 82f
    movd %eax,%xmm0
    cvtss2sd %xmm0,%xmm0
    movq %xmm0,%rax
82:
.endm
.macro VIEW_WRITE
    movl $(8),%ecx
    testb $(1),%dil
    jz 80f
    movl $(4),%ecx
    movq %rax,%xmm0
    cvtsd2ss %xmm0,%xmm0
    movd %xmm0,%eax
80: movq %rdi,%rdx
    andq $-8,%rdx
    leaq (%rdi,%rcx,8),%rdi
81: movzbl %al,%esi
    movq %rsi,(%rdx)
    addq $(8),%rdx
    shrq $(8),%rax
    decl %ecx
    jnz 81b
.endm
LreadView:
    BEGIN
    testq %rax,%rax
    jz 2f
    testb $3,%al
    jz 1f
    movq %rax,%rdi
    VIEW_READ
    jmp 2f
1:  movq (%rax),%rax
2:
    END
    retq
LwriteView:
    callq LstoreView
    jmp Lstatements
LstoreView:
    BEGIN
    popq %rdi
    testq %rdi,%rdi
    jz 2f
    testb $3,%dil
    jz 1f
    VIEW_WRITE
    jmp 2f
1:  movq %rax,(%rdi)
2:
    END
    retq

// Revalidate after all arguments have run. Each writable typed buffer
// contributes one bit for the post-call packed-view writeback.
LviewArguments:
    xorl %r8d,%r8d
    testl $(RX_VIEWS|RX_TRACK),FEATURES(%r13)
    jz 5f
    movq 8(%rsp),%rdx
    xorl %r9d,%r9d
1:  cmpl %ebx,%r9d
    jae 5f
    movzbl IO_ARGS(%rdx,%r9),%eax
    andl $~IO_READ_ONLY,%eax
    cmpl $TY_U8_BUF,%eax
    je 6f
    cmpl $IO_ARRAY,%eax
    jne 7f
6:  testl $RX_TRACK,FEATURES(%r13)
    jnz 3f
    jmp 4f
7:  cmpl $IO_BUFFER64,%eax
    je 2f
    cmpl $IO_BUFFER,%eax
    je 2f
    cmpl $TY_F32_BUF,%eax
    je 2f
    cmpl $TY_F64_BUF,%eax
    je 2f
    cmpl $TY_I64_BUF,%eax
    jne 4f
2:  testl $RX_VIEWS,FEATURES(%r13)
    jz 3f
    testb $IO_READ_ONLY,IO_ARGS(%rdx,%r9)
    jnz 3f
    btsl %r9d,%r8d
3:  callq LviewArgumentAddress
    testl $RX_TRACK,FEATURES(%r13)
    jz 6f
    BEGIN
    LIVE_SPAN(%rdi)
    END
    movzbl IO_ARGS(%rdx,%r9),%eax
    andl $~IO_READ_ONLY,%eax
    cmpl $TY_U8_BUF,%eax
    je 4f
    cmpl $IO_ARRAY,%eax
    je 4f
6:  testl $RX_VIEWS,FEATURES(%r13)
    jz 4f
    callq LrefreshView
4:  incl %r9d
    jmp 1b
5:  retq
LrefreshView:
    BEGIN
    movq (%rdi),%r8
    testq %r8,%r8
    jz 2f
    movq BUF_DATA(%rdi),%rsi
    movq BUF_INIT(%rdi),%rdi
    testq %rdi,%rdi
    jz 2f
1:  VIEW_READ
    movq %rax,(%rsi)
    addq $8,%rsi
    decq %r8
    jnz 1b
2:
    END
    retq

// ebx is the arity. r9d indexes evaluated arguments in source order.
LviewArgumentAddress:
    BEGIN
    .byte 0x48,0x8b,0x7c,0x24
    END
    leal -1(%rbx),%eax
    subl %r9d,%eax
    shll $3,%eax
    movb %al,(%r15)
    incq %r15
    retq

LcommitDescriptor:
    BEGIN
    movq (%rdi),%r8
    testq %r8,%r8
    jz 2f
    movq BUF_DATA(%rdi),%rsi
    movq BUF_INIT(%rdi),%rdi
    testq %rdi,%rdi
    jz 2f
    pushq %rax
    // Compare widened bit patterns before writing. A rejected operation
    // or an untouched tail must preserve the original bytes, including
    // signaling NaNs that would otherwise be quieted by f32 conversion.
1:  movq %rdi,%xmm1
    VIEW_READ
    cmpq (%rsi),%rax
    je 3f
    movq %xmm1,%rdi
    movq (%rsi),%rax
    pushq %rsi
    VIEW_WRITE
    popq %rsi
3:  addq $8,%rsi
    decq %r8
    jnz 1b
    popq %rax
2:
    END
    retq
