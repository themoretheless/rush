#include "layout.inc"
// The public callback consumes packed bytes; JIT strings use widened slots.
// Each invocation owns its argument storage so calls can nest.
.zerofill __DATA,__bss,Lhandler,8,3
.const
.p2align 3
Linput: .asciz "RUSH_CODE_INPUT"
Lmock: .asciz "RUSH_TOOL_MOCK"
.p2align 3
LmissingHost: .quad LmessageEnd-Lmessage
Lmessage: .ascii "{\"error\":\"no_tool_host\"}"
LmessageEnd:
.text
#define IO_PACK_ONLY
#include "io_scratch.inc"
#undef IO_PACK_ONLY
.globl _rush_code_mode_set_handler
_rush_code_mode_set_handler:
    xchgq %rdi,Lhandler(%rip)
    retq

.private_extern _rx_call_tool
_rx_call_tool:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r15
    testq %rdi,%rdi
    jz LinputValue
    movq Lhandler(%rip),%rbx
    testq %rbx,%rbx
    jz LnoHandler
    movq %rdi,%r12
    movq %rsi,%r13
    movq (%rdi),%rdi
    addq (%rsi),%rdi
    jc LallocError
    // Leave the callback another 48 KiB beyond the JIT's stack guard.
    // Nested calls take a distinct span. No shared arena is rewound.
    addq $49152,%r10
    IO_TEMP
    testq %r15,%r15
    jz LallocError
    movq %r15,%rdi
    movq (%r12),%rcx
    leaq 8(%r12),%rsi
    callq Lnarrow
    addq (%r12),%rdi
    movq (%r13),%rcx
    leaq 8(%r13),%rsi
    callq Lnarrow
    movq %rdi,%rdx
    movq %r15,%rdi
    movq (%r12),%rsi
    movq (%r13),%rcx
    callq *%rbx
    // For an empty second argument its start is the one-past address.
    // Neither argument may be returned as a borrowed response.
    movq %rax,%rcx
    subq %r15,%rcx
    movq (%r12),%rdx
    addq (%r13),%rdx
    cmpq %rdx,%rcx
    ja 1f
    xorl %eax,%eax
1:  IO_TEMP_DONE
    testq %rax,%rax
    jz Lempty
    cmpq $(ARENA_OBJECT_LIMIT/8),(%rax)
    jae Lempty
Lspan:
    leaq 8(%rax),%rdx
    movq (%rax),%rax
    jmp Lret
LinputValue:
    leaq Linput(%rip),%rdi
    callq _getenv
    testq %rax,%rax
    jz Lempty
    jmp Lenv
LnoHandler:
    leaq Lmock(%rip),%rdi
    callq _getenv
    testq %rax,%rax
    jnz Lenv
    leaq LmissingHost(%rip),%rax
    jmp Lspan
Lenv:
    movq %rax,%rbx
    movq %rax,%rdi
    callq _strlen
    movq %rbx,%rdx
    jmp Lret
LallocError:
    movq $-1,%rax
    jmp Lret
Lempty:
    xorl %eax,%eax
    xorl %edx,%edx
Lret:
    popq %r15
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
