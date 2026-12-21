// Darwin CommonCrypto handles the entire digest operation. The larger of
// CCHmacContext (96 uint32_t) and CC_SHA256_CTX fits in 384 aligned bytes.
// Only the HMAC key must be contiguous. Gather messages in 1 KiB chunks
// from widened Rush slots, even for a very large or unaligned slice.
#define DIGEST_CTX 384
#define DIGEST_SIZE 32
#define DIGEST_BLOCK 1024
#define DIGEST_BYTES (DIGEST_CTX+DIGEST_SIZE)
#define DIGEST_KEYLEN (DIGEST_BYTES+DIGEST_BLOCK)
#define DIGEST_FRAME (DIGEST_KEYLEN+8)
.text
Lsha256:
    cmpq %rdi,%rcx
    je Linvalid
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    movl %edx,%eax
    cmpq %rax,%rdx                // ARM64 rejects CC_LONG truncation.
    jne Linvalid
    movq %rcx,%r8
    movq %rdx,%rcx
    movq BUF_DATA(%rdi),%rdx
    leaq (%rdx,%rsi,8),%rdx
    xorl %edi,%edi                // No HMAC key.
    jmp Ldigest
Lhmac256:
    cmpq %rdi,%r8
    je Linvalid
    cmpq %rdx,%r8
    je Linvalid
    cmpq (%rdi),%rsi
    ja Linvalid
    cmpq (%rdx),%rcx
    ja Linvalid
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rdx),%rdx
Ldigest:
    cmpq $DIGEST_SIZE,(%r8)
    jb Linvalid
    // Match ARM64's execution-wide guard, including before the first
    // spawn and after the last join. A worker counter alone is transient.
    testl $RX_GROUP_MASK,ARENA_FEATURES-ARENA_SIZE(%r9)
    jnz Linvalid
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $DIGEST_FRAME,%rsp
    movq %rdx,%rbx
    movq %rcx,%r12
    movq BUF_DATA(%r8),%r13
    movq %rdi,%r14
    testq %r14,%r14
    jz LshaInit

    movq %rsi,DIGEST_KEYLEN(%rsp)
    movq %rsi,%rdi
    IO_TEMP
    testq %r15,%r15
    jz LdigestNoMemory
    movq %r15,%rdi
    movq %r14,%rsi
    movq DIGEST_KEYLEN(%rbp),%rcx
    callq Lnarrow
    movq %rbp,%rdi
    movl $2,%esi                  // kCCHmacAlgSHA256
    movq %r15,%rdx
    movq DIGEST_KEYLEN(%rbp),%rcx
    callq _CCHmacInit
    movq %r15,%rdi
    movq DIGEST_KEYLEN(%rbp),%rcx
    xorl %eax,%eax
    rep stosb
    IO_TEMP_DONE
    jmp LdigestNext
LshaInit:
    movq %rsp,%rdi
    callq _CC_SHA256_Init
    testl %eax,%eax
    jz LdigestBad
LdigestNext:
    testq %r12,%r12
    jz LdigestFinal
    movl $DIGEST_BLOCK,%r15d
    cmpq %r15,%r12
    cmovbq %r12,%r15
    leaq DIGEST_BYTES(%rsp),%rdi
    movq %rbx,%rsi
    movq %r15,%rcx
    callq Lnarrow
    leaq (%rbx,%r15,8),%rbx
    subq %r15,%r12
    movq %rsp,%rdi
    leaq DIGEST_BYTES(%rsp),%rsi
    movq %r15,%rdx
    testq %r14,%r14
    jz 1f
    callq _CCHmacUpdate
    jmp LdigestNext
1:  callq _CC_SHA256_Update
    testl %eax,%eax
    jnz LdigestNext
    jmp LdigestBad
LdigestFinal:
    testq %r14,%r14
    jz 1f
    movq %rsp,%rdi
    leaq DIGEST_CTX(%rsp),%rsi
    callq _CCHmacFinal
    jmp 2f
1:  leaq DIGEST_CTX(%rsp),%rdi
    movq %rsp,%rsi
    callq _CC_SHA256_Final
    testl %eax,%eax
    jz LdigestBad
2:  movq %r13,%rdi
    leaq DIGEST_CTX(%rsp),%rsi
    movl $DIGEST_SIZE,%ecx
    callq Lwiden
    xorl %r15d,%r15d
    jmp LdigestDone
LdigestNoMemory:
    movq $-12,%r15
    jmp LdigestDone
LdigestBad:
    movq $-22,%r15
LdigestDone:
    // Clear the context, packed input and result before releasing the frame.
    movq %rsp,%rdi
    movl $(DIGEST_FRAME/8),%ecx
    xorl %eax,%eax
    rep stosq
    movq %r15,%rax
    addq $DIGEST_FRAME,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
