#include "layout.inc"
#include "arena.inc"
.text
// The generated code reserves r10 for the stack floor and r11 for fault
// unwinding. No per-execution state is stored in the program.
.globl _rush_asm_exec
_rush_asm_exec:
    testq %rdi,%rdi
    jz Lbad
    testq %rsi,%rsi
    jz Lbad
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %rbp
    pushq %r14
    movq %rdi,%rbx
    movq %rsi,%r12
    callq _rx_stack_floor
    movq %rax,%r13
    xorl %r14d,%r14d
    testl $2,FEATURES(%rbx)
    jz Lstack
    ACQUIRE_ARENA %r13
    testq %rax,%rax
    jz LarenaError
    movq %rax,%r14
Lstack:
    movq CODE(%rbx),%rdi
    movq %r14,%rsi
    xorl %edx,%edx
    xorl %ecx,%ecx
    movq %r13,%r8
    callq _rx_enter_bounded
    movl RESULT(%rbx),%ecx
    cmpl $TY_STR,%ecx
    jne 2f
    // A checked string is consumed here before its storage disappears.
    testq %rdx,%rdx
    jnz 1f
    movl FEATURES(%rbx),%esi
    testl $RX_CLI,%esi
    jz 3f
    testl $RX_STATUS,%esi
    jnz 4f
    andl $RX_TOOLS,%esi
    movq %rax,%rdi
    callq _rx_print_string
    movl %eax,%edx
1:  movl $TY_CLI_PRINTED,%ecx
    xorl %eax,%eax
    jmp 2f
3:  movl $-1,%edx
4:  // Status accepts integers only. Never return an arena address.
    movl $TY_INT,%ecx
    movq $-1,%rax
2:  movq %rax,RES_VAL_OFF(%r12)
    movq %rcx,RES_TY_OFF(%r12)
    movq SIZE(%rbx),%rcx
    movq %rcx,RES_BYTES_OFF(%r12)
    movq %rdx,RES_OK_OFF(%r12)
    testq %r14,%r14
    jz LexecDone
    testl $RX_METAL,FEATURES(%rbx)
    jz 5f
    movq %r14,%rdi
    callq _rx_metal_finish
5:  RELEASE_ARENA %r14
    jmp LexecDone
LarenaError:
    movq $-1,RES_OK_OFF(%r12)
LexecDone:
    movl RES_OK_OFF(%r12),%eax
    popq %r14
    popq %rbp
    popq %r13
    popq %r12
    popq %rbx
    retq
Lbad:
    movl $-1,%eax
    retq
