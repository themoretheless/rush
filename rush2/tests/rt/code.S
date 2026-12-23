// Compiled code as the back end makes it, written by hand, with its tables for messages.
.arch armv8.5-a
#include "os.inc"

// ---- code -------------------------------------------------------------------------------------
.text
.p2align 5
Lcode:

// The way to the runtime. Copies of the code at another place get an address instead (trap.c). x16 is not free here
PUBLIC code_stub
#ifdef __ELF__
    adrp x17, :got:rt_trapped
    ldr x17, [x17, :got_lo12:rt_trapped]
#else
    adrp x17, _rt_trapped@GOTPAGE
    ldr x17, [x17, _rt_trapped@GOTPAGEOFF]
#endif
    br x17
    nop

.macro BEGIN name
.p2align 4
PUBLIC \name
Lbegin_\name:
.endm
.macro END name
Lend_\name:
.endm
.macro PROLOGUE bytes
    stp x29, x30, [sp, #-\bytes]!
    mov x29, sp
.endm
.macro EPILOGUE bytes
    ldp x29, x30, [sp], #\bytes
    ret
.endm
// A check that failed, in a function with a frame record and without one
.macro TRAPPED name
    bl _code_stub
Ltrap_\name:
.endm
.macro TRAPPED_LEAF name
    mov x16, x30
    bl _code_stub
Ltrap_\name:
.endm
.macro CALL to, name
    bl \to
Lcall_\name:
.endm

// at(i, n): a check in a leaf
BEGIN code_at
    cmp x0, x1
    b.hs 1f
    ret
1:  TRAPPED_LEAF at
END code_at

// report(i, n) calls at
BEGIN code_report
    PROLOGUE 32
    str x0, [sp, #16]
    CALL _code_at, report_at
    ldr x0, [sp, #16]
    EPILOGUE 32
END code_report

// main(&{ i, n }): what rt_run gets
BEGIN code_main
    PROLOGUE 16
    ldp x0, x1, [x0]
    CALL _code_report, main_report
    EPILOGUE 16
END code_main

// add(&{ a, b }): operands in callee saved registers, in a function with a frame
BEGIN code_add
    PROLOGUE 32
    stp x19, x20, [sp, #16]
    ldp x19, x20, [x0]
    adds x9, x19, x20
    b.vs 1f
    ldp x19, x20, [sp, #16]
    EPILOGUE 32
1:  TRAPPED add
END code_add

// places(k): one check for each place an operand can have
BEGIN code_places
    PROLOGUE 64
    mov w9, #-7
    mov x10, #1
    movk x10, #0x8000, lsl #48
    str x10, [sp, #16]                  // L_STACK
    mov w10, #-9
    mov w11, #0x7FFFFFFF
    stp w10, w11, [sp, #24]             // L_STACKW, and something else above
    fmov d8, #2.5
    fmov s9, #-0.125
    fmov d10, #1.0
    str d10, [sp, #32]                  // L_STACKD
    str s9, [sp, #40]                   // L_STACKS
    mov x28, #42
    adr x11, 1f
    add x11, x11, x0, lsl #2
    br x11
1:  b 2f
    b 3f
    b 4f
    b 5f
    b 6f
    b 7f
2:  TRAPPED place_w
3:  TRAPPED place_const
4:  TRAPPED place_stack
5:  TRAPPED place_d
6:  TRAPPED place_stackd
7:  TRAPPED place_zero
END code_places

// kinds(k, left, right): the check with kind k + 1, operands in x1 and x2
BEGIN code_kinds
    PROLOGUE 16
    adr x9, 1f
    add x9, x9, x0, lsl #2
    br x9
1:  bl _code_stub
Lkinds:
.rept 15
    bl _code_stub
.endr
END code_kinds

// down(n): recursion without end
BEGIN code_down
    PROLOGUE 48
    str x0, [sp, #16]
    add x0, x0, #1
    CALL _code_down, down
    ldr x0, [sp, #16]
    EPILOGUE 48
END code_down

// start_down(): its caller
BEGIN code_start_down
    PROLOGUE 16
    CALL _code_down, start_down
    EPILOGUE 16
END code_start_down

// load(address): a leaf that reads
BEGIN code_load
    ldr x0, [x0]
    ret
END code_load

// call(&{ fn, a, b, c }): calls a C function, or another compiled one
BEGIN code_call
    PROLOGUE 16
    mov x9, x0
    ldp x0, x1, [x9, #8]
    ldr x2, [x9, #24]
    ldr x9, [x9]
    blr x9
Lcall_call:
    EPILOGUE 16
END code_call

// more(&{ region, size }): asks for memory
BEGIN code_more
    PROLOGUE 16
    ldp x0, x1, [x0]
    mov x2, #16
    CALL _rt_region_more, more
    EPILOGUE 16
END code_more

// piece(env = &limit, from, to): fails for each round that is not below the limit
BEGIN code_piece
    ldr x3, [x0]
1:  cmp x1, x3
    b.hs 2f
    add x1, x1, #1
    cmp x1, x2
    b.lo 1b
    ret
2:  TRAPPED_LEAF piece
END code_piece

// loop(&{ limit, n, grain }): runs piece in parallel
BEGIN code_loop
    PROLOGUE 16
    mov x1, x0
    ldp x2, x3, [x0, #8]
    adr x0, _code_piece
    CALL _rt_par, loop
    EPILOGUE 16
END code_loop

// illegal(): an instruction that does not exist
BEGIN code_illegal
    udf #0
END code_illegal

// probe(frame): a leaf with a large frame that touches its far end first
BEGIN code_probe
    sub x9, sp, x0
    ldr x9, [x9]
    ret
END code_probe
Lcode_end:

// ---- tables ---------------------------------------------------------------------------------------
CONSTANTS
.p2align 3
PUBLIC code_info
Linfo:
    .ascii "RUSHINF1"
    .quad Lcode - Linfo
    .quad Lcode_end - Lcode
    .long (Ltraps_end - Ltraps) / 16, Ltraps - Linfo
    .long (Llines_end - Llines) / 16, Llines - Linfo
    .long (Lfunctions_end - Lfunctions) / 12, Lfunctions - Linfo
    .long (Lsites_end - Lsites) / 32, Lsites - Linfo
    .long 2, Lfiles - Linfo
    .long Lstrings - Linfo, Lstrings_end - Lstrings
    .long (Lcontexts_end - Lcontexts) / 16, Lcontexts - Linfo

#define X(n) (1 + ((n) << 8))
#define W(n) (2 + ((n) << 8))
#define CONST(n) (3 + ((n) << 8))
#define STACK(n) (4 + ((n) << 8))
#define D(n) (5 + ((n) << 8))
#define S(n) (6 + ((n) << 8))
#define STACKW(n) (7 + ((n) << 8))
#define STACKD(n) (8 + ((n) << 8))
#define STACKS(n) (9 + ((n) << 8))

.macro TRAP name, site, left, right, leaf=0
    .long Ltrap_\name - Lcode, \site + (\leaf << 31), \left, \right
.endm
Ltraps:
    TRAP at, 0, X(0), X(1), 1
    TRAP add, 1, X(19), X(20)
    TRAP place_w, 2, W(9), S(9)
    TRAP place_const, 2, CONST(-5), STACKW(24)
    TRAP place_stack, 2, STACK(16), X(28)
    TRAP place_d, 2, D(8), 0
    TRAP place_stackd, 2, STACKD(32), STACKS(40)
    TRAP place_zero, 2, X(31), W(31)
.set k, 0
.rept 16
    .long Lkinds - Lcode + 4 * k, 3 + k, X(1), X(2)
    .set k, k + 1
.endr
    TRAP piece, 19, X(1), X(3), 1
Ltraps_end:

.macro LINE name, line, column, file=0, context=0
    .long Lcall_\name - Lcode, \line
    .short \column, \file
    .long \context
.endm
Llines:
    LINE report_at, 30, 5
    LINE main_report, 41, 3
    LINE down, 7, 12, 1
    LINE start_down, 3, 1, 1
    LINE call, 50, 9
    LINE more, 60, 13, 0, 1
    LINE loop, 70, 5
Llines_end:

// Code of take, expanded into grow, which was expanded into the function itself
.macro CONTEXT up, line, column, file, text
    .long \up, \line
    .short \column, \file
    .long \text - Lstrings
.endm
Lcontexts:
    CONTEXT 2, 61, 5, 0, Ls_take
    CONTEXT 0, 62, 7, 1, Ls_grow
Lcontexts_end:

.macro FUNCTION name, text
    .long Lbegin_\name - Lcode, Lend_\name - Lbegin_\name, \text - Lstrings
.endm
Lfunctions:
    FUNCTION code_at, Ls_at
    FUNCTION code_report, Ls_report
    FUNCTION code_main, Ls_main
    FUNCTION code_add, Ls_add
    FUNCTION code_places, Ls_places
    FUNCTION code_kinds, Ls_kinds
    FUNCTION code_down, Ls_down
    FUNCTION code_start_down, Ls_start
    FUNCTION code_load, Ls_load
    FUNCTION code_call, Ls_call
    FUNCTION code_more, Ls_more
    FUNCTION code_piece, Ls_piece
    FUNCTION code_loop, Ls_loop
    FUNCTION code_illegal, Ls_illegal
    FUNCTION code_probe, Ls_probe
Lfunctions_end:

.macro SITE kind, line, column, text, left, right, file=0
    .long \kind, \file, \line, \column, \text - Lstrings, \left - Lstrings, \right - Lstrings, 0
.endm
PUBLIC code_sites
Lsites:
    SITE 1, 14, 9, Ls_text_at, Ls_i, Ls_len
    SITE 2, 15, 11, Ls_text_add, Ls_a, Ls_b
    SITE 6, 16, 1, Ls_text_place, Ls_a, Ls_b, 1
.set k, 1
.rept 16
    SITE k, 100 + k, 2, Lstrings, Lstrings, Lstrings
    .set k, k + 1
.endr
    SITE 1, 71, 17, Ls_text_at, Ls_i, Ls_len
Lsites_end:
Lfiles:
    .long Ls_file - Lstrings, Ls_file_2 - Lstrings

.macro STRING label, text
\label:
    .long 7771f - 7770f
7770:
    .ascii "\text"
7771:
.endm
Lstrings:
    .long 0
    STRING Ls_file, "prices.rush"
    STRING Ls_file_2, "lib/deep.rush"
    STRING Ls_at, "at"
    STRING Ls_report, "report"
    STRING Ls_main, "main"
    STRING Ls_add, "add"
    STRING Ls_places, "places"
    STRING Ls_kinds, "kinds"
    STRING Ls_down, "down"
    STRING Ls_start, "start"
    STRING Ls_load, "load"
    STRING Ls_call, "call"
    STRING Ls_more, "more"
    STRING Ls_piece, "piece"
    STRING Ls_loop, "loop"
    STRING Ls_illegal, "illegal"
    STRING Ls_probe, "probe"
    STRING Ls_take, "take"
    STRING Ls_grow, "grow"
    STRING Ls_i, "i"
    STRING Ls_len, "prices.len"
    STRING Ls_a, "a"
    STRING Ls_b, "b"
    STRING Ls_text_at, "total += prices[i]"
    STRING Ls_text_add, "a + b"
    STRING Ls_text_place, "x as i32"
Lstrings_end:

// What the image writer puts at the beginning of a program: x4 = information block, x5 = entry
.text
.p2align 2
PUBLIC start_glue
    b _rt_start
