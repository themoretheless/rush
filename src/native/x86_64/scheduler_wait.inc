// Wait keys are actual descriptor identities. Only owners can await a
// task, and no key is reused during a wait. The mutex covers the last
// predicate check, insertion into the blocked list and context handoff.
Lpark:
    pushq %rdi
    callq Lcurrent
    popq %rdi
    testq %rax,%rax
    jz LexternalWait
    movq %rdi,S_KEY(%rax)
    movq Lblocked(%rip),%rcx
    movq %rcx,S_NEXT(%rax)
    movq %rax,Lblocked(%rip)
    movq %rax,%rdi
    jmp Lswitch
LexternalWait:
    pushq %rbp
    incl Lexternal(%rip)
    leaq Lcompleted(%rip),%rdi
    leaq Llock(%rip),%rsi
    callq _pthread_cond_wait
    decl Lexternal(%rip)
    popq %rbp
    retq

// rdi = key, or NULL to wake the entire list after group cancellation.
// Each waiter rechecks its own predicate, including on spurious wakeups.
LwakeKey:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%r12
    leaq Lblocked(%rip),%rbx
1:  movq (%rbx),%r13
    testq %r13,%r13
    jz 4f
    testq %r12,%r12
    jz 2f
    cmpq %r12,S_KEY(%r13)
    je 3f
5:  leaq S_NEXT(%r13),%rbx
    jmp 1b
2:  movq S_TASK(%r13),%rax
    movq END_ARENA(%rax),%rax
    cmpl $0,ARENA_CANCEL-ARENA_SIZE(%rax)
    je 5b
    cmpq $0,S_IO(%r13)
    je 3f
    movq %r13,%rdi
    callq LcancelIO
3:  movq S_NEXT(%r13),%rax
    movq %rax,(%rbx)
    movq %r13,%rdi
    callq Lenqueue
    jmp 1b
4:  cmpl $0,Lexternal(%rip)
    je 6f
    leaq Lcompleted(%rip),%rdi
    callq _pthread_cond_broadcast
6:  popq %r13
    popq %r12
    popq %rbx
    retq

.private_extern _rx_join_task
_rx_join_task:
    cmpl $0,DONE(%rdi)
    jne 2f
    pushq %rbx
    movq %rdi,%rbx
    callq Lacquire
1:  cmpl $0,DONE(%rbx)
    jne 3f
    movq %rbx,%rdi
    callq Lpark
    jmp 1b
3:  callq Lrelease
    popq %rbx
2:  retq

// A race waits on the shared arena boundary, distinct from all task and
// channel addresses. Every completion in that arena rechecks the set.
.private_extern _rx_wait_set
_rx_wait_set:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    movl %esi,%r12d
    callq Lacquire
1:  xorl %ecx,%ecx
2:  movq (%rbx,%rcx,8),%r13
    cmpl $0,DONE(%r13)
    jne 3f
    incl %ecx
    cmpl %r12d,%ecx
    jb 2b
    movq END_ARENA(%r13),%rdi
    incl Lraces(%rip)
    callq Lpark
    decl Lraces(%rip)
    jmp 1b
3:  callq Lrelease
    movq %r13,%rax
    popq %r13
    popq %r12
    popq %rbx
    retq

.private_extern _rx_cancel
_rx_cancel:
    movl $1,ARENA_CANCEL(%rdi)
    cmpl $0,Lalive(%rip)
    je 1f
    pushq %rbp
    callq Lacquire
    xorl %edi,%edi
    callq LwakeKey
    popq %rbp
    jmp Lrelease
1:  retq

// Entry holds Q_LOCK. Transfer to the scheduler mutex before releasing it.
// A producer cannot miss the waiter or publish its wakeup too early.
.private_extern _rx_park_channel
_rx_park_channel:
    pushq %rbx
    pushq %r12
    pushq %rbp
    movq %rdi,%rbx
    movq %rsi,%r12
    // A channel alone need not start the worker pool. The only thread
    // that can wake us then is the external caller or a parallel shard.
    cmpl $0,Lalive(%rip)
    je 1f
    callq Lacquire
    incl Q_WAITERS(%rbx)
    movl $0,Q_LOCK(%rbx)
    cmpl $0,ARENA_CANCEL(%r12)
    jne 2f
    movq %rbx,%rdi
    callq Lpark
2:  decl Q_WAITERS(%rbx)
    callq Lrelease
    jmp 3f
1:  movl $0,Q_LOCK(%rbx)
    callq _sched_yield
3:  popq %rbp
    popq %r12
    popq %rbx
    retq

.private_extern _rx_notify_channel
_rx_notify_channel:
    pushq %rdi
    callq Lacquire
    movq (%rsp),%rdi
    callq LwakeKey
    popq %rdi
    jmp Lrelease
