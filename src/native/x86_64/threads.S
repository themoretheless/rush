#include "layout.inc"
// Each parent owns a list of its tasks. Joining is idempotent; descriptors
// stay valid until the parent drains the list, including on JIT faults.
#include "scheduler_layout.inc"
.text
// rdi = generated entry, rsi = argument count, rdx = top of argument
// stack, rcx = end of the common arena. At most 16 arguments.
.private_extern _rx_spawn
_rx_spawn:
    pushq %rbx
    // Handles share their parent's lifetime. Claim descriptor space once
    // without a heap allocation. The host trampoline reserves 16 slots.
    cmpq $PARAM_LIMIT,%rsi
    ja 4f
    leaq -ARENA_SIZE(%rcx),%rbx
    cmpq ARENA_BOUND(%rbx),%rcx
    jne 4f
    cmpl $0,ARENA_CANCEL(%rbx)
    jne 4f
    lock incl ARENA_WORKERS(%rbx)
    cmpl $WORKER_LIMIT,ARENA_WORKERS(%rbx)
    ja 3f
    movq (%rbx),%rax
5:  leaq ARGS(%rax,%rsi,8),%r8
    cmpq %rcx,%r8
    ja 3f
    lock cmpxchgq %r8,(%rbx)
    jne 5b
    movq %rax,%rbx
    movq $0,JOINED(%rbx)
    movq %rdi,ENTRY(%rbx)
    movq %rsi,ARGC(%rbx)
    movq %rcx,END_ARENA(%rbx)
    movq %rsi,%rcx
    leaq ARGS(%rbx),%rdi
    movq %rdx,%rsi
    rep movsq
    movq %rbx,%rdi
    leaq Lworker(%rip),%rsi
    callq _rx_submit
    testq %rax,%rax
    jz 2f
1:  popq %rbx
    retq
2:  movq END_ARENA(%rbx),%rbx
    subq $ARENA_SIZE,%rbx
3:  lock decl ARENA_WORKERS(%rbx)
4:  xorl %eax,%eax
    jmp 1b

Lworker:
    pushq %rbp
    pushq %r12
    pushq %r13
    movq %rdi,%r12
    cmpb $0,CANCEL(%r12)
    jne Lskipped
    xorl %r13d,%r13d
    movq %rsi,%r10
    movq END_ARENA(%r12),%r9
    cmpl $0,ARENA_CANCEL-ARENA_SIZE(%r9)
    jne Lskipped
    movq ARGC(%r12),%rcx
    subq $128,%rsp
    leaq ARGS(%r12),%rsi
    movq %rsp,%rdi
    rep movsq
    leaq -8(%rsp),%r11
    callq *ENTRY(%r12)
    addq $128,%rsp
    movq %rax,VALUE(%r12)
    movq %rdx,ERROR(%r12)
    testq %rdx,%rdx
    jz 1f
    movq END_ARENA(%r12),%rdi
    subq $ARENA_SIZE,%rdi
    callq _rx_cancel
1:
    movq %r13,%rdi
    callq _rx_drain
    orq %rax,ERROR(%r12)
    jmp Lpublish
Lskipped:
    movq $0,VALUE(%r12)
    movq $0,ERROR(%r12)
Lpublish:
    // The scheduler publishes DONE after we leave this stack.
    popq %r13
    popq %r12
    popq %rbp
    retq

// Resolve the handle only in the caller's list.
.private_extern _rx_wait
_rx_wait:
    callq LresolveTask
    jnc Ljoin
    jmp Lmissing
LresolveTask:
    testq %rsi,%rsi
    jz 1f
    cmpq %rdi,%rsi
    je 2f
    movq LINK(%rsi),%rsi
    jmp LresolveTask
1:  stc
2:  retq
Ljoin:
    cmpb $0,JOINED(%rdi)
    jne 1f
    pushq %rdi
    callq _rx_join_task
    popq %rdi
    movq END_ARENA(%rdi),%rax
    lock decl ARENA_WORKERS-ARENA_SIZE(%rax)
    movb $1,JOINED(%rdi)
1:  movq VALUE(%rdi),%rax
    movq ERROR(%rdi),%rdx
    retq
Lmissing:
    movq $-1,%rdx
    retq

// rdi = handles on the generated operand stack, rsi = owner list,
// edx = nonzero count, ecx = race. Validate every handle before waiting.
.private_extern _rx_wait_many
_rx_wait_many:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    movl %edx,%r12d
    movq %rsi,%r8
    xorl %r13d,%r13d
1:  movq (%rbx,%r13,8),%rdi
    movq %r8,%rsi
    callq LresolveTask
    jc LbadSet
    incl %r13d
    cmpl %r12d,%r13d
    jb 1b
    testl %ecx,%ecx
    jnz LpollTasks
    xorl %r13d,%r13d
2:  movq (%rbx,%r13,8),%rdi
    callq Ljoin
    testq %rdx,%rdx
    jnz LsetDone
    incl %r13d
    cmpl %r12d,%r13d
    jb 2b
    xorl %eax,%eax
    jmp LsetDone
LpollTasks:
    movq %rbx,%rdi
    movl %r12d,%esi
    callq _rx_wait_set
    movq %rax,%rdi
Lwinner:
    // As on ARM64 only pending work can be skipped. The owner drains
    // every sibling before releasing the arena, even on a later fault.
    decl %r12d
    movq (%rbx,%r12,8),%rax
    cmpq %rdi,%rax
    je 1f
    movb $1,CANCEL(%rax)
1:  testl %r12d,%r12d
    jnz Lwinner
    callq Ljoin
    jmp LsetDone
LbadSet:
    movq $-1,%rdx
LsetDone:
    popq %r13
    popq %r12
    popq %rbx
    retq

.private_extern _rx_drain
_rx_drain:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    xorl %r12d,%r12d
1:  testq %rbx,%rbx
    jz 2f
    movq %rbx,%rdi
    callq Ljoin
    orq %rdx,%r12
    movq LINK(%rbx),%rbx
    jmp 1b
2:  movq %r12,%rax
    popq %r13
    popq %r12
    popq %rbx
    retq

.private_extern _rx_arena
_rx_arena:
    pushq %rbp
    xorl %edi,%edi
    movl $ARENA_SIZE,%esi
    movl $3,%edx
    movl $0x1002,%ecx
    movl $-1,%r8d
    xorl %r9d,%r9d
    callq _mmap
    popq %rbp
    cmpq $-1,%rax
    jne 1f
    xorl %eax,%eax
    retq
1:  leaq ARENA_SIZE(%rax),%rcx
    movq %rcx,ARENA_BOUND(%rax)
    leaq ARENA_DATA(%rax),%rcx
    movq %rcx,(%rax)
    retq

// rdi entry, rsi arena, rdx state, rcx query argument.
// rax result, rdx fault status. Always drain children before releasing data.
.private_extern _rx_enter
_rx_enter:
    xorl %r8d,%r8d
.private_extern _rx_enter_bounded
_rx_enter_bounded:
    pushq %rbp
    pushq %r13
    pushq %rbx
    pushq %r12
    pushq %r14
    movq %rdi,%rbx
    movq %rsi,%r12
    pushq %rdx
    pushq %rcx
    movq %r8,%r10
    testq %r10,%r10
    jnz 3f
    callq _rx_stack_floor
    movq %rax,%r10
3:  xorl %r13d,%r13d
    leaq ARENA_SIZE(%r12),%r9
    leaq -8(%rsp),%r11
    callq *%rbx
    addq $16,%rsp
    testq %r13,%r13
    jz 1f
    testq %rdx,%rdx
    jz 2f
    pushq %rax
    pushq %rdx
    movq %r12,%rdi
    callq _rx_cancel
    popq %rdx
    popq %rax
2:  movq %rax,%r14
    movq %rdx,%r12
    movq %r13,%rdi
    callq _rx_drain
    orq %rax,%r12
    movq %r12,%rdx
    movq %r14,%rax
1:  popq %r14
    popq %r12
    popq %rbx
    popq %r13
    popq %rbp
    retq
