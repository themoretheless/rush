// Widened column kernels. Descriptors and packed-view backing spans are
// validated by LioArgument before entering any of these leaf routines.
LbufGather2:
    DISJOINT(%rdi,%rsi,LbyteError)
    DISJOINT(%rdi,%rdx,LbyteError)
    DISJOINT(%rdi,%rcx,LbyteError)
    cmpq (%rdi),%r8
    ja LbyteError
    cmpq (%rcx),%r8
    ja LbyteError
    movq (%rsi),%r9
    movq (%rdx),%r10
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rdx),%rdx
    movq BUF_DATA(%rcx),%rcx
    xorl %eax,%eax
1:  cmpq %r8,%rax
    jae 2f
    movq (%rcx,%rax,8),%r11
    cmpq %r10,%r11
    jae LbyteError
    movq (%rdx,%r11,8),%r11
    cmpq %r9,%r11
    jae LbyteError
    movq (%rsi,%r11,8),%r11
    movq %r11,(%rdi,%rax,8)
    incq %rax
    jmp 1b
2:  retq

// Keep source order even for repeated indices. Each count is compared
// unsigned so a negative count or index cannot access a preceding word.
LscatterAdd:
    cmpq (%rsi),%rcx
    ja LbyteError
    cmpq (%rdx),%rcx
    ja LbyteError
    movq (%rdi),%r8
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rdx),%rdx
    xorl %eax,%eax
1:  cmpq %rcx,%rax
    jae 2f
    movq (%rsi,%rax,8),%r9
    cmpq %r8,%r9
    jae LbyteError
    movsd (%rdi,%r9,8),%xmm0
    addsd (%rdx,%rax,8),%xmm0
    movsd %xmm0,(%rdi,%r9,8)
    incq %rax
    jmp 1b
2:  retq

// Gather two columns and a linked table column in one pass. The first
// output length determines the row count. The selection is immutable.
LgatherJoin3:
    DISJOINT(%rdi,16(%rsp),LbyteError)
    DISJOINT(%rsi,16(%rsp),LbyteError)
    DISJOINT(%rdx,16(%rsp),LbyteError)
    movq 8(%rsp),%r10
    movq 16(%rsp),%r11
    movq (%rdi),%rax
    cmpq (%rsi),%rax
    ja LbyteError
    cmpq (%rdx),%rax
    ja LbyteError
    cmpq (%r11),%rax
    ja LbyteError
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq (%rcx),%rbx
    cmpq (%r8),%rbx
    cmovaq (%r8),%rbx
    cmpq (%r10),%rbx
    cmovaq (%r10),%rbx
    movq (%r9),%r12
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rdx),%rdx
    movq BUF_DATA(%rcx),%rcx
    movq BUF_DATA(%r8),%r8
    movq BUF_DATA(%r9),%r9
    movq BUF_DATA(%r10),%r10
    movq BUF_DATA(%r11),%r11
    xorl %r13d,%r13d
1:  cmpq %rax,%r13
    jae 3f
    movq (%r11,%r13,8),%r14
    cmpq %rbx,%r14
    jae 2f
    movq (%rcx,%r14,8),%r15
    movq %r15,(%rdi,%r13,8)
    movq (%r8,%r14,8),%r15
    movq %r15,(%rsi,%r13,8)
    movq (%r10,%r14,8),%r14
    cmpq %r12,%r14
    jae 2f
    movq (%r9,%r14,8),%r15
    movq %r15,(%rdx,%r13,8)
    incq %r13
    jmp 1b
2:  movq $-1,%rax
3:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// Use exactly the checksum emitted for str_hash. Hash collisions always
// fall through to a byte comparison. Bound probing even on a full table.
LhtChecksum:
#include "checksum.inc"
LhtLookup:
    movq 8(%rsp),%r11
    cmpq (%rdi),%r11
    jae LbyteError
    cmpq (%rsi),%r11
    jae LbyteError
    leaq 1(%r11),%r10
    testq %r10,%r11
    jnz LbyteError
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq BUF_DATA(%rdi),%rbx
    movq BUF_DATA(%rsi),%r12
    movq %rdx,%r13
    movq %rcx,%r14
    movq %r8,%r15
    movq (%r9),%rcx
    leaq 8(%r9),%rdi
    movl $0x9e3779b9,%eax
    xorq %rcx,%rax
    movl $-1,%edx
    callq LhtChecksum
    movq %rax,%r8
    andq %r11,%r8
1:  movq (%rbx,%r8,8),%rdx
    testq %rdx,%rdx
    js 4f
    cmpq (%r12,%r8,8),%rax
    jne 3f
    cmpq (%r14),%rdx
    jae 3f
    cmpq (%r15),%rdx
    jae 3f
    movq (%r9),%rcx
    movq BUF_DATA(%r15),%rdi
    cmpq (%rdi,%rdx,8),%rcx
    jne 3f
    movq BUF_DATA(%r14),%rdi
    movq (%rdi,%rdx,8),%rdi
    movq (%r13),%rsi
    subq %rdi,%rsi
    jb 3f
    cmpq %rcx,%rsi
    jb 3f
    testq %rcx,%rcx
    jz 5f
    shlq $3,%rdi
    addq BUF_DATA(%r13),%rdi
    leaq 8(%r9),%rsi
    repe cmpsq
    je 5f
3:  incq %r8
    andq %r11,%r8
    decq %r10
    jnz 1b
4:  movq $-1,%rdx
5:  movq %rdx,%rax
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
