// Darwin trusted --io processes. The packed vector is copied exactly
// once, then validated before opening descriptors or spawning anything.
#define P_ATTR 0
#define P_ACTIONS 8
#define P_STDOUT 16
#define P_STDERR 20
#define P_PARENT 24
#define P_CHILD 28
#define P_PID 32
#define P_ENV 40
#define P_VECTOR 48
#define P_FRAME (P_VECTOR+257*8)
.const
LdevNull: .asciz "/dev/null"
.text
Lrun:
    leaq 1(%rdx),%rax
    cmpq $0x7fffffff,%rax
    ja Linvalid
    leaq 1(%rcx),%rax
    cmpq $0x7fffffff,%rax
    ja Linvalid
    xorl %r8d,%r8d
    jmp Lprocess
LspawnProcess:
    leaq -1(%rdx),%rax
    cmpq $63,%rax
    ja Linvalid
    movq %rdx,%r8
Lprocess:
    cmpq (%rdi),%rsi
    ja Linvalid
    leaq -1(%rsi),%rax
    cmpq $262143,%rax
    ja Linvalid
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $P_FRAME,%rsp
    movl %edx,P_STDOUT(%rsp)
    movl %ecx,P_STDERR(%rsp)
    movq $-1,P_PARENT(%rsp)
    movq %r8,%r14                 // 0 = synchronous, else explicit argc
    movq BUF_DATA(%rdi),%r12
    movq %rsi,%r13
    movq %rsi,%rdi
    IO_TEMP
    movq $-12,%rax
    testq %r15,%r15
    jz LprocessDone
    movq %r15,%rdi
    movq %r12,%rsi
    movq %r13,%rcx
    callq Lnarrow
    cmpb $0,(%r15)
    je LbadVector
    movq %r15,%rdi
    movq %r13,%rcx
    leaq P_VECTOR(%rbp),%r8
    xorl %edx,%edx
    xorl %eax,%eax
    movl $256,%esi
    testq %r14,%r14
    jz LnextArg
    movl $96,%esi
LnextArg:
    cmpl %esi,%edx
    jae LbadVector
    movq %rdi,(%r8)
    addq $8,%r8
    repne scasb
    jne LbadVector
    incl %edx
    cmpl %r14d,%edx
    jne 1f
    movq $0,(%r8)
    addq $8,%r8
    movq %r8,P_ENV(%rbp)
1:  testq %rcx,%rcx
    jnz LnextArg
    cmpl %r14d,%edx
    jb LbadVector
    movq $0,(%r8)

    leaq P_ATTR(%rbp),%rdi
    callq _posix_spawnattr_init
    testl %eax,%eax
    jnz LprocessError
    leaq P_ATTR(%rbp),%rdi
    movl $0x4000,%esi             // POSIX_SPAWN_CLOEXEC_DEFAULT
    callq _posix_spawnattr_setflags
    testl %eax,%eax
    jnz LattrDone
    leaq P_ACTIONS(%rbp),%rdi
    callq _posix_spawn_file_actions_init
    testl %eax,%eax
    jnz LattrDone
    testq %r14,%r14
    jnz Lduplex

    // Synchronous runs inherit stdin and the environment. Other open
    // descriptors require explicit redirection to stdout or stderr.
    leaq P_ACTIONS(%rbp),%rdi
    xorl %esi,%esi
    callq _posix_spawn_file_actions_addinherit_np
    testl %eax,%eax
    jne LactionsDone
    movl P_STDOUT(%rbp),%esi
    movl $1,%edx
    callq Lredirect
    testl %eax,%eax
    jne LactionsDone
    movl P_STDERR(%rbp),%esi
    movl $2,%edx
    callq Lredirect
    testl %eax,%eax
    jne LactionsDone
    callq __NSGetEnviron
    movq (%rax),%r9
    movq _posix_spawn@GOTPCREL(%rip),%r11
    jmp Llaunch
Lredirect:
    leaq P_ACTIONS(%rbp),%rdi
    cmpl $-1,%esi
    jne 1f
    movl %edx,%esi
    jmp _posix_spawn_file_actions_addinherit_np
1:  jmp _posix_spawn_file_actions_adddup2

    // Duplex mode redirects only stdin/stdout to an AF_UNIX socketpair.
    // The environment starts immediately after the argv terminator.
Lduplex:
    movl $1,%edi
    movl $1,%esi
    xorl %edx,%edx
    leaq P_PARENT(%rbp),%rcx
    callq _socketpair
    testl %eax,%eax
    jz 1f
    movq $-1,P_PARENT(%rbp)
    jmp LpairError
1:  movl P_CHILD(%rbp),%edi
    callq LcloseOnExec
    testl %eax,%eax
    jnz LpairError
    movl P_PARENT(%rbp),%edi
    callq LstreamSetup
    testl %eax,%eax
    jnz LpairError
    movl P_CHILD(%rbp),%esi
    xorl %edx,%edx
    callq Lredirect
    testl %eax,%eax
    jnz LactionsDone
    movl P_CHILD(%rbp),%esi
    movl $1,%edx
    callq Lredirect
    testl %eax,%eax
    jnz LactionsDone
    leaq P_ACTIONS(%rbp),%rdi
    movl $2,%esi
    leaq LdevNull(%rip),%rdx
    movl $1,%ecx
    xorl %r8d,%r8d
    callq _posix_spawn_file_actions_addopen
    testl %eax,%eax
    jnz LactionsDone
    movq P_ENV(%rbp),%r9
    movq _posix_spawnp@GOTPCREL(%rip),%r11
Llaunch:
    leaq P_PID(%rbp),%rdi
    movq P_VECTOR(%rbp),%rsi
    leaq P_ACTIONS(%rbp),%rdx
    leaq P_ATTR(%rbp),%rcx
    leaq P_VECTOR(%rbp),%r8
    callq *%r11
    jmp LactionsDone
LpairError:
    callq ___error
    movl (%rax),%eax
LactionsDone:
    movl %eax,%ebx
    leaq P_ACTIONS(%rbp),%rdi
    callq _posix_spawn_file_actions_destroy
    movl %ebx,%eax
LattrDone:
    movl %eax,%ebx
    leaq P_ATTR(%rbp),%rdi
    callq _posix_spawnattr_destroy
    movl P_CHILD(%rbp),%edi
    testl %edi,%edi
    js 1f
    callq _close
1:  testl %ebx,%ebx
    je LprocessOk
    movl P_PARENT(%rbp),%edi
    testl %edi,%edi
    js 2f
    callq _close
2:  movl %ebx,%eax
LprocessError:
    movl %eax,%eax
    negq %rax
    jmp LprocessDone
LprocessOk:
    movl P_PID(%rbp),%edi
    testq %r14,%r14
    jz 1f
    shlq $32,%rdi
    movl P_PARENT(%rbp),%eax
    orq %rdi,%rax
    jmp LprocessDone
1:  xorl %esi,%esi
    xorl %edx,%edx
    callq LwaitStatus
    testq %rax,%rax
    js LprocessDone
    movl %eax,%edx
    shrl $8,%eax
    andl $255,%eax
    andl $127,%edx
    jz LprocessDone
    leal 128(%rdx),%eax
    jmp LprocessDone
LbadVector:
    movq $-22,%rax
LprocessDone:
    IO_TEMP_DONE
    addq $P_FRAME,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq

// WNOHANG must first confirm the given positive PID is a running child.
// A blocking wait follows a termination request, including a raced exit.
Lreap:
    leaq -1(%rdi),%rax
    cmpq $0x7ffffffe,%rax
    ja Linvalid
    cmpq $1,%rsi
    ja Linvalid
    movl $1,%edx
LwaitStatus:
    pushq %rdi
    pushq %rsi
    pushq %rdx
LwaitAgain:
    movl 16(%rsp),%edi
    leaq 4(%rsp),%rsi
    movl (%rsp),%edx
    callq _waitpid
    testl %eax,%eax
    jz LchildRunning
    js LwaitError
    movl 4(%rsp),%eax
    jmp LwaitDone
LwaitError:
    callq Lresult32
    cmpq $-4,%rax
    je LwaitAgain
    jmp LwaitDone
LchildRunning:
    movq $-35,%rax
    cmpl $0,8(%rsp)
    je LwaitDone
    movl 16(%rsp),%edi
    movl $9,%esi
    callq _kill
    testl %eax,%eax
    jz 1f
    callq Lresult32
    cmpq $-3,%rax
    jne LwaitDone
1:  movl $0,(%rsp)
    jmp LwaitAgain
LwaitDone:
    addq $24,%rsp
    retq

// pollfd records contain fd:i32, events:i16 and revents:i16.
Lpoll:
    cmpq $4096,%rsi
    ja Linvalid
    cmpq $0x7fffffff,%rdx
    ja Linvalid
    leaq (,%rsi,8),%rax
    cmpq (%rdi),%rax
    ja Linvalid
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq BUF_DATA(%rdi),%r12
    movq %rsi,%r13
    movq %rdx,%r14
    movq %rax,%rdi
    IO_TEMP
    movq $-12,%rax
    testq %r15,%r15
    jz 1f
    movq %r15,%rdi
    movq %r12,%rsi
    leaq (,%r13,8),%rcx
    callq Lnarrow
    movq %r15,%rdi
    movq %r13,%rsi
    movq %r14,%rdx
    callq _poll
    callq Lresult32
    testq %rax,%rax
    js 1f
    movq %r12,%rdi
    movq %r15,%rsi
    leaq (,%r13,8),%rcx
    callq Lwiden
1:  IO_TEMP_DONE
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    retq
