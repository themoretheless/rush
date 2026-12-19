// Ahead-of-time output. The two marker encodings below are reserved
// words, only ever written into a non-executable compiler buffer. Neither
// absolute process addresses nor source text become assembler input.
#define AOT_CALL 0x0200
#define AOT_LITERAL 0x0201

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
    AOT_HELPER jit_atomic_alloc
    AOT_HELPER jit_await
    AOT_HELPER jit_buf_alloc
    AOT_HELPER jit_buf_slice
    AOT_HELPER jit_buf_slice_range
    AOT_HELPER jit_str_slice_range
    AOT_HELPER jit_arr_slice_range
    AOT_HELPER jit_range_new
    AOT_HELPER jit_range_len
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
Laot_desc: .asciz ".section __DATA_CONST,__const\n.p2align 3\n.globl _rush_aot_program\n_rush_aot_program:\n.quad Lrush_entry,%u,%u,0,%u,0,%u\n"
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

.macro AOT_PRINT
    adrp x0, $0@PAGE
    add x0, x0, $0@PAGEOFF
    bl _printf
    tbnz w0, #31, .Laot_bad
.endm

// Emit main immediately followed by the used function words. All
// internal B, BL and ADR displacements are final before entering here.
.Laot_output:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    stp x28, xzr, [sp, #80]
    sub sp, sp, #32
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
    str x27, [sp]
    AOT_PRINT Laot_word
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
    ldrb w9, [x26, x28]
    str x9, [sp]
    AOT_PRINT Laot_byte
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
    stp x25, x9, [sp]
    ldr x10, [x19, #COMP_NEEDS_GROUP]
    mov x11, #3
    sub x11, x11, x10, lsl #1
    ldr x12, [x19, #COMP_AOT]
    and x12, x12, #4
    stp x11, x12, [sp, #16]
    AOT_PRINT Laot_desc
    mov x0, #0
    bl _fflush
    cmp w0, #0
    cset w0, eq
    b .Laot_return
.Laot_bad:
    mov x0, #2
    adrp x1, Laot_unknown@PAGE
    add x1, x1, Laot_unknown@PAGEOFF
    bl _rush_write_cstr
    mov x0, #0
.Laot_return:
    add sp, sp, #32
    ldp x28, xzr, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #128
    ret
