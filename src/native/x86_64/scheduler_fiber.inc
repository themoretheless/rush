// The pool mutex spans the switch. A parked slot is visible only after
// its complete context has been saved, so a different worker can resume it.
Lswitch:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    stmxcsr (%rsp)
    fnstcw 4(%rsp)
    movq S_SP(%rdi),%rax
    movq %rsp,S_SP(%rdi)
    movq %rax,%rsp
    ldmxcsr (%rsp)
    fldcw 4(%rsp)
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    retq

Lrun:
    callq Lrelease
    movq S_TASK(%rbx),%rdi
    leaq S_FLOOR(%rbx),%rsi
    callq *S_RUN(%rbx)
    callq Lacquire
    movq S_TASK(%rbx),%rax
    movq %rax,S_KEY(%rbx)
    movq $0,S_TASK(%rbx)
    movq %rbx,%rdi
    callq Lswitch
    ud2

// Determine the current fiber from its stack, without allocating thread
// local data. This also works for callbacks dispatched inline by libSystem.
.macro FIBER_BASE outside
    leaq Lstacks(%rip),%rcx
    movq %rsp,%rax
    subq %rcx,%rax
    cmpq $S_BYTES,%rax
    jae \outside
    andq $-S_SIZE,%rax
    addq %rcx,%rax
.endm
Lcurrent:
    FIBER_BASE 1f
    retq
1:  xorl %eax,%eax
    retq

// The stack owner determines the lower bound. Avoid a nested lookup on
// every ABI entry, including on a plain pthread with no scheduler active.
.private_extern _rx_stack_floor
_rx_stack_floor:
    FIBER_BASE 1f
    addq $S_FLOOR,%rax
    retq
1:  pushq %rbp
    pushq %rbx
    pushq %r12
    callq _pthread_self
    movq %rax,%r12
    movq %rax,%rdi
    callq _pthread_get_stackaddr_np
    movq %rax,%rbx
    movq %r12,%rdi
    callq _pthread_get_stacksize_np
    subq %rax,%rbx
    leaq 16384(%rbx),%rax
    popq %r12
    popq %rbx
    popq %rbp
    retq

.private_extern _rx_yield
_rx_yield:
    pushq %rbx
    callq Lcurrent
    movq %rax,%rbx
    testq %rax,%rax
    jz 1f
    callq Lacquire
    movq %rbx,%rdi
    callq Lenqueue
    movq %rbx,%rdi
    callq Lswitch
    popq %rbx
    jmp Lrelease
1:  popq %rbx
    jmp _sched_yield
