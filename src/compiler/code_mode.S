// Agent Code Mode runtime support: sandboxed tool bridge, input, JSON result, and SIGALRM timeout.
#include "defs.inc"
#include "lazy_imports.inc"

.section __DATA,__bss
.p2align 3
.Lcm_handler:       .space 8

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_env_mock:       .asciz "RUSH_TOOL_MOCK"
.Ls_env_input:      .asciz "RUSH_CODE_INPUT"
.Ls_cm_prefix:      .asciz "{\"ok\":true,\"result\":\""
.Ls_cm_suffix:      .asciz "\"}"

.section __TEXT,__const
.p2align 3
.Ls_cm_timeout:     .ascii "{\"ok\":false,\"error\":\"timeout\"}\n"
.Ls_cm_timeout_end:
.Lcm_empty_str:
    .quad 0, 0
.Lcm_no_host_str:
    .quad 24
    .asciz "{\"error\":\"no_tool_host\"}"

.text
.p2align 2

// Helper: copy (x0 = ptr, x1 = len) into a region-owned RushStr*.
_rush_cm_copy_bytes:
    cbz x0, .Lcm_ret_empty
    cbz x1, .Lcm_ret_empty
    // Bound host-controlled lengths before adding the header, terminator
    // and allocator alignment. A widened x86_64 string also fits < 2^25 bytes.
    lsr x2, x1, #25
    cbnz x2, .Lcm_ret_empty
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    add x0, x1, #9
    bl _rush_io_region_alloc
    cbz x0, 1f
    ldp x1, x2, [sp, #16]
    str x2, [x0], #8
    strb wzr, [x0, x2]
    bl _memcpy
    sub x0, x0, #8
    ldp x29, x30, [sp], #32
    ret
1:
    ldp x29, x30, [sp], #32
.Lcm_ret_empty:
    adrp x0, .Lcm_empty_str@PAGE
    add x0, x0, .Lcm_empty_str@PAGEOFF
    ret

// RushStr *rush_asm_u8_to_str(RushAsmBuf *b, int64_t off, int64_t len)
// Pure non-IO memory slice -> RushStr wrapper usable in --code-mode sandbox.
.globl _rush_asm_u8_to_str
_rush_asm_u8_to_str:
    b _rush_io_string

// void rush_code_mode_set_handler(RushCodeModeHandler fn)
.globl _rush_code_mode_set_handler
_rush_code_mode_set_handler:
    adrp x8, .Lcm_handler@PAGE
    str x0, [x8, .Lcm_handler@PAGEOFF]
    ret

// RushStr *rush_code_mode_call_tool(RushStr *name, RushStr *args)
.globl _rush_code_mode_call_tool
_rush_code_mode_call_tool:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // name RushStr*
    mov x20, x1                 // args RushStr*

    adrp x8, .Lcm_handler@PAGE
    ldr x8, [x8, .Lcm_handler@PAGEOFF]
    cbz x8, .Lct_no_handler

    // Public callbacks receive the four byte-span arguments in x0..x3.
    // The legacy ABI also consumes x4 and writes the raw result length.
    cbz x19, 1f
    ldr x1, [x19, #STR_LEN_OFF]
    add x0, x19, #STR_DATA_OFF
    b 2f
1:
    adrp x0, .Lcm_empty_str@PAGE
    add x0, x0, .Lcm_empty_str@PAGEOFF
    mov x1, #0
2:
    cbz x20, 3f
    ldr x3, [x20, #STR_LEN_OFF]
    add x2, x20, #STR_DATA_OFF
    b 4f
3:
    adrp x2, .Lcm_empty_str@PAGE
    add x2, x2, .Lcm_empty_str@PAGEOFF
    mov x3, #0
4:
    mov x9, #-1
    str x9, [sp, #32]          // untouched means a length-prefixed result
    add x4, sp, #32
    blr x8
    ldr x1, [sp, #32]
    cbz x0, .Lct_copy
    cmn x1, #1
    b.ne .Lct_copy
    ldr x1, [x0, #STR_LEN_OFF]
    add x0, x0, #STR_DATA_OFF
.Lct_copy:
    bl _rush_cm_copy_bytes
    b .Lct_done

.Lct_no_handler:
    adrp x0, .Ls_env_mock@PAGE
    add x0, x0, .Ls_env_mock@PAGEOFF
    bl _getenv
    cbz x0, 5f
    bl _rush_copy_c_string
    b .Lct_done
5:
    adrp x0, .Lcm_no_host_str@PAGE
    add x0, x0, .Lcm_no_host_str@PAGEOFF
.Lct_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// RushStr *rush_code_mode_input(void)
.globl _rush_code_mode_input
_rush_code_mode_input:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, .Ls_env_input@PAGE
    add x0, x0, .Ls_env_input@PAGEOFF
    bl _getenv
    cbz x0, 1f
    bl _rush_copy_c_string
    ldp x29, x30, [sp], #16
    ret
1:
    adrp x0, .Lcm_empty_str@PAGE
    add x0, x0, .Lcm_empty_str@PAGEOFF
    ldp x29, x30, [sp], #16
    ret

// void rush_code_mode_print_str_result(RushStr *s)
// Prints `{"ok":true,"result":"<json-escaped>"}` to stdout without trailing newline.
.globl _rush_code_mode_print_str_result
_rush_code_mode_print_str_result:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    mov w0, #1
    adrp x1, .Ls_cm_prefix@PAGE
    add x1, x1, .Ls_cm_prefix@PAGEOFF
    bl _rush_write_cstr
    cbz x19, 1f
    mov w0, #1
    add x1, x19, #STR_DATA_OFF
    ldr x2, [x19, #STR_LEN_OFF]
    bl _rush_write_json_str
1:
    mov w0, #1
    adrp x1, .Ls_cm_suffix@PAGE
    add x1, x1, .Ls_cm_suffix@PAGEOFF
    bl _rush_write_cstr
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Timeout handler for SIGALRM
_rush_timeout_handler:
    mov w0, #2
    adrp x1, .Ls_cm_timeout@PAGE
    add x1, x1, .Ls_cm_timeout@PAGEOFF
    adrp x2, .Ls_cm_timeout_end@PAGE
    add x2, x2, .Ls_cm_timeout_end@PAGEOFF
    sub x2, x2, x1
    bl _write
    mov w0, #124
    bl __exit

// void rush_set_timeout_ms(int64_t ms)
.globl _rush_set_timeout_ms
_rush_set_timeout_ms:
    cmp x0, #0
    b.le 9f
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0                 // ms

    // signal(SIGALRM=14, _rush_timeout_handler)
    mov w0, #14
    adrp x1, _rush_timeout_handler@PAGE
    add x1, x1, _rush_timeout_handler@PAGEOFF
    bl _signal

    // struct itimerval (32B) on stack [sp, #16..47]? Let's use [sp, #0..31] after sub sp, sp, #32!
    sub sp, sp, #32
    str xzr, [sp, #0]           // it_interval.tv_sec = 0
    str xzr, [sp, #8]           // it_interval.tv_usec = 0
    mov x9, #1000
    udiv x10, x19, x9           // sec = ms / 1000
    msub x11, x10, x9, x19      // rem_ms = ms % 1000
    mul x11, x11, x9            // usec = rem_ms * 1000
    str x10, [sp, #16]          // it_value.tv_sec
    str xzr, [sp, #24]
    str w11, [sp, #24]          // it_value.tv_usec (int32_t)
    mov w0, #0                  // ITIMER_REAL
    mov x1, sp
    mov x2, #0
    bl _setitimer
    add sp, sp, #32

    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #48
9:
    ret
