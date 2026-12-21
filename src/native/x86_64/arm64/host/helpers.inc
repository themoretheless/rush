// AOT-only host bindings. No generated instruction is executable. All
// addresses representing target runtime calls are local identity tokens.
.const
// These two views share an entry point in kernels/metal_commands.inc.
// The AOT writer resolves by address and emits the first matching name.
Ltarget_rush_io_mtl_view_f64:
Ltarget_rush_io_mtl_view_i64: .byte 0
Ltarget_rush_dbg_hook: .byte 0
Ltarget_rush_region_struct_alloc: .byte 0
Ltarget_rush_region_buf_alloc: .byte 0
.p2align 2
LcrcNibbles:
.include "checksum_table.inc"
.text
.macro A_scvtf d,a
    read \a
    cvtsi2sdq %rax,%xmm0
    movq %xmm0,(8*(\d))(%r15)
.endm

LcrcBytes:
    leaq LcrcNibbles(%rip),%rdi
1:  xorb %dl,%al
    shrq $8,%rdx
.rept 2
    movl %eax,%esi
    andl $(15),%esi
    shrl $(4),%eax
    xorl (%rdi,%rsi,4),%eax
.endr
    decl %ecx
    jnz 1b
    retq

Lhost_rush_crc32_hash:
    movl $-1,%eax
    movq (%r15),%r8
    movq 8(%r15),%r9
    movl $0x9e3779b9,%edx
    xorq %r9,%rdx
    movl $8,%ecx
    callq LcrcBytes
1:  testq %r9,%r9
    jz 3f
    cmpq $8,%r9
    jb 2f
    movq (%r8),%rdx
    movl $8,%ecx
    callq LcrcBytes
    addq $8,%r8
    subq $8,%r9
    jmp 1b
2:  movzbl (%r8),%edx
    movl $1,%ecx
    callq LcrcBytes
    incq %r8
    decq %r9
    jmp 1b
3:  notl %eax
    movq %rax,%rcx
    shlq $32,%rcx
    orq %rcx,%rax
    jmp Lreturn

Lhost_rush_simd_scan_ident:
    movq (%r15),%rdi
    movq 8(%r15),%rsi
    movq 16(%r15),%rax
1:  cmpq %rsi,%rax
    jae Lreturn
    movzbl (%rdi,%rax),%ecx
    cmpl $95,%ecx
    je 2f
    leal -48(%rcx),%edx
    cmpl $9,%edx
    jbe 2f
    orl $32,%ecx
    subl $97,%ecx
    cmpl $25,%ecx
    ja Lreturn
2:  incq %rax
    jmp 1b

// Darwin arm64 passes variadic arguments on the stack. All five AOT
// formats are constants, with up to four integer or pointer arguments.
Lhost_printf:
    movq Lstream(%rip),%rdi
    testq %rdi,%rdi
    jz Lzero
    movq (%r15),%rsi
    movq (%rsp),%rdx
    movq 8(%rsp),%rcx
    movq 16(%rsp),%r8
    movq 24(%rsp),%r9
    xorl %eax,%eax
    callq _fprintf
    jmp Lreturn
Lhost_fflush:
    movq Lstream(%rip),%rdi
    testq %rdi,%rdi
    jz Lzero
    callq _fflush
    jmp Lreturn
Lhost_fwrite:
    movq Lstream(%rip),%rcx
    movq 16(%r15),%rax
    testq %rcx,%rcx
    jz Lreturn
    movq (%r15),%rdi
    movq 8(%r15),%rsi
    movq %rax,%rdx
    callq _fwrite
    jmp Lreturn

.macro native name,n
Lhost_\name:
.if \n>0
    movq (%r15),%rdi
.endif
.if \n>1
    movq 8(%r15),%rsi
.endif
.if \n>2
    movq 16(%r15),%rdx
.endif
    callq _\name
    jmp Lreturn
.endm
native pthread_self,0
native pthread_get_stackaddr_np,1
native pthread_get_stacksize_np,1
native strcmp,2
native strlen,1
native memcpy,3
native memcmp,3
native bzero,2
native write,3
Lhost_strtod:
    movq (%r15),%rdi
    xorl %esi,%esi
    callq _strtod
    movq %xmm0,(8*q0)(%r15)
    A_ret

// All compiler allocations have the lifetime of this single CLI command.
// Allocate monotonically in one fresh, demand-paged RW region. Restrict
// requests to that region even when alignment or size arithmetic wraps.
Lhost_mmap:
    cmpq $3,16(%r15)
    jne Labort
    cmpq $0x1002,24(%r15)
    jne Labort
    movq 8(%r15),%rax
    jmp Lreserve
Lhost_calloc:
    movq (%r15),%rax
    mulq 8(%r15)
    jo Labort
    jmp Lreserve
Lhost_malloc:
    movq (%r15),%rax
Lreserve:
    callq Lalloc
    jmp Lreturn
Lalloc:
    movq %rax,%rcx
    addq $31,%rcx
    jc Labort
    andq $-16,%rcx
    addq %rbx,%rcx
    jc Labort
    cmpq 264(%r15),%rcx
    ja Labort
    movq %rax,8(%rbx)
    leaq 16(%rbx),%rax
    movq %rcx,%rbx
    retq
Lhost_realloc:
    movq 8(%r15),%rax
    callq Lalloc
    movq (%r15),%rsi
    testq %rsi,%rsi
    jz Lreturn
    movq %rax,%rdi
    movq -8(%rsi),%rcx
    cmpq 8(%r15),%rcx
    cmovaq 8(%r15),%rcx
    rep movsb
    jmp Lreturn
Lhost_free:
Lhost_munmap:
Lhost___cxa_atexit:
Lzero:
    xorl %eax,%eax
Lreturn:
    movq %rax,(%r15)
    A_ret

// None of these runtime services can be entered by the AOT compiler.
// Refuse any attempt to execute a JIT or use a debugger on the host.
Lhost_pthread_jit_write_protect_np:
Lhost_rush_dbg_add_site:
Lhost_rush_dbg_intern_fn:
Lhost_rush_dbg_publish_fn:
Lhost_rush_dbg_set_eval_target:
Lhost_rush_fill_i64_words:
Lhost_rush_symtab_set:
    jmp Labort
