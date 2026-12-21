#include "layout.inc"
// Only the standalone CLI reads a single source file. Keep the extra byte
// to distinguish a source at the size limit from a truncated one.
.zerofill __DATA,__bss,Linput,MAX_SOURCE+1,4
.section __TEXT,__cstring,cstring_literals
Lver: .asciz "--version"
Lversion: .ascii "rush " ; .asciz RUSH_VERSION
Lisa: .asciz "--isa"
Larch: .asciz "x86_64"
Larm: .asciz "--target=arm64"
Ltarget: .asciz "--target=x86_64"
Lemit: .asciz "--emit-asm"
Ltools: .asciz "--code-mode"
Lai: .asciz "--ai"
LexplainFlag: .asciz "--explain"
Ldisasm: .asciz "--disasm"
LdebugFlag: .asciz "--debug"
LdebugJsonFlag: .asciz "--debug-json"
LinspectFlag: .asciz "--inspect-json"
LerrorFormat: .asciz "--error-format"
Lhuman: .asciz "human"
Ljson: .asciz "json"
Lthreads: .asciz "--threads"
Llimit: .asciz "--timeout-ms"
Ltest: .asciz "--test"
LhelpFlag: .asciz "--help"
Lh: .asciz "-h"
Lv: .asciz "-V"
Lcheck: .asciz "--check"
Lstatus: .asciz "--status"
LallowIO: .asciz "--io"
LargsStart: .asciz "--"
Leval: .asciz "-e"
Ldash: .asciz "-"
Lread: .asciz "rb"
Lusage: .asciz "rush [--target=x86_64|--target=arm64] [--explain CODE] [--io] [--test] [--code-mode] [--ai | --error-format human|json] [--threads N] [--timeout-ms MS] [--check | --emit-asm | --inspect-json] [--debug | --debug-json | --disasm] [--status] [-e expression | file | -] [-- args...]"
Lfault: .asciz "rush: runtime error"
Lio: .asciz "rush: cannot read source"
.text
.globl _main
_main:
    pushq %rbp
    movq %rsp,%rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $64,%rsp
    movq $0,32(%rsp)
    movl %edi,%r12d
    movq %rsi,%r13
    movq %rsi,%rdi
    callq _rx_try_tool
    xorl %r14d,%r14d
Largs:
    decl %r12d
    jle Lhelp
    addq $8,%r13
#define ARG(s,l) movq (%r13),%rdi ; leaq s(%rip),%rsi ; callq _strcmp ; testl %eax,%eax ; je l
    ARG(Lver,LshowVersion)
    ARG(Lv,LshowVersion)
    ARG(LhelpFlag,LhelpOk)
    ARG(Lh,LhelpOk)
    ARG(Lemit,Lemitting)
    ARG(Ltest,Ltesting)
    ARG(Ltools,LtoolMode)
    ARG(Lai,LjsonMode)
    ARG(LexplainFlag,Lexplain)
    ARG(LinspectFlag,Linspecting)
    ARG(Ldisasm,Ldump)
    ARG(LdebugFlag,Ldebug)
    ARG(LdebugJsonFlag,LdebugJson)
    ARG(LerrorFormat,Lformat)
    ARG(Lthreads,Lworkers)
    ARG(Llimit,Ltimer)
    ARG(Lisa,LshowArch)
    ARG(Ltarget,Lnative)
    ARG(Larm,LarmTarget)
    ARG(Lcheck,Lchecking)
    ARG(Lstatus,LexitStatus)
    ARG(LallowIO,LenableIO)
    ARG(Leval,Lexpression)
    ARG(Ldash,Lstdin)
    movq (%r13),%rdx
    movq %rdx,32(%rsp)
    callq LprogramArgs
    movq (%r13),%rdi
    leaq Lread(%rip),%rsi
    callq _fopen
    testq %rax,%rax
    jz LioError
    movq %rax,%r15
    jmp Lfile
LarmTarget:
    orl $CLI_ARM64,%r14d
    jmp Largs
Lnative:
    andl $~CLI_ARM64,%r14d
    jmp Largs
Ldump:
    orl $CLI_DISASM,%r14d
    jmp Largs
LdebugJson:
    orl $RX_DEBUG_JSON,%r14d
Ldebug:
    orl $RX_DEBUG,%r14d
    jmp Largs
Lstdin:
    testl $RX_DEBUG,%r14d
    jnz Lhelp
    leaq Ldash(%rip),%rdx
    movq %rdx,32(%rsp)
    callq LprogramArgs
    movq ___stdinp@GOTPCREL(%rip),%rax
    movq (%rax),%r15
Lfile:
    leaq Linput(%rip),%rdi
    movl $1,%esi
    movl $(MAX_SOURCE+1),%edx
    movq %r15,%rcx
    callq _fread
    movq %rax,%r12
    movq %r15,%rdi
    callq _ferror
    movl %eax,%r13d
    movq %r15,%rdi
    callq _fclose
    testl %r13d,%r13d
    jnz LioError
    leaq Linput(%rip),%rdi
    movq %r12,%rsi
    jmp Lcompile
Lexplain:
    cmpl $2,%r12d
    jb Lhelp
    movq 8(%r13),%rdi
    callq _rx_explain
    jmp Ldone
LhelpOk:
    leaq Lusage(%rip),%rdi
    jmp Lmessage
LtoolMode:
    orl $(RX_TOOLS|RX_REPORT_JSON),%r14d
    jmp Largs
Lformat:
    decl %r12d
    jle Lhelp
    addq $8,%r13
    ARG(Ljson,LjsonMode)
    ARG(Lhuman,LhumanMode)
    jmp Lhelp
LjsonMode:
    orl $RX_REPORT_JSON,%r14d
    jmp Largs
LhumanMode:
    andl $~RX_REPORT_JSON,%r14d
    jmp Largs
Lworkers:
    callq LnumberOption
    testl %eax,%eax
    jz Lhelp
    cmpl $RUSH_MAX_WORKERS,%eax
    ja Lhelp
    movl %eax,_rx_workers(%rip)
    jmp Largs
Ltimer:
    callq LnumberOption
    movl %eax,%edi
    callq _rx_timeout
    testl %eax,%eax
    jnz Lhelp
    jmp Largs
Ltesting:
    orl $8192,%r14d
    jmp Largs
Lemitting:
    orl $8,%r14d
    jmp Largs
Linspecting:
    orl $RX_INSPECT,%r14d
    jmp Largs
Lchecking:
    orl $16,%r14d
    jmp Largs
LexitStatus:
    orl $4,%r14d
    jmp Largs
LenableIO:
    orl $2,%r14d
    jmp Largs
Lexpression:
    decl %r12d
    jle Lhelp
    addq $8,%r13
    xorl %edx,%edx
    callq LprogramArgs
    movq (%r13),%rdi
    callq _strlen
    movq %rax,%rsi
    movq (%r13),%rdi
Lcompile:
    // Resolve capabilities once, after option parsing and before routing.
    testl $(RX_TOOLS|8192),%r14d
    jz 1f
    andl $~2,%r14d
1:  movl %r14d,%edx
    testl $RX_DEBUG,%edx
    jz 1f
    testl $(8|16|RX_INSPECT|RX_TOOLS|CLI_DISASM|CLI_ARM64),%edx
    jnz Lhelp
    movq 32(%rsp),%rcx
    callq _rx_debug_run
    jmp Ldone
1:  testl $CLI_DISASM,%edx
    jz 4f
    testl $(8|RX_INSPECT|RX_TOOLS|CLI_ARM64),%edx
    jnz Lhelp
    andl $~CLI_DISASM,%edx
4:  testl $CLI_ARM64,%edx
    jz 5f
    testl $RX_INSPECT,%edx
    jnz Lhelp
    movl %edx,%eax
    andl $24,%eax
    cmpl $24,%eax
    je Lhelp
    movq 40(%rsp),%rcx
    movl 48(%rsp),%r8d
    movq 32(%rsp),%r9
    callq _rx_arm64_cli
    jmp Ldone
5:  orl $32,%edx
    testl $RX_INSPECT,%edx
    jz 2f
    testl $8,%edx
    jnz Lhelp
    andl $~RX_INSPECT,%edx
    callq _rx_inspect_cli
    jmp 3f
2:  testl $8,%edx
    jz 1f
    testl $16,%edx
    jnz Lhelp
    andl $~8,%edx
    callq _rx_emit_asm
3:  testl %eax,%eax
    jnz Lok
    jmp LcompileError
1:  callq _rx_compile_cli
    movq %rax,%r15
    testq %r15,%r15
    jz LcompileError
    xorl %r12d,%r12d
    testl $CLI_DISASM,%r14d
    jz 1f
    movq %r15,%rdi
    callq _rx_disasm
    movl %eax,%r12d
    testl %eax,%eax
    jnz Lfree
1:  testl $16,%r14d
    jnz Lfree
    movq %r15,%rdi
    movq %rsp,%rsi
    callq _rush_asm_exec
    movl %eax,%r12d
Lfree:
    movq %r15,%rdi
    callq _rush_asm_free
    testl %r12d,%r12d
    jnz LruntimeError
    testl $16,%r14d
    jnz Lok
    cmpl $TY_CLI_PRINTED,RES_TY_OFF(%rsp)
    je Lok
    movq RES_VAL_OFF(%rsp),%rax
    testl $4,%r14d
    jz Lprint
    cmpq $255,%rax
    jbe Ldone
    movl $1,%eax
    jmp Ldone
Lprint:
    movl RES_TY_OFF(%rsp),%edx
    testl $RX_TOOLS,%r14d
    jz 1f
    callq _rush_print_json_scalar
    jmp Ldone
1:  callq _rush_print_scalar
    jmp Ldone
LshowVersion:
    leaq Lversion(%rip),%rdi
    jmp Lmessage
LshowArch:
    leaq Larch(%rip),%rdi
Lmessage:
    callq _puts
Lok:
    xorl %eax,%eax
    jmp Ldone
Lhelp:
    leaq Lusage(%rip),%rdi
    jmp Lerror
LioError:
    leaq Lio(%rip),%rdi
    jmp Lerror
LruntimeError:
    leaq Lfault(%rip),%rdi
    jmp Lerror
LcompileError:
    movl $1,%eax
    jmp Ldone
Lerror:
    movq ___stderrp@GOTPCREL(%rip),%rsi
    movq (%rsi),%rsi
    callq _fputs
    movq ___stderrp@GOTPCREL(%rip),%rsi
    movq (%rsi),%rsi
    movl $10,%edi
    callq _fputc
    movl $1,%eax
Ldone:
    addq $64,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    leave
    retq

// r13 points to the source operand. Everything after -- is program data.
LprogramArgs:
    xorl %edi,%edi
    xorl %esi,%esi
    cmpl $1,%r12d
    je 2f
    pushq %rdx
    movq 8(%r13),%rdi
    leaq LargsStart(%rip),%rsi
    callq _strcmp
    popq %rdx
    testl %eax,%eax
    jnz 1f
    leal -2(%r12),%edi
    leaq 16(%r13),%rsi
2:  movq %rsi,48(%rsp)
    movl %edi,56(%rsp)
    jmp _rx_io_args
1:  addq $8,%rsp
    jmp Lhelp

// Strict non-negative decimal CLI argument, bounded before conversion.
LnumberOption:
    decl %r12d
    jle 3f
    addq $8,%r13
    movq (%r13),%rdi
    xorl %eax,%eax
1:  movzbl (%rdi),%ecx
    subl $48,%ecx
    cmpl $9,%ecx
    ja 3f
    imulq $10,%rax,%rax
    addq %rcx,%rax
    cmpq $0x7fffffff,%rax
    ja 3f
    incq %rdi
    cmpb $0,(%rdi)
    jne 1b
    retq
3:  addq $8,%rsp
    jmp Lhelp
