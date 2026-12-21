// Anonymous records and tuples use the same arena layout as named structs.
// Intern ordered (name, type) pairs so signatures and literals share type IDs.
// ST_KIND is the closing token, zero for a nominal structure.
// rbx = candidate descriptor, eax = canonical type ID.
LinternAggregate:
    leaq STRUCTS(%r13),%rdx
    xorl %eax,%eax
1:  cmpl NSTRUCTS(%r13),%eax
    jae 3f
    movq ST_COUNT(%rbx),%rcx
    cmpq %rcx,ST_COUNT(%rdx)
    jne 2f
    leaq ST_FIELDS(%rbx),%rsi
    leaq ST_FIELDS(%rdx),%rdi
    addl %ecx,%ecx
    repe cmpsq
    je 4f
2:  incl %eax
    addq $STRUCT_SIZE,%rdx
    jmp 1b
3:  cmpl $STRUCT_LIMIT,%eax
    jae _rx_reject
    incl NSTRUCTS(%r13)
    movq ST_COUNT(%rbx),%rcx
    movq %rcx,ST_COUNT(%rdx)
    leaq ST_FIELDS(%rbx),%rsi
    leaq ST_FIELDS(%rdx),%rdi
    addl %ecx,%ecx
    rep movsq
    callq LclassifyShape
4:  addl $TY_STRUCT_BASE,%eax
    retq

// A candidate has at most eight fields, just like on ARM64. No arena
// allocation or code emission happens while parsing a type annotation.
#define AG_TYPE_ONLY 24
#define AG_SIZE (ST_FIELDS+8*16)
LaggregateType:
    NEXT
    incl %eax
    movl $1,%edx
    jmp LaggregateStart
LrecordLiteral:
    movl $TOK_RBRACE,%eax
    xorl %edx,%edx
    jmp LaggregateStart
LtupleLiteral:
    // Group parsing has already emitted element zero.
    movl $TOK_RPAREN,%eax
    xorl %edx,%edx
LaggregateStart:
    GUARD
    pushq %rcx
    pushq %r12
    pushq %rbx
    subq $AG_SIZE,%rsp
    movq %rsp,%rbx
    movl %edx,AG_TYPE_ONLY(%rbx)
    movl %eax,ST_KIND(%rbx)
    movl $0,ST_COUNT(%rbx)
    cmpl $TOK_RPAREN,%eax
    jne LaggregateField
    testl %edx,%edx
    jnz LaggregateField
    movq $0,ST_FIELDS(%rbx)
    jmp LaggregatePush
LaggregateField:
    movl ST_COUNT(%rbx),%ecx
    cmpl $8,%ecx
    jae _rx_reject
    shll $4,%ecx
    xorl %eax,%eax
    cmpl $TOK_RBRACE,ST_KIND(%rbx)
    jne 2f
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_COLON)
    callq LuniqueField
2:  movq %rax,ST_FIELDS(%rbx,%rcx)
    cmpl $0,AG_TYPE_ONLY(%rbx)
    je 3f
    callq Ltype
    jmp LaggregateAppend
3:  callq LexprMove
LaggregatePush:
    callq LawaitValue
    BEGIN
    pushq %rax
    END
    movl %r12d,%eax
LaggregateAppend:
    movl ST_COUNT(%rbx),%ecx
    shll $4,%ecx
    movl %eax,ST_FIELDS+8(%rbx,%rcx)
    movl $0,ST_FIELDS+12(%rbx,%rcx)
    incl ST_COUNT(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 1f
    NEXT
    movl ST_KIND(%rbx),%eax
    cmpl %eax,(%r14)
    jne LaggregateField
1:  movl ST_KIND(%rbx),%eax
    cmpl %eax,(%r14)
    jne _rx_reject
    NEXT
    cmpl $TOK_RPAREN,%eax
    jne 2f
    cmpl $2,ST_COUNT(%rbx)
    jb _rx_reject
2:  callq LinternAggregate
    cmpl $0,AG_TYPE_ONLY(%rbx)
    jne 3f
    movq %rax,AG_SIZE+8(%rbx)
    movl ST_COUNT(%rbx),%eax
    callq Limm
    callq Lallocate
    BEGIN
    movq (%rax),%rcx
1:  popq (%rax,%rcx,8)
    decq %rcx
    jnz 1b
    END
3:  addq $AG_SIZE,%rsp
    popq %rbx
    popq %r12
    popq %rcx
    retq

// Evaluate the RHS exactly once before binding names. The recursive parser
// replays the pattern and must finish on the original '=' token.
Ldestructure:
    pushq %rax
    pushq %r14
1:  NEXT
    cmpl $TOK_EOF,(%r14)
    je _rx_reject
    cmpl $TOK_EQ,(%r14)
    jne 1b
    pushq %r14
    NEXT
    callq LexprMove
    callq LawaitValue
    movq 16(%rsp),%rax
    xchgq %r14,8(%rsp)
    callq Lpattern
    popq %rdx
    cmpq %rdx,%r14
    jne _rx_reject
    popq %r14
    popq %rax
    jmp Lstatements

// eax = mutability, r12d = owner type, JIT rax = aggregate address.
// Keep the owner on the execution stack, never in a user-visible local.
#define PAT_MUT 0
#define PAT_OWNER 8
#define PAT_DESC 16
#define PAT_INDEX 24
#define PAT_SEEN 32
Lpattern:
    GUARD
    pushq %rbx
    pushq $0
    pushq $0
    pushq $0
    pushq %r12
    pushq %rax
    movq %rsp,%rbx
    testl %eax,%eax
    jnz 1f
    movl %r12d,%eax
    callq LmakeReadonly
    movl %eax,%r12d
    movq %r12,PAT_OWNER(%rbx)
1:  callq LstructLayout
    movq %rdi,PAT_DESC(%rbx)
    cmpl $TOK_RPAREN,ST_KIND(%rdi)
    jne 2f
    REQUIRE(TOK_LPAREN)
    jmp 3f
2:  REQUIRE(TOK_LBRACE)
3:  callq LvalidateReference
    movq PAT_DESC(%rbx),%rdi
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
    BEGIN
    pushq %rax
    END
LpatternNext:
    movq PAT_DESC(%rbx),%rdi
    movl PAT_OWNER(%rbx),%r12d
    cmpl $TOK_RPAREN,ST_KIND(%rdi)
    jne LpatternRecord
    movl PAT_INDEX(%rbx),%eax
    cmpl ST_COUNT(%rdi),%eax
    jb 1f
    REQUIRE(TOK_RPAREN)
    jmp LpatternDone
1:  incl PAT_INDEX(%rbx)
    callq LfieldType
    jmp LpatternBind
LpatternRecord:
    cmpl $TOK_RBRACE,(%r14)
    jne 1f
    NEXT
    jmp LpatternDone
1:  callq LnamedField
    btsq %rax,PAT_SEEN(%rbx)
    jc _rx_reject
    cmpl $TOK_COLON,(%r14)
    je 2f
    subq $STEP,%r14
    jmp LpatternBind
2:  NEXT
LpatternBind:
    BEGIN
    movq (%rsp),%rax
    .byte 0x48,0x8b,0x80
    END
    leal 8(,%rax,8),%eax
    EMIT32
    movl PAT_MUT(%rbx),%eax
    cmpl $TOK_LPAREN,(%r14)
    je 1f
    cmpl $TOK_LBRACE,(%r14)
    jne 2f
1:  callq Lpattern
    jmp 3f
2:  movl %eax,%edx
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpw $95,(%rax)
    je 3f
    callq Ldeclare
    callq Lstore
3:  cmpl $TOK_COMMA,(%r14)
    jne 4f
    NEXT
    jmp LpatternNext
4:  cmpl $TOK_RPAREN,(%r14)
    je LpatternNext
    cmpl $TOK_RBRACE,(%r14)
    je LpatternNext
    jmp _rx_reject
LpatternDone:
    BEGIN
    popq %rax
    END
    movl PAT_OWNER(%rbx),%r12d
    addq $40,%rsp
    popq %rbx
    retq
