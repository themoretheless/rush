// Record the failing operand, never a discarded scratch-frame pointer.
LdiagnoseHere:
    movq %r14,%rdx
    jmp Ldiagnose
LdepthError:
    movl $2,%eax
    jmp LdiagnoseHere
LsyntaxError:
    movl $1,%eax
    jmp LdiagnoseHere
LsyntaxPrevious:
    movl $1,%eax
    jmp LerrorPrevious
LlabelError:
    movl $10,%eax
    jmp LerrorPrevious
Lduplicate:
    movl $14,%eax
    jmp LerrorPrevious
LaccessError:
    movl $13,%eax
    jmp LdiagnoseHere
LaliasError:
    movl $31,%eax
    jmp LerrorPrevious
LargumentError:
    movl $21,%eax
    jmp LdiagnoseHere
LconversionError:
    movl %eax,ERR_EXPECT(%r13)
    movl %r12d,ERR_GOT(%r13)
LtypeError:
    movl $20,%eax
LerrorPrevious:
    leaq -STEP(%r14),%rdx
    jmp Ldiagnose
