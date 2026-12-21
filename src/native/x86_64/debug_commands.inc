// Commands are bounded by DB_CMD_SIZE including their terminator.
// Consume the full line even on an invalid NUL or an overlong request.
.section __TEXT,__cstring,cstring_literals
Lcmd: .asciz "cmd"
Lname: .asciz "name"
Lline: .asciz "line"
Lvalue: .asciz "value"
Lcode: .asciz "code"
Lcont: .asciz "continue"
Lc: .asciz "c"
Ls: .asciz "s"
Ln: .asciz "n"
Lnext: .asciz "next"
Lf: .asciz "f"
Lfinish: .asciz "finish"
Lb: .asciz "b"
Lbp: .asciz "break"
Ld: .asciz "d"
Ldel: .asciz "delete"
Lbl: .asciz "bl"
Lbps: .asciz "breakpoints"
Ll: .asciz "l"
Lls: .asciz "list"
Lbt: .asciz "bt"
Ltrace: .asciz "backtrace"
Lvars: .asciz "locals"
Lp: .asciz "p"
Lprint: .asciz "print"
Lset: .asciz "set"
Leval: .asciz "eval"
Lreload: .asciz "reload"
Lh: .asciz "h"
Lhelp: .asciz "help"
Lq: .asciz "q"
Lquit: .asciz "quit"
LhelpText:
    .ascii "Commands:\n"
    .ascii "  c / continue    s / step    n / next    f / finish\n"
    .ascii "  b <line> / d <line> / bl     l / list    bt / backtrace\n"
    .ascii "  locals    p <name>    set <name> = <value>\n"
    .asciz "  eval <expr>    eval fn <name>(...) { ... }    reload    q / quit\n"
LhelpJson: .asciz "{\"event\":\"help\",\"commands\":[\"continue\",\"step\",\"next\",\"finish\",\"break\",\"delete\",\"breakpoints\",\"list\",\"backtrace\",\"locals\",\"print\",\"set\",\"eval\",\"reload\",\"quit\"]}\n"

.text
LreadCommand:
    ENTER
    leaq DB_INPUT(%rbx),%r12
    xorl %r13d,%r13d
    xorl %r14d,%r14d
    movq $0,DB_KEY(%rbx)
    movq $0,DB_ARG(%rbx)
    movq $0,DB_VALUE(%rbx)
1:  xorl %edi,%edi
    leaq (%r12,%r13),%rsi
    movl $1,%edx
    callq _read
    testq %rax,%rax
    jg 2f
    jz 3f
    callq ___error
    cmpl $4,(%rax)
    je 1b
3:  testq %r13,%r13
    jnz 5f
    movl $-1,%eax
    LEAVE
2:  movzbl (%r12,%r13),%eax
    cmpb $10,%al
    je 5f
    testb %al,%al
    jz 4f
    cmpq $(DB_CMD_SIZE-1),%r13
    jae 4f
    incq %r13
    jmp 1b
4:  movl $1,%r14d
    jmp 1b
5:  testl %r14d,%r14d
    jnz LparseError
    movb $0,(%r12,%r13)
    callq LskipSpace
    IS_JSON
    jnz LparseJson
    cmpb $0,(%r12)
    je LparseError
    movq %r12,DB_KEY(%rbx)
    callq Lsplit
    movq %r12,DB_ARG(%rbx)
    movq DB_KEY(%rbx),%rdi
    leaq Lset(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz Lparsed
    callq Lsplit
    cmpb $61,(%r12)
    jne 6f
    incq %r12
    callq LskipSpace
6:  movq %r12,DB_VALUE(%rbx)
    jmp Lparsed
Lsplit:
    cmpb $0,(%r12)
    je 3f
    cmpb $61,(%r12)
    je 1f
    cmpb $32,(%r12)
    jbe 1f
    incq %r12
    jmp Lsplit
1:  movb $0,(%r12)
    incq %r12
LskipSpace:
    cmpb $0,(%r12)
    je 3f
    cmpb $32,(%r12)
    ja 3f
    incq %r12
    jmp LskipSpace
3:  retq

#include "debug_json.inc"

Ldispatch:
    SAME(Lc,Lcontinue)
    SAME(Lcont,Lcontinue)
    SAME(Ls,LstepInto)
    SAME(Lstep,LstepInto)
    SAME(Ln,LstepOver)
    SAME(Lnext,LstepOver)
    SAME(Lf,LstepOut)
    SAME(Lfinish,LstepOut)
    SAME(Lbt,Lbacktrace)
    SAME(Ltrace,Lbacktrace)
    SAME(Ll,LshowList)
    SAME(Lls,LshowList)
    SAME(Lbl,Lbreakpoints)
    SAME(Lbps,Lbreakpoints)
    SAME(Lvars,LshowLocals)
    SAME(Lh,LshowHelp)
    SAME(Lhelp,LshowHelp)
    SAME(Lq,LquitNow)
    SAME(Lquit,LquitNow)
    SAME(Lreload,LreloadFile)
    cmpq $0,DB_ARG(%rbx)
    je LbadArgs
    SAME(Lb,LaddBp)
    SAME(Lbp,LaddBp)
    SAME(Ld,LdeleteBp)
    SAME(Ldel,LdeleteBp)
    SAME(Lp,LprintLocal)
    SAME(Lprint,LprintLocal)
    SAME(Lset,LsetLocal)
    SAME(Leval,LevalSource)
    leaq Lunknown(%rip),%rsi
    jmp Lerror

LquitNow:
    IS_JSON
    jz 1f
    OUT(Lexit)
1:  xorl %edi,%edi
    callq _exit
LshowHelp:
    IS_JSON
    jz 1f
    OUT(LhelpJson)
    jmp Lcommand
1:  OUT(LhelpText)
    jmp Lcommand

.section __TEXT,__cstring,cstring_literals
LhSetBp: .asciz "[rush-dbg] breakpoint set at line %u\n"
LhDelBp: .asciz "[rush-dbg] breakpoint deleted at line %u\n"
LjSetBp: .asciz "{\"event\":\"breakpoint\",\"action\":\"set\",\"line\":%u}\n"
LjDelBp: .asciz "{\"event\":\"breakpoint\",\"action\":\"deleted\",\"line\":%u}\n"
LjListBp: .asciz "{\"event\":\"breakpoints\",\"lines\":["
LhListBp: .asciz "  line %u\n"
LhNoneBp: .asciz "  (no breakpoints)\n"
LhNoBp: .asciz "no breakpoint at that line"
Lu32: .asciz "%u"
.text
// eax = line. ecx = ordinal or count. CF means present.
LfindBp:
    xorl %ecx,%ecx
1:  cmpl DB_NUM_BP(%rbx),%ecx
    jae 2f
    cmpl %eax,DB_BREAKS(%rbx,%rcx,4)
    je 3f
    incl %ecx
    jmp 1b
2:  clc
    retq
3:  stc
    retq
LaddBp:
    xorl %r13d,%r13d
    jmp LeditBp
LdeleteBp:
    movl $1,%r13d
LeditBp:
    movq DB_ARG(%rbx),%rdi
    xorl %eax,%eax
1:  movzbl (%rdi),%ecx
    testl %ecx,%ecx
    jz 2f
    subl $48,%ecx
    cmpl $9,%ecx
    ja LbadArgs
    imull $10,%eax,%eax
    addl %ecx,%eax
    cmpl $MAX_SOURCE,%eax
    ja LbadArgs
    incq %rdi
    jmp 1b
2:  testl %eax,%eax
    jz LbadArgs
    movl %eax,%esi
    callq LfindBp
    setc %dl
    testl %r13d,%r13d
    jnz 3f
    testb %dl,%dl
    jnz 4f
    cmpl $DB_BP_LIMIT,%ecx
    jae LbadArgs
    movl %eax,DB_BREAKS(%rbx,%rcx,4)
    incl DB_NUM_BP(%rbx)
4:  leaq LjSetBp(%rip),%rdi
    leaq LhSetBp(%rip),%rax
    jmp 5f
3:  testb %dl,%dl
    jz 6f
    decl DB_NUM_BP(%rbx)
    movl DB_NUM_BP(%rbx),%eax
    movl DB_BREAKS(%rbx,%rax,4),%eax
    movl %eax,DB_BREAKS(%rbx,%rcx,4)
    leaq LjDelBp(%rip),%rdi
    leaq LhDelBp(%rip),%rax
5:  IS_JSON
    cmovzq %rax,%rdi
    callq Loutput
    jmp Lcommand
6:  leaq LhNoBp(%rip),%rsi
    jmp Lerror

Lbreakpoints:
    xorl %r12d,%r12d
    IS_JSON
    jz 1f
    OUT(LjListBp)
    jmp 2f
1:  cmpl $0,DB_NUM_BP(%rbx)
    jne 2f
    OUT(LhNoneBp)
2:  cmpl DB_NUM_BP(%rbx),%r12d
    jae 5f
    IS_JSON
    jz 3f
    testl %r12d,%r12d
    jz 4f
    OUT(Lcomma)
4:  movl DB_BREAKS(%rbx,%r12,4),%esi
    OUT(Lu32)
    jmp 6f
3:  movl DB_BREAKS(%rbx,%r12,4),%esi
    OUT(LhListBp)
6:  incl %r12d
    jmp 2b
5:  IS_JSON
    jz Lcommand
    OUT(LcloseArray)
    jmp Lcommand
