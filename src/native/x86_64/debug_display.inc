.section __TEXT,__cstring,cstring_literals
LhFrame: .asciz "  #%u %s (line %u)\n"
LjTrace: .asciz "{\"event\":\"backtrace\",\"frames\":["
LjFrame: .asciz "{\"fn\":\"%s\",\"line\":%u}"
LhLine: .asciz "%s%u: %.*s\n"
Larrow: .asciz " -> "
Lspace: .asciz "    "
LjLocals: .asciz "{\"event\":\"locals\",\"locals\":["
LjLocal: .asciz "{\"name\":\"%s\",\"type\":\"%s\",\"value\":"
LjRead: .asciz "{\"event\":\"print\",\"name\":\"%s\",\"type\":\"%s\",\"value\":"
LjWrite: .asciz "{\"event\":\"set\",\"name\":\"%s\",\"type\":\"%s\",\"value\":"
LhLocal: .asciz "  %s: %s = "
LhRead: .asciz "%s = "
LhWrite: .asciz "[rush-dbg] set %s = "
Lempty: .asciz "  (no locals)\n"
LnotFound: .asciz "local not found"
LbadValue: .asciz "invalid value or unsupported type for set"
LendLocal: .asciz "}"
Ltrue: .asciz "true"
Lfalse: .asciz "false"
LintValue: .asciz "%lld"
LfloatValue: .asciz "%.17g"
Lnull: .asciz "null"
LintName: .asciz "int"
LfloatName: .asciz "float"
LstrName: .asciz "str"
Li64Name: .asciz "i64_buf"
Lf64Name: .asciz "f64_buf"
Lu8Name: .asciz "u8_buf"
Lf32Name: .asciz "f32_buf"
LstructName: .asciz "struct"
LchanName: .asciz "chan"
LatomicName: .asciz "atomic_i64"
LrangeName: .asciz "Range"
LbufLen: .asciz "<buf len=%llu>"
.section __DATA,__const
.p2align 3
Lnames:
    .quad LintName,LfloatName,LstructName,LatomicName,LchanName,Li64Name
    .quad Lf64Name,Lu8Name,LstrName,LstructName,Lf32Name,LrangeName
.text
Lbacktrace:
    IS_JSON
    jz 1f
    OUT(LjTrace)
1:  xorl %r12d,%r12d
2:  movl DB_DEPTH(%rbx),%eax
    subl %r12d,%eax
    jz 5f
    shll $4,%eax
    movq DB_STACK-8(%rbx,%rax),%r13
    movq DS_NAME(%r13),%r14
    leaq LmainName(%rip),%rax
    testq %r14,%r14
    cmovzq %rax,%r14
    IS_JSON
    jz 3f
    testl %r12d,%r12d
    jz 4f
    OUT(Lcomma)
4:  movq %r14,%rsi
    movl DS_LINE(%r13),%edx
    OUT(LjFrame)
    jmp 6f
3:  movl %r12d,%esi
    movq %r14,%rdx
    movl DS_LINE(%r13),%ecx
    OUT(LhFrame)
6:  incl %r12d
    jmp 2b
5:  IS_JSON
    jz Lcommand
    OUT(LcloseArray)
    jmp Lcommand

LshowList:
    movl $3,%edi
    callq Llist
    jmp Lcommand
// edi = lines of context. Print source as data and stop at its exact end.
Llist:
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq DB_SITE(%rbx),%rax
    movl DS_LINE(%rax),%r15d
    movl %edi,%r14d
    movl $1,%r13d
    leaq DB_SOURCE(%rbx),%r12
1:  cmpb $0,(%r12)
    je 5f
    movq %r12,%r8
2:  cmpb $0,(%r12)
    je 3f
    cmpb $10,(%r12)
    je 3f
    incq %r12
    jmp 2b
3:  leal (%r13,%r14),%eax
    cmpl %r15d,%eax
    jb 4f
    leaq Lspace(%rip),%rsi
    leaq Larrow(%rip),%rax
    cmpl %r15d,%r13d
    cmoveq %rax,%rsi
    movl %r13d,%edx
    movq %r12,%rcx
    subq %r8,%rcx
    OUT(LhLine)
4:  cmpb $0,(%r12)
    je 5f
    incq %r12
    incl %r13d
    leal (%r15,%r14),%eax
    cmpl %eax,%r13d
    jbe 1b
5:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    retq

LshowLocals:
    IS_JSON
    jz 1f
    OUT(LjLocals)
1:  callq Llocals
    jmp Lcommand
Llocals:
    pushq %r12
    pushq %r13
    pushq %r14
    movq DB_SITE(%rbx),%r12
    movl DS_COUNT(%r12),%r13d
    addq $DS_LOCALS,%r12
    xorl %r14d,%r14d
1:  cmpl %r13d,%r14d
    jae 4f
    IS_JSON
    jz 2f
    testl %r14d,%r14d
    jz 3f
    OUT(Lcomma)
3:  leaq LjLocal(%rip),%rdi
    jmp 5f
2:  leaq LhLocal(%rip),%rdi
5:  callq Llocal
    incl %r14d
    addq $DBL_SIZE,%r12
    jmp 1b
4:  IS_JSON
    jz 6f
    OUT(LcloseArray)
    jmp 7f
6:  testl %r14d,%r14d
    jnz 7f
    OUT(Lempty)
7:  popq %r14
    popq %r13
    popq %r12
    retq
// Only compiler-issued slot indices are used. No address is parsed from
// the command stream and no pointer variable can be assigned.
Lslot:
    movzwl DBL_SLOT(%r12),%eax
    incq %rax
    shlq $3,%rax
    negq %rax
    addq DB_FP(%rbx),%rax
    retq
Ltype:
    andl $~TY_CONST,%edx
    leaq LstructName(%rip),%rax
    cmpl $TY_RANGE,%edx
    ja 1f
    leaq Lnames(%rip),%rax
    movq (%rax,%rdx,8),%rax
1:  retq
Llocal:
    movl DBL_TYPE(%r12),%edx
    callq Ltype
    movq %rax,%rdx
    movq DBL_NAME(%r12),%rsi
    callq Loutput
    callq Lslot
    movq (%rax),%rsi
    movl DBL_TYPE(%r12),%edx
    callq Lrender
    leaq Lnewline(%rip),%rdi
    leaq LendLocal(%rip),%rax
    IS_JSON
    cmovnzq %rax,%rdi
    jmp Loutput

LprintLocal:
    xorl %r13d,%r13d
    jmp LfindLocal
LsetLocal:
    movl $1,%r13d
LfindLocal:
    movq DB_SITE(%rbx),%r12
    movl DS_COUNT(%r12),%r14d
    addq $DS_LOCALS,%r12
    movl %r14d,%eax
    shll $4,%eax
    addq %rax,%r12
1:  testl %r14d,%r14d
    jz 9f
    decl %r14d
    subq $DBL_SIZE,%r12
    movq DBL_NAME(%r12),%rdi
    movq DB_ARG(%rbx),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz 1b
    testl %r13d,%r13d
    jnz LwriteLocal
    leaq LjRead(%rip),%rdi
    leaq LhRead(%rip),%rax
    jmp LlocalResponse
9:  leaq LnotFound(%rip),%rsi
    jmp Lerror
LwriteLocal:
    movq DB_VALUE(%rbx),%r13
    testq %r13,%r13
    jz LbadValueError
    cmpb $0,(%r13)
    je LbadValueError
    movl DBL_TYPE(%r12),%eax
    cmpl $TY_FLOAT,%eax
    ja LbadValueError
    je LparseNumber
    movq %r13,%rdi
    leaq Ltrue(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    movl $1,%eax
    jz LstoreValue
    movq %r13,%rdi
    leaq Lfalse(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz LstoreValue
LparseNumber:
    callq ___error
    movq %rax,%r14
    movl $0,(%rax)
    movq %r13,%rdi
    leaq DB_LINE(%rbx),%rsi
    cmpl $TY_FLOAT,DBL_TYPE(%r12)
    jne 1f
    callq _strtod
    movq %xmm0,%rax
    movq %rax,%rdx
    shrq $52,%rdx
    andl $2047,%edx
    cmpl $2047,%edx
    je LbadValueError
    jmp 2f
1:  movl $10,%edx
    callq _strtoll
2:  cmpl $0,(%r14)
    jne LbadValueError
    movq DB_LINE(%rbx),%rdx
    cmpq %rdx,%r13
    je LbadValueError
    cmpb $0,(%rdx)
    jne LbadValueError
LstoreValue:
    movq %rax,%r13
    callq Lslot
    movq %r13,(%rax)
    leaq LjWrite(%rip),%rdi
    leaq LhWrite(%rip),%rax
LlocalResponse:
    IS_JSON
    cmovzq %rax,%rdi
    callq Llocal
    IS_JSON
    jz Lcommand
    OUT(Lnewline)
    jmp Lcommand
LbadValueError:
    leaq LbadValue(%rip),%rsi
    jmp Lerror

// edx = type, rsi = register representation. Non-finite floats and
// opaque handles never expose an address or invalidate an NDJSON event.
Lrender:
    andl $~TY_CONST,%edx
    leaq LintValue(%rip),%rdi
    testl %edx,%edx
    jz Loutput
    cmpl $TY_FLOAT,%edx
    je 2f
    cmpl $TY_STR,%edx
    je LrenderString
    IS_JSON
    jnz 3f
    cmpl $TY_F32_BUF,%edx
    je 1f
    subl $TY_I64_BUF,%edx
    cmpl $(TY_U8_BUF-TY_I64_BUF),%edx
    ja 3f
1:  callq LliveAddress
    jc 3f
    movq (%rsi),%rsi
    leaq LbufLen(%rip),%rdi
    jmp Loutput
2:  movq %rsi,%rax
    shrq $52,%rax
    andl $2047,%eax
    cmpl $2047,%eax
    je 3f
    movq %rsi,%xmm0
    leaq LfloatValue(%rip),%rdi
    movl $1,%eax
    jmp LoutputFloat
3:  leaq Lnull(%rip),%rdi
    jmp Loutput

// Live frames may still hold literals from an earlier generation.
// All published images remain mapped until execution finishes.
LliveAddress:
    testq $7,%rsi
    jnz 9f
    movq DB_ARENA_END(%rbx),%rax
    cmpq $ARENA_SIZE,%rax
    jbe 1f
    subq $ARENA_SIZE,%rax
    leaq ARENA_DATA(%rax),%rcx
    cmpq %rcx,%rsi
    jb 1f
    movq (%rax),%rdx
    cmpq DB_ARENA_END(%rbx),%rdx
    ja 9f
    cmpq %rdx,%rsi
    jb 2f
1:  movq DB_ACTIVE(%rbx),%r8
    leaq DB_GENS(%rbx),%r9
3:  movq DG_PROGRAM(%r8),%rax
    leaq HEADER_SIZE(%rax),%rcx
    cmpq %rcx,%rsi
    jb 4f
    movq CODE(%rax),%rdx
    cmpq %rdx,%rsi
    jb 2f
4:  subq $DG_SIZE,%r8
    cmpq %r9,%r8
    jae 3b
    jmp 9f
2:  subq %rsi,%rdx
    cmpq $8,%rdx
    jb 9f
    subq $8,%rdx
    shrq $3,%rdx
    clc
    retq
9:  stc
    retq
LrenderString:
    callq LliveAddress
    jc 8f
    cmpq (%rsi),%rdx
    jb 8f
    jmp LtrustedString
8:  leaq Lnull(%rip),%rdi
    jmp Loutput
LtrustedString:
    ENTER
    movq %rsi,%rdi
    callq _rx_json_quote
    LEAVE
