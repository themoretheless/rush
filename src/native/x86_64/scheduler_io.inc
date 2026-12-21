// Querying the configured worker count never starts the pool.
Lworkers:
    movl _rx_workers(%rip),%eax
    retq

// Sockets are nonblocking. A fiber parks on kqueue and an ordinary caller
// waits with poll. Both paths use the same timeout and negative errno ABI.
Lsleep:
    testq %rdi,%rdi
    js Linvalid
    pushq %rbx
    testq %rdi,%rdi
    jnz 1f
    callq _rx_yield
    xorl %eax,%eax
    jmp 3f
1:  movl $0x7fffffff,%ebx
    cmpq %rdi,%rbx
    cmovaq %rdi,%rbx
    movq %rbx,%rdx
    movq $-1,%rdi
    xorl %esi,%esi
    callq _rx_wait_io
    testl %edx,%edx
    jnz 3f
    movq %rbx,%rax
    callq Ldeadline
    movq %rax,%rbx
2:  movq %rbx,%rax
    callq Lremaining
    movl %eax,%edx
    xorl %edi,%edi
    xorl %esi,%esi
    callq _poll
    callq Lresult32
    cmpq $-EINTR,%rax
    je 2b
3:  popq %rbx
    retq

// Convert an interval to an absolute monotonic deadline in milliseconds.
// Zero is a nonblocking probe and negative intervals wait indefinitely.
Ldeadline:
    testq %rax,%rax
    jle 1f
    movl $0x7fffffff,%ecx
    cmpq %rcx,%rax
    cmovaq %rcx,%rax
    pushq %rax
    callq Lmonotonic
    popq %rcx
    addq %rcx,%rax
1:  retq
Lremaining:
    testq %rax,%rax
    jle 1f
    pushq %rax
    callq Lmonotonic
    popq %rcx
    subq %rax,%rcx
    xorl %eax,%eax
    testq %rcx,%rcx
    cmovgq %rcx,%rax
1:  retq
Lmonotonic:
    pushq %rbp
    callq Lclock
    popq %rbp
    xorl %edx,%edx
    movl $1000000,%ecx
    divq %rcx
    retq

LwaitIO:
    CHECK_FD
    leaq -1(%rsi),%rax
    cmpq $1,%rax
    ja Linvalid
    subq $24,%rsp
    movl %edi,(%rsp)
    movl %esi,8(%rsp)
    testq %rdx,%rdx
    jz 1f
    movl $0x7fffffff,%eax
    cmpq %rax,%rdx
    cmovgq %rax,%rdx
    movq $-1,%rax
    testq %rdx,%rdx
    cmovsq %rax,%rdx
    movq %rdx,16(%rsp)
    callq _rx_wait_io
    testl %edx,%edx
    jnz LwaitEnd
    movq 16(%rsp),%rdx
1:  movq %rdx,%rax
    callq Ldeadline
    movq %rax,16(%rsp)
    movl $POLLIN,%ecx
    cmpl $1,8(%rsp)
    je 2f
    movl $POLLOUT,%ecx
2:  movl %ecx,4(%rsp)
3:  movq 16(%rsp),%rax
    callq Lremaining
    movl %eax,%edx
    movq %rsp,%rdi
    movl $1,%esi
    callq _poll
    callq Lresult32
    cmpq $-EINTR,%rax
    je 3b
    testq %rax,%rax
    jle LwaitEnd
    movzwl 6(%rsp),%edx
    movq $-9,%rax                   // POLLNVAL
    testb $32,%dl
    jnz LwaitEnd
    xorl %eax,%eax
    testb $(POLLIN|POLLOUT),%dl
    cmovnel 8(%rsp),%eax
    testb $(POLLERR|POLLHUP),%dl
    jz LwaitEnd
    orl $4,%eax
LwaitEnd:
    addq $24,%rsp
    retq

LnetDial:
    pushq %rbx
    subq $16,%rsp
    movq %rdx,(%rsp)
    callq Ldial
    testq %rax,%rax
    js 2f
    movq %rax,%rbx
    movq %rax,%rdi
    movl $2,%esi
    movq (%rsp),%rdx
    callq LwaitIO
    testq %rax,%rax
    js 1f
    movq $-ETIMEDOUT,%rax
    jz 1f
    movq %rbx,%rdi
    xorl %esi,%esi
    callq Lsocket
    testq %rax,%rax
    jnz 1f
    movq %rbx,%rax
    jmp 2f
1:  callq LtcpDiscard
2:  addq $16,%rsp
    popq %rbx
    retq

// The wrappers delegate span checks, byte conversion and EINTR handling
// to the same routines as io_read/io_write. A write has one shared
// deadline across all partial sends. argc differs for accept only.
#define X_FD 0
#define X_BUF 8
#define X_OFF 16
#define X_LEN 24
#define X_SENT 32
#define X_DEADLINE 40
#define X_FN 48
#define X_EVENTS 56
#define X_FLOOR 64
#define X_SIZE 72
LnetAccept:
    movq %rsi,%r8
    leaq Laccept(%rip),%rax
    jmp LnetInput
LnetRead:
    leaq LreadFd(%rip),%rax
LnetInput:
    movl $1,%r9d
    jmp LnetBegin
LnetWrite:
    SPAN(%rsi,%rdx,%rcx,%r11,Linvalid)
    testq %rcx,%rcx
    jnz 1f
    xorl %eax,%eax
    retq
1:  leaq LwriteFd(%rip),%rax
    movl $2,%r9d
LnetBegin:
    subq $X_SIZE,%rsp
    movq %rdi,X_FD(%rsp)
    movq %rsi,X_BUF(%rsp)
    movq %rdx,X_OFF(%rsp)
    movq %rcx,X_LEN(%rsp)
    movq $0,X_SENT(%rsp)
    movq %rax,X_FN(%rsp)
    movl %r9d,X_EVENTS(%rsp)
    movq %r10,X_FLOOR(%rsp)
    movq %r8,%rax
    callq Ldeadline
    movq %rax,X_DEADLINE(%rsp)
LnetAgain:
    movq X_FD(%rsp),%rdi
    movq X_BUF(%rsp),%rsi
    movq X_OFF(%rsp),%rdx
    addq X_SENT(%rsp),%rdx
    movq X_LEN(%rsp),%rcx
    subq X_SENT(%rsp),%rcx
    movq X_FLOOR(%rsp),%r10
    callq *X_FN(%rsp)
    cmpq $-EAGAIN,%rax
    je LnetWait
    testq %rax,%rax
    js LnetEnd
    cmpl $2,X_EVENTS(%rsp)
    jne LnetEnd
    testq %rax,%rax
    jz LnetPipe
    addq X_SENT(%rsp),%rax
    movq %rax,X_SENT(%rsp)
    cmpq X_LEN(%rsp),%rax
    jb LnetAgain
    jmp LnetEnd
LnetWait:
    movq X_DEADLINE(%rsp),%rax
    callq Lremaining
    testq %rax,%rax
    jz LnetTimeout
    movq %rax,%rdx
    movq X_FD(%rsp),%rdi
    movl X_EVENTS(%rsp),%esi
    callq LwaitIO
    testq %rax,%rax
    jg LnetAgain
    js LnetEnd
LnetTimeout:
    movq $-ETIMEDOUT,%rax
    jmp LnetEnd
LnetPipe:
    movq $-32,%rax
LnetEnd:
    addq $X_SIZE,%rsp
    retq
