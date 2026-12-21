// Darwin spawn context in r15, reused by all three children. Start a
// fresh process group each time. Only the CLI standard streams may cross.
#define ATTR 0
#define ACTIONS 8
#define PID 16
#define STATUS 20
#define SENT 24
LspawnOpen:
    pushq %rbx
    subq $16,%rsp
    leaq ATTR(%r15),%rdi
    callq _posix_spawnattr_init
    testl %eax,%eax
    jnz 5f
    leaq ATTR(%r15),%rdi
    movl $0x4002,%esi            // CLOEXEC_DEFAULT | SETPGROUP, pgid 0
    callq _posix_spawnattr_setflags
    testl %eax,%eax
    jnz 4f
    movl $0x100000c,(%rsp)       // CPU_TYPE_ARM64
    leaq ATTR(%r15),%rdi
    movl $1,%esi
    movq %rsp,%rdx
    leaq 8(%rsp),%rcx
    callq _posix_spawnattr_setbinpref_np
    testl %eax,%eax
    jnz 4f
    cmpq $1,8(%rsp)
    jne 4f
    leaq ACTIONS(%r15),%rdi
    callq _posix_spawn_file_actions_init
    testl %eax,%eax
    jnz 4f
    xorl %ebx,%ebx
1:  movl %ebx,%edi
    movl $1,%esi                  // F_GETFD, including closed stdin
    xorl %eax,%eax
    callq _fcntl
    testl $1,%eax                 // FD_CLOEXEC or invalid
    jnz 2f
    leaq ACTIONS(%r15),%rdi
    movl %ebx,%esi
    callq _posix_spawn_file_actions_addinherit_np
    testl %eax,%eax
    jnz 3f
2:  incl %ebx
    cmpl $3,%ebx
    jb 1b
    xorl %eax,%eax
    jmp 5f
3:  leaq ACTIONS(%r15),%rdi
    callq _posix_spawn_file_actions_destroy
4:  leaq ATTR(%r15),%rdi
    callq _posix_spawnattr_destroy
    movl $-1,%eax
5:  addq $16,%rsp
    popq %rbx
    retq
LspawnClose:
    pushq %rbp
    leaq ACTIONS(%r15),%rdi
    callq _posix_spawn_file_actions_destroy
    popq %rbp
    leaq ATTR(%r15),%rdi
    jmp _posix_spawnattr_destroy

// Use the system toolchain with a fixed environment. The target receives
// the original environment, including the application's own variables.
LspawnCompiler:
    leaq LcompilerEnv(%rip),%r9
Lspawn:
    pushq %rbp
    cmpl $3,_rx_deadline_state(%rip)
    je LspawnError
    movq %r14,%r8
    leaq ATTR(%r15),%rcx
    leaq ACTIONS(%r15),%rdx
    movq (%r14),%rsi
    leaq PID(%r15),%rdi
    callq _posix_spawn
    testl %eax,%eax
    jnz LspawnError
    movl $0,SENT(%r15)
Lwait:
    cmpl $3,_rx_deadline_state(%rip)
    jne 1f
    cmpl $0,SENT(%r15)
    jne 1f
    // This group leader is still our unreaped child. Never use its PID
    // after waitpid has returned success.
    movl PID(%r15),%edi
    cmpl $1,%edi
    jle LspawnError
    negl %edi
    movl $9,%esi
    callq _kill
    movl $1,SENT(%r15)
1:  movl PID(%r15),%edi
    leaq STATUS(%r15),%rsi
    xorl %edx,%edx
    cmpl $0,_rx_deadline_state(%rip)
    setne %dl                     // WNOHANG only with an armed deadline
    callq _waitpid
    testl %eax,%eax
    jg 2f
    js 3f
    movl $1000,%edi
    callq _usleep
    jmp Lwait
2:  movl STATUS(%r15),%eax
    testl $127,%eax
    jnz LspawnError
    movzbl %ah,%eax
    popq %rbp
    retq
3:  callq ___error
    cmpl $4,(%rax)                // EINTR
    je Lwait
LspawnError:
    movl $-1,%eax
    popq %rbp
    retq
