#include "defs.inc"
// Exercise the library directly. No host Rush, shell compiler or assembler
// runs while the fixtures execute. Source and expected values stay shared.
.data
Lcases:
#ifdef LOOP_CASES
    .incbin "tests/cases/loops.cases"
#else
    .incbin "tests/cases/x64.cases"
    .byte 10
    .incbin "tests/cases/native_x64.cases"
    .byte 10
    .incbin "tests/cases/native_io.cases"
    .byte 10
    .incbin "tests/cases/native_numbers.cases"
    .byte 10
    .incbin "tests/cases/tuple.cases"
    .byte 10
    .incbin "tests/cases/record.cases"
    .byte 10
    .incbin "tests/cases/enum.cases"
    .byte 10
    .incbin "tests/cases/native_arrays.cases"
    .byte 10
    .incbin "tests/cases/native_io_more.cases"
    .byte 10
    .incbin "tests/cases/native_types.cases"
    .byte 10
    .incbin "tests/cases/native_codegen.cases"
    .byte 10
    .incbin "tests/cases/native_modules.cases"
    .byte 10
    .incbin "tests/cases/native_kernels.cases"
    .byte 10
    .incbin "tests/cases/native_diagnostics.cases"
    .byte 10
    .incbin "tests/cases/impl_ops_collections.cases"
    .byte 10
    .incbin "tests/cases/native_views.cases"
    .byte 10
    .incbin "tests/cases/native_region_scope.cases"
    .byte 10
    .incbin "tests/cases/native_parallel.cases"
#endif
    .byte 0
.const
Ldisasm: .asciz "mode: disasm"
Lmarker: .asciz "=== case: "
Lreject: .asciz "mode: fail_"
Lio: .asciz "flags: --io"
Ltest: .asciz "flags: --test"
Lfault: .asciz "mode: assert_fail"
Lexpect: .asciz "expect: "
Lerr: .asciz "FAILED: %s\n"
Lok: .asciz "Native x86_64 JIT and ABI: %d/%d cases passed\n"
Lconstant: .asciz "42"
Lbatch: .ascii "mut b=i64_buf(2);b[1]+=42;b[1]"
LbatchEnd:
LbatchSerial: .ascii "fn next()->int{return io_serial()};mut b=i64_buf(1);b[0]+=next();b[0]"
LbatchSerialEnd:
LbatchClock:
    .ascii "fn now()->int {let t=clock_ns();mut u=t;for i in 0..4096{u=clock_ns();if u>t {break}};return u}"
    .ascii "fn tick(cb:fn()->int)->int{return cb()};tick(()=>now())"
LbatchClockEnd:
LbatchDirectClock:
    .ascii "fn now()->int {let t=clock_ns();mut u=t;for i in 0..4096{u=clock_ns();if u>t {break}};return u}"
    .ascii "now()"
LbatchDirectClockEnd:
LbatchScalar: .ascii "let n=21;n*2"
LbatchScalarEnd:
LbatchFault: .ascii "1/0"
LbatchFaultEnd:
Lescape: .ascii "struct Box{n:i64_buf} fn init(){return Box{n:i64_buf(3)}} fn query(mut b:Box,k:int)->int {if k {b.n=i64_buf(k)};return len(b.n)}"
LescapeEnd:
LtoolSource: .ascii "let s=call_tool(\"test\",\"{}\"); len(s)+s[0]"
LtoolEnd:
Lresponse: .quad 2
    .ascii "ok"
Loversized: .quad -1
Lsession: .ascii "fn init(){return i64_buf(2)} fn query(mut b:i64_buf,k:int)->int { b[0]+=k; return b[0] }"
LsessionEnd:
Lstrings: .ascii "fn init(){return 1} fn query(s:int,k:str)->int { return s+len(k)+k[0] }"
LstringsEnd:
Lkey: .quad 3
    .ascii "abc"
Lvector: .double 1.0,2.0,3.0,4.0
Ldot: .double 30.0
Ltol: .double 0.000000500001
.text
LnullCallback:
    xorl %eax,%eax
    retq
LoversizedCallback:
    leaq Loversized(%rip),%rax
    retq
Lcallback:
    xorl %eax,%eax
    cmpq $4,%rsi
    jne 1f
    cmpl $0x74736574,(%rdi)
    jne 1f
    cmpq $2,%rcx
    jne 1f
    cmpw $0x7d7b,(%rdx)
    jne 1f
    leaq Lresponse(%rip),%rax
1:  retq
.globl _main
_main:
    pushq %rbp
    movq %rsp,%rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $96,%rsp
    leaq Lconstant(%rip),%rdi
    movl $2,%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    movq %rax,%r15
    testq %rax,%rax
    jz LbadABI
    movq %rax,%rdi
    movq %rsp,%rsi
    callq _rush_asm_try_constant
    cmpl $1,%eax
    jne LbadABI
    cmpq $42,(%rsp)
    jne LbadABI
    movq %r15,%rdi
    movq %rsp,%rsi
    movl $8,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    movl $8,%ecx
1:  cmpq $42,-8(%rsp,%rcx,8)
    jne LbadABI
    loop 1b
    movq %r15,%rdi
    callq _rush_asm_free
    // Batch calls must reset the used arena between individual iterations.
    leaq Lbatch(%rip),%rdi
    movl $(LbatchEnd-Lbatch),%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq %rsp,%rsi
    movl $8,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    movq %rsp,%rdi
    movl $8,%ecx
    movl $42,%eax
    repe scasq
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    // A host call hidden behind a Rush call must run once per element.
    leaq LbatchSerial(%rip),%rdi
    movl $(LbatchSerialEnd-LbatchSerial),%esi
    movl $2,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq %rsp,%rsi
    movl $7,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    movq (%rsp),%rax
    movl $1,%ecx
1:  incq %rax
    cmpq %rax,(%rsp,%rcx,8)
    jne LbadABI
    incl %ecx
    cmpl $7,%ecx
    jb 1b
    cmpq $42,56(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    // No --io flag here. The indirect call alone must inhibit broadcast.
    leaq LbatchClock(%rip),%rdi
    movl $(LbatchClockEnd-LbatchClock),%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq %rsp,%rsi
    movl $7,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    movq (%rsp),%rax
    cmpq %rax,48(%rsp)
    jbe LbadABI
    cmpq $42,56(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    // No --io flag and no indirect delegate: direct clock_ns() in a callee must inhibit broadcast via RX_HOST_CALL.
    leaq LbatchDirectClock(%rip),%rdi
    movl $(LbatchDirectClockEnd-LbatchDirectClock),%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq %rsp,%rsi
    movl $7,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    movq (%rsp),%rax
    cmpq %rax,48(%rsp)
    jbe LbadABI
    cmpq $42,56(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    // The scalar path must update exactly one word, and leave the
    // destination untouched when the first evaluation faults.
    leaq LbatchScalar(%rip),%rdi
    movl $(LbatchScalarEnd-LbatchScalar),%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq $-1,(%rsp)
    movq $-2,8(%rsp)
    movq %rsp,%rsi
    movl $1,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jnz LbadABI
    cmpq $42,(%rsp)
    jne LbadABI
    cmpq $-2,8(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    leaq LbatchFault(%rip),%rdi
    movl $(LbatchFaultEnd-LbatchFault),%esi
    xorl %edx,%edx
    callq _rush_asm_compile
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movq %rsp,%rsi
    movl $8,%edx
    callq _rush_asm_exec_i64_many
    testl %eax,%eax
    jz LbadABI
    cmpq $42,(%rsp)
    jne LbadABI
    cmpq $-2,8(%rsp)
    jne LbadABI
    cmpq $42,56(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_free
    // A rejected scratch write must leave the persistent object intact.
    leaq Lescape(%rip),%rdi
    movl $(LescapeEnd-Lescape),%esi
    callq _rush_asm_session_new
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movl $9,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jz LbadABI
    movq %r15,%rdi
    xorl %esi,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jnz LbadABI
    cmpq $3,(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_session_free
    leaq Lsession(%rip),%rdi
    movl $(LsessionEnd-Lsession),%esi
    callq _rush_asm_session_new
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    movl $10,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jnz LbadABI
    cmpq $10,(%rsp)
    jne LbadABI
    movq %r15,%rdi
    movl $32,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jnz LbadABI
    cmpq $42,(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_session_free
    leaq Lstrings(%rip),%rdi
    movl $(LstringsEnd-Lstrings),%esi
    callq _rush_asm_session_new
    testq %rax,%rax
    jz LbadABI
    movq %rax,%r15
    movq %rax,%rdi
    leaq Lkey(%rip),%rsi
    movq %rsp,%rdx
    callq _rush_asm_session_run_str
    testl %eax,%eax
    jnz LbadABI
    cmpq $101,(%rsp)
    jne LbadABI
    movq %r15,%rdi
    callq _rush_asm_session_free
    leaq Lvector(%rip),%rsi
    movq %rsi,%rdx
    movq %rsi,%rcx
    movq %rsi,%r8
    movq %rsi,%r9
    movq %rsi,(%rsp)
    movq %rsi,8(%rsp)
    movq %rsi,16(%rsp)
    leaq 32(%rsp),%rdi
    callq _rush_simd_vec4_dot4
    movq Ldot(%rip),%rax
    movl $4,%ecx
1:  cmpq %rax,24(%rsp,%rcx,8)
    jne LbadABI
    loop 1b
#define CHECK_CALLBACK(n) callq LcheckCallback ; testl %eax,%eax ; jnz LbadABI ; cmpq $n,RES_VAL_OFF(%rsp) ; jne LbadABI
    leaq Lcallback(%rip),%rdi
    CHECK_CALLBACK(113)
    leaq LnullCallback(%rip),%rdi
    CHECK_CALLBACK(0)
    leaq LoversizedCallback(%rip),%rdi
    CHECK_CALLBACK(0)
    xorl %edi,%edi
    CHECK_CALLBACK(147)
#undef CHECK_CALLBACK
    leaq Lcases(%rip),%r12
    xorl %r13d,%r13d
Lnext:
    addq $10,%r12
    movq %r12,%rdi
    movl $10,%esi
    callq _strchr
    testq %rax,%rax
    jz LbadABI
    movb $0,(%rax)
    leaq 1(%rax),%r14
    movq %r14,%rdi
    leaq Lmarker(%rip),%rsi
    callq _strstr
    movq %rax,64(%rsp)
    testq %rax,%rax
    jz 1f
    movb $0,(%rax)
1:
#ifdef LOOP_CASES
    // Four ARM instruction-word assertions only apply to the ARM emitter.
    movq %r12,%rdi
    leaq Ldisasm(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jnz Ladvance
#endif
    movq %r12,%rdi
    leaq Lio(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    setne %al
    movzbl %al,%r15d
    addl %r15d,%r15d
    movq %r12,%rdi
    leaq Ltest(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz 1f
    orl $8192,%r15d
1:  movq %r14,%rdi
    callq _strlen
    movq %r14,%rdi
    movq %rax,%rsi
    movl %r15d,%edx
    callq _rush_asm_compile
    movq %rax,%r15
    movq %r12,%rdi
    leaq Lreject(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz Lexecute
    testq %r15,%r15
    jnz Lfailed
    jmp Lpassed
Lexecute:
    testq %r15,%r15
    jz Lfailed
    movq %r15,%rdi
    movq %rsp,%rsi
    callq _rush_asm_exec
    movl %eax,72(%rsp)
    movq %r12,%rdi
    leaq Lfault(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    je Lresult
    cmpl $0,72(%rsp)
    je Lfailed
    jmp Lpassed
Lresult:
    cmpl $0,72(%rsp)
    jne Lfailed
    cmpq $0,RES_OK_OFF(%rsp)
    jne Lfailed
    cmpq $0,RES_BYTES_OFF(%rsp)
    je Lfailed
    movq %r12,%rdi
    leaq Lexpect(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz Lfailed
    leaq 8(%rax),%rdi
    movq %rdi,88(%rsp)
    leaq 80(%rsp),%rsi
    cmpq $TY_FLOAT,RES_TY_OFF(%rsp)
    je Lfloat
    movl $10,%edx
    callq _strtoll
    cmpq RES_VAL_OFF(%rsp),%rax
    jne Lfailed
    jmp LendNumber
Lfloat:
    callq _strtod
    subsd RES_VAL_OFF(%rsp),%xmm0
    movq %xmm0,%rax
    btrq $63,%rax
    movq %rax,%xmm0
    ucomisd Ltol(%rip),%xmm0
    jp Lfailed
    ja Lfailed
LendNumber:
    // Reject a numeric prefix (e.g. an integer result for expect: 3.5).
    movq 80(%rsp),%rax
    cmpq 88(%rsp),%rax
    je Lfailed
1:  cmpb $32,(%rax)
    jne 2f
    incq %rax
    jmp 1b
2:  cmpb $0,(%rax)
    je Lpassed
    cmpb $'|',(%rax)
    jne Lfailed
Lpassed:
    movq %r15,%rdi
    callq _rush_asm_free
    incl %r13d
Ladvance:
    movq 64(%rsp),%r12
    testq %r12,%r12
    jnz Lnext
    leaq Lok(%rip),%rdi
    movl %r13d,%esi
    movl %esi,%edx
    xorl %eax,%eax
    callq _printf
    xorl %eax,%eax
    jmp Ldone
Lfailed:
    movq %r15,%rdi
    callq _rush_asm_free
    leaq Lerr(%rip),%rdi
    movq %r12,%rsi
    xorl %eax,%eax
    callq _printf
LbadABI:
    movl $1,%eax
Ldone:
    addq $96,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    leave
    retq


// Write directly into the caller's result buffer, then tail-call eval.
LcheckCallback:
    pushq %rbp
    callq _rush_code_mode_set_handler
    popq %rbp
    leaq LtoolSource(%rip),%rdi
    movl $(LtoolEnd-LtoolSource),%esi
    movl $4096,%edx
    leaq 8(%rsp),%rcx
    jmp _rush_asm_eval
