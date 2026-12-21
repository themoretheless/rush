#include "layout.inc"
// Compile with the target's own type checker and emitter. This path does
// not build an x86 JIT image, link a host runtime, or execute user code.
.text
.private_extern _rx_arm64_cli
_rx_arm64_cli:
    cmpq $MAX_SOURCE,%rsi
    ja Lbad
    pushq %rbx
    pushq %rcx
    pushq %r8
    subq $16,%rsp
    movq %r9,(%rsp)
    movl %edx,%ebx
    andl $(2|4|8|16|RX_TOOLS|8192),%edx
    testl $RX_REPORT_JSON,%ebx
    jz 1f
    orl $64,%edx
1:  testl $16,%ebx
    jnz 2f
    orl $32,%edx
2:  callq _rx_arm64_request
    movq (%rsp),%rcx
    addq $16,%rsp
    popq %rsi
    popq %rdi
    testl $24,%ebx
    jnz 3f
    movl _rx_workers(%rip),%edx
    popq %rbx
    jmp _rx_arm64_run
3:  xorl %edi,%edi
    testl $8,%ebx
    jz 4f
    movq ___stdoutp@GOTPCREL(%rip),%rdi
    movq (%rdi),%rdi
4:  callq _rx_arm64_emit
    xorl $1,%eax
    popq %rbx
    retq
Lbad:
    movl $1,%eax
    retq
