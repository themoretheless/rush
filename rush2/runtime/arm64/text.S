// The message of a failure:
//
//   error: index 12 is outside 0..10
//     --> prices.rush:14:9
//      |  total += prices[i]
//      = i = 12, prices.len = 10
//     called from report at prices.rush:30:5
//     called from main at prices.rush:41:3
//
// A check inside of the library shows the innermost line of the program behind the arrow and its own place below it (`in std/..`).
//
// All local routines write through Lput: x19 = where the next byte goes, x20 = end of the buffer.
// What does not fit is left out. They share x21 = record of the failure, x22 = information block,
// x23 = offset in its code; x24..x28 belong to the part that is being written.
#include "rt.inc"

TEXTS
Lt_error:       .asciz "error: "
Lt_place:       .asciz "\n  --> "
Lt_source:      .asciz "\n   |  "
Lt_values:      .asciz "\n   = "
Lt_equal:       .asciz " = "
Lt_comma:       .asciz ", "
Lt_in:          .asciz "\n  in "
Lt_inside:      .asciz " in "
Lt_caller:      .asciz "\n  called from "
Lt_at:          .asciz " at "
Lt_times_open:  .asciz " ("
Lt_times:       .asciz " times)"
Lt_and:         .asciz "\n  and "
Lt_more:        .asciz " more callers"
Lt_one_more:    .asciz " more caller"
Lt_address:     .asciz "0x"
Lt_freed:       .asciz " (read from freed memory)"
Lt_limit:       .asciz ", the limit is "

// The first lines by kind, three for each: both values are known, only the left one, none. The byte 1
// stands for the left value, 2 for the right one. All stand in one row of texts
.macro PATTERNS both, left, none
    .asciz "\both"
    .asciz "\left"
    .asciz "\none"
.endm

CONSTANTS
Lpatterns:
    PATTERNS "index \1 is outside 0..\2", "index \1 is out of range", "index out of range"
    PATTERNS "addition overflows: \1 + \2", "addition overflows", "addition overflows"
    PATTERNS "subtraction overflows: \1 - \2", "subtraction overflows", "subtraction overflows"
    PATTERNS "multiplication overflows: \1 * \2", "multiplication overflows", "multiplication overflows"
    PATTERNS "division by zero", "division by zero", "division by zero"
    PATTERNS "\1 does not fit the target type", "\1 does not fit the target type", "a number does not fit the target type"
    PATTERNS "assertion failed", "assertion failed", "assertion failed"
    PATTERNS "contract not met", "contract not met", "contract not met"
    PATTERNS "code marked as unreachable was reached", "code marked as unreachable was reached", "code marked as unreachable was reached"
    PATTERNS "slice bound \1 is outside 0..=\2", "slice bound \1 is out of range", "slice bound out of range"
    PATTERNS "negation overflows: \1 has no positive counterpart", "negation overflows: \1 has no positive counterpart", "negation overflows"
    PATTERNS "shift count \1 is outside 0..\2", "shift count \1 is out of range", "shift count out of range"
    PATTERNS "out of memory: \1 bytes were requested", "out of memory: \1 bytes were requested", "out of memory"
    PATTERNS "stack overflow", "stack overflow", "stack overflow"
    PATTERNS "there is no value", "there is no value", "there is no value"
    PATTERNS "check failed", "check failed", "check failed"
    PATTERNS "memory fault at address \1", "memory fault at address \1", "illegal instruction"
    PATTERNS "tensor dimensions differ (\1 and \2)", "tensor dimensions differ", "tensor dimensions differ"

// ---- writing ------------------------------------------------------------------------------------

// x0 = address, x1 = bytes
LOCAL Lput
    sub x9, x20, x19
    cmp x1, x9
    csel x9, x1, x9, lo
1:  cbz x9, 2f
    ldrb w10, [x0], #1
    strb w10, [x19], #1
    sub x9, x9, #1
    b 1b
2:  ret

// x0 = C string
LOCAL Lputz
1:  ldrb w9, [x0], #1
    cbz w9, 2f
    cmp x19, x20
    b.hs 2f
    strb w9, [x19], #1
    b 1b
2:  ret

.macro PUTZ label
    ADDRESS x0, \label
    bl Lputz
.endm

// x0 = signed number
LOCAL Lput_number
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    add x1, sp, #16
    bl _rt__digits
    bl Lput
    ldp x29, x30, [sp], #48
    ret

// x0 = signed number, x1 = room for 20 bytes -> x0 = address of its text, x1 = bytes. The lowest number
// has no positive counterpart, so the digits are made from the unsigned size of the number
INNER rt__digits
    add x9, x1, #20
    cmp x0, #0
    cneg x10, x0, lt
    mov x11, #10
1:  udiv x12, x10, x11
    msub x13, x12, x11, x10
    add w13, w13, #'0'
    strb w13, [x9, #-1]!
    mov x10, x12
    cbnz x10, 1b
    tbz x0, #63, 2f
    mov w13, #'-'
    strb w13, [x9, #-1]!
2:  add x1, x1, #20
    sub x1, x1, x9
    mov x0, x9
    ret

// x0 = number: 0x and its hexadecimal digits without leading zeros
LOCAL Lput_address
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    PUTZ Lt_address
    ldr x0, [sp, #16]
    add x1, sp, #16
    bl _rt__hex
1:  ldrb w9, [x0]
    cmp w9, #'0'
    b.ne 2f
    cmp x1, #1
    b.eq 2f
    add x0, x0, #1
    sub x1, x1, #1
    b 1b
2:  bl Lput
    ldp x29, x30, [sp], #32
    ret

// x0 = number, x1 = room for 16 bytes -> x0 = that address, x1 = 16: sixteen hexadecimal digits
INNER rt__hex
    mov x9, #0
1:  ror x0, x0, #60
    and w10, w0, #15
    cmp w10, #10
    add w11, w10, #'0'
    add w12, w10, #'a' - 10
    csel w10, w11, w12, lo
    strb w10, [x1, x9]
    add x9, x9, #1
    cmp x9, #16
    b.lo 1b
    mov x0, x1
    mov x1, #16
    ret

// x0 = bits of a float: the shortest text that gives the same number again
LOCAL Lput_float
    sub sp, sp, #112
    stp x29, x30, [sp, #96]
    add x29, sp, #96
    stp x21, x22, [sp, #80]
    mov x21, x0
    mov w22, #15
1:  add x0, sp, #24
    mov x1, #48
    mov w2, w22
    mov x3, x21
    bl _rt__float_text
    cmp w22, #17
    b.eq 2f
    add x0, sp, #24
    bl _rt__float_read
    fmov x9, d0
    add w22, w22, #1
    cmp x9, x21
    b.ne 1b
2:  add x9, sp, #24
3:  ldrb w10, [x9], #1                  // only digits: the point tells that it is a float
    cbz w10, 4f
    cmp w10, #'-'
    b.eq 3b
    sub w10, w10, #'0'
    cmp w10, #9
    b.ls 3b
    b 5f
4:  mov w10, #'.' + ('0' << 8)
    strh w10, [x9, #-1]
    strb wzr, [x9, #1]
5:  add x0, sp, #24
    bl Lputz
    ldp x21, x22, [sp, #80]
    ldp x29, x30, [sp, #96]
    add sp, sp, #112
    ret

// x0 = value, w1 = its form
LOCAL Lput_value
    cmp w1, #FORM_FLOAT
    b.eq Lput_float
    cmp w1, #FORM_ADDRESS
    b.eq 1f
    b Lput_number
1:  b Lput_address

// ---- what the tables say --------------------------------------------------------------------------------

// x22 = information block, 0 = none; w0 = number of a string -> x0 = address, x1 = bytes. A number
// the table does not have is the empty string
LOCAL Lstring
    ldp w9, w10, [x22, #INFO_STRINGS]
    add x9, x22, x9
    mov w11, w0
    add x12, x11, #4
    cmp x12, x10
    b.hi 1f
    ldr w1, [x9, x11]
    add x12, x12, x1
    cmp x12, x10
    b.hi 1f
    add x0, x9, x11
    add x0, x0, #4
    ret
1:  mov x1, #0
    ret

LOCAL Lput_string
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lstring
    bl Lput
    ldp x29, x30, [sp], #16
    ret

// w0 = file, w1 = line, w2 = column: name:line:column
LOCAL Lput_place
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str w2, [sp, #16]
    bl Lput_line
    mov w0, #':'
    bl Lput_byte
    ldr w0, [sp, #16]
    bl Lput_number
    ldp x29, x30, [sp], #32
    ret

// w0 = file, w1 = line: name:line
LOCAL Lput_line
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str w1, [sp, #16]
    ldp w9, w10, [x22, #INFO_FILES]
    cmp w0, w9
    b.hs 1f
    add x10, x22, x10
    ldr w0, [x10, w0, uxtw #2]
    bl Lput_string
1:  mov w0, #':'
    bl Lput_byte
    ldr w0, [sp, #16]
    bl Lput_number
    ldp x29, x30, [sp], #32
    ret

LOCAL Lput_byte
    cmp x19, x20
    b.hs 1f
    strb w0, [x19], #1
1:  ret

// x23 = offset in the code of x22 -> x0 = row of the line table for exactly this return address, 0 = none
LOCAL Lline_row
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldp w1, w9, [x22, #INFO_LINES]
    add x0, x22, x9
    mov w2, #LINE_ROW_BYTES
    mov w3, w23
    bl _rt__row_find
    cbz x0, 1f
    ldr w9, [x0]
    cmp w9, w23
    csel x0, x0, xzr, eq
1:  ldp x29, x30, [sp], #16
    ret

// x23 = return address offset in x22 -> x0 = row of the function before it or 0
LOCAL Lfunction_row
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldp w1, w9, [x22, #INFO_FUNCTIONS]
    add x0, x22, x9
    mov w2, #FUNCTION_ROW_BYTES
    sub w3, w23, #1
    bl _rt__row_find
    cbz x0, 1f
    ldp w9, w10, [x0]                   // start, size
    add w9, w9, w10
    cmp w23, w9
    csel x0, x0, xzr, ls
1:  ldp x29, x30, [sp], #16
    ret

LOCAL Lput_function
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lfunction_row
    cbz x0, 1f
    ldr w0, [x0, #8]
    bl Lput_string
    mov x0, #1
1:  ldp x29, x30, [sp], #16
    ret

// x0 = return address -> x22 = information block, x23 = offset in the code; x22 = 0: not known
LOCAL Lfind
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x23, x0
    bl _rt__image_find
    mov x22, x0
    sub x23, x23, x1
    ldp x29, x30, [sp], #16
    ret

// ---- the parts of the message ------------------------------------------------------------------------------

// x21 = record: the first line
LOCAL Lput_head
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldp w24, w23, [x21, #TRAP_KIND]
    ldr w1, [x21, #TRAP_TEXT_BYTES]
    cbnz w1, 7f
    sub w9, w24, #1
    // The trap kind remains KIND_SLICE. Select the extra row of texts
    // only for a named dimension. Bit zero tags a detached site.
    cmp w24, #KIND_SLICE
    b.ne 11f
    ldr x10, [x21, #TRAP_SITE]
    cbz x10, 1f
    and x10, x10, #-2
    ldrh w10, [x10, #SITE_SHAPE]
    cbz w10, 1f
    mov w9, #KIND_FAULT
    b 1f
11:
    cmp w9, #KIND_FAULT
    b.lo 1f
    mov w9, #KIND_OTHER - 1
1:  add w9, w9, w9, lsl #1
    tst w23, #0xF
    b.eq 2f
    tst w23, #0xF0
    cset w10, eq
    b 3f
2:  mov w10, #2
3:  add w9, w9, w10                     // so many texts stand in front of the one we want
    ADDRESS x22, Lpatterns
4:  cbz w9, 5f
    ldrb w10, [x22], #1
    cbnz w10, 4b
    sub w9, w9, #1
    b 4b
5:  ldrb w0, [x22], #1
    cbz w0, 8f
    cmp w0, #2
    b.hi 6f
    sub w9, w0, #1
    add x10, x21, #TRAP_LEFT
    ldr x0, [x10, x9, lsl #3]
    lsl w9, w9, #2
    lsr w1, w23, w9
    and w1, w1, #0xF
    bl Lput_value
    b 5b
6:  bl Lput_byte
    b 5b
7:  mov w9, #TRAP_TEXT_MAX
    cmp w1, w9
    csel w1, w1, w9, ls
    add x0, x21, #TRAP_TEXT
    bl Lput
8:  cmp w24, #KIND_MEMORY
    b.ne 9f
    ldr x9, [x21, #TRAP_RIGHT]
    cbz x9, 10f
    PUTZ Lt_limit
    ldr x0, [x21, #TRAP_RIGHT]
    bl Lput_number
    b 10f
9:  cmp w24, #KIND_FAULT
    b.ne 10f
    // The system may drop the highest byte of an address that cannot exist
    ldr x9, [x21, #TRAP_LEFT]
    ubfx x9, x9, #20, #28
    movz x10, #0x5A5A
    movk x10, #0xA5A, lsl #16
    cmp x9, x10
    b.ne 10f
    PUTZ Lt_freed
10: ldp x29, x30, [sp], #16
    ret

// x21 = record -> x22 = information block, 0 = none knows the place; x24 = row of the check, 0 = none
LOCAL Lfind_site
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x0, [x21, #TRAP_PC]
    bl Lfind
    ldr x24, [x21, #TRAP_SITE]
    tbz x24, #0, 1f                     // when its image is gone, nobody may look at the row
    sub x24, x24, #1
    ldr w9, [x24, #SITE_BLOCK]
    sub x22, x24, x9
1:  ldp x29, x30, [sp], #16
    ret

// After Lfind_site: the place of the failure -> x0 = 0 or 1, w1, w2 = file, line, column for Lput_place; x0 = -1: no table knows it
LOCAL Lown_place
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cbz x24, 1f
    ldp w0, w1, [x24, #SITE_FILE]
    ldr w2, [x24, #SITE_COLUMN]
    b 2f
1:  bl Lline_row
    mov x9, x0
    mov x0, #-1
    cbz x9, 2f
    ldr w1, [x9, #4]
    ldrh w2, [x9, #8]
    ldrh w0, [x9, #10]
2:  ldp x29, x30, [sp], #16
    ret

// w0 = number of a file of block x22 -> w0 = 1 when it belongs to the library: its name begins with std/
LOCAL Lof_library
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldp w9, w10, [x22, #INFO_FILES]
    cmp w0, w9
    b.hs 1f
    add x10, x22, x10
    ldr w0, [x10, w0, uxtw #2]
    bl Lstring
    cmp x1, #4
    b.lo 1f
    ldr w9, [x0]
    movz w10, #0x7473
    movk w10, #0x2F64, lsl #16
    cmp w9, w10
    cset w0, eq
    b 2f
1:  mov w0, #0
2:  ldp x29, x30, [sp], #16
    ret

// w0 = number of a context of block x22 -> x0 = its row, 0 = there is none
LOCAL Lcontext
    ldp w9, w10, [x22, #INFO_CONTEXTS]
    sub w11, w0, #1
    cmp w11, w9
    b.hs 1f                             // 0 as well
    add x10, x22, x10
    add x0, x10, w11, uxtw #4
    ret
1:  mov x0, #0
    ret

// x0 = row of a line or 0 -> x0 = row of the innermost context around it whose call stands in a file of the program, w1 = context of that
// call; x0 = 0: there is none
LOCAL Lauthor_within
    cbnz x0, 1f
    ret
1:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x26, [sp, #16]
    ldr w0, [x0, #LINE_CONTEXT]
2:  bl Lcontext
    mov x26, x0
    cbz x0, 3f
    ldrh w0, [x26, #10]
    bl Lof_library
    cbz w0, 3f
    ldr w0, [x26, #CONTEXT_UP]
    b 2b
3:  mov x0, x26
    cbz x0, 4f
    ldr w1, [x26, #CONTEXT_UP]
4:  ldr x26, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// w0 = context of a place in the code at x22, x23: writes the name of the function that the place belongs to. x0 = 0: nobody knows it
LOCAL Lput_owner
    cbz w0, 2f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lcontext
    cbz x0, 1f
    ldr w0, [x0, #CONTEXT_NAME]
    bl Lput_string
    mov x0, #1
1:  ldp x29, x30, [sp], #16
    ret
2:  b Lput_function

// w0 = context of a place in the code at x22, x23: a line for each call that was expanded around it
LOCAL Lput_contexts
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x26, [sp, #16]
1:  bl Lcontext
    mov x26, x0
    cbz x0, 2f
    PUTZ Lt_caller
    ldr w0, [x26, #CONTEXT_UP]
    bl Lput_owner
    ldr w1, [x26, #4]
    cbz w1, 3f                          // code that nobody wrote has calls without a place
    PUTZ Lt_at
    ldr w1, [x26, #4]
    ldrh w2, [x26, #8]
    ldrh w0, [x26, #10]
    bl Lput_place
3:  ldr w0, [x26, #CONTEXT_UP]
    b 1b
2:  ldr x26, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// w0 = context of the place that was just written: " in " and the function it stands in, nothing when nobody knows it
LOCAL Lput_inside
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    str x19, [sp, #24]
    PUTZ Lt_inside
    ldr w0, [sp, #16]
    bl Lput_owner
    cbnz x0, 1f
    ldr x19, [sp, #24]
1:  ldp x29, x30, [sp], #32
    ret

// After Lfind_site, x21 = record: a failure inside of the library is one of the call that led there. x0 = row of the innermost call in a
// file of the program, w1 = its context, x22, x23 = its code; x0 = 0: it did not happen in the library, or nobody of the program called it
LOCAL Lauthor
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    bl Lown_place
    cmp x0, #-1
    b.eq 8f
    bl Lof_library
    cbz w0, 8f
    // Calls that were expanded into this code come before the callers
    bl Lline_row
    bl Lauthor_within
    cbnz x0, 9f
    ldr w24, [x21, #TRAP_DEPTH]
    cmp w24, #TRAP_INNER
    mov w9, #TRAP_INNER
    csel w24, w24, w9, lo
    mov w25, #0
1:  cmp w25, w24
    b.hs 8f
    mov w0, w25
    bl Lcaller
    bl Lfind
    cbz x22, 2f
    bl Lline_row
    cbz x0, 2f
    mov x26, x0
    ldrh w0, [x26, #10]
    bl Lof_library
    cbz w0, 3f
    mov x0, x26
    bl Lauthor_within
    cbz x0, 2f
    b 9f
3:  mov x0, x26
    ldr w1, [x26, #LINE_CONTEXT]
    b 9f
2:  add w25, w25, #1
    b 1b
8:  mov x0, #0
9:  ldp x24, x25, [sp, #16]
    ldp x26, x27, [sp, #32]
    ldp x29, x30, [sp], #48
    ret

// x21 = record: where it happened, the source text, names and values
LOCAL Lput_where
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lfind_site
    cbz x22, 9f
    bl Lauthor
    cbz x0, 5f
    // The line of the program first, then the one of the library
    mov x24, x0
    mov w25, w1
    PUTZ Lt_place
    ldr w1, [x24, #4]
    ldrh w2, [x24, #8]
    ldrh w0, [x24, #10]
    bl Lput_place
    mov w0, w25
    bl Lput_inside
    PUTZ Lt_in
    bl Lfind_site
    bl Lown_place
    bl Lput_place
    b 9f
5:  bl Lfind_site
    cbz x24, 6f
    PUTZ Lt_place
    ldp w0, w1, [x24, #SITE_FILE]
    ldr w2, [x24, #SITE_COLUMN]
    bl Lput_place
    // rt_fail gives the row of a check that ran somewhere else: then the code that called it is not where the check stands
    ldp w1, w9, [x22, #INFO_TRAPS]
    add x0, x22, x9
    mov w2, #TRAP_ROW_BYTES
    mov w3, w23
    bl _rt__row_find
    cbz x0, 3f
    ldr w9, [x0]
    cmp w9, w23
    b.ne 3f
    bl Lline_row
    cbz x0, 4f
    ldr w0, [x0, #LINE_CONTEXT]
4:  bl Lput_inside
3:  ldr w0, [x24, #SITE_TEXT]
    bl Lstring
    cbz x1, 1f
    PUTZ Lt_source
    ldr w0, [x24, #SITE_TEXT]
    bl Lput_string
1:  mov x25, #0                         // operands written so far
    ldr w0, [x24, #SITE_LEFT]
    ldr x1, [x21, #TRAP_LEFT]
    ldr w2, [x21, #TRAP_FORMS]
    and w2, w2, #0xF
    bl Lput_operand
    ldr w0, [x24, #SITE_RIGHT]
    ldr x1, [x21, #TRAP_RIGHT]
    ldr w2, [x21, #TRAP_FORMS]
    ubfx w2, w2, #4, #4
    bl Lput_operand
    b 9f
    // Not a check: a call that failed, or an instruction no table knows
6:  bl Lline_row
    cbz x0, 7f
    mov x24, x0
    PUTZ Lt_place
    ldr w1, [x24, #4]
    ldrh w2, [x24, #8]
    ldrh w0, [x24, #10]
    bl Lput_place
    ldr w0, [x24, #LINE_CONTEXT]
    bl Lput_inside
    b 9f
7:  mov x24, x19
    PUTZ Lt_in
    bl Lput_function
    cbnz x0, 9f
    mov x19, x24
9:  ldp x29, x30, [sp], #16
    ret

// w0 = name, x1 = value, w2 = form, x25 = operands so far. Without name or value there is nothing to say
LOCAL Lput_operand
    cbz w0, 1f
    cbnz w2, 2f
1:  ret
2:  stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    str x2, [sp, #32]
    ADDRESS x9, Lt_values
    ADDRESS x10, Lt_comma
    cmp x25, #0
    csel x0, x9, x10, eq
    bl Lputz
    add x25, x25, #1
    ldr w0, [sp, #16]
    bl Lput_string
    PUTZ Lt_equal
    ldr x0, [sp, #24]
    ldr x1, [sp, #32]
    bl Lput_value
    ldp x29, x30, [sp], #48
    ret

// The outermost call in a run of recursive calls can be an inline
// expansion: a different PC, but the same owner in the same image and
// the same file, line and column. Keep that PC for its enclosing context.
// x26 = inner PC, x0 = outer PC -> outer PC if they match, 0 otherwise.
LOCAL Linline_repeat
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str x0, [sp, #16]
    bl Lfind
    cbz x22, 1f
    bl Lline_row
    cbz x0, 1f
    ldur x9, [x0, #4]
    cbz w9, 1f
    stp x22, x9, [sp, #24]
    ldr w0, [x0, #LINE_CONTEXT]
    bl Lcontext
    cbz x0, 1f
    ldr w9, [x0, #CONTEXT_NAME]
    str w9, [sp, #40]
    mov x0, x26
    bl Lfind
    ldr x9, [sp, #24]
    cmp x22, x9
    b.ne 1f
    bl Lline_row
    cbz x0, 1f
    ldr w9, [x0, #LINE_CONTEXT]
    cbnz w9, 1f                         // never skip an intervening inline caller
    ldur x9, [x0, #4]
    ldr x10, [sp, #32]
    cmp x9, x10
    b.ne 1f
    bl Lfunction_row
    cbz x0, 1f
    ldr w9, [x0, #8]
    ldr w10, [sp, #40]
    cmp w9, w10
    b.ne 1f
    ldr x0, [sp, #16]
    b 2f
1:  mov x0, #0
2:  ldp x29, x30, [sp], #48
    ret

// x21 = record: the callers. Equal ones that follow each other are one line with their number
LOCAL Lput_callers
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    // Calls that were expanded around the place of the failure
    bl Lfind_site
    cbz x22, 8f
    bl Lline_row
    cbz x0, 8f
    ldr w0, [x0, #LINE_CONTEXT]
    bl Lput_contexts
8:  ldr w24, [x21, #TRAP_DEPTH]
    mov w25, #0                         // number of the caller
1:  cmp w25, w24
    b.hs 9f
    // Between the inner and the outer ones there is a gap
    cmp w25, #TRAP_INNER
    b.ne 2f
    sub w26, w24, #TRAP_INNER + TRAP_OUTER
    cmp w26, #0
    b.le 2f
    PUTZ Lt_and
    mov w0, w26
    bl Lput_number
    ADDRESS x9, Lt_more
    ADDRESS x10, Lt_one_more
    cmp w26, #1
    csel x0, x10, x9, eq
    bl Lputz
    add w25, w25, w26
2:  mov w0, w25
    bl Lcaller
    mov x26, x0
    mov w27, #1
3:  add w0, w25, w27
    cmp w0, w24
    b.hs 4f
    cmp w0, #TRAP_INNER
    b.ne 5f
    cmp w24, #TRAP_INNER + TRAP_OUTER
    b.hi 4f                             // the gap begins here
5:  bl Lcaller
    cmp x0, x26
    b.eq 12f
    bl Linline_repeat
    cbz x0, 4f
    mov x26, x0
    add w27, w27, #1
    b 4f
12: add w27, w27, #1
    b 3b
4:  add w25, w25, w27
    PUTZ Lt_caller
    mov x0, x26
    bl Lfind
    mov x28, #0
    cbz x22, 6f
    bl Lline_row
    mov x28, x0
    cbz x0, 10f
    ldr w0, [x0, #LINE_CONTEXT]
10: bl Lput_owner
    cbz x0, 6f
    cbz x28, 7f
    ldr w1, [x28, #4]
    cbz w1, 7f
    PUTZ Lt_at
    ldr w1, [x28, #4]
    ldrh w2, [x28, #8]
    ldrh w0, [x28, #10]
    bl Lput_place
    b 7f
6:  mov x0, x26
    bl Lput_address
7:  cmp w27, #1
    b.eq 11f
    PUTZ Lt_times_open
    mov w0, w27
    bl Lput_number
    PUTZ Lt_times
11: cbz x28, 1b
    ldr w0, [x28, #LINE_CONTEXT]
    bl Lput_contexts
    b 1b
9:  ldp x29, x30, [sp], #16
    ret

// w0 = number of a caller, x21 = record -> x0 = its return address
LOCAL Lcaller
    sub w9, w0, #TRAP_INNER
    and w9, w9, #TRAP_OUTER - 1
    add w9, w9, #TRAP_INNER
    cmp w0, #TRAP_INNER
    csel w9, w0, w9, lo
    add x10, x21, #TRAP_CALLERS
    ldr x0, [x10, x9, lsl #3]
    ret

// ---- the routines -------------------------------------------------------------------------------------------------

// rt_trap_text(trap, buffer, capacity) -> bytes written, at most the capacity. The text ends with a
// line end, not with a zero byte; cut only where the buffer ends
FUNC rt_trap_text
    ADDRESS x3, Lput_all
    b Lwrite

// The two parts an Error is made of. rt_trap_message(trap, buffer, capacity) -> bytes written: what happened, without
// "error: " in front
FUNC rt_trap_message
    ADDRESS x3, Lput_said
    b Lwrite

// rt_trap_place(trap, buffer, capacity) -> bytes written: file:line, nothing when no table knows it
FUNC rt_trap_place
    ADDRESS x3, Lput_short
    b Lwrite

// x21 = record: everything there is to say
LOCAL Lput_all
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr w9, [x21, #TRAP_FORMS]
    tst w9, #FORMS_PLAIN
    b.ne 1f
    PUTZ Lt_error
1:  bl Lput_head
    bl Lput_where
    bl Lput_callers
    mov w0, #'\n'
    bl Lput_byte
    ldp x29, x30, [sp], #16
    ret

// x21 = record: what happened. The text of a panic stands for the sentence of its kind, that of an assertion or a contract behind it
LOCAL Lput_said
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr w9, [x21, #TRAP_TEXT_BYTES]
    cbnz w9, 1f
    ldr w9, [x21, #TRAP_KIND]
    cmp w9, #KIND_OTHER
    b.ne 1f
    bl Lfind_site
    cbz x24, 1f
    ldr w0, [x24, #SITE_TEXT]
    bl Lstring
    cbz x1, 1f
    ldr w0, [x24, #SITE_TEXT]
    bl Lput_string
    b 9f
1:  bl Lput_head
    ldr w9, [x21, #TRAP_TEXT_BYTES]
    cbnz w9, 9f
    ldr w9, [x21, #TRAP_KIND]
    sub w9, w9, #KIND_ASSERT
    cmp w9, #1                          // the next one is that of contracts
    b.hi 9f
    bl Lfind_site
    cbz x24, 9f
    ldr w0, [x24, #SITE_TEXT]
    bl Lstring
    cbz x1, 9f
    mov w0, #':'
    bl Lput_byte
    mov w0, #' '
    bl Lput_byte
    ldr w0, [x24, #SITE_TEXT]
    bl Lput_string
9:  ldp x29, x30, [sp], #16
    ret

// x21 = record: file and line of the check or of the call that failed
LOCAL Lput_short
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lfind_site
    cbz x22, 3f
    bl Lauthor
    cbz x0, 4f
    ldr w1, [x0, #4]
    ldrh w0, [x0, #10]
    b 2f
4:  bl Lfind_site
    cbz x24, 1f
    ldp w0, w1, [x24, #SITE_FILE]
    b 2f
1:  bl Lline_row
    cbz x0, 3f
    ldr w1, [x0, #4]
    ldrh w0, [x0, #10]
2:  bl Lput_line
3:  ldp x29, x30, [sp], #16
    ret

// x0 = record, x1 = buffer, x2 = its size, x3 = what writes the text -> x0 = bytes, whole characters only
LOCAL Lwrite
    ENTER_10
    mov x21, x0
    mov x19, x1
    cmp x2, #0
    csel x2, x2, xzr, gt
    add x20, x1, x2
    str x1, [sp, #-16]!
    blr x3
    ldr x9, [sp], #16
    sub x1, x19, x9
    sub x2, x20, x9
    mov x0, x9
    cmp x1, x2
    b.lo 1f
    bl _rt__text_whole                  // it is full: a character may have been cut
    mov x1, x0
1:  mov x0, x1
    LEAVE_10
    ret

// x0 = text, x1 = its bytes, x2 = room -> x0 = bytes that fit without a cut character
INNER rt__text_cut
    cmp x1, x2
    b.hi 1f
    mov x0, x1
    ret
1:  mov x1, x2
    ldrb w9, [x0, x2]                   // the first byte that is left out: does a character begin there?
    and w9, w9, #0xC0
    cmp w9, #0x80
    b.eq 2f
    mov x0, x1
    ret
2:  b _rt__text_whole

// x0 = text, x1 = its bytes -> x0 = bytes without the beginning of a character at the end
INNER rt__text_whole
    mov x9, x1
1:  cbz x9, 3f
    sub x9, x9, #1
    ldrb w10, [x0, x9]
    and w11, w10, #0xC0
    cmp w11, #0x80
    b.eq 1b                             // looks for the byte the last character begins with
    mvn w12, w10, lsl #24
    clz w12, w12                        // ones at the top: 0 = one byte, else the bytes it has
    cmp w12, #1
    csinc w12, w12, wzr, hi
    add x12, x9, x12
    cmp x12, x1
    csel x0, x1, x9, ls
    ret
3:  mov x0, x1
    ret
