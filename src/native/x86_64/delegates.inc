// A delegate is a structural signature and one runtime word. The tag is
// a compiler-assigned function index plus one. Only escaping captures
// need arena space. A plain lambda retains its frame-only convention.
#define DL_SIZE (ST_FIELDS + 16*(PARAM_LIMIT+1))
#define DL_RESULT (ST_FIELDS+8)
#define DL_ENV F_BOUND
#define DL_TYPE (F_BOUND+4)
#define DL_PENDING ST_END

// Reuse the structural interner and generic type unification. Slot zero
// describes the result. The remaining slots describe arguments in order.
LdelegateType:
    GUARD
    NEXT
    REQUIRE(TOK_LPAREN)
    pushq %rcx
    pushq %rbx
    subq $DL_SIZE,%rsp
    movq %rsp,%rbx
    callq LdelegateInit
    cmpl $TOK_RPAREN,(%r14)
    je 2f
1:  cmpl $(PARAM_LIMIT+1),ST_COUNT(%rbx)
    jae _rx_reject
    callq LdelegateScalar
    movl ST_COUNT(%rbx),%ecx
    shll $4,%ecx
    movl %eax,DL_RESULT(%rbx,%rcx)
    incl ST_COUNT(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 2f
    NEXT
    jmp 1b
2:  REQUIRE(TOK_RPAREN)
    REQUIRE(TOK_ARROW)
    callq LdelegateScalar
    movl %eax,DL_RESULT(%rbx)
    callq LdelegateIntern
    addq $DL_SIZE,%rsp
    popq %rbx
    popq %rcx
    retq
// Delegate arguments and results must be safe to share. The generic
// placeholder is checked again after substitution in the concrete type.
LdelegateScalar:
    callq Ltype
    leal -PARAM_BASE(%rax),%ecx
    cmpl $PARAM_LIMIT,%ecx
    jb 1f
LdelegateShareable:
    cmpl $TY_FLOAT,%eax
    jbe 1f
    cmpl $TY_STR,%eax
    je 1f
    leal -TY_STRUCT_BASE(%rax),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae _rx_reject
    imull $STRUCT_SIZE,%edi,%edi
    testl $2,STRUCTS+ST_READONLY(%r13,%rdi)
    jnz 1f
    // A readonly record can mention itself in a callback signature.
    // Defer the copyability check until all its fields have been read.
    testl $ST_READING,STRUCTS+ST_READONLY(%r13,%rdi)
    jz _rx_reject
    orl $ST_NEEDS_COPY,STRUCTS+ST_READONLY(%r13,%rdi)
1:  retq
LdelegateInit:
    movq %rbx,%rdi
    xorl %eax,%eax
    movl $(DL_SIZE/8),%ecx
    rep stosq
    movl $TOK_KW_FN,ST_KIND(%rbx)
    movl $1,ST_COUNT(%rbx)
    retq
LdelegateIntern:
    callq LinternAggregate
    movl $3,ST_READONLY(%rdx)
    retq

// '(' was already consumed by Lprimary.
LdelegateOrGroup:
    cmpl $TOK_RPAREN,(%r14)
    jne 1f
    cmpl $TOK_FAT_ARROW,STEP(%r14)
    je LdelegateLiteral
    jmp Lgroup
1:  cmpl $TOK_IDENT,(%r14)
    jne Lgroup
    cmpl $TOK_COLON,STEP(%r14)
    jne Lgroup
LdelegateLiteral:
    GUARD
    callq LdelegateLiteralAllowed
    pushq %rbx
    callq LnewLambda
    movb $3,F_LAMBDA(%rbx)
    callq LlambdaParameters
    movq %r14,F_BODY(%rbx)
    callq Lmaterialize
    testl $RX_LOCKED,FEATURES(%r13)
    jz 1f
    // A closed function is just its validated tag. Environments built
    // inside a lock must never retain the protected object.
    cmpl $0,DL_ENV(%rbx)
    jne _rx_reject
1:
    movl F_RETURN(%rbx),%eax
    callq LdelegateShareable
    movq F_END(%rbx),%r14
    pushq %rbx
    subq $DL_SIZE,%rsp
    movq %rsp,%rbx
    callq LdelegateInit
    movq DL_SIZE(%rsp),%rsi
    movl F_RETURN(%rsi),%eax
    movl %eax,DL_RESULT(%rbx)
    xorl %ecx,%ecx
1:  cmpw F_COUNT(%rsi),%cx
    je 2f
    movzwl F_TYPES(%rsi,%rcx,2),%eax
    incl %ecx
    movl %ecx,%edi
    shll $4,%edi
    movl %eax,DL_RESULT(%rbx,%rdi)
    incl ST_COUNT(%rbx)
    jmp 1b
2:  callq LdelegateIntern
    addq $DL_SIZE,%rsp
    popq %rbx
    movl %eax,DL_TYPE(%rbx)
    movl DL_ENV(%rbx),%eax
    testl %eax,%eax
    jnz 3f
    movl F_ID(%rbx),%eax
    subl $(LAMBDA_BASE-1),%eax
    callq Limm
    jmp 6f
3:  callq Limm
    callq Lallocate
    BEGIN
    pushq %rax
    END
    xorl %r8d,%r8d
4:  cmpl DL_ENV(%rbx),%r8d
    jae 5f
    movzbl F_CAPTURES(%rbx,%r8),%eax
    cmpl $64,%eax
    jb 7f
    leal -63(%rax),%edx
    movq LAMBDA_FN(%rbp),%rcx
    callq LdelegateRead
    jmp 8f
7:  callq Lload
    callq LdelegateCaptureType
    jnc 8f
    pushq %r8
    movl $-1,%eax
    callq LwalkTemplate
    popq %r8
8:  movl %r8d,%eax
    callq LstoreFixedSlot
    incl %r8d
    jmp 4b
5:  BEGIN
    popq %rax
    subq %r9,%rax
    addq $ARENA_SIZE,%rax
    shlq $16,%rax
    .byte 0x66,0x0d             // or imm16,%ax
    END
    movl F_ID(%rbx),%eax
    subl $(LAMBDA_BASE-1),%eax
    movw %ax,(%r15)
    addq $2,%r15
6:  movl DL_TYPE(%rbx),%r12d
    popq %rbx
    retq

// Each environment row names either a parent local (0..63) or a slot
// in the parent's snapshot (64..127). The latter is copied by value,
// so escaping closures never retain the creating frame.
LdelegateCapture:
    testl %r9d,%r9d
    jnz LimmutablePath
    callq LdelegateResolve
    movq %r8,%rcx
    leal 1(%rax),%edx
    jmp LdelegateRead
LdelegateResolve:
    GUARD
    pushq %rbp
    movq LAMBDA_PARENT(%rbp),%rbp
    movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    jns 3f
    // Only another lexical delegate can forward a captured name.
    pushq %r8
    movq LAMBDA_FN(%rbp),%r8
    testq %r8,%r8
    jz LmissingLocal
    cmpb $3,F_LAMBDA(%r8)
    jne LmissingLocal
    callq LdelegateResolve
    popq %r8
    addl $64,%eax
    jmp 1f
3:  btq %rax,MOVED(%rbp)
    jc _rx_reject
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    pushq %rax
    callq LdelegateCaptureType
    popq %rax
1:  popq %rbp
    xorl %ecx,%ecx
2:  cmpl DL_ENV(%r8),%ecx
    je 4f
    cmpb %al,F_CAPTURES(%r8,%rcx)
    je 5f
    incl %ecx
    jmp 2b
4:  cmpl $64,%ecx
    jae _rx_reject
    movb %al,F_CAPTURES(%r8,%rcx)
    incl DL_ENV(%r8)
5:  movl %ecx,%eax
    retq

// Scalars and immutable records can be retained by value. A standard
// Vec needs a private snapshot, including its backing array. The same
// checked copier as Mutex<Vec<T>> rejects mutable element aliases.
// Carry indicates that the creating frame must emit a copy.
LdelegateCaptureType:
    leal -MUTEX_BASE(%r12),%eax
    cmpl $(TYPE_LIMIT-MUTEX_BASE),%eax
    jb 1f
    cmpl $TY_ATOMIC_I64,%r12d
    je 1f
    cmpl $TY_STR,%r12d
    je 1f
    cmpl $TY_FLOAT,%r12d
    jbe 1f
    callq LstructLayout
    testl $2,ST_READONLY(%rdi)
    jnz 1f
    cmpl $1,ST_ARITY(%rdi)
    jne _rx_reject
    movq (%rdi),%rdi
    movq %rdi,%rax
    subq STD_WORK(%r13),%rax
    subq $STD_FAMILIES,%rax
    cmpq $(STD_FAMILY_LIMIT*16),%rax
    jae _rx_reject
    movq 8(%rdi),%rax
    cmpq STD_WORK(%r13),%rax
    jb _rx_reject
    movq (%rdi),%rax
    cmpl $0x00636556,(%rax)     // Vec
    jne _rx_reject
    orl $TY_CONST,%r12d
    stc
    retq
1:  clc
    retq
LdelegateRead:
    movzwl F_COUNT(%rcx),%eax
    BEGIN
    .byte 0x48,0x8b,0x85
    END
    leal 16(,%rax,8),%eax
    EMIT32
    BEGIN
    .byte 0x48,0x8b,0x80
    END
    leal (,%rdx,8),%eax
    EMIT32
    retq

// A delegate witnesses the embedded Fn1 or Fn2 contract only. Its
// ordered argument and result IDs must match the entire bound tuple.
// rdi = trait, rsi = signature, edx = packed generic arguments.
LdelegateBound:
    movl TR_FIRST(%rdi),%eax
    cmpl TR_END(%rdi),%eax
    jae _rx_reject
    imull $FN_SIZE,%eax,%eax
    movq FUNCTIONS+F_PARAMS(%r13,%rax),%rax
    cmpq STD_WORK(%r13),%rax
    jb _rx_reject
    movq TR_NAME(%rdi),%rax
    cmpq $0x316e46,(%rax)           // Fn1
    je 1f
    cmpq $0x326e46,(%rax)           // Fn2
    jne _rx_reject
1:  movl TR_ARITY(%rdi),%ecx
    cmpl ST_COUNT(%rsi),%ecx
    jne _rx_reject
    movq %rsi,%rdi
2:  decl %ecx
    jz 3f
    addq $16,%rsi
    movzbl %dl,%eax
    cmpl %eax,DL_RESULT(%rsi)
    jne _rx_reject
    shrl $8,%edx
    jmp 2b
3:  movzbl %dl,%eax
    cmpl %eax,DL_RESULT(%rdi)
    jne _rx_reject
    retq

LdelegateAllowed:
    testl $RX_LOCKED,FEATURES(%r13)
    jnz _rx_reject
LdelegateLiteralAllowed:
    cmpl $0,ACTIVE_REGIONS(%r13)
    jne _rx_reject
    testl $(4|RX_CHUNK),FEATURES(%r13)
    jnz _rx_reject
    movq REGIONS(%rbp),%rax
    testq %rax,%rax
    jz 1f
    cmpl $TOK_KW_SCOPE,REG_KIND(%rax)
    jne _rx_reject
1:  retq

// Failed named lookup from Lcall. Recover the original cursor and use
// the normal local or field access checks before calling the value.
LdelegateFallback:
    movq (%rsp),%r14
    movl (CALL_FLAGS+8)(%rsp),%eax
    addq $(CALL_BORROWS+16),%rsp
    popq %rbx
    cmpl $3,%eax
    je 1f
    testl %eax,%eax
    jnz LmissingCall
    movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    js LmissingLocal
    callq Lload
    jmp LdelegateCall
1:  movl %r12d,%eax
    andl $~TY_CONST,%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae LmissingCall
    movq -8(%r14),%rdx
    cmpq $0x6c6c6163,(%rdx)       // call
    jne 2f
    callq LstructLayout
    cmpl $TOK_KW_FN,ST_KIND(%rdi)
    je LdelegateCall
2:  subq $(2*STEP),%r14
    cmpl $TOK_DOT,(%r14)
    jne _rx_reject
    callq LfieldAddress
    callq LreadElement
    jmp LdelegateCall

LdelegatePostfix:
    leal -TY_STRUCT_BASE(%r12),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae LoperandDone
    imull $STRUCT_SIZE,%edi,%edi
    cmpl $TOK_KW_FN,STRUCTS+ST_KIND(%r13,%rdi)
    jne LoperandDone
    callq LdelegateCall
    jmp Lpostfix

LdelegateCall:
    orl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
    GUARD
    callq LdelegateAllowed
    callq LstructLayout
    cmpl $TOK_KW_FN,ST_KIND(%rdi)
    jne _rx_reject
    REQUIRE(TOK_LPAREN)
    pushq %rbx
    movq %rdi,%rbx
    BEGIN
    pushq %rax
    END
    pushq $1
1:  movl (%rsp),%ecx
    cmpl ST_COUNT(%rbx),%ecx
    je 3f
    cmpl $1,%ecx
    je 2f
    REQUIRE(TOK_COMMA)
2:  callq Lexpr
    movl (%rsp),%ecx
    shll $4,%ecx
    movl DL_RESULT(%rbx,%rcx),%eax
    callq Lconvert
    BEGIN
    pushq %rax
    END
    incl (%rsp)
    jmp 1b
3:  addq $8,%rsp
    REQUIRE(TOK_RPAREN)
    BEGIN
    .byte 0xe8
    END
    // Thread the outstanding rel32 operands into a private fixup list.
    movq DL_PENDING(%rbx),%rax
    movq %r15,DL_PENDING(%rbx)
    testq %rax,%rax
    jz 4f
    subq %r15,%rax
4:  EMIT32
    BEGIN
    .byte 0x48,0x81,0xc4
    END
    movl ST_COUNT(%rbx),%eax
    shll $3,%eax
    EMIT32
    movl DL_RESULT(%rbx),%r12d
    popq %rbx
    retq

// Finalize each used signature after the last body has been lowered.
// A value can select a matching function only, never a guest address.
LdelegateSeal:
    pushq %r12
    movl $TY_STRUCT_BASE,%r12d
    leaq STRUCTS(%r13),%rbx
1:  leal -TY_STRUCT_BASE(%r12),%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 8f
    cmpl $TOK_KW_FN,ST_KIND(%rbx)
    jne 7f
    movq DL_PENDING(%rbx),%rax
    testq %rax,%rax
    jz 7f
2:  movslq (%rax),%rdx
    callq Lbind
    addq %rdx,%rax
    testq %rdx,%rdx
    jnz 2b
    BEGIN
    .byte 0x48,0x8b,0x84,0x24
    END
    movl ST_COUNT(%rbx),%eax
    shll $3,%eax
    EMIT32
    BEGIN
    movzwl %ax,%edx
    shrq $16,%rax
    END
    movl NFNS(%r13),%eax
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%r9
    leaq FUNCTIONS(%r13),%r8
3:  cmpq %r9,%r8
    jae 6f
    cmpb $3,F_LAMBDA(%r8)
    jne 5f
    cmpl %r12d,DL_TYPE(%r8)
    jne 5f
    BEGIN
    .byte 0x81,0xfa            // cmp imm32,%edx
    END
    movl F_ID(%r8),%eax
    subl $(LAMBDA_BASE-1),%eax
    EMIT32
    cmpl $0,DL_ENV(%r8)
    jne 4f
    BEGIN
    .byte 0x0f,0x84            // je rel32
    END
    movq F_ENTRY(%r8),%rax
    callq Lback
    jmp 5f
4:
    BEGIN
    .byte 0x0f,0x85
    END
    callq Lhole
    pushq %rax
    BEGIN
    leaq -ARENA_SIZE(%r9,%rax),%rax
    END
    callq LvalidateReference
    movl DL_ENV(%r8),%eax
    callq LvalidateShape
    BEGIN
    .byte 0x48,0x89,0x84,0x24
    END
    movl ST_COUNT(%rbx),%eax
    shll $3,%eax
    EMIT32
    BEGIN
    .byte 0xe9
    END
    movq F_ENTRY(%r8),%rax
    callq Lback
    popq %rax
    callq Lbind
5:  addq $FN_SIZE,%r8
    jmp 3b
6:  BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
7:  incl %r12d
    addq $STRUCT_SIZE,%rbx
    jmp 1b
8:  popq %r12
    retq
