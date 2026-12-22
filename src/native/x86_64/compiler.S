#include "layout.inc"
.text
// Copy position-independent instruction templates assembled by the host
// assembler. Only literals, slot displacements and rel32 fixups are patched.
#define BEGIN jmp 990f ; 989:
#define END 990: leaq 989b(%rip),%rsi ; movl $(990b-989b),%ecx ; callq Lcopy
#define GUARD cmpq STACK_FLOOR(%r13),%rsp ; jbe _rx_reject
// A later argument or operand can reset the region holding an earlier
// descriptor. Its header is never reused. Recheck it before dereferencing.
#define LIVE_SPAN(reg) cmpq $0,BUF_DATA(reg) ; jne 987f ; movq %r11,%rsp ; movq $-1,%rdx ; retq ; 987:
#define NEXT addq $STEP,%r14
#define REQUIRE(k) cmpl $k,(%r14) ; jne LsyntaxError ; NEXT
#define EMIT32 movl %eax,(%r15) ; addq $4,%r15
Lcopy:
    leaq (%r15,%rcx),%rdi
    cmpq LIMIT(%r13),%rdi
    ja LcodeFull
    movq %r15,%rdi
    rep movsb
    movq %rdi,%r15
    retq
// rax = address of a rel32 field. Bind to current code position.
Lbind:
    movq %r15,%rcx
    subq %rax,%rcx
    subl $4,%ecx
    movl %ecx,(%rax)
    retq
Ljump:
    BEGIN
    .byte 0xe9
    END
Lhole:
    movq %r15,%rax
    addq $4,%r15
    retq
Lfalse:
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x84
    END
    jmp Lhole
Lback:
    subq %r15,%rax
    subq $4,%rax
    EMIT32
    retq
Lprologue:
    BEGIN
    cmpq %r10,%rsp
    ja 1f
    movq %r11,%rsp
    movl $-1,%edx
    retq
1:  pushq %rbp
    movq %rsp,%rbp
    subq $512,%rsp
    xorl %eax,%eax
    END
    retq
Lepilogue:
    cmpl $TY_STR,%r12d
    jne 1f
    callq LvalidateReference
1:
    BEGIN
    xorl %edx,%edx
    leave
    retq
    END
    retq
.private_extern _rx_compile
_rx_compile:
    pushq %rbp
    movq %rsp,UNWIND(%r13)
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    callq Lframe
    cmpq $0,STD_TOKENS(%r13)
    je 5f
    pushq %r14
    movq STD_TOKENS(%r13),%r14
    callq Lindex
    popq %r14
5:  movl NFNS(%r13),%eax
    pushq %rax
    callq Lindex
    // Exclude subsequent lambda bodies and per-call specializations.
    testl $RX_INSPECT,FEATURES(%r13)
    jz 9f
    movl NFNS(%r13),%eax
    movl %eax,INSPECT_COUNT(%r13)
9:  popq %rax
    pushq %rax
    testl $4,FEATURES(%r13)
    jz 1f
    callq LsessionEntries
    jmp 2f
1:  cmpl $0,NFNS(%r13)
    jne 8f
    orl $RX_LOCAL,FEATURES(%r13)
8:  callq Lprologue
    callq Lstatements
    cmpl $TOK_EOF,(%r14)
    jne _rx_reject
    movl RETTYPE(%rbp),%eax
    cmpl $-1,%eax
    je 3f
    cmpl $0,DEAD(%rbp)
    je 4f
    movl %eax,%r12d
    jmp 3f
4:  callq Lconvert
3:  cmpl $TY_STR,%r12d
    jne 6f
    testl $RX_CLI,FEATURES(%r13)
    jz _rx_reject
    jmp 7f
6:  cmpl $TY_FLOAT,%r12d
    ja _rx_reject
7:
    // The JIT payload is a literal for constant programs. For statically
    // bounded arena programs store the exact rounded reservation instead.
    movl FEATURES(%r13),%eax
    andl $(RX_LOCAL|3),%eax
    cmpl $(RX_LOCAL|2),%eax
    jne 8f
    movl LOCAL_BYTES(%rbp),%eax
    addl $(ARENA_DATA+ZERO_BLOCK-1),%eax
    andl $-ZERO_BLOCK,%eax
    movq %rax,LITERAL(%r13)
8:  callq Lepilogue
    movl (%rsp),%eax
    callq LcheckBodies
    callq LdelegateSeal
    callq LtraceSeal
    testl $RX_DEBUG,FEATURES(%r13)
    jz 2f
    callq LdebugSeal
2:  addq $(FRAME_SIZE+8),%rsp
    popq %rbp
    xorl %eax,%eax
    retq
// A compilation error unwinds only the compiler. Its caller owns cleanup.
// Diagnostic metadata belongs to this compilation. The embedding API
// remains silent. The CLI consumes the bounded source span before unmap.
#include "errors.inc"
Ldiagnose:
    movl %eax,ERR_CODE(%r13)
    movq %rdx,%r14
_rx_reject:
    movq %r14,ERR_TOKEN(%r13)
    movl $-1,%eax
    jmp LunwindCompiler
// A full emission window can be retried without publishing any code.
// Every entry point that appends a function uses this same bound.
LreserveFunction:
    movl NFNS(%r13),%eax
    cmpl FN_CAP(%r13),%eax
    jae LcodeFull
    incl NFNS(%r13)
    retq
LcodeFull:
    movl $RX_CODE_FULL,%eax
LunwindCompiler:
    movq UNWIND(%r13),%rsp
    popq %rbp
    retq
Lframe:
    movq %rbp,%rdi
    xorl %eax,%eax
    movl $(FRAME_SIZE/8),%ecx
    rep stosq
    movl $-1,RETTYPE(%rbp)
    movl $-1,LOCAL_SLOT(%rbp)
    xorl %r12d,%r12d
    retq

#include "const.inc"
#include "locals.inc"
#include "pointers.inc"
#include "ranges.inc"
#include "buffers.inc"
#include "slices.inc"
#include "structs.inc"
#include "expressions.inc"
#include "assertions.inc"
#include "operators.inc"
#include "strings.inc"
#include "statements.inc"
#include "regions.inc"
#include "functions.inc"
#include "recurrence.inc"
#include "loops.inc"
#include "scratch.inc"
#include "debug_emit.inc"
#include "trace_emit.inc"
#include "lambdas.inc"
#include "defaults.inc"
#include "tasks.inc"
#include "sync.inc"
#include "mutex.inc"
#include "pipeline.inc"
#include "each.inc"
#include "session.inc"
#include "host.inc"
#include "io.inc"
#include "views.inc"
#include "aggregates.inc"
#include "enums.inc"
#include "propagation.inc"
#include "downcast.inc"
#include "generics.inc"
#include "explicit.inc"
#include "std_intrinsics.inc"
#include "templates.inc"
#include "reflection.inc"
#include "traits.inc"
#include "delegates.inc"
