// SHA-256 of every page of an area: the hashes a code signature consists of.
// Full pages are hashed two at a time: one stream waits for itself most of the time, two
// streams together need about 1.5 times less.
.subsections_via_symbols

// Four rounds of one stream. The oldest message words \m0 leave as the words sixteen rounds later
.macro ROUNDS a, e, m0, m1, m2, m3, k, sum, old, more
    add v\sum\().4s, v\m0\().4s, v\k\().4s
    mov v\old\().16b, v\a\().16b
    sha256h q\a, q\e, v\sum\().4s
    sha256h2 q\e, q\old, v\sum\().4s
.if \more
    sha256su0 v\m0\().4s, v\m1\().4s
    sha256su1 v\m0\().4s, v\m2\().4s, v\m3\().4s
.endif
.endm

// The same for two streams: state v0 v1 and v16 v17, message v4..v7 and v20..v23
.macro ROUNDS2 m0, m1, m2, m3, n0, n1, n2, n3, more
    ldr q24, [x12], #16
    add v25.4s, v\m0\().4s, v24.4s
    add v26.4s, v\n0\().4s, v24.4s
    mov v27.16b, v0.16b
    mov v28.16b, v16.16b
    sha256h q0, q1, v25.4s
    sha256h q16, q17, v26.4s
    sha256h2 q1, q27, v25.4s
    sha256h2 q17, q28, v26.4s
.if \more
    sha256su0 v\m0\().4s, v\m1\().4s
    sha256su0 v\n0\().4s, v\n1\().4s
    sha256su1 v\m0\().4s, v\m2\().4s, v\m3\().4s
    sha256su1 v\n0\().4s, v\n2\().4s, v\n3\().4s
.endif
.endm

.section __TEXT,__const
.p2align 4
Lk256:
    .long 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    .long 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    .long 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    .long 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    .long 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    .long 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    .long 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    .long 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
Lh256:
    .long 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19

.text
// x0 = i64_buf { address, bytes, bytes of a page (a multiple of 64), address of the digests }
// Writes 32 bytes for every page, the last page may be shorter; returns the number of pages.
.p2align 4
.globl _rt_ext_0100
.globl _host_sha256
_rt_ext_0100:
.alt_entry _host_sha256
_host_sha256:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    sub sp, sp, #192                    // 64: the padding of a full page, 128: the end of a short one
    ldr x10, [x0]
    ldp x19, x20, [x10]                 // bytes, how many are left
    ldp x21, x22, [x10, #16]            // bytes of a page, digests
    mov x23, #0
    adrp x9, Lk256@PAGE
    add x9, x9, Lk256@PAGEOFF
    adrp x24, Lh256@PAGE
    add x24, x24, Lh256@PAGEOFF
    movi v4.2d, #0
    mov w11, #0x80
    stp q4, q4, [sp]
    stp q4, q4, [sp, #32]
    strb w11, [sp]
    lsl x11, x21, #3
    rev x11, x11
    str x11, [sp, #56]                  // the length in bits stands at the end, big endian

Lpair:
    cmp x20, x21, lsl #1
    b.lo Lsingle
    ldp q0, q1, [x24]
    mov v16.16b, v0.16b
    mov v17.16b, v1.16b
    mov x0, x19
    add x1, x19, x21
    lsr x2, x21, #6
    bl Lsha_two
    mov x0, sp
    mov x1, sp
    mov x2, #1
    bl Lsha_two
    rev32 v0.16b, v0.16b
    rev32 v1.16b, v1.16b
    rev32 v16.16b, v16.16b
    rev32 v17.16b, v17.16b
    stp q0, q1, [x22], #32
    stp q16, q17, [x22], #32
    add x19, x19, x21, lsl #1
    sub x20, x20, x21, lsl #1
    add x23, x23, #2
    b Lpair

Lsingle:
    cmp x20, x21
    b.lo Lshort
    ldp q0, q1, [x24]
    mov x0, x19
    lsr x2, x21, #6
    bl Lsha_one
    mov x0, sp
    mov x2, #1
    bl Lsha_one
    rev32 v0.16b, v0.16b
    rev32 v1.16b, v1.16b
    stp q0, q1, [x22], #32
    add x19, x19, x21
    sub x20, x20, x21
    add x23, x23, #1
    b Lsingle

Lshort:
    cbz x20, Ldone
    ldp q0, q1, [x24]
    mov x0, x19
    lsr x2, x20, #6
    bl Lsha_one
    // What is left, one bit, zeros and the length: one or two blocks
    add x3, sp, #64
    movi v4.2d, #0
    stp q4, q4, [x3]
    stp q4, q4, [x3, #32]
    stp q4, q4, [x3, #64]
    stp q4, q4, [x3, #96]
    and x4, x20, #63
    mov x5, #0
1:  cmp x5, x4
    b.eq 2f
    ldrb w6, [x0, x5]
    strb w6, [x3, x5]
    add x5, x5, #1
    b 1b
2:  mov w6, #0x80
    strb w6, [x3, x4]
    cmp x4, #56
    mov x2, #1
    cinc x2, x2, hs
    add x7, x3, x2, lsl #6
    lsl x6, x20, #3
    rev x6, x6
    str x6, [x7, #-8]
    mov x0, x3
    bl Lsha_one
    rev32 v0.16b, v0.16b
    rev32 v1.16b, v1.16b
    stp q0, q1, [x22]
    add x23, x23, #1

Ldone:
    mov x0, x23
    add sp, sp, #192
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// x0 = bytes, x2 = number of blocks, x9 = constants, state in v0 v1. Changes x0, x2, x12, v2..v7, v24, v25, v27
.p2align 4
Lsha_one:
    cbz x2, 2f
1:  ld1 {v4.16b, v5.16b, v6.16b, v7.16b}, [x0], #64
    mov x12, x9
    mov v2.16b, v0.16b
    mov v3.16b, v1.16b
    rev32 v4.16b, v4.16b
    rev32 v5.16b, v5.16b
    rev32 v6.16b, v6.16b
    rev32 v7.16b, v7.16b
.rept 3
    ldr q24, [x12], #16
    ROUNDS 0, 1, 4, 5, 6, 7, 24, 25, 27, 1
    ldr q24, [x12], #16
    ROUNDS 0, 1, 5, 6, 7, 4, 24, 25, 27, 1
    ldr q24, [x12], #16
    ROUNDS 0, 1, 6, 7, 4, 5, 24, 25, 27, 1
    ldr q24, [x12], #16
    ROUNDS 0, 1, 7, 4, 5, 6, 24, 25, 27, 1
.endr
    ldr q24, [x12], #16
    ROUNDS 0, 1, 4, 5, 6, 7, 24, 25, 27, 0
    ldr q24, [x12], #16
    ROUNDS 0, 1, 5, 6, 7, 4, 24, 25, 27, 0
    ldr q24, [x12], #16
    ROUNDS 0, 1, 6, 7, 4, 5, 24, 25, 27, 0
    ldr q24, [x12], #16
    ROUNDS 0, 1, 7, 4, 5, 6, 24, 25, 27, 0
    add v0.4s, v0.4s, v2.4s
    add v1.4s, v1.4s, v3.4s
    subs x2, x2, #1
    b.ne 1b
2:  ret

// x0, x1 = bytes of two streams, x2 = number of blocks (not 0) of each
.p2align 4
Lsha_two:
1:  ld1 {v4.16b, v5.16b, v6.16b, v7.16b}, [x0], #64
    ld1 {v20.16b, v21.16b, v22.16b, v23.16b}, [x1], #64
    mov x12, x9
    mov v2.16b, v0.16b
    mov v3.16b, v1.16b
    mov v18.16b, v16.16b
    mov v19.16b, v17.16b
    rev32 v4.16b, v4.16b
    rev32 v5.16b, v5.16b
    rev32 v6.16b, v6.16b
    rev32 v7.16b, v7.16b
    rev32 v20.16b, v20.16b
    rev32 v21.16b, v21.16b
    rev32 v22.16b, v22.16b
    rev32 v23.16b, v23.16b
.rept 3
    ROUNDS2 4, 5, 6, 7, 20, 21, 22, 23, 1
    ROUNDS2 5, 6, 7, 4, 21, 22, 23, 20, 1
    ROUNDS2 6, 7, 4, 5, 22, 23, 20, 21, 1
    ROUNDS2 7, 4, 5, 6, 23, 20, 21, 22, 1
.endr
    ROUNDS2 4, 5, 6, 7, 20, 21, 22, 23, 0
    ROUNDS2 5, 6, 7, 4, 21, 22, 23, 20, 0
    ROUNDS2 6, 7, 4, 5, 22, 23, 20, 21, 0
    ROUNDS2 7, 4, 5, 6, 23, 20, 21, 22, 0
    add v0.4s, v0.4s, v2.4s
    add v1.4s, v1.4s, v3.4s
    add v16.4s, v16.4s, v18.4s
    add v17.4s, v17.4s, v19.4s
    subs x2, x2, #1
    b.ne 1b
    ret
