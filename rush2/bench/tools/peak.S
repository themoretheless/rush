.text
.globl _fmla_vec, _fmla_lane, _fadd_vec, _fmla_dep, _fadd_dep, _fdiv2, _fsqrt2, _fdivs, _ldpq, _fmla_lane_ld
.p2align 6
_fmla_vec:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fmla v\r\().4s, v24.4s, v25.4s
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fmla_lane:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fmla v\r\().4s, v24.4s, v25.s[0]
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fmla_lane_ld:
 mov x2, sp
1:
 ldp q25,q26,[x1]
 ldp q27,q28,[x1,#32]
.irp r,0,1,2,3
 ldr s24,[x1,#64]
.endr
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fmla v\r\().4s, v25.4s, v24.s[0]
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fadd_vec:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fadd v\r\().4s, v\r\().4s, v25.4s
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fmla_dep:
1:
.rept 16
 fmadd d0, d1, d2, d0
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fadd_dep:
1:
.rept 16
 fadd d0, d0, d1
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fdiv2:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fdiv v\r\().2d, v24.2d, v25.2d
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fdivs:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fdiv d\r, d24, d25
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_fsqrt2:
1:
.irp r,0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23
 fsqrt d\r, d24
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
.p2align 6
_ldpq:
1:
.rept 8
 ldp q0,q1,[x1]
.endr
 subs x0,x0,#1
 b.ne 1b
 ret
