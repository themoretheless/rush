// Optional host support. An explicit build-time location replaces the
// platform defaults. Never search the working directory or accept a name
// from Rush input. Hold one successful handle for the process lifetime.
.const
LzPaths:
#ifdef RUSH_ZSTD_DYLIB
    .asciz RUSH_ZSTD_DYLIB
#else
    .asciz "/usr/lib/libzstd.1.dylib"
    .asciz "/usr/local/opt/zstd/lib/libzstd.1.dylib"
    .asciz "/usr/local/lib/libzstd.1.dylib"
    .asciz "/opt/homebrew/opt/zstd/lib/libzstd.1.dylib"
    .asciz "/opt/local/lib/libzstd.1.dylib"
#endif
    .byte 0
LzNames:
    .asciz "ZSTD_compress"
    .asciz "ZSTD_decompress"
    .asciz "ZSTD_decompressBound"
    .asciz "ZSTD_getFrameContentSize"
    .asciz "ZSTD_isError"
    .byte 0
.zerofill __DATA,__bss,LzOnce,8,3
.zerofill __DATA,__bss,LzHandle,8,3
.zerofill __DATA,__bss,LzSymbols,40,3
#define Z_COMPRESS 0
#define Z_DECOMPRESS 8
#define Z_BOUND 16
#define Z_SIZE 24
#define Z_ERROR 32
.text
// dispatch_once_f publishes the complete function table to every caller.
// RTLD_FIRST restricts symbol lookup to the requested image.
LzLoad:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    leaq LzPaths(%rip),%rbx
    leaq LzSymbols(%rip),%r15
LzOpen:
    cmpb $47,(%rbx)
    jne LzLoadDone
    movq %rbx,%rdi
    movl $0x106,%esi              // RTLD_NOW | RTLD_LOCAL | RTLD_FIRST
    callq _dlopen
    testq %rax,%rax
    jz LzNextPath
    movq %rax,%r12
    leaq LzNames(%rip),%r13
    xorl %r14d,%r14d
LzResolve:
    movq %r12,%rdi
    movq %r13,%rsi
    callq _dlsym
    testq %rax,%rax
    jz LzIncomplete
    movq %rax,(%r15,%r14,8)
    incq %r14
1:  incq %r13
    cmpb $0,-1(%r13)
    jne 1b
    cmpb $0,(%r13)
    jne LzResolve
    movq %r12,LzHandle(%rip)
    jmp LzLoadDone
LzIncomplete:
    movq %r12,%rdi
    callq _dlclose
LzNextPath:
    incq %rbx
    cmpb $0,-1(%rbx)
    jne LzNextPath
    jmp LzOpen
LzLoadDone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// io_zstd(op,src,start,n,dst). 0 = content size, 1 = decode, 2..20 =
// compression levels 1..19, 21 = upper bound. Size hints never determine
// allocation. Writable output remains untouched on a codec failure.
Lzstd:
    testl $RX_GROUP_MASK,ARENA_FEATURES-ARENA_SIZE(%r9)
    jnz Linvalid
    cmpq $21,%rdi
    ja Linvalid
    cmpq %rsi,%r8
    je Linvalid
    SPAN(%rsi,%rdx,%rcx,%rax,Linvalid)
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %r10
    movq %rdi,%rbx
    movq BUF_DATA(%rsi),%r12
    leaq (%r12,%rdx,8),%r12
    movq %rcx,%r13
    movq %r8,%r14
    leaq LzOnce(%rip),%rdi
    xorl %esi,%esi
    leaq LzLoad(%rip),%rdx
    callq _dispatch_once_f
    movq $-2,%rax
    cmpq $0,LzHandle(%rip)
    je LzReturn
    movq %r13,%rdi
    leal -1(%rbx),%eax
    cmpl $19,%eax
    ja 1f
    movq $-22,%rax
    addq (%r14),%rdi
    jc LzReturn
1:  movq (%rsp),%r10
    IO_TEMP
    movq $-12,%rax
    testq %r15,%r15
    jz LzDone
    movq %r15,%rdi
    movq %r12,%rsi
    movq %r13,%rcx
    callq Lnarrow
    movq %r13,%rsi
    testl %ebx,%ebx
    jz LzSize
    cmpl $21,%ebx
    je LzBound
    leaq (%r15,%r13),%rdi
    movq (%r14),%rsi
    movq %r15,%rdx
    movq %r13,%rcx
    decl %ebx
    jz 1f
    movl %ebx,%r8d
    callq *LzSymbols+Z_COMPRESS(%rip)
    jmp 2f
1:  callq *LzSymbols+Z_DECOMPRESS(%rip)
2:  movq %rax,%r12
    movq %rax,%rdi
    callq *LzSymbols+Z_ERROR(%rip)
    testl %eax,%eax
    jnz LzBad
    cmpq (%r14),%r12
    ja LzBad
    movq BUF_DATA(%r14),%rdi
    leaq (%r15,%r13),%rsi
    movq %r12,%rcx
    callq Lwiden
    movq %r12,%rax
    jmp LzDone
LzSize:
    callq *LzSymbols+Z_SIZE(%rip)
    jmp LzHint
LzBound:
    callq *LzSymbols+Z_BOUND(%rip)
LzHint:
    testq %rax,%rax
    jns LzDone
LzBad:
    movq $-22,%rax
LzDone:
    IO_TEMP_DONE
LzReturn:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
