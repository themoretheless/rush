// std/tensor.r Tensor: data, shape, stride, offset, count. The compiler
// admits only the embedded type. Invalid views produce zero iterations.
// Recheck on access because the metadata buffers can have mutable aliases.
// The 2^25 bounds keep each product at most 2^50 for all eight axes.
.globl _rush_jit_tensor_count
_rush_jit_tensor_count:
    mov x1, #-1                 // bound only, no element read
.globl _rush_jit_tensor_at
_rush_jit_tensor_at:
    cbz x0, .Ltensor_zero
    ldp x2, x3, [x0]            // data, shape
    ldp x4, x5, [x0, #16]       // stride, space below offset
    ldr x6, [x0, #32]
    cbz x2, .Ltensor_zero
    cbz x3, .Ltensor_zero
    cbz x4, .Ltensor_zero
    ldr x7, [x3, #BUF_LEN_OFF]
    sub x8, x7, #1
    cmp x8, #8
    b.hs .Ltensor_zero
    ldr x8, [x4, #BUF_LEN_OFF]
    cmp x7, x8
    b.ne .Ltensor_zero
    ldr x8, [x2, #BUF_LEN_OFF]
    subs x8, x8, x5             // exclusive space above offset
    b.ls .Ltensor_zero
    ldr x3, [x3, #BUF_DATA_OFF]
    ldr x4, [x4, #BUF_DATA_OFF]
    mov x9, #1                  // product of checked dimensions
    mov x14, #33554432
    mov x15, x5                 // physical index
1:  sub x7, x7, #1
    ldr x10, [x3, x7, lsl #3]
    ldr x11, [x4, x7, lsl #3]
    sub x13, x10, #1
    cmp x13, x14
    b.hs .Ltensor_zero
    cbz x11, .Ltensor_zero
    cmp x11, #0
    cneg x12, x11, mi
    cmp x12, x14
    b.hi .Ltensor_zero
    mul x9, x9, x10
    cmp x9, x14
    b.hi .Ltensor_zero
    mul x12, x12, x13           // abs(stride) * (extent - 1)
    tbnz x11, #63, 2f
    subs x8, x8, x12
    b.ls .Ltensor_zero
    b 3f
2:  subs x5, x5, x12
    b.lo .Ltensor_zero
3:  cbz x7, 4f
    tbnz x1, #63, 1b
    udiv x12, x1, x10
    msub x13, x12, x10, x1
    madd x15, x13, x11, x15
    mov x1, x12
    b 1b
4:  cmp x9, x6
    b.ne .Ltensor_zero
    mov x0, x9
    tbnz x1, #63, 5f
    cmp x1, x10                 // outermost axis needs no division
    b.hs .Ltensor_zero
    madd x15, x1, x11, x15
    ldr x2, [x2, #BUF_DATA_OFF]
    ldr x0, [x2, x15, lsl #3]   // raw f64 bits
5:  ret
.Ltensor_zero:
    mov x0, #0
    ret
