// Direct cuDNN runtime bindings loaded lazily via dlopen (zero toolkit dependency at compile time).
// Supports RUSH_CUDNN_LIB override for testing and custom library paths.
// Assembles cleanly for both arm64-apple-macos14 and aarch64-linux-gnu.
#include "sys.inc"

#define RTLD_NOW_FLAG 2
#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define MAX_CUDNN_HANDLES 32

TEXTS
Lcdn_env:           .asciz "RUSH_CUDNN_LIB"
Lcdn_paths:
#ifdef __ELF__
    .asciz "libcudnn.so.9"
    .asciz "libcudnn.so.8"
    .asciz "libcudnn.so"
#else
    .asciz "libcudnn.dylib"
#endif
    .byte 0

Lcdn_sym_ver:       .asciz "cudnnGetVersion"
Lcdn_sym_create:    .asciz "cudnnCreate"
Lcdn_sym_destroy:   .asciz "cudnnDestroy"
Lcdn_sym_cr_ten:    .asciz "cudnnCreateTensorDescriptor"
Lcdn_sym_st_ten:    .asciz "cudnnSetTensor4dDescriptor"
Lcdn_sym_ds_ten:    .asciz "cudnnDestroyTensorDescriptor"
Lcdn_sym_cr_flt:    .asciz "cudnnCreateFilterDescriptor"
Lcdn_sym_st_flt:    .asciz "cudnnSetFilter4dDescriptor"
Lcdn_sym_ds_flt:    .asciz "cudnnDestroyFilterDescriptor"
Lcdn_sym_cr_cnv:    .asciz "cudnnCreateConvolutionDescriptor"
Lcdn_sym_st_cnv:    .asciz "cudnnSetConvolution2dDescriptor"
Lcdn_sym_mt_cnv:    .asciz "cudnnSetConvolutionMathType"
Lcdn_sym_ds_cnv:    .asciz "cudnnDestroyConvolutionDescriptor"
Lcdn_sym_fwd:       .asciz "cudnnConvolutionForward"
Lcdn_sym_bwdd:      .asciz "cudnnConvolutionBackwardData"
Lcdn_sym_bwdf:      .asciz "cudnnConvolutionBackwardFilter"
Lcdn_sym_sm_fwd:    .asciz "cudnnSoftmaxForward"
Lcdn_sym_cr_act:    .asciz "cudnnCreateActivationDescriptor"
Lcdn_sym_st_act:    .asciz "cudnnSetActivationDescriptor"
Lcdn_sym_ds_act:    .asciz "cudnnDestroyActivationDescriptor"
Lcdn_sym_act_fwd:   .asciz "cudnnActivationForward"

ZEROS _rt__cdn_lock, 16, 3
ZEROS _rt__cdn_tried, 8, 3
ZEROS _rt__cdn_ver_fn, 8, 3
ZEROS _rt__cdn_create_fn, 8, 3
ZEROS _rt__cdn_destroy_fn, 8, 3
ZEROS _rt__cdn_cr_ten_fn, 8, 3
ZEROS _rt__cdn_st_ten_fn, 8, 3
ZEROS _rt__cdn_ds_ten_fn, 8, 3
ZEROS _rt__cdn_cr_flt_fn, 8, 3
ZEROS _rt__cdn_st_flt_fn, 8, 3
ZEROS _rt__cdn_ds_flt_fn, 8, 3
ZEROS _rt__cdn_cr_cnv_fn, 8, 3
ZEROS _rt__cdn_st_cnv_fn, 8, 3
ZEROS _rt__cdn_mt_cnv_fn, 8, 3
ZEROS _rt__cdn_ds_cnv_fn, 8, 3
ZEROS _rt__cdn_fwd_fn, 8, 3
ZEROS _rt__cdn_bwdd_fn, 8, 3
ZEROS _rt__cdn_bwdf_fn, 8, 3
ZEROS _rt__cdn_sm_fwd_fn, 8, 3
ZEROS _rt__cdn_cr_act_fn, 8, 3
ZEROS _rt__cdn_st_act_fn, 8, 3
ZEROS _rt__cdn_ds_act_fn, 8, 3
ZEROS _rt__cdn_act_fwd_fn, 8, 3
ZEROS _rt__cdn_handles, MAX_CUDNN_HANDLES * 8, 3

.macro CDN_LOAD sym, dst
    mov x0, x20
    ADDRESS x1, \sym
    bl _dlsym
    ADDRESS x9, \dst
    str x0, [x9]
.endm

LOCAL Lcdn_init
    ENTER_6
    ADDRESS x19, _rt__cdn_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__cdn_tried
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #1
    str x10, [x9]

    mov x20, #0
    ADDRESS x0, Lcdn_env
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cbz w9, 1f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x20, x0
1:  cbnz x20, 3f
    ADDRESS x21, Lcdn_paths
2:  ldrb w9, [x21]
    cbz w9, 8f
    mov x0, x21
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x20, x0
    cbnz x20, 3f
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    b 2b

3:  CDN_LOAD Lcdn_sym_ver, _rt__cdn_ver_fn
    CDN_LOAD Lcdn_sym_create, _rt__cdn_create_fn
    CDN_LOAD Lcdn_sym_destroy, _rt__cdn_destroy_fn
    CDN_LOAD Lcdn_sym_cr_ten, _rt__cdn_cr_ten_fn
    CDN_LOAD Lcdn_sym_st_ten, _rt__cdn_st_ten_fn
    CDN_LOAD Lcdn_sym_ds_ten, _rt__cdn_ds_ten_fn
    CDN_LOAD Lcdn_sym_cr_flt, _rt__cdn_cr_flt_fn
    CDN_LOAD Lcdn_sym_st_flt, _rt__cdn_st_flt_fn
    CDN_LOAD Lcdn_sym_ds_flt, _rt__cdn_ds_flt_fn
    CDN_LOAD Lcdn_sym_cr_cnv, _rt__cdn_cr_cnv_fn
    CDN_LOAD Lcdn_sym_st_cnv, _rt__cdn_st_cnv_fn
    CDN_LOAD Lcdn_sym_mt_cnv, _rt__cdn_mt_cnv_fn
    CDN_LOAD Lcdn_sym_ds_cnv, _rt__cdn_ds_cnv_fn
    CDN_LOAD Lcdn_sym_fwd, _rt__cdn_fwd_fn
    CDN_LOAD Lcdn_sym_bwdd, _rt__cdn_bwdd_fn
    CDN_LOAD Lcdn_sym_bwdf, _rt__cdn_bwdf_fn
    CDN_LOAD Lcdn_sym_sm_fwd, _rt__cdn_sm_fwd_fn
    CDN_LOAD Lcdn_sym_cr_act, _rt__cdn_cr_act_fn
    CDN_LOAD Lcdn_sym_st_act, _rt__cdn_st_act_fn
    CDN_LOAD Lcdn_sym_ds_act, _rt__cdn_ds_act_fn
    CDN_LOAD Lcdn_sym_act_fwd, _rt__cdn_act_fwd_fn

8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__cdn_create_fn
    ldr x0, [x9]
    cmp x0, #0
    cset x0, ne
    LEAVE_6
    ret

LOCAL Lcdn_get
    sub x9, x0, #1
    cmp x9, #MAX_CUDNN_HANDLES
    b.hs 1f
    ADDRESS x10, _rt__cdn_handles
    ldr x0, [x10, x9, lsl #3]
    ret
1:  mov x0, #0
    ret

FUNC rt_cudnn_available
    ENTER_6
    bl Lcdn_init
    LEAVE_6
    ret

FUNC rt_cudnn_version
    ENTER_6
    bl Lcdn_init
    cbz x0, 1f
    ADDRESS x9, _rt__cdn_ver_fn
    ldr x16, [x9]
    cbz x16, 1f
    blr x16
    b 2f
1:  mov x0, #0
2:  LEAVE_6
    ret

FUNC rt_cudnn_create
    FRAME 16
    bl Lcdn_init
    cbz x0, Lcdn_cr_notsup
    ADDRESS x9, _rt__cdn_create_fn
    ldr x16, [x9]
    cbz x16, Lcdn_cr_notsup
    str xzr, [sp, #0]
    mov x0, sp
    blr x16
    cbnz w0, Lcdn_cr_err
    ldr x20, [sp, #0]
    cbz x20, Lcdn_cr_notsup

    ADDRESS x19, _rt__cdn_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__cdn_handles
    mov x22, #0
1:  cmp x22, #MAX_CUDNN_HANDLES
    b.hs 2f
    ldr x9, [x21, x22, lsl #3]
    cbz x9, 3f
    add x22, x22, #1
    b 1b
2:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__cdn_destroy_fn
    ldr x16, [x9]
    cbz x16, 4f
    mov x0, x20
    blr x16
4:  mov x0, #-EMFILE_ERR
    b Lcdn_cr_ret
3:  str x20, [x21, x22, lsl #3]
    mov x0, x19
    bl _os_unfair_lock_unlock
    add x0, x22, #1
    b Lcdn_cr_ret
Lcdn_cr_err:
    sxtw x0, w0
    neg x0, x0
    b Lcdn_cr_ret
Lcdn_cr_notsup:
    mov x0, #-ENOTSUP_ERR
Lcdn_cr_ret:
    FRAME_END
    ret

FUNC rt_cudnn_destroy
    ENTER_6
    sub x19, x0, #1
    cmp x19, #MAX_CUDNN_HANDLES
    b.hs 8f
    ADDRESS x20, _rt__cdn_lock
    mov x0, x20
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__cdn_handles
    ldr x22, [x21, x19, lsl #3]
    str xzr, [x21, x19, lsl #3]
    mov x0, x20
    bl _os_unfair_lock_unlock
    cbz x22, 7f
    ADDRESS x9, _rt__cdn_destroy_fn
    ldr x16, [x9]
    cbz x16, 7f
    mov x0, x22
    blr x16
    sxtw x0, w0
    neg x0, x0
    b 9f
7:  mov x0, #0
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

// CuDnnConvArgs layout (224 bytes):
//   [0]  handle, [8] dtype, [16] n, [24] c, [32] h, [40] w
//   [48] k, [56] kh, [64] kw, [72] out_h, [80] out_w
//   [88] pad_h, [96] pad_w, [104] stride_h, [112] stride_w, [120] dil_h, [128] dil_w
//   [136] algo, [144] math_type, [152] ws_bytes
//   [160] alpha_ptr, [168] beta_ptr, [176] x_ptr, [184] w_ptr, [192] y_ptr, [200] ws_ptr
//   [208] format (0=NCHW, 1=NHWC)
// Shared helper: x0 = args, x1 = mode (0=fwd, 1=bwd_data, 2=bwd_filter)
LOCAL Lcdn_conv
    FRAME_10 80
    cbz x0, Lcv_einval
    mov x19, x0
    mov x20, x1
    bl Lcdn_init
    cbz x0, Lcv_notsup
    ldr x0, [x19, #0]
    bl Lcdn_get
    cbz x0, Lcv_einval
    mov x21, x0                         // raw cudnnHandle_t

    stp xzr, xzr, [sp, #48]             // xDesc, wDesc
    stp xzr, xzr, [sp, #64]             // yDesc, convDesc

    // xDesc
    ADDRESS x9, _rt__cdn_cr_ten_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup
    add x0, sp, #48
    blr x16
    cbnz w0, Lcv_err
    // yDesc
    ADDRESS x9, _rt__cdn_cr_ten_fn
    ldr x16, [x9]
    add x0, sp, #64
    blr x16
    cbnz w0, Lcv_err
    // wDesc
    ADDRESS x9, _rt__cdn_cr_flt_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup
    add x0, sp, #56
    blr x16
    cbnz w0, Lcv_err
    // convDesc
    ADDRESS x9, _rt__cdn_cr_cnv_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup
    add x0, sp, #72
    blr x16
    cbnz w0, Lcv_err

    // setTensor4d(xDesc, fmt, dtype, n, c, h, w)
    ADDRESS x9, _rt__cdn_st_ten_fn
    ldr x16, [x9]
    ldr x0, [sp, #48]
    ldr w1, [x19, #208]
    ldr w2, [x19, #8]
    ldr w3, [x19, #16]
    ldr w4, [x19, #24]
    ldr w5, [x19, #32]
    ldr w6, [x19, #40]
    blr x16
    cbnz w0, Lcv_err

    // setTensor4d(yDesc, fmt, dtype, n, k, out_h, out_w)
    ADDRESS x9, _rt__cdn_st_ten_fn
    ldr x16, [x9]
    ldr x0, [sp, #64]
    ldr w1, [x19, #208]
    ldr w2, [x19, #8]
    ldr w3, [x19, #16]
    ldr w4, [x19, #48]
    ldr w5, [x19, #72]
    ldr w6, [x19, #80]
    blr x16
    cbnz w0, Lcv_err

    // setFilter4d(wDesc, dtype, fmt, k, c, kh, kw)
    ADDRESS x9, _rt__cdn_st_flt_fn
    ldr x16, [x9]
    ldr x0, [sp, #56]
    ldr w1, [x19, #8]
    ldr w2, [x19, #208]
    ldr w3, [x19, #48]
    ldr w4, [x19, #24]
    ldr w5, [x19, #56]
    ldr w6, [x19, #64]
    blr x16
    cbnz w0, Lcv_err

    // setConvolution2dDescriptor(cd, pad_h, pad_w, u, v, dil_h, dil_w, mode=1 (CROSS_CORRELATION), dtype)
    ADDRESS x9, _rt__cdn_st_cnv_fn
    ldr x16, [x9]
    ldr x0, [sp, #72]
    ldr w1, [x19, #88]
    ldr w2, [x19, #96]
    ldr w3, [x19, #104]
    ldr w4, [x19, #112]
    ldr w5, [x19, #120]
    ldr w6, [x19, #128]
    mov w7, #1
    ldr w9, [x19, #8]
    str w9, [sp, #0]
    blr x16
    cbnz w0, Lcv_err

    // optional setConvolutionMathType
    ADDRESS x9, _rt__cdn_mt_cnv_fn
    ldr x16, [x9]
    cbz x16, 1f
    ldr x0, [sp, #72]
    ldr w1, [x19, #144]
    blr x16

1:  cmp x20, #1
    b.eq Lcv_bwdd
    cmp x20, #2
    b.eq Lcv_bwdf

    // cudnnConvolutionForward(h, alpha, xd, x, wd, w, cd, algo, ws, wss, beta, yd, y)
    ADDRESS x9, _rt__cdn_fwd_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup_ds
    mov x0, x21
    ldr x1, [x19, #160]                 // alpha
    ldr x2, [sp, #48]                   // xDesc
    ldr x3, [x19, #176]                 // x
    ldr x4, [sp, #56]                   // wDesc
    ldr x5, [x19, #184]                 // w
    ldr x6, [sp, #72]                   // convDesc
    ldr w7, [x19, #136]                 // algo
    ldr x9, [x19, #200]                 // ws
    ldr x10, [x19, #152]                // ws_bytes
    ldr x11, [x19, #168]                // beta
    ldr x12, [sp, #64]                  // yDesc
    ldr x13, [x19, #192]                // y
    stp x9, x10, [sp, #0]
    stp x11, x12, [sp, #16]
    str x13, [sp, #32]
    blr x16
    sxtw x22, w0
    b Lcv_destroy

Lcv_bwdd:
    // cudnnConvolutionBackwardData(h, alpha, wd, w, dyd, dy, cd, algo, ws, wss, beta, dxd, dx)
    ADDRESS x9, _rt__cdn_bwdd_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup_ds
    mov x0, x21
    ldr x1, [x19, #160]                 // alpha
    ldr x2, [sp, #56]                   // wDesc
    ldr x3, [x19, #184]                 // w
    ldr x4, [sp, #64]                   // dyDesc
    ldr x5, [x19, #192]                 // dy
    ldr x6, [sp, #72]                   // convDesc
    ldr w7, [x19, #136]                 // algo
    ldr x9, [x19, #200]                 // ws
    ldr x10, [x19, #152]                // ws_bytes
    ldr x11, [x19, #168]                // beta
    ldr x12, [sp, #48]                  // dxDesc
    ldr x13, [x19, #176]                // dx
    stp x9, x10, [sp, #0]
    stp x11, x12, [sp, #16]
    str x13, [sp, #32]
    blr x16
    sxtw x22, w0
    b Lcv_destroy

Lcv_bwdf:
    // cudnnConvolutionBackwardFilter(h, alpha, xd, x, dyd, dy, cd, algo, ws, wss, beta, dwd, dw)
    ADDRESS x9, _rt__cdn_bwdf_fn
    ldr x16, [x9]
    cbz x16, Lcv_notsup_ds
    mov x0, x21
    ldr x1, [x19, #160]                 // alpha
    ldr x2, [sp, #48]                   // xDesc
    ldr x3, [x19, #176]                 // x
    ldr x4, [sp, #64]                   // dyDesc
    ldr x5, [x19, #192]                 // dy
    ldr x6, [sp, #72]                   // convDesc
    ldr w7, [x19, #136]                 // algo
    ldr x9, [x19, #200]                 // ws
    ldr x10, [x19, #152]                // ws_bytes
    ldr x11, [x19, #168]                // beta
    ldr x12, [sp, #56]                  // dwDesc
    ldr x13, [x19, #184]                // dw
    stp x9, x10, [sp, #0]
    stp x11, x12, [sp, #16]
    str x13, [sp, #32]
    blr x16
    sxtw x22, w0
    b Lcv_destroy

Lcv_notsup_ds:
    mov x22, #-ENOTSUP_ERR
    b Lcv_destroy
Lcv_err:
    sxtw x22, w0
Lcv_destroy:
    ADDRESS x9, _rt__cdn_ds_ten_fn
    ldr x16, [x9]
    cbz x16, 2f
    ldr x0, [sp, #48]
    cbz x0, 3f
    blr x16
3:  ldr x0, [sp, #64]
    cbz x0, 2f
    ADDRESS x9, _rt__cdn_ds_ten_fn
    ldr x16, [x9]
    blr x16
2:  ADDRESS x9, _rt__cdn_ds_flt_fn
    ldr x16, [x9]
    cbz x16, 4f
    ldr x0, [sp, #56]
    cbz x0, 4f
    blr x16
4:  ADDRESS x9, _rt__cdn_ds_cnv_fn
    ldr x16, [x9]
    cbz x16, 5f
    ldr x0, [sp, #72]
    cbz x0, 5f
    blr x16
5:  mov x0, x22
    b Lcv_ret
Lcv_einval:
    mov x0, #-EINVAL_ERR
    b Lcv_ret
Lcv_notsup:
    mov x0, #-ENOTSUP_ERR
Lcv_ret:
    FRAME_10_END
    ret

FUNC rt_cudnn_conv2d_forward
    mov x1, #0
    b Lcdn_conv

FUNC rt_cudnn_conv2d_bwd_data
    mov x1, #1
    b Lcdn_conv

FUNC rt_cudnn_conv2d_bwd_filter
    mov x1, #2
    b Lcdn_conv

// CuDnnUnaryArgs layout (112 bytes):
//   [0] handle, [8] dtype, [16] n, [24] c, [32] h, [40] w
//   [48] algo_or_act, [56] mode, [64] param_f64
//   [72] alpha_ptr, [80] beta_ptr, [88] x_ptr, [96] y_ptr, [104] format
FUNC rt_cudnn_softmax_forward
    FRAME_10 32
    cbz x0, Lsmf_einval
    mov x19, x0
    bl Lcdn_init
    cbz x0, Lsmf_notsup
    ldr x0, [x19, #0]
    bl Lcdn_get
    cbz x0, Lsmf_einval
    mov x20, x0
    str xzr, [sp, #16]
    ADDRESS x9, _rt__cdn_cr_ten_fn
    ldr x16, [x9]
    cbz x16, Lsmf_notsup
    add x0, sp, #16
    blr x16
    cbnz w0, Lsmf_err
    ADDRESS x9, _rt__cdn_st_ten_fn
    ldr x16, [x9]
    ldr x0, [sp, #16]
    ldr w1, [x19, #104]
    ldr w2, [x19, #8]
    ldr w3, [x19, #16]
    ldr w4, [x19, #24]
    ldr w5, [x19, #32]
    ldr w6, [x19, #40]
    blr x16
    cbnz w0, Lsmf_err
    ADDRESS x9, _rt__cdn_sm_fwd_fn
    ldr x16, [x9]
    cbz x16, Lsmf_notsup_ds
    mov x0, x20
    ldr w1, [x19, #48]                  // algo
    ldr w2, [x19, #56]                  // mode
    ldr x3, [x19, #72]                  // alpha
    ldr x4, [sp, #16]                   // xDesc
    ldr x5, [x19, #88]                  // x
    ldr x6, [x19, #80]                  // beta
    ldr x7, [sp, #16]                   // yDesc
    ldr x9, [x19, #96]                  // y
    str x9, [sp, #0]
    blr x16
    sxtw x21, w0
    b Lsmf_ds
Lsmf_notsup_ds:
    mov x21, #-ENOTSUP_ERR
    b Lsmf_ds
Lsmf_err:
    sxtw x21, w0
Lsmf_ds:
    ADDRESS x9, _rt__cdn_ds_ten_fn
    ldr x16, [x9]
    cbz x16, 1f
    ldr x0, [sp, #16]
    cbz x0, 1f
    blr x16
1:  mov x0, x21
    b Lsmf_ret
Lsmf_einval:
    mov x0, #-EINVAL_ERR
    b Lsmf_ret
Lsmf_notsup:
    mov x0, #-ENOTSUP_ERR
Lsmf_ret:
    FRAME_10_END
    ret

FUNC rt_cudnn_activation_forward
    FRAME_10 32
    cbz x0, Lacf_einval
    mov x19, x0
    bl Lcdn_init
    cbz x0, Lacf_notsup
    ldr x0, [x19, #0]
    bl Lcdn_get
    cbz x0, Lacf_einval
    mov x20, x0
    stp xzr, xzr, [sp, #16]             // xDesc, actDesc
    ADDRESS x9, _rt__cdn_cr_ten_fn
    ldr x16, [x9]
    cbz x16, Lacf_notsup
    add x0, sp, #16
    blr x16
    cbnz w0, Lacf_err
    ADDRESS x9, _rt__cdn_cr_act_fn
    ldr x16, [x9]
    cbz x16, Lacf_notsup_ds
    add x0, sp, #24
    blr x16
    cbnz w0, Lacf_err
    ADDRESS x9, _rt__cdn_st_ten_fn
    ldr x16, [x9]
    ldr x0, [sp, #16]
    ldr w1, [x19, #104]
    ldr w2, [x19, #8]
    ldr w3, [x19, #16]
    ldr w4, [x19, #24]
    ldr w5, [x19, #32]
    ldr w6, [x19, #40]
    blr x16
    cbnz w0, Lacf_err
    ADDRESS x9, _rt__cdn_st_act_fn
    ldr x16, [x9]
    ldr x0, [sp, #24]
    ldr w1, [x19, #48]                  // mode
    mov w2, #0                          // NOT_PROPAGATE_NAN
    ldr d0, [x19, #64]                  // coef
    blr x16
    cbnz w0, Lacf_err
    ADDRESS x9, _rt__cdn_act_fwd_fn
    ldr x16, [x9]
    cbz x16, Lacf_notsup_ds
    mov x0, x20
    ldr x1, [sp, #24]                   // actDesc
    ldr x2, [x19, #72]                  // alpha
    ldr x3, [sp, #16]                   // xDesc
    ldr x4, [x19, #88]                  // x
    ldr x5, [x19, #80]                  // beta
    ldr x6, [sp, #16]                   // yDesc
    ldr x7, [x19, #96]                  // y
    blr x16
    sxtw x21, w0
    b Lacf_ds
Lacf_notsup_ds:
    mov x21, #-ENOTSUP_ERR
    b Lacf_ds
Lacf_err:
    sxtw x21, w0
Lacf_ds:
    ADDRESS x9, _rt__cdn_ds_ten_fn
    ldr x16, [x9]
    cbz x16, 1f
    ldr x0, [sp, #16]
    cbz x0, 1f
    blr x16
1:  ADDRESS x9, _rt__cdn_ds_act_fn
    ldr x16, [x9]
    cbz x16, 2f
    ldr x0, [sp, #24]
    cbz x0, 2f
    blr x16
2:  mov x0, x21
    b Lacf_ret
Lacf_einval:
    mov x0, #-EINVAL_ERR
    b Lacf_ret
Lacf_notsup:
    mov x0, #-ENOTSUP_ERR
Lacf_ret:
    FRAME_10_END
    ret
