    leaq 4f(%rip),%r8
    xorq %rdx,%rax
    movl $16,%edx
1:  movl %eax,%esi
    andl $15,%esi
    shrq $4,%rax
    movl (%r8,%rsi,4),%esi
    xorq %rsi,%rax
    decl %edx
    jnz 1b
    testq %rdi,%rdi
    jnz 2f
    retq
2:  testq %rcx,%rcx
    jz 3f
1:  xorb (%rdi),%al
    addq $8,%rdi
    .rept 2
    movl %eax,%esi
    andl $(15),%esi
    shrl $(4),%eax
    xorl (%r8,%rsi,4),%eax
    .endr
    decq %rcx
    jnz 1b
3:  notl %eax
    movl %eax,%edx
    shlq $32,%rdx
    orq %rdx,%rax
    retq
4:
#include "checksum_table.inc"
