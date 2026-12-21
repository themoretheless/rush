// Rush Pure ARM64 ASM Benchmark Suite (0 C files)

#include "defs.inc"

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_hdr:        .asciz "\n=== Rush Pure-ASM Benchmark Suite (Apple M4 Max, 100% ARM64 .S) ===\n"
.Ls_hot: .asciz "   prepared sum (folded): "
.Ls_dynamic: .asciz "   prepared sum (fn n):   "
.Ls_fn_sum: .asciz "fn f(n) { return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum() }; f(1000000)"
.Ls_wide: .asciz "   prepared sum (d=251):  "
.Ls_wide_sum: .asciz "fn f(n) { return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % 251 != 0) | sum() }; f(1000000)"
.Ls_hot_ns: .asciz " ns/exec (20,000 runs, compilation excluded)\n"
.Ls_pipeline_par: .asciz "   par_sum (auto):       "
.Ls_b1_hdr:     .asciz "1. par_pipeline_sum (1,000,000 items)\n"
.Ls_b2_hdr:     .asciz "2. par_fib_forkjoin (fib(34) == 5702887)\n"
.Ls_b3_hdr:     .asciz "3. mpmc_channel_100k (4P/4C, 100,000 msgs)\n"
.Ls_b4_hdr:     .asciz "4. neon_vec4_dot_1m (1,000,000 vec4 dots)\n"
.Ls_b5_hdr:     .asciz "5. asm_jit_compile (1,000 compile + execute + free cycles)\n"

.Ls_seq:        .asciz "   seq (1T ASM-JIT):     "
.Ls_par:        .asciz "   par (multi-core):     "
.Ls_mpmc:       .asciz "   throughput:           "
.Ls_dot:        .asciz "   latency:              "
.Ls_jit:        .asciz "   compile:              "
.Ls_ms:         .asciz " ms"
.Ls_res:        .asciz " (result="
.Ls_rparen_nl:  .asciz ")\n"
.Ls_speedup:    .asciz "   speedup:              "
.Ls_x_nl:       .asciz "x\n"
.Ls_m_per_s:    .asciz " M msgs/sec, "
.Ls_ns_msg:     .asciz " ns/msg\n"
.Ls_ns_dot:     .asciz " ns/dot\n"
.Ls_us_cmp:     .asciz " us/cycle, "
.Ls_bytes_nl:   .asciz " bytes\n"
.Ls_nl:         .asciz "\n"
.Ls_parity_err: .asciz "   ERROR: parity mismatch!\n"

// Scripts
.Ls_b1_seq:
    .asciz "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum()"
.Ls_b1_par:
    .asciz "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | par_sum()"

.Ls_b2_seq:
    .asciz "fn fib(n) { if n <= 1 { return n }; return fib(n-1) + fib(n-2) }; fib(34)"
.Ls_b2_par:
    .asciz "fn par_fib(n) { if n <= 20 { if n <= 1 { return n }; return par_fib(n-1) + par_fib(n-2) }; let t = spawn par_fib(n-1); let b = par_fib(n-2); return await t + b }; par_fib(34)"

.Ls_b5_fma:
    .asciz "fn f(a, b, c) { return c + a * b }; f(2.0, 3.0, 5.0)"
.Ls_b6_hdr:     .asciz "6. u8_crc32_64k (10,000 x 64 KiB)\n"
.Ls_b7_hdr:     .asciz "7. f32_kernels_4k (dot 100k, softmax 2k)\n"
.Ls_b7_dot:     .asciz "   f32_dot (4096):       "
.Ls_b7_sm:      .asciz "   f32_softmax (4096):   "
.Ls_b8_hdr:     .asciz "8. compile_use_math (100 compile + exec + free cycles)\n"
.Ls_b8_src:     .asciz "use math\nlet v = vec3(1.0, 2.0, 3.0); dot3(v, v)"
.Ls_b9_hdr:     .asciz "9. sha256_64k (1,000 x 64 KiB)\n"
.Ls_gib_s:      .asciz " GiB/s\n"
.Ls_mib_s:      .asciz " MiB/s\n"
.Ls_us_call:    .asciz " us/call\n"

.Ls_leaf: .asciz "   prepared inc (1000):   "
.Ls_leaf_src: .asciz "fn inc(n) { return n + 1 }; mut i = 0; while i < 1000 { i = inc(i) }; i"

.section __DATA_CONST,__const
.p2align 3
.Lprepared_cases:
    // Label, source, checked integer result.
    .quad .Ls_hot,     .Ls_b1_seq,   666667333333
    .quad .Ls_dynamic, .Ls_fn_sum,   666667333333
    .quad .Ls_wide,    .Ls_wide_sum, 996016063744
    .quad .Ls_leaf,    .Ls_leaf_src, 1000
    .quad 0

.section __TEXT,__const
.align 3
.Lv4_a:     .double 1.1, 2.2, 3.3, 4.4
.Lv4_b:     .double 5.5, 6.6, 7.7, 8.8
.Lf_dot_total: .double 84700000.0
.Lf_dot_tol:   .double 0.01
.Lf_1e6:    .double 1000000.0
.Lf_1e3:    .double 1000.0
.Lf_1e5:    .double 100000.0
.Lf_crc_num: .double 655360000.0
.Lf_sha_num: .double 65536000.0
.Lf_gib_div: .double 1.073741824
.Lf_mib_div: .double 0.001048576
.Lf_2e3:    .double 2000.0
.Lf_1e2:    .double 100.0
.Lf_1024:   .double 1024.0

.zerofill __DATA,__bss,Lb_bytes64k,65536,4
.zerofill __DATA,__bss,Lb_sha_out,64,4
.zerofill __DATA,__bss,Lb_f32_a,16384,4
.zerofill __DATA,__bss,Lb_f32_b,16384,4
.zerofill __DATA,__bss,Lb_f32_out,16384,4

.section __TEXT,__text,regular,pure_instructions
.align 2

// Helper: eval cstr x0 -> writes RushAsmResult to x1, returns w0
.Leval_cstr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    bl _strlen
    mov x1, x0
    mov x0, x19
    mov w2, #0
    mov x3, x20
    bl _rush_asm_eval
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Print elapsed ns (x0) in ms (x0 / 1e6)
.Lprint_ms:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ucvtf d0, x0
    adrp x9, .Lf_1e6@PAGE
    add x9, x9, .Lf_1e6@PAGEOFF
    ldr d1, [x9]
    fdiv d0, d0, d1
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_ms@PAGE
    add x1, x1, .Ls_ms@PAGEOFF
    bl _rush_write_cstr
    ldp x29, x30, [sp], #16
    ret

// MPMC 100k producer: x0 = ch -> sends 1..25000
.Lb_mp_prod:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, #1
    movz x2, #25000
1:
    cmp x20, x2
    b.gt 2f
    mov x0, x19
    mov x1, x20
    stp x2, xzr, [sp, #-16]!
    bl _rush_chan_send
    ldp x2, xzr, [sp], #16
    add x20, x20, #1
    b 1b
2:
    mov x0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// MPMC 100k consumer: x0 = ch -> returns local sum
.Lb_mp_cons:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, #0
1:
    mov x0, x19
    add x1, sp, #32
    mov x2, #1
    bl _rush_chan_recv
    cbz x0, 2f
    ldr x1, [sp, #32]
    add x20, x20, x1
    b 1b
2:
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.globl _main
_main:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    str d8, [sp, #80]
    bl _rush_isa_report
    mov w0, #1
    adrp x1, .Ls_hdr@PAGE
    add x1, x1, .Ls_hdr@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 1. par_pipeline_sum (1,000,000 items)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b1_hdr@PAGE
    add x1, x1, .Ls_b1_hdr@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    mov x24, #0                 // no owned program yet
    movz x25, #14037            // reference sum: 666667333333
    movk x25, #14456, lsl #16
    movk x25, #155, lsl #32
    // Warmup
    adrp x0, .Ls_b1_par@PAGE
    add x0, x0, .Ls_b1_par@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lb1_failure
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x25
    b.ne .Lb1_failure

    bl _rush_now_ns
    mov x19, x0
    adrp x0, .Ls_b1_seq@PAGE
    add x0, x0, .Ls_b1_seq@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lb1_failure
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x25
    b.ne .Lb1_failure
    bl _rush_now_ns
    sub x20, x0, x19            // seq_ns
    ldr x21, [sp, #RES_VAL_OFF]

    bl _rush_now_ns
    mov x19, x0
    adrp x0, .Ls_b1_par@PAGE
    add x0, x0, .Ls_b1_par@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lb1_failure
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x25
    b.ne .Lb1_failure
    bl _rush_now_ns
    sub x22, x0, x19            // par_ns
    ldr x23, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE

    mov w0, #1
    adrp x1, .Ls_seq@PAGE
    add x1, x1, .Ls_seq@PAGEOFF
    bl _rush_write_cstr
    mov x0, x20
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_res@PAGE
    add x1, x1, .Ls_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_i64
    mov w0, #1
    adrp x1, .Ls_rparen_nl@PAGE
    add x1, x1, .Ls_rparen_nl@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    adrp x1, .Ls_pipeline_par@PAGE
    add x1, x1, .Ls_pipeline_par@PAGEOFF
    bl _rush_write_cstr
    mov x0, x22
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_res@PAGE
    add x1, x1, .Ls_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x23
    bl _rush_write_i64
    mov w0, #1
    adrp x1, .Ls_rparen_nl@PAGE
    add x1, x1, .Ls_rparen_nl@PAGEOFF
    bl _rush_write_cstr

    // Compile once, check every result against the known sum, time execution only.
    adrp x23, .Lprepared_cases@PAGE
    add x23, x23, .Lprepared_cases@PAGEOFF
.Lb1_prepare:
    ldr x22, [x23], #8
    cbz x22, .Lb1_done
    ldp x24, x21, [x23], #16
    sub sp, sp, #RES_SIZE
    mov x0, x24
    bl _strlen
    mov x1, x0
    mov x0, x24
    mov w2, #0
    bl _rush_asm_compile
    mov x24, x0
    cbz x24, .Lb1_failure
    mov x25, #20000
    mov x26, x25
    bl _rush_now_ns
    mov x19, x0
.Lb1_hot:
    mov x0, x24
    mov x1, sp
    bl _rush_asm_exec
    cbnz w0, .Lb1_failure
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x21
    b.ne .Lb1_failure
    subs x25, x25, #1
    b.ne .Lb1_hot
    bl _rush_now_ns
    sub x20, x0, x19
    mov x0, x24
    bl _rush_asm_free
    add sp, sp, #RES_SIZE
    mov w0, #1
    mov x1, x22
    bl _rush_write_cstr
    ucvtf d0, x20
    ucvtf d1, x26
    fdiv d0, d0, d1
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_hot_ns@PAGE
    add x1, x1, .Ls_hot_ns@PAGEOFF
    bl _rush_write_cstr

    b .Lb1_prepare
.Lb1_done:
    // =================================================================
    // 2. par_fib_forkjoin (fib(34) == 5702887)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b2_hdr@PAGE
    add x1, x1, .Ls_b2_hdr@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    bl _rush_now_ns
    mov x19, x0
    adrp x0, .Ls_b2_seq@PAGE
    add x0, x0, .Ls_b2_seq@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lresult_failure
    bl _rush_now_ns
    sub x20, x0, x19            // seq_ns
    ldr x21, [sp, #RES_VAL_OFF]

    bl _rush_now_ns
    mov x19, x0
    adrp x0, .Ls_b2_par@PAGE
    add x0, x0, .Ls_b2_par@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lresult_failure
    bl _rush_now_ns
    sub x22, x0, x19            // par_ns
    ldr x23, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE

    mov w0, #1
    adrp x1, .Ls_seq@PAGE
    add x1, x1, .Ls_seq@PAGEOFF
    bl _rush_write_cstr
    mov x0, x20
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_res@PAGE
    add x1, x1, .Ls_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_i64
    mov w0, #1
    adrp x1, .Ls_rparen_nl@PAGE
    add x1, x1, .Ls_rparen_nl@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    bl _rush_write_cstr
    mov x0, x22
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_res@PAGE
    add x1, x1, .Ls_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x23
    bl _rush_write_i64
    mov w0, #1
    adrp x1, .Ls_rparen_nl@PAGE
    add x1, x1, .Ls_rparen_nl@PAGEOFF
    bl _rush_write_cstr

    movz x9, #0x57, lsl #16
    movk x9, #0x04e7            // fib(34)
    cmp x21, x9
    ccmp x23, x9, #0, eq
    b.ne .Lbench_failure
    mov w0, #1
    adrp x1, .Ls_speedup@PAGE
    add x1, x1, .Ls_speedup@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x20
    ucvtf d1, x22
    fdiv d0, d0, d1
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_x_nl@PAGE
    add x1, x1, .Ls_x_nl@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 3. mpmc_channel_100k (4P/4C, 100,000 msgs)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b3_hdr@PAGE
    add x1, x1, .Ls_b3_hdr@PAGEOFF
    bl _rush_write_cstr

    mov x0, #1024
    bl _rush_chan_create
    mov x20, x0                 // ch

    sub sp, sp, #160            // [0..63]=grp, [64..95]=prods, [96..127]=cons, [128..159]=sums
    mov x0, sp
    bl _rush_group_init

    bl _rush_now_ns
    mov x19, x0

    mov x21, #0
    adrp x22, .Lb_mp_cons@PAGE
    add x22, x22, .Lb_mp_cons@PAGEOFF
1:
    cmp x21, #4
    b.hs 2f
    mov x0, sp
    mov x1, x22
    mov x2, x20
    mov x3, #0
    mov x4, #0
    mov x5, #0
    bl _rush_jit_spawn
    add x1, sp, #96
    str x0, [x1, x21, lsl #3]
    add x21, x21, #1
    b 1b
2:
    mov x21, #0
    adrp x22, .Lb_mp_prod@PAGE
    add x22, x22, .Lb_mp_prod@PAGEOFF
3:
    cmp x21, #4
    b.hs 4f
    mov x0, sp
    mov x1, x22
    mov x2, x20
    mov x3, #0
    mov x4, #0
    mov x5, #0
    bl _rush_jit_spawn
    add x1, sp, #64
    str x0, [x1, x21, lsl #3]
    add x21, x21, #1
    b 3b
4:
    add x0, sp, #64
    mov x1, #4
    mov x2, #0
    bl _rush_task_all
    mov x0, x20
    bl _rush_chan_close
    add x0, sp, #96
    mov x1, #4
    add x2, sp, #128
    bl _rush_task_all

    bl _rush_now_ns
    sub x21, x0, x19            // elapsed ns

    ldr x22, [sp, #128]
    ldr x1, [sp, #136]
    add x22, x22, x1
    ldr x1, [sp, #144]
    add x22, x22, x1
    ldr x1, [sp, #152]
    add x22, x22, x1

    mov x0, sp
    bl _rush_group_drain
    mov x0, sp
    bl _rush_group_free_tasks
    mov x0, x20
    bl _rush_chan_free
    add sp, sp, #160
    movz x9, #0x4a82, lsl #16
    movk x9, #0x3fd0            // 4 * sum(1..=25000)
    cmp x22, x9
    b.ne .Lbench_failure

    mov w0, #1
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    bl _rush_write_cstr
    mov x0, x21
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_res@PAGE
    add x1, x1, .Ls_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x22
    bl _rush_write_i64
    mov w0, #1
    adrp x1, .Ls_rparen_nl@PAGE
    add x1, x1, .Ls_rparen_nl@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    // M msgs/sec = (100000 / 1e6) / (ns / 1e9) = 100 / ms
    ucvtf d1, x21
    adrp x9, .Lf_1e6@PAGE
    add x9, x9, .Lf_1e6@PAGEOFF
    ldr d2, [x9]
    fdiv d3, d1, d2             // ms
    movz x9, #100
    ucvtf d0, x9
    fdiv d0, d0, d3
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_m_per_s@PAGE
    add x1, x1, .Ls_m_per_s@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x21
    adrp x9, .Lf_1e5@PAGE
    add x9, x9, .Lf_1e5@PAGEOFF
    ldr d2, [x9]
    fdiv d0, d0, d2
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_ns_msg@PAGE
    add x1, x1, .Ls_ns_msg@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 4. neon_vec4_dot_1m (1,000,000 vec4 dots)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b4_hdr@PAGE
    add x1, x1, .Ls_b4_hdr@PAGEOFF
    bl _rush_write_cstr

    bl _rush_now_ns
    mov x19, x0
    adrp x20, .Lv4_a@PAGE
    add x20, x20, .Lv4_a@PAGEOFF
    adrp x21, .Lv4_b@PAGE
    add x21, x21, .Lv4_b@PAGEOFF
    movz x22, #0xF, lsl #16
    movk x22, #0x4240           // 1,000,000 = 0xF4240
    fmov d8, xzr
.Lb4_loop:
    mov x0, x20
    mov x1, x21
    bl _rush_simd_vec4_dot
    fadd d8, d8, d0
    subs x22, x22, #1
    b.ne .Lb4_loop
    bl _rush_now_ns
    sub x23, x0, x19            // elapsed ns
    // 1M left-to-right additions of 84.7 incur ~0.0016 rounding error.
    adrp x9, .Lf_dot_total@PAGE
    add x9, x9, .Lf_dot_total@PAGEOFF
    ldp d0, d1, [x9]
    fsub d0, d8, d0
    fabs d0, d0
    fcmp d0, d1
    b.hi .Lbench_failure

    mov w0, #1
    adrp x1, .Ls_dot@PAGE
    add x1, x1, .Ls_dot@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    // ns/dot = elapsed / 1e6
    ucvtf d0, x23
    adrp x9, .Lf_1e6@PAGE
    add x9, x9, .Lf_1e6@PAGEOFF
    ldr d1, [x9]
    fdiv d0, d0, d1
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_ns_dot@PAGE
    add x1, x1, .Ls_ns_dot@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 5. asm_jit_compile (1,000 compile + execute + free cycles)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b5_hdr@PAGE
    add x1, x1, .Ls_b5_hdr@PAGEOFF
    bl _rush_write_cstr

    adrp x20, .Ls_b5_fma@PAGE
    add x20, x20, .Ls_b5_fma@PAGEOFF
    mov x0, x20
    bl _strlen
    mov x21, x0
    sub sp, sp, #RES_SIZE
    mov x22, #1000
    bl _rush_now_ns
    mov x19, x0
.Lb5_loop:
    mov x0, x20
    mov x1, x21
    mov w2, #0
    mov x3, sp
    bl _rush_asm_eval
    cbnz w0, .Lresult_failure
    ldp x9, x10, [sp, #RES_TY_OFF]
    cmp x9, #TY_FLOAT
    movz x11, #0x4026, lsl #48  // 11.0
    ccmp x10, x11, #0, eq
    b.ne .Lresult_failure
    subs x22, x22, #1
    b.ne .Lb5_loop
    bl _rush_now_ns
    sub x23, x0, x19
    ldr x24, [sp, #RES_BYTES_OFF]
    add sp, sp, #RES_SIZE

    mov w0, #1
    adrp x1, .Ls_jit@PAGE
    add x1, x1, .Ls_jit@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x23
    adrp x9, .Lf_1e6@PAGE
    add x9, x9, .Lf_1e6@PAGEOFF
    ldr d1, [x9]
    fdiv d0, d0, d1             // 1000 compiles -> ns / 1e6 = us per compile!
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_us_cmp@PAGE
    add x1, x1, .Ls_us_cmp@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x24
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Ls_bytes_nl@PAGE
    add x1, x1, .Ls_bytes_nl@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 6. u8_crc32_64k (10,000 x 64 KiB)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b6_hdr@PAGE
    add x1, x1, .Ls_b6_hdr@PAGEOFF
    bl _rush_write_cstr

    adrp x9, Lb_bytes64k@PAGE
    add x9, x9, Lb_bytes64k@PAGEOFF
    mov w10, #0
    mov w11, #65536
.Lb6_init:
    strb w10, [x9, x10]
    add w10, w10, #1
    cmp w10, w11
    b.lo .Lb6_init

    sub sp, sp, #32             // [0..23]=u8_buf desc
    str x9, [sp, #BUF_DATA_OFF]
    mov x10, #65536
    str x10, [sp, #BUF_LEN_OFF]
    mov x10, #1
    str x10, [sp, #BUF_ES_OFF]

    mov x0, sp
    mov x1, #0
    mov x2, #65536
    mov w3, #0
    bl _rush_asm_u8_crc32
    cmn w0, #1
    b.eq .Lb6_fail
    mov w24, w0                 // expected CRC32

    bl _rush_now_ns
    mov x19, x0
    mov w22, #10000
.Lb6_loop:
    mov x0, sp
    mov x1, #0
    mov x2, #65536
    mov w3, #0
    bl _rush_asm_u8_crc32
    cmp w0, w24
    b.ne .Lb6_fail
    subs w22, w22, #1
    b.ne .Lb6_loop
    bl _rush_now_ns
    sub x23, x0, x19
    add sp, sp, #32

    mov w0, #1
    adrp x1, .Ls_dot@PAGE
    add x1, x1, .Ls_dot@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x23
    adrp x9, .Lf_gib_div@PAGE
    ldr d1, [x9, .Lf_gib_div@PAGEOFF]
    fmul d0, d0, d1
    adrp x9, .Lf_crc_num@PAGE
    ldr d1, [x9, .Lf_crc_num@PAGEOFF]
    fdiv d0, d1, d0
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_gib_s@PAGE
    add x1, x1, .Ls_gib_s@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 7. f32_kernels_4k (dot 100k, softmax 2k)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b7_hdr@PAGE
    add x1, x1, .Ls_b7_hdr@PAGEOFF
    bl _rush_write_cstr

    adrp x9, Lb_f32_a@PAGE
    add x9, x9, Lb_f32_a@PAGEOFF
    adrp x10, Lb_f32_b@PAGE
    add x10, x10, Lb_f32_b@PAGEOFF
    fmov s0, #1.0
    fmov s1, #0.25
    mov w11, #4096
.Lb7_init:
    str s0, [x9], #4
    str s1, [x10], #4
    subs w11, w11, #1
    b.ne .Lb7_init

    sub sp, sp, #80             // [0]=a, [24]=b, [48]=out
    adrp x9, Lb_f32_a@PAGE
    add x9, x9, Lb_f32_a@PAGEOFF
    str x9, [sp, #BUF_DATA_OFF]
    mov x10, #4096
    str x10, [sp, #BUF_LEN_OFF]
    mov x11, #4
    str x11, [sp, #BUF_ES_OFF]
    adrp x9, Lb_f32_b@PAGE
    add x9, x9, Lb_f32_b@PAGEOFF
    str x9, [sp, #(24 + BUF_DATA_OFF)]
    str x10, [sp, #(24 + BUF_LEN_OFF)]
    str x11, [sp, #(24 + BUF_ES_OFF)]
    adrp x9, Lb_f32_out@PAGE
    add x9, x9, Lb_f32_out@PAGEOFF
    str x9, [sp, #(48 + BUF_DATA_OFF)]
    str x10, [sp, #(48 + BUF_LEN_OFF)]
    str x11, [sp, #(48 + BUF_ES_OFF)]

    bl _rush_now_ns
    mov x19, x0
    movz w22, #(100000 & 0xFFFF)
    movk w22, #(100000 >> 16), lsl #16
.Lb7_dot_loop:
    mov x0, sp
    add x1, sp, #24
    bl _rush_asm_f32_dot
    adrp x9, .Lf_1024@PAGE
    ldr d1, [x9, .Lf_1024@PAGEOFF]
    fcmp d0, d1
    b.ne .Lb7_fail
    subs w22, w22, #1
    b.ne .Lb7_dot_loop
    bl _rush_now_ns
    sub x23, x0, x19

    mov w0, #1
    adrp x1, .Ls_b7_dot@PAGE
    add x1, x1, .Ls_b7_dot@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr

    bl _rush_now_ns
    mov x19, x0
    mov w22, #2000
.Lb7_sm_loop:
    mov x0, sp
    add x1, sp, #48
    bl _rush_asm_f32_softmax
    cmp x0, #1
    b.ne .Lb7_fail
    subs w22, w22, #1
    b.ne .Lb7_sm_loop
    bl _rush_now_ns
    sub x23, x0, x19
    add sp, sp, #80

    mov w0, #1
    adrp x1, .Ls_b7_sm@PAGE
    add x1, x1, .Ls_b7_sm@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 8. compile_use_math (100 compile + execute + free cycles)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b8_hdr@PAGE
    add x1, x1, .Ls_b8_hdr@PAGEOFF
    bl _rush_write_cstr

    adrp x20, .Ls_b8_src@PAGE
    add x20, x20, .Ls_b8_src@PAGEOFF
    mov x0, x20
    bl _strlen
    mov x21, x0
    sub sp, sp, #RES_SIZE
    mov w22, #100
    bl _rush_now_ns
    mov x19, x0
.Lb8_loop:
    mov x0, x20
    mov x1, x21
    mov w2, #0
    mov x3, sp
    bl _rush_asm_eval
    cbnz w0, .Lresult_failure
    ldp x9, x10, [sp, #RES_TY_OFF]
    cmp x9, #TY_FLOAT
    movz x11, #0x402C, lsl #48  // 14.0
    ccmp x10, x11, #0, eq
    b.ne .Lresult_failure
    subs w22, w22, #1
    b.ne .Lb8_loop
    bl _rush_now_ns
    sub x23, x0, x19
    add sp, sp, #RES_SIZE

    mov w0, #1
    adrp x1, .Ls_jit@PAGE
    add x1, x1, .Ls_jit@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x23
    adrp x9, .Lf_1e5@PAGE
    ldr d1, [x9, .Lf_1e5@PAGEOFF]
    fdiv d0, d0, d1             // 100 cycles -> ns / 1e5 = us/cycle
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_us_call@PAGE
    add x1, x1, .Ls_us_call@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // 9. sha256_64k (1,000 x 64 KiB)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_b9_hdr@PAGE
    add x1, x1, .Ls_b9_hdr@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #48             // [0]=in, [24]=out
    adrp x9, Lb_bytes64k@PAGE
    add x9, x9, Lb_bytes64k@PAGEOFF
    str x9, [sp, #BUF_DATA_OFF]
    mov x10, #65536
    str x10, [sp, #BUF_LEN_OFF]
    mov x11, #1
    str x11, [sp, #BUF_ES_OFF]
    adrp x9, Lb_sha_out@PAGE
    add x9, x9, Lb_sha_out@PAGEOFF
    str x9, [sp, #(24 + BUF_DATA_OFF)]
    mov x10, #32
    str x10, [sp, #(24 + BUF_LEN_OFF)]
    str x11, [sp, #(24 + BUF_ES_OFF)]

    mov x19, #0                 // _rush_io_sha256 requires x19 == 0 (--io gate)
    bl _rush_now_ns
    mov x20, x0
    mov w22, #1000
.Lb9_loop:
    mov x0, sp
    mov x1, #0
    mov x2, #65536
    add x3, sp, #24
    bl _rush_io_sha256
    cbnz x0, .Lb9_fail
    subs w22, w22, #1
    b.ne .Lb9_loop
    bl _rush_now_ns
    sub x23, x0, x20
    add sp, sp, #48

    mov w0, #1
    adrp x1, .Ls_dot@PAGE
    add x1, x1, .Ls_dot@PAGEOFF
    bl _rush_write_cstr
    mov x0, x23
    bl .Lprint_ms
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ls_mpmc@PAGE
    add x1, x1, .Ls_mpmc@PAGEOFF
    bl _rush_write_cstr
    ucvtf d0, x23
    adrp x9, .Lf_mib_div@PAGE
    ldr d1, [x9, .Lf_mib_div@PAGEOFF]
    fmul d0, d0, d1
    adrp x9, .Lf_sha_num@PAGE
    ldr d1, [x9, .Lf_sha_num@PAGEOFF]
    fdiv d0, d1, d0
    mov w0, #1
    bl _rush_write_f64
    mov w0, #1
    adrp x1, .Ls_mib_s@PAGE
    add x1, x1, .Ls_mib_s@PAGEOFF
    bl _rush_write_cstr

    bl _rush_pool_shutdown
    mov w0, #0
    b .Lbench_return
.Lb6_fail:
    add sp, sp, #32
    b .Lbench_failure
.Lb7_fail:
    add sp, sp, #80
    b .Lbench_failure
.Lb9_fail:
    add sp, sp, #48
    b .Lbench_failure
.Lb1_failure:
    cbz x24, .Lresult_failure
    mov x0, x24
    bl _rush_asm_free
.Lresult_failure:
    add sp, sp, #RES_SIZE
.Lbench_failure:
    mov w0, #2
    adrp x1, .Ls_parity_err@PAGE
    add x1, x1, .Ls_parity_err@PAGEOFF
    bl _rush_write_cstr
    bl _rush_pool_shutdown
    mov w0, #1
.Lbench_return:
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldr d8, [sp, #80]
    ldp x29, x30, [sp], #96
    ret
