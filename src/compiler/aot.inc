// Ahead-of-time output. The marker encodings AOT_CALL and AOT_LITERAL
// (jit_compiler.S) are reserved words, only ever written into a
// non-executable compiler buffer. Neither absolute process addresses nor
// source text become assembler input.

.Laot_call:
    mov x1, x0
    movz w0, #AOT_CALL, lsl #16
    b .Laot_mark

.Lemit_literal:
    ldr x2, [x19, #COMP_AOT]
    cbz x2, .Lemit_mov64
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x1, x1, #1              // low bit marks an aligned literal
    movz w0, #AOT_LITERAL, lsl #16
    bl .Laot_mark
    mov w0, #0
    ldp x29, x30, [sp], #16
    b .Lemit

.Laot_mark:
    ldr x2, [x19, #COMP_AOT_COUNT]
    cmp x2, #65536
    b.hs .Lemit_oom
    add x3, x19, #COMP_AOT_EXTERNALS
    str x1, [x3, x2, lsl #3]
    orr w0, w0, w2
    add x2, x2, #1
    str x2, [x19, #COMP_AOT_COUNT]
    b .Lemit

// An explicit map keeps AOT deterministic even when symbols are stripped.
// I/O symbol names come from the ordinary builtin directory.
.macro AOT_HELPER
.section __TEXT,__cstring,cstring_literals
Laot_name_$0: .asciz "$0"
.section __DATA_CONST,__const
    .quad Laot_name_$0, _rush_$0
.endm
.section __DATA_CONST,__const
.p2align 3
Laot_names:
    AOT_HELPER asm_buf_copy
    AOT_HELPER asm_buf_gather
    AOT_HELPER asm_buf_gather2
    AOT_HELPER asm_buf_gather_join3
    AOT_HELPER asm_u8_ht_lookup
    AOT_HELPER asm_f64_filter_gt
    AOT_HELPER asm_f64_scatter_add
    AOT_HELPER asm_f64_matmul
    AOT_HELPER asm_vec4_dot_many
    AOT_HELPER asm_vec4_dot4
    AOT_HELPER asm_f32_dot
    AOT_HELPER asm_f32_matmul
    AOT_HELPER asm_f32_matvec
    AOT_HELPER asm_q8_0_matvec
    AOT_HELPER asm_q4_0_matvec
    AOT_HELPER asm_f32_rms_norm
    AOT_HELPER asm_f32_softmax
    AOT_HELPER asm_f32_swiglu
    AOT_HELPER asm_f32_axpy
    AOT_HELPER asm_f32_rope
    AOT_HELPER asm_assert_fail
    AOT_HELPER asm_div_zero
    AOT_HELPER asm_assert_eq_i64
    AOT_HELPER asm_assert_eq_f64
    AOT_HELPER asm_assert_eq_str
    AOT_HELPER asm_dbg_i64
    AOT_HELPER asm_dbg_f64
    AOT_HELPER asm_dbg_str
    AOT_HELPER asm_dbg_buf
    AOT_HELPER asm_dbg_range
    AOT_HELPER asm_buf_fill_f32
    AOT_HELPER asm_buf_fill_f64
    AOT_HELPER asm_buf_fill_i64
    AOT_HELPER asm_buf_fill_u8
    AOT_HELPER asm_str_eq
    AOT_HELPER asm_str_hash
    AOT_HELPER asm_u8_count_records
    AOT_HELPER asm_u8_crc32
    AOT_HELPER asm_u8_crc32c
    AOT_HELPER asm_u8_eq
    AOT_HELPER asm_u8_find
    AOT_HELPER asm_u8_find_byte
    AOT_HELPER asm_u8_gram_add
    AOT_HELPER asm_u8_hash
    AOT_HELPER asm_u8_le
    AOT_HELPER asm_u8_put_le
    AOT_HELPER asm_u8_write_int
    AOT_HELPER asm_u8_write_str
    AOT_HELPER asm_capture_pcs
    AOT_HELPER asm_symbolicate_pcs
    AOT_HELPER asm_symtab_lookup
    AOT_HELPER chan_cap
    AOT_HELPER chan_close
    AOT_HELPER chan_create
    AOT_HELPER chan_len
    AOT_HELPER chan_limit
    AOT_HELPER chan_recv
    AOT_HELPER chan_recv_ct
    AOT_HELPER chan_send
    AOT_HELPER chan_send_ct
    AOT_HELPER chan_set_limit
    AOT_HELPER clock_ns
    AOT_HELPER ct_is_cancelled
    AOT_HELPER io_instance
    AOT_HELPER io_template
    AOT_HELPER jit_array_alloc
    AOT_HELPER jit_array_copy
    AOT_HELPER jit_varray_alloc
    AOT_HELPER jit_varray_copy
    AOT_HELPER jit_varray_slice
    AOT_HELPER jit_struct_copy
    AOT_HELPER jit_atomic_alloc
    AOT_HELPER jit_await
    AOT_HELPER jit_buf_alloc
    AOT_HELPER jit_buf_slice
    AOT_HELPER jit_buf_slice_range
    AOT_HELPER jit_str_slice_range
    AOT_HELPER jit_arr_slice_range
    AOT_HELPER jit_range_new
    AOT_HELPER jit_range_len
    AOT_HELPER jit_tensor_count
    AOT_HELPER jit_tensor_at
    AOT_HELPER jit_range_contains
    AOT_HELPER jit_range_step
    AOT_HELPER jit_range_rev
    AOT_HELPER jit_str_cat
    AOT_HELPER print_vec
    AOT_HELPER print_str
    AOT_HELPER jit_spawn
    AOT_HELPER jit_struct_alloc
    AOT_HELPER num_threads
    AOT_HELPER par_range_exec
    AOT_HELPER par_range_exec_cfg
    AOT_HELPER task_all
    AOT_HELPER task_race
    AOT_HELPER sum_recurrence
    AOT_HELPER period_reduce
    AOT_HELPER scoped_region_enter
    AOT_HELPER scoped_region_leave
    AOT_HELPER scope_enter
    AOT_HELPER scope_leave
    AOT_HELPER panic
    AOT_HELPER par_chunks_mut
    AOT_HELPER mutex_alloc
    AOT_HELPER mutex_lock
    AOT_HELPER mutex_unlock
    AOT_HELPER asm_u8_to_str
    AOT_HELPER asm_u8_as_f32
    AOT_HELPER asm_u8_as_f64
    AOT_HELPER asm_u8_as_i64
    AOT_HELPER code_mode_call_tool
    AOT_HELPER code_mode_input
    AOT_HELPER code_mode_print_str_result
    .quad 0,0

.section __TEXT,__cstring,cstring_literals
Laot_head: .asciz ".text\n.p2align 4\nLrush_entry:\n"
Laot_word: .asciz ".long 0x%08x\n"
Laot_call: .asciz "bl _rush_%s\n"
Laot_ref:  .asciz "adrp x0, Lrush_str%u@PAGE\nadd x0,x0,Lrush_str%u@PAGEOFF\n"
Laot_data: .asciz ".section __TEXT,__const\n.p2align 3\nLrush_str%u:\n.quad %llu\n"
Laot_byte: .asciz ".byte %u\n"
Laot_desc: .asciz ".section __DATA_CONST,__const\n.p2align 3\n.globl _rush_aot_program\n_rush_aot_program:\n.quad Lrush_entry,%u,%u,0,%u,%u,0,0\n"
Laot_unknown: .asciz "rush-asm: unresolved AOT helper or relocation\n"

.text
.p2align 2
// Look up an exact runtime symbol. Never infer a target by disassembling
// numeric constants, even if their bits happen to look like a pointer.
.Laot_helper:
    adrp x1, Laot_names@PAGE
    add x1, x1, Laot_names@PAGEOFF
1:
    ldp x2, x3, [x1], #16
    cbz x2, 2f
    cmp x0, x3
    b.ne 1b
    b 4f
2:
    adrp x1, .Lscalar_entries@PAGE
    add x1, x1, .Lscalar_entries@PAGEOFF
5:
    ldr x2, [x1]
    cbz x2, 6f
    ldr x3, [x1, #8]
    add x1, x1, #24
    cmp x0, x3
    b.eq 4f
    b 5b
6:
    adrp x1, .Lio_entries@PAGE
    add x1, x1, .Lio_entries@PAGEOFF
3:
    ldr x2, [x1]
    cbz x2, 4f
    ldr x3, [x1, #8]
    add x1, x1, #32
    cmp x0, x3
    b.ne 3b
4:
    mov x0, x2
    ret

// Instruction words and literal bytes make up nearly all of the output, so
// they are formatted straight into a stack block and handed to stdio a
// block at a time. Only the rare symbolic lines go through printf.
#define AOT_BUF 16384

.macro AOT_PRINT
    bl .Laot_flush
    adrp x0, $0@PAGE
    add x0, x0, $0@PAGEOFF
    bl _printf
    tbnz w0, #31, .Laot_bad
.endm

// Pass the pending block on so later printf output keeps its place.
// x25 is the write cursor, the block ends at the frame pointer. Leaves the
// variadic slots at the caller's sp untouched.
.Laot_flush:
    sub x0, x29, #AOT_BUF
    subs x2, x25, x0
    b.eq 1f
    stp x30, x2, [sp, #-16]!
    mov x1, #1
    adrp x3, ___stdoutp@GOTPAGE
    ldr x3, [x3, ___stdoutp@GOTPAGEOFF]
    ldr x3, [x3]
    bl _fwrite
    ldp x30, x2, [sp], #16
    sub x25, x29, #AOT_BUF
    cmp x0, x2
    b.ne .Laot_bad
1:
    ret

// Emit main immediately followed by the used function words. All
// internal B, BL and ADR displacements are final before entering here.
.Laot_output:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]     // x25 is the return type, reread below
    stp x26, x27, [sp, #64]
    stp x28, xzr, [sp, #80]
    sub sp, sp, #AOT_BUF
    sub sp, sp, #32
    sub x25, x29, #AOT_BUF
    ldr x20, [x19, #COMP_CODE]
    ldr x21, [x19, #COMP_MAIN_LEN]
    mov x22, #0
    add x23, x19, #COMP_AOT_EXTERNALS
    ldr x24, [x19, #COMP_AOT_COUNT]
    mov x26, #0
    AOT_PRINT Laot_head
.Laot_next:
    cmp x22, x21
    b.hs .Laot_boundary
    ldr w27, [x20, x22, lsl #2]
    add x22, x22, #1
    lsr w9, w27, #16
    cmp w9, #AOT_CALL
    b.eq .Laot_external
    cmp w9, #AOT_LITERAL
    b.eq .Laot_address
    // ".long 0x%08x\n": 17 bytes
    sub x9, x29, #17
    cmp x25, x9
    b.ls 1f
    bl .Laot_flush
1:
    // One nibble per byte, most significant first in memory.
    mov w11, w27
    orr x11, x11, x11, lsl #16
    and x11, x11, #0x0000FFFF0000FFFF
    orr x11, x11, x11, lsl #8
    and x11, x11, #0x00FF00FF00FF00FF
    orr x11, x11, x11, lsl #4
    and x11, x11, #0x0F0F0F0F0F0F0F0F
    rev x11, x11
    // Nibbles above 9 skip from '9' to 'a'.
    mov x12, #0x0606060606060606
    add x12, x11, x12
    lsr x12, x12, #4
    and x12, x12, #0x0101010101010101
    mov w13, #('a' - '9' - 1)
    mul x12, x12, x13
    add x11, x11, x12
    mov x12, #0x3030303030303030
    add x11, x11, x12
    movz x10, #0x6c2e                   // ".long 0x"
    movk x10, #0x6E6F, lsl #16
    movk x10, #0x2067, lsl #32
    movk x10, #0x7830, lsl #48
    stp x10, x11, [x25]
    mov w12, #'\n'
    strb w12, [x25, #16]
    add x25, x25, #17
    b .Laot_next
.Laot_external:
    and w28, w27, #65535
    cmp x28, x24
    b.hs .Laot_bad
    ldr x0, [x23, x28, lsl #3]
    bl .Laot_helper
    cbz x0, .Laot_bad
    str x0, [sp]
    AOT_PRINT Laot_call
    str xzr, [x23, x28, lsl #3]
    b .Laot_next
.Laot_address:
    and w28, w27, #65535
    cmp x28, x24
    b.hs .Laot_bad
    cmp x22, x21
    b.hs .Laot_bad
    ldr w9, [x20, x22, lsl #2]
    cbnz w9, .Laot_bad
    add x22, x22, #1
    stp x28, x28, [sp]
    AOT_PRINT Laot_ref
    b .Laot_next
.Laot_boundary:
    cbnz x26, .Laot_strings
    mov x26, #1
    mov x22, #FN_REGION_START_WORD
    ldr x21, [x19, #COMP_FN_HIGH]
    cmp x21, x22
    b.ls .Laot_strings
    b .Laot_next
.Laot_strings:
    mov x22, #0
1:
    cmp x22, x24
    b.hs .Laot_program
    ldr x26, [x23, x22, lsl #3]
    cbz x26, 3f
    // The low bit distinguishes a literal from a discarded call marker.
    tbz x26, #0, 3f
    sub x26, x26, #1
    ldr x27, [x26], #8
    stp x22, x27, [sp]
    AOT_PRINT Laot_data
    mov x28, #0
2:
    // ".byte %u\n": at most 10 bytes
    sub x9, x29, #10
    cmp x25, x9
    b.ls 4f
    bl .Laot_flush
4:
    ldrb w9, [x26, x28]
    movz w10, #0x622e                   // ".byt"
    movk w10, #0x7479, lsl #16
    str w10, [x25], #4
    mov w10, #0x2065                    // "e "
    strh w10, [x25], #2
    cmp w9, #10
    b.lo 6f
    mov w11, #10
    cmp w9, #100
    b.lo 5f
    mov w12, #100
    udiv w13, w9, w12
    msub w9, w13, w12, w9
    add w13, w13, #'0'
    strb w13, [x25], #1
5:
    udiv w13, w9, w11
    msub w9, w13, w11, w9
    add w13, w13, #'0'
    strb w13, [x25], #1
6:
    add w9, w9, #'0'
    strb w9, [x25], #1
    mov w9, #'\n'
    strb w9, [x25], #1
    add x28, x28, #1
    cmp x28, x27
    b.ls 2b
3:
    add x22, x22, #1
    b 1b
.Laot_program:
    ldr x9, [x19, #COMP_MAIN_LEN]
    mov x10, #FN_REGION_START_WORD
    sub x10, x21, x10
    add x9, x9, x10
    lsl x9, x9, #2
    ldr x10, [x29, #56]
    stp x10, x9, [sp]
    ldr x10, [x19, #COMP_NEEDS_GROUP]
    mov x11, #3
    sub x11, x11, x10, lsl #1
    // AOT modes never use the constant-result slot. Store CLI flags
    // there, leaving a complete null symbol-table pair in the descriptor.
    ldr x12, [x19, #COMP_AOT]
    and x12, x12, #12           // --status and the AOT format marker
    ldr x13, [x19, #COMP_CODE_MODE]
    orr x12, x12, x13, lsl #12
    stp x11, x12, [sp, #16]
    AOT_PRINT Laot_desc
    mov x0, #0
    bl _fflush
    cmp w0, #0
    cset w0, eq
    b .Laot_return
.Laot_bad:
    bl .Laot_flush
    mov x0, #2
    adrp x1, Laot_unknown@PAGE
    add x1, x1, Laot_unknown@PAGEOFF
    bl _rush_write_cstr
    mov x0, #0
.Laot_return:
    mov sp, x29
    ldp x28, xzr, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #128
    ret
