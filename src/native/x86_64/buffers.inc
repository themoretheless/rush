// Array misses read the initializer, even for length zero.
Larray:
    REQUIRE(TOK_LPAREN)
    callq Lexpr
    callq LawaitValue
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    // Match the ARM array limit. Compare unsigned before adding the header.
    cmpq $0x2000000,%rax
    jbe 1f
    xorl %eax,%eax
1:
    END
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    movl $LEASE_ARRAY,%eax
    callq LtrackedAlloc
    jmp 2f
1:  callq LallocateBuffer
2:  BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq LexprMove
    callq LawaitValue
    REQUIRE(TOK_RPAREN)
    movl %r12d,%eax
    callq LarrayType
    movl %eax,%r12d
    callq LcheckTopSpan
    BEGIN
    popq %rdx
    movq (%rdx),%rcx
    movq %rax,BUF_INIT(%rdx)
    movq BUF_DATA(%rdx),%rdi
    rep stosq
    movq %rdx,%rax
    END
    retq

// array_copy uses the same checked memmove as buf_copy, but the logical
// element types must match. Never turn a borrowed element into a writable
// alias or bulk-copy query-local references into a persistent session.
LarrayArgument:
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    subl $ARRAY_BASE,%eax
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%eax
    jae _rx_reject
    testl %ebx,%ebx
    jnz 1f
    testl $TY_CONST,%r12d
    jnz _rx_reject
    cmpq $0,REGIONS(%rbp)
    jne 9f
    testl $4,FEATURES(%r13)
    jnz 9f
    testl $RX_LOCKED,FEATURES(%r13)
    jz 2f
    cmpl $TY_FLOAT,%eax
    jbe 2f
    callq LlockShareable
    jmp 2f
9:
    cmpl $TY_FLOAT,%eax
    ja _rx_reject
2:  movl %eax,8(%rsp)
    jmp 3f
1:  testl $TY_CONST,%r12d
    jz 4f
    callq LmakeReadonly
4:  cmpl 8(%rsp),%eax
    jne _rx_reject
3:  callq LvalidateBuffer
    jmp LsaveArgument

// As in delegate captures, only immutable values with execution-wide
// storage may cross this boundary. A scoped helper can also be called
// inside a region, whose allocations are rewound before execution ends.
LlockShareable:
    cmpl $0,ACTIVE_REGIONS(%r13)
    jne _rx_reject
    testl $(4|RX_TRACK),FEATURES(%r13)
    jnz _rx_reject
    jmp LdelegateShareable

// Track only an entire constructor initializer in a protected frame.
// Nested calls, projections and parameters never confer ownership.
LnoteFreshBuffer:
    leal -TY_I64_BUF(%r12),%ecx
    cmpl $(TY_U8_BUF-TY_I64_BUF),%ecx
    jbe 1f
    cmpl $TY_F32_BUF,%r12d
    jne 9f
1:  callq LfreshConstructor
    jnc 9f
    btsq %rax,FRESH_BUFFERS(%rbp)
9:  retq

// A direct assignment to a protected field has the same ownership
// proof as a fresh local initializer. Carry reports the entire match.
LfreshConstructor:
    cmpl $TOK_RPAREN,-STEP(%r14)
    jne 9f
    movq TOKENS(%r13),%r8
    cmpq STD_WORK(%r13),%r14
    cmovaeq STD_TOKENS(%r13),%r8
    addq $(3*STEP),%r8              // '=', constructor and opening paren
    leaq -STEP(%r14),%rdx
    movl $1,%ecx
2:  cmpq %r8,%rdx
    jb 9f
    subq $STEP,%rdx
    cmpl $TOK_RPAREN,(%rdx)
    jne 3f
    incl %ecx
3:  cmpl $TOK_LPAREN,(%rdx)
    jne 2b
    decl %ecx
    jnz 2b
    cmpl $TOK_EQ,(-2*STEP)(%rdx)
    jne 9f
    leal (TK_I64-TY_I64_BUF)(%r12),%ecx
    cmpl %ecx,-STEP(%rdx)
    jne 9f
    stc
    retq
9:  clc
    retq

LlockBuffer:
    testl $(4|RX_TRACK|RX_VIEWS),FEATURES(%r13)
    jnz _rx_reject
    callq LfreshConstructor
    jc 3f
    cmpl $TOK_EQ,(-2*STEP)(%r14)
    jne _rx_reject
    cmpl $TOK_IDENT,-STEP(%r14)
    jne _rx_reject
    movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    js _rx_reject
    btq %rax,MOVED(%rbp)
    jnc _rx_reject
    btrq %rax,FRESH_BUFFERS(%rbp)
    jnc _rx_reject
3:  cmpl $0,ACTIVE_REGIONS(%r13)
    je 9f
    cmpw $0,FRAME_HAS_MARK(%rbp)
    je _rx_reject
    // A helper which grows a local buffer may also be called with an
    // outer destination. Never publish across the active rewind cursor.
    BEGIN
    movq REGION_CALL_MARK(%rbp),%rdx
    testq %rdx,%rdx
    jz 1f
    cmpq %rdx,(%rsp)
    jae 2f
1:  movq %r11,%rsp
    movq $-1,%rdx
    retq
2:
    END
9:  retq

LlockStore:
    leal -TY_I64_BUF(%r12),%eax
    cmpl $(TY_U8_BUF-TY_I64_BUF),%eax
    jbe LlockBuffer
    cmpl $TY_F32_BUF,%r12d
    je LlockBuffer
    // Moving a record between a callback and its caller must not
    // export a mutable alias. Copy it with the same layout checks as
    // mutex construction. Temporary region values stay prohibited.
    leal -TY_STRUCT_BASE(%r12),%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 1f
    cmpl $0,LOCK_KIND(%r13)
    je _rx_reject
    cmpl $0,ACTIVE_REGIONS(%r13)
    jne _rx_reject
    testl $(4|RX_TRACK),FEATURES(%r13)
    jnz _rx_reject
    imull $STRUCT_SIZE,%eax,%eax
    testl $2,STRUCTS+ST_READONLY(%r13,%rax)
    jnz 1f
    movl $-1,%eax
    jmp LwalkTemplate
1:  movl %r12d,%eax
    cmpl $ARRAY_BASE,%eax
    jb LlockShareable
    // Embedded collections replace their backing array when growing.
    // The new array is fresh. Never allow guest code to export an array
    // borrowed from a lock, even if all its elements are immutable.
    cmpq STD_WORK(%r13),%r14
    jb _rx_reject
    subl $ARRAY_BASE,%eax
    jmp LlockShareable

Lbuffer:
    cmpl $TK_STR,%eax
    je _rx_reject
    subl $(TK_I64-TY_I64_BUF),%eax
    pushq %rax
    cmpl $TOK_LBRACKET,(%r14)
    je LbufferLiteral
    REQUIRE(TOK_LPAREN)
    testl $RX_TRACK,FEATURES(%r13)
    jnz LtrackedBuffer
    // A literal length needs no runtime size conversion. Include both
    // descriptor words and the arena header in the reservation budget.
    cmpl $TOK_INT,(%r14)
    jne 1f
    cmpl $TOK_RPAREN,STEP(%r14)
    jne 1f
    cmpq $((LOCAL_EXTENT-ARENA_DATA-24)/8),8(%r14)
    ja 1f
    movq 8(%r14),%rax
    addq $(2*STEP),%r14
    addq $2,%rax
    callq Limm
    popq %r12
    leal 8(,%rax,8),%eax
    callq LboundedReserve
    jmp LbufferHeader
1:  callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    popq %r12
LallocateBuffer:
    BEGIN
    cmpq $(ARENA_OBJECT_LIMIT/8-3),%rax
    jbe 1f
    // Invalid counts produce an empty buffer. A positive count whose
    // byte size would overflow the machine word is an execution fault.
    testq %rax,%rax
    js 2f
    movq %rax,%rcx
    shrq $61,%rcx
    jz 2f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
2:  xorl %eax,%eax
1:  addq $2,%rax
    END
    callq Lallocate
LbufferHeader:
    BEGIN
    leaq 16(%rax),%rax
    subq $2,%rdx
    movq %rdx,(%rax)
    movq $0,BUF_INIT(%rax)
    leaq 8(%rax),%rcx
    movq %rcx,BUF_DATA(%rax)
    END
    retq

// Both paths check the actual arena limit. Programs without a launch
// primitive can omit worker loads, retry branches and locked instructions.
.macro RESERVE_CELLS shared
    cmpq $(ARENA_OBJECT_LIMIT/8-1),%rax
    ja 1f
    movq %rax,%rdx
    movq -ARENA_SIZE(%r9),%rax
3:  leaq 8(%rax,%rdx,8),%rcx
    cmpq ARENA_BOUND-ARENA_SIZE(%r9),%rcx
    ja 1f
.if \shared
    cmpl $0,ARENA_WORKERS-ARENA_SIZE(%r9)
    je 4f
    lock cmpxchgq %rcx,-ARENA_SIZE(%r9)
    jne 3b
    jmp 5f
4:
.endif
    movq %rcx,-ARENA_SIZE(%r9)
5:  movq %rdx,(%rax)
    jmp 2f
1:  movq %r11,%rsp
    movq $-1,%rdx
    retq
2:
.endm
#include "reservation.inc"
Lallocate:
    andl $~RX_LOCAL,FEATURES(%r13)
Lreserve:
    orl $SCRATCH_USES,FRAME_SCRATCH(%rbp)
    orl $2,FEATURES(%r13)
    testl $RX_MAY_FORK,FEATURES(%r13)
    jnz LsharedReserve
    BEGIN
    RESERVE_CELLS 0
    END
    retq
LsharedReserve:
    BEGIN
    RESERVE_CELLS 1
    END
    retq

// Emit a single allocation before the first expression, then patch the
// count after parsing ']'. Runtime stack use stays constant for long lists.
LbufferLiteral:
    NEXT
    pushq %rbx
    xorl %ebx,%ebx
    BEGIN
    .byte 0xb8                    // mov imm32, %eax
    END
    callq Lhole
    pushq %rax
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    movl 16(%rsp),%r12d
    callq LtrackedTyped
    jmp 2f
1:  // At most 4095 elements. Patch the checked reservation's count
    // directly, including both header cells for an untracked buffer.
    callq Lreserve
    callq LbufferHeader
2:  BEGIN
    pushq %rax
    END
LliteralElement:
    cmpl $TOK_RBRACKET,(%r14)
    je 3f
    cmpl $4095,%ebx
    jae _rx_reject
    callq Lexpr
    callq LawaitValue
    movl 16(%rsp),%eax
    callq LbufferElementType
    callq Lconvert
    movl 16(%rsp),%eax
    callq LpackElement
    movl %ebx,%eax
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    movq (%rsp),%rcx
    LIVE_SPAN(%rcx)
    movq BUF_DATA(%rcx),%rcx
    .byte 0x48,0x89,0x81
    END
    shll $3,%eax
    EMIT32
    jmp 2f
1:  callq LstoreFixedSlot
2:  incl %ebx
    cmpl $TOK_COMMA,(%r14)
    jne 3f
    NEXT
    jmp LliteralElement
3:  REQUIRE(TOK_RBRACKET)
    popq %rax
    movl %ebx,(%rax)
    testl $RX_TRACK,FEATURES(%r13)
    jnz 4f
    addl $2,(%rax)
    leal 24(,%rbx,8),%eax
    callq LaccountReserve
4:
    popq %rbx
    popq %r12
    BEGIN
    popq %rax
    END
    retq

// eax = constant zero-based index. The generated stack holds the object.
LstoreFixedSlot:
    BEGIN
    movq (%rsp),%rcx
    .byte 0x48,0x89,0x81
    END
    leal 8(,%rax,8),%eax
    EMIT32
    retq

Llength:
    REQUIRE(TOK_LPAREN)
    testl $RX_CHUNK,FEATURES(%r13)
    jz 1f
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    cmpl $TOK_RPAREN,STEP(%r14)
    jne 1f
    movq 8(%r14),%rax
    callq LlookupValue
    testl %eax,%eax
    js 1f
    cmpl $0,SLOTS+TYPE(%rbp,%rdx)
    js LbatchLength
1:
    callq Lgroup
    cmpl $TY_RANGE,%r12d
    je LrangeLength
    callq LvalidateBuffer
    BEGIN
    movq (%rax),%rax
    END
    xorl %r12d,%r12d
    retq
LvalidateBuffer:
    movl %r12d,%ecx
    andl $~TY_CONST,%ecx
    cmpl $TY_RANGE,%ecx
    je LtypeError
    cmpl $TY_I64_BUF,%ecx
    jb LtypeError
    cmpl $PARAM_BASE,%ecx
    jae LtypeError
    cmpl $ARRAY_BASE,%ecx
    jae LvalidateReference
    cmpl $TY_STRUCT_BASE,%ecx
    jae LtypeError
LvalidateReference:
    cmpl $TASK_TYPE,%r12d
    jae _rx_reject
    cmpl $TY_ATOMIC_I64,%r12d
    jb _rx_reject
    cmpl $TY_STR,%r12d
    je LstringBounds
    movl %r12d,%ecx
    andl $~TY_CONST,%ecx
    cmpl $ARRAY_BASE,%ecx
    jb 1f
    cmpl $PARAM_BASE,%ecx
    jb LvalidateSpan
1:  cmpl $TY_I64_BUF,%ecx
    jb 2f
    cmpl $TY_F32_BUF,%ecx
    jbe LvalidateSpan
2:  orl $2,FEATURES(%r13)
    BEGIN
    movq -ARENA_SIZE(%r9),%r8
    leaq ARENA_DATA-ARENA_SIZE(%r9),%rcx
    END
3:  BEGIN
    cmpq %rcx,%rax
    jb 1f
    cmpq %r8,%rax
    jae 1f
    testq $7,%rax
    jnz 1f
    movq %r8,%rcx
    subq %rax,%rcx
    shrq $3,%rcx
    cmpq (%rax),%rcx
    ja 2f
1:  movq %r11,%rsp
    movq $-1,%rdx
    retq
2:
    END
    retq

// Validate the descriptor and backing span independently. Subtract
// before comparing lengths, including a one-past pointer for empty spans.
LvalidateSpan:
    orl $2,FEATURES(%r13)
    BEGIN
    movq -ARENA_SIZE(%r9),%r8
    leaq ARENA_DATA+16-ARENA_SIZE(%r9),%rcx
    cmpq %rcx,%rax
    jb 1f
    cmpq %r8,%rax
    jae 1f
    testq $7,%rax
    jnz 1f
    movq BUF_DATA(%rax),%rdx
    testq $7,%rdx
    jnz 1f
    cmpq %rcx,%rdx
    jb 1f
    subq %rdx,%r8
    jb 1f
    shrq $3,%r8
    cmpq (%rax),%r8
    jae 2f
1:  movq %r11,%rsp
    movq $-1,%rdx
    retq
2:
    END
    testl $RX_VIEWS,FEATURES(%r13)
    jz LspanDone
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $ARRAY_BASE,%eax
    jae LspanDone
    // A packed view has a second span measured in widened bytes.
    BEGIN
    movq BUF_INIT(%rax),%rdx
    testq %rdx,%rdx
    jz 2f
    cmpq %rcx,%rdx
    jb 1f
    movq %rdx,%rdi
    andq $-8,%rdi
    movq -ARENA_SIZE(%r9),%r8
    subq %rdi,%r8
    jb 1f
    shrq $5,%r8
    testb $1,%dl
    jnz 3f
    shrq $1,%r8
3:  cmpq (%rax),%r8
    jae 2f
1:  movq %r11,%rsp
    movq $-1,%rdx
    retq
2:
    END
LspanDone:
    retq

// Only reads from arrays may reach the initializer. Ordinary buffers and
// every write use a null address on a miss, including negative indices.
Laddress:
    callq LparseIndex
    cmpl $ARRAY_BASE,%edx
    jb LcheckedAddress
    BEGIN
    popq %rcx
    leaq BUF_INIT(%rcx),%rdx
    movq BUF_DATA(%rcx),%rdi
    cmpq (%rcx),%rax
    leaq (%rdi,%rax,8),%rax
    cmovaeq %rdx,%rax
    END
    retq
LstoreAddress:
    callq LfixedIndex
    jc LaddressDone
    pushq %r12
    callq LindexStart
    cmpl $TY_RANGE,%r12d
    je _rx_reject
    popq %rax
    callq LparseIndex
    testl $RX_TRACK,FEATURES(%r13)
    jz LcheckedAddress
    BEGIN
    pushq (%rsp)
    END
LcheckedAddress:
    testl $RX_VIEWS,FEATURES(%r13)
    jz 3f
    cmpl $TY_F32_BUF,%edx
    je LviewAddress
    cmpl $TY_F64_BUF,%edx
    je LviewAddress
    cmpl $TY_I64_BUF,%edx
    je LviewAddress
3:  BEGIN
    popq %rcx
    END
    cmpl $TY_STR,%edx
    je 1f
    BEGIN
    movq BUF_DATA(%rcx),%rdi
    END
    jmp 2f
1:  BEGIN
    leaq 8(%rcx),%rdi
    END
2:  BEGIN
    xorl %edx,%edx
    cmpq (%rcx),%rax
    leaq (%rdi,%rax,8),%rax
    cmovaeq %rdx,%rax
    END
LaddressDone:
    retq
// A non-negative literal index can use a displacement directly. Keep
// both the span check and the unsigned bounds check, including zero
// length slices. Arrays, views and revocable leases need their own path.
// CF set returns the same type and nullable address as LcheckedAddress.
LfixedIndex:
    testl $(RX_TRACK|RX_VIEWS),FEATURES(%r13)
    jnz 9f
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_F32_BUF,%eax
    je 1f
    subl $TY_I64_BUF,%eax
    cmpl $(TY_U8_BUF-TY_I64_BUF),%eax
    ja 9f
1:  cmpl $TOK_LBRACKET,(%r14)
    jne 9f
    cmpl $TOK_INT,STEP(%r14)
    jne 9f
    cmpl $TOK_RBRACKET,(2*STEP)(%r14)
    jne 9f
    cmpq $15,(STEP+8)(%r14)
    ja 9f
    callq LvalidateSpan
    BEGIN
    xorl %ecx,%ecx
    cmpq $1,(%rax)
LfixedCmpEnd:
    leaq 8(%rdx),%rax
LfixedLeaEnd:
    cmovbeq %rcx,%rax
LfixedEnd:
    END
    movb (STEP+8)(%r14),%al
    movb %al,(LfixedCmpEnd-LfixedEnd-1)(%r15)
    shlb $3,%al
    movb %al,(LfixedLeaEnd-LfixedEnd-1)(%r15)
    addq $(3*STEP),%r14
    movl %r12d,%eax
    callq LindexType
    stc
    retq
9:  clc
    retq
LparseIndex:
    REQUIRE(TOK_RBRACKET)
    cmpl $TY_STR,%eax
    je LindexType
    callq LcheckTopSpan
LindexType:
    movl %eax,%edx
    andl $~TY_CONST,%edx
    cmpl $ARRAY_BASE,%edx
    jb 3f
    leal -ARRAY_BASE(%rdx),%r12d
    jmp LpropagateReadonly
3:  movl %edx,%eax
    callq LbufferElementType
    movl %eax,%r12d
    movl %edx,%eax
    retq
LbufferElementType:
    cmpl $TY_F64_BUF,%eax
    je 1f
    cmpl $TY_F32_BUF,%eax
1:  sete %al
    movzbl %al,%eax
    retq
LreadElement:
    testl $RX_VIEWS,FEATURES(%r13)
    jnz LreadView
    BEGIN
    testq %rax,%rax
    jz 1f
    movq (%rax),%rax
1:
    END
    retq

LfieldStatement:
    movq %r14,%rcx
1:  addq $(2*STEP),%rcx
    cmpl $TOK_IDENT,(%rcx)
    jne Lstandalone
    cmpl $TOK_DOT,STEP(%rcx)
    je 1b
    cmpl $TOK_LBRACKET,STEP(%rcx)
    jne LcheckWrite
    jmp LscanBracket
LindexStatement:
    // Look ahead without modifying the token cursor or emitting the index.
    movq %r14,%rcx
LscanBracket:
    xorl %edx,%edx
1:  addq $STEP,%rcx
    movl (%rcx),%eax
    testl %eax,%eax
    jz _rx_reject
    cmpl $TOK_LBRACKET,%eax
    jne 2f
    incl %edx
2:  cmpl $TOK_RBRACKET,%eax
    jne 1b
    decl %edx
    jnz 1b
LcheckWrite:
    movl STEP(%rcx),%eax
    cmpl $TOK_EQ,%eax
    je LwriteRoot
    cmpl $TOK_PLUS_EQ,%eax
    jb Lstandalone
    cmpl $TOK_SHR_EQ,%eax
    ja Lstandalone
    leaq Lcompound(%rip),%rcx
    cmpb $0,-TOK_PLUS_EQ(%rcx,%rax)
    je Lstandalone
LwriteRoot:
    movq 8(%r14),%rax
    NEXT
    callq Llookup
    testl %eax,%eax
    jns 1f
    movq LAMBDA_FN(%rbp),%rax
    testq %rax,%rax
    jz LmissingLocal
    cmpb $2,F_LAMBDA(%rax)
    jne LmissingLocal
    callq LlambdaWrite
    jmp LwritePath
1:  movl %eax,%edx
    shll $4,%edx
    cmpl $0,SLOTS+MUT(%rbp,%rdx)
    je LimmutablePath
    callq Lload
LwritePath:
    testl $TY_CONST,%r12d
    jnz LimmutablePath
    cmpl $TOK_DOT,(%r14)
    jne LwriteIndex
    callq LfieldAddress
    cmpl $TOK_DOT,(%r14)
    je 1f
    cmpl $TOK_LBRACKET,(%r14)
    je 1f
    testl %edx,%edx
    jne LimmutablePath
    jmp LwriteAddress
1:  callq LreadElement
    jmp LwritePath
LwriteIndex:
    cmpl $TY_STR,%r12d
    je _rx_reject
    leal -TY_STRUCT_BASE(%r12),%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 1f
    callq LopSetIndex
    jmp Lstatements
1:
    callq LstoreAddress
LwriteAddress:
    pushq %rax
    pushq %r12
    BEGIN
    pushq %rax
    END
    movl (%r14),%eax
    NEXT
    cmpl $TOK_EQ,%eax
    je 4f
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    leaq Lcompound(%rip),%rcx
    movzbl -TOK_PLUS_EQ(%rcx,%rax),%eax
    pushq %rax
    // A field captures its old value before the RHS. A buffer captures
    // only its address, then reads the slot after the RHS has run.
    cmpq $0,16(%rsp)
    jne 8f
    callq LreadElement
    BEGIN
    pushq %rax
    END
8:  callq Lexpr
    cmpq $0,16(%rsp)
    je 9f
    callq LcheckStoreSpan
    BEGIN
    pushq %rax
    movq 8(%rsp),%rax
    END
    callq LreadElement
    BEGIN
    xchgq %rax,(%rsp)
    END
9:  popq %rax
    movl (%rsp),%edx
    callq Lbinary
    jmp 5f
4:  callq LexprStore
5:  popq %rax
    callq Lconvert
    callq LregionScalar
    // A persistent object must not retain query scratch, a lock's
    // private payload, or references borrowed from a caller's region.
    cmpl $TY_FLOAT,%r12d
    jbe 8f
    testl $RX_LOCKED,FEATURES(%r13)
    jz 7f
    callq LlockStore
    jmp 8f
7:
    testl $4,FEATURES(%r13)
    jz 8f
    BEGIN
    movq ARENA_MARK-ARENA_SIZE(%r9),%rdx
    cmpq %r9,%rax
    jae 1f
    cmpq %rdx,%rax
    jb 1f
    cmpq %rdx,(%rsp)
    jae 1f
    cmpq $0,(%rsp)
    je 1f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
1:
    END
8:  popq %rax
    testl %eax,%eax
    jz 6f
    testl $RX_TRACK,FEATURES(%r13)
    jz 6f
    callq LcheckStoreSpan
    BEGIN
    popq %rcx
    movq %rcx,(%rsp)
    END
6:  callq LpackElement
    testl $RX_VIEWS,FEATURES(%r13)
    jnz LwriteView
    BEGIN
    popq %rcx
    testq %rcx,%rcx
    jz 1f
    movq %rax,(%rcx)
1:
    END
    jmp Lstatements

// All slots are widened. Round at the point of storage for u8 and f32.
LpackElement:
    cmpl $TY_U8_BUF,%eax
    jne 6f
    BEGIN
    movzbl %al,%eax
    END
6:  cmpl $TY_F32_BUF,%eax
    jne 7f
    BEGIN
    movq %rax,%xmm0
    cvtsd2ss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    movq %xmm0,%rax
    END
7:  retq

LtrackedBuffer:
    callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    popq %r12
LtrackedTyped:
    movl $8,%eax
    cmpl $TY_U8_BUF,%r12d
    jne 1f
    movl $1,%eax
1:  cmpl $TY_F32_BUF,%r12d
    jne LtrackedAlloc
    movl $4,%eax
LtrackedAlloc:
    orl $2,FEATURES(%r13)
    andl $~RX_LOCAL,FEATURES(%r13)
    BEGIN
    movq %rax,%rdi
    .byte 0x48,0xc7,0xc6        // mov imm32, %rsi (sign extended)
    END
    EMIT32
    leaq _rx_lease_buffer(%rip),%rax
    callq LhostCall
    jmp LcheckHostFault

LcheckTopSpan:
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    movq (%rsp),%rcx
    LIVE_SPAN(%rcx)
    END
1:  retq
LcheckStoreSpan:
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    movq 8(%rsp),%rcx
    LIVE_SPAN(%rcx)
    END
1:  retq
