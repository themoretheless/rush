#include "../lazy_imports.inc"
#include "defs.inc"
// Only immediate execution enters this launcher. ARM64 checks and assembly
// output have no dependency on a target runtime or the host toolchain.
.const
Ldir:         .asciz "/tmp/rush-arm64.XXXXXX"
Lsource:      .asciz "%s/input.s"
Lobject:      .asciz "%s/input.o"
Lprogram:     .asciz "%s/program"
Lmode:        .asciz "wx"
Lstartup:     .asciz "arm64/aot_main.o"
Lruntime:     .asciz "arm64/librush_asm.a"
Lclang:       .asciz "/usr/bin/clang"
Larch:        .asciz "-arch"
Lcpu:         .asciz "arm64"
Lcompile:     .asciz "-c"
Lstrip:       .asciz "-Wl,-dead_strip,-e,_rush_cli_main"
LexprSource:  .asciz ""
Lout:         .asciz "-o"
LsystemPath:  .asciz "PATH=/usr/bin:/bin:/usr/sbin:/sbin"
Lfailure:     .ascii "rush: cannot build or launch ARM64 output on this host\n"
LfailureEnd:
// Apply the CLI worker count through the runtime's own setter, without
// mutating RUSH_THREADS or injecting a hidden argument into the program.
Lthreads:
    .ascii "\n.text\n.p2align 2\nLset_threads:\n"
    .ascii " mov w0, #%u\n b _rush_set_threads\n"
    .ascii ".section __DATA,__mod_init_func,mod_init_funcs\n"
    .asciz ".p2align 3\n.quad Lset_threads\n"
.section __DATA_CONST,__const
.p2align 3
LcompilerEnv: .quad LsystemPath, 0

// One invocation per CLI process. Reserve only address space for the
// argument vector. Its strings stay owned by the original process.
#define ARG_SLOTS (1024*1024/8)
.zerofill __DATA,__bss,Largs,(ARG_SLOTS*8),3

#define CAP 1024
#define RUN_DIR 0
#define RUN_SRC 32
#define RUN_OBJ 80
#define RUN_BIN 128
#define RUN_ARGS 176
#define RUN_AOT (RUN_ARGS+80)
#define RUN_LIB (RUN_AOT+CAP)
#define RUN_SPAWN (RUN_LIB+CAP)
#define RUN_SIZE (RUN_SPAWN+32)

// The fixed mkdtemp pattern and each literal suffix fit in 48 bytes.
.macro PRIVATE_PATH offset, format
    leaq \offset(%rsp),%rdi
    movl $48,%esi
    leaq \format(%rip),%rdx
    leaq RUN_DIR(%rsp),%rcx
    xorl %eax,%eax
    callq _snprintf
.endm

#define SET_ARG(i,addr) leaq addr,%rax ; movq %rax,(8*i)(%r14)
#define OPTION(i,label) SET_ARG(i,label(%rip))
#define FILENAME(i,path) SET_ARG(i,path(%rsp))

.text
// rdi = user arguments after --, esi = their count, edx = worker count
// (zero preserves the ARM64 runtime default), rcx = source name or NULL.
// The private CLI entry consumes argv[1] before exposing program arguments.
.private_extern _rx_arm64_run
_rx_arm64_run:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $RUN_SIZE,%rsp
    movq %rdi,%r12
    movl %esi,%r13d
    movl %edx,%ebx
    leaq LexprSource(%rip),%rax
    testq %rcx,%rcx
    cmovzq %rax,%rcx
    movq %rcx,Largs+8(%rip)
    cmpl $(ARG_SLOTS-3),%r13d
    ja Lfailed
    testl %r13d,%r13d
    jz 1f
    testq %r12,%r12
    jz Lfailed
1:  cmpl $RUSH_MAX_WORKERS,%ebx
    ja Lfailed

    // Resolve runtime assets relative to the canonical executable. The
    // compiler receives absolute paths even for a symlink or PATH launch.
    movl $CAP,RUN_ARGS(%rsp)
    leaq RUN_AOT(%rsp),%rdi
    leaq RUN_ARGS(%rsp),%rsi
    callq __NSGetExecutablePath
    testl %eax,%eax
    jnz Lfailed
    leaq RUN_AOT(%rsp),%rdi
    leaq RUN_LIB(%rsp),%rsi
    callq _realpath
    testq %rax,%rax
    jz Lfailed
    movq %rax,%rdi
    movl $47,%esi
    callq _strrchr
    testq %rax,%rax
    jz Lfailed
    movb $0,1(%rax)
    leaq RUN_AOT(%rsp),%rdi
    leaq RUN_LIB(%rsp),%rsi
    movl $CAP,%edx
    callq _strlcpy
    leaq RUN_AOT(%rsp),%rdi
    leaq Lstartup(%rip),%rsi
    movl $CAP,%edx
    callq _strlcat
    cmpq $CAP,%rax
    jae Lfailed
    leaq RUN_LIB(%rsp),%rdi
    leaq Lruntime(%rip),%rsi
    movl $CAP,%edx
    callq _strlcat
    cmpq $CAP,%rax
    jae Lfailed

    // Once the directory exists, expiry must unwind through cleanup.
    cmpl $1,_rx_deadline_state(%rip)
    jne 1f
    movl $2,_rx_deadline_state(%rip)
1:  leaq RUN_DIR(%rsp),%rdi
    leaq Ldir(%rip),%rsi
    movl $32,%edx
    callq _strlcpy
    leaq RUN_DIR(%rsp),%rdi
    callq _mkdtemp
    testq %rax,%rax
    jz Lfailed
    PRIVATE_PATH RUN_SRC, Lsource
    PRIVATE_PATH RUN_OBJ, Lobject
    PRIVATE_PATH RUN_BIN, Lprogram
    leaq RUN_SRC(%rsp),%rdi
    leaq Lmode(%rip),%rsi
    callq _fopen
    testq %rax,%rax
    jz LcleanupError
    movq %rax,%r14
    movq %rax,%rdi
    callq _rx_arm64_emit
    testl %eax,%eax
    jz LemitFailed
    testl %ebx,%ebx
    jz 1f
    movq %r14,%rdi
    leaq Lthreads(%rip),%rsi
    movl %ebx,%edx
    xorl %eax,%eax
    callq _fprintf
    testl %eax,%eax
    js LwriteFailed
1:  movq %r14,%rdi
    callq _fclose
    testl %eax,%eax
    jnz LcleanupError

    // Reuse one set of spawn attributes for both compiler stages and
    // the program. Keep the intermediate object inside our directory.
    leaq RUN_SPAWN(%rsp),%r15
    callq LspawnOpen
    testl %eax,%eax
    jnz LcleanupError
    leaq RUN_ARGS(%rsp),%r14
    OPTION(0,Lclang)
    OPTION(1,Larch)
    OPTION(2,Lcpu)
    OPTION(3,Lcompile)
    FILENAME(4,RUN_SRC)
    OPTION(5,Lout)
    FILENAME(6,RUN_OBJ)
    movq $0,56(%r14)
    callq LspawnCompiler
    testl %eax,%eax
    jnz LbuildFailed

    OPTION(3,Lstrip)
    FILENAME(4,RUN_OBJ)
    FILENAME(5,RUN_AOT)
    FILENAME(6,RUN_LIB)
    OPTION(7,Lout)
    FILENAME(8,RUN_BIN)
    movq $0,72(%r14)
    callq LspawnCompiler
    testl %eax,%eax
    jnz LbuildFailed

    leaq Largs(%rip),%r14
    leaq RUN_BIN(%rsp),%rax
    movq %rax,(%r14)
    leaq 16(%r14),%rdi
    movq %r12,%rsi
    movl %r13d,%ecx
    rep movsq
    movq $0,(%rdi)
    callq __NSGetEnviron
    movq (%rax),%r9
    callq Lspawn
    movl %eax,%ebx
    jmp LcloseSpawner
LbuildFailed:
    movl $-1,%ebx
LcloseSpawner:
    callq LspawnClose
    jmp Lcleanup
LemitFailed:
    movl $1,%ebx                 // the compiler already reported the error
    jmp LcloseStream
LwriteFailed:
    movl $-1,%ebx
LcloseStream:
    movq %r14,%rdi
    callq _fclose
    jmp Lcleanup
LcleanupError:
    movl $-1,%ebx
Lcleanup:
    leaq RUN_BIN(%rsp),%rdi
    callq _unlink
    leaq RUN_OBJ(%rsp),%rdi
    callq _unlink
    leaq RUN_SRC(%rsp),%rdi
    callq _unlink
    leaq RUN_DIR(%rsp),%rdi
    callq _rmdir
    testl %ebx,%ebx
    jns Lfinish
Lfailed:
    cmpl $3,_rx_deadline_state(%rip)
    je Lexpired
    movl $2,%edi
    leaq Lfailure(%rip),%rsi
    movl $(LfailureEnd-Lfailure),%edx
    callq _write
    movl $1,%ebx
Lfinish:
    // Do not overwrite an alarm delivered while handing the timer back.
    movl $2,%eax
    movl $1,%ecx
    cmpxchgl %ecx,_rx_deadline_state(%rip)
    cmpl $3,%eax
    je Lexpired
    movl %ebx,%eax
    addq $RUN_SIZE,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
Lexpired:
    callq _rx_timeout_exit
    ud2

#include "spawn.inc"
