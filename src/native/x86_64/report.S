#include "layout.inc"
#include "diagnostic_strings.inc"
// Compiler diagnostics live entirely in the caller's stack and immutable
// tables. All user text is copied before the compilation mapping goes away.
#define R_SOURCE 0
#define R_START 8
#define R_END 16
#define R_LINE 24
#define R_COLUMN 28
#define R_PARAM 32
#define R_FLAGS 36
#define R_SUGGEST 40
#define R_EXPECT 48
#define R_GOT 52
#define R_MARGIN 56
#define R_FD 64
#define R_DATA 80
#define R_SIZE (R_DATA+1024)
#define TEXT(label) leaq label(%rip),%rsi ; callq Lappend
#define NUMBER(offset) movl offset(%rbx),%eax ; callq Ldecimal
#define FIELD(offset) movq offset(%r14),%rsi ; callq Lappend

.section __DATA,__const
.p2align 3
Ltypes:
    .quad .Ld_ty_int, .Ld_ty_float, .Ld_ty_unk, .Ld_ty_atomic
    .quad .Ld_ty_chan, .Ld_ty_i64buf, .Ld_ty_f64buf, .Ld_ty_u8buf
    .quad .Ld_ty_str, .Ld_ty_unk, .Ld_ty_f32buf, .Ld_ty_range
.const
Lhex: .ascii "0123456789abcdef"
Lempty: .byte 0
.text

.macro REPORT_FRAME
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $R_SIZE,%rsp
    movq %rsp,%rbx
    leaq R_DATA(%rbx),%r15
    leaq R_SIZE(%rbx),%r12
    movq %rdi,%r13
.endm

// Use the same catalogue and bounded writer for both CLI formats.
.private_extern _rx_explain
_rx_explain:
    REPORT_FRAME
    leaq .Ldiag_table(%rip),%r14
1:  movq %r13,%rdi
    movq 8(%r14),%rsi
    callq _strcmp
    testl %eax,%eax
    jz 2f
    cmpq $-1,(%r14)
    je 3f
    addq $32,%r14
    jmp 1b
2:  movl $1,R_FD(%rbx)
    TEXT(.Ld_err_pre)
    FIELD(8)
    TEXT(.Ld_err_mid)
    FIELD(16)
    TEXT(.Ld_nl)
    TEXT(.Ld_exp_pre)
    FIELD(24)
    TEXT(.Ld_nl)
    xorl %eax,%eax
    jmp Lfinish
3:  movl $2,R_FD(%rbx)
    TEXT(.Ld_exp_unk)
    movl $1,%eax
    jmp Lfinish

// rdi = compilation context or null for an early failure. esi = CLI flags.
.private_extern _rx_report
_rx_report:
    REPORT_FRAME
    movq %rbx,%rdi
    movl $(R_DATA/8),%ecx
    xorl %eax,%eax
    rep stosq
    movl $2,R_FD(%rbx)
    movl %esi,R_FLAGS(%rbx)
    leaq Lempty(%rip),%rsi
    movq %rsi,R_SOURCE(%rbx)
    movq %rsi,R_MARGIN(%rbx)
    movl $1,R_LINE(%rbx)
    movl $1,R_COLUMN(%rbx)
    testq %r13,%r13
    jz 1f
    callq Llocation
    movq ERR_SUGGEST(%r13),%rsi
    callq LvalidName
    jc 2f
    movq %rsi,R_SUGGEST(%rbx)
2:  movl ERR_PARAM(%r13),%eax
    movl %eax,R_PARAM(%rbx)
    movl ERR_EXPECT(%r13),%eax
    movl ERR_GOT(%r13),%edx
    movl %eax,%ecx
    orl %edx,%ecx
    jle 3f
    movl %eax,R_EXPECT(%rbx)
    movl %edx,R_GOT(%rbx)
3:  movl ERR_CODE(%r13),%eax
1:  leaq .Ldiag_table(%rip),%r14
4:  cmpl (%r14),%eax
    je 5f
    cmpl $-1,(%r14)
    je 5f
    addq $32,%r14
    jmp 4b
5:  testl $RX_REPORT_JSON,R_FLAGS(%rbx)
    jnz Ljson
    jmp Lhuman
Lfinish:
    callq Lflush
Ldone:
    movq %rbx,%rsp
    addq $R_SIZE,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

#include "inspect.inc"
#include "report_location.inc"
#include "report_format.inc"

Ldecimal:
    subq $16,%rsp
    leaq 15(%rsp),%rsi
    movb $0,(%rsi)
    movl $10,%ecx
1:  xorl %edx,%edx
    divl %ecx
    addb $48,%dl
    decq %rsi
    movb %dl,(%rsi)
    testl %eax,%eax
    jnz 1b
    callq Lappend
    addq $16,%rsp
    retq

Lappend:
    lodsb
    testb %al,%al
    jz 1f
    callq Lput
    jmp Lappend
1:  retq

// Emit one byte, preserving all caller registers across partial writes.
Lput:
    movb %al,(%r15)
    incq %r15
    cmpq %r12,%r15
    je Lflush
    retq
Lflush:
    pushq %rax
    pushq %rcx
    pushq %rdx
    pushq %rdi
    pushq %rsi
    pushq %r8
    pushq %r9
    pushq %r10
    pushq %r11
    pushq %rbp
    movq %rsp,%rbp
    andq $-16,%rsp
    subq $16,%rsp
    leaq R_DATA(%rbx),%rsi
1:  movq %r15,%rdx
    subq %rsi,%rdx
    jz 3f
    movq %rsi,(%rsp)
    movl R_FD(%rbx),%edi
    callq _write
    testq %rax,%rax
    jg 2f
    jz 4f
    callq ___error
    cmpl $4,(%rax)             // EINTR
    jne 4f
    xorl %eax,%eax
2:  movq (%rsp),%rsi
    addq %rax,%rsi
    jmp 1b
4:  movl $-1,R_FD(%rbx)
3:  leaq R_DATA(%rbx),%r15
    movq %rbp,%rsp
    popq %rbp
    popq %r11
    popq %r10
    popq %r9
    popq %r8
    popq %rsi
    popq %rdi
    popq %rdx
    popq %rcx
    popq %rax
    retq
