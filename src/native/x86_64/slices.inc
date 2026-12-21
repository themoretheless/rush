// An index and a slice evaluate the base and each bound exactly once.
// Keep the descriptor at the top of the generated stack for ^n operands.
LindexValue:
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jb LopReadIndex
    callq LfixedIndex
    jc 1f
    pushq %r12
    callq LindexStart
    cmpl $TY_RANGE,%r12d
    je LsliceFromRange
    cmpl $TOK_DOTDOT,(%r14)
    je Lslice
    cmpl $TOK_DOTDOT_EQ,(%r14)
    je Lslice
    popq %rax
    callq Laddress
1:  callq LreadElement
    cmpl $TOK_DOT,(%r14)
    jne LcopyArrayValue
    cmpl $TOK_LPAREN,(2*STEP)(%r14)
    je LcopyArrayValue
    retq
LindexStart:
    callq LvalidateBuffer
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_LBRACKET)
    cmpl $TOK_DOTDOT,(%r14)
    je 1f
    cmpl $TOK_DOTDOT_EQ,(%r14)
    je 1f
    cmpl $TOK_CARET,(%r14)
    je Lbound
    callq LnoRange
    callq LawaitValue
    cmpl $TY_RANGE,%r12d
    je 2f
    testl %r12d,%r12d
    jnz LtypeError
2:  retq
1:  xorl %eax,%eax
    jmp Lint
Lbound:
    cmpl $TOK_CARET,(%r14)
    jne LboundExpr
    NEXT
    callq LboundExpr
    BEGIN
    movq (%rsp),%rcx
    movq (%rcx),%rcx
    subq %rax,%rcx
    movq %rcx,%rax
    END
    retq
LboundExpr:
    callq LnoRange
    callq LawaitValue
    testl %r12d,%r12d
    jnz LtypeError
    retq

Lslice:
    movl (%r14),%eax
    NEXT
    BEGIN
    pushq (%rsp)
    movq %rax,8(%rsp)
    END
    cmpl $TOK_RBRACKET,(%r14)
    jne 1f
    cmpl $TOK_DOTDOT_EQ,%eax
    je _rx_reject
    BEGIN
    movq (%rsp),%rax
    movq (%rax),%rax
    END
    jmp 2f
1:  pushq %rax
    callq Lbound
    popq %rdx
    cmpl $TOK_DOTDOT_EQ,%edx
    jne 2f
    // Saturate inclusive INT64_MAX before clipping to the buffer length.
    BEGIN
    movq %rax,%rcx
    incq %rcx
    cmovnoq %rcx,%rax
    END
2:  REQUIRE(TOK_RBRACKET)
    popq %r12
    BEGIN
    popq %rsi
    popq %rdi
    xorl %ecx,%ecx
    testq %rdi,%rdi
    cmovsq %rcx,%rdi
    cmpq (%rsi),%rdi
    cmovgq (%rsi),%rdi
    cmpq (%rsi),%rax
    cmovgq (%rsi),%rax
    cmpq %rdi,%rax
    cmovlq %rdi,%rax
    subq %rdi,%rax
    END
LsliceResult:
    cmpl $TY_STR,%r12d
    je LsliceString
    // A tracked header joins the same region as its backing store.
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    pushq %rax
    pushq %rdi
    pushq %rsi
    movq %rsi,%rdx
    xorl %eax,%eax
    END
    movl $LEASE_SLICE,%eax
    callq LtrackedAlloc
    BEGIN
    popq %rsi
    popq %rdi
    END
    jmp 2f
1:  BEGIN
    pushq %rax
    movl $2,%eax
    END
    callq Lallocate
    BEGIN
    leaq 16(%rax),%rax
    END
2:  BEGIN
    movq BUF_DATA(%rsi),%rcx
    leaq (%rcx,%rdi,8),%rcx
    movq %rcx,BUF_DATA(%rax)
    movq BUF_INIT(%rsi),%rcx
    END
    testl $RX_VIEWS,FEATURES(%r13)
    jz LsliceReady
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $ARRAY_BASE,%eax
    jae LsliceReady
    BEGIN
    testq %rcx,%rcx
    jz 2f
    shlq $5,%rdi
    testb $1,%cl
    jnz 1f
    addq %rdi,%rdi
1:  addq %rdi,%rcx
2:
    END
LsliceReady:
    BEGIN
    movq %rcx,BUF_INIT(%rax)
    popq (%rax)
    END
    retq
LsliceString:
    // Strings retain their contiguous, immutable byte representation.
    callq Lallocate
    BEGIN
    leaq 8(%rsi,%rdi,8),%rsi
    leaq 8(%rax),%rdi
    movq (%rax),%rcx
    rep movsq
    END
    retq

#include "range_slices.inc"
