#include "debug_layout.inc"
// The frame reserves four bytes for the debug function index.
// Zero denotes main. Other values index the permanent interned name pool.
#if (DEBUG_NAME+4) > FRAME_SIZE
#error Debug function index exceeds frame size
#endif
LdebugFunction:
    movq (%rbx),%rax
    movq NAME_BASE(%r13),%rcx
    subq %rcx,%rax
    cmpq $(NAME_SIZE*NAME_LIMIT),%rax
    jae 1f
    incq %rax
    movl %eax,DEBUG_NAME(%rbp)
1:  retq

// Direct calls go through the current validated generation. Changing
// code never makes an installed RX mapping writable, even temporarily.
LdebugIndex:
    movq %rbx,%rax
    leaq FUNCTIONS(%r13),%rcx
    subq %rcx,%rax
    cmpq $(FN_SIZE*FN_LIMIT),%rax
    jae 1f
    movl $FN_SIZE,%ecx
    xorl %edx,%edx
    divl %ecx
    testl %edx,%edx
    jnz 1f
    clc
    retq
1:  stc
    retq
LdebugCall:
    callq LdebugIndex
    jc LdirectCall
    pushq %rax
    movq COMPILE_INIT(%r13),%rax
    movq DG_OWNER(%rax),%rax
    callq Limm
    BEGIN
    movq DB_ACTIVE(%rax),%rax
    .byte 0xff,0x90                // callq *disp32(%rax)
    END
    popq %rax
    leal DG_TARGETS(,%rax,8),%eax
    EMIT32
    retq

// rax is a token on the user tape. Convert to its packed source span.
LdebugSpan:
    subq TOKENS(%r13),%rax
    shrq $1,%rax
    addq SPANS(%r13),%rax
    retq
LdebugSeal:
    pushq %rbx
    movq COMPILE_INIT(%r13),%r8
    movq NAME_BASE(%r13),%rsi
    leaq DG_NAMES(%r8),%rdi
    movl NNAMES(%r13),%ecx
    shll $(NAME_SHIFT-3),%ecx
    rep movsq
    movl NFNS(%r13),%ecx
    movl %ecx,DG_COUNT(%r8)
    leaq FUNCTIONS(%r13),%rbx
    leaq DG_RECORDS(%r8),%rdi
    xorl %r9d,%r9d
1:  cmpl NFNS(%r13),%r9d
    jae 8f
    movq F_ENTRY(%rbx),%rax
    movq %rax,DG_TARGETS(%r8,%r9,8)
    movq $0,DF_NAME(%rdi)
    movq $0,DF_START(%rdi)
    movl F_RETURN(%rbx),%eax
    movl %eax,DF_RESULT(%rdi)
    movzwl F_COUNT(%rbx),%eax
    movl %eax,DF_ARITY(%rdi)
    movdqu F_ACTUAL(%rbx),%xmm0
    movdqu F_ACTUAL+16(%rbx),%xmm1
    movdqu %xmm0,DF_TYPES(%rdi)
    movdqu %xmm1,DF_TYPES+16(%rdi)
    movl F_MUT(%rbx),%eax
    movl %eax,DF_MUT(%rdi)
    movq (%rbx),%rax
    movq NAME_BASE(%r13),%rcx
    subq %rcx,%rax
    cmpq $(NAME_SIZE*NAME_LIMIT),%rax
    jae 7f
    leaq DG_NAMES(%r8,%rax),%rax
    movq %rax,DF_NAME(%rdi)
    cmpq $0,F_TPARAMS(%rbx)
    jne 7f
    cmpl $0,F_OWNER(%rbx)
    jne 7f
    cmpb $0,F_LAMBDA(%rbx)
    jne 7f
    movq F_PARAMS(%rbx),%rax
    subq $(3*STEP),%rax
    cmpq TOKENS(%r13),%rax
    jb 7f
    cmpq SOURCE(%r13),%rax
    jae 7f
    cmpl $TOK_KW_FN,(%rax)
    jne 7f
    callq LdebugSpan
    movl (%rax),%eax
    andl $(MAX_SOURCE-1),%eax
    movl %eax,DF_START(%rdi)
    movq F_END(%rbx),%rax
    subq $STEP,%rax
    cmpq TOKENS(%r13),%rax
    jb 7f
    cmpq SOURCE(%r13),%rax
    jae 7f
    callq LdebugSpan
    movl (%rax),%eax
    andl $(MAX_SOURCE-1),%eax
    incl %eax
    movl %eax,DF_END(%rdi)
7:  addq $FN_SIZE,%rbx
    addq $DF_SIZE,%rdi
    incl %r9d
    jmp 1b
8:  popq %rbx
    retq

LdebugSite:
    pushq $0
    jmp LdebugEmitSite
LdebugForced:
    pushq $1
LdebugEmitSite:
    cmpq TOKENS(%r13),%r14
    jb 9f
    cmpq SOURCE(%r13),%r14
    jae 9f
    pushq %rbx
    pushq %rax
    movq COMPILE_INIT(%r13),%rbx
    // Preserve the arena, guard, unwind anchor and current expression.
    BEGIN
    pushq %rax
    pushq %r9
    pushq %r10
    pushq %r11
    movq %rsp,%r8
    andq $-16,%rsp
    subq $16,%rsp
    movq %r8,(%rsp)
    movq %rbp,%rdx
    movq %r9,%rcx
    .byte 0x48,0x8d,0x35          // lea site(%rip),%rsi
    END
    callq Lhole
    pushq %rax
    BEGIN
    movq DS_GEN(%rsi),%rdi
    movq DG_OWNER(%rdi),%rdi
    callq *DB_HOOK(%rdi)
    movq (%rsp),%rsp
    popq %r11
    popq %r10
    popq %r9
    popq %rax
    END
    callq Ljump
    xchgq %rax,(%rsp)
    callq Lbind
    leaq DS_LOCALS(%r15),%rdi
    cmpq LIMIT(%r13),%rdi
    ja LcodeFull
    movq %rbx,DS_GEN(%r15)
    movq %r14,%rax
    callq LdebugSpan
    movl 4(%rax),%ecx
    movl %ecx,DS_LINE(%r15)
    movl DEBUG_NAME(%rbp),%ecx
    testl %ecx,%ecx
    jnz 1f
    movl (%rax),%eax
    andl $(MAX_SOURCE-1),%eax
    cmpl DG_PREFIX(%rbx),%eax
    jae 2f
    movl %eax,DG_PREFIX(%rbx)
    jmp 2f
1:  leaq DG_NAMES-1(%rbx,%rcx),%rcx
2:  movq %rcx,DS_NAME(%r15)
    movl $0,DS_COUNT(%r15)
    movl 24(%rsp),%eax
    movl %eax,DS_BP(%r15)
    movq %r15,%r8
    addq $DS_LOCALS,%r15
    movq MOVED(%rbp),%r9
    notq %r9
    andq LIVE(%rbp),%r9
4:  testq %r9,%r9
    jz 7f
    bsfq %r9,%r10
    btrq %r10,%r9
    movl %r10d,%edx
    shll $4,%edx
    movq SLOTS(%rbp,%rdx),%rax
    movq NAME_BASE(%r13),%rcx
    subq %rcx,%rax
    cmpq $(NAME_SIZE*NAME_LIMIT),%rax
    jae 4b
    testl $(NAME_SIZE-1),%eax
    jnz 4b
    leaq DBL_SIZE(%r15),%rcx
    cmpq LIMIT(%r13),%rcx
    ja LcodeFull
    leaq DG_NAMES(%rbx,%rax),%rax
    movq %rax,DBL_NAME(%r15)
    movl SLOTS+TYPE(%rbp,%rdx),%eax
    movl %eax,DBL_TYPE(%r15)
    movw %r10w,DBL_SLOT(%r15)
    movw SLOTS+MUT(%rbp,%rdx),%ax
    movw %ax,DBL_MUT(%r15)
    incl DS_COUNT(%r8)
    addq $DBL_SIZE,%r15
    jmp 4b
7:  popq %rax
    callq Lbind
    popq %rax
    popq %rbx
9:  addq $8,%rsp
    retq

// Emit the explicit stop at the call, even in a nested expression.
LdebugBreak:
    testl $RX_DEBUG,FEATURES(%r13)
    jz 1f
    callq LdebugForced
1:  addq $(2*STEP),%r14
    REQUIRE(TOK_RPAREN)
    xorl %eax,%eax
    callq Lint
    stc
    retq
