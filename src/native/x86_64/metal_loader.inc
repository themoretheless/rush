// Resolve against system images only. All pointers become immutable after
// dispatch_once_f returns, including when an optional framework is absent.
.const
LmtObjcPath: .asciz "/usr/lib/libobjc.A.dylib"
LmtFoundationPath: .asciz "/System/Library/Frameworks/Foundation.framework/Foundation"
LmtMetalPath: .asciz "/System/Library/Frameworks/Metal.framework/Metal"
LmtStringClass: .asciz "NSString"
LmtOptionsClass: .asciz "MTLCompileOptions"
LmtStrings: .byte 0
.zerofill __DATA,__bss,LmtOnce,8,3
.zerofill __DATA,__bss,LmtReady,8,3
.zerofill __DATA,__bss,LmtGeneration,8,3
#define MT_ENTRY(key,spelling) \
    .section __TEXT,__cstring,cstring_literals ; LmtName_ ## key: .asciz spelling ; \
    .zerofill __DATA,__bss,LmtPtr_ ## key,8,3 ; \
    .section __DATA_CONST,__const ; .quad LmtName_ ## key,LmtPtr_ ## key
#define MT_SYMBOL(symbol) MT_ENTRY(symbol,#symbol)
#define MT_CALL(symbol) callq *LmtPtr_ ## symbol(%rip)
#define MT_SEND(key) movq LmtPtr_ ## key(%rip),%rsi ; MT_CALL(objc_msgSend)
.section __DATA_CONST,__const
.p2align 3
LmtObjcSymbols:
    MT_SYMBOL(sel_registerName)
    MT_SYMBOL(objc_getClass)
    MT_SYMBOL(objc_msgSend)
    MT_SYMBOL(objc_release)
    MT_SYMBOL(objc_retain)
    MT_SYMBOL(objc_autoreleasePoolPush)
    MT_SYMBOL(objc_autoreleasePoolPop)
    .quad 0
LmtMetalSymbols:
    MT_SYMBOL(MTLCreateSystemDefaultDevice)
    .quad 0
LmtSelectors:
    MT_ENTRY(new,"new")
    MT_ENTRY(fast,"setFastMathEnabled:")
    MT_ENTRY(alloc,"alloc")
    MT_ENTRY(string,"initWithBytes:length:encoding:")
    MT_ENTRY(utf8,"UTF8String")
    MT_ENTRY(description,"localizedDescription")
    MT_ENTRY(name,"name")
    MT_ENTRY(working,"recommendedMaxWorkingSetSize")
    MT_ENTRY(maximum,"maxBufferLength")
    MT_ENTRY(unified,"hasUnifiedMemory")
    MT_ENTRY(queue,"newCommandQueue")
    MT_ENTRY(shared,"newBufferWithBytesNoCopy:length:options:deallocator:")
    MT_ENTRY(library,"newLibraryWithSource:options:error:")
    MT_ENTRY(function,"newFunctionWithName:")
    MT_ENTRY(pipeline,"newComputePipelineStateWithFunction:options:reflection:error:")
    MT_ENTRY(threads,"maxTotalThreadsPerThreadgroup")
    MT_ENTRY(lanes,"threadExecutionWidth")
    MT_ENTRY(args,"arguments")
    MT_ENTRY(count,"count")
    MT_ENTRY(lookup,"objectAtIndex:")
    MT_ENTRY(active,"isActive")
    MT_ENTRY(kind,"type")
    MT_ENTRY(index,"index")
    MT_ENTRY(required,"bufferDataSize")
    MT_ENTRY(command,"commandBuffer")
    MT_ENTRY(encoder,"computeCommandEncoder")
    MT_ENTRY(state,"setComputePipelineState:")
    MT_ENTRY(bind,"setBuffer:offset:atIndex:")
    MT_ENTRY(bindAll,"setBuffers:offsets:withRange:")
    MT_ENTRY(dispatch,"dispatchThreads:threadsPerThreadgroup:")
    MT_ENTRY(finish,"endEncoding")
    MT_ENTRY(commit,"commit")
    MT_ENTRY(wait,"waitUntilCompleted")
    MT_ENTRY(status,"status")
    MT_ENTRY(error,"error")
    .quad 0
#undef MT_ENTRY
#undef MT_SYMBOL
.text
LmtLoad:
    pushq %rbx
    pushq %r12
    pushq %r13
    leaq LmtObjcPath(%rip),%rdi
    leaq LmtObjcSymbols(%rip),%r12
    callq LmtResolve
    testq %rax,%rax
    jz 3f
    leaq LmtFoundationPath(%rip),%rdi
    movl $6,%esi
    callq _dlopen
    testq %rax,%rax
    jz 3f
    leaq LmtMetalPath(%rip),%rdi
    leaq LmtMetalSymbols(%rip),%r12
    callq LmtResolve
    testq %rax,%rax
    jz 3f
    leaq LmtSelectors(%rip),%r12
1:  movq (%r12),%rdi
    testq %rdi,%rdi
    jz 2f
    MT_CALL(sel_registerName)
    testq %rax,%rax
    jz 3f
    movq 8(%r12),%rcx
    movq %rax,(%rcx)
    addq $16,%r12
    jmp 1b
2:  movq $1,LmtReady(%rip)
3:  popq %r13
    popq %r12
    popq %rbx
    retq
LmtResolve:
    pushq %rbp
    movl $6,%esi
    callq _dlopen
    testq %rax,%rax
    jz 2f
    movq %rax,%rbx
1:  movq (%r12),%rsi
    testq %rsi,%rsi
    jz 2f
    movq %rbx,%rdi
    callq _dlsym
    testq %rax,%rax
    jz 2f
    movq 8(%r12),%rcx
    movq %rax,(%rcx)
    addq $16,%r12
    jmp 1b
2:  popq %rbp
    retq
