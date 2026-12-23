// The second file of odd.S: definitions that win over those of the first one
.subsections_via_symbols
.data
.globl _elsewhere
.p2align 3
_elsewhere: .quad 1013
.text
.globl _yielding
.p2align 2
_yielding:
    mov x1, #1028
    ret
.comm _shared,800,6
