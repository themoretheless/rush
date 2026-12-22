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
