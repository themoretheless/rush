// Darwin x86_64 uses explicit $INODE64 symbols for 64-bit inodes.
// Match ARM64's lstat selectors, including the final symlink itself.
#define STAT_MODE 4
#define STAT_INO 8
#define STAT_MTIME 48
#define STAT_SIZE 96
#define STAT_BYTES 144
Lstat:
    cmpq $3,%rsi
    ja Linvalid
    pushq %rsi
    subq $(1024+STAT_BYTES),%rsp
    leaq STAT_BYTES(%rsp),%rsi
    callq Lpath
    testq %rax,%rax
    jnz 4f
    leaq STAT_BYTES(%rsp),%rdi
    movq %rsp,%rsi
    callq _rush_lazy_lstat
    testl %eax,%eax
    jz 1f
    callq Lresult32
    jmp 4f
1:  movl (STAT_BYTES+1024)(%rsp),%ecx
    movq STAT_SIZE(%rsp),%rax
    jecxz 4f
    movzwl STAT_MODE(%rsp),%eax
    decl %ecx
    je 4f
    movq STAT_MTIME(%rsp),%rax
    decl %ecx
    je 4f
    movq STAT_INO(%rsp),%rax
4:  addq $(STAT_BYTES+1032),%rsp
    retq

// Records are [type byte, name bytes, NUL]. Write only complete entries
// and skip self/parent. fdopendir owns the descriptor on success.
#define DIR_RECLEN 16
#define DIR_NAMELEN 18
#define DIR_TYPE 20
#define DIR_NAME 21
Llistdir:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq (%rsi),%r13
    movq BUF_DATA(%rsi),%r12
    movl $4,%esi
    callq Lopen
    testq %rax,%rax
    js LdirReturn
    movq %rax,%rbx
    movq %rax,%rdi
    callq _rush_lazy_fdopendir
    testq %rax,%rax
    jnz 1f
    movq $-1,%rax
    callq Lresult
    movq %rax,%r14
    movq %rbx,%rdi
    callq _close
    movq %r14,%rax
    jmp LdirReturn
1:  movq %rax,%rbx
    xorl %r14d,%r14d
    callq ___error
    movq %rax,%r15
LdirNext:
    movl $0,(%r15)
    movq %rbx,%rdi
    callq _rush_lazy_readdir
    testq %rax,%rax
    jz LdirEnd
    movzwl DIR_NAMELEN(%rax),%ecx
    movzwl DIR_RECLEN(%rax),%edx
    leal (DIR_NAME+1)(%rcx),%esi
    cmpl %esi,%edx
    jb LdirCorrupt
    cmpb $46,DIR_NAME(%rax)
    jne 1f
    cmpl $1,%ecx
    je LdirNext
    cmpl $2,%ecx
    jne 1f
    cmpb $46,(DIR_NAME+1)(%rax)
    je LdirNext
1:  leaq 2(%r14,%rcx),%rdx
    cmpq %r13,%rdx
    ja LdirFull
    leaq (%r12,%r14,8),%rdi
    movq %rdx,%r14
    movzbl DIR_TYPE(%rax),%edx
    movq %rdx,(%rdi)
    addq $8,%rdi
    leaq DIR_NAME(%rax),%rsi
    jrcxz 3f
2:  movzbl (%rsi),%eax
    stosq
    incq %rsi
    decq %rcx
    jnz 2b
3:  movq $0,(%rdi)
    jmp LdirNext
LdirCorrupt:
    movq $-5,%r14
    jmp LdirClose
LdirFull:
    movq $-34,%r14
    jmp LdirClose
LdirEnd:
    movl (%r15),%eax
    negq %rax
    cmovnzq %rax,%r14
LdirClose:
    movq %rbx,%rdi
    callq _closedir
    callq Lresult32
    testq %rax,%rax
    cmovzq %r14,%rax
LdirReturn:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
