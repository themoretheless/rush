#include "layout.inc"
#include "arena.inc"
#include "std_layout.inc"
.text
// Each program owns a private mapping. It is never writable and executable
// at the same time. Source, tokens and compiler state die before publication.
.globl _rush_asm_compile
_rush_asm_compile:
    xorl %ecx,%ecx
    jmp Lcompile
// The emitter has a separate entry, so the C compile API can only publish
// executable programs. The emitter never marks its working buffer executable.
.private_extern _rx_emit_asm
_rx_emit_asm:
    movl $RX_EMIT,%ecx
    jmp Lcli
// Inspect a checked module without publishing or executing the code.
.private_extern _rx_inspect_cli
_rx_inspect_cli:
    movl $RX_INSPECT,%ecx
    jmp Lcli
// Only private CLI entry points can enable diagnostic output. Never
// grant this side effect through the public compiler flag word.
.private_extern _rx_compile_cli
_rx_compile_cli:
    xorl %ecx,%ecx
Lcli:
    orl $RX_REPORT,%ecx
    testl $RX_REPORT_JSON,%edx
    jz 1f
    orl $RX_REPORT_JSON,%ecx
1:  andl $~RX_REPORT_JSON,%edx
    jmp Lcompile
// Only the CLI debugger supplies instrumentation state. No global
// pointer is shared with library or concurrent compilations.
.private_extern _rx_compile_debug
_rx_compile_debug:
    movq %rcx,%r8
    movl $RX_DEBUG,%ecx
    jmp Lcompile
.private_extern _rx_compile_session
_rx_compile_session:
    xorl %edx,%edx
    movl $4,%ecx
Lcompile:
    pushq %rbp
    movq %rsp,%rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40,%rsp
    movq %r8,24(%rsp)
    movl %ecx,(%rsp)
    testq %rdi,%rdi
    jz Lnull
    cmpq $MAX_SOURCE,%rsi
    ja Lnull
    testl $~(2|4|16|32|4096|8192),%edx
    jnz Lnull
    testl $4,%edx
    jz 3f
    orl $RX_STATUS,%ecx
3:
    testl $32,%edx
    jz 2f
    orl $RX_CLI,%ecx
2:  testl $(RX_TOOLS|8192),%edx
    jnz 1f
    testl $2,%edx
    jz 1f
    orl $RX_IO,%ecx
1:  andl $(4096|8192),%edx
    orl %edx,%ecx
    movl %ecx,(%rsp)
    movq %rdi,%rbx
    movq %rsi,%r12
    // Reserve the normal maximum only when expansion is possible. Keep
    // the actual byte count for staging in the unused span table.
    movl $0,4(%rsp)
    cmpq $8,%r12
    jb 1f
    callq LctCandidate
    jnc 1f
    movl %r12d,4(%rsp)
    movl $MAX_SOURCE,%r12d
1:
    // One anonymous mapping: immutable descriptor + code, followed by
    // compiler-only workspace. Discard the entire tail before publication.
    // Small sources without the bytes "use" cannot import modules.
    // Start with a smaller emission window on that path. Keep the full
    // language limits and retry only on an explicit code-space failure.
    movl $MAX_CODE,%r13d
    movq $0,8(%rsp)
    movl $(8*STD_MAX_TEXT),%r14d
    movl $STD_STORAGE,%esi
    cmpq $1024,%r12
    ja 4f
    cmpq $3,%r12
    jb 3f
    leaq -2(%rbx,%r12),%rdx
1:  cmpw $0x7375,(%rdi)
    jne 2f
    cmpb $101,2(%rdi)
    je 4f
2:  incq %rdi
    cmpq %rdx,%rdi
    jb 1b
3:  orl $RX_NO_MODULES,(%rsp)
    movl $SHORT_CODE,%r13d
    movq %rbx,8(%rsp)
    movq %r12,16(%rsp)
LnoModules:
    xorl %r14d,%r14d
    movl $STD_RAW,%esi
4:  // No import or expansion means the input byte count bounds the
    // number of interned names. Keep the shortest table on the hot page.
    movl $NAME_LIMIT,%eax
    testl $RX_NO_MODULES,(%rsp)
    jz 1f
    movl %r12d,%eax
1:  movl %eax,32(%rsp)
    cmpl $SHORT_SOURCE,%eax
    jbe 2f
    shll $NAME_SHIFT,%eax
    addq %rax,%rsi
2:  // Functions (including specializations and lambdas) can outnumber
    // source names. Overflow retries once with both full-sized windows.
    movl $FN_LIMIT,%eax
    cmpq $0,8(%rsp)
    je 1f
    movl $SHORT_FNS,%eax
1:  movl %eax,36(%rsp)
    imull $FN_SIZE,%eax,%eax
    addq %rax,%rsi
    addq %r14,%rsi
    testl $RX_EMIT,%ecx
    jz 2f
    addq $(FIXUP_LIMIT*8),%rsi
2:
    leaq (FUNCTIONS+4*STEP+32)(%rsi,%r12),%rsi
    addq %r13,%rsi
    movq %r12,%rax
    shlq $4,%rax
    addq %rax,%rsi
    // Two delimiters cover a length and a terminator per literal.
    leaq 4096(%rsi,%r12,8),%r15
    // Source positions belong to the same temporary workspace as tokens.
    leaq 8(%r15,%r12,8),%r15
    movq %r15,%rsi
    xorl %edi,%edi
    movl $3,%edx
    movl $0x1002,%ecx
    movl $-1,%r8d
    xorl %r9d,%r9d
    callq _mmap
    cmpq $-1,%rax
    je Lnull
    // Keep tokens, source and hot metadata adjacent. Large declaration
    // tables and standard module storage remain untouched until requested.
    leaq 4096(%rax,%r12,8),%rdx
    addq %r14,%rdx
    leaq (%rdx,%r13),%rdi
    leaq 4(%r12),%rcx
    shlq $4,%rcx
    addq %rdi,%rcx
    leaq 31(%rcx,%r12),%r13
    andq $-16,%r13
    movq %rdi,TOKENS(%r13)
    movq %rcx,SOURCE(%r13)
    movq %r15,SIZE(%r13)
    movq %rax,MAP_BASE(%r13)
    leaq HEADER_SIZE(%rax),%r15
    movq %r15,POOL_END(%r13)
    // The lexer may only write to the literal pool.
    movq %rdx,LIMIT(%r13)
    movl (%rsp),%ecx
    movl %ecx,FEATURES(%r13)
    testl $RX_DEBUG,%ecx
    jz 5f
    movq 24(%rsp),%rax
    movq %rax,COMPILE_INIT(%r13)
5:  callq _rx_stack_floor
    movq %rax,STACK_FLOOR(%r13)
    cmpq %rax,%rsp
    jbe Lreject
    movl 36(%rsp),%eax
    movl %eax,FN_CAP(%r13)
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rax
    leaq LOCAL_NAMES(%r13),%rcx
    movl 32(%rsp),%edx
    movl %edx,NAME_CAP(%r13)
    cmpl $SHORT_SOURCE,%edx
    jbe 1f
    movq %rax,%rcx
    shll $NAME_SHIFT,%edx
    addq %rdx,%rax
1:  movq %rcx,NAME_BASE(%r13)
    movq %rax,%rdi
    leaq SHORT_SPANS(%r13),%rcx
    cmpq $SHORT_SOURCE,%r12
    cmovbeq %rcx,%rax
    movq %rax,SPANS(%r13)
    leaq (%rdi,%r12,8),%rax
    addq $8,%rax
    andq $-16,%rax
    testl $RX_EMIT,FEATURES(%r13)
    jz 1f
    movq %rax,FIXUPS(%r13)
    addq $(FIXUP_LIMIT*8),%rax
1:  movq %rax,STD_WORK(%r13)
    movq SOURCE(%r13),%rdi
    movq %rbx,%rsi
    cmpl $0,4(%rsp)
    je 2f
    movq SPANS(%r13),%rdi
    movl 4(%rsp),%r12d
2:
    movq %r12,%rdx
    callq _memcpy
    movq %rax,%rdi
    xorl %esi,%esi
    movq %r12,%rdx
    callq _memchr
    testq %rax,%rax
    jnz Lreject
    movl 4(%rsp),%edi
    callq _rx_lex
    testl %eax,%eax
    jnz Lreject
    movq POOL_END(%r13),%r15
    testl $RX_REFLECTION,FEATURES(%r13)
    jz 4f
    addq $65536,%r15
4:  leaq -HEADER_SIZE(%r15),%rax
    cmpq MAP_BASE(%r13),%rax
    je 3f
    addq $4095,%r15
    andq $-4096,%r15
3:  movq %r15,CODE(%r13)
    leaq (MAX_CODE-128)(%r15),%rax
    movq TOKENS(%r13),%rdx
    subq $128,%rdx
    cmpq %rdx,%rax
    cmovaq %rdx,%rax
    cmpq %rax,%r15
    jae Lretry
    movq %rax,LIMIT(%r13)
    movq TOKENS(%r13),%r14
    cmpl $TOK_INT,(%r14)
    jne 1f
    cmpl $TOK_EOF,STEP(%r14)
    jne 1f
    orl $1,FEATURES(%r13)
    movq 8(%r14),%rax
    movq %rax,LITERAL(%r13)
1:  callq _rx_compile
    cmpl $RX_CODE_FULL,%eax
    je Lretry
    testl %eax,%eax
    jnz Lreject
    testl $RX_EMIT,FEATURES(%r13)
    jnz Loutput
    testl $RX_INSPECT,FEATURES(%r13)
    jnz Linspect
    testl %r12d,%r12d
    jnz 6f
    testl $(1|RX_DEBUG|RX_EMIT|RX_INSPECT|RX_REPEAT_EFFECTS),FEATURES(%r13)
    jnz 6f
    callq LtryConstantEval
6:
    movq CODE(%r13),%rax
    movq MAP_BASE(%r13),%rbx
    movq %rbx,RX_BASE(%rbx)
    movq %rax,CODE(%rbx)
    subq %rax,%r15
    movq %r15,SIZE(%rbx)
    movl %r12d,RESULT(%rbx)
    movl FEATURES(%r13),%eax
    movl %eax,FEATURES(%rbx)
    movq LITERAL(%r13),%rax
    movq %rax,RX_PAYLOAD(%rbx)
    movq COMPILE_INIT(%r13),%rax
    movq %rax,RX_INIT(%rbx)
    movq COMPILE_QUERY(%r13),%rax
    movq %rax,RX_QUERY(%rbx)
    movq COMPILE_KEY(%r13),%rax
    movq %rax,RX_KEY(%rbx)
    // Literals are immutable and never executable. Only the generated
    // text receives execute permission. Neither region remains writable.
    movq CODE(%rbx),%rdi
    addq %rdi,%r15
    subq %rbx,%r15
    addq $4095,%r15
    andq $-4096,%r15
    subq %rbx,%rdi
    cmpq $HEADER_SIZE,%rdi
    je 4f
    movq %rdi,%rsi
    movq %rbx,%rdi
    movl $1,%edx
    callq _mprotect
    testl %eax,%eax
    jnz Lreject
    movq CODE(%rbx),%rdi
    jmp 5f
4:  movq %rbx,%rdi
5:  leaq (%rbx,%r15),%rsi
    subq %rdi,%rsi
    movl $5,%edx
    callq _mprotect
    testl %eax,%eax
    jnz Lreject
    leaq (%rbx,%r15),%rdi
    movq SIZE(%r13),%rsi
    subq %r15,%rsi
    callq _munmap
    testl %eax,%eax
    jnz Lreject
    movq %rbx,%rax
    jmp Lcompiled
// A failed pass owns only its private RW mapping. Release it before
// allocating the full window. Never retry a syntax or runtime error.
Lretry:
    movq 8(%rsp),%rbx
    testq %rbx,%rbx
    jz Lreject
    movq MAP_BASE(%r13),%rdi
    movq SIZE(%r13),%rsi
    callq _munmap
    testl %eax,%eax
    jnz Lnull
    movq $0,8(%rsp)
    movq 16(%rsp),%r12
    movl (%rsp),%ecx
    movl $MAX_CODE,%r13d
    jmp LnoModules
Linspect:
    movq %r13,%rdi
    callq _rx_inspect
    movl %eax,%ebx
    jmp Lrelease
Loutput:
    movq %r13,%rdi
    movq %r15,%rsi
    movl %r12d,%edx
    callq _rx_write_asm
    testl %eax,%eax
    jz Lreject
    movl %eax,%ebx
    jmp Lrelease
Lreject:
    movl (%rsp),%esi
    testl $RX_REPORT,%esi
    jz 1f
    movq %r13,%rdi
    callq _rx_report
1:
    xorl %ebx,%ebx
Lrelease:
    movq MAP_BASE(%r13),%rdi
    movq SIZE(%r13),%rsi
    callq _munmap
    movl %ebx,%eax
    jmp Lcompiled
Lnull:
    movl (%rsp),%esi
    testl $RX_REPORT,%esi
    jz 1f
    xorl %edi,%edi
    callq _rx_report
1:
    xorl %eax,%eax
Lcompiled:
    addq $40,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq

.globl _rush_asm_free
_rush_asm_free:
    testq %rdi,%rdi
    jz 1f
    movq SIZE(%rdi),%rsi
    addq CODE(%rdi),%rsi
    movq RX_BASE(%rdi),%rdi
    subq %rdi,%rsi
    jmp _munmap
1:  retq

#include "comptime_probe.inc"

Lbad:
    movl $-1,%eax
    retq

.globl _rush_asm_eval
_rush_asm_eval:
    testq %rcx,%rcx
    jz Lbad
    movq $-1,RES_OK_OFF(%rcx)
    movq $0,RES_TY_OFF(%rcx)
    movq $0,RES_VAL_OFF(%rcx)
    movq $0,RES_BYTES_OFF(%rcx)
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rcx,%r12
    callq _rush_asm_compile
    testq %rax,%rax
    jz 1f
    movq %rax,%rbx
    movq %rax,%rdi
    movq %r12,%rsi
    callq _rush_asm_exec
    movl %eax,%r13d
    movq %rbx,%rdi
    callq _rush_asm_free
    movl %r13d,%eax
    jmp 2f
1:  movl $-1,%eax
2:  popq %r13
    popq %r12
    popq %rbx
    retq

// Batch evaluation follows include/rush.h. Count zero needs no destination.
.globl _rush_asm_exec_i64_many
_rush_asm_exec_i64_many:
    testq %rdi,%rdi
    jz Lbad
    cmpl $TY_INT,RESULT(%rdi)
    jne Lbad
    xorl %eax,%eax
    testq %rdx,%rdx
    jz 2f
    testq %rsi,%rsi
    jz Lbad
    movq %rdx,%rcx
    shrq $61,%rcx
    jnz Lbad
    movl FEATURES(%rdi),%eax
    testl $1,%eax
    jnz LbatchConstant
    // A stateless scalar needs no arena, drain loop or persistent frame
    // in the caller. Enter through the same stack and fault checks.
    testl $(2|RX_REPEAT_EFFECTS|RX_METAL),%eax
    jnz LbatchStart
    pushq %rbp
    pushq %rsi
    pushq %rdx
    movq CODE(%rdi),%rdi
    xorl %esi,%esi
    xorl %edx,%edx
    xorl %ecx,%ecx
    callq _rx_enter
    popq %rcx
    popq %rdi
    popq %rbp
    testq %rdx,%rdx
    jnz 3f
    jmp 1f
LbatchConstant:
    movq RX_PAYLOAD(%rdi),%rax
    movq %rsi,%rdi
    movq %rdx,%rcx
1:  cmpq $1,%rcx
    je 4f
    rep stosq
    xorl %eax,%eax
2:  retq
3:  movl %edx,%eax
    retq
4:  movq %rax,(%rdi)
    xorl %eax,%eax
    retq

// A batch owns one arena, cleared between invocations. Pure scalar
// programs need no mapping. The calling thread's stack floor is stable.
LbatchStart:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%rbx
    movq %rsi,%r15
    movq %rdx,%r14
    xorl %r12d,%r12d
    callq _rx_stack_floor
    movq %rax,%r13
    testl $2,FEATURES(%rbx)
    jz LbatchNext
    ACQUIRE_ARENA %r13
    testq %rax,%rax
    jz LbatchError
    movq %rax,%r12
LbatchNext:
    movq CODE(%rbx),%rdi
    movq %r12,%rsi
    xorl %edx,%edx
    xorl %ecx,%ecx
    movq %r13,%r8
    callq _rx_enter_bounded
    testl $RX_METAL,FEATURES(%rbx)
    jnz LbatchMetal
LbatchResult:
    testq %rdx,%rdx
    jnz LbatchRelease
    // No arguments, no shared state, fresh zeroed arena and no host
    // transitions. The first successful result is invariant within this
    // batch. Never cache across calls or bypass the first fault check.
    cmpq $1,%r14
    je LbatchLast
    testl $RX_REPEAT_EFFECTS,FEATURES(%rbx)
    jnz LbatchEffect
    movq %r15,%rdi
    movq %r14,%rcx
    rep stosq
    jmp LbatchRelease
LbatchEffect:
    movq %rax,(%r15)
    addq $8,%r15
    decq %r14
    testq %r12,%r12
    jz LbatchNext
    RESET_ARENA %r12
    jmp LbatchNext
LbatchLast:
    movq %rax,(%r15)
LbatchRelease:
    movl %edx,%r13d
    testq %r12,%r12
    jz 1f
    RELEASE_ARENA %r12
1:  movl %r13d,%eax
    jmp LbatchDone
LbatchError:
    movl $-1,%eax
LbatchDone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

LbatchMetal:
    pushq %rax
    pushq %rdx
    movq %r12,%rdi
    callq _rx_metal_finish
    popq %rdx
    popq %rax
    jmp LbatchResult

.globl _rush_asm_try_constant
_rush_asm_try_constant:
    xorl %eax,%eax
    testq %rdi,%rdi
    jz 1f
    testq %rsi,%rsi
    jz 1f
    testl $1,FEATURES(%rdi)
    jz 1f
    movq RX_PAYLOAD(%rdi),%rdx
    movq %rdx,(%rsi)
    incl %eax
1:  retq

#include "const_eval.inc"
