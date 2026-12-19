// CLI-only vector result. Run before the execution arena is released.
// Reuse scalar formatting. The CLI prints the terminating newline.
#include "defs.inc"
.text
.p2align 2
.globl _rush_print_vec
_rush_print_vec:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    sub x9, x1, #2
    cmp x9, #2
    b.hi 3f
    adrp x1, Lvec_names@PAGE
    add x1, x1, Lvec_names@PAGEOFF
    mov x10, #6
    madd x1, x9, x10, x1
    mov w0, #1
    bl _rush_write_cstr
1:
    ldr d0, [x19], #8
    mov w0, #1
    bl _rush_write_f64
    subs x20, x20, #1
    b.eq 2f
    mov w0, #1
    adrp x1, Lvec_sep@PAGE
    add x1, x1, Lvec_sep@PAGEOFF
    bl _rush_write_cstr
    b 1b
2:
    mov w0, #1
    adrp x1, Lvec_end@PAGE
    add x1, x1, Lvec_end@PAGEOFF
    bl _rush_write_cstr
3:
    mov x0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// CLI-only string result. Prints bytes before the execution arena is released.
// x0 = const RushAsmStr* ([0]=len, [8]=bytes...)
.globl _rush_print_str
_rush_print_str:
    cbz x0, .Lps_done
    ldr x2, [x0, #STR_LEN_OFF]
    cbz x2, .Lps_done
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x1, x0, #STR_DATA_OFF
    mov w0, #1
    bl _rush_write_buf
    ldp x29, x30, [sp], #16
.Lps_done:
    mov x0, #0
    ret

.section __TEXT,__const
Lvec_names:
    .asciz "vec2("
    .asciz "vec3("
    .asciz "vec4("
Lvec_sep: .asciz ", "
Lvec_end: .asciz ")"
