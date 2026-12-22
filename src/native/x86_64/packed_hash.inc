// Packed CRC32C uses the same reflected steps as the JIT's checksum.inc.
// A cold CPUID selects the SSE4.2 path, with the nibble table on older
// CPUs. Concurrent first calls can only store the same aligned word.
.zerofill __DATA,__bss,LpackedCrcMode,4,2
.const
.p2align 4
LpackedNibbles:
#include "checksum_table.inc"
.text
LpackedCrcProbe:
    movl LpackedCrcMode(%rip),%eax
    testl %eax,%eax
    jnz 1f
    movl $1,%eax
#ifndef RUSH_TEST_PORTABLE_CRC
    pushq %rbx
    pushq %rcx
    pushq %rdx
    cpuid
    btl $20,%ecx
    movl $1,%eax
    adcl $0,%eax
    popq %rdx
    popq %rcx
    popq %rbx
#endif
    movl %eax,LpackedCrcMode(%rip)
1:  retq

// Fold the low nibble of the pending word. rax holds word XOR crc.
.macro PACKED_CRC_STEP
    movl %eax,%r10d
    andl $(15),%r10d
    shrq $(4),%rax
    movl (%r11,%r10,4),%r10d
    xorq %r10,%rax
.endm
LpackedCrcWord:
    leaq LpackedNibbles(%rip),%r11
    .rept 16
    PACKED_CRC_STEP
    .endr
    retq

.globl _rush_asm_u8_hash
_rush_asm_u8_hash:
    CHECK(%rdi,1,LpackedZero)
    SPAN(%rdi,%rsi,%rdx,%rax,LpackedZero)
    addq BUF_DATA_OFF(%rdi),%rsi
    movq %rsi,%rdi
    movq %rdx,%rsi
    jmp LpackedHash

.globl _rush_asm_str_hash
_rush_asm_str_hash:
    testq %rdi,%rdi
    jle LpackedZero
    movq STR_LEN_OFF(%rdi),%rsi
    addq $STR_DATA_OFF,%rdi

.globl _rush_crc32_hash
_rush_crc32_hash:
    testq %rsi,%rsi
    js LpackedZero
    jz LpackedHash
    testq %rdi,%rdi
    jle LpackedZero
    movq %rdi,%rax
    addq %rsi,%rax
    jo LpackedZero

// Prefix the length mixed with a fixed word. Replicate the final
// complemented CRC into both halves of the result.
LpackedHash:
    callq LpackedCrcProbe
    movl $0x9e3779b9,%edx
    xorq %rsi,%rdx
    cmpl $2,%eax
    movl $-1,%eax
    jne LpackedHashSlow
    crc32q %rdx,%rax
1:  cmpq $8,%rsi
    jb 2f
    crc32q (%rdi),%rax
    addq $8,%rdi
    subq $8,%rsi
    jmp 1b
2:  testq %rsi,%rsi
    jz LpackedHashDone
3:  crc32b (%rdi),%eax
    incq %rdi
    decq %rsi
    jnz 3b
    jmp LpackedHashDone
LpackedHashSlow:
    xorq %rdx,%rax
1:  callq LpackedCrcWord
    cmpq $8,%rsi
    jb 2f
    xorq (%rdi),%rax
    addq $8,%rdi
    subq $8,%rsi
    jmp 1b
2:  testq %rsi,%rsi
    jz LpackedHashDone
3:  xorb (%rdi),%al
    PACKED_CRC_STEP
    PACKED_CRC_STEP
    incq %rdi
    decq %rsi
    jnz 3b
LpackedHashDone:
    notl %eax
    movl %eax,%edx
    shlq $32,%rdx
    orq %rdx,%rax
    retq
