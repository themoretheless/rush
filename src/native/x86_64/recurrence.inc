// Pure decreasing integer recurrences, as src/compiler/recurrence.inc has
// them on ARM64:
//
//   if n <= k { return n }           or  if n < k { return n }
//   return f(n-a) + f(n-b)
//
// The body is compiled as written and answers for n <= k. Larger arguments
// are handled in front of it by a loop over the last 64 values.
#define RECURRENCE_LAG 64
#define RECURRENCE_BASE 4095
#define TAKE(kind) cmpl $kind,(%r14) ; jne 9f ; NEXT
#define TAKE_NAME(name) cmpq name,8(%r14) ; jne 9f ; TAKE(TOK_IDENT)
#define TAKE_COUNT(reg) movq 8(%r14),reg ; TAKE(TOK_INT)
#define SKIP_SEMI cmpl $TOK_SEMI,(%r14) ; jne 7f ; NEXT ; 7:

// rbx = function, r14 = its body. Returns the jump to its end that is still
// open, or zero when nothing was written. Keeps rbx and r14.
LreduceRecurrence:
    pushq %r14
    testl $RX_DEBUG,FEATURES(%r13)
    jnz 9f
    cmpw $1,F_COUNT(%rbx)
    jne 9f
    movzwl F_ACTUAL(%rbx),%eax
    orl F_DECLARED(%rbx),%eax
    orl F_SCOPED(%rbx),%eax
    orl F_OWNER(%rbx),%eax
    orb F_ASYNC(%rbx),%al
    orb F_LAMBDA(%rbx),%al
    orb F_VIRTUAL(%rbx),%al
    movzwl F_TASKS(%rbx),%ecx
    orl %ecx,%eax
    orq F_TPARAMS(%rbx),%rax
    jnz 9f
    movq (%rbx),%r8             // f
    TAKE(TOK_LBRACE)
    TAKE(TOK_KW_IF)
    movq 8(%r14),%r9            // n
    cmpq %r8,%r9
    je 9f
    TAKE(TOK_IDENT)
    xorl %ecx,%ecx
    movl (%r14),%eax
    NEXT
    cmpl $TOK_LE,%eax
    je 1f
    cmpl $TOK_LT,%eax
    jne 9f
    incl %ecx
1:  TAKE_COUNT(%rdx)
    cmpq $RECURRENCE_BASE,%rdx
    ja 9f
    subq %rcx,%rdx              // k
    TAKE(TOK_LBRACE)
    TAKE(TOK_KW_RETURN)
    TAKE_NAME(%r9)
    SKIP_SEMI
    TAKE(TOK_RBRACE)
    SKIP_SEMI
    TAKE(TOK_KW_RETURN)
    callq LrecurrenceCall
    jc 9f
    movq %rax,%rdi              // a
    TAKE(TOK_PLUS)
    callq LrecurrenceCall
    jc 9f
    movq %rax,%rsi              // b
    SKIP_SEMI
    TAKE(TOK_RBRACE)

    pushq %rsi
    pushq %rdi
    pushq %rdx
    BEGIN
    movq 16(%rbp),%rsi
    .byte 0x48,0x81,0xfe        // cmpq $k,%rsi
    END
    movl (%rsp),%eax
    EMIT32
    BEGIN
    .byte 0x0f,0x8e             // jle to the body
    END
    callq Lhole
    popq %rdx
    popq %rdi
    popq %rsi
    pushq %rax
    pushq %rsi
    pushq %rdi
    pushq %rdx
    BEGIN
    .byte 0x48,0xc7,0xc2        // movq $k,%rdx
    END
    popq %rax
    EMIT32
    BEGIN
    .byte 0xbf                  // movl $a,%edi
    END
    popq %rax
    EMIT32
    BEGIN
    .byte 0x41,0xb8             // movl $b,%r8d
    END
    popq %rax
    EMIT32
    BEGIN
    subq $(8*RECURRENCE_LAG),%rsp
    leaq (1-RECURRENCE_LAG)(%rdx),%rcx
1:  movl %ecx,%eax              // f(i) = i up to k
    andl $(RECURRENCE_LAG-1),%eax
    movq %rcx,(%rsp,%rax,8)
    incq %rcx
    cmpq %rdx,%rcx
    jle 1b
2:  movl %ecx,%eax
    subl %edi,%eax
    andl $(RECURRENCE_LAG-1),%eax
    movq (%rsp,%rax,8),%rdx
    movl %ecx,%eax
    subl %r8d,%eax
    andl $(RECURRENCE_LAG-1),%eax
    addq (%rsp,%rax,8),%rdx
    movl %ecx,%eax
    andl $(RECURRENCE_LAG-1),%eax
    movq %rdx,(%rsp,%rax,8)
    incq %rcx
    cmpq %rsi,%rcx
    jle 2b
    movq %rdx,%rax
    addq $(8*RECURRENCE_LAG),%rsp
    END
    callq Ljump
    popq %rdx
    pushq %rax
    movq %rdx,%rax
    callq Lbind
    popq %rax
    popq %r14
    retq
9:  popq %r14
    xorl %eax,%eax
    retq

// f(n-c) at the cursor -> rax = c, 1..64; CF set for anything else
LrecurrenceCall:
    TAKE_NAME(%r8)
    TAKE(TOK_LPAREN)
    TAKE_NAME(%r9)
    TAKE(TOK_MINUS)
    TAKE_COUNT(%rax)
    TAKE(TOK_RPAREN)
    leaq -1(%rax),%rcx
    cmpq $RECURRENCE_LAG,%rcx
    jae 9f
    clc
    retq
9:  stc
    retq
#undef TAKE
#undef TAKE_NAME
#undef TAKE_COUNT
#undef SKIP_SEMI
