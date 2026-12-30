// Borrowed views used by std/packed.rush. Headers live only for the call.
// Pointer, element count and stride in bytes (not a Rush List header).
#include "kernels.inc"
#define BUF_DATA_OFF 0
#define BUF_LEN_OFF 8
#define BUF_ES_OFF 16
#define BUF_SIZE 24
#define STR_LEN_OFF 0
#define STR_DATA_OFF 8

// ARM slices and u8_as_i64 views point directly at their first byte.
// Resolve a checked [base,end) pair before dereferencing any payload.
// Protect the descriptor itself and each header in a writable pair.
.macro IO_SPAN bad,desc,base,end,shift,headers:vararg
    cmp \desc, #0
    b.le \bad
    ldr \end, [\desc, #BUF_ES_OFF]
    cmp \end, #(1 << \shift)
    b.ne \bad
    ldp \base, \end, [\desc, #BUF_DATA_OFF]
    cbnz \end, 90f
    // Distinct empty views never overlap, even inside another span.
    mov \base, xzr
    b 91f
90:
    cmp \base, #0
    b.le \bad
    .if \shift
        tst \end, #0xf000000000000000
        b.ne \bad
    .else
        tbnz \end, #63, \bad
    .endif
    adds \end, \base, \end, lsl #\shift
    b.vs \bad
    // A header overlaps if base - sizeof(header) < header < end.
    sub \base, \base, #BUF_SIZE
    .irp h,\headers
        cmp \base, \h
        ccmp \h, \end, #0, lt
        b.lt \bad
    .endr
    add \base, \base, #BUF_SIZE
91:
.endm

// Refuse a pair of buffers that share memory, whether they are the same buffer
// or two slices or views of one: a kernel reads ahead of what it writes. The
// native x86-64 kernels refuse the same pairs, see DISJOINT in io_spans.inc.
// \sa and \sb are the log2 sizes of the elements. x13-x16 are scratch.
.macro RUSH_DISJOINT a, sa, b, sb, fail
    cmp \a, \b
    b.eq \fail
    ldp x13, x14, [\a, #BUF_DATA_OFF]
    cbz x14, 9f                 // an empty view occupies nothing
    add x14, x13, x14, lsl #\sa
    ldp x15, x16, [\b, #BUF_DATA_OFF]
    cbz x16, 9f
    add x16, x15, x16, lsl #\sb
    cmp x13, x16
    ccmp x15, x14, #2, lo
    b.lo \fail
9:
.endm
