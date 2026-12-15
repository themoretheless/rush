// Runtime symbol table and async-signal-safe ARM64 frame-pointer stack unwinding.
// Foundation for panic stack traces and future continuous profiling (CPU/Alloc flamegraphs).
// RushSymEntry layout (32 bytes): [0]=start(u64), [8]=end(u64), [16]=name(cstr), [24]=line(u64).

.section __DATA,__data
.p2align 3
_g_rush_symtab_ptr: .quad 0
_g_rush_symtab_cnt: .quad 0
_g_rush_ai_mode:    .quad 0

.section __TEXT,__cstring,cstring_literals
.align 2
.Lsym_panic_pre: .asciz "panic: "
.Lsym_panic_nl:  .asciz "\n"
.Lsym_at_pre:    .asciz "  at "
.Lsym_line_pre:  .asciz " (line "
.Lsym_line_post: .asciz ")\n"
.Lsym_hex_pre:   .asciz "  at 0x"
.Lsym_j0:        .asciz "{\"severity\":\"panic\",\"message\":\""
.Lsym_j1:        .asciz "\",\"frames\":["
.Lsym_j_fn0:     .asciz "{\"fn\":\""
.Lsym_j_fn1:     .asciz "\",\"line\":"
.Lsym_j_pc0:     .asciz "{\"pc\":\"0x"
.Lsym_j_pc1:     .asciz "\"}"
.Lsym_j_rbr:     .asciz "}"
.Lsym_j_comma:   .asciz ","
.Lsym_j_end:     .asciz "]}\n"
.Lsym_j_eq:      .asciz "\\\""
.Lsym_j_ebs:     .asciz "\\\\"
.Lsym_j_enl:     .asciz "\\n"
.Lsym_j_ecr:     .asciz "\\r"
.Lsym_j_etab:    .asciz "\\t"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// void _rush_symtab_set(const RushSymEntry *x0_ptr, size_t x1_cnt)
.globl _rush_symtab_set
_rush_symtab_set:
    adrp x9, _g_rush_symtab_ptr@PAGE
    str x0, [x9, _g_rush_symtab_ptr@PAGEOFF]
    adrp x10, _g_rush_symtab_cnt@PAGE
    str x1, [x10, _g_rush_symtab_cnt@PAGEOFF]
    dmb ish
    ret

// const RushSymEntry *_rush_symtab_lookup(uint64_t x0_pc)
// Selects the matching entry with the tightest [start, end) span so nested embedded functions resolve accurately.
.globl _rush_symtab_lookup
_rush_symtab_lookup:
    adrp x9, _g_rush_symtab_ptr@PAGE
    ldr x9, [x9, _g_rush_symtab_ptr@PAGEOFF]
    cbz x9, .Lsl_miss
    adrp x10, _g_rush_symtab_cnt@PAGE
    ldr x10, [x10, _g_rush_symtab_cnt@PAGEOFF]
    cbz x10, .Lsl_miss
    mov x13, #0                 // best_entry
    mov x14, #-1                // best_span (UINT64_MAX)
1:
    ldp x11, x12, [x9]          // start, end
    cmp x0, x11
    b.lo 2f
    cmp x0, x12
    b.hs 2f
    sub x15, x12, x11
    cmp x15, x14
    b.hs 2f
    mov x13, x9
    mov x14, x15
2:
    add x9, x9, #32
    subs x10, x10, #1
    b.ne 1b
    mov x0, x13
    ret
.Lsl_miss:
    mov x0, #0
    ret

// size_t _rush_unwind_stack(uint64_t *x0_out_pcs, size_t x1_max, uint64_t x2_start_fp)
// Walks ARM64 x29 frame chain without locks or allocations (async-signal-safe).
.globl _rush_unwind_stack
_rush_unwind_stack:
    cbz x0, .Lus_zero
    cbz x1, .Lus_zero
    mov x3, #0                  // count
    mov x4, x2                  // fp
    cbnz x4, 1f
    ldr x4, [x29]               // default to caller's fp
1:
    cmp x3, x1
    b.hs .Lus_done
    cbz x4, .Lus_done
    tst x4, #7
    b.ne .Lus_done
    ldp x9, x10, [x4]           // next_fp = [fp], lr = [fp, #8]
    cbz x10, 2f
    cmp x10, #4
    b.ls 2f
    sub x10, x10, #4            // call-site PC
    str x10, [x0, x3, lsl #3]
    add x3, x3, #1
2:
    cmp x9, x4
    b.ls .Lus_done
    sub x11, x9, x4
    movz x12, #0x1000, lsl #16
    cmp x11, x12                // sanity bound: 256 MiB frame delta
    b.hs .Lus_done
    mov x4, x9
    b 1b
.Lus_done:
    mov x0, x3
    ret
.Lus_zero:
    mov x0, #0
    ret

// void _rush_set_ai_mode(int w0_on)
.globl _rush_set_ai_mode
_rush_set_ai_mode:
    adrp x9, _g_rush_ai_mode@PAGE
    str x0, [x9, _g_rush_ai_mode@PAGEOFF]
    ret

// Write JSON-escaped string (x0_ptr, x1_len) to fd 2
.Lsym_write_json_str:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0                 // ptr
    mov x20, x1                 // len
    mov x21, #0                 // i
1:
    cmp x21, x20
    b.hs 9f
    ldrb w9, [x19, x21]
    cmp w9, #'"'
    b.ne 2f
    adrp x1, .Lsym_j_eq@PAGE
    add x1, x1, .Lsym_j_eq@PAGEOFF
    b 8f
2:
    cmp w9, #'\\'
    b.ne 3f
    adrp x1, .Lsym_j_ebs@PAGE
    add x1, x1, .Lsym_j_ebs@PAGEOFF
    b 8f
3:
    cmp w9, #10
    b.ne 4f
    adrp x1, .Lsym_j_enl@PAGE
    add x1, x1, .Lsym_j_enl@PAGEOFF
    b 8f
4:
    cmp w9, #13
    b.ne 5f
    adrp x1, .Lsym_j_ecr@PAGE
    add x1, x1, .Lsym_j_ecr@PAGEOFF
    b 8f
5:
    cmp w9, #9
    b.ne 6f
    adrp x1, .Lsym_j_etab@PAGE
    add x1, x1, .Lsym_j_etab@PAGEOFF
8:
    mov w0, #2
    bl _rush_write_cstr
    b 7f
6:
    cmp w9, #32
    b.lo 7f
    mov w0, #2
    add x1, x19, x21
    mov x2, #1
    bl _rush_write_buf
7:
    add x21, x21, #1
    b 1b
9:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void _rush_panic(const RushStr *x0_msg) __attribute__((noreturn))
.globl _rush_panic
_rush_panic:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // RushStr*

    adrp x9, _g_rush_ai_mode@PAGE
    ldr x9, [x9, _g_rush_ai_mode@PAGEOFF]
    cbnz x9, .Lp_ai_mode

    mov w0, #2
    adrp x1, .Lsym_panic_pre@PAGE
    add x1, x1, .Lsym_panic_pre@PAGEOFF
    bl _rush_write_cstr

    cbz x19, 1f
    ldr x2, [x19, #STR_LEN_OFF]
    cbz x2, 1f
    mov w0, #2
    add x1, x19, #STR_DATA_OFF
    bl _rush_write_buf
1:
    mov w0, #2
    adrp x1, .Lsym_panic_nl@PAGE
    add x1, x1, .Lsym_panic_nl@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #512            // up to 64 frame PCs
    mov x0, sp
    mov x1, #64
    mov x2, x29
    bl _rush_unwind_stack
    mov x20, x0                 // count
    mov x21, #0                 // i
    adrp x9, _g_rush_symtab_cnt@PAGE
    ldr x22, [x9, _g_rush_symtab_cnt@PAGEOFF]

2:
    cmp x21, x20
    b.hs 4f
    ldr x23, [sp, x21, lsl #3]  // pc
    mov x0, x23
    bl _rush_symtab_lookup
    cbz x0, 3f

    mov x19, x0                 // RushSymEntry*
    mov w0, #2
    adrp x1, .Lsym_at_pre@PAGE
    add x1, x1, .Lsym_at_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #16]          // name
    bl _rush_write_cstr
    ldr x9, [x19, #24]          // line
    cbz x9, 20f
    mov w0, #2
    adrp x1, .Lsym_line_pre@PAGE
    add x1, x1, .Lsym_line_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #24]
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Lsym_line_post@PAGE
    add x1, x1, .Lsym_line_post@PAGEOFF
    bl _rush_write_cstr
    b 39f
20:
    mov w0, #2
    adrp x1, .Lsym_panic_nl@PAGE
    add x1, x1, .Lsym_panic_nl@PAGEOFF
    bl _rush_write_cstr
    b 39f

3:
    // If symtab is populated (JIT), skip C runtime/host frames; if AOT (cnt==0), print hex PC
    cbnz x22, 39f
    cmp x21, #16
    b.hs 4f
    mov w0, #2
    adrp x1, .Lsym_hex_pre@PAGE
    add x1, x1, .Lsym_hex_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    lsr x1, x23, #32
    bl _rush_write_hex32
    mov w0, #2
    mov w1, w23
    bl _rush_write_hex32
    mov w0, #2
    adrp x1, .Lsym_panic_nl@PAGE
    add x1, x1, .Lsym_panic_nl@PAGEOFF
    bl _rush_write_cstr

39:
    add x21, x21, #1
    b 2b
4:
    add sp, sp, #512
    mov w0, #1
    bl _exit

.Lp_ai_mode:
    mov w0, #2
    adrp x1, .Lsym_j0@PAGE
    add x1, x1, .Lsym_j0@PAGEOFF
    bl _rush_write_cstr
    cbz x19, 50f
    ldr x1, [x19, #STR_LEN_OFF]
    cbz x1, 50f
    add x0, x19, #STR_DATA_OFF
    bl .Lsym_write_json_str
50:
    mov w0, #2
    adrp x1, .Lsym_j1@PAGE
    add x1, x1, .Lsym_j1@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #512
    mov x0, sp
    mov x1, #64
    mov x2, x29
    bl _rush_unwind_stack
    mov x20, x0                 // count
    mov x21, #0                 // i
    adrp x9, _g_rush_symtab_cnt@PAGE
    ldr x22, [x9, _g_rush_symtab_cnt@PAGEOFF]
    mov w24, #0                 // emitted_frames

52:
    cmp x21, x20
    b.hs 54f
    ldr x23, [sp, x21, lsl #3]
    mov x0, x23
    bl _rush_symtab_lookup
    cbz x0, 53f
    mov x19, x0
    cbz w24, 520f
    mov w0, #2
    adrp x1, .Lsym_j_comma@PAGE
    add x1, x1, .Lsym_j_comma@PAGEOFF
    bl _rush_write_cstr
520:
    mov w24, #1
    mov w0, #2
    adrp x1, .Lsym_j_fn0@PAGE
    add x1, x1, .Lsym_j_fn0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #16]
    bl _rush_write_cstr
    mov w0, #2
    adrp x1, .Lsym_j_fn1@PAGE
    add x1, x1, .Lsym_j_fn1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #24]
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Lsym_j_rbr@PAGE
    add x1, x1, .Lsym_j_rbr@PAGEOFF
    bl _rush_write_cstr
    b 59f

53:
    cbnz x22, 59f
    cmp x21, #16
    b.hs 54f
    cbz w24, 530f
    mov w0, #2
    adrp x1, .Lsym_j_comma@PAGE
    add x1, x1, .Lsym_j_comma@PAGEOFF
    bl _rush_write_cstr
530:
    mov w24, #1
    mov w0, #2
    adrp x1, .Lsym_j_pc0@PAGE
    add x1, x1, .Lsym_j_pc0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    lsr x1, x23, #32
    bl _rush_write_hex32
    mov w0, #2
    mov w1, w23
    bl _rush_write_hex32
    mov w0, #2
    adrp x1, .Lsym_j_pc1@PAGE
    add x1, x1, .Lsym_j_pc1@PAGEOFF
    bl _rush_write_cstr

59:
    add x21, x21, #1
    b 52b
54:
    mov w0, #2
    adrp x1, .Lsym_j_end@PAGE
    add x1, x1, .Lsym_j_end@PAGEOFF
    bl _rush_write_cstr
    add sp, sp, #512
    mov w0, #1
    bl _exit
