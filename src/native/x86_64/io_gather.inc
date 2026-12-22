#include "packed_kernels.inc"

// Gather accepts a mutable index buffer as the destination. Each index
// is consumed before its corresponding slot is replaced. An output that
// starts further inside the indices would overwrite the next ones.
LbufGather:
    DISJOINT(%rdi,%rsi,LbyteError)
    cmpq (%rdi),%rcx
    ja LbyteError
    cmpq (%rdx),%rcx
    ja LbyteError
    movq (%rsi),%r8
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rdx),%rdx
    xorl %eax,%eax
    testq %rcx,%rcx
    jz 2f
    movq %rdi,%r9
    subq %rdx,%r9
    decq %r9
    leaq -1(,%rcx,8),%r10
    cmpq %r10,%r9
    jb LbyteError
1:  cmpq %rcx,%rax
    jae 2f
    movq (%rdx,%rax,8),%r9
    cmpq %r8,%r9
    jae LbyteError
    movq (%rsi,%r9,8),%r9
    movq %r9,(%rdi,%rax,8)
    incq %rax
    jmp 1b
2:  retq

LfilterGt:
    movq (%rdi),%r8
    cmpq (%rdx),%r8
    ja LbyteError
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rdx),%rdx
    movq %rsi,%xmm0
    xorl %eax,%eax
    xorl %ecx,%ecx
1:  cmpq %r8,%rcx
    jae 3f
    movsd (%rdi,%rcx,8),%xmm1
    ucomisd %xmm0,%xmm1
    jbe 2f
    movq %rcx,(%rdx,%rax,8)
    incq %rax
2:  incq %rcx
    jmp 1b
3:  retq
