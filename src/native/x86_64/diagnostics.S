#include "layout.inc"
#include "diagnostics.inc"
.const
Lassert: .asciz "assertion failed at line %u: "
Ldebug:  .asciz "[line %u] "
Lleft:   .ascii "\n  left:  "
Lright:  .ascii "\n  right: "
Lequal:  .ascii " = "
Lquote:  .ascii "\""
Lend:    .ascii "\n"
Lint:    .asciz "%lld"
Lfloat:  .asciz "%.6f"
Lbuf:    .asciz "<buf len=%llu>"
Lcaret:  .ascii "^"
Ldots:   .ascii "..="
Lstep:   .asciz ".step(%lld)"
Lrev:    .ascii ".rev()"

.text
// edi = mode | types, esi = line, rdx = bytes, rcx = count (-1 for a
// widened custom message), r8 = stack of validated values, last on top.
// Never exit the embedding host on assertion failure.
.private_extern _rx_diagnostic
_rx_diagnostic:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $352,%rsp
    movq %rsp,%r15
    movl %edi,%ebx
    movq %rdx,%r12
    movq %rcx,%r13
    movq %r8,%r14
    movl %esi,%ecx
    leaq Ldebug(%rip),%rdx
    testl $DIAG_DEBUG,%ebx
    jnz 1f
    leaq Lassert(%rip),%rdx
1:  callq Lformat
    testq %r13,%r13
    js 2f
    movq %r12,%rsi
    movq %r13,%rdx
    callq Lwrite
    jmp 3f
2:  callq Lstring
3:  testl $DIAG_DEBUG,%ebx
    jz 4f
    leaq Lequal(%rip),%rsi
    movl $3,%edx
    callq Lwrite
    jmp 5f
4:  testl $DIAG_EQUAL,%ebx
    jz 6f
    leaq Lleft(%rip),%rsi
    movl $10,%edx
    callq Lwrite
    movq 8(%r14),%rcx
    callq Lvalue
    leaq Lright(%rip),%rsi
    movl $10,%edx
    callq Lwrite
    shrl $8,%ebx
5:  movq (%r14),%rcx
    callq Lvalue
6:  leaq Lend(%rip),%rsi
    movl $1,%edx
    callq Lwrite
    addq $352,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

Lvalue:
    leaq Lint(%rip),%rdx
    testb %bl,%bl
    je Lformat
    cmpb $TY_FLOAT,%bl
    je Ldouble
    cmpb $TY_RANGE,%bl
    je Lrange
    cmpb $TY_STR,%bl
    je 1f
    movq (%rcx),%rcx
    leaq Lbuf(%rip),%rdx
    jmp Lformat
1:  movq %rcx,%r12
    pushq %rbp
    callq Lquoted
    callq Lstring
    popq %rbp
Lquoted:
    leaq Lquote(%rip),%rsi
    movl $1,%edx
    jmp Lwrite
// Pack widened bytes in bounded chunks, including embedded zero bytes.
Lstring:
    pushq %rbp
    movq (%r12),%r13
    addq $8,%r12
1:  testq %r13,%r13
    jz 3f
    xorl %edx,%edx
2:  movb (%r12),%al
    movb %al,(%r15,%rdx)
    addq $8,%r12
    incq %rdx
    decq %r13
    jz 4f
    cmpq $352,%rdx
    jb 2b
4:  movq %r15,%rsi
    callq Lwrite
    jmp 1b
3:  popq %rbp
    retq

Ldouble:
    movq %rcx,%xmm0
    xorpd %xmm1,%xmm1
    ucomisd %xmm1,%xmm0
    jp 1f
    jne 1f
    movapd %xmm1,%xmm0
1:  leaq Lfloat(%rip),%rdx
    movl $1,%eax
    jmp Lsnprintf
Lformat:
    xorl %eax,%eax
Lsnprintf:
    pushq %rax
    movq %r15,%rdi
    movl $352,%esi
    callq _snprintf
    popq %rcx
    cmpl $352,%eax
    jae 3f
    testl %ecx,%ecx
    jz 2f
1:  testl %eax,%eax
    jz 3f
    cmpb $48,-1(%r15,%rax)
    jne 4f
    decl %eax
    jmp 1b
4:  cmpb $46,-1(%r15,%rax)
    jne 2f
    decl %eax
2:  movl %eax,%edx
    movq %r15,%rsi
Lwrite:
    testq %rdx,%rdx
    jz 3f
    pushq %rbp
    subq $16,%rsp
1:  movq %rsi,(%rsp)
    movq %rdx,8(%rsp)
    movl $2,%edi
    callq _write
    testq %rax,%rax
    jle 2f
    movq (%rsp),%rsi
    movq 8(%rsp),%rdx
    addq %rax,%rsi
    subq %rax,%rdx
    jnz 1b
2:  addq $16,%rsp
    popq %rbp
3:  retq

Lrange:
    pushq %rbp
    movq %rcx,%r12
    movl RX_FLAGS(%r12),%r13d
    testl $RNG_OPEN_START,%r13d
    jnz 1f
    testl $RNG_FROM_END_START,%r13d
    jz 2f
    callq Lprefix
2:  movq RX_START(%r12),%rcx
    leaq Lint(%rip),%rdx
    callq Lformat
1:  movl %r13d,%edx
    andl $RNG_INCL_BIT,%edx
    addl $2,%edx
    leaq Ldots(%rip),%rsi
    callq Lwrite
    testl $RNG_OPEN_END,%r13d
    jnz 3f
    testl $RNG_FROM_END_END,%r13d
    jz 4f
    callq Lprefix
4:  movq RX_END(%r12),%rcx
    leaq Lint(%rip),%rdx
    callq Lformat
3:  movq RX_STEP(%r12),%rcx
    cmpq $1,%rcx
    je 5f
    leaq Lstep(%rip),%rdx
    callq Lformat
5:  testl $RNG_REV_BIT,%r13d
    jz 6f
    leaq Lrev(%rip),%rsi
    movl $6,%edx
    callq Lwrite
6:  popq %rbp
    retq
Lprefix:
    leaq Lcaret(%rip),%rsi
    movl $1,%edx
    jmp Lwrite
