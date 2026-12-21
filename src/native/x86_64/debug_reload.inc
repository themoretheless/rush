// Reload builds a complete unpublished replacement, verifies its callable
// ABI and commits with one aligned pointer store. Old activations keep their
// code, literal pool and metadata until the outermost execution has ended.
.section __TEXT,__cstring,cstring_literals
LnoPath: .asciz "no source file to reload"
LbadReload: .asciz "reload compilation failed"
LbadPatch: .asciz "incompatible function replacement"
LhPatch: .asciz "[rush-dbg] patched function %s\n"
LjPatch: .asciz "{\"event\":\"patched\",\"fn\":\"%s\",\"gen\":%u}\n"
LhReload: .asciz "[rush-dbg] reloaded %u function specialization(s) (gen %u)\n"
LjReload: .asciz "{\"event\":\"reloaded\",\"functions\":%u,\"gen\":%u}\n"
.text
LreloadFile:
    movq DB_PATH(%rbx),%rdi
    testq %rdi,%rdi
    jz LreloadNoFile
    // O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
    movl $0x1000104,%esi
    xorl %eax,%eax
    callq _open
    testl %eax,%eax
    js LreloadBad
    movl %eax,%r13d
    xorl %r12d,%r12d
1:  movl %r13d,%edi
    leaq DB_TEMP(%rbx,%r12),%rsi
    movl $(MAX_SOURCE+1),%edx
    subq %r12,%rdx
    callq _read
    testq %rax,%rax
    jz 3f
    js 2f
    addq %rax,%r12
    cmpq $MAX_SOURCE,%r12
    jbe 1b
    jmp 3f
2:  callq ___error
    cmpl $4,(%rax)
    je 1b
    movq $-1,%r12
3:  movl %r13d,%edi
    callq _close
    xorl %r15d,%r15d
    cmpq $MAX_SOURCE,%r12
    ja LreloadBad
    testq %r12,%r12
    jz LreloadBad
    jmp Lreplace
LreloadNoFile:
    leaq LnoPath(%rip),%rsi
    jmp Lerror
LreloadBad:
    leaq LbadReload(%rip),%rsi
    jmp Lerror
LpatchBad:
    leaq LbadPatch(%rip),%rsi
    jmp Lerror

// Splice exactly one named declaration using source spans from indexing.
// All text outside the declaration, including the live main, is unchanged.
LpatchFunction:
    addq $3,%r12
    callq LskipSpace
    movq DB_ACTIVE(%rbx),%r14
    movl DG_COUNT(%r14),%r13d
    addq $DG_RECORDS,%r14
1:  testl %r13d,%r13d
    jz LpatchBad
    movq DF_NAME(%r14),%r15
    testq %r15,%r15
    jz 3f
    cmpl $0,DF_END(%r14)
    je 3f
    movq %r15,%rdi
    callq _strlen
    movq %rax,DB_LINE(%rbx)
    movq %rax,%rdx
    movq %r15,%rdi
    movq %r12,%rsi
    callq _strncmp
    testl %eax,%eax
    jnz 3f
    movq DB_LINE(%rbx),%rcx
    movzbl (%r12,%rcx),%eax
    cmpb $40,%al
    je 4f
    cmpb $32,%al
    je 4f
3:  addq $DF_SIZE,%r14
    decl %r13d
    jmp 1b
4:  movl DF_END(%r14),%eax
    cmpq DB_LENGTH(%rbx),%rax
    ja LpatchBad
    cmpl DF_START(%r14),%eax
    jbe LpatchBad
    movq DB_ARG(%rbx),%rdi
    callq _strlen
    movq %rax,%r13
    movl DF_START(%r14),%r12d
    addq %rax,%r12
    movl DF_END(%r14),%ecx
    movq DB_LENGTH(%rbx),%rdx
    subq %rcx,%rdx
    addq %rdx,%r12
    cmpq $MAX_SOURCE,%r12
    ja LpatchBad
    leaq DB_SOURCE(%rbx),%rsi
    leaq DB_TEMP(%rbx),%rdi
    movl DF_START(%r14),%ecx
    rep movsb
    movq DB_ARG(%rbx),%rsi
    movq %r13,%rcx
    rep movsb
    movl DF_END(%r14),%eax
    leaq DB_SOURCE(%rbx,%rax),%rsi
    movq DB_LENGTH(%rbx),%rcx
    subq %rax,%rcx
    rep movsb

// r12 = size of candidate source, r15 = optional original function name.
Lreplace:
    cmpl $(DB_VERSIONS-1),DB_GENERATION(%rbx)
    jae LreloadBad
    movq DB_ACTIVE(%rbx),%r13
    leaq DG_SIZE(%r13),%r14
    leaq DB_TEMP(%rbx),%rdi
    movq %r12,%rsi
    movq %r14,%rcx
    callq LcompileGeneration
    testq %rax,%rax
    jz LreloadBad
    movq DG_PROGRAM(%r13),%rdx
    movl FEATURES(%rdx),%ecx
    // A running main cannot change its arena or concurrency contract.
    cmpl FEATURES(%rax),%ecx
    jne Ldiscard
    testl $(RX_TASKS|RX_MAY_FORK|RX_GROUP|RX_REGION|RX_TRAITS),%ecx
    jnz Ldiscard
    movl DG_COUNT(%r13),%ecx
    cmpl DG_COUNT(%r14),%ecx
    jne Ldiscard
    movl $0,DB_LINE(%rbx)
LcheckRecord:
    movl DB_LINE(%rbx),%eax
    cmpl DG_COUNT(%r13),%eax
    jae Lcommit
    cmpq $0,DG_TARGETS(%r13,%rax,8)
    je Ldiscard
    cmpq $0,DG_TARGETS(%r14,%rax,8)
    je Ldiscard
    imull $DF_SIZE,%eax,%eax
    leaq DG_RECORDS(%r13,%rax),%rdi
    leaq DG_RECORDS(%r14,%rax),%rsi
    // Only plain scalar call ABIs are interchangeable across independent
    // compiler contexts. Reject changed types, synthetic closures and methods.
    cmpl $0,DF_END(%rdi)
    je Ldiscard
    cmpl $0,DF_END(%rsi)
    je Ldiscard
    cmpl $TY_FLOAT,DF_RESULT(%rdi)
    ja Ldiscard
    xorl %ecx,%ecx
1:  cmpl DF_ARITY(%rdi),%ecx
    jae 2f
    cmpw $TY_FLOAT,DF_TYPES(%rdi,%rcx,2)
    ja Ldiscard
    incl %ecx
    jmp 1b
2:  movq DF_NAME(%rdi),%r8
    movq DF_NAME(%rsi),%r9
    addq $DF_RESULT,%rdi
    addq $DF_RESULT,%rsi
    movl $(DF_SIZE-DF_RESULT),%ecx
    repe cmpsb
    jne Ldiscard
    movq %r8,%rdi
    movq %r9,%rsi
    callq _strcmp
    testl %eax,%eax
    jnz Ldiscard
    incl DB_LINE(%rbx)
    jmp LcheckRecord
Ldiscard:
    movq DG_PROGRAM(%r14),%rdi
    callq _rush_asm_free
    movq $0,DG_PROGRAM(%r14)
    jmp LpatchBad

Lcommit:
    leaq DB_TEMP(%rbx),%rsi
    leaq DB_SOURCE(%rbx),%rdi
    movq %r12,%rcx
    rep movsb
    movb $0,(%rdi)
    movq %r12,DB_LENGTH(%rbx)
    movq %r14,DB_ACTIVE(%rbx)
    incl DB_GENERATION(%rbx)
    movl DB_GENERATION(%rbx),%edx
    testq %r15,%r15
    jz 1f
    movq %r15,%rsi
    leaq LhPatch(%rip),%rdi
    leaq LjPatch(%rip),%rax
    jmp 2f
1:  movl DG_COUNT(%r14),%esi
    leaq LhReload(%rip),%rdi
    leaq LjReload(%rip),%rax
2:  IS_JSON
    cmovnzq %rax,%rdi
    callq Loutput
    jmp Lcommand
#include "debug_eval.inc"
