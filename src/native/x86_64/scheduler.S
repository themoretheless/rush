#include "layout.inc"
#include "scheduler_layout.inc"
// One bounded FIFO for runnable fibers, one list for parked fibers.
// Both lists and the free list are protected by the same mutex. A slot
// is in exactly one list or is running on exactly one worker.
#define S_NEXT 0
#define S_SP 8
#define S_TASK 16
#define S_RUN 24
#define S_KEY 32
#define S_IO 40
#define S_SIZE 262144
#define S_LIMIT (2*WORKER_LIMIT)
#define S_BYTES (S_SIZE*S_LIMIT)
#define S_FLOOR (FIBER_GUARD_OFF+FIBER_GUARD_SIZE+16384)

.data
.p2align 2
.private_extern _rx_workers
_rx_workers: .long 4
.zerofill __DATA,__bss,Lonce,8,3
.zerofill __DATA,__bss,Llock,64,6
.zerofill __DATA,__bss,Lrunnable,64,6
.zerofill __DATA,__bss,Lcompleted,64,6
.zerofill __DATA,__bss,Lthreads,(8*RUSH_MAX_WORKERS),6
.zerofill __DATA,__bss,LthreadCount,4,2
.zerofill __DATA,__bss,Lalive,4,2
.zerofill __DATA,__bss,Lfirst,8,3
.zerofill __DATA,__bss,Llast,8,3
.zerofill __DATA,__bss,Lfree,8,3
.zerofill __DATA,__bss,Lblocked,8,3
.zerofill __DATA,__bss,Lslots,4,2
.zerofill __DATA,__bss,Lexternal,4,2
.zerofill __DATA,__bss,Lraces,4,2
// Untouched slots cost only virtual address space. On first use each
// slot gets a PROT_NONE guard between metadata and its descending stack.
.zerofill __DATA,__bss,Lstacks,S_BYTES,12
.text
Lstart:
    pushq %rbp
    leaq Llock(%rip),%rdi
    xorl %esi,%esi
    callq _pthread_mutex_init
    testl %eax,%eax
    jnz 1f
    leaq Lrunnable(%rip),%rdi
    xorl %esi,%esi
    callq _pthread_cond_init
    testl %eax,%eax
    jnz 1f
    leaq Lcompleted(%rip),%rdi
    xorl %esi,%esi
    callq _pthread_cond_init
    testl %eax,%eax
    jnz 1f
    leaq Lstop(%rip),%rdi
    callq _atexit
    testl %eax,%eax
    jnz 1f
    movl $1,Lalive(%rip)
1:  popq %rbp
    retq
Lacquire:
    leaq Llock(%rip),%rdi
    jmp _pthread_mutex_lock
Lrelease:
    leaq Llock(%rip),%rdi
    jmp _pthread_mutex_unlock

// rdi = task descriptor, rsi = entry callback. Queue membership, stack
// ownership and worker creation commit together, or submit returns 0.
.private_extern _rx_submit
_rx_submit:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%r12
    movq %rsi,%r13
    leaq Lonce(%rip),%rdi
    xorl %esi,%esi
    leaq Lstart(%rip),%rdx
    callq _dispatch_once_f
    cmpl $0,Lalive(%rip)
    je LsubmitFail
    callq Lacquire
    cmpl $0,Lalive(%rip)
    je LnoSlot
    movl LthreadCount(%rip),%eax
    cmpl _rx_workers(%rip),%eax
    jae 1f
    cmpl $RUSH_MAX_WORKERS,%eax
    jae 1f
    leaq Lthreads(%rip),%rdi
    leaq (%rdi,%rax,8),%rdi
    xorl %esi,%esi
    leaq Lserve(%rip),%rdx
    xorl %ecx,%ecx
    callq _pthread_create
    testl %eax,%eax
    jnz 1f
    incl LthreadCount(%rip)
1:  cmpl $0,LthreadCount(%rip)
    je LnoSlot
    movq Lfree(%rip),%rbx
    testq %rbx,%rbx
    jz 2f
    movq S_NEXT(%rbx),%rax
    movq %rax,Lfree(%rip)
    jmp 3f
2:  movl Lslots(%rip),%eax
    cmpl $S_LIMIT,%eax
    jae LnoSlot
    imulq $S_SIZE,%rax,%rax
    leaq Lstacks(%rip),%rbx
    addq %rax,%rbx
    // The reserved gap never stores code or data. Drop maximum access
    // permanently on first use, including across all subsequent leases.
    movq _mach_task_self_@GOTPCREL(%rip),%rax
    movl (%rax),%edi
    leaq FIBER_GUARD_OFF(%rbx),%rsi
    movl $FIBER_GUARD_SIZE,%edx
    movl $1,%ecx
    xorl %r8d,%r8d
    callq _mach_vm_protect
    testl %eax,%eax
    jnz LnoSlot
    incl Lslots(%rip)
3:  movq %r12,S_TASK(%rbx)
    movq %r13,S_RUN(%rbx)
    // A fresh context has the same frame as Lswitch, with a synthetic
    // return address and the submitting thread's FP control settings.
    leaq (S_SIZE-64)(%rbx),%rdi
    movq %rdi,S_SP(%rbx)
    stmxcsr (%rdi)
    fnstcw 4(%rdi)
    pxor %xmm0,%xmm0
    movdqu %xmm0,8(%rdi)
    movdqu %xmm0,24(%rdi)
    movq $0,40(%rdi)
    movq %rbx,48(%rdi)
    leaq Lrun(%rip),%rax
    movq %rax,56(%rdi)
    movq %rbx,%rdi
    callq Lenqueue
    callq Lrelease
    movq %r12,%rax
LsubmitReturn:
    popq %r13
    popq %r12
    popq %rbx
    retq
LnoSlot:
    callq Lrelease
LsubmitFail:
    xorl %eax,%eax
    jmp LsubmitReturn

// rdi = detached slot. FIFO order lets a producer run after consumers
// park, even when the worker count is exactly one.
Lenqueue:
    movq $0,S_NEXT(%rdi)
    movq Llast(%rip),%rax
    testq %rax,%rax
    jz 1f
    movq %rdi,S_NEXT(%rax)
    jmp 2f
1:  movq %rdi,Lfirst(%rip)
2:  movq %rdi,Llast(%rip)
    leaq Lrunnable(%rip),%rdi
    jmp _pthread_cond_signal

Lserve:
    pushq %rbx
    callq Lacquire
Ltake:
    cmpl $0,Lalive(%rip)
    je Lleave
    movq Lfirst(%rip),%rbx
    testq %rbx,%rbx
    jnz 1f
    leaq Lrunnable(%rip),%rdi
    leaq Llock(%rip),%rsi
    callq _pthread_cond_wait
    jmp Ltake
1:  movq S_NEXT(%rbx),%rax
    movq %rax,Lfirst(%rip)
    testq %rax,%rax
    jnz 2f
    movq $0,Llast(%rip)
2:  movq %rbx,%rdi
    callq Lswitch
    // A non-null S_TASK denotes a parked fiber. Completion publishes
    // DONE only here, after the worker has stopped using the fiber stack.
    cmpq $0,S_TASK(%rbx)
    jne Ltake
    movq Lfree(%rip),%rax
    movq %rax,S_NEXT(%rbx)
    movq %rbx,Lfree(%rip)
    movq S_KEY(%rbx),%rdi
    movq END_ARENA(%rdi),%rbx
    movl $1,DONE(%rdi)
    callq LwakeKey
    cmpl $0,Lraces(%rip)
    je Ltake
    movq %rbx,%rdi
    callq LwakeKey
    jmp Ltake
Lleave:
    callq Lrelease
    xorl %eax,%eax
    popq %rbx
    retq

#include "scheduler_fiber.inc"
#include "scheduler_wait.inc"
#include "scheduler_reactor.inc"

Lstop:
    pushq %rbx
    callq Lacquire
    movl $0,Lalive(%rip)
    leaq Lrunnable(%rip),%rdi
    callq _pthread_cond_broadcast
    callq LstopReactor
    callq Lrelease
    movl LthreadCount(%rip),%ebx
1:  testl %ebx,%ebx
    jz 2f
    decl %ebx
    leaq Lthreads(%rip),%rax
    movq (%rax,%rbx,8),%rdi
    xorl %esi,%esi
    callq _pthread_join
    jmp 1b
2:  callq LjoinReactor
    popq %rbx
    retq
