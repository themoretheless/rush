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
