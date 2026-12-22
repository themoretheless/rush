#include "layout.inc"
// Standalone Darwin entry. The linker supplies immutable code and data.
// Only the executor, its runtime dependencies and the printer are needed.
.zerofill __DATA,__bss,Laot_path,1024,3
.zerofill __DATA,__bss,Laot_source,1024,3
.text
.globl _main
_main:
    pushq %rbp
    movq %rsp,%rbp
    subq $32,%rsp
    movl _rush_aot_program+28(%rip),%eax
    leal -1(%rax),%ecx
    cmpl $(RUSH_MAX_WORKERS-1),%ecx
    ja Lerror
    movl %eax,_rx_workers(%rip)
    pushq %rdi
    pushq %rsi
    callq _rx_fma_state         // loops choose their version by it
    popq %rsi
    popq %rdi
    // Match the ARM64 startup even when invoked via PATH or a symlink.
    // Use process-owned storage for the canonical executable name.
    movl %edi,8(%rsp)
    movq %rsi,16(%rsp)
    movl $1024,(%rsp)
    leaq Laot_path(%rip),%rdi
    movq %rsp,%rsi
    callq __NSGetExecutablePath
    testl %eax,%eax
    jnz 1f
    leaq Laot_path(%rip),%rdi
    leaq Laot_source(%rip),%rsi
    callq _realpath
    testq %rax,%rax
    jnz 2f
1:  movq 16(%rsp),%rsi
    movq (%rsi),%rax
2:  movq %rax,%rdx
    movl 8(%rsp),%edi
    movq 16(%rsp),%rsi
    addq $8,%rsi
    decl %edi
    callq _rx_io_args
    leaq _rush_aot_program(%rip),%rdi
    movq %rsp,%rsi
    callq _rush_asm_exec
    testl %eax,%eax
    jne Lerror
    cmpl $TY_CLI_PRINTED,RES_TY_OFF(%rsp)
    je Ldone
    movq RES_VAL_OFF(%rsp),%rax
    cmpl $0,_rush_aot_program+24(%rip)
    jne Lstatus
    movl RES_TY_OFF(%rsp),%edx
    testl $RX_TOOLS,_rush_aot_program+FEATURES(%rip)
    jz 1f
    callq _rush_print_json_scalar
    jmp Ldone
1:  callq _rush_print_scalar
    jmp Ldone
Lstatus:
    cmpq $255,%rax
    jbe Ldone
Lerror:
    movl $1,%eax
Ldone:
    leave
    retq
