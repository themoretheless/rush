#include "lazy_imports.inc"
// A process-wide deadline is only installed by the standalone CLI.
.const
Ltimeout: .ascii "{\"ok\":false,\"error\":\"timeout\"}\n"
Lend:
.text
// 0 inactive, 1 armed, 2 owned by a launcher, 3 cleanup requested.
// Only the CLI thread installs or hands off the process interval timer.
.private_extern _rx_deadline_state
.zerofill __DATA,__bss,_rx_deadline_state,4,2
Lalarm:
    cmpl $2,_rx_deadline_state(%rip)
    jne _rx_timeout_exit
    movl $3,_rx_deadline_state(%rip)
    retq
.private_extern _rx_timeout_exit
_rx_timeout_exit:
    pushq %rbp
    movl $2,%edi
    leaq Ltimeout(%rip),%rsi
    movl $(Lend-Ltimeout),%edx
    callq _write
    movl $124,%edi
    callq __exit
    ud2

.private_extern _rx_timeout
_rx_timeout:
    pushq %rbx
    movl %edi,%ebx
    movl $14,%edi
    leaq Lalarm(%rip),%rsi
    callq _signal
    cmpq $-1,%rax
    je 1f
    subq $32,%rsp
    xorps %xmm0,%xmm0
    movaps %xmm0,(%rsp)
    movl %ebx,%eax
    xorl %edx,%edx
    movl $1000,%ecx
    divl %ecx
    imull %ecx,%edx
    movq %rax,16(%rsp)
    movq %rdx,24(%rsp)
    movq %rsp,%rsi
    xorl %edi,%edi
    xorl %edx,%edx
    movl $1,_rx_deadline_state(%rip)
    callq _setitimer
    addq $32,%rsp
1:  popq %rbx
    retq
