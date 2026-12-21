#include "layout.inc"
.text
// One short critical section per ring operation. Blocking paths release
// the lock before yielding. Empty try_recv and close never wait for data.
.private_extern _rx_channel
_rx_channel:
    // A contended generated mutex can share this already relocatable
    // gateway. Never spin on the only worker while its owner is parked.
    cmpl $TK_MUTEX,%esi
    jne 1f
    pushq %rbp
    callq _rx_yield
    popq %rbp
    xorl %edx,%edx
    retq
1:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %rcx
    movq %rcx,%r14
    movq %rdi,%rbx
    movl %esi,%r12d
    movq %rdx,%r13
Lacquire:
    cmpl $0,ARENA_CANCEL(%r14)
    jne Lcancelled
    movl $1,%eax
    xchgl %eax,Q_LOCK(%rbx)
    testl %eax,%eax
    jnz Lyield
    xorl %eax,%eax
    cmpl $TK_SEND,%r12d
    je Lsend
    cmpl $TK_CLOSE,%r12d
    je Lclose
    cmpl $TK_SET_LIMIT,%r12d
    je Llimit
    cmpl $TK_CAP,%r12d
    je Lcapacity
    cmpl $TK_LIMIT,%r12d
    je LreadLimit
    cmpl $TK_LENGTH,%r12d
    je Lcount
    cmpq $0,Q_COUNT(%rbx)
    jne Lread
    cmpl $TK_TRY_RECV,%r12d
    je Lempty
    cmpl $0,Q_CLOSED(%rbx)
    jne Lrelease
    jmp Lretry
Lempty:
    movq $-1,%rax
    jmp Lrelease
Lread:
    movq Q_HEAD(%rbx),%rdx
    movq Q_VALUES(%rbx,%rdx,8),%rax
    incq %rdx
    movq Q_CAP(%rbx),%rcx
    decq %rcx
    andq %rcx,%rdx
    movq %rdx,Q_HEAD(%rbx)
    decq Q_COUNT(%rbx)
    jmp Lchanged
Lsend:
    cmpl $0,Q_CLOSED(%rbx)
    jne Lrelease
    movq Q_COUNT(%rbx),%rdx
    cmpq Q_LIMIT(%rbx),%rdx
    jae Lretry
    addq Q_HEAD(%rbx),%rdx
    movq Q_CAP(%rbx),%rcx
    decq %rcx
    andq %rcx,%rdx
    movq %r13,Q_VALUES(%rbx,%rdx,8)
    incq Q_COUNT(%rbx)
    jmp Lchanged
Lretry:
    movq %rbx,%rdi
    movq %r14,%rsi
    callq _rx_park_channel
    jmp Lacquire
Lyield:
    callq _sched_yield
    jmp Lacquire
Llimit:
    testq %r13,%r13
    jz Lrelease
    cmpq Q_CAP(%rbx),%r13
    ja Lrelease
    movq %r13,Q_LIMIT(%rbx)
    incl %eax
    jmp Lchanged
Lcount:
    movq Q_COUNT(%rbx),%rax
    jmp Lrelease
LreadLimit:
    movq Q_LIMIT(%rbx),%rax
    jmp Lrelease
Lcapacity:
    movq Q_CAP(%rbx),%rax
    jmp Lrelease
Lclose:
    movl $1,Q_CLOSED(%rbx)
Lchanged:
    cmpl $0,Q_WAITERS(%rbx)
    je Lrelease
    movl $0,Q_LOCK(%rbx)
    movq %rax,(%rsp)
    movq %rbx,%rdi
    callq _rx_notify_channel
    movq (%rsp),%rax
    jmp Lsuccess
Lrelease:
    movl $0,Q_LOCK(%rbx)
Lsuccess:
    xorl %edx,%edx
    jmp Ldone
Lcancelled:
    movq $-1,%rdx
Ldone:
    addq $8,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
