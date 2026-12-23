// Messages to objects of the system. A file defines SELS_TABLE, the name of its table, includes this, lists its messages with
//   MESSAGE name, "text"
// directly behind the include, and writes OBJC_ROUTINES once. Nothing of the system is linked: Lobjc_open loads it.
// The table: functions of the language of these objects, then the names of all messages
#define SELS_SEND 0
#define SELS_CLASS 8
#define SELS_NAME 16
#define SELS_PUSH 24
#define SELS_POP 32
#define SELS_RETAIN 40
#define SELS_RELEASE 48
#define SELS_FUNCTIONS 7
#define SELS_FIRST 56
#define SELS_MAX 100
.zerofill __DATA, __bss, SELS_TABLE, SELS_FIRST + 8 * SELS_MAX, 3
.private_extern SELS_TABLE
.globl SELS_TABLE

// x0 = object, arguments from x2 on. Changes what a C function changes
.macro SEND name
    adrp x16, SELS_TABLE@PAGE
    add x16, x16, SELS_TABLE@PAGEOFF
    ldr x1, [x16, #SEL_\name]
    ldr x16, [x16, #SELS_SEND]
    blr x16
.endm

.macro CALL_OBJC offset
    adrp x16, SELS_TABLE@PAGE
    add x16, x16, SELS_TABLE@PAGEOFF
    ldr x16, [x16, #\offset]
    blr x16
.endm

// The libraries of the system need more of the stack than the C library
.macro PROBE_DEEP
    sub x16, sp, #PAGE_BYTES
    ldrb wzr, [x16]
    sub x16, x16, #PAGE_BYTES
    ldrb wzr, [x16]
    sub x16, x16, #PAGE_BYTES
    ldrb wzr, [x16]
    sub x16, x16, #PAGE_BYTES
    ldrb wzr, [x16]
.endm

.macro OBJC_ROUTINES
.section __TEXT,__text,regular,pure_instructions
// Fills the table -> x0 = 0 when the language is not there
LOCAL Lobjc_open
    ENTER_6
    ADDRESS x0, Lpath_objc
    mov x1, #1
    bl _dlopen
    cbz x0, 9f
    mov x20, x0
    ADDRESS x21, Lobjc_functions
    ADDRESS x22, SELS_TABLE
    mov x23, #SELS_FUNCTIONS
1:  mov x0, x20
    mov x1, x21
    bl _dlsym
    cbz x0, 9f
    str x0, [x22], #8
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    subs x23, x23, #1
    b.ne 1b
    ADDRESS x21, Lobjc_messages         // x22 stands behind the functions
    mov x23, #Lmessages
2:  mov x0, x21
    CALL_OBJC SELS_NAME
    str x0, [x22], #8
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    subs x23, x23, #1
    b.ne 2b
    mov x0, #1
9:  LEAVE_6
    ret

// x0 = C string -> x0 = class
LOCAL Lclass
    adrp x16, SELS_TABLE@PAGE
    add x16, x16, SELS_TABLE@PAGEOFF
    ldr x16, [x16, #SELS_CLASS]
    br x16

// x0 = name of a class -> x0 = a new object
LOCAL Lnew
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lclass
    cbz x0, 1f
    SEND alloc
    SEND init
1:  ldp x29, x30, [sp], #16
    ret
.if Lmessages > SELS_MAX
.error "more messages than places for them"
.endif
.endm

.section __TEXT,__const
Lpath_objc: .asciz "/usr/lib/libobjc.A.dylib"
Lobjc_functions:
.asciz "objc_msgSend"
.asciz "objc_getClass"
.asciz "sel_registerName"
.asciz "objc_autoreleasePoolPush"
.asciz "objc_autoreleasePoolPop"
.asciz "objc_retain"
.asciz "objc_release"
Lobjc_messages:
.set Lmessages, 0
.macro MESSAGE name, text
.set SEL_\name, SELS_FIRST + 8 * Lmessages
.set Lmessages, Lmessages + 1
.asciz "\text"
.endm
