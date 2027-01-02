#include "packed.inc"

// Rush 1 compatibility entry points. Strings use an inline length prefix,
// numeric views use the borrowed Span layout defined in packed.inc.
// int rush_abi_version(void): RUSH_ABI_VERSION of include/rush.h
FUNC rk_abi_version
    mov w0, #1
    ret

// double _rk_simd_vec4_dot(const double *a, const double *b)
FUNC rk_simd_vec4_dot
// Inline vec4 dot for ARM64 clients. x0 and x1 each point to four f64.
// Returns d0. Clobbers v0-v3, preserves flags and general registers.
    ldp q0, q1, [x0]
    ldp q2, q3, [x1]
    fmul v0.2d, v0.2d, v2.2d
    fmla v0.2d, v1.2d, v3.2d
    faddp d0, v0.2d

    ret

// Four independent vec4 pairs (x0,x1), ... (x6,x7), including aliases.
// Return a homogeneous aggregate of four doubles in d0...d3 (AAPCS64).
// Preserve both the lane pairing and fused rounding of the scalar entry.
FUNC rk_simd_vec4_dot4
    ldp q0, q1, [x0]
    ldp q2, q3, [x1]
    ldp q4, q5, [x2]
    ldp q6, q7, [x3]
    ldp q16, q17, [x4]
    ldp q18, q19, [x5]
    ldp q20, q21, [x6]
    ldp q22, q23, [x7]
    fmul v0.2d, v0.2d, v2.2d
    fmul v4.2d, v4.2d, v6.2d
    fmul v16.2d, v16.2d, v18.2d
    fmul v20.2d, v20.2d, v22.2d
    fmla v0.2d, v1.2d, v3.2d
    fmla v4.2d, v5.2d, v7.2d
    fmla v16.2d, v17.2d, v19.2d
    fmla v20.2d, v21.2d, v23.2d
    faddp v0.2d, v0.2d, v4.2d
    faddp v2.2d, v16.2d, v20.2d
    dup d1, v0.d[1]
    dup d3, v2.d[1]
    ret

// out[i] = vec4_dot(a[i], b[i]), preserving the scalar FMA pairing.
// a and b contain n contiguous vec4s. out must not overlap either input.
FUNC rk_simd_vec4_dot_many
    cmp x3, #2
    b.lo 2f
1:
    ldp q0, q1, [x1], #32
    ldp q2, q3, [x2], #32
    ldp q4, q5, [x1], #32
    ldp q6, q7, [x2], #32
    fmul v0.2d, v0.2d, v2.2d
    fmul v4.2d, v4.2d, v6.2d
    fmla v0.2d, v1.2d, v3.2d
    fmla v4.2d, v5.2d, v7.2d
    faddp v0.2d, v0.2d, v4.2d
    str q0, [x0], #16
    sub x3, x3, #2
    cmp x3, #2
    b.hs 1b
2:
    cbz x3, 3f
    ldp q0, q1, [x1]
    ldp q2, q3, [x2]
    fmul v0.2d, v0.2d, v2.2d
    fmla v0.2d, v1.2d, v3.2d
    faddp d0, v0.2d
    str d0, [x0]
3:
    ret

// int _rk_asm_vec4_dot_many(RushAsmBuf *x0_out, const RushAsmBuf *x1_a, const RushAsmBuf *x2_b, int64_t x3_n)
// Returns 1 on success, 0 on invalid buffer/shape/overlap. Allows a == b.
FUNC rk_asm_vec4_dot_many
    cbz x0, Lv4m_bad
    cbz x1, Lv4m_bad
    cbz x2, Lv4m_bad
    tbnz x3, #63, Lv4m_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv4m_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv4m_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv4m_bad
    cbz x3, Lv4m_ok
    lsr x9, x3, #58
    cbnz x9, Lv4m_bad
    ldp x4, x5, [x0, #BUF_DATA_OFF]
    ldp x6, x7, [x1, #BUF_DATA_OFF]
    ldp x8, x9, [x2, #BUF_DATA_OFF]
    cbz x4, Lv4m_bad
    cbz x6, Lv4m_bad
    cbz x8, Lv4m_bad
    cmp x5, x3
    b.lo Lv4m_bad
    lsl x10, x3, #2
    cmp x7, x10
    b.lo Lv4m_bad
    cmp x9, x10
    b.lo Lv4m_bad
    // Reject overlap between [out, out + n*8) and [a, a + n*32) or [b, b + n*32)
    add x11, x4, x3, lsl #3
    add x12, x6, x3, lsl #5
    cmp x4, x12
    ccmp x6, x11, #2, lo
    b.lo Lv4m_bad
    add x13, x8, x3, lsl #5
    cmp x4, x13
    ccmp x8, x11, #2, lo
    b.lo Lv4m_bad
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, x4
    mov x1, x6
    mov x2, x8
    bl _rk_simd_vec4_dot_many
    ldp x29, x30, [sp], #16
Lv4m_ok:
    mov x0, #1
    ret
Lv4m_bad:
    mov x0, #0
    ret

// int _rk_asm_vec4_dot4(RushAsmBuf *x0_out, const RushAsmBuf *x1_a, const RushAsmBuf *x2_b)
// Returns 1 on success, 0 on invalid buffer/shape. Aliases permitted.
FUNC rk_asm_vec4_dot4
    cbz x0, Lv44_bad
    cbz x1, Lv44_bad
    cbz x2, Lv44_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv44_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv44_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #8
    b.ne Lv44_bad
    ldp x9, x10, [x0, #BUF_DATA_OFF]
    ldp x11, x12, [x1, #BUF_DATA_OFF]
    ldp x13, x14, [x2, #BUF_DATA_OFF]
    cbz x9, Lv44_bad
    cbz x11, Lv44_bad
    cbz x13, Lv44_bad
    cmp x10, #4
    b.lo Lv44_bad
    cmp x12, #16
    b.lo Lv44_bad
    cmp x14, #16
    b.lo Lv44_bad
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x9
    mov x0, x11
    mov x1, x13
    add x2, x11, #32
    add x3, x13, #32
    add x4, x11, #64
    add x5, x13, #64
    add x6, x11, #96
    add x7, x13, #96
    bl _rk_simd_vec4_dot4
    stp d0, d1, [x19]
    stp d2, d3, [x19, #16]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    mov x0, #1
    ret
Lv44_bad:
    mov x0, #0
    ret

// void _rk_simd_vec4_add(double *out, const double *a, const double *b)
FUNC rk_simd_vec4_add
    ldp q0, q1, [x1]
    ldp q2, q3, [x2]
    fadd v0.2d, v0.2d, v2.2d
    fadd v1.2d, v1.2d, v3.2d
    stp q0, q1, [x0]
    ret

// void _rk_simd_vec4_fma(double *out, const double *a, const double *b, const double *c)
// out = c + a * b
FUNC rk_simd_vec4_fma
    ldp q0, q1, [x3]
    ldp q2, q3, [x1]
    ldp q4, q5, [x2]
    fmla v0.2d, v2.2d, v4.2d
    fmla v1.2d, v3.2d, v5.2d
    stp q0, q1, [x0]
    ret

// double _rk_simd_f64_sum(const double *arr, size_t n)
FUNC rk_simd_f64_sum
    movi v0.2d, #0
    movi v1.2d, #0
    movi v2.2d, #0
    movi v3.2d, #0
    cmp x1, #8
    b.lo Lfsum_2
Lfsum_8:
    ldp q4, q5, [x0], #32
    ldp q6, q7, [x0], #32
    fadd v0.2d, v0.2d, v4.2d
    fadd v1.2d, v1.2d, v5.2d
    fadd v2.2d, v2.2d, v6.2d
    fadd v3.2d, v3.2d, v7.2d
    sub x1, x1, #8
    cmp x1, #8
    b.hs Lfsum_8
Lfsum_2:
    fadd v0.2d, v0.2d, v1.2d
    fadd v2.2d, v2.2d, v3.2d
    fadd v0.2d, v0.2d, v2.2d
    faddp d0, v0.2d
Lfsum_1:
    cbz x1, Lfsum_ret
    ldr d4, [x0], #8
    fadd d0, d0, d4
    sub x1, x1, #1
    b Lfsum_1
Lfsum_ret:
    ret

// uint64_t _rk_asm_str_hash(const RushAsmStr *x0_s)
FUNC rk_asm_str_hash
    cbz x0, 1f
    ldr x1, [x0, #STR_LEN_OFF]
    add x0, x0, #STR_DATA_OFF
    b _rk_crc32_hash
1:
    mov x0, #0
    ret

// uint64_t _rk_asm_u8_hash(const RushAsmBuf *x0_b, int64_t x1_off, int64_t x2_len)
FUNC rk_asm_u8_hash
    cbz x0, 1f
    tbnz x1, #63, 1f
    tbnz x2, #63, 1f
    ldr x3, [x0, #BUF_LEN_OFF]
    cmp x1, x3
    b.hi 1f
    sub x4, x3, x1
    cmp x2, x4
    b.hi 1f
    ldr x4, [x0, #BUF_DATA_OFF]
    add x0, x4, x1
    mov x1, x2
    b _rk_crc32_hash
1:
    mov x0, #0
    ret

// int64_t _rk_asm_str_eq(const RushAsmStr *x0_a, const RushAsmStr *x1_b)
FUNC rk_asm_str_eq
    cbz x0, Lu8eq_false
    cbz x1, Lu8eq_false
    cmp x0, x1
    b.eq Lu8eq_true
    ldr x2, [x0, #STR_LEN_OFF]
    ldr x3, [x1, #STR_LEN_OFF]
    cmp x2, x3
    b.ne Lu8eq_false
    cbz x2, Lu8eq_true
    add x4, x0, #STR_DATA_OFF
    add x5, x1, #STR_DATA_OFF
    b Lu8eq_word

// int64_t _rk_asm_u8_eq(const RushAsmBuf *x0_b, int64_t x1_off, int64_t x2_len, const RushAsmStr *x3_s)
FUNC rk_asm_u8_eq
    cbz x0, Lu8eq_false
    cbz x3, Lu8eq_false
    tbnz x1, #63, Lu8eq_false
    tbnz x2, #63, Lu8eq_false
    ldr x4, [x3, #STR_LEN_OFF]
    cmp x2, x4
    b.ne Lu8eq_false
    ldr x5, [x0, #BUF_LEN_OFF]
    cmp x1, x5
    b.hi Lu8eq_false
    sub x6, x5, x1
    cmp x2, x6
    b.hi Lu8eq_false
    cbz x2, Lu8eq_true
    ldr x4, [x0, #BUF_DATA_OFF]
    add x4, x4, x1
    add x5, x3, #STR_DATA_OFF
Lu8eq_word:
    cmp x2, #8
    b.lo Lu8eq_byte
    ldr x6, [x4], #8
    ldr x7, [x5], #8
    cmp x6, x7
    b.ne Lu8eq_false
    sub x2, x2, #8
    b Lu8eq_word
Lu8eq_byte:
    // Compare the head and tail of a short slice. Overlap is harmless,
    // and no load can go past either end even at an unmapped page.
    tbz x2, #2, 1f
    sub x8, x2, #4
    ldr w6, [x4]
    ldr w7, [x5]
    ldr w9, [x4, x8]
    ldr w10, [x5, x8]
    cmp w6, w7
    ccmp w9, w10, #0, eq
    cset w0, eq
    ret
1:
    tbz x2, #1, 2f
    sub x8, x2, #2
    ldrh w6, [x4]
    ldrh w7, [x5]
    ldrh w9, [x4, x8]
    ldrh w10, [x5, x8]
    cmp w6, w7
    ccmp w9, w10, #0, eq
    cset w0, eq
    ret
2:
    cbz x2, Lu8eq_true
    ldrb w6, [x4]
    ldrb w7, [x5]
    cmp w6, w7
    cset w0, eq
    ret
Lu8eq_true:
    mov x0, #1
    ret
Lu8eq_false:
    mov x0, #0
    ret

// int64_t _rk_asm_u8_find(const RushAsmBuf *x0_b, int64_t x1_start, int64_t x2_end, const RushAsmStr *x3_needle)
// NEON 64B+16B first+last byte SIMD scan (leaf for slen >= 2, tail-calls _rk_asm_u8_find_byte for slen == 1).
FUNC rk_asm_u8_find
    cbz x0, Lu8f_miss
    cbz x3, Lu8f_miss

    ldr x4, [x0, #BUF_LEN_OFF]
    cmp x1, #0
    csel x1, xzr, x1, lt
    cmp x2, x4
    csel x2, x4, x2, gt

    ldr x11, [x3, #STR_LEN_OFF] // slen
    cbnz x11, 1f
    cmp x1, x2
    b.hi Lu8f_miss
    mov x0, x1
    ret
1:
    cmp x1, x2
    b.ge Lu8f_miss
    sub x5, x2, x1
    cmp x5, x11
    b.lo Lu8f_miss

    cmp x11, #1
    b.ne 2f
    ldrb w3, [x3, #STR_DATA_OFF]
    b _rk_asm_u8_find_byte
2:
    ldr x6, [x0, #BUF_DATA_OFF] // base
    add x7, x6, x1              // cur = base + start
    add x8, x6, x2
    sub x8, x8, x11
    add x8, x8, #1              // limit_start = base + end - slen + 1
    add x10, x3, #STR_DATA_OFF  // needle
    sub x12, x11, #1            // slen - 1 (>= 1)
    ldrb w13, [x10]             // first
    ldrb w14, [x10, x12]        // last
    dup v0.16b, w13
    dup v1.16b, w14

Lu8f_vec64_loop:
    add x9, x7, #64
    cmp x9, x8
    b.hi Lu8f_vec_loop
    ldp q2, q3, [x7]
    ldp q4, q5, [x7, #32]
    add x4, x7, x12
    ldp q6, q7, [x4]
    ldp q16, q17, [x4, #32]
    cmeq v2.16b, v2.16b, v0.16b
    cmeq v6.16b, v6.16b, v1.16b
    and v2.16b, v2.16b, v6.16b
    cmeq v3.16b, v3.16b, v0.16b
    cmeq v7.16b, v7.16b, v1.16b
    and v3.16b, v3.16b, v7.16b
    cmeq v4.16b, v4.16b, v0.16b
    cmeq v16.16b, v16.16b, v1.16b
    and v4.16b, v4.16b, v16.16b
    cmeq v5.16b, v5.16b, v0.16b
    cmeq v17.16b, v17.16b, v1.16b
    and v5.16b, v5.16b, v17.16b
    orr v2.16b, v2.16b, v3.16b
    orr v4.16b, v4.16b, v5.16b
    orr v2.16b, v2.16b, v4.16b
    umaxp v2.16b, v2.16b, v2.16b
    fmov x15, d2
    cbnz x15, Lu8f_vec_loop
    mov x7, x9
    b Lu8f_vec64_loop

Lu8f_vec_loop:
    add x9, x7, #16
    cmp x9, x8
    b.hi Lu8f_tail_loop
    ld1 {v2.16b}, [x7]
    add x4, x7, x12
    ld1 {v3.16b}, [x4]
    cmeq v2.16b, v2.16b, v0.16b
    cmeq v3.16b, v3.16b, v1.16b
    and v2.16b, v2.16b, v3.16b
    shrn v2.8b, v2.8h, #4
    fmov x15, d2
    cbz x15, Lu8f_vec_next

Lu8f_nibble_loop:
    rbit x16, x15
    clz x16, x16
    lsr x17, x16, #2
    add x0, x7, x17
    cmp x12, #1
    b.eq Lu8f_found_cand
    mov x1, #1
Lu8f_mid_loop:
    ldrb w4, [x0, x1]
    ldrb w5, [x10, x1]
    cmp w4, w5
    b.ne Lu8f_nibble_next
    add x1, x1, #1
    cmp x1, x12
    b.lo Lu8f_mid_loop
Lu8f_found_cand:
    sub x0, x0, x6
    ret
Lu8f_nibble_next:
    mov x4, #0xF
    lsl x4, x4, x16
    bic x15, x15, x4
    cbnz x15, Lu8f_nibble_loop
Lu8f_vec_next:
    mov x7, x9
    b Lu8f_vec_loop

Lu8f_tail_loop:
    cmp x7, x8
    b.hs Lu8f_miss
    ldrb w4, [x7]
    cmp w4, w13
    b.ne Lu8f_tail_next
    ldrb w5, [x7, x12]
    cmp w5, w14
    b.ne Lu8f_tail_next
    cmp x12, #1
    b.eq Lu8f_found_tail
    mov x1, #1
Lu8f_tail_mid:
    ldrb w4, [x7, x1]
    ldrb w5, [x10, x1]
    cmp w4, w5
    b.ne Lu8f_tail_next
    add x1, x1, #1
    cmp x1, x12
    b.lo Lu8f_tail_mid
Lu8f_found_tail:
    sub x0, x7, x6
    ret
Lu8f_tail_next:
    add x7, x7, #1
    b Lu8f_tail_loop

Lu8f_miss:
    mov x0, #-1
    ret

// int64_t _rk_asm_u8_find_byte(const RushAsmBuf *x0_b, int64_t x1_start, int64_t x2_end, int64_t x3_byte)
// Pure leaf NEON 16B byte scan.
FUNC rk_asm_u8_find_byte
    cbz x0, Lu8fb_none
    ldr x4, [x0, #BUF_LEN_OFF]
    cmp x1, #0
    csel x1, xzr, x1, lt
    cmp x2, x4
    csel x2, x4, x2, gt
    cmp x1, x2
    b.ge Lu8fb_none
    ldr x6, [x0, #BUF_DATA_OFF]
    add x7, x6, x1              // cur = base + start
    add x8, x6, x2              // endp = base + end
    and w3, w3, #0xFF
    dup v0.16b, w3
Lu8fb_vec:
    add x9, x7, #16
    cmp x9, x8
    b.hi Lu8fb_tail
    ld1 {v1.16b}, [x7]
    cmeq v1.16b, v1.16b, v0.16b
    shrn v1.8b, v1.8h, #4
    fmov x15, d1
    cbnz x15, Lu8fb_hit_vec
    mov x7, x9
    b Lu8fb_vec
Lu8fb_hit_vec:
    rbit x15, x15
    clz x15, x15
    add x0, x7, x15, lsr #2
    sub x0, x0, x6
    ret
Lu8fb_tail:
    cmp x7, x8
    b.hs Lu8fb_none
    ldrb w4, [x7]
    cmp w4, w3
    b.eq Lu8fb_hit_tail
    add x7, x7, #1
    b Lu8fb_tail
Lu8fb_hit_tail:
    sub x0, x7, x6
    ret
Lu8fb_none:
    mov x0, #-1
    ret




// uint32_t u8_crc32[c](buffer, offset, length, previous_finalized_crc)
// -1 is outside the unsigned 32-bit result domain, including for empty spans.
.text
.p2align 2
FUNC rk_asm_u8_crc32c
    mov w4, #1
    b Lcrc_begin
FUNC rk_asm_u8_crc32
    mov w4, #0
Lcrc_begin:
    cbz x0, Lcrc_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne Lcrc_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lcrc_bad
    cmp x2, x9
    b.hi Lcrc_bad
    add x8, x8, x1
    mvn w0, w3
    cbz w4, Lcrc_ieee
    cmp x2, #8
    b.lo 2f
1:
    ldr x9, [x8], #8
    crc32cx w0, w0, x9
    sub x2, x2, #8
    cmp x2, #8
    b.hs 1b
2:
    cbz x2, Lcrc_done
    ldrb w9, [x8], #1
    crc32cb w0, w0, w9
    sub x2, x2, #1
    b 2b
Lcrc_ieee:
    cmp x2, #8
    b.lo 2f
1:
    ldr x9, [x8], #8
    crc32x w0, w0, x9
    sub x2, x2, #8
    cmp x2, #8
    b.hs 1b
2:
    cbz x2, Lcrc_done
    ldrb w9, [x8], #1
    crc32b w0, w0, w9
    sub x2, x2, #1
    b 2b
Lcrc_done:
    mvn w0, w0
    ret
Lcrc_bad:
    mov x0, #-1
    ret

// Single unaligned little-endian load/store with one checked span.
// A narrow load is unsigned, stores return the offset of the next byte.
.text
.p2align 2
FUNC rk_asm_u8_le
    mov w4, #0
    b Lle_range
FUNC rk_asm_u8_put_le
    mov w4, #1
Lle_range:
    cbz x0, Lle_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne Lle_bad
    ldp x8, x9, [x0]
    subs x9, x9, x1
    b.lo Lle_bad
    cmp x9, x2
    b.lo Lle_bad
    cmp x2, #4
    b.eq Lle_four
    cmp x2, #8
    b.eq Lle_eight
    cmp x2, #2
    b.ne Lle_bad
    cbnz w4, 1f
    ldrh w0, [x8, x1]
    ret
1:
    strh w3, [x8, x1]
    b Lle_stored
Lle_four:
    cbnz w4, 1f
    ldr w0, [x8, x1]
    ret
1:
    str w3, [x8, x1]
    b Lle_stored
Lle_eight:
    cbnz w4, 1f
    ldr x0, [x8, x1]
    ret
1:
    str x3, [x8, x1]
Lle_stored:
    add x0, x1, x2
    ret
Lle_bad:
    mov x0, #-1
    ret

// int64_t _rk_asm_u8_ht_lookup(
//   RushAsmBuf *x0_ht_row,   // i64_buf (-1 = empty, >=0 = row)
//   RushAsmBuf *x1_ht_hash,  // i64_buf
//   RushAsmBuf *x2_bytes,    // u8_buf
//   RushAsmBuf *x3_off,      // i64_buf
//   RushAsmBuf *x4_len,      // i64_buf
//   RushAsmStr *x5_probe,    // str
//   int64_t     x6_mask      // ht_cap - 1 (power-of-two mask)
// ) -> row index (>= 0) or -1
.p2align 4
FUNC rk_asm_u8_ht_lookup
    cbz x0, Lht_miss
    cbz x1, Lht_miss
    cbz x2, Lht_miss
    cbz x3, Lht_miss
    cbz x4, Lht_miss
    cbz x5, Lht_miss
    tbnz x6, #63, Lht_miss
    add x9, x6, #1
    tst x9, x6
    b.ne Lht_miss
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #8
    ldr x9, [x1, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x3, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x4, #BUF_ES_OFF]
    ccmp x9, #8, #0, eq
    ldr x9, [x2, #BUF_ES_OFF]
    ccmp x9, #1, #0, eq
    b.ne Lht_miss
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x9, x6
    b.ls Lht_miss
    ldr x9, [x1, #BUF_LEN_OFF]
    cmp x9, x6
    b.ls Lht_miss

    ldr x7, [x5, #STR_LEN_OFF]
    tbnz x7, #63, Lht_miss
    add x8, x5, #STR_DATA_OFF

    mvn w9, wzr
    movz x10, #0x79B9
    movk x10, #0x9E37, lsl #16
    eor x10, x7, x10
    crc32cx w9, w9, x10
    mov x10, x8
    subs x11, x7, #8
    b.lo Lht_crc_tail
Lht_crc_8:
    ldr x12, [x10], #8
    crc32cx w9, w9, x12
    subs x11, x11, #8
    b.hs Lht_crc_8
Lht_crc_tail:
    tbz x11, #2, 1f
    ldr w12, [x10], #4
    crc32cw w9, w9, w12
1:
    tbz x11, #1, 2f
    ldrh w12, [x10], #2
    crc32ch w9, w9, w12
2:
    tbz x11, #0, 3f
    ldrb w12, [x10]
    crc32cb w9, w9, w12
3:
    mvn w9, w9
    orr x9, x9, x9, lsl #32

    ldr x0, [x0, #BUF_DATA_OFF]
    ldr x1, [x1, #BUF_DATA_OFF]
    ldp x2, x13, [x2, #BUF_DATA_OFF]
    ldp x3, x14, [x3, #BUF_DATA_OFF]
    ldp x4, x12, [x4, #BUF_DATA_OFF]
    cmp x12, x14
    csel x14, x12, x14, lo
    and x10, x9, x6
    add x15, x6, #1
Lht_probe:
    ldr x11, [x0, x10, lsl #3]
    tbnz x11, #63, Lht_miss
    ldr x12, [x1, x10, lsl #3]
    cmp x12, x9
    b.ne Lht_next
    cmp x11, x14
    b.hs Lht_next
    ldr x12, [x4, x11, lsl #3]
    cmp x12, x7
    b.ne Lht_next
    ldr x5, [x3, x11, lsl #3]
    tbnz x5, #63, Lht_next
    cmp x5, x13
    b.hi Lht_next
    sub x12, x13, x5
    cmp x7, x12
    b.hi Lht_next
    cbz x7, Lht_hit

    add x5, x2, x5
    mov x12, x8
    mov x16, x7
Lht_eq_word:
    cmp x16, #8
    b.lo Lht_eq_short
    ldr x17, [x5], #8
    ldr x11, [x12], #8
    cmp x17, x11
    b.ne Lht_next
    sub x16, x16, #8
    b Lht_eq_word
Lht_eq_short:
    tbz x16, #2, 4f
    sub x16, x16, #4
    ldr w17, [x5]
    ldr w11, [x12]
    cmp w17, w11
    b.ne Lht_next
    ldr w17, [x5, x16]
    ldr w11, [x12, x16]
    cmp w17, w11
    b.ne Lht_next
    b Lht_hit
4:
    tbz x16, #1, 5f
    sub x16, x16, #2
    ldrh w17, [x5]
    ldrh w11, [x12]
    cmp w17, w11
    b.ne Lht_next
    ldrh w17, [x5, x16]
    ldrh w11, [x12, x16]
    cmp w17, w11
    b.ne Lht_next
    b Lht_hit
5:
    cbz x16, Lht_hit
    ldrb w17, [x5]
    ldrb w11, [x12]
    cmp w17, w11
    b.eq Lht_hit
Lht_next:
    add x10, x10, #1
    and x10, x10, x6
    subs x15, x15, #1
    b.ne Lht_probe
Lht_miss:
    mov x0, #-1
    ret
Lht_hit:
    ldr x0, [x0, x10, lsl #3]
    ret
