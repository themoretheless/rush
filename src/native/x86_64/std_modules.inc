// One immutable source per built-in module. Dependency masks mirror
// compiler/modules.inc. LINQ needs both collections and result.
.const
LstdResult:
    .incbin "std/result.r"
LstdJson:
    .incbin "std/json.r"
LstdJsonEnd:
    .zero 16
LstdCollections:
    .incbin "std/collections.r"
#include "collections.inc"
LstdLinq:
    .incbin "std/linq.r"
LstdLinqEnd:
    .zero 16
LstdMath:
    .incbin "std/math.r"
    .incbin "std/tensor.r"
LstdPipe:
    .incbin "std/pipe.r"
LstdEnd:
    .zero 16
.p2align 3
// 32-byte records. No external paths, mutable pointers, or capability bits.
#define MODULE(name,begin,end,flag,mask) 9: .long begin-Lmodules,end-begin,flag,mask ; .byte 8f-7f ; 7: .ascii name ; 8: .space 32-(.-9b)
Lmodules:
    MODULE("result",LstdResult,LstdJson,STD_RESULT,STD_RESULT)
    MODULE("json",LstdJson,LstdJsonEnd,STD_JSON,STD_JSON)
    MODULE("collections",LstdCollections,LstdLinq,STD_COLLECTIONS,STD_COLLECTIONS)
    MODULE("linq",LstdLinq,LstdLinqEnd,STD_LINQ,STD_LINQ|STD_COLLECTIONS|STD_RESULT)
    MODULE("math",LstdMath,LstdEnd,STD_MATH,STD_MATH)
    .long 0
#undef MODULE
.text
// r12d: 0 prefix, 1 after testable, 2 after use, 3 after module, 4 body,
// 5 embedded body of an explicitly testable module.
// Imports must occupy their own statement. Comments preserve line breaks.
Lprefix:
    cmpb $59,(%rbx)
    jne 1f
    testl %r12d,%r12d
    jz 2f
    cmpl $3,%r12d
    jne LlexError
    xorl %r12d,%r12d
2:  incq %rbx
    jmp Lscan
1:  cmpl $3,%r12d
    je LlexError
    cmpl $2,%r12d
    je LmoduleName
    cmpl $1,%r12d
    je Luse
    movabsq $0x656c626174736574,%rax   // testable
    cmpq %rax,(%rbx)
    jne Luse
    leaq 8(%rbx),%rdi
    callq LidentifierEnd
    jbe Lbody
    testl $8192,FEATURES(%r13)
    jz LlexError
    movq %rbx,%rax
    subq SOURCE(%r13),%rax
    movl %eax,4(%rsp)
    movl $1,%r12d
    addq $8,%rbx
    jmp Lscan
Luse:
    cmpw $0x7375,(%rbx)
    jne Lbody
    cmpb $101,2(%rbx)
    jne Lbody
    leaq 3(%rbx),%rdi
    callq LidentifierEnd
    jbe Lbody
    movl %r12d,(%rsp)
    movl $2,%r12d
    addq $3,%rbx
    jmp Lscan
Lbody:
    cmpl $1,%r12d
    jne 1f
    // "testable Type" is a user declaration, not a module import.
    movl 4(%rsp),%ebx
    addq SOURCE(%r13),%rbx
    xorl %r12d,%r12d
1:
    testl %r12d,%r12d
    jnz LlexError
    movl $4,%r12d
    jmp Lscan
LmoduleName:
    testl $RX_NO_MODULES,FEATURES(%r13)
    jnz LlexError
    leaq Lmodules(%rip),%r8
1:  cmpl $0,(%r8)
    je LlexError
    movzbl 16(%r8),%ecx
    leaq 17(%r8),%rsi
    movq %rbx,%rdi
    repe cmpsb
    jne 2f
    callq LidentifierEnd
    jbe 2f
    movl 12(%r8),%eax
    orl %eax,STD_MASK(%r13)
    cmpl $0,(%rsp)
    je 3f
    movq STD_WORK(%r13),%rcx
    movl 8(%r8),%eax
    orl %eax,STD_OPEN(%rcx)
3:
    movq %rdi,%rbx
    movl $3,%r12d
    jmp Lscan
2:  addq $32,%r8
    jmp 1b
LidentifierEnd:
    movzbl (%rdi),%eax
    leal -48(%rax),%ecx
    cmpl $9,%ecx
    ja Lletter
    retq

Lend:
    cmpq $0,STD_TOKENS(%r13)
    jne LstdDeclarations
    cmpl $1,%r12d
    je LlexError
    cmpl $2,%r12d
    je LlexError
    cmpl $0,STD_MASK(%r13)
    je LlexDone
    movq STD_WORK(%r13),%rax
    leaq STD_TAPE(%rax),%rcx
    movq %rcx,STD_TOKENS(%r13)
    leaq STD_RAW(%rax),%r14
    movq %r14,8(%rsp)
    leaq (STD_MAX_TOKENS*STEP)(%r14),%r15
    leaq STD_TEXT(%rax),%rbx
    movq %rbx,%rdi
    leaq STD_MAX_TEXT(%rbx),%rdx
    leaq Lmodules(%rip),%r12
1:  cmpl $0,(%r12)
    je 3f
    movl 8(%r12),%eax
    testl %eax,STD_MASK(%r13)
    jz 2f
    leaq Lmodules(%rip),%rsi
    movslq (%r12),%rax
    addq %rax,%rsi
    movl 4(%r12),%ecx
    leaq 2(%rdi,%rcx),%rax
    cmpq %rdx,%rax
    jae LlexError
    movq STD_WORK(%r13),%rax
    movl STD_OPEN(%rax),%eax
    testl %eax,8(%r12)
    setnz %al
    incb %al
    stosb
    movb $10,%al
    stosb
    // Expand only modules with generators, directly into the final tape.
    // Math and tensor precede pipe but contain no generators themselves.
    testl $(STD_JSON|STD_LINQ),8(%r12)
    jnz 4f
    testl $STD_MATH,8(%r12)
    jz 5f
    movl $(LstdPipe-LstdMath),%ecx
    rep movsb
4:  pushq %rbx
    movq %rsi,%rbx
    callq LctExpand
    popq %rbx
    cmpq %rdx,%rdi
    jae LlexError
    jmp 6f
5:
    rep movsb
6:  movb $10,(%rdi)
    incq %rdi
2:  addq $32,%r12
    jmp 1b
3:  movl $4,%r12d
    jmp Lscan
