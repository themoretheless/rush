#include "layout.inc"
#include "debug_layout.inc"

// Private CLI entry. The public compile API never sets RX_DEBUG.
// rbx = session. All commands are read and executed by its owning thread.
#define OUT(label) leaq label(%rip),%rdi ; callq Loutput
#define IS_JSON testl $RX_DEBUG_JSON,DB_FLAGS(%rbx)
#define ENTER pushq %rbp ; movq %rsp,%rbp ; andq $-16,%rsp
#define LEAVE leave ; retq
#define SAME(label,branch) movq %r12,%rdi ; leaq label(%rip),%rsi ; callq _strcmp ; testl %eax,%eax ; jz branch

.section __TEXT,__cstring,cstring_literals
LmainName: .asciz "<main>"
Lentry: .asciz "entry"
Lstep: .asciz "step"
Lbreak: .asciz "breakpoint"
Lprompt: .asciz "(rush-dbg) "
Lexit: .asciz "{\"event\":\"exited\"}\n"
LcompileError: .asciz "rush: debug compilation failed\n"
LrunError: .asciz "rush: runtime error\n"
LhStop: .asciz "[rush-dbg] stopped (%s) at %s:%u\n"
LjStop: .asciz "{\"event\":\"stopped\",\"reason\":\"%s\",\"line\":%u,\"fn\":\"%s\",\"gen\":%u,\"locals\":["
LhError: .asciz "[rush-dbg] %s\n"
LjError: .asciz "{\"event\":\"error\",\"message\":\"%s\"}\n"
LcloseArray: .asciz "]}\n"
LcloseObject: .asciz "}\n"
Lnewline: .asciz "\n"
Lcomma: .asciz ","
Lunknown: .asciz "unknown command"
LargsError: .asciz "invalid or oversized command"
.text

// No path allocates a command or stop record. The mapping is private,
// non-executable and released after all generations and workers retire.
.private_extern _rx_debug_run
_rx_debug_run:
    pushq %rbp
    movq %rsp,%rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40,%rsp
    cmpq $MAX_SOURCE,%rsi
    ja LbadSession
    movq %rdi,%r12
    movq %rsi,%r13
    movl %edx,%r14d
    movq %rcx,%r15
    xorl %edi,%edi
    movl $DB_SIZE,%esi
    movl $3,%edx
    movl $0x1002,%ecx
    movl $-1,%r8d
    xorl %r9d,%r9d
    callq _mmap
    cmpq $-1,%rax
    je LbadSession
    movq %rax,%rbx
    leaq LdebugHook(%rip),%rax
    movq %rax,DB_HOOK(%rbx)
    callq _pthread_self
    movq %rax,DB_THREAD(%rbx)
    movq %r15,DB_PATH(%rbx)
    movl %r14d,DB_FLAGS(%rbx)
    movq %r13,DB_LENGTH(%rbx)
    leaq DB_SOURCE(%rbx),%rdi
    movq %r12,%rsi
    movq %r13,%rdx
    callq _memcpy
    leaq DB_GENS(%rbx),%r12
    movq %r12,DB_ACTIVE(%rbx)
    leaq DB_SOURCE(%rbx),%rdi
    movq %r13,%rsi
    movq %r12,%rcx
    callq LcompileGeneration
    testq %rax,%rax
    jz LcompileFailed
    movq %rax,%rdi
    movq %rsp,%rsi
    callq _rush_asm_exec
    testl %eax,%eax
    jnz LrunFailed
    xorl %r14d,%r14d
    movl RES_TY_OFF(%rsp),%edx
    cmpl $TY_CLI_PRINTED,%edx
    je Lexited
    movq RES_VAL_OFF(%rsp),%rax
    testl $4,DB_FLAGS(%rbx)
    jz 1f
    movl $1,%r14d
    cmpq $255,%rax
    cmovbel %eax,%r14d
    jmp Lexited
1:  callq _rush_print_scalar
    movl %eax,%r14d
Lexited:
    IS_JSON
    jz LreleaseAll
    OUT(Lexit)
    jmp LreleaseAll
LcompileFailed:
    leaq LcompileError(%rip),%rdi
    jmp LsessionError
LrunFailed:
    leaq LrunError(%rip),%rdi
LsessionError:
    movq ___stderrp@GOTPCREL(%rip),%rsi
    movq (%rsi),%rsi
    callq _fputs
    movl $1,%r14d
LreleaseAll:
    leaq DB_GENS(%rbx),%r12
1:  movq DG_PROGRAM(%r12),%rdi
    callq _rush_asm_free
    cmpq DB_ACTIVE(%rbx),%r12
    je 2f
    addq $DG_SIZE,%r12
    jmp 1b
2:  movq %rbx,%rdi
    movl $DB_SIZE,%esi
    callq _munmap
    movl %r14d,%eax
    jmp Lreturn
LbadSession:
    movl $1,%eax
Lreturn:
    addq $40,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    leave
    retq

LcompileGeneration:
    ENTER
    subq $16,%rsp
    movq %rcx,(%rsp)
    movq %rbx,DG_OWNER(%rcx)
    movl %esi,DG_PREFIX(%rcx)
    movl DB_FLAGS(%rbx),%edx
    andl $(2|4|8192),%edx
    orl $32,%edx
    callq _rx_compile_debug
    movq (%rsp),%rcx
    movq %rax,DG_PROGRAM(%rcx)
    LEAVE

// Hook arguments are the owning debugger, site, live frame, arena end.
// Worker threads never read commands or mutate the owner's call stack.
LdebugHook:
    pushq %rbp
    movq %rsp,%rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    movq %rdi,%rbx
    movq %rsi,%r12
    movq %rdx,%r13
    movq %rcx,%r14
    callq _pthread_self
    cmpq DB_THREAD(%rbx),%rax
    jne Lresume
    movq %r12,DB_SITE(%rbx)
    movq %r13,DB_FP(%rbx)
    movq %r14,DB_ARENA_END(%rbx)
    // A sibling call can reuse a deeper stack slot. Match the exact
    // caller frame, discarding every frame which has already returned.
    movq (%r13),%r8
    movl DB_DEPTH(%rbx),%ecx
1:  testl %ecx,%ecx
    jz 2f
    movl %ecx,%edx
    shll $4,%edx
    cmpq %r8,DB_STACK-16(%rbx,%rdx)
    je 2f
    decl %ecx
    jmp 1b
2:  cmpl $DB_FRAMES,%ecx
    jae Lresume
    movl %ecx,%edx
    shll $4,%edx
    movq %r13,DB_STACK(%rbx,%rdx)
    movq %r12,DB_STACK+8(%rbx,%rdx)
    incl %ecx
    movl %ecx,DB_DEPTH(%rbx)
    leaq Lentry(%rip),%rsi
    cmpl $0,DB_STOPS(%rbx)
    je Lstop
    leaq Lbreak(%rip),%rsi
    cmpl $0,DS_BP(%r12)
    jne Lstop
    movl DS_LINE(%r12),%eax
    callq LfindBp
    jc Lstop
    leaq Lstep(%rip),%rsi
    movl DB_MODE(%rbx),%eax
    testl %eax,%eax
    jz Lresume
    cmpl $DB_STEP,%eax
    je Lstop
    movl DB_DEPTH(%rbx),%ecx
    cmpl DB_TARGET(%rbx),%ecx
    ja Lresume
    jb Lstop
    cmpl $DB_FINISH,%eax
    je Lresume
Lstop:
    incl DB_STOPS(%rbx)
    movl DS_LINE(%r12),%edx
    movq DS_NAME(%r12),%rcx
    leaq LmainName(%rip),%rax
    testq %rcx,%rcx
    cmovzq %rax,%rcx
    IS_JSON
    jz 1f
    movl DB_GENERATION(%rbx),%r8d
    OUT(LjStop)
    callq Llocals
    jmp Lcommand
1:  xchgq %rdx,%rcx
    OUT(LhStop)
    xorl %edi,%edi
    callq Llist
Lcommand:
    IS_JSON
    jnz 1f
    OUT(Lprompt)
1:  xorl %edi,%edi
    callq _fflush
    callq LreadCommand
    testl %eax,%eax
    js Lcontinue
    jz LbadArgs
    movq DB_KEY(%rbx),%r12
    jmp Ldispatch
LbadArgs:
    leaq LargsError(%rip),%rsi
    jmp Lerror
Lerror:
    IS_JSON
    jz 1f
    OUT(LjError)
    jmp Lcommand
1:  OUT(LhError)
    jmp Lcommand

Lcontinue:
    movl $DB_RUN,%eax
    jmp Lmode
LstepInto:
    movl $DB_STEP,%eax
    jmp Lmode
LstepOver:
    movl $DB_NEXT,%eax
    jmp Lmode
LstepOut:
    movl $DB_FINISH,%eax
Lmode:
    movl %eax,DB_MODE(%rbx)
    movl DB_DEPTH(%rbx),%eax
    movl %eax,DB_TARGET(%rbx)
Lresume:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq

// The source and user text are never passed as printf format strings.
Loutput:
    xorl %eax,%eax
LoutputFloat:
    ENTER
    callq _printf
    LEAVE

#include "debug_commands.inc"
#include "debug_display.inc"
#include "debug_reload.inc"
