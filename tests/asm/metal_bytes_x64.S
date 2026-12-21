// Exercise the shared byte adapters at both ends of guarded mappings.
// No Metal device required. High bits must truncate even for SIMD lanes.
#include "io_scratch.inc"
#define PAGE 16384
.text
.globl _main
_main:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    xorl %edi,%edi
    movl $(5*PAGE),%esi
    xorl %edx,%edx
    movl $0x1002,%ecx
    movl $-1,%r8d
    xorl %r9d,%r9d
    callq _mmap
    cmpq $-1,%rax
    je Lfailed
    movq %rax,%r12
    leaq PAGE(%rax),%rdi
    callq Lwritable
    leaq (3*PAGE)(%r12),%rdi
    callq Lwritable
    xorl %ebx,%ebx
Lsize:
    leaq PAGE(%r12),%r13
    leaq (3*PAGE)(%r12),%r14
    callq Lcheck
    leaq (2*PAGE)(%r12),%r13
    leaq (4*PAGE)(%r12),%r14
    movq %rbx,%rax
    shlq $3,%rax
    subq %rax,%r13
    subq %rbx,%r14
    callq Lcheck
    incq %rbx
    cmpq $513,%rbx
    jbe Lsize
    movq %r12,%rdi
    movl $(5*PAGE),%esi
    callq _munmap
    jmp Ldone
Lfailed:
    movl $1,%eax
Ldone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

Lwritable:
    pushq %rbp
    movl $PAGE,%esi
    movl $3,%edx
    callq _mprotect
    popq %rbp
    testl %eax,%eax
    jnz Lbad
    retq
Lcheck:
    pushq %rbp
    movq %rbx,%rcx
1:  jrcxz 2f
    movabsq $0xffffeeeeffff0000,%rax
    orq %rcx,%rax
    movq %rax,-8(%r13,%rcx,8)
    decq %rcx
    jmp 1b
2:  movq %r13,%rsi
    movq %r14,%rdi
    movq %rbx,%rcx
    callq Lnarrow
    movq %rbx,%rcx
3:  jrcxz 4f
    cmpb %cl,-1(%r14,%rcx)
    jne Lbad
    decq %rcx
    jmp 3b
4:  movq %r14,%rsi
    movq %r13,%rdi
    movq %rbx,%rcx
    callq Lwiden
    callq Lverify
    // In-place expansion is also used for short syscall reads.
    movq %r13,%rsi
    movq %r13,%rdi
    movq %rbx,%rcx
    callq Lnarrow
    movq %rbx,%rcx
    callq Lwiden
    popq %rbp
Lverify:
    movq %rbx,%rcx
1:  jrcxz 2f
    movzbl %cl,%eax
    cmpq %rax,-8(%r13,%rcx,8)
    jne Lbad
    decq %rcx
    jmp 1b
2:  retq
Lbad:
    andq $-16,%rsp
    movl $1,%edi
    callq _exit
