// Known images: compiled code with its tables for messages. A program has one; the server that
// compiles and runs parts of a program in one process has many at a time.
//
// The table is read by the handler of faults, so readers take no lock: the number of changes is odd
// while a row is written, and a reader starts again when it has changed. A writer cannot fault
// between the two steps, because it touches nothing but the table: the handler never waits for a
// writer on its own thread.
#include "rt.inc"

#define IMAGES_LOCK 0
#define IMAGES_CHANGES 4
#define IMAGES_USED 8                   // rows up to the last one in use
#define IMAGES_ROWS 16
#define IMAGES_MAX 4096
#define ROW_START 0                     // first byte of the code, 0 = free
#define ROW_END 8
#define ROW_BLOCK 16
#define ROW_BYTES 24

// Keep the first row with the lock and count among the small globals.
// A standalone program needs no page from the rest of the table.
SHARED_ZEROS _rt__images, IMAGES_ROWS + ROW_BYTES, 3
ZEROS Lmore_images, ROW_BYTES * (IMAGES_MAX - 1), 3

// Advance the cursor without dereferencing the next row. The caller
// checks the row count before reading from it, including in a handler.
.macro NEXT_IMAGE row, table, tmp
    sub \tmp, \row, \table
    cmp \tmp, #IMAGES_ROWS
    add \row, \row, #ROW_BYTES
    b.ne 88f
    ADDRESS \row, Lmore_images
88:
.endm

// The number of changes becomes odd before the row changes and even after it
.macro ROWS_OPEN
    ldr w9, [x19, #IMAGES_CHANGES]
    add w9, w9, #1
    str w9, [x19, #IMAGES_CHANGES]
    dmb ishst                           // pairs with dmb ishld in rt__image_find
.endm

.macro ROWS_CLOSE
    ldr w9, [x19, #IMAGES_CHANGES]
    add w9, w9, #1
    add x10, x19, #IMAGES_CHANGES
    stlr w9, [x10]                      // pairs with ldar in rt__image_find
.endm

// rt_image_add(block) -> 1 the code behind this information block is known from now on,
// 0 = it is no information block, or the table is full
FUNC rt_image_add
    PROBE
    ENTER_6
    mov x20, x0
    ldp x9, x10, [x20]                  // magic, distance to the code
    movz x11, #0x5552
    movk x11, #0x4853, lsl #16
    movk x11, #0x4E49, lsl #32
    movk x11, #0x3146, lsl #48          // RUSHINF1
    cmp x9, x11
    b.ne 8f
    add x21, x20, x10
    ldr x10, [x20, #INFO_CODE_BYTES]
    cbz x10, 8f
    adds x22, x21, x10
    b.cs 8f
    ADDRESS x19, _rt__images
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w9, [x19, #IMAGES_USED]
    add x23, x19, #IMAGES_ROWS
    mov w10, #0
1:  cmp w10, w9
    b.hs 2f
    ldr x11, [x23, #ROW_START]
    cbz x11, 3f
    NEXT_IMAGE x23, x19, x11
    add w10, w10, #1
    b 1b
2:  cmp w9, #IMAGES_MAX
    b.hs 7f
3:  ROWS_OPEN
    stp x21, x22, [x23, #ROW_START]
    str x20, [x23, #ROW_BLOCK]
    add w9, w10, #1                     // index after the inserted row
    ldr w10, [x19, #IMAGES_USED]
    cmp w9, w10
    csel w9, w9, w10, hi
    str w9, [x19, #IMAGES_USED]
    ROWS_CLOSE
    mov x0, x19
    bl _os_unfair_lock_unlock
    mov x0, #1
    LEAVE_6
    ret
7:  mov x0, x19
    bl _os_unfair_lock_unlock
8:  mov x0, #0
    LEAVE_6
    ret

// rt_image_remove(block): forgets the code. None of it may run, and no record of a failure in it
// may be waiting for its text
FUNC rt_image_remove
    PROBE
    ENTER_6
    mov x20, x0
    ADDRESS x19, _rt__images
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w9, [x19, #IMAGES_USED]
    add x23, x19, #IMAGES_ROWS
1:  cbz w9, 3f
    ldr x10, [x23, #ROW_BLOCK]
    ldr x11, [x23, #ROW_START]
    cmp x10, x20
    ccmp x11, #0, #4, eq
    b.ne 2f
    NEXT_IMAGE x23, x19, x11
    sub w9, w9, #1
    b 1b
2:  ROWS_OPEN
    stp xzr, xzr, [x23, #ROW_START]
    str xzr, [x23, #ROW_BLOCK]
    ROWS_CLOSE
3:  mov x0, x19
    bl _os_unfair_lock_unlock
    LEAVE_6
    ret

// x0 = return address -> x0 = information block, x1, x2 = first byte and end of the code; x0 = 0: in no
// known image. A return address may stand right behind the code, but not on its first byte.
// Safe in signal handlers. Changes x9..x15
INNER rt__image_find
    ADDRESS x9, _rt__images
    add x10, x9, #IMAGES_CHANGES
1:  ldar w11, [x10]
    tbnz w11, #0, 1b
    ldr w12, [x9, #IMAGES_USED]
    add x13, x9, #IMAGES_ROWS
    mov x14, #0
2:  cbz w12, 3f
    ldp x1, x2, [x13]
    sub w12, w12, #1
    cmp x0, x1
    ccmp x0, x2, #2, hi                 // higher than the start: compare with the end, else "higher"
    b.ls 4f
    NEXT_IMAGE x13, x9, x15
    b 2b
4:  ldr x14, [x13, #ROW_BLOCK]
3:  dmb ishld
    ldr w15, [x10]
    cmp w15, w11
    b.ne 1b
    mov x0, x14
    ret

// The tables in a block are sorted by the first 32 bits of a row, an offset in the code.
// x0 = first row, w1 = number of rows, w2 = bytes of a row, w3 = offset
// -> the last row that does not start behind the offset, 0 = none. Changes x9..x12
INNER rt__row_find
    mov x9, #0                          // rows below are not higher
    mov w10, w1                         // rows from here on are higher
1:  cmp w9, w10
    b.hs 2f
    add w11, w9, w10
    lsr w11, w11, #1
    umull x12, w11, w2
    ldr w12, [x0, x12]
    cmp w12, w3
    csinc w9, w9, w11, hi
    csel w10, w11, w10, hi
    b 1b
2:  cbz w9, 3f
    sub w9, w9, #1
    umaddl x0, w9, w2, x0
    ret
3:  mov x0, #0
    ret

// rt_symbol(name, length) -> address of the routine of the runtime with this name, 0 = there is none
FUNC rt_symbol
    SYMBOL_BORDERS x9, x10
1:  cmp x9, x10
    b.hs 4f
    ldp x11, x12, [x9], #16
    mov x13, #0
2:  ldrb w14, [x11, x13]
    cmp x13, x1
    b.hs 3f
    ldrb w15, [x0, x13]
    add x13, x13, #1
    cmp w14, w15
    b.ne 1b
    cbnz w14, 2b
    b 1b                                // a zero byte in the name that is asked for
3:  cbnz w14, 1b
    mov x0, x12
    ret
4:  mov x0, #0
    ret
