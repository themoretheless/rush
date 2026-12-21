// Native Darwin x86_64. Time a precompiled program separately from compile.
// Optional allocation counters instrument only direct calls from Rush.
#ifndef COUNT
#define COUNT 4096
#define REPEATS 256
#endif
#define COMPILES 200
.zerofill __DATA,__bss,Lvalues,COUNT*8,3
.zerofill __DATA,__bss,Lheap,8,3
.zerofill __DATA,__bss,Lmaps,8,3
.const
Lformat: .asciz "compile_ns=%llu batch_ns=%llu compile_heap=%llu compile_maps=%llu batch_heap=%llu batch_maps=%llu\n"
.text
#ifdef RX_COUNT
.globl _rx_malloc_probe
_rx_malloc_probe:
    incq Lheap(%rip)
    jmp _malloc
.globl _rx_calloc_probe
_rx_calloc_probe:
    incq Lheap(%rip)
    jmp _calloc
.globl _rx_mmap_probe
_rx_mmap_probe:
    incq Lmaps(%rip)
    jmp _mmap
#endif
#ifdef RX_DEBUG_PROBE
#include "debug_alloc_x64.inc"
#else
Lnow:
    movl $8,%edi
    jmp _clock_gettime_nsec_np
LcompileOne:
    movq %rbx,%rdi
    movq %r12,%rsi
    xorl %edx,%edx
    jmp _rush_asm_compile
Lbatch:
    movq %r13,%rdi
    leaq Lvalues(%rip),%rsi
    movl $COUNT,%edx
    jmp _rush_asm_exec_i64_many
.globl _main
_main:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $32,%rsp
    cmpl $2,%edi
    jne Lfailed
    movq 8(%rsi),%rbx
    movq %rbx,%rdi
    callq _strlen
    movq %rax,%r12
    callq LcompileOne
    testq %rax,%rax
    jz Lfailed
    movq %rax,%r13
    callq Lbatch
    testl %eax,%eax
    jnz Lfailed
    movl $11,%r15d
Lsample:
    movq $0,Lheap(%rip)
    movq $0,Lmaps(%rip)
    callq Lnow
    movq %rax,(%rsp)
    movl $COMPILES,%r14d
1:  callq LcompileOne
    testq %rax,%rax
    jz Lfailed
    movq %rax,%rdi
    callq _rush_asm_free
    decl %r14d
    jnz 1b
    callq Lnow
    subq (%rsp),%rax
    movq %rax,8(%rsp)
    movq Lheap(%rip),%rcx
    movq %rcx,16(%rsp)
    movq Lmaps(%rip),%rcx
    movq %rcx,24(%rsp)
    movq $0,Lheap(%rip)
    movq $0,Lmaps(%rip)
    callq Lnow
    movq %rax,(%rsp)
    movl $REPEATS,%r14d
2:  callq Lbatch
    testl %eax,%eax
    jnz Lfailed
    decl %r14d
    jnz 2b
    callq Lnow
    subq (%rsp),%rax
    movq %rax,%rdx
    leaq Lvalues(%rip),%rdi
    movl $COUNT,%ecx
    movl $42,%eax
    repe scasq
    jne Lfailed
    movq 8(%rsp),%rsi
    movq 16(%rsp),%rcx
    movq 24(%rsp),%r8
    movq Lheap(%rip),%r9
    movq Lmaps(%rip),%rax
    movq %rax,(%rsp)
    leaq Lformat(%rip),%rdi
    xorl %eax,%eax
    callq _printf
    decl %r15d
    jnz Lsample
    movq %r13,%rdi
    callq _rush_asm_free
    xorl %eax,%eax
    jmp Ldone
Lfailed:
    movl $1,%eax
Ldone:
    addq $32,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
#endif
