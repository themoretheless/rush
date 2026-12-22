LpackedZero:
    xorl %eax,%eax
    retq

.globl _rush_asm_u8_eq
_rush_asm_u8_eq:
    CHECK(%rdi,1,LpackedZero)
    testq %rcx,%rcx
    jle LpackedZero
    cmpq STR_LEN_OFF(%rcx),%rdx
    jne LpackedZero
    SPAN(%rdi,%rsi,%rdx,%rax,LpackedZero)
    addq BUF_DATA_OFF(%rdi),%rsi
    leaq STR_DATA_OFF(%rcx),%rdi
    movq %rdi,%rax
    addq %rdx,%rax
    jo LpackedZero
    movq %rdx,%rcx
    shrq $3,%rcx
    repe cmpsq
    jne LpackedZero
    movl %edx,%ecx
    andl $7,%ecx
    repe cmpsb
    sete %al
    movzbl %al,%eax
    retq

.globl _rush_asm_u8_write_str
_rush_asm_u8_write_str:
    CHECK(%rdi,1,LbyteError)
    testq %rdx,%rdx
    jle LbyteError
    movq STR_LEN_OFF(%rdx),%rcx
    SPAN(%rdi,%rsi,%rcx,%rax,LbyteError)
    addq BUF_DATA_OFF(%rdi),%rsi
    movq %rsi,%rdi
    leaq STR_DATA_OFF(%rdx),%rsi
    movq %rsi,%rax
    addq %rcx,%rax
    jo LbyteError
    // A backwards copy handles a destination within the source.
    cmpq %rax,%rdi
    movq %rcx,%rax
    jae 2f
    cmpq %rsi,%rdi
    jbe 2f
1:  decq %rcx
    movb (%rsi,%rcx),%dl
    movb %dl,(%rdi,%rcx)
    testq %rcx,%rcx
    jnz 1b
    retq
2:  rep movsb
    retq

// Format into the leaf red zone before checking capacity. Division by
// ten uses the high product with ceil(2^67/10), including INT64_MIN.
.globl _rush_asm_u8_write_int
_rush_asm_u8_write_int:
    CHECK(%rdi,1,LbyteError)
    movq BUF_LEN_OFF(%rdi),%r8
    subq %rsi,%r8
    jbe LbyteError
    addq BUF_DATA_OFF(%rdi),%rsi
    movq %rsi,%rdi
    movq %rsp,%rsi
    movq %rdx,%r9
    movq %rdx,%rax
    negq %rax
    cmovsq %rdx,%rax
    movabsq $0xcccccccccccccccd,%r11
1:  movq %rax,%r10
    mulq %r11
    shrq $3,%rdx
    leaq (%rdx,%rdx,4),%rcx
    addq %rcx,%rcx
    subq %rcx,%r10
    addb $48,%r10b
    decq %rsi
    movb %r10b,(%rsi)
    movq %rdx,%rax
    testq %rax,%rax
    jnz 1b
    testq %r9,%r9
    jns 2f
    decq %rsi
    movb $45,(%rsi)
2:  movq %rsp,%rax
    subq %rsi,%rax
    cmpq %r8,%rax
    ja LbyteError
    movq %rax,%rcx
    rep movsb
    retq
