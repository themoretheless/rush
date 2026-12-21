// Exact integer periodic reduction for:
//   range_iter(start, end) | [map(p => p * a + b)] | [filter(q => q % d ==/!= 0)] | sum()/count()
// Zero fixups, works in both JIT and AOT. Preserves r9/r10/r11 and rbx/r12-r15
// at runtime. Falls back to the exact serial pipeline on any mismatch,
// negative start, end <= start, short range, or affine overflow.

#define PR_A     0
#define PR_B     8
#define PR_STEP  16
#define PR_FIRST 24
#define PR_FLAGS 32      // bit 0: count, bit 1: complement (!= 0)
#define PR_END   40      // token cursor just after terminal ')'
#define PR_SIZE  48

// Probe pipeline stages at %r14 without advancing %r14.
// %rdi = pointer to PR_SIZE-byte output struct.
// Returns CF=0 on match (struct filled + modular period solved), CF=1 on miss.
LtryPeriodic:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%rbx
    movq $1,PR_A(%rbx)
    movq $0,PR_B(%rbx)
    movq $1,%r15                // d = 1
    xorl %r12d,%r12d            // flags = 0
    xorl %r13d,%r13d            // bit0=map, bit1=filter
    movq %r14,%rsi

LprStage:
    cmpl $TOK_PIPE,(%rsi)
    jne LprMiss
    cmpl $TOK_IDENT,STEP(%rsi)
    jne LprMiss
    cmpl $TOK_LPAREN,(2*STEP)(%rsi)
    jne LprMiss
    movq (STEP+8)(%rsi),%rdx
    cmpl $0x0070616d,(%rdx)     // "map\0"
    je LprMap
    movabsq $0x7265746c6966,%rax // "filter\0\0"
    cmpq %rax,(%rdx)
    je LprFilter
    cmpl $0x006d7573,(%rdx)     // "sum\0"
    je LprSum
    cmpl $0x6e756f63,(%rdx)     // "coun"
    jne LprMiss
    cmpw $0x0074,4(%rdx)        // "t\0"
    jne LprMiss
    orl $1,%r12d
LprSum:
    cmpl $TOK_RPAREN,(3*STEP)(%rsi)
    jne LprMiss
    addq $(4*STEP),%rsi
    movq %rsi,PR_END(%rbx)
    jmp LprSolve

LprMap:
    testl $3,%r13d
    jnz LprMiss                 // at most one map, before filter
    orl $1,%r13d
    addq $(3*STEP),%rsi
    cmpl $TOK_IDENT,(%rsi)
    jne LprMiss
    movq 8(%rsi),%rax
    cmpl $TOK_FAT_ARROW,STEP(%rsi)
    jne LprMiss
    cmpl $TOK_IDENT,(2*STEP)(%rsi)
    jne LprMiss
    cmpq %rax,(2*STEP+8)(%rsi)
    jne LprMiss
    cmpl $TOK_STAR,(3*STEP)(%rsi)
    jne LprMiss
    cmpl $TOK_INT,(4*STEP)(%rsi)
    jne LprMiss
    movq (4*STEP+8)(%rsi),%rcx  // a
    testq %rcx,%rcx
    js LprMiss
    movabsq $(1<<50),%rax
    cmpq %rax,%rcx
    ja LprMiss
    movq %rcx,PR_A(%rbx)
    cmpl $TOK_RPAREN,(5*STEP)(%rsi)
    jne 1f
    addq $(6*STEP),%rsi
    jmp LprStage
1:  cmpl $TOK_PLUS,(5*STEP)(%rsi)
    jne LprMiss
    cmpl $TOK_INT,(6*STEP)(%rsi)
    jne LprMiss
    movq (6*STEP+8)(%rsi),%rcx  // b
    testq %rcx,%rcx
    js LprMiss
    movq %rcx,PR_B(%rbx)
    cmpl $TOK_RPAREN,(7*STEP)(%rsi)
    jne LprMiss
    addq $(8*STEP),%rsi
    jmp LprStage

LprFilter:
    testl $2,%r13d
    jnz LprMiss
    orl $2,%r13d
    addq $(3*STEP),%rsi
    cmpl $TOK_IDENT,(%rsi)
    jne LprMiss
    movq 8(%rsi),%rax
    cmpl $TOK_FAT_ARROW,STEP(%rsi)
    jne LprMiss
    cmpl $TOK_IDENT,(2*STEP)(%rsi)
    jne LprMiss
    cmpq %rax,(2*STEP+8)(%rsi)
    jne LprMiss
    cmpl $TOK_PERCENT,(3*STEP)(%rsi)
    jne LprMiss
    cmpl $TOK_INT,(4*STEP)(%rsi)
    jne LprMiss
    movq (4*STEP+8)(%rsi),%r15  // d
    testq %r15,%r15
    jle LprMiss
    cmpq $256,%r15
    ja LprMiss
    movl (5*STEP)(%rsi),%eax
    cmpl $TOK_EQEQ,%eax
    je 1f
    cmpl $TOK_NEQ,%eax
    jne LprMiss
    orl $2,%r12d
1:  cmpl $TOK_INT,(6*STEP)(%rsi)
    jne LprMiss
    cmpq $0,(6*STEP+8)(%rsi)
    jne LprMiss
    cmpl $TOK_RPAREN,(7*STEP)(%rsi)
    jne LprMiss
    addq $(8*STEP),%rsi
    jmp LprStage

LprSolve:
    // Solve a*i + b == 0 (mod d) in O(d). Minimal period in step, first hit in first_idx.
    movq PR_A(%rbx),%rax
    xorl %edx,%edx
    divq %r15
    movq %rdx,%r8               // a % d
    movq PR_B(%rbx),%rax
    xorl %edx,%edx
    divq %r15
    movq %rdx,%r9               // b % d
    movq %r9,%r10               // cur = b % d
    xorl %ecx,%ecx              // i = 0
    movq $-1,%r11               // first_idx = -1
1:  testq %r10,%r10
    jnz 2f
    movq %rcx,%r11
2:  addq %r8,%r10
    cmpq %r15,%r10
    jb 3f
    subq %r15,%r10
3:  incq %rcx
    cmpq %r9,%r10
    jne 1b
    testq %r11,%r11
    jns 4f
    movl $1,%ecx                // no solution: complement full range
    xorl $2,%r12d
    xorl %r11d,%r11d
4:  movq %rcx,PR_STEP(%rbx)
    movq %r11,PR_FIRST(%rbx)
    movq %r12,PR_FLAGS(%rbx)
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    clc
    retq

LprMiss:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    stc
    retq

// Evaluate periodic reduction at compile time for literal bounds.
// %rdi = PR_SIZE struct, %rsi = start, %rdx = end.
// Returns CF=0, %rax = result or CF=1 on fallback.
LperiodReduce:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%rbx
    testq %rsi,%rsi
    js 9f
    movq %rdx,%r12
    subq %rsi,%r12              // len = end - start
    jle 9f
    movq PR_STEP(%rbx),%r13
    leaq (,%r13,4),%rax
    cmpq %rax,%r12
    jb 9f
    movq PR_A(%rbx),%r14
    movq PR_B(%rbx),%r15
    leaq -1(%rdx),%rax
    mulq %r14
    testq %rdx,%rdx
    jnz 9f
    addq %r15,%rax
    jc 9f
    testq %rax,%rax
    js 9f
    movq %rax,%r10              // last_val
    movq %rsi,%r11
    imulq %r14,%r11
    addq %r15,%r11              // first_val
    movq PR_FLAGS(%rbx),%r8
    cmpq $1,%r13
    jne 5f
    xorl %eax,%eax
    testq $2,%r8
    jnz 8f
    movq %r12,%rax
    testq $1,%r8
    jnz 8f
    movq %r11,%rcx
    addq %r10,%rcx
    testb $1,%al
    jz 1f
    shrq $1,%rcx
    jmp 2f
1:  shrq $1,%rax
2:  imulq %rcx,%rax
    jmp 8f
5:  movq %rsi,%rax
    xorl %edx,%edx
    divq %r13
    movq PR_FIRST(%rbx),%rcx
    subq %rdx,%rcx
    jae 6f
    addq %r13,%rcx
6:  movq %r12,%rax
    decq %rax
    subq %rcx,%rax
    xorl %edx,%edx
    divq %r13
    incq %rax                   // k
    testq $1,%r8
    jz 7f
    testq $2,%r8
    jz 8f
    subq %rax,%r12
    movq %r12,%rax
    jmp 8f
7:  movq %rcx,%r9
    imulq %r14,%r9
    addq %r11,%r9               // first_match
    movq %rax,%rcx
    decq %rcx
    movq %rax,%rsi
    testb $1,%al
    jz 71f
    shrq $1,%rcx
    jmp 72f
71: shrq $1,%rsi
72: imulq %rcx,%rsi             // k*(k-1)/2
    movq %r14,%rcx
    imulq %r13,%rcx             // a*step
    imulq %rcx,%rsi
    imulq %r9,%rax
    addq %rsi,%rax
    testq $2,%r8
    jz 8f
    movq %r11,%rcx
    addq %r10,%rcx
    testb $1,%r12b
    jz 73f
    shrq $1,%rcx
    jmp 74f
73: shrq $1,%r12
74: imulq %rcx,%r12
    subq %rax,%r12
    movq %r12,%rax
8:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    clc
    retq
9:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    stc
    retq

// Helpers to emit movabsq $imm64 into %rcx / %rdx / %r8 safely via Lcopy.
LprEmitMovRcx:
    pushq %rax
    BEGIN
    .byte 0x48,0xb9
    .quad 0
    END
    popq %rax
    movq %rax,-8(%r15)
    retq
LprEmitMovRdx:
    pushq %rax
    BEGIN
    .byte 0x48,0xba
    .quad 0
    END
    popq %rax
    movq %rax,-8(%r15)
    retq
LprEmitMovR8:
    pushq %rax
    BEGIN
    .byte 0x49,0xb8
    .quad 0
    END
    popq %rax
    movq %rax,-8(%r15)
    retq

// Emit inline O(1) periodic fast path for dynamic bounds (start in slot ebx,
// end in slot ebx+1). %rdi = PR_SIZE struct. Returns %rax = done_jmp patch site
// to bind right after the fallback serial pipeline finishes.
LemitPeriodicInline:
    pushq %rbx
    pushq %r12
    pushq %rdi                  // save PR_SIZE* across Lload (Lload clobbers r12d)
    movl %ebx,%eax
    callq Lload
    BEGIN
    movq %rax,%rsi              // start
    END
    leal 1(%rbx),%eax
    callq Lload
    BEGIN
    movq %rax,%rcx              // end
    END
    popq %rbx                   // rbx = PR_SIZE*
    subq $56,%rsp               // 0..47: 6 fallback jumps, 48: done_jmp patch site
    // fb0: start < 0
    BEGIN
    testq %rsi,%rsi
    .byte 0x0f,0x88
    END
    callq Lhole
    movq %rax,(%rsp)
    // fb1: len = end - start <= 0
    BEGIN
    movq %rcx,%rdi
    subq %rsi,%rdi
    .byte 0x0f,0x8e
    END
    callq Lhole
    movq %rax,8(%rsp)
    // fb2: len < 4 * step (always 32-bit immediate)
    movq PR_STEP(%rbx),%rax
    shlq $2,%rax
    movq %rax,48(%rsp)          // temp
    BEGIN
    .byte 0x48,0x81,0xff
    .long 0
    END
    movq 48(%rsp),%rax
    movl %eax,-4(%r15)
    BEGIN
    .byte 0x0f,0x82
    END
    callq Lhole
    movq %rax,16(%rsp)
    // fb3/fb4/fb5: last_val = (end - 1) * a + b overflow / negative
    BEGIN
    leaq -1(%rcx),%rax
    END
    movq PR_A(%rbx),%rax
    callq LprEmitMovR8
    BEGIN
    mulq %r8
    testq %rdx,%rdx
    .byte 0x0f,0x85
    END
    callq Lhole
    movq %rax,24(%rsp)
    movq PR_B(%rbx),%rax
    callq LprEmitMovR8
    BEGIN
    addq %r8,%rax
    .byte 0x0f,0x82
    END
    callq Lhole
    movq %rax,32(%rsp)
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x88
    END
    callq Lhole
    movq %rax,40(%rsp)
    // Save last_val in %r8, compute first_val = start * a + b in %rcx.
    BEGIN
    movq %rax,%r8
    movq %rsi,%rax
    END
    movq PR_A(%rbx),%rax
    callq LprEmitMovRcx
    BEGIN
    imulq %rcx,%rax
    END
    movq PR_B(%rbx),%rax
    callq LprEmitMovRcx
    BEGIN
    addq %rcx,%rax
    movq %rax,%rcx              // %rcx = first_val, %r8 = last_val, %rsi = start, %rdi = len
    END

    cmpq $1,PR_STEP(%rbx)
    jne LpiStepGt1
    movq PR_FLAGS(%rbx),%rax
    testq $2,%rax
    jz 1f
    BEGIN
    xorl %eax,%eax
    END
    jmp LpiEmitDone
1:  testq $1,%rax
    jz 2f
    BEGIN
    movq %rdi,%rax
    END
    jmp LpiEmitDone
2:  BEGIN
    movq %rdi,%rax
    addq %rcx,%r8
    testb $1,%al
    jz 11f
    shrq $1,%r8
    jmp 12f
11: shrq $1,%rax
12: imulq %r8,%rax
    END
    jmp LpiEmitDone

LpiStepGt1:
    // Compute offset and term count k using only rax, rcx, rdx, rsi, rdi, r8.
    BEGIN
    pushq %rcx                  // save first_val
    pushq %r8                   // save last_val
    movq %rsi,%rax
    xorl %edx,%edx
    END
    movq PR_STEP(%rbx),%rax
    callq LprEmitMovRcx
    BEGIN
    divq %rcx                   // rdx = start % step
    END
    movq PR_FIRST(%rbx),%rax
    callq LprEmitMovR8          // r8 = first_idx (temporary, then overwritten with offset)
    BEGIN
    movq %r8,%rax
    subq %rdx,%rax
    jae 21f
    addq %rcx,%rax
21: movq %rdi,%r8
    decq %r8
    subq %rax,%r8
    xchgq %rax,%r8              // rax = len - 1 - offset, r8 = offset
    xorl %edx,%edx
    divq %rcx
    incq %rax                   // rax = k
    popq %rsi                   // rsi = last_val
    popq %rcx                   // rcx = first_val
    END
    movq PR_FLAGS(%rbx),%rdx
    testq $1,%rdx
    jz LpiSum
    testq $2,%rdx
    jz LpiEmitDone
    BEGIN
    subq %rax,%rdi
    movq %rdi,%rax
    END
    jmp LpiEmitDone

LpiSum:
    BEGIN
    pushq %rcx                  // first_val
    pushq %rsi                  // last_val
    pushq %rdi                  // len
    END
    movq PR_A(%rbx),%rax
    callq LprEmitMovRdx
    BEGIN
    imulq %rdx,%r8              // offset * a
    addq %rcx,%r8               // first_match = first_val + offset * a
    movq %rax,%rcx
    decq %rcx
    movq %rax,%rsi
    testb $1,%al
    jz 31f
    shrq $1,%rcx
    jmp 32f
31: shrq $1,%rsi
32: imulq %rcx,%rsi             // rsi = k * (k - 1) / 2
    END
    movq PR_A(%rbx),%rax
    imulq PR_STEP(%rbx),%rax    // a * step (fits in i64 because a <= 1<<50, step <= 256)
    callq LprEmitMovRcx
    BEGIN
    imulq %rcx,%rsi
    imulq %r8,%rax
    addq %rsi,%rax              // rax = sum_match
    popq %rdi                   // len
    popq %rsi                   // last_val
    popq %rcx                   // first_val
    END
    movq PR_FLAGS(%rbx),%rdx
    testq $2,%rdx
    jz LpiEmitDone
    BEGIN
    addq %rcx,%rsi
    testb $1,%dil
    jz 41f
    shrq $1,%rsi
    jmp 42f
41: shrq $1,%rdi
42: imulq %rsi,%rdi
    subq %rax,%rdi
    movq %rdi,%rax
    END

LpiEmitDone:
    callq Ljump
    movq %rax,48(%rsp)          // done_jmp patch site
    // Bind all 6 fallback jumps to the start of the ordinary serial loop.
    movq (%rsp),%rax
    callq Lbind
    movq 8(%rsp),%rax
    callq Lbind
    movq 16(%rsp),%rax
    callq Lbind
    movq 24(%rsp),%rax
    callq Lbind
    movq 32(%rsp),%rax
    callq Lbind
    movq 40(%rsp),%rax
    callq Lbind
    movq 48(%rsp),%rax
    addq $56,%rsp
    popq %r12
    popq %rbx
    retq
