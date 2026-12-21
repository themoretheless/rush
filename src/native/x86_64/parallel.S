#include "layout.inc"
// Synchronous, disjoint intervals. Only par_for and par_chunks_mut need
// a shared arena. The caller keeps the capture frame alive until return.
#define START 0
#define QUOTIENT 8
#define REMAINDER 16
#define ENTRY 24
#define FRAME 32
#define KIND 40
#define SHARED 48
#define ROWS 64
#define SPACE (ROWS+16*RUSH_MAX_WORKERS)
.text
// rdi=start, rsi=end (exclusive), rdx=kernel, rcx=frame, r8d=result type.
.private_extern _rx_parallel
_rx_parallel:
    xorl %eax,%eax
    cmpq %rdi,%rsi
    jle Lempty
    pushq %rbx
    subq $SPACE,%rsp
    movq %rdi,START(%rsp)
    movq %rdx,ENTRY(%rsp)
    movq %rcx,FRAME(%rsp)
    movl %r8d,KIND(%rsp)
    xorl %ecx,%ecx
    cmpl $PAR_EACH,%r8d
    jne 2f
    leaq -ARENA_SIZE(%r9),%rcx
2:  movq %rcx,SHARED(%rsp)
    movq %rsi,%rax
    subq %rdi,%rax
    movl $1,%ebx
    movl $4096,%ecx
    cmpl $PAR_EACH,%r8d
    jne 2f
    movl $256,%ecx
2:  cmpq %rcx,%rax
    jb 1f
    movl _rx_workers(%rip),%ebx
1:  xorl %edx,%edx
    divq %rbx
    movq %rax,QUOTIENT(%rsp)
    movq %rdx,REMAINDER(%rsp)
    xorl %esi,%esi
    cmpq $1,%rbx
    je Lsingle
    movq SHARED(%rsp),%rcx
    testq %rcx,%rcx
    jz 1f
    lock incl ARENA_WORKERS(%rcx)
1:  movq %rbx,%rdi
    movq %rsp,%rdx
    leaq Lshard(%rip),%rcx
    callq _dispatch_apply_f
    movq SHARED(%rsp),%rcx
    testq %rcx,%rcx
    jz Lfold
    lock decl ARENA_WORKERS(%rcx)
    jmp Lfold
Lsingle:
    movq %rsp,%rdi
    callq Lshard
Lfold:
    xorl %eax,%eax
    xorl %edx,%edx
    leaq ROWS(%rsp),%rdi
    // Fold in shard order, independent of scheduling and completion order.
1:  orq 8(%rdi),%rdx
    cmpl $TY_FLOAT,KIND(%rsp)
    je 2f
    addq (%rdi),%rax
    jmp 3f
2:  movq %rax,%xmm0
    addsd (%rdi),%xmm0
    movq %xmm0,%rax
3:  addq $16,%rdi
    decq %rbx
    jnz 1b
    addq $SPACE,%rsp
    popq %rbx
    retq
Lempty:
    xorl %edx,%edx
    retq

// Callback (context,index). The first remainder shards get one extra item.
// Using quotient and remainder avoids overflowing length * index.
Lshard:
    pushq %rbx
    subq $32,%rsp
    movq %rsi,%rbx
    shlq $4,%rbx
    leaq ROWS(%rdi,%rbx),%rbx
    movq QUOTIENT(%rdi),%rax
    movq %rax,%rdx
    imulq %rsi,%rax
    addq START(%rdi),%rax
    cmpq REMAINDER(%rdi),%rsi
    cmovaq REMAINDER(%rdi),%rsi
    adcq $0,%rdx
    addq %rsi,%rax
    addq %rax,%rdx
    movq %rax,(%rsp)
    movq %rdx,8(%rsp)
    movq FRAME(%rdi),%rcx
    movq SHARED(%rdi),%rsi
    movq %rsi,16(%rsp)
    movq ENTRY(%rdi),%rdi
    movq %rsp,%rdx
    callq _rx_enter
    movq %rax,(%rbx)
    movq %rdx,8(%rbx)
    testq %rdx,%rdx
    jz 1f
    movq 16(%rsp),%rcx
    testq %rcx,%rcx
    jz 1f
    movq %rcx,%rdi
    callq _rx_cancel
1:  addq $32,%rsp
    popq %rbx
    retq
