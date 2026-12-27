// SHA-256 (FIPS 180-4) with the instructions for it.
//
//   rk_sha256_ready() -> 1 or 0         does this processor have them? Level x86-64-v3 does not promise it
//   rk_sha256_blocks(state, p, blocks)  8 words of 32 bits, blocks of 64 bytes. Only when they are there
// The time depends on the number of blocks alone, whatever the bytes are.
#include "rt.inc"

#define HAS_SHA (1 << 29)               // of ebx, cpuid 7

// ---- the processor ---------------------------------------------------------------------------------------
ZEROS .Lsha_known, 4, 2                 // 0 = not asked yet, 1 = no, 2 = yes. Threads that ask at once write the same

FUNC rk_sha256_ready
    mov eax, [rip + .Lsha_known]
    test eax, eax
    jnz 1f
    mov r8, rbx
    mov eax, 7                          // rt__processor_test has seen that 7 exists
    xor ecx, ecx
    cpuid
    xor eax, eax
    test ebx, HAS_SHA
    setnz al
    inc eax
    mov [rip + .Lsha_known], eax
    mov rbx, r8
1:  dec eax
    ret

// ---- blocks ----------------------------------------------------------------------------------------------
.section .rodata.sha256, "a", @progbits
.p2align 6
.Lsha_k:                                // fractions of the cube roots of the first 64 primes
    .long 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5
    .long 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    .long 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3
    .long 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    .long 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc
    .long 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    .long 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7
    .long 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    .long 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13
    .long 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    .long 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3
    .long 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    .long 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5
    .long 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    .long 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208
    .long 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
.Lsha_turn:                             // the bytes of each word the other way round
    .long 0x00010203, 0x04050607, 0x08090a0b, 0x0c0d0e0f

// Rounds \at to \at + 3 with the words in \w. The instructions want the state as f e b a in xmm1 and h g d c in xmm2,
// lowest word first, and two words with their constants in xmm0
.macro ROUNDS at, w
    vpaddd xmm0, \w, [rcx + 4 * (\at)]
    sha256rnds2 xmm2, xmm1, xmm0
    vpshufd xmm0, xmm0, 0x0e
    sha256rnds2 xmm1, xmm2, xmm0
.endm

.macro FIRST at, w
    vmovdqu \w, [rsi + 4 * (\at)]
    vpshufb \w, \w, xmm8
    ROUNDS \at, \w
.endm

// The next four words take the place of \w0, the oldest of the last sixteen
.macro NEXT at, w0, w1, w2, w3
    sha256msg1 \w0, \w1
    vpalignr xmm7, \w3, \w2, 4
    vpaddd \w0, \w0, xmm7
    sha256msg2 \w0, \w3
    ROUNDS \at, \w0
.endm

FUNC rk_sha256_blocks
    test rdx, rdx
    jle 2f
    vzeroupper                          // these instructions keep the upper halves, some processors wait for them
    lea rcx, [rip + .Lsha_k]
    vmovdqa xmm8, [rip + .Lsha_turn]
    vpshufd xmm1, [rdi], 0xb1           // b a d c
    vpshufd xmm2, [rdi + 16], 0x1b      // h g f e
    vpblendd xmm3, xmm2, xmm1, 0x0c     // h g d c
    vpalignr xmm1, xmm1, xmm2, 8        // f e b a
    vmovdqa xmm2, xmm3
.p2align 5
1:  vmovdqa xmm9, xmm1
    vmovdqa xmm10, xmm2
    FIRST 0, xmm3
    FIRST 4, xmm4
    FIRST 8, xmm5
    FIRST 12, xmm6
    .irp at, 16, 32, 48
    NEXT \at, xmm3, xmm4, xmm5, xmm6
    NEXT \at + 4, xmm4, xmm5, xmm6, xmm3
    NEXT \at + 8, xmm5, xmm6, xmm3, xmm4
    NEXT \at + 12, xmm6, xmm3, xmm4, xmm5
    .endr
    vpaddd xmm1, xmm1, xmm9
    vpaddd xmm2, xmm2, xmm10
    add rsi, 64
    dec rdx
    jnz 1b
    vpshufd xmm1, xmm1, 0x1b            // a b e f
    vpshufd xmm2, xmm2, 0xb1            // g h c d
    vpblendd xmm3, xmm1, xmm2, 0x0c     // a b c d
    vpalignr xmm2, xmm2, xmm1, 8        // e f g h
    vmovdqu [rdi], xmm3
    vmovdqu [rdi + 16], xmm2
2:  ret
