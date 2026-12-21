// Enum types are interned by name and their ordered arguments. Each variant
// carries either no payload (-1), a concrete type or a parameter (-2/-3).
// The generated object is always [length=2, variant index, payload bits].
LenumLayout:
    movl %r12d,%edi
    andl $~TY_CONST,%edi
    subl $EN_BASE,%edi
    cmpl NENUMS(%r13),%edi
    jae _rx_reject
    imull $EN_SIZE,%edi,%edi
    leaq ENUMS(%r13,%rdi),%rdi
    retq

// rdx = interned name. Return the first (unbound) descriptor.
LenumLookup:
    leaq ENUMS(%r13),%rdi
    xorl %eax,%eax
1:  cmpl NENUMS(%r13),%eax
    jae 2f
    cmpq EN_NAME(%rdi),%rdx
    je 3f
    addq $EN_SIZE,%rdi
    incl %eax
    jmp 1b
2:  xorl %eax,%eax
    retq
3:  addl $EN_BASE,%eax
    retq

LenumSignature:
    NEXT
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LenumLookup
    testl %eax,%eax
    jnz _rx_reject
    cmpl $EN_LIMIT,NENUMS(%r13)
    jae _rx_reject
    movq %rdi,%rbx
    callq LstdFamily
    testq %rdi,%rdi
    jnz _rx_reject
    callq LstructByName
    testl %eax,%eax
    jnz _rx_reject
    movq %rdx,EN_NAME(%rbx)
    movq $-1,EN_ARG0(%rbx)
    cmpl $TOK_LT,(%r14)
    jne 2f
    NEXT
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    movq %rax,EN_PARAM0(%rbx)
    incl EN_ARITY(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 1f
    NEXT
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpq %rax,EN_PARAM0(%rbx)
    je _rx_reject
    movq %rax,EN_PARAM1(%rbx)
    incl EN_ARITY(%rbx)
1:  REQUIRE(TOK_GT)
2:  REQUIRE(TOK_LBRACE)
    incl NENUMS(%r13)
LenumVariantDecl:
    movl EN_COUNT(%rbx),%eax
    cmpl $32,%eax
    jae _rx_reject
    shll $4,%eax
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    xorl %ecx,%ecx
1:  cmpl %eax,%ecx
    je 2f
    cmpq %rdx,EN_FIELDS(%rbx,%rcx)
    je _rx_reject
    addl $16,%ecx
    jmp 1b
2:  movq %rdx,EN_FIELDS(%rbx,%rax)
    movl $-1,EN_FIELDS+8(%rbx,%rax)
    cmpl $TOK_LPAREN,(%r14)
    jne 5f
    NEXT
    pushq %rax
    cmpl $TOK_IDENT,(%r14)
    jne 3f
    movq 8(%r14),%rdx
    movl $-2,%eax
    cmpq EN_PARAM0(%rbx),%rdx
    je 4f
    decl %eax
    cmpq EN_PARAM1(%rbx),%rdx
    jne 3f
4:  NEXT
    jmp 6f
3:  callq Ltype
6:  popq %rcx
    movl %eax,EN_FIELDS+8(%rbx,%rcx)
    REQUIRE(TOK_RPAREN)
5:  incl EN_COUNT(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 7f
    NEXT
    cmpl $TOK_RBRACE,(%r14)
    jne LenumVariantDecl
7:  REQUIRE(TOK_RBRACE)
    movq %r14,EN_END(%rbx)
    jmp LscanFn
LskipEnum:
    NEXT
    movq 8(%r14),%rdx
    callq LenumLookup
    testl %eax,%eax
    jz _rx_reject
    cmpq %r14,EN_END(%rdi)
    jbe _rx_reject
    movq EN_END(%rdi),%r14
    jmp Lstatements

// rdi = descriptor, rax = two packed type IDs. Return canonical ID in
// eax and its descriptor in rdi. Original declaration stays immutable.
LenumSpecialize:
    movq EN_NAME(%rdi),%rdx
    leaq ENUMS(%r13),%r8
    xorl %ecx,%ecx
1:  cmpl NENUMS(%r13),%ecx
    jae 3f
    cmpq EN_NAME(%r8),%rdx
    jne 2f
    cmpq EN_ARG0(%r8),%rax
    je 4f
2:  addq $EN_SIZE,%r8
    incl %ecx
    jmp 1b
3:  cmpl $EN_LIMIT,%ecx
    jae _rx_reject
    incl NENUMS(%r13)
    pushq %rcx
    movq %rdi,%rsi
    movq %r8,%rdi
    movl $(EN_SIZE/8),%ecx
    rep movsq
    movq %rax,EN_ARG0(%r8)
    popq %rcx
4:  movq %r8,%rdi
    leal EN_BASE(%rcx),%eax
    retq

// r14 points just past the enum name. Explicit type arguments can
// appear both on a declaration and on a constructor.
LenumArguments:
    GUARD
    cmpl $TOK_LT,(%r14)
    jne 3f
    NEXT
    cmpl $0,EN_ARITY(%rdi)
    je _rx_reject
    pushq %rdi
    pushq $-1
    callq Ltype
    movl %eax,(%rsp)
    movq 8(%rsp),%rdi
    cmpl $2,EN_ARITY(%rdi)
    jne 1f
    REQUIRE(TOK_COMMA)
    callq Ltype
    movl %eax,4(%rsp)
1:  callq LcloseTypeArgs
    popq %rax
    popq %rdi
    jmp LenumSpecialize
3:  retq

// rdi = enum descriptor. Resolve variant to index ecx and payload
// declaration edx, keeping the enum type in eax.
LenumVariant:
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    xorl %ecx,%ecx
1:  cmpl EN_COUNT(%rdi),%ecx
    jae _rx_reject
    movl %ecx,%esi
    shll $4,%esi
    cmpq %rdx,EN_FIELDS(%rdi,%rsi)
    je 2f
    incl %ecx
    jmp 1b
2:  movl EN_FIELDS+8(%rdi,%rsi),%edx
    retq
LenumCtor:
    NEXT
    callq LenumArguments
    REQUIRE(TOK_DOT)
    callq LenumVariant
    pushq %rcx
    cmpl $-1,%edx
    jne 1f
    cmpl $TOK_LPAREN,(%r14)
    je _rx_reject
    BEGIN
    xorl %eax,%eax
    END
    jmp LemitVariant
1:  pushq %rax
    pushq %rdi
    pushq %rdx
    REQUIRE(TOK_LPAREN)
    callq LexprMove
    REQUIRE(TOK_RPAREN)
    popq %rax
    popq %rdi
    cmpl $-2,%eax
    jg 2f
    negl %eax
    subl $2,%eax
    cmpl $-1,EN_ARG0(%rdi,%rax,4)
    jne 3f
    pushq EN_ARG0(%rdi)
    movl %r12d,(%rsp,%rax,4)
    popq %rax
    callq LenumSpecialize
    addq $8,%rsp
    jmp LemitVariant
3:  movl EN_ARG0(%rdi,%rax,4),%eax
2:  callq Lconvert
    popq %rax
LemitVariant:
    movl %eax,%r12d
    BEGIN
    .byte 0xb9
    END
    popq %rax
    EMIT32
LstoreVariant:
    BEGIN
    pushq %rcx
    pushq %rax
    END
    movl $2,%eax
    callq Limm
    callq Lallocate
    BEGIN
    popq 16(%rax)
    popq 8(%rax)
    END
    retq

// Unbound generic arguments are legal only where a corresponding
// variant has no payload. The expected type supplies those arguments.
LenumConvert:
    pushq %rax
    callq LenumJoin
    popq %rax
    cmpl %eax,%r12d
    jne _rx_reject
    retq

// Share only scalar, string and already classified immutable payloads.
// A recursive or unfinished definition stays conservatively readonly.
LenumReadonly:
    pushq %rcx
    pushq %rdx
    pushq %rdi
    leal -EN_BASE(%rax),%edi
    cmpl NENUMS(%r13),%edi
    jae 3f
    imull $EN_SIZE,%edi,%edi
    leaq ENUMS(%r13,%rdi),%rdi
    movl EN_COUNT(%rdi),%ecx
    shll $4,%ecx
1:  subl $16,%ecx
    js 4f
    movl EN_FIELDS+8(%rdi,%rcx),%edx
    cmpl $-1,%edx
    je 1b
    jg 2f
    negl %edx
    movl EN_ARG0-8(%rdi,%rdx,4),%edx
2:  cmpl $TY_FLOAT,%edx
    jbe 1b
    cmpl $TY_STR,%edx
    je 1b
    subl $TY_STRUCT_BASE,%edx
    cmpl NSTRUCTS(%r13),%edx
    jae 3f
    imull $STRUCT_SIZE,%edx,%edx
    testl $2,STRUCTS+ST_READONLY(%r13,%rdx)
    jnz 1b
3:  orl $TY_CONST,%eax
4:  popq %rdi
    popq %rdx
    popq %rcx
    retq

// Reject still-uninferred parameters when a binding fixes the type.
// Type arguments may themselves be specialized enums.
LenumRequireBound:
    movl %r12d,%edi
    andl $~TY_CONST,%edi
    subl $EN_BASE,%edi
    cmpl $EN_LIMIT,%edi
    jae 3f
    GUARD
    callq LenumLayout
    movl EN_ARITY(%rdi),%ecx
    pushq %r12
1:  decl %ecx
    js 2f
    movl EN_ARG0(%rdi,%rcx,4),%r12d
    cmpl $-1,%r12d
    je _rx_reject
    pushq %rcx
    pushq %rdi
    callq LenumRequireBound
    popq %rdi
    popq %rcx
    jmp 1b
2:  popq %r12
3:  retq

// Consume paired generic closers without mutating the token stream.
// A second parse of a lazily compiled signature sees the same tokens.
LcloseTypeArgs:
    cmpl $TOK_SHR,(%r14)
    jne 1f
    cmpq %r14,EN_CLOSE(%r13)
    je 2f
    movq %r14,EN_CLOSE(%r13)
    retq
2:  movq $0,EN_CLOSE(%r13)
    NEXT
    retq
1:  REQUIRE(TOK_GT)
    retq

// Match and if-let lower to one chain of guarded arms. Exits are direct
// rel32 jumps. Failed nested tests chain to the following arm. One
// scrutinee stays on the JIT stack until an arm has been selected.
#define M_SOURCE 0
#define M_LIVE 8
#define M_MOVED 16
#define M_JOIN 24
#define M_MISS 32
#define M_EXIT 40
#define M_SEEN 48
#define M_RESULT 56
#define M_MODE 60
#define M_NEST 64
#define M_FULL 68
#define M_SIZE 72
Lmatch:
    callq Lexpr
    REQUIRE(TOK_LBRACE)
    xorl %eax,%eax
    jmp LmatchStart
LifLet:
    NEXT
    pushq %r14
1:  NEXT
    cmpl $TOK_EOF,(%r14)
    je _rx_reject
    cmpl $TOK_EQ,(%r14)
    jne 1b
    NEXT
    callq Lexpr
    xchgq %r14,(%rsp)
    movl $1,%eax
LmatchStart:
    GUARD
    pushq %rbx
    subq $M_SIZE,%rsp
    movq %rsp,%rbx
    movl %eax,M_MODE(%rbx)
    testl $TASK_TYPE,%r12d
    jz 1f
    callq LwaitTask
1:  testl %r12d,%r12d
    jnz 2f
    cmpl $0,M_MODE(%rbx)
    jne _rx_reject
    // Integer matches must contain an explicit catch-all.
    movl $1,%eax
    jmp 3f
2:  movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $EN_BASE,%eax
    jae 4f
    callq LstructLayout
    cmpl $TOK_KW_DYN,ST_KIND(%rdi)
    jne _rx_reject
    movl $1,%eax
    jmp 3f
4:  callq LvalidateVariant
    callq LenumLayout
    movl EN_COUNT(%rdi),%ecx
    movq $1,%rax
    shlq %cl,%rax
    decl %eax
3:  movl %eax,M_FULL(%rbx)
    movq %r12,M_SOURCE(%rbx)
    movq LIVE(%rbp),%rax
    movq %rax,M_LIVE(%rbx)
    movq MOVED(%rbp),%rax
    movq %rax,M_MOVED(%rbx)
    movq %rax,M_JOIN(%rbx)
    movq $0,M_EXIT(%rbx)
    movq $0,M_SEEN(%rbx)
    movl $-1,M_RESULT(%rbx)
    BEGIN
    pushq %rax
    END
LmatchArm:
    cmpl $0,M_SEEN+4(%rbx)
    jne _rx_reject
    movl $0,M_NEST(%rbx)
    movq $0,M_MISS(%rbx)
    movl M_SOURCE(%rbx),%r12d
    BEGIN
    movq (%rsp),%rax
    END
    testl %r12d,%r12d
    jnz 2f
    callq LintegerPattern
    jmp 3f
2:  movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $EN_BASE,%eax
    jae 4f
    callq LdynamicArm
    jmp 3f
4:  callq LvariantPattern
3:  BEGIN
    addq $8,%rsp
    END
    cmpl $0,M_MODE(%rbx)
    jne LifLetThen
    REQUIRE(TOK_FAT_ARROW)
    cmpl $TOK_LBRACE,(%r14)
    je 1f
    callq Lexpr
    jmp LmatchAfter
1:  callq Lblock
    jmp LmatchAfter
LifLetThen:
    REQUIRE(TOK_EQ)
    movq M_SIZE+8(%rbx),%r14
    callq Lblock
LmatchAfter:
    cmpl $0,M_MODE(%rbx)
    je 1f
    cmpl $TOK_KW_ELSE,(%r14)
    je 1f
    // A statement-only if-let must never expose a payload pointer as i64.
    cmpl $TY_FLOAT,%r12d
    jbe 1f
    xorl %eax,%eax
    callq Lint
1:  callq LfinishArm
    callq Ljump
    leaq M_EXIT(%rbx),%rdi
    callq LarmLink
    movq M_MISS(%rbx),%rax
    callq LarmBind
    cmpl $0,M_MODE(%rbx)
    jne LifLetElse
    cmpl $TOK_COMMA,(%r14)
    jne 1f
    NEXT
    cmpl $TOK_RBRACE,(%r14)
    jne LmatchArm
1:  REQUIRE(TOK_RBRACE)
    movl M_FULL(%rbx),%eax
    cmpl M_SEEN(%rbx),%eax
    jne _rx_reject
    // Only malformed enum data can escape an exhaustive match.
    BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    jmp LmatchDone
LifLetElse:
    BEGIN
    addq $8,%rsp
    xorl %eax,%eax
    END
    cmpl $TOK_KW_ELSE,(%r14)
    je 1f
    movl M_RESULT(%rbx),%eax
    cmpl $TY_FLOAT,%eax
    jbe LmatchDone
    movl $TY_INT,M_RESULT(%rbx)
    jmp LmatchDone
1:  NEXT
    cmpl $TOK_KW_IF,(%r14)
    je 2f
    callq Lblock
    jmp 3f
2:  callq LifBody
3:  callq LfinishArm
LmatchDone:
    movq M_EXIT(%rbx),%rax
    callq LarmBind
    movq M_JOIN(%rbx),%rax
    movq %rax,MOVED(%rbp)
    movl M_RESULT(%rbx),%r12d
    cmpl $-1,%r12d
    jne 1f
    xorl %r12d,%r12d
    movl $1,DEAD(%rbp)
1:  cmpl $0,M_MODE(%rbx)
    leaq M_SIZE(%rsp),%rsp
    popq %rbx
    je 2f
    addq $8,%rsp
2:  retq

LfinishArm:
    cmpl $0,DEAD(%rbp)
    jne 2f
    movl M_RESULT(%rbx),%eax
    cmpl $-1,%eax
    je 1f
    callq LtryEnumJoin
    jc 1f
    testl %eax,%eax
    jnz 3f
    cmpl $TY_FLOAT,%r12d
    jne 3f
    // Earlier integer arms share a single promotion block. This arm
    // and all future float arms skip over it.
    callq Ljump
    pushq %rax
    movq M_EXIT(%rbx),%rax
    callq LarmBind
    movq $0,M_EXIT(%rbx)
    xorl %r12d,%r12d
    callq Lpromote
    popq %rax
    callq Lbind
    jmp 1f
3:  callq Lconvert
1:  movl %r12d,M_RESULT(%rbx)
    movq MOVED(%rbp),%rax
    orq %rax,M_JOIN(%rbx)
2:  movl $0,DEAD(%rbp)
    movq M_LIVE(%rbx),%rax
    movq %rax,LIVE(%rbp)
    movq M_MOVED(%rbx),%rax
    movq %rax,MOVED(%rbp)
    retq

LarmLink:
    xorl %ecx,%ecx
    cmpq $0,(%rdi)
    je 1f
    movq %rax,%rcx
    subq (%rdi),%rcx
1:  movl %ecx,(%rax)
    movq %rax,(%rdi)
    retq
LarmBind:
    testq %rax,%rax
    jz 2f
1:  movl (%rax),%edx
    callq Lbind
    testl %edx,%edx
    je 2f
    subq %rdx,%rax
    jmp 1b
2:  retq

LvalidateVariant:
    callq LvalidateReference
    movl $2,%eax
    jmp LvalidateShape

#include "integer_patterns.inc"
LvariantPattern:
    GUARD
    callq LenumLayout
    cmpl $TOK_IDENT,(%r14)
    jne _rx_reject
    movq 8(%r14),%rax
    cmpw $95,(%rax)
    jne 1f
    NEXT
LcoverAll:
    movl M_FULL(%rbx),%eax
    movl $1,M_SEEN+4(%rbx)
    movl %eax,M_SEEN(%rbx)
    retq
1:  cmpl $TOK_DOT,STEP(%r14)
    jne 2f
    cmpq EN_NAME(%rdi),%rax
    jne _rx_reject
    NEXT
    NEXT
2:  callq LenumVariant
    cmpl $0,M_NEST(%rbx)
    jne 4f
    btl %ecx,M_SEEN(%rbx)
    jc _rx_reject
4:  pushq %rcx
    cmpl $-2,%edx
    jg 3f
    negl %edx
    movl EN_ARG0-8(%rdi,%rdx,4),%edx
    cmpl $-1,%edx
    je _rx_reject
3:  pushq %rdx
    BEGIN
    .byte 0x48,0x83,0x78,0x08
    END
    movl 8(%rsp),%eax
    movb %al,(%r15)
    incq %r15
    BEGIN
    .byte 0x0f,0x85
    END
    callq Lhole
    leaq M_MISS(%rbx),%rdi
    callq LarmLink
    popq %rdx
    popq %rcx
    cmpl $-1,%edx
    je LvariantCovered
    REQUIRE(TOK_LPAREN)
    movl %r12d,%eax
    movl %edx,%r12d
    callq LpropagateReadonly
    pushq %rcx
    BEGIN
    movq 16(%rax),%rax
    END
    cmpl $TOK_KW_IS,(%r14)
    jne 6f
    incl M_NEST(%rbx)
    callq LdynamicBinding
    jmp LpayloadEnd
6:  cmpl $TOK_LPAREN,(%r14)
    je 1f
    cmpl $TOK_LBRACE,(%r14)
    jne 2f
1:  xorl %eax,%eax
    callq Lpattern
    jmp LpayloadEnd
2:  cmpl $TOK_LPAREN,STEP(%r14)
    je 3f
    cmpl $TOK_DOT,STEP(%r14)
    jne 4f
3:  incl M_NEST(%rbx)
    callq LvalidateVariant
    callq LvariantPattern
    jmp LpayloadEnd
4:  xorl %edx,%edx
    cmpl $TOK_KW_MUT,(%r14)
    jne 5f
    NEXT
    incl %edx
    testl $TY_CONST,%r12d
    jnz _rx_reject
5:  movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpw $95,(%rax)
    je LpayloadEnd
    callq Ldeclare
    callq Lstore
LpayloadEnd:
    popq %rcx
    REQUIRE(TOK_RPAREN)
LvariantCovered:
    cmpl $0,M_NEST(%rbx)
    jne 1f
    btsl %ecx,M_SEEN(%rbx)
    jc _rx_reject
1:  retq

// At a control-flow join, complementary variants can infer one another's
// missing generic parameters. No runtime conversion is required.
LtryEnumJoin:
    movl %eax,%edx
    andl $~TY_CONST,%edx
    subl $EN_BASE,%edx
    cmpl $EN_LIMIT,%edx
    jb LenumJoin
    clc
    retq
LenumJoin:
    GUARD
    movl %eax,%ecx
    orl %r12d,%ecx
    andl $TY_CONST,%ecx
    pushq %rcx
    callq LenumLayout
    pushq %rdi
    movl %eax,%r12d
    callq LenumLayout
    movq (%rsp),%rsi
    movq EN_NAME(%rsi),%rax
    cmpq %rax,EN_NAME(%rdi)
    jne _rx_reject
    pushq %rdi
    pushq EN_ARG0(%rdi)
    pushq $0
1:  movq (%rsp),%rcx
    movq 16(%rsp),%rdi
    cmpl EN_ARITY(%rdi),%ecx
    jae 4f
    incl (%rsp)
    movq 24(%rsp),%rsi
    movl EN_ARG0(%rdi,%rcx,4),%eax
    movl EN_ARG0(%rsi,%rcx,4),%r12d
    cmpl %eax,%r12d
    je 1b
    cmpl $-1,%r12d
    je 1b
    cmpl $-1,%eax
    je 3f
    callq LenumJoin
    movl (%rsp),%ecx
    decl %ecx
3:  movl %r12d,8(%rsp,%rcx,4)
    jmp 1b
4:  addq $8,%rsp
    popq %rax
    popq %rdi
    addq $8,%rsp
    callq LenumSpecialize
    popq %rcx
    orl %ecx,%eax
    movl %eax,%r12d
    stc
    retq
