// Every kind of reference an object file for arm64 can hold, and the odd ways assembly refers to
// things. Each check prints its number and a value that does not depend on where things lie;
// the test compares the text with that of the same files linked by the linker of the system.
.subsections_via_symbols
#ifdef MEMORY                           // there is no header and nobody makes thread variables
#define _main _odd_main
#else
#define THREADS
#endif

.macro SHOW number                      // prints x1
    mov x0, #\number
    bl _show
.endm

.text
.p2align 2
// In front of the first symbol: only a branch the assembler resolved leads here
Lsilent:
    mov x1, #1001
    ret

.globl _show
.p2align 2
_show:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #-16]!
    adrp x0, Lformat@PAGE
    add x0, x0, Lformat@PAGEOFF
    bl _printf
    mov sp, x29
    ldp x29, x30, [sp], #32
    ret

.globl _main
.p2align 2
_main:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    bl Lsilent                          // no reference in the table: the distance is final
    SHOW 1
    bl Linside
    SHOW 2
    adr x2, Lnear
    ldr x1, [x2]
    SHOW 3
    ldr x1, Lnear
    SHOW 4
    // Addresses with something added
    adrp x2, _numbers@PAGE+24
    ldr x1, [x2, _numbers@PAGEOFF+24]
    SHOW 5
    adrp x2, _numbers@PAGE
    add x2, x2, _numbers@PAGEOFF
    ldr w1, [x2, #4]
    SHOW 6
    // Loads and stores of every size
    adrp x2, _bytes@PAGE+1
    ldrb w1, [x2, _bytes@PAGEOFF+1]
    SHOW 7
    adrp x2, _bytes@PAGE+2
    ldrh w1, [x2, _bytes@PAGEOFF+2]
    SHOW 8
    adrp x2, _bytes@PAGE+4
    ldrsw x1, [x2, _bytes@PAGEOFF+4]
    SHOW 9
    adrp x2, _wide@PAGE
    ldr q0, [x2, _wide@PAGEOFF]
    umov x1, v0.d[1]
    SHOW 10
    adrp x2, _wide@PAGE+8
    ldr d0, [x2, _wide@PAGEOFF+8]
    fmov x1, d0
    SHOW 11
    // Through cells: a symbol of this file, of another file, of the system
    adrp x2, _numbers@GOTPAGE
    ldr x2, [x2, _numbers@GOTPAGEOFF]
    ldr x1, [x2, #8]
    SHOW 12
    adrp x2, _elsewhere@GOTPAGE
    ldr x2, [x2, _elsewhere@GOTPAGEOFF]
    ldr x1, [x2]
    SHOW 13
    adrp x2, _strlen@GOTPAGE
    ldr x2, [x2, _strlen@GOTPAGEOFF]
    adrp x0, Lformat@PAGE
    add x0, x0, Lformat@PAGEOFF
    blr x2
    mov x1, x0
    SHOW 14
    // Addresses in data
    adrp x19, _table@PAGE
    add x19, x19, _table@PAGEOFF
    ldr x3, [x19]
    ldr x1, [x3]
    SHOW 15
    ldr x3, [x19, #8]
    ldr x1, [x3]
    SHOW 16
    ldr x3, [x19, #16]
    ldr x1, [x3]
    SHOW 17
    ldr x3, [x19, #24]                  // a function of the system
    adrp x0, Lword@PAGE
    add x0, x0, Lword@PAGEOFF
    blr x3
    mov x1, x0
    SHOW 18
    // Distances
    adrp x19, _distances@PAGE
    add x19, x19, _distances@PAGEOFF
    ldr x1, [x19]
    SHOW 19
    ldrsw x1, [x19, #8]
    SHOW 20
    ldrsw x3, [x19, #12]!               // from here to the number
    ldr x1, [x19, x3]
    SHOW 21
    // Distances to the cells of symbols
    adrp x19, _cells@PAGE
    add x19, x19, _cells@PAGEOFF
    ldrsw x3, [x19]
    ldr x3, [x19, x3]
    ldr x1, [x3]
    SHOW 22
    ldrsw x3, [x19, #4]!
    ldr x3, [x19, x3]
    ldr x1, [x3]
    SHOW 23
    // A function that runs on into the next one, a second name for its middle
    mov x1, #0
    bl _first
    SHOW 24
    mov x1, #0
    bl _middle
    SHOW 25
    // Numbers with names, a symbol that may be missing, one that gives way
    adrp x2, _constant@GOTPAGE
    ldr x1, [x2, _constant@GOTPAGEOFF]
    SHOW 26
    adrp x2, _missing@GOTPAGE
    ldr x1, [x2, _missing@GOTPAGEOFF]
    SHOW 27
    bl _yielding
    SHOW 28
    // Borders of a section, room without contents
    adrp x19, section$start$__DATA$__list@PAGE
    add x19, x19, section$start$__DATA$__list@PAGEOFF
    adrp x3, section$end$__DATA$__list@PAGE
    add x3, x3, section$end$__DATA$__list@PAGEOFF
    sub x1, x3, x19
    SHOW 29
    ldr x3, [x19, #8]
    ldr x1, [x3]
    SHOW 30
    adrp x2, _room@PAGE
    add x2, x2, _room@PAGEOFF
    str x2, [x2, #4088]
    ldr x1, [x2]
    SHOW 31
    adrp x2, _shared@GOTPAGE            // room both files ask for, the larger one wins
    ldr x2, [x2, _shared@GOTPAGEOFF]
    mov x3, #31
    str x3, [x2, #792]
    and x1, x2, #63
    SHOW 32
#ifdef THREADS
    // A variable of the thread
    adrp x0, _local@TLVPPAGE
    ldr x0, [x0, _local@TLVPPAGEOFF]
    ldr x8, [x0]
    blr x8
    ldr x1, [x0]
    SHOW 33
    adrp x0, _local_zero@TLVPPAGE
    ldr x0, [x0, _local_zero@TLVPPAGEOFF]
    ldr x8, [x0]
    blr x8
    ldr x1, [x0]
    SHOW 34
#endif
    // Strings and what is added to their addresses
    adrp x2, _tail@PAGE
    add x2, x2, _tail@PAGEOFF
    ldr x2, [x2]
    ldrb w1, [x2]
    SHOW 35
    adrp x2, _started@PAGE              // written by a routine called before main
    ldr x1, [x2, _started@PAGEOFF]
    SHOW 36
#ifndef MEMORY
    adrp x2, ___dso_handle@PAGE
    add x2, x2, ___dso_handle@PAGEOFF
    ldr w1, [x2]
    SHOW 37
#endif
    mov w0, #9
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.p2align 3
Lnear: .quad 1004

.globl _first
.p2align 2
_first:
    add x1, x1, #100
.globl _second
_second:
    add x1, x1, #20
.globl _middle
.alt_entry _middle
_middle:
    add x1, x1, #3
    ret
Linside:
    mov x1, #1002
    ret

.globl _yielding
.weak_definition _yielding
_yielding:
    mov x1, #1
    ret

// Nobody calls it, and what it wants does not exist
.globl _unused
_unused:
    b _does_not_exist

.weak_reference _missing

_begin:
    adrp x2, _started@PAGE
    mov x3, #1036
    str x3, [x2, _started@PAGEOFF]
    ret
.section __DATA,__mod_init_func,mod_init_funcs
.p2align 3
.quad _begin

.data
.p2align 3
.globl _numbers
_numbers: .quad 5, 6
    .quad 7, 1005
.globl _bytes
.p2align 2
_bytes: .byte 1, 107
    .short 1008
    .long -9
.p2align 4
_wide: .quad 1, 1010
_started: .quad 0
.p2align 3
_table:
    .quad _numbers + 24
    .quad _elsewhere
    .quad Lhidden + 8
    .quad _strlen
.p2align 3
_distances:
    .quad _numbers - _wide
    .long _bytes - _numbers
    .long _numbers - .
.p2align 3
_cells:
    .long _numbers@GOT - .
    .long _elsewhere@GOT - .
.p2align 3
_unnamed: .quad 0
Lhidden: .quad 1, 1017
_tail: .quad Lformat + 6

.section __DATA,__list
.p2align 3
.quad _bytes
.quad _elsewhere

.globl _constant
.set _constant, 1026
.zerofill __DATA,__bss,_room,4096,4
.comm _shared,8,3

#ifdef THREADS
.section __DATA,__thread_vars,thread_local_variables
_local: .quad __tlv_bootstrap
    .quad 0
    .quad _local$tlv$init
_local_zero: .quad __tlv_bootstrap
    .quad 0
    .quad _local_zero$tlv$init
.section __DATA,__thread_data,thread_local_regular
.p2align 2
_other$tlv$init: .long 3
.p2align 3
_local$tlv$init: .quad 1033
.tbss _local_zero$tlv$init, 8, 5
#endif

.section __TEXT,__cstring,cstring_literals
Lformat: .asciz "%3ld: %ld\n"
Lword: .asciz "eighteen characters"
