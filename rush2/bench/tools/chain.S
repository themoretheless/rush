.text
.globl _v1loop, _short_, _unroll2, _unroll4, _unroll8, _intv1, _intun4
// x0 = pointer, x1 = count (multiple of 8)
.p2align 6
_v1loop: movi d0,#0
 mov x2,#0
1: ldr d1,[x0,x2,lsl #3]
 fadd d0,d0,d1
 add x2,x2,#1
 cmp x2,x1
 b.lt 1b
 ret
.p2align 6
_short_: movi d0,#0
1: ldr d1,[x0],#8
 fadd d0,d0,d1
 subs x1,x1,#1
 b.ne 1b
 ret
.p2align 6
_unroll2: movi d0,#0
1: ldp d1,d2,[x0],#16
 fadd d0,d0,d1
 fadd d0,d0,d2
 subs x1,x1,#2
 b.ne 1b
 ret
.p2align 6
_unroll4: movi d0,#0
1: ldp d1,d2,[x0]
 ldp d3,d4,[x0,#16]
 add x0,x0,#32
 fadd d0,d0,d1
 fadd d0,d0,d2
 fadd d0,d0,d3
 fadd d0,d0,d4
 subs x1,x1,#4
 b.ne 1b
 ret
.p2align 6
_unroll8: movi d0,#0
1: ldp d1,d2,[x0]
 ldp d3,d4,[x0,#16]
 ldp d5,d6,[x0,#32]
 ldp d7,d16,[x0,#48]
 add x0,x0,#64
 fadd d0,d0,d1
 fadd d0,d0,d2
 fadd d0,d0,d3
 fadd d0,d0,d4
 fadd d0,d0,d5
 fadd d0,d0,d6
 fadd d0,d0,d7
 fadd d0,d0,d16
 subs x1,x1,#8
 b.ne 1b
 ret
.p2align 6
_intv1: mov x3,#0
 mov x2,#0
1: ldr x4,[x0,x2,lsl #3]
 add x3,x3,x4
 add x2,x2,#1
 cmp x2,x1
 b.lt 1b
 mov x0,x3
 ret
.p2align 6
_intun4: mov x3,#0
1: ldp x4,x5,[x0]
 ldp x6,x7,[x0,#16]
 add x0,x0,#32
 add x3,x3,x4
 add x3,x3,x5
 add x3,x3,x6
 add x3,x3,x7
 subs x1,x1,#4
 b.ne 1b
 mov x0,x3
 ret
