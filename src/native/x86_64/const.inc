// Ownership is compile-time only. A readonly bit qualifies a reference,
// never the scalar, string, task or synchronisation handle stored in it.
// eax -> eax, all other registers preserved.
LmakeReadonly:
    cmpl $LAMBDA_BASE,%eax
    jae 1f
    testl $(TY_CONST | TASK_TYPE),%eax
    jnz 1f
    cmpl $MUTEX_BASE,%eax
    jb 4f
    cmpl $TYPE_LIMIT,%eax
    jb 1f
4:  cmpl $EN_BASE,%eax
    jb 4f
    cmpl $(EN_BASE+EN_LIMIT),%eax
    jb LenumReadonly
4:  cmpl $TY_I64_BUF,%eax
    jb 1f
    cmpl $TY_STR,%eax
    je 1f
    cmpl $TY_RANGE,%eax
    je 1f
    cmpl $TY_STRUCT_BASE,%eax
    jb 2f
    pushq %rdx
    leal -TY_STRUCT_BASE(%rax),%edx
    cmpl NSTRUCTS(%r13),%edx
    jae 3f
    imull $STRUCT_SIZE,%edx,%edx
    testl $2,STRUCTS+ST_READONLY(%r13,%rdx)
    popq %rdx
    jnz 1f
    jmp 2f
3:  popq %rdx
2:  orl $TY_CONST,%eax
1:  retq

// Classify a completed descriptor once. Readonly structures and tuples
// can be shared without a move only when all their fields are shareable.
// rdx = descriptor. Bit 0 disallows field replacement, bit 1 allows copy.
LclassifyShape:
    cmpl $TOK_RPAREN,ST_KIND(%rdx)
    jne 1f
    movl $1,ST_READONLY(%rdx)
1:  cmpl $0,ST_READONLY(%rdx)
    je 4f
    pushq %rax
    movl ST_COUNT(%rdx),%ecx
    shll $4,%ecx
2:  subl $16,%ecx
    js 3f
    movl ST_FIELDS+8(%rdx,%rcx),%eax
    testl $TASK_TYPE,%eax
    jnz 5f
    callq LmakeReadonly
    cmpl ST_FIELDS+8(%rdx,%rcx),%eax
    je 2b
    jmp 5f
3:  orl $2,ST_READONLY(%rdx)
5:  popq %rax
4:  retq

// Propagate the owner's qualifier through a field or indexed element.
// eax = owner type, r12d = element type. Preserve eax for callers.
LpropagateReadonly:
    testl $TY_CONST,%eax
    jz 1f
    xchgl %eax,%r12d
    callq LmakeReadonly
    xchgl %eax,%r12d
1:  retq

// let bindings and non-mut parameters expose only a readonly view.
LbindingReadonly:
    testl %edx,%edx
    jnz 1f
    pushq %rax
    movl %r12d,%eax
    callq LmakeReadonly
    movl %eax,%r12d
    popq %rax
1:  retq

// Only an owning context consumes a bare reference. Ordinary calls borrow
// their parameters. A spawned call must own each non-shareable argument.
LexprMove:
    pushq %r14
    callq Lexpr
    popq %rdx
LmoveBare:
    movl %r12d,%eax
    callq LmakeReadonly
    cmpl %eax,%r12d
    je 1f
    leaq STEP(%rdx),%rax
    cmpq %r14,%rax
    jne 1f
    cmpl $TOK_IDENT,(%rdx)
    jne 1f
    movq 8(%rdx),%rax
    callq Llookup
    testl %eax,%eax
    js _rx_reject
    // A captured owner may still be read by a local closure.
    btq %rax,BORROWED(%rbp)
    jc _rx_reject
    movq LOOP(%rbp),%rcx
    testq %rcx,%rcx
    jz 2f
    // Values live at loop entry are needed on subsequent iterations.
    btq %rax,32(%rcx)
    jc _rx_reject
2:  btsq %rax,MOVED(%rbp)
1:  retq

LreadonlyType:
    NEXT
    cmpl $TK_READONLY,(%r14)
    je _rx_reject
    callq Ltype
    pushq %rax
    callq LmakeReadonly
    cmpq %rax,(%rsp)
    je _rx_reject
    addq $8,%rsp
    retq

// A writable parameter cannot borrow a readonly argument. Specialization
// stores one word per base type. The callee restores the qualifier from
// the signature when declaring its locals.
LcheckBorrow:
    testl $TY_CONST,%r12d
    jz 2f
    btw %cx,F_MUT(%rbx)
    jnc 1f
    btw %cx,F_READONLY(%rbx)
    jnc _rx_reject
1:  andl $~TY_CONST,%r12d
2:  retq

// A mutable projection can alias the parent. Transfer a named owner or
// accept a fresh allocation, but never send the interior alone to a task.
LspawnArg:
    movl %r12d,%eax
    callq LmakeReadonly
    cmpl %eax,%r12d
    je 1f
    leaq STEP(%rdx),%rax
    cmpq %rax,%r14
    je 2f
    movl (%rdx),%eax
    cmpl $TK_ARRAY,%eax
    je 1f
    cmpl $TK_I64,%eax
    jb 3f
    cmpl $TK_F32,%eax
    jbe 1f
3:  cmpl $TOK_IDENT,%eax
    jne _rx_reject
    cmpl $TOK_LBRACE,STEP(%rdx)
    jne _rx_reject
1:  retq
2:  cmpl $TOK_IDENT,(%rdx)
    jne _rx_reject
    cmpq TOKENS(%r13),%rdx
    je LmoveBare
    cmpl $TOK_DOT,-STEP(%rdx)
    je _rx_reject
    jmp LmoveBare

// The call frame tracks named writable arguments, including a receiver
// supplied by a pipeline. Immutable parameters may share a source.
LmutBorrow:
    movl 8(%rsp),%ecx
    cmpl $PARAM_LIMIT,%ecx
    jae _rx_reject
    btw %cx,F_MUT(%rbx)
    jnc 1f
    btw %cx,F_READONLY(%rbx)
    jc 1f
    movl %r12d,%eax
    callq LmakeReadonly
    cmpl %eax,%r12d
    je 1f
    cmpl $TOK_IDENT,(%rdx)
    jne 1f
    movq 8(%rdx),%rax
    movq %rax,%rdi
    callq Llookup
    testl %eax,%eax
    js 2f
    btsq %rax,(CALL_BORROWS+8)(%rsp)
    jc LaliasError
1:  retq
2:  // A mutex callback can borrow a record from its lexical parent.
    // Parent slots and callback slots have independent numbering.
    testl $RX_LOCKED,FEATURES(%r13)
    jz 1b
    cmpq $0,LAMBDA_FN(%rbp)
    je 1b
    pushq %rbp
    movq LAMBDA_PARENT(%rbp),%rbp
    movq %rdi,%rax
    callq Llookup
    popq %rbp
    testl %eax,%eax
    js _rx_reject
    btsq %rax,(CALL_CAPTURE_BORROWS+8)(%rsp)
    jc LaliasError
    retq
