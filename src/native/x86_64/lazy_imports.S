// The functions of lazy_imports.inc: each is a jump through a slot that is
// filled on the first call. Arguments pass through untouched, also al, the
// number of vector registers a variadic function is given.
.section __TEXT,__cstring,cstring_literals
Llazy_system: .asciz "/usr/lib/libSystem.B.dylib"
.text
// r11 = slot: address, then name. Any thread may get here first; all of them
// store the same address.
.private_extern _rush_lazy_resolve
_rush_lazy_resolve:
    pushq %rbp
    movq %rsp,%rbp
    subq $192,%rsp
    movq %rax,(%rsp)
    movq %rdi,8(%rsp)
    movq %rsi,16(%rsp)
    movq %rdx,24(%rsp)
    movq %rcx,32(%rsp)
    movq %r8,40(%rsp)
    movq %r9,48(%rsp)
    movq %r11,56(%rsp)
    movups %xmm0,64(%rsp)
    movups %xmm1,80(%rsp)
    movups %xmm2,96(%rsp)
    movups %xmm3,112(%rsp)
    movups %xmm4,128(%rsp)
    movups %xmm5,144(%rsp)
    movups %xmm6,160(%rsp)
    movups %xmm7,176(%rsp)
    // Only the system's own function will do, not one of the same name in the
    // program this library is part of
    leaq Llazy_system(%rip),%rdi
    movl $0x11,%esi                 // RTLD_LAZY | RTLD_NOLOAD
    callq _dlopen
    testq %rax,%rax
    jz 1f
    movq %rax,%rdi
    movq 56(%rsp),%r11
    movq 8(%r11),%rsi
    callq _dlsym
    testq %rax,%rax
    jz 1f
    movq 56(%rsp),%r11
    movq %rax,(%r11)
    movq %rax,%r11
    movq (%rsp),%rax
    movq 8(%rsp),%rdi
    movq 16(%rsp),%rsi
    movq 24(%rsp),%rdx
    movq 32(%rsp),%rcx
    movq 40(%rsp),%r8
    movq 48(%rsp),%r9
    movups 64(%rsp),%xmm0
    movups 80(%rsp),%xmm1
    movups 96(%rsp),%xmm2
    movups 112(%rsp),%xmm3
    movups 128(%rsp),%xmm4
    movups 144(%rsp),%xmm5
    movups 160(%rsp),%xmm6
    movups 176(%rsp),%xmm7
    leave
    jmpq *%r11
1:  callq _abort

.macro LAZY name
.section __TEXT,__cstring,cstring_literals
.ifc \name,readdir
Llazy_name_\name: .asciz "readdir$INODE64"
.else
.ifc \name,fdopendir
Llazy_name_\name: .asciz "fdopendir$INODE64"
.else
.ifc \name,lstat
Llazy_name_\name: .asciz "lstat$INODE64"
.else
Llazy_name_\name: .asciz "\name"
.endif
.endif
.endif
.data
.p2align 3
Llazy_slot_\name: .quad 0, Llazy_name_\name
.text
.private_extern _rush_lazy_\name
_rush_lazy_\name:
    movq Llazy_slot_\name(%rip),%r11
    testq %r11,%r11
    jz 1f
    jmpq *%r11
1:  leaq Llazy_slot_\name(%rip),%r11
    jmp _rush_lazy_resolve
.endm

#include "../../runtime/lazy_names.inc"
