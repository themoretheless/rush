// A request is single-use and private to the CLI. The launcher may open
// its own stream, but all three modes use the same native AOT entry.
.set workspace,1073741824
.zerofill __DATA,__bss,Lstream,8,3
.zerofill __DATA,__bss,Lrequest,24,3
.const
LcheckFailed: .ascii "rush-asm: compilation failed\n"
LcheckEnd:
Laborted: .ascii "rush: ARM64 compiler workspace or operation unavailable\n"
LabortedEnd:
.text
.private_extern _rx_arm64_request
_rx_arm64_request:
    movq %rdi,Lrequest(%rip)
    movq %rsi,Lrequest+8(%rip)
    movl %edx,Lrequest+16(%rip)
    retq

.private_extern _rx_arm64_emit
_rx_arm64_emit:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $1536,%rsp
    movq %rsp,%r15
    movq %rdi,Lstream(%rip)
    movq %r15,%rdi
    movl $192,%ecx
    xorl %eax,%eax
    rep stosq
    xorl %edi,%edi
    movl $workspace,%esi
    movl $3,%edx
    movl $0x1002,%ecx
    movq $-1,%r8
    xorl %r9d,%r9d
    callq _mmap
    cmpq $-1,%rax
    je LnoMap
    movq %rax,%rbx
    movq %rax,256(%r15)
    addq $workspace,%rax
    movq %rax,264(%r15)
    movq Lrequest(%rip),%rax
    movq %rax,(%r15)
    movq Lrequest+8(%rip),%rax
    movq %rax,8(%r15)
    movl Lrequest+16(%rip),%eax
    movq %rax,16(%r15)
    A_bl Lhost_rush_asm_emit
    movl (%r15),%r14d
    testl %r14d,%r14d
    jnz Lrelease
    testl $16,Lrequest+16(%rip)
    jz Lrelease
    testl $64,Lrequest+16(%rip)
    jnz Lrelease
    movl $2,%edi
    leaq LcheckFailed(%rip),%rsi
    movl $(LcheckEnd-LcheckFailed),%edx
    callq _write
    jmp Lrelease
Labort:
    movq %r15,%rsp
    movl $2,%edi
    leaq Laborted(%rip),%rsi
    movl $(LabortedEnd-Laborted),%edx
    callq _write
    xorl %r14d,%r14d
Lrelease:
    movq 256(%r15),%rdi
    movl $workspace,%esi
    callq _munmap
    movl %r14d,%eax
    jmp Ldone
LnoMap:
    xorl %eax,%eax
Ldone:
    addq $1536,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
