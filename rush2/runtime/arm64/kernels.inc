// Shared by all kernels_*.S files.
//
// Rules of these files:
//   - C calling convention, symbols with the prefix rk_, raw addresses and counts
//   - no allocation, no calls, no writable data except the feature word
//   - constants stand in the text section next to the code and are reached with
//     adr, so the code can be copied to another address as it is
//   - x18 is never touched
//   - a streaming section saves d8..d15 itself: smstart and smstop clear them

.arch armv8.6-a+crypto+sha3+sha2+aes+fp16+fp16fml+dotprod+bf16+i8mm+sme2+sme-f64f64

// Bits of the feature word, see kernels_features.S
.set FEATURE_SME, 0                     // SME2, vectors of 64 bytes, f64 outer products
.set FEATURE_BF16, 1
.set FEATURE_I8MM, 2
.set FEATURE_SHA512, 3                  // instructions for SHA-512; every Apple processor has them
.set FEATURE_KNOWN, 63

#include "os.inc"

// Processors with Linux may know nothing but ARMv8.2 with dot products and encryption. Built with this for macOS, the kernels
// can be tested there as they are on Linux
#ifdef __ELF__
#define PLAIN_CPU
#endif

// Exclusive or of three, and \d = \n ^ (\m & ~\a). One instruction where every processor knows it; otherwise \m is changed by the second one, and \d may be \n or none of the others in the first one
.macro XOR3 d, n, m, a
#ifdef PLAIN_CPU
    eor \d, \n, \m
    eor \d, \d, \a
#else
    eor3 \d, \n, \m, \a
#endif
.endm
.macro XOR_WITHOUT d, n, m, a
#ifdef PLAIN_CPU
    bic \m, \m, \a
    eor \d, \n, \m
#else
    bcax \d, \n, \m, \a
#endif
.endm

.macro FUNC name
.text
.p2align 5
PUBLIC \name
.endm

// A routine for other files of the kernels, not for anybody else
.macro SHARED name
.text
.p2align 4
PRIVATE \name
.endm

.macro LOCAL name
.p2align 4
\name:
.endm

// Goes on at \target unless the machine has the feature (or nobody asked rk_features yet)
.macro UNLESS_FEATURE bit, target, tmp=x16
    FETCH \tmp, \tmp, _rk_feature_word
    tbz \tmp, #\bit, \target
.endm

.macro IF_FEATURE bit, target, tmp=x16
    FETCH \tmp, \tmp, _rk_feature_word
    tbnz \tmp, #\bit, \target
.endm

.macro SAVE_D8_D15
    stp d8, d9, [sp, #-64]!
    stp d10, d11, [sp, #16]
    stp d12, d13, [sp, #32]
    stp d14, d15, [sp, #48]
.endm

.macro RESTORE_D8_D15
    ldp d10, d11, [sp, #16]
    ldp d12, d13, [sp, #32]
    ldp d14, d15, [sp, #48]
    ldp d8, d9, [sp], #64
.endm

// Every register the caller owns, and a frame record; x29 = sp afterwards
.macro SAVE_ALL
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
.endm

.macro RESTORE_ALL
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp d8, d9, [sp, #96]
    ldp d10, d11, [sp, #112]
    ldp d12, d13, [sp, #128]
    ldp d14, d15, [sp, #144]
    ldp x29, x30, [sp], #160
.endm
