// Emit these entries in a contiguous __DATA_CONST,__const table.
// Link-time local functions call through the resolved pointer.
.macro HOST_SYMBOL
.section __TEXT,__cstring,cstring_literals
Llib_name_$0:
    .asciz "$0"
.section __DATA,__bss
.p2align 3
Llib_fn_$0: .space 8
.text
.p2align 2
Lcall_$0:
    adrp x16, Llib_fn_$0@PAGE
    ldr x16, [x16, Llib_fn_$0@PAGEOFF]
    br x16
.section __DATA_CONST,__const
    .quad Llib_name_$0, Llib_fn_$0
.endm
