// =========================================================================
// Public API:
//   RushAsmProg *_rush_asm_compile(const char *x0_src, size_t x1_len, int w2_flags)
//   int          _rush_asm_exec(RushAsmProg *x0_prog, RushAsmResult *x1_out)
//   void         _rush_asm_free(RushAsmProg *x0_prog)
//   int          _rush_asm_eval(const char *x0_src, size_t x1_len, int w2_flags, RushAsmResult *x3_out)
// =========================================================================
.globl _rush_asm_emit
_rush_asm_emit:
    mov w3, #4                  // compiler-only mode, never executes code
    b .Lcompile

// x0 = lowest stack address the parser may use on the calling thread.
// Leaves STACK_RESERVE_BYTES (at most half the stack) below it for the
// deepest chain between two guarded routines, libc and signal delivery.
// On a stack the thread library does not know (a fiber), the budget is
// measured down from the current position instead.
#define STACK_RESERVE_BYTES     262144
#define STACK_FOREIGN_BUDGET    65536
.globl _rush_stack_limit
_rush_stack_limit:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl _pthread_self
    mov x20, x0
    bl _pthread_get_stackaddr_np
    mov x21, x0                 // highest address
    mov x0, x20
    bl _pthread_get_stacksize_np
    sub x1, x21, x0             // lowest address
    mov x2, sp
    cmp x2, x21
    b.hi 1f
    cmp x2, x1
    b.lo 1f
    lsr x3, x0, #1
    mov x4, #STACK_RESERVE_BYTES
    cmp x3, x4
    csel x3, x3, x4, lo
    add x0, x1, x3
    b 2f
1:
    sub x0, x2, #STACK_FOREIGN_BUDGET
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

#ifndef RUSH_AOT_ONLY
.globl _rush_asm_compile
_rush_asm_compile:
    mov w3, #0
#endif
.Lcompile:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    mov x20, x0                 // src
    mov x21, x1                 // len
    mov w22, w2                 // flags (bit 0 = --disasm)
    mov w23, w3                 // private entry mode, separate from public flags

    bl .Lcomp_acquire
    cmp x0, #-1
    b.eq .Lcmp_fail_early
    mov x19, x0
    str x20, [x19, #COMP_SRC_PTR]
    str x21, [x19, #COMP_SRC_LEN]
    cmp w23, #4
    b.ne 1f
    orr w22, w22, #8
    str x22, [x19, #COMP_AOT]
    mov w23, #0
1:
    str x23, [x19, #COMP_SESSION]
    and x9, x22, #1
    str x9, [x19, #COMP_DISASM]
    ubfx x9, x22, #12, #1
    str x9, [x19, #COMP_CODE_MODE]
    ubfx x9, x22, #13, #1
    str x9, [x19, #COMP_TEST_MODE]
    str xzr, [x19, #COMP_CUR_OWNER_RECV]
    str xzr, [x19, #COMP_NTESTABLE_RANGES]
    str xzr, [x19, #COMP_NTESTABLE_TYPES]
    and x10, x22, #2
    cmp x23, #0
    csel x10, x10, xzr, eq
    // Restrict I/O for either public sandbox mode, even for direct ABI calls.
    tst x22, #(3 << 12)
    csel x10, x10, xzr, eq
    str x10, [x19, #COMP_ALLOW_IO]
    mov x9, #-1
    str x9, [x19, #COMP_CUR_FN_IDX]
    and x9, x22, #1792
    str x9, [x19, #COMP_DEBUG]
    cbz x9, 1f
    mov x10, #1
    str x10, [x19, #COMP_USES_RUNTIME]
1:

    // Expand comptime fn definitions & macro!() invocations
    str xzr, [x19, #COMP_COMPTIME_BUF]
    mov x0, x20
    mov x1, x21
    bl _rush_comptime_expand
    cmp x0, x20
    b.eq 1f
    str x0, [x19, #COMP_COMPTIME_BUF]
1:
    mov x20, x0
    mov x21, x1
    str x20, [x19, #COMP_SRC_PTR]
    str x21, [x19, #COMP_SRC_LEN]

    // Lex source
    mov x0, x20
    mov x1, x21
    add x2, x19, #COMP_TOKS
    add x3, x19, #COMP_TOK_CNT
    bl _rush_lex
    cbnz w0, .Lcmp_cleanup_comp
    bl .Lload_modules
    cbnz w0, .Lcmp_cleanup_toks

    // Allocate the main and function regions in one mapping
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, 2f
    bl .Ljit_acquire
    b 1f
2:
    mov x0, #0
    mov x1, #MAP_JIT_BYTES
    mov x2, #3                  // RW, never executable
    mov x3, #0x1002             // MAP_ANON | MAP_PRIVATE
    mov x4, #-1
    mov x5, #0
    bl _mmap
1:
    cmp x0, #-1
    b.eq .Lcmp_cleanup_toks
    str x0, [x19, #COMP_CODE]

    // Enable JIT write access on compiler thread
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, 1f
    mov w0, #0
    bl _pthread_jit_write_protect_np
1:

    mov x0, #FN_REGION_START_WORD
    str x0, [x19, #COMP_FN_LEN]
    str x0, [x19, #COMP_FN_HIGH]
    str xzr, [x19, #COMP_MAIN_LEN]
    str xzr, [x19, #COMP_IS_FN]
    movz x0, #COMP_MAIN_LOCALS_OFF
    add x0, x19, x0
    str x0, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    str xzr, [x19, #COMP_FLOW_EXIT]
    str xzr, [x19, #COMP_BLOCK_PRE]
    str xzr, [x19, #COMP_RETYPED]
    str xzr, [x19, #COMP_SHADOWS]
    str xzr, [x19, #COMP_LOOP_KEEP]
    str xzr, [x19, #COMP_SHADOW_SEQ]

    // The returns of the main program
    sub sp, sp, #RETS_SIZE
    mov x0, sp
    bl .Lopen_returns

    // From here on the parser recurses on its input: arm RUSH_STACK_GUARD.
    // x29 is this frame, which is all .Lcmp_jit_err needs besides x19.
    str x29, [x19, #COMP_ABORT_FP]
    add x9, x19, #COMP_ABORT_REGS
    stp x20, x21, [x9]
    stp x22, x23, [x9, #16]
    stp x24, x25, [x9, #32]
    stp x26, x27, [x9, #48]
    str x28, [x9, #64]
    bl _rush_stack_limit
    str x0, [x19, #COMP_STACK_LIMIT]
    // 1. Pre-scan all struct / fn / async fn definitions
    bl .Lprescan_fns

    // 2. Emit main prologue:
    // main ABI: int64_t main_jit(RushTaskGroup *x0_group)
    bl .Lemit_base_prologue
    EMIT 0xAA0003F3             // mov x19, x0
    bl .Lcur_word
    mov x24, x0                 // main prologue sub sp placeholder
    EMIT 0xD10043FF

    // 3. Compile top-level statements
    mov w25, #TY_INT
.Lcmp_stmt_loop:
    bl .Lskip_semis
    bl .Lpeek_kind
    cbz w0, .Lcmp_main_end
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    cmp w0, #TOK_KW_FN
    b.eq 1f
    cmp w0, #TOK_KW_STRUCT
    b.eq 1f
    cmp w0, #TOK_KW_ENUM
    b.eq 1f
    cmp w0, #TOK_KW_IMPL
    b.eq 1f
    cmp w0, #TOK_KW_TRAIT
    b.eq 1f
    cmp w0, #TOK_IDENT
    b.ne 1320f
    bl .Lpeek_testable_type
    cbnz w0, 1f
    bl .Lpeek_pub_fn
    cbnz w0, 1f
    b .Lcmp_jit_err
1320:
    cmp w0, #TOK_KW_READONLY
    b.ne .Lcmp_jit_err
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_STRUCT
    b.ne .Lcmp_jit_err
1:
    bl .Lparse_stmt
    mov w25, w0
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, .Lcmp_jit_err
    b .Lcmp_stmt_loop

.Lcmp_main_end:
    mov w0, w25
    ldr x1, [x19, #COMP_FLOW_EXIT]
    bl .Lsettle_returns
    mov w25, w0
    bl .Lland_returns
    str xzr, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, .Lcmp_jit_err
    // Numeric expressions retain the ordinary result ABI. In the CLI, a
    // vector must be formatted while its storage is still valid.
    tbz w22, #5, 8f
    tbnz w22, #2, 8f
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 8f
    mov w0, w25
    bl .Lvector_width
    cbz w0, 8f
    mov w1, w0
    mov w0, #1
    bl .Lemit_mov64
    adrp x0, _rush_print_vec@GOTPAGE
    ldr x0, [x0, _rush_print_vec@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w25, #TY_CLI_PRINTED
8:
    tbz w22, #5, 81f
    tbnz w22, #2, 81f
    bic w9, w25, #TY_CONST
    cmp w9, #TY_STR
    b.ne 81f
    tbnz w22, #12, 80f
    adrp x0, _rush_print_str@GOTPAGE
    ldr x0, [x0, _rush_print_str@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w25, #TY_CLI_PRINTED
    b 81f
80:
    adrp x0, _rush_code_mode_print_str_result@GOTPAGE
    ldr x0, [x0, _rush_code_mode_print_str_result@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w25, #TY_CLI_PRINTED
81:
    // If main tail value is TY_FLOAT, move d0 bits -> x0 (fmov x0, d0 = 0x9E660000)
    cmp w25, #TY_FLOAT
    b.ne 1f
    EMIT 0x9E660000
1:
    // Main epilogue
    bl .Lemit_base_epilogue

    mov x0, x24
    mov x1, #0
    bl .Lpatch_frame

    ldr x0, [x19, #COMP_SESSION]
    cbz x0, 1f
    bl .Lcompile_entries
    cbnz w0, .Lcmp_jit_err
1:
    ldr x0, [x19, #COMP_SESSION]
    cbnz x0, 11f
    ldr x0, [x19, #COMP_DEBUG]
    tbnz x0, #8, 11f
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, .Lcmp_jit_err
    bl .Lcheck_uncalled_fns
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, .Lcmp_jit_err
11:
    // 4. Patch all FnReloc entries
    ldr x2, [x19, #COMP_NRELOCS]
    mov x3, #0
3:
    cmp x3, x2
    b.hs 4f
    mov x4, #COMP_RELOCS_OFF
    add x4, x19, x4
    lsl x5, x3, #5
    add x4, x4, x5
    ldr x0, [x4, #RELOC_PATCH_OFF]
    ldr x6, [x4, #RELOC_SPEC_OFF]
    ldr w7, [x4, #RELOC_KIND_OFF]

    mov x8, #COMP_SPECS_OFF
    add x8, x19, x8
    lsl x9, x6, #5
    add x8, x8, x9
    ldr x1, [x8, #FNSPEC_CODE_OFF]

    // Only main-to-function calls cross the unused gap. AOT lays out
    // both sections contiguously, preserving all intra-section deltas.
    cmp x0, #FN_REGION_START_WORD
    b.hs 30f
    ldr x9, [x19, #COMP_AOT]
    cbz x9, 30f
    ldr x9, [x19, #COMP_MAIN_LEN]
    sub x1, x1, #FN_REGION_START_WORD
    add x1, x1, x9
30:
    cmp w7, #RELOC_BL
    b.ne 31f
    mov w2, #2
    b 32f
31:
    cmp w7, #RELOC_B
    b.ne 310f
    mov w2, #0
    b 32f
310:
    // A distant thunk uses the same branch islands as B.cond.
    cmp w7, #RELOC_ADR_X0
    b.hi .Lcmp_jit_err
    mov w2, #3
32:
    stp x2, x3, [sp, #-16]!
    bl .Lpatch_word
    ldp x2, x3, [sp], #16
    ldr x2, [x19, #COMP_NRELOCS]
    add x3, x3, #1
    b 3b
4:
    // A full island leaves an unresolved address. Never optimize or publish it.
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcmp_jit_err
    bl .Lreduce_recurrences
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcmp_jit_err
#ifndef RUSH_AOT_ONLY
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, .Lcmp_assembly
    // Switch W^X to RX & flush I-cache
    mov w0, #1
    bl _pthread_jit_write_protect_np
    ldr x0, [x19, #COMP_CODE]
    // Flush emitted words only. Nested functions can restore COMP_FN_LEN,
    // so the end of the second range is the high-water mark.
    ldr x1, [x19, #COMP_MAIN_LEN]
    lsl x1, x1, #2
    bl _sys_icache_invalidate
    ldr x1, [x19, #COMP_FN_HIGH]
    subs x1, x1, #FN_REGION_START_WORD
    b.ls .Licache_done
    lsl x1, x1, #2
    ldr x0, [x19, #COMP_CODE]
    mov x2, #FN_REGION_START_WORD
    add x0, x0, x2, lsl #2
    bl _sys_icache_invalidate
.Licache_done:
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 1f
    bl .Ldbg_post_compile
1:
    tst w22, #128
    b.eq 1f
    bl .Lemit_inspect_json
1:
    // Optional --disasm
    tst w22, #1
    b.eq .Lcmp_build_prog

    mov w0, #1
    adrp x1, .Ls_disasm_hdr@PAGE
    add x1, x1, .Ls_disasm_hdr@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    adrp x1, .Ls_disasm_main@PAGE
    add x1, x1, .Ls_disasm_main@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x19, #COMP_CODE]
    ldr x1, [x19, #COMP_MAIN_LEN]
    bl _rush_asm_disasm

    ldr x20, [x19, #COMP_NSPECS]
    mov x21, #0
.Ldis_fn_loop:
    cmp x21, x20
    b.hs .Lcmp_build_prog
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x21, #5
    add x2, x2, x3
    ldr x24, [x2, #FNSPEC_CODE_OFF]
    ldr x26, [x2, #FNSPEC_END_OFF]
    cmp x26, x24
    b.ls .Ldis_fn_next
    ldr w3, [x2, #FNSPEC_FN_OFF]
    mov w0, #1
    adrp x1, .Ls_disasm_fn@PAGE
    add x1, x1, .Ls_disasm_fn@PAGEOFF
    bl _rush_write_cstr
    cmp w3, #0
    b.lt 5f
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x3, #6
    add x4, x4, x5
    mov w0, #1
    ldr x1, [x4, #FNDEF_PTR_OFF]
    ldr w2, [x4, #FNDEF_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    b 6f
5:
    mov w0, #1
    mov x1, x21
    bl _rush_write_u64
6:
    mov w0, #1
    adrp x1, .Ls_disasm_fn_end@PAGE
    add x1, x1, .Ls_disasm_fn_end@PAGEOFF
    bl _rush_write_cstr

    ldr x0, [x19, #COMP_CODE]
    add x0, x0, x24, lsl #2
    sub x1, x26, x24
    bl _rush_asm_disasm
.Ldis_fn_next:
    add x21, x21, #1
    b .Ldis_fn_loop

.Lcmp_build_prog:
    mov x0, #1
    mov x1, #PROG_SIZE
    ldr x2, [x19, #COMP_SESSION]
    cbz x2, 1f
    mov x1, #SESSION_SIZE
1:
    bl _calloc
    cbz x0, .Lcmp_jit_err
    mov x23, x0
    ldr x0, [x19, #COMP_CODE]
    str x0, [x23, #PROG_CODE_OFF]
    uxtw x25, w25
    str x25, [x23, #PROG_RET_TY_OFF]
    ldr x0, [x19, #COMP_MAIN_LEN]
    ldr x1, [x19, #COMP_FN_HIGH]
    sub x1, x1, #FN_REGION_START_WORD
    add x0, x0, x1
    lsl x0, x0, #2
    str x0, [x23, #PROG_BYTES_OFF]
    ldr x0, [x19, #COMP_STR_HEAD]
    str x0, [x23, #PROG_STR_HEAD_OFF]
    ldr x1, [x19, #COMP_USES_RUNTIME]
    cbz x1, 10f
    bl .Lbuild_prog_symtab
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 10f
    tbnz x9, #10, 10f
    mov x0, x23
    bl _rush_dbg_merge_symtab
10:
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    bl .Lsession_init
    b 6f
1:
    // Programs with addressable literals also retain serialized execution.
    ldr x0, [x23, #PROG_STR_HEAD_OFF]
    ldr x1, [x19, #COMP_USES_RUNTIME]
    orr x1, x1, x0
    cmp x1, #0
    cset x1, ne                 // 0 = pure, 1 = runtime or shared strings
    cbz x1, 1f
    ldr x2, [x19, #COMP_NEEDS_GROUP]
    cbnz x2, 1f
    mov x1, #EXEC_SERIAL
1:
    str x1, [x23, #PROG_MODE_OFF]
    cbnz x1, 6f
    bl .Lconstant_result
6:

    // Free toks & comp struct (keep code & str_head owned by RushAsmProg)
    ldr x0, [x19, #COMP_TOKS]
    cbz x0, 7f
    bl _free
7:
    mov x0, x19
    bl .Lcomp_release
    mov x0, x23
    b .Lcmp_ret
#endif
.Lcmp_assembly:
    bl .Laot_output
    mov x23, x0
    ldr x0, [x19, #COMP_STR_HEAD]
    bl .Lfree_str_list
    ldr x0, [x19, #COMP_CODE]
    mov x1, #MAP_JIT_BYTES
    bl _munmap
    ldr x0, [x19, #COMP_TOKS]
    bl _free
    mov x0, x19
    bl .Lcomp_release
    mov x0, x23
    b .Lcmp_ret

// Target of RUSH_STACK_GUARD. Every frame between the faulting routine and
// the driver is dropped at once; none of them owns anything the error exit
// below does not release (string nodes hang off COMP_STR_HEAD, everything
// else lives inside the RushComp), and x19 is the same RushComp throughout.
// The driver gets back the callee-saved registers it had when it armed the
// guard; the two it changes afterwards (x24, x25) are dead on this path.
.Lparse_too_deep:
    RUSH_ERR ERR_NESTING
    add x9, x19, #COMP_ABORT_REGS
    ldp x20, x21, [x9]
    ldp x22, x23, [x9, #16]
    ldp x24, x25, [x9, #32]
    ldp x26, x27, [x9, #48]
    ldr x28, [x9, #64]
    ldr x29, [x19, #COMP_ABORT_FP]
    mov sp, x29
.Lcmp_jit_err:
    bl .Lemit_diagnostic
    // A rejected program must also leave the compiler thread in RX mode.
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, 2f
    mov w0, #1
    bl _pthread_jit_write_protect_np
2:
    ldr x0, [x19, #COMP_STR_HEAD]
    bl .Lfree_str_list
    ldr x0, [x19, #COMP_CODE]
    ldr x9, [x19, #COMP_AOT]
    cbnz x9, 3f
    bl .Ljit_release
    b .Lcmp_cleanup_toks
3:
    mov x1, #MAP_JIT_BYTES
    bl _munmap
.Lcmp_cleanup_toks:
    ldr x0, [x19, #COMP_TOKS]
    cbz x0, .Lcmp_cleanup_comp
    bl _free
.Lcmp_cleanup_comp:
    mov x0, x19
    bl .Lcomp_release
.Lcmp_fail_early:
    mov x0, #0
.Lcmp_ret:
    mov sp, x29
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
