// Emit only declarations on the user token tape. Embedded modules,
// anonymous aggregates and instantiated generic types are not source
// declarations. Identifiers are interned ASCII, never raw source text.
.section __TEXT,__cstring,cstring_literals
#include "inspect_strings.inc"
.text
.private_extern _rx_inspect
_rx_inspect:
    REPORT_FRAME
    movl $1,R_FD(%rbx)
    TEXT(.Ls_insp_0)
    leaq STRUCTS(%r13),%r14
    movl NSTRUCTS(%r13),%r9d
    xorl %r10d,%r10d
LinspectStruct:
    testl %r9d,%r9d
    jz LinspectFunctions
    cmpl $0,ST_KIND(%r14)
    jne LnextStruct
    cmpl $0,ST_ARITY(%r14)
    jne LnextStruct
    movq ST_END(%r14),%rax
    callq LinspectUser
    jc LnextStruct
    callq LinspectName
    TEXT(.Ls_insp_2)
    movl ST_COUNT(%r14),%ecx
    cmpl $32,%ecx
    ja LinspectFail
    shll $4,%ecx
    xorl %r8d,%r8d
1:  cmpl %ecx,%r8d
    jae 3f
    testl %r8d,%r8d
    jz 2f
    TEXT(.Ls_insp_comma)
2:  TEXT(.Ls_insp_quote)
    movq ST_FIELDS(%r14,%r8),%rsi
    callq LvalidName
    jc LinspectFail
    callq Lappend
    TEXT(.Ls_insp_quote)
    addl $16,%r8d
    jmp 1b
3:  TEXT(.Ls_insp_rbr)
LnextStruct:
    addq $STRUCT_SIZE,%r14
    decl %r9d
    jmp LinspectStruct

LinspectFunctions:
    TEXT(.Ls_insp_3)
    leaq FUNCTIONS(%r13),%r14
    movl INSPECT_COUNT(%r13),%r9d
    xorl %r10d,%r10d
LinspectFunction:
    testl %r9d,%r9d
    jz LinspectEnd
    movq F_PARAMS(%r14),%rax
    callq LinspectUser
    jc LnextFunction
    callq LinspectName
    TEXT(.Ls_insp_4)
    leaq .Ls_insp_false(%rip),%rsi
    leaq .Ls_insp_true(%rip),%rax
    cmpb $0,F_ASYNC(%r14)
    cmovneq %rax,%rsi
    callq Lappend
LnextFunction:
    addq $FN_SIZE,%r14
    decl %r9d
    jmp LinspectFunction
LinspectEnd:
    TEXT(.Ls_insp_end)
    callq Lflush
    xorl %eax,%eax
    cmpl $1,R_FD(%rbx)
    sete %al
    jmp Ldone
LinspectFail:
    xorl %eax,%eax
    jmp Ldone

LinspectUser:
    cmpq TOKENS(%r13),%rax
    jb 1f
    cmpq SOURCE(%r13),%rax
    cmc
1:  retq
LinspectName:
    testl %r10d,%r10d
    jz 1f
    TEXT(.Ls_insp_comma)
1:  incl %r10d
    TEXT(.Ls_insp_1)
    movq (%r14),%rsi
    callq LvalidName
    jc LinspectFail
    jmp Lappend
