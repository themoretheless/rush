#define PR_A     0
#define PR_B     8
#define PR_STEP  16
#define PR_FIRST 24
#define PR_FLAGS 32
#define PR_END   40
#define PR_SIZE  48
#define STAGE_PAR 12
#define STAGE_CANCEL 13
#define STAGE_ANY 14
#define STAGE_FIRST 15
#define STAGE_ALL 16
#define PIPE_PAR 0xff
#define PIPE_CANCEL 0xff00
#define PIPE_BUFFER 0xff0000
#define PIPE_CONTROLS 0x1000000
#define PIPE_SERIAL 0x2000000
#define PIPE_MAPPED 0x4000000
#define PIPE_WINDOW 0x8000000
// Fuse sources into one loop. The second private slot is the
// exclusive upper bound for a range or the evaluated buffer descriptor.
LbufferPipeline:
    NEXT
    // Borrow through all stages. Apply the same restrictions as a chunk
    // callback so a stage cannot transfer this buffer to a worker.
    movl FEATURES(%r13),%eax
    andl $RX_CHUNK,%eax
    pushq %rax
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
    movl $TY_RANGE,%r12d
    jmp LpipelinePlan
Lpipeline:
    GUARD
    pushq %rbx
    pushq LIVE(%rbp)
    movl NSLOTS(%rbp),%ebx
    cmpl $61,%ebx
    ja _rx_reject
    addl $3,NSLOTS(%rbp)
    cmpl $TOK_IDENT,-STEP(%r14)
    je LpipelineBuffer
    andl $~RX_LOCAL,FEATURES(%r13)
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
    xorl %esi,%esi
    xorl %r12d,%r12d
    jmp LpipelineStartPeriodic
6:  addq $PR_SIZE,%rsp
    xorl %r12d,%r12d
    jmp LpipelinePlan
LpipelineBuffer:
    REQUIRE(TOK_LPAREN)
    // LstdBuiltin matched the entire interned name before borrowing.
    cmpb $116,(%rdx)           // tensor_iter
    jne 1f
    andl $~RX_LOCAL,FEATURES(%r13)
    jmp LtensorPipeline
1:  callq Lexpr
    REQUIRE(TOK_RPAREN)
    andl $~TY_CONST,%r12d
    callq LpipelineValidateBuffer
    callq LprepareWindow
LpipelineBound:
    // Borrow after evaluating the source once. This lets a factory produce
    // the source while keeping calls and transfers forbidden in the stages.
    leal 1(%rbx),%eax
    callq Lstore
    BEGIN
    xorl %eax,%eax
    END
    movl %ebx,%eax
    callq Lstore
    // The source is already borrowed. Evaluate synchronous initializers
    // under the same transfer/escape restrictions as a scoped helper.
    movl FEATURES(%r13),%eax
    andl $RX_LOCKED,%eax
    pushq %rax
    orl $RX_LOCKED,FEATURES(%r13)
    callq LprepareControls
    popq %rax
    andl $~RX_LOCKED,FEATURES(%r13)
    orl %eax,FEATURES(%r13)
    orl $RX_CHUNK,FEATURES(%r13)
    testq %r12,%r12
    js LwindowPlan
    testl $PIPE_PAR,%esi
    jz 2f
    jmp 1f
LpipelinePlan:
    callq LprepareControls
1:  testl $PIPE_SERIAL,%esi
    jnz 2f
    callq LparallelPlan
    jmp LpipelineStart
2:  xorl %eax,%eax
LpipelineStart:
    pushq $0                    // no periodic done_jmp patch site
LpipelineStartPeriodic:
    pushq %rsi                // prepared pipeline controls, or zero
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
    testl $PIPE_BUFFER,40(%rsp)
    jnz 1f
    cmpq $0,(%rsp)
    je 1f
    // Ranges and tensors both store a scalar bound. For a tensor the
    // source tag is the address of the inline layout helper (> TY_RANGE).
    cmpq $TY_RANGE,(%rsp)
    jae 1f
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
    testl $PIPE_BUFFER,32(%rsp)
    jnz LpipelineRangeRead
    cmpq $TY_RANGE,%rdx
    jae LpipelineRangeRead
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
    testq %rdx,%rdx
    js LwindowIndex
    BEGIN
    movq %rax,%rcx
    END
    pushq %rdx
    movzbl 50(%rsp),%eax      // private slot + 1 for a windowed buffer
    testl %eax,%eax
    jz 1f
    decl %eax
    callq Lload
    popq %rdx
    BEGIN
    xchgq %rax,%rcx
    END
    testl $RX_TRACK,FEATURES(%r13)
    jz LpipelineBufferElement
    BEGIN
    LIVE_SPAN(%rcx)
    END
    jmp LpipelineBufferElement
1:  leal 3(%rbx),%eax
    callq Lload
    popq %rdx
    cmpq $TY_RANGE,%rdx
    ja LtensorRead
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
LpipelineBufferElement:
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
    movzbl 49(%rsp),%eax
    testl %eax,%eax
    jz Lstage
    callq LcancelProbe
Lstage:
    REQUIRE(TOK_PIPE)
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_LPAREN)
    callq LstageKind
    testq %r12,%r12
    js LwindowMap
    cmpl $STAGE_ANY,%eax
    jae LearlyStage
    cmpl $STAGE_PAR,%eax
    jae LconfigStage
    cmpl $6,%eax
    jb 3f
    cmpl $7,%eax
    ja 3f
    testl $PIPE_WINDOW,48(%rsp)
    jnz _rx_reject
    testl $PIPE_CONTROLS,48(%rsp)
    jnz LconfigStage
3:
    cmpl $11,%eax
    je LcollectStage
    cmpl $6,%eax
    jae LstatefulStage
    cmpl $2,%eax
    jb 1f
    // ARM64 gives staged parallel reductions a task group even when
    // the x86 planner falls back to a serial loop for these captures.
    cmpl $4,%eax
    jb 2f
    testl $PIPE_WINDOW,48(%rsp)
    jnz _rx_reject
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
1:
LpipelineLambda:
    // Window loops have scalar stages only. LaccountReserve revokes
    // RX_LOCAL on any per-item allocation under STAGE_DEPTH.
    testl $PIPE_WINDOW,48(%rsp)
    jnz 1f
    andl $~RX_LOCAL,FEATURES(%r13)
1:
    pushq %rax
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_FAT_ARROW)
    callq LpipelineParameter
    pushq %rax
    callq Lstore
LpipelineLambdaBody:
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
    movq 64(%rsp),%rcx
    movq %rcx,LIVE(%rbp)
    testl $PIPE_WINDOW,48(%rsp)
    jz 4f
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
4:
    testl %eax,%eax
    jz Lstage
    cmpl $STAGE_ALL,%eax
    je LallPredicate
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
// A stage parameter always shadows enclosing locals. Never reuse a row
// from the outer scope, even when the value types happen to match.
LpipelineParameter:
    movq %rax,%rdx
    callq LstagePrivate
LpipelineBinding:
    btsq %rax,LIVE(%rbp)
    movl %eax,%edi
    shll $4,%edi
    movq %rdx,SLOTS(%rbp,%rdi)
    movl %r12d,SLOTS+TYPE(%rbp,%rdi)
    retq
LconfigStage:
    testl $PIPE_CONTROLS,48(%rsp)
    jz _rx_reject
    movq %r14,%r8
    callq LskipConfig
    movq %r8,%r14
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
    popq %rdi
    popq %rsi                   // optional periodic done_jmp patch site
    popq LIVE(%rbp)
    pushq %rsi
    pushq %rdi
    pushq %rdx
    leal 2(%rbx),%eax
    callq Lload
    popq %r12
    popq %rdi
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

LpipelineValidateBuffer:
    leal -TY_I64_BUF(%r12),%eax
    cmpl $(TY_U8_BUF-TY_I64_BUF),%eax
    jbe LvalidateSpan
    cmpl $TY_F32_BUF,%r12d
    jne _rx_reject
    jmp LvalidateSpan

// Initialize the destination once (including empty sources). The output
// cursor advances only for accepted elements, independently of the source.
LcollectStage:
    pushq %rax
    pushq %r12
    callq LstageSwitch
    callq Lgroup
    callq LpipelineValidateBuffer
    movl %r12d,%eax
    callq LbufferElementType
    cmpl (%rsp),%eax
    jne _rx_reject
    callq LstagePrivate
    movq %rax,(%rsp)
    callq Lstore
    callq LstageSwitch
    popq %rax
    movq %r12,(%rsp)
    BEGIN
    movq %rax,%rsi
    END
    callq Lload
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    LIVE_SPAN(%rax)
    END
1:  BEGIN
    movq %rax,%rcx
    END
    leal 2(%rbx),%eax
    callq Lload
    popq %rdx
    BEGIN
    cmpq (%rcx),%rax
    .byte 0x0f,0x83
    END
    callq Lhole
    leaq 8(%rsp),%rdi
    callq LarmLink
    BEGIN
    pushq %rax
    pushq %rcx
    END
    callq LcheckedAddress
    BEGIN
    pushq %rax
    movq %rsi,%rax
    END
    movl %edx,%eax
    callq LpackElement
    callq LstoreView
    BEGIN
    popq %rax
    incq %rax
    END
    xorl %r12d,%r12d
    jmp LreduceStore

// Exact interned names. Map/filter are 0/1, sum/count are 2/3,
// par_sum/par_count are 4/5 and collect_into is 11. The planner and
// emitter share this dispatch.
LstageKind:
    cmpl $0x00796e61,(%rdx)     // any
    jne 6f
    movl $STAGE_ANY,%eax
    retq
6:  cmpl $0x006c6c61,(%rdx)     // all
    jne 6f
    movl $STAGE_ALL,%eax
    retq
6:  movabsq $0x7473726966,%rdi  // first
    cmpq %rdi,(%rdx)
    jne 6f
    movl $STAGE_FIRST,%eax
    retq
6:  movabsq $0x6c65636e6163,%rdi // cancel
    cmpq %rdi,(%rdx)
    jne 6f
    movl $STAGE_CANCEL,%eax
    retq
6:  cmpl $0x00726170,(%rdx)     // par
    jne 5f
    movl $STAGE_PAR,%eax
    retq
5:
    xorl %eax,%eax
    cmpl $0x0070616d,(%rdx)
    je 3f
    incl %eax
    movabsq $0x7265746c6966,%rdi
    cmpq %rdi,(%rdx)
    je 3f
    incl %eax
    movabsq $0x5f7463656c6c6f63,%rdi   // collect_into
    cmpq %rdi,(%rdx)
    jne 4f
    cmpl $0x6f746e69,8(%rdx)
    jne _rx_reject
    cmpb $0,12(%rdx)
    jne _rx_reject
    movl $11,%eax
    retq
4:  cmpl $0x5f726170,(%rdx)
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
#include "pipeline_control.inc"
#include "pipeline_windows.inc"
