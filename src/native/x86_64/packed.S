#include "layout.inc"

// Packed RushAsmBuf descriptors belong to the caller. Unlike native
// arena buffers their byte extent is not known to the compiler.
.text
.p2align 4
Linvalid:
    movq $-22,%rax
    retq
LbyteError:
    movq $-1,%rax
    retq

// r10 = descriptor, eax = expected element size. Reject signed length,
// byte-count and end-address overflow before deriving any data pointers.
// An empty descriptor may have null data. Protect the header itself too.
LpackedBuffer:
    testq %r10,%r10
    jle LpackedBad
    cmpq %rax,BUF_ES_OFF(%r10)
    jne LpackedBad
    movq BUF_LEN_OFF(%r10),%r11
    testq %r11,%r11
    js LpackedBad
    jz LpackedOK
    imulq %rax,%r11
    jo LpackedBad
    movq BUF_DATA_OFF(%r10),%rax
    testq %rax,%rax
    jle LpackedBad
    addq %rax,%r11
    jo LpackedBad
    cmpq %r10,%r11
    jbe LpackedOK
    addq $(BUF_ES_OFF+8),%r10
    cmpq %r10,%rax
    jb LpackedBad
LpackedOK:
    clc
    retq
LpackedBad:
    stc
    retq

// Writable storage may not overlap any other input, output or header.
// Compare half-open ranges, allowing distinct empty views anywhere.
LcheckOverlap:
    cmpq %r10,%r11
    je LpackedBad
    pushq %rcx
    pushq %rdx
    pushq %rdi
    movq BUF_DATA_OFF(%r10),%rcx
    movq BUF_DATA_OFF(%r11),%rdx
    movq BUF_LEN_OFF(%r10),%rax
    imulq BUF_ES_OFF(%r10),%rax
    addq %rcx,%rax
    movq BUF_LEN_OFF(%r11),%rdi
    imulq BUF_ES_OFF(%r11),%rdi
    addq %rdx,%rdi
    cmpq %rcx,%rax
    je 1f
    cmpq %r11,%rax
    jbe 1f
    addq $(BUF_ES_OFF+8),%r11
    cmpq %r11,%rcx
    jb 3f
1:  cmpq %rdx,%rdi
    je 2f
    cmpq %r10,%rdi
    jbe 4f
    addq $(BUF_ES_OFF+8),%r10
    cmpq %r10,%rdx
    jb 3f
4:  cmpq %rcx,%rax
    je 2f
    cmpq %rdx,%rax
    jbe 2f
    cmpq %rdi,%rcx
    jmp 3f
2:  clc
3:  popq %rdi
    popq %rdx
    popq %rcx
    retq

#define CHECK(buf,width,fail) movq buf,%r10 ; movl $width,%eax ; callq LpackedBuffer ; jc fail
#define SPAN(buf,off,n,tmp,fail) movq BUF_LEN_OFF(buf),tmp ; subq off,tmp ; jb fail ; cmpq n,tmp ; jb fail
#define DISJOINT(a,b,fail) movq a,%r10 ; movq b,%r11 ; callq LcheckOverlap ; jc fail

.globl _rush_io_ramp64
_rush_io_ramp64:
    CHECK(%rdi,8,Linvalid)
    jmp Lramp64
.globl _rush_io_concat8
_rush_io_concat8:
    CHECK(%rdi,1,Linvalid)
    CHECK(%rdx,1,Linvalid)
    CHECK(%rcx,8,Linvalid)
    jmp Lconcat8
.globl _rush_io_gather8
_rush_io_gather8:
    CHECK(%rdi,1,Linvalid)
    CHECK(%rsi,8,Linvalid)
    CHECK(%rdx,8,Linvalid)
    CHECK(%r9,1,Linvalid)
    CHECK(8(%rsp),8,Linvalid)
    CHECK(16(%rsp),8,Linvalid)
    jmp Lgather8
.globl _rush_io_token8
_rush_io_token8:
    CHECK(%rdi,1,Linvalid)
    CHECK(%rcx,1,Linvalid)
    jmp Ltoken8
.globl _rush_io_words8
_rush_io_words8:
    CHECK(%rdi,1,Linvalid)
    CHECK(%rcx,8,Linvalid)
    jmp Lwords8

#define PACKED_ABI 1
#include "packed_kernels.inc"
#include "packed_records.inc"
#include "packed_bytes.inc"
#include "packed_hash.inc"
#include "packed_grams.inc"
