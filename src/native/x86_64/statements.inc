// Loop bodies discard the block result. Nested expression blocks still
// check both types, even when their enclosing loop has no result.
LdiscardBlock:
    movl $1,%eax
    jmp LenterValueBlock
LthenBlock:
    // A statement's then-block may itself end in an unused statement.
    // Remember this context until we can inspect the closing delimiter.
    movl $2,%eax
    cmpl $1,DISCARD_BLOCK(%rbp)
    jne LenterValueBlock
    jmp LdiscardBlock
Lblock:
    xorl %eax,%eax
LenterValueBlock:
    GUARD
    xchgl %eax,DISCARD_BLOCK(%rbp)
    pushq %rax
    REQUIRE(TOK_LBRACE)
    cmpl $TOK_RBRACE,(%r14)
    jne 1f
    xorl %eax,%eax
    callq Lint
1:  callq Lstatements
    REQUIRE(TOK_RBRACE)
    popq %rax
    movl %eax,DISCARD_BLOCK(%rbp)
    retq
Lstatements:
    movl (%r14),%eax
    testl %eax,%eax
    jz Lstop
    cmpl $TOK_RBRACE,%eax
    je Lstop
    cmpl $TOK_SEMI,%eax
    je Lskip
    cmpl $TK_READONLY,%eax
    jne 9f
    NEXT
    cmpl $TOK_KW_STRUCT,(%r14)
    jne _rx_reject
    jmp LskipStruct
9:  cmpl $TOK_KW_TRAIT,%eax
    je 8f
    cmpl $TOK_KW_IMPL,%eax
    jne 1f
8:
    movq 8(%r14),%rax
    cmpq %r14,%rax
    jbe _rx_reject
    movq %rax,%r14
    jmp Lstatements
1:  cmpl $TOK_KW_STRUCT,%eax
    je LskipStruct
    cmpl $TOK_KW_ENUM,%eax
    je LskipEnum
    cmpl $TOK_KW_ASYNC,%eax
    je Lskip
    cmpl $TOK_KW_FN,%eax
    je LskipFn
    testl $RX_DEBUG,FEATURES(%r13)
    jz 1f
    callq LdebugSite
1:
    cmpl $TOK_KW_LET,%eax
    je Lbinding
    cmpl $TOK_KW_MUT,%eax
    je Lbinding
    cmpl $TOK_KW_IF,%eax
    je Lif
    cmpl $TOK_KW_RETURN,%eax
    je Lreturn
    cmpl $TOK_KW_FOR,%eax
    je Lloop
    cmpl $TOK_KW_WHILE,%eax
    je Lloop
    cmpl $TOK_KW_LOOP,%eax
    je Lloop
    cmpl $TOK_KW_BREAK,%eax
    je Ltransfer
    cmpl $TOK_KW_CONTINUE,%eax
    je Ltransfer
    cmpl $TOK_IDENT,%eax
    jne Lstandalone
    movl STEP(%r14),%eax
    cmpl $TOK_DOT,%eax
    je LfieldStatement
    cmpl $TOK_LBRACKET,%eax
    je LindexStatement
    cmpl $TOK_COLON,%eax
    je Llabeled
    cmpl $TOK_EQ,%eax
    je Lassign
    cmpl $TOK_PLUS_EQ,%eax
    jb Lstandalone
    cmpl $TOK_SLASH_EQ,%eax
    jbe Lassign
    cmpl $TOK_PERCENT_EQ,%eax
    je Lassign
    cmpl $TOK_AMP_EQ,%eax
    jb Lstandalone
    cmpl $TOK_SHR_EQ,%eax
    jbe Lassign
Lstandalone:
    callq Lexpr
    jmp Lstatements
Lstop:
    retq
Lskip:
    NEXT
    jmp Lstatements
Lbinding:
    NEXT
    cmpl $TOK_KW_MUT,(%r14)
    jne 1f
    movl $TOK_KW_MUT,%eax
    NEXT
1:  cmpl $TOK_KW_MUT,%eax
    sete %al
    movzbl %al,%eax
    cmpl $TOK_LPAREN,(%r14)
    je Ldestructure
    cmpl $TOK_LBRACE,(%r14)
    je Ldestructure
    pushq %rax
    pushq 8(%r14)
    REQUIRE(TOK_IDENT)
    callq Lannotation
    pushq %rax
    REQUIRE(TOK_EQ)
    cmpl $TOK_LPAREN,(%r14)
    je LlambdaStart
LordinaryBinding:
    callq LexprMove
    popq %rax
    cmpl $-1,%eax
    je 2f
    cmpl $0,8(%rsp)
    jne 3f
    callq LmakeReadonly
3:  callq Lconvert
2:  callq LenumRequireBound
    popq %rax
    popq %rdx
    movl NSLOTS(%rbp),%r8d
    callq Ldeclare
    testl $RX_LOCKED,FEATURES(%r13)
    jz 1f
    // A reused row may also reach this join from a borrowed initializer.
    cmpl %r8d,%eax
    jne 1f
    callq LnoteFreshBuffer
1:
    callq Lstore
    jmp Lstatements

Lassign:
    movq 8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    jns 2f
    // A simple write can initialize a mutable row from one predecessor.
    cmpl $TOK_EQ,STEP(%r14)
    jne LassignCapture
    movl NSLOTS(%rbp),%eax
    movq 8(%r14),%rcx
1:  decl %eax
    js LassignCapture
    movl %eax,%edx
    shll $4,%edx
    cmpq %rcx,SLOTS(%rbp,%rdx)
    jne 1b
    btsq %rax,LIVE(%rbp)
2:  movl %eax,%edx
    shll $4,%edx
    cmpl $0,SLOTS+MUT(%rbp,%rdx)
    je LimmutableAssign
    pushq %rax
    movl SLOTS+TYPE(%rbp,%rdx),%edx
    pushq %rdx
    NEXT
LassignOperator:
    movl (%r14),%ecx
    NEXT
    cmpl $TOK_EQ,%ecx
    je 4f
    leaq Lcompound(%rip),%rdi
    movzbl -TOK_PLUS_EQ(%rdi,%rcx),%ecx
    pushq %rcx
    testl %eax,%eax
    js 3f
    callq Lload
3:  BEGIN
    pushq %rax
    END
    callq Lexpr
    popq %rax
    movl (%rsp),%edx
    callq Lbinary
    jmp 5f
4:  callq LexprMove
5:  popq %rax
    callq Lconvert
    // A region-local binding cannot outlive the current arena mark.
    movq REGIONS(%rbp),%rdx
    testq %rdx,%rdx
    jz 6f
    movl (%rsp),%ecx
    cmpl REG_SLOT(%rdx),%ecx
    jbe 7f
    cmpl $TOK_KW_REGION,REG_KIND(%rdx)
    je 6f
7:  callq LregionScalar
6:  popq %rax
    testl %eax,%eax
    js LstoreCapture
    btrq %rax,FRESH_BUFFERS(%rbp)
    btrq %rax,MOVED(%rbp)
    callq Lstore
    jmp Lstatements
Lcompound:
    .byte TOK_PLUS,TOK_MINUS,TOK_STAR,TOK_SLASH
    .space TOK_PERCENT_EQ-TOK_SLASH_EQ-1
    .byte TOK_PERCENT
    .space TOK_AMP_EQ-TOK_PERCENT_EQ-1
    .byte TOK_AMP,TOK_PIPE,TOK_CARET,TOK_SHL,TOK_SHR

Lreturn:
    testl $RX_LOCKED,FEATURES(%r13)
    jz 1f
    // Only the lock callback has a special write-back epilogue. A
    // nested ordinary function returns to the callback as usual.
    cmpq $0,LAMBDA_FN(%rbp)
    jne _rx_reject
1:
    NEXT
    cmpl $TOK_EOF,(%r14)
    je 3f
    cmpl $TOK_SEMI,(%r14)
    je 3f
    cmpl $TOK_RBRACE,(%r14)
    jne 4f
3:  xorl %eax,%eax
    callq Lint
    jmp 5f
4:  callq Lexpr
5:
    cmpq $0,STAGE_RETURNS(%rbp)
    jne LstageReturn
    movl RETTYPE(%rbp),%eax
    cmpl $-1,%eax
    jne 1f
    movl %r12d,RETTYPE(%rbp)
    jmp 2f
1:  callq Lconvert
2:  callq LregionReturn
    callq Lepilogue
    movl $1,DEAD(%rbp)
    jmp Lstatements

// At a join, retain declarations only on paths reaching the next statement.
Lif:
    callq LifBody
    jmp Lstatements
// Only statement branches can establish a binding for later statements.
// An expression can be skipped by short-circuit evaluation.
LifExpression:
    pushq LIVE(%rbp)
    pushq $1
    callq LifBranch
    addq $8,%rsp
    popq LIVE(%rbp)
    retq
LifBody:
    pushq $0
    callq LifBranch
    addq $8,%rsp
    retq
LifBranch:
    GUARD
    NEXT
    cmpl $TOK_KW_LET,(%r14)
    je LifLet
    callq Lexpr
    callq Ltruth
    callq Lfalse
    pushq %rax
    pushq MOVED(%rbp)
    pushq LIVE(%rbp)
    cmpl $0,32(%rsp)
    jne 8f
    callq LthenBlock
    jmp 9f
8:  callq Lblock
9:  callq Ljump
    xchgq %rax,16(%rsp)
    callq Lbind
    popq %rcx
    xchgq %rcx,LIVE(%rbp)
    popq %rdx
    xchgq %rdx,MOVED(%rbp)
    pushq %rdx
    pushq %rcx
    movl DEAD(%rbp),%eax
    pushq %rax
    pushq %r12
    movl $0,DEAD(%rbp)
    cmpl $TOK_KW_ELSE,(%r14)
    je 6f
    // The false branch yields zero. A reference has no scalar default.
    cmpl $TY_FLOAT,%r12d
    ja 9f
    BEGIN
    xorl %eax,%eax
    END
    jmp 2f
9:  movq $-1,(%rsp)
    jmp 2f
6:
    NEXT
    cmpl $TOK_KW_IF,(%r14)
    je 1f
    callq Lblock
    jmp 2f
1:  pushq 48(%rsp)
    callq LifBranch
    popq %rax
    // A chain without a common result is a statement all the way up.
    cmpq $-1,%rax
    jne 2f
    movq $-1,(%rsp)
2:  popq %r9
    popq %rdx
    popq %rcx
    popq %r8
    testl %edx,%edx
    jnz 4f
    cmpl $0,DEAD(%rbp)
    je 3f
    movq %rcx,LIVE(%rbp)
    movq %r8,MOVED(%rbp)
    movl %r9d,%r12d
    movl $0,DEAD(%rbp)
    jmp 4f
3:  andq %rcx,LIVE(%rbp)
    orq %r8,MOVED(%rbp)
    cmpl $-1,%r9d
    je 4f
    cmpl %r9d,%r12d
    je 4f
    movl %r9d,%ecx
    xorl %r12d,%ecx
    cmpl $TY_CONST,%ecx
    jne 8f
    orl $TY_CONST,%r12d
    jmp 4f
    // Only statement tails can promote the integer path.
8:  cmpl $0,16(%rsp)
    jne 7f
    cmpl $1,DISCARD_BLOCK(%rbp)
    je LdiscardBranches
    // With a following statement only the incoming live sets matter.
    // Do not coerce the unused results of two different declarations.
    movq %r14,%rdx
6:  cmpl $TOK_SEMI,(%rdx)
    jne 9f
    addq $STEP,%rdx
    jmp 6b
9:  cmpl $TOK_EOF,(%rdx)
    je 7f
    cmpl $TOK_RBRACE,(%rdx)
    jne LdiscardBranches
    cmpl $2,DISCARD_BLOCK(%rbp)
    jne 7f
    cmpl $TOK_KW_ELSE,STEP(%rdx)
    je 7f
    cmpl $TOK_RBRACE,STEP(%rdx)
    je 7f
    cmpl $TOK_EOF,STEP(%rdx)
    je 7f
LdiscardBranches:
    movl $-1,%r9d
    jmp 4f
7:  movl %r9d,%eax
    callq LtryEnumJoin
    jc 4f
    cmpl $0,16(%rsp)
    jne LtypeError
    movl %r9d,%ecx
    orl %r12d,%ecx
    cmpl $TY_FLOAT,%ecx
    jne _rx_reject
    testl %r12d,%r12d
    jz 5f
    callq Ljump
    xchgq %rax,(%rsp)
    callq Lbind
    xorl %r12d,%r12d
5:  callq Lpromote
4:  popq %rax
    callq Lbind
    cmpl $-1,%r9d
    jne 7f
    movq $-1,8(%rsp)
    xorl %eax,%eax
    jmp Lint
7:  retq

// Loop context on compiler stack: head, break fixup list, label, outer,
// entry live mask and enclosing reachability.
Llabeled:
    movq 8(%r14),%rdx
    addq $(2*STEP),%r14
    jmp LloopStart
Lloop:
    xorl %edx,%edx
    cmpl $TOK_KW_WHILE,(%r14)
    jne LloopStart
    testl $RX_DEBUG,FEATURES(%r13)
    jnz LloopStart
    cmpq $0,REGIONS(%rbp)
    jne LloopStart
    callq LtryInduction
    testl %eax,%eax
    jnz Lstatements
    xorl %edx,%edx
LloopStart:
    // For LxReplace: relocations, code and token in front of the loop
    movl FIXUP_COUNT(%r13),%eax
    pushq %rax
    pushq %r15
    pushq %r14
    testq %rdx,%rdx
    jz 1f
    movq $0,(%rsp)              // labelled
1:  callq LcountTrips
    movl DEPTH(%r13),%ecx
    pushq %rcx
    pushq MOVED(%rbp)
    pushq LIVE(%rbp)
    pushq LOOP(%rbp)
    pushq %rdx
    pushq $0
    pushq %r15
    movq %rsp,LOOP(%rbp)
    movl (%r14),%eax
    NEXT
    cmpl $TOK_KW_FOR,%eax
    je Lfor
    cmpl $TOK_KW_LOOP,%eax
    je 1f
    cmpl $TOK_KW_WHILE,%eax
    jne LsyntaxPrevious
    callq Lexpr
    callq Ltruth
    callq Lfalse
    movl $0,(%rax)
    movq %rax,8(%rsp)
1:
LloopBody:
    cmpl $0,LOCAL_TRIPS(%rbp)
    je 9f
    movl %ebx,LOCAL_SLOT(%rbp)
9:  callq LdiscardBlock
    movl $0,LOCAL_TRIPS(%rbp)
    movl $-1,LOCAL_SLOT(%rbp)
    callq Ljump
    subq $4,%r15
    popq %rax
    callq Lback
    popq %rax
2:  testq %rax,%rax
    jz 3f
    movl (%rax),%edx
    callq Lbind
    testl %edx,%edx
    jz 3f
    subq %rdx,%rax
    jmp 2b
3:  addq $8,%rsp
    popq LOOP(%rbp)
    popq LIVE(%rbp)
    popq MOVED(%rbp)
    addq $8,%rsp
    popq %rdi
    popq %rsi
    popq %rax
    testq %rdi,%rdi
    jz 4f
    callq LxReplace             // eax = relocations in front of the loop
4:  xorl %eax,%eax
    callq Lint
    movl $0,DEAD(%rbp)
    jmp Lstatements

// Collapse unlabelled while i < k { i += 1 / i = i + 1 } and descending > k
// on TY_INT mutable locals to max/min (cmpq + cmovlq/cmovgq).
// Preserves r14 on mismatch; caller zeroes edx on fallback.
LtryInduction:
    cmpl $TOK_IDENT,STEP(%r14)
    jne 9f
    movq (STEP+8)(%r14),%rax
    movq %rax,%r9
    callq Llookup
    testl %eax,%eax
    js 9f
    btq %rax,MOVED(%rbp)
    jc 9f
    movl %eax,%edx
    shll $4,%edx
    cmpl $0,SLOTS+MUT(%rbp,%rdx)
    je 9f
    cmpl $0,SLOTS+TYPE(%rbp,%rdx)
    jne 9f
    movl %eax,%r10d
    movl (2*STEP)(%r14),%eax
    cmpl $TOK_LT,%eax
    je 1f
    cmpl $TOK_GT,%eax
    jne 9f
    movl $1,%r11d
    jmp 2f
1:  xorl %r11d,%r11d
2:  cmpl $TOK_INT,(3*STEP)(%r14)
    jne 9f
    movq (3*STEP+8)(%r14),%r8
    cmpl $TOK_LBRACE,(4*STEP)(%r14)
    jne 9f
    leaq (5*STEP)(%r14),%rsi
    cmpl $TOK_IDENT,(%rsi)
    jne 9f
    cmpq %r9,8(%rsi)
    jne 9f
    movl STEP(%rsi),%eax
    cmpl $TOK_EQ,%eax
    je 4f
    testl %r11d,%r11d
    jnz 3f
    cmpl $TOK_PLUS_EQ,%eax
    jne 9f
    jmp 31f
3:  cmpl $TOK_MINUS_EQ,%eax
    jne 9f
31: cmpl $TOK_INT,(2*STEP)(%rsi)
    jne 9f
    cmpq $1,(2*STEP+8)(%rsi)
    jne 9f
    addq $(3*STEP),%rsi
    jmp 6f
4:  cmpl $TOK_IDENT,(2*STEP)(%rsi)
    jne 9f
    cmpq %r9,(2*STEP+8)(%rsi)
    jne 9f
    movl (3*STEP)(%rsi),%eax
    testl %r11d,%r11d
    jnz 5f
    cmpl $TOK_PLUS,%eax
    jne 9f
    jmp 51f
5:  cmpl $TOK_MINUS,%eax
    jne 9f
51: cmpl $TOK_INT,(4*STEP)(%rsi)
    jne 9f
    cmpq $1,(4*STEP+8)(%rsi)
    jne 9f
    addq $(5*STEP),%rsi
6:  cmpl $TOK_SEMI,(%rsi)
    jne 7f
    addq $STEP,%rsi
    jmp 6b
7:  cmpl $TOK_RBRACE,(%rsi)
    jne 9f
    leaq STEP(%rsi),%r14
    pushq %r8
    pushq %r10
    pushq %r11
    movl %r10d,%eax
    callq Lload
    movq 16(%rsp),%r8
    BEGIN
    .byte 0x48,0xb9
    .quad 0
    END
    movq %r8,-8(%r15)
    movq (%rsp),%r11
    testl %r11d,%r11d
    jnz 8f
    BEGIN
    cmpq %rcx,%rax
    cmovlq %rcx,%rax
    END
    jmp 81f
8:  BEGIN
    cmpq %rcx,%rax
    cmovgq %rcx,%rax
    END
81: movq 8(%rsp),%rax
    callq Lstore
    addq $24,%rsp
    movq %r14,COLLAPSED(%r13)
    xorl %eax,%eax
    callq Lint
    movl $0,DEAD(%rbp)
    movl $1,%eax
    retq
9:  xorl %eax,%eax
    retq

// Keep the bound in a private frame slot. A continue jumps to the
// increment, not the first comparison. Signed overflow ends an inclusive
// range whose last element is INT64_MAX.
LirangeName: .asciz "irange"
Lfor:
    pushq 8(%r14)
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_KW_IN)
    // irange(lo,hi) and lo..hi share the same half-open loop generator.
    xorl %ebx,%ebx
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    movq 8(%r14),%rsi
    leaq LirangeName(%rip),%rdi
    movl $7,%ecx
    repe cmpsb
    jne 1f
    addq $(2*STEP),%r14
    movl $TOK_COMMA,%ebx
1:
    callq LnoRange
    testl %r12d,%r12d
    jnz LforContainer
    movl (%r14),%eax
    testl %ebx,%ebx
    jz 1f
    cmpl %ebx,%eax
    jne _rx_reject
    jmp 2f
1:  cmpl $TOK_DOTDOT,%eax
    je 2f
    cmpl $TOK_DOTDOT_EQ,%eax
    jne _rx_reject
2:  NEXT
    movl %eax,%ebx
    popq %rax
    movl $1,%edx
    callq Ldeclare
    pushq %rbx
    movl %eax,%ebx
    callq Lstore
    movq LIVE(%rbp),%rax
    movq LOOP(%rbp),%rdx
    movq %rax,32(%rdx)
    cmpl $TOK_LBRACE,(%r14)
    jne 4f
    cmpl $TOK_DOTDOT,(%rsp)
    jne _rx_reject
    movl $TOK_DOTDOT_EQ,(%rsp)
    movabsq $0x7fffffffffffffff,%rax
    callq Lint
    jmp 5f
4:  callq Lexpr
5:  testl %r12d,%r12d
    jnz _rx_reject
    cmpl $TOK_COMMA,(%rsp)
    jne 1f
    REQUIRE(TOK_RPAREN)
1:
    movl NSLOTS(%rbp),%eax
    cmpl $64,%eax
    jae _rx_reject
    incl NSLOTS(%rbp)
    pushq %rax
    callq Lstore
    callq Ljump
    pushq %rax
    movq %r15,24(%rsp)
    movl %ebx,%eax
    callq Lload
    BEGIN
    addq $1,%rax
    .byte 0x0f,0x80
    END
    callq Lhole
    movl $0,(%rax)
    movq %rax,32(%rsp)
    movl %ebx,%eax
    callq Lstore
    popq %rax
    callq Lbind
    popq %rax
    callq Lload
    BEGIN
    movq %rax,%rcx
    END
    movl %ebx,%eax
    callq Lload
    BEGIN
    cmpq %rcx,%rax
    END
    popq %rax
    cmpl $TOK_DOTDOT_EQ,%eax
    je 2f
    BEGIN
    .byte 0x0f,0x8d
    END
    jmp 3f
2:  BEGIN
    .byte 0x0f,0x8f
    END
3:  callq Lhole
    movq %rax,%rcx
    subq 8(%rsp),%rcx
    movl %ecx,(%rax)
    movq %rax,8(%rsp)
    jmp LloopBody

// Evaluate the container once. Private frame slots keep its descriptor
// and cursor across calls, including labelled transfers to an outer loop.
LforContainer:
    testl %ebx,%ebx
    jnz _rx_reject
    cmpl $TY_STR,%r12d
    je _rx_reject
    cmpl $TY_RANGE,%r12d
    jne 3f
    callq LrangeValidate
    jmp 4f
3:  movl %r12d,%eax
    andl $~TY_CONST,%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jb LforIterator
    callq LvalidateBuffer
4:  pushq %r12
    movl NSLOTS(%rbp),%ebx
    cmpl $62,%ebx
    ja _rx_reject
    addl $2,NSLOTS(%rbp)
    movl %ebx,%eax
    callq Lstore
    BEGIN
    xorl %eax,%eax
    END
    leal 1(%rbx),%eax
    callq Lstore
    movq %r15,16(%rsp)
    movl %ebx,%eax
    callq Lload
    cmpl $TY_RANGE,(%rsp)
    jne 4f
    BEGIN
    movq %rax,%rcx
    END
    leal 1(%rbx),%eax
    callq Lload
    BEGIN
    testb $RNG_OPEN_END,RX_FLAGS(%rcx)
    jnz 1f
    cmpq RX_RLEN(%rcx),%rax
    jb 1f
    .byte 0xe9
    .long 0
1:
    END
    leaq -4(%r15),%rax
    jmp 5f
4:  testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    LIVE_SPAN(%rax)
    END
1:  BEGIN
    movq %rax,%rcx
    END
    leal 1(%rbx),%eax
    callq Lload
    BEGIN
    cmpq (%rcx),%rax
    .byte 0x0f,0x83
    END
    callq Lhole
5:  movl $0,(%rax)
    movq %rax,24(%rsp)
    // Only a checked index reaches the load. Advance before the body.
    BEGIN
    incq %rax
    END
    leal 1(%rbx),%eax
    callq Lstore
    popq %rax
    cmpl $TY_RANGE,%eax
    jne 4f
    BEGIN
    decq %rax
    imulq RX_STEP(%rcx),%rax
    addq RX_START(%rcx),%rax
    END
    xorl %r12d,%r12d
    jmp 2f
4:  callq LindexType
    testl $RX_VIEWS,FEATURES(%r13)
    jnz 1f
    BEGIN
    movq BUF_DATA(%rcx),%rcx
    movq -8(%rcx,%rax,8),%rax
    END
    jmp 2f
1:  BEGIN
    decq %rax
    pushq %rcx
    END
    callq LcheckedAddress
    callq LreadElement
2:
    callq LcopyArrayValue
LforBind:
    popq %rax
    xorl %edx,%edx
    callq Ldeclare
    callq Lstore
    jmp LloopBody

Ltransfer:
    movl %eax,%ebx
    NEXT
    movq LOOP(%rbp),%rdx
    cmpl $TOK_IDENT,(%r14)
    jne 2f
    movq 8(%r14),%rax
    NEXT
1:  testq %rdx,%rdx
    jz LlabelError
    cmpq %rax,16(%rdx)
    je 2f
    movq 24(%rdx),%rdx
    jmp 1b
2:  testq %rdx,%rdx
    jz LsyntaxPrevious
    // A transfer cannot skip operands still on the generated stack.
    movl DEPTH(%r13),%ecx
    callq LregionTransfer
    cmpl 48(%rdx),%ecx
    jne _rx_reject
    callq Ljump
    cmpl $TOK_KW_CONTINUE,%ebx
    jne 3f
    subq $4,%r15
    movq (%rdx),%rax
    callq Lback
    jmp 5f
3:  xorl %ecx,%ecx
    cmpq $0,8(%rdx)
    je 4f
    movq %rax,%rcx
    subq 8(%rdx),%rcx
4:  movl %ecx,(%rax)
    movq %rax,8(%rdx)
5:  movl $1,DEAD(%rbp)
    jmp Lstatements
