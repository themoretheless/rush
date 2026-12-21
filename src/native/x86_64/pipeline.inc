#define PR_A     0
#define PR_B     8
#define PR_STEP  16
#define PR_FIRST 24
#define PR_FLAGS 32
#define PR_END   40
#define PR_SIZE  48
// Fuse both sources into one loop. The second private slot is the
// exclusive upper bound for a range or the evaluated buffer descriptor.
LbufferPipeline:
    NEXT
    // Borrow through all stages. Apply the same restrictions as a chunk
    // callback so a stage cannot transfer this buffer to a worker.
    movl FEATURES(%r13),%eax
    andl $RX_CHUNK,%eax
    pushq %rax
    orl $RX_CHUNK,FEATURES(%r13)
    callq Lpipeline
    popq %rax
    andl $~RX_CHUNK,FEATURES(%r13)
    orl %eax,FEATURES(%r13)
    stc
    retq
// Descriptor ranges share the scalar partitioner. Workers read the
// immutable source from a private slot and partition element indices.
LrangePipeline:
    GUARD
    pushq %rbx
    pushq LIVE(%rbp)
    movl NSLOTS(%rbp),%ebx
    cmpl $60,%ebx
    ja _rx_reject
    addl $4,NSLOTS(%rbp)
    callq LrangeValidate
    leal 3(%rbx),%eax
    callq Lstore
    callq LrangeSize
    leal 1(%rbx),%eax
    callq Lstore
    BEGIN
    xorl %eax,%eax
    END
    movl %ebx,%eax
    callq Lstore
    callq LparallelPlan
    movl $TY_RANGE,%r12d
    jmp LpipelineStart
Lpipeline:
    andl $~RX_LOCAL,FEATURES(%r13)
    GUARD
    pushq %rbx
    pushq LIVE(%rbp)
    movl NSLOTS(%rbp),%ebx
    cmpl $61,%ebx
    ja _rx_reject
    addl $3,NSLOTS(%rbp)
    cmpl $TOK_IDENT,-STEP(%r14)
    je LpipelineBuffer
    // Literal-bounds compile-time periodic folding (zero loop emitted).
    cmpl $TOK_LPAREN,(%r14)
    jne 5f
    cmpl $TOK_INT,STEP(%r14)
    jne 5f
    cmpl $TOK_COMMA,(2*STEP)(%r14)
    jne 5f
    cmpl $TOK_INT,(3*STEP)(%r14)
    jne 5f
    cmpl $TOK_RPAREN,(4*STEP)(%r14)
    jne 5f
    pushq %r14
    addq $(5*STEP),%r14
    subq $PR_SIZE,%rsp
    movq %rsp,%rdi
    callq LtryPeriodic
    jc 4f
    movq %rsp,%rdi
    movq 48(%rsp),%rax
    movq (STEP+8)(%rax),%rsi
    movq (3*STEP+8)(%rax),%rdx
    callq LperiodReduce
    jc 4f
    movq PR_END(%rsp),%r14
    addq $PR_SIZE,%rsp
    addq $8,%rsp
    callq LprEmitMovRcx
    BEGIN
    movq %rcx,%rax
    END
    xorl %r12d,%r12d
    popq LIVE(%rbp)
    popq %rbx
    retq
4:  addq $PR_SIZE,%rsp
    popq %r14
5:
    REQUIRE(TOK_LPAREN)
    callq Lexpr
    callq LawaitValue
    testl %r12d,%r12d
    jnz _rx_reject
    movl %ebx,%eax
    callq Lstore
    REQUIRE(TOK_COMMA)
    callq Lexpr
    callq LawaitValue
    testl %r12d,%r12d
    jnz _rx_reject
    REQUIRE(TOK_RPAREN)
    leal 1(%rbx),%eax
    callq Lstore
    // Dynamic-bounds inline O(1) periodic fast path (falls through to serial loop).
    subq $PR_SIZE,%rsp
    movq %rsp,%rdi
    callq LtryPeriodic
    jc 6f
    movq %rsp,%rdi
    callq LemitPeriodicInline
    addq $PR_SIZE,%rsp
    pushq %rax                  // done_jmp patch site (saved across LpipelineStart)
    xorl %eax,%eax              // serial fallback planner (no parallel overhead)
    xorl %r12d,%r12d
    jmp LpipelineStartPeriodic
6:  addq $PR_SIZE,%rsp
    callq LparallelPlan
    xorl %r12d,%r12d
    jmp LpipelineStart
LpipelineBuffer:
    REQUIRE(TOK_LPAREN)
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    andl $~TY_CONST,%r12d
    leal -TY_I64_BUF(%r12),%eax
    cmpl $(TY_U8_BUF-TY_I64_BUF),%eax
    jbe 1f
    cmpl $TY_F32_BUF,%r12d
    jne _rx_reject
1:  callq LvalidateSpan
    leal 1(%rbx),%eax
    callq Lstore
    BEGIN
    xorl %eax,%eax
    END
    movl %ebx,%eax
    callq Lstore
    xorl %eax,%eax            // the range partitioner requires scalar bounds
LpipelineStart:
    pushq $0                    // no periodic done_jmp patch site
LpipelineStartPeriodic:
    pushq %r14                // first pipe, before any map or filter
    pushq %rax
    BEGIN
    xorl %eax,%eax
    END
    leal 2(%rbx),%eax
    callq Lstore
    callq Ljump                // link any once-only stage initializers
    pushq %rax
    pushq %r15
    pushq %r12
    leal 1(%rbx),%eax
    callq Lload
    cmpl $0,(%rsp)
    je 1f
    cmpl $TY_RANGE,(%rsp)
    je 1f
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    LIVE_SPAN(%rax)
    END
1:
    BEGIN
    movq %rax,%rcx
    END
    movl %ebx,%eax
    callq Lload
    popq %rdx
    cmpl $TY_RANGE,%edx
    je LpipelineRangeRead
    testl %edx,%edx
    jnz LpipelineRead
    BEGIN
    cmpq %rcx,%rax
    .byte 0x0f,0x8d
    END
    callq Lhole
    pushq %rax
    jmp LpipelineStages
LpipelineRangeRead:
    BEGIN
    cmpq %rcx,%rax
    .byte 0x0f,0x83
    END
    callq Lhole
    pushq %rax
    BEGIN
    movq %rax,%rcx
    END
    leal 3(%rbx),%eax
    callq Lload
    BEGIN
    imulq RX_STEP(%rax),%rcx
    addq RX_START(%rax),%rcx
    movq %rcx,%rax
    END
    xorl %r12d,%r12d
    jmp LpipelineStages
LpipelineRead:
    BEGIN
    cmpq (%rcx),%rax
    .byte 0x0f,0x83
    END
    callq Lhole
    pushq %rax
    movl %edx,%eax
    callq LindexType
    testl $RX_VIEWS,FEATURES(%r13)
    jnz 1f
    BEGIN
    movq BUF_DATA(%rcx),%rcx
    movq (%rcx,%rax,8),%rax
    END
    jmp LpipelineStages
1:  BEGIN
    pushq %rcx
    END
    callq LcheckedAddress
    callq LreadElement
LpipelineStages:
    movq (%rsp),%rax
    movl $0,(%rax)
    pushq $0                  // backwards chain of failed filter conditions
Lstage:
    REQUIRE(TOK_PIPE)
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_LPAREN)
    callq LstageKind
    cmpl $6,%eax
    jae LstatefulStage
    cmpl $2,%eax
    jb 1f
    // ARM64 gives staged parallel reductions a task group even when
    // the x86 planner falls back to a serial loop for these captures.
    cmpl $4,%eax
    jb 2f
    leaq -(3*STEP)(%r14),%rcx
    cmpq 40(%rsp),%rcx
    je 2f
    orl $RX_GROUP,FEATURES(%r13)
2:
    testl $1,%eax
    jz Lreduce
    movl $1,%eax
    callq Lint
    jmp Lreduce
1:  andl $~RX_LOCAL,FEATURES(%r13) // callbacks may allocate per item
    pushq %rax
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_FAT_ARROW)
    movl NSLOTS(%rbp),%ecx
    cmpl $64,%ecx
    jae _rx_reject
    incl NSLOTS(%rbp)
    btsq %rcx,LIVE(%rbp)
    movl %ecx,%edi
    shll $4,%edi
    movq %rax,SLOTS(%rbp,%rdi)
    movl %r12d,SLOTS+TYPE(%rbp,%rdi)
    movl %ecx,%eax
    pushq %rax
    callq Lstore
    incl STAGE_DEPTH(%rbp)
    cmpl $TOK_LBRACE,(%r14)
    jne 2f
    pushq %rbx
    callq LstageBlock
    popq %rbx
    jmp 3f
2:  callq Lexpr
3:  decl STAGE_DEPTH(%rbp)
    REQUIRE(TOK_RPAREN)
    popq %r8
    popq %rax
    movq 56(%rsp),%rcx
    movq %rcx,LIVE(%rbp)
    testl %eax,%eax
    jz Lstage
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    pushq %r8
    callq Ltruth
    callq Lfalse
    popq %r8
    movq %rsp,%rdi
    callq LarmLink
    movl %r8d,%eax
    callq Lload
    jmp Lstage
Lreduce:
    REQUIRE(TOK_RPAREN)
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    pushq %r12
    BEGIN
    pushq %rax
    END
    leal 2(%rbx),%eax
    callq Lload
    popq %rdx
    movl %edx,%r12d
    movl $TOK_PLUS,%eax
    callq Lbinary
LreduceStore:
    leal 2(%rbx),%eax
    callq Lstore
    // The initializer chain runs exactly once, including empty sources.
    movq 24(%rsp),%rax
    movq 16(%rsp),%rcx
    subq %rax,%rcx
    subl $4,%ecx
    movl %ecx,(%rax)
    popq %rax
    callq LarmBind
    pushq %r12
    movl %ebx,%eax
    callq Lload
    BEGIN
    incq %rax
    END
    movl %ebx,%eax
    callq Lstore
    BEGIN
    .byte 0xe9
    END
    movq 16(%rsp),%rax
    callq Lback
    movq 8(%rsp),%rax
    callq LarmBind
    popq %rdx
    addq $24,%rsp
    popq %r8
    addq $8,%rsp
    popq %rsi                   // optional periodic done_jmp patch site
    popq LIVE(%rbp)
    pushq %rsi
    pushq %rdx
    leal 2(%rbx),%eax
    callq Lload
    popq %r12
    testq %r8,%r8
    jz 1f
    movq %r8,%rax
    callq LparallelCall
1:  popq %rax
    testq %rax,%rax
    jz 2f
    callq Lbind
    xorl %r12d,%r12d
2:  popq %rbx
    retq

// Exact interned names. Map/filter are 0/1, sum/count are 2/3 and
// par_sum/par_count are 4/5. The planner and emitter share this dispatch.
LstageKind:
    xorl %eax,%eax
    cmpl $0x0070616d,(%rdx)
    je 3f
    incl %eax
    movabsq $0x7265746c6966,%rdi
    cmpq %rdi,(%rdx)
    je 3f
    incl %eax
    cmpl $0x5f726170,(%rdx)
    jne 1f
    addq $4,%rdx
    addl $2,%eax
1:  cmpl $0x006d7573,(%rdx)
    je 3f
    incl %eax
    cmpl $0x6e756f63,(%rdx)
    jne LstatefulKind
    cmpw $0x74,4(%rdx)
    jne _rx_reject
3:  retq

#include "stage_returns.inc"
#include "periodic.inc"
#include "stage_state.inc"
#include "parallel.inc"
