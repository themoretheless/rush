// Rush Native ARM64 Live-Edit Debugger (`--debug` CLI & `--debug-json` NDJSON)
// Zero C runtime dependencies beyond libSystem libc/mmap helpers.
// Supports breakpoints, stepping (s/n/f/c), backtrace (bt), source listing (list),
// live stack local inspection (locals/p), live stack mutation (set),
// live expression evaluation & inline fn hot-patch (eval), and live .r reload (reload).

#include "defs.inc"

#define MAX_DBG_SITES       16384
#define MAX_DBG_LOCALS      65536
#define DBG_STRPOOL_SIZE    262144
#define MAX_DBG_FNS         8192    // = MAX_SPECS: every specialization gets its own slot
#define MAX_DBG_BPS         256
#define MAX_DBG_PROGS       64

// RushDbgSite (48 bytes)
#define DSITE_LINE_OFF      0
#define DSITE_FN_OFF        8
#define DSITE_NLOC_OFF      16
#define DSITE_LOCS_OFF      24
#define DSITE_PC_FLAGS      32  // aligned hook return PC, bit 0 = breakpoint
#define DSITE_GEN_OFF       40
#define DSITE_SIZE          48

// RushDbgLocal (24 bytes)
#define DLOC_NAME_OFF       0
#define DLOC_TY_OFF         8
#define DLOC_SLOT_OFF       16
#define DLOC_SIZE           24

// RushDbgFnMeta (48 bytes)
#define DFMETA_PTR_OFF      0
#define DFMETA_LEN_OFF      8
#define DFMETA_MLO_OFF      16
#define DFMETA_MHI_OFF      24
#define DFMETA_NPARAMS_OFF  32
#define DFMETA_GEN_OFF      40
#define DFMETA_SIZE         48

// LocalEntry & RushAsmProg offsets are defined in defs.inc.

.section __DATA,__bss
.p2align 3
_g_dbg_enabled:       .quad 0
_g_dbg_json:          .quad 0
_g_dbg_flags:         .quad 0
_g_dbg_gen:           .quad 0
_g_dbg_file_path:     .quad 0
_g_dbg_src_ptr:       .quad 0
_g_dbg_src_len:       .quad 0
_g_dbg_step_mode:     .quad 0       // 0=none, 1=step_into, 2=step_over, 3=step_out
_g_dbg_step_fp:       .quad 0
_g_dbg_ever_stopped:  .quad 0
_g_dbg_in_eval:       .quad 0
_g_dbg_lock:          .quad 0

_g_dbg_sites:         .quad 0
_g_dbg_site_cnt:      .quad 0
_g_dbg_locals:        .quad 0
_g_dbg_local_cnt:     .quad 0
_g_dbg_strpool:       .quad 0
_g_dbg_strpool_used:  .quad 0

_g_dbg_bp_cnt:        .quad 0
_g_dbg_bps:           .space (MAX_DBG_BPS * 8)

_g_dbg_fn_cnt:        .quad 0
_g_dbg_fn_ptrs:       .space (MAX_DBG_FNS * 8)
_g_dbg_fn_meta:       .space (MAX_DBG_FNS * DFMETA_SIZE)

_g_dbg_prog_cnt:      .quad 0
_g_dbg_progs:         .space (MAX_DBG_PROGS * 8)

_g_dbg_eval_code:     .quad 0
_g_dbg_eval_ret_ty:   .quad 0

_g_dbg_merged_sym:    .quad 0
_g_dbg_merged_nsym:   .quad 0

.section __TEXT,__cstring,cstring_literals
.align 2
.Lds_main:            .asciz "<main>"
.Lds_entry:           .asciz "entry"
.Lds_step:            .asciz "step"
.Lds_bp:              .asciz "breakpoint"

.Lds_ty_int:          .asciz "int"
.Lds_ty_float:        .asciz "float"
.Lds_ty_str:          .asciz "str"
.Lds_ty_i64_buf:      .asciz "i64_buf"
.Lds_ty_f64_buf:      .asciz "f64_buf"
.Lds_ty_f32_buf:      .asciz "f32_buf"
.Lds_ty_u8_buf:       .asciz "u8_buf"
.Lds_ty_struct:       .asciz "struct"

.Lds_prompt:          .asciz "(rush-dbg) "
.Lds_h_stop0:         .asciz "[rush-dbg] stopped ("
.Lds_h_stop1:         .asciz ") at "
.Lds_h_colon:         .asciz ":"
.Lds_h_nl:            .asciz "\n"
.Lds_h_arrow:         .asciz " -> "
.Lds_h_sp4:           .asciz "    "
.Lds_h_eq:            .asciz " = "
.Lds_h_quote:         .asciz "\""
.Lds_h_buf0:          .asciz "<buf len="
.Lds_h_gt:            .asciz ">"
.Lds_h_struct0:       .asciz "<struct@0x"
.Lds_h_no_locals:     .asciz "  (no locals)\n"
.Lds_h_not_found:     .asciz "[rush-dbg] local not found\n"
.Lds_h_bp_set:        .asciz "[rush-dbg] breakpoint set at line "
.Lds_h_bp_del:        .asciz "[rush-dbg] breakpoint deleted at line "
.Lds_h_bp_miss:       .asciz "[rush-dbg] no breakpoint at line "
.Lds_h_bp_item:       .asciz "  line "
.Lds_h_bp_none:       .asciz "  (no breakpoints)\n"
.Lds_h_bt_frame0:     .asciz "  #0 "
.Lds_h_bt_hash:       .asciz "  #"
.Lds_h_bt_space:      .asciz " "
.Lds_h_bt_line0:      .asciz " (line "
.Lds_h_bt_line1:      .asciz ")"
.Lds_h_bt_0x:         .asciz "0x"
.Lds_h_set_ok:        .asciz "[rush-dbg] set "
.Lds_h_set_bad:       .asciz "[rush-dbg] invalid set value or unsupported type\n"
.Lds_h_reload_none:   .asciz "[rush-dbg] no source file to reload\n"
.Lds_h_reload_err:    .asciz "[rush-dbg] reload failed (kept previous code & state)\n"
.Lds_h_reload_ok0:    .asciz "[rush-dbg] reloaded "
.Lds_h_reload_ok1:    .asciz " function specialization(s) (gen "
.Lds_h_patch_ok:      .asciz "[rush-dbg] patched function "
.Lds_h_eval_res:      .asciz "=> "
.Lds_h_eval_err:      .asciz "[rush-dbg] eval failed\n"
.Lds_h_unknown:       .asciz "[rush-dbg] unknown command (type 'help')\n"
.Lds_h_help:
    .ascii "Commands:\n"
    .ascii "  c / continue        resume until next breakpoint or exit\n"
    .ascii "  s / step            step into next statement\n"
    .ascii "  n / next            step over function calls\n"
    .ascii "  f / finish          step out of current function\n"
    .ascii "  b <line> / d <line> add / remove breakpoint; bl = list\n"
    .ascii "  l / list            show source around current line\n"
    .ascii "  bt / backtrace      show call stack\n"
    .ascii "  locals / p <name>   inspect variables\n"
    .ascii "  set <name> = <val>  modify int/float/bool in live stack frame\n"
    .ascii "  eval <expr>         evaluate Rush expression in live frame\n"
    .ascii "  eval fn <name>(...) hot-patch function implementation live\n"
    .ascii "  reload              reload modified .r file from disk live\n"
    .asciz "  q / quit            exit process\n"

// JSON templates
.Lds_j_stop0:         .asciz "{\"event\":\"stopped\",\"reason\":\""
.Lds_j_stop1:         .asciz "\",\"line\":"
.Lds_j_fn:            .asciz ",\"fn\":\""
.Lds_j_gen:           .asciz ",\"gen\":"
.Lds_j_locals_arr:    .asciz ",\"locals\":["
.Lds_j_end_arr:       .asciz "]}\n"
.Lds_j_end_obj:       .asciz "}\n"
.Lds_j_loc0:          .asciz "{\"name\":\""
.Lds_j_ty:            .asciz "\",\"type\":\""
.Lds_j_val:           .asciz "\",\"value\":"
.Lds_j_rbr:           .asciz "}"
.Lds_j_comma:         .asciz ","
.Lds_j_null:          .asciz "null"
.Lds_j_locals_ev:     .asciz "{\"event\":\"locals\",\"locals\":["
.Lds_j_print_ev:      .asciz "{\"event\":\"print\",\"name\":\""
.Lds_j_set_ev:        .asciz "{\"event\":\"set\",\"name\":\""
.Lds_j_eval_ev:       .asciz "{\"event\":\"eval\",\"type\":\""
.Lds_j_eval_v:        .asciz "\",\"value\":"
.Lds_j_bp_ev:         .asciz "{\"event\":\"breakpoint\",\"action\":\"set\",\"line\":"
.Lds_j_bp_del_ev:     .asciz "{\"event\":\"breakpoint\",\"action\":\"deleted\",\"line\":"
.Lds_j_bp_list_ev:    .asciz "{\"event\":\"breakpoints\",\"lines\":["
.Lds_j_bt_ev:         .asciz "{\"event\":\"backtrace\",\"frames\":["
.Lds_j_bt_f0:         .asciz "{\"fn\":\""
.Lds_j_bt_f1:         .asciz "\",\"line\":"
.Lds_j_bt_pc0:        .asciz "{\"pc\":\"0x"
.Lds_j_bt_pc1:        .asciz "\"}"
.Lds_j_reload_ev:     .asciz "{\"event\":\"reloaded\",\"functions\":"
.Lds_j_patch_ev:      .asciz "{\"event\":\"patched\",\"fn\":\""
.Lds_j_err0:          .asciz "{\"event\":\"error\",\"message\":\""
.Lds_j_err_q:         .asciz "\"}\n"
.Lds_j_exit_ev:       .asciz "{\"event\":\"exited\"}\n"

// JSON keys
.Lds_jk_cmd:          .asciz "cmd"
.Lds_jk_line:         .asciz "line"
.Lds_jk_name:         .asciz "name"
.Lds_jk_value:        .asciz "value"
.Lds_jk_code:         .asciz "code"

// Eval wrapper strings
.Lds_eval_hdr:        .asciz "\nfn __rush_dbg_eval__("
.Lds_eval_mid:        .asciz ") {\nreturn ("
.Lds_eval_call0:      .asciz ")\n}\n__rush_dbg_eval__("
.Lds_eval_call1:      .asciz ")\n"
.Lds_eval_comma:      .asciz ", "
.Lds_dummy_int:       .asciz "0"
.Lds_dummy_float:     .asciz "0.0"
.Lds_dummy_str:       .asciz "\"\""
.Lds_dummy_i64_buf:   .asciz "i64_buf(0)"
.Lds_dummy_f64_buf:   .asciz "f64_buf(0)"
.Lds_dummy_f32_buf:   .asciz "f32_buf(0)"
.Lds_dummy_u8_buf:    .asciz "u8_buf(0)"
.Lds_true:            .asciz "true"
.Lds_false:           .asciz "false"
.Lds_kw_fn:           .asciz "fn"
.Lds_kw_async:        .asciz "async"
.Lds_kw_struct:       .asciz "struct"
.Lds_kw_readonly:     .asciz "readonly"
.Lds_kw_enum:         .asciz "enum"
.Lds_cmd_continue:    .asciz "continue"
.Lds_cmd_step:        .asciz "step"
.Lds_cmd_next:        .asciz "next"
.Lds_cmd_finish:      .asciz "finish"
.Lds_cmd_break:       .asciz "break"
.Lds_cmd_delete:      .asciz "delete"
.Lds_cmd_bps:         .asciz "breakpoints"
.Lds_cmd_bt:          .asciz "backtrace"
.Lds_cmd_list:        .asciz "list"
.Lds_cmd_locals:      .asciz "locals"
.Lds_cmd_print:       .asciz "print"
.Lds_cmd_set:         .asciz "set"
.Lds_cmd_eval:        .asciz "eval"
.Lds_cmd_reload:      .asciz "reload"
.Lds_cmd_help:        .asciz "help"
.Lds_cmd_quit:        .asciz "quit"
.Lds_err_not_found:   .asciz "local not found"
.Lds_err_bad_val:     .asciz "invalid value or unsupported type for set"
.Lds_err_no_file:     .asciz "no source file to reload"
.Lds_err_reload:      .asciz "reload compilation failed"
.Lds_err_eval:        .asciz "eval failed"
.Lds_err_unknown:     .asciz "unknown command"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// =========================================================================
// Registration & Lifecycle API (called from main.S / jit_compiler.S)
// =========================================================================

// void _rush_dbg_init(const char *x0_file_path, const char *x1_src_ptr, size_t x2_src_len, uint32_t w3_flags)
.globl _rush_dbg_init
_rush_dbg_init:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    mov x19, x0                 // file_path
    mov x20, x1                 // src_ptr
    mov x21, x2                 // src_len
    mov w22, w3                 // flags

    adrp x9, _g_dbg_enabled@PAGE
    mov x10, #1
    str x10, [x9, _g_dbg_enabled@PAGEOFF]
    adrp x9, _g_dbg_json@PAGE
    ubfx w10, w22, #9, #1
    str x10, [x9, _g_dbg_json@PAGEOFF]
    adrp x9, _g_dbg_flags@PAGE
    uxtw x10, w22
    str x10, [x9, _g_dbg_flags@PAGEOFF]
    adrp x9, _g_dbg_gen@PAGE
    str xzr, [x9, _g_dbg_gen@PAGEOFF]
    adrp x9, _g_dbg_step_mode@PAGE
    mov x10, #1                 // pause on entry
    str x10, [x9, _g_dbg_step_mode@PAGEOFF]
    adrp x9, _g_dbg_step_fp@PAGE
    str xzr, [x9, _g_dbg_step_fp@PAGEOFF]
    adrp x9, _g_dbg_ever_stopped@PAGE
    str xzr, [x9, _g_dbg_ever_stopped@PAGEOFF]
    adrp x9, _g_dbg_in_eval@PAGE
    str xzr, [x9, _g_dbg_in_eval@PAGEOFF]
    adrp x9, _g_dbg_lock@PAGE
    str xzr, [x9, _g_dbg_lock@PAGEOFF]
    adrp x9, _g_dbg_site_cnt@PAGE
    str xzr, [x9, _g_dbg_site_cnt@PAGEOFF]
    adrp x9, _g_dbg_local_cnt@PAGE
    str xzr, [x9, _g_dbg_local_cnt@PAGEOFF]
    adrp x9, _g_dbg_strpool_used@PAGE
    str xzr, [x9, _g_dbg_strpool_used@PAGEOFF]
    adrp x9, _g_dbg_bp_cnt@PAGE
    str xzr, [x9, _g_dbg_bp_cnt@PAGEOFF]
    adrp x9, _g_dbg_fn_cnt@PAGE
    str xzr, [x9, _g_dbg_fn_cnt@PAGEOFF]
    adrp x9, _g_dbg_prog_cnt@PAGE
    str xzr, [x9, _g_dbg_prog_cnt@PAGEOFF]
    adrp x9, _g_dbg_merged_sym@PAGE
    str xzr, [x9, _g_dbg_merged_sym@PAGEOFF]
    adrp x9, _g_dbg_merged_nsym@PAGE
    str xzr, [x9, _g_dbg_merged_nsym@PAGEOFF]

    // Clear _g_dbg_fn_ptrs
    adrp x0, _g_dbg_fn_ptrs@PAGE
    add x0, x0, _g_dbg_fn_ptrs@PAGEOFF
    mov x1, #(MAX_DBG_FNS * 8)
    bl _bzero

    // Allocate pools
    mov x0, #MAX_DBG_SITES
    mov x1, #DSITE_SIZE
    bl _calloc
    adrp x9, _g_dbg_sites@PAGE
    str x0, [x9, _g_dbg_sites@PAGEOFF]

    mov x0, #MAX_DBG_LOCALS
    mov x1, #DLOC_SIZE
    bl _calloc
    adrp x9, _g_dbg_locals@PAGE
    str x0, [x9, _g_dbg_locals@PAGEOFF]

    mov x0, #DBG_STRPOOL_SIZE
    bl _malloc
    adrp x9, _g_dbg_strpool@PAGE
    str x0, [x9, _g_dbg_strpool@PAGEOFF]

    // Duplicate file path
    adrp x9, _g_dbg_file_path@PAGE
    str xzr, [x9, _g_dbg_file_path@PAGEOFF]
    cbz x19, 1f
    mov x0, x19
    bl _strdup
    adrp x9, _g_dbg_file_path@PAGE
    str x0, [x9, _g_dbg_file_path@PAGEOFF]
1:
    // Duplicate source buffer (NUL-terminated)
    add x0, x21, #1
    bl _malloc
    cbz x0, 2f
    mov x19, x0
    cbz x20, 3f
    cbz x21, 3f
    mov x1, x20
    mov x2, x21
    bl _memcpy
3:
    strb wzr, [x19, x21]
    adrp x9, _g_dbg_src_ptr@PAGE
    str x19, [x9, _g_dbg_src_ptr@PAGEOFF]
    adrp x9, _g_dbg_src_len@PAGE
    str x21, [x9, _g_dbg_src_len@PAGEOFF]
2:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void _rush_dbg_finish(void)
.globl _rush_dbg_finish
_rush_dbg_finish:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    adrp x9, _g_dbg_enabled@PAGE
    ldr x10, [x9, _g_dbg_enabled@PAGEOFF]
    cbz x10, .Ldf_ret

    adrp x9, _g_dbg_json@PAGE
    ldr x10, [x9, _g_dbg_json@PAGEOFF]
    cbz x10, 1f
    mov w0, #1
    adrp x1, .Lds_j_exit_ev@PAGE
    add x1, x1, .Lds_j_exit_ev@PAGEOFF
    bl _rush_write_cstr
1:
    // Clear active symtab pointer before freeing merged symtab
    mov x0, #0
    mov x1, #0
    bl _rush_symtab_set

    adrp x9, _g_dbg_merged_sym@PAGE
    ldr x0, [x9, _g_dbg_merged_sym@PAGEOFF]
    cbz x0, 2f
    bl _free
    adrp x9, _g_dbg_merged_sym@PAGE
    str xzr, [x9, _g_dbg_merged_sym@PAGEOFF]
2:
    // Free retained RushAsmProgs from reloads / eval fn patches
    adrp x9, _g_dbg_prog_cnt@PAGE
    ldr x19, [x9, _g_dbg_prog_cnt@PAGEOFF]
    adrp x20, _g_dbg_progs@PAGE
    add x20, x20, _g_dbg_progs@PAGEOFF
3:
    cbz x19, 4f
    sub x19, x19, #1
    ldr x0, [x20, x19, lsl #3]
    bl _rush_asm_free
    b 3b
4:
    adrp x9, _g_dbg_sites@PAGE
    ldr x0, [x9, _g_dbg_sites@PAGEOFF]
    cbz x0, 5f
    bl _free
    adrp x9, _g_dbg_sites@PAGE
    str xzr, [x9, _g_dbg_sites@PAGEOFF]
5:
    adrp x9, _g_dbg_locals@PAGE
    ldr x0, [x9, _g_dbg_locals@PAGEOFF]
    cbz x0, 6f
    bl _free
    adrp x9, _g_dbg_locals@PAGE
    str xzr, [x9, _g_dbg_locals@PAGEOFF]
6:
    adrp x9, _g_dbg_strpool@PAGE
    ldr x0, [x9, _g_dbg_strpool@PAGEOFF]
    cbz x0, 7f
    bl _free
    adrp x9, _g_dbg_strpool@PAGE
    str xzr, [x9, _g_dbg_strpool@PAGEOFF]
7:
    adrp x9, _g_dbg_file_path@PAGE
    ldr x0, [x9, _g_dbg_file_path@PAGEOFF]
    cbz x0, 8f
    bl _free
    adrp x9, _g_dbg_file_path@PAGE
    str xzr, [x9, _g_dbg_file_path@PAGEOFF]
8:
    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x0, [x9, _g_dbg_src_ptr@PAGEOFF]
    cbz x0, 9f
    bl _free
    adrp x9, _g_dbg_src_ptr@PAGE
    str xzr, [x9, _g_dbg_src_ptr@PAGEOFF]
9:
    adrp x9, _g_dbg_enabled@PAGE
    str xzr, [x9, _g_dbg_enabled@PAGEOFF]
.Ldf_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Copy string (x0_ptr, x1_len) NUL-terminated into strpool; returns cstr ptr (or fallback "<main>")
.Ldbg_intern_str:
    cbz x0, 9f
    adrp x9, _g_dbg_strpool@PAGE
    ldr x9, [x9, _g_dbg_strpool@PAGEOFF]
    cbz x9, 9f
    adrp x10, _g_dbg_strpool_used@PAGE
    ldr x11, [x10, _g_dbg_strpool_used@PAGEOFF]
    add x12, x11, x1
    add x12, x12, #1
    mov x13, #DBG_STRPOOL_SIZE
    cmp x12, x13
    b.hi 9f
    add x14, x9, x11
    str x12, [x10, _g_dbg_strpool_used@PAGEOFF]
    mov x15, #0
1:
    cmp x15, x1
    b.hs 2f
    ldrb w16, [x0, x15]
    strb w16, [x14, x15]
    add x15, x15, #1
    b 1b
2:
    strb wzr, [x14, x1]
    mov x0, x14
    ret
9:
    adrp x0, .Lds_main@PAGE
    add x0, x0, .Lds_main@PAGEOFF
    ret

// uint64_t _rush_dbg_add_site(u64 line, ptr fn_name, u64 fn_len, LocalEntry* scope, u64 scope_n, u64 flags)
.globl _rush_dbg_add_site
_rush_dbg_add_site:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    mov x19, x0                 // line
    mov x20, x1                 // fn_name
    mov x21, x2                 // fn_len
    mov x22, x3                 // scope_ptr
    mov x23, x4                 // scope_n
    mov x24, x5                 // flags

    adrp x9, _g_dbg_site_cnt@PAGE
    ldr x25, [x9, _g_dbg_site_cnt@PAGEOFF]
    cmp x25, #MAX_DBG_SITES
    b.lo 1f
    mov x0, #-1                 // table full: no id, never another site's
    b .Ldas_ret
1:
    add x10, x25, #1
    str x10, [x9, _g_dbg_site_cnt@PAGEOFF]
    adrp x9, _g_dbg_sites@PAGE
    ldr x9, [x9, _g_dbg_sites@PAGEOFF]
    mov x10, #DSITE_SIZE
    madd x26, x25, x10, x9      // site*

    str x19, [x26, #DSITE_LINE_OFF]
    str x24, [x26, #DSITE_PC_FLAGS]
    adrp x9, _g_dbg_gen@PAGE
    ldr x9, [x9, _g_dbg_gen@PAGEOFF]
    str x9, [x26, #DSITE_GEN_OFF]

    mov x0, x20
    mov x1, x21
    bl .Ldbg_intern_str
    str x0, [x26, #DSITE_FN_OFF]

    // Snapshot active named locals
    adrp x9, _g_dbg_local_cnt@PAGE
    ldr x19, [x9, _g_dbg_local_cnt@PAGEOFF]
    adrp x9, _g_dbg_locals@PAGE
    ldr x20, [x9, _g_dbg_locals@PAGEOFF]
    mov x10, #DLOC_SIZE
    madd x21, x19, x10, x20     // site->locals_ptr
    str x21, [x26, #DSITE_LOCS_OFF]
    mov x24, #0                 // copied count
    mov x11, #0                 // i
2:
    cmp x11, x23
    b.hs 4f
    cmp x19, #MAX_DBG_LOCALS
    b.hs 4f
    lsl x12, x11, #5            // i * LOC_SIZE(32)
    add x12, x22, x12
    ldr x13, [x12, #0]          // LOC_HASH_OFF
    cbz x13, 3f
    ldr w14, [x12, #LOC_LEN_OFF]
    cbz w14, 3f

    stp x11, x12, [sp, #-16]!
    ldr x0, [x12, #LOC_PTR_OFF]
    uxtw x1, w14
    bl .Ldbg_intern_str
    ldp x11, x12, [sp], #16

    mov x15, #DLOC_SIZE
    madd x16, x19, x15, x20
    str x0, [x16, #DLOC_NAME_OFF]
    ldr w14, [x12, #LOC_TY_OFF]
    uxtw x14, w14
    str x14, [x16, #DLOC_TY_OFF]
    ldr w14, [x12, #LOC_SLOT_OFF]
    uxtw x14, w14
    str x14, [x16, #DLOC_SLOT_OFF]

    add x19, x19, #1
    add x24, x24, #1
3:
    add x11, x11, #1
    b 2b
4:
    adrp x9, _g_dbg_local_cnt@PAGE
    str x19, [x9, _g_dbg_local_cnt@PAGEOFF]
    str x24, [x26, #DSITE_NLOC_OFF]
    mov x0, x25
.Ldas_ret:
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// void **_rush_dbg_intern_fn(const char *x0_name, u64 x1_len, u64 x2_mlo, u64 x3_mhi, u64 x4_nparams)
.globl _rush_dbg_intern_fn
_rush_dbg_intern_fn:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]

    mov x19, x0                 // name
    mov x20, x1                 // len
    mov x21, x2                 // mlo
    mov x22, x3                 // mhi
    mov x23, x4                 // nparams

    adrp x9, _g_dbg_fn_cnt@PAGE
    ldr x24, [x9, _g_dbg_fn_cnt@PAGEOFF]
    mov x15, #0
.Ldif_loop:
    cmp x15, x24
    b.hs .Ldif_new
    adrp x9, _g_dbg_fn_meta@PAGE
    add x9, x9, _g_dbg_fn_meta@PAGEOFF
    mov x10, #DFMETA_SIZE
    madd x11, x15, x10, x9
    ldr x12, [x11, #DFMETA_LEN_OFF]
    cmp x12, x20
    b.ne .Ldif_next
    ldr x12, [x11, #DFMETA_MLO_OFF]
    cmp x12, x21
    b.ne .Ldif_next
    ldr x12, [x11, #DFMETA_MHI_OFF]
    cmp x12, x22
    b.ne .Ldif_next
    ldr x0, [x11, #DFMETA_PTR_OFF]
    mov x1, x19
    mov x2, x20
    stp x15, xzr, [sp, #-16]!
    bl _memcmp
    ldp x15, xzr, [sp], #16
    cbnz w0, .Ldif_next
    adrp x9, _g_dbg_fn_ptrs@PAGE
    add x9, x9, _g_dbg_fn_ptrs@PAGEOFF
    add x0, x9, x15, lsl #3
    b .Ldif_ret
.Ldif_next:
    add x15, x15, #1
    b .Ldif_loop

.Ldif_new:
    cmp x24, #MAX_DBG_FNS
    b.lo 1f
    mov x0, #0                  // table full: no slot, never another function's
    b .Ldif_ret
1:
    mov x0, x19
    mov x1, x20
    bl .Ldbg_intern_str
    mov x19, x0

    adrp x9, _g_dbg_fn_cnt@PAGE
    add x10, x24, #1
    str x10, [x9, _g_dbg_fn_cnt@PAGEOFF]
    adrp x9, _g_dbg_fn_meta@PAGE
    add x9, x9, _g_dbg_fn_meta@PAGEOFF
    mov x10, #DFMETA_SIZE
    madd x11, x24, x10, x9
    str x19, [x11, #DFMETA_PTR_OFF]
    str x20, [x11, #DFMETA_LEN_OFF]
    str x21, [x11, #DFMETA_MLO_OFF]
    str x22, [x11, #DFMETA_MHI_OFF]
    str x23, [x11, #DFMETA_NPARAMS_OFF]
    str xzr, [x11, #DFMETA_GEN_OFF]

    adrp x9, _g_dbg_fn_ptrs@PAGE
    add x9, x9, _g_dbg_fn_ptrs@PAGEOFF
    add x0, x9, x24, lsl #3
.Ldif_ret:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// int _rush_dbg_publish_fn(const char *x0_name, u64 x1_len, u64 x2_mlo, u64 x3_mhi, void *x4_code)
.globl _rush_dbg_publish_fn
_rush_dbg_publish_fn:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x4                 // code_addr
    mov x4, #0
    bl _rush_dbg_intern_fn
    cbz x0, 1f
    stlr x19, [x0]
    adrp x9, _g_dbg_fn_ptrs@PAGE
    add x9, x9, _g_dbg_fn_ptrs@PAGEOFF
    sub x10, x0, x9
    lsr x10, x10, #3
    adrp x11, _g_dbg_fn_meta@PAGE
    add x11, x11, _g_dbg_fn_meta@PAGEOFF
    mov x12, #DFMETA_SIZE
    madd x11, x10, x12, x11
    adrp x13, _g_dbg_gen@PAGE
    ldr x13, [x13, _g_dbg_gen@PAGEOFF]
    str x13, [x11, #DFMETA_GEN_OFF]
    mov w0, #1
1:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_dbg_set_eval_target(void *x0_code, u64 x1_ret_ty)
.globl _rush_dbg_set_eval_target
_rush_dbg_set_eval_target:
    adrp x9, _g_dbg_eval_code@PAGE
    str x0, [x9, _g_dbg_eval_code@PAGEOFF]
    adrp x9, _g_dbg_eval_ret_ty@PAGE
    str x1, [x9, _g_dbg_eval_ret_ty@PAGEOFF]
    ret

// void _rush_dbg_merge_symtab(RushAsmProg *x0_prog)
.globl _rush_dbg_merge_symtab
_rush_dbg_merge_symtab:
    cbz x0, .Ldms_ret
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    ldr x19, [x0, #PROG_SYMTAB_OFF]
    ldr x20, [x0, #PROG_NSYMS_OFF]
    cbz x19, .Ldms_done
    cbz x20, .Ldms_done

    adrp x9, _g_dbg_merged_nsym@PAGE
    ldr x21, [x9, _g_dbg_merged_nsym@PAGEOFF]
    add x22, x21, x20
    adrp x9, _g_dbg_merged_sym@PAGE
    ldr x0, [x9, _g_dbg_merged_sym@PAGEOFF]
    lsl x1, x22, #5             // total * 32B
    bl _realloc
    cbz x0, .Ldms_done
    adrp x9, _g_dbg_merged_sym@PAGE
    str x0, [x9, _g_dbg_merged_sym@PAGEOFF]
    adrp x9, _g_dbg_merged_nsym@PAGE
    str x22, [x9, _g_dbg_merged_nsym@PAGEOFF]

    add x0, x0, x21, lsl #5
    mov x1, x19
    lsl x2, x20, #5
    bl _memcpy

    adrp x9, _g_dbg_merged_sym@PAGE
    ldr x0, [x9, _g_dbg_merged_sym@PAGEOFF]
    mov x1, x22
    bl _rush_symtab_set
.Ldms_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
.Ldms_ret:
    ret

// =========================================================================
// Formatting & Lookup Helpers
// =========================================================================

// Write JSON-escaped bytes (x0_ptr, x1_len) to stdout (fd 1)
.Ldbg_write_json_str:
    mov x2, x1
    mov x1, x0
    mov w0, #1
    b _rush_write_json_str

// const char *type_name(w0_ty)
.Ldbg_type_name:
    bic w0, w0, #TY_CONST
    cmp w0, #TY_FLOAT
    b.ne 1f
    adrp x0, .Lds_ty_float@PAGE
    add x0, x0, .Lds_ty_float@PAGEOFF
    ret
1:
    cmp w0, #TY_STR
    b.ne 2f
    adrp x0, .Lds_ty_str@PAGE
    add x0, x0, .Lds_ty_str@PAGEOFF
    ret
2:
    cmp w0, #TY_I64_BUF
    b.ne 3f
    adrp x0, .Lds_ty_i64_buf@PAGE
    add x0, x0, .Lds_ty_i64_buf@PAGEOFF
    ret
3:
    cmp w0, #TY_F64_BUF
    b.ne 35f
    adrp x0, .Lds_ty_f64_buf@PAGE
    add x0, x0, .Lds_ty_f64_buf@PAGEOFF
    ret
35:
    cmp w0, #TY_F32_BUF
    b.ne 4f
    adrp x0, .Lds_ty_f32_buf@PAGE
    add x0, x0, .Lds_ty_f32_buf@PAGEOFF
    ret
4:
    cmp w0, #TY_U8_BUF
    b.ne 5f
    adrp x0, .Lds_ty_u8_buf@PAGE
    add x0, x0, .Lds_ty_u8_buf@PAGEOFF
    ret
5:
    cmp w0, #TY_STRUCT_BASE
    b.lo 6f
    adrp x0, .Lds_ty_struct@PAGE
    add x0, x0, .Lds_ty_struct@PAGEOFF
    ret
6:
    adrp x0, .Lds_ty_int@PAGE
    add x0, x0, .Lds_ty_int@PAGEOFF
    ret

// Write formatted value to stdout: w0=ty, x1=raw_bits, w2=is_json
.Ldbg_write_val:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]

    bic w19, w0, #TY_CONST
    mov x20, x1
    mov w21, w2

    cmp w19, #TY_FLOAT
    b.ne 1f
    fmov d0, x20
    mov w0, #1
    bl _rush_write_f64
    b .Ldwv_ret
1:
    cmp w19, #TY_STR
    b.ne 2f
    cbnz x20, 11f
    mov w0, #1
    adrp x1, .Lds_j_null@PAGE
    add x1, x1, .Lds_j_null@PAGEOFF
    cbnz w21, 10f
    adrp x1, .Lds_dummy_str@PAGE
    add x1, x1, .Lds_dummy_str@PAGEOFF
10:
    bl _rush_write_cstr
    b .Ldwv_ret
11:
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    ldr x1, [x20, #STR_LEN_OFF]
    add x0, x20, #STR_DATA_OFF
    cbz w21, 12f
    bl .Ldbg_write_json_str
    b 13f
12:
    mov x2, x1
    mov x1, x0
    mov w0, #1
    bl _rush_write_buf
13:
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    b .Ldwv_ret
2:
    cmp w19, #TY_I64_BUF
    b.eq 20f
    cmp w19, #TY_F64_BUF
    b.eq 20f
    cmp w19, #TY_F32_BUF
    b.eq 20f
    cmp w19, #TY_U8_BUF
    b.ne 3f
20:
    cbnz w21, 21f
    mov w0, #1
    adrp x1, .Lds_h_buf0@PAGE
    add x1, x1, .Lds_h_buf0@PAGEOFF
    bl _rush_write_cstr
    mov x1, #0
    cbz x20, 22f
    ldr x1, [x20, #BUF_LEN_OFF]
22:
    mov w0, #1
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_gt@PAGE
    add x1, x1, .Lds_h_gt@PAGEOFF
    bl _rush_write_cstr
    b .Ldwv_ret
21:
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    adrp x1, .Lds_h_buf0@PAGE
    add x1, x1, .Lds_h_buf0@PAGEOFF
    mov w0, #1
    bl _rush_write_cstr
    mov x1, #0
    cbz x20, 23f
    ldr x1, [x20, #BUF_LEN_OFF]
23:
    mov w0, #1
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_gt@PAGE
    add x1, x1, .Lds_h_gt@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    b .Ldwv_ret
3:
    cmp w19, #TY_STRUCT_BASE
    b.lo 4f
    cbz w21, 31f
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
31:
    mov w0, #1
    adrp x1, .Lds_h_struct0@PAGE
    add x1, x1, .Lds_h_struct0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    lsr x1, x20, #32
    bl _rush_write_hex32
    mov w0, #1
    mov w1, w20
    bl _rush_write_hex32
    mov w0, #1
    adrp x1, .Lds_h_gt@PAGE
    add x1, x1, .Lds_h_gt@PAGEOFF
    bl _rush_write_cstr
    cbz w21, .Ldwv_ret
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    b .Ldwv_ret
4:
    // TY_INT (and bool/default)
    mov w0, #1
    mov x1, x20
    bl _rush_write_i64
.Ldwv_ret:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Print 1-based line x0_line from _g_dbg_src_ptr, with w1_is_cur marker (for list/stop)
.Ldbg_print_src_line:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]

    mov x19, x0                 // target line
    mov w20, w1                 // is_cur
    cbz x19, .Ldpsl_ret
    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x9, [x9, _g_dbg_src_ptr@PAGEOFF]
    adrp x10, _g_dbg_src_len@PAGE
    ldr x10, [x10, _g_dbg_src_len@PAGEOFF]
    cbz x9, .Ldpsl_ret
    add x10, x9, x10            // end
    mov x11, #1                 // cur_line
1:
    cmp x11, x19
    b.eq 2f
    cmp x9, x10
    b.hs .Ldpsl_ret
    ldrb w12, [x9], #1
    cmp w12, #10
    b.ne 1b
    add x11, x11, #1
    b 1b
2:
    mov x21, x9                 // line start
3:
    cmp x9, x10
    b.hs 4f
    ldrb w12, [x9]
    cmp w12, #10
    b.eq 4f
    add x9, x9, #1
    b 3b
4:
    sub x10, x9, x21            // line len
    stp x10, xzr, [sp, #-16]!
    mov w0, #1
    adrp x1, .Lds_h_arrow@PAGE
    add x1, x1, .Lds_h_arrow@PAGEOFF
    cbnz w20, 5f
    adrp x1, .Lds_h_sp4@PAGE
    add x1, x1, .Lds_h_sp4@PAGEOFF
5:
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x19
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_colon@PAGE
    add x1, x1, .Lds_h_colon@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_bt_space@PAGE
    add x1, x1, .Lds_h_bt_space@PAGEOFF
    bl _rush_write_cstr
    ldp x2, xzr, [sp], #16
    mov w0, #1
    mov x1, x21
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
.Ldpsl_ret:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Find RushDbgLocal* in site (x0) matching name (x1_ptr, x2_len); returns ptr or 0
.Ldbg_find_local:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    ldr x19, [x0, #DSITE_LOCS_OFF]
    ldr x20, [x0, #DSITE_NLOC_OFF]
    mov x21, x1                 // target ptr
    mov x22, x2                 // target len
1:
    cbz x20, 3f
    sub x20, x20, #1
    mov x9, #DLOC_SIZE
    madd x23, x20, x9, x19
    ldr x0, [x23, #DLOC_NAME_OFF]
    bl _strlen
    cmp x0, x22
    b.ne 1b
    ldr x0, [x23, #DLOC_NAME_OFF]
    mov x1, x21
    mov x2, x22
    bl _memcmp
    cbnz w0, 1b
    mov x0, x23
    b 4f
3:
    mov x0, #0
4:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Breakpoint helpers
.Ldbg_has_bp:
    adrp x9, _g_dbg_bp_cnt@PAGE
    ldr x10, [x9, _g_dbg_bp_cnt@PAGEOFF]
    adrp x11, _g_dbg_bps@PAGE
    add x11, x11, _g_dbg_bps@PAGEOFF
1:
    cbz x10, 2f
    sub x10, x10, #1
    ldr x12, [x11, x10, lsl #3]
    cmp x12, x0
    b.ne 1b
    mov w0, #1
    ret
2:
    mov w0, #0
    ret

.Ldbg_add_bp:
    cbz x0, 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x0, xzr, [sp, #-16]!
    bl .Ldbg_has_bp
    ldp x1, xzr, [sp], #16
    cbnz w0, 8f
    adrp x9, _g_dbg_bp_cnt@PAGE
    ldr x10, [x9, _g_dbg_bp_cnt@PAGEOFF]
    cmp x10, #MAX_DBG_BPS
    b.hs 8f
    adrp x11, _g_dbg_bps@PAGE
    add x11, x11, _g_dbg_bps@PAGEOFF
    str x1, [x11, x10, lsl #3]
    add x10, x10, #1
    str x10, [x9, _g_dbg_bp_cnt@PAGEOFF]
8:
    ldp x29, x30, [sp], #16
9:
    ret

.Ldbg_del_bp:
    adrp x9, _g_dbg_bp_cnt@PAGE
    ldr x10, [x9, _g_dbg_bp_cnt@PAGEOFF]
    adrp x11, _g_dbg_bps@PAGE
    add x11, x11, _g_dbg_bps@PAGEOFF
    mov x12, #0
1:
    cmp x12, x10
    b.hs 3f
    ldr x13, [x11, x12, lsl #3]
    cmp x13, x0
    b.ne 2f
    sub x10, x10, #1
    str x10, [x9, _g_dbg_bp_cnt@PAGEOFF]
    ldr x14, [x11, x10, lsl #3]
    str x14, [x11, x12, lsl #3]
    mov w0, #1
    ret
2:
    add x12, x12, #1
    b 1b
3:
    mov w0, #0
    ret

// Emit locals JSON array body (`{"name":...},...`) for x0=site, x1=fp
.Ldbg_emit_locals_json_items:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    mov x19, x1                 // fp
    ldr x20, [x0, #DSITE_LOCS_OFF]
    ldr x21, [x0, #DSITE_NLOC_OFF]
    mov x22, #0
1:
    cmp x22, x21
    b.hs 9f
    cbz x22, 2f
    mov w0, #1
    adrp x1, .Lds_j_comma@PAGE
    add x1, x1, .Lds_j_comma@PAGEOFF
    bl _rush_write_cstr
2:
    mov x9, #DLOC_SIZE
    madd x23, x22, x9, x20
    mov w0, #1
    adrp x1, .Lds_j_loc0@PAGE
    add x1, x1, .Lds_j_loc0@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x23, #DLOC_NAME_OFF]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_j_ty@PAGE
    add x1, x1, .Lds_j_ty@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x23, #DLOC_TY_OFF]
    bl .Ldbg_type_name
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_val@PAGE
    add x1, x1, .Lds_j_val@PAGEOFF
    bl _rush_write_cstr
    ldr x9, [x23, #DLOC_SLOT_OFF]
    add x9, x9, #1
    lsl x9, x9, #3
    neg x9, x9
    ldr x1, [x19, x9]
    ldr x0, [x23, #DLOC_TY_OFF]
    mov w2, #1
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_j_rbr@PAGE
    add x1, x1, .Lds_j_rbr@PAGEOFF
    bl _rush_write_cstr
    add x22, x22, #1
    b 1b
9:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Emit locals (human or JSON) for x0=site, x1=fp
.Ldbg_cmd_locals:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    mov x19, x0                 // site
    mov x20, x1                 // fp
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, .Ldcl_human

    mov w0, #1
    adrp x1, .Lds_j_locals_ev@PAGE
    add x1, x1, .Lds_j_locals_ev@PAGEOFF
    bl _rush_write_cstr
    mov x0, x19
    mov x1, x20
    bl .Ldbg_emit_locals_json_items
    mov w0, #1
    adrp x1, .Lds_j_end_arr@PAGE
    add x1, x1, .Lds_j_end_arr@PAGEOFF
    bl _rush_write_cstr
    b .Ldcl_ret

.Ldcl_human:
    ldr x21, [x19, #DSITE_NLOC_OFF]
    cbnz x21, 1f
    mov w0, #1
    adrp x1, .Lds_h_no_locals@PAGE
    add x1, x1, .Lds_h_no_locals@PAGEOFF
    bl _rush_write_cstr
    b .Ldcl_ret
1:
    ldr x22, [x19, #DSITE_LOCS_OFF]
    mov x23, #0
2:
    cmp x23, x21
    b.hs .Ldcl_ret
    mov x9, #DLOC_SIZE
    madd x19, x23, x9, x22
    mov w0, #1
    adrp x1, .Lds_h_bt_space@PAGE
    add x1, x1, .Lds_h_bt_space@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_bt_space@PAGE
    add x1, x1, .Lds_h_bt_space@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DLOC_NAME_OFF]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_colon@PAGE
    add x1, x1, .Lds_h_colon@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_bt_space@PAGE
    add x1, x1, .Lds_h_bt_space@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x19, #DLOC_TY_OFF]
    bl .Ldbg_type_name
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_eq@PAGE
    add x1, x1, .Lds_h_eq@PAGEOFF
    bl _rush_write_cstr
    ldr x9, [x19, #DLOC_SLOT_OFF]
    add x9, x9, #1
    lsl x9, x9, #3
    neg x9, x9
    ldr x1, [x20, x9]
    ldr x0, [x19, #DLOC_TY_OFF]
    mov w2, #0
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    add x23, x23, #1
    b 2b
.Ldcl_ret:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Emit error (human x0_hcstr or JSON x1_jcstr)
.Ldbg_emit_err:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 1f
    mov w0, #1
    adrp x1, .Lds_j_err0@PAGE
    add x1, x1, .Lds_j_err0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x20
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_err_q@PAGE
    add x1, x1, .Lds_j_err_q@PAGEOFF
    bl _rush_write_cstr
    b 2f
1:
    mov w0, #1
    mov x1, x19
    bl _rush_write_cstr
2:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit stop notification: x0=site, x1=fp, x2=reason_cstr
.Ldbg_emit_stop:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]

    mov x19, x0                 // site
    mov x20, x1                 // fp
    mov x21, x2                 // reason

    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, .Ldes_human

    mov w0, #1
    adrp x1, .Lds_j_stop0@PAGE
    add x1, x1, .Lds_j_stop0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_stop1@PAGE
    add x1, x1, .Lds_j_stop1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_LINE_OFF]
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_fn@PAGE
    add x1, x1, .Lds_j_fn@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x19, #DSITE_FN_OFF]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_gen@PAGE
    add x1, x1, .Lds_j_gen@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x9, _g_dbg_gen@PAGE
    ldr x1, [x9, _g_dbg_gen@PAGEOFF]
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_locals_arr@PAGE
    add x1, x1, .Lds_j_locals_arr@PAGEOFF
    bl _rush_write_cstr
    mov x0, x19
    mov x1, x20
    bl .Ldbg_emit_locals_json_items
    mov w0, #1
    adrp x1, .Lds_j_end_arr@PAGE
    add x1, x1, .Lds_j_end_arr@PAGEOFF
    bl _rush_write_cstr
    b .Ldes_ret

.Ldes_human:
    mov w0, #1
    adrp x1, .Lds_h_stop0@PAGE
    add x1, x1, .Lds_h_stop0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_stop1@PAGE
    add x1, x1, .Lds_h_stop1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_FN_OFF]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_colon@PAGE
    add x1, x1, .Lds_h_colon@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_LINE_OFF]
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x19, #DSITE_LINE_OFF]
    mov w1, #1
    bl .Ldbg_print_src_line
.Ldes_ret:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// x0 = caller instruction PC, x1 = containing RushSymEntry.
// Use the nearest preceding statement in this code range. A hot reload
// may leave several versions with the same name but different addresses.
// An uninstrumented caller falls back to its declaration line.
.Ldbg_write_caller_line:
    ldr x3, [x1, #16]           // symbol name
    ldr x2, [x1]                // symbol start
    ldr x1, [x1, #24]           // fallback
    adrp x9, _g_dbg_site_cnt@PAGE
    ldr x9, [x9, _g_dbg_site_cnt@PAGEOFF]
    cbz x9, 2f
    adrp x10, _g_dbg_sites@PAGE
    ldr x10, [x10, _g_dbg_sites@PAGEOFF]
1:  ldr x11, [x10, #DSITE_PC_FLAGS]
    and x11, x11, #-4
    cmp x11, x2
    b.lo 3f
    cmp x11, x0
    b.hi 3f
    // A callee can be emitted inside its caller's instruction range.
    // Site and symbol names live in separate, NUL-terminated pools.
    ldr x4, [x10, #DSITE_FN_OFF]
    mov x5, x3
4:  ldrb w6, [x4], #1
    ldrb w7, [x5], #1
    cmp w6, w7
    b.ne 3f
    cbnz w6, 4b
    mov x2, x11
    ldr x1, [x10, #DSITE_LINE_OFF]
3:  add x10, x10, #DSITE_SIZE
    subs x9, x9, #1
    b.ne 1b
2:  mov w0, #1
    b _rush_write_u64

// Emit backtrace for x0=site, x1=fp
.Ldbg_emit_bt:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    sub sp, sp, #512            // uint64_t pcs[64]

    mov x19, x0                 // site
    mov x20, x1                 // fp

    mov x0, sp
    mov x1, #64
    mov x2, x20
    bl _rush_unwind_stack
    mov x21, x0                 // count of caller PCs

    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, .Ldebt_human

    mov w0, #1
    adrp x1, .Lds_j_bt_ev@PAGE
    add x1, x1, .Lds_j_bt_ev@PAGEOFF
    bl _rush_write_cstr
    // Frame 0: current stopped site
    mov w0, #1
    adrp x1, .Lds_j_bt_f0@PAGE
    add x1, x1, .Lds_j_bt_f0@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x19, #DSITE_FN_OFF]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_j_bt_f1@PAGE
    add x1, x1, .Lds_j_bt_f1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_LINE_OFF]
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_rbr@PAGE
    add x1, x1, .Lds_j_rbr@PAGEOFF
    bl _rush_write_cstr

    mov x22, #0
1:
    cmp x22, x21
    b.hs 2f
    ldr x0, [sp, x22, lsl #3]
    bl _rush_symtab_lookup
    cbz x0, 11f
    mov x23, x0
    mov w0, #1
    adrp x1, .Lds_j_comma@PAGE
    add x1, x1, .Lds_j_comma@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_bt_f0@PAGE
    add x1, x1, .Lds_j_bt_f0@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x23, #16]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_j_bt_f1@PAGE
    add x1, x1, .Lds_j_bt_f1@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [sp, x22, lsl #3]
    mov x1, x23
    bl .Ldbg_write_caller_line
    mov w0, #1
    adrp x1, .Lds_j_rbr@PAGE
    add x1, x1, .Lds_j_rbr@PAGEOFF
    bl _rush_write_cstr
    b 12f
11:
    // Stop at first C/runtime frame outside JIT symtab (clean user stack)
    b 2f
12:
    add x22, x22, #1
    b 1b
2:
    mov w0, #1
    adrp x1, .Lds_j_end_arr@PAGE
    add x1, x1, .Lds_j_end_arr@PAGEOFF
    bl _rush_write_cstr
    b .Ldebt_ret

.Ldebt_human:
    mov w0, #1
    adrp x1, .Lds_h_bt_frame0@PAGE
    add x1, x1, .Lds_h_bt_frame0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_FN_OFF]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_bt_line0@PAGE
    add x1, x1, .Lds_h_bt_line0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x19, #DSITE_LINE_OFF]
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_bt_line1@PAGE
    add x1, x1, .Lds_h_bt_line1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr

    mov x22, #0
3:
    cmp x22, x21
    b.hs .Ldebt_ret
    ldr x0, [sp, x22, lsl #3]
    bl _rush_symtab_lookup
    cbz x0, .Ldebt_ret
    mov x23, x0
    mov w0, #1
    adrp x1, .Lds_h_bt_hash@PAGE
    add x1, x1, .Lds_h_bt_hash@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    add x1, x22, #1
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_bt_space@PAGE
    add x1, x1, .Lds_h_bt_space@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x23, #16]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_bt_line0@PAGE
    add x1, x1, .Lds_h_bt_line0@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [sp, x22, lsl #3]
    mov x1, x23
    bl .Ldbg_write_caller_line
    mov w0, #1
    adrp x1, .Lds_h_bt_line1@PAGE
    add x1, x1, .Lds_h_bt_line1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    add x22, x22, #1
    b 3b
.Ldebt_ret:
    add sp, sp, #512
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// =========================================================================
// Live Mutation: `set <name> = <val>`
// =========================================================================
// x0=site, x1=fp, x2=name_ptr, x3=name_len, x4=val_ptr, x5=val_len (NUL-term at val_ptr[val_len])
.Ldbg_cmd_set:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]

    mov x19, x1                 // fp
    mov x20, x2                 // name_ptr
    mov x21, x3                 // name_len
    mov x22, x4                 // val_ptr
    mov x23, x5                 // val_len

    mov x1, x20
    mov x2, x21
    bl .Ldbg_find_local
    cbnz x0, 1f
    adrp x0, .Lds_h_not_found@PAGE
    add x0, x0, .Lds_h_not_found@PAGEOFF
    adrp x1, .Lds_err_not_found@PAGE
    add x1, x1, .Lds_err_not_found@PAGEOFF
    bl .Ldbg_emit_err
    b .Ldcs_ret
1:
    mov x24, x0                 // RushDbgLocal*
    ldr x9, [x24, #DLOC_TY_OFF]
    bic w25, w9, #TY_CONST

    cmp w25, #TY_FLOAT
    b.eq .Ldcs_float
    cmp w25, #TY_INT
    b.ne .Ldcs_bad

    // Check "true" / "false"
    cmp x23, #4
    b.ne 2f
    mov x0, x22
    adrp x1, .Lds_true@PAGE
    add x1, x1, .Lds_true@PAGEOFF
    mov x2, #4
    bl _memcmp
    cbnz w0, 2f
    mov x20, #1
    b .Ldcs_store
2:
    cmp x23, #5
    b.ne 3f
    mov x0, x22
    adrp x1, .Lds_false@PAGE
    add x1, x1, .Lds_false@PAGEOFF
    mov x2, #5
    bl _memcmp
    cbnz w0, 3f
    mov x20, #0
    b .Ldcs_store
3:
    sub sp, sp, #16
    mov x0, x22
    mov x1, sp
    mov w2, #0                  // auto base
    bl _strtoll
    ldr x9, [sp], #16
    cmp x9, x22
    b.eq .Ldcs_bad
    mov x20, x0
    b .Ldcs_store

.Ldcs_float:
    sub sp, sp, #16
    mov x0, x22
    mov x1, sp
    bl _strtod
    ldr x9, [sp], #16
    cmp x9, x22
    b.eq .Ldcs_bad
    fmov x20, d0

.Ldcs_store:
    ldr x9, [x24, #DLOC_SLOT_OFF]
    add x9, x9, #1
    lsl x9, x9, #3
    neg x9, x9
    str x20, [x19, x9]          // write straight into live stack slot!

    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 5f
    mov w0, #1
    adrp x1, .Lds_j_set_ev@PAGE
    add x1, x1, .Lds_j_set_ev@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x24, #DLOC_NAME_OFF]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_j_ty@PAGE
    add x1, x1, .Lds_j_ty@PAGEOFF
    bl _rush_write_cstr
    mov w0, w25
    bl .Ldbg_type_name
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_val@PAGE
    add x1, x1, .Lds_j_val@PAGEOFF
    bl _rush_write_cstr
    mov w0, w25
    mov x1, x20
    mov w2, #1
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldcs_ret
5:
    mov w0, #1
    adrp x1, .Lds_h_set_ok@PAGE
    add x1, x1, .Lds_h_set_ok@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x24, #DLOC_NAME_OFF]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_eq@PAGE
    add x1, x1, .Lds_h_eq@PAGEOFF
    bl _rush_write_cstr
    mov w0, w25
    mov x1, x20
    mov w2, #0
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    b .Ldcs_ret

.Ldcs_bad:
    adrp x0, .Lds_h_set_bad@PAGE
    add x0, x0, .Lds_h_set_bad@PAGEOFF
    adrp x1, .Lds_err_bad_val@PAGE
    add x1, x1, .Lds_err_bad_val@PAGEOFF
    bl .Ldbg_emit_err
.Ldcs_ret:
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// =========================================================================
// Live Hot-Reload from disk: `reload`
// =========================================================================
.Ldbg_retain_prog:
    adrp x9, _g_dbg_prog_cnt@PAGE
    ldr x10, [x9, _g_dbg_prog_cnt@PAGEOFF]
    cmp x10, #MAX_DBG_PROGS
    b.hs 1f
    adrp x11, _g_dbg_progs@PAGE
    add x11, x11, _g_dbg_progs@PAGEOFF
    str x0, [x11, x10, lsl #3]
    add x10, x10, #1
    str x10, [x9, _g_dbg_prog_cnt@PAGEOFF]
1:
    ret

.Ldbg_cmd_reload:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    adrp x9, _g_dbg_file_path@PAGE
    ldr x0, [x9, _g_dbg_file_path@PAGEOFF]
    cbnz x0, 1f
    adrp x0, .Lds_h_reload_none@PAGE
    add x0, x0, .Lds_h_reload_none@PAGEOFF
    adrp x1, .Lds_err_no_file@PAGE
    add x1, x1, .Lds_err_no_file@PAGEOFF
    bl .Ldbg_emit_err
    b .Ldcr_ret
1:
    sub sp, sp, #16
    mov x1, sp
    bl _rush_read_file
    ldr x20, [sp], #16          // new_len
    cbz x0, .Ldcr_fail_no_free
    mov x19, x0                 // new_src

    // Bump gen before compile so _rush_dbg_publish_fn stamps DFMETA_GEN_OFF
    adrp x9, _g_dbg_gen@PAGE
    ldr x21, [x9, _g_dbg_gen@PAGEOFF]
    add x21, x21, #1
    str x21, [x9, _g_dbg_gen@PAGEOFF]

    mov x0, x19
    mov x1, x20
    adrp x9, _g_dbg_flags@PAGE
    ldr w2, [x9, _g_dbg_flags@PAGEOFF]
    bic w2, w2, #1024           // reload mode (not eval)
    bl _rush_asm_compile
    cbnz x0, 2f

    // Compile failed: revert gen & free buffer, preserve live state
    adrp x9, _g_dbg_gen@PAGE
    sub x21, x21, #1
    str x21, [x9, _g_dbg_gen@PAGEOFF]
    mov x0, x19
    bl _free
.Ldcr_fail_no_free:
    adrp x0, .Lds_h_reload_err@PAGE
    add x0, x0, .Lds_h_reload_err@PAGEOFF
    adrp x1, .Lds_err_reload@PAGE
    add x1, x1, .Lds_err_reload@PAGEOFF
    bl .Ldbg_emit_err
    b .Ldcr_ret
2:
    mov x22, x0                 // new_prog
    bl .Ldbg_retain_prog
    mov x0, x22
    bl _rush_dbg_merge_symtab

    // Replace _g_dbg_src_ptr (copy with NUL so _g_dbg_src_ptr matches what _rush_read_file gave)
    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x0, [x9, _g_dbg_src_ptr@PAGEOFF]
    str x19, [x9, _g_dbg_src_ptr@PAGEOFF]
    adrp x9, _g_dbg_src_len@PAGE
    str x20, [x9, _g_dbg_src_len@PAGEOFF]
    cbz x0, 3f
    bl _free
3:
    // Count functions updated in generation x21
    adrp x9, _g_dbg_fn_cnt@PAGE
    ldr x10, [x9, _g_dbg_fn_cnt@PAGEOFF]
    adrp x11, _g_dbg_fn_meta@PAGE
    add x11, x11, _g_dbg_fn_meta@PAGEOFF
    mov x20, #0                 // updated count
    mov x12, #0
4:
    cmp x12, x10
    b.hs 5f
    mov x13, #DFMETA_SIZE
    madd x14, x12, x13, x11
    ldr x15, [x14, #DFMETA_GEN_OFF]
    cmp x15, x21
    b.ne 40f
    add x20, x20, #1
40:
    add x12, x12, #1
    b 4b
5:
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 6f
    mov w0, #1
    adrp x1, .Lds_j_reload_ev@PAGE
    add x1, x1, .Lds_j_reload_ev@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x20
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_gen@PAGE
    add x1, x1, .Lds_j_gen@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldcr_ret
6:
    mov w0, #1
    adrp x1, .Lds_h_reload_ok0@PAGE
    add x1, x1, .Lds_h_reload_ok0@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x20
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_reload_ok1@PAGE
    add x1, x1, .Lds_h_reload_ok1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_bt_line1@PAGE
    add x1, x1, .Lds_h_bt_line1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
.Ldcr_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// =========================================================================
// Live `eval`: either inline `fn ...` hot-patch OR live expression in frame
// =========================================================================

// Check if word at x0 (len x1) equals cstr x2 (len x3)
.Ldbg_word_eq:
    cmp x1, x3
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x3, x2
    mov x2, x1
    mov x1, x3
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

// Append top-level struct/readonly struct/enum/fn/async fn blocks from src(x0,x1) to dst(x2) -> returns new_dst
.Ldbg_extract_decls:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    mov x19, x0                 // p
    add x20, x0, x1             // end
    mov x21, x2                 // dst
    mov x22, #0                 // brace_depth = 0
    mov w23, #0                 // in_str = 0
    mov x24, #0                 // decl_start (0 = none)

.Lded_loop:
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19]

    // Comments // ... \n
    cbnz w23, .Lded_in_str
    cmp w9, #'/'
    b.ne 1f
    add x10, x19, #1
    cmp x10, x20
    b.hs 1f
    ldrb w11, [x10]
    cmp w11, #'/'
    b.ne 1f
    // skip to \n
10:
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19], #1
    cmp w9, #10
    b.ne 10b
    b .Lded_loop

1:
    cmp w9, #'"'
    b.ne 2f
    mov w23, #1
    add x19, x19, #1
    b .Lded_loop

.Lded_in_str:
    cmp w9, #'\\'
    b.ne 11f
    add x19, x19, #2
    b .Lded_loop
11:
    cmp w9, #'"'
    b.ne 12f
    mov w23, #0
12:
    add x19, x19, #1
    b .Lded_loop

2:
    cbnz x22, .Lded_inside

    // Outside braces: skip whitespace/semicolons
    cmp w9, #' '
    b.eq 20f
    cmp w9, #'\t'
    b.eq 20f
    cmp w9, #10
    b.eq 20f
    cmp w9, #13
    b.eq 20f
    cmp w9, #';'
    b.ne 21f
20:
    add x19, x19, #1
    b .Lded_loop
21:
    // If decl_start == 0, check if top-level keyword starts here
    cbnz x24, 22f
    mov x25, x19                // token start
23:
    cmp x19, x20
    b.hs 24f
    ldrb w10, [x19]
    cmp w10, #'a'
    b.lo 24f
    cmp w10, #'z'
    b.hi 24f
    add x19, x19, #1
    b 23b
24:
    sub x26, x19, x25           // word len
    cbnz x26, 25f
    add x19, x19, #1
    b .Lded_loop
25:
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_kw_fn@PAGE
    add x2, x2, .Lds_kw_fn@PAGEOFF
    mov x3, #2
    bl .Ldbg_word_eq
    cbnz w0, 26f

    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_kw_struct@PAGE
    add x2, x2, .Lds_kw_struct@PAGEOFF
    mov x3, #6
    bl .Ldbg_word_eq
    cbnz w0, 26f

    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_kw_enum@PAGE
    add x2, x2, .Lds_kw_enum@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, 26f

    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_kw_async@PAGE
    add x2, x2, .Lds_kw_async@PAGEOFF
    mov x3, #5
    bl .Ldbg_word_eq
    cbnz w0, 26f

    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_kw_readonly@PAGE
    add x2, x2, .Lds_kw_readonly@PAGEOFF
    mov x3, #8
    bl .Ldbg_word_eq
    cbz w0, .Lded_skip_stmt
26:
    mov x24, x25                // remember decl start!
    b .Lded_loop

.Lded_skip_stmt:
    // Top-level statement (not a decl): skip until newline or `{...}` block finishes
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19], #1
    cmp w9, #'"'
    b.ne 30f
    // skip string inside top-level stmt
31:
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19], #1
    cmp w9, #'\\'
    b.ne 32f
    add x19, x19, #1
    b 31b
32:
    cmp w9, #'"'
    b.ne 31b
    b .Lded_skip_stmt
30:
    cmp w9, #'{'
    b.ne 33f
    add x22, x22, #1
    b .Lded_skip_brace_ignore
33:
    cmp w9, #10
    b.eq .Lded_loop
    cmp w9, #';'
    b.eq .Lded_loop
    b .Lded_skip_stmt

.Lded_skip_brace_ignore:
    cbz x22, .Lded_loop
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19], #1
    cmp w9, #'"'
    b.ne 34f
35:
    cmp x19, x20
    b.hs .Lded_done
    ldrb w9, [x19], #1
    cmp w9, #'\\'
    b.ne 36f
    add x19, x19, #1
    b 35b
36:
    cmp w9, #'"'
    b.ne 35b
    b .Lded_skip_brace_ignore
34:
    cmp w9, #'{'
    b.ne 37f
    add x22, x22, #1
    b .Lded_skip_brace_ignore
37:
    cmp w9, #'}'
    b.ne .Lded_skip_brace_ignore
    sub x22, x22, #1
    b .Lded_skip_brace_ignore

22:
    // Scanning signature of active top-level decl before '{'
    cmp w9, #'{'
    b.ne 27f
    add x22, x22, #1
27:
    add x19, x19, #1
    b .Lded_loop

.Lded_inside:
    cmp w9, #'{'
    b.ne 40f
    add x22, x22, #1
    add x19, x19, #1
    b .Lded_loop
40:
    cmp w9, #'}'
    b.ne 41f
    sub x22, x22, #1
    add x19, x19, #1
    cbnz x22, .Lded_loop
    // Finished decl [x24 .. x19): copy to dst + '\n'
    cbz x24, .Lded_loop
    sub x2, x19, x24
    mov x0, x21
    mov x1, x24
    add x21, x21, x2
    bl _memcpy
    mov w9, #10
    strb w9, [x21], #1
    mov x24, #0
    b .Lded_loop
41:
    add x19, x19, #1
    b .Lded_loop

.Lded_done:
    mov x0, x21
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Append NUL-terminated cstr x1 to dst x0 -> returns updated dst
.Ldbg_append_cstr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    mov x0, x20
    bl _strlen
    mov x2, x0
    mov x0, x19
    mov x1, x20
    add x19, x19, x2
    bl _memcpy
    mov x0, x19
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0=site, x1=fp, x2=group, x3=code_ptr, x4=code_len
.Ldbg_cmd_eval:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]

    mov x19, x0                 // site
    mov x20, x1                 // fp
    mov x21, x2                 // group
    mov x22, x3                 // code_ptr
    mov x23, x4                 // code_len

    // Trim leading spaces
1:
    cbz x23, .Ldce_fail_nf
    ldrb w9, [x22]
    cmp w9, #' '
    b.eq 2f
    cmp w9, #'\t'
    b.ne 3f
2:
    add x22, x22, #1
    sub x23, x23, #1
    b 1b
3:
    // Trim trailing spaces/newlines
    cbz x23, .Ldce_fail_nf
    sub x9, x23, #1
    ldrb w10, [x22, x9]
    cmp w10, #' '
    b.eq 4f
    cmp w10, #10
    b.eq 4f
    cmp w10, #13
    b.eq 4f
    cmp w10, #'\t'
    b.ne 5f
4:
    sub x23, x23, #1
    b 3b
5:
    // Check inline function hot-patch: starts with "fn " or "fn\t"
    cmp x23, #4
    b.lo .Ldce_expr
    ldrb w9, [x22, #0]
    cmp w9, #'f'
    b.ne .Ldce_expr
    ldrb w9, [x22, #1]
    cmp w9, #'n'
    b.ne .Ldce_expr
    ldrb w9, [x22, #2]
    cmp w9, #' '
    b.eq .Ldce_patch_fn
    cmp w9, #'\t'
    b.ne .Ldce_expr

.Ldce_patch_fn:
    // Extract function name after "fn "
    add x24, x22, #3
    add x25, x22, x23
6:
    cmp x24, x25
    b.hs .Ldce_fail_nf
    ldrb w9, [x24]
    cmp w9, #' '
    b.eq 60f
    cmp w9, #'\t'
    b.ne 61f
60:
    add x24, x24, #1
    b 6b
61:
    mov x26, x24                // fname_ptr
62:
    cmp x24, x25
    b.hs 63f
    ldrb w9, [x24]
    cmp w9, #'('
    b.eq 63f
    cmp w9, #'<'
    b.eq 63f
    cmp w9, #' '
    b.eq 63f
    add x24, x24, #1
    b 62b
63:
    sub x27, x24, x26           // fname_len

    // Allocate combined = <code> + "\n" + _g_dbg_src_ptr
    adrp x9, _g_dbg_src_len@PAGE
    ldr x24, [x9, _g_dbg_src_len@PAGEOFF]
    add x25, x23, x24
    add x25, x25, #2
    mov x0, x25
    bl _malloc
    cbz x0, .Ldce_fail_nf
    mov x28, x0                 // combined buf
    mov x1, x22
    mov x2, x23
    bl _memcpy
    mov w9, #10
    strb w9, [x28, x23]
    add x0, x28, x23
    add x0, x0, #1
    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x1, [x9, _g_dbg_src_ptr@PAGEOFF]
    mov x2, x24
    bl _memcpy
    sub x25, x25, #1
    strb wzr, [x28, x25]

    // Bump gen and compile
    adrp x9, _g_dbg_gen@PAGE
    ldr x21, [x9, _g_dbg_gen@PAGEOFF]
    add x21, x21, #1
    str x21, [x9, _g_dbg_gen@PAGEOFF]

    mov x0, x28
    mov x1, x25
    adrp x9, _g_dbg_flags@PAGE
    ldr w2, [x9, _g_dbg_flags@PAGEOFF]
    bic w2, w2, #1024
    bl _rush_asm_compile
    cbnz x0, 64f

    adrp x9, _g_dbg_gen@PAGE
    sub x21, x21, #1
    str x21, [x9, _g_dbg_gen@PAGEOFF]
    mov x0, x28
    bl _free
    b .Ldce_fail_nf
64:
    mov x22, x0                 // new_prog
    bl .Ldbg_retain_prog
    mov x0, x22
    bl _rush_dbg_merge_symtab

    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x0, [x9, _g_dbg_src_ptr@PAGEOFF]
    str x28, [x9, _g_dbg_src_ptr@PAGEOFF]
    adrp x9, _g_dbg_src_len@PAGE
    str x25, [x9, _g_dbg_src_len@PAGEOFF]
    cbz x0, 65f
    bl _free
65:
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 66f
    mov w0, #1
    adrp x1, .Lds_j_patch_ev@PAGE
    add x1, x1, .Lds_j_patch_ev@PAGEOFF
    bl _rush_write_cstr
    mov x0, x26
    mov x1, x27
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_h_quote@PAGE
    add x1, x1, .Lds_h_quote@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_gen@PAGE
    add x1, x1, .Lds_j_gen@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x21
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldce_ret
66:
    mov w0, #1
    adrp x1, .Lds_h_patch_ok@PAGE
    add x1, x1, .Lds_h_patch_ok@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x26
    mov x2, x27
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    b .Ldce_ret

.Ldce_expr:
    // Collect up to 8 live supported locals (int, float, str, i64_buf, f64_buf, u8_buf) on stack
    sub sp, sp, #80             // sp[0..63] = uint64_t args[8], sp[64..71] = RushDbgLocal* ptrs[8]
    sub sp, sp, #64             // total 144B: [0..63] args[8], [64..127] ptrs[8]
    mov x24, #0                 // arg_cnt = 0
    ldr x25, [x19, #DSITE_LOCS_OFF]
    ldr x26, [x19, #DSITE_NLOC_OFF]
    mov x27, #0                 // i
.Ldce_col:
    cmp x27, x26
    b.hs .Ldce_col_done
    cmp x24, #8
    b.hs .Ldce_col_done
    mov x9, #DLOC_SIZE
    madd x28, x27, x9, x25
    ldr x9, [x28, #DLOC_TY_OFF]
    bic w10, w9, #TY_CONST
    cmp w10, #TY_INT
    b.eq .Ldce_col_take
    cmp w10, #TY_FLOAT
    b.eq .Ldce_col_take
    cmp w10, #TY_STR
    b.eq .Ldce_col_take
    cmp w10, #TY_I64_BUF
    b.eq .Ldce_col_take
    cmp w10, #TY_F64_BUF
    b.eq .Ldce_col_take
    cmp w10, #TY_F32_BUF
    b.eq .Ldce_col_take
    cmp w10, #TY_U8_BUF
    b.ne .Ldce_col_next
.Ldce_col_take:
    ldr x9, [x28, #DLOC_SLOT_OFF]
    add x9, x9, #1
    lsl x9, x9, #3
    neg x9, x9
    ldr x11, [x20, x9]
    str x11, [sp, x24, lsl #3]
    add x12, sp, #64
    str x28, [x12, x24, lsl #3]
    add x24, x24, #1
.Ldce_col_next:
    add x27, x27, #1
    b .Ldce_col

.Ldce_col_done:
    // Wrapper buffer: extracted declarations (each at most its source
    // bytes plus a newline, so under 2 * src_len), the parameter names,
    // the expression, and under 1024 bytes of fixed text and dummy args.
    mov x26, #0                 // total length of the parameter names
    mov x27, #0
69:
    cmp x27, x24
    b.hs 68f
    add x12, sp, #64
    ldr x28, [x12, x27, lsl #3]
    ldr x0, [x28, #DLOC_NAME_OFF]
    bl _strlen
    add x26, x26, x0
    add x27, x27, #1
    b 69b
68:
    adrp x9, _g_dbg_src_len@PAGE
    ldr x10, [x9, _g_dbg_src_len@PAGEOFF]
    add x0, x23, x10, lsl #1
    add x0, x0, x26
    add x0, x0, #1024
    bl _malloc
    cbz x0, .Ldce_fail_sp
    mov x25, x0                 // buf_start
    mov x26, x0                 // cur

    adrp x9, _g_dbg_src_ptr@PAGE
    ldr x0, [x9, _g_dbg_src_ptr@PAGEOFF]
    adrp x9, _g_dbg_src_len@PAGE
    ldr x1, [x9, _g_dbg_src_len@PAGEOFF]
    mov x2, x26
    bl .Ldbg_extract_decls
    mov x26, x0

    mov x0, x26
    adrp x1, .Lds_eval_hdr@PAGE
    add x1, x1, .Lds_eval_hdr@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0

    // Params: name0, name1, ...
    mov x27, #0
70:
    cmp x27, x24
    b.hs 72f
    cbz x27, 71f
    mov x0, x26
    adrp x1, .Lds_eval_comma@PAGE
    add x1, x1, .Lds_eval_comma@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0
71:
    add x12, sp, #64
    ldr x28, [x12, x27, lsl #3]
    mov x0, x26
    ldr x1, [x28, #DLOC_NAME_OFF]
    bl .Ldbg_append_cstr
    mov x26, x0
    add x27, x27, #1
    b 70b
72:
    mov x0, x26
    adrp x1, .Lds_eval_mid@PAGE
    add x1, x1, .Lds_eval_mid@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0

    // Append user expr
    mov x0, x26
    mov x1, x22
    mov x2, x23
    add x26, x26, x23
    bl _memcpy

    mov x0, x26
    adrp x1, .Lds_eval_call0@PAGE
    add x1, x1, .Lds_eval_call0@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0

    // Dummy call arguments
    mov x27, #0
73:
    cmp x27, x24
    b.hs 75f
    cbz x27, 74f
    mov x0, x26
    adrp x1, .Lds_eval_comma@PAGE
    add x1, x1, .Lds_eval_comma@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0
74:
    add x12, sp, #64
    ldr x28, [x12, x27, lsl #3]
    ldr x9, [x28, #DLOC_TY_OFF]
    bic w10, w9, #TY_CONST
    cmp w10, #TY_FLOAT
    b.ne 741f
    adrp x1, .Lds_dummy_float@PAGE
    add x1, x1, .Lds_dummy_float@PAGEOFF
    b 749f
741:
    cmp w10, #TY_STR
    b.ne 742f
    adrp x1, .Lds_dummy_str@PAGE
    add x1, x1, .Lds_dummy_str@PAGEOFF
    b 749f
742:
    cmp w10, #TY_I64_BUF
    b.ne 743f
    adrp x1, .Lds_dummy_i64_buf@PAGE
    add x1, x1, .Lds_dummy_i64_buf@PAGEOFF
    b 749f
743:
    cmp w10, #TY_F64_BUF
    b.ne 7435f
    adrp x1, .Lds_dummy_f64_buf@PAGE
    add x1, x1, .Lds_dummy_f64_buf@PAGEOFF
    b 749f
7435:
    cmp w10, #TY_F32_BUF
    b.ne 744f
    adrp x1, .Lds_dummy_f32_buf@PAGE
    add x1, x1, .Lds_dummy_f32_buf@PAGEOFF
    b 749f
744:
    cmp w10, #TY_U8_BUF
    b.ne 745f
    adrp x1, .Lds_dummy_u8_buf@PAGE
    add x1, x1, .Lds_dummy_u8_buf@PAGEOFF
    b 749f
745:
    adrp x1, .Lds_dummy_int@PAGE
    add x1, x1, .Lds_dummy_int@PAGEOFF
749:
    mov x0, x26
    bl .Ldbg_append_cstr
    mov x26, x0
    add x27, x27, #1
    b 73b
75:
    mov x0, x26
    adrp x1, .Lds_eval_call1@PAGE
    add x1, x1, .Lds_eval_call1@PAGEOFF
    bl .Ldbg_append_cstr
    mov x26, x0
    strb wzr, [x26]

    // Reset eval target and compile with DBG_FLAG_EVAL (1024)
    adrp x9, _g_dbg_eval_code@PAGE
    str xzr, [x9, _g_dbg_eval_code@PAGEOFF]

    mov x0, x25
    sub x1, x26, x25
    adrp x9, _g_dbg_flags@PAGE
    ldr w2, [x9, _g_dbg_flags@PAGEOFF]
    bic w2, w2, #32
    orr w2, w2, #1024
    bl _rush_asm_compile
    mov x27, x0                 // eval_prog
    mov x0, x25
    bl _free

    cbz x27, .Ldce_fail_sp
    adrp x9, _g_dbg_eval_code@PAGE
    ldr x28, [x9, _g_dbg_eval_code@PAGEOFF]
    cbnz x28, 76f
    mov x0, x27
    bl _rush_asm_free
    b .Ldce_fail_sp
76:
    // Suppress breakpoint hooks during eval call, invoke eval fn with x19 = paused_group
    adrp x9, _g_dbg_in_eval@PAGE
    mov x10, #1
    str x10, [x9, _g_dbg_in_eval@PAGEOFF]

    ldp x0, x1, [sp, #0]
    ldp x2, x3, [sp, #16]
    ldp x4, x5, [sp, #32]
    ldp x6, x7, [sp, #48]
    mov x19, x21
    blr x28
    mov x22, x0                 // result bits!

    adrp x9, _g_dbg_in_eval@PAGE
    str xzr, [x9, _g_dbg_in_eval@PAGEOFF]
    adrp x9, _g_dbg_eval_ret_ty@PAGE
    ldr x23, [x9, _g_dbg_eval_ret_ty@PAGEOFF]

    // Print BEFORE _rush_asm_free(eval_prog) in case result is a TY_STR literal in eval_prog
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 77f
    mov w0, #1
    adrp x1, .Lds_j_eval_ev@PAGE
    add x1, x1, .Lds_j_eval_ev@PAGEOFF
    bl _rush_write_cstr
    mov w0, w23
    bl .Ldbg_type_name
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_eval_v@PAGE
    add x1, x1, .Lds_j_eval_v@PAGEOFF
    bl _rush_write_cstr
    mov w0, w23
    mov x1, x22
    mov w2, #1
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b 78f
77:
    mov w0, #1
    adrp x1, .Lds_h_eval_res@PAGE
    add x1, x1, .Lds_h_eval_res@PAGEOFF
    bl _rush_write_cstr
    mov w0, w23
    mov x1, x22
    mov w2, #0
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
78:
    mov x0, x27
    bl _rush_asm_free
    add sp, sp, #144
    b .Ldce_ret

.Ldce_fail_sp:
    add sp, sp, #144
.Ldce_fail_nf:
    adrp x0, .Lds_h_eval_err@PAGE
    add x0, x0, .Lds_h_eval_err@PAGEOFF
    adrp x1, .Lds_err_eval@PAGE
    add x1, x1, .Lds_err_eval@PAGEOFF
    bl .Ldbg_emit_err
.Ldce_ret:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// =========================================================================
// Minimal JSON field extractors for `--debug-json` command objects
// =========================================================================
// Find `"key":` in x0_json[0..x1_len); returns pointer right after `:` (or 0)
.Ldbg_json_find_key:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    mov x19, x0                 // p
    add x20, x0, x1             // end
    mov x21, x2                 // key
    mov x22, x3                 // klen
1:
    cmp x19, x20
    b.hs 9f
    ldrb w9, [x19], #1
    cmp w9, #'"'
    b.ne 1b
    // Check if key fits followed by '"'
    add x10, x19, x22
    cmp x10, x20
    b.hs 9f
    ldrb w9, [x10]
    cmp w9, #'"'
    b.ne 1b
    mov x0, x19
    mov x1, x21
    mov x2, x22
    bl _memcmp
    cbnz w0, 1b
    add x19, x19, x22
    add x19, x19, #1
2:
    cmp x19, x20
    b.hs 9f
    ldrb w9, [x19], #1
    cmp w9, #' '
    b.eq 2b
    cmp w9, #'\t'
    b.eq 2b
    cmp w9, #':'
    b.ne 1b
3:
    cmp x19, x20
    b.hs 9f
    ldrb w9, [x19]
    cmp w9, #' '
    b.eq 4f
    cmp w9, #'\t'
    b.ne 5f
4:
    add x19, x19, #1
    b 3b
5:
    mov x0, x19
    b 10f
9:
    mov x0, #0
10:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Extract JSON string OR unquoted number/bool token for key into x4_out[0..x5_max) -> returns x0 = len (or -1)
.Ldbg_json_get_str:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    add x19, x0, x1             // end
    mov x20, x4                 // out
    mov x21, x5                 // max
    bl .Ldbg_json_find_key
    cbz x0, .Ldjg_miss
    mov x22, x0                 // val_ptr
    ldrb w9, [x22]
    cmp w9, #'"'
    b.eq .Ldjg_quoted

    // Unquoted scalar token (e.g. number or true/false for "value":42)
    mov x10, #0
1:
    cmp x22, x19
    b.hs 2f
    ldrb w9, [x22], #1
    cmp w9, #','
    b.eq 2f
    cmp w9, #'}'
    b.eq 2f
    cmp w9, #' '
    b.eq 2f
    cmp w9, #10
    b.eq 2f
    cmp w9, #13
    b.eq 2f
    add x11, x10, #1
    cmp x11, x21
    b.hs 2f
    strb w9, [x20, x10]
    mov x10, x11
    b 1b
2:
    strb wzr, [x20, x10]
    mov x0, x10
    b .Ldjg_ret

.Ldjg_quoted:
    add x22, x22, #1
    mov x10, #0
3:
    cmp x22, x19
    b.hs 5f
    ldrb w9, [x22], #1
    cmp w9, #'"'
    b.eq 5f
    cmp w9, #'\\'
    b.ne 4f
    cmp x22, x19
    b.hs 5f
    ldrb w9, [x22], #1
    cmp w9, #'n'
    b.ne 30f
    mov w9, #10
    b 4f
30:
    cmp w9, #'r'
    b.ne 31f
    mov w9, #13
    b 4f
31:
    cmp w9, #'t'
    b.ne 4f
    mov w9, #9
4:
    add x11, x10, #1
    cmp x11, x21
    b.hs 3b
    strb w9, [x20, x10]
    mov x10, x11
    b 3b
5:
    strb wzr, [x20, x10]
    mov x0, x10
    b .Ldjg_ret
.Ldjg_miss:
    mov x0, #-1
.Ldjg_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Extract JSON integer for key -> returns x0 = val (or -1 if missing)
.Ldbg_json_get_int:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x1, x0, x1
    stp x1, xzr, [sp, #-16]!
    bl .Ldbg_json_find_key
    ldp x1, xzr, [sp], #16
    cbz x0, 1f
    mov x1, #0
    mov w2, #10
    bl _strtoll
    ldp x29, x30, [sp], #16
    ret
1:
    mov x0, #-1
    ldp x29, x30, [sp], #16
    ret

// =========================================================================
// Main Runtime Safepoint Hook & Command Loop
// =========================================================================
// void _rush_dbg_hook(u64 x0_site_id, void *x1_fp, RushTaskGroup *x2_group)
.globl _rush_dbg_hook
_rush_dbg_hook:
    // Save callee-saved + link + frame pointer cleanly (preserving JIT caller state)
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]

    // Fast path exit if disabled or inside eval call
    adrp x9, _g_dbg_enabled@PAGE
    ldr x9, [x9, _g_dbg_enabled@PAGEOFF]
    cbz x9, .Ldh_fast_ret
    adrp x9, _g_dbg_in_eval@PAGE
    ldr x9, [x9, _g_dbg_in_eval@PAGEOFF]
    cbnz x9, .Ldh_fast_ret

    mov x19, x0                 // site_id
    mov x20, x1                 // fp
    mov x21, x2                 // group

    adrp x9, _g_dbg_site_cnt@PAGE
    ldr x10, [x9, _g_dbg_site_cnt@PAGEOFF]
    cmp x19, x10
    b.hs .Ldh_fast_ret

    adrp x9, _g_dbg_sites@PAGE
    ldr x9, [x9, _g_dbg_sites@PAGEOFF]
    mov x10, #DSITE_SIZE
    madd x22, x19, x10, x9      // x22 = site*

    // Each JIT site has one BLR. Cache its aligned return PC on the
    // first visit, before any call changes LR. Keep the breakpoint bit.
    ldr x9, [x22, #DSITE_PC_FLAGS]
    tst x9, #-4
    b.ne 1f
    orr x9, x9, x30
    str x9, [x22, #DSITE_PC_FLAGS]
1:  tbnz x9, #0, .Ldh_stop_bp

    ldr x0, [x22, #DSITE_LINE_OFF]
    bl .Ldbg_has_bp
    cbnz w0, .Ldh_stop_bp

    adrp x9, _g_dbg_step_mode@PAGE
    ldr x9, [x9, _g_dbg_step_mode@PAGEOFF]
    cbz x9, .Ldh_fast_ret
    cmp x9, #1                  // STEP_INTO
    b.eq .Ldh_stop_step
    adrp x10, _g_dbg_step_fp@PAGE
    ldr x10, [x10, _g_dbg_step_fp@PAGEOFF]
    cmp x9, #2                  // STEP_OVER: cur_fp >= step_fp
    b.ne 1f
    cmp x20, x10
    b.hs .Ldh_stop_step
    b .Ldh_fast_ret
1:
    // STEP_OUT: cur_fp > step_fp
    cmp x20, x10
    b.ls .Ldh_fast_ret

.Ldh_stop_step:
    adrp x9, _g_dbg_ever_stopped@PAGE
    ldr x10, [x9, _g_dbg_ever_stopped@PAGEOFF]
    adrp x23, .Lds_entry@PAGE
    add x23, x23, .Lds_entry@PAGEOFF
    cbz x10, .Ldh_acquire
    adrp x23, .Lds_step@PAGE
    add x23, x23, .Lds_step@PAGEOFF
    b .Ldh_acquire

.Ldh_stop_bp:
    adrp x23, .Lds_bp@PAGE
    add x23, x23, .Lds_bp@PAGEOFF

.Ldh_acquire:
    adrp x10, _g_dbg_lock@PAGE
    add x10, x10, _g_dbg_lock@PAGEOFF
    mov x11, #1
2:
    mov x12, #0
    casal x12, x11, [x10]
    cbz x12, 3f
    yield
    b 2b
3:
    adrp x9, _g_dbg_ever_stopped@PAGE
    mov x10, #1
    str x10, [x9, _g_dbg_ever_stopped@PAGEOFF]

    mov x0, x22
    mov x1, x20
    mov x2, x23
    bl .Ldbg_emit_stop

    // Allocate 4096B line buffer + 4096B scratch buffers on stack (total 8192B)
    sub sp, sp, #8192

.Ldh_cmd_loop:
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbnz x9, 4f
    mov w0, #1
    adrp x1, .Lds_prompt@PAGE
    add x1, x1, .Lds_prompt@PAGEOFF
    bl _rush_write_cstr
4:
    // Read one line byte-by-byte from stdin (fd 0) so piped multi-command input never over-reads!
    mov x24, #0                 // line_len
.Ldh_read_ch:
    cmp x24, #4090
    b.hs .Ldh_got_line
    mov w0, #0
    add x1, sp, x24
    mov x2, #1
    bl _read
    cmp x0, #0
    b.lt .Ldh_read_eof
    cbz x0, .Ldh_read_eof
    ldrb w9, [sp, x24]
    cmp w9, #10
    b.eq .Ldh_got_line
    add x24, x24, #1
    b .Ldh_read_ch

.Ldh_read_eof:
    cbnz x24, .Ldh_got_line
    // EOF -> continue execution so non-interactive pipelines finish cleanly
    adrp x9, _g_dbg_step_mode@PAGE
    str xzr, [x9, _g_dbg_step_mode@PAGEOFF]
    b .Ldh_resume

.Ldh_got_line:
    strb wzr, [sp, x24]
    // Trim leading spaces
    mov x25, sp                 // p
    mov x26, x24                // len
5:
    cbz x26, .Ldh_cmd_loop
    ldrb w9, [x25]
    cmp w9, #' '
    b.eq 50f
    cmp w9, #'\t'
    b.eq 50f
    cmp w9, #13
    b.ne 51f
50:
    add x25, x25, #1
    sub x26, x26, #1
    b 5b
51:
    // Branch JSON vs human command
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne .Ldh_human_cmd

    // ---- JSON Command Dispatch (scratch at sp + 4096) ----
    add x27, sp, #4096          // cmd_buf[0..127], aux at sp+4224, aux2 at sp+6144
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_cmd@PAGE
    add x2, x2, .Lds_jk_cmd@PAGEOFF
    mov x3, #3
    mov x4, x27
    mov x5, #128
    bl .Ldbg_json_get_str
    cmp x0, #0
    b.le .Ldh_bad_cmd

    mov x28, x0                 // cmd_len
    // Extract optional JSON fields into scratch
    mov x0, x27
    mov x1, x28
    b .Ldh_dispatch_word

.Ldh_human_cmd:
    // Extract first word [x27..x27+x28), remainder [x25..x25+x26)
    mov x27, x25
    mov x28, #0
6:
    cmp x28, x26
    b.hs 7f
    ldrb w9, [x27, x28]
    cmp w9, #' '
    b.eq 7f
    cmp w9, #'\t'
    b.eq 7f
    add x28, x28, #1
    b 6b
7:
    // Advance x25/x26 past word + whitespace
    add x25, x27, x28
    sub x26, x26, x28
8:
    cbz x26, .Ldh_dispatch_word
    ldrb w9, [x25]
    cmp w9, #' '
    b.eq 80f
    cmp w9, #'\t'
    b.ne .Ldh_dispatch_word
80:
    add x25, x25, #1
    sub x26, x26, #1
    b 8b

.Ldh_dispatch_word:
    // c / continue
    cmp x28, #1
    b.ne 1f
    ldrb w9, [x27]
    cmp w9, #'c'
    b.eq .Ldh_cmd_c
    cmp w9, #'s'
    b.eq .Ldh_cmd_s
    cmp w9, #'n'
    b.eq .Ldh_cmd_n
    cmp w9, #'f'
    b.eq .Ldh_cmd_f
    cmp w9, #'b'
    b.eq .Ldh_cmd_b
    cmp w9, #'d'
    b.eq .Ldh_cmd_d
    cmp w9, #'l'
    b.eq .Ldh_cmd_list
    cmp w9, #'p'
    b.eq .Ldh_cmd_p
    cmp w9, #'h'
    b.eq .Ldh_cmd_help
    cmp w9, #'q'
    b.eq .Ldh_cmd_quit
1:
    cmp x28, #2
    b.ne 2f
    ldrb w9, [x27]
    ldrb w10, [x27, #1]
    cmp w9, #'b'
    b.ne 2f
    cmp w10, #'l'
    b.eq .Ldh_cmd_bl
    cmp w10, #'t'
    b.eq .Ldh_cmd_bt
2:
    // Full command names
    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_continue@PAGE
    add x2, x2, .Lds_cmd_continue@PAGEOFF
    mov x3, #8
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_c

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_step@PAGE
    add x2, x2, .Lds_cmd_step@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_s

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_next@PAGE
    add x2, x2, .Lds_cmd_next@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_n

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_finish@PAGE
    add x2, x2, .Lds_cmd_finish@PAGEOFF
    mov x3, #6
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_f

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_break@PAGE
    add x2, x2, .Lds_cmd_break@PAGEOFF
    mov x3, #5
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_b

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_delete@PAGE
    add x2, x2, .Lds_cmd_delete@PAGEOFF
    mov x3, #6
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_d

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_bps@PAGE
    add x2, x2, .Lds_cmd_bps@PAGEOFF
    mov x3, #11
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_bl

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_bt@PAGE
    add x2, x2, .Lds_cmd_bt@PAGEOFF
    mov x3, #9
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_bt

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_list@PAGE
    add x2, x2, .Lds_cmd_list@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_list

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_locals@PAGE
    add x2, x2, .Lds_cmd_locals@PAGEOFF
    mov x3, #6
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_locals

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_print@PAGE
    add x2, x2, .Lds_cmd_print@PAGEOFF
    mov x3, #5
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_p

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_set@PAGE
    add x2, x2, .Lds_cmd_set@PAGEOFF
    mov x3, #3
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_set

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_eval@PAGE
    add x2, x2, .Lds_cmd_eval@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_eval

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_reload@PAGE
    add x2, x2, .Lds_cmd_reload@PAGEOFF
    mov x3, #6
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_reload

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_help@PAGE
    add x2, x2, .Lds_cmd_help@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_help

    mov x0, x27
    mov x1, x28
    adrp x2, .Lds_cmd_quit@PAGE
    add x2, x2, .Lds_cmd_quit@PAGEOFF
    mov x3, #4
    bl .Ldbg_word_eq
    cbnz w0, .Ldh_cmd_quit

.Ldh_bad_cmd:
    adrp x0, .Lds_h_unknown@PAGE
    add x0, x0, .Lds_h_unknown@PAGEOFF
    adrp x1, .Lds_err_unknown@PAGE
    add x1, x1, .Lds_err_unknown@PAGEOFF
    bl .Ldbg_emit_err
    b .Ldh_cmd_loop

.Ldh_cmd_c:
    adrp x9, _g_dbg_step_mode@PAGE
    str xzr, [x9, _g_dbg_step_mode@PAGEOFF]
    b .Ldh_resume
.Ldh_cmd_s:
    adrp x9, _g_dbg_step_mode@PAGE
    mov x10, #1
    str x10, [x9, _g_dbg_step_mode@PAGEOFF]
    b .Ldh_resume
.Ldh_cmd_n:
    adrp x9, _g_dbg_step_mode@PAGE
    mov x10, #2
    str x10, [x9, _g_dbg_step_mode@PAGEOFF]
    adrp x9, _g_dbg_step_fp@PAGE
    str x20, [x9, _g_dbg_step_fp@PAGEOFF]
    b .Ldh_resume
.Ldh_cmd_f:
    adrp x9, _g_dbg_step_mode@PAGE
    mov x10, #3
    str x10, [x9, _g_dbg_step_mode@PAGEOFF]
    adrp x9, _g_dbg_step_fp@PAGE
    str x20, [x9, _g_dbg_step_fp@PAGEOFF]
    b .Ldh_resume

.Ldh_cmd_b:
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne 10f
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_line@PAGE
    add x2, x2, .Lds_jk_line@PAGEOFF
    mov x3, #4
    bl .Ldbg_json_get_int
    b 11f
10:
    mov x0, x25
    mov x1, #0
    mov w2, #10
    bl _strtoll
11:
    cmp x0, #0
    b.le .Ldh_bad_cmd
    mov x27, x0
    bl .Ldbg_add_bp
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 12f
    mov w0, #1
    adrp x1, .Lds_j_bp_ev@PAGE
    add x1, x1, .Lds_j_bp_ev@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x27
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop
12:
    mov w0, #1
    adrp x1, .Lds_h_bp_set@PAGE
    add x1, x1, .Lds_h_bp_set@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x27
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop

.Ldh_cmd_d:
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne 10f
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_line@PAGE
    add x2, x2, .Lds_jk_line@PAGEOFF
    mov x3, #4
    bl .Ldbg_json_get_int
    b 11f
10:
    mov x0, x25
    mov x1, #0
    mov w2, #10
    bl _strtoll
11:
    cmp x0, #0
    b.le .Ldh_bad_cmd
    mov x27, x0
    bl .Ldbg_del_bp
    mov w28, w0
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 12f
    mov w0, #1
    adrp x1, .Lds_j_bp_del_ev@PAGE
    add x1, x1, .Lds_j_bp_del_ev@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x27
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop
12:
    mov w0, #1
    adrp x1, .Lds_h_bp_del@PAGE
    add x1, x1, .Lds_h_bp_del@PAGEOFF
    cbnz w28, 13f
    adrp x1, .Lds_h_bp_miss@PAGE
    add x1, x1, .Lds_h_bp_miss@PAGEOFF
13:
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x27
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop

.Ldh_cmd_bl:
    adrp x9, _g_dbg_bp_cnt@PAGE
    ldr x27, [x9, _g_dbg_bp_cnt@PAGEOFF]
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 20f
    mov w0, #1
    adrp x1, .Lds_j_bp_list_ev@PAGE
    add x1, x1, .Lds_j_bp_list_ev@PAGEOFF
    bl _rush_write_cstr
    mov x28, #0
21:
    cmp x28, x27
    b.hs 22f
    cbz x28, 210f
    mov w0, #1
    adrp x1, .Lds_j_comma@PAGE
    add x1, x1, .Lds_j_comma@PAGEOFF
    bl _rush_write_cstr
210:
    adrp x9, _g_dbg_bps@PAGE
    add x9, x9, _g_dbg_bps@PAGEOFF
    ldr x1, [x9, x28, lsl #3]
    mov w0, #1
    bl _rush_write_u64
    add x28, x28, #1
    b 21b
22:
    mov w0, #1
    adrp x1, .Lds_j_end_arr@PAGE
    add x1, x1, .Lds_j_end_arr@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop
20:
    cbnz x27, 23f
    mov w0, #1
    adrp x1, .Lds_h_bp_none@PAGE
    add x1, x1, .Lds_h_bp_none@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop
23:
    mov x28, #0
24:
    cmp x28, x27
    b.hs .Ldh_cmd_loop
    mov w0, #1
    adrp x1, .Lds_h_bp_item@PAGE
    add x1, x1, .Lds_h_bp_item@PAGEOFF
    bl _rush_write_cstr
    adrp x9, _g_dbg_bps@PAGE
    add x9, x9, _g_dbg_bps@PAGEOFF
    ldr x1, [x9, x28, lsl #3]
    mov w0, #1
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    add x28, x28, #1
    b 24b

.Ldh_cmd_bt:
    mov x0, x22
    mov x1, x20
    bl .Ldbg_emit_bt
    b .Ldh_cmd_loop

.Ldh_cmd_list:
    ldr x27, [x22, #DSITE_LINE_OFF]
    subs x28, x27, #3
    b.gt 1f
    mov x28, #1
1:
    add x27, x27, #3
    ldr x25, [x22, #DSITE_LINE_OFF]
2:
    cmp x28, x27
    b.hi .Ldh_cmd_loop
    cmp x28, x25
    cset w1, eq
    mov x0, x28
    bl .Ldbg_print_src_line
    add x28, x28, #1
    b 2b

.Ldh_cmd_locals:
    mov x0, x22
    mov x1, x20
    bl .Ldbg_cmd_locals
    b .Ldh_cmd_loop

.Ldh_cmd_p:
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne 30f
    add x4, sp, #4096
    add x4, x4, #128
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_name@PAGE
    add x2, x2, .Lds_jk_name@PAGEOFF
    mov x3, #4
    mov x5, #256
    bl .Ldbg_json_get_str
    cmp x0, #0
    b.le .Ldh_bad_cmd
    add x25, sp, #4096
    add x25, x25, #128
    mov x26, x0
30:
    // Trim trailing spaces on name
    cbz x26, .Ldh_bad_cmd
    sub x9, x26, #1
    ldrb w10, [x25, x9]
    cmp w10, #' '
    b.eq 300f
    cmp w10, #'\t'
    b.ne 301f
300:
    sub x26, x26, #1
    b 30b
301:
    mov x0, x22
    mov x1, x25
    mov x2, x26
    bl .Ldbg_find_local
    cbnz x0, 31f
    adrp x0, .Lds_h_not_found@PAGE
    add x0, x0, .Lds_h_not_found@PAGEOFF
    adrp x1, .Lds_err_not_found@PAGE
    add x1, x1, .Lds_err_not_found@PAGEOFF
    bl .Ldbg_emit_err
    b .Ldh_cmd_loop
31:
    mov x27, x0                 // RushDbgLocal*
    ldr x9, [x27, #DLOC_SLOT_OFF]
    add x9, x9, #1
    lsl x9, x9, #3
    neg x9, x9
    ldr x28, [x20, x9]
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 32f
    mov w0, #1
    adrp x1, .Lds_j_print_ev@PAGE
    add x1, x1, .Lds_j_print_ev@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x27, #DLOC_NAME_OFF]
    stp x0, xzr, [sp, #-16]!
    bl _strlen
    mov x1, x0
    ldp x0, xzr, [sp], #16
    bl .Ldbg_write_json_str
    mov w0, #1
    adrp x1, .Lds_j_ty@PAGE
    add x1, x1, .Lds_j_ty@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x27, #DLOC_TY_OFF]
    bl .Ldbg_type_name
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_j_val@PAGE
    add x1, x1, .Lds_j_val@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x27, #DLOC_TY_OFF]
    mov x1, x28
    mov w2, #1
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_j_end_obj@PAGE
    add x1, x1, .Lds_j_end_obj@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop
32:
    mov w0, #1
    ldr x1, [x27, #DLOC_NAME_OFF]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Lds_h_eq@PAGE
    add x1, x1, .Lds_h_eq@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [x27, #DLOC_TY_OFF]
    mov x1, x28
    mov w2, #0
    bl .Ldbg_write_val
    mov w0, #1
    adrp x1, .Lds_h_nl@PAGE
    add x1, x1, .Lds_h_nl@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop

.Ldh_cmd_set:
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne 40f
    add x4, sp, #4096
    add x4, x4, #128            // name buf
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_name@PAGE
    add x2, x2, .Lds_jk_name@PAGEOFF
    mov x3, #4
    mov x5, #256
    bl .Ldbg_json_get_str
    cmp x0, #0
    b.le .Ldh_bad_cmd
    mov x27, x0                 // nlen
    add x4, sp, #4096
    add x4, x4, #384            // val buf
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_value@PAGE
    add x2, x2, .Lds_jk_value@PAGEOFF
    mov x3, #5
    mov x5, #256
    bl .Ldbg_json_get_str
    cmp x0, #0
    b.le .Ldh_bad_cmd
    mov x5, x0
    add x2, sp, #4096
    add x2, x2, #128
    mov x3, x27
    add x4, sp, #4096
    add x4, x4, #384
    mov x0, x22
    mov x1, x20
    bl .Ldbg_cmd_set
    b .Ldh_cmd_loop
40:
    // Human: `set <name> = <val>` or `set <name> <val>`
    mov x27, x25                // name_ptr
    mov x28, #0                 // name_len
41:
    cmp x28, x26
    b.hs .Ldh_bad_cmd
    ldrb w9, [x27, x28]
    cmp w9, #'='
    b.eq 42f
    cmp w9, #' '
    b.eq 42f
    cmp w9, #'\t'
    b.eq 42f
    add x28, x28, #1
    b 41b
42:
    add x4, x27, x28
    sub x5, x26, x28
43:
    cbz x5, .Ldh_bad_cmd
    ldrb w9, [x4]
    cmp w9, #'='
    b.eq 430f
    cmp w9, #' '
    b.eq 430f
    cmp w9, #'\t'
    b.ne 44f
430:
    add x4, x4, #1
    sub x5, x5, #1
    b 43b
44:
    mov x0, x22
    mov x1, x20
    mov x2, x27
    mov x3, x28
    bl .Ldbg_cmd_set
    b .Ldh_cmd_loop

.Ldh_cmd_eval:
    ldrb w9, [x25]
    cmp w9, #'{'
    b.ne 50f
    add x4, sp, #4096
    add x4, x4, #128
    mov x0, x25
    mov x1, x26
    adrp x2, .Lds_jk_code@PAGE
    add x2, x2, .Lds_jk_code@PAGEOFF
    mov x3, #4
    mov x5, #3840
    bl .Ldbg_json_get_str
    cmp x0, #0
    b.le .Ldh_bad_cmd
    add x3, sp, #4096
    add x3, x3, #128
    mov x4, x0
    b 51f
50:
    mov x3, x25
    mov x4, x26
51:
    mov x0, x22
    mov x1, x20
    mov x2, x21
    bl .Ldbg_cmd_eval
    b .Ldh_cmd_loop

.Ldh_cmd_reload:
    bl .Ldbg_cmd_reload
    b .Ldh_cmd_loop

.Ldh_cmd_help:
    mov w0, #1
    adrp x1, .Lds_h_help@PAGE
    add x1, x1, .Lds_h_help@PAGEOFF
    bl _rush_write_cstr
    b .Ldh_cmd_loop

.Ldh_cmd_quit:
    adrp x9, _g_dbg_json@PAGE
    ldr x9, [x9, _g_dbg_json@PAGEOFF]
    cbz x9, 60f
    mov w0, #1
    adrp x1, .Lds_j_exit_ev@PAGE
    add x1, x1, .Lds_j_exit_ev@PAGEOFF
    bl _rush_write_cstr
60:
    mov w0, #0
    bl _exit

.Ldh_resume:
    add sp, sp, #8192
    adrp x9, _g_dbg_lock@PAGE
    add x9, x9, _g_dbg_lock@PAGEOFF
    stlr xzr, [x9]

.Ldh_fast_ret:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
