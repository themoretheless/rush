// Darwin descriptor ABI. Preserve negative errno and short reads/writes,
// retrying only interrupted open and transfer calls.
Lresult32:
    cltq
Lresult:
    cmpq $-1,%rax
    jne 1f
    pushq %rbp
    callq ___error
    popq %rbp
    movl (%rax),%eax
    negq %rax
1:  retq

#define CHECK_FD cmpq $0x7fffffff,%rdi ; ja Linvalid
Lclose:
    CHECK_FD
    pushq %rbp
    callq _close
    popq %rbp
    jmp Lresult32
LsyncFile:
    CHECK_FD
    pushq %rbp
    callq _fsync
    popq %rbp
    jmp Lresult32
Ltruncate:
    CHECK_FD
    testq %rsi,%rsi
    js Linvalid
    pushq %rbp
    callq _ftruncate
    popq %rbp
    jmp Lresult32
Lseek:
    CHECK_FD
    cmpq $2,%rdx
    ja Linvalid
    pushq %rbp
    callq _lseek
    popq %rbp
    jmp Lresult
.const
// O_CLOEXEC | O_NOFOLLOW plus Darwin mode-specific flags matching ARM64.
#define OPEN_BASE 0x01000100
#define CREATE_RW 0x0202
#define EXCLUSIVE 0x0800
#define LOCK_NB 0x0024
#define SHARED_NB 0x0014
#define DIRECTORY 0x00100000
.p2align 2
LopenFlags:
    .long OPEN_BASE
    .long OPEN_BASE | CREATE_RW | LOCK_NB
    .long OPEN_BASE | CREATE_RW | EXCLUSIVE
    .long OPEN_BASE | SHARED_NB
    .long OPEN_BASE | DIRECTORY
    .long OPEN_BASE | CREATE_RW
    .long OPEN_BASE | LOCK_NB
.text
Lopen:
    cmpq $6,%rsi
    ja Linvalid
    leaq LopenFlags(%rip),%rax
    movl (%rax,%rsi,4),%eax
    pushq %rax
    subq $1024,%rsp
    movq %rsp,%rsi
    callq Lpath
    testq %rax,%rax
    jne 2f
1:  movq %rsp,%rdi
    movl 1024(%rsp),%esi
    movl $0600,%edx
    xorl %eax,%eax
    callq _open
    callq Lresult32
    cmpq $-4,%rax
    je 1b
2:  addq $1032,%rsp
    retq
Lmkdir:
    movq _mkdir@GOTPCREL(%rip),%rax
    jmp LpathCall
Lrmdir:
    movq _rmdir@GOTPCREL(%rip),%rax
    jmp LpathCall
Lunlink:
    movq _unlink@GOTPCREL(%rip),%rax
LpathCall:
    pushq %rax
    subq $1024,%rsp
    movq %rsp,%rsi
    callq Lpath
    testq %rax,%rax
    jne 1f
    movq %rsp,%rdi
    movl $0700,%esi
    callq *1024(%rsp)
    callq Lresult32
1:  addq $1032,%rsp
    retq
Lrename:
    pushq %rsi
    subq $2048,%rsp
    movq %rsp,%rsi
    callq Lpath
    testq %rax,%rax
    jne 1f
    movq 2048(%rsp),%rdi
    leaq 1024(%rsp),%rsi
    callq Lpath
    testq %rax,%rax
    jne 1f
    movq %rsp,%rdi
    leaq 1024(%rsp),%rsi
    callq _rename
    callq Lresult32
1:  addq $2056,%rsp
    retq

// Read directly into the destination. Expand only the returned prefix.
Lpread:
    testq %r8,%r8
    js Linvalid
    movq _pread@GOTPCREL(%rip),%rax
    jmp Lread
LreadFd:
    movq _read@GOTPCREL(%rip),%rax
Lread:
    CHECK_FD
    SPAN(%rsi,%rdx,%rcx,%r11,Linvalid)
    movq BUF_DATA(%rsi),%rsi
    leaq (%rsi,%rdx,8),%rsi
    pushq %rdi
    pushq %rsi
    pushq %rcx
    pushq %r8
    pushq %rax
1:  movq 32(%rsp),%rdi
    movq 24(%rsp),%rsi
    movq 16(%rsp),%rdx
    movq 8(%rsp),%rcx
    callq *(%rsp)
    callq Lresult
    cmpq $-4,%rax
    je 1b
    testq %rax,%rax
    jle 2f
    movq %rax,%rcx
    movq 24(%rsp),%rdi
    movq %rdi,%rsi
    callq Lwiden
2:  addq $40,%rsp
    retq
Lrandom:
    SPAN(%rdi,%rsi,%rdx,%rcx,Linvalid)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq %rdx,%rsi
    pushq %rbp
    pushq %rdi
    pushq %rdx
    callq _arc4random_buf
    popq %rcx
    popq %rdi
    popq %rbp
    movq %rdi,%rsi
    xorl %eax,%eax
    jmp Lwiden

// Never mutate a shared write source. Retry only EINTR.
LwriteFd:
    CHECK_FD
    SPAN(%rsi,%rdx,%rcx,%r11,Linvalid)
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%r12
    movq BUF_DATA(%rsi),%rsi
    leaq (%rsi,%rdx,8),%r13
    movq %rcx,%r14
    movq %rcx,%rdi
    IO_TEMP
    movq $-12,%rax
    testq %r15,%r15
    jz 2f
    movq %r15,%rdi
    movq %r13,%rsi
    movq %r14,%rcx
    callq Lnarrow
1:  movq %r12,%rdi
    movq %r15,%rsi
    movq %r14,%rdx
    callq _write
    callq Lresult
    cmpq $-4,%rax
    je 1b
2:  IO_TEMP_DONE
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    retq
