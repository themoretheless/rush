// SSE2 is part of the x86_64 ABI. A new local arena starts on a
// 16-byte boundary and both arena extents are whole blocks.
#if (ARENA_DATA % 8) || (ARENA_DATA > LOCAL_SIZE) || (LOCAL_SIZE % ZERO_BLOCK) || (LOCAL_EXTENT % ZERO_BLOCK)
#error Native stack arenas need a cell-aligned header and whole zeroing blocks
#endif
.macro CLEAR_BLOCK dest
    .irp off,0,16,32,48,64,80,96,112
    movdqa %xmm0,\off(\dest)
    .endr
    addq $ZERO_BLOCK,\dest
.endm

// A Metal program always uses a mapped arena. Reserve one zero-length
// descriptor before guest allocations. The zeroed header is immutable to
// checked spans and remains valid even if a later reservation fails.
.macro INIT_METAL_EMPTY base
    testl $RX_METAL,FEATURES(%rbx)
    jz 99f
    leaq ARENA_DATA-BUF_DATA+8(\base),%rcx
    movq %rcx,ARENA_DATA(\base)
    movq %rcx,(\base)
99:
.endm

.macro LOCAL_ARENA_BYTES
    // AOT word 24 is a status flag (0 or 1), not a JIT size.
    movl RX_PAYLOAD(%rbx),%edi
    leal -ZERO_BLOCK(%rdi),%eax
    cmpl $(LOCAL_EXTENT-ZERO_BLOCK),%eax
    ja 91f
    testl $(ZERO_BLOCK-1),%edi
    jz 92f
91: movl $(LOCAL_SIZE),%edi
    testl $(RX_EXTENDED),FEATURES(%rbx)
    jz 92f
    movl $(LOCAL_EXTENT),%edi
92:
.endm

// Both execution paths pin the program in rbx and the calling thread's
// stack floor in r13. Never query it again while acquiring the arena.
.macro ACQUIRE_ARENA floor
    testl $RX_LOCAL,FEATURES(%rbx)
    jz 96f
    LOCAL_ARENA_BYTES
    movq %rsp,%rcx
    subq %rdi,%rcx
    cmpq \floor,%rcx
    jb 96f
    movq %rsp,%rdx
    movq %rcx,%rsp
    // Clear every byte, including padding and the session header.
    pxor %xmm0,%xmm0
94: CLEAR_BLOCK %rcx
    cmpq %rdx,%rcx
    jb 94b
    movq %rsp,%rax
    leaq ARENA_DATA(%rax),%rcx
    movq %rcx,(%rax)
    movq %rdx,ARENA_BOUND(%rax)
    jmp 97f
96: callq _rx_arena
    testq %rax,%rax
    jz 98f
    INIT_METAL_EMPTY %rax
97: movl FEATURES(%rbx),%ecx
    movl %ecx,ARENA_FEATURES(%rax)
98:
.endm
.macro RELEASE_ARENA reg
    cmpq %rsp,\reg
    jne 96f
    LOCAL_ARENA_BYTES
    addq %rdi,%rsp
    jmp 97f
96: movq \reg,%rdi
    movl $(ARENA_SIZE),%esi
    callq _munmap
97:
.endm

// Local storage belongs to this batch. Keep its header, clear the first
// partial block, then round the dirty prefix up within the stack arena.
// The mapped path may own leases and clears exactly its used cells.
.macro RESET_ARENA base
    movl $0,ARENA_IO(\base)
    leaq ARENA_DATA(\base),%rdi
    movq (\base),%rcx
    movq %rdi,(\base)
    cmpq %rsp,\base
    jne 96f
    pxor %xmm0,%xmm0
    .rept ((-ARENA_DATA)&(ZERO_BLOCK-1))/8
    movq %xmm0,(%rdi)
    leaq 8(%rdi),%rdi
    .endr
94: cmpq %rcx,%rdi
    jae 97f
    CLEAR_BLOCK %rdi
    jmp 94b
96: subq %rdi,%rcx
    shrq $3,%rcx
    xorl %eax,%eax
    rep stosq
    INIT_METAL_EMPTY \base
97:
.endm
