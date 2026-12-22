#include "lazy_imports.inc"
// CLI-only launcher. Resolve the installed executable, never argv[0],
// PATH or a dependency path supplied by the Rush source.
.const
Lpkg: .asciz "pkg"
Lcommands: .asciz "add","new","init","run",""
Lself: .asciz "rush"
Lbin: .asciz "/bin/"
Lpaths:
    .asciz "libexec/", "../libexec/rush/", "../libexec/", ""
#define CAP 1024
#define SELF_STAT (2*CAP)
#define TOOL_STAT (SELF_STAT+144)
#define BUFSIZE (TOOL_STAT+144+16)
.text
// rdi = argv. A successful exec never returns. Otherwise normal source
// parsing can proceed with an unmodified argv.
.private_extern _rx_try_tool
_rx_try_tool:
    movq 8(%rdi),%rdx
    testq %rdx,%rdx
    jz Lskip
    cmpb $45,(%rdx)
    je Lskip
    xorl %eax,%eax
1:  movzbl (%rdx,%rax),%ecx
    testl %ecx,%ecx
    jz 2f
    cmpl $47,%ecx
    je Lskip
    cmpl $46,%ecx
    je Lskip
    incq %rax
    cmpq $64,%rax
    jbe 1b
Lskip:
    retq
2:  testq %rax,%rax
    jz Lskip
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $BUFSIZE,%rsp
    leaq 8(%rdi),%r12
    movq %rdx,%rbx
    movq %rdx,%rdi
    leaq Lself(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz Ldone
    // Project commands preserve argv[1] as the package subcommand.
    leaq Lcommands(%rip),%r14
2:  movq %rbx,%rdi
    movq %r14,%rsi
    callq _strcmp
    testl %eax,%eax
    jz 3f
4:  incq %r14
    cmpb $0,-1(%r14)
    jne 4b
    cmpb $0,(%r14)
    jne 2b
    jmp 1f
3:
    subq $8,%r12
    leaq Lpkg(%rip),%rbx
1:  movq %rsp,%rdi
    leaq (BUFSIZE-16)(%rsp),%rsi
    movl $CAP,(%rsi)
    callq __NSGetExecutablePath
    testl %eax,%eax
    jnz Ldone
    movq %rsp,%rdi
    leaq CAP(%rsp),%rsi
    callq _realpath
    testq %rax,%rax
    jz Ldone
    leaq CAP(%rsp),%rdi
    leaq SELF_STAT(%rsp),%rsi
    callq _stat$INODE64
    testl %eax,%eax
    jnz Ldone
    leaq CAP(%rsp),%rdi
    movl $47,%esi
    callq _strrchr
    testq %rax,%rax
    jz Ldone
    leaq 1(%rax),%r13
    leaq SELF_STAT(%rsp),%r14
    subq %r13,%r14
    leaq Lpaths(%rip),%r15
Ltry:
    movq %r13,%rdi
    movq %r15,%rsi
    movq %r14,%rdx
    callq _strlcpy
    cmpq %r14,%rax
    jae Ldone
    leaq 1(%r15,%rax),%r15
    movq %r13,%rdi
    movq %rbx,%rsi
    movq %r14,%rdx
    callq _strlcat
    cmpq %r14,%rax
    jae Ldone
    leaq CAP(%rsp),%rdi
    leaq TOOL_STAT(%rsp),%rsi
    callq _stat$INODE64
    testl %eax,%eax
    jnz Lnext
    movzwl (TOOL_STAT+4)(%rsp),%eax
    andl $0xf000,%eax
    cmpl $0x8000,%eax
    jne Lnext
    movq (TOOL_STAT+8)(%rsp),%rax
    cmpq (SELF_STAT+8)(%rsp),%rax
    jne 1f
    movl TOOL_STAT(%rsp),%eax
    cmpl SELF_STAT(%rsp),%eax
    je Ldone
1:  leaq CAP(%rsp),%rdi
    movq %r12,%rsi
    callq _execv
    jmp Ldone
Lnext:
    // Only installed bin/rush may search sibling installation directories.
    // In particular build/x86_64/rush cannot pick up build/libexec/pkg.
    cmpb $0,(%r15)
    je Ldone
    cmpq $(CAP-5),%r14
    ja Ldone
    leaq -5(%r13),%rdi
    leaq Lbin(%rip),%rsi
    movl $5,%edx
    callq _memcmp
    testl %eax,%eax
    jz Ltry
Ldone:
    addq $BUFSIZE,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
