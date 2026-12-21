// Bounded compile-time constant evaluator for straight-line i64 programs.
// Runs only after _rx_compile succeeds with TY_INT and no side-effect flags.
// Never executes user code, never allocates. Preserves rbx, rbp, r12-r15.
#define CE_TAB      -256
#define CE_NLOCALS  -264
#define CE_NSTMTS   -272
#define CE_LAST     -280
#define CE_HAS_LAST -288
#define CE_DEPTH    -296
#define CE_FRAME    304

LtryConstantEval:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rsp,%rbp
    subq $CE_FRAME,%rsp
    movq TOKENS(%r13),%r14
    xorl %eax,%eax
    movq %rax,CE_NLOCALS(%rbp)
    movq %rax,CE_NSTMTS(%rbp)
    movq %rax,CE_LAST(%rbp)
    movq %rax,CE_HAS_LAST(%rbp)
    movq %rax,CE_DEPTH(%rbp)

LceStmt:
    movl (%r14),%eax
    cmpl $TOK_SEMI,%eax
    jne 1f
    addq $STEP,%r14
    jmp LceStmt
1:  cmpl $TOK_EOF,%eax
    je LceDone
    movq CE_NSTMTS(%rbp),%rcx
    cmpq $64,%rcx
    jae LceFail
    incq %rcx
    movq %rcx,CE_NSTMTS(%rbp)

    cmpl $TOK_KW_LET,%eax
    je LceDecl
    cmpl $TOK_KW_MUT,%eax
    je LceDecl
    cmpl $TOK_KW_WHILE,%eax
    je LceWhile

    cmpl $TOK_IDENT,%eax
    jne LceTailExpr
    movl STEP(%r14),%ecx
    cmpl $TOK_EQ,%ecx
    je LceAssign
    cmpl $TOK_PLUS_EQ,%ecx
    je LceAssign
    cmpl $TOK_MINUS_EQ,%ecx
    je LceAssign
    cmpl $TOK_STAR_EQ,%ecx
    je LceAssign
    jmp LceTailExpr

LceDecl:
    addq $STEP,%r14
    cmpl $TOK_KW_MUT,(%r14)
    jne 1f
    addq $STEP,%r14
1:  cmpl $TOK_IDENT,(%r14)
    jne LceFail
    movq 8(%r14),%rbx
    addq $STEP,%r14
    cmpl $TOK_EQ,(%r14)
    jne LceFail
    addq $STEP,%r14
    pushq %rbx
    callq LceExpr
    popq %rbx
    jc LceFail
    movq %rbx,%rdi
    movq %rax,%rsi
    callq LceSetLocal
    jc LceFail
    movq $0,CE_HAS_LAST(%rbp)
    jmp LceEndStmt

LceAssign:
    movq 8(%r14),%rbx
    movl STEP(%r14),%r12d
    addq $(2*STEP),%r14
    pushq %rbx
    pushq %r12
    callq LceExpr
    popq %r12
    popq %rbx
    jc LceFail
    movq %rax,%r15
    cmpl $TOK_EQ,%r12d
    je 2f
    movq %rbx,%rdi
    callq LceFindLocal
    jc LceFail
    cmpl $TOK_PLUS_EQ,%r12d
    jne 1f
    addq %r15,%rax
    jmp 2f
1:  cmpl $TOK_MINUS_EQ,%r12d
    jne 1f
    subq %r15,%rax
    jmp 2f
1:  imulq %r15,%rax
2:  movq %rbx,%rdi
    movq %rax,%rsi
    callq LceSetLocal
    jc LceFail
    movq $0,CE_HAS_LAST(%rbp)
    jmp LceEndStmt

LceWhile:
    addq $STEP,%r14
    cmpl $TOK_IDENT,(%r14)
    jne LceFail
    movq 8(%r14),%rbx
    movq %rbx,%rdi
    callq LceFindLocal
    jc LceFail
    movl STEP(%r14),%r12d
    cmpl $TOK_LT,%r12d
    je 1f
    cmpl $TOK_GT,%r12d
    jne LceFail
1:  addq $(2*STEP),%r14
    pushq %rbx
    pushq %r12
    callq LceExpr
    popq %r12
    popq %rbx
    jc LceFail
    movq %rax,%r15              // bound
    cmpl $TOK_LBRACE,(%r14)
    jne LceFail
    addq $STEP,%r14
    cmpl $TOK_IDENT,(%r14)
    jne LceFail
    cmpq %rbx,8(%r14)
    jne LceFail
    movl STEP(%r14),%ecx
    cmpl $TOK_EQ,%ecx
    je 3f
    cmpl $TOK_LT,%r12d
    jne 2f
    cmpl $TOK_PLUS_EQ,%ecx
    jne LceFail
    jmp 21f
2:  cmpl $TOK_MINUS_EQ,%ecx
    jne LceFail
21: cmpl $TOK_INT,(2*STEP)(%r14)
    jne LceFail
    cmpq $1,(2*STEP+8)(%r14)
    jne LceFail
    addq $(3*STEP),%r14
    jmp 5f
3:  cmpl $TOK_IDENT,(2*STEP)(%r14)
    jne LceFail
    cmpq %rbx,(2*STEP+8)(%r14)
    jne LceFail
    movl (3*STEP)(%r14),%ecx
    cmpl $TOK_LT,%r12d
    jne 4f
    cmpl $TOK_PLUS,%ecx
    jne LceFail
    jmp 41f
4:  cmpl $TOK_MINUS,%ecx
    jne LceFail
41: cmpl $TOK_INT,(4*STEP)(%r14)
    jne LceFail
    cmpq $1,(4*STEP+8)(%r14)
    jne LceFail
    addq $(5*STEP),%r14
5:  cmpl $TOK_SEMI,(%r14)
    jne 6f
    addq $STEP,%r14
    jmp 5b
6:  cmpl $TOK_RBRACE,(%r14)
    jne LceFail
    addq $STEP,%r14
    movq %rbx,%rdi
    callq LceFindLocal
    jc LceFail
    cmpl $TOK_LT,%r12d
    jne 7f
    cmpq %r15,%rax
    cmovlq %r15,%rax
    jmp 8f
7:  cmpq %r15,%rax
    cmovgq %r15,%rax
8:  movq %rbx,%rdi
    movq %rax,%rsi
    callq LceSetLocal
    jc LceFail
    movq $0,CE_HAS_LAST(%rbp)
    jmp LceEndStmt

LceTailExpr:
    callq LceExpr
    jc LceFail
    movq %rax,CE_LAST(%rbp)
    movq $1,CE_HAS_LAST(%rbp)

LceEndStmt:
    movl (%r14),%eax
    cmpl $TOK_SEMI,%eax
    je LceStmt
    cmpl $TOK_EOF,%eax
    je LceDone
    // Allow adjacent statements when _rx_compile accepted them without ';'.
    cmpl $TOK_KW_LET,%eax
    je LceStmt
    cmpl $TOK_KW_MUT,%eax
    je LceStmt
    cmpl $TOK_KW_WHILE,%eax
    je LceStmt
    cmpl $TOK_IDENT,%eax
    je LceStmt
    jmp LceFail

LceDone:
    cmpq $1,CE_HAS_LAST(%rbp)
    jne LceFail
    orl $1,FEATURES(%r13)
    movq CE_LAST(%rbp),%rax
    movq %rax,LITERAL(%r13)
LceFail:
    movq %rbp,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq

// rdi = name_ptr -> CF=0, rax=val; CF=1 if missing.
LceFindLocal:
    movq CE_NLOCALS(%rbp),%rcx
1:  testq %rcx,%rcx
    jz 2f
    decq %rcx
    movq %rcx,%rdx
    shlq $4,%rdx
    cmpq %rdi,CE_TAB(%rbp,%rdx)
    jne 1b
    movq (CE_TAB+8)(%rbp,%rdx),%rax
    clc
    retq
2:  stc
    retq

// rdi = name_ptr, rsi = val -> CF=0 ok; CF=1 if table full (>16 locals).
LceSetLocal:
    movq CE_NLOCALS(%rbp),%rcx
1:  testq %rcx,%rcx
    jz 2f
    decq %rcx
    movq %rcx,%rdx
    shlq $4,%rdx
    cmpq %rdi,CE_TAB(%rbp,%rdx)
    jne 1b
    movq %rsi,(CE_TAB+8)(%rbp,%rdx)
    clc
    retq
2:  movq CE_NLOCALS(%rbp),%rcx
    cmpq $16,%rcx
    jae 3f
    movq %rcx,%rdx
    shlq $4,%rdx
    movq %rdi,CE_TAB(%rbp,%rdx)
    movq %rsi,(CE_TAB+8)(%rbp,%rdx)
    incq %rcx
    movq %rcx,CE_NLOCALS(%rbp)
    clc
    retq
3:  stc
    retq

// Recursive-descent integer expression evaluator. Returns CF=0, rax=val or CF=1.
LceExpr:
    movq CE_DEPTH(%rbp),%rax
    cmpq $16,%rax
    jae 9f
    incq %rax
    movq %rax,CE_DEPTH(%rbp)
    callq LceMul
    jc 8f
1:  movl (%r14),%ecx
    cmpl $TOK_PLUS,%ecx
    je 2f
    cmpl $TOK_MINUS,%ecx
    je 2f
    decq CE_DEPTH(%rbp)
    clc
    retq
2:  addq $STEP,%r14
    pushq %rax
    pushq %rcx
    callq LceMul
    popq %rcx
    popq %rdx
    jc 8f
    cmpl $TOK_PLUS,%ecx
    jne 3f
    addq %rdx,%rax
    jmp 1b
3:  subq %rax,%rdx
    movq %rdx,%rax
    jmp 1b
8:  decq CE_DEPTH(%rbp)
9:  stc
    retq

LceMul:
    callq LceUnary
    jc 9f
1:  cmpl $TOK_STAR,(%r14)
    jne 2f
    addq $STEP,%r14
    pushq %rax
    callq LceUnary
    popq %rdx
    jc 9f
    imulq %rdx,%rax
    jmp 1b
2:  clc
    retq
9:  stc
    retq

LceUnary:
    movl (%r14),%ecx
    cmpl $TOK_MINUS,%ecx
    je 1f
    cmpl $TOK_TILDE,%ecx
    je 2f
    jmp LceAtom
1:  addq $STEP,%r14
    callq LceUnary
    jc 9f
    negq %rax
    clc
    retq
2:  addq $STEP,%r14
    callq LceUnary
    jc 9f
    notq %rax
    clc
    retq
9:  stc
    retq

LceAtom:
    movl (%r14),%eax
    cmpl $TOK_INT,%eax
    jne 1f
    movq 8(%r14),%rax
    addq $STEP,%r14
    clc
    retq
1:  cmpl $TOK_IDENT,%eax
    jne 2f
    cmpl $TOK_LPAREN,STEP(%r14)
    je 9f
    movq 8(%r14),%rdi
    addq $STEP,%r14
    jmp LceFindLocal
2:  cmpl $TOK_LPAREN,%eax
    jne 9f
    addq $STEP,%r14
    callq LceExpr
    jc 9f
    cmpl $TOK_RPAREN,(%r14)
    jne 9f
    addq $STEP,%r14
    clc
    retq
9:  stc
    retq
