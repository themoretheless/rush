LargcFn:
    movq Largc(%rip),%rax
    retq
Larg:
    cmpq Largc(%rip),%rdi
    jae Lempty
    movq Largv(%rip),%rax
    movq (%rax,%rdi,8),%rdi
    jmp LcString
LsourceFn:
    movq Lsource(%rip),%rdi
LcString:
    testq %rdi,%rdi
    jz Lempty
    pushq %rdi
    callq _strlen
    popq %rdx
    movl $1,%ecx
    retq
Lstring:
    SPAN(%rdi,%rsi,%rdx,%rax,Lempty)
    movq %rdx,%rax
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdx
    movl $8,%ecx
    retq
Lempty:
    xorl %eax,%eax
    retq
// Convert a checked Rush string into a stack-resident Darwin path. Empty,
// embedded-NUL and overlong paths cannot reach libc or access a prefix.
Lpath:
    movq (%rdi),%rax
    cmpq $1024,%rax
    jae Linvalid
LpackName:
    testq %rax,%rax
    jz Linvalid
    movb $0,(%rsi,%rax)
1:  movb (%rdi,%rax,8),%dl
    testb %dl,%dl
    jz Linvalid
    movb %dl,-1(%rsi,%rax)
    decq %rax
    jne 1b
    retq
Lenv:
    xorl %ecx,%ecx
Lrealpath:
    pushq %rcx
    subq $1024,%rsp
    movq %rsp,%rsi
    callq Lpath
    testq %rax,%rax
    jnz 3f
    movq %rsp,%rdi
    movq 1024(%rsp),%rsi
    testq %rsi,%rsi
    jz 1f
    callq _realpath
    jmp 2f
1:  callq _getenv
2:  movq %rax,%rdi
    addq $1032,%rsp
    jmp LcString
3:  addq $1032,%rsp
    jmp Lempty
