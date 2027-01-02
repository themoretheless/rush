#include "packed.inc"

.text
.p2align 2

// uint64_t _rk_crc32_hash(const char *s, size_t len)
// Hardware ARMv8 CRC32C in 8/4/2/1-byte chunks mixed to 64-bit hash
FUNC rk_crc32_hash
    mvn w8, wzr
    movz x9, #0x79B9
    movk x9, #0x9E37, lsl #16
    eor x9, x1, x9
    crc32cx w8, w8, x9
    subs x1, x1, #8
    b.lo .Lcrc_tail
.Lcrc_8:
    ldr x10, [x0], #8
    crc32cx w8, w8, x10
    subs x1, x1, #8
    b.hs .Lcrc_8
.Lcrc_tail:
    // On little-endian ARM, each instruction consumes bytes low to high.
    // The failed subtraction leaves the low three length bits intact.
    tbz x1, #2, 1f
    ldr w10, [x0], #4
    crc32cw w8, w8, w10
1:
    tbz x1, #1, 2f
    ldrh w10, [x0], #2
    crc32ch w8, w8, w10
2:
    tbz x1, #0, 3f
    ldrb w10, [x0]
    crc32cb w8, w8, w10
3:
    mvn w0, w8
    orr x0, x0, x0, lsl #32
    ret

// size_t _rk_simd_skip_ws(const char *src, size_t len, size_t pos)
// ARM64 NEON 16B/step whitespace scanner (' ', '\t', '\r', '\n')
FUNC rk_simd_skip_ws
    movi v1.16b, #0x20      // ' '
    movi v2.16b, #0x09      // '\t'
    movi v3.16b, #0x0D      // '\r'
    movi v4.16b, #0x0A      // '\n'
.Lws_vec:
    add x9, x2, #16
    cmp x9, x1
    b.hi .Lws_tail
    add x10, x0, x2
    ld1 {v0.16b}, [x10]
    cmeq v5.16b, v0.16b, v1.16b
    cmeq v6.16b, v0.16b, v2.16b
    orr v5.16b, v5.16b, v6.16b
    cmeq v6.16b, v0.16b, v3.16b
    orr v5.16b, v5.16b, v6.16b
    cmeq v6.16b, v0.16b, v4.16b
    orr v5.16b, v5.16b, v6.16b
    mvn v5.16b, v5.16b
    shrn v6.8b, v5.8h, #4
    fmov x11, d6
    cbnz x11, .Lws_found
    mov x2, x9
    b .Lws_vec
.Lws_found:
    rbit x11, x11
    clz x11, x11
    add x0, x2, x11, lsr #2
    ret
.Lws_tail:
    cmp x2, x1
    b.hs .Lws_done
    ldrb w10, [x0, x2]
    cmp w10, #0x20
    b.eq .Lws_adv
    cmp w10, #0x09
    b.eq .Lws_adv
    cmp w10, #0x0A
    b.eq .Lws_adv
    cmp w10, #0x0D
    b.eq .Lws_adv
    b .Lws_done
.Lws_adv:
    add x2, x2, #1
    b .Lws_tail
.Lws_done:
    mov x0, x2
    ret

// size_t _rk_simd_scan_ident(const char *src, size_t len, size_t pos)
// ARM64 NEON 16B/step identifier continuation scanner [A-Za-z0-9_]
FUNC rk_simd_scan_ident
    movi v1.16b, #97        // 'a'
    movi v2.16b, #25        // 'z' - 'a'
    movi v3.16b, #65        // 'A'
    movi v4.16b, #48        // '0'
    movi v7.16b, #9         // '9' - '0'
    movi v16.16b, #95       // '_'
.Lid_vec:
    add x9, x2, #16
    cmp x9, x1
    b.hi .Lid_tail
    add x10, x0, x2
    ld1 {v0.16b}, [x10]
    sub v17.16b, v0.16b, v1.16b
    cmhs v5.16b, v2.16b, v17.16b
    sub v17.16b, v0.16b, v3.16b
    cmhs v6.16b, v2.16b, v17.16b
    orr v5.16b, v5.16b, v6.16b
    sub v17.16b, v0.16b, v4.16b
    cmhs v6.16b, v7.16b, v17.16b
    orr v5.16b, v5.16b, v6.16b
    cmeq v6.16b, v0.16b, v16.16b
    orr v5.16b, v5.16b, v6.16b
    mvn v5.16b, v5.16b
    shrn v6.8b, v5.8h, #4
    fmov x11, d6
    cbnz x11, .Lid_found
    mov x2, x9
    b .Lid_vec
.Lid_found:
    rbit x11, x11
    clz x11, x11
    add x0, x2, x11, lsr #2
    ret
.Lid_tail:
    cmp x2, x1
    b.hs .Lid_done
    ldrb w10, [x0, x2]
    sub w11, w10, #'a'
    cmp w11, #25
    b.ls .Lid_adv
    sub w11, w10, #'A'
    cmp w11, #25
    b.ls .Lid_adv
    sub w11, w10, #'0'
    cmp w11, #9
    b.ls .Lid_adv
    cmp w10, #'_'
    b.eq .Lid_adv
    b .Lid_done
.Lid_adv:
    add x2, x2, #1
    b .Lid_tail
.Lid_done:
    mov x0, x2
    ret

// int64_t _rk_asm_f64_filter_gt(RushAsmBuf *x0_src, uint64_t x1_min_bits, RushAsmBuf *x2_out_idx)
// Scan f64 elements in src, write matching 0-based indices (> min) into out_idx.
.text
.p2align 4
FUNC rk_asm_f64_filter_gt
    cbz x0, .Lff_err
    cbz x2, .Lff_err
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lff_err
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lff_err
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    ldp x10, x13, [x2, #BUF_DATA_OFF]
    cmp x13, x9
    b.lo .Lff_err
    mov x11, #0
    mov x12, #0
    fmov d7, x1
    dup v7.2d, v7.d[0]
    cmp x9, #4
    b.lo .Lff_tail
    sub x17, x9, #4
.Lff_loop4:
    ldp q0, q1, [x8], #32
    fcmgt v2.2d, v0.2d, v7.2d
    fcmgt v3.2d, v1.2d, v7.2d
    // Each compare lane is all ones or zero. Pack four halfwords
    // for both fast paths with a single SIMD-to-GPR transfer.
    uzp1 v4.4s, v2.4s, v3.4s
    xtn v4.4h, v4.4s
    fmov x13, d4
    cbz x13, .Lff_next4
    cmn x13, #1
    b.eq .Lff_all4
    fmov x14, d2
    cbz x14, 1f
    str x11, [x10], #8
    add x12, x12, #1
1:
    umov x14, v2.d[1]
    cbz x14, 2f
    add x15, x11, #1
    str x15, [x10], #8
    add x12, x12, #1
2:
    fmov x14, d3
    cbz x14, 3f
    add x15, x11, #2
    str x15, [x10], #8
    add x12, x12, #1
3:
    umov x14, v3.d[1]
    cbz x14, .Lff_next4
    add x15, x11, #3
    str x15, [x10], #8
    add x12, x12, #1
    b .Lff_next4
.Lff_all4:
    add x14, x11, #1
    add x15, x11, #2
    add x16, x11, #3
    stp x11, x14, [x10], #16
    stp x15, x16, [x10], #16
    add x12, x12, #4
.Lff_next4:
    add x11, x11, #4
    cmp x11, x17
    b.ls .Lff_loop4
.Lff_tail:
    cmp x11, x9
    b.hs .Lff_done
    ldr d0, [x8], #8
    fcmp d0, d7
    b.le 4f
    str x11, [x10], #8
    add x12, x12, #1
4:
    add x11, x11, #1
    b .Lff_tail
.Lff_done:
    mov x0, x12
    ret
.Lff_err:
    mov x0, #-1
    ret

// int64_t _rk_asm_buf_gather(RushAsmBuf *x0_dst, RushAsmBuf *x1_src, RushAsmBuf *x2_idx, int64_t x3_cnt)
// Gather cnt 64-bit elements: dst[i] = src[idx[i]]. The output may be the indices themselves.
.p2align 4
FUNC rk_asm_buf_gather
    cbz x0, .Lbg_err
    cbz x1, .Lbg_err
    cbz x2, .Lbg_err
    tbnz x3, #63, .Lbg_err
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lbg_err
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lbg_err
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lbg_err
    RUSH_DISJOINT x0, 3, x1, 3, .Lbg_err
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    cmp x9, x3
    b.lo .Lbg_err
    ldp x11, x9, [x2, #BUF_DATA_OFF]
    cmp x9, x3
    b.lo .Lbg_err
    cbz x3, .Lbg_zero
    // An output that starts inside the indices would overwrite the next ones
    sub x9, x8, x11
    sub x9, x9, #1
    lsl x10, x3, #3
    sub x10, x10, #1
    cmp x9, x10
    b.lo .Lbg_err
    ldp x9, x10, [x1, #BUF_DATA_OFF]
    mov x12, x3
    cmp x12, #4
    b.lo .Lbg_tail
.Lbg_loop4:
    ldp x13, x14, [x11], #16
    ldp x15, x16, [x11], #16
    cmp x13, x10
    b.hs .Lbg_err
    cmp x14, x10
    b.hs .Lbg_err
    cmp x15, x10
    b.hs .Lbg_err
    cmp x16, x10
    b.hs .Lbg_err
    ldr x13, [x9, x13, lsl #3]
    ldr x14, [x9, x14, lsl #3]
    ldr x15, [x9, x15, lsl #3]
    ldr x16, [x9, x16, lsl #3]
    stp x13, x14, [x8], #16
    stp x15, x16, [x8], #16
    sub x12, x12, #4
    cmp x12, #4
    b.hs .Lbg_loop4
.Lbg_tail:
    cbz x12, .Lbg_done
    ldr x13, [x11], #8
    cmp x13, x10
    b.hs .Lbg_err
    ldr x13, [x9, x13, lsl #3]
    str x13, [x8], #8
    sub x12, x12, #1
    b .Lbg_tail
.Lbg_done:
.Lbg_zero:
    mov x0, x3
    ret
.Lbg_err:
    mov x0, #-1
    ret

// int64_t _rk_asm_f64_scatter_add(RushAsmBuf *x0_dst, RushAsmBuf *x1_idx, RushAsmBuf *x2_vals, int64_t x3_cnt)
// Accumulate dst[idx[i]] += vals[i] for i in 0..cnt in exact order.
.p2align 4
FUNC rk_asm_f64_scatter_add
    cbz x0, .Lsa_err
    cbz x1, .Lsa_err
    cbz x2, .Lsa_err
    tbnz x3, #63, .Lsa_err
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lsa_err
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lsa_err
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne .Lsa_err
    ldp x10, x9, [x1, #BUF_DATA_OFF]
    cmp x9, x3
    b.lo .Lsa_err
    ldp x11, x9, [x2, #BUF_DATA_OFF]
    cmp x9, x3
    b.lo .Lsa_err
    cbz x3, .Lsa_zero
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    mov x12, x3
    cmp x12, #4
    b.lo .Lsa_tail
.Lsa_loop4:
    ldp x13, x14, [x10], #16
    ldp x15, x16, [x10], #16
    ldp d0, d1, [x11], #16
    ldp d2, d3, [x11], #16
    cmp x13, x9
    b.hs .Lsa_err
    cmp x14, x9
    b.hs .Lsa_err
    cmp x15, x9
    b.hs .Lsa_err
    cmp x16, x9
    b.hs .Lsa_err
    ldr d4, [x8, x13, lsl #3]
    fadd d4, d4, d0
    str d4, [x8, x13, lsl #3]
    ldr d5, [x8, x14, lsl #3]
    fadd d5, d5, d1
    str d5, [x8, x14, lsl #3]
    ldr d6, [x8, x15, lsl #3]
    fadd d6, d6, d2
    str d6, [x8, x15, lsl #3]
    ldr d7, [x8, x16, lsl #3]
    fadd d7, d7, d3
    str d7, [x8, x16, lsl #3]
    sub x12, x12, #4
    cmp x12, #4
    b.hs .Lsa_loop4
.Lsa_tail:
    cbz x12, .Lsa_done
    ldr x13, [x10], #8
    ldr d0, [x11], #8
    cmp x13, x9
    b.hs .Lsa_err
    ldr d4, [x8, x13, lsl #3]
    fadd d4, d4, d0
    str d4, [x8, x13, lsl #3]
    sub x12, x12, #1
    b .Lsa_tail
.Lsa_done:
.Lsa_zero:
    mov x0, x3
    ret
.Lsa_err:
    mov x0, #-1
    ret

// int64_t _rk_asm_buf_gather2(RushAsmBuf *x0_dst, RushAsmBuf *x1_table, RushAsmBuf *x2_idx1, RushAsmBuf *x3_idx2, int64_t x4_cnt)
// Two-hop gather: dst[i] = table[idx1[idx2[i]]] for i in 0..cnt.
.p2align 4
FUNC rk_asm_buf_gather2
    cbz x0, .Lbg2_err
    cbz x1, .Lbg2_err
    cbz x2, .Lbg2_err
    cbz x3, .Lbg2_err
    tbnz x4, #63, .Lbg2_err
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    ldr x9, [x1, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x2, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x3, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    b.ne .Lbg2_err
    RUSH_DISJOINT x0, 3, x1, 3, .Lbg2_err
    RUSH_DISJOINT x0, 3, x2, 3, .Lbg2_err
    RUSH_DISJOINT x0, 3, x3, 3, .Lbg2_err
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    cmp x9, x4
    b.lo .Lbg2_err
    ldp x5, x9, [x3, #BUF_DATA_OFF]
    cmp x9, x4
    b.lo .Lbg2_err
    cbz x4, .Lbg2_zero
    ldp x9, x10, [x1, #BUF_DATA_OFF]
    ldp x11, x12, [x2, #BUF_DATA_OFF]
    mov x6, x4
    cmp x6, #4
    b.lo .Lbg2_tail
.Lbg2_loop4:
    // Independent paired loads. If the first index is out of range,
    // CCMP supplies C=1 so the same unsigned branch rejects either lane.
    ldp x13, x14, [x5]
    ldp x15, x16, [x5, #16]
    add x5, x5, #32
    cmp x13, x12
    ccmp x14, x12, #2, lo
    b.hs .Lbg2_err
    cmp x15, x12
    ccmp x16, x12, #2, lo
    b.hs .Lbg2_err
    ldr x13, [x11, x13, lsl #3]
    ldr x14, [x11, x14, lsl #3]
    ldr x15, [x11, x15, lsl #3]
    ldr x16, [x11, x16, lsl #3]
    cmp x13, x10
    ccmp x14, x10, #2, lo
    b.hs .Lbg2_err
    cmp x15, x10
    ccmp x16, x10, #2, lo
    b.hs .Lbg2_err
    ldr x13, [x9, x13, lsl #3]
    ldr x14, [x9, x14, lsl #3]
    ldr x15, [x9, x15, lsl #3]
    ldr x16, [x9, x16, lsl #3]
    stp x13, x14, [x8]
    stp x15, x16, [x8, #16]
    add x8, x8, #32
    sub x6, x6, #4
    cmp x6, #4
    b.hs .Lbg2_loop4
.Lbg2_tail:
    cbz x6, .Lbg2_done
    ldr x13, [x5], #8
    cmp x13, x12
    b.hs .Lbg2_err
    ldr x13, [x11, x13, lsl #3]
    cmp x13, x10
    b.hs .Lbg2_err
    ldr x13, [x9, x13, lsl #3]
    str x13, [x8], #8
    sub x6, x6, #1
    b .Lbg2_tail
.Lbg2_done:
.Lbg2_zero:
    mov x0, x4
    ret
.Lbg2_err:
    mov x0, #-1
    ret

// int64_t _rk_asm_buf_gather_join3(
//   RushAsmBuf *x0_out_oid, RushAsmBuf *x1_out_tot, RushAsmBuf *x2_out_email,
//   RushAsmBuf *x3_o_id,    RushAsmBuf *x4_o_tot,   RushAsmBuf *x5_u_email,
//   RushAsmBuf *x6_o_uids,  RushAsmBuf *x7_sel)
// Gathers 3 join columns in a single pass over sel:
//   out_oid[i]=o_id[s], out_tot[i]=o_tot[s], out_email[i]=u_email[o_uids[s]] where s=sel[i].
.p2align 4
FUNC rk_asm_buf_gather_join3
    cbz x0, .Lbgj3_err_fast
    cbz x1, .Lbgj3_err_fast
    cbz x2, .Lbgj3_err_fast
    cbz x3, .Lbgj3_err_fast
    cbz x4, .Lbgj3_err_fast
    cbz x5, .Lbgj3_err_fast
    cbz x6, .Lbgj3_err_fast
    cbz x7, .Lbgj3_err_fast
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    ldr x9, [x1, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x2, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x3, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x4, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x5, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x6, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x7, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    b.ne .Lbgj3_err_fast
    RUSH_DISJOINT x0, 3, x7, 3, .Lbgj3_err_fast
    RUSH_DISJOINT x1, 3, x7, 3, .Lbgj3_err_fast
    RUSH_DISJOINT x2, 3, x7, 3, .Lbgj3_err_fast
    ldr x9, [x0, #BUF_LEN_OFF]
    ldr x10, [x1, #BUF_LEN_OFF]
    cmp x10, x9
    b.lo .Lbgj3_err_fast
    ldr x10, [x2, #BUF_LEN_OFF]
    cmp x10, x9
    b.lo .Lbgj3_err_fast
    ldr x10, [x7, #BUF_LEN_OFF]
    cmp x10, x9
    b.lo .Lbgj3_err_fast
    cbz x9, .Lbgj3_zero

    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    str x9, [sp, #96]

    ldr x19, [x0, #BUF_DATA_OFF]
    ldr x20, [x1, #BUF_DATA_OFF]
    ldr x21, [x2, #BUF_DATA_OFF]
    ldp x22, x27, [x3, #BUF_DATA_OFF]
    ldp x23, x10, [x4, #BUF_DATA_OFF]
    cmp x10, x27
    csel x27, x10, x27, lo
    ldp x24, x25, [x5, #BUF_DATA_OFF]
    ldp x26, x10, [x6, #BUF_DATA_OFF]
    cmp x10, x27
    csel x27, x10, x27, lo
    ldr x28, [x7, #BUF_DATA_OFF]
    mov x8, x9
    cmp x8, #4
    b.lo .Lbgj3_tail
.Lbgj3_loop4:
    ldp x10, x11, [x28], #16
    ldp x12, x13, [x28], #16
    cmp x10, x27
    b.hs .Lbgj3_err
    cmp x11, x27
    b.hs .Lbgj3_err
    cmp x12, x27
    b.hs .Lbgj3_err
    cmp x13, x27
    b.hs .Lbgj3_err

    ldr x14, [x22, x10, lsl #3]
    ldr x15, [x22, x11, lsl #3]
    ldr x16, [x22, x12, lsl #3]
    ldr x17, [x22, x13, lsl #3]
    stp x14, x15, [x19], #16
    stp x16, x17, [x19], #16

    ldr x14, [x23, x10, lsl #3]
    ldr x15, [x23, x11, lsl #3]
    ldr x16, [x23, x12, lsl #3]
    ldr x17, [x23, x13, lsl #3]
    stp x14, x15, [x20], #16
    stp x16, x17, [x20], #16

    ldr x10, [x26, x10, lsl #3]
    ldr x11, [x26, x11, lsl #3]
    ldr x12, [x26, x12, lsl #3]
    ldr x13, [x26, x13, lsl #3]
    cmp x10, x25
    b.hs .Lbgj3_err
    cmp x11, x25
    b.hs .Lbgj3_err
    cmp x12, x25
    b.hs .Lbgj3_err
    cmp x13, x25
    b.hs .Lbgj3_err

    ldr x14, [x24, x10, lsl #3]
    ldr x15, [x24, x11, lsl #3]
    ldr x16, [x24, x12, lsl #3]
    ldr x17, [x24, x13, lsl #3]
    stp x14, x15, [x21], #16
    stp x16, x17, [x21], #16

    sub x8, x8, #4
    cmp x8, #4
    b.hs .Lbgj3_loop4
.Lbgj3_tail:
    cbz x8, .Lbgj3_done
    ldr x10, [x28], #8
    cmp x10, x27
    b.hs .Lbgj3_err
    ldr x14, [x22, x10, lsl #3]
    str x14, [x19], #8
    ldr x15, [x23, x10, lsl #3]
    str x15, [x20], #8
    ldr x10, [x26, x10, lsl #3]
    cmp x10, x25
    b.hs .Lbgj3_err
    ldr x14, [x24, x10, lsl #3]
    str x14, [x21], #8
    sub x8, x8, #1
    b .Lbgj3_tail
.Lbgj3_done:
    ldr x0, [sp, #96]
    b .Lbgj3_ret
.Lbgj3_err:
    mov x0, #-1
.Lbgj3_ret:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
.Lbgj3_zero:
    mov x0, #0
    ret
.Lbgj3_err_fast:
    mov x0, #-1
    ret
