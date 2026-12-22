// Guard spans by subtracting the offset first, avoiding offset + n wrap.
#define SPAN(buf,off,n,tmp,fail) movq (buf),tmp ; subq off,tmp ; jb fail ; cmpq n,tmp ; jb fail

// Resolve the physical span of the first rax elements. Owned f32 and
// raw u8 buffers use one widened slot per element. Each packed view
// has private working slots, but its backing span starts at the tagged
// BUF_INIT pointer and occupies four or eight widened bytes per element. The
// compiler validates both spans before calling a kernel.
.macro KERNEL_SPAN desc,base,end
    movq BUF_INIT(\desc),\base
    testq \base,\base
    jnz 91f
    movq BUF_DATA(\desc),\base
    leaq (\base,%rax,8),\end
    jmp 92f
91: testq $(1),\base
    leaq (,%rax,4),\end
    jnz 90f
    addq \end,\end
90: andq $-8,\base
    leaq (\base,\end,8),\end
92:
.endm

// Reject writable aliases including overlapping slices and packed views.
// Inputs have already passed LvalidateSpan. rax, r10, r11 are scratch.
#define DISJOINT(a,b,fail) movq a,%r10 ; movq b,%r11 ; callq LcheckOverlap ; jc fail
LcheckOverlap:
    cmpq %r10,%r11
    je 3f
    // Separate empty slices occupy no bytes, even inside another view.
    movq (%r10),%rax
    testq %rax,%rax
    jz 4f
    cmpq $0,(%r11)
    je 4f
    pushq %rdx
    pushq %rcx
    KERNEL_SPAN %r10,%rdx,%rcx
    movq (%r11),%rax
    KERNEL_SPAN %r11,%r10,%rax
    cmpq %rdx,%rax
    jbe 1f
    cmpq %rcx,%r10
    jmp 2f
1:  clc
2:  popq %rcx
    popq %rdx
4:  retq
3:  stc
    retq
