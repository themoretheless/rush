// One kqueue for all fibers. Each ticket lives on the suspended stack.
// The kernel sees generation numbers only, never pointers to a ticket.
// The pool mutex serializes registration, cancellation and readiness.
#define T_ID 0
#define T_FD 8
#define T_FILTER 16
#define T_DELAY 24
#define T_RESULT 32
#define T_GROUP 40
#define T_SIZE 48
#define K_TIMER -7
#define K_INSERT 17
#define K_REMOVE 2

.data
Lkqueue: .long -1
Lfaulted: .long 0
.zerofill __DATA,__bss,Lreactor,8,3
.zerofill __DATA,__bss,Lsequence,8,3
.text

// rdi = fd or -1 for sleep, esi = 1 read / 2 write, rdx = milliseconds.
// Return edx=0 for an external thread, which uses poll or nanosleep.
.private_extern _rx_wait_io
_rx_wait_io:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $T_SIZE,%rsp
    movq %rsp,%rbx
    movq %rdi,T_FD(%rbx)
    negl %esi
    movl %esi,T_FILTER(%rbx)
    movq %rdx,T_DELAY(%rbx)
    callq Lcurrent
    xorl %edx,%edx
    testq %rax,%rax
    jz LwaitReturn
    movq %rax,%r12
    callq Lacquire
    movq S_TASK(%r12),%rax
    movq END_ARENA(%rax),%rax
    cmpl $0,ARENA_CANCEL-ARENA_SIZE(%rax)
    movq $-89,%rax                   // ECANCELED
    jne LwaitDone
    cmpl $0,Lfaulted(%rip)
    movq $-5,%rax                    // EIO
    jne LwaitDone
    cmpl $0,Lkqueue(%rip)
    jge 1f
    callq LstartReactor
    testq %rax,%rax
    js LwaitDone
1:  incq Lsequence(%rip)
    movq Lsequence(%rip),%rax
    movq %rax,T_ID(%rbx)
    movq $0,T_GROUP(%rbx)
    movq T_DELAY(%rbx),%rcx
    testq %rcx,%rcx
    jle 2f
    movq %rax,%rdi
    movl $K_TIMER,%esi
    movl $K_INSERT,%edx
    movq %rax,%r8
    callq Lchange
    testq %rax,%rax
    js LwaitDone
2:  cmpq $-1,T_FD(%rbx)
    je LwaitPark
    // A kqueue has one registration per (fd,filter) pair. Additional
    // simultaneous readers share the event, but retain their own timers.
    callq LotherTicket
    testq %rax,%rax
    jz 3f
    movq T_GROUP(%rax),%rax
    movq %rax,T_GROUP(%rbx)
    jmp LwaitPark
3:  movq T_ID(%rbx),%r8
    movq %r8,T_GROUP(%rbx)
    movq T_FD(%rbx),%rdi
    movl T_FILTER(%rbx),%esi
    movl $K_INSERT,%edx
    xorl %ecx,%ecx
    callq Lchange
    testq %rax,%rax
    jns LwaitPark
    movq %rax,%r13
    callq LdropTimer
    movq %r13,%rax
    jmp LwaitDone
LwaitPark:
    movq %rbx,S_IO(%r12)
    movq %rbx,%rdi
    callq Lpark
    movq T_RESULT(%rbx),%rax
LwaitDone:
    movq %rax,%rbx
    callq Lrelease
    movq %rbx,%rax
    movl $1,%edx
LwaitReturn:
    addq $T_SIZE,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq

// rbx = ticket. Return a different live ticket for the same file event.
LotherTicket:
    movq Lblocked(%rip),%rdx
1:  testq %rdx,%rdx
    jz 3f
    movq S_IO(%rdx),%rax
    testq %rax,%rax
    jz 2f
    cmpq %rbx,%rax
    je 2f
    movq T_FD(%rax),%rcx
    cmpq T_FD(%rbx),%rcx
    jne 2f
    movl T_FILTER(%rax),%ecx
    cmpl T_FILTER(%rbx),%ecx
    je 4f
2:  movq S_NEXT(%rdx),%rdx
    jmp 1b
3:  xorl %eax,%eax
4:  retq

LcancelIO:
    pushq %rbx
    movq S_IO(%rdi),%rbx
    movq $0,S_IO(%rdi)
    movq $-89,T_RESULT(%rbx)
    callq LdropTimer
    callq LdropFile
    popq %rbx
    retq
LdropFile:
    cmpq $0,T_GROUP(%rbx)
    je 1f
    pushq %rbp
    callq LotherTicket
    popq %rbp
    testq %rax,%rax
    jnz 1f
    movq T_FD(%rbx),%rdi
    movl T_FILTER(%rbx),%esi
    jmp Lremove
1:  retq
LdropTimer:
    cmpq $0,T_DELAY(%rbx)
    jle 1f
    movq T_ID(%rbx),%rdi
    movl $K_TIMER,%esi
Lremove:
    movl $K_REMOVE,%edx
    xorl %ecx,%ecx
    xorl %r8d,%r8d
    jmp Lchange
1:  retq

// Darwin struct kevent: ident, filter, flags, fflags, data, udata.
Lchange:
    subq $40,%rsp
    movq %rdi,(%rsp)
    movw %si,8(%rsp)
    movw %dx,10(%rsp)
    movl $0,12(%rsp)
    movq %rcx,16(%rsp)
    movq %r8,24(%rsp)
1:  movl Lkqueue(%rip),%edi
    movq %rsp,%rsi
    movl $1,%edx
    xorl %ecx,%ecx
    xorl %r8d,%r8d
    xorl %r9d,%r9d
    callq _kevent
    testl %eax,%eax
    jns 2f
    callq ___error
    movl (%rax),%eax
    cmpl $EINTR,%eax
    je 1b
    negq %rax
2:  addq $40,%rsp
    retq

LstartReactor:
    pushq %rbx
    callq _kqueue
    testl %eax,%eax
    js 1f
    movl %eax,Lkqueue(%rip)
    movl %eax,%edi
    movl $2,%esi
    movl $1,%edx
    xorl %eax,%eax
    callq _fcntl
    testl %eax,%eax
    js 1f
    leaq Lreactor(%rip),%rdi
    xorl %esi,%esi
    leaq LreactorMain(%rip),%rdx
    xorl %ecx,%ecx
    callq _pthread_create
    testl %eax,%eax
    jz 3f
    movl %eax,%ebx
    jmp 2f
1:  callq ___error
    movl (%rax),%ebx
    cmpl $0,Lkqueue(%rip)
    jl 4f
2:  movl Lkqueue(%rip),%edi
    movl $-1,Lkqueue(%rip)
    callq _close
4:  movq %rbx,%rax
    negq %rax
3:  popq %rbx
    retq

LreactorMain:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $32,%rsp
LreactorWait:
    movl Lkqueue(%rip),%edi
    xorl %esi,%esi
    xorl %edx,%edx
    movq %rsp,%rcx
    movl $1,%r8d
    xorl %r9d,%r9d
    callq _kevent
    testl %eax,%eax
    jg 1f
    callq ___error
    cmpl $EINTR,(%rax)
    je LreactorWait
    jmp LreactorBroken
1:  callq Lacquire
    cmpl $0,Lalive(%rip)
    je LreactorExit
    movq 24(%rsp),%r13
    // Keep the address of the link so a wake can unlink this slot
    // directly. No second scan is needed for shared descriptor events.
    leaq Lblocked(%rip),%r12
LfindIO:
    movq (%r12),%rax
    testq %rax,%rax
    jz LnextEvent
    movq S_IO(%rax),%rbx
    testq %rbx,%rbx
    jz LskipIO
    cmpw $K_TIMER,8(%rsp)
    jne LreadyIO
    cmpq %r13,T_ID(%rbx)
    jne LskipIO
    movq $0,T_RESULT(%rbx)
    callq LdropFile
    jmp LwakeIO
LreadyIO:
    cmpq %r13,T_GROUP(%rbx)
    jne LskipIO
    movslq T_FILTER(%rbx),%rax
    negq %rax
    testw $0x8000,10(%rsp)          // EV_EOF
    jz 1f
    orl $4,%eax
1:  testw $0x4000,10(%rsp)          // EV_ERROR
    jz 2f
    movq 16(%rsp),%rax
    negq %rax
2:  movq %rax,T_RESULT(%rbx)
    callq LdropTimer
LwakeIO:
    movq (%r12),%rdi
    movq S_NEXT(%rdi),%rax
    movq %rax,(%r12)
    movq $0,S_IO(%rdi)
    callq Lenqueue
    jmp LfindIO
LskipIO:
    leaq S_NEXT(%rax),%r12
    jmp LfindIO
LnextEvent:
    callq Lrelease
    jmp LreactorWait

// A lost queue cannot fulfill any more promises. Drain outstanding
// tickets with an error rather than leaving a suspended caller behind.
LreactorBroken:
    callq Lacquire
    movl $1,Lfaulted(%rip)
    movq Lblocked(%rip),%r12
1:  testq %r12,%r12
    jz LreactorExit
    movq S_IO(%r12),%rdi
    movq $0,S_IO(%r12)
    movq S_NEXT(%r12),%r12
    testq %rdi,%rdi
    jz 1b
    movq $-5,T_RESULT(%rdi)
    callq LwakeKey
    jmp 1b
LreactorExit:
    callq Lrelease
    addq $32,%rsp
    popq %r13
    popq %r12
    popq %rbx
    xorl %eax,%eax
    retq
LstopReactor:
    cmpl $0,Lkqueue(%rip)
    jl 1f
    xorl %edi,%edi
    movl $K_TIMER,%esi
    movl $K_INSERT,%edx
    movl $1,%ecx
    xorl %r8d,%r8d
    jmp Lchange
1:  retq
LjoinReactor:
    cmpl $0,Lkqueue(%rip)
    jl 1f
    pushq %rbp
    movq Lreactor(%rip),%rdi
    xorl %esi,%esi
    callq _pthread_join
    movl Lkqueue(%rip),%edi
    callq _close
    popq %rbp
1:  retq
