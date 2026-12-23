// Numbers shared by the matrix products on SME and on NEON.
//
// Packed forms (both units read the same, so threads on either can share them):
//   panel   16 rows of A, step after step, 64 bytes a step (f64: 128), rounded up to
//           whole chunks: 16 * round_up(bytes of a row of A, 64) bytes
//   strip   256 bytes of a row of C, step after step, 256 bytes a step
// A step is one k for f32 and f64 and four for i8 (missing ones are zero).

.set BLOCK_K, 4096                      // bytes of a row of A in one block of k,
.set BLOCK_K_MAX, 6144                  // the last one may be longer
.set BLOCK_B, 6 << 20                   // bytes of B that stay in the L2 cache
.set STRIP, 256
.set PANEL_ROWS, 16

// Work memory of a product: up to eight panels, then the strips of one block of B, both on
// lines of 128 bytes.
.set PANELS_AT_ONCE, 8

// Products of up to this many vector operations (rows * k * vectors of columns) are done
// straight from the operands by NEON: where the matrix unit begins to win
.set SMALL_f32, 1700
.set SMALL_f64, 1150

// \out = bytes for the panels of a product with \m rows and \kb bytes in a row of A
.macro PANEL_AREA out, m, kb, tmp
    add \out, \m, #(PANEL_ROWS - 1)
    lsr \out, \out, #4
    cmp \out, #PANELS_AT_ONCE
    mov \tmp, #PANELS_AT_ONCE
    csel \out, \out, \tmp, lo
    mov \tmp, #BLOCK_K_MAX
    cmp \kb, \tmp
    csel \tmp, \kb, \tmp, lo
    add \tmp, \tmp, #63
    and \tmp, \tmp, #~63
    mul \out, \out, \tmp
    lsl \out, \out, #4
.endm

// x0 = bytes of work memory for a product with m, n, k > 0 in x0, x1, x2: panels, the strips of
// the longest block, and what it takes to begin on a line.
// \a = log2 of the size of an element of A, \c of C, \step of the bytes of A in one step
.macro WORK_BYTES a, c, step
    lsl x2, x2, #\a
    PANEL_AREA x9, x0, x2, x10
    mov x10, #BLOCK_K_MAX
    cmp x2, x10
    csel x2, x2, x10, lo
    add x2, x2, #(1 << \step) - 1
    lsr x2, x2, #\step                  // steps of the longest block
    lsl x1, x1, #\c
    add x1, x1, #STRIP - 1
    and x1, x1, #~(STRIP - 1)
    mul x1, x1, x2
    mov x10, #BLOCK_B
    cmp x1, x10
    csel x1, x1, x10, lo
    add x0, x9, x1
    add x0, x0, #128
.endm

// \block = bytes of a row of A that belong to the next block when \left are left: no short
// block at the end. Label 77 is used
.macro NEXT_BLOCK_K block, left
    mov \block, #BLOCK_K_MAX
    cmp \left, \block
    csel \block, \left, \block, ls
    b.ls 77f
    lsr \block, \left, #1
    add \block, \block, #63
    and \block, \block, #~63
    cmp \left, #2 * BLOCK_K
    b.lo 77f
    mov \block, #BLOCK_K
77:
.endm
