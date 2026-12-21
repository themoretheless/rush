// Matrix lanes group four adjacent signed bytes per row. The dimension
// limit keeps all exact signed accumulators below INT32_MAX.
#define TILE_SHAPE(mat,pitch,dim,fail) \
    cmpq $0x7fffffff,pitch ; ja fail ; \
    testq dim,dim ; jz fail ; testq $3,dim ; jnz fail ; \
    cmpq $131072,dim ; jae fail ; \
    movq pitch,%rax ; imulq dim,%rax ; cmpq (mat),%rax ; ja fail

Ltile8:
    movl $1,%eax
    jmp LtileRows
Ltile8x4:
    movl $4,%eax
LtileRows:
    movd %eax,%xmm2
    DISJOINT(%rdi,%rdx,Linvalid)
    TILE_SHAPE(%rdx,%r8,%r9,Linvalid)
    movd %xmm2,%r10d
    movq %r8,%rax
    subq %rcx,%rax
    jb Linvalid
    cmpq %r10,%rax
    jb Linvalid
    movq %r9,%r11
    imulq %r10,%r11
    SPAN(%rdi,%rsi,%r11,%rax,Linvalid)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rdx),%rdi
    shlq $5,%rcx
    addq %rcx,%rdi
    shlq $5,%r8
1:  movq %r9,%rcx
    movq %rdi,%rdx
2:  movdqu (%rsi),%xmm0
    movdqu 16(%rsi),%xmm1
    movdqu %xmm0,(%rdx)
    movdqu %xmm1,16(%rdx)
    addq $32,%rsi
    addq %r8,%rdx
    subq $4,%rcx
    jnz 2b
    addq $32,%rdi
    decq %r10
    jnz 1b
    xorl %eax,%eax
    retq

// Pack four widened u8 slots into signed i16 lanes for SSE2 pmaddwd.
.macro SIGNED_LANES ptr,dst
    movdqu (\ptr),\dst
    movdqu 16(\ptr),%xmm3
    shufps $(0x88),%xmm3,\dst
    packssdw \dst,\dst
    psllw $(8),\dst
    psraw $(8),\dst
.endm
Lmatvec8:
    DISJOINT(8(%rsp),16(%rsp),Linvalid)
    TILE_SHAPE(%rdx,%rcx,%r9,Linvalid)
    SPAN(%rdi,%rsi,%r9,%rax,Linvalid)
    cmpq %rcx,%r8
    ja Linvalid
    leaq 3(%r8),%r10
    andq $-4,%r10
    cmpq %rcx,%r10
    ja Linvalid
    movq 8(%rsp),%rax
    cmpq (%rax),%r8
    ja Linvalid
    movq 16(%rsp),%rax
    cmpq (%rax),%r8
    ja Linvalid
    shrq $1,%r10
    cmpq (%rax),%r10
    ja Linvalid
    testq %r8,%r8
    jz LkernelBad
    movq BUF_DATA(%rax),%r10
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rdx),%rdx
    shlq $5,%rcx
    pushq %rcx
    movq %r10,%rdi
    movq %r8,%rcx
    xorl %eax,%eax
    rep stosq
    popq %rcx
1:  SIGNED_LANES %rsi,%xmm0
    movq %xmm0,%rax
    testq %rax,%rax
    jz 3f
    movq %rdx,%rdi
    xorl %r11d,%r11d
2:  SIGNED_LANES %rdi,%xmm1
    pmaddwd %xmm0,%xmm1
    movaps %xmm1,%xmm2
    psrlq $32,%xmm2
    paddd %xmm2,%xmm1
    movd %xmm1,%eax
    addl %eax,(%r10,%r11,8)
    addq $32,%rdi
    incq %r11
    cmpq %r8,%r11
    jb 2b
3:  addq $32,%rsi
    addq %rcx,%rdx
    subq $4,%r9
    jnz 1b
    movq 8(%rsp),%rax
    movq BUF_DATA(%rax),%rdi
4:  cvtsi2sdl -8(%r10,%r8,8),%xmm0
    mulsd -8(%rdi,%r8,8),%xmm0
    movsd %xmm0,-8(%r10,%r8,8)
    decq %r8
    jnz 4b
    xorl %eax,%eax
    retq

// Sparse input consists of consecutive little-endian (u32 index, f32
// value) pairs. The sorted index requirement also rejects duplicates.
#define CHECK_PAIRS(input,off,n,tmp,fail) \
    movq (input),tmp ; subq off,tmp ; jb fail ; shrq $3,tmp ; cmpq n,tmp ; jb fail
Lscatter32:
    DISJOINT(%rdi,%rcx,Linvalid)
    CHECK_PAIRS(%rdi,%rsi,%rdx,%rax,Linvalid)
    movq (%rcx),%rax
    subq %r8,%rax
    jb Linvalid
    shrq $2,%rax
    cmpq %r9,%rax
    jb Linvalid
    cmpq %r9,%rdx
    ja Linvalid
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rcx),%rdi
    leaq (%rdi,%r8,8),%rdi
    movq %rdi,%r8
    leaq (,%r9,4),%rcx
    xorl %eax,%eax
    rep stosq
    testq %rdx,%rdx
    jz 2f
    xorl %r10d,%r10d
1:  LOAD_FLOAT %rsi,%xmm0
    movd %xmm0,%eax
    cmpq %r10,%rax
    jb Linvalid
    cmpq %r9,%rax
    jae Linvalid
    leaq 1(%rax),%r10
    shlq $5,%rax
    movdqu (%rsi),%xmm0
    movdqu 16(%rsi),%xmm1
    movdqu %xmm0,(%r8,%rax)
    movdqu %xmm1,16(%r8,%rax)
    addq $32,%rsi
    decq %rdx
    jnz 1b
2:  xorl %eax,%eax
    retq

// Directly populate the non-zero lanes of a fresh, zeroed matrix row.
// Recheck every index on the second pass before deriving its address.
LsparseTile8:
    DISJOINT(%rdi,%rcx,LunitBad)
    movq 8(%rsp),%r11
    TILE_SHAPE(%rcx,%r9,%r11,LunitBad)
    cmpq %r9,%r8
    jae LunitBad
    cmpq %r11,%rdx
    ja LunitBad
    CHECK_PAIRS(%rdi,%rsi,%rdx,%rax,LunitBad)
    testq %rdx,%rdx
    jz LzeroDot
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rcx),%rdi
    shlq $5,%r8
    addq %r8,%rdi
    movq %rdx,%r8
    movq %rsi,%r10
    xorl %ecx,%ecx
    NORM_INIT
1:  LOAD_FLOAT %r10,%xmm0
    movd %xmm0,%eax
    cmpq %rcx,%rax
    jb 4f
    cmpq %r11,%rax
    jae 4f
    leaq 1(%rax),%rcx
    andl $3,%eax
    LOAD_FLOAT %r10,%xmm0
    NORM_VALUE
    addsd (%rsp,%rax,8),%xmm0
    movsd %xmm0,(%rsp,%rax,8)
    decq %r8
    jnz 1b
    NORM_REDUCE
    callq LunitScale
    jc 3f
    movq %rax,%xmm5
    movq %r10,%xmm6
2:  LOAD_FLOAT %rsi,%xmm0
    movd %xmm0,%r8d
    cmpq %r11,%r8
    jae LunitBad
    movq %r8,%r10
    andq $-4,%r10
    imulq %r9,%r10
    andl $3,%r8d
    addq %r10,%r8
    LOAD_FLOAT %rsi,%xmm0
    QUANTIZE
    movq %rdx,(%rdi,%r8,8)
    movq %xmm6,%r10
    cmpq %r10,%rsi
    jb 2b
    movq %xmm5,%rax
3:  retq
4:  addq $32,%rsp
    jmp LunitBad
#undef CHECK_PAIRS
#undef TILE_SHAPE
