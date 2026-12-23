// What programs in the text form need when tool_a64 runs them: printing, memory,
// the end of a failed check. Only for tests; the runtime of the language is another one.
//
// Every routine here ruins all registers its convention allows it to change, so that
// code which relies on one of them does not pass by luck.
.subsections_via_symbols
.text

.macro ruin
    mov x9, #-0x5555
    movk x9, #0x1234, lsl #16
    mov x1, x9
    mov x2, x9
    mov x3, x9
    mov x4, x9
    mov x5, x9
    mov x6, x9
    mov x7, x9
    mov x8, x9
    mov x10, x9
    mov x11, x9
    mov x12, x9
    mov x13, x9
    mov x14, x9
    mov x15, x9
    mov x16, x9
    mov x17, x9
    dup v0.2d, x9
    mov v1.16b, v0.16b
    mov v2.16b, v0.16b
    mov v3.16b, v0.16b
    mov v4.16b, v0.16b
    mov v5.16b, v0.16b
    mov v6.16b, v0.16b
    mov v7.16b, v0.16b
    ins v8.d[1], x9
    ins v9.d[1], x9
    ins v10.d[1], x9
    ins v11.d[1], x9
    ins v12.d[1], x9
    ins v13.d[1], x9
    ins v14.d[1], x9
    ins v15.d[1], x9
    mov v16.16b, v0.16b
    mov v17.16b, v0.16b
    mov v18.16b, v0.16b
    mov v19.16b, v0.16b
    mov v20.16b, v0.16b
    mov v21.16b, v0.16b
    mov v22.16b, v0.16b
    mov v23.16b, v0.16b
    mov v24.16b, v0.16b
    mov v25.16b, v0.16b
    mov v26.16b, v0.16b
    mov v27.16b, v0.16b
    mov v28.16b, v0.16b
    mov v29.16b, v0.16b
    mov v30.16b, v0.16b
    mov v31.16b, v0.16b
    cmp x9, #0
.endm

// ---- output, collected and written at the end ------------------------------------------
.zerofill __DATA,__bss,_out_buffer,65536,4
.zerofill __DATA,__bss,_out_used,8,3
.zerofill __DATA,__bss,_run_area,8,3

// x0 = first byte, x1 = number: appends them
.p2align 4
out_bytes:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    adrp x21, _out_used@PAGE
    add x21, x21, _out_used@PAGEOFF
    ldr x9, [x21]
    add x10, x9, x20
    cmp x10, #16, lsl #12
    b.ls 1f
    bl _rt_test_flush
    mov x9, #0
1:  adrp x0, _out_buffer@PAGE
    add x0, x0, _out_buffer@PAGEOFF
    add x0, x0, x9
    add x9, x9, x20
    str x9, [x21]
    mov x1, x19
    mov x2, x20
    bl _memcpy
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.p2align 4
.globl _rt_test_flush
_rt_test_flush:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x9, _out_used@PAGE
    add x9, x9, _out_used@PAGEOFF
    ldr x2, [x9]
    str xzr, [x9]
    adrp x1, _out_buffer@PAGE
    add x1, x1, _out_buffer@PAGEOFF
    mov w0, #1
    cbz x2, 1f
    bl _write
1:  ldp x29, x30, [sp], #16
    ret

// x0 = number, printed in decimal
.p2align 4
.globl _rt_test_print
_rt_test_print:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x1, sp, #48
    mov w9, #10
    strb w9, [x1, #-1]!
    cmp x0, #0
    cneg x10, x0, lt
    mov x11, #10
1:  udiv x12, x10, x11
    msub x13, x12, x11, x10
    add w13, w13, #48
    strb w13, [x1, #-1]!
    mov x10, x12
    cbnz x10, 1b
    tbz x0, #63, 2f
    mov w9, #45
    strb w9, [x1, #-1]!
2:  mov x0, x1
    add x1, sp, #48
    sub x1, x1, x0
    bl out_bytes
    ldp x29, x30, [sp], #48
    mov x0, #-0x5555
    ruin
    ret

// d0 = number, printed as the 16 hexadecimal digits of its bits
.p2align 4
.globl _rt_test_print_f64
_rt_test_print_f64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    fmov x0, d0
    add x1, sp, #16
    mov x10, #60
1:  lsr x11, x0, x10
    and w11, w11, #15
    cmp w11, #10
    mov w12, #48
    mov w13, #87
    csel w12, w12, w13, lo
    add w11, w11, w12
    strb w11, [x1], #1
    subs x10, x10, #4
    b.pl 1b
    mov w11, #10
    strb w11, [x1]
    add x0, sp, #16
    mov x1, #17
    bl out_bytes
    ldp x29, x30, [sp], #48
    mov x0, #-0x5555
    ruin
    ret

// x0 = first byte, x1 = number: written as they are
.p2align 4
.globl _rt_out
_rt_out:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
1:  mov x1, #4096
    cmp x20, x1
    csel x1, x20, x1, lo
    cbz x1, 2f
    mov x0, x19
    add x19, x19, x1
    sub x20, x20, x1
    bl out_bytes
    b 1b
2:  ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ruin
    ret

.p2align 4
.globl _rt_flush
_rt_flush:
    b _rt_test_flush

// x0 = bytes -> address of zeroed memory, 16 aligned
.p2align 4
.globl _rt_test_alloc
_rt_test_alloc:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, #1
    bl _calloc
    ruin
    ldp x29, x30, [sp], #16
    ret

// ---- running a function ----------------------------------------------------------------------
// Area: 0 sp, 8.. x19..x30 of the caller, 104.. d8..d15, 168 address of the function,
// 176 mark for registers that must be kept; results: 192 x0..x7, 256 q0..q7;
// after a failed check: 384 return address, 392 address of the caller, 400 x0..x30, 656 q0..q31
//
// x0 = function without arguments, x1 = area -> 0 finished, 1 a check failed,
// 2 the function did not give back a register it had to keep
.p2align 4
.globl _rt_test_run
_rt_test_run:
    mov x9, sp
    str x9, [x1]
    stp x19, x20, [x1, #8]
    stp x21, x22, [x1, #24]
    stp x23, x24, [x1, #40]
    stp x25, x26, [x1, #56]
    stp x27, x28, [x1, #72]
    stp x29, x30, [x1, #88]
    stp d8, d9, [x1, #104]
    stp d10, d11, [x1, #120]
    stp d12, d13, [x1, #136]
    stp d14, d15, [x1, #152]
    adrp x9, _run_area@PAGE
    str x1, [x9, _run_area@PAGEOFF]
    mov x19, #0x1919
    mov x20, #0x2020
    mov x21, #0x2121
    mov x22, #0x2222
    mov x23, #0x2323
    mov x24, #0x2424
    mov x25, #0x2525
    mov x26, #0x2626
    mov x27, #0x2727
    mov x28, #0x2828
    fmov d8, x19
    fmov d9, x20
    fmov d10, x21
    fmov d11, x22
    fmov d12, x23
    fmov d13, x24
    fmov d14, x25
    fmov d15, x26
    mov x16, x0
    ruin
    adrp x9, _run_area@PAGE
    ldr x9, [x9, _run_area@PAGEOFF]
    str x0, [x9, #168]
    mov x29, sp
    adr x30, 1f
    br x0
1:  adrp x9, _run_area@PAGE
    ldr x9, [x9, _run_area@PAGEOFF]
    stp x0, x1, [x9, #192]
    stp x2, x3, [x9, #208]
    stp x4, x5, [x9, #224]
    stp x6, x7, [x9, #240]
    stp q0, q1, [x9, #256]
    stp q2, q3, [x9, #288]
    stp q4, q5, [x9, #320]
    stp q6, q7, [x9, #352]
    // Everything that had to be kept, added up as differences
    mov x10, #0x1919
    eor x11, x19, x10
    fmov x12, d8
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2020
    eor x12, x20, x10
    orr x11, x11, x12
    fmov x12, d9
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2121
    eor x12, x21, x10
    orr x11, x11, x12
    fmov x12, d10
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2222
    eor x12, x22, x10
    orr x11, x11, x12
    fmov x12, d11
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2323
    eor x12, x23, x10
    orr x11, x11, x12
    fmov x12, d12
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2424
    eor x12, x24, x10
    orr x11, x11, x12
    fmov x12, d13
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2525
    eor x12, x25, x10
    orr x11, x11, x12
    fmov x12, d14
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2626
    eor x12, x26, x10
    orr x11, x11, x12
    fmov x12, d15
    eor x12, x12, x10
    orr x11, x11, x12
    mov x10, #0x2727
    eor x12, x27, x10
    orr x11, x11, x12
    mov x10, #0x2828
    eor x12, x28, x10
    orr x11, x11, x12
    ldr x10, [x9]
    mov x12, sp
    eor x12, x12, x10
    orr x11, x11, x12
    eor x12, x29, x10
    orr x11, x11, x12
    cmp x11, #0
    mov w0, #2
    csel w0, wzr, w0, eq

// w0 = answer, x9 = area: back to who called _rt_test_run
run_back:
    ldr x10, [x9]
    mov sp, x10
    ldp x19, x20, [x9, #8]
    ldp x21, x22, [x9, #24]
    ldp x23, x24, [x9, #40]
    ldp x25, x26, [x9, #56]
    ldp x27, x28, [x9, #72]
    ldp x29, x30, [x9, #88]
    ldp d8, d9, [x9, #104]
    ldp d10, d11, [x9, #120]
    ldp d12, d13, [x9, #136]
    ldp d14, d15, [x9, #152]
    ret

// Called by the cold end of a check: notes all registers and ends the run
.p2align 4
.globl _rt_trapped
_rt_trapped:
    stp x16, x17, [sp, #-16]!
    adrp x16, _run_area@PAGE
    ldr x16, [x16, _run_area@PAGEOFF]
    str x30, [x16, #384]
    stp x0, x1, [x16, #400]
    stp x2, x3, [x16, #416]
    stp x4, x5, [x16, #432]
    stp x6, x7, [x16, #448]
    stp x8, x9, [x16, #464]
    stp x10, x11, [x16, #480]
    stp x12, x13, [x16, #496]
    add x9, x16, #512
    stp x14, x15, [x9]
    ldp x10, x11, [sp], #16
    stp x10, x11, [x9, #16]
    str x10, [x16, #392]
    stp x18, x19, [x9, #32]
    stp x20, x21, [x9, #48]
    stp x22, x23, [x9, #64]
    stp x24, x25, [x9, #80]
    stp x26, x27, [x9, #96]
    stp x28, x29, [x9, #112]
    add x9, x16, #656
    stp q0, q1, [x9]
    stp q2, q3, [x9, #32]
    stp q4, q5, [x9, #64]
    stp q6, q7, [x9, #96]
    stp q8, q9, [x9, #128]
    stp q10, q11, [x9, #160]
    stp q12, q13, [x9, #192]
    stp q14, q15, [x9, #224]
    stp q16, q17, [x9, #256]
    stp q18, q19, [x9, #288]
    stp q20, q21, [x9, #320]
    stp q22, q23, [x9, #352]
    stp q24, q25, [x9, #384]
    stp q26, q27, [x9, #416]
    stp q28, q29, [x9, #448]
    stp q30, q31, [x9, #480]
    mov x9, x16
    mov w0, #1
    b run_back
