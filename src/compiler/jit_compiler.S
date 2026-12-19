// Rush Pure ARM64 Assembly Direct JIT Compiler
// Zero C dependencies. Recursive-descent parser + direct ARM64 emitter:
// - Int64 & IEEE-754 Float64 with mixed-type promotion
// - Hardware FMA fusion (fmadd d0, d1, d0, d2 / fmsub d0, d1, d0, d2)
// - Call-site specialization for untyped fn / async fn (int & float)
// - Multi-core spawn, await, task_all, task_race, chan, send, recv, close
// - Multi-core pipeline kernels: range_iter(a, b) | map(...) | filter(...) | par_sum() / par_count() / sum() / count()
// - Multi-core par_for(a, b, i => { ... })
// - MAP_JIT + W^X toggle + I-cache invalidation + built-in ARM64 disassembler

#include "defs.inc"

// Compiler state layout (256 KiB including structs, x19 holds RushComp*)
#define COMP_TOKS               0
#define COMP_TOK_CNT            8
#define COMP_POS                16
#define COMP_CODE               24
#define COMP_MAIN_LEN           32
#define COMP_FN_LEN             40
#define COMP_IS_FN              48
#define COMP_ERR                56  // first failure: one-based token index
#define COMP_MAIN_RET_TY        64
#define COMP_FN_RET_TY          72
#define COMP_FN_RET_PATCH_PTR   80
#define COMP_FN_RET_NPATCH      88
#define COMP_SCOPE_PTR          96
#define COMP_SCOPE_N            104
#define COMP_PARENT_PTR         112
#define COMP_PARENT_N           120
#define COMP_CAP_PTR            128
#define COMP_CAP_N              136
#define COMP_LOOP_PATCH_PTR     144
#define COMP_LOOP_NPATCH        152

// Stack-allocated LoopFrame linked list (576B, 16B aligned)
#define LF_PREV                 0       // 8B: previous LoopFrame*
#define LF_NBREAK               8       // 8B: break/exit patch count
#define LF_NCONT                16      // 8B: continue patch count
#define LF_LABEL_TOK            24      // 8B: RushToken* of label ident, or 0
#define LF_REGION_DEPTH         32      // 4B: COMP_REGION_DEPTH at loop entry
#define LF_SCOPE_DEPTH          36      // 4B: COMP_SCOPE_DEPTH at loop entry
#define LF_SAVED_OUTER          40      // 8B: saved COMP_LOOP_OUTER_MASK
#define LF_SAVED_RDEPTH         48      // 4B: saved COMP_LOOP_REGION_DEPTH
#define LF_SAVED_SDEPTH         52      // 4B: saved COMP_LOOP_SCOPE_DEPTH
#define LF_BREAK_PATCHES        64      // 32 * 8 = 256B
#define LF_CONT_PATCHES         320     // 32 * 8 = 256B
#define LF_MAX_PATCHES          32
#define LF_SIZE                 576
#define COMP_STR_HEAD           160
#define COMP_NSTRUCTS           168
#define COMP_FN_HIGH            176
#define COMP_USES_RUNTIME       184
#define COMP_SESSION            192
#define COMP_INIT_WORD          200
#define COMP_QUERY_WORD         208
#define COMP_NEEDS_GROUP        216

#define COMP_ALLOW_IO           248
#define COMP_FNS_OFF            4096
#define FNDEF_HASH_OFF          0
#define FNDEF_PTR_OFF           8
#define FNDEF_LEN_OFF           16
#define FNDEF_ASYNC_OFF         20
#define FNDEF_PUB_BIT           2
#define FNDEF_PRIV_BIT          4
#define FNDEF_TEST_PUB_BIT      8
#define FNDEF_HAS_DEF_BIT       16
#define FNDEF_TOK_OFF           24
#define FNDEF_NPARAMS_OFF       32
#define FNDEF_SIZE              64
#define FNDEF_HEAD_OFF          36
#define MAX_FNS                 8192
#define COMP_STRUCT_INDEX       532480
#define COMP_FN_INDEX           983040
#define COMP_NFNS               224

#define COMP_SPECS_OFF          589824
#define FNSPEC_FN_OFF           0
#define COMP_MASKS_OFF          851968
#define FNSPEC_NEXT_OFF         4
#define FNSPEC_CODE_OFF         8
#define FNSPEC_RET_TY_OFF       16
#define FNSPEC_END_OFF          24
#define FNSPEC_SIZE             32
#define MAX_SPECS               8192
#define COMP_NSPECS             232

#define COMP_RELOCS_OFF         1048576
#define RELOC_PATCH_OFF         0
#define RELOC_SPEC_OFF          8
#define RELOC_KIND_OFF          16
#define RELOC_SIZE              32
#define COMP_NRELOCS            240

#define COMP_MAIN_LOCALS_OFF    256
// LocalEntry offsets (LOC_*) are defined in defs.inc.
#define MAX_LOCALS              64

// Compiler workspace: 1 MiB declarations, masks and directories,
// 2 MiB call relocations and 1 MiB struct descriptors.
#define COMP_STRUCTS_OFF        3145728
#define SDEF_HASH_OFF           0
#define SDEF_PTR_OFF            8
#define SDEF_LEN_OFF            16
#define SDEF_NFIELDS_OFF        20
#define SDEF_FIELDS_OFF         32
#define SDEF_SIZE               2048
#define MAX_STRUCTS             512
#define SFLD_HASH_OFF           0
#define SFLD_PTR_OFF            8
#define SFLD_LEN_OFF            16
#define SFLD_TY_OFF             20
#define SFLD_IDX_OFF            24
#define SFLD_PRIV_OFF           28
#define SFLD_PRIV_BIT           1
#define SFLD_CONST_BIT          2
#define SFLD_TEST_PUB_BIT       4
#define SFLD_SIZE               32
#define MAX_SFIELDS             32

#define COMP_AOT                2304
#define COMP_AOT_COUNT          2312
// Spare space before COMP_FNS_OFF. At most 32 islands in 16 MiB.
// Each entry holds the next free word and one past the final slot.
#define COMP_ISLAND_COUNT       2320
#define COMP_ISLAND_LAST        2328
#define COMP_ISLANDS            2336
#define COMP_MODULES            2592
#define COMP_PARAM_ERR          2600
#define COMP_DECL_RET           2608  // declared function type + 1, zero if inferred
#define COMP_NGSTRUCTS          2616
#define COMP_TENV_PTR           2624
#define COMP_TENV_N             2632
#define COMP_IS_GENERIC_FN      2640
#define COMP_INST_DEPTH         2648
#define COMP_PENDING_GT         2656  // remaining '>' count when splitting TOK_SHR
#define COMP_USER_TOK           2664  // first token index belonging to user source (after prepended std modules)
#define COMP_EXPECTED_TY        2672  // expected expression type + 1, or 0 if none
#define COMP_LOOP_OUTER_MASK    2680  // bitmask of local slots active before entering active loop(s)
#define COMP_REGION_DEPTH       2688  // active scoped region nesting depth (0..16)
#define COMP_LOOP_REGION_DEPTH  2696  // COMP_REGION_DEPTH at innermost loop entry
#define COMP_LVAL_RDEPTH        2704  // root local region depth for index/field assignment
#define COMP_PAR_BORROW_RO      2712  // temporary readonly borrow mode for par_for parent captures
#define COMP_SCOPE_DEPTH        2720  // active structured concurrency scope nesting depth (0..16)
#define COMP_LOOP_SCOPE_DEPTH   2728  // COMP_SCOPE_DEPTH at innermost loop entry
#define COMP_ERR_CODE           2736  // structured diagnostic code (ERR_*)
#define COMP_SRC_PTR            2744  // original user source pointer
#define COMP_SRC_LEN            2752  // original user source byte length
#define COMP_DEBUG              2760  // bit8=dbg_on, bit9=dbg_json, bit10=dbg_eval
#define COMP_CUR_FN_IDX         2768  // active FnDef index (-1 for <main>)
#define COMP_NTRAITS            2776  // u64 count of TraitDef in COMP_TRAITS_OFF
#define COMP_NTIMPLS            2784  // u64 count of TraitImpl in COMP_TIMPLS_OFF
#define COMP_COMPTIME_BUF       2792  // owned malloc'd buffer from _rush_comptime_expand (or 0)
#define COMP_CODE_MODE          2800  // 1 when compiled with --code-mode (bit 12)
#define COMP_TEST_MODE          2808  // 1 when compiled with --test (bit 13)
#define COMP_CUR_OWNER_RECV     2816  // active non-lambda function's FNDEF_RECV_SID_OFF
#define COMP_NTESTABLE_RANGES   2824  // number of [start_tok, end_tok) module ranges opened via testable use
#define COMP_TESTABLE_RANGES    2832  // 16 * 16B: [start_tok, end_tok)
#define COMP_NTESTABLE_TYPES    3088  // number of TypeName directives in COMP_TESTABLE_TYPES
#define COMP_TESTABLE_TYPES     3096  // 64 * 8B: token index of TypeName
#define COMP_REG_LOCALS         3616  // 1 inside non-async fn specs (slots 0..5 -> x21..x26)
#define COMP_BR_TARGET_MAIN     3624  // latest branch target patched in main code region
#define COMP_BR_TARGET_FN       3632  // latest branch target patched in fn code region
#define COMP_BLOCK_DISCARD      3640  // 1 inside while/loop block bodies whose stmt values are ignored
#define COMP_STMT_DISCARD       3648  // 1 when evaluating a bare expr-statement in a discard block
#define COMP_ERR_EXP_TY         3656  // expected TY_* + 1 for E020, or 0
#define COMP_ERR_ACT_TY         3664  // actual TY_* + 1 for E020, or 0
#define ISLAND_PERIOD_WORDS     131072
#define ISLAND_SLOTS            128
#define COMP_AOT_EXTERNALS      4194304
#define COMP_TMASKS_OFF         4718592 // 8192 * 16 = 131072B
#define COMP_GSTRUCTS_OFF       4849664 // 256 * 256 = 65536B
#define COMP_GSTRUCT_INDEX      4915200 // 512 * 4 = 2048B
#define COMP_TRAITS_OFF         4980736 // 0x4C0000: 64 * 1024 = 65536B
#define COMP_TIMPLS_OFF         5046272 // 0x4D0000: 256 * 64 = 16384B
#define TRAIT_DYN_SID_OFF       24
#define TRAIT_NTPARAMS_OFF      32
#define TRAIT_SIZE              1024
#define COMP_SIZE               5242880

// FnDef extensions (within existing 64B FNDEF_SIZE)
#define FNDEF_NTPARAMS_OFF      40
#define FNDEF_RECV_SID_OFF      44      // 0 = free fn; sid+1 = concrete method; 0x80000000|gid = generic method
#define FNDEF_TPARAM_TOK_OFF    48
#define FNDEF_IMPL_NEXT_OFF     56      // 1-based next fn_idx+1 in owner's method list
#define FNDEF_IMPL_TOK_OFF      60      // 1-based token index of '<' on `impl<T...>`, else 0

// StructDef extensions (within existing 2048B SDEF_SIZE)
#define SDEF_GEN_ID_OFF         24      // 0 = concrete, gstruct_id + 1 = monomorphized
#define SDEF_NTARGS_OFF         28
#define SDEF_TARGS_OFF          1056    // 16B: lo at +1056, hi at +1064
#define SDEF_NEXT_INST_OFF      1072    // 1-based next sid in GStructDef list
#define SDEF_BODY_TOK_OFF       1080    // '{' token index during 2-phase prescan
#define SDEF_IS_ENUM_OFF        1088    // 1 = enum DU, 0 = struct
#define SDEF_VPAY_MASK_OFF      1092    // bit i = 1 iff variant i has payload
#define SDEF_IS_TUPLE_OFF       1096    // 1 = tuple, 0 = struct/enum
#define SDEF_IS_CONST_OFF       1100    // 1 = const (readonly) struct, 0 = mutable
#define SDEF_IS_RECORD_OFF      1104    // 1 = anonymous structural record
#define SDEF_IS_MUTEX_OFF       1108    // 1 = Mutex<T> wrapper
#define SDEF_METHOD_HEAD_OFF    1112    // 1-based head fn_idx+1 of concrete struct methods
#define SDEF_IS_DYN_OFF         1116    // 0 = normal struct, trait_id+1 = dyn Trait fat object
#define SDEF_IS_DELEGATE_OFF    1120    // 1 = delegate fn(...) -> R
#define SDEF_DEL_RET_OFF        1124    // return TY_*
#define SDEF_DEL_NPARAMS_OFF    1128    // param count (0..4)
#define SDEF_DEL_PARAMS_OFF     1132    // u32[4] param TY_*
#define SDEF_TESTABLE_OFF       1148    // 1 if unlocked via `testable TypeName` under --test

// GStructDef layout (256B, MAX_GSTRUCTS = 256)
#define GSDEF_HASH_OFF          0
#define GSDEF_PTR_OFF           8
#define GSDEF_LEN_OFF           16
#define GSDEF_NTPARAMS_OFF      20
#define GSDEF_NFIELDS_OFF       24
#define GSDEF_HEAD_OFF          28
#define GSDEF_TOK_OFF           32
#define GSDEF_BODY_TOK_OFF      40
#define GSDEF_TPARAM_TOKS_OFF   48      // 8 * 8 = 64B
#define GSDEF_IS_ENUM_OFF       112     // 1 = generic enum, 0 = generic struct
#define GSDEF_IS_CONST_OFF      116     // 1 = const (readonly) generic struct
#define GSDEF_METHOD_HEAD_OFF   120     // 1-based head fn_idx+1 of generic struct methods
#define GSDEF_TESTABLE_OFF      124     // 1 if unlocked via `testable TypeName` under --test
#define GSDEF_SIZE              256
#define MAX_GSTRUCTS            256

// TypeEnv stack entry (32B, MAX_TPARAMS = 8)
#define TENV_HASH_OFF           0
#define TENV_PTR_OFF            8
#define TENV_LEN_OFF            16
#define TENV_TY_OFF             20
#define TENV_SIZE               32

// Compiled reusable RushAsmProg layout (PROG_*) is defined in defs.inc.
#define EXEC_CONSTANT           2
#define EXEC_SERIAL             3

// Session-only tail. Its program owns the code mapping and string literals.
#define SESSION_QUERY           PROG_SIZE
#define SESSION_STATE           (SESSION_QUERY + 8)
#define SESSION_DATA            (SESSION_STATE + 8)
#define SESSION_SCRATCH         (SESSION_DATA + REGION_SIZE)
#define SESSION_INPUT           (SESSION_SCRATCH + REGION_SIZE)
#define SESSION_SIZE            (SESSION_INPUT + 8)
#define SESSION_INT             1
#define SESSION_STR             2

#define FN_REGION_START_WORD    65536
#define MAX_CODE_WORDS          4194304
#define MAP_JIT_BYTES           16777216

#define RELOC_BL                0
#define RELOC_ADR_X1            1
#define RELOC_ADR_X0            2
#define RELOC_B                 3

// Pipeline stage (32 bytes)
#define STG_KIND_OFF            0   // 1=map, 2=filter
#define STG_PARAM_PTR_OFF       8
#define STG_PARAM_LEN_OFF       16
#define STG_PARAM_HASH_OFF      24
#define STG_BODY_TOK_OFF        32
#define STG_SIZE                40

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_range_iter:     .asciz "range_iter"
.Ls_buf_iter:       .asciz "buf_iter"
.Ls_call_tool:      .asciz "call_tool"
.Ls_tool_input:     .asciz "tool_input"
.Ls_str_from_u8:    .asciz "str_from_u8"
.Ls_Mutex_type:     .asciz "Mutex"
.Ls_iter:           .asciz "iter"
.Ls_has_next:       .asciz "has_next"
.Ls_next:           .asciz "next"
.Ls_par_for:        .asciz "par_for"
.Ls_par_chunks_mut: .asciz "par_chunks_mut"
.Ls_mutex:          .asciz "mutex"
.Ls_lock:           .asciz "lock"
.Ls_par_sum:        .asciz "par_sum"
.Ls_par_count:      .asciz "par_count"
.Ls_sum:            .asciz "sum"
.Ls_count:          .asciz "count"
.Ls_map:            .asciz "map"
.Ls_filter:         .asciz "filter"
.Ls_skip:           .asciz "skip"
.Ls_take:           .asciz "take"
.Ls_any:            .asciz "any"
.Ls_first:          .asciz "first"
.Ls_min:            .asciz "min"
.Ls_max:            .asciz "max"
.Ls_all:            .asciz "all"
.Ls_collect_into:   .asciz "collect_into"
.Ls_fold:           .asciz "fold"
.Ls_par:            .asciz "par"
.Ls_chan:           .asciz "chan"
.Ls_send:           .asciz "send"
.Ls_recv:           .asciz "recv"
.Ls_try_recv:       .asciz "try_recv"
.Ls_close:          .asciz "close"
.Ls_chan_cap:       .asciz "chan_cap"
.Ls_chan_len:       .asciz "chan_len"
.Ls_chan_limit:     .asciz "chan_limit"
.Ls_chan_set_limit: .asciz "chan_set_limit"
.Ls_send_ct:        .asciz "send_ct"
.Ls_recv_ct:        .asciz "recv_ct"
.Ls_cancel:         .asciz "cancel"
.Ls_clock_ns:       .asciz "clock_ns"
.Ls_pub:            .asciz "pub"
.Ls_priv:           .asciz "priv"
.Ls_test:           .asciz "test"
.Ls_testable:       .asciz "testable"
.Ls_num_threads:    .asciz "num_threads"
.Ls_task_all:       .asciz "task_all"
.Ls_task_race:      .asciz "task_race"
.Ls_int:            .asciz "int"
.Ls_i64:            .asciz "i64"
.Ls_float:          .asciz "float"
.Ls_f64:            .asciz "f64"
.Ls_num:            .asciz "num"
.Ls_number:         .asciz "number"
.Ls_bool:           .asciz "bool"
.Ls_str:            .asciz "str"
.Ls_Task:           .asciz "Task"
.Ls_i64_buf:        .asciz "i64_buf"
.Ls_array:          .asciz "array"
.Ls_array_copy:     .asciz "array_copy"
.Ls_f64_buf:        .asciz "f64_buf"
.Ls_f32_buf:        .asciz "f32_buf"
.Ls_u8_buf:         .asciz "u8_buf"
.Ls_irange:         .asciz "irange"
.Ls_Range:          .asciz "Range"
.Ls_start:          .asciz "start"
.Ls_end:            .asciz "end"
.Ls_step:           .asciz "step"
.Ls_len:            .asciz "len"
.Ls_is_empty:       .asciz "is_empty"
.Ls_contains:       .asciz "contains"
.Ls_rev:            .asciz "rev"
.Ls_buf_fill:       .asciz "buf_fill"
.Ls_buf_copy:       .asciz "buf_copy"
.Ls_buf_gather:     .asciz "buf_gather"
.Ls_buf_gather2:    .asciz "buf_gather2"
.Ls_buf_gather_join3: .asciz "buf_gather_join3"
.Ls_u8_ht_lookup:    .asciz "u8_ht_lookup"
.Ls_f64_filter_gt:  .asciz "f64_filter_gt"
.Ls_f64_scatter_add: .asciz "f64_scatter_add"
.Ls_f64_matmul:     .asciz "f64_matmul"
.Ls_f32_dot:        .asciz "f32_dot"
.Ls_f32_matmul:     .asciz "f32_matmul"
.Ls_f32_matvec:     .asciz "f32_matvec"
.Ls_q8_0_matvec:    .asciz "q8_0_matvec"
.Ls_q4_0_matvec:    .asciz "q4_0_matvec"
.Ls_f32_rms_norm:   .asciz "f32_rms_norm"
.Ls_f32_softmax:    .asciz "f32_softmax"
.Ls_f32_swiglu:     .asciz "f32_swiglu"
.Ls_f32_axpy:       .asciz "f32_axpy"
.Ls_f32_rope:       .asciz "f32_rope"
.Ls_u8_as_f32:      .asciz "u8_as_f32"
.Ls_u8_as_f64:      .asciz "u8_as_f64"
.Ls_u8_as_i64:      .asciz "u8_as_i64"
.Ls_assert:         .asciz "assert"
.Ls_assert_eq:      .asciz "assert_eq"
.Ls_dbg:            .asciz "dbg"
.Ls_u8_write_str:   .asciz "u8_write_str"
.Ls_u8_write_int:   .asciz "u8_write_int"
.Ls_capture_pcs:    .asciz "capture_pcs"
.Ls_symbolicate_pcs: .asciz "symbolicate_pcs"
.Ls_symtab_lookup:  .asciz "symtab_lookup"
.Ls_u8_count_records: .asciz "u8_count_records"
.Ls_u8_gram_add:    .asciz "u8_gram_add"
.Ls_u8_find:        .asciz "u8_find"
.Ls_u8_find_byte:   .asciz "u8_find_byte"
.Ls_u8_eq:          .asciz "u8_eq"
.Ls_u8_le: .asciz "u8_le"
.Ls_u8_put_le: .asciz "u8_put_le"
.Ls_u8_crc32c:      .asciz "u8_crc32c"
.Ls_u8_crc32:       .asciz "u8_crc32"
.Ls_u8_hash:        .asciz "u8_hash"
.Ls_str_hash:       .asciz "str_hash"
.Ls_str_eq:         .asciz "str_eq"
.Ls_hash:           .asciz "hash"
.Ls_eq:             .asciz "eq"
.Ls_hash_i64:       .asciz "hash_i64"
.Ls_sqrt:           .asciz "sqrt"
.Ls_abs:            .asciz "abs"
.Ls_atomic_i64:     .asciz "atomic_i64"
.Ls_atomic_load:    .asciz "atomic_load"
.Ls_atomic_store:   .asciz "atomic_store"
.Ls_atomic_add:     .asciz "atomic_add"
.Ls_atomic_sub:     .asciz "atomic_sub"
.Ls_atomic_swap:    .asciz "atomic_swap"
.Ls_atomic_cas:     .asciz "atomic_cas"
.Ls_load:           .asciz "load"
.Ls_store:          .asciz "store"
.Ls_add:            .asciz "add"
.Ls_sub:            .asciz "sub"
.Ls_swap:           .asciz "swap"
.Ls_cas:            .asciz "cas"
.Ls_panic:          .asciz "panic"
.Ls_breakpoint:     .asciz "breakpoint"
.Ls_asm:            .asciz "asm"
.Ls_asm_word:       .asciz ".word"
.Ls_asm_nop:        .asciz "nop"
.Ls_asm_dmb:        .asciz "dmb ish"
.Ls_asm_isb:        .asciz "isb"
.Ls_asm_yield:      .asciz "yield"
.Ls_asm_cntvct:     .asciz "cntvct"
.Ls_asm_mrs_cnt:    .asciz "mrs x0, cntvct_el0"
.Ls_asm_add_r:      .asciz "add x0, x0, x1"
.Ls_asm_sub_r:      .asciz "sub x0, x0, x1"
.Ls_asm_mul_r:      .asciz "mul x0, x0, x1"
.Ls_asm_and_r:      .asciz "and x0, x0, x1"
.Ls_asm_orr_r:      .asciz "orr x0, x0, x1"
.Ls_asm_eor_r:      .asciz "eor x0, x0, x1"
.Ls_asm_neg:        .asciz "neg x0, x0"
.Ls_asm_rbit:       .asciz "rbit x0, x0"
.Ls_asm_clz:        .asciz "clz x0, x0"
.Ls_asm_rev:        .asciz "rev x0, x0"
.Ls_asm_mov_i:      .asciz "mov x0, #"
.Ls_asm_add_i:      .asciz "add x0, x0, #"
.Ls_asm_sub_i:      .asciz "sub x0, x0, #"
.Ls_asm_lsl_i:      .asciz "lsl x0, x0, #"
.Ls_asm_lsr_i:      .asciz "lsr x0, x0, #"
.Ls_dbg_eval_fn:    .asciz "__rush_dbg_eval__"
.Ls_type_name:      .asciz "type_name"
.Ls_size_of:        .asciz "size_of"
.Ls_field_count:    .asciz "field_count"
.Ls_field_name:     .asciz "field_name"
.Ls_readonly_pre:   .asciz "readonly "
.Ls_struct:         .asciz "struct"
.Ls_main_sym:       .asciz "<main>"
.Ls_thunk_sym:      .asciz "<thunk>"
.Ls_insp_0:         .asciz "{\"structs\":["
.Ls_insp_1:         .asciz "{\"name\":\""
.Ls_insp_2:         .asciz "\",\"fields\":["
.Ls_insp_3:         .asciz "],\"functions\":["
.Ls_insp_4:         .asciz "\",\"async\":"
.Ls_insp_true:      .asciz "true}"
.Ls_insp_false:     .asciz "false}"
.Ls_insp_end:       .asciz "]}\n"
.Ls_insp_qcomma:    .asciz "\",\""
.Ls_insp_quote:     .asciz "\""
.Ls_insp_comma:     .asciz ","
.Ls_insp_rbr:       .asciz "]}"

.Ls_at_line:        .asciz "rush-asm: line "
.Ls_at_column:      .asciz ", column "
.Ls_at_param:       .asciz ", incompatible type for argument "
.Ls_bad_token:       .asciz "rush-asm: error near source byte "
.Ls_disasm_hdr:     .asciz "=== ARM64 JIT Disassembly ===\n"
.Ls_disasm_main:    .asciz "<main>:\n"
.Ls_disasm_fn:      .asciz "<fn "
.Ls_disasm_fn_end:  .asciz ">:\n"
.Ls_disasm_pre:     .asciz "  0x"
.Ls_disasm_sep:     .asciz ":  "
.Ls_disasm_nl:      .asciz "\n"

.Ls_mn_nop:         .asciz "nop"
.Ls_mn_ret:         .asciz "ret"
.Ls_mn_blr16:       .asciz "blr x16"
.Ls_mn_stp_fp:      .asciz "stp x29, x30, [sp, #-16]!"
.Ls_mn_ldp_fp:      .asciz "ldp x29, x30, [sp], #16"
.Ls_mn_stp_19:      .asciz "stp x19, x20, [sp, #-16]!"
.Ls_mn_ldp_19:      .asciz "ldp x19, x20, [sp], #16"
.Ls_mn_mov_fp:      .asciz "mov x29, sp"
.Ls_mn_mov_sp:      .asciz "mov sp, x29"
.Ls_mn_mov_19_0:    .asciz "mov x19, x0"
.Ls_mn_push_x0:     .asciz "str x0, [sp, #-16]!"
.Ls_mn_pop_x0:      .asciz "ldr x0, [sp], #16"
.Ls_mn_pop_x1:      .asciz "ldr x1, [sp], #16"
.Ls_mn_pop_x2:      .asciz "ldr x2, [sp], #16"
.Ls_mn_push_d0:     .asciz "str d0, [sp, #-16]!"
.Ls_mn_pop_d1:      .asciz "ldr d1, [sp], #16"
.Ls_mn_pop_d2:      .asciz "ldr d2, [sp], #16"
.Ls_mn_add:         .asciz "add x0, x1, x0"
.Ls_mn_sub:         .asciz "sub x0, x1, x0"
.Ls_mn_mul:         .asciz "mul x0, x1, x0"
.Ls_mn_add_imm:     .asciz "add x0, x0, #imm"
.Ls_mn_sub_imm:     .asciz "sub x0, x0, #imm"
.Ls_mn_cmp_imm:     .asciz "cmp x0, #imm"
.Ls_mn_cset:        .asciz "cset x0, cond"
.Ls_mn_ldur_x:      .asciz "ldur xr, [x29, #-off]"
.Ls_mn_stur_x:      .asciz "stur xr, [x29, #-off]"
.Ls_mn_ldur_d:      .asciz "ldur d0, [x29, #-off]"
.Ls_mn_stur_d:      .asciz "stur d0, [x29, #-off]"
.Ls_mn_fadd:        .asciz "fadd d0, d1, d0"
.Ls_mn_fsub:        .asciz "fsub d0, d1, d0"
.Ls_mn_fmul:        .asciz "fmul d0, d1, d0"
.Ls_mn_fdiv:        .asciz "fdiv d0, d1, d0"
.Ls_mn_fmadd:       .asciz "fmadd d0, d1, d0, d2"
.Ls_mn_fmsub:       .asciz "fmsub d0, d1, d0, d2"
.Ls_mn_fmov_xd:     .asciz "fmov x0, d0"
.Ls_mn_fmov_dx:     .asciz "fmov d0, x0"
.Ls_mn_scvtf:       .asciz "scvtf d0, x0"
.Ls_mn_cmp_x1_x0:   .asciz "cmp x1, x0"
.Ls_mn_b:           .asciz "b <target>"
.Ls_mn_bl:          .asciz "bl <target>"
.Ls_mn_cbz:         .asciz "cbz x0, <target>"
.Ls_mn_cbnz:        .asciz "cbnz x0, <target>"
.Ls_mn_bcond:       .asciz "b.cond <target>"
.Ls_mn_sub_sp:      .asciz "sub sp, sp, #frame"
.Ls_mn_sub_fp:      .asciz "sub x9, x29, #off"
.Ls_mn_movimm:      .asciz "movz/movk imm"
.Ls_mn_ldp_buf:     .asciz "ldp x1, x3, [x1]"
.Ls_mn_mov_2_0:     .asciz "mov x2, x0"
.Ls_mn_cmp_2_3:     .asciz "cmp x2, x3"
.Ls_mn_cmp_0_1:     .asciz "cmp x0, x1"
.Ls_mn_ldr_1_9:     .asciz "ldr x1, [x9]"
.Ls_mn_ldr_buf_x0:  .asciz "ldr x0, [x1, x2, lsl #3]"
.Ls_mn_ldr_buf_x4:  .asciz "ldr x4, [x1, x2, lsl #3]"
.Ls_mn_str_buf_x0:  .asciz "str x0, [x1, x2, lsl #3]"
.Ls_mn_ldr_buf_d0:  .asciz "ldr d0, [x1, x2, lsl #3]"
.Ls_mn_ldr_buf_d1:  .asciz "ldr d1, [x1, x2, lsl #3]"
.Ls_mn_str_buf_d0:  .asciz "str d0, [x1, x2, lsl #3]"
.Ls_mn_ldrb_w0:     .asciz "ldrb w0, [x1, x2]"
.Ls_mn_ldrb_w4:     .asciz "ldrb w4, [x1, x2]"
.Ls_mn_strb_w0:     .asciz "strb w0, [x1, x2]"
.Ls_mn_add_0_4_0:   .asciz "add x0, x4, x0"
.Ls_mn_fmov_d0_z:   .asciz "fmov d0, xzr"
.Ls_mn_crc32cx:     .asciz "crc32cx w0, wzr, x0"
.Ls_mn_ldp_buf_x0:  .asciz "ldp x1, x3, [x0]"
.Ls_mn_and_0_0_1:   .asciz "and x0, x0, x1"
.Ls_mn_ldr_2_9:     .asciz "ldr x2, [x9]"
.Ls_mn_csel_lt:     .asciz "csel x0, x1, x0, lt"
.Ls_mn_csel_gt:     .asciz "csel x0, x1, x0, gt"
.Ls_mn_word:        .asciz ".word 0x"

.section __DATA,__data
.p2align 3
.Ldis_buf_tbl:
    .quad 0x9A80B020, .Ls_mn_csel_lt
    .quad 0x9A80C020, .Ls_mn_csel_gt
    .quad 0xA9400C21, .Ls_mn_ldp_buf
    .quad 0xA9400C01, .Ls_mn_ldp_buf_x0
    .quad 0xAA0003E2, .Ls_mn_mov_2_0
    .quad 0xEB03005F, .Ls_mn_cmp_2_3
    .quad 0xEB01001F, .Ls_mn_cmp_0_1
    .quad 0x8A010000, .Ls_mn_and_0_0_1
    .quad 0xF9400121, .Ls_mn_ldr_1_9
    .quad 0xF9400122, .Ls_mn_ldr_2_9
    .quad 0xF8627820, .Ls_mn_ldr_buf_x0
    .quad 0xF8627824, .Ls_mn_ldr_buf_x4
    .quad 0xF8227820, .Ls_mn_str_buf_x0
    .quad 0xFC627820, .Ls_mn_ldr_buf_d0
    .quad 0xFC627821, .Ls_mn_ldr_buf_d1
    .quad 0xFC227820, .Ls_mn_str_buf_d0
    .quad 0x38626820, .Ls_mn_ldrb_w0
    .quad 0x38626824, .Ls_mn_ldrb_w4
    .quad 0x38226820, .Ls_mn_strb_w0
    .quad 0x8B000080, .Ls_mn_add_0_4_0
    .quad 0x9E6703E0, .Ls_mn_fmov_d0_z
    .quad 0x9AC05FE0, .Ls_mn_crc32cx
    .quad 0, 0

.p2align 3
.Lcomp_cache:
    .quad 0
.Ljit_cache:
    .quad 0
.Lcomp_atexit_done:
    .long 0

.section __TEXT,__text,regular,pure_instructions
.align 2

// =========================================================================
// Token & Emitter Helpers (x19 = RushComp*)
// =========================================================================

// Never replace the first error with a caller's position. The recursive
// compiler may finish a sibling expression before noticing a rejection.
.macro RUSH_REJECT
    str x16, [sp, #-16]!
    ldr x16, [x19, #COMP_ERR]
    cbnz x16, 99f
    ldr x16, [x19, #COMP_POS]
    add x16, x16, #1
    str x16, [x19, #COMP_ERR]
99:
    ldr x16, [sp], #16
.endm

.macro RUSH_ERR code
    str x16, [sp, #-16]!
    ldr x16, [x19, #COMP_ERR]
    cbnz x16, 99f
    ldr x16, [x19, #COMP_POS]
    add x16, x16, #1
    str x16, [x19, #COMP_ERR]
    mov x16, #\code
    str x16, [x19, #COMP_ERR_CODE]
99:
    ldr x16, [sp], #16
.endm

// x0 = current token ptr (or last EOF token)
.Lcur_tok:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    sub x1, x2, #1
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    add x0, x0, x1
    ret

// w0 = current token kind
.Lpeek_kind:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    mov w0, #TOK_EOF
    ret
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    ldr w0, [x0, x1]
    ret

// x0 = token at (pos + w0_delta), NULL if out of range
.Lpeek_at:
    ldr x1, [x19, #COMP_POS]
    add x1, x1, w0, uxtw
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.lo 1f
    mov x0, #0
    ret
1:
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    add x0, x0, x1
    ret

// w0 = kind at (pos + 1)
.Lpeek_next_kind:
    ldr x1, [x19, #COMP_POS]
    add x1, x1, #1
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 1f
    ldr x0, [x19, #COMP_TOKS]
    lsl x1, x1, #5
    ldr w0, [x0, x1]
    ret
1:
    mov w0, #TOK_EOF
    ret

.Ladvance:
    ldr x0, [x19, #COMP_POS]
    ldr x1, [x19, #COMP_TOK_CNT]
    cmp x0, x1
    b.hs 1f
    add x0, x0, #1
    str x0, [x19, #COMP_POS]
1:
    ret

// w0 = expected kind -> w0 = 1 matched & advanced, 0 otherwise
.Lmatch:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 2f
    ldr x3, [x19, #COMP_TOKS]
    lsl x4, x1, #5
    ldr w5, [x3, x4]
    cmp w5, w0
    b.ne 1f
    add x1, x1, #1
    str x1, [x19, #COMP_POS]
    mov w0, #1
    ret
2:
    cmp w0, #TOK_EOF
    cset w0, eq
    ret
1:
    mov w0, #0
    ret

// w0 = expected kind -> records the failure if missing, returns 0 ok / -1 err
.Lexpect:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lmatch
    cbnz w0, 1f
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    mov w0, #-1
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ldp x29, x30, [sp], #16
    ret

.Lskip_semis:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 3f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
1:
    ldr w5, [x4]
    cmp w5, #TOK_SEMI
    b.ne 2f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    cmp x1, x2
    b.lo 1b
2:
    str x1, [x19, #COMP_POS]
3:
    ret

// Leaf byte-equality helper: x0=a, x1=b, x2=len -> w0=1 if equal, 0 if not.
// Uses only x0..x5.
.Lbytes_eq:
    cmp x2, #8
    b.lo 4f
1:
    ldr x3, [x0], #8
    ldr x4, [x1], #8
    cmp x3, x4
    b.ne 9f
    sub x2, x2, #8
    cmp x2, #8
    b.hs 1b
4:
    tbz x2, #2, 2f
    ldr w3, [x0], #4
    ldr w4, [x1], #4
    cmp w3, w4
    b.ne 9f
2:
    tbz x2, #1, 3f
    ldrh w3, [x0], #2
    ldrh w4, [x1], #2
    cmp w3, w4
    b.ne 9f
3:
    tbz x2, #0, 8f
    ldrb w3, [x0]
    ldrb w4, [x1]
    cmp w3, w4
    b.ne 9f
8:
    mov w0, #1
    ret
9:
    mov w0, #0
    ret

// w0 = tok_eq_cstr(x0_tok, x1_cstr, w2_len) -> 1 eq, 0 ne
.Ltok_eq:
    ldr w3, [x0, #TOK_LEN_OFF]
    cmp w3, w2
    b.ne 1f
    ldr x0, [x0, #TOK_PTR_OFF]
    uxtw x2, w2
    b .Lbytes_eq
1:
    mov w0, #0
    ret

// Returns current word offset in active region in x0
.Lcur_word:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x0, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x0, [x19, #COMP_FN_LEN]
    ret

// Emit 32-bit ARM64 instruction w0 into active code cursor
.Lemit:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.hs .Lemit_oom
    ldr x3, [x19, #COMP_CODE]
    str w0, [x3, x2, lsl #2]
    add x2, x2, #1
    str x2, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #MAX_CODE_WORDS
    b.hs .Lemit_oom
    ldr x3, [x19, #COMP_CODE]
    str w0, [x3, x2, lsl #2]
    add x2, x2, #1
    str x2, [x19, #COMP_FN_LEN]
    ldr x3, [x19, #COMP_FN_HIGH]
    cmp x2, x3
    b.ls 2f
    str x2, [x19, #COMP_FN_HIGH]
2:
    ret

.Lemit_oom:
    mov x0, #-1
    RUSH_REJECT
    ret

// Get last emitted instruction word in w0 (0 if empty)
.Llast_insn:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cbz x2, 2f
    sub x2, x2, #1
    ldr x3, [x19, #COMP_CODE]
    ldr w0, [x3, x2, lsl #2]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.ls 2f
    sub x2, x2, #1
    ldr x3, [x19, #COMP_CODE]
    ldr w0, [x3, x2, lsl #2]
    ret
2:
    mov w0, #0
    ret

// Rewind 1 emitted instruction word
.Lunemit_one:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cbz x2, 2f
    sub x2, x2, #1
    str x2, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.ls 2f
    sub x2, x2, #1
    str x2, [x19, #COMP_FN_LEN]
2:
    ret


// Reserve branch islands at statement boundaries, never between the
// instructions of a peephole pattern or the two words of an AOT literal.
// The normal path executes one unconditional skip per ~512 KiB. The
// anonymous mapping starts zeroed. Unused slots remain unreachable.
.Lreserve_island:
    ldr x9, [x19, #COMP_IS_FN]
    cbz x9, 9f
    ldr x10, [x19, #COMP_FN_LEN]
    ldr x11, [x19, #COMP_ISLAND_LAST]
    sub x11, x10, x11
    cmp x11, #ISLAND_PERIOD_WORDS
    b.lo 9f
    add x12, x10, #(ISLAND_SLOTS + 1)
    cmp x12, #MAX_CODE_WORDS
    b.hs 9f
    ldr x13, [x19, #COMP_ISLAND_COUNT]
    cmp x13, #32
    b.hs 9f
    add x14, x19, #COMP_ISLANDS
    add x14, x14, x13, lsl #3
    add x11, x10, #1
    stp w11, w12, [x14]
    add x13, x13, #1
    str x13, [x19, #COMP_ISLAND_COUNT]
    str x12, [x19, #COMP_ISLAND_LAST]
    movz w11, #0x1400, lsl #16
    add w11, w11, #(ISLAND_SLOTS + 1)
    ldr x9, [x19, #COMP_CODE]
    str w11, [x9, x10, lsl #2]
    str x12, [x19, #COMP_FN_LEN]
    str x12, [x19, #COMP_FN_HIGH]
9:
    ret

// Patch word x0_word_off with branch delta to x1_target_word; w2_kind: 0=B, 1=imm19(cbz/b.cond), 2=BL, 3=ADR
.Lpatch_word:
    cmp w2, #1
    b.hi 80f
    ldr x8, [x19, #COMP_IS_FN]
    cbnz x8, 81f
    str x1, [x19, #COMP_BR_TARGET_MAIN]
    b 80f
81:
    str x1, [x19, #COMP_BR_TARGET_FN]
80:
    ldr x3, [x19, #COMP_CODE]
    ldr w4, [x3, x0, lsl #2]
    sub x5, x1, x0              // word delta
    cbz w2, .Lpw_b
    cmp w2, #1
    b.eq .Lpw_imm19
    cmp w2, #2
    b.eq .Lpw_bl
    // w2 == 3: ADR byte delta = delta * 4
    lsl x5, x5, #2
    and x6, x5, #3              // immlo
    lsl x6, x6, #29
    asr x7, x5, #2
    mov x8, #0x7FFFF
    and x7, x7, x8
    lsl x7, x7, #5
    movz w8, #0x001F
    and w4, w4, w8              // keep rd
    movz w8, #0x1000, lsl #16
    orr w4, w4, w8
    orr w4, w4, w6
    orr w4, w4, w7
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_b:
    movz w6, #0x03FF, lsl #16
    movk w6, #0xFFFF
    and w5, w5, w6
    movz w7, #0x1400, lsl #16
    orr w4, w7, w5
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_bl:
    movz w6, #0x03FF, lsl #16
    movk w6, #0xFFFF
    and w5, w5, w6
    movz w7, #0x9400, lsl #16
    orr w4, w7, w5
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_imm19:
    sbfx x6, x5, #0, #19
    cmp x6, x5
    b.eq .Lpw_short
    // CBZ, CBNZ and B.cond have a signed 19-bit word displacement.
    // Retarget to a reachable B instruction, which can span the mapping.
    // Never silently truncate a branch when a pool is exhausted.
    ldr x9, [x19, #COMP_ISLAND_COUNT]
    add x10, x19, #COMP_ISLANDS
1:
    cbz x9, 3f
    ldp w11, w12, [x10]
    cmp w11, w12
    b.hs 2f
    sub x5, x11, x0
    sbfx x6, x5, #0, #19
    cmp x6, x5
    b.ne 2f
    sub w6, w1, w11
    and w6, w6, #0x03ffffff
    movz w7, #0x1400, lsl #16
    orr w6, w6, w7
    str w6, [x3, x11, lsl #2]
    add w11, w11, #1
    str w11, [x10]
    b .Lpw_short
2:
    add x10, x10, #8
    sub x9, x9, #1
    b 1b
3:
    RUSH_REJECT
    ret
.Lpw_short:
    mov x6, #0x7FFFF
    and x5, x5, x6
    lsl x5, x5, #5
    movz w7, #0xFF00, lsl #16
    movk w7, #0x001F
    and w4, w4, w7
    orr w4, w4, w5
    str w4, [x3, x0, lsl #2]
    ret

// Add FnReloc(x0_patch_word, x1_spec_idx, w2_kind)
.Ladd_reloc:
    ldr x3, [x19, #COMP_NRELOCS]
    cmp x3, #MAX_RELOCS
    b.hs 1f
    mov x4, #COMP_RELOCS_OFF
    add x4, x19, x4
    lsl x5, x3, #5
    add x4, x4, x5
    str x0, [x4, #RELOC_PATCH_OFF]
    str x1, [x4, #RELOC_SPEC_OFF]
    str w2, [x4, #RELOC_KIND_OFF]
    add x3, x3, #1
    str x3, [x19, #COMP_NRELOCS]
    ret
1:
    // Never publish a program with an unpatched call or address.
    mov x3, #-1
    RUSH_REJECT
    ret

// Emit mov xd (w0=reg 0..30), x1 = 64-bit imm
.Lemit_mov64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, w0
    mov x21, x1

    // If fits unsigned 16-bit (or is 0)
    lsr x2, x21, #16
    cbnz x2, 1f
    movz w0, #0xD280, lsl #16
    and x3, x21, #0xFFFF
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit
    b .Lmov64_done
1:
    // If negative fits movn (-1..-65536)
    mvn x2, x21
    lsr x3, x2, #16
    cbnz x3, 2f
    movz w0, #0x9280, lsl #16
    and x4, x2, #0xFFFF
    orr w0, w0, w4, lsl #5
    orr w0, w0, w20
    bl .Lemit
    b .Lmov64_done
2:
    // movz hw=0
    movz w0, #0xD280, lsl #16
    and x3, x21, #0xFFFF
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit

    // hw=1..3 non-zero chunks
    mov w22, #16
3:
    lsr x3, x21, x22
    and x3, x3, #0xFFFF
    cbz x3, 4f
    movz w0, #0xF280, lsl #16
    lsr w4, w22, #4
    lsl w4, w4, #21
    orr w0, w0, w4
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit
4:
    add w22, w22, #16
    cmp w22, #64
    b.lo 3b
.Lmov64_done:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Emit call to absolute runtime address in x0 via x16
.Lemit_call_abs:
    // Session functions have no task group. New runtime helpers must opt in
    // explicitly if safe with a private region in x19.
    ldr x1, [x19, #COMP_SESSION]
    cbnz x1, 1f
    mov x1, #1
    str x1, [x19, #COMP_NEEDS_GROUP]
    b .Lemit_local_call
1:
    mov x1, #-1
    RUSH_REJECT
    ret
.Lemit_local_call:
    // Sticky across every function and chunk, including fallback paths.
    // By default a helper may touch the arena or the current task group.
    mov x1, #1
    str x1, [x19, #COMP_USES_RUNTIME]
.Lemit_pure_call_abs:
    ldr x1, [x19, #COMP_AOT]
    cbnz x1, .Laot_call
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #16
    bl .Lemit_mov64
    // blr x16 = 0xD63F0200
    movz w0, #0xD63F, lsl #16
    movk w0, #0x0200
    bl .Lemit
    ldp x29, x30, [sp], #16
    ret

// Emit local load: w0=slot, w1=ty (TY_FLOAT loads d0, else x0)
.Lemit_load_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, w1
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    cmp w21, #TY_FLOAT
    b.eq 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, x_{21+slot}
    orr w0, w0, w2, lsl #16
    bl .Lemit
    b 2f
0:
    add w2, w20, #1
    lsl w2, w2, #3              // off = (slot+1)*8
    cmp w20, #30
    b.hi .Lll_far
    // ldur [x29, #-off]: imm9 = (-off) & 0x1FF
    neg w3, w2
    and w3, w3, #0x1FF
    cmp w21, #TY_FLOAT
    b.eq 10f
    // ldur x0, [x29, #simm9] = 0xF84003A0 | (imm9 << 12)
    movz w0, #0xF840, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    b 2f
10:
    // ldur d0, [x29, #simm9] = 0xFC4003A0 | (imm9 << 12)
    movz w0, #0xFC40, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    b 2f
.Lll_far:
    // sub x9, x29, #((slot+1)*8)
    movz w0, #0xD100, lsl #16
    movk w0, #0x03A9
    orr w0, w0, w2, lsl #10
    bl .Lemit
    cmp w21, #TY_FLOAT
    b.eq 1f
    // ldr x0, [x9] = 0xF9400120
    movz w0, #0xF940, lsl #16
    movk w0, #0x0120
    bl .Lemit
    b 2f
1:
    // ldr d0, [x9] = 0xFD400120
    movz w0, #0xFD40, lsl #16
    movk w0, #0x0120
    bl .Lemit
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit local store from x0 or d0: w0=slot, w1=ty
.Lemit_store_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, w1
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    cmp w21, #TY_FLOAT
    b.eq 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{21+slot}, x0
    orr w0, w0, w2
    bl .Lemit
    b 2f
0:
    add w2, w20, #1
    lsl w2, w2, #3
    cmp w20, #30
    b.hi .Lsl_far
    neg w3, w2
    and w3, w3, #0x1FF
    cmp w21, #TY_FLOAT
    b.eq 10f
    // stur x0, [x29, #simm9] = 0xF80003A0 | (imm9 << 12)
    movz w0, #0xF800, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    b 2f
10:
    // stur d0, [x29, #simm9] = 0xFC0003A0 | (imm9 << 12)
    movz w0, #0xFC00, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    b 2f
.Lsl_far:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03A9
    orr w0, w0, w2, lsl #10
    bl .Lemit
    cmp w21, #TY_FLOAT
    b.eq 1f
    // str x0, [x9] = 0xF9000120
    movz w0, #0xF900, lsl #16
    movk w0, #0x0120
    bl .Lemit
    b 2f
1:
    // str d0, [x9] = 0xFD000120
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0120
    bl .Lemit
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit local int/ptr load into x<w1_reg> (w1 in 0..30, w0 = slot). Clobbers x9 only if slot > 30.
.Lemit_load_local_reg:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    and w21, w1, #0x1F
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{reg}, x_{21+slot}
    orr w0, w0, w2, lsl #16
    orr w0, w0, w21
    bl .Lemit
    b 2f
0:
    add w2, w20, #1
    lsl w2, w2, #3
    cmp w20, #30
    b.hi 1f
    neg w3, w2
    and w3, w3, #0x1FF
    movz w0, #0xF840, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    orr w0, w0, w21
    bl .Lemit
    b 2f
1:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03A9
    orr w0, w0, w2, lsl #10
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0120
    orr w0, w0, w21
    bl .Lemit
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Helper: w0_kind is assign operator (=, +=, -=, *=, /=, %=, &=, |=, ^=, <<=, >>=) -> w0 = 1/0
.Lis_assign_tok:
    cmp w0, #TOK_EQ
    b.eq 1f
    cmp w0, #TOK_PLUS_EQ
    b.eq 1f
    cmp w0, #TOK_MINUS_EQ
    b.eq 1f
    cmp w0, #TOK_STAR_EQ
    b.eq 1f
    cmp w0, #TOK_SLASH_EQ
    b.eq 1f
    cmp w0, #TOK_PERCENT_EQ
    b.eq 1f
    cmp w0, #TOK_AMP_EQ
    b.eq 1f
    cmp w0, #TOK_PIPE_EQ
    b.eq 1f
    cmp w0, #TOK_CARET_EQ
    b.eq 1f
    cmp w0, #TOK_SHL_EQ
    b.eq 1f
    cmp w0, #TOK_SHR_EQ
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Helper: w0_kind is statement terminator (NEWLINE, SEMI, RBRACE, EOF) -> w0 = 1/0
.Lis_stmt_end_tok:
    cbz w0, 1f
    cmp w0, #TOK_NEWLINE
    b.eq 1f
    cmp w0, #TOK_SEMI
    b.eq 1f
    cmp w0, #TOK_RBRACE
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Helper: w0_kind continues rhs above ==/!= (w1=0) or & (w1=1) -> w0 = 1/0
.Lis_rhs_cont_tok:
    cmp w0, #TOK_LPAREN
    b.eq 1f
    cmp w0, #TOK_LBRACKET
    b.eq 1f
    cmp w0, #TOK_DOT
    b.eq 1f
    cmp w0, #TOK_PIPE
    b.eq 1f
    cmp w0, #TOK_STAR
    b.eq 1f
    cmp w0, #TOK_SLASH
    b.eq 1f
    cmp w0, #TOK_PERCENT
    b.eq 1f
    cmp w0, #TOK_PLUS
    b.eq 1f
    cmp w0, #TOK_MINUS
    b.eq 1f
    cmp w0, #TOK_SHL
    b.eq 1f
    cmp w0, #TOK_SHR
    b.eq 1f
    cmp w0, #TOK_LT
    b.eq 1f
    cmp w0, #TOK_LE
    b.eq 1f
    cmp w0, #TOK_GT
    b.eq 1f
    cmp w0, #TOK_GE
    b.eq 1f
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 1f
    cbz w1, 2f
    cmp w0, #TOK_EQEQ
    b.eq 1f
    cmp w0, #TOK_NEQ
    b.eq 1f
2:
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Scan from (COMP_POS + w0_delta) until statement end; returns w0 = 1 if any assign op appears
.Lhas_assign_before_stmt:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, w0
    mov w22, w0
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, 2f
    cmp w20, w22
    b.eq 10f
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 2f
10:
    ldr w21, [x0, #TOK_KIND_OFF]
    mov w0, w21
    bl .Lis_stmt_end_tok
    cbnz w0, 2f
    mov w0, w21
    bl .Lis_assign_tok
    cbnz w0, 9f
    add w20, w20, #1
    b 1b
2:
    mov w0, #0
    b 8f
9:
    mov w0, #1
8:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Starting at COMP_POS == '[', check [non-assign-expr] assign_op imm16 stmt_end.
// Returns w0 = 1 and x1 = imm16, or w0 = 0.
.Lcheck_idx_imm_rhs:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #1
    mov w21, #1
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, .Lcir_no
    ldr w2, [x0, #TOK_KIND_OFF]
    cmp w2, #TOK_LBRACKET
    b.ne 2f
    add w21, w21, #1
    b 5f
2:
    cmp w2, #TOK_RBRACKET
    b.ne 3f
    sub w21, w21, #1
    cbz w21, 6f
    b 5f
3:
    mov w0, w2
    bl .Lis_assign_tok
    cbnz w0, .Lcir_no
5:
    add w20, w20, #1
    b 1b
6:
    add w0, w20, #2
    bl .Lpeek_at
    cbz x0, .Lcir_no
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_INT
    b.ne .Lcir_no
    ldr x21, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x21, x1
    b.hi .Lcir_no
    add w0, w20, #3
    bl .Lpeek_at
    cbz x0, .Lcir_yes
    ldr w0, [x0, #TOK_KIND_OFF]
    bl .Lis_stmt_end_tok
    cbz w0, .Lcir_no
.Lcir_yes:
    mov w0, #1
    mov x1, x21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lcir_no:
    mov w0, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit stack push: w0 = ty (TY_FLOAT pushes d0, else x0)
.Lemit_push:
    cmp w0, #TY_FLOAT
    b.eq 1f
    // str x0, [sp, #-16]! = 0xF81F0FE0
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0
    b .Lemit
1:
    // str d0, [sp, #-16]! = 0xFC1F0FE0
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0
    b .Lemit

// Emit cbz x0, #0 OR fuse preceding `cset x0, cond` into `b.<inv_cond> #0`.
// Returns x0 = word index to patch with .Lpatch_word(..., w2=1).
.Lemit_cbz_or_fuse_cset:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lcur_word
    mov x20, x0
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    cbz x20, 2f
    ldr x2, [x19, #COMP_BR_TARGET_MAIN]
    cmp x20, x2
    b.eq 2f
    b 3f
1:
    mov x1, #FN_REGION_START_WORD
    cmp x20, x1
    b.ls 2f
    ldr x2, [x19, #COMP_BR_TARGET_FN]
    cmp x20, x2
    b.eq 2f
3:
    sub x1, x20, #1
    ldr x2, [x19, #COMP_CODE]
    ldr w3, [x2, x1, lsl #2]
    movz w4, #0xFFFF, lsl #16
    movk w4, #0x0FFF
    and w4, w3, w4
    movz w5, #0x9A9F, lsl #16
    movk w5, #0x07E0
    cmp w4, w5
    b.ne 2f
    ubfx w3, w3, #12, #4
    movz w4, #0x5400, lsl #16
    orr w4, w4, w3              // b.<inv_cond> #0
    str w4, [x2, x1, lsl #2]
    mov x0, x1
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    movz w0, #0xB400, lsl #16   // cbz x0, #0
    bl .Lemit
    mov x0, x20
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit `mov x1, x0` OR rewrite preceding `mov x0, xR` into `mov x1, xR`.
.Lemit_mov_x1_x0:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_word
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    cbz x0, 2f
    ldr x2, [x19, #COMP_BR_TARGET_MAIN]
    cmp x0, x2
    b.eq 2f
    b 3f
1:
    mov x1, #FN_REGION_START_WORD
    cmp x0, x1
    b.ls 2f
    ldr x2, [x19, #COMP_BR_TARGET_FN]
    cmp x0, x2
    b.eq 2f
3:
    sub x1, x0, #1
    ldr x2, [x19, #COMP_CODE]
    ldr w3, [x2, x1, lsl #2]
    movz w4, #0xFFE0, lsl #16
    movk w4, #0xFFFF
    and w4, w3, w4
    movz w5, #0xAA00, lsl #16
    movk w5, #0x03E0
    cmp w4, w5
    b.ne 2f
    orr w3, w3, #1              // mov x1, xR
    str w3, [x2, x1, lsl #2]
    ldp x29, x30, [sp], #16
    ret
2:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    ldp x29, x30, [sp], #16
    ret

// Shared base JIT prologue: stp x29,x30,[sp,#-80]!; mov x29,sp; stp x19..x26
.Lemit_base_prologue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    movz w0, #0xA9BB, lsl #16
    movk w0, #0x7BFD            // stp x29, x30, [sp, #-80]!
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FD            // mov x29, sp
    bl .Lemit
    movz w0, #0xA901, lsl #16
    movk w0, #0x53F3            // stp x19, x20, [sp, #16]
    bl .Lemit
    movz w0, #0xA902, lsl #16
    movk w0, #0x5BF5            // stp x21, x22, [sp, #32]
    bl .Lemit
    movz w0, #0xA903, lsl #16
    movk w0, #0x63F7            // stp x23, x24, [sp, #48]
    bl .Lemit
    movz w0, #0xA904, lsl #16
    movk w0, #0x6BF9            // stp x25, x26, [sp, #64]
    bl .Lemit
    ldp x29, x30, [sp], #16
    ret

// Shared base JIT epilogue: mov sp,x29; ldp x19..x26; ldp x29,x30,[sp],#80; ret
.Lemit_base_epilogue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    movz w0, #0x9100, lsl #16
    movk w0, #0x03BF            // mov sp, x29
    bl .Lemit
    movz w0, #0xA941, lsl #16
    movk w0, #0x53F3            // ldp x19, x20, [sp, #16]
    bl .Lemit
    movz w0, #0xA942, lsl #16
    movk w0, #0x5BF5            // ldp x21, x22, [sp, #32]
    bl .Lemit
    movz w0, #0xA943, lsl #16
    movk w0, #0x63F7            // ldp x23, x24, [sp, #48]
    bl .Lemit
    movz w0, #0xA944, lsl #16
    movk w0, #0x6BF9            // ldp x25, x26, [sp, #64]
    bl .Lemit
    movz w0, #0xA8C5, lsl #16
    movk w0, #0x7BFD            // ldp x29, x30, [sp], #80
    bl .Lemit
    movz w0, #0xD65F, lsl #16
    movk w0, #0x03C0
    bl .Lemit
    ldp x29, x30, [sp], #16
    ret

// =========================================================================
// Symbol Table: Locals, Captures, FnDef, FnSpec
// =========================================================================

// Find token x0_tok in locals array (x1_arr, x2_count), searching top-down
// Returns x0 = LocalEntry* or 0 (leaf, zero stack frame)
.Lfind_local_in:
    cbz x2, 3f
    ldr x6, [x0, #TOK_VAL_OFF]
    ldr w7, [x0, #TOK_LEN_OFF]
    ldr x8, [x0, #TOK_PTR_OFF]
    lsl x9, x2, #5
    add x9, x1, x9
1:
    sub x9, x9, #LOC_SIZE
    ldr x10, [x9, #LOC_HASH_OFF]
    cmp x10, x6
    b.ne 2f
    ldr w10, [x9, #LOC_LEN_OFF]
    cmp w10, w7
    b.ne 2f
    ldr x11, [x9, #LOC_PTR_OFF]
    mov x12, x8
    uxtw x13, w7
    cmp x13, #8
    b.lo 4f
11:
    ldr x14, [x11], #8
    ldr x15, [x12], #8
    cmp x14, x15
    b.ne 2f
    sub x13, x13, #8
    cmp x13, #8
    b.hs 11b
4:
    tbz x13, #2, 5f
    ldr w14, [x11], #4
    ldr w15, [x12], #4
    cmp w14, w15
    b.ne 2f
5:
    tbz x13, #1, 6f
    ldrh w14, [x11], #2
    ldrh w15, [x12], #2
    cmp w14, w15
    b.ne 2f
6:
    tbz x13, #0, 7f
    ldrb w14, [x11]
    ldrb w15, [x12]
    cmp w14, w15
    b.ne 2f
7:
    mov x0, x9
    ret
2:
    cmp x9, x1
    b.ne 1b
3:
    mov x0, #0
    ret

// Helpers for flow-sensitive move/freeze tracking over up to 64 locals.
// Return x0 = bitmask of active (non-retired) slots in current scope.
.Lactive_locals_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, #0
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr x6, [x5, #LOC_HASH_OFF]
    cbnz x6, 3f
    ldr w6, [x5, #LOC_LEN_OFF]
    cbz w6, 4f
3:
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
4:
    add x3, x3, #1
    b 1b
2:
    ret


// Return x0 = bitmask of LOC_MOVED_BIT across current scope [0..COMP_SCOPE_N-1].
.Lsave_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, #0
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w6, [x5, #LOC_MUT_OFF]
    tbz w6, #1, 3f
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
3:
    add x3, x3, #1
    b 1b
2:
    ret


// Restore LOC_MOVED_BIT across current scope from bitmask x0 (preserving LOC_MUT_BIT).
.Lrestore_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w6, [x5, #LOC_MUT_OFF]
    bic w6, w6, #LOC_MOVED_BIT
    lsr x7, x0, x3
    and w7, w7, #1
    orr w6, w6, w7, lsl #1
    str w6, [x5, #LOC_MUT_OFF]
    add x3, x3, #1
    b 1b
2:
    ret


// OR LOC_MOVED_BIT across current scope with bitmask x0 (preserving existing bits).
.Lmerge_moved_mask:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
1:
    cmp x3, x2
    b.hs 2f
    lsl x4, x3, #5
    add x5, x1, x4
    lsr x7, x0, x3
    tbz x7, #0, 3f
    ldr w6, [x5, #LOC_MUT_OFF]
    orr w6, w6, #LOC_MOVED_BIT
    str w6, [x5, #LOC_MUT_OFF]
3:
    add x3, x3, #1
    b 1b
2:
    ret

// Capture rhs expression start: returns x0 = start COMP_POS, x1 = cur_tok if TOK_IDENT else 0
.Lcapture_rhs_start:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    mov x1, x0
    b 2f
1:
    mov x1, #0
2:
    ldr x0, [x19, #COMP_POS]
    ldp x29, x30, [sp], #16
    ret

// Auto-move a bare non-shareable identifier parsed between x0_start_pos and COMP_POS.
// x0 = start_pos, x1 = start_tok (or 0), w2 = skip_slot (-1 or dest slot) -> w0 = 0 ok / -1 err
.Ltry_move_bare_ident:
    cbz x1, .Ltmbi_fast_ok
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne .Ltmbi_fast_ok
    mov x0, x1
    mov w1, w2
// Move non-shareable local or captured identifier token x0 (w1 = skip_slot or -1).
.Ltry_move_ident_tok:
    cbz x0, .Ltmbi_fast_ok
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0                 // ident tok
    mov w21, w1                 // skip_slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Ltmbi_parent
    mov x22, x0                 // LocalEntry*
    ldr w23, [x22, #LOC_SLOT_OFF]
    cmn w21, #1
    b.eq 1f
    cmp w23, w21
    b.eq .Ltmbi_ok
1:
    ldr w0, [x22, #LOC_TY_OFF]
    bl .Lis_shareable
    cbnz w0, .Ltmbi_ok
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    lsr x9, x9, x23
    tbnz x9, #0, .Ltmbi_err
    ldr w9, [x22, #LOC_MUT_OFF]
    orr w9, w9, #LOC_MOVED_BIT
    str w9, [x22, #LOC_MUT_OFF]
    b .Ltmbi_ok
.Ltmbi_parent:
    ldr x1, [x19, #COMP_PARENT_PTR]
    cbz x1, .Ltmbi_ok
    ldr x2, [x19, #COMP_PARENT_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Ltmbi_ok
    ldr w23, [x0, #LOC_SLOT_OFF]
    ldr w0, [x0, #LOC_TY_OFF]
    bl .Lis_shareable
    cbnz w0, .Ltmbi_ok
    ldr x5, [x19, #COMP_CAP_PTR]
    ldr x6, [x19, #COMP_CAP_N]
    mov x7, #0
2:
    cmp x7, x6
    b.hs .Ltmbi_ok
    lsl x8, x7, #4
    add x9, x5, x8
    ldr w10, [x9, #0]
    cmp w10, w23
    b.eq 3f
    add x7, x7, #1
    b 2b
3:
    mov w10, #1
    str w10, [x9, #12]
    b .Ltmbi_ok
.Ltmbi_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #-1
    b .Ltmbi_ret
.Ltmbi_ok:
    mov w0, #0
.Ltmbi_ret:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltmbi_fast_ok:
    mov w0, #0
    ret

// Check if expression starting at tok_idx x0 is a freshly allocated container/constructor literal.
// Returns w0 = 1 if fresh allocation, 0 otherwise. Does not modify COMP_POS.
.Lis_fresh_alloc_start:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    ldr x20, [x19, #COMP_TOKS]
    ldr x21, [x19, #COMP_TOK_CNT]
    cmp x0, x21
    b.hs .Lifa_no
    lsl x9, x0, #5
    add x22, x20, x9            // tok0
    ldr w9, [x22, #TOK_KIND_OFF]
    cmp w9, #TOK_LBRACE
    b.ne 1f
    // Fresh record literal: `{ ident : ... }`
    add x10, x0, #2
    cmp x10, x21
    b.hs .Lifa_no
    add x11, x22, #TOK_SIZE
    ldr w9, [x11, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne .Lifa_no
    add x11, x11, #TOK_SIZE
    ldr w9, [x11, #TOK_KIND_OFF]
    cmp w9, #TOK_COLON
    b.eq .Lifa_yes
    b .Lifa_no
1:
    cmp w9, #TOK_LPAREN
    b.ne 2f
    // Fresh tuple literal iff top-level comma inside balanced parens
    add x10, x0, #1
    mov w11, #1                 // paren depth
10:
    cmp x10, x21
    b.hs .Lifa_no
    lsl x12, x10, #5
    ldr w13, [x20, x12]
    cmp w13, #TOK_LPAREN
    b.ne 11f
    add w11, w11, #1
    b 19f
11:
    cmp w13, #TOK_RPAREN
    b.ne 12f
    sub w11, w11, #1
    cbz w11, .Lifa_no
    b 19f
12:
    cmp w13, #TOK_COMMA
    b.ne 19f
    cmp w11, #1
    b.eq .Lifa_yes
19:
    add x10, x10, #1
    b 10b
2:
    cmp w9, #TOK_IDENT
    b.ne .Lifa_no
    add x10, x0, #1
    cmp x10, x21
    b.hs .Lifa_no
    add x11, x22, #TOK_SIZE
    ldr w21, [x11, #TOK_KIND_OFF]
    cmp w21, #TOK_LPAREN
    b.ne 3f
    mov x0, x22
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    mov x0, x22
    adrp x1, .Ls_array@PAGE
    add x1, x1, .Ls_array@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, .Lifa_yes
    b .Lifa_no
3:
    cmp w21, #TOK_LBRACE
    b.eq 4f
    cmp w21, #TOK_LT
    b.ne 5f
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lifa_yes
    b .Lifa_no
4:
    mov x0, x22
    bl .Lfind_struct
    cmp x0, #0
    b.ge .Lifa_yes
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lifa_yes
    b .Lifa_no
5:
    cmp w21, #TOK_DOT
    b.ne .Lifa_no
    mov x0, x22
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbnz x0, .Lifa_no
    mov x0, x22
    bl .Lfind_struct
    cmp x0, #0
    b.lt 6f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lifa_yes
    b .Lifa_no
6:
    mov x0, x22
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lifa_no
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    ldr w9, [x2, #GSDEF_IS_ENUM_OFF]
    cbnz w9, .Lifa_yes
.Lifa_no:
    mov w0, #0
    b .Lifa_ret
.Lifa_yes:
    mov w0, #1
.Lifa_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret


// Add or update local in current scope: x0_tok (can be NULL for anonymous), w1_ty -> returns w0 = slot
.Ladd_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    mov w21, w1
    cbz x20, 1f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, 1f
    str w21, [x0, #LOC_TY_OFF]
    ldr w9, [x19, #COMP_REGION_DEPTH]
    lsl w9, w9, #8
    str w9, [x0, #LOC_MUT_OFF]
    ldr w0, [x0, #LOC_SLOT_OFF]
    b .Lal_clear_outer
1:
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x1, [x19, #COMP_SCOPE_PTR]
    // Reuse any retired slot (LOC_HASH_OFF == 0 && LOC_LEN_OFF == 0) before growing COMP_SCOPE_N
    mov x7, #0
.Lal_scan:
    cmp x7, x2
    b.hs .Lal_grow
    lsl x3, x7, #5
    add x8, x1, x3
    ldr x9, [x8, #LOC_HASH_OFF]
    cbnz x9, .Lal_scan_next
    ldr w9, [x8, #LOC_LEN_OFF]
    cbnz w9, .Lal_scan_next
    mov x2, x7
    mov x1, x8
    mov w7, #1                  // reused = 1
    b .Lal_prep
.Lal_scan_next:
    add x7, x7, #1
    b .Lal_scan
.Lal_grow:
    cmp x2, #MAX_LOCALS
    b.hs 3f
    lsl x3, x2, #5
    add x1, x1, x3
    mov w7, #0                  // reused = 0
.Lal_prep:
    cbz x20, .Lal_anon
    ldr x4, [x20, #TOK_VAL_OFF]
    ldr x5, [x20, #TOK_PTR_OFF]
    ldr w6, [x20, #TOK_LEN_OFF]
    b .Lal_fill
.Lal_anon:
    mov x4, #1                  // active anon sentinel (retired slots have hash=0, len=0)
    mov x5, #0
    mov w6, #0
.Lal_fill:
    str x4, [x1, #LOC_HASH_OFF]
    str x5, [x1, #LOC_PTR_OFF]
    str w6, [x1, #LOC_LEN_OFF]
    str w21, [x1, #LOC_TY_OFF]
    str w2, [x1, #LOC_SLOT_OFF]
    ldr w9, [x19, #COMP_REGION_DEPTH]
    lsl w9, w9, #8
    str w9, [x1, #LOC_MUT_OFF]
    cbnz w7, 11f
    add x3, x2, #1
    str x3, [x19, #COMP_SCOPE_N]
11:
    mov w0, w2
.Lal_clear_outer:
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    mov x10, #1
    lsl x10, x10, x0
    bic x9, x9, x10
    str x9, [x19, #COMP_LOOP_OUTER_MASK]
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
3:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #0
    b 2b

// Resolve local x0_tok for read (local OR parent capture):
// Returns w0 = slot_or_cap_idx, w1 = ty, w2 = is_capture (0=local, 1=cap), or w1 = -1 if missing
.Lresolve_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 1f
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Lres_miss
    ldr w1, [x0, #LOC_TY_OFF]
    ldr w0, [x0, #LOC_SLOT_OFF]
    mov w2, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    // Try parent scope capture
    ldr x1, [x19, #COMP_PARENT_PTR]
    cbz x1, .Lres_miss
    ldr x2, [x19, #COMP_PARENT_N]
    mov x0, x20
    bl .Lfind_local_in
    cbz x0, .Lres_miss
    ldr w9, [x0, #LOC_MUT_OFF]
    tbnz w9, #1, .Lres_miss
    ldr w3, [x0, #LOC_SLOT_OFF]       // parent slot
    ldr w4, [x0, #LOC_TY_OFF]         // parent ty
    ldr x9, [x19, #COMP_PAR_BORROW_RO]
    cbz x9, 10f
    mov w21, w3
    mov w0, w4
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w4, w0
    mov w3, w21
10:
    // Search COMP_CAP_PTR for existing capture with parent slot w3
    ldr x5, [x19, #COMP_CAP_PTR]
    ldr x6, [x19, #COMP_CAP_N]
    mov x7, #0
2:
    cmp x7, x6
    b.hs 3f
    lsl x8, x7, #4                    // CapEntry = 16B: [0]=parent_slot(u32), [4]=ty(u32), [8]=cap_slot(u32)
    ldr w9, [x5, x8]
    cmp w9, w3
    b.ne 4f
    add x9, x5, x8
    ldr w10, [x9, #12]
    cbnz w10, .Lres_miss
    mov w0, w7
    mov w1, w4
    mov w2, #1
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
4:
    add x7, x7, #1
    b 2b
3:
    cmp x6, #32
    b.hs .Lres_miss
    lsl x8, x6, #4
    add x9, x5, x8
    str w3, [x9, #0]
    str w4, [x9, #4]
    str w6, [x9, #8]
    str wzr, [x9, #12]
    add x7, x6, #1
    str x7, [x19, #COMP_CAP_N]
    mov w0, w6
    mov w1, w4
    mov w2, #1
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lres_miss:
    mov w0, #0
    mov w1, #-1
    mov w2, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Input: x0 = tok_idx. Output: w0 = 1 iff COMP_TEST_MODE != 0 and [start, end) contains tok_idx.
// Leaf helper: preserves x19 and all callee-saved registers; clobbers x9..x12.
.Ltok_in_testable_range:
    ldr x9, [x19, #COMP_TEST_MODE]
    cbz x9, 9f
    ldr x9, [x19, #COMP_NTESTABLE_RANGES]
    cbz x9, 9f
    add x10, x19, #COMP_TESTABLE_RANGES
1:
    ldp x11, x12, [x10], #16
    cmp x0, x11
    b.lo 2f
    cmp x0, x12
    b.lo 8f
2:
    subs x9, x9, #1
    b.ne 1b
9:
    mov w0, #0
    ret
8:
    mov w0, #1
    ret

// Both definition headers start with {hash, text, length}. Use separate
// open-address directories, at most half full. IDs are one-based in the
// buckets. Equal hashes still require equal spelling. The first definition
// wins, just like walking the declaration list in source order.
.Lfind_struct:
    add x1, x19, #COMP_STRUCT_INDEX
    mov w2, #1023
    add x3, x19, #COMP_STRUCTS_OFF
    mov w4, #11
    b .Llookup_name
.Lfind_fn:
    add x1, x19, #COMP_FN_INDEX
    mov w2, #16383
    add x3, x19, #COMP_FNS_OFF
    mov w4, #6
.Llookup_name:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    mov x20, x0
    mov x24, x1
    mov w25, w2
    mov x26, x3
    mov w27, w4
    ldr x23, [x20, #TOK_VAL_OFF]
    eor x21, x23, x23, lsr #32
1:
    and w21, w21, w25
    ldr w22, [x24, x21, lsl #2]
    cbz w22, 3f
    sub w22, w22, #1
    lsl x5, x22, x27
    add x5, x26, x5
    ldr x4, [x5, #FNDEF_HASH_OFF]
    cmp x4, x23
    b.ne 2f
    ldr w2, [x5, #FNDEF_LEN_OFF]
    ldr w6, [x20, #TOK_LEN_OFF]
    cmp w2, w6
    b.ne 2f
    ldr x0, [x5, #FNDEF_PTR_OFF]
    ldr x1, [x20, #TOK_PTR_OFF]
    uxtw x2, w2
    bl .Lbytes_eq
    cbz w0, 2f
    cmp w27, #6
    b.ne .Lln_match
    lsl x5, x22, #6
    add x5, x26, x5
    ldr w9, [x5, #FNDEF_ASYNC_OFF]
    tbnz w9, #1, .Lln_match             // FNDEF_PUB_BIT set -> visible everywhere
    tbz w9, #3, 21f
    ldr x10, [x19, #COMP_TEST_MODE]
    cbnz x10, .Lln_match                // pub(test) fn -> visible under --test
21:
    ldr x10, [x19, #COMP_USER_TOK]
    ldr x11, [x5, #FNDEF_TOK_OFF]
    cmp x11, x10
    b.hs .Lln_match                     // user-defined fn -> visible
    ldr x9, [x19, #COMP_TOKS]
    cmp x20, x9
    b.lo .Lln_match
    sub x9, x20, x9
    lsr x9, x9, #5
    ldr x11, [x19, #COMP_TOK_CNT]
    cmp x9, x11
    b.hs .Lln_match
    cmp x9, x10
    b.lo .Lln_match
    ldr x0, [x5, #FNDEF_TOK_OFF]
    bl .Ltok_in_testable_range
    cbnz w0, .Lln_match
    b 2f                        // private stdlib fn called from user code -> hide
.Lln_match:
    mov x0, x22
    b 4f
2:
    add w21, w21, #1
    b 1b
3:
    mov x0, #-1
4:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// x0: lexer hash, x1: buckets, w2: mask, w3: index + 1.
.Lindex_name:
    eor x0, x0, x0, lsr #32
1:
    and w0, w0, w2
    ldr w4, [x1, x0, lsl #2]
    cbz w4, 2f
    add w0, w0, #1
    b 1b
2:
    str w3, [x1, x0, lsl #2]
    ret

// Find field x1_tok on struct x0_sid -> returns x0 = field_idx (or -1), w1 = field_ty, w2 = is_readonly
.Lfind_struct_field:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x1                 // field tok
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    mov x24, x2                 // StructDef*
    ldr w9, [x24, #SDEF_IS_ENUM_OFF]
    cbnz w9, 3f                 // enums do not expose struct fields via '.'
    ldr w9, [x24, #SDEF_IS_TUPLE_OFF]
    cbnz w9, 3f                 // tuples use numeric .0/.1, not named fields
    ldr w21, [x2, #SDEF_NFIELDS_OFF]
    add x22, x2, #SDEF_FIELDS_OFF
    mov x23, #0
    ldr x11, [x20, #TOK_VAL_OFF]
    ldr w12, [x20, #TOK_LEN_OFF]
    ldr x13, [x20, #TOK_PTR_OFF]
1:
    cmp x23, x21
    b.hs 3f
    lsl x3, x23, #5
    add x4, x22, x3
    ldr x5, [x4, #SFLD_HASH_OFF]
    cmp x5, x11
    b.ne 2f
    ldr w5, [x4, #SFLD_LEN_OFF]
    cmp w5, w12
    b.ne 2f
    mov x9, x4
    ldr x0, [x4, #SFLD_PTR_OFF]
    mov x1, x13
    uxtw x2, w5
    bl .Lbytes_eq
    mov x4, x9
    cbz w0, 2f
    ldr w9, [x4, #SFLD_PRIV_OFF]
    tbz w9, #0, 5f
    tbz w9, #2, 51f
    ldr x10, [x19, #COMP_TEST_MODE]
    cbnz x10, 5f
51:
    ldr x10, [x19, #COMP_USER_TOK]
    ldr x11, [x24, #SDEF_BODY_TOK_OFF]
    cmp x11, x10
    b.hs 5f
    ldr x9, [x19, #COMP_TOKS]
    sub x9, x20, x9
    lsr x9, x9, #5
    cmp x9, x10
    b.lo 5f
    ldr w10, [x24, #SDEF_TESTABLE_OFF]
    cbnz w10, 5f
    ldr w10, [x24, #SDEF_GEN_ID_OFF]
    cbz w10, 52f
    sub w10, w10, #1
    add x11, x19, #COMP_GSTRUCTS_OFF
    lsl x12, x10, #8
    add x11, x11, x12
    ldr w10, [x11, #GSDEF_TESTABLE_OFF]
    cbnz w10, 5f
52:
    ldr x0, [x24, #SDEF_BODY_TOK_OFF]
    bl .Ltok_in_testable_range
    cbz w0, 3f
5:
    ldr w1, [x4, #SFLD_TY_OFF]
    ldr w0, [x4, #SFLD_IDX_OFF]
    ldr w2, [x24, #SDEF_IS_CONST_OFF]
    ldr w9, [x4, #SFLD_PRIV_OFF]
    ubfx w9, w9, #1, #1
    orr w2, w2, w9
    b 4f
2:
    add x23, x23, #1
    b 1b
3:
    mov x0, #-1
    mov w1, #TY_INT
    mov w2, #0
4:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

#include "generics.inc"
#include "enum.inc"
#include "tuple.inc"
#include "record.inc"

// Skip balanced { ... } starting at cur pos (if at '{', advances past matching '}')
.Lskip_brace_block:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 9f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
    ldr w5, [x4]
    cmp w5, #TOK_LBRACE
    b.ne 9f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
1:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.ne 2f
    add w6, w6, #1
    b 3f
2:
    cmp w5, #TOK_RBRACE
    b.ne 3f
    sub w6, w6, #1
3:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
8:
    str x1, [x19, #COMP_POS]
9:
    ret

// Skip balanced ( ... ) starting at cur pos; returns w0 = 1 if any '=' at paren depth 1.
.Lskip_paren_check_def:
    mov w0, #0
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    cmp x1, x2
    b.hs 9f
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
    ldr w5, [x4]
    cmp w5, #TOK_LPAREN
    b.ne 9f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
1:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LPAREN
    b.ne 2f
    add w6, w6, #1
    b 3f
2:
    cmp w5, #TOK_RPAREN
    b.ne 21f
    sub w6, w6, #1
    b 3f
21:
    cmp w6, #1
    b.ne 3f
    cmp w5, #TOK_EQ
    b.ne 3f
    mov w0, #1
3:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
8:
    str x1, [x19, #COMP_POS]
9:
    ret

// Skip default argument expression after '=', stopping before ',' or ')' at delimiter depth 0.
.Lskip_default_expr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, #0
1:
    bl .Lpeek_kind
    cbz w0, 9f
    cbnz w20, 2f
    cmp w0, #TOK_COMMA
    b.eq 9f
    cmp w0, #TOK_RPAREN
    b.eq 9f
2:
    cmp w0, #TOK_LPAREN
    b.eq 3f
    cmp w0, #TOK_LBRACKET
    b.eq 3f
    cmp w0, #TOK_LBRACE
    b.eq 3f
    cmp w0, #TOK_RPAREN
    b.eq 4f
    cmp w0, #TOK_RBRACKET
    b.eq 4f
    cmp w0, #TOK_RBRACE
    b.ne 5f
4:
    cbz w20, 5f
    sub w20, w20, #1
    b 5f
3:
    add w20, w20, #1
5:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse remaining default argument expressions at call site for FnDef[w0] after explicit argc in w1.
// Inputs: w0=fn_idx, w1=argc, x2=arg_mask_lo, x3=arg_mask_hi, x4=has_explicit_targs, x5=targs_lo, x6=targs_hi
// Outputs: w0=new_argc, x1=new_arg_mask_lo, x2=new_arg_mask_hi
.Lfill_default_args:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    // [80]=COMP_POS, [88]=COMP_PENDING_GT, [96]=COMP_SCOPE_N, [104]=COMP_PARENT_N
    mov w20, w0                 // fn_idx
    mov w21, w1                 // argc
    mov x22, x2                 // arg_mask_lo
    mov x23, x3                 // arg_mask_hi
    mov x25, x4                 // has_explicit_targs
    mov x26, x5                 // targs_lo
    mov x27, x6                 // targs_hi

    ldr x9, [x19, #COMP_POS]
    ldr x10, [x19, #COMP_PENDING_GT]
    ldr x11, [x19, #COMP_SCOPE_N]
    ldr x12, [x19, #COMP_PARENT_N]
    stp x9, x10, [sp, #80]
    stp x11, x12, [sp, #96]

    str xzr, [x19, #COMP_PENDING_GT]
    add x9, x19, #COMP_FNS_OFF
    lsl x10, x20, #6
    add x9, x9, x10
    ldr x10, [x9, #FNDEF_TOK_OFF]
    add x10, x10, #1
    str x10, [x19, #COMP_POS]

    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 0f
    bl .Lskip_angle_block
    str xzr, [x19, #COMP_PENDING_GT]
0:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lfda_done
    mov w24, #0                 // param_idx
.Lfda_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lfda_done
    cbz w0, .Lfda_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lfda_done
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 1f
    bl .Lskip_type_annot
1:
    cmp w24, w21
    b.hs .Lfda_need
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, .Lfda_next
    bl .Lskip_default_expr
    b .Lfda_next
.Lfda_need:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, .Lfda_done
    cmp w21, #8
    b.hs .Lfda_done
    str xzr, [x19, #COMP_SCOPE_N]
    str xzr, [x19, #COMP_PARENT_N]
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr x11, [sp, #96]
    ldr x12, [sp, #104]
    str x11, [x19, #COMP_SCOPE_N]
    str x12, [x19, #COMP_PARENT_N]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lfda_done
    mov w1, w20
    mov w2, w21
    mov x3, x25
    mov x4, x26
    mov x5, x27
    bl .Lmaybe_coerce_arg_to_dyn
    mov w9, w0
    and x10, x9, #0xFFFF
    lsl w11, w21, #4
    lsl x10, x10, x11
    tbnz w21, #2, 2f
    orr x22, x22, x10
    b 3f
2:
    orr x23, x23, x10
3:
    mov w0, w9
    bl .Lemit_push
    add w21, w21, #1
.Lfda_next:
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lfda_loop
.Lfda_done:
    ldp x11, x12, [sp, #96]
    str x11, [x19, #COMP_SCOPE_N]
    str x12, [x19, #COMP_PARENT_N]
    ldp x9, x10, [sp, #80]
    str x9, [x19, #COMP_POS]
    str x10, [x19, #COMP_PENDING_GT]
    mov w0, w21
    mov x1, x22
    mov x2, x23
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
.Lskip_paren_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 9f
    bl .Ladvance
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lpeek_kind
    cbz w0, 9f
    cmp w0, #TOK_LPAREN
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RPAREN
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse optional field modifiers ('pub', 'pub(test)', 'priv', 'readonly' in any order)
// -> w0 = SFLD_PRIV_BIT | SFLD_CONST_BIT | SFLD_TEST_PUB_BIT (private by default)
.Lparse_field_mods:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #SFLD_PRIV_BIT
1:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_READONLY
    b.ne 2f
    orr w20, w20, #SFLD_CONST_BIT
    bl .Ladvance
    b 1b
2:
    cmp w0, #TOK_IDENT
    b.ne 9f
    bl .Lcur_tok
    adrp x1, .Ls_pub@PAGE
    add x1, x1, .Ls_pub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 5f
    ldr x21, [x19, #COMP_POS]
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 4f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 29f
    bl .Lcur_tok
    adrp x1, .Ls_test@PAGE
    add x1, x1, .Ls_test@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 29f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne 29f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.eq 3f
    cmp w0, #TOK_KW_READONLY
    b.eq 3f
29:
    str x21, [x19, #COMP_POS]
    b 9f
3:
    orr w20, w20, #SFLD_PRIV_BIT
    orr w20, w20, #SFLD_TEST_PUB_BIT
    b 1b
4:
    cmp w0, #TOK_IDENT
    b.eq 41f
    cmp w0, #TOK_KW_READONLY
    b.eq 41f
    str x21, [x19, #COMP_POS]
    b 9f
41:
    bic w20, w20, #SFLD_PRIV_BIT
    bic w20, w20, #SFLD_TEST_PUB_BIT
    b 1b
5:
    bl .Lcur_tok
    adrp x1, .Ls_priv@PAGE
    add x1, x1, .Ls_priv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 9f
    bl .Lpeek_next_kind
    cmp w0, #TOK_IDENT
    b.eq 51f
    cmp w0, #TOK_KW_READONLY
    b.ne 9f
51:
    orr w20, w20, #SFLD_PRIV_BIT
    bic w20, w20, #SFLD_TEST_PUB_BIT
    bl .Ladvance
    b 1b
9:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Check if current token starts a visibility-prefixed fn without advancing COMP_POS.
// Returns w0: 0=no, 1='pub fn', 2='pub async fn', 3='pub(test) fn', 4='pub(test) async fn',
//             5='priv fn', 6='priv async fn'.
.Lpeek_pub_fn:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    ldr x20, [x19, #COMP_POS]
    bl .Lcur_tok
    adrp x1, .Ls_pub@PAGE
    add x1, x1, .Ls_pub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lppf_try_priv
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Lppf_pub_check_fn
    bl .Ladvance                // consume '('
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lppf_no
    bl .Lcur_tok
    adrp x1, .Ls_test@PAGE
    add x1, x1, .Ls_test@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lppf_no
    bl .Ladvance                // consume 'test'
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Lppf_no
    bl .Ladvance                // consume ')'
    mov w21, #3
    b .Lppf_check_fn_or_async
.Lppf_pub_check_fn:
    mov w21, #1
    b .Lppf_check_fn_or_async
.Lppf_try_priv:
    bl .Lcur_tok
    adrp x1, .Ls_priv@PAGE
    add x1, x1, .Ls_priv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lppf_no
    bl .Ladvance                // consume 'priv'
    mov w21, #5
.Lppf_check_fn_or_async:
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FN
    b.ne .Lppf_async
    str x20, [x19, #COMP_POS]
    mov w0, w21
    b .Lppf_done
.Lppf_async:
    cmp w0, #TOK_KW_ASYNC
    b.ne .Lppf_no
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FN
    b.ne .Lppf_no
    str x20, [x19, #COMP_POS]
    add w0, w21, #1
    b .Lppf_done
.Lppf_no:
    str x20, [x19, #COMP_POS]
    mov w0, #0
.Lppf_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Advance past visibility/[async] prefix returned by .Lpeek_pub_fn (w0 = 1..6), leaving COMP_POS at 'fn'.
.Ladvance_pub_fn:
    mov w9, #1
    cmp w0, #3
    b.eq 1f
    cmp w0, #4
    b.ne 2f
1:
    mov w9, #4
2:
    tst w0, #1
    csinc w9, w9, w9, ne
    ldr x10, [x19, #COMP_POS]
    uxtw x9, w9
    add x10, x10, x9
    str x10, [x19, #COMP_POS]
    ret

// Returns w0 = 1 iff current token is 'testable' followed on the same line by TOK_IDENT.
.Lpeek_testable_type:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_tok
    adrp x1, .Ls_testable@PAGE
    add x1, x1, .Ls_testable@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 1f
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 1f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne 1f
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 1f
    mov w0, #1
    b 2f
1:
    mov w0, #0
2:
    ldp x29, x30, [sp], #16
    ret

// Pre-scan all top-level struct, fn, and async fn definitions (2 passes:
// Pass 1 registers struct/gstruct/fn names; Pass 2 resolves concrete struct field types)
.Lprescan_fns:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    str xzr, [x19, #COMP_POS]
.Lps_next:
1:
    bl .Lpeek_kind
    cbz w0, .Lps_pass2
    cmp w0, #TOK_LBRACE
    b.ne 2f
    bl .Lskip_brace_block
    b 1b
2:
    cmp w0, #TOK_KW_TRAIT
    b.eq .Lps_trait
    cmp w0, #TOK_KW_IMPL
    b.eq .Lps_impl
    cmp w0, #TOK_KW_STRUCT
    b.ne 21f
    mov w24, #0                 // bit 0 = is_enum, bit 1 = is_const
    b .Lps_struct
21:
    cmp w0, #TOK_KW_ENUM
    b.ne 211f
    mov w24, #1                 // is_enum = 1
    b .Lps_struct
211:
    cmp w0, #TOK_KW_READONLY
    b.ne 22f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_STRUCT
    b.ne 4f
    bl .Ladvance                // consume 'readonly'
    mov w24, #2                 // is_const = 1, is_enum = 0
    b .Lps_struct
22:
    mov w20, #0                 // is_async | pub bit
    cmp w0, #TOK_IDENT
    b.ne 221f
    bl .Lpeek_testable_type
    cbz w0, 2201f
    bl .Ladvance                // consume 'testable'
    ldr x9, [x19, #COMP_NTESTABLE_TYPES]
    cmp x9, #64
    b.hs .Lps_limit
    ldr x10, [x19, #COMP_POS]
    add x11, x19, #COMP_TESTABLE_TYPES
    str x10, [x11, x9, lsl #3]
    add x9, x9, #1
    str x9, [x19, #COMP_NTESTABLE_TYPES]
    bl .Ladvance                // consume TypeName
    b 1b
2201:
    bl .Lpeek_pub_fn
    cbz w0, 4f
    mov w21, w0
    bl .Ladvance_pub_fn
    cmp w21, #3
    b.hs 220f
    mov w20, #FNDEF_PUB_BIT
    b 2202f
220:
    cmp w21, #5
    b.hs 2202f
    mov w20, #FNDEF_TEST_PUB_BIT
2202:
    tst w21, #1
    b.ne .Lps_fn
    orr w20, w20, #1
    b .Lps_fn
221:
    cmp w0, #TOK_KW_ASYNC
    b.ne 3f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_FN
    b.ne 4f
    mov w20, #1
    bl .Ladvance
    b .Lps_fn
3:
    cmp w0, #TOK_KW_FN
    b.eq .Lps_fn
4:
    bl .Ladvance
    b 1b
.Lps_struct:
    bl .Ladvance                // consume 'struct'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1b
    bl .Lcur_tok
    mov x21, x0                 // struct name tok
    bl .Lfind_gstruct
    cmp x0, #-1
    b.eq 10f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
10:
    mov x0, x21
    bl .Lfind_struct
    cmp x0, #-1
    b.eq 11f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
11:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.eq .Lps_gstruct
    // Concrete struct: register StructDef and defer field type resolution to Pass 2
    ldr x22, [x19, #COMP_NSTRUCTS]
    cmp x22, #MAX_STRUCTS
    b.hs .Lps_limit
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x22, #11
    add x23, x3, x4             // StructDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x23, #SDEF_HASH_OFF]
    str x5, [x23, #SDEF_PTR_OFF]
    str w6, [x23, #SDEF_LEN_OFF]
    str wzr, [x23, #SDEF_NFIELDS_OFF]
    str wzr, [x23, #SDEF_GEN_ID_OFF]
    and w9, w24, #1
    str w9, [x23, #SDEF_IS_ENUM_OFF]
    str wzr, [x23, #SDEF_VPAY_MASK_OFF]
    str wzr, [x23, #SDEF_IS_TUPLE_OFF]
    str wzr, [x23, #SDEF_IS_RECORD_OFF]
    str wzr, [x23, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x23, #SDEF_IS_DYN_OFF]
    str wzr, [x23, #SDEF_IS_DELEGATE_OFF]
    lsr w9, w24, #1
    str w9, [x23, #SDEF_IS_CONST_OFF]
    str wzr, [x23, #SDEF_TESTABLE_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
    mov x0, x4
    add x1, x19, #COMP_STRUCT_INDEX
    mov w2, #1023
    mov w3, w22
    bl .Lindex_name
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1b
    ldr x0, [x19, #COMP_POS]
    str x0, [x23, #SDEF_BODY_TOK_OFF]
    bl .Lskip_brace_block
    b 1b

.Lps_gstruct:
    // Generic struct template: struct Name[T, ...] { ... }
    mov x0, x21
    bl .Lfind_struct
    cmp x0, #-1
    b.ne .Lps_limit
    ldr x22, [x19, #COMP_NGSTRUCTS]
    cmp x22, #MAX_GSTRUCTS
    b.hs .Lps_limit
    add x3, x19, #COMP_GSTRUCTS_OFF
    lsl x4, x22, #8
    add x23, x3, x4             // GStructDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x23, #GSDEF_HASH_OFF]
    str x5, [x23, #GSDEF_PTR_OFF]
    str w6, [x23, #GSDEF_LEN_OFF]
    str wzr, [x23, #GSDEF_HEAD_OFF]
    str wzr, [x23, #GSDEF_METHOD_HEAD_OFF]
    and w9, w24, #1
    str w9, [x23, #GSDEF_IS_ENUM_OFF]
    lsr w9, w24, #1
    str w9, [x23, #GSDEF_IS_CONST_OFF]
    str wzr, [x23, #GSDEF_TESTABLE_OFF]
    ldr x9, [x19, #COMP_POS]
    str x9, [x23, #GSDEF_TOK_OFF]
    add x0, x23, #GSDEF_TPARAM_TOKS_OFF
    bl .Lparse_tparam_list
    cmp w0, #0
    b.le .Lps_done
    str w0, [x23, #GSDEF_NTPARAMS_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NGSTRUCTS]
    ldr x0, [x21, #TOK_VAL_OFF]
    add x1, x19, #COMP_GSTRUCT_INDEX
    mov w2, #511
    mov w3, w22
    bl .Lindex_name
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne .Lps_limit
    ldr x0, [x19, #COMP_POS]
    str x0, [x23, #GSDEF_BODY_TOK_OFF]
    bl .Ladvance                // consume '{'
    mov w22, #0                 // field count
.Lps_gs_cnt:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lps_gs_end
    cbz w0, .Lps_limit
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbnz w9, 119f
    bl .Lparse_field_mods
    bl .Lpeek_kind
119:
    cmp w0, #TOK_IDENT
    b.ne .Lps_limit
    bl .Ladvance
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbnz w9, 120f
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 12f
    bl .Lskip_type_annot
    b 12f
120:
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, 12f
    bl .Lskip_type_annot
    mov w0, #TOK_RPAREN
    bl .Lmatch
    cbz w0, .Lps_limit
12:
    add w22, w22, #1
    cmp w22, #MAX_SFIELDS
    b.hi .Lps_limit
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lps_gs_cnt
.Lps_gs_end:
    ldr w9, [x23, #GSDEF_IS_ENUM_OFF]
    cbz w9, 121f
    cbz w22, .Lps_limit
121:
    str w22, [x23, #GSDEF_NFIELDS_OFF]
    bl .Ladvance                // consume '}'
    b 1b

.Lps_limit:
    mov x1, #-1
    RUSH_REJECT
    b .Lps_done
.Lps_fn:
    bl .Ladvance                // consume 'fn'
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1b
    bl .Lcur_tok                // fn name tok
    mov x21, x0
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 10f
    mov x0, x21
    bl .Lfind_fn
    cmp x0, #-1
    b.ne .Lps_skip_dup_fn
10:
    mov x0, x21
    bl .Lfind_fn
    cmp x0, #-1
    b.eq 101f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
101:
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 11f
    mov x0, x21
    bl .Lscalar_lookup
    cbz x0, 11f
    RUSH_ERR ERR_DUPLICATE
    b .Lps_limit
11:
    ldr x2, [x19, #COMP_NFNS]
    cmp x2, #MAX_FNS
    b.hs .Lps_limit
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x2, #6
    add x24, x3, x4             // FnDef*
    ldr x4, [x21, #TOK_VAL_OFF]
    ldr x5, [x21, #TOK_PTR_OFF]
    ldr w6, [x21, #TOK_LEN_OFF]
    str x4, [x24, #FNDEF_HASH_OFF]
    str x5, [x24, #FNDEF_PTR_OFF]
    str w6, [x24, #FNDEF_LEN_OFF]
    str w20, [x24, #FNDEF_ASYNC_OFF]
    str wzr, [x24, #FNDEF_NTPARAMS_OFF]
    str wzr, [x24, #FNDEF_RECV_SID_OFF]
    str wzr, [x24, #FNDEF_IMPL_NEXT_OFF]
    str wzr, [x24, #FNDEF_IMPL_TOK_OFF]
    ldr x7, [x19, #COMP_POS]
    str x7, [x24, #FNDEF_TOK_OFF] // index of name token
    add x2, x2, #1
    str x2, [x19, #COMP_NFNS]
    mov x0, x4
    add x1, x19, #COMP_FN_INDEX
    mov w3, w2
    mov w2, #16383
    bl .Lindex_name

    bl .Ladvance                // name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 41f
    ldr x0, [x19, #COMP_POS]
    str x0, [x24, #FNDEF_TPARAM_TOK_OFF]
    sub sp, sp, #64
    mov x0, sp
    bl .Lparse_tparam_list
    add sp, sp, #64
    cmp w0, #0
    b.le .Lps_done
    str w0, [x24, #FNDEF_NTPARAMS_OFF]
41:
    bl .Lskip_paren_check_def   // (params)
    cbz w0, 42f
    ldr w9, [x24, #FNDEF_ASYNC_OFF]
    orr w9, w9, #FNDEF_HAS_DEF_BIT
    str w9, [x24, #FNDEF_ASYNC_OFF]
42:
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW          // optional -> type
    b.ne 5f
    bl .Ladvance
    bl .Lskip_type_annot
5:
    bl .Lskip_brace_block       // { body }
    b 1b

.Lps_skip_dup_fn:
    bl .Ladvance                // name
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 42f
    bl .Lskip_angle_block
42:
    bl .Lskip_paren_block       // (params)
    bl .Lpeek_kind
    cmp w0, #TOK_ARROW
    b.ne 52f
    bl .Ladvance
    bl .Lskip_type_annot
52:
    bl .Lskip_brace_block
    b 1b

.Lps_pass2:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    // Save N0 before Pass 2 because generic field types may instantiate new StructDefs
    ldr x20, [x19, #COMP_NSTRUCTS]
    mov x21, #0
.Lps2_loop:
    cmp x21, x20
    b.hs .Lps_tt_start
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x23, x2, x3             // StructDef*
    ldr x0, [x23, #SDEF_BODY_TOK_OFF]
    str x0, [x19, #COMP_POS]
    mov w0, #TOK_LBRACE
    bl .Lmatch
    cbz w0, .Lps2_next
.Lps2_fld:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lps2_next
    cbz w0, .Lps2_next
    str wzr, [sp, #56]
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbnz w9, 122f
    bl .Lparse_field_mods
    str w0, [sp, #56]
    bl .Lpeek_kind
122:
    cmp w0, #TOK_IDENT
    b.eq .Lps2_name
    cmp w0, #TOK_SEMI
    b.eq .Lps2_adv
    RUSH_ERR ERR_SYNTAX
    b .Lps_limit
.Lps2_name:
    bl .Lcur_tok
    mov x22, x0                 // field / variant name tok
    bl .Ladvance
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lps2_enum_var
    mov w0, #TOK_COLON
    bl .Lmatch
    mov w24, #TY_INT
    cbz w0, .Lps2_store
    bl .Lparse_type
    mov w24, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    b .Lps2_store
.Lps2_enum_var:
    // Reject duplicate variant names on same enum
    mov x0, x21
    mov x1, x22
    bl .Lfind_enum_variant
    cmp x0, #0
    b.ge .Lps_limit
    mov w24, #TY_INT
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lps2_store
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Lps_limit
    ldr w9, [x23, #SDEF_VPAY_MASK_OFF]
    mov w10, #1
    lsl w10, w10, w3
    orr w9, w9, w10
    str w9, [x23, #SDEF_VPAY_MASK_OFF]
    bl .Lparse_type
    mov w24, w0
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    mov w0, #TOK_RPAREN
    bl .Lmatch
    cbz w0, .Lps_limit
    b .Lps2_store
.Lps2_store:
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cmp w3, #MAX_SFIELDS
    b.hs .Lps_limit
    add x4, x23, #SDEF_FIELDS_OFF
    lsl x5, x3, #5
    add x4, x4, x5
    ldr x6, [x22, #TOK_VAL_OFF]
    ldr x7, [x22, #TOK_PTR_OFF]
    ldr w8, [x22, #TOK_LEN_OFF]
    str x6, [x4, #SFLD_HASH_OFF]
    str x7, [x4, #SFLD_PTR_OFF]
    str w8, [x4, #SFLD_LEN_OFF]
    str w24, [x4, #SFLD_TY_OFF]
    str w3, [x4, #SFLD_IDX_OFF]
    ldr w9, [sp, #56]
    str w9, [x4, #SFLD_PRIV_OFF]
    add w3, w3, #1
    str w3, [x23, #SDEF_NFIELDS_OFF]
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lps2_fld
.Lps2_adv:
    bl .Ladvance
    b .Lps2_fld
.Lps2_next:
    ldr w9, [x23, #SDEF_IS_ENUM_OFF]
    cbz w9, 1f
    ldr w3, [x23, #SDEF_NFIELDS_OFF]
    cbz w3, .Lps_limit          // empty enum is invalid
1:
    add x21, x21, #1
    b .Lps2_loop

.Lps_tt_start:
    // Resolve `testable TypeName` directives after all structs/gstructs are registered
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lps_done
    ldr x20, [x19, #COMP_NTESTABLE_TYPES]
    cbz x20, .Lps_done
    mov x21, #0
.Lps_tt_loop:
    cmp x21, x20
    b.hs .Lps_done
    add x9, x19, #COMP_TESTABLE_TYPES
    ldr x22, [x9, x21, lsl #3]  // tok_idx of TypeName
    ldr x9, [x19, #COMP_TEST_MODE]
    cbnz x9, 1f
    str x22, [x19, #COMP_POS]
    RUSH_ERR ERR_PRIVATE
    b .Lps_done
1:
    ldr x9, [x19, #COMP_TOKS]
    lsl x10, x22, #5
    add x23, x9, x10            // tok*
    mov x0, x23
    bl .Lfind_struct
    cmp x0, #0
    b.lt 2f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    mov w9, #1
    str w9, [x2, #SDEF_TESTABLE_OFF]
    b 9f
2:
    mov x0, x23
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt 3f
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    mov w9, #1
    str w9, [x2, #GSDEF_TESTABLE_OFF]
    b 9f
3:
    str x22, [x19, #COMP_POS]
    RUSH_ERR ERR_UNDEFINED
    b .Lps_done
9:
    add x21, x21, #1
    b .Lps_tt_loop

.Lps_done:
    str xzr, [x19, #COMP_POS]
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Heuristic scan inside function body tokens from cur pos: returns w0 = 1 if TOK_FLOAT present
// Leaf, read-only (does not mutate COMP_POS).
.Lfn_hint_float:
    ldr x1, [x19, #COMP_POS]
    ldr x2, [x19, #COMP_TOK_CNT]
    ldr x3, [x19, #COMP_TOKS]
    add x4, x3, x1, lsl #5
1:
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.eq 2f
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 1b
2:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    mov w6, #1
3:
    cbz w6, 8f
    cmp x1, x2
    b.hs 8f
    ldr w5, [x4]
    cbz w5, 8f
    cmp w5, #TOK_LBRACE
    b.ne 4f
    add w6, w6, #1
    b 7f
4:
    cmp w5, #TOK_RBRACE
    b.ne 5f
    sub w6, w6, #1
    b 7f
5:
    cmp w5, #TOK_FLOAT
    b.ne 7f
    mov w0, #1
    ret
7:
    add x1, x1, #1
    add x4, x4, #TOK_SIZE
    b 3b
8:
    mov w0, #0
    ret

// Search only the specializations of this function. The list is
// published before descending into the body, including recursive calls.
// x1 and x2 each hold four 16-bit argument type IDs; x3 and x4 hold
// concrete generic type arguments (zero for non-generic functions).
.Lget_or_compile_spec:
    mov x3, #0
    mov x4, #0
.Lget_or_compile_spec_gen:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x15, x2
    mov x16, x3
    mov x17, x4
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x0, lsl #6
    ldr w13, [x9, #FNDEF_ASYNC_OFF] // bit 1 = lambda FnDef
    movz x14, #0xDFFF
    movk x14, #0xDFFF, lsl #16
    movk x14, #0xDFFF, lsl #32
    movk x14, #0xDFFF, lsl #48
    ldr w9, [x9, #FNDEF_HEAD_OFF]
1:
    cbz w9, 2f
    sub w9, w9, #1
    add x10, x19, #COMP_SPECS_OFF
    add x10, x10, x9, lsl #5
    add x11, x19, #COMP_MASKS_OFF
    add x11, x11, x9, lsl #4
    ldp x6, x7, [x11]
    tbnz w13, #1, 10f
    cmp x6, x1
    ccmp x7, x15, #0, eq
    b.ne 3f
    b 11f
10:
    and x6, x6, x14
    and x7, x7, x14
    and x8, x1, x14
    cmp x6, x8
    b.ne 3f
    and x8, x15, x14
    cmp x7, x8
    b.ne 3f
11:
    mov x12, #COMP_TMASKS_OFF
    add x12, x19, x12
    add x12, x12, x9, lsl #4
    ldp x6, x7, [x12]
    cmp x6, x16
    ccmp x7, x17, #0, eq
    b.ne 3f
    mov x0, x9
    ldr x1, [x10, #FNSPEC_RET_TY_OFF]
    ldp x29, x30, [sp], #16
    ret
3:
    ldr w9, [x10, #FNSPEC_NEXT_OFF]
    b 1b

2:
    // Allocate stack frame: saved_regs+state[0..255], locals[256..2303], ret_patches[2304..3327], TypeEnv[3328..3583], region+scope_save[3584..3631] = 3632B
    sub sp, sp, #3632
    stp x20, x21, [sp, #0]
    stp x22, x23, [sp, #16]
    stp x24, x25, [sp, #32]
    stp x26, x27, [sp, #48]

    mov w20, w0                 // fn_idx
    mov x21, x1                 // args 0..3
    str x15, [sp, #168]         // args 4..7
    str x16, [sp, #184]         // targs_lo
    str x17, [sp, #192]         // targs_hi
    ldr x2, [x19, #COMP_TENV_PTR]
    ldr x3, [x19, #COMP_TENV_N]
    ldr x4, [x19, #COMP_IS_GENERIC_FN]
    ldr x5, [x19, #COMP_PENDING_GT]
    str x2, [sp, #200]
    str x3, [sp, #208]
    str x4, [sp, #216]
    str x5, [sp, #224]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #232]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    ldr w3, [x19, #COMP_LOOP_REGION_DEPTH]
    str w2, [sp, #3584]
    str w3, [sp, #3588]
    ldr w2, [x19, #COMP_PAR_BORROW_RO]
    str w2, [sp, #3592]
    ldr w2, [x19, #COMP_SCOPE_DEPTH]
    ldr w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w2, [sp, #3600]
    str w3, [sp, #3604]
    ldr x2, [x19, #COMP_CUR_FN_IDX]
    str x2, [sp, #3608]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #3616]
    sxtw x2, w20
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [x19, #COMP_CUR_OWNER_RECV]
    str w2, [sp, #3596]
    add x9, x19, #COMP_FNS_OFF
    add x9, x9, x20, lsl #6
    ldr w3, [x9, #FNDEF_ASYNC_OFF]
    ldr w4, [x9, #FNDEF_RECV_SID_OFF]
    tbz w3, #1, 101f
    cbnz w4, 102f
101:
    str w4, [x19, #COMP_CUR_OWNER_RECV]
102:
    str xzr, [x19, #COMP_PENDING_GT]

    ldr x22, [x19, #COMP_NSPECS]
    cmp x22, #MAX_SPECS
    b.hs .Lgcs_err

    // Save RushComp compiler state, including the enclosing annotation.
    ldr x2, [x19, #COMP_DECL_RET]
    str x2, [sp, #176]
    str xzr, [x19, #COMP_DECL_RET]
    ldr x2, [x19, #COMP_POS]
    ldr x3, [x19, #COMP_IS_FN]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_SCOPE_PTR]
    ldr x3, [x19, #COMP_SCOPE_N]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_PARENT_PTR]
    ldr x3, [x19, #COMP_PARENT_N]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_FN_RET_TY]
    ldr x3, [x19, #COMP_FN_RET_PATCH_PTR]
    stp x2, x3, [sp, #112]
    ldr x2, [x19, #COMP_FN_RET_NPATCH]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #128]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    ldr x3, [x19, #COMP_FN_LEN]
    stp x2, x3, [sp, #144]

    // Setup FnDef pointer
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x20, #6
    add x23, x2, x3             // FnDef*

    // Share the function cursor. A branch skips the entire nested definition
    // when control returns to its parent, including any nested callees.
    bl .Lbegin_embedded
    str x0, [sp, #160]
    ldr x25, [x19, #COMP_FN_LEN]

    // Initialize FnSpec slot before compiling body (enables recursion!)
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x22, #5
    add x24, x2, x3             // FnSpec*
    str w20, [x24, #FNSPEC_FN_OFF]
    add x2, x19, #COMP_MASKS_OFF
    add x2, x2, x22, lsl #4
    ldr x3, [sp, #168]
    stp x21, x3, [x2]
    mov x2, #COMP_TMASKS_OFF
    add x2, x19, x2
    add x2, x2, x22, lsl #4
    ldr x3, [sp, #184]
    ldr x4, [sp, #192]
    stp x3, x4, [x2]
    ldr w2, [x23, #FNDEF_HEAD_OFF]
    str w2, [x24, #FNSPEC_NEXT_OFF]
    add w2, w22, #1
    str w2, [x23, #FNDEF_HEAD_OFF]
    str x25, [x24, #FNSPEC_CODE_OFF]
    str xzr, [x24, #FNSPEC_END_OFF] // recursive calls cannot inline unfinished code
    add x2, x22, #1
    str x2, [x19, #COMP_NSPECS]

    // Jump pos to FnDef tok_idx
    ldr x2, [x23, #FNDEF_TOK_OFF]
    str x2, [x19, #COMP_POS]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]
    ldr w9, [x23, #FNDEF_ASYNC_OFF]
    tst w9, #3
    cset x9, eq
    ldr x10, [x19, #COMP_DEBUG]
    tbz x10, #8, 91f
    mov x9, #0
91:
    str x9, [x19, #COMP_REG_LOCALS]

    // Tentative return type (only inspect body for float if no arg hint; explicit -> Type overrides below)
    bl .Lfn_hint_float
    cbnz w0, .Lgcs_tent_flt
    mov x2, #TY_INT
    b .Lgcs_set_tent
.Lgcs_tent_flt:
    mov x2, #TY_FLOAT
.Lgcs_set_tent:
    str x2, [x24, #FNSPEC_RET_TY_OFF]
    str x2, [x19, #COMP_FN_RET_TY]

    // New empty scope on stack [sp, #256..2303] and ret_patches at [sp, #2304..3327]
    add x2, sp, #256
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    str xzr, [x19, #COMP_PARENT_PTR]
    str xzr, [x19, #COMP_PARENT_N]
    add x2, sp, #2304
    str x2, [x19, #COMP_FN_RET_PATCH_PTR]
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    str xzr, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Ladvance                // consume fn name, optional '<TypeParams>', and '('
    ldr w27, [x23, #FNDEF_NTPARAMS_OFF]
    cbnz w27, .Lgcs_setup_tenv
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]
    str xzr, [x19, #COMP_IS_GENERIC_FN]
    b .Lgcs_tenv_ready
.Lgcs_setup_tenv:
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbz w9, 90f
    ldr x10, [x19, #COMP_POS]
    str x10, [sp, #240]
    sub w9, w9, #1
    uxtw x9, w9
    str x9, [x19, #COMP_POS]
90:
    bl .Ladvance                // consume '<'
    add x25, sp, #3328
    mov w26, #0
.Lgcs_tenv_loop:
    cmp w26, w27
    b.hs .Lgcs_tenv_end
    bl .Lcur_tok
    ldr x5, [x0, #TOK_VAL_OFF]
    ldr x6, [x0, #TOK_PTR_OFF]
    ldr w7, [x0, #TOK_LEN_OFF]
    lsl x8, x26, #5
    add x8, x25, x8
    str x5, [x8, #TENV_HASH_OFF]
    str x6, [x8, #TENV_PTR_OFF]
    str w7, [x8, #TENV_LEN_OFF]
    and w9, w26, #3
    lsl w9, w9, #4
    ldr x10, [sp, #184]
    ldr x11, [sp, #192]
    cmp w26, #4
    csel x10, x10, x11, lo
    lsr x10, x10, x9
    and w10, w10, #0xFFFF
    str w10, [x8, #TENV_TY_OFF]
    bl .Ladvance
    bl .Lskip_tparam_bound
    mov w0, #TOK_COMMA
    bl .Lmatch
    add w26, w26, #1
    b .Lgcs_tenv_loop
.Lgcs_tenv_end:
    bl .Lexpect_gt
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbz w9, 91f
    ldr x10, [sp, #240]
    str x10, [x19, #COMP_POS]
91:
    str x25, [x19, #COMP_TENV_PTR]
    uxtw x2, w27
    str x2, [x19, #COMP_TENV_N]
    mov x2, #1
    str x2, [x19, #COMP_IS_GENERIC_FN]
    ldr w9, [x23, #FNDEF_IMPL_TOK_OFF]
    cbnz w9, 92f
    ldr x0, [x23, #FNDEF_TOK_OFF]
    add x0, x0, #1
    b 93f
92:
    sub w0, w9, #1
    uxtw x0, w0
93:
    ldr x1, [sp, #184]
    ldr x2, [sp, #192]
    bl .Lcheck_tparam_bounds
    cbz w0, 94f
    RUSH_REJECT
94:
.Lgcs_tenv_ready:
    mov w0, #TOK_LPAREN
    bl .Lexpect

    // Emit function prologue:
    bl .Lemit_base_prologue
    // Record sub sp placeholder offset in x26
    bl .Lcur_word
    mov x26, x0
    // sub sp, sp, #16 = 0xD10043FF
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

    // Parse params (x0..x7) and store into local slots 0..7
    str wzr, [sp, #252]         // has_seen_default = 0
    mov w27, #0                 // param idx
.Lgcs_param_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lgcs_params_done
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    str w0, [sp, #240]          // param_is_mut
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.eq 5f
    ldr w9, [sp, #240]
    cbz w9, .Lgcs_params_done
    mov x1, #-1
    RUSH_REJECT
    b .Lgcs_params_done
5:
    bl .Lcur_tok
    cmp w27, #8
    b.lo 6f
    mov x1, #-1
    RUSH_REJECT
    b .Lgcs_params_done
6:
    lsl w2, w27, #4
    ldr x1, [sp, #168]
    cmp w27, #4
    csel x1, x21, x1, lo
    lsr x1, x1, x2
    and w1, w1, #65535
    bl .Ladd_local              // w0 = slot
    mov w25, w0
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w9, [sp, #240]
    str w9, [x3, #LOC_MUT_OFF]
    // Optional ': type' annotation
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbnz w0, .Lgcs_has_annot
    // Unannotated param: readonly unless `mut`
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    ldr w11, [sp, #240]
    cbnz w11, 61f
    mov w0, w4
    mov w1, #TY_CONST
    bl .Lpropagate_const
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    str w0, [x3, #LOC_TY_OFF]
    b 4f
61:
    tbnz w4, #13, 41f
    b 4f
.Lgcs_has_annot:
    bl .Lparse_type
    str w0, [sp, #244]          // decl_ty
    // Rush passes the raw bits of each argument in a general register.
    // Widen an actual integer before storing it as a binary64 parameter.
    // Reinterpreting the integer bits would silently produce a subnormal.
    ldr w11, [sp, #240]
    cbz w11, .Lgcs_ro_annot
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    cmp w4, w0
    b.eq 4f
    orr w9, w4, #TY_CONST
    cmp w9, w0
    b.ne 40f
    str w0, [x3, #LOC_TY_OFF]
    b 4f
.Lgcs_ro_annot:
    mov w1, #TY_CONST
    bl .Lpropagate_const
    str w0, [sp, #248]          // eff_decl
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w0, [x3, #LOC_TY_OFF]
    mov w1, #TY_CONST
    bl .Lpropagate_const        // eff_arg
    ldr w12, [sp, #248]
    cmp w0, w12
    b.ne 420f
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    str w12, [x3, #LOC_TY_OFF]
    b 4f
420:
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    ldr w0, [sp, #244]
40:
    cbnz w4, 41f
    cmp w0, #TY_FLOAT
    b.ne 41f
    str w0, [x3, #LOC_TY_OFF]
    movz w0, #0x9e62, lsl #16     // scvtf d0, xN
    orr w0, w0, w27, lsl #5
    bl .Lemit
    movz w0, #0x9e66, lsl #16     // fmov xN, d0
    orr w0, w0, w27
    bl .Lemit
    b 4f
41:
    // Position the diagnostic in the caller, never in embedded source.
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 4f
    ldr x9, [sp, #64]
    cbz x9, 42f
    str x9, [x19, #COMP_ERR]
    add x9, x27, #1
    str x9, [x19, #COMP_PARAM_ERR]
    mov x9, #ERR_TYPE_MISMATCH
    str x9, [x19, #COMP_ERR_CODE]
    add w9, w0, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w4, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    b 4f
42:
    RUSH_REJECT
4:
    // Emit store param register x_{w27} into x_{21+w25} (when COMP_REG_LOCALS) or [x29, #-off]
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 43f
    cmp w25, #6
    b.hs 43f
    ldr x2, [x19, #COMP_SCOPE_PTR]
    add x3, x2, x25, lsl #5
    ldr w4, [x3, #LOC_TY_OFF]
    cmp w4, #TY_FLOAT
    b.eq 43f
    add w2, w25, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{21+slot}, x_{w27}
    orr w0, w0, w27, lsl #16
    orr w0, w0, w2
    bl .Lemit
    b .Lgcs_pstore_done
43:
    add w2, w25, #1
    lsl w2, w2, #3
    cmp w25, #30
    b.hi .Lgcs_pstore_far
    neg w3, w2
    and w3, w3, #0x1FF
    movz w0, #0xF800, lsl #16
    movk w0, #0x03A0
    orr w0, w0, w3, lsl #12
    orr w0, w0, w27
    bl .Lemit
    b .Lgcs_pstore_done
.Lgcs_pstore_far:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03A9
    orr w0, w0, w2, lsl #10
    bl .Lemit
    // str x_{w27}, [x9] = 0xF9000120 | w27
    movz w0, #0xF900, lsl #16
    movk w0, #0x0120
    orr w0, w0, w27
    bl .Lemit
.Lgcs_pstore_done:

    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 70f
    mov w9, #1
    str w9, [sp, #252]
    bl .Lskip_default_expr
    b 71f
70:
    ldr w9, [sp, #252]
    cbz w9, 71f
    RUSH_ERR ERR_SYNTAX
71:
    add w27, w27, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lgcs_param_loop

.Lgcs_params_done:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Optional '-> type'
    mov w0, #TOK_ARROW
    bl .Lmatch
    cbz w0, 6f
    bl .Lparse_type
    uxtw x0, w0
    str x0, [x24, #FNSPEC_RET_TY_OFF]
    str x0, [x19, #COMP_FN_RET_TY]
    add x0, x0, #1
    str x0, [x19, #COMP_DECL_RET]
6:
    str w27, [x23, #FNDEF_NPARAMS_OFF]

    // An empty session body would return the incoming x0 unchanged.
    // In query(), x0 can be the address of the persistent data.
    ldr x27, [x19, #COMP_FN_LEN]
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    ldr x10, [x19, #COMP_DECL_RET]
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_block            // w0 = tail expr ty (or TY_INT)
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lvalidate_return
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 6f
    ldr x1, [x19, #COMP_FN_LEN]
    cmp x1, x27
    b.ne 6f
    mov x1, #-1
    RUSH_REJECT
6:
    mov w27, w0                 // tail_ty

    // If implicit tail is float while no explicit return, or explicit return set COMP_FN_RET_TY:
    ldr x1, [x19, #COMP_FN_RET_NPATCH]
    cbnz x1, 7f
    mov w1, w27
    uxtw x1, w1
    str x1, [x19, #COMP_FN_RET_TY]
7:
    // Reject inconsistent fallthrough and explicit return types when
    // publishing typed session entries.
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 8f
    ldr x1, [x19, #COMP_FN_RET_TY]
    cmp w1, w27
    b.eq 8f
    mov x1, #-1
    RUSH_REJECT
8:
    // Fn epilogue target (BEFORE fmov x0, d0 so explicit returns also populate x0!)
    bl .Lcur_word
    mov x25, x0
    // Patch all return branches to x25
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    mov x4, #0
9:
    cmp x4, x3
    b.hs 10f
    ldr x0, [x2, x4, lsl #3]
    mov x1, x25
    stp x2, x3, [sp, #-32]!
    str x4, [sp, #16]
    mov w2, #0                  // B
    bl .Lpatch_word
    ldr x4, [sp, #16]
    ldp x2, x3, [sp], #32
    add x4, x4, #1
    b 9b
10:
    // If return type is TY_FLOAT, ensure x0 also holds f64 bits (fmov x0, d0 = 0x9E660000)
    ldr x1, [x19, #COMP_FN_RET_TY]
    cmp x1, #TY_FLOAT
    b.ne 8f
    movz w0, #0x9E66, lsl #16
    bl .Lemit
8:
    // Emit epilogue: mov sp, x29; ldp x19, x20, [sp], #16; ldp x29, x30, [sp], #16; ret
    bl .Lemit_base_epilogue

    // Patch prologue frame size: ((nlocals * 8 + 15) & ~15), min 16
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 11f
    mov x1, #16
11:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x26, lsl #2]

    // Record final ret_ty & code_end on FnSpec
    ldr x27, [x19, #COMP_FN_RET_TY]
    str x27, [x24, #FNSPEC_RET_TY_OFF]
    bl .Lcur_word
    str x0, [x24, #FNSPEC_END_OFF]

    // Restore caller RushComp state
    ldr x2, [sp, #176]
    str x2, [x19, #COMP_DECL_RET]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_POS]
    str x3, [x19, #COMP_IS_FN]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_SCOPE_PTR]
    str x3, [x19, #COMP_SCOPE_N]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    ldp x2, x3, [sp, #112]
    str x2, [x19, #COMP_FN_RET_TY]
    str x3, [x19, #COMP_FN_RET_PATCH_PTR]
    ldp x2, x3, [sp, #128]
    str x2, [x19, #COMP_FN_RET_NPATCH]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldp x2, x3, [sp, #144]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #200]
    ldr x3, [sp, #208]
    ldr x4, [sp, #216]
    ldr x5, [sp, #224]
    str x2, [x19, #COMP_TENV_PTR]
    str x3, [x19, #COMP_TENV_N]
    str x4, [x19, #COMP_IS_GENERIC_FN]
    str x5, [x19, #COMP_PENDING_GT]
    ldr x2, [sp, #232]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #3584]
    ldr w3, [sp, #3588]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #3592]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #3600]
    ldr w3, [sp, #3604]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #3608]
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [sp, #3596]
    str w2, [x19, #COMP_CUR_OWNER_RECV]
    ldr x2, [sp, #3616]
    str x2, [x19, #COMP_REG_LOCALS]
    ldr x0, [sp, #160]
    bl .Lend_embedded

    mov x0, x22                 // spec_idx
    mov x1, x27                 // ret_ty
    ldp x20, x21, [sp, #0]
    ldp x22, x23, [sp, #16]
    ldp x24, x25, [sp, #32]
    ldp x26, x27, [sp, #48]
    add sp, sp, #3632
    ldp x29, x30, [sp], #16
    ret

.Lgcs_err:
    mov x0, #-1
    RUSH_REJECT
    ldr x2, [sp, #200]
    ldr x3, [sp, #208]
    ldr x4, [sp, #216]
    ldr x5, [sp, #224]
    str x2, [x19, #COMP_TENV_PTR]
    str x3, [x19, #COMP_TENV_N]
    str x4, [x19, #COMP_IS_GENERIC_FN]
    str x5, [x19, #COMP_PENDING_GT]
    ldr w2, [sp, #3584]
    ldr w3, [sp, #3588]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #3592]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #3600]
    ldr w3, [sp, #3604]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #3608]
    str x2, [x19, #COMP_CUR_FN_IDX]
    ldr w2, [sp, #3596]
    str w2, [x19, #COMP_CUR_OWNER_RECV]
    ldr x2, [sp, #3616]
    str x2, [x19, #COMP_REG_LOCALS]
    mov x0, #0
    mov x1, #TY_INT
    ldp x20, x21, [sp, #0]
    ldp x22, x23, [sp, #16]
    ldp x24, x25, [sp, #32]
    ldp x26, x27, [sp, #48]
    add sp, sp, #3632
    ldp x29, x30, [sp], #16
    ret

// =========================================================================
// Helper to ensure x0 or d0 conversion
// =========================================================================
// Module programs must not treat a mismatched scalar result as a reference.
// Apply the same integer widening used for parameters to explicit and
// implicit returns. Unannotated functions infer a consistent result type.
.Lvalidate_return:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, 0f
    sub w9, w9, #1
    tbnz w9, #14, 0f
    tbz w0, #14, 0f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lemit_auto_await
    ldp x29, x30, [sp], #16
0:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, .Lvr_after_dyn
    sub w9, w9, #1
    orr w10, w0, #TY_CONST
    cmp w10, w9
    b.ne 00f
    mov w0, w9
    b .Lvr_after_dyn
00:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x9, x0, [sp, #-16]!
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbnz w1, .Lvr_dyn_ok
    ldp x9, x0, [sp], #16
    ldp x29, x30, [sp], #16
    tbz w0, #13, .Lvr_after_dyn
    tbz w9, #13, 4f
    b .Lvr_after_dyn
.Lvr_dyn_ok:
    add sp, sp, #16
    ldp x29, x30, [sp], #16
.Lvr_after_dyn:
    ldr x9, [x19, #COMP_DECL_RET]
    cbz x9, 01f
    sub w9, w9, #1
    b 2f
01:
    ldr x9, [x19, #COMP_MODULES]
    ldr x10, [x19, #COMP_IS_GENERIC_FN]
    orr x9, x9, x10
    cbz x9, 3f
1:
    ldr x9, [x19, #COMP_FN_RET_NPATCH]
    cbz x9, 3f
    ldr w9, [x19, #COMP_FN_RET_TY]
2:
    cmp w0, w9
    b.eq 3f
    orr w10, w0, #TY_CONST
    cmp w10, w9
    b.ne 20f
    mov w0, w9
    b 3f
20:
    cbnz w0, 21f
    cmp w9, #TY_FLOAT
    b.ne 21f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcoerce_d0
    ldp x29, x30, [sp], #16
    mov w0, #TY_FLOAT
    b 3f
21:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x9, x0, [sp, #-16]!
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbnz w1, 210f
    ldp x9, x0, [sp], #16
    ldp x29, x30, [sp], #16
    b 4f
210:
    add sp, sp, #16
    ldp x29, x30, [sp], #16
3:
    ret
4:
    ldr x10, [x19, #COMP_ERR]
    cbnz x10, 49f
    add w10, w9, #1
    str x10, [x19, #COMP_ERR_EXP_TY]
    add w10, w0, #1
    str x10, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
49:
    ret

// If w0 has TY_TASK (bit 14), emit _rush_jit_await, clear bit 14, and fmov d0, x0 if TY_FLOAT.
// Fast-path when non-Task: single tbz + ret (preserves w1, e.g. is_fmul).
.Lemit_auto_await:
    tbz w0, #14, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bic w20, w0, #TY_TASK
    adrp x0, _rush_jit_await@GOTPAGE
    ldr x0, [x0, _rush_jit_await@GOTPAGEOFF]
    bl .Lemit_call_abs
    cmp w20, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
2:
    mov w0, w20
    mov w1, #0
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

// Ensure current top value is float d0 if cur_ty==TY_INT -> emits scvtf d0, x0
.Lcoerce_d0:
    cmp w0, #TY_FLOAT
    b.eq 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    movz w0, #0x9E62, lsl #16
    bl .Lemit
    ldp x29, x30, [sp], #16
1:
    ret

// Ensure x0 holds value as bool/int (auto-await if Task, if TY_FLOAT -> fcmp d0, #0.0; cset x0, ne)
.Lcoerce_bool_x0:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lemit_auto_await
    cmp w0, #TY_FLOAT
    b.ne 1f
    // fcmp d0, #0.0 = 0x1E602008
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2008
    bl .Lemit
    // cset x0, ne = 0x9A9F07E0
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    bl .Lemit
1:
    ldp x29, x30, [sp], #16
    ret

// =========================================================================
// Compiler: Primary, Pipe, Unary, Mul, Add, Cmp, Eq, And, Or, Assign
// =========================================================================

// .Lparse_primary -> returns w0 = ty, w1 = 0
.Lparse_primary:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne 1f
    bl .Lcur_tok
    ldr x20, [x0, #TOK_VAL_OFF]
    bl .Ladvance
    mov w0, #0                  // x0
    mov x1, x20
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
1:
    cmp w0, #TOK_FLOAT
    b.ne 2f
    bl .Lcur_tok
    ldr x20, [x0, #TOK_VAL_OFF] // ieee754 bits
    bl .Ladvance
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64
    // fmov d0, x0 = 0x9E670000
    movz w0, #0x9E67, lsl #16
    bl .Lemit
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
2:
    cmp w0, #TOK_KW_TRUE
    b.ne 3f
    bl .Ladvance
    mov w0, #0
    mov x1, #1
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    cmp w0, #TOK_KW_FALSE
    b.ne 4f
    bl .Ladvance
    mov w0, #0
    mov x1, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
4:
    cmp w0, #TOK_LPAREN
    b.ne 5f
    bl .Ltry_parse_lambda
    cbz w0, 41f
    mov w0, w1
    mov w1, #0
    b .Lp_done
41:
    bl .Ladvance
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w20, w0
    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.eq .Lp_tuple_lit
    add sp, sp, #16
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w20
    mov w1, #0
    b .Lp_done
5:
    cmp w0, #TOK_LBRACE
    b.ne 6f
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 51f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_IDENT
    b.ne 51f
    mov w0, #2
    bl .Lpeek_at
    cbz x0, 51f
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_COLON
    b.eq .Lp_record_lit
51:
    bl .Lparse_block
    mov w1, #0
    b .Lp_done
6:
    cmp w0, #TOK_KW_SPAWN
    b.ne 61f
    bl .Lparse_spawn
    mov w1, #0
    b .Lp_done
61:
    cmp w0, #TOK_KW_REGION
    b.ne 62f
    bl .Lparse_region
    mov w1, #0
    b .Lp_done
62:
    cmp w0, #TOK_KW_SCOPE
    b.ne 7f
    bl .Lparse_scope
    mov w1, #0
    b .Lp_done
7:
    cmp w0, #TOK_KW_IF
    b.ne 71f
    mov w0, #1                    // expression: both arms must agree
    bl .Lparse_if
    mov w1, #0
    b .Lp_done
71:
    cmp w0, #TOK_KW_MATCH
    b.ne 72f
    mov w0, #1                    // expression: all arms must agree
    bl .Lparse_match
    mov w1, #0
    b .Lp_done
72:
    cmp w0, #TOK_KW_DYN
    b.ne 8f
    bl .Ladvance
    b .Lp_dyn_expr
8:
    cmp w0, #TOK_STRING
    b.ne 9f
    // Allocate heap node [next:8B, len:8B, bytes..., NUL] linked at COMP_STR_HEAD
    bl .Lcur_tok
    mov x20, x0                 // str tok
    ldr x0, [x20, #TOK_PTR_OFF]
    ldr w1, [x20, #TOK_LEN_OFF]
    bl .Lemit_str_lit_bytes
    b.ne .Lp_str_oom
    bl .Ladvance
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
.Lp_str_oom:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
// Shared helper: allocate RushStr node from (x0_ptr, w1_len), link in COMP_STR_HEAD,
// emit literal load in x0; returns eq (w0 = 0) on success, ne (w0 != 0) on OOM.
.Lemit_str_lit_bytes:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0                 // src ptr
    uxtw x21, w1                // len
    add x0, x21, #17            // 8(next) + 8(len) + len + 1(nul)
    bl _malloc
    cbz x0, 1f
    ldr x1, [x19, #COMP_STR_HEAD]
    str x1, [x0]
    str x0, [x19, #COMP_STR_HEAD]
    add x22, x0, #8             // RushAsmStr*
    str x21, [x22, #STR_LEN_OFF]
    cbz x21, 2f
    add x0, x22, #STR_DATA_OFF
    mov x1, x20
    mov x2, x21
    bl _memcpy
2:
    add x0, x22, #STR_DATA_OFF
    strb wzr, [x0, x21]
    mov w0, #0
    mov x1, x22
    bl .Lemit_literal
    mov w0, #0
    cmp w0, #0
    b 3f
1:
    mov w0, #1
    cmp w0, #0
3:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
9:
    cmp w0, #TOK_IDENT
    b.eq .Lp_ident

    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_ident:
    str xzr, [sp, #112]         // has_explicit_targs = 0
    bl .Lcur_tok
    mov x20, x0                 // ident token
    bl .Lpeek_next_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lp_call
    cmp w0, #TOK_LBRACKET
    b.eq .Lp_ident_bracket
    cmp w0, #TOK_LT
    b.eq .Lp_ident_angle
    cmp w0, #TOK_DOT
    b.eq .Lp_ident_dot
    cmp w0, #TOK_LBRACE
    b.ne .Lp_var
    mov x0, x20
    bl .Lfind_struct
    cmp x0, #0
    b.ge .Lp_struct_lit
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lp_gstruct_lit_inferred
    b .Lp_var

.Lp_ident_dot:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    mov x0, x20
    bl .Lfind_struct
    cmp x0, #0
    b.lt 1f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lp_enum_ctor
    b .Lp_var
1:
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.lt .Lp_var
    add x2, x19, #COMP_GSTRUCTS_OFF
    lsl x3, x0, #8
    add x2, x2, x3
    ldr w9, [x2, #GSDEF_IS_ENUM_OFF]
    cbnz w9, .Lp_genum_ctor_inferred
    b .Lp_var

.Lp_ident_angle:
    // Local variables cannot be instantiated with '<Types>', so 'a < b' stays a comparison
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    // Compile-time reflection builtins: size_of<T>(), field_count<T>(), field_name<T>(idx)
    mov x0, x20
    adrp x1, .Ls_size_of@PAGE
    add x1, x1, .Ls_size_of@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, .Lp_refl_size_of
    mov x0, x20
    adrp x1, .Ls_field_count@PAGE
    add x1, x1, .Ls_field_count@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbnz w0, .Lp_refl_field_count
    mov x0, x20
    adrp x1, .Ls_field_name@PAGE
    add x1, x1, .Ls_field_name@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lp_refl_field_name
    b .Lp_angle_user
.Lp_refl_size_of:
    mov w22, #0
    b .Lp_refl_common
.Lp_refl_field_count:
    mov w22, #1
    b .Lp_refl_common
.Lp_refl_field_name:
    mov w22, #2
.Lp_refl_common:
    bl .Ladvance                // consume builtin name
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo
    cmp w0, #1
    b.ne .Lp_undef_reject
    and w21, w1, #0xFFFF        // target type
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    cmp w22, #2
    b.eq .Lp_refl_do_fname
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    bic w9, w21, #TY_CONST
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_refl_not_struct
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lp_refl_not_struct
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w1, [x2, #SDEF_NFIELDS_OFF]
    uxtw x1, w1
    cbnz w22, 1f
    lsl x1, x1, #3              // nfields * 8 bytes
    b 1f
.Lp_refl_not_struct:
    mov x1, #8
    cbz w22, 1f
    mov x1, #0
1:
    mov w0, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_refl_do_fname:
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne .Lp_undef_reject
    bl .Lcur_tok
    ldr x23, [x0, #TOK_VAL_OFF] // idx
    bl .Ladvance
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    bic w9, w21, #TY_CONST
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_undef_reject
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_NFIELDS_OFF]
    cmp x23, x9
    b.hs .Lp_undef_reject
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x23, #5
    add x4, x4, x5
    ldr x0, [x4, #SFLD_PTR_OFF]
    ldr w1, [x4, #SFLD_LEN_OFF]
    bl .Lemit_str_lit_bytes
    b.ne .Lp_str_oom
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
.Lp_angle_user:
    // Generic struct explicit instantiation: Name<Types> { ... }
    mov x0, x20
    bl .Lfind_gstruct
    cmp x0, #0
    b.ge .Lp_gstruct_lit_explicit
    // Generic function explicit instantiation: name<Types>(...)
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_var
    mov w21, w0                 // fn_idx
    bl .Ladvance                // consume fn name
    bl .Lparse_targ_list        // w0 = count, x1 = targs_lo, x2 = targs_hi
    cmp w0, #0
    b.lt .Lp_undef_parsed
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x21, #6
    add x3, x3, x4
    ldr w4, [x3, #FNDEF_NTPARAMS_OFF]
    cbz w4, .Lp_undef_reject
    cmp w0, w4
    b.ne .Lp_undef_reject
    str x1, [sp, #96]
    str x2, [sp, #104]
    mov x0, #1
    str x0, [sp, #112]
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    b .Lp_user_call_resolved

.Lp_ident_bracket:
    // Local variable indexing (e.g. arr[0]) takes precedence over buffer literals
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.ne .Lp_var
    mov x0, x20
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 1f
    mov w21, #TY_I64_BUF
    mov x22, #8
    b .Lp_buf_lit
1:
    mov x0, x20
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 15f
    mov w21, #TY_F64_BUF
    mov x22, #8
    b .Lp_buf_lit
15:
    mov x0, x20
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 2f
    mov w21, #TY_F32_BUF
    mov x22, #4
    b .Lp_buf_lit
2:
    mov x0, x20
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, .Lp_var
    mov w21, #TY_U8_BUF
    mov x22, #1
.Lp_buf_lit:
    bl .Ladvance                // consume buf type ident
    bl .Ladvance                // consume '['
    mov w23, #0                 // elem count
.Lp_bl_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACKET
    b.eq .Lp_bl_alloc
    cbz w0, .Lp_undef_reject
    cmp w23, #4095
    b.hs .Lp_undef_reject
    bl .Lparse_expr
    tbz w0, #14, 3f
    bl .Lemit_auto_await
3:
    cmp w21, #TY_F64_BUF
    b.eq 4f
    cmp w21, #TY_F32_BUF
    b.eq 4f
    cbnz w0, .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    b 5f
4:
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef_reject
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    bl .Lemit_push
5:
    add w23, w23, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lp_bl_loop
.Lp_bl_alloc:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    mov w0, #0
    uxtw x1, w23
    bl .Lemit_mov64
    mov w0, #1
    mov x1, x22
    bl .Lemit_mov64
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 6f
    adrp x0, _rush_region_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_region_buf_alloc@GOTPAGEOFF]
    b 7f
6:
    adrp x0, _rush_jit_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_alloc@GOTPAGEOFF]
7:
    bl .Lemit_local_call
    cbz w23, 9f
    // ldr x1, [x0, #0] = 0xF9400001 (buf->data; NULL if alloc failed)
    movz w0, #0xF940, lsl #16
    movk w0, #0x0001
    bl .Lemit
    mov w24, w23
8:
    cbz w24, 9f
    sub w24, w24, #1
    cmp w21, #TY_F64_BUF
    b.eq .Lp_bl_flt
    cmp w21, #TY_F32_BUF
    b.eq .Lp_bl_f32
    // ldr x2, [sp], #16 = 0xF84107E2
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2
    bl .Lemit
    // cbz x1, #8 = 0xB4000041 (guard NULL buf->data on OOM)
    movz w0, #0xB400, lsl #16
    movk w0, #0x0041
    bl .Lemit
    cmp w21, #TY_U8_BUF
    b.eq .Lp_bl_u8
    // str x2, [x1, #(idx*8)] = 0xF9000022 | (idx << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x0022
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_u8:
    // strb w2, [x1, #idx] = 0x39000022 | (idx << 10)
    movz w0, #0x3900, lsl #16
    movk w0, #0x0022
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_flt:
    // ldr d0, [sp], #16 = 0xFC4107E0
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    // cbz x1, #8 = 0xB4000041
    movz w0, #0xB400, lsl #16
    movk w0, #0x0041
    bl .Lemit
    // str d0, [x1, #(idx*8)] = 0xFD000020 | (idx << 10)
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
.Lp_bl_f32:
    // ldr d0, [sp], #16 = 0xFC4107E0
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    // cbz x1, #12 = 0xB4000061 (skip fcvt + str on OOM)
    movz w0, #0xB400, lsl #16
    movk w0, #0x0061
    bl .Lemit
    // fcvt s0, d0 = 0x1E624000
    movz w0, #0x1E62, lsl #16
    movk w0, #0x4000
    bl .Lemit
    // str s0, [x1, #(idx*4)] = 0xBD000020 | (idx << 10)
    movz w0, #0xBD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b 8b
9:
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lp_var:

    // Variable reference
    bl .Ladvance
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq .Lp_undef
    mov w21, w0                 // slot or cap_idx
    mov w22, w1                 // ty
    cbnz w2, .Lp_cap_load
    mov w0, w21
    mov w1, w22
    bl .Lemit_load_local
    mov w0, w22
    mov w1, #0
    b .Lp_done
.Lp_cap_load:
    cmp w22, #TY_FLOAT
    b.eq 1f
    // ldr x0, [x20, #(cap_idx*8)] = 0xF9400280 | (cap_idx << 10)
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w0, w22
    mov w1, #0
    b .Lp_done
1:
    // ldr d0, [x20, #(cap_idx*8)] = 0xFD400280 | (cap_idx << 10)
    movz w0, #0xFD40, lsl #16
    movk w0, #0x0280
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w0, w22
    mov w1, #0
    b .Lp_done

.Lp_undef_x20:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x9, [x19, #COMP_TOKS]
    cmp x20, x9
    b.lo .Lp_undef
    sub x0, x20, x9
    lsr x0, x0, #5
    add x0, x0, #1
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_UNDEFINED
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_undef:
    // The missing variable's token was just consumed.
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x0, [x19, #COMP_POS]
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_UNDEFINED
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_priv:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x0, [x19, #COMP_POS]
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_PRIVATE
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_undef_alias:
    mov x0, #-1
    RUSH_ERR ERR_MUT_ALIAS
    b .Lp_undef_parsed
.Lp_undef_reg:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    b .Lp_undef_parsed
.Lp_undef_conc:
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b .Lp_undef_parsed
.Lp_undef_reject:
    mov x0, #-1
    RUSH_REJECT
.Lp_undef_parsed:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

// Struct constructor: Name { field: expr, ... } (x0 = struct_id >= 0)
.Lp_struct_lit:
    mov x21, x0                 // struct_id
    bl .Ladvance                // consume struct name
    bl .Ladvance                // consume '{'
.Lp_struct_lit_after_lbrace:
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x21, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_ENUM_OFF]
    cbnz w9, .Lpsl_err
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.ne .Lpsl_no_base
    bl .Ladvance                // consume '..'
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr             // w0 = base_ty, runtime x0 = base_ptr
    mov w23, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w23
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lp_undef
    tbz w0, #14, 1f
    bl .Lemit_auto_await
1:
    add w9, w21, #TY_STRUCT_BASE
    cmp w0, w9
    b.ne .Lp_undef

// Entry from generics.inc when base expression of matching generic struct is already parsed (x0 = runtime ptr, x21 = sid, x22 = StructDef*)
.Lp_struct_lit_from_base:
    // Reject cloning external stdlib structs with private fields unless opened for tests
    ldr x9, [x22, #SDEF_BODY_TOK_OFF]
    ldr x10, [x19, #COMP_USER_TOK]
    cmp x9, x10
    b.hs 2f
    ldr x9, [x19, #COMP_POS]
    cmp x9, x10
    b.lo 2f
    ldr w9, [x22, #SDEF_TESTABLE_OFF]
    cbnz w9, 2f
    ldr w10, [x22, #SDEF_GEN_ID_OFF]
    cbz w10, 10f
    sub w10, w10, #1
    add x11, x19, #COMP_GSTRUCTS_OFF
    lsl x12, x10, #8
    add x11, x11, x12
    ldr w9, [x11, #GSDEF_TESTABLE_OFF]
    cbnz w9, 2f
10:
    ldr x0, [x22, #SDEF_BODY_TOK_OFF]
    bl .Ltok_in_testable_range
    cbnz w0, 2f
    ldr w23, [x22, #SDEF_NFIELDS_OFF]
    add x4, x22, #SDEF_FIELDS_OFF
    mov w24, #0
1:
    cmp w24, w23
    b.hs 2f
    ldr w9, [x4, #SFLD_PRIV_OFF]
    tbz w9, #0, 11f
    tbz w9, #2, .Lp_priv
    ldr x10, [x19, #COMP_TEST_MODE]
    cbz x10, .Lp_priv
11:
    add x4, x4, #SFLD_SIZE
    add w24, w24, #1
    b 1b
2:
    // Spill base_ptr, allocate new struct, pop base_ptr into x1, copy all fields, push new_ptr
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    bl .Lemit
    ldr w0, [x22, #SDEF_NFIELDS_OFF]
    bl .Lemit_struct_alloc
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    ldr w24, [x22, #SDEF_NFIELDS_OFF]
    mov w23, #0
3:
    cmp w23, w24
    b.hs 4f
    movz w0, #0xF940, lsl #16
    movk w0, #0x0022
    orr w0, w0, w23, lsl #10    // ldr x2, [x1, #(i*8)]
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0002
    orr w0, w0, w23, lsl #10    // str x2, [x0, #(i*8)]
    bl .Lemit
    add w23, w23, #1
    b 3b
4:
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]! (push new_ptr)
    bl .Lemit
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpsl_done
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lpsl_err
    b .Lpsl_loop

// Shared helper for struct field shorthand `Type { x, y }`:
// x0 = field_tok -> emits load & move of same-named local/capture, returns w0 = ty or -1
.Lload_shorthand_field:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov x20, x0
    bl .Lpeek_kind
    cmp w0, #TOK_COMMA
    b.eq 0f
    cmp w0, #TOK_RBRACE
    b.ne 9f
0:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq 9f
    mov w21, w1
    cbnz w2, 1f
    mov w1, w21
    bl .Lemit_load_local
    b 2f
1:
    cmp w21, #TY_FLOAT
    b.eq 3f
    movz w1, #0xF940, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10
    bl .Lemit
    b 2f
3:
    movz w1, #0xFD40, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10
    bl .Lemit
2:
    mov x0, x20
    mov w1, #-1
    bl .Ltry_move_ident_tok
    mov w0, w21
    b 4f
9:
    mov w0, #-1
4:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lpsl_no_base:
    ldr w0, [x22, #SDEF_NFIELDS_OFF]
    bl .Lemit_struct_alloc
    // Push struct pointer onto [sp, #-16]! so nested calls cannot clobber it
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0
    bl .Lemit
.Lpsl_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq .Lpsl_done
    cbz w0, .Lpsl_err
    bl .Lcur_tok
    mov x23, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov x0, x21
    mov x1, x23
    bl .Lfind_struct_field      // x0 = idx, w1 = field_ty
    cmp x0, #0
    b.lt .Lpsl_err
    mov w24, w0                 // field_idx
    mov w25, w1                 // field_ty
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 10f
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w26, w0                 // val_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    b 710f
10:
    mov x0, x23
    bl .Lload_shorthand_field
    cmp w0, #-1
    b.eq .Lpsl_err
    mov w26, w0
710:
    tbnz w25, #14, 71f
    tbz w26, #14, 71f
    mov w0, w26
    bl .Lemit_auto_await
    mov w26, w0
71:
    ldr x9, [x19, #COMP_MODULES]
    cbnz x9, 7f
    ldr w9, [x22, #SDEF_GEN_ID_OFF]
    cbnz w9, 7f
    ldr x9, [x19, #COMP_IS_GENERIC_FN]
    cbz x9, 8f
7:
    cmp w25, w26
    b.eq 1f
    orr w9, w26, #TY_CONST
    cmp w9, w25
    b.eq 1f
    cmp w25, #TY_FLOAT
    b.ne 72f
    cbnz w26, 72f
    b 1f
72:
    mov w0, w26
    mov w1, w25
    bl .Ltry_coerce_to_dyn
    cbz w1, .Lpsl_err
    mov w26, w0
    b 1f
8:
    cmp w25, w26
    b.eq 1f
    mov w0, w26
    mov w1, w25
    bl .Ltry_coerce_to_dyn
    cbz w1, 81f
    mov w26, w0
    b 1f
81:
    orr w9, w25, w26
    tst w9, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.eq 1f
    orr w9, w26, #TY_CONST
    cmp w9, w25
    b.eq 1f
    b .Lpsl_err
1:
    cmp w25, #TY_FLOAT
    b.eq .Lpsl_flt
    // ldr x1, [sp] = 0xF94003E1
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    // str x0, [x1, #(idx*8)] = 0xF9000020 | (idx << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
    b .Lpsl_comma
.Lpsl_flt:
    mov w0, w26
    bl .Lcoerce_d0
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    // str d0, [x1, #(idx*8)] = 0xFD000020 | (idx << 10)
    movz w0, #0xFD00, lsl #16
    movk w0, #0x0020
    orr w0, w0, w24, lsl #10
    bl .Lemit
.Lpsl_comma:
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lpsl_loop
.Lpsl_err:
    // Pop struct ptr cleanly and flag err
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    b .Lp_undef
.Lpsl_done:
    bl .Ladvance                // consume '}'
    // ldr x0, [sp], #16 = 0xF84107E0
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    add w0, w21, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lp_call:
    bl .Ladvance                // consume name
    bl .Ladvance                // consume '('

    // Check builtins first:
    mov x0, x20
    adrp x1, .Ls_range_iter@PAGE
    add x1, x1, .Ls_range_iter@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 1f
    bl .Lparse_pipeline_after_range
    mov w1, #0
    b .Lp_done
1:
    mov x0, x20
    adrp x1, .Ls_buf_iter@PAGE
    add x1, x1, .Ls_buf_iter@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 2f
    bl .Lparse_pipeline_after_buf
    mov w1, #0
    b .Lp_done
2:
    mov x0, x20
    adrp x1, .Ls_par_for@PAGE
    add x1, x1, .Ls_par_for@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, .Lp_chk_par_chunks_mut
    bl .Lparse_par_for
    mov w1, #0
    b .Lp_done

.Lp_chk_par_chunks_mut:
    mov x0, x20
    adrp x1, .Ls_par_chunks_mut@PAGE
    add x1, x1, .Ls_par_chunks_mut@PAGEOFF
    mov w2, #14
    bl .Ltok_eq
    cbz w0, .Lp_chk_mutex
    bl .Lparse_par_chunks_mut
    mov w1, #0
    b .Lp_done

.Lp_chk_mutex:
    mov x0, x20
    adrp x1, .Ls_mutex@PAGE
    add x1, x1, .Ls_mutex@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lp_chk_breakpoint
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_reject
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w21, w0                 // inner_ty (preserve pre-await or auto-await?)
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0                 // resolved inner_ty
    tbnz w21, #14, .Lp_undef_reject
    cmp w21, #TY_FLOAT
    b.ne 10f
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
10:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    // Find or allocate StructDef with SDEF_IS_MUTEX_OFF=1 and field[0].ty=w21
    ldr x22, [x19, #COMP_NSTRUCTS]
    mov x23, #0
11:
    cmp x23, x22
    b.hs 12f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3
    ldr w9, [x24, #SDEF_IS_MUTEX_OFF]
    cbz w9, 110f
    ldr w9, [x24, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)]
    cmp w9, w21
    b.eq 13f
110:
    add x23, x23, #1
    b 11b
12:
    cmp x22, #MAX_STRUCTS
    b.hs .Lp_undef_reject
    mov x23, x22
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x24, x2, x3
    str xzr, [x24, #SDEF_HASH_OFF]
    adrp x9, .Ls_mutex@PAGE
    add x9, x9, .Ls_mutex@PAGEOFF
    str x9, [x24, #SDEF_PTR_OFF]
    mov w9, #5
    str w9, [x24, #SDEF_LEN_OFF]
    mov w9, #1
    str w9, [x24, #SDEF_NFIELDS_OFF]
    str wzr, [x24, #SDEF_GEN_ID_OFF]
    str wzr, [x24, #SDEF_IS_ENUM_OFF]
    str wzr, [x24, #SDEF_VPAY_MASK_OFF]
    str wzr, [x24, #SDEF_IS_TUPLE_OFF]
    str w9, [x24, #SDEF_IS_CONST_OFF]
    str wzr, [x24, #SDEF_IS_RECORD_OFF]
    str w9, [x24, #SDEF_IS_MUTEX_OFF]
    str wzr, [x24, #SDEF_METHOD_HEAD_OFF]
    str wzr, [x24, #SDEF_IS_DYN_OFF]
    str wzr, [x24, #SDEF_IS_DELEGATE_OFF]
    str w21, [x24, #SDEF_FIELDS_OFF + SFLD_TY_OFF]
    add x22, x22, #1
    str x22, [x19, #COMP_NSTRUCTS]
13:
    adrp x0, _rush_mutex_alloc@GOTPAGE
    ldr x0, [x0, _rush_mutex_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    add w0, w23, #TY_STRUCT_BASE
    mov w1, #0
    b .Lp_done

.Lp_chk_breakpoint:
    mov x0, x20
    adrp x1, .Ls_asm@PAGE
    add x1, x1, .Ls_asm@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lp_chk_breakpoint_real
    ldr x9, [x19, #COMP_CODE_MODE]
    cbnz x9, .Lp_undef_reject

    // asm("..." [, in0 [, in1]])
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    cmp w9, #TOK_STRING
    b.ne .Lp_undef_reject
    mov x21, x0                     // str Token*
    bl .Ladvance
    // Check optional in0
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lp_asm_emit
    bl .Lparse_expr
    bl .Lemit_auto_await
    // Check optional in1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, .Lp_asm_emit
    // Push in0: str x0, [sp, #-16]! (0xF81F0FE0)
    movz w0, #0x0FE0
    movk w0, #0xF81F, lsl #16
    bl .Lemit
    bl .Lparse_expr
    bl .Lemit_auto_await
    // mov x1, x0 (0xAA0003E1); ldr x0, [sp], #16 (0xF84107E0)
    movz w0, #0x03E1
    movk w0, #0xAA00, lsl #16
    bl .Lemit
    movz w0, #0x07E0
    movk w0, #0xF841, lsl #16
    bl .Lemit
.Lp_asm_emit:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    ldr x0, [x21, #TOK_PTR_OFF]
    ldr w1, [x21, #TOK_LEN_OFF]
    bl .Lasm_emit_str_arm64
    cbnz w0, .Lp_undef_reject
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_breakpoint_real:
    mov x0, x20
    adrp x1, .Ls_breakpoint@PAGE
    add x1, x1, .Ls_breakpoint@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, .Lp_chk_panic
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 1f
    tbnz x9, #10, 1f
    mov w0, #1
    mov x1, x20
    bl .Lemit_dbg_safepoint
1:
    movz w0, #0xD280, lsl #16
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_panic:
    mov x0, x20
    adrp x1, .Ls_panic@PAGE
    add x1, x1, .Ls_panic@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lp_chk_type_name
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_STR
    b.ne .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    adrp x0, _rush_panic@GOTPAGE
    ldr x0, [x0, _rush_panic@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_type_name:
    mov x0, x20
    adrp x1, .Ls_type_name@PAGE
    add x1, x1, .Ls_type_name@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w21, w0                 // expr_ty
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    // Format type name into 160B stack buffer [sp..sp+159]
    sub sp, sp, #160
    mov x22, sp                 // buf_start
    mov x23, sp                 // cur
    mov w24, #0                 // has_arr_bracket
    tbz w21, #13, 1f
    adrp x1, .Ls_readonly_pre@PAGE
    add x1, x1, .Ls_readonly_pre@PAGEOFF
    mov x0, x23
    mov x2, #9
    bl _memcpy
    add x23, x23, #9
    bic w21, w21, #TY_CONST
1:
    tbz w21, #15, 2f
    adrp x1, .Ls_array@PAGE
    add x1, x1, .Ls_array@PAGEOFF
    mov x0, x23
    mov x2, #5
    bl _memcpy
    add x23, x23, #5
    mov w9, #'['
    strb w9, [x23], #1
    mov w24, #1
    bic w21, w21, #TY_ARRAY
2:
    cmp w21, #TY_INT
    b.ne 3f
    adrp x1, .Ls_int@PAGE
    add x1, x1, .Ls_int@PAGEOFF
    mov x2, #3
    b 8f
3:
    cmp w21, #TY_FLOAT
    b.ne 4f
    adrp x1, .Ls_float@PAGE
    add x1, x1, .Ls_float@PAGEOFF
    mov x2, #5
    b 8f
4:
    cmp w21, #TY_ATOMIC_I64
    b.ne 41f
    adrp x1, .Ls_atomic_i64@PAGE
    add x1, x1, .Ls_atomic_i64@PAGEOFF
    mov x2, #10
    b 8f
41:
    cmp w21, #TY_CHAN
    b.ne 42f
    adrp x1, .Ls_chan@PAGE
    add x1, x1, .Ls_chan@PAGEOFF
    mov x2, #4
    b 8f
42:
    cmp w21, #TY_I64_BUF
    b.ne 43f
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov x2, #7
    b 8f
43:
    cmp w21, #TY_F64_BUF
    b.ne 435f
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov x2, #7
    b 8f
435:
    cmp w21, #TY_F32_BUF
    b.ne 44f
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov x2, #7
    b 8f
44:
    cmp w21, #TY_U8_BUF
    b.ne 45f
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov x2, #6
    b 8f
45:
    cmp w21, #TY_STR
    b.ne 46f
    adrp x1, .Ls_str@PAGE
    add x1, x1, .Ls_str@PAGEOFF
    mov x2, #3
    b 8f
46:
    cmp w21, #TY_RANGE
    b.ne 47f
    adrp x1, .Ls_Range@PAGE
    add x1, x1, .Ls_Range@PAGEOFF
    mov x2, #5
    b 8f
47:
    cmp w21, #TY_STRUCT_BASE
    b.lt 47f
    sub w0, w21, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr x1, [x2, #SDEF_PTR_OFF]
    ldr w2, [x2, #SDEF_LEN_OFF]
    uxtw x2, w2
    cbz x1, 47f
    cbz x2, 47f
    cmp x2, #64
    b.ls 8f
    mov x2, #64
    b 8f
47:
    adrp x1, .Ls_struct@PAGE
    add x1, x1, .Ls_struct@PAGEOFF
    mov x2, #6
8:
    mov x0, x23
    stp x2, xzr, [sp, #-16]!
    bl _memcpy
    ldp x2, xzr, [sp], #16
    add x23, x23, x2
    cbz w24, 9f
    mov w9, #']'
    strb w9, [x23], #1
9:
    mov x0, x22
    sub x1, x23, x22
    bl .Lemit_str_lit_bytes
    add sp, sp, #160
    b.ne .Lp_str_oom
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done

.Lp_chk_atomic:
    mov x0, x20
    adrp x1, .Ls_atomic_i64@PAGE
    add x1, x1, .Ls_atomic_i64@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_load
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_reject
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_atomic_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_atomic_alloc@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_ATOMIC_I64
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_load:
    mov x0, x20
    adrp x1, .Ls_atomic_load@PAGE
    add x1, x1, .Ls_atomic_load@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_store
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_atomic_load_emit:
    movz w0, #0xC8DF, lsl #16
    movk w0, #0xFC00            // ldar x0, [x0]
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_store:
    mov x0, x20
    adrp x1, .Ls_atomic_store@PAGE
    add x1, x1, .Ls_atomic_store@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_add
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_store_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    movz w0, #0xC89F, lsl #16
    movk w0, #0xFC01            // stlr x1, [x0]
    bl .Lemit
    movz w0, #0xAA01, lsl #16
    movk w0, #0x03E0            // mov x0, x1
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_add:
    mov x0, x20
    adrp x1, .Ls_atomic_add@PAGE
    add x1, x1, .Ls_atomic_add@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_sub
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_add_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    movz w0, #0xF8E1, lsl #16
    movk w0, #0x0002            // ldaddal x1, x2, [x0]
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E0            // mov x0, x2
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_sub:
    mov x0, x20
    adrp x1, .Ls_atomic_sub@PAGE
    add x1, x1, .Ls_atomic_sub@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_swap
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_sub_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xCB01, lsl #16
    movk w0, #0x03E1            // neg x1, x1
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    movz w0, #0xF8E1, lsl #16
    movk w0, #0x0002            // ldaddal x1, x2, [x0]
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E0            // mov x0, x2
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_swap:
    mov x0, x20
    adrp x1, .Ls_atomic_swap@PAGE
    add x1, x1, .Ls_atomic_swap@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, .Lp_chk_atomic_cas
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_swap_val:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    movz w0, #0xF8E1, lsl #16
    movk w0, #0x8002            // swpal x1, x2, [x0]
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E0            // mov x0, x2
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Lp_chk_atomic_cas:
    mov x0, x20
    adrp x1, .Ls_atomic_cas@PAGE
    add x1, x1, .Ls_atomic_cas@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 3f
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_ATOMIC_I64
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_atomic_cas_args:
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (desired)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (expected)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (atomic ptr)
    bl .Lemit
    movz w0, #0xAA01, lsl #16
    movk w0, #0x03E3            // mov x3, x1
    bl .Lemit
    movz w0, #0xC8E1, lsl #16
    movk w0, #0xFC02            // casal x1, x2, [x0]
    bl .Lemit
    movz w0, #0xEB03, lsl #16
    movk w0, #0x003F            // cmp x1, x3
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    mov x0, x20
    adrp x1, .Ls_chan@PAGE
    add x1, x1, .Ls_chan@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 3f
    // chan(cap?)
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne 21f
    mov w0, #0
    mov x1, #16
    bl .Lemit_mov64
    b 22f
21:
    bl .Lparse_expr
22:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_create@GOTPAGE
    ldr x0, [x0, _rush_chan_create@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_CHAN
    mov w1, #0
    b .Lp_done
3:
    mov x0, x20
    adrp x1, .Ls_send@PAGE
    add x1, x1, .Ls_send@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 4f
    // send(ch, val)
    bl .Lparse_expr
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_send_val:
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 31f
    // fmov x1, d0 = 0x9E660001
    movz w0, #0x9E66, lsl #16
    movk w0, #0x0001
    bl .Lemit
    b 32f
31:
    // mov x1, x0 = 0xAA0003E1
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1
    bl .Lemit
32:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // ldr x0, [sp], #16 = 0xF84107E0
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    adrp x0, _rush_chan_send@GOTPAGE
    ldr x0, [x0, _rush_chan_send@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
4:
    mov x0, x20
    adrp x1, .Ls_recv@PAGE
    add x1, x1, .Ls_recv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 5f
    // recv(ch) -> blocking recv returning val
    bl .Lparse_expr
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_recv_emit:
    // sub sp, sp, #16 = 0xD10043FF; zero slot so closed recv returns 0
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit
    // str xzr, [sp] = 0xF90003FF
    movz w0, #0xF900, lsl #16
    movk w0, #0x03FF
    bl .Lemit
    // mov x1, sp = 0x910003E1
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    // mov x2, #1 = 0xD2800022
    movz w0, #0xD280, lsl #16
    movk w0, #0x0022
    bl .Lemit
    adrp x0, _rush_chan_recv@GOTPAGE
    ldr x0, [x0, _rush_chan_recv@GOTPAGEOFF]
    bl .Lemit_call_abs
    // ldr x0, [sp], #16 = 0xF84107E0
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
5:
    mov x0, x20
    adrp x1, .Ls_try_recv@PAGE
    add x1, x1, .Ls_try_recv@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 6f
    bl .Lparse_expr
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_try_recv_emit:
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    // mov x2, #0 = 0xD2800002
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002
    bl .Lemit
    adrp x0, _rush_chan_recv@GOTPAGE
    ldr x0, [x0, _rush_chan_recv@GOTPAGEOFF]
    bl .Lemit_call_abs
    // cmp x0, #0; ldr x9, [sp], #16; csinv x0, x9, xzr, ne -> returns -1 if empty
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E9
    bl .Lemit
    // csinv x0, x9, xzr, ne = 0xDA9F1120
    movz w0, #0xDA9F, lsl #16
    movk w0, #0x1120
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
6:
    mov x0, x20
    adrp x1, .Ls_close@PAGE
    add x1, x1, .Ls_close@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 7f
    bl .Lparse_expr
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lp_chan_close_emit:
    adrp x0, _rush_chan_close@GOTPAGE
    ldr x0, [x0, _rush_chan_close@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #0
    mov x1, #0
    bl .Lemit_mov64
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
7:
    mov x0, x20
    adrp x1, .Ls_chan_cap@PAGE
    add x1, x1, .Ls_chan_cap@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 71f
    mov w0, #1
    adrp x1, _rush_chan_cap@GOTPAGE
    ldr x1, [x1, _rush_chan_cap@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
71:
    mov x0, x20
    adrp x1, .Ls_chan_len@PAGE
    add x1, x1, .Ls_chan_len@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 72f
    mov w0, #1
    adrp x1, _rush_chan_len@GOTPAGE
    ldr x1, [x1, _rush_chan_len@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
72:
    mov x0, x20
    adrp x1, .Ls_chan_limit@PAGE
    add x1, x1, .Ls_chan_limit@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 73f
    mov w0, #1
    adrp x1, _rush_chan_limit@GOTPAGE
    ldr x1, [x1, _rush_chan_limit@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
73:
    mov x0, x20
    adrp x1, .Ls_chan_set_limit@PAGE
    add x1, x1, .Ls_chan_set_limit@PAGEOFF
    mov w2, #14
    bl .Ltok_eq
    cbz w0, 74f
    mov w0, #2
    adrp x1, _rush_chan_set_limit@GOTPAGE
    ldr x1, [x1, _rush_chan_set_limit@GOTPAGEOFF]
    mov w2, #TY_CHAN
    bl .Lemit_checked_gp
    b .Lp_gp_return
74:
    mov x0, x20
    adrp x1, .Ls_send_ct@PAGE
    add x1, x1, .Ls_send_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 75f
    bl .Lparse_expr
    cmp w0, #TY_CHAN
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_send_ct_val:
    bl .Lparse_expr             // val
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 741f
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
741:
    mov w0, #TY_INT
    bl .Lemit_push              // push val
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // ct
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (ct)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (val)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (ch)
    bl .Lemit
    adrp x0, _rush_chan_send_ct@GOTPAGE
    ldr x0, [x0, _rush_chan_send_ct@GOTPAGEOFF]
    bl .Lemit_call_abs
    b .Lp_gp_return
75:
    mov x0, x20
    adrp x1, .Ls_recv_ct@PAGE
    add x1, x1, .Ls_recv_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 76f
    bl .Lparse_expr
    cmp w0, #TY_CHAN
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    mov w0, #TOK_COMMA
    bl .Lexpect
.Lp_chan_recv_ct_arg:
    bl .Lparse_expr             // ct
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lp_undef_reject
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (ct)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (ch)
    bl .Lemit
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF            // sub sp, sp, #16
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03FF            // str xzr, [sp]
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E1            // mov x1, sp
    bl .Lemit
    adrp x0, _rush_chan_recv_ct@GOTPAGE
    ldr x0, [x0, _rush_chan_recv_ct@GOTPAGEOFF]
    bl .Lemit_call_abs
    movz w0, #0xB100, lsl #16
    movk w0, #0x081F            // cmn x0, #2
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E9            // ldr x9, [sp], #16
    bl .Lemit
    movz w0, #0x9280, lsl #16
    movk w0, #0x0020            // mov x0, #-2
    bl .Lemit
    movz w0, #0x9A89, lsl #16   // csel x0, x0, x9, eq
    bl .Lemit
    b .Lp_gp_return
76:
    mov x0, x20
    adrp x1, .Ls_clock_ns@PAGE
    add x1, x1, .Ls_clock_ns@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 77f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_clock_ns@GOTPAGE
    ldr x0, [x0, _rush_clock_ns@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    b .Lp_gp_return
77:
    mov x0, x20
    adrp x1, .Ls_num_threads@PAGE
    add x1, x1, .Ls_num_threads@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 8f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_num_threads@GOTPAGE
    ldr x0, [x0, _rush_num_threads@GOTPAGEOFF]
    bl .Lemit_call_abs
    // uxtw x0, w0 = 0xD3407C00 (or ubfm x0, x0, #0, #31 = 0xD3407C00)
    movz w0, #0xD340, lsl #16
    movk w0, #0x7C00
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
8:
    mov x0, x20
    adrp x1, .Ls_task_race@PAGE
    add x1, x1, .Ls_task_race@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 9f
    bl .Lparse_task_race
    mov w1, #0
    b .Lp_done
9:
    mov x0, x20
    adrp x1, .Ls_task_all@PAGE
    add x1, x1, .Ls_task_all@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 10f
    bl .Lparse_task_all
    mov w1, #0
    b .Lp_done
10:
    mov x0, x20
    adrp x1, .Ls_int@PAGE
    add x1, x1, .Ls_int@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 11f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_FLOAT
    b.ne 101f
    // fcvtzs x0, d0 = 0x9E780000
    movz w0, #0x9E78, lsl #16
    bl .Lemit
101:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
11:
    mov x0, x20
    adrp x1, .Ls_float@PAGE
    add x1, x1, .Ls_float@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 12f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w21
    bl .Lcoerce_d0
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
12:
    mov x0, x20
    adrp x1, .Ls_sqrt@PAGE
    add x1, x1, .Ls_sqrt@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 13f
    bl .Lparse_expr
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, w21
    bl .Lcoerce_d0
    // fsqrt d0, d0 = 0x1E61C000
    movz w0, #0x1E61, lsl #16
    movk w0, #0xC000
    bl .Lemit
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
13:
    mov x0, x20
    adrp x1, .Ls_abs@PAGE
    add x1, x1, .Ls_abs@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 14f
    bl .Lparse_expr
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w0, #TY_FLOAT
    b.hi .Lp_undef
9:
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_FLOAT
    b.ne 131f
    // fabs d0, d0 = 0x1E60C000
    movz w0, #0x1E60, lsl #16
    movk w0, #0xC000
    bl .Lemit
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
131:
    // cmp x0, #0; cneg x0, x0, lt (csneg x0, x0, x0, ge = 0xDA80A400)
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0xDA80, lsl #16
    movk w0, #0xA400
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
14:
    mov x0, x20
    adrp x1, .Ls_array@PAGE
    add x1, x1, .Ls_array@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, .Lp_array
    mov x0, x20
    adrp x1, .Ls_array_copy@PAGE
    add x1, x1, .Ls_array_copy@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lp_array_copy
    mov x0, x20
    adrp x1, .Ls_i64_buf@PAGE
    add x1, x1, .Ls_i64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 15f
    mov w21, #TY_I64_BUF
    mov x22, #8
    b .Lp_buf_ctor
15:
    mov x0, x20
    adrp x1, .Ls_f64_buf@PAGE
    add x1, x1, .Ls_f64_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 155f
    mov w21, #TY_F64_BUF
    mov x22, #8
    b .Lp_buf_ctor
155:
    mov x0, x20
    adrp x1, .Ls_f32_buf@PAGE
    add x1, x1, .Ls_f32_buf@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 16f
    mov w21, #TY_F32_BUF
    mov x22, #4
    b .Lp_buf_ctor
16:
    mov x0, x20
    adrp x1, .Ls_u8_buf@PAGE
    add x1, x1, .Ls_u8_buf@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 17f
    mov w21, #TY_U8_BUF
    mov x22, #1
.Lp_buf_ctor:
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 141f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
141:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, #1
    mov x1, x22
    bl .Lemit_mov64
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    adrp x0, _rush_region_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_region_buf_alloc@GOTPAGEOFF]
    b 2f
1:
    adrp x0, _rush_jit_buf_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_alloc@GOTPAGEOFF]
2:
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done
17:
    mov x0, x20
    adrp x1, .Ls_len@PAGE
    add x1, x1, .Ls_len@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 18f
    bl .Lparse_expr
    mov w21, w0
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_STR
    b.ne 171f
    // ldr x0, [x0, #0] = 0xF9400000
    movz w0, #0xF940, lsl #16
    bl .Lemit
    b 172f
171:
    bic w9, w21, #TY_CONST
    cmp w9, #TY_RANGE
    b.ne 1715f
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    b 172f
1715:
    bl .Lcheck_session_buf
    // ldr x0, [x0, #8] = 0xF9400400
    movz w0, #0xF940, lsl #16
    movk w0, #0x0400
    bl .Lemit
172:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
18:
    mov x0, x20
    adrp x1, .Ls_buf_fill@PAGE
    add x1, x1, .Ls_buf_fill@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 19f
    bl .Lparse_expr
    mov w21, w0                 // buf ty
    tst w21, #(TY_ARRAY | TY_TASK | TY_CONST)
    b.ne .Lp_undef
    bl .Lcheck_session_buf
    mov w0, #TY_INT
    bl .Lemit_push              // push buf ptr
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    mov w22, w0                 // val ty
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    cmp w22, #TY_FLOAT
    b.ls 1f
    mov x1, #-1
    RUSH_REJECT
1:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w21, #TY_F64_BUF
    b.eq 181f
    cmp w21, #TY_F32_BUF
    b.eq 181f
    cmp w22, #TY_FLOAT
    b.ne 182f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
182:
    // mov x1, x0 = 0xAA0003E1; ldr x0, [sp], #16 = 0xF84107E0
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    cmp w21, #TY_U8_BUF
    b.eq 183f
    adrp x0, _rush_asm_buf_fill_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_i64@GOTPAGEOFF]
    b 184f
183:
    adrp x0, _rush_asm_buf_fill_u8@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_u8@GOTPAGEOFF]
    b 184f
181:
    mov w0, w22
    bl .Lcoerce_d0
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    cmp w21, #TY_F32_BUF
    b.eq 1815f
    adrp x0, _rush_asm_buf_fill_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_f64@GOTPAGEOFF]
    b 184f
1815:
    adrp x0, _rush_asm_buf_fill_f32@GOTPAGE
    ldr x0, [x0, _rush_asm_buf_fill_f32@GOTPAGEOFF]
184:
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
19:
    mov x0, x20
    adrp x1, .Ls_hash@PAGE
    add x1, x1, .Ls_hash@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, .Lcompile_builtin_hash
    mov x0, x20
    adrp x1, .Ls_eq@PAGE
    add x1, x1, .Ls_eq@PAGEOFF
    mov w2, #2
    bl .Ltok_eq
    cbnz w0, .Lcompile_builtin_eq
    mov x0, x20
    adrp x1, .Ls_hash_i64@PAGE
    add x1, x1, .Ls_hash_i64@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 20f
    bl .Lparse_expr
    cmp w0, #TY_FLOAT
    b.ne 191f
    movz w0, #0x9E78, lsl #16
    bl .Lemit
191:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Inline ARM64 CRC32C: crc32cx w0, wzr, x0 = 0x9AC05FE0
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x5FE0
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
20:
    mov x0, x20
    adrp x1, .Ls_str_hash@PAGE
    add x1, x1, .Ls_str_hash@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 201f
    mov w0, #1
    adrp x1, _rush_asm_str_hash@GOTPAGE
    ldr x1, [x1, _rush_asm_str_hash@GOTPAGEOFF]
    b .Lp_gp_helper
201:
    mov x0, x20
    adrp x1, .Ls_str_eq@PAGE
    add x1, x1, .Ls_str_eq@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 21f
    mov w0, #2
    adrp x1, _rush_asm_str_eq@GOTPAGE
    ldr x1, [x1, _rush_asm_str_eq@GOTPAGEOFF]
    mov w2, #0x88
    bl .Lemit_checked_gp
    b .Lp_gp_return
21:
    mov x0, x20
    adrp x1, .Ls_u8_hash@PAGE
    add x1, x1, .Ls_u8_hash@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 22f
    mov w0, #3
    adrp x1, _rush_asm_u8_hash@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_hash@GOTPAGEOFF]
    b .Lp_gp_helper
22:
    mov x0, x20
    adrp x1, .Ls_u8_crc32c@PAGE
    add x1, x1, .Ls_u8_crc32c@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, .Lp_crc_legacy
    adrp x1, _rush_asm_u8_crc32c@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_crc32c@GOTPAGEOFF]
    b .Lp_crc_emit
.Lp_crc_legacy:
    mov x0, x20
    adrp x1, .Ls_u8_crc32@PAGE
    add x1, x1, .Ls_u8_crc32@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, .Lp_after_crc
    adrp x1, _rush_asm_u8_crc32@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_crc32@GOTPAGEOFF]
.Lp_crc_emit:
    mov w0, #4
    mov w2, #TY_U8_BUF
    movk w2, #1, lsl #16
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_after_crc:
    mov x0, x20
    adrp x1, .Ls_u8_le@PAGE
    add x1, x1, .Ls_u8_le@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lp_check_put_le
    mov w0, #3
    adrp x1, _rush_asm_u8_le@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_le@GOTPAGEOFF]
    mov w2, #(TY_U8_BUF | (1 << 12))
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_check_put_le:
    mov x0, x20
    adrp x1, .Ls_u8_put_le@PAGE
    add x1, x1, .Ls_u8_put_le@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, .Lp_after_le
    mov w0, #4
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_u8_put_le@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_put_le@GOTPAGEOFF]
    mov w2, #TY_U8_BUF
    movk w2, #1, lsl #16
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_after_le:
    mov x0, x20
    adrp x1, .Ls_u8_eq@PAGE
    add x1, x1, .Ls_u8_eq@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 23f
    mov w0, #4
    adrp x1, _rush_asm_u8_eq@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_eq@GOTPAGEOFF]
    b .Lp_gp_helper
23:
    mov x0, x20
    adrp x1, .Ls_u8_count_records@PAGE
    add x1, x1, .Ls_u8_count_records@PAGEOFF
    mov w2, #16
    bl .Ltok_eq
    cbz w0, .Lp_check_gram
    mov w0, #4
    adrp x1, _rush_asm_u8_count_records@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_count_records@GOTPAGEOFF]
    mov w2, #((TY_STR << 12) | TY_U8_BUF)
    b .Lp_checked_gp
.Lp_check_gram:
    mov x0, x20
    adrp x1, .Ls_u8_gram_add@PAGE
    add x1, x1, .Ls_u8_gram_add@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, .Lp_check_u8_find
    mov w0, #8
    movk w0, #0xE0, lsl #16
    adrp x1, _rush_asm_u8_gram_add@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_gram_add@GOTPAGEOFF]
    movz w2, #TY_U8_BUF
    movk w2, #(TY_I64_BUF * 0x1110), lsl #16
.Lp_checked_gp:
    bl .Lemit_checked_gp
    b .Lp_gp_return
.Lp_check_u8_find:
    mov x0, x20
    adrp x1, .Ls_u8_find@PAGE
    add x1, x1, .Ls_u8_find@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 24f
    mov w0, #4
    adrp x1, _rush_asm_u8_find@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_find@GOTPAGEOFF]
    b .Lp_gp_helper
24:
    mov x0, x20
    adrp x1, .Ls_u8_find_byte@PAGE
    add x1, x1, .Ls_u8_find_byte@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, 25f
    mov w0, #4
    adrp x1, _rush_asm_u8_find_byte@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_find_byte@GOTPAGEOFF]
    b .Lp_gp_helper
25:
    mov x0, x20
    adrp x1, .Ls_u8_write_str@PAGE
    add x1, x1, .Ls_u8_write_str@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, 26f
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_u8_write_str@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_write_str@GOTPAGEOFF]
    b .Lp_gp_helper
26:
    mov x0, x20
    adrp x1, .Ls_u8_write_int@PAGE
    add x1, x1, .Ls_u8_write_int@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, .Lp_chk_capture_pcs
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_u8_write_int@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_write_int@GOTPAGEOFF]
    b .Lp_gp_helper
.Lp_chk_capture_pcs:
    mov x0, x20
    adrp x1, .Ls_capture_pcs@PAGE
    add x1, x1, .Ls_capture_pcs@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, .Lp_chk_symbolicate_pcs
    mov w0, #3
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_capture_pcs@GOTPAGE
    ldr x1, [x1, _rush_asm_capture_pcs@GOTPAGEOFF]
    b .Lp_gp_helper
.Lp_chk_symbolicate_pcs:
    mov x0, x20
    adrp x1, .Ls_symbolicate_pcs@PAGE
    add x1, x1, .Ls_symbolicate_pcs@PAGEOFF
    mov w2, #15
    bl .Ltok_eq
    cbz w0, .Lp_chk_symtab_lookup
    mov w0, #6
    movk w0, #8, lsl #16
    adrp x1, _rush_asm_symbolicate_pcs@GOTPAGE
    ldr x1, [x1, _rush_asm_symbolicate_pcs@GOTPAGEOFF]
    b .Lp_gp_helper
.Lp_chk_symtab_lookup:
    mov x0, x20
    adrp x1, .Ls_symtab_lookup@PAGE
    add x1, x1, .Ls_symtab_lookup@PAGEOFF
    mov w2, #13
    bl .Ltok_eq
    cbz w0, 27f
    mov w0, #5
    movk w0, #18, lsl #16
    adrp x1, _rush_asm_symtab_lookup@GOTPAGE
    ldr x1, [x1, _rush_asm_symtab_lookup@GOTPAGEOFF]
    b .Lp_gp_helper
27:
    mov x0, x20
    adrp x1, .Ls_buf_copy@PAGE
    add x1, x1, .Ls_buf_copy@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 28f
    mov w0, #5
    orr w0, w0, #(1 << 16)
    adrp x1, _rush_asm_buf_copy@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_copy@GOTPAGEOFF]
    b .Lp_gp_helper
28:
    mov x0, x20
    adrp x1, .Ls_buf_gather@PAGE
    add x1, x1, .Ls_buf_gather@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 29f
    mov w0, #4
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_buf_gather@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather@GOTPAGEOFF]
    b .Lp_gp_helper
29:
    mov x0, x20
    adrp x1, .Ls_buf_gather2@PAGE
    add x1, x1, .Ls_buf_gather2@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 290f
    mov w0, #5
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_buf_gather2@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather2@GOTPAGEOFF]
    b .Lp_gp_helper
290:
    mov x0, x20
    adrp x1, .Ls_buf_gather_join3@PAGE
    add x1, x1, .Ls_buf_gather_join3@PAGEOFF
    mov w2, #16
    bl .Ltok_eq
    cbz w0, 291f
    mov w0, #8
    movk w0, #7, lsl #16
    adrp x1, _rush_asm_buf_gather_join3@GOTPAGE
    ldr x1, [x1, _rush_asm_buf_gather_join3@GOTPAGEOFF]
    b .Lp_gp_helper
291:
    mov x0, x20
    adrp x1, .Ls_u8_ht_lookup@PAGE
    add x1, x1, .Ls_u8_ht_lookup@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, 30f
    mov w0, #7
    adrp x1, _rush_asm_u8_ht_lookup@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_ht_lookup@GOTPAGEOFF]
    b .Lp_gp_helper
30:
    mov x0, x20
    adrp x1, .Ls_f64_filter_gt@PAGE
    add x1, x1, .Ls_f64_filter_gt@PAGEOFF
    mov w2, #13
    bl .Ltok_eq
    cbz w0, 31f
    mov w0, #3
    movk w0, #4, lsl #16
    mov w2, #0x516
    adrp x1, _rush_asm_f64_filter_gt@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_filter_gt@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
31:
    mov x0, x20
    adrp x1, .Ls_f64_scatter_add@PAGE
    add x1, x1, .Ls_f64_scatter_add@PAGEOFF
    mov w2, #15
    bl .Ltok_eq
    cbz w0, 32f
    mov w0, #4
    movk w0, #1, lsl #16
    adrp x1, _rush_asm_f64_scatter_add@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_scatter_add@GOTPAGEOFF]
    b .Lp_gp_helper
32:
    mov x0, x20
    adrp x1, .Ls_f64_matmul@PAGE
    add x1, x1, .Ls_f64_matmul@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 321f
    mov w0, #6
    orr w0, w0, #(4 << 16)
    adrp x1, _rush_asm_f64_matmul@GOTPAGE
    ldr x1, [x1, _rush_asm_f64_matmul@GOTPAGEOFF]
    b .Lp_gp_helper
321:
    mov x0, x20
    adrp x1, .Ls_f32_dot@PAGE
    add x1, x1, .Ls_f32_dot@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 322f
    mov w0, #2
    mov w2, #0xAA
    adrp x1, _rush_asm_f32_dot@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_dot@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done
322:
    mov x0, x20
    adrp x1, .Ls_f32_matmul@PAGE
    add x1, x1, .Ls_f32_matmul@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 3221f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #6
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_matmul@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_matmul@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3221:
    mov x0, x20
    adrp x1, .Ls_f32_matvec@PAGE
    add x1, x1, .Ls_f32_matvec@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 3222f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3222:
    mov x0, x20
    adrp x1, .Ls_q8_0_matvec@PAGE
    add x1, x1, .Ls_q8_0_matvec@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 3223f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAA7
    adrp x1, _rush_asm_q8_0_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_q8_0_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3223:
    mov x0, x20
    adrp x1, .Ls_q4_0_matvec@PAGE
    add x1, x1, .Ls_q4_0_matvec@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 3224f
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, 1f
    mov x9, #1
    str x9, [x19, #COMP_NEEDS_GROUP]
1:
    mov w0, #5
    orr w0, w0, #(4 << 16)
    mov w2, #0xAA7
    adrp x1, _rush_asm_q4_0_matvec@GOTPAGE
    ldr x1, [x1, _rush_asm_q4_0_matvec@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3224:
    mov x0, x20
    adrp x1, .Ls_f32_rms_norm@PAGE
    add x1, x1, .Ls_f32_rms_norm@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, 3225f
    mov w0, #4
    orr w0, w0, #(8 << 16)
    movz w2, #0xA1AA
    adrp x1, _rush_asm_f32_rms_norm@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_rms_norm@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3225:
    mov x0, x20
    adrp x1, .Ls_f32_softmax@PAGE
    add x1, x1, .Ls_f32_softmax@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 3226f
    mov w0, #2
    orr w0, w0, #(2 << 16)
    mov w2, #0xAA
    adrp x1, _rush_asm_f32_softmax@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_softmax@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3226:
    mov x0, x20
    adrp x1, .Ls_f32_swiglu@PAGE
    add x1, x1, .Ls_f32_swiglu@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 3227f
    mov w0, #3
    orr w0, w0, #(4 << 16)
    mov w2, #0xAAA
    adrp x1, _rush_asm_f32_swiglu@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_swiglu@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3227:
    mov x0, x20
    adrp x1, .Ls_f32_axpy@PAGE
    add x1, x1, .Ls_f32_axpy@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3228f
    mov w0, #3
    orr w0, w0, #(1 << 16)
    mov w2, #0x1AA
    adrp x1, _rush_asm_f32_axpy@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_axpy@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3228:
    mov x0, x20
    adrp x1, .Ls_f32_rope@PAGE
    add x1, x1, .Ls_f32_rope@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3229f
    mov w0, #6
    orr w0, w0, #(1 << 16)
    movz w2, #0x000A
    movk w2, #0x1, lsl #16      // 0x01000A
    adrp x1, _rush_asm_f32_rope@GOTPAGE
    ldr x1, [x1, _rush_asm_f32_rope@GOTPAGEOFF]
    bl .Lemit_checked_gp
    b .Lp_gp_return
3229:
    mov x0, x20
    adrp x1, .Ls_u8_as_f32@PAGE
    add x1, x1, .Ls_u8_as_f32@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 32291f
    mov w21, #TY_F32_BUF
    adrp x23, _rush_asm_u8_as_f32@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_f32@GOTPAGEOFF]
    b .Lp_u8_as_typed
32291:
    mov x0, x20
    adrp x1, .Ls_u8_as_f64@PAGE
    add x1, x1, .Ls_u8_as_f64@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 32292f
    mov w21, #TY_F64_BUF
    adrp x23, _rush_asm_u8_as_f64@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_f64@GOTPAGEOFF]
    b .Lp_u8_as_typed
32292:
    mov x0, x20
    adrp x1, .Ls_u8_as_i64@PAGE
    add x1, x1, .Ls_u8_as_i64@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 323f
    mov w21, #TY_I64_BUF
    adrp x23, _rush_asm_u8_as_i64@GOTPAGE
    ldr x23, [x23, _rush_asm_u8_as_i64@GOTPAGEOFF]
.Lp_u8_as_typed:
    bl .Lparse_expr
    bl .Lemit_auto_await
    and w22, w0, #TY_CONST
    bic w9, w0, #TY_CONST
    cmp w9, #TY_U8_BUF
    b.ne .Lp_undef_reject
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
1:
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (count)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (byte_off)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (u8_buf)
    bl .Lemit
    mov x0, x23
    bl .Lemit_local_call
    orr w0, w21, w22
    mov w1, #0
    b .Lp_done
323:
    mov x0, x20
    adrp x1, .Ls_assert@PAGE
    add x1, x1, .Ls_assert@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 324f
    mov x0, x20
    bl .Lparse_assert
    mov w1, #0
    b .Lp_done
324:
    mov x0, x20
    adrp x1, .Ls_assert_eq@PAGE
    add x1, x1, .Ls_assert_eq@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 325f
    mov x0, x20
    bl .Lparse_assert_eq
    mov w1, #0
    b .Lp_done
325:
    mov x0, x20
    adrp x1, .Ls_dbg@PAGE
    add x1, x1, .Ls_dbg@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lp_chk_code_mode
    mov x0, x20
    bl .Lparse_dbg
    mov w1, #0
    b .Lp_done
.Lp_gp_helper:
    bl .Lemit_gp_call_pop
.Lp_gp_return:
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lp_chk_code_mode:
    mov x0, x20
    adrp x1, .Ls_str_from_u8@PAGE
    add x1, x1, .Ls_str_from_u8@PAGEOFF
    mov w2, #11
    bl .Ltok_eq
    cbz w0, 33f
    mov w0, #3
    mov w2, #0x1007
    adrp x1, _rush_asm_u8_to_str@GOTPAGE
    ldr x1, [x1, _rush_asm_u8_to_str@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
33:
    mov x0, x20
    adrp x1, .Ls_call_tool@PAGE
    add x1, x1, .Ls_call_tool@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 34f
    mov w0, #2
    mov w2, #0x188
    adrp x1, _rush_code_mode_call_tool@GOTPAGE
    ldr x1, [x1, _rush_code_mode_call_tool@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done
34:
    mov x0, x20
    adrp x1, .Ls_tool_input@PAGE
    add x1, x1, .Ls_tool_input@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, .Lp_io
    mov w0, #0
    mov w2, #1
    adrp x1, _rush_code_mode_input@GOTPAGE
    ldr x1, [x1, _rush_code_mode_input@GOTPAGEOFF]
    bl .Lemit_checked_gp
    mov w0, #TY_STR
    mov w1, #0
    b .Lp_done

#include "modules.inc"
#include "math.inc"
#include "io_builtins.inc"

.Lp_user_call:
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq 10f
    bic w9, w1, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs 10f
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, 10f
    mov w21, w1                 // del_ty
    cbnz w2, 11f
    bl .Lemit_load_local
    b 12f
11:
    movz w1, #0xF940, lsl #16
    movk w1, #0x0280
    orr w0, w1, w0, lsl #10     // ldr x0, [x20, #(slot*8)]
    bl .Lemit
12:
    mov w0, w21
    bl .Lcompile_delegate_call
    mov w1, #0
    b .Lp_done
10:
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_math
    mov w21, w0                 // fn_idx
.Lp_user_call_resolved:
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    mov w22, #0                 // arg_count
    mov w23, #0                 // argument types 0..3
    str xzr, [sp, #88]          // argument types 4..7
    str xzr, [sp, #120]         // mut_arg_mask = 0
.Lp_uc_args:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lp_uc_args_done
    bl .Lcapture_rhs_start
    mov x27, x0
    mov x28, x1
    bl .Lparse_expr
    mov w24, w0                 // arg_ty
    tbz w24, #14, 10f
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_wants_task
    cbnz w0, 10f
    mov w0, w24
    bl .Lemit_auto_await
    mov w24, w0
10:
    mov w0, w24
    mov w1, w21
    mov w2, w22
    ldr x3, [sp, #112]
    ldr x4, [sp, #96]
    ldr x5, [sp, #104]
    bl .Lmaybe_coerce_arg_to_dyn
    mov w24, w0
    // No-alias check for dual-mut arguments (two mut params bound to same local)
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 102f
    cbz x28, 102f
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne 102f
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_is_mut
    cbz w0, 102f
    mov x0, x28
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 102f
    ldr w9, [x0, #LOC_SLOT_OFF]
    ldr x10, [sp, #120]
    lsr x11, x10, x9
    tbnz x11, #0, .Lp_undef_alias
    mov x11, #1
    lsl x11, x11, x9
    orr x10, x10, x11
    str x10, [sp, #120]
102:
    cbz w26, 100f
    // Reject escaping region values into async fn
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 103f
    cmp w24, #TY_FLOAT
    b.ls 103f
    cmp w24, #TY_CHAN
    b.eq 103f
    cbz x28, .Lp_undef_conc
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne .Lp_undef_conc
    mov x0, x28
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 103f
    ldr w9, [x0, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lp_undef_reg
103:
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 100f
    cbz x28, 101f
    ldr x9, [x19, #COMP_POS]
    add x10, x27, #1
    cmp x9, x10
    b.ne 101f
    mov x0, x27
    mov x1, x28
    mov w2, #-1
    bl .Ltry_move_bare_ident
    cbnz w0, .Lp_undef_parsed
    b 100f
101:
    mov x0, x27
    bl .Lis_fresh_alloc_start
    cbz w0, .Lp_undef_reject
100:
    cmp w22, #8
    b.hs .Lp_undef
    lsl w3, w22, #4
    lsl x2, x24, x3
    tbnz w22, #2, 1f
    orr x23, x23, x2
    b 2f
1:
    ldr x3, [sp, #88]
    orr x3, x3, x2
    str x3, [sp, #88]
2:
    // 1-argument fast-path: keep arg0 directly in x0 (skip stack spill + pop)
    cbnz w22, .Lp_uc_push_arg
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w9, [x2, #FNDEF_ASYNC_OFF]
    tbnz w9, #4, .Lp_uc_push_arg
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne .Lp_uc_push_arg
    bl .Ladvance                // consume ')'
    mov w22, #1
    cmp w24, #TY_FLOAT
    b.ne .Lp_uc_call
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
    b .Lp_uc_call

.Lp_uc_push_arg:
    mov w0, w24
    bl .Lemit_push
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, .Lp_uc_args
.Lp_uc_args_done:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w9, [x2, #FNDEF_ASYNC_OFF]
    tbz w9, #4, .Lp_uc_pop_prep
    mov w0, w21
    mov w1, w22
    mov x2, x23
    ldr x3, [sp, #88]
    ldr x4, [sp, #112]
    ldr x5, [sp, #96]
    ldr x6, [sp, #104]
    bl .Lfill_default_args
    mov w22, w0
    mov x23, x1
    str x2, [sp, #88]
.Lp_uc_pop_prep:

    // Pop pushed args in reverse order into x0..x_{argc-1} (ldr x_i, [sp], #16 = 0xF84107E0 | i)
    mov w24, w22
.Lp_uc_pop:
    cbz w24, .Lp_uc_call
    sub w24, w24, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w24
    bl .Lemit
    b .Lp_uc_pop

.Lp_uc_call:
    ldr x0, [sp, #112]          // has_explicit_targs
    cbnz x0, .Lp_uc_explicit
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbnz w3, .Lp_uc_infer
    mov w0, w21
    mov x1, x23
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec    // x0=spec_idx, w1=ret_ty
    b .Lp_uc_compiled
.Lp_uc_infer:
    mov w0, w21
    mov w1, w22
    mov x2, x23
    ldr x3, [sp, #88]
    bl .Linfer_fn_targs         // w0 = 0/-1, x1 = targs_lo, x2 = targs_hi
    cbnz w0, .Lp_undef_reject
    mov x3, x1
    mov x4, x2
    b .Lp_uc_compile_gen
.Lp_uc_explicit:
    ldr x3, [sp, #96]
    ldr x4, [sp, #104]
.Lp_uc_compile_gen:
    mov w0, w21
    mov x1, x23
    ldr x2, [sp, #88]
    bl .Lget_or_compile_spec_gen
.Lp_uc_compiled:
    mov x24, x0
    mov w25, w1

    // Check if FnDef is async
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w22, w3
    b.ne .Lp_undef
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    cbz w26, 7f
    cmp w22, #4
    b.hi .Lp_undef
    b .Lp_uc_async
7:
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 70f
    tbnz x9, #10, 70f
    b .Lp_uc_dbg_call
70:

    // Only inline a finished unary integer specialization whose entire
    // body is the argument round trip and one add/sub immediate on x0.
    cmp w22, #1
    b.ne .Lp_uc_sync
    cbnz w23, .Lp_uc_sync
    cbnz w25, .Lp_uc_sync
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    add x2, x2, x24, lsl #5
    ldr x3, [x2, #FNSPEC_CODE_OFF]
    ldr x4, [x2, #FNSPEC_END_OFF]
    sub x4, x4, x3
    ldr x5, [x19, #COMP_CODE]
    add x5, x5, x3, lsl #2
    cmp x4, #17                 // 7 prologue + 3 body + 7 epilogue
    b.eq 1f
    cmp x4, #18
    b.ne .Lp_uc_sync
    ldr w6, [x5, #40]
    movz w7, #0x1400, lsl #16
    add w7, w7, #1              // explicit return branches to epilogue
    cmp w6, w7
    b.ne .Lp_uc_sync
1:
    ldp w6, w7, [x5, #28]
    movz w8, #0xAA00, lsl #16
    movk w8, #0x03F5            // mov x21, x0
    cmp w6, w8
    b.ne .Lp_uc_sync
    movz w8, #0xAA15, lsl #16
    movk w8, #0x03E0            // mov x0, x21
    cmp w7, w8
    b.ne .Lp_uc_sync
    ldr w0, [x5, #36]
    bic w6, w0, #0x003ffc00     // ignore imm12
    bic w6, w6, #0x40000000     // add or sub
    movz w7, #0x9100, lsl #16
    cmp w6, w7
    b.ne .Lp_uc_sync
    bl .Lemit
    b .Lp_uc_result
.Lp_uc_sync:
    // Synchronous call: bl 0 + reloc
    bl .Lcur_word
    mov x1, x24
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    movz w0, #0x9400, lsl #16
    bl .Lemit
.Lp_uc_result:
    // Note: if ret_ty == TY_FLOAT, JIT fn already returned value in d0 AND x0!
    mov w0, w25
    mov w1, #0
    b .Lp_done

.Lp_uc_dbg_call:
    add x2, x19, #COMP_FNS_OFF
    add x2, x2, x21, lsl #6
    ldr x0, [x2, #FNDEF_PTR_OFF]
    ldr w1, [x2, #FNDEF_LEN_OFF]
    uxtw x1, w1
    add x5, x19, #COMP_MASKS_OFF
    add x5, x5, x24, lsl #4
    ldp x2, x3, [x5]
    mov w4, w22
    bl _rush_dbg_intern_fn
    mov x1, x0
    mov w0, #16
    bl .Lemit_mov64
    movz w0, #0xF940, lsl #16       // ldr x16, [x16]
    movk w0, #0x0210
    bl .Lemit
    movz w0, #0xD63F, lsl #16       // blr x16
    movk w0, #0x0200
    bl .Lemit
    b .Lp_uc_result

.Lp_uc_async:
    // async fn called directly without spawn: spawns on task pool and returns TY_TASK_*
    // Move x0..x3 -> x2..x5, x0 = x19, x1 = adr fn
    // mov x5, x3; mov x4, x2; mov x3, x1; mov x2, x0
    movz w0, #0xAA03, lsl #16
    movk w0, #0x03E5
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E4
    bl .Lemit
    movz w0, #0xAA01, lsl #16
    movk w0, #0x03E3
    bl .Lemit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2
    bl .Lemit
    // mov x0, x19 = 0xAA1303E0
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x24
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    // adr x1, 0 = 0x10000001
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001
    bl .Lemit
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs
    tbnz w25, #14, .Lp_undef_reject
    orr w0, w25, #TY_TASK
    mov w1, #0
    b .Lp_done

// UFCS method-call syntax: receiver.fn(args...) -> fn(receiver, args...)
// Shares .Lparse_primary's 128-byte frame so it can jump directly to .Lp_uc_args/.Lp_done.
.Lparse_ufcs_call:
    stp x29, x30, [sp, #-128]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
    mov x20, x0                 // method name tok
    mov w24, w1                 // receiver ty
    mov w27, w2                 // recv_slot (-1 if not bare local)

    cmp w24, #TY_CHAN
    b.ne .Lufcs_chk_atomic
    mov x0, x20
    adrp x1, .Ls_send@PAGE
    add x1, x1, .Ls_send@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 1f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_send_val
1:
    mov x0, x20
    adrp x1, .Ls_recv@PAGE
    add x1, x1, .Ls_recv@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 2f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_recv_emit
2:
    mov x0, x20
    adrp x1, .Ls_try_recv@PAGE
    add x1, x1, .Ls_try_recv@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_try_recv_emit
3:
    mov x0, x20
    adrp x1, .Ls_close@PAGE
    add x1, x1, .Ls_close@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 4f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_chan_close_emit
4:
    mov x0, x20
    adrp x1, .Ls_chan_cap@PAGE
    add x1, x1, .Ls_chan_cap@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 5f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_cap@GOTPAGE
    ldr x0, [x0, _rush_chan_cap@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
5:
    mov x0, x20
    adrp x1, .Ls_chan_len@PAGE
    add x1, x1, .Ls_chan_len@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 6f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_len@GOTPAGE
    ldr x0, [x0, _rush_chan_len@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
6:
    mov x0, x20
    adrp x1, .Ls_chan_limit@PAGE
    add x1, x1, .Ls_chan_limit@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbz w0, 7f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_chan_limit@GOTPAGE
    ldr x0, [x0, _rush_chan_limit@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
7:
    mov x0, x20
    adrp x1, .Ls_chan_set_limit@PAGE
    add x1, x1, .Ls_chan_set_limit@PAGEOFF
    mov w2, #14
    bl .Ltok_eq
    cbz w0, 71f
    mov w0, #TY_INT
    bl .Lemit_push              // push ch
    bl .Lparse_expr             // n
    tbnz w0, #15, .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 8f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
8:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (ch)
    bl .Lemit
    adrp x0, _rush_chan_set_limit@GOTPAGE
    ldr x0, [x0, _rush_chan_set_limit@GOTPAGEOFF]
    bl .Lemit_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
71:
    mov x0, x20
    adrp x1, .Ls_send_ct@PAGE
    add x1, x1, .Ls_send_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 72f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_send_ct_val
72:
    mov x0, x20
    adrp x1, .Ls_recv_ct@PAGE
    add x1, x1, .Ls_recv_ct@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_chan_recv_ct_arg

.Lufcs_chk_atomic:
    cmp w24, #TY_ATOMIC_I64
    b.ne .Lufcs_chk_buf
    mov x0, x20
    adrp x1, .Ls_load@PAGE
    add x1, x1, .Ls_load@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 11f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    b .Lp_atomic_load_emit
11:
    mov x0, x20
    adrp x1, .Ls_store@PAGE
    add x1, x1, .Ls_store@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 12f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_store_val
12:
    mov x0, x20
    adrp x1, .Ls_add@PAGE
    add x1, x1, .Ls_add@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 13f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_add_val
13:
    mov x0, x20
    adrp x1, .Ls_sub@PAGE
    add x1, x1, .Ls_sub@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 14f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_sub_val
14:
    mov x0, x20
    adrp x1, .Ls_swap@PAGE
    add x1, x1, .Ls_swap@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 15f
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_swap_val
15:
    mov x0, x20
    adrp x1, .Ls_cas@PAGE
    add x1, x1, .Ls_cas@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lp_atomic_cas_args

.Lufcs_chk_buf:
    bic w1, w24, #TY_CONST
    cmp w1, #TY_STRUCT_BASE
    b.lo .Lufcs_chk_buf_len
    sub w2, w1, #TY_STRUCT_BASE
    add x3, x19, #COMP_STRUCTS_OFF
    lsl x4, x2, #11
    add x21, x3, x4
    ldr w9, [x21, #SDEF_IS_DYN_OFF]
    cbz w9, 1f
    mov w0, w24
    sub w1, w9, #1
    mov x2, x20
    b .Lcompile_dyn_call
1:
    ldr w9, [x21, #SDEF_IS_MUTEX_OFF]
    cbz w9, .Lufcs_fn
    mov x0, x20
    adrp x1, .Ls_lock@PAGE
    add x1, x1, .Ls_lock@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef_conc
    ldr w23, [x21, #(SDEF_FIELDS_OFF + SFLD_TY_OFF)] // inner_ty
    bl .Lcur_tok
    mov x22, x0                 // bind ident
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed

    bl .Lactive_locals_mask
    mov x26, x0                 // active_mask before lock binding
    mov w0, #TY_INT
    bl .Lemit_push              // [sp_rt] = m (x0 still holds m)
    adrp x0, _rush_mutex_lock@GOTPAGE
    ldr x0, [x0, _rush_mutex_lock@GOTPAGEOFF]
    bl .Lemit_local_call
    cmp w23, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
1:
    mov x0, x22
    mov w1, w23
    bl .Ladd_local
    mov w25, w0                 // locked ident slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x25, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    orr w9, w9, #1              // LOC_MUT_BIT = 1
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w25
    mov w1, w23
    bl .Lemit_store_local

    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 2f
    bl .Lparse_block
    b 3f
2:
    bl .Lparse_expr
3:
    bl .Lemit_auto_await
    mov w21, w0                 // result_ty
    // Reject escaping non-scalars or moving inner binding out of m.lock
    cmp w21, #TY_FLOAT
    b.hi .Lp_undef_conc
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x25, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    tbnz w9, #1, .Lp_undef_conc

    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed

    mov w0, w21
    bl .Lemit_push              // [sp_rt+0] = result, [sp_rt+16] = m
    mov w0, w25
    mov w1, w23
    bl .Lemit_load_local
    cmp w23, #TY_FLOAT
    b.ne 4f
    movz w0, #0x9E66, lsl #16   // fmov x1, d0
    movk w0, #0x0001
    b 5f
4:
    movz w0, #0xAA00, lsl #16   // mov x1, x0
    movk w0, #0x03E1
5:
    bl .Lemit
    movz w0, #0xF940, lsl #16   // ldr x0, [sp, #16] (m)
    movk w0, #0x0BE0
    bl .Lemit
    adrp x0, _rush_mutex_unlock@GOTPAGE
    ldr x0, [x0, _rush_mutex_unlock@GOTPAGEOFF]
    bl .Lemit_local_call

    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 6f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
6:
    bl .Lemit
    movz w0, #0x9100, lsl #16   // add sp, sp, #16 (drop m)
    movk w0, #0x43FF
    bl .Lemit

    // Retire slots allocated during m.lock (slots absent from pre-lock active_mask)
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
7:
    cmp x3, x2
    b.hs 8f
    lsr x9, x26, x3
    tbnz x9, #0, 70f
    lsl x4, x3, #5
    add x5, x1, x4
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
70:
    add x3, x3, #1
    b 7b
8:
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lufcs_chk_buf_len:
    cmp w1, #TY_RANGE
    b.eq .Lufcs_range
    cmp w1, #TY_F32_BUF
    b.eq 1f
    sub w1, w1, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lufcs_fn
1:
    mov x0, x20
    adrp x1, .Ls_len@PAGE
    add x1, x1, .Ls_len@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xF940, lsl #16
    movk w0, #0x0400            // ldr x0, [x0, #8]
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lufcs_range:
    mov x0, x20
    adrp x1, .Ls_len@PAGE
    add x1, x1, .Ls_len@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 2f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
2:
    mov x0, x20
    adrp x1, .Ls_is_empty@PAGE
    add x1, x1, .Ls_is_empty@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, 3f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:
    mov x0, x20
    adrp x1, .Ls_rev@PAGE
    add x1, x1, .Ls_rev@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 4f
    mov w0, #TOK_RPAREN
    bl .Lexpect
    adrp x0, _rush_jit_range_rev@GOTPAGE
    ldr x0, [x0, _rush_jit_range_rev@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lp_done
4:
    mov x0, x20
    adrp x1, .Ls_step@PAGE
    add x1, x1, .Ls_step@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 5f
    mov w21, #0                 // 0 = step(k)
    b 6f
5:
    mov x0, x20
    adrp x1, .Ls_contains@PAGE
    add x1, x1, .Ls_contains@PAGEOFF
    mov w2, #8
    bl .Ltok_eq
    cbz w0, .Lufcs_fn
    mov w21, #1                 // 1 = contains(x)
6:
    mov w0, #TY_INT
    bl .Lemit_push              // push range ptr
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lp_undef_reject
    cmp w0, #TY_FLOAT
    b.ne 7f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
7:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (range)
    bl .Lemit
    cbnz w21, 8f
    adrp x0, _rush_jit_range_step@GOTPAGE
    ldr x0, [x0, _rush_jit_range_step@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lp_done
8:
    adrp x0, _rush_jit_range_contains@GOTPAGE
    ldr x0, [x0, _rush_jit_range_contains@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done

.Lufcs_fn:
    mov w0, w24
    mov x1, x20
    bl .Lfind_method
    cmp x0, #-2
    b.eq .Lp_priv
    cmp x0, #-1
    b.eq .Lufcs_free_fn
    mov w21, w0                 // fn_idx
    str x1, [sp, #96]           // targs_lo
    str x2, [sp, #104]          // targs_hi
    uxtw x3, w3
    str x3, [sp, #112]          // has_explicit_targs
    b .Lufcs_resolved
.Lufcs_free_fn:
    // Check if receiver is a struct with a delegate field matching x20
    bic w9, w24, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w0, w9, #TY_STRUCT_BASE
    uxtw x0, w0
    mov x1, x20
    bl .Lfind_struct_field      // x0 = field_idx, w1 = field_ty
    cmp x0, #0
    b.lt 10f
    bic w9, w1, #TY_CONST
    tbnz w9, #15, 10f
    tbnz w9, #14, 10f
    cmp w9, #TY_STRUCT_BASE
    b.lo 10f
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs 10f
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, 10f
    mov w21, w1                 // del_ty
    mov w22, w0                 // field_idx
    movz w0, #0xF940, lsl #16   // ldr x0, [x0, #(field_idx*8)]
    orr w0, w0, w22, lsl #10
    bl .Lemit
    mov w0, w21
    bl .Lcompile_delegate_call
    b .Lp_done
10:
    str xzr, [sp, #112]         // has_explicit_targs = 0
    mov x0, x20
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lp_undef_x20
    mov w21, w0                 // fn_idx
.Lufcs_resolved:
    str xzr, [sp, #120]         // mut_arg_mask = 0
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w26, [x2, #FNDEF_ASYNC_OFF]
    and w26, w26, #1
    cbz w26, 10f
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 10f
    cmp w24, #TY_FLOAT
    b.ls 10f
    cmp w24, #TY_CHAN
    b.eq 10f
    tbnz w27, #31, .Lp_undef_conc
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x27, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lp_undef_reg
10:
    cbz w26, 1f
    mov w0, w24
    bl .Lis_shareable
    cbz w0, .Lp_undef_conc
1:
    // Record UFCS receiver in mut_arg_mask if param 0 is `mut`
    tbnz w27, #31, 11f
    mov w0, w24
    bl .Lis_shareable
    cbnz w0, 11f
    mov w0, w21
    mov w1, #0
    bl .Lfn_param_is_mut
    cbz w0, 11f
    mov x10, #1
    lsl x10, x10, x27
    str x10, [sp, #120]
11:
    mov w0, w24
    bl .Lemit_push              // push receiver as arg 0
    mov w22, #1                 // arg_count = 1
    uxtw x23, w24               // arg 0 ty
    str xzr, [sp, #88]          // arg types 4..7 = 0
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lp_uc_args_done
    b .Lp_uc_args

.Lp_done:
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #128
    ret

// Compute 1-based source line number for RushToken* x0 (0 if out of range).
.Ltok_line:
    cbz x0, 9f
    ldr x1, [x0, #TOK_PTR_OFF]
    ldr x2, [x19, #COMP_SRC_PTR]
    ldr x3, [x19, #COMP_SRC_LEN]
    add x3, x2, x3
    cmp x1, x2
    b.lo 9f
    cmp x1, x3
    b.hs 9f
    ldr w0, [x0, #TOK_LINE_OFF]
    ret
9:
    mov x0, #0
    ret

// Emit string literal from source token span [x0_start_pos, x1_end_pos). Preserves d0/d1.
.Lemit_src_span_lit:
    cmp x1, x0
    b.le 1f
    ldr x9, [x19, #COMP_TOKS]
    lsl x2, x0, #5
    add x2, x9, x2
    ldr x10, [x2, #TOK_PTR_OFF]
    ldr w12, [x2, #TOK_KIND_OFF]
    cmp w12, #TOK_STRING
    b.ne 2f
    sub x10, x10, #1
2:
    sub x3, x1, #1
    lsl x3, x3, #5
    add x3, x9, x3
    ldr x11, [x3, #TOK_PTR_OFF]
    ldr w12, [x3, #TOK_LEN_OFF]
    add x11, x11, x12
    ldr w12, [x3, #TOK_KIND_OFF]
    cmp w12, #TOK_STRING
    b.ne 3f
    add x11, x11, #1
3:
    subs x12, x11, x10
    b.ls 1f
    cmp x12, #256
    b.hi 1f
    mov x0, x10
    mov w1, w12
    b .Lemit_str_lit_bytes
1:
    mov x0, #0
    mov w1, #0
    b .Lemit_str_lit_bytes

// assert(cond[, msg_str]) (x0 = fn_tok) -> w0 = TY_INT
.Lparse_assert:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // cond_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    bl .Lcoerce_bool_x0
    ldr x22, [x19, #COMP_POS]   // cond_end_pos

    bl .Lcur_word
    mov x23, x0                 // patch_pass (cbnz x0, pass)
    movz w0, #0xB500, lsl #16
    bl .Lemit

    mov w0, #TOK_COMMA
    bl .Lmatch
    cbz w0, 1f
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_STR
    b.eq 2f
    RUSH_ERR ERR_TYPE_MISMATCH
    b 2f
1:
    mov x0, x21
    mov x1, x22
    bl .Lemit_src_span_lit
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (msg)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_fail@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_fail@GOTPAGEOFF]
    bl .Lemit_local_call

    bl .Lcur_word
    mov x1, x0
    mov x0, x23
    mov w2, #1
    bl .Lpatch_word
    movz w0, #0xD280, lsl #16
    movk w0, #0x0020            // movz x0, #1
    bl .Lemit
    mov w0, #TY_INT
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// assert_eq(lhs, rhs) (x0 = fn_tok) -> w0 = TY_INT
.Lparse_assert_eq:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // args_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // lhs_ty
    mov w0, w22
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w23, w0                 // rhs_ty
    ldr x24, [x19, #COMP_POS]   // args_end_pos
    mov w0, #TOK_RPAREN
    bl .Lexpect

    orr w9, w22, w23
    cbz w9, .Laeq_int
    cmp w9, #TY_FLOAT
    b.ls .Laeq_flt
    bic w9, w22, #TY_CONST
    cmp w9, #TY_STR
    b.ne .Laeq_err
    bic w9, w23, #TY_CONST
    cmp w9, #TY_STR
    b.ne .Laeq_err

    // str == str
    mov w0, #TY_INT
    bl .Lemit_push              // [sp,#0]=rhs, [sp,#16]=lhs
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E3            // mov x3, x0 (expr)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2            // ldr x2, [sp], #16 (rhs)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (lhs)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_str@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_str@GOTPAGEOFF]
    bl .Lemit_local_call
    b .Laeq_ok

.Laeq_int:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (lhs)
    bl .Lemit
    movz w0, #0xEB00, lsl #16
    movk w0, #0x003F            // cmp x1, x0
    bl .Lemit
    bl .Lcur_word
    mov x25, x0                 // patch_pass (b.eq)
    movz w0, #0x5400, lsl #16
    bl .Lemit
    movz w0, #0xA9BF, lsl #16
    movk w0, #0x03E1            // stp x1, x0, [sp, #-16]! (lhs, rhs)
    bl .Lemit
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E3            // mov x3, x0 (expr)
    bl .Lemit
    movz w0, #0xA8C1, lsl #16
    movk w0, #0x0BE1            // ldp x1, x2, [sp], #16 (lhs, rhs)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_i64@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1
    bl .Lpatch_word
    movz w0, #0xD280, lsl #16
    movk w0, #0x0020            // movz x0, #1
    bl .Lemit
    b .Laeq_ok

.Laeq_flt:
    mov w0, w23
    bl .Lcoerce_d0              // d0 = rhs
    cmp w22, #TY_FLOAT
    b.eq 1f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    movz w0, #0x9E62, lsl #16
    movk w0, #0x0021            // scvtf d1, x1
    bl .Lemit
    b 2f
1:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1            // ldr d1, [sp], #16
    bl .Lemit
2:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2020            // fcmp d1, d0
    bl .Lemit
    bl .Lcur_word
    mov x25, x0
    movz w0, #0x5400, lsl #16   // b.eq pass
    bl .Lemit
    mov x0, x21
    mov x1, x24
    bl .Lemit_src_span_lit      // preserves d0/d1
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (expr)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_assert_eq_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_assert_eq_f64@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1
    bl .Lpatch_word
    movz w0, #0xD280, lsl #16
    movk w0, #0x0020            // movz x0, #1
    bl .Lemit
    b .Laeq_ok

.Laeq_err:
    RUSH_ERR ERR_TYPE_MISMATCH
.Laeq_ok:
    mov w0, #TY_INT
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// dbg(expr) (x0 = fn_tok) -> w0 = expr_ty
.Lparse_dbg:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Ltok_line
    mov x20, x0                 // line
    ldr x21, [x19, #COMP_POS]   // expr_start_pos
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // orig_ty (with TY_CONST)
    ldr x23, [x19, #COMP_POS]   // expr_end_pos
    mov w0, #TOK_RPAREN
    bl .Lexpect

    bic w9, w22, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq .Ldbg_flt
    cbz w9, .Ldbg_i64
    cmp w9, #TY_STR
    b.eq .Ldbg_str
    cmp w9, #TY_RANGE
    b.eq .Ldbg_range
    cmp w9, #TY_F32_BUF
    b.eq .Ldbg_buf
    sub w10, w9, #TY_I64_BUF
    cmp w10, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Ldbg_buf
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Ldbg_done

.Ldbg_i64:
    adrp x0, _rush_asm_dbg_i64@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_i64@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_str:
    adrp x0, _rush_asm_dbg_str@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_str@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_range:
    adrp x0, _rush_asm_dbg_range@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_range@GOTPAGEOFF]
    b .Ldbg_gp
.Ldbg_buf:
    adrp x0, _rush_asm_dbg_buf@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_buf@GOTPAGEOFF]
.Ldbg_gp:
    stp x0, xzr, [sp, #-16]!
    mov w0, #TY_INT
    bl .Lemit_push
    mov x0, x21
    mov x1, x23
    bl .Lemit_src_span_lit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (expr)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (val)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    ldp x0, xzr, [sp], #16
    bl .Lemit_local_call
    b .Ldbg_done

.Ldbg_flt:
    mov x0, x21
    mov x1, x23
    bl .Lemit_src_span_lit      // preserves d0
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (expr)
    bl .Lemit
    mov w0, #0
    mov x1, x20
    bl .Lemit_mov64             // x0 = line
    adrp x0, _rush_asm_dbg_f64@GOTPAGE
    ldr x0, [x0, _rush_asm_dbg_f64@GOTPAGEOFF]
    bl .Lemit_local_call

.Ldbg_done:
    mov w0, w22
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// =========================================================================
// task_race(t0, t1, ...) & task_all(t0, t1, ...)
// =========================================================================
.Lparse_task_race:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, #0                 // count
    mov w21, #TY_INT
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    tbz w0, #14, .Ltr_err
    bic w9, w0, #TY_TASK
    cbnz w20, 3f
    mov w21, w9
    b 31f
3:
    cmp w9, w21
    b.ne .Ltr_err
31:
    // push task ptr onto stack
    mov w0, #TY_INT
    bl .Lemit_push
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    // Compact 16B stack slots into contiguous 8B pointer array at [sp]
    mov w22, #1
10:
    cmp w22, w20
    b.hs 11f
    // ldr x9, [sp, #(i*16)] ; str x9, [sp, #(i*8)]
    lsl w3, w22, #1
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w3, lsl #10
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w22, lsl #10
    bl .Lemit
    add w22, w22, #1
    b 10b
11:
    // mov x0, sp = 0x910003E0
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    mov w0, #1
    uxtw x1, w20
    bl .Lemit_mov64
    adrp x0, _rush_task_race@GOTPAGE
    ldr x0, [x0, _rush_task_race@GOTPAGEOFF]
    bl .Lemit_call_abs
    // Pop stack args: add sp, sp, #(count*16)
    lsl w2, w20, #4
    cbz w2, 4f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w2, lsl #10
    bl .Lemit
4:
    cmp w21, #TY_FLOAT
    b.ne 5f
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
5:
    mov w0, w21
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltr_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.Lparse_task_all:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, #0
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    tbz w0, #14, .Lta_err
    mov w0, #TY_INT
    bl .Lemit_push
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w22, #1
10:
    cmp w22, w20
    b.hs 11f
    lsl w3, w22, #1
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w3, lsl #10
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w22, lsl #10
    bl .Lemit
    add w22, w22, #1
    b 10b
11:
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E0            // x0 = sp
    bl .Lemit
    mov w0, #1
    uxtw x1, w20
    bl .Lemit_mov64
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002            // x2 = NULL (no out buf needed)
    bl .Lemit
    adrp x0, _rush_task_all@GOTPAGE
    ldr x0, [x0, _rush_task_all@GOTPAGEOFF]
    bl .Lemit_call_abs
    lsl w2, w20, #4
    cbz w2, 4f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w2, lsl #10
    bl .Lemit
4:
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lta_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// =========================================================================
// spawn fn(...) or spawn { ... }
// =========================================================================
.Lparse_spawn:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    str xzr, [sp, #80]          // has_explicit_targs = 0

    bl .Ladvance                // consume 'spawn'
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.eq .Lspawn_block

    // Check if IDENT [ '<' Types '>' ] '(' (direct fn spawn)
    cmp w0, #TOK_IDENT
    b.ne .Lspawn_err
    bl .Lcur_tok
    mov x20, x0
    bl .Lfind_fn
    cmp x0, #-1
    b.eq .Lspawn_err
    mov w21, w0                 // fn_idx
    bl .Ladvance                // consume name
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.eq .Lspawn_lparen
    cmp w0, #TOK_LT
    b.ne .Lspawn_err
    bl .Lparse_targ_list
    cmp w0, #0
    b.lt .Lspawn_done
    add x3, x19, #COMP_FNS_OFF
    lsl x4, x21, #6
    add x3, x3, x4
    ldr w4, [x3, #FNDEF_NTPARAMS_OFF]
    cbz w4, .Lspawn_err
    cmp w0, w4
    b.ne .Lspawn_err
    str x1, [sp, #64]
    str x2, [sp, #72]
    mov x0, #1
    str x0, [sp, #80]
.Lspawn_lparen:
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lspawn_done

    mov w22, #0                 // argc (<= 4)
    mov w23, #0                 // arg_mask
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    tbz w0, #14, 10f
    mov w25, w0
    mov w0, w21
    mov w1, w22
    bl .Lfn_param_wants_task
    cbnz w0, 11f
    mov w0, w25
    bl .Lemit_auto_await
    b 10f
11:
    mov w0, w25
10:
    mov w25, w0
    // Reject escaping region-created values into `spawn fn(...)`
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 120f
    cmp w25, #TY_FLOAT
    b.ls 120f
    cmp w25, #TY_CHAN
    b.eq 120f
    ldp x0, x1, [sp]
    cbz x1, .Lspawn_err
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne .Lspawn_err
    mov x0, x1
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 120f
    ldr w9, [x0, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lspawn_err
120:
    mov w0, w25
    bl .Lis_shareable
    cbnz w0, 12f
    ldp x0, x1, [sp], #16
    cbz x1, 13f
    ldr x9, [x19, #COMP_POS]
    add x10, x0, #1
    cmp x9, x10
    b.ne 13f
    mov w2, #-1
    bl .Ltry_move_bare_ident
    cbnz w0, .Lspawn_err
    b 14f
13:
    bl .Lis_fresh_alloc_start
    cbz w0, .Lspawn_err
    b 14f
12:
    add sp, sp, #16
14:
    mov w0, w25
    cmp w22, #4
    b.hs .Lspawn_err
    lsl w3, w22, #4
    lsl x2, x0, x3
    orr x23, x23, x2
    bl .Lemit_push
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Zero unused arg regs x2..x5 (or first pop args into x2..x5)
    mov w24, #4
4:
    cmp w24, w22
    b.ls 5f
    sub w24, w24, #1
    // mov x_{w24+2}, #0 = 0xD2800000 | (w24+2)
    add w2, w24, #2
    movz w0, #0xD280, lsl #16
    orr w0, w0, w2
    bl .Lemit
    b 4b
5:
    mov w24, w22
6:
    cbz w24, 7f
    sub w24, w24, #1
    // ldr x_{w24+2}, [sp], #16 = 0xF84107E0 | (w24+2)
    add w2, w24, #2
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w2
    bl .Lemit
    b 6b
7:
    ldr x0, [sp, #80]
    cbnz x0, .Lspawn_explicit
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NTPARAMS_OFF]
    cbnz w3, .Lspawn_infer
    mov w0, w21
    mov x1, x23
    mov x2, #0
    bl .Lget_or_compile_spec    // x0=spec_idx, w1=ret_ty
    b .Lspawn_chk_arity
.Lspawn_infer:
    mov w0, w21
    mov w1, w22
    mov x2, x23
    mov x3, #0
    bl .Linfer_fn_targs
    cbnz w0, .Lspawn_err
    mov x3, x1
    mov x4, x2
    b .Lspawn_compile_gen
.Lspawn_explicit:
    ldr x3, [sp, #64]
    ldr x4, [sp, #72]
.Lspawn_compile_gen:
    mov w0, w21
    mov x1, x23
    mov x2, #0
    bl .Lget_or_compile_spec_gen
.Lspawn_chk_arity:
    mov x24, x0
    mov w25, w1
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x21, #6
    add x2, x2, x3
    ldr w3, [x2, #FNDEF_NPARAMS_OFF]
    cmp w22, w3
    b.ne .Lspawn_err

    // mov x0, x19 = 0xAA1303E0
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x24
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    // adr x1, 0 = 0x10000001
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001
    bl .Lemit
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs
    tbnz w25, #14, .Lspawn_err
    orr w0, w25, #TY_TASK
    b .Lspawn_done

// A nested thunk shares the caller's function cursor. Emit a forward
// branch over its definition. Main uses a separate region and needs none.
.Lbegin_embedded:
    ldr x0, [x19, #COMP_IS_FN]
    cbz x0, 1f
    ldr x0, [x19, #COMP_FN_LEN]
    cmp x0, #MAX_CODE_WORDS
    b.hs 1f
    stp x0, x30, [sp, #-16]!
    movz w0, #0x1400, lsl #16
    bl .Lemit
    ldp x0, x30, [sp], #16
    ret
1:
    mov x0, #-1
    ret
.Lend_embedded:
    tbnz x0, #63, 1f
    ldr x1, [x19, #COMP_FN_LEN]
    mov w2, #0
    b .Lpatch_word
1:
    ret

.Lspawn_block:
    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.hs .Lspawn_err
    // Compile anonymous block thunk receiving up to 4 captured parent locals in x0..x3
    // [0..127]=saved_state, [128..2175]=locals, [2176..2687]=caps
    sub sp, sp, #2816
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #0]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #16]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #32]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_FN_RET_TY]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x3, [x19, #COMP_LOOP_NPATCH]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #96]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    ldr w3, [x19, #COMP_LOOP_REGION_DEPTH]
    str w2, [sp, #112]
    str w3, [sp, #116]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2688]
    ldr w2, [x19, #COMP_SCOPE_DEPTH]
    ldr w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w2, [sp, #2696]
    str w3, [sp, #2700]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    // Set parent = old scope, new scope = [sp, #128..2175], cap = [sp, #2176..2687]
    ldr x2, [sp, #8]          // old scope ptr
    ldr x3, [sp, #16]         // old scope n
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_FN_RET_PATCH_PTR]
    str xzr, [x19, #COMP_FN_RET_NPATCH]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    str xzr, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Lbegin_embedded
    str x0, [sp, #104]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    // Allocate FnSpec for thunk so ADR reloc patches automatically!
    ldr x22, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x22, #5
    add x23, x2, x3
    mov w2, #-1
    str w2, [x23, #FNSPEC_FN_OFF]
    ldr x2, [x19, #COMP_FN_LEN]
    str x2, [x23, #FNSPEC_CODE_OFF]
    add x2, x22, #1
    str x2, [x19, #COMP_NSPECS]

    // Emit thunk prologue:
    bl .Lemit_base_prologue
    // sub sp, sp, #32; stp x0, x1, [sp, #0]; stp x2, x3, [sp, #16]; mov x20, sp
    movz w0, #0xD100, lsl #16
    movk w0, #0x83FF
    bl .Lemit
    movz w0, #0xA900, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    movz w0, #0xA901, lsl #16
    movk w0, #0x0FE2
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x03F4
    bl .Lemit

    bl .Lcur_word
    mov x24, x0                 // sub sp, sp, #16 placeholder
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

    bl .Lparse_block
    mov w25, w0                 // tail_ty
    cmp w25, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E66, lsl #16   // fmov x0, d0
    bl .Lemit
1:
    // Epilogue
    bl .Lemit_base_epilogue

    // Patch thunk frame size
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 2f
    mov x1, #16
2:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

    ldr x0, [sp, #104]
    bl .Lend_embedded

    // Remember ncaps & cap_buf before restoring state
    ldr x24, [x19, #COMP_CAP_N]

    // Restore caller state (keep parent locals active!)
    ldp x2, x3, [sp, #0]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #16]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #32]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_FN_RET_TY]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_FN_RET_PATCH_PTR]
    str x3, [x19, #COMP_FN_RET_NPATCH]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x3, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #96]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #112]
    ldr w3, [sp, #116]
    str x2, [x19, #COMP_REGION_DEPTH]
    str x3, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr w2, [sp, #2696]
    ldr w3, [sp, #2700]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    str x3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    // Enforce Send/Sync + region non-escape across captured parent locals:
    // reject >4 captures; reject capturing region-local non-scalars; auto-move non-shareable mutable local (reject if loop-outer).
    cmp x24, #4
    b.hi .Lspawn_blk_err
    mov w20, #0
30:
    cmp x20, x24
    b.hs 3f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w0, [x2, #4]            // parent_ty
    cmp w0, #TY_FLOAT
    b.ls 301f
    cmp w0, #TY_CHAN
    b.eq 301f
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cbz x9, 301f
    ldr w4, [x2]                // parent_slot
    ldr x5, [x19, #COMP_SCOPE_PTR]
    lsl x6, x4, #5
    add x5, x5, x6
    ldr w9, [x5, #LOC_MUT_OFF]
    lsr w9, w9, #8
    cbnz w9, .Lspawn_blk_reg_err
301:
    bl .Lis_shareable
    cbnz w0, 31f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    ldr x9, [x19, #COMP_LOOP_OUTER_MASK]
    lsr x9, x9, x4
    tbnz x9, #0, .Lspawn_blk_err
    ldr x5, [x19, #COMP_SCOPE_PTR]
    lsl x6, x4, #5
    add x5, x5, x6
    ldr w9, [x5, #LOC_MUT_OFF]
    orr w9, w9, #LOC_MOVED_BIT
    str w9, [x5, #LOC_MUT_OFF]
31:
    add x20, x20, #1
    b 30b

    // In caller: load captured parent locals into x2..x5 (max 4)
    cmp x24, #4
    b.ls 3f
    mov x24, #4
3:
    mov w20, #0
4:
    cmp x20, x24
    b.hs 5f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    mov w0, w4
    add w1, w20, #2
    bl .Lemit_load_local_reg
    add x20, x20, #1
    b 4b
5:
    // Zero remaining x_{k+2} up to x5
    cmp x20, #4
    b.hs 6f
    add w5, w20, #2
    movz w0, #0xD280, lsl #16
    orr w0, w0, w5
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    // mov x0, x19 = 0xAA1303E0
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x22
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001
    bl .Lemit
    adrp x0, _rush_jit_spawn@GOTPAGE
    ldr x0, [x0, _rush_jit_spawn@GOTPAGEOFF]
    bl .Lemit_call_abs

    add sp, sp, #2816
    tbnz w25, #14, .Lspawn_err
    orr w0, w25, #TY_TASK
    b .Lspawn_done

.Lspawn_blk_reg_err:
    add sp, sp, #2816
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lspawn_done
.Lspawn_blk_err:
    add sp, sp, #2816
.Lspawn_conc_err:
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    mov w0, #TY_INT
    b .Lspawn_done
.Lspawn_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
.Lspawn_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// =========================================================================
// Pipeline Compiler: range_iter(start, end) | map(...) | filter(...) | par_sum()/par_count()/sum()/count()
// =========================================================================
#include "periodic.inc"

.Lparse_pipeline_after_range:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    // Only two bare integer literals can be folded at compile time.
    ldr x20, [x19, #COMP_POS]
    ldr x21, [x19, #COMP_MAIN_LEN]
    // Parse start, end and push onto stack
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Layout: [0..255]=saved_regs+state+skip_patches+scratch, [256..575]=stages(320B), [576..2623]=locals(2048B), [2624..3135]=caps(512B), [3200..3231]=ct = 3232B
    sub sp, sp, #3232
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    ldr x1, [x19, #COMP_POS]
    sub x1, x1, x20
    cmp x1, #4                  // start , end )
    ldr x1, [x19, #COMP_TOKS]
    add x1, x1, x20, lsl #5
    csel x1, x1, xzr, eq
    str x1, [sp, #216]
    str x21, [sp, #224]
    str wzr, [sp, #240]         // src_kind = 0 (range_iter)
    str wzr, [sp, #244]         // dst_ty = 0
    str xzr, [sp, #248]         // par_tok = 0
    str wzr, [sp, #252]         // dst_cap_slot = 0
    str xzr, [sp, #3200]        // ct_tok = 0
    str wzr, [sp, #3208]        // ct_cap_slot = 0
    mov x0, #-1
    str x0, [sp, #3216]         // ct_exit_patch = -1
    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag (0=seq, 1=par)
    mov x22, #0                 // term_kind (0=sum, 1=count)
    b .Lpipe_stage_loop

.Lparse_pipeline_after_buf:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #3232
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    str xzr, [sp, #216]
    str wzr, [sp, #244]
    str xzr, [sp, #248]
    str wzr, [sp, #252]
    str xzr, [sp, #3200]
    str wzr, [sp, #3208]
    mov x0, #-1
    str x0, [sp, #3216]

    bl .Lparse_expr             // w0 = buf ty
    bic w0, w0, #TY_CONST
    cmp w0, #TY_I64_BUF
    b.ne 1f
    mov w20, #1
    b 4f
1:
    cmp w0, #TY_F64_BUF
    b.ne 2f
    mov w20, #2
    b 4f
2:
    cmp w0, #TY_U8_BUF
    b.ne 3f
    mov w20, #3
    b 4f
3:
    cmp w0, #TY_F32_BUF
    b.ne .Lpipe_err
    mov w20, #4
4:
    str w20, [sp, #240]         // src_kind: 1=i64_buf, 2=f64_buf, 3=u8_buf, 4=f32_buf
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Push buf, start=0, end=buf.len onto JIT stack
    mov w0, #TY_INT
    bl .Lemit_push
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    mov w0, #TY_INT
    bl .Lemit_push
    movz w0, #0xF940, lsl #16
    movk w0, #0x0BE1            // ldr x1, [sp, #16] (buf)
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0420            // ldr x0, [x1, #8] (buf.len)
    bl .Lemit
    mov w0, #TY_INT
    bl .Lemit_push

    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag
    mov x22, #0                 // term_kind
    b .Lpipe_stage_loop

// Check if token x0 is one of the 17 lazy pipeline stage identifiers -> w0 = 1/0
.Lis_pipe_stage_name:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    adrp x1, .Ls_map@PAGE
    add x1, x1, .Ls_map@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_filter@PAGE
    add x1, x1, .Ls_filter@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par_sum@PAGE
    add x1, x1, .Ls_par_sum@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par_count@PAGE
    add x1, x1, .Ls_par_count@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_sum@PAGE
    add x1, x1, .Ls_sum@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_count@PAGE
    add x1, x1, .Ls_count@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_skip@PAGE
    add x1, x1, .Ls_skip@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_take@PAGE
    add x1, x1, .Ls_take@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_any@PAGE
    add x1, x1, .Ls_any@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_first@PAGE
    add x1, x1, .Ls_first@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_min@PAGE
    add x1, x1, .Ls_min@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_max@PAGE
    add x1, x1, .Ls_max@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_all@PAGE
    add x1, x1, .Ls_all@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_cancel@PAGE
    add x1, x1, .Ls_cancel@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_fold@PAGE
    add x1, x1, .Ls_fold@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_collect_into@PAGE
    add x1, x1, .Ls_collect_into@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbnz w0, 1f
    mov w0, #0
    b 2f
1:
    mov w0, #1
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Compile a lazy pipeline whose source RushAsmRange* is already live in JIT x0.
// COMP_POS points at the leading TOK_PIPE.
.Lparse_pipeline_after_range_val:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #3232
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    str xzr, [sp, #216]
    str wzr, [sp, #244]
    str xzr, [sp, #248]
    str wzr, [sp, #252]
    str xzr, [sp, #3200]
    str wzr, [sp, #3208]
    mov x0, #-1
    str x0, [sp, #3216]
    mov w20, #5
    str w20, [sp, #240]         // src_kind = 5 (Range)

    // Push r, start=0, end=range_len(r) onto JIT stack
    mov w0, #TY_INT
    bl .Lemit_push
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    mov w0, #TY_INT
    bl .Lemit_push
    movz w0, #0xF940, lsl #16
    movk w0, #0x0BE0            // ldr x0, [sp, #16] (r)
    bl .Lemit
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    bl .Lemit_push

    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag
    mov x22, #0                 // term_kind

.Lpipe_stage_loop:
    mov w0, #TOK_PIPE
    bl .Lmatch
    cbz w0, .Lpipe_err

    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpipe_err
    bl .Lcur_tok
    mov x23, x0
    bl .Ladvance
    mov w0, #TOK_LPAREN
    bl .Lexpect

    // Check stage name: map, filter, par_sum, par_count, sum, count
    mov x0, x23
    adrp x1, .Ls_map@PAGE
    add x1, x1, .Ls_map@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 1f
    mov w24, #1                 // STG_MAP
    b .Lpipe_capture_lambda
1:
    mov x0, x23
    adrp x1, .Ls_filter@PAGE
    add x1, x1, .Ls_filter@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 2f
    mov w24, #2                 // STG_FILTER
    b .Lpipe_capture_lambda
2:
    mov x0, x23
    adrp x1, .Ls_par_sum@PAGE
    add x1, x1, .Ls_par_sum@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 3f
    mov x21, #1
    mov x22, #0
    b .Lpipe_term
3:
    mov x0, x23
    adrp x1, .Ls_par_count@PAGE
    add x1, x1, .Ls_par_count@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 4f
    mov x21, #1
    mov x22, #1
    b .Lpipe_term
4:
    mov x0, x23
    adrp x1, .Ls_sum@PAGE
    add x1, x1, .Ls_sum@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 5f
    mov x21, #0
    mov x22, #0
    b .Lpipe_term
5:
    mov x0, x23
    adrp x1, .Ls_count@PAGE
    add x1, x1, .Ls_count@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 6f
    mov x21, #0
    mov x22, #1
    b .Lpipe_term
6:
    mov x0, x23
    adrp x1, .Ls_skip@PAGE
    add x1, x1, .Ls_skip@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 7f
    mov w24, #0                 // 0=skip
    b .Lpipe_skip_take
7:
    mov x0, x23
    adrp x1, .Ls_take@PAGE
    add x1, x1, .Ls_take@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 9f
    mov w24, #1                 // 1=take
    b .Lpipe_skip_take
9:
    mov x0, x23
    adrp x1, .Ls_any@PAGE
    add x1, x1, .Ls_any@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 10f
    mov x21, #0
    mov x22, #2                 // 2=any
    str xzr, [sp, #216]
    b .Lpipe_term
10:
    mov x0, x23
    adrp x1, .Ls_first@PAGE
    add x1, x1, .Ls_first@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 11f
    mov x21, #0
    mov x22, #3                 // 3=first
    str xzr, [sp, #216]
    b .Lpipe_term
11:
    mov x0, x23
    adrp x1, .Ls_min@PAGE
    add x1, x1, .Ls_min@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 12f
    mov x21, #0
    mov x22, #4                 // 4=min
    str xzr, [sp, #216]
    b .Lpipe_term
12:
    mov x0, x23
    adrp x1, .Ls_max@PAGE
    add x1, x1, .Ls_max@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 13f
    mov x21, #0
    mov x22, #5                 // 5=max
    str xzr, [sp, #216]
    b .Lpipe_term
13:
    mov x0, x23
    adrp x1, .Ls_all@PAGE
    add x1, x1, .Ls_all@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 14f
    mov x21, #0
    mov x22, #6                 // 6=all
    mov w24, #3                 // STG_ALL
    str xzr, [sp, #216]
    b .Lpipe_capture_lambda
14:
    mov x0, x23
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 140f
    ldr x0, [x19, #COMP_POS]
    str x0, [sp, #248]          // par_tok
    str xzr, [sp, #216]
    mov w27, #1                 // paren depth
141:
    cbz w27, .Lpipe_stage_loop
    bl .Lpeek_kind
    cbz w0, .Lpipe_err
    cmp w0, #TOK_LPAREN
    b.ne 142f
    add w27, w27, #1
    b 143f
142:
    cmp w0, #TOK_RPAREN
    b.ne 143f
    sub w27, w27, #1
143:
    bl .Ladvance
    b 141b
140:
    mov x0, x23
    adrp x1, .Ls_cancel@PAGE
    add x1, x1, .Ls_cancel@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 147f
    ldr x0, [x19, #COMP_POS]
    str x0, [sp, #3200]         // ct_tok
    str xzr, [sp, #216]
    mov w27, #1
    b 141b
147:
    mov x0, x23
    adrp x1, .Ls_fold@PAGE
    add x1, x1, .Ls_fold@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 1470f
    cmp x20, #8
    b.hs .Lpipe_err
    bl .Lparse_expr             // init
    cmp w0, #TY_INT
    b.eq 1480f
    cmp w0, #TY_FLOAT
    b.ne .Lpipe_err
1480:
    str w0, [sp, #244]          // init_ty
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    mov w0, #TOK_LPAREN
    bl .Lexpect
    bl .Lcur_tok
    str x0, [sp, #3224]         // acc_tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lcur_tok
    mov x25, x0                 // elem_tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    ldr x26, [x19, #COMP_POS]
    mov x2, #STG_SIZE
    mul x2, x20, x2
    add x3, sp, #256
    add x3, x3, x2
    mov x24, #4                 // STG_FOLD
    str x24, [x3, #STG_KIND_OFF]
    ldr x4, [x25, #TOK_PTR_OFF]
    ldr w5, [x25, #TOK_LEN_OFF]
    ldr x6, [x25, #TOK_VAL_OFF]
    str x4, [x3, #STG_PARAM_PTR_OFF]
    str x5, [x3, #STG_PARAM_LEN_OFF]
    str x6, [x3, #STG_PARAM_HASH_OFF]
    str x26, [x3, #STG_BODY_TOK_OFF]
    add x20, x20, #1
    mov x21, #0
    mov x22, #8                 // 8=fold
    str xzr, [sp, #216]
    mov w27, #1
    b 6f
1470:
    mov x0, x23
    adrp x1, .Ls_collect_into@PAGE
    add x1, x1, .Ls_collect_into@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, .Lpipe_err
    bl .Lparse_expr             // dst buf
    cmp w0, #TY_I64_BUF
    b.eq 15f
    cmp w0, #TY_F64_BUF
    b.eq 15f
    cmp w0, #TY_F32_BUF
    b.eq 15f
    cmp w0, #TY_U8_BUF
    b.ne .Lpipe_err
15:
    str w0, [sp, #244]          // dst_ty
    mov w0, #TY_INT
    bl .Lemit_push
    mov x21, #0
    mov x22, #7                 // 7=collect_into
    str xzr, [sp, #216]
    b .Lpipe_term

.Lpipe_skip_take:
    cbnz x20, .Lpipe_err        // must appear before map/filter
    bl .Lparse_expr
    mov w0, #TOK_RPAREN
    bl .Lexpect
    str xzr, [sp, #216]         // disable literal range folding
    // Clamp x0 = max(x0, 0): cmp x0, #0; csel x0, x0, xzr, gt
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0xC000
    bl .Lemit
    // ldr x1, [sp, #0] (end); ldr x2, [sp, #16] (start)
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0BE2
    bl .Lemit
    // add x2, x2, x0; cmp x2, x1
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0042
    bl .Lemit
    movz w0, #0xEB01, lsl #16
    movk w0, #0x005F
    bl .Lemit
    cbnz w24, 8f
    // skip: csel x2, x2, x1, lt; str x2, [sp, #16]
    movz w0, #0x9A81, lsl #16
    movk w0, #0xB042
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0BE2
    bl .Lemit
    b .Lpipe_stage_loop
8:
    // take: csel x1, x2, x1, lt; str x1, [sp, #0]
    movz w0, #0x9A81, lsl #16
    movk w0, #0xB041
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    b .Lpipe_stage_loop

.Lpipe_capture_lambda:
    cmp x20, #8
    b.hs .Lpipe_err
    bl .Lcur_tok
    mov x25, x0                 // lambda param tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    ldr x26, [x19, #COMP_POS]   // body start tok idx

    // Store Stage in [sp, #256..] (offset = x20 * STG_SIZE)
    mov x2, #STG_SIZE
    mul x2, x20, x2
    add x3, sp, #256
    add x3, x3, x2
    str x24, [x3, #STG_KIND_OFF]
    ldr x4, [x25, #TOK_PTR_OFF]
    ldr w5, [x25, #TOK_LEN_OFF]
    ldr x6, [x25, #TOK_VAL_OFF]
    str x4, [x3, #STG_PARAM_PTR_OFF]
    str x5, [x3, #STG_PARAM_LEN_OFF]
    str x6, [x3, #STG_PARAM_HASH_OFF]
    str x26, [x3, #STG_BODY_TOK_OFF]
    add x20, x20, #1

    // Skip tokens until matching ')' of map(...) / filter(...) / all(...)
    mov w27, #1                 // paren depth
6:
    cbnz w27, 9f
    cmp w24, #3
    b.hs .Lpipe_term_after_rparen
    b .Lpipe_stage_loop
9:
    bl .Lpeek_kind
    cbz w0, .Lpipe_err
    cmp w0, #TOK_LPAREN
    b.ne 7f
    add w27, w27, #1
    b 8f
7:
    cmp w0, #TOK_RPAREN
    b.ne 8f
    sub w27, w27, #1
8:
    bl .Ladvance
    b 6b

.Lpipe_term:
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lpipe_term_after_rparen:
    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.hs .Lpipe_err

    // Save RushComp state at [sp, #64..127], skip_patches at [sp, #128..191], scratch at [sp, #192..255]
    ldr x2, [x19, #COMP_POS]
    ldr x3, [x19, #COMP_IS_FN]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_SCOPE_PTR]
    ldr x3, [x19, #COMP_SCOPE_N]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_PARENT_PTR]
    ldr x3, [x19, #COMP_PARENT_N]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_CAP_PTR]
    ldr x3, [x19, #COMP_CAP_N]
    stp x2, x3, [sp, #112]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #3136]
    str xzr, [x19, #COMP_REG_LOCALS]

    // Setup child scope = [sp, #576..2623], caps = [sp, #2624..3135]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #576
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2624
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    ldr w0, [sp, #240]
    cbz w0, 1f
    mov w3, #-1
    str w3, [x2, #0]            // cap 0: parent_slot = 0xFFFFFFFF (src data ptr)
    mov x3, #1
    str x3, [x19, #COMP_CAP_N]
1:
    cmp x22, #7
    b.eq 19f
    cmp x22, #8
    b.ne 2f
19:
    ldr x3, [x19, #COMP_CAP_N]
    str w3, [sp, #252]          // dst_cap_slot / init_cap_slot
    lsl x4, x3, #4
    add x4, x2, x4
    mov w5, #-2
    str w5, [x4, #0]            // parent_slot = 0xFFFFFFFE (dst buf / fold init)
    add x3, x3, #1
    str x3, [x19, #COMP_CAP_N]
2:
    ldr x0, [sp, #3200]
    cbz x0, 20f
    ldr x3, [x19, #COMP_CAP_N]
    str w3, [sp, #3208]         // ct_cap_slot
    lsl x4, x3, #4
    add x4, x2, x4
    mov w5, #-3
    str w5, [x4, #0]            // parent_slot = 0xFFFFFFFD (ct ptr)
    add x3, x3, #1
    str x3, [x19, #COMP_CAP_N]
20:
    bl .Lbegin_embedded
    str x0, [sp, #208]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    // Allocate FnSpec slot for chunk_fn
    ldr x23, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x23, #5
    add x24, x2, x3
    mov w2, #-1
    str w2, [x24, #FNSPEC_FN_OFF]
    ldr x2, [x19, #COMP_FN_LEN]
    str x2, [x24, #FNSPEC_CODE_OFF]
    add x2, x23, #1
    str x2, [x19, #COMP_NSPECS]

    // Chunk ABI: int64_t chunk_fn(void *x0_env, int64_t x1_start, int64_t x2_end)
    // Register-allocated loop: x20=env, x21=idx, x22=end, x23=acc (int), slot0=elem, slot1=float_acc
    movz w0, #0xA9BF, lsl #16
    movk w0, #0x7BFD            // stp x29, x30, [sp, #-16]!
    bl .Lemit
    movz w0, #0xA9BF, lsl #16
    movk w0, #0x53F3            // stp x19, x20, [sp, #-16]!
    bl .Lemit
    movz w0, #0xA9BF, lsl #16
    movk w0, #0x5BF5            // stp x21, x22, [sp, #-16]!
    bl .Lemit
    movz w0, #0xA9BF, lsl #16
    movk w0, #0x63F7            // stp x23, x24, [sp, #-16]!
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FD            // mov x29, sp
    bl .Lemit
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F4            // mov x20, x0 (env)
    bl .Lemit
    movz w0, #0xAA01, lsl #16
    movk w0, #0x03F5            // mov x21, x1 (idx)
    bl .Lemit
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03F6            // mov x22, x2 (end)
    bl .Lemit
    cmp x22, #6
    b.eq 1f
    movz w0, #0xD280, lsl #16
    movk w0, #0x0017            // mov x23, #0 (acc)
    b 2f
1:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0037            // mov x23, #1 (all starts true)
2:
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0018            // mov x24, #0 (seen)
    bl .Lemit
    bl .Lcur_word
    mov x24, x0                 // sub sp placeholder
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

    // Reserve slot 0=elem, slot 1=float_acc (0.0)
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local              // slot 0
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local              // slot 1
    // Zero float_acc slot 1 once before loop: stur xzr, [x29, #-16] = 0xF81F03BF
    movz w0, #0xF81F, lsl #16
    movk w0, #0x03BF
    bl .Lemit
    cmp x22, #8
    b.ne 18f
    ldr w1, [sp, #252]          // init_cap_slot
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w1, lsl #10     // ldr x0, [x20, #(slot*8)]
    bl .Lemit
    movz w0, #0xF81F, lsl #16
    movk w0, #0x03A0            // stur x0, [x29, #-16]
    bl .Lemit
18:

    // Loop top: cmp x21, x22; b.ge loop_end
    bl .Lcur_word
    mov x25, x0                 // loop_top
    movz w0, #0xEB16, lsl #16
    movk w0, #0x02BF            // cmp x21, x22
    bl .Lemit
    bl .Lcur_word
    mov x26, x0                 // b.ge loop_end
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A
    bl .Lemit

    ldr x0, [sp, #3200]
    cbz x0, 21f
    ldr w1, [sp, #3208]
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w1, lsl #10     // ldr x0, [x20, #(ct_cap_slot*8)]
    bl .Lemit
    adrp x0, _rush_ct_is_cancelled@GOTPAGE
    ldr x0, [x0, _rush_ct_is_cancelled@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    movz w0, #0xB400, lsl #16
    movk w0, #0x0040            // cbz x0, +8
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #3216]
    movz w0, #0x1400, lsl #16   // b loop_end
    bl .Lemit
21:

    ldr w0, [sp, #240]
    cbnz w0, 1f
    // elem (slot 0) = x21: stur x21, [x29, #-8] = 0xF81F83B5
    movz w0, #0xF81F, lsl #16
    movk w0, #0x83B5
    bl .Lemit
    mov w27, #TY_INT            // cur_ty
    b 4f
1:
    // ldr x9, [x20, #0] = 0xF9400289 (env[0] = buf.data or RushAsmRange*)
    movz w0, #0xF940, lsl #16
    movk w0, #0x0289
    bl .Lemit
    ldr w0, [sp, #240]
    cmp w0, #5
    b.ne 15f
    // src_kind == 5: elem = r.start + x21 * r.step
    movz w0, #0xF940, lsl #16
    movk w0, #0x0120            // ldr x0, [x9, #0] (start)
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0921            // ldr x1, [x9, #16] (step)
    bl .Lemit
    movz w0, #0x9B01, lsl #16
    movk w0, #0x02A0            // madd x0, x21, x1, x0
    bl .Lemit
    mov w27, #TY_INT
    b 3f
15:
    cmp w0, #3
    b.ne 2f
    // ldrb w0, [x9, x21] = 0x38756920
    movz w0, #0x3875, lsl #16
    movk w0, #0x6920
    bl .Lemit
    mov w27, #TY_INT
    b 3f
2:
    cmp w0, #4
    b.ne 21f
    // ldr s0, [x9, x21, lsl #2] = 0xBC757920
    movz w0, #0xBC75, lsl #16
    movk w0, #0x7920
    bl .Lemit
    // fcvt d0, s0 = 0x1E22C000
    movz w0, #0x1E22, lsl #16
    movk w0, #0xC000
    bl .Lemit
    // stur d0, [x29, #-8] = 0xFC1F83A0
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x83A0
    bl .Lemit
    mov w27, #TY_FLOAT
    b 4f
21:
    // ldr x0, [x9, x21, lsl #3] = 0xF8757920
    movz w0, #0xF875, lsl #16
    movk w0, #0x7920
    bl .Lemit
    ldr w0, [sp, #240]
    cmp w0, #2
    mov w0, #TY_INT
    mov w1, #TY_FLOAT
    csel w27, w1, w0, eq
3:
    // stur x0, [x29, #-8] = 0xF81F83A0
    movz w0, #0xF81F, lsl #16
    movk w0, #0x83A0
    bl .Lemit
4:

    mov x28, #0                 // n_filter_skips
    mov x0, #-1
    str x0, [sp, #232]          // early_exit_patch = -1

    // Compile each stage s = 0..x20-1
    mov w0, #0
    str w0, [sp, #192]          // stage cursor
.Lpipe_compile_stage:
    ldr w0, [sp, #192]
    cmp w0, w20
    b.hs .Lpipe_accum

    mov x1, #STG_SIZE
    mul x2, x0, x1
    add x3, sp, #256
    add x2, x3, x2              // Stage*

    // Bind stage param name to slot 0 (with cur_ty = w27)
    ldr x3, [x19, #COMP_SCOPE_PTR]
    ldr x4, [x2, #STG_PARAM_HASH_OFF]
    ldr x5, [x2, #STG_PARAM_PTR_OFF]
    ldr w6, [x2, #STG_PARAM_LEN_OFF]
    str x4, [x3, #LOC_HASH_OFF]
    str x5, [x3, #LOC_PTR_OFF]
    str w6, [x3, #LOC_LEN_OFF]
    str w27, [x3, #LOC_TY_OFF]

    ldr x4, [x2, #STG_BODY_TOK_OFF]
    str x4, [x19, #COMP_POS]
    ldr x4, [x2, #STG_KIND_OFF]
    str x4, [sp, #200]
    cmp x4, #4                  // STG_FOLD
    b.ne 180f
    ldr x3, [x19, #COMP_SCOPE_PTR]
    add x3, x3, #LOC_SIZE
    ldr x2, [sp, #3224]         // acc_tok
    ldr x4, [x2, #TOK_VAL_OFF]
    ldr x5, [x2, #TOK_PTR_OFF]
    ldr w6, [x2, #TOK_LEN_OFF]
    ldr w7, [sp, #244]          // init_ty
    str x4, [x3, #LOC_HASH_OFF]
    str x5, [x3, #LOC_PTR_OFF]
    str w6, [x3, #LOC_LEN_OFF]
    str w7, [x3, #LOC_TY_OFF]
180:

    bl .Lparse_expr             // w0 = expr_ty
    mov w3, w0
    ldr x4, [sp, #200]
    cmp x4, #1                  // STG_MAP
    b.ne .Lpipe_stg_not_map

    mov w27, w3                 // update cur_ty
    mov w0, #0
    mov w1, w27
    bl .Lemit_store_local
    b .Lpipe_next_stg

.Lpipe_stg_not_map:
    cmp x4, #3                  // STG_ALL
    b.eq .Lpipe_stg_all
    cmp x4, #4                  // STG_FOLD
    b.eq .Lpipe_stg_fold
    mov w0, w3
    bl .Lcoerce_bool_x0
    bl .Lcur_word
    add x1, sp, #128
    str x0, [x1, x28, lsl #3]
    add x28, x28, #1
    movz w0, #0xB400, lsl #16   // cbz x0, skip
    bl .Lemit
    b .Lpipe_next_stg

.Lpipe_stg_all:
    mov w0, w3
    bl .Lcoerce_bool_x0
    movz w0, #0xB500, lsl #16
    movk w0, #0x0060            // cbnz x0, +12
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0017            // mov x23, #0
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #232]
    movz w0, #0x1400, lsl #16   // b loop_end
    bl .Lemit
    b .Lpipe_next_stg

.Lpipe_stg_fold:
    ldr w1, [sp, #244]          // init_ty
    cmp w3, w1
    b.eq 181f
    cmp w1, #TY_FLOAT
    b.ne 182f
    cbnz w3, 182f
    movz w0, #0x9E62, lsl #16   // scvtf d0, x0
    bl .Lemit
    mov w3, #TY_FLOAT
    b 181f
182:
    mov x0, #-1
    RUSH_REJECT
    b .Lpipe_next_stg
181:
    mov w0, #1
    mov w1, w3
    bl .Lemit_store_local

.Lpipe_next_stg:
    ldr w0, [sp, #192]
    add w0, w0, #1
    str w0, [sp, #192]
    b .Lpipe_compile_stage

.Lpipe_accum:
    cbnz x22, .Lpipe_not_sum
    // SUM: acc += elem (TY_INT or TY_FLOAT)
    cmp w27, #TY_FLOAT
    b.eq .Lpipe_sum_f64
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    movz w0, #0x8B00, lsl #16
    movk w0, #0x02F7            // add x23, x23, x0
    bl .Lemit
    b .Lpipe_step

.Lpipe_sum_f64:
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = float_acc
    movz w0, #0x1E60, lsl #16
    movk w0, #0x4001            // fmov d1, d0 = 0x1E604001
    bl .Lemit
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = elem
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2820            // fadd d0, d1, d0
    bl .Lemit
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b .Lpipe_step

.Lpipe_not_sum:
    cmp x22, #1
    b.ne .Lpipe_not_count
    movz w0, #0x9100, lsl #16
    movk w0, #0x06F7            // add x23, x23, #1
    bl .Lemit
    b .Lpipe_step

.Lpipe_not_count:
    cmp x22, #2
    b.ne .Lpipe_do_first
    // ANY: x23 = 1; b loop_end
    movz w0, #0xD280, lsl #16
    movk w0, #0x0037            // mov x23, #1
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #232]
    movz w0, #0x1400, lsl #16   // b loop_end
    bl .Lemit
    b .Lpipe_step

.Lpipe_do_first:
    cmp x22, #3
    b.ne .Lpipe_do_minmax
    // FIRST: save elem into float_acc (if TY_FLOAT) or x23 (if TY_INT), then b loop_end
    cmp w27, #TY_FLOAT
    b.ne 3f
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b 4f
3:
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F7            // mov x23, x0
    bl .Lemit
4:
    bl .Lcur_word
    str x0, [sp, #232]
    movz w0, #0x1400, lsl #16   // b loop_end
    bl .Lemit
    b .Lpipe_step

.Lpipe_do_minmax:
    cmp x22, #6
    b.eq .Lpipe_step
    cmp x22, #8
    b.eq .Lpipe_step
    cmp x22, #7
    b.eq .Lpipe_do_collect_into
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_minmax_int
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = float_acc
    movz w0, #0x1E60, lsl #16
    movk w0, #0x4001            // fmov d1, d0
    bl .Lemit
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = elem
    cmp x22, #4
    b.ne 13f
    movz w0, #0x1E61, lsl #16
    movk w0, #0x7802            // fminnm d2, d0, d1
    b 14f
13:
    movz w0, #0x1E61, lsl #16
    movk w0, #0x6802            // fmaxnm d2, d0, d1
14:
    bl .Lemit
    movz w0, #0xF100, lsl #16
    movk w0, #0x031F            // cmp x24, #0
    bl .Lemit
    movz w0, #0x1E62, lsl #16
    movk w0, #0x0C00            // fcsel d0, d0, d2, eq
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0038            // mov x24, #1
    bl .Lemit
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b .Lpipe_step

.Lpipe_minmax_int:
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    movz w0, #0xEB17, lsl #16
    movk w0, #0x001F            // cmp x0, x23
    bl .Lemit
    cmp x22, #4
    b.ne 15f
    movz w0, #0x9A97, lsl #16
    movk w0, #0xB001            // csel x1, x0, x23, lt
    b 16f
15:
    movz w0, #0x9A97, lsl #16
    movk w0, #0xC001            // csel x1, x0, x23, gt
16:
    bl .Lemit
    movz w0, #0xF100, lsl #16
    movk w0, #0x031F            // cmp x24, #0
    bl .Lemit
    movz w0, #0x9A81, lsl #16
    movk w0, #0x0017            // csel x23, x0, x1, eq
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0038            // mov x24, #1
    bl .Lemit
    b .Lpipe_step

.Lpipe_do_collect_into:
    ldr w0, [sp, #244]          // dst_ty
    cmp w27, #TY_FLOAT
    b.ne 17f
    cmp w0, #TY_F64_BUF
    b.eq 19f
    cmp w0, #TY_F32_BUF
    b.eq 19f
    b 18f
17:
    cmp w0, #TY_I64_BUF
    b.eq 19f
    cmp w0, #TY_U8_BUF
    b.eq 19f
18:
    mov x0, #-1
    RUSH_REJECT
    b .Lpipe_step
19:
    ldr w1, [sp, #252]          // dst_cap_slot
    movz w0, #0xF940, lsl #16
    movk w0, #0x0289
    orr w0, w0, w1, lsl #10     // ldr x9, [x20, #(slot*8)]
    bl .Lemit
    movz w0, #0xA940, lsl #16
    movk w0, #0x2D2A            // ldp x10, x11, [x9, #0]
    bl .Lemit
    movz w0, #0xEB0B, lsl #16
    movk w0, #0x02FF            // cmp x23, x11
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x0043            // b.lo +8
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #232]
    movz w0, #0x1400, lsl #16   // b loop_end
    bl .Lemit
    ldr w1, [sp, #244]
    cmp w1, #TY_F32_BUF
    b.eq 205f
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = raw 64-bit elem
    ldr w1, [sp, #244]
    cmp w1, #TY_U8_BUF
    b.ne 20f
    movz w0, #0x3837, lsl #16
    movk w0, #0x6940            // strb w0, [x10, x23]
    b 21f
205:
    movz w0, #0xFC5F, lsl #16
    movk w0, #0x83A0            // ldur d0, [x29, #-8]
    bl .Lemit
    movz w0, #0x1E62, lsl #16
    movk w0, #0x4000            // fcvt s0, d0
    bl .Lemit
    movz w0, #0xBC37, lsl #16
    movk w0, #0x7940            // str s0, [x10, x23, lsl #2]
    b 21f
20:
    movz w0, #0xF837, lsl #16
    movk w0, #0x7940            // str x0, [x10, x23, lsl #3]
21:
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x06F7            // add x23, x23, #1
    bl .Lemit

.Lpipe_step:
    bl .Lcur_word
    mov x1, x0                  // loop_step target
    mov x9, #0
1:
    cmp x9, x28
    b.hs 2f
    add x3, sp, #128
    ldr x0, [x3, x9, lsl #3]
    stp x1, x9, [sp, #-16]!
    mov w2, #1                  // imm19
    bl .Lpatch_word
    ldp x1, x9, [sp], #16
    add x9, x9, #1
    b 1b
2:
    // idx += 1 in register x21: add x21, x21, #1
    movz w0, #0x9100, lsl #16
    movk w0, #0x06B5
    bl .Lemit

    // b loop_top
    bl .Lcur_word
    sub x1, x25, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    // loop_end
    bl .Lcur_word
    mov x1, x0
    mov x0, x26
    mov w2, #1                  // imm19
    bl .Lpatch_word
    ldr x0, [sp, #232]
    tbnz x0, #63, 5f
    mov w2, #0                  // imm26
    bl .Lpatch_word
5:
    ldr x0, [sp, #3216]
    tbnz x0, #63, 50f
    mov w2, #0                  // imm26
    bl .Lpatch_word
50:

    // Return acc in x0 (x23 for int/count/any/all/collect_into, slot 1 for float_acc or fold)
    cmp x22, #8
    b.eq 51f
    cmp x22, #1
    b.eq .Lpipe_ret_reg
    cmp x22, #2
    b.eq .Lpipe_ret_reg
    cmp x22, #6
    b.hs .Lpipe_ret_reg
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_ret_reg
51:
    mov w0, #1
    mov w1, #TY_INT
    bl .Lemit_load_local
    b .Lpipe_chunk_epilogue
.Lpipe_ret_reg:
    movz w0, #0xAA17, lsl #16
    movk w0, #0x03E0            // mov x0, x23
    bl .Lemit

.Lpipe_chunk_epilogue:
    movz w0, #0x9100, lsl #16
    movk w0, #0x03BF            // mov sp, x29
    bl .Lemit
    movz w0, #0xA8C1, lsl #16
    movk w0, #0x63F7            // ldp x23, x24, [sp], #16
    bl .Lemit
    movz w0, #0xA8C1, lsl #16
    movk w0, #0x5BF5            // ldp x21, x22, [sp], #16
    bl .Lemit
    movz w0, #0xA8C1, lsl #16
    movk w0, #0x53F3            // ldp x19, x20, [sp], #16
    bl .Lemit
    movz w0, #0xA8C1, lsl #16
    movk w0, #0x7BFD            // ldp x29, x30, [sp], #16
    bl .Lemit
    movz w0, #0xD65F, lsl #16
    movk w0, #0x03C0            // ret
    bl .Lemit

    // Patch chunk frame size
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 3f
    mov x1, #16
3:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

    ldr x0, [sp, #208]
    bl .Lend_embedded

    // Save ncaps
    ldr x25, [x19, #COMP_CAP_N]

    // Restore caller state (preserve caller's pos AFTER terminal ')')
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_POS]
    str x3, [x19, #COMP_IS_FN]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_SCOPE_PTR]
    str x3, [x19, #COMP_SCOPE_N]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    ldp x2, x3, [sp, #112]
    str x2, [x19, #COMP_CAP_PTR]
    str x3, [x19, #COMP_CAP_N]
    ldr x2, [sp, #3136]
    str x2, [x19, #COMP_REG_LOCALS]

    ldr x0, [sp, #3200]
    cbz x0, 148f
    ldr x1, [x19, #COMP_POS]
    str x1, [sp, #192]
    str x0, [x19, #COMP_POS]
    bl .Lparse_expr
    tbnz w0, #15, .Lpipe_err
    cmp w0, #TY_STRUCT_BASE
    b.lt .Lpipe_err
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_RPAREN
    bl .Lexpect
    ldr x1, [sp, #192]
    str x1, [x19, #COMP_POS]
148:
    ldr x0, [sp, #248]
    cbz x0, 144f
    cmp x22, #1
    b.hi 144f
    ldr x1, [x19, #COMP_POS]
    str x1, [sp, #192]
    str x0, [x19, #COMP_POS]
    bl .Lparse_expr             // threads
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // chunk
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_RPAREN
    bl .Lexpect
    ldr x1, [sp, #192]
    str x1, [x19, #COMP_POS]
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E7            // ldr x7, [sp], #16 (chunk)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E6            // ldr x6, [sp], #16 (threads)
    bl .Lemit
    mov x21, #1
144:
    ldr x0, [sp, #3200]
    cbz x0, 149f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07EA            // ldr x10, [sp], #16 (ct)
    bl .Lemit
149:

    // In caller: pop end -> x4, start -> x3 (Wait: build env on stack if caps > 0!)
    // Emit ldr x4, [sp], #16 (end) = 0xF84107E4
    //      ldr x3, [sp], #16 (start) = 0xF84107E3
    // If ncaps > 0: allocate stack env (ncaps*8 + 15) & ~15 bytes, populate captured slots, mov x2, sp!
    // Wait: pop end & start FIRST before touching sp for env!
    cmp x22, #7
    b.eq 01f
    cmp x22, #8
    b.ne 0f
01:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E6            // ldr x6, [sp], #16 (dst buf / fold init)
    bl .Lemit
0:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E4            // ldr x4, [sp], #16 (end)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E3            // ldr x3, [sp], #16 (start)
    bl .Lemit
    ldr w0, [sp, #240]
    cbz w0, 1f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E5            // ldr x5, [sp], #16 (src buf or range)
    bl .Lemit
    ldr w0, [sp, #240]
    cmp w0, #5
    b.eq 1f
    movz w0, #0xF940, lsl #16
    movk w0, #0x00A5            // ldr x5, [x5, #0] (buf.data)
    bl .Lemit
1:

    mov x26, #0                 // env stack bytes to free after call
    mov x28, #-1                // no reduction branch yet
    cbz x25, .Lpipe_no_env
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    // sub sp, sp, #x26
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
4:
    cmp x20, x25
    b.hs 5f
    add x2, sp, #2624
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    cmn w4, #1
    b.ne 6f
    // str x5, [sp, #(i*8)] = 0xF90003E5 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E5
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
6:
    cmn w4, #2
    b.ne 8f
    // str x6, [sp, #(i*8)] = 0xF90003E6 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E6
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
8:
    cmn w4, #3
    b.ne 9f
    // str x10, [sp, #(i*8)] = 0xF90003EA | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03EA
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
9:
    mov w0, w4
    mov w1, #9
    bl .Lemit_load_local_reg
    // str x9, [sp, #(i*8)] = 0xF90003E9 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
7:
    add x20, x20, #1
    b 4b
5:
    // mov x2, sp = 0x910003E2
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E2
    bl .Lemit
    b .Lpipe_emit_call
.Lpipe_no_env:
    // Reduce a pure periodic range before scheduling any parallel work.
    add x0, sp, #256
    ldr x1, [sp, #216]
    ldr x2, [sp, #224]
    bl .Lemit_periodic
    cmn x0, #2
    b.eq .Lpipe_ret_int         // folded result is already in JIT x0
    mov x28, x0
    // mov x2, #0 = 0xD2800002
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002
    bl .Lemit

.Lpipe_emit_call:
    cbz x21, .Lpipe_call_seq
    // Multi-core: _rush_par_range_exec(x19, adr chunk_fn, x2_env, x3_start, x4_end, x5_kind)
    // mov x0, x19 = 0xAA1303E0
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001            // adr x1, chunk
    bl .Lemit
    // Compute kind -> x5
    cbz x22, 6f
    mov w5, #PAR_KIND_COUNT
    b 7f
6:
    cmp w27, #TY_FLOAT
    mov w5, #PAR_KIND_SUM_I64
    b.ne 7f
    mov w5, #PAR_KIND_SUM_F64
7:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0005
    orr w0, w0, w5, lsl #5
    bl .Lemit
    ldr x0, [sp, #248]
    cbnz x0, 145f
    adrp x0, _rush_par_range_exec@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec@GOTPAGEOFF]
    b 146f
145:
    adrp x0, _rush_par_range_exec_cfg@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec_cfg@GOTPAGEOFF]
146:
    bl .Lemit_call_abs
    b .Lpipe_post_call

.Lpipe_call_seq:
    // Direct sequential call to chunk_fn(x0_env, x1_start, x2_end)
    // mov x0, x2; mov x1, x3; mov x2, x4
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    movz w0, #0xAA03, lsl #16
    movk w0, #0x03E1
    bl .Lemit
    movz w0, #0xAA04, lsl #16
    movk w0, #0x03E2
    bl .Lemit
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    movz w0, #0x9400, lsl #16   // bl chunk_fn
    bl .Lemit

.Lpipe_post_call:
    tbnz x28, #63, .Lpipe_release_env
    bl .Lcur_word
    mov x1, x0
    mov x0, x28
    mov w2, #1
    bl .Lpatch_word
.Lpipe_release_env:
    cbz x26, 8f
    // add sp, sp, #x26
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
    cmp x22, #8
    b.ne 80f
    ldr w0, [sp, #244]
    cmp w0, #TY_FLOAT
    b.ne .Lpipe_ret_int
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
    mov w0, #TY_FLOAT
    b .Lpipe_done
80:
    cmp x22, #1
    b.eq .Lpipe_ret_int
    cmp x22, #2
    b.eq .Lpipe_ret_int
    cmp x22, #6
    b.hs .Lpipe_ret_int
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_ret_int
    // fmov d0, x0 = 0x9E670000
    movz w0, #0x9E67, lsl #16
    bl .Lemit
    mov w0, #TY_FLOAT
    b .Lpipe_done
.Lpipe_ret_int:
    mov w0, #TY_INT
    b .Lpipe_done

.Lpipe_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
.Lpipe_done:
    ldr x28, [sp, #48]
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #3232
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// =========================================================================
// par_for(start, end, i => { ... })
// =========================================================================
.Lparse_par_for:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    bl .Lparse_expr             // start
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // end
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect

    // [0..127]=saved_regs+state, [128..2175]=locals, [2176..2687]=caps
    sub sp, sp, #2816
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]

    bl .Lcur_tok
    mov x20, x0                 // loop var tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect

    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.lo .Lpar_for_scope
    mov x2, #-1
    RUSH_REJECT
    b .Lpar_for_done
.Lpar_for_scope:
    // Save state at [sp, #48..127]
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    str x2, [sp, #112]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #2688]
    ldr x2, [x19, #COMP_REGION_DEPTH]
    str x2, [sp, #2696]
    ldr x2, [x19, #COMP_LOOP_REGION_DEPTH]
    str x2, [sp, #2704]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2712]
    ldr x2, [x19, #COMP_SCOPE_DEPTH]
    str x2, [sp, #2720]
    ldr x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str x2, [sp, #2728]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    ldr x2, [sp, #56]          // COMP_SCOPE_PTR
    ldr x3, [sp, #64]          // COMP_SCOPE_N
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    mov x2, #1
    str x2, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Lbegin_embedded
    str x0, [sp, #120]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    ldr x21, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x21, #5
    add x2, x2, x3
    mov w3, #-1
    str w3, [x2, #FNSPEC_FN_OFF]
    ldr x3, [x19, #COMP_FN_LEN]
    str x3, [x2, #FNSPEC_CODE_OFF]
    add x3, x21, #1
    str x3, [x19, #COMP_NSPECS]

    // Chunk prologue
    bl .Lemit_base_prologue
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F4            // mov x20, x0 (env)
    bl .Lemit
    bl .Lcur_word
    mov x22, x0                 // sub sp placeholder
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

    // slot 0 = i (loop var), slot 1 = end
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local

    movz w0, #0xAA01, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_store_local
    movz w0, #0xAA02, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    mov w0, #1
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0xD100, lsl #16
    movk w0, #0x43A9
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0121
    bl .Lemit
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F
    bl .Lemit
    bl .Lcur_word
    mov x24, x0
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A
    bl .Lemit

    // Body: block or expr
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1f
    bl .Lparse_block
    b 2f
1:
    bl .Lparse_expr
2:
    // i += 1
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400
    bl .Lemit
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    sub x1, x23, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    bl .Lcur_word
    mov x1, x0
    mov x0, x24
    mov w2, #1
    bl .Lpatch_word

    movz w0, #0xD280, lsl #16
    bl .Lemit
    bl .Lemit_base_epilogue

    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 3f
    mov x1, #16
3:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x22, lsl #2]

    ldr x0, [sp, #120]
    bl .Lend_embedded

    ldr x25, [x19, #COMP_CAP_N]

    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [sp, #112]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr x2, [sp, #2696]
    str x2, [x19, #COMP_REGION_DEPTH]
    ldr x2, [sp, #2704]
    str x2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2712]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr x2, [sp, #2720]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    ldr x2, [sp, #2728]
    str x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    mov x20, #0
40:
    cmp x20, x25
    b.hs 41f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w0, [x2, #4]            // parent_ty
    bl .Lis_shareable
    cbnz w0, 42f
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b 41f
42:
    add x20, x20, #1
    b 40b
41:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    movz w0, #0xF841, lsl #16
    movk w0, #0x07E4            // end -> x4
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E3            // start -> x3
    bl .Lemit

    mov x26, #0
    cbz x25, 4f
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
5:
    cmp x20, x25
    b.hs 6f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]
    mov w0, w4
    mov w1, #9
    bl .Lemit_load_local_reg
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    movz w0, #0x9100, lsl #16
    movk w0, #0x03E2
    bl .Lemit
    b 7f
4:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002
    bl .Lemit
7:
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x21
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16
    movk w0, #0x0001
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0005
    orr w0, w0, #(PAR_KIND_FOR << 5)
    bl .Lemit
    adrp x0, _rush_par_range_exec@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec@GOTPAGEOFF]
    bl .Lemit_call_abs
    cbz x26, 8f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
.Lpar_for_done:
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #2816
    mov w0, #TY_INT
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse `par_chunks_mut(buf, chunk_size, chunk => { ... })`
// Runtime trampoline passes (user_env, &sub_buf) to embedded thunk.
.Lparse_par_chunks_mut:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #2816
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]

    // 1. Parse mutable buffer expr; detect bare local slot for alias check
    bl .Lcapture_rhs_start
    mov x24, x0                 // start_pos
    mov x25, x1                 // start_tok
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w22, w0                 // buf_ty
    tbz w22, #13, 10f
    mov x0, #-1
    RUSH_ERR ERR_IMMUTABLE
    b .Lpcm_done
10:
    cmp w22, #TY_F32_BUF
    b.eq 11f
    sub w9, w22, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.ls 11f
    mov x0, #-1
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpcm_done
11:
    mov w23, #-1                // buf_slot = -1
    cbz x25, 12f
    ldr x9, [x19, #COMP_POS]
    add x10, x24, #1
    cmp x9, x10
    b.ne 12f
    mov x0, x25
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, 12f
    ldr w23, [x0, #LOC_SLOT_OFF]
12:
    mov w0, w22
    bl .Lemit_push              // [sp_rt] = buf

    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbz w0, 13f
    mov x0, #-1
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpcm_done
13:
    mov w0, #TY_INT
    bl .Lemit_push              // [sp_rt+0] = chunk_size, [sp_rt+16] = buf
    mov w0, #TOK_COMMA
    bl .Lexpect

    bl .Lcur_tok
    mov x20, x0                 // chunk ident tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect

    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.lo .Lpcm_scope
    mov x2, #-1
    RUSH_REJECT
    b .Lpcm_done
.Lpcm_scope:
    // Save state at [sp, #48..127] and [sp, #2688..2728]
    ldr x2, [x19, #COMP_IS_FN]
    ldr x3, [x19, #COMP_SCOPE_PTR]
    stp x2, x3, [sp, #48]
    ldr x2, [x19, #COMP_SCOPE_N]
    ldr x3, [x19, #COMP_PARENT_PTR]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_PARENT_N]
    ldr x3, [x19, #COMP_CAP_PTR]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_CAP_N]
    ldr x3, [x19, #COMP_LOOP_PATCH_PTR]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    str x2, [sp, #112]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #2688]
    ldr x2, [x19, #COMP_REGION_DEPTH]
    str x2, [sp, #2696]
    ldr x2, [x19, #COMP_LOOP_REGION_DEPTH]
    str x2, [sp, #2704]
    ldr x2, [x19, #COMP_PAR_BORROW_RO]
    str x2, [sp, #2712]
    ldr x2, [x19, #COMP_SCOPE_DEPTH]
    str x2, [sp, #2720]
    ldr x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str x2, [sp, #2728]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #2736]
    str xzr, [x19, #COMP_REG_LOCALS]

    ldr x2, [sp, #56]          // old COMP_SCOPE_PTR
    ldr x3, [sp, #64]          // old COMP_SCOPE_N
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #128
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2176
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]
    str xzr, [x19, #COMP_REGION_DEPTH]
    str xzr, [x19, #COMP_LOOP_REGION_DEPTH]
    mov x2, #1
    str x2, [x19, #COMP_PAR_BORROW_RO]
    str xzr, [x19, #COMP_SCOPE_DEPTH]
    str xzr, [x19, #COMP_LOOP_SCOPE_DEPTH]
    bl .Lbegin_embedded
    str x0, [sp, #120]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    ldr x21, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x21, #5
    add x2, x2, x3
    mov w3, #-1
    str w3, [x2, #FNSPEC_FN_OFF]
    ldr x3, [x19, #COMP_FN_LEN]
    str x3, [x2, #FNSPEC_CODE_OFF]
    add x3, x21, #1
    str x3, [x19, #COMP_NSPECS]

    // Thunk ABI: int64_t thunk(void *x0_env, RushBuf *x1_chunk_buf)
    bl .Lemit_base_prologue
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F4            // mov x20, x0 (env)
    bl .Lemit
    bl .Lcur_word
    mov x24, x0                 // sub sp placeholder
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

    mov x0, x20
    mov w1, w22                 // mutable buf_ty
    bl .Ladd_local
    // Mark chunk local as mut (bit 0)
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr w9, [x1, #LOC_MUT_OFF]
    orr w9, w9, #1
    str w9, [x1, #LOC_MUT_OFF]
    movz w0, #0xAA01, lsl #16   // mov x0, x1
    movk w0, #0x03E0
    bl .Lemit
    mov w0, #0
    mov w1, w22
    bl .Lemit_store_local

    bl .Lpeek_kind
    cmp w0, #TOK_LBRACE
    b.ne 1f
    bl .Lparse_block
    b 2f
1:
    bl .Lparse_expr
2:
    movz w0, #0xD280, lsl #16
    bl .Lemit
    bl .Lemit_base_epilogue

    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 3f
    mov x1, #16
3:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

    ldr x0, [sp, #120]
    bl .Lend_embedded

    ldr x25, [x19, #COMP_CAP_N]

    ldp x2, x3, [sp, #48]
    str x2, [x19, #COMP_IS_FN]
    str x3, [x19, #COMP_SCOPE_PTR]
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_SCOPE_N]
    str x3, [x19, #COMP_PARENT_PTR]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_N]
    str x3, [x19, #COMP_CAP_PTR]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_CAP_N]
    str x3, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [sp, #112]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #2688]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr x2, [sp, #2696]
    str x2, [x19, #COMP_REGION_DEPTH]
    ldr x2, [sp, #2704]
    str x2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr x2, [sp, #2712]
    str x2, [x19, #COMP_PAR_BORROW_RO]
    ldr x2, [sp, #2720]
    str x2, [x19, #COMP_SCOPE_DEPTH]
    ldr x2, [sp, #2728]
    str x2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #2736]
    str x2, [x19, #COMP_REG_LOCALS]

    // Verify all parent captures are shareable and do not alias the split buffer slot
    mov x20, #0
40:
    cmp x20, x25
    b.hs 41f
    add x2, sp, #2176
    lsl x3, x20, #4
    add x2, x2, x3
    ldr w9, [x2, #0]            // parent_slot
    cmp w23, #0
    b.lt 401f
    cmp w9, w23
    b.ne 401f
    mov x0, #-1
    RUSH_ERR ERR_MUT_ALIAS
    b 41f
401:
    ldr w0, [x2, #4]            // parent_ty
    bl .Lis_shareable
    cbnz w0, 42f
    mov x0, #-1
    RUSH_ERR ERR_CONCURRENCY
    b 41f
42:
    add x20, x20, #1
    b 40b
41:
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Pop chunk_size -> x4, buf -> x3 BEFORE pushing capture env
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E4            // ldr x4, [sp], #16
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E3            // ldr x3, [sp], #16
    bl .Lemit

    mov x26, #0
    cbz x25, 4f
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
5:
    cmp x20, x25
    b.hs 6f
    add x2, sp, #2176
    lsl x3, x20, #4
    ldr w4, [x2, x3]
    mov w0, w4
    mov w1, #9
    bl .Lemit_load_local_reg
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
    add x20, x20, #1
    b 5b
6:
    movz w0, #0x9100, lsl #16   // mov x2, sp
    movk w0, #0x03E2
    bl .Lemit
    b 7f
4:
    movz w0, #0xD280, lsl #16   // mov x2, #0
    movk w0, #0x0002
    bl .Lemit
7:
    movz w0, #0xAA13, lsl #16   // mov x0, x19 (group)
    movk w0, #0x03E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x21
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    movz w0, #0x1000, lsl #16   // adr x1, thunk
    movk w0, #0x0001
    bl .Lemit
    adrp x0, _rush_par_chunks_mut@GOTPAGE
    ldr x0, [x0, _rush_par_chunks_mut@GOTPAGEOFF]
    bl .Lemit_call_abs
    cbz x26, 8f
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
.Lpcm_done:
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #2816
    mov w0, #TY_INT
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse w0_expected_argc GP args (coercing TY_FLOAT->int if passed), pop into x0..x_{n-1}, call x1_fn
.Lemit_gp_call_pop:
    mov w2, #0
// Nonzero signatures specify one type nibble per argument, low nibble
// first. Record helpers require real buffers and a length-prefixed key.
.Lemit_checked_gp:
    stp x29, x30, [sp, #-64]!
    str x24, [sp, #48]
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    lsr w9, w0, #16
    str w9, [sp, #56]
    and w20, w0, #255           // expected argc
    mov w23, w2
    mov x21, x1                 // target fn ptr
    bl .Lcur_word
    mov x24, x0
    mov w22, #0                 // parsed count
1:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
    bl .Lparse_expr
    bl .Lemit_auto_await
    ldr w9, [sp, #56]
    lsr w9, w9, w22
    tbz w9, #0, 11f
    tbz w0, #13, 11f
    mov x1, #-1
    RUSH_REJECT
11:
    cbz w23, .Lgp_coerce
    and w1, w23, #15
    lsr w23, w23, #4
    bic w9, w0, #TY_CONST
    cmp w9, w1
    b.eq .Lgp_typed
    mov x1, #-1
    RUSH_REJECT
    b 10f
.Lgp_typed:
    bl .Lemit_push
    b .Lgp_arg_done
.Lgp_coerce:
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lgp_invalid_ref
    cmp w0, #TY_FLOAT
    b.ne 10f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
    b 10f
.Lgp_invalid_ref:
    mov x1, #-1
    RUSH_REJECT
10:
    mov w0, #TY_INT
    bl .Lemit_push
.Lgp_arg_done:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w22, w20
    b.eq 3f
    mov x0, #-1
    RUSH_REJECT
    b 5f
3:
    cbz w20, 5f
    bl .Lcur_word
    bl .Lgp_compact_args
    cbnz w0, 5f
    mov w22, w20
4:
    cbz w22, 5f
    sub w22, w22, #1
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w22
    bl .Lemit
    b 4b
5:
    mov x0, x21
    bl .Lemit_local_call
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldr x24, [sp, #48]
    ldp x29, x30, [sp], #64
    ret


// Lower pure local/field loads and small constants into the final GP
// argument registers. Verify the complete expression first. Anything
// with calls, conversions, relocations, branches or side effects keeps
// the original left-to-right stack evaluation.
.Lgp_compact_args:
    cmp w20, #8
    b.hi .Lgp_keep
    cmp x0, x24
    b.ls .Lgp_keep
    ldr x1, [x19, #COMP_CODE]
    add x2, x1, x24, lsl #2
    add x3, x1, x0, lsl #2
    mov x4, x2
    mov w5, #0
    movz w6, #0xF81F, lsl #16
    movk w6, #0x0FE0                 // push x0
    movz w7, #0xF840, lsl #16
    movk w7, #0x03A0                 // ldur x0, [x29, #simm9]
    mov w8, #0xF9400000                 // ldr x0, [x0, #imm12*8]
    mov w9, #0xD2800000                 // movz x0, #imm16
.Lgp_load:
    cmp x4, x3
    b.hs .Lgp_keep
    ldr w10, [x4], #4
    bic w11, w10, #0x1ff000
    cmp w11, w7
    b.eq .Lgp_field
    bic w11, w10, #0x1fffe0
    cmp w11, w9
    b.ne .Lgp_keep
.Lgp_field:
    cmp x4, x3
    b.hs .Lgp_keep
    ldr w10, [x4], #4
    cmp w10, w6
    b.eq .Lgp_next_arg
    bic w11, w10, #0x3ffc00
    cmp w11, w8
    b.eq .Lgp_field
    b .Lgp_keep
.Lgp_next_arg:
    add w5, w5, #1
    cmp w5, w20
    b.lo .Lgp_load
    cmp x4, x3
    b.ne .Lgp_keep
    mov w5, #0
    mov x4, x2
.Lgp_write:
    ldr w10, [x4], #4
    orr w10, w10, w5
    str w10, [x2], #4
.Lgp_deref:
    ldr w10, [x4], #4
    cmp w10, w6
    b.eq .Lgp_step
    orr w10, w10, w5
    orr w10, w10, w5, lsl #5
    str w10, [x2], #4
    b .Lgp_deref
.Lgp_step:
    add w5, w5, #1
    cmp w5, w20
    b.lo .Lgp_write
    sub x0, x0, x20
    ldr x1, [x19, #COMP_IS_FN]
    cbz x1, 1f
    str x0, [x19, #COMP_FN_LEN]
    b 2f
1:
    str x0, [x19, #COMP_MAIN_LEN]
2:
    mov w0, #1
    ret
.Lgp_keep:
    mov w0, #0
    ret

// Check if type w0 is inherently deeply immutable (scalars, str, chan, atomic_i64,
// or readonly structs / enums / tuples whose reachable fields are all inherently immutable).
// Returns w0 = 1 if inherently immutable, 0 otherwise.
.Lis_inherently_immutable:
    mov w1, #16
.Lis_inherently_immutable_rec:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov w20, w0
    mov w21, w1
    tst w20, #(TY_ARRAY | TY_TASK)
    b.ne .Lii_no
    bic w20, w20, #TY_CONST
    cmp w20, #TY_STRUCT_BASE
    b.hs .Lii_struct
    cmp w20, #TY_F32_BUF
    b.eq .Lii_no
    sub w9, w20, #TY_I64_BUF
    cmp w9, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Lii_no
    b .Lii_yes
.Lii_struct:
    cbz w21, .Lii_no
    sub w9, w20, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x9, #11
    add x22, x2, x3             // StructDef*
    ldr w9, [x22, #SDEF_IS_MUTEX_OFF]
    cbnz w9, .Lii_yes
    ldr w9, [x22, #SDEF_IS_CONST_OFF]
    ldr w10, [x22, #SDEF_IS_ENUM_OFF]
    ldr w11, [x22, #SDEF_IS_TUPLE_OFF]
    orr w9, w9, w10
    orr w9, w9, w11
    cbz w9, .Lii_no
    ldr w23, [x22, #SDEF_NFIELDS_OFF]
    ldr w25, [x22, #SDEF_VPAY_MASK_OFF]
    mov w24, #0
1:
    cmp w24, w23
    b.hs .Lii_yes
    ldr w9, [x22, #SDEF_IS_ENUM_OFF]
    cbz w9, 2f
    lsr w10, w25, w24
    tbz w10, #0, 3f             // skip unit variant
2:
    add x4, x22, #SDEF_FIELDS_OFF
    lsl x5, x24, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]
    tbnz w0, #13, 3f            // already TY_CONST
    sub w1, w21, #1
    bl .Lis_inherently_immutable_rec
    cbz w0, .Lii_no
3:
    add w24, w24, #1
    b 1b
.Lii_yes:
    mov w0, #1
    b .Lii_ret
.Lii_no:
    mov w0, #0
.Lii_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Check if type w0 is safe to share/copy without moving (TY_CONST or inherently immutable).
// TY_TASK (bit 14) is single-owner unless impossible; always non-shareable.
.Lis_shareable:
    tbnz w0, #14, 1f
    tbnz w0, #13, 2f
    b .Lis_inherently_immutable
1:
    mov w0, #0
    ret
2:
    mov w0, #1
    ret

// Propagate TY_CONST from container type w1 onto inner type w0.
// Only non-inherently-immutable reference types get TY_CONST (scalars, Vec3,
// chan, atomic_i64, Task, and already-const types stay unchanged).
.Lpropagate_const:
    tbz w1, #13, 9f
    tbnz w0, #13, 9f
    tbnz w0, #14, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lis_inherently_immutable
    cbnz w0, 1f
    orr w0, w20, #TY_CONST
    b 2f
1:
    mov w0, w20
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret

// =========================================================================
// Postfix: .field, [idx]
// =========================================================================
.Lparse_postfix:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    ldr x23, [x19, #COMP_POS]    // start_pos
    mov x24, #0
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    mov x24, x0                 // start_tok
1:
    bl .Lparse_primary
    mov w20, w0                 // cur_ty
    mov w21, w1                 // is_fmul
    mov w9, #-1
    cbz x24, 2f
    ldr x10, [x19, #COMP_POS]
    add x11, x23, #1
    cmp x10, x11
    b.ne 2f
    mov x0, x24
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    mov w9, #-1
    cbz x0, 2f
    ldr w9, [x0, #LOC_SLOT_OFF]
2:
    mov w23, w9                 // recv_slot (-1 if not bare local)
    b .Lpf_loop

// Continue postfix chain (.field / [idx]) on an already-evaluated value in x0/d0 (w0 = cur_ty)
.Lparse_postfix_cont:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov w20, w0
    mov w21, #0
    mov w23, #-1
.Lpf_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_DOT
    b.eq .Lpf_dot
    cmp w0, #TOK_LBRACKET
    b.eq 99f
    cmp w0, #TOK_KW_AS
    b.eq .Lpf_as
    cmp w0, #TOK_KW_IS
    b.eq .Lpf_is
    cmp w0, #TOK_QUESTION
    b.eq .Lpf_try
    cmp w0, #TOK_LPAREN
    b.eq .Lpf_call_delegate
.Lpf_done:
    mov w0, w20
    mov w1, w21
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
99:
    mov w23, #-1
    b .Lpf_index
.Lpf_try:
    bl .Ladvance                // consume '?'
    mov w0, w20
    bl .Lemit_try_op
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_call_delegate:
    bic w9, w20, #TY_CONST
    tbnz w9, #15, .Lpf_done
    tbnz w9, #14, .Lpf_done
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lpf_done
    sub w10, w9, #TY_STRUCT_BASE
    ldr x11, [x19, #COMP_NSTRUCTS]
    cmp x10, x11
    b.hs .Lpf_done
    add x12, x19, #COMP_STRUCTS_OFF
    lsl x13, x10, #11
    add x12, x12, x13
    ldr w14, [x12, #SDEF_IS_DELEGATE_OFF]
    cbz w14, .Lpf_done
    bl .Ladvance                // consume '('
    mov w0, w20
    bl .Lcompile_delegate_call
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_as:
    mov w0, w20
    mov w1, #0
    b 1f
.Lpf_is:
    mov w0, w20
    mov w1, #2
1:
    bl .Lcompile_dyn_as
    mov w20, w0
    mov w21, #0
    mov w23, #-1
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpf_done
    b .Lpf_loop
.Lpf_dot:
    mov w24, w23                // save recv_slot for UFCS check
    mov w23, #-1
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    tbnz w20, #15, .Lpf_err
    mov w21, #0
    bl .Ladvance                // consume '.'
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.eq .Lpf_tuple_idx
    bl .Lcur_tok
    mov x22, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne .Lpf_field_read
    bl .Ladvance                // consume '('
    mov x0, x22
    mov w1, w20
    mov w2, w24
    bl .Lparse_ufcs_call
    mov w20, w0
    b .Lpf_loop
.Lpf_tuple_idx:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lpf_err
    bl .Lcur_tok
    ldr x22, [x0, #TOK_VAL_OFF] // idx
    bic w9, w20, #TY_CONST
    sub w0, w9, #TY_STRUCT_BASE
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x0, #11
    add x2, x2, x3
    ldr w9, [x2, #SDEF_IS_TUPLE_OFF]
    cbz w9, .Lpf_err
    ldr w9, [x2, #SDEF_NFIELDS_OFF]
    cmp x22, x9
    b.hs .Lpf_err
    add x4, x2, #SDEF_FIELDS_OFF
    lsl x5, x22, #5
    add x4, x4, x5
    ldr w0, [x4, #SFLD_TY_OFF]  // elem ty
    mov w1, w20
    bl .Lpropagate_const
    mov w20, w0
    bl .Ladvance                // consume int idx
    b .Lpf_load_idx
.Lpf_field_read:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lpf_range_field
    cmp w9, #TY_STRUCT_BASE
    b.lt .Lpf_err
    sub w0, w9, #TY_STRUCT_BASE
    uxtw x0, w0
    mov x1, x22
    bl .Lfind_struct_field      // x0 = field_idx, w1 = field_ty
    cmp x0, #0
    b.lt .Lpf_field_err
    mov w22, w0                 // field_idx
    mov w0, w1
    mov w1, w20
    bl .Lpropagate_const
    mov w20, w0                 // new ty
    b .Lpf_load_idx
.Lpf_range_field:
    mov x0, x22
    adrp x1, .Ls_start@PAGE
    add x1, x1, .Ls_start@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 1f
    mov w22, #0
    b 3f
1:
    mov x0, x22
    adrp x1, .Ls_end@PAGE
    add x1, x1, .Ls_end@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 2f
    mov w22, #1
    b 3f
2:
    mov x0, x22
    adrp x1, .Ls_step@PAGE
    add x1, x1, .Ls_step@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 21f
    RUSH_ERR ERR_FIELD
    b .Lpf_done
21:
    mov w22, #2
3:
    mov w20, #TY_INT
    b .Lpf_load_idx
.Lpf_load_idx:
    cmp w20, #TY_FLOAT
    b.eq 1f
    // ldr x0, [x0, #(idx*8)] = 0xF9400000 | (idx << 10)
    movz w0, #0xF940, lsl #16
    orr w0, w0, w22, lsl #10
    bl .Lemit
    b .Lpf_loop
1:
    // ldr d0, [x0, #(idx*8)] = 0xFD400000 | (idx << 10)
    movz w0, #0xFD40, lsl #16
    orr w0, w0, w22, lsl #10
    bl .Lemit
    b .Lpf_loop

.Lpf_index:
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    and w9, w20, #TY_CONST
    str w9, [sp, #40]
    bic w20, w20, #TY_CONST
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    cmp w20, #TY_F32_BUF
    b.eq 1f
    sub w1, w20, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpf_err
1:
    cmp w20, #TY_ATOMIC_I64
    b.eq .Lpf_err
    cmp w20, #TY_RANGE
    b.eq .Lpf_err
    tbnz w20, #15, .Lpf_idx_builtin
    tbnz w20, #14, .Lpf_idx_builtin
    cmp w20, #TY_STRUCT_BASE
    b.lo .Lpf_idx_builtin
    ldr w9, [sp, #40]
    orr w0, w20, w9
    bl .Lcompile_op_index_get
    mov w20, w0
    b .Lpf_loop

// Read-only lookahead starting right after '[': returns w0 = 1 if '..' or '..=' occurs at depth 0 before ']'
.Lhas_dotdot_in_brackets:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #0                 // delta
    mov w21, #0                 // depth
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, 8f
    ldr w2, [x0, #TOK_KIND_OFF]
    cbz w2, 8f
    cbnz w21, 2f
    cmp w2, #TOK_RBRACKET
    b.eq 8f
    cmp w2, #TOK_DOTDOT
    b.eq 9f
    cmp w2, #TOK_DOTDOT_EQ
    b.eq 9f
2:
    cmp w2, #TOK_LBRACKET
    b.eq 3f
    cmp w2, #TOK_LPAREN
    b.eq 3f
    cmp w2, #TOK_LBRACE
    b.eq 3f
    cmp w2, #TOK_RBRACKET
    b.eq 4f
    cmp w2, #TOK_RPAREN
    b.eq 4f
    cmp w2, #TOK_RBRACE
    b.eq 4f
    b 5f
3:
    add w21, w21, #1
    b 5f
4:
    sub w21, w21, #1
5:
    add w20, w20, #1
    b 1b
8:
    mov w0, #0
    b 10f
9:
    mov w0, #1
10:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lpf_idx_builtin:
    mov w21, #0
    bl .Ladvance                // consume '['
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lpf_idx_slow
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lpf_idx_slow
    cmp w0, #TOK_CARET
    b.ne 100f
    bl .Lhas_dotdot_in_brackets
    cbnz w0, .Lpf_idx_slow
    // Single from-end index [^k]
    mov w0, #TY_INT
    bl .Lemit_push              // push container ptr
    bl .Ladvance                // consume '^'
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpf_idx_type_err
    cmp w0, #TY_FLOAT
    b.ne 101f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
101:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0 (k)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16 (container)
    bl .Lemit
    cmp w20, #TY_STR
    b.ne 102f
    // str[^k]: ldr x3, [x1, #0]; add x1, x1, #8; sub x2, x3, x2; ...
    movz w0, #0xF940, lsl #16
    movk w0, #0x0023            // ldr x3, [x1, #0]
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x2021            // add x1, x1, #8
    bl .Lemit
    movz w0, #0xCB02, lsl #16
    movk w0, #0x0062            // sub x2, x3, x2
    bl .Lemit
    b .Lpf_idx_str_load
102:
    movz w0, #0xA940, lsl #16
    movk w0, #0x0C21            // ldp x1, x3, [x1]
    bl .Lemit
    movz w0, #0xCB02, lsl #16
    movk w0, #0x0062            // sub x2, x3, x2
    bl .Lemit
    b .Lpf_idx_chk
100:
    cmp w20, #TY_STR
    b.eq .Lpf_idx_slow
    // Zero-push fast path for buf[local] or buf[imm16] (x0 = buf already live!)
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpf_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_RBRACKET
    b.ne .Lpf_idx_slow
    mov w0, #0
    bl .Lpeek_at
    cbz x0, .Lpf_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.eq .Lpf_idx_try_loc
    cmp w1, #TOK_INT
    b.ne .Lpf_idx_slow
    ldr x22, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x22, x1
    b.hi .Lpf_idx_slow
    bl .Ladvance                // consume int
    bl .Ladvance                // consume ']'
    movz w0, #0xA940, lsl #16
    movk w0, #0x0C01            // ldp x1, x3, [x0]
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002            // movz x2, #imm16
    orr w0, w0, w22, lsl #5
    bl .Lemit
    b .Lpf_idx_chk
.Lpf_idx_try_loc:
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lpf_idx_slow
    cbnz w2, .Lpf_idx_slow
    mov w22, w0                 // idx slot
    bl .Ladvance                // consume ident
    bl .Ladvance                // consume ']'
    movz w0, #0xA940, lsl #16
    movk w0, #0x0C01            // ldp x1, x3, [x0]
    bl .Lemit
    mov w0, w22
    mov w1, #2
    bl .Lemit_load_local_reg    // ldur x2, [x29, #-off]
    b .Lpf_idx_chk

.Lpf_idx_slow:
    mov w0, #TY_INT
    bl .Lemit_push              // push container ptr
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lpf_slice_range
    cmp w9, #TY_FLOAT
    b.hi .Lpf_idx_type_err
    cmp w0, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
2:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    // x2 = idx, x1 = container
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    cmp w20, #TY_STR
    b.ne 21f
    movz w0, #0xF940, lsl #16
    movk w0, #0x0023            // ldr x3, [x1, #0]
    bl .Lemit
    movz w0, #0x9100, lsl #16
    movk w0, #0x2021            // add x1, x1, #8
    bl .Lemit
.Lpf_idx_str_load:
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    movz w0, #0xEB03, lsl #16
    movk w0, #0x005F            // cmp x2, x3
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x0042            // b.hs +8
    bl .Lemit
    movz w0, #0x3862, lsl #16
    movk w0, #0x6820            // ldrb w0, [x1, x2]
    bl .Lemit
    mov w20, #TY_INT
    mov w21, #0
    b .Lpf_loop
21:
    // ldp x1, x3, [x1] (x1 = data, x3 = len)
    movz w0, #0xA940, lsl #16
    movk w0, #0x0C21
    bl .Lemit
.Lpf_idx_chk:
    tbz w20, #15, 1f
    and w9, w20, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 3f
    movz w0, #0xf85f, lsl #16
    movk w0, #0x8020            // ldur x0, [x1,#-8], initial reference
    b 4f
1:
    cmp w20, #TY_F64_BUF
    b.eq 3f
    cmp w20, #TY_F32_BUF
    b.eq 3f
    movz w0, #0xD280, lsl #16
    b 4f
3:
    tbz w20, #15, 31f
    movz w0, #0xfc5f, lsl #16
    movk w0, #0x8020            // ldur d0, [x1,#-8], initial float element
    b 4f
31:
    movz w0, #0x9E67, lsl #16
    movk w0, #0x03E0            // fmov d0, xzr
4:
    bl .Lemit
    movz w0, #0xEB03, lsl #16
    movk w0, #0x005F            // cmp x2, x3
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x0042            // b.hs +8 (skip 1 load on OOB)
    cmp w20, #TY_F32_BUF
    b.ne 40f
    movz w0, #0x5400, lsl #16
    movk w0, #0x0062            // b.hs +12 (skip ldr s0 + fcvt on OOB)
40:
    bl .Lemit
    cmp w20, #TY_F64_BUF
    b.eq 5f
    cmp w20, #TY_F32_BUF
    b.eq 51f
    cmp w20, #TY_U8_BUF
    b.eq 6f
    tbz w20, #15, 41f
    and w9, w20, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 5f
41:
    // ldr x0, [x1, x2, lsl #3] = 0xF8627820
    movz w0, #0xF862, lsl #16
    movk w0, #0x7820
    bl .Lemit
    tbz w20, #15, 7f
    and w0, w20, #32767
    ldr w1, [sp, #40]
    bl .Lpropagate_const
    mov w20, w0
    b .Lpf_loop
7:
    mov w20, #TY_INT
    b .Lpf_loop
5:
    // ldr d0, [x1, x2, lsl #3] = 0xFC627820
    movz w0, #0xFC62, lsl #16
    movk w0, #0x7820
    bl .Lemit
    mov w20, #TY_FLOAT
    b .Lpf_loop
51:
    // ldr s0, [x1, x2, lsl #2] = 0xBC627820; fcvt d0, s0 = 0x1E22C000
    movz w0, #0xBC62, lsl #16
    movk w0, #0x7820
    bl .Lemit
    movz w0, #0x1E22, lsl #16
    movk w0, #0xC000
    bl .Lemit
    mov w20, #TY_FLOAT
    b .Lpf_loop
6:
    // ldrb w0, [x1, x2] = 0x38626820
    movz w0, #0x3862, lsl #16
    movk w0, #0x6820
    bl .Lemit
    mov w20, #TY_INT
    b .Lpf_loop
.Lpf_field_err:
    ldr x0, [x19, #COMP_ERR]
    cbnz x0, 1f
    ldr x9, [x19, #COMP_TOKS]
    cmp x22, x9
    b.lo .Lpf_err
    sub x0, x22, x9
    lsr x0, x0, #5
    add x0, x0, #1
    str x0, [x19, #COMP_ERR]
    mov x0, #ERR_FIELD
    str x0, [x19, #COMP_ERR_CODE]
1:
    mov x0, #-1
    b .Lpf_done
.Lpf_err:
    mov x0, #-1
    RUSH_ERR ERR_FIELD
    // Stop at the first invalid postfix, even if '[' is still current.
    b .Lpf_done
.Lpf_idx_type_err:
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpf_done

.Lpf_slice_range:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (range)
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (container)
    bl .Lemit
    cmp w20, #TY_STR
    b.eq 1f
    tbnz w20, #15, 2f
    cmp w20, #TY_F32_BUF
    b.eq 3f
    sub w1, w20, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpf_idx_type_err
3:
    adrp x0, _rush_jit_buf_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_buf_slice_range@GOTPAGEOFF]
    bl .Lemit_local_call
    ldr w9, [sp, #40]
    orr w20, w20, w9
    mov w21, #0
    b .Lpf_loop
1:
    adrp x0, _rush_jit_str_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_str_slice_range@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .Lpf_loop
2:
    adrp x0, _rush_jit_arr_slice_range@GOTPAGE
    ldr x0, [x0, _rush_jit_arr_slice_range@GOTPAGEOFF]
    bl .Lemit_local_call
    ldr w9, [sp, #40]
    orr w20, w20, w9
    mov w21, #0
    b .Lpf_loop

// =========================================================================
// Unary: -, !, await
// =========================================================================
#include "vector_ops.inc"
#include "impl.inc"
#include "traits.inc"
#include "lambda.inc"

.Lparse_unary:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]

    bl .Lpeek_kind
    cmp w0, #TOK_MINUS
    b.ne 1f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lemit_auto_await
    mov w20, w0
    cmp w20, #TY_FLOAT
    b.eq 11f
    cbz w20, 9f
    mov w0, w20
    bl .Ltry_op_unary
    cbnz w1, .Lu_op_done
    ldr x9, [x19, #COMP_MODULES]
    cbnz x9, 12f
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
12:
    mov w0, #5
    bl .Lvector_op
.Lu_op_done:
    mov w1, #0
    b .Lu_done
9:
    // neg x0, x0 = 0xCB0003E0
    movz w0, #0xCB00, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    mov w0, w20
    mov w1, #0
    b .Lu_done
11:
    // fneg d0, d0 = 0x1E614000
    movz w0, #0x1E61, lsl #16
    movk w0, #0x4000
    bl .Lemit
    mov w0, #TY_FLOAT
    mov w1, #0
    b .Lu_done
1:
    cmp w0, #TOK_BANG
    b.ne 15f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lcoerce_bool_x0
    // cmp x0, #0; cset x0, eq (0x9A9F17E0)
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
15:
    cmp w0, #TOK_TILDE
    b.ne 2f
    bl .Ladvance
    bl .Lparse_unary
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.eq 16f
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
16:
    movz w0, #0xAA20, lsl #16
    movk w0, #0x03E0            // mvn x0, x0
    bl .Lemit
    mov w0, #TY_INT
    mov w1, #0
    b .Lu_done
2:
    cmp w0, #TOK_KW_AWAIT
    b.ne 3f
    bl .Ladvance
    bl .Lparse_unary
    mov w20, w0
    tbz w20, #14, 22f
    adrp x0, _rush_jit_await@GOTPAGE
    ldr x0, [x0, _rush_jit_await@GOTPAGEOFF]
    bl .Lemit_call_abs
    bic w20, w20, #TY_TASK
    cmp w20, #TY_FLOAT
    b.ne 22f
    movz w0, #0x9E67, lsl #16   // fmov d0, x0
    bl .Lemit
22:
    mov w0, w20
    mov w1, #0
    b .Lu_done
3:
    bl .Lparse_postfix
.Lu_done:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// =========================================================================
// Unified Pipe Operator: | await | .field | [idx] | fn(...) | int | float
// =========================================================================
#include "pipe.inc"

// =========================================================================
// Binary Ops: *, /, %, +, -, cmp, eq, &&, ||, =
// Each returns w0 = ty, w1 = 1 iff last op was float mul (for FMA fusion)
// =========================================================================
.Lparse_mul:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_unary
    mov w20, w0                 // lhs_ty
    mov w21, w1                 // is_fmul
.Lm_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_STAR
    b.eq .Lm_star
    cmp w0, #TOK_SLASH
    b.eq .Lm_slash
    cmp w0, #TOK_PERCENT
    b.eq .Lm_pct
    mov w0, w20
    mov w1, w21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lm_star:
    mov w2, #0
    // Fast-path: TY_INT * TOK_INT (no stack spill)
    cmp w20, #TY_INT
    b.ne .Lm_bin
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lm_star_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lm_star_slow
    ldr x4, [x0, #TOK_VAL_OFF]
    stp x4, xzr, [sp, #-16]!
    mov w0, #2
    bl .Lpeek_at
    ldp x4, xzr, [sp], #16
    cbz x0, 1f
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_PIPE
    b.eq .Lm_star_slow
1:
    stp x4, xzr, [sp, #-16]!
    bl .Ladvance                // '*'
    bl .Ladvance                // TOK_INT
    ldp x4, xzr, [sp], #16
    cmp x4, #0
    b.ne 101f
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    b 12f
101:
    cmp x4, #1
    b.eq 12f
    cmp x4, #2
    b.ne 102f
    movz w0, #0x8B00, lsl #16   // add x0, x0, x0
    bl .Lemit
    b 12f
102:
    cmp x4, #3
    b.ne 103f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0400            // add x0, x0, x0, lsl #1
    bl .Lemit
    b 12f
103:
    cmp x4, #5
    b.ne 104f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0800            // add x0, x0, x0, lsl #2
    bl .Lemit
    b 12f
104:
    cmp x4, #9
    b.ne 105f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0C00            // add x0, x0, x0, lsl #3
    bl .Lemit
    b 12f
105:
    cmp x4, #0
    b.le 11f
    sub x5, x4, #1
    tst x4, x5
    b.ne 11f
    rbit x5, x4
    clz x5, x5                  // shift k in [2..62]
    mov w3, #64
    sub w3, w3, w5
    sub w4, w3, #1
    movz w0, #0xD340, lsl #16   // lsl x0, x0, #k (ubfm)
    orr w0, w0, w3, lsl #16
    orr w0, w0, w4, lsl #10
    bl .Lemit
    b 12f
11:
    stp x4, xzr, [sp, #-16]!
    bl .Lemit_mov_x1_x0
    ldp x1, xzr, [sp], #16
    mov w0, #0
    bl .Lemit_mov64
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C20            // mul x0, x1, x0
    bl .Lemit
12:
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
.Lm_star_slow:
    mov w2, #0
    b .Lm_bin
.Lm_slash:
    mov w2, #1
    b .Lm_bin
.Lm_pct:
    mov w2, #2
.Lm_bin:
    stp x2, xzr, [sp, #-32]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    ldr x9, [x19, #COMP_POS]
    str x9, [sp, #16]
    bl .Lparse_unary
    bl .Lemit_auto_await
    mov w21, w0                 // rhs_ty
    ldr x10, [sp, #16]
    mov x11, #0                 // 1 if RHS is a single non-zero TOK_INT literal
    ldr x9, [x19, #COMP_POS]
    add x12, x10, #1
    cmp x9, x12
    b.ne 0f
    ldr x9, [x19, #COMP_TOKS]
    add x9, x9, x10, lsl #5
    ldr w12, [x9, #TOK_KIND_OFF]
    cmp w12, #TOK_INT
    b.ne 0f
    ldr x12, [x9, #TOK_VAL_OFF]
    cmp x12, #0
    cset x11, ne
0:
    ldp x2, x20, [sp], #32      // w2=op, w20=lhs_ty

    orr w9, w20, w21
    cmp w9, #TY_FLOAT
    b.ls 9f
    cbnz w2, 8f
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .La_loop
8:
    stp x2, xzr, [sp, #-16]!
    add w0, w2, #2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_binary
    ldp x2, xzr, [sp], #16
    cbnz w1, 91f
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 92f
    add w0, w2, #2
    bl .Lvector_op
91:
    mov w20, w0
    mov w21, #0
    b .Lm_loop
92:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 920f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
920:
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
9:
    // If either side is float (and not modulo), promote to f64
    cmp w2, #2
    b.eq .Lm_int_only
    cmp w20, #TY_FLOAT
    b.eq .Lm_flt
    cmp w21, #TY_FLOAT
    b.eq .Lm_flt
.Lm_int_only:
    // ldr x1, [sp], #16 = 0xF84107E1
    stp x2, x11, [sp, #-16]!
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    ldp x2, x11, [sp], #16
    cbnz w2, 1f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C20            // mul x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
// Emit runtime trap if integer divisor in x0 is 0 (preserves all registers on non-zero fast path).
.Lemit_div_zero_check:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lcur_word
    mov x20, x0                 // patch word index
    movz w0, #0xB500, lsl #16   // cbnz x0, #0 placeholder
    bl .Lemit
    adrp x0, _rush_asm_div_zero@GOTPAGE
    ldr x0, [x0, _rush_asm_div_zero@GOTPAGEOFF]
    bl .Lemit_local_call
    bl .Lcur_word
    sub x1, x0, x20             // delta in words
    movz w0, #0xB500, lsl #16
    orr w0, w0, w1, lsl #5
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x20, lsl #2]
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

1:
    cmp w2, #1
    b.ne 2f
    cbnz x11, 10f
    bl .Lemit_div_zero_check
10:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C20            // sdiv x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop
2:
    // mod: sdiv x9, x1, x0; msub x0, x9, x0, x1
    cbnz x11, 20f
    bl .Lemit_div_zero_check
20:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C29
    bl .Lemit
    movz w0, #0x9B00, lsl #16
    movk w0, #0x8520
    bl .Lemit
    mov w20, #TY_INT
    mov w21, #0
    b .Lm_loop

.Lm_flt:
    // Promote rhs if int, pop lhs to d1 (or pop x1 + scvtf d1, x1)
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    movz w0, #0x9E62, lsl #16
    movk w0, #0x0021            // scvtf d1, x1
    bl .Lemit
    b 4f
3:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1            // ldr d1, [sp], #16
    bl .Lemit
4:
    ldp x2, xzr, [sp], #16
    cbnz w2, 5f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x0820            // fmul d0, d1, d0
    bl .Lemit
    mov w20, #TY_FLOAT
    mov w21, #1                 // is_fmul = 1!
    b .Lm_loop
5:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x1820            // fdiv d0, d1, d0
    bl .Lemit
    mov w20, #TY_FLOAT
    mov w21, #0
    b .Lm_loop

// Add / Sub with hardware FMA fusion (c + a*b -> fmadd d0, d1, d0, d2; c - a*b -> fmsub)
.Lparse_add:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_mul
    mov w20, w0                 // lhs_ty
.La_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_PLUS
    b.eq .La_plus
    cmp w0, #TOK_MINUS
    b.eq .La_minus
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.La_plus:
    mov w2, #0
    b .La_try_imm
.La_minus:
    mov w2, #1
.La_try_imm:
    cmp w20, #TY_INT
    b.ne .La_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .La_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .La_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .La_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .La_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .La_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .La_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .La_imm_slow
.La_imm_ok:
    bl .Ladvance                // op
    bl .Ladvance                // TOK_INT
    cmp x21, #4095
    b.hi .La_imm64
    ldp x2, xzr, [sp], #16
    cbnz w2, .La_imm_sub
    movz w0, #0x9100, lsl #16   // add x0, x0, #imm12
    b .La_imm_emit
.La_imm_sub:
    movz w0, #0xD100, lsl #16   // sub x0, x0, #imm12
.La_imm_emit:
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop
.La_imm64:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    mov w0, #0
    mov x1, x21
    bl .Lemit_mov64
    ldp x2, xzr, [sp], #16
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0020            // add x0, x1, x0
    movz w1, #0xCB00, lsl #16
    movk w1, #0x0020            // sub x0, x1, x0
    cbnz w2, 1f
    b 2f
1:
    mov w0, w1
2:
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop
.La_imm_slow:
    ldp x2, xzr, [sp], #16
.La_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_mul              // w0=rhs_ty, w1=rhs_is_fmul
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16      // w2=op, w20=lhs_ty

    orr w9, w20, w21
    cmp w9, #TY_FLOAT
    b.ls 9f
    cbnz w2, 8f
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 8f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w20, #TY_STR
    mov w21, #0
    b .La_loop
8:
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_binary
    ldp x2, xzr, [sp], #16
    cbnz w1, 91f
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 92f
    mov w0, w2
    bl .Lvector_op
91:
    mov w20, w0
    mov w21, #0
    b .La_loop
92:
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 920f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
920:
    mov w20, #TY_INT
    mov w21, #0
    b .La_loop
9:
    // Check FMA fusion: lhs_ty==FLOAT && rhs_ty==FLOAT && w1==1 && last_insn==0x1E600820
    cmp w1, #1
    b.ne .La_nofma
    cmp w20, #TY_FLOAT
    b.ne .La_nofma
    cmp w21, #TY_FLOAT
    b.ne .La_nofma
    stp x2, xzr, [sp, #-16]!
    bl .Llast_insn
    movz w3, #0x1E60, lsl #16
    movk w3, #0x0820
    cmp w0, w3
    b.ne .La_pop_nofma
    // FUSE!
    bl .Lunemit_one
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E2            // ldr d2, [sp], #16
    bl .Lemit
    ldp x2, xzr, [sp], #16
    cbnz w2, 1f
    movz w0, #0x1F40, lsl #16
    movk w0, #0x0820            // fmadd d0, d1, d0, d2
    bl .Lemit
    mov w20, #TY_FLOAT
    b .La_loop
1:
    movz w0, #0x1F40, lsl #16
    movk w0, #0x8820            // fmsub d0, d1, d0, d2
    bl .Lemit
    mov w20, #TY_FLOAT
    b .La_loop

.La_pop_nofma:
    ldp x2, xzr, [sp], #16
.La_nofma:
    cmp w20, #TY_FLOAT
    b.eq .La_flt
    cmp w21, #TY_FLOAT
    b.eq .La_flt
    stp x2, xzr, [sp, #-16]!
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    ldp x2, xzr, [sp], #16
    cbnz w2, 2f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0020            // add x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop
2:
    movz w0, #0xCB00, lsl #16
    movk w0, #0x0020            // sub x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    b .La_loop

.La_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 3f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E62, lsl #16
    movk w0, #0x0021
    bl .Lemit
    b 4f
3:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
4:
    ldp x2, xzr, [sp], #16
    cbnz w2, 5f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2820            // fadd d0, d1, d0
    bl .Lemit
    mov w20, #TY_FLOAT
    b .La_loop
5:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x3820            // fsub d0, d1, d0
    bl .Lemit
    mov w20, #TY_FLOAT
    b .La_loop

// Ranges: a..b, a..=b, a.., ..b, ..=b, .., ^a..^b
.Lis_range_end_stop:
    cmp w0, #TOK_RBRACKET
    b.eq 1f
    cmp w0, #TOK_RPAREN
    b.eq 1f
    cmp w0, #TOK_COMMA
    b.eq 1f
    cmp w0, #TOK_SEMI
    b.eq 1f
    cmp w0, #TOK_NEWLINE
    b.eq 1f
    cmp w0, #TOK_RBRACE
    b.eq 1f
    cmp w0, #TOK_LBRACE
    b.eq 1f
    cmp w0, #TOK_PIPE
    b.eq 1f
    cbz w0, 1f
    cmp w0, #TOK_COLON
    b.eq 1f
    cmp w0, #TOK_FAT_ARROW
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

.Lparse_range:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq .Lpr_open_start
    cmp w0, #TOK_DOTDOT_EQ
    b.eq .Lpr_open_start_incl
    cmp w0, #TOK_CARET
    b.eq .Lpr_from_end_start

    bl .Lparse_shift
    mov w20, w0
    mov w21, w1                 // is_fmul
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 2f
    mov w0, w20
    mov w1, w21
    b .Lpr_done
1:
    mov w21, #0
    b 3f
2:
    mov w21, #RNG_INCL_BIT
3:
    mov w0, w20
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 4f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
4:
    mov w0, #TY_INT
    bl .Lemit_push
    bl .Ladvance
    mov w20, w21
    b .Lpr_parse_end

.Lpr_from_end_start:
    bl .Ladvance                // consume '^'
    bl .Lparse_shift
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
1:
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 2f
    cmp w0, #TOK_DOTDOT_EQ
    b.ne .Lpr_syn_err
    mov w20, #(RNG_FROM_END_START | RNG_INCL_BIT)
    b 3f
2:
    mov w20, #RNG_FROM_END_START
3:
    mov w0, #TY_INT
    bl .Lemit_push
    bl .Ladvance
    b .Lpr_parse_end

.Lpr_open_start_incl:
    mov w20, #RNG_OPEN_START
    orr w20, w20, #RNG_INCL_BIT
    b 1f
.Lpr_open_start:
    mov w20, #RNG_OPEN_START
1:
    bl .Ladvance
.Lpr_parse_end:
    bl .Lpeek_kind
    bl .Lis_range_end_stop
    cbnz w0, 10f
    bl .Lcur_tok
    cbz x0, .Lpr_has_end
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbz x9, .Lpr_has_end
    // Newline ended the line right after '..' / '..=': reject '..=' on that '..=' token
    tbz w20, #0, 10f
    ldr x9, [x19, #COMP_POS]
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
    b .Lpr_syn_err
10:
    tbnz w20, #0, .Lpr_syn_err
    orr w20, w20, #RNG_OPEN_END
    movz w0, #0xD280, lsl #16   // mov x0, #0
    tbnz w20, #3, 1f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (start)
1:
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0001            // mov x1, #0
    bl .Lemit
    b .Lpr_call_new

.Lpr_has_end:
    bl .Lpeek_kind
    cmp w0, #TOK_CARET
    b.ne 1f
    orr w20, w20, #RNG_FROM_END_END
    bl .Ladvance
1:
    bl .Lparse_shift
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpr_type_err
    cmp w0, #TY_FLOAT
    b.ne 2f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
2:
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0 (end)
    bl .Lemit
    movz w0, #0xD280, lsl #16   // mov x0, #0
    tbnz w20, #3, 3f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (start)
3:
    bl .Lemit
.Lpr_call_new:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0022            // mov x2, #1
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x0003            // mov x3, #flags
    orr w0, w0, w20, lsl #5
    bl .Lemit
    adrp x0, _rush_jit_range_new@GOTPAGE
    ldr x0, [x0, _rush_jit_range_new@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_RANGE
    mov w1, #0
    b .Lpr_done
.Lpr_syn_err:
    RUSH_ERR ERR_SYNTAX
    mov w0, #TY_INT
    mov w1, #0
    b .Lpr_done
.Lpr_type_err:
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    mov w1, #0
.Lpr_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Bitwise shifts: <<, >> (int64)
.Lparse_shift:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_add
    mov w20, w0
.Lsh_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_SHL
    b.eq 1f
    cmp w0, #TOK_SHR
    b.eq 2f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b 3f
2:
    mov w2, #1
3:
    // Fast-path: TY_INT << / >> TOK_INT (0..63) without stack push/pop
    cmp w20, #TY_INT
    b.ne .Lsh_slow
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lsh_pop_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lsh_pop_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    cmp x21, #63
    b.hi .Lsh_pop_slow
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lsh_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_SLASH
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PERCENT
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PLUS
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_MINUS
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_PIPE
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_DOT
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_LPAREN
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_LBRACKET
    b.eq .Lsh_pop_slow
    cmp w3, #TOK_QUESTION
    b.eq .Lsh_pop_slow
.Lsh_imm_ok:
    bl .Ladvance                // '<<' / '>>'
    bl .Ladvance                // TOK_INT
    ldp x2, xzr, [sp], #16
    cbz x21, 81f
    cbnz w2, .Lsh_imm_shr
    mov w3, #64
    sub w3, w3, w21             // immr = 64 - shift
    sub w4, w3, #1              // imms = 63 - shift
    movz w0, #0xD340, lsl #16   // lsl x0, x0, #shift (ubfm)
    orr w0, w0, w3, lsl #16
    orr w0, w0, w4, lsl #10
    b .Lsh_imm_emit
.Lsh_imm_shr:
    movz w0, #0x9340, lsl #16
    movk w0, #0xFC00            // asr x0, x0, #shift (sbfm)
    orr w0, w0, w21, lsl #16
.Lsh_imm_emit:
    bl .Lemit
81:
    mov w20, #TY_INT
    b .Lsh_loop
.Lsh_pop_slow:
    ldp x2, xzr, [sp], #16
.Lsh_slow:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_pipe
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    cmp w21, #TY_FLOAT
    b.ne 4f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
4:
    cmp w20, #TY_FLOAT
    b.eq 5f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    bl .Lemit
    b 6f
5:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E78, lsl #16
    movk w0, #0x0021            // fcvtzs x1, d1
    bl .Lemit
6:
    ldp x2, xzr, [sp], #16
    cbnz w2, 7f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2020            // lsl x0, x1, x0
    b 8f
7:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2820            // asr x0, x1, x0
8:
    bl .Lemit
    mov w20, #TY_INT
    b .Lsh_loop

// Comparisons: <, <=, >, >=, ==, != (helper takes w2=is_eq_level)
.Lparse_cmp:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_pipe
    mov w20, w0
.Lc_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.eq 1f
    cmp w0, #TOK_LE
    b.eq 2f
    cmp w0, #TOK_GT
    b.eq 3f
    cmp w0, #TOK_GE
    b.eq 4f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b .Lc_try_imm
2:
    mov w2, #1
    b .Lc_try_imm
3:
    mov w2, #2
    b .Lc_try_imm
4:
    mov w2, #3
.Lc_try_imm:
    cmp w20, #TY_INT
    b.ne .Lc_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lc_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Lc_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lc_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PLUS
    b.eq .Lc_imm_slow
    cmp w3, #TOK_MINUS
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SHL
    b.eq .Lc_imm_slow
    cmp w3, #TOK_SHR
    b.eq .Lc_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .Lc_imm_slow
    cmp w3, #TOK_DOTDOT
    b.eq .Lc_imm_slow
    cmp w3, #TOK_DOTDOT_EQ
    b.eq .Lc_imm_slow
.Lc_imm_ok:
    bl .Ladvance
    bl .Ladvance
    cmp x21, #4095
    b.hi .Lc_imm64
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #imm12
    orr w0, w0, w21, lsl #10
    bl .Lemit
    b .Lc_imm_set
.Lc_imm64:
    bl .Lemit_mov_x1_x0
    mov w0, #0
    mov x1, x21
    bl .Lemit_mov64
    movz w0, #0xEB00, lsl #16
    movk w0, #0x003F            // cmp x1, x0
    bl .Lemit
.Lc_imm_set:
    ldp x2, xzr, [sp], #16
    cmp w2, #0
    b.ne 30f
    mov w3, #0xA
    b 39f
30: cmp w2, #1
    b.ne 31f
    mov w3, #0xC
    b 39f
31: cmp w2, #2
    b.ne 32f
    mov w3, #0xD
    b 39f
32: mov w3, #0xB
39:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w20, #TY_INT
    b .Lc_loop
.Lc_imm_slow:
    ldp x2, xzr, [sp], #16
.Lc_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_pipe
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_cmp
    ldp x2, xzr, [sp], #16
    cbz w1, 9f
    cmp w1, #0
    b.gt 91f
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, 91f
    add w9, w20, #1
    str x9, [x19, #COMP_ERR_EXP_TY]
    add w9, w21, #1
    str x9, [x19, #COMP_ERR_ACT_TY]
    RUSH_ERR ERR_TYPE_MISMATCH
91:
    mov w20, #TY_INT
    b .Lc_loop
9:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    stp x2, xzr, [sp, #-16]!
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_asm_str_eq@GOTPAGE
    ldr x0, [x0, _rush_asm_str_eq@GOTPAGEOFF]
    bl .Lemit_local_call
    ldp x2, xzr, [sp], #16
    cbz w2, 91f
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
91:
    mov w20, #TY_INT
    b .Le_loop
90:
    cmp w20, #TY_FLOAT
    b.eq .Lc_flt
    cmp w21, #TY_FLOAT
    b.eq .Lc_flt
    stp x2, xzr, [sp, #-16]!
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0xEB00, lsl #16
    movk w0, #0x003F            // cmp x1, x0
    bl .Lemit
    ldp x2, xzr, [sp], #16
    // Map w2 (0..3) -> inv_cond: 0->0xA, 1->0xC, 2->0xD, 3->0xB
    cmp w2, #0
    b.ne 10f
    mov w3, #0xA
    b 19f
10:
    cmp w2, #1
    b.ne 11f
    mov w3, #0xC
    b 19f
11:
    cmp w2, #2
    b.ne 12f
    mov w3, #0xD
    b 19f
12:
    mov w3, #0xB
19:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w20, #TY_INT
    b .Lc_loop

.Lc_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 20f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E62, lsl #16
    movk w0, #0x0021
    bl .Lemit
    b 21f
20:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
21:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2020            // fcmp d1, d0
    bl .Lemit
    ldp x2, xzr, [sp], #16
    cmp w2, #0
    b.ne 22f
    mov w3, #0x5
    b 29f
22:
    cmp w2, #1
    b.ne 23f
    mov w3, #0x8
    b 29f
23:
    cmp w2, #2
    b.ne 24f
    mov w3, #0xD
    b 29f
24:
    mov w3, #0xB
29:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w3, lsl #12
    bl .Lemit
    mov w20, #TY_INT
    b .Lc_loop

.Lparse_eq:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_cmp
    mov w20, w0
.Le_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_EQEQ
    b.eq 1f
    cmp w0, #TOK_NEQ
    b.eq 2f
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov w2, #0
    b .Le_try_imm
2:
    mov w2, #1
.Le_try_imm:
    cmp w20, #TY_INT
    b.ne .Le_bin
    stp x2, xzr, [sp, #-16]!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Le_imm_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_INT
    b.ne .Le_imm_slow
    ldr x21, [x0, #TOK_VAL_OFF]
    cmp x21, #4095
    b.hi .Le_imm_slow
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Le_imm_ok
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_STAR
    b.eq .Le_imm_slow
    cmp w3, #TOK_SLASH
    b.eq .Le_imm_slow
    cmp w3, #TOK_PERCENT
    b.eq .Le_imm_slow
    cmp w3, #TOK_PLUS
    b.eq .Le_imm_slow
    cmp w3, #TOK_MINUS
    b.eq .Le_imm_slow
    cmp w3, #TOK_LT
    b.eq .Le_imm_slow
    cmp w3, #TOK_LE
    b.eq .Le_imm_slow
    cmp w3, #TOK_GT
    b.eq .Le_imm_slow
    cmp w3, #TOK_GE
    b.eq .Le_imm_slow
    cmp w3, #TOK_SHL
    b.eq .Le_imm_slow
    cmp w3, #TOK_SHR
    b.eq .Le_imm_slow
    cmp w3, #TOK_PIPE
    b.eq .Le_imm_slow
.Le_imm_ok:
    bl .Ladvance
    bl .Ladvance
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #imm12
    orr w0, w0, w21, lsl #10
    bl .Lemit
    ldp x2, xzr, [sp], #16
.Le_emit_cset:
    cbnz w2, 43f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    b 44f
43:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // cset x0, ne
44:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop
.Le_imm_slow:
    // [sp] already holds w2 (0 for ==, 1 for !=); .Lpeek_at clobbers x1/x2!
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Le_pop_bin
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_IDENT
    b.ne .Le_pop_bin
    mov x21, x0
    mov w0, #2
    bl .Lpeek_at
    cbz x0, 41f
    ldr w0, [x0, #TOK_KIND_OFF]
    mov w1, #0
    bl .Lis_rhs_cont_tok
    cbnz w0, .Le_pop_bin
41:
    mov x0, x21
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Le_pop_bin
    cbnz w2, .Le_pop_bin
    mov w21, w0                 // local slot
    bl .Ladvance                // op
    bl .Ladvance                // ident
    mov w0, w21
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    ldp x2, xzr, [sp], #16
    b .Le_emit_cset
.Le_pop_bin:
    ldp x2, xzr, [sp], #16
.Le_bin:
    stp x2, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    str x20, [sp, #8]
    bl .Lemit_push
    bl .Ladvance
    bl .Lparse_cmp
    bl .Lemit_auto_await
    mov w21, w0
    ldp x2, x20, [sp], #16
    stp x2, xzr, [sp, #-16]!
    mov w0, w2
    mov w1, w20
    mov w2, w21
    bl .Ltry_op_eq
    ldp x2, xzr, [sp], #16
    cbz w1, 9f
    mov w20, #TY_INT
    b .Le_loop
9:
    bic w9, w20, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    bic w9, w21, #TY_CONST
    cmp w9, #TY_STR
    b.ne 90f
    stp x2, xzr, [sp, #-16]!
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_asm_str_eq@GOTPAGE
    ldr x0, [x0, _rush_asm_str_eq@GOTPAGEOFF]
    bl .Lemit_local_call
    ldp x2, xzr, [sp], #16
    cbz w2, 91f
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    bl .Lemit
91:
    mov w20, #TY_INT
    b .Le_loop
90:
    cmp w20, #TY_FLOAT
    b.eq .Le_flt
    cmp w21, #TY_FLOAT
    b.eq .Le_flt
    stp x2, xzr, [sp, #-16]!
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0xEB00, lsl #16
    movk w0, #0x003F
    bl .Lemit
    ldp x2, xzr, [sp], #16
    cbnz w2, 3f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0            // cset x0, eq
    b 4f
3:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // cset x0, ne
4:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop
.Le_flt:
    stp x2, xzr, [sp, #-16]!
    mov w0, w21
    bl .Lcoerce_d0
    cmp w20, #TY_FLOAT
    b.eq 5f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E62, lsl #16
    movk w0, #0x0021
    bl .Lemit
    b 6f
5:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
6:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2020
    bl .Lemit
    ldp x2, xzr, [sp], #16
    cbnz w2, 7f
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x17E0
    b 8f
7:
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
8:
    bl .Lemit
    mov w20, #TY_INT
    b .Le_loop

// Bitwise & and ^ (below ==/!=, above &&)
.Lparse_bitand:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_eq
    mov w20, w0
.Lba_loop:
    bl .Lpeek_kind
    cmp w0, #TOK_AMP
    b.ne .Lba_done
    cmp w20, #TY_INT
    b.ne .Lba_slow
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lba_slow
    ldr w3, [x0, #TOK_KIND_OFF]
    cmp w3, #TOK_IDENT
    b.ne .Lba_slow
    mov x21, x0
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lba_chk_loc
    ldr w0, [x0, #TOK_KIND_OFF]
    mov w1, #1
    bl .Lis_rhs_cont_tok
    cbnz w0, .Lba_slow
.Lba_chk_loc:
    mov x0, x21
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lba_slow
    cbnz w2, .Lba_slow
    mov w21, w0                 // local slot
    bl .Ladvance                // '&'
    bl .Ladvance                // ident
    mov w0, w21
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0x8A01, lsl #16   // and x0, x0, x1
    bl .Lemit
    mov w20, #TY_INT
    b .Lba_loop
.Lba_slow:
    bl .Ladvance                // '&'
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    stp x20, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_push
    bl .Lparse_eq
    bl .Lemit_auto_await
    mov w21, w0
    ldp x20, xzr, [sp], #16
    cmp w21, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E78, lsl #16
    bl .Lemit
1:
    cmp w20, #TY_FLOAT
    b.eq 2f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    b 3f
2:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E78, lsl #16
    movk w0, #0x0021
    bl .Lemit
3:
    movz w0, #0x8A00, lsl #16
    movk w0, #0x0020            // and x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    b .Lba_loop
.Lba_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lparse_bitxor:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_bitand
    mov w20, w0
.Lbx_loop:
    mov w0, #TOK_CARET
    bl .Lmatch
    cbz w0, .Lbx_done
    mov w0, w20
    bl .Lemit_auto_await
    mov w20, w0
    stp x20, xzr, [sp, #-16]!
    mov w0, w20
    bl .Lemit_push
    bl .Lparse_bitand
    bl .Lemit_auto_await
    mov w21, w0
    ldp x20, xzr, [sp], #16
    cmp w21, #TY_FLOAT
    b.ne 1f
    movz w0, #0x9E78, lsl #16
    bl .Lemit
1:
    cmp w20, #TY_FLOAT
    b.eq 2f
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    b 3f
2:
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    movz w0, #0x9E78, lsl #16
    movk w0, #0x0021
    bl .Lemit
3:
    movz w0, #0xCA00, lsl #16
    movk w0, #0x0020            // eor x0, x1, x0
    bl .Lemit
    mov w20, #TY_INT
    b .Lbx_loop
.Lbx_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Short-circuit && and ||
.Lparse_and:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_bitxor
    mov w20, w0
.Land_loop:
    mov w0, #TOK_AND
    bl .Lmatch
    cbz w0, .Land_done
    mov w0, w20
    bl .Lcoerce_bool_x0
    bl .Lcur_word
    mov x21, x0
    movz w0, #0xB400, lsl #16   // cbz x0, false
    bl .Lemit
    bl .Lparse_bitxor
    bl .Lcoerce_bool_x0
    // cmp x0, #0; cset x0, ne (normalize to 0/1)
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #1
    bl .Lpatch_word
    mov w20, #TY_INT
    b .Land_loop
.Land_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lparse_or:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lparse_and
    mov w20, w0
.Lor_loop:
    mov w0, #TOK_OR
    bl .Lmatch
    cbz w0, .Lor_done
    mov w0, w20
    bl .Lcoerce_bool_x0
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0            // normalize lhs to 0/1
    bl .Lemit
    bl .Lcur_word
    mov x21, x0
    movz w0, #0xB500, lsl #16   // cbnz x0, true
    bl .Lemit
    bl .Lparse_and
    bl .Lcoerce_bool_x0
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F
    bl .Lemit
    movz w0, #0x9A9F, lsl #16
    movk w0, #0x07E0
    bl .Lemit
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #1
    bl .Lpatch_word
    mov w20, #TY_INT
    b .Lor_loop
.Lor_done:
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Skip balanced [ ... ] starting at cur pos
.Lskip_brack_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lpeek_kind
    cmp w0, #TOK_LBRACKET
    b.ne 9f
    bl .Ladvance
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lpeek_kind
    cbz w0, 9f
    cmp w0, #TOK_LBRACKET
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RBRACKET
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Ladvance
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Assignment: ident (= | += | -= | *= | /= | %=) expr  OR  ident[idx] (= | += | -= | *= | /= | %=) expr
.Lparse_expr:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    ldr x10, [x19, #COMP_STMT_DISCARD]
    stp x9, x10, [sp, #64]
    str xzr, [x19, #COMP_BLOCK_DISCARD]
    str xzr, [x19, #COMP_STMT_DISCARD]

    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpe_or
    bl .Lpeek_next_kind
    cmp w0, #TOK_LBRACKET
    b.eq .Lpe_chk_idx_assign
    cmp w0, #TOK_DOT
    b.eq .Lpe_fields
    mov w21, w0
    bl .Lis_assign_tok
    cbnz w0, .Lpe_assign_w21
    b .Lpe_or

#include "field_assign.inc"

.Lpe_chk_idx_assign:
    ldr x25, [x19, #COMP_POS]
    bl .Lcur_tok
    mov x20, x0                 // var tok
    bl .Ladvance                // ident
    bl .Lskip_brack_block       // [ ... ]
    bl .Lpeek_kind
    mov w21, w0
    bl .Lis_assign_tok
    cbnz w0, .Lpe_idx_assign_w21
    str x25, [x19, #COMP_POS]
    b .Lpe_or

.Lpe_idx_assign:
    mov w21, w0                 // op kind
.Lpe_idx_assign_w21:
    // Rewind to '[' (ident + 1)
    add x1, x25, #1
    str x1, [x19, #COMP_POS]
    mov x0, x20
    bl .Lresolve_local
    cmp w1, #-1
    b.eq .Lpe_err
    mov w22, w0                 // slot
    mov w23, w1                 // var_ty (TY_I64_BUF/F64_BUF/U8_BUF)
    tbnz w23, #13, .Lpe_imm_err
    tbnz w23, #14, .Lpe_err
    cmp w23, #TY_ATOMIC_I64
    b.eq .Lpe_err
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w23, #TY_F32_BUF
    b.eq 1f
    sub w3, w23, #TY_I64_BUF
    cmp w3, #(TY_U8_BUF - TY_I64_BUF)
    b.hi .Lpe_err
1:
    tbnz w23, #15, .Lpe_idx_slow
    cmp w23, #TY_STRUCT_BASE
    b.hs .Lpe_idx_slow
    cbnz w2, .Lpe_idx_slow

    // Fast Path A1/A2: buf[ident] op rhs OR buf[imm16] op rhs (rhs has no assign ops)
    mov w0, #2
    bl .Lpeek_at
    cbz x0, .Lpe_idx_try_b
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_RBRACKET
    b.ne .Lpe_idx_try_b
    mov w0, #4
    bl .Lhas_assign_before_stmt
    cbnz w0, .Lpe_idx_slow
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpe_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.eq .Lpe_idx_fast_a1
    cmp w1, #TOK_INT
    b.ne .Lpe_idx_try_b
    ldr x25, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x25, x1
    b.hi .Lpe_idx_try_b
    mov x24, #-1
    b .Lpe_idx_eval_rhs_a
.Lpe_idx_fast_a1:
    bl .Lresolve_local
    cmp w1, #TY_INT
    b.ne .Lpe_idx_try_b
    cbnz w2, .Lpe_idx_try_b
    mov x24, x0                 // idx local slot
.Lpe_idx_eval_rhs_a:
    bl .Ladvance                // '['
    bl .Ladvance                // ident / int
    bl .Ladvance                // ']'
    bl .Ladvance                // assign_op
    bl .Lparse_expr             // rhs in x0/d0
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lpe_err
    // A buffer in persistent state can hold numbers only, never a
    // reference to a temporary that disappears after the call.
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_err
1:
    cmp w23, #TY_F64_BUF
    b.eq 51f
    cmp w23, #TY_F32_BUF
    b.eq 51f
    cmp w0, #TY_FLOAT
    b.ne 52f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
    b 52f
51:
    bl .Lcoerce_d0
52:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = buf
    tbnz x24, #63, 53f
    mov w0, w24
    mov w1, #2
    bl .Lemit_load_local_reg    // x2 = idx
    b .Lpe_idx_have_x1_x2
53:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0002            // movz x2, #imm16
    orr w0, w0, w25, lsl #5
    bl .Lemit
    b .Lpe_idx_have_x1_x2

.Lpe_idx_try_b:
    // Fast Path B: buf[expr] op imm16 stmt_end (e.g. cnts[wings[k]] += 1)
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpe_idx_slow
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_CARET
    b.eq .Lpe_idx_slow
    bl .Lcheck_idx_imm_rhs
    cbz w0, .Lpe_idx_slow
    mov x24, x1
    bl .Ladvance                // '['
    bl .Lparse_expr             // idx in x0
    cmp w0, #TY_FLOAT
    b.ne 54f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
54:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    bl .Ladvance                // assign_op
    bl .Ladvance                // TOK_INT
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E2            // mov x2, x0
    bl .Lemit
    movz w0, #0xD280, lsl #16
    orr w0, w0, w24, lsl #5     // movz x0, #imm16
    bl .Lemit
    cmp w23, #TY_F64_BUF
    b.eq 550f
    cmp w23, #TY_F32_BUF
    b.ne 55f
550:
    movz w0, #0x9E62, lsl #16   // scvtf d0, x0
    bl .Lemit
55:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = buf
    b .Lpe_idx_have_x1_x2

.Lpe_idx_slow:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    str x9, [x19, #COMP_LVAL_RDEPTH]
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
.Lpe_idx_loaded:
    tbnz w23, #13, .Lpe_imm_err
    tbnz w23, #15, .Lpe_idx_builtin
    tbnz w23, #14, .Lpe_idx_builtin
    cmp w23, #TY_STRUCT_BASE
    b.lo .Lpe_idx_builtin
    mov w0, w23
    mov w1, w21
    bl .Lcompile_op_index_set
    b .Lpe_ret
.Lpe_idx_builtin:
    mov w21, w21                // clear upper bit 32 (is_from_end)
    mov w0, #TY_INT
    bl .Lemit_push              // [sp] = buf
    bl .Ladvance                // consume '['
    bl .Lpeek_kind
    cmp w0, #TOK_CARET
    b.ne 90f
    mov x9, #1
    lsl x9, x9, #32
    orr x21, x21, x9
    bl .Ladvance                // consume '^'
90:
    bl .Lparse_expr
    bl .Lemit_auto_await
    bic w9, w0, #TY_CONST
    cmp w9, #TY_FLOAT
    b.hi .Lpe_err
    cmp w0, #TY_FLOAT
    b.ne 10f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
10:
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    mov w0, #TY_INT
    bl .Lemit_push              // [sp,#0] = idx, [sp,#16] = buf
    bl .Ladvance                // consume assign op
    ldr x9, [x19, #COMP_LVAL_RDEPTH]
    str x9, [sp, #-16]!
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w24, w0                 // rhs_ty
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr x9, [sp], #16           // root_rdepth
    ldr x10, [x19, #COMP_REGION_DEPTH]
    cmp x9, x10
    b.hs 81f
    cmp w24, #TY_FLOAT
    b.hi .Lpe_reg_err
81:
    mov w0, w24
    tbz w23, #15, 8f
    and w9, w23, #32767
    bic w10, w9, #TY_CONST
    cmp w10, #TY_FLOAT
    b.ne 810f
    cmp w24, #TY_FLOAT
    b.eq 8f
    cbz w24, 8f                 // TY_INT widens to TY_FLOAT for float[]
    b .Lpe_err
810:
    cbz w10, 811f               // int[] allows = and numeric compound ops with int RHS
    cmp w21, #TOK_EQ
    b.ne .Lpe_err
811:
    cmp w9, w24
    b.eq 8f
    stp x9, x0, [sp, #-16]!
    mov w0, w24
    mov w1, w9
    bl .Ltry_coerce_to_dyn
    cbz w1, 812f
    mov w24, w0
    add sp, sp, #16
    b 8f
812:
    add sp, sp, #16
    b .Lpe_err
8:
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lpe_err
    // A buffer in persistent state can hold numbers only, never a
    // reference to a temporary that disappears after the call.
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_err
1:
    cmp w23, #TY_F64_BUF
    b.eq 11f
    cmp w23, #TY_F32_BUF
    b.eq 11f
    tbz w23, #15, 111f
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 11f
111:
    cmp w24, #TY_FLOAT
    b.ne 12f
    movz w0, #0x9E78, lsl #16   // fcvtzs x0, d0
    bl .Lemit
    b 12f
11:
    mov w0, w24
    bl .Lcoerce_d0
12:
    // Pop idx -> x2, buf -> x1 (without touching x0/d0!)
    // ldr x2, [sp], #16 (0xF84107E2); ldr x1, [sp], #16 (0xF84107E1)
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E2
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    tbz x21, #32, .Lpe_idx_have_x1_x2
    mov w21, w21                // clear bit 32
    movz w0, #0xF940, lsl #16
    movk w0, #0x0423            // ldr x3, [x1, #8] (len)
    bl .Lemit
    movz w0, #0xCB02, lsl #16
    movk w0, #0x0062            // sub x2, x3, x2 (len - k)
    bl .Lemit
.Lpe_idx_have_x1_x2:
    // Bounds check: ldp x1, x3, [x1] (0xA9400C21); cmp x2, x3 (0xEB03005F); b.hs skip
    movz w0, #0xA940, lsl #16
    movk w0, #0x0C21
    bl .Lemit
    movz w0, #0xEB03, lsl #16
    movk w0, #0x005F
    bl .Lemit
    bl .Lcur_word
    mov x25, x0                 // patch_oob
    movz w0, #0x5400, lsl #16
    movk w0, #0x0002            // b.hs
    bl .Lemit
    cmp w21, #TOK_EQ
    b.eq .Lpe_idx_store
    // Compound op on buffer elem: load old elem into x4 / d1 and combine with rhs x0 / d0
    cmp w23, #TY_F64_BUF
    b.eq .Lpe_idx_cmpd_f
    cmp w23, #TY_F32_BUF
    b.eq .Lpe_idx_cmpd_f
    tbz w23, #15, 121f
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq .Lpe_idx_cmpd_f
121:
    cmp w23, #TY_U8_BUF
    b.eq 13f
    movz w0, #0xF862, lsl #16
    movk w0, #0x7824            // ldr x4, [x1, x2, lsl #3]
    b 14f
13:
    movz w0, #0x3862, lsl #16
    movk w0, #0x6824            // ldrb w4, [x1, x2]
14:
    bl .Lemit
    cmp w21, #TOK_PLUS_EQ
    b.ne 15f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0080            // add x0, x4, x0
    b 18f
15:
    cmp w21, #TOK_MINUS_EQ
    b.ne 16f
    movz w0, #0xCB00, lsl #16
    movk w0, #0x0080            // sub x0, x4, x0
    b 18f
16:
    cmp w21, #TOK_STAR_EQ
    b.ne 17f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C80            // mul x0, x4, x0
    b 18f
17:
    cmp w21, #TOK_SLASH_EQ
    b.ne 171f
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C80            // sdiv x0, x4, x0
    b 18f
171:
    cmp w21, #TOK_PERCENT_EQ
    b.ne 172f
    // %= : sdiv x5, x4, x0; msub x0, x5, x0, x4
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C85
    bl .Lemit
    movz w0, #0x9B00, lsl #16
    movk w0, #0x90A0
    b 18f
172:
    cmp w21, #TOK_AMP_EQ
    b.ne 173f
    movz w0, #0x8A00, lsl #16
    movk w0, #0x0080            // and x0, x4, x0
    b 18f
173:
    cmp w21, #TOK_PIPE_EQ
    b.ne 174f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x0080            // orr x0, x4, x0
    b 18f
174:
    cmp w21, #TOK_CARET_EQ
    b.ne 175f
    movz w0, #0xCA00, lsl #16
    movk w0, #0x0080            // eor x0, x4, x0
    b 18f
175:
    cmp w21, #TOK_SHL_EQ
    b.ne 176f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2080            // lsl x0, x4, x0
    b 18f
176:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2880            // asr x0, x4, x0
18:
    bl .Lemit
    b .Lpe_idx_store

.Lpe_idx_cmpd_f:
    cmp w23, #TY_F32_BUF
    b.eq 122f
    movz w0, #0xFC62, lsl #16
    movk w0, #0x7821            // ldr d1, [x1, x2, lsl #3]
    bl .Lemit
    b 123f
122:
    movz w0, #0xBC62, lsl #16
    movk w0, #0x7821            // ldr s1, [x1, x2, lsl #2]
    bl .Lemit
    movz w0, #0x1E22, lsl #16
    movk w0, #0xC021            // fcvt d1, s1
    bl .Lemit
123:
    bl .Lemit_float_compound

.Lpe_idx_store:
    cmp w23, #TY_F64_BUF
    b.eq 31f
    cmp w23, #TY_F32_BUF
    b.eq 315f
    tbz w23, #15, 301f
    and w9, w23, #32767
    bic w9, w9, #TY_CONST
    cmp w9, #TY_FLOAT
    b.eq 31f
301:
    cmp w23, #TY_U8_BUF
    b.eq 32f
    movz w0, #0xF822, lsl #16
    movk w0, #0x7820            // str x0, [x1, x2, lsl #3]
    bl .Lemit
    b 33f
31:
    movz w0, #0xFC22, lsl #16
    movk w0, #0x7820            // str d0, [x1, x2, lsl #3]
    bl .Lemit
    b 33f
315:
    movz w0, #0x1E62, lsl #16
    movk w0, #0x4002            // fcvt s2, d0 (preserves d0!)
    bl .Lemit
    movz w0, #0xBC22, lsl #16
    movk w0, #0x7822            // str s2, [x1, x2, lsl #2]
    bl .Lemit
    b 33f
32:
    movz w0, #0x3822, lsl #16
    movk w0, #0x6820            // strb w0, [x1, x2]
    bl .Lemit
33:
    bl .Lcur_word
    mov x1, x0
    mov x0, x25
    mov w2, #1                  // imm19
    bl .Lpatch_word
    tbz w23, #15, 9f
    and w0, w23, #32767
    b .Lpe_ret
9:
    cmp w23, #TY_F64_BUF
    b.eq 91f
    cmp w23, #TY_F32_BUF
    b.eq 91f
    mov w0, #TY_INT
    b .Lpe_ret
91:
    mov w0, #TY_FLOAT
    b .Lpe_ret

.Lpe_assign:
    mov w21, w0                 // op kind
.Lpe_assign_w21:
    bl .Lcur_tok
    mov x20, x0                 // var tok
    bl .Ladvance                // ident
    bl .Ladvance                // op
    mov x0, x20
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    bl .Lfind_local_in
    cbz x0, .Lpe_err
    ldr w22, [x0, #LOC_SLOT_OFF] // slot
    ldr w23, [x0, #LOC_TY_OFF]   // var_ty
    ldr w9, [x0, #LOC_MUT_OFF]
    tbz w9, #0, .Lpe_imm_err
    cmp w21, #TOK_EQ
    b.eq .Lpe_eq
    tbnz w9, #1, .Lpe_moved_err
    // For TY_INT compound ops, try imm12 fast-path or evaluate RHS first to avoid stack push/pop.
    cbnz w23, .Lpe_load_then_compound
    cmp w21, #TOK_PLUS_EQ
    b.eq 5f
    cmp w21, #TOK_MINUS_EQ
    b.ne .Lpe_compound_int
5:
    bl .Lpeek_kind
    cmp w0, #TOK_INT
    b.ne .Lpe_compound_int
    bl .Lpeek_next_kind
    bl .Lis_stmt_end_tok
    cbz w0, .Lpe_compound_int
    bl .Lcur_tok
    ldr x24, [x0, #TOK_VAL_OFF]
    cmp x24, #4095
    b.hi .Lpe_compound_int
    bl .Ladvance
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 51f
    cmp w22, #6
    b.hs 51f
    add w2, w22, #21
    movz w0, #0x9100, lsl #16   // add xR, xR, #imm12
    movz w1, #0xD100, lsl #16   // sub xR, xR, #imm12
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w24, lsl #10
    orr w0, w0, w2, lsl #5
    orr w0, w0, w2
    mov w24, w2                 // save reg across .Lemit
    bl .Lemit
    ldr x9, [sp, #72]           // COMP_STMT_DISCARD
    cbnz x9, 515f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, xR
    orr w0, w0, w24, lsl #16
    bl .Lemit
515:
    mov w0, #TY_INT
    b .Lpe_ret
51:
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movz w1, #0xd100, lsl #16
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w24, lsl #10
    b 4f
.Lpe_compound_int:
    mov w0, #0
    bl .Lhas_assign_before_stmt
    cbnz w0, .Lpe_load_then_compound
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lpe_err
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 52f
    cmp w22, #6
    b.hs 52f
    cmp w21, #TOK_PLUS_EQ
    b.eq 53f
    cmp w21, #TOK_MINUS_EQ
    b.ne 52f
53:
    add w2, w22, #21
    movz w0, #0x8B00, lsl #16   // add xR, xR, x0
    movz w1, #0xCB00, lsl #16   // sub xR, xR, x0
    cmp w21, #TOK_PLUS_EQ
    csel w0, w0, w1, eq
    orr w0, w0, w2, lsl #5
    orr w0, w0, w2
    mov w24, w2                 // save reg across .Lemit
    bl .Lemit
    ldr x9, [sp, #72]           // COMP_STMT_DISCARD
    cbnz x9, 535f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, xR
    orr w0, w0, w24, lsl #16
    bl .Lemit
535:
    mov w0, #TY_INT
    b .Lpe_ret
52:
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    b .Lpe_int_op
.Lpe_load_then_compound:
    mov w0, w22
    mov w1, w23
    bl .Lemit_load_local
.Lpe_compound:
    mov w0, w23
    bl .Lemit_push
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w24, w0                 // rhs_ty
    orr w9, w23, w24
    cmp w9, #TY_FLOAT
    b.ls 9f
    cmp w21, #TOK_PLUS_EQ
    b.ne 89f
    bic w9, w23, #TY_CONST
    cmp w9, #TY_STR
    b.ne 89f
    bic w9, w24, #TY_CONST
    cmp w9, #TY_STR
    b.ne 89f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E1            // mov x1, x0
    bl .Lemit
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16
    bl .Lemit
    adrp x0, _rush_jit_str_cat@GOTPAGE
    ldr x0, [x0, _rush_jit_str_cat@GOTPAGEOFF]
    bl .Lemit_local_call
    mov w0, #TY_STR
    b 990f
89:
    cmp w23, #TY_STRUCT_BASE
    b.lo .Lpe_err
    cmp w21, #TOK_PERCENT_EQ
    b.gt .Lpe_err
    cmp w21, #TOK_PERCENT_EQ
    b.eq 91f
    sub w0, w21, #TOK_PLUS_EQ
    b 92f
91:
    mov w0, #4
92:
    mov w1, w23
    mov w2, w24
    bl .Ltry_op_binary
    cbnz w1, 93f
    cmp w21, #TOK_PERCENT_EQ
    b.eq .Lpe_err
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, .Lpe_err
    sub w0, w21, #TOK_PLUS_EQ
    mov w20, w23
    mov w21, w24
    bl .Lvector_op
    b 94f
93:
    bic w9, w0, #TY_CONST
    bic w10, w23, #TY_CONST
    cmp w9, w10
    b.ne .Lpe_err
94:
    mov w0, w22
    mov w1, w23
    bl .Lemit_store_local
    mov w0, w23
    b .Lpe_ret
9:
    cmp w23, #TY_FLOAT
    b.eq .Lpe_cflt
    // int compound
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1
    bl .Lemit
.Lpe_int_op:
    cmp w21, #TOK_PLUS_EQ
    b.ne 1f
    movz w0, #0x8B00, lsl #16
    movk w0, #0x0020
    b 4f
1:
    cmp w21, #TOK_MINUS_EQ
    b.ne 2f
    movz w0, #0xCB00, lsl #16
    movk w0, #0x0020
    b 4f
2:
    cmp w21, #TOK_STAR_EQ
    b.ne 3f
    movz w0, #0x9B00, lsl #16
    movk w0, #0x7C20
    b 4f
3:
    cmp w21, #TOK_SLASH_EQ
    b.ne 31f
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C20
    b 4f
31:
    cmp w21, #TOK_PERCENT_EQ
    b.ne 32f
    // %= : sdiv x2, x1, x0; msub x0, x2, x0, x1
    bl .Lemit_div_zero_check
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x0C22
    bl .Lemit
    movz w0, #0x9B00, lsl #16
    movk w0, #0x8440
    b 4f
32:
    cmp w21, #TOK_AMP_EQ
    b.ne 33f
    movz w0, #0x8A00, lsl #16
    movk w0, #0x0020            // and x0, x1, x0
    b 4f
33:
    cmp w21, #TOK_PIPE_EQ
    b.ne 34f
    movz w0, #0xAA00, lsl #16
    movk w0, #0x0020            // orr x0, x1, x0
    b 4f
34:
    cmp w21, #TOK_CARET_EQ
    b.ne 35f
    movz w0, #0xCA00, lsl #16
    movk w0, #0x0020            // eor x0, x1, x0
    b 4f
35:
    cmp w21, #TOK_SHL_EQ
    b.ne 36f
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2020            // lsl x0, x1, x0
    b 4f
36:
    movz w0, #0x9AC0, lsl #16
    movk w0, #0x2820            // asr x0, x1, x0
4:
    bl .Lemit
    mov w0, w22
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TY_INT
    b .Lpe_ret

.Lpe_cflt:
    mov w0, w24
    bl .Lcoerce_d0
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E1
    bl .Lemit
    bl .Lemit_float_compound
    mov w0, w22
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    mov w0, #TY_FLOAT
    b .Lpe_ret

.Lpe_eq:
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w24, w0
    ldp x0, x1, [sp], #16
    mov w2, w22
    bl .Ltry_move_bare_ident
    mov w0, w24
    tbnz w23, #14, 91f
    tbz w0, #14, 91f
    bl .Lemit_auto_await
91:
    tbz w23, #13, 92f
    cmp w0, w23
    b.eq 93f
    orr w9, w0, #TY_CONST
    cmp w9, w23
    b.ne .Lpe_err
93:
    mov w0, w23
    b 9f
92:
    mov w1, w23
    bl .Ltry_coerce_to_dyn
    cbnz w1, 94f
    tbnz w0, #13, .Lpe_err
    ldr x9, [x19, #COMP_MODULES]
    cbz x9, 9f
    cmp w23, w0
    b.eq 9f
    orr w9, w23, w0
    cmp w9, #TY_FLOAT
    b.hi .Lpe_err
9:
990:
    // Reject assigning region-local reference into an outer variable.
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    ldr w9, [x1, #LOC_MUT_OFF]
    lsr w9, w9, #8
    ldr x10, [x19, #COMP_REGION_DEPTH]
    cmp w9, w10
    b.hs 94f
    cmp w0, #TY_FLOAT
    b.hi .Lpe_reg_err
94:
    mov w23, w0
    // Update local entry type in COMP_SCOPE_PTR
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x22, #5
    add x1, x1, x2
    str w23, [x1, #LOC_TY_OFF]
    ldr w9, [x1, #LOC_MUT_OFF]
    bic w9, w9, #LOC_MOVED_BIT
    str w9, [x1, #LOC_MUT_OFF]
    mov w0, w22
    mov w1, w23
    bl .Lemit_store_local
    mov w0, w23
    b .Lpe_ret

.Lpe_imm_err:
    mov x0, #-1
    RUSH_ERR ERR_IMMUTABLE
    mov w0, #TY_INT
    b .Lpe_ret
.Lpe_moved_err:
    mov x0, #-1
    RUSH_ERR ERR_USE_AFTER_MOVE
    mov w0, #TY_INT
    b .Lpe_ret
.Lpe_reg_err:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lpe_ret
.Lpe_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
    b .Lpe_ret

.Lpe_or:
    bl .Lparse_or
.Lpe_ret:
    ldr x9, [sp, #64]
    str x9, [x19, #COMP_BLOCK_DISCARD]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// =========================================================================
// Statements & Blocks: if, while, for, let/mut/const, return, break
// =========================================================================
// d0 = d1 op d0. Shared by the three assignment targets.
.Lemit_float_compound:
    cmp w21, #TOK_PLUS_EQ
    b.ne 5f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2820
    b 8f
5:
    cmp w21, #TOK_MINUS_EQ
    b.ne 6f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x3820
    b 8f
6:
    cmp w21, #TOK_STAR_EQ
    b.ne 7f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x0820
    b 8f
7:
    cmp w21, #TOK_SLASH_EQ
    b.ne 9f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x1820
8:
    b .Lemit
9:
    RUSH_ERR ERR_TYPE_MISMATCH
    ret

.Lparse_if:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w23, w0
    bl .Ladvance                // consume 'if'
    bl .Lpeek_kind
    cmp w0, #TOK_KW_LET
    b.ne .Lif_normal
    mov w0, w23
    bl .Lparse_if_let
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lif_normal:
    ldr x9, [x19, #COMP_EXPECTED_TY]
    sub sp, sp, #32
    str x9, [sp, #0]
    str xzr, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    bl .Lcoerce_bool_x0
    ldr x9, [sp, #0]
    str x9, [x19, #COMP_EXPECTED_TY]
    bl .Lemit_cbz_or_fuse_cset
    mov x20, x0                 // patch_else
    bl .Lsave_moved_mask
    str x0, [sp, #8]            // pre_moved_mask
    bl .Lparse_block
    mov w22, w0                 // preserve the then-arm type
    mov w0, #TOK_KW_ELSE
    bl .Lmatch
    cbz w0, 1f
    bl .Lsave_moved_mask
    str x0, [sp, #16]           // then_moved_mask
    ldr x0, [sp, #8]
    bl .Lrestore_moved_mask
    ldr x9, [sp, #0]
    cbnz x9, 101f
    uxtw x9, w22
    add x9, x9, #1
    str x9, [x19, #COMP_EXPECTED_TY]
101:
    bl .Lcur_word
    mov x21, x0                 // patch_end
    movz w0, #0x1400, lsl #16   // b end
    bl .Lemit
    bl .Lcur_word
    mov x1, x0
    mov x0, x20
    mov w2, #1                  // imm19
    bl .Lpatch_word
    bl .Lpeek_kind
    cmp w0, #TOK_KW_IF
    b.ne 2f
    mov w0, w23
    bl .Lparse_if
    b 3f
2:
    bl .Lparse_block
3:
    cmp w0, w22
    b.eq 5f
    orr w9, w0, #TY_CONST
    orr w10, w22, #TY_CONST
    cmp w9, w10
    b.ne 30f
    mov w22, w9
    b 5f
30:
    cbz w23, 6f
    mov x9, #-1
    RUSH_REJECT   // cannot join different register classes
6:
    mov w22, #TY_INT
5:
    ldr x0, [sp, #16]
    bl .Lmerge_moved_mask
    bl .Lcur_word
    mov x1, x0
    mov x0, x21
    mov w2, #0                  // B
    bl .Lpatch_word
    b 4f
1:
    cbz w23, 7f
    cbz w22, 7f                  // false condition leaves integer zero
    mov x9, #-1
    RUSH_REJECT
7:
    mov w22, #TY_INT
    bl .Lcur_word
    mov x1, x0
    mov x0, x20
    mov w2, #1
    bl .Lpatch_word
4:
    ldr x9, [sp, #0]
    add sp, sp, #32
    str x9, [x19, #COMP_EXPECTED_TY]
    mov w0, w22
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

#include "recurrence.inc"
#include "induction.inc"

// Patch all loop jump words in array x0 (x1 count) to branch target word x2.
.Lpatch_loop_list:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, #0
1:
    cmp x23, x21
    b.hs 2f
    ldr x5, [x20, x23, lsl #3]
    lsr x0, x5, #1
    mov x1, x22
    and w2, w5, #1
    bl .Lpatch_word
    add x23, x23, #1
    b 1b
2:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Resolve enclosing LoopFrame* matching x0_label_tok (or innermost if x0 == 0).
.Lfind_loop_frame:
    cbnz x0, 1f
    ldr x0, [x19, #COMP_LOOP_PATCH_PTR]
    ret
1:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x21, x0                 // target label_tok
    ldr w22, [x21, #TOK_LEN_OFF]
    ldr x23, [x21, #TOK_VAL_OFF]
    ldr x20, [x19, #COMP_LOOP_PATCH_PTR]
2:
    cbz x20, 4f
    ldr x9, [x20, #LF_LABEL_TOK]
    cbz x9, 3f
    ldr w10, [x9, #TOK_LEN_OFF]
    cmp w10, w22
    b.ne 3f
    ldr x10, [x9, #TOK_VAL_OFF]
    cmp x10, x23
    b.ne 3f
    ldr x0, [x9, #TOK_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w22
    bl _memcmp
    cbz w0, 4f
3:
    ldr x20, [x20, #LF_PREV]
    b 2b
4:
    mov x0, x20
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Emit `break [label]` (w0=0) or `continue [label]` (w0=1).
.Lemit_loop_jump:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // is_continue
    ldr x21, [x19, #COMP_POS]   // orig_pos
    bl .Ladvance                // consume 'break' or 'continue'
    mov x22, #0                 // label_tok = 0
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lcur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 1f                 // newline before ident -> starts next stmt
    mov x22, x0
    ldr x21, [x19, #COMP_POS]
    bl .Ladvance                // consume same-line label ident
1:
    mov x0, x22
    bl .Lfind_loop_frame
    cbnz x0, 2f
    ldr x23, [x19, #COMP_POS]
    str x21, [x19, #COMP_POS]
    cbnz x22, 10f
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    b 11f
10:
    mov x0, #-1
    RUSH_ERR ERR_UNDEFINED
11:
    str x23, [x19, #COMP_POS]
    b 9f
2:
    mov x21, x0                 // target LoopFrame*
    ldr w0, [x19, #COMP_REGION_DEPTH]
    ldr w1, [x21, #LF_REGION_DEPTH]
    subs w0, w0, w1
    b.le 3f
    bl .Lemit_leave_regions
3:
    ldr w0, [x19, #COMP_SCOPE_DEPTH]
    ldr w1, [x21, #LF_SCOPE_DEPTH]
    subs w0, w0, w1
    b.le 4f
    bl .Lemit_leave_scopes
4:
    cbnz w20, 5f
    add x22, x21, #LF_BREAK_PATCHES
    add x23, x21, #LF_NBREAK
    b 6f
5:
    add x22, x21, #LF_CONT_PATCHES
    add x23, x21, #LF_NCONT
6:
    ldr x3, [x23]
    cmp x3, #LF_MAX_PATCHES
    b.lo 7f
    mov x0, #-1
    RUSH_REJECT
    b 9f
7:
    bl .Lcur_word
    lsl x0, x0, #1              // is_imm19=0 (B)
    str x0, [x22, x3, lsl #3]
    add x3, x3, #1
    str x3, [x23]
    movz w0, #0x1400, lsl #16
    bl .Lemit
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// x0 = label_tok or 0
.Lparse_while:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #LF_SIZE
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Ladvance                // consume 'while'
    bl .Lcur_word
    mov x20, x0                 // loop_top
    bl .Lparse_expr
    bl .Lcoerce_bool_x0
    bl .Lemit_cbz_or_fuse_cset
    // Record (word<<1)|1 in LoopFrame break patch list
    lsl x1, x0, #1
    orr x1, x1, #1
    ldr x3, [sp, #LF_NBREAK]
    str x1, [sp, #LF_BREAK_PATCHES]
    add x3, x3, #1
    str x3, [sp, #LF_NBREAK]

    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    stp x9, xzr, [sp, #-16]!
    mov x9, #1
    str x9, [x19, #COMP_BLOCK_DISCARD]
    bl .Lparse_block
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_BLOCK_DISCARD]

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x20
    bl .Lpatch_loop_list

    bl .Lcur_word
    bl .Lreduce_induction
    cbz x0, 2f
    sub x1, x20, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    // Patch all loop exits/breaks
    bl .Lcur_word
    mov x21, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    mov x2, x21
    bl .Lpatch_loop_list
2:
    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    add sp, sp, #LF_SIZE
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = label_tok or 0
.Lparse_loop:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #LF_SIZE
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Ladvance                // consume 'loop'
    bl .Lcur_word
    mov x20, x0                 // loop_top
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    stp x9, xzr, [sp, #-16]!
    mov x9, #1
    str x9, [x19, #COMP_BLOCK_DISCARD]
    bl .Lparse_block
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_BLOCK_DISCARD]

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x20
    bl .Lpatch_loop_list

    bl .Lcur_word
    sub x1, x20, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1              // b loop_top
    bl .Lemit

    bl .Lcur_word
    mov x21, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    mov x2, x21
    bl .Lpatch_loop_list

    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    add sp, sp, #LF_SIZE
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = label_tok or 0
.Lparse_for:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x24, x25, [sp, #32]
    stp x26, x27, [sp, #48]
    sub sp, sp, #656
    str x22, [sp, #576]
    str x23, [sp, #584]
    str x0, [sp, #LF_LABEL_TOK]
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #LF_PREV]
    str xzr, [sp, #LF_NBREAK]
    str xzr, [sp, #LF_NCONT]
    ldr w2, [x19, #COMP_REGION_DEPTH]
    str w2, [sp, #LF_REGION_DEPTH]
    ldr w3, [x19, #COMP_SCOPE_DEPTH]
    str w3, [sp, #LF_SCOPE_DEPTH]
    ldr x4, [x19, #COMP_LOOP_OUTER_MASK]
    str x4, [sp, #LF_SAVED_OUTER]
    ldr w4, [x19, #COMP_LOOP_REGION_DEPTH]
    str w4, [sp, #LF_SAVED_RDEPTH]
    ldr w4, [x19, #COMP_LOOP_SCOPE_DEPTH]
    str w4, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    str w3, [x19, #COMP_LOOP_SCOPE_DEPTH]
    mov x2, sp
    str x2, [x19, #COMP_LOOP_PATCH_PTR]

    bl .Ladvance                // consume 'for'
    bl .Lcur_tok
    mov x20, x0                 // iter var tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_KW_IN
    bl .Lexpect
    bl .Lcur_tok
    mov x21, x0
    adrp x1, .Ls_range_iter@PAGE
    add x1, x1, .Ls_range_iter@PAGEOFF
    mov w2, #10
    bl .Ltok_eq
    cbnz w0, .Lfor_ok
    mov x0, x21
    adrp x1, .Ls_irange@PAGE
    add x1, x1, .Ls_irange@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, .Lfor_iterable
.Lfor_ok:
    bl .Ladvance
    mov w0, #TOK_LPAREN
    bl .Lexpect
    bl .Lparse_expr             // start
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr             // end
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, #TOK_RPAREN
    bl .Lexpect
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    // Entry guard: skip loop body if start >= end
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = i
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = end
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A            // b.ge exit
    bl .Lemit

    bl .Lcur_word
    mov x23, x0                 // loop_top (inside body)

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400            // add x0, x0, #1
    bl .Lemit
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = end
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit

    movz w0, #0x5400, lsl #16
    movk w0, #0x000B            // b.lt loop_top
    bl .Lemit
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word

.Lfor_patch_exits:
    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_BREAK_PATCHES
    ldr x1, [sp, #LF_NBREAK]
    bl .Lpatch_loop_list
.Lfor_done:
    ldr x2, [sp, #LF_SAVED_OUTER]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]
    ldr w2, [sp, #LF_SAVED_RDEPTH]
    str w2, [x19, #COMP_LOOP_REGION_DEPTH]
    ldr w2, [sp, #LF_SAVED_SDEPTH]
    str w2, [x19, #COMP_LOOP_SCOPE_DEPTH]
    ldr x2, [sp, #LF_PREV]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x22, [sp, #576]
    ldr x23, [sp, #584]
    add sp, sp, #656
    ldp x26, x27, [sp, #48]
    ldp x24, x25, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

.Lfor_iterable:
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 1f
    cmp w0, #TOK_CARET
    b.ne 2f
1:
    bl .Lparse_expr
    bl .Lemit_auto_await
    mov w24, w0
    b .Lfor_chk_range_ty
2:
    bl .Lparse_shift
    bl .Lemit_auto_await
    mov w24, w0                 // iterable_ty or range start_ty
    bl .Lpeek_kind
    cmp w0, #TOK_DOTDOT
    b.eq 3f
    cmp w0, #TOK_DOTDOT_EQ
    b.ne .Lfor_chk_range_ty
3:
    mov w26, w0                 // TOK_DOTDOT or TOK_DOTDOT_EQ
    mov w0, #1
    bl .Lpeek_at
    cbz x0, 4f
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_LBRACE
    b.eq .Lfor_open_end
    cmp w1, #TOK_CARET
    b.eq .Lfor_err
4:
    mov w0, w26
    b .Lfor_range
.Lfor_chk_range_ty:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_RANGE
    b.eq .Lfor_ty_range
    tbnz w24, #14, .Lfor_err    // reject TY_TASK
    tbnz w24, #15, .Lfor_arr
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F32_BUF
    b.eq .Lfor_arr
    sub w10, w9, #TY_I64_BUF
    cmp w10, #(TY_U8_BUF - TY_I64_BUF)
    b.ls .Lfor_arr
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lfor_err

    // Optional `.iter()` call on collections (e.g. Vec<T>, Map<K, V>, Set<T>, Deque<T>)
    mov w0, w24
    adrp x1, .Ls_iter@PAGE
    add x1, x1, .Ls_iter@PAGEOFF
    mov w2, #4
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt 10f
    mov w5, w3
    mov x3, x1
    mov x4, x2
    mov w1, #1
    and x2, x24, #0xFFFF
    bl .Lemit_op_call
    mov w24, w0
    bic w9, w24, #TY_CONST
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lfor_err
10:
    // Require `has_next(self) -> int` and `next(mut self) -> Elem`
    mov w0, w24
    adrp x1, .Ls_has_next@PAGE
    add x1, x1, .Ls_has_next@PAGEOFF
    mov w2, #8
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lfor_err
    str w0, [sp, #592]
    str w3, [sp, #596]
    str x1, [sp, #600]
    str x2, [sp, #608]

    mov w0, w24
    adrp x1, .Ls_next@PAGE
    add x1, x1, .Ls_next@PAGEOFF
    mov w2, #4
    bl .Lfind_method_cstr
    cmp x0, #0
    b.lt .Lfor_err
    str w0, [sp, #616]
    str w3, [sp, #620]
    str x1, [sp, #624]
    str x2, [sp, #632]

    mov x0, #0
    mov w1, w24
    bl .Ladd_local
    mov w21, w0                 // slot_it
    mov w1, w24
    bl .Lemit_store_local

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    ldr w0, [sp, #592]
    mov w1, #1
    and x2, x24, #0xFFFF
    ldr x3, [sp, #600]
    ldr x4, [sp, #608]
    ldr w5, [sp, #596]
    bl .Lemit_op_call
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1              // is_imm19 = 1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0xB400, lsl #16   // cbz x0, exit
    bl .Lemit

    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    ldr w0, [sp, #616]
    mov w1, #1
    and x2, x24, #0xFFFF
    ldr x3, [sp, #624]
    ldr x4, [sp, #632]
    ldr w5, [sp, #620]
    bl .Lemit_op_call
    mov w25, w0                 // elem_ty
    mov x0, x20
    mov w1, w25
    bl .Ladd_local
    mov w27, w0                 // slot_var
    mov w1, w25
    bl .Lemit_store_local

    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lparse_block

    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    mov x2, x23
    bl .Lpatch_loop_list

    bl .Lcur_word
    mov x22, x0
    movz w0, #0x1400, lsl #16   // b loop_top
    bl .Lemit
    mov x0, x22
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits

.Lfor_arr:
    tbz w24, #15, 20f
    and w0, w24, #0x7FFF
    mov w1, w24
    bl .Lpropagate_const
    mov w25, w0
    b 22f
20:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F64_BUF
    b.eq 205f
    cmp w9, #TY_F32_BUF
    b.ne 21f
205:
    mov w25, #TY_FLOAT
    b 22f
21:
    mov w25, #TY_INT
22:
    mov x0, #0
    mov w1, w24
    bl .Ladd_local
    mov w21, w0                 // slot_arr
    mov w1, w24
    bl .Lemit_store_local
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    movz w0, #0xF940, lsl #16
    movk w0, #0x0400            // ldr x0, [x0, #8] (len)
    bl .Lemit
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    movz w0, #0xD280, lsl #16   // movz x0, #0
    bl .Lemit
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w26, w0                 // slot_idx
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov x0, x20
    mov w1, w25
    bl .Ladd_local
    mov w27, w0                 // slot_var
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A            // b.ge exit
    bl .Lemit

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w21
    mov w1, w24
    bl .Lemit_load_local
    movz w0, #0xF940, lsl #16
    movk w0, #0x0001            // ldr x1, [x0] (data ptr)
    bl .Lemit
    mov w0, w26
    mov w1, #2
    bl .Lemit_load_local_reg    // x2 = idx
    cmp w25, #TY_FLOAT
    b.eq 23f
    bic w9, w24, #TY_CONST
    cmp w9, #TY_U8_BUF
    b.eq 24f
    movz w0, #0xF862, lsl #16
    movk w0, #0x7820            // ldr x0, [x1, x2, lsl #3]
    b 25f
23:
    bic w9, w24, #TY_CONST
    cmp w9, #TY_F32_BUF
    b.eq 235f
    movz w0, #0xFC62, lsl #16
    movk w0, #0x7820            // ldr d0, [x1, x2, lsl #3]
    b 25f
235:
    movz w0, #0xBC62, lsl #16
    movk w0, #0x7820            // ldr s0, [x1, x2, lsl #2]
    bl .Lemit
    movz w0, #0x1E22, lsl #16
    movk w0, #0xC000            // fcvt d0, s0
    b 25f
24:
    movz w0, #0x3862, lsl #16
    movk w0, #0x6820            // ldrb w0, [x1, x2]
25:
    bl .Lemit
    mov w0, w27
    mov w1, w25
    bl .Lemit_store_local

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400            // add x0, x0, #1
    bl .Lemit
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x000B            // b.lt loop_top
    bl .Lemit
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word
    b .Lfor_patch_exits

.Lfor_err:
    mov x0, #-1
    RUSH_REJECT
    b .Lfor_done

.Lfor_range:
    cmp w24, #TY_INT
    b.ne .Lfor_err
    cmp w0, #TOK_DOTDOT_EQ
    cset w26, eq                // 0 = .., 1 = ..=
    bl .Ladvance                // consume '..' or '..='
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lparse_shift
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Lfor_err
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_end
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0x5400, lsl #16
    movk w0, #0x000A            // b.ge
    movz w1, #0x5400, lsl #16
    movk w1, #0x000C            // b.gt
    cbnz w26, 30f
    b 31f
30:
    mov w0, w1
31:
    bl .Lemit

    bl .Lcur_word
    mov x23, x0                 // loop_top
    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400            // add x0, x0, #1
    bl .Lemit
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg
    movz w0, #0xEB01, lsl #16
    movk w0, #0x001F            // cmp x0, x1
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x000B            // b.lt
    movz w1, #0x5400, lsl #16
    movk w1, #0x000D            // b.le
    cbnz w26, 32f
    b 33f
32:
    mov w0, w1
33:
    bl .Lemit
    bl .Lcur_word
    sub x0, x0, #1
    mov x1, x23
    mov w2, #1
    bl .Lpatch_word
    b .Lfor_patch_exits

// Zero-alloc open-ended range loop: for i in start.. { ... }
.Lfor_open_end:
    cmp w24, #TY_INT
    b.ne .Lfor_err
    cmp w26, #TOK_DOTDOT_EQ
    b.ne 1f
    bl .Ladvance
    RUSH_ERR ERR_SYNTAX
    b .Lfor_done
1:
    bl .Ladvance                // consume '..'
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov w21, w0                 // slot_i
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lcur_word
    mov x23, x0                 // loop_top
    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local
    movz w0, #0x9100, lsl #16
    movk w0, #0x0400            // add x0, x0, #1
    bl .Lemit
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    bl .Lcur_word
    mov x22, x0
    movz w0, #0x1400, lsl #16   // b loop_top
    bl .Lemit
    mov x0, x22
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits

// General Range value loop: for i in r { ... } (supports .step, .rev, open-end)
.Lfor_ty_range:
    mov w0, #TY_INT
    bl .Lemit_push              // [sp] = RushAsmRange*
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w21, w0                 // slot_cur
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w22, w0                 // slot_step
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local
    mov w26, w0                 // slot_rem
    mov x0, x20
    mov w1, #TY_INT
    bl .Ladd_local
    mov w27, w0                 // slot_i

    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1            // ldr x1, [sp, #0] (r)
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0820            // ldr x0, [x1, #16] (step)
    bl .Lemit
    mov w0, w22
    mov w1, #TY_INT
    bl .Lemit_store_local
    movz w0, #0xF940, lsl #16
    movk w0, #0x03E1            // ldr x1, [sp, #0] (r)
    bl .Lemit
    movz w0, #0xF940, lsl #16
    movk w0, #0x0020            // ldr x0, [x1, #0] (start)
    bl .Lemit
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr x0, [sp], #16 (r)
    bl .Lemit

    // Compute remaining count in x0
    movz w0, #0xF940, lsl #16
    movk w0, #0x0C01            // ldr x1, [x0, #24] (flags)
    bl .Lemit
    movz w0, #0xD280, lsl #16
    movk w0, #0x01C2            // movz x2, #0xE (OPEN_START | FROM_END_START | FROM_END_END)
    bl .Lemit
    movz w0, #0xEA02, lsl #16
    movk w0, #0x003F            // tst x1, x2
    bl .Lemit
    movz w0, #0x5400, lsl #16
    movk w0, #0x0060            // b.eq +12
    bl .Lemit
    movz w0, #0xD280, lsl #16   // mov x0, #0
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #592]          // patch_rem_zero
    movz w0, #0x1400, lsl #16   // b after_rem
    bl .Lemit

    movz w0, #0xD280, lsl #16
    movk w0, #0x0202            // movz x2, #16 (RNG_OPEN_END)
    bl .Lemit
    movz w0, #0xEA02, lsl #16
    movk w0, #0x003F            // tst x1, x2
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #600]          // patch_not_open
    movz w0, #0x5400, lsl #16   // b.eq not_open
    bl .Lemit
    movz w0, #0x9280, lsl #16   // movn x0, #0
    bl .Lemit
    movz w0, #0xD341, lsl #16
    movk w0, #0xFC00            // lsr x0, x0, #1 (INT64_MAX)
    bl .Lemit
    bl .Lcur_word
    str x0, [sp, #608]          // patch_rem_inf
    movz w0, #0x1400, lsl #16   // b after_rem
    bl .Lemit

    bl .Lcur_word
    mov x1, x0
    ldr x0, [sp, #600]
    mov w2, #1
    bl .Lpatch_word
    adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
    bl .Lemit_pure_call_abs

    bl .Lcur_word
    mov x24, x0                 // after_rem
    ldr x0, [sp, #592]
    mov x1, x24
    mov w2, #0
    bl .Lpatch_word
    ldr x0, [sp, #608]
    mov x1, x24
    mov w2, #0
    bl .Lpatch_word
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lactive_locals_mask
    ldr x2, [sp, #LF_SAVED_OUTER]
    orr x0, x0, x2
    str x0, [x19, #COMP_LOOP_OUTER_MASK]

    bl .Lcur_word
    mov x23, x0                 // loop_top
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local        // rem
    movz w0, #0xF100, lsl #16
    movk w0, #0x001F            // cmp x0, #0
    bl .Lemit
    bl .Lcur_word
    lsl x1, x0, #1
    orr x1, x1, #1
    str x1, [sp, #LF_BREAK_PATCHES]
    mov x3, #1
    str x3, [sp, #LF_NBREAK]
    movz w0, #0x5400, lsl #16
    movk w0, #0x000D            // b.le exit
    bl .Lemit

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // cur
    mov w0, w27
    mov w1, #TY_INT
    bl .Lemit_store_local       // i = cur

    bl .Lparse_block

    bl .Lcur_word
    mov x2, x0
    add x0, sp, #LF_CONT_PATCHES
    ldr x1, [sp, #LF_NCONT]
    bl .Lpatch_loop_list

    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = cur
    mov w0, w22
    mov w1, #1
    bl .Lemit_load_local_reg    // x1 = step
    movz w0, #0x8B01, lsl #16   // add x0, x0, x1
    bl .Lemit
    mov w0, w21
    mov w1, #TY_INT
    bl .Lemit_store_local
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = rem
    movz w0, #0xD100, lsl #16
    movk w0, #0x0400            // sub x0, x0, #1
    bl .Lemit
    mov w0, w26
    mov w1, #TY_INT
    bl .Lemit_store_local

    bl .Lcur_word
    mov x24, x0
    movz w0, #0x1400, lsl #16   // b loop_top
    bl .Lemit
    mov x0, x24
    mov x1, x23
    mov w2, #0
    bl .Lpatch_word
    b .Lfor_patch_exits

// Parse one statement; returns w0 = last expr ty
.Lparse_stmt:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    bl .Lskip_semis

    bl .Lpeek_kind
    // Skip struct / enum / fn / async fn declarations (already prescanned)
    cmp w0, #TOK_KW_STRUCT
    b.eq .Lps_skip_struct
    cmp w0, #TOK_KW_ENUM
    b.ne 0f
.Lps_skip_struct:
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 01f
    bl .Lskip_angle_block
01:
    bl .Lskip_brace_block
    mov w0, #TY_INT
    b .Lpst_done
0:
    cmp w0, #TOK_KW_TRAIT
    b.ne 00f
    bl .Ladvance
    bl .Ladvance
.Lpst_trait_skip:
    bl .Lpeek_kind
    cbz w0, 01b
    cmp w0, #TOK_LBRACE
    b.eq 01b
    bl .Ladvance
    b .Lpst_trait_skip
00:
    cmp w0, #TOK_KW_IMPL
    b.ne 02f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 03f
    bl .Lskip_angle_block
03:
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 031f
    ldr x9, [x19, #COMP_POS]
    stp x9, xzr, [sp, #-16]!
    bl .Lskip_angle_block
    bl .Lpeek_kind
    cmp w0, #TOK_KW_FOR
    b.eq 032f
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_POS]
    str xzr, [x19, #COMP_PENDING_GT]
    b 04f
032:
    add sp, sp, #16
031:
    mov w0, #TOK_KW_FOR
    bl .Lmatch
    cbz w0, 04f
    bl .Ladvance
04:
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 01b
    bl .Lskip_angle_block
    b 01b
02:
    cmp w0, #TOK_KW_FN
    b.eq .Lps_skip_fn
    cmp w0, #TOK_IDENT
    b.ne 102f
    ldr x9, [x19, #COMP_IS_FN]
    cbnz x9, 1021f
    bl .Lpeek_testable_type
    cbz w0, 1021f
    bl .Ladvance
    bl .Ladvance
    mov w0, #TY_INT
    b .Lpst_done
1021:
    bl .Lpeek_pub_fn
    cbz w0, .Lpst_not_decl
    bl .Ladvance_pub_fn
    b .Lps_skip_fn
102:
    cmp w0, #TOK_KW_ASYNC
    b.ne 1f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_FN
    b.ne 1f
    bl .Ladvance
.Lps_skip_fn:
    bl .Ladvance
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_LT
    b.ne 101f
    bl .Lskip_angle_block
101:
    bl .Lskip_paren_block
    mov w0, #TOK_ARROW
    bl .Lmatch
    cbz w0, 10f
    bl .Lskip_type_annot
10:
    bl .Lskip_brace_block
    mov w0, #TY_INT
    b .Lpst_done

1:
    // Skip top-level `readonly struct ...` without emitting a safepoint
    cmp w0, #TOK_KW_READONLY
    b.ne 10f
    bl .Lpeek_next_kind
    cmp w0, #TOK_KW_STRUCT
    b.ne 10f
    bl .Ladvance                // consume 'readonly'
    b .Lps_skip_struct
.Lpst_not_decl:
    bl .Lpeek_kind
10:
    ldr x9, [x19, #COMP_DEBUG]
    cbz x9, 11f
    mov w0, #0
    mov x1, #0
    bl .Lemit_dbg_safepoint
    bl .Lpeek_kind
11:
    cmp w0, #TOK_KW_LET
    b.eq .Lps_let_kw
    cmp w0, #TOK_KW_MUT
    b.eq .Lps_mut_kw
    b 2f
.Lps_mut_kw:
    bl .Ladvance
    mov w9, #1
    b .Lps_let
.Lps_let_kw:
    bl .Ladvance
    mov w0, #TOK_KW_MUT
    bl .Lmatch                  // allow `let mut x = ...`
    mov w9, w0
.Lps_let:
    str w9, [sp, #48]
    bl .Lpeek_kind
    cmp w0, #TOK_LPAREN
    b.ne 10f
    ldr w0, [sp, #48]
    bl .Lparse_let_tuple
    b .Lpst_done
10:
    cmp w0, #TOK_LBRACE
    b.ne 102f
    ldr w0, [sp, #48]
    bl .Lparse_let_record
    b .Lpst_done
102:
    bl .Lcur_tok
    mov x20, x0
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w23, #0
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, 11f
    bl .Lparse_type
    mov w22, w0                 // decl_ty
    mov w23, #1
11:
    mov w0, #TOK_EQ
    bl .Lexpect
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    mov x10, #0
    cbz w23, 111f
    uxtw x10, w22
    add x10, x10, #1
111:
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    mov w21, w0                 // expr ty
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    cbz w23, 12f
    tbnz w22, #14, 14f
    tbz w21, #14, 14f
    mov w0, w21
    bl .Lemit_auto_await
    mov w21, w0
14:
    cmp w21, w22
    b.eq 12f
    ldr w9, [sp, #64]           // is_mut (offset shifted by 16B rhs stack pair)
    cbnz w9, 120f
    mov w0, w22
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w22, w0
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    cmp w0, w22
    b.ne 121f
    mov w21, w22
    b 12f
120:
    orr w9, w21, #TY_CONST
    cmp w9, w22
    b.ne 121f
    mov w21, w22
    b 12f
121:
    cbnz w21, 122f
    cmp w22, #TY_FLOAT
    b.ne 122f
    bl .Lcoerce_d0
    mov w21, #TY_FLOAT
    b 12f
122:
    mov w0, w21
    mov w1, w22
    bl .Ltry_coerce_to_dyn
    cbz w1, 13f
    mov w21, w0
    b 12f
13:
    mov x0, #-1
    RUSH_REJECT
12:
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    ldr w9, [sp, #48]
    cbnz w9, 15f
    mov w0, w21
    mov w1, #TY_CONST
    bl .Lpropagate_const
    mov w21, w0
15:
    mov x0, x20
    mov w1, w21
    bl .Ladd_local              // w0 = slot
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x2, x0, #5
    add x1, x1, x2
    ldr w9, [sp, #48]
    ldr w10, [x19, #COMP_REGION_DEPTH]
    orr w9, w9, w10, lsl #8
    str w9, [x1, #LOC_MUT_OFF]
    mov w1, w21
    bl .Lemit_store_local
    mov w0, w21
    b .Lpst_done

2:
    cmp w0, #TOK_KW_IF
    b.ne 21f
    mov w0, #0                    // statement: branch values may differ
    bl .Lparse_if
    b .Lpst_done
21:
    cmp w0, #TOK_KW_MATCH
    b.ne 3f
    mov w0, #0                    // statement: arm types may differ
    bl .Lparse_match
    b .Lpst_done
3:
    cmp w0, #TOK_KW_WHILE
    b.ne 4f
    mov x0, #0
    bl .Lparse_while
    mov w0, #TY_INT
    b .Lpst_done
4:
    cmp w0, #TOK_KW_FOR
    b.ne 45f
    mov x0, #0
    bl .Lparse_for
    mov w0, #TY_INT
    b .Lpst_done
45:
    cmp w0, #TOK_KW_LOOP
    b.ne 5f
    mov x0, #0
    bl .Lparse_loop
    mov w0, #TY_INT
    b .Lpst_done
5:
    cmp w0, #TOK_KW_BREAK
    b.ne 55f
    mov w0, #0
    bl .Lemit_loop_jump
    mov w0, #TY_INT
    b .Lpst_done
55:
    cmp w0, #TOK_KW_CONTINUE
    b.ne 6f
    mov w0, #1
    bl .Lemit_loop_jump
    mov w0, #TY_INT
    b .Lpst_done

6:
    cmp w0, #TOK_KW_RETURN
    b.ne 7f
    bl .Ladvance
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 61f
    cmp w0, #TOK_SEMI
    b.eq 61f
    cbz w0, 61f
    bl .Lcur_tok
    ldr w1, [x0, #TOK_EXTRA_OFF]
    cbnz x1, 61f                // newline after `return`
    ldr x9, [x19, #COMP_EXPECTED_TY]
    stp x9, xzr, [sp, #-16]!
    ldr x10, [x19, #COMP_DECL_RET]
    str x10, [x19, #COMP_EXPECTED_TY]
    bl .Lparse_expr
    ldp x9, xzr, [sp], #16
    str x9, [x19, #COMP_EXPECTED_TY]
    b 62f
61:
    movz w0, #0xD280, lsl #16
    bl .Lemit
    mov w0, #TY_INT
62:
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    cbz x2, .Lpst_done
    bl .Lvalidate_return
    mov w21, w0
    ldr w9, [x19, #COMP_SCOPE_DEPTH]
    cbz w9, 620f
    tbnz w21, #14, 629f          // reject returning TY_TASK across active scope
620:
    ldr w10, [x19, #COMP_REGION_DEPTH]
    cbz w10, 6201f
    cmp w21, #TY_FLOAT
    b.ls 622f
    mov x3, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    b 63f
629:
    mov x3, #-1
    RUSH_ERR ERR_SCOPE_ESCAPE
    b 63f
6201:
    cbz w9, 621f
622:
    mov w0, w21
    bl .Lemit_push
    ldr w0, [x19, #COMP_REGION_DEPTH]
    cbz w0, 6221f
    bl .Lemit_leave_regions
6221:
    ldr w0, [x19, #COMP_SCOPE_DEPTH]
    cbz w0, 6222f
    bl .Lemit_leave_scopes
6222:
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 623f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
623:
    bl .Lemit
621:
    // Update COMP_FN_RET_TY and emit a branch to the shared epilogue.
    ldr x2, [x19, #COMP_FN_RET_PATCH_PTR]
    ldr x3, [x19, #COMP_SESSION]
    cbz x3, 1f
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    cbz x3, 1f
    cmp x3, #MAX_RETURNS
    b.hs 2f
    ldr x3, [x19, #COMP_FN_RET_TY]
    cmp w3, w21
    b.eq 1f
2:
    mov x3, #-1
    RUSH_REJECT
1:
    uxtw x3, w21
    str x3, [x19, #COMP_FN_RET_TY]
    ldr x3, [x19, #COMP_FN_RET_NPATCH]
    cmp x3, #MAX_RETURNS
    b.lo 64f
    mov x3, #-1
    RUSH_REJECT
    b 63f
64:
    bl .Lcur_word
    str x0, [x2, x3, lsl #3]
    add x3, x3, #1
    str x3, [x19, #COMP_FN_RET_NPATCH]
    movz w0, #0x1400, lsl #16
    bl .Lemit
63:
    mov w0, w21
    b .Lpst_done

7:
    cmp w0, #TOK_IDENT
    b.ne 75f
    bl .Lpeek_next_kind
    cmp w0, #TOK_COLON
    b.ne 75f
    bl .Lcur_tok
    mov x20, x0                 // label_tok
    bl .Ladvance                // consume label ident
    bl .Ladvance                // consume ':'
    bl .Lpeek_kind
    cmp w0, #TOK_KW_WHILE
    b.ne 71f
    mov x0, x20
    bl .Lparse_while
    mov w0, #TY_INT
    b .Lpst_done
71:
    cmp w0, #TOK_KW_FOR
    b.ne 715f
    mov x0, x20
    bl .Lparse_for
    mov w0, #TY_INT
    b .Lpst_done
715:
    cmp w0, #TOK_KW_LOOP
    b.ne 72f
    mov x0, x20
    bl .Lparse_loop
    mov w0, #TY_INT
    b .Lpst_done
72:
    mov x0, #-1
    RUSH_ERR ERR_SYNTAX
    mov w0, #TY_INT
    b .Lpst_done
75:
    ldr x9, [x19, #COMP_BLOCK_DISCARD]
    str x9, [x19, #COMP_STMT_DISCARD]
    bl .Lparse_expr
    str xzr, [x19, #COMP_STMT_DISCARD]

.Lpst_done:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Parse '{ stmt* }' -> returns w0 = last stmt ty
.Lparse_block:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w20, #TY_INT
1:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 2f
    cbz w0, 2f
    bl .Lreserve_island
    bl .Lparse_stmt
    mov w20, w0
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 2f
    b 1b
2:
    mov w0, #TOK_RBRACE
    bl .Lexpect
    mov w0, w20
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit w0 calls to _rush_scoped_region_leave
.Lemit_leave_regions:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
1:
    cbz w20, 2f
    adrp x0, _rush_scoped_region_leave@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_leave@GOTPAGEOFF]
    bl .Lemit_local_call
    sub w20, w20, #1
    b 1b
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse `region { ... }` -> returns w0 = scalar result ty (TY_INT or TY_FLOAT)
.Lparse_region:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    bl .Ladvance                // consume 'region'
    ldr x9, [x19, #COMP_REGION_DEPTH]
    cmp x9, #16
    b.hs .Lpr_err
    adrp x0, _rush_scoped_region_enter@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_enter@GOTPAGEOFF]
    bl .Lemit_local_call
    ldr x20, [x19, #COMP_REGION_DEPTH]
    add x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]

    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w21, #TY_INT            // tail_ty
1:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 2f
    cbz w0, 2f
    mov w22, #0
    cmp w0, #TOK_KW_LET
    cset w22, eq
    cmp w0, #TOK_KW_MUT
    b.ne 10f
    mov w22, #1
10:
    bl .Lreserve_island
    bl .Lparse_stmt
    cbnz w22, 11f
    mov w21, w0
    b 12f
11:
    mov w21, #TY_INT
12:
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 2f
    b 1b
2:
    mov w0, #TOK_RBRACE
    bl .Lexpect

    // Escape check: trailing value cannot exceed TY_FLOAT (scalars only)
    cmp w21, #TY_FLOAT
    b.hi .Lpr_escape

    // Preserve scalar return value across _rush_scoped_region_leave
    mov w0, w21
    bl .Lemit_push
    adrp x0, _rush_scoped_region_leave@GOTPAGE
    ldr x0, [x0, _rush_scoped_region_leave@GOTPAGEOFF]
    bl .Lemit_local_call
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 3f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
3:
    bl .Lemit

    // Retire locals allocated at this region depth
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
4:
    cmp x3, x2
    b.hs 5f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w9, [x5, #LOC_MUT_OFF]
    lsr w10, w9, #8
    cmp w10, w20
    b.ne 6f
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
6:
    add x3, x3, #1
    b 4b
5:
    sub x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]
    mov w0, w21
.Lpr_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lpr_escape:
    sub x20, x20, #1
    str x20, [x19, #COMP_REGION_DEPTH]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpr_err
    ldr x9, [x19, #COMP_POS]
    cbz x9, .Lpr_err
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
.Lpr_err:
    mov x0, #-1
    RUSH_ERR ERR_REGION_ESCAPE
    mov w0, #TY_INT
    b .Lpr_ret

// Emit w0 calls to: mov x0, x19; bl _rush_scope_leave; mov x19, x0
.Lemit_leave_scopes:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
1:
    cbz w20, 2f
    movz w0, #0xAA13, lsl #16   // mov x0, x19
    movk w0, #0x03E0
    bl .Lemit
    adrp x0, _rush_scope_leave@GOTPAGE
    ldr x0, [x0, _rush_scope_leave@GOTPAGEOFF]
    bl .Lemit_call_abs
    movz w0, #0xAA00, lsl #16   // mov x19, x0
    movk w0, #0x03F3
    bl .Lemit
    sub w20, w20, #1
    b 1b
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse `scope { ... }`: structured concurrency barrier that waits all inner spawns,
// temporarily borrows outer mut locals as deep readonly, and restores them on exit.
.Lparse_scope:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    sub sp, sp, #304
    stp x20, x21, [sp, #256]
    stp x22, x23, [sp, #272]
    str x24, [sp, #288]

    bl .Ladvance                // consume 'scope'
    ldr x9, [x19, #COMP_SCOPE_DEPTH]
    cmp x9, #16
    b.hs .Lpsc_err

    // x19 = _rush_scope_enter(x19)
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    adrp x0, _rush_scope_enter@GOTPAGE
    ldr x0, [x0, _rush_scope_enter@GOTPAGEOFF]
    bl .Lemit_call_abs
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F3
    bl .Lemit

    ldr x20, [x19, #COMP_SCOPE_DEPTH]
    add x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]

    // Snapshot LOC_TY_OFF[0..old_n-1] and temporarily propagate TY_CONST
    ldr x23, [x19, #COMP_SCOPE_N]
    mov x24, #0
1:
    cmp x24, x23
    b.hs 2f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x4, x24, #5
    add x5, x1, x4
    ldr x9, [x5, #LOC_HASH_OFF]
    ldr w10, [x5, #LOC_LEN_OFF]
    orr x9, x9, x10
    cbnz x9, 10f
    mov w9, #-1                 // retired slot sentinel
    str w9, [sp, x24, lsl #2]
    b 11f
10:
    ldr w0, [x5, #LOC_TY_OFF]
    str w0, [sp, x24, lsl #2]
    mov w1, #TY_CONST
    bl .Lpropagate_const
    ldr x1, [x19, #COMP_SCOPE_PTR]
    lsl x4, x24, #5
    add x5, x1, x4
    str w0, [x5, #LOC_TY_OFF]
11:
    add x24, x24, #1
    b 1b
2:

    mov w0, #TOK_LBRACE
    bl .Lexpect
    mov w21, #TY_INT            // tail_ty
3:
    bl .Lskip_semis
    bl .Lpeek_kind
    cmp w0, #TOK_RBRACE
    b.eq 4f
    cbz w0, 4f
    mov w22, #0
    cmp w0, #TOK_KW_LET
    cset w22, eq
    cmp w0, #TOK_KW_MUT
    b.ne 30f
    mov w22, #1
30:
    bl .Lreserve_island
    bl .Lparse_stmt
    cbnz w22, 31f
    mov w21, w0
    b 32f
31:
    mov w21, #TY_INT
32:
    ldr x1, [x19, #COMP_ERR]
    cbnz x1, 4f
    b 3b
4:
    mov w0, #TOK_RBRACE
    bl .Lexpect

    // Reject returning an unawaited Task out of scope
    tbnz w21, #14, .Lpsc_escape

    // Preserve tail value across x19 = _rush_scope_leave(x19)
    mov w0, w21
    bl .Lemit_push
    movz w0, #0xAA13, lsl #16
    movk w0, #0x03E0
    bl .Lemit
    adrp x0, _rush_scope_leave@GOTPAGE
    ldr x0, [x0, _rush_scope_leave@GOTPAGEOFF]
    bl .Lemit_call_abs
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F3
    bl .Lemit
    movz w0, #0xF841, lsl #16   // ldr x0, [sp], #16
    movk w0, #0x07E0
    cmp w21, #TY_FLOAT
    b.ne 5f
    movz w0, #0xFC41, lsl #16   // ldr d0, [sp], #16
    movk w0, #0x07E0
5:
    bl .Lemit

    // Restore outer LOC_TY_OFF[0..old_n-1] and retire inner locals
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr x2, [x19, #COMP_SCOPE_N]
    mov x3, #0
6:
    cmp x3, x2
    b.hs 7f
    lsl x4, x3, #5
    add x5, x1, x4
    cmp x3, x23
    b.hs 60f
    ldr w9, [sp, x3, lsl #2]
    cmn w9, #1
    b.eq 60f
    str w9, [x5, #LOC_TY_OFF]
    b 61f
60:
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
61:
    add x3, x3, #1
    b 6b
7:
    sub x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]
    mov w0, w21
.Lpsc_ret:
    ldr x24, [sp, #288]
    ldp x22, x23, [sp, #272]
    ldp x20, x21, [sp, #256]
    add sp, sp, #304
    ldp x29, x30, [sp], #32
    ret
.Lpsc_escape:
    ldr x1, [x19, #COMP_SCOPE_PTR]
    mov x3, #0
8:
    cmp x3, x23
    b.hs 9f
    lsl x4, x3, #5
    add x5, x1, x4
    ldr w9, [sp, x3, lsl #2]
    cmn w9, #1
    b.eq 80f
    str w9, [x5, #LOC_TY_OFF]
    b 81f
80:
    str xzr, [x5, #LOC_HASH_OFF]
    str wzr, [x5, #LOC_LEN_OFF]
81:
    add x3, x3, #1
    b 8b
9:
    sub x20, x20, #1
    str x20, [x19, #COMP_SCOPE_DEPTH]
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lpsc_err
    ldr x9, [x19, #COMP_POS]
    cbz x9, .Lpsc_err
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
.Lpsc_err:
    mov x0, #-1
    RUSH_ERR ERR_SCOPE_ESCAPE
    mov w0, #TY_INT
    b .Lpsc_ret

#include "diagnostics.inc"

// =========================================================================
// ARM64 Disassembler: void _rush_asm_disasm(const uint32_t *x0_code, size_t x1_words)
// =========================================================================
.globl _rush_asm_disasm
_rush_asm_disasm:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    mov x19, x0
    mov x20, x1
    mov x21, #0                 // idx
1:
    cmp x21, x20
    b.hs .Ldis_done
    mov w0, #1
    adrp x1, .Ls_disasm_pre@PAGE
    add x1, x1, .Ls_disasm_pre@PAGEOFF
    bl _rush_write_cstr

    mov w0, #1
    lsl x1, x21, #2
    bl _rush_write_hex32

    mov w0, #1
    adrp x1, .Ls_disasm_sep@PAGE
    add x1, x1, .Ls_disasm_sep@PAGEOFF
    bl _rush_write_cstr

    ldr w22, [x19, x21, lsl #2]

    // Exact opcode checks
    movz w1, #0xD503, lsl #16
    movk w1, #0x201F
    cmp w22, w1
    b.ne 2f
    adrp x1, .Ls_mn_nop@PAGE
    add x1, x1, .Ls_mn_nop@PAGEOFF
    b .Ldis_prt
2:  movz w1, #0xD65F, lsl #16
    movk w1, #0x03C0
    cmp w22, w1
    b.ne 3f
    adrp x1, .Ls_mn_ret@PAGE
    add x1, x1, .Ls_mn_ret@PAGEOFF
    b .Ldis_prt
3:  movz w1, #0xD63F, lsl #16
    movk w1, #0x0200
    cmp w22, w1
    b.ne 4f
    adrp x1, .Ls_mn_blr16@PAGE
    add x1, x1, .Ls_mn_blr16@PAGEOFF
    b .Ldis_prt
4:  movz w1, #0xA9BF, lsl #16
    movk w1, #0x7BFD
    cmp w22, w1
    b.ne 5f
    adrp x1, .Ls_mn_stp_fp@PAGE
    add x1, x1, .Ls_mn_stp_fp@PAGEOFF
    b .Ldis_prt
5:  movz w1, #0xA8C1, lsl #16
    movk w1, #0x7BFD
    cmp w22, w1
    b.ne 6f
    adrp x1, .Ls_mn_ldp_fp@PAGE
    add x1, x1, .Ls_mn_ldp_fp@PAGEOFF
    b .Ldis_prt
6:  movz w1, #0xA9BF, lsl #16
    movk w1, #0x53F3
    cmp w22, w1
    b.ne 7f
    adrp x1, .Ls_mn_stp_19@PAGE
    add x1, x1, .Ls_mn_stp_19@PAGEOFF
    b .Ldis_prt
7:  movz w1, #0xA8C1, lsl #16
    movk w1, #0x53F3
    cmp w22, w1
    b.ne 8f
    adrp x1, .Ls_mn_ldp_19@PAGE
    add x1, x1, .Ls_mn_ldp_19@PAGEOFF
    b .Ldis_prt
8:  movz w1, #0x9100, lsl #16
    movk w1, #0x03FD
    cmp w22, w1
    b.ne 9f
    adrp x1, .Ls_mn_mov_fp@PAGE
    add x1, x1, .Ls_mn_mov_fp@PAGEOFF
    b .Ldis_prt
9:  movz w1, #0x9100, lsl #16
    movk w1, #0x03BF
    cmp w22, w1
    b.ne 10f
    adrp x1, .Ls_mn_mov_sp@PAGE
    add x1, x1, .Ls_mn_mov_sp@PAGEOFF
    b .Ldis_prt
10: movz w1, #0xAA00, lsl #16
    movk w1, #0x03F3
    cmp w22, w1
    b.ne 11f
    adrp x1, .Ls_mn_mov_19_0@PAGE
    add x1, x1, .Ls_mn_mov_19_0@PAGEOFF
    b .Ldis_prt
11: movz w1, #0xF81F, lsl #16
    movk w1, #0x0FE0
    cmp w22, w1
    b.ne 120f
    adrp x1, .Ls_mn_push_x0@PAGE
    add x1, x1, .Ls_mn_push_x0@PAGEOFF
    b .Ldis_prt
120: movz w1, #0xF841, lsl #16
    movk w1, #0x07E0
    cmp w22, w1
    b.ne 12f
    adrp x1, .Ls_mn_pop_x0@PAGE
    add x1, x1, .Ls_mn_pop_x0@PAGEOFF
    b .Ldis_prt
12: movz w1, #0xF841, lsl #16
    movk w1, #0x07E1
    cmp w22, w1
    b.ne 13f
    adrp x1, .Ls_mn_pop_x1@PAGE
    add x1, x1, .Ls_mn_pop_x1@PAGEOFF
    b .Ldis_prt
13: movz w1, #0xF841, lsl #16
    movk w1, #0x07E2
    cmp w22, w1
    b.ne 14f
    adrp x1, .Ls_mn_pop_x2@PAGE
    add x1, x1, .Ls_mn_pop_x2@PAGEOFF
    b .Ldis_prt
14: movz w1, #0xFC1F, lsl #16
    movk w1, #0x0FE0
    cmp w22, w1
    b.ne 15f
    adrp x1, .Ls_mn_push_d0@PAGE
    add x1, x1, .Ls_mn_push_d0@PAGEOFF
    b .Ldis_prt
15: movz w1, #0xFC41, lsl #16
    movk w1, #0x07E1
    cmp w22, w1
    b.ne 16f
    adrp x1, .Ls_mn_pop_d1@PAGE
    add x1, x1, .Ls_mn_pop_d1@PAGEOFF
    b .Ldis_prt
16: movz w1, #0xFC41, lsl #16
    movk w1, #0x07E2
    cmp w22, w1
    b.ne 17f
    adrp x1, .Ls_mn_pop_d2@PAGE
    add x1, x1, .Ls_mn_pop_d2@PAGEOFF
    b .Ldis_prt
17: movz w1, #0x1F40, lsl #16
    movk w1, #0x0820
    cmp w22, w1
    b.ne 18f
    adrp x1, .Ls_mn_fmadd@PAGE
    add x1, x1, .Ls_mn_fmadd@PAGEOFF
    b .Ldis_prt
18: movz w1, #0x1F40, lsl #16
    movk w1, #0x8820
    cmp w22, w1
    b.ne 19f
    adrp x1, .Ls_mn_fmsub@PAGE
    add x1, x1, .Ls_mn_fmsub@PAGEOFF
    b .Ldis_prt
19: movz w1, #0x1E60, lsl #16
    movk w1, #0x2820
    cmp w22, w1
    b.ne 20f
    adrp x1, .Ls_mn_fadd@PAGE
    add x1, x1, .Ls_mn_fadd@PAGEOFF
    b .Ldis_prt
20: movz w1, #0x1E60, lsl #16
    movk w1, #0x3820
    cmp w22, w1
    b.ne 21f
    adrp x1, .Ls_mn_fsub@PAGE
    add x1, x1, .Ls_mn_fsub@PAGEOFF
    b .Ldis_prt
21: movz w1, #0x1E60, lsl #16
    movk w1, #0x0820
    cmp w22, w1
    b.ne 22f
    adrp x1, .Ls_mn_fmul@PAGE
    add x1, x1, .Ls_mn_fmul@PAGEOFF
    b .Ldis_prt
22: movz w1, #0x1E60, lsl #16
    movk w1, #0x1820
    cmp w22, w1
    b.ne 23f
    adrp x1, .Ls_mn_fdiv@PAGE
    add x1, x1, .Ls_mn_fdiv@PAGEOFF
    b .Ldis_prt
23: movz w1, #0x9E66, lsl #16
    cmp w22, w1
    b.ne 24f
    adrp x1, .Ls_mn_fmov_xd@PAGE
    add x1, x1, .Ls_mn_fmov_xd@PAGEOFF
    b .Ldis_prt
24: movz w1, #0x9E67, lsl #16
    cmp w22, w1
    b.ne 25f
    adrp x1, .Ls_mn_fmov_dx@PAGE
    add x1, x1, .Ls_mn_fmov_dx@PAGEOFF
    b .Ldis_prt
25: movz w1, #0x9E62, lsl #16
    cmp w22, w1
    b.ne 26f
    adrp x1, .Ls_mn_scvtf@PAGE
    add x1, x1, .Ls_mn_scvtf@PAGEOFF
    b .Ldis_prt
26: movz w1, #0x8B00, lsl #16
    movk w1, #0x0020
    cmp w22, w1
    b.ne 27f
    adrp x1, .Ls_mn_add@PAGE
    add x1, x1, .Ls_mn_add@PAGEOFF
    b .Ldis_prt
27: movz w1, #0xCB00, lsl #16
    movk w1, #0x0020
    cmp w22, w1
    b.ne 28f
    adrp x1, .Ls_mn_sub@PAGE
    add x1, x1, .Ls_mn_sub@PAGEOFF
    b .Ldis_prt
28: movz w1, #0x9B00, lsl #16
    movk w1, #0x7C20
    cmp w22, w1
    b.ne 29f
    adrp x1, .Ls_mn_mul@PAGE
    add x1, x1, .Ls_mn_mul@PAGEOFF
    b .Ldis_prt
29: movz w1, #0xEB00, lsl #16
    movk w1, #0x003F
    cmp w22, w1
    b.ne 30f
    adrp x1, .Ls_mn_cmp_x1_x0@PAGE
    add x1, x1, .Ls_mn_cmp_x1_x0@PAGEOFF
    b .Ldis_prt
30:
    // Top-bits class decoding:
    lsr w1, w22, #26
    cmp w1, #0x05
    b.ne 31f
    adrp x1, .Ls_mn_b@PAGE
    add x1, x1, .Ls_mn_b@PAGEOFF
    b .Ldis_prt
31: cmp w1, #0x25
    b.ne 32f
    adrp x1, .Ls_mn_bl@PAGE
    add x1, x1, .Ls_mn_bl@PAGEOFF
    b .Ldis_prt
32: lsr w1, w22, #24
    cmp w1, #0xB4
    b.ne 33f
    adrp x1, .Ls_mn_cbz@PAGE
    add x1, x1, .Ls_mn_cbz@PAGEOFF
    b .Ldis_prt
33: cmp w1, #0xB5
    b.ne 34f
    adrp x1, .Ls_mn_cbnz@PAGE
    add x1, x1, .Ls_mn_cbnz@PAGEOFF
    b .Ldis_prt
34: cmp w1, #0x54
    b.ne 35f
    adrp x1, .Ls_mn_bcond@PAGE
    add x1, x1, .Ls_mn_bcond@PAGEOFF
    b .Ldis_prt
35: lsr w1, w22, #23
    mov w2, #0x1BF
    and w1, w1, w2
    cmp w1, #0x1A5
    b.ne 36f
    adrp x1, .Ls_mn_movimm@PAGE
    add x1, x1, .Ls_mn_movimm@PAGEOFF
    b .Ldis_prt
36:
    // Decode ldur/stur [x29, #-off] (9-bit imm)
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FE0
    and w1, w22, w2
    movz w3, #0xF840, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 361f
    adrp x1, .Ls_mn_ldur_x@PAGE
    add x1, x1, .Ls_mn_ldur_x@PAGEOFF
    b .Ldis_prt
361:
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FFF
    and w1, w22, w2
    movz w3, #0xFC40, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 362f
    adrp x1, .Ls_mn_ldur_d@PAGE
    add x1, x1, .Ls_mn_ldur_d@PAGEOFF
    b .Ldis_prt
362:
    movz w3, #0xFC00, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 363f
    adrp x1, .Ls_mn_stur_d@PAGE
    add x1, x1, .Ls_mn_stur_d@PAGEOFF
    b .Ldis_prt
363:
    movz w2, #0xFFE0, lsl #16
    movk w2, #0x0FE0
    and w1, w22, w2
    movz w3, #0xF800, lsl #16
    movk w3, #0x03A0
    cmp w1, w3
    b.ne 364f
    adrp x1, .Ls_mn_stur_x@PAGE
    add x1, x1, .Ls_mn_stur_x@PAGEOFF
    b .Ldis_prt
364:
    // cset x0, cond: (w22 & 0xFFFF0FFF) == 0x9A9F07E0
    movz w2, #0xFFFF, lsl #16
    movk w2, #0x0FFF
    and w1, w22, w2
    movz w3, #0x9A9F, lsl #16
    movk w3, #0x07E0
    cmp w1, w3
    b.ne 365f
    adrp x1, .Ls_mn_cset@PAGE
    add x1, x1, .Ls_mn_cset@PAGEOFF
    b .Ldis_prt
365:
    // Imm12 arith/cmp: mask 0xFFC003FF
    movz w2, #0xFFC0, lsl #16
    movk w2, #0x03FF
    and w1, w22, w2
    movz w3, #0xD100, lsl #16
    movk w3, #0x03FF            // sub sp, sp, #frame
    cmp w1, w3
    b.ne 366f
    adrp x1, .Ls_mn_sub_sp@PAGE
    add x1, x1, .Ls_mn_sub_sp@PAGEOFF
    b .Ldis_prt
366:
    movz w3, #0xD100, lsl #16
    movk w3, #0x03A9            // sub x9, x29, #off
    cmp w1, w3
    b.ne 367f
    adrp x1, .Ls_mn_sub_fp@PAGE
    add x1, x1, .Ls_mn_sub_fp@PAGEOFF
    b .Ldis_prt
367:
    movz w3, #0xD100, lsl #16   // sub x0, x0, #imm
    cmp w1, w3
    b.ne 368f
    adrp x1, .Ls_mn_sub_imm@PAGE
    add x1, x1, .Ls_mn_sub_imm@PAGEOFF
    b .Ldis_prt
368:
    movz w3, #0x9100, lsl #16   // add x0, x0, #imm
    cmp w1, w3
    b.ne 369f
    adrp x1, .Ls_mn_add_imm@PAGE
    add x1, x1, .Ls_mn_add_imm@PAGEOFF
    b .Ldis_prt
369:
    movz w3, #0xF100, lsl #16
    movk w3, #0x001F            // cmp x0, #imm
    cmp w1, w3
    b.ne 369f
    adrp x1, .Ls_mn_cmp_imm@PAGE
    add x1, x1, .Ls_mn_cmp_imm@PAGEOFF
    b .Ldis_prt
369:
    adrp x2, .Ldis_buf_tbl@PAGE
    add x2, x2, .Ldis_buf_tbl@PAGEOFF
.Ldis_bt_loop:
    ldp x3, x4, [x2], #16
    cbz x4, 37f
    cmp w22, w3
    b.ne .Ldis_bt_loop
    mov x1, x4
    b .Ldis_prt
37:
    // Generic fallback `.word 0xXXXXXXXX`
    mov w0, #1
    adrp x1, .Ls_mn_word@PAGE
    add x1, x1, .Ls_mn_word@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov w1, w22
    bl _rush_write_hex32
    b .Ldis_nl

.Ldis_prt:
    mov w0, #1
    bl _rush_write_cstr
.Ldis_nl:
    mov w0, #1
    adrp x1, .Ls_disasm_nl@PAGE
    add x1, x1, .Ls_disasm_nl@PAGEOFF
    bl _rush_write_cstr
    add x21, x21, #1
    b 1b

.Ldis_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Free linked list of string nodes starting at x0
.Lfree_str_list:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
1:
    cbz x19, 2f
    ldr x9, [x19]
    stp x9, xzr, [sp, #-16]!
    mov x0, x19
    bl _free
    ldp x19, xzr, [sp], #16
    b 1b
2:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// =========================================================================
// Public API:
//   RushAsmProg *_rush_asm_compile(const char *x0_src, size_t x1_len, int w2_flags)
//   int          _rush_asm_exec(RushAsmProg *x0_prog, RushAsmResult *x1_out)
//   void         _rush_asm_free(RushAsmProg *x0_prog)
//   int          _rush_asm_eval(const char *x0_src, size_t x1_len, int w2_flags, RushAsmResult *x3_out)
// =========================================================================
.globl _rush_asm_emit
_rush_asm_emit:
    mov w3, #4                     // compiler-only mode, never executes code
    b .Lcompile

.globl _rush_asm_compile
_rush_asm_compile:
    mov w3, #0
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
    cbz x9, 10f
    mov x10, #0
10:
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
    mov x2, #3                     // RW, never executable
    mov x3, #0x1002                // MAP_ANON | MAP_PRIVATE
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

    // 1. Pre-scan all struct / fn / async fn definitions
    bl .Lprescan_fns

    // 2. Emit main prologue:
    // main ABI: int64_t main_jit(RushTaskGroup *x0_group)
    bl .Lemit_base_prologue
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03F3            // mov x19, x0
    bl .Lemit
    bl .Lcur_word
    mov x24, x0                 // main prologue sub sp placeholder
    movz w0, #0xD100, lsl #16
    movk w0, #0x43FF
    bl .Lemit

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
    movz w0, #0x9E66, lsl #16
    bl .Lemit
1:
    // Main epilogue
    bl .Lemit_base_epilogue

    // Patch main frame size
    ldr x1, [x19, #COMP_SCOPE_N]
    lsl x1, x1, #3
    add x1, x1, #15
    and x1, x1, #~15
    cmp x1, #16
    b.hs 2f
    mov x1, #16
2:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w1, lsl #10
    ldr x2, [x19, #COMP_CODE]
    str w0, [x2, x24, lsl #2]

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
    // ADR has a signed 21-bit byte displacement. A larger program can
    // still use direct BL calls, but a thunk must fit the ADR instruction.
    sub x9, x1, x0
    add x9, x9, #262144
    cmp x9, #524288
    b.hs .Lcmp_jit_err
    mov w2, #3
32:
    stp x2, x3, [sp, #-16]!
    bl .Lpatch_word
    ldp x2, x3, [sp], #16
    ldr x2, [x19, #COMP_NRELOCS]
    add x3, x3, #1
    b 3b
4:
    bl .Lreduce_recurrences
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcmp_jit_err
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
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Typecheck uncalled concrete user-defined free functions (all params explicitly typed, non-generic, non-method, non-lambda).
// Preserves main's runtime/group/io classification and compiler cursor.
.Lcheck_uncalled_fns:
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    // Save compiler flags/state so uncalled fn checks cannot alter main's EXEC mode or io gate.
    ldr x9, [x19, #COMP_USES_RUNTIME]
    ldr x10, [x19, #COMP_NEEDS_GROUP]
    stp x9, x10, [sp, #96]
    ldr x9, [x19, #COMP_ALLOW_IO]
    ldr x10, [x19, #COMP_POS]
    stp x9, x10, [sp, #112]
    ldr x9, [x19, #COMP_TENV_PTR]
    ldr x10, [x19, #COMP_TENV_N]
    stp x9, x10, [sp, #128]

    mov x9, #1
    str x9, [x19, #COMP_ALLOW_IO]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]

    ldr x20, [x19, #COMP_NFNS]
    mov x21, #0                 // fn_idx
    ldr x28, [x19, #COMP_USER_TOK]
.Lcuf_loop:
    cmp x21, x20
    b.hs .Lcuf_done
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done

    add x22, x19, #COMP_FNS_OFF
    add x22, x22, x21, lsl #6   // FnDef*

    // Skip embedded stdlib functions.
    ldr x9, [x22, #FNDEF_TOK_OFF]
    cmp x9, x28
    b.lo .Lcuf_next
    // Skip already-specialized functions.
    ldr w10, [x22, #FNDEF_HEAD_OFF]
    cbnz w10, .Lcuf_next
    // Skip generic functions.
    ldr w10, [x22, #FNDEF_NTPARAMS_OFF]
    cbnz w10, .Lcuf_next
    // Skip impl methods.
    ldr w10, [x22, #FNDEF_RECV_SID_OFF]
    cbnz w10, .Lcuf_next
    // Skip anonymous/lambda FnDefs (zero name hash; FNDEF_ASYNC_OFF bit 1 is also FNDEF_PUB_BIT).
    ldr x10, [x22, #FNDEF_HASH_OFF]
    cbz x10, .Lcuf_next

    // Position at '(' right after function name.
    add x9, x9, #1
    str x9, [x19, #COMP_POS]
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lcuf_next

    mov x23, #0                 // arg_lo (params 0..3)
    mov x24, #0                 // arg_hi (params 4..7)
    mov w25, #0                 // param_idx
.Lcuf_param:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lcuf_check
    cbz w0, .Lcuf_next
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lcuf_next
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lcuf_next          // untyped param -> skip polymorphic fn
    cmp w25, #8
    b.hs .Lcuf_next
    bl .Lparse_type
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done
    and w26, w0, #0xFFFF
    and w27, w25, #3
    lsl w27, w27, #4
    lsl x9, x26, x27
    tbnz w25, #2, 1f
    orr x23, x23, x9
    b 2f
1:
    orr x24, x24, x9
2:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 3f
    bl .Lskip_default_expr
3:
    add w25, w25, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lcuf_param

.Lcuf_check:
    mov x0, x21
    mov x1, x23
    mov x2, x24
    bl .Lget_or_compile_spec
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done
.Lcuf_next:
    add x21, x21, #1
    b .Lcuf_loop

.Lcuf_done:
    ldp x9, x10, [sp, #128]
    str x9, [x19, #COMP_TENV_PTR]
    str x10, [x19, #COMP_TENV_N]
    ldp x9, x10, [sp, #112]
    str x9, [x19, #COMP_ALLOW_IO]
    str x10, [x19, #COMP_POS]
    ldp x9, x10, [sp, #96]
    str x9, [x19, #COMP_USES_RUNTIME]
    str x10, [x19, #COMP_NEEDS_GROUP]

    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #144
    ret

// Build RushSymEntry[] + contiguous NUL-terminated name strings in one malloc block on RushAsmProg.
// Input: x19 = RushComp*, x23 = RushAsmProg*
.Lbuild_prog_symtab:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]

    ldr x20, [x19, #COMP_NSPECS]
    mov x21, #1                 // nsyms (entry 0 = <main>)
    mov x22, #7                 // str_bytes ("<main>\0")
    mov x24, #0                 // i
1:
    cmp x24, x20
    b.hs 2f
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x24, #5
    add x2, x2, x3
    ldr x4, [x2, #FNSPEC_CODE_OFF]
    ldr x5, [x2, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 10f
    add x21, x21, #1
    ldr w3, [x2, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 11f
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x3, #6
    add x4, x4, x5
    ldr w6, [x4, #FNDEF_LEN_OFF]
    add x22, x22, x6
    add x22, x22, #1
    b 10f
11:
    add x22, x22, #8            // "<thunk>\0"
10:
    add x24, x24, #1
    b 1b
2:
    lsl x25, x21, #5            // entries_bytes = nsyms * 32
    add x0, x25, x22
    bl _malloc
    cbz x0, .Lbps_done
    str x0, [x23, #PROG_SYMTAB_OFF]
    str x21, [x23, #PROG_NSYMS_OFF]

    mov x24, x0                 // cur_entry
    add x25, x0, x25            // cur_str
    ldr x26, [x19, #COMP_CODE]

    // Entry 0: <main>
    ldr x9, [x19, #COMP_MAIN_LEN]
    add x10, x26, x9, lsl #2
    stp x26, x10, [x24, #0]
    str x25, [x24, #16]
    mov x11, #1
    str x11, [x24, #24]
    mov x0, x25
    adrp x1, .Ls_main_sym@PAGE
    add x1, x1, .Ls_main_sym@PAGEOFF
    mov x2, #7
    bl _memcpy
    add x25, x25, #7
    add x24, x24, #32

    // Remaining entries from FnSpecs
    mov x27, #0                 // i
3:
    cmp x27, x20
    b.hs .Lbps_done
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x27, #5
    add x2, x2, x3
    ldr x4, [x2, #FNSPEC_CODE_OFF]
    ldr x5, [x2, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 39f
    add x9, x26, x4, lsl #2
    add x10, x26, x5, lsl #2
    stp x9, x10, [x24, #0]
    ldr w3, [x2, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 31f
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x3, #6
    add x28, x4, x5             // fndef
    ldr w2, [x28, #FNDEF_LEN_OFF]
    uxtw x2, w2
    ldr x1, [x28, #FNDEF_PTR_OFF]
    mov x0, x25
    stp x2, xzr, [sp, #-16]!
    bl _memcpy
    ldp x2, xzr, [sp], #16
    strb wzr, [x25, x2]
    str x25, [x24, #16]
    add x25, x25, x2
    add x25, x25, #1
    // Compute 1-based line number in user src if tok >= COMP_USER_TOK
    ldr x9, [x28, #FNDEF_TOK_OFF]
    ldr x10, [x19, #COMP_USER_TOK]
    mov x11, #0
    cmp x9, x10
    b.lo 32f
    ldr x12, [x19, #COMP_TOKS]
    lsl x9, x9, #5
    add x12, x12, x9
    ldr x13, [x12, #TOK_PTR_OFF]
    ldr x14, [x19, #COMP_SRC_PTR]
    ldr x15, [x19, #COMP_SRC_LEN]
    add x15, x14, x15
    cmp x13, x14
    b.lo 32f
    cmp x13, x15
    b.hs 32f
    ldr w11, [x12, #TOK_LINE_OFF]
32:
    str x11, [x24, #24]
    b 38f
31:
    str x25, [x24, #16]
    str xzr, [x24, #24]
    mov x0, x25
    adrp x1, .Ls_thunk_sym@PAGE
    add x1, x1, .Ls_thunk_sym@PAGEOFF
    mov x2, #8
    bl _memcpy
    add x25, x25, #8
38:
    add x24, x24, #32
39:
    add x27, x27, #1
    b 3b
.Lbps_done:
    ldp x27, x28, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x22, x24, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Emit JSON module reflection summary (`--inspect-json`) to stdout (fd 1).
// Input: x19 = RushComp*
.Lemit_inspect_json:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    mov w0, #1
    adrp x1, .Ls_insp_0@PAGE
    add x1, x1, .Ls_insp_0@PAGEOFF
    bl _rush_write_cstr

    ldr x20, [x19, #COMP_NSTRUCTS]
    ldr x21, [x19, #COMP_SRC_PTR]
    ldr x9, [x19, #COMP_SRC_LEN]
    add x22, x21, x9            // src_end
    mov x23, #0                 // s
    mov w24, #0                 // first_emitted = 0
1:
    cmp x23, x20
    b.hs 2f
    add x2, x19, #COMP_STRUCTS_OFF
    lsl x3, x23, #11
    add x25, x2, x3             // sdef
    ldr w9, [x25, #SDEF_IS_ENUM_OFF]
    ldr w10, [x25, #SDEF_IS_TUPLE_OFF]
    ldr w11, [x25, #SDEF_IS_RECORD_OFF]
    ldr w12, [x25, #SDEF_GEN_ID_OFF]
    orr w9, w9, w10
    orr w9, w9, w11
    orr w9, w9, w12
    cbnz w9, 19f
    ldr x9, [x25, #SDEF_PTR_OFF]
    cmp x9, x21
    b.lo 19f
    cmp x9, x22
    b.hs 19f
    cbz w24, 10f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
10:
    mov w24, #1
    mov w0, #1
    adrp x1, .Ls_insp_1@PAGE
    add x1, x1, .Ls_insp_1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x25, #SDEF_PTR_OFF]
    ldr w2, [x25, #SDEF_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_2@PAGE
    add x1, x1, .Ls_insp_2@PAGEOFF
    bl _rush_write_cstr

    ldr w26, [x25, #SDEF_NFIELDS_OFF]
    mov x27, #0                 // f
11:
    cmp x27, x26
    b.hs 12f
    cbz x27, 13f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
13:
    mov w0, #1
    adrp x1, .Ls_insp_quote@PAGE
    add x1, x1, .Ls_insp_quote@PAGEOFF
    bl _rush_write_cstr
    add x4, x25, #SDEF_FIELDS_OFF
    lsl x5, x27, #5
    add x4, x4, x5
    mov w0, #1
    ldr x1, [x4, #SFLD_PTR_OFF]
    ldr w2, [x4, #SFLD_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_quote@PAGE
    add x1, x1, .Ls_insp_quote@PAGEOFF
    bl _rush_write_cstr
    add x27, x27, #1
    b 11b
12:
    mov w0, #1
    adrp x1, .Ls_insp_rbr@PAGE
    add x1, x1, .Ls_insp_rbr@PAGEOFF
    bl _rush_write_cstr
19:
    add x23, x23, #1
    b 1b
2:
    mov w0, #1
    adrp x1, .Ls_insp_3@PAGE
    add x1, x1, .Ls_insp_3@PAGEOFF
    bl _rush_write_cstr

    ldr x20, [x19, #COMP_NFNS]
    ldr x21, [x19, #COMP_USER_TOK]
    mov x23, #0
    mov w24, #0
3:
    cmp x23, x20
    b.hs 4f
    add x2, x19, #COMP_FNS_OFF
    lsl x3, x23, #6
    add x25, x2, x3             // fndef
    ldr x9, [x25, #FNDEF_TOK_OFF]
    cmp x9, x21
    b.lo 39f
    ldr x9, [x25, #FNDEF_PTR_OFF]
    ldr w10, [x25, #FNDEF_LEN_OFF]
    cbz x9, 39f
    cbz w10, 39f
    cbz w24, 30f
    mov w0, #1
    adrp x1, .Ls_insp_comma@PAGE
    add x1, x1, .Ls_insp_comma@PAGEOFF
    bl _rush_write_cstr
30:
    mov w24, #1
    mov w0, #1
    adrp x1, .Ls_insp_1@PAGE
    add x1, x1, .Ls_insp_1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x25, #FNDEF_PTR_OFF]
    ldr w2, [x25, #FNDEF_LEN_OFF]
    uxtw x2, w2
    bl _rush_write_buf
    mov w0, #1
    adrp x1, .Ls_insp_4@PAGE
    add x1, x1, .Ls_insp_4@PAGEOFF
    bl _rush_write_cstr
    ldr w9, [x25, #FNDEF_ASYNC_OFF]
    and w9, w9, #1
    adrp x1, .Ls_insp_false@PAGE
    add x1, x1, .Ls_insp_false@PAGEOFF
    cbz w9, 31f
    adrp x1, .Ls_insp_true@PAGE
    add x1, x1, .Ls_insp_true@PAGEOFF
31:
    mov w0, #1
    bl _rush_write_cstr
39:
    add x23, x23, #1
    b 3b
4:
    mov w0, #1
    adrp x1, .Ls_insp_end@PAGE
    add x1, x1, .Ls_insp_end@PAGEOFF
    bl _rush_write_cstr

    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

#include "aot.inc"
#include "arrays.inc"
#include "constants.inc"
#include "session.inc"

.globl _rush_asm_exec
_rush_asm_exec:
    cbz x0, .Lexec_err
    // Fetch all three fields in two independent loads. Only the fast path
    // needs the cached value. The program is immutable after compilation.
    ldp x2, x4, [x0, #PROG_MODE_OFF]
    ldr x3, [x0, #PROG_BYTES_OFF]
    cmp x1, #0
    ccmp x2, #EXEC_CONSTANT, #0, ne   // Z = out && mode == constant
    b.ne .Lexec_code
    stp xzr, xzr, [x1, #RES_OK_OFF] // status 0, TY_INT
    stp x4, x3, [x1, #RES_VAL_OFF]
    mov w0, #0
    ret
.Lexec_code:
    cbz x1, .Lexec_err
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // prog
    mov x20, x1                 // out RushAsmResult*

    cbnz x2, .Lexec_runtime
    // No runtime calls or shared literals. The JIT only needs its own stack.
    mov x0, #0
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
.Lexec_result:
    ldp x1, x2, [x19, #PROG_RET_TY_OFF]
    stp xzr, x1, [x20, #RES_OK_OFF]
    stp x0, x2, [x20, #RES_VAL_OFF]
    mov w0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lexec_runtime:
    stp x21, x22, [sp, #-16]!
    bl _rush_asm_exec_lock
    ldp x0, x1, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 1f
    bl _rush_symtab_set
1:
    ldr x2, [x19, #PROG_MODE_OFF]
    cmp x2, #EXEC_SERIAL
    b.ne .Lexec_group
    // Reachable calls use only local helpers. Pass a null group to
    // select single-writer allocation under the same execution lock.
    mov x0, #0
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
    mov x22, x0
    b .Lexec_reset

.Lexec_group:
    sub sp, sp, #GRP_SIZE
    mov x21, sp
    mov x0, x21
    bl _rush_group_init

    mov x0, x21
    ldr x1, [x19, #PROG_CODE_OFF]
    blr x1
    mov x22, x0                 // result bits

    mov x0, x21
    bl _rush_group_cancel
    mov x0, x21
    bl _rush_group_drain
    mov x0, x21
    bl _rush_group_free_tasks
    add sp, sp, #GRP_SIZE

.Lexec_reset:
    ldr x0, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 1f
    mov x0, #0
    mov x1, #0
    bl _rush_symtab_set
1:
    bl _rush_io_regions_destroy
    bl _rush_asm_arena_reset
    bl _rush_asm_exec_unlock
    mov x0, x22
    ldp x21, x22, [sp], #16
    b .Lexec_result
.Lexec_err:
    mov w0, #-1
    ret

// Static API: int rush_asm_exec_i64_many(prog, int64_t *out, size_t n).
// Only a proven immutable integer may skip execution. Keep the normal
// per-call runtime lifetime, cancellation and locking for every other
// program. A zero-length slice does not need storage.
.globl _rush_asm_exec_i64_many
_rush_asm_exec_i64_many:
    cbz x0, .Lexec_err
    ldr x3, [x0, #PROG_RET_TY_OFF]
    cbnz x3, .Lexec_err             // TY_INT == 0
    cbz x2, .Lmany_empty
    cbz x1, .Lexec_err
    lsr x3, x2, #61
    cbnz x3, .Lexec_err             // n * sizeof(int64_t) must fit
    ldp x3, x4, [x0, #PROG_MODE_OFF]
    cmp x3, #EXEC_CONSTANT
    b.ne .Lmany_run
    mov w0, #0
    b _rush_fill_i64_words
.Lmany_empty:
    mov w0, #0
    ret
.Lmany_run:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
1:
    mov x0, x19
    add x1, sp, #48                 // one RushAsmResult
    bl _rush_asm_exec
    cbnz w0, 2f
    ldr x3, [sp, #(48 + RES_VAL_OFF)]
    str x3, [x20], #8
    subs x21, x21, #1
    b.ne 1b
2:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

.globl _rush_asm_free
_rush_asm_free:
    cbz x0, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #PROG_STR_HEAD_OFF]
    bl .Lfree_str_list
    ldr x0, [x19, #PROG_SYMTAB_OFF]
    cbz x0, 10f
    bl _free
10:
    ldr x0, [x19, #PROG_CODE_OFF]
    bl .Ljit_release
    mov x0, x19
    bl _free
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
1:
    ret

.globl _rush_asm_eval
_rush_asm_eval:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x3                 // RushAsmResult*

    mov x9, #-1
    str x9, [x19, #RES_OK_OFF]
    str xzr, [x19, #RES_TY_OFF]
    str xzr, [x19, #RES_VAL_OFF]
    str xzr, [x19, #RES_BYTES_OFF]

    bl _rush_asm_compile
    cbz x0, 1f
    mov x20, x0
    mov x1, x19
    bl _rush_asm_exec
    mov w21, w0
    mov x0, x20
    bl _rush_asm_free
    mov w0, w21
    b 2f
1:
    mov w0, #-1
2:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int rush_asm_try_constant(const RushAsmProg *prog, int64_t *out)
// A static client can bind an immutable integer once after compilation.
// A miss leaves *out unchanged. No user code runs in this query.
.globl _rush_asm_try_constant
_rush_asm_try_constant:
    cbz x0, 1f
    cbz x1, 1f
    ldp x2, x3, [x0, #PROG_MODE_OFF]
    cmp x2, #EXEC_CONSTANT
    b.ne 1f
    str x3, [x1]
    mov w0, #1
    ret
1:
    mov w0, #0
    ret

// Acquire a cached 5 MiB RushComp or fall back to anonymous mmap.
.Lcomp_acquire:
    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
1:
    ldaxr x0, [x8]
    cbz x0, 2f
    stlxr w9, xzr, [x8]
    cbnz w9, 1b
    ret
2:
    clrex
    mov x0, #0
    mov x1, #COMP_SIZE
    mov x2, #3                      // PROT_READ | PROT_WRITE
    mov x3, #0x1002                 // MAP_ANON | MAP_PRIVATE
    mov x4, #-1
    mov x5, #0
    b _mmap

// Zero used RushComp regions and return it to the single-slot cache.
// Input: x0 = RushComp*
.Lcomp_release:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0

    ldr x0, [x19, #COMP_COMPTIME_BUF]
    cbz x0, .Lcr_no_ct_buf
    str xzr, [x19, #COMP_COMPTIME_BUF]
    bl _free
.Lcr_no_ct_buf:

    ldr x20, [x19, #COMP_NFNS]
    cbz x20, 1f
    cmp x20, #256
    b.hi .Lcr_bzero_fn_idx
    add x8, x19, #COMP_FNS_OFF
    add x9, x19, #COMP_FN_INDEX
    mov w10, #16383
    mov x11, x20
.Lcr_fn_hash_loop:
    ldr w13, [x8, #FNDEF_RECV_SID_OFF]
    ldr x12, [x8, #FNDEF_HASH_OFF]
    add x8, x8, #FNDEF_SIZE
    cbnz w13, .Lcr_fn_next
    eor x12, x12, x12, lsr #32
.Lcr_fn_probe:
    and w12, w12, w10
    ldr w13, [x9, x12, lsl #2]
    cbz w13, .Lcr_fn_next
    str wzr, [x9, x12, lsl #2]
    add w12, w12, #1
    b .Lcr_fn_probe
.Lcr_fn_next:
    subs x11, x11, #1
    b.ne .Lcr_fn_hash_loop
    b .Lcr_clear_fns
.Lcr_bzero_fn_idx:
    add x0, x19, #COMP_FN_INDEX
    mov x1, #65536
    bl _bzero
.Lcr_clear_fns:
    add x0, x19, #COMP_FNS_OFF
    lsl x1, x20, #6
    bl _bzero
1:
    ldr x20, [x19, #COMP_NSPECS]
    cbz x20, 2f
    mov x0, #COMP_SPECS_OFF
    add x0, x19, x0
    lsl x1, x20, #5
    bl _bzero
    add x0, x19, #COMP_MASKS_OFF
    lsl x1, x20, #4
    bl _bzero
    mov x0, #COMP_TMASKS_OFF
    add x0, x19, x0
    lsl x1, x20, #4
    bl _bzero
2:
    ldr x20, [x19, #COMP_NSTRUCTS]
    cbz x20, 3f
    mov x0, #COMP_STRUCTS_OFF
    add x0, x19, x0
    lsl x1, x20, #11
    bl _bzero
    add x0, x19, #COMP_STRUCT_INDEX
    mov x1, #4096
    bl _bzero
3:
    ldr x20, [x19, #COMP_NGSTRUCTS]
    cbz x20, 4f
    mov x0, #COMP_GSTRUCTS_OFF
    add x0, x19, x0
    lsl x1, x20, #8
    bl _bzero
    mov x0, #COMP_GSTRUCT_INDEX
    add x0, x19, x0
    mov x1, #2048
    bl _bzero
4:
    ldr x20, [x19, #COMP_NTRAITS]
    cbz x20, 41f
    mov x0, #COMP_TRAITS_OFF
    add x0, x19, x0
    mov x1, #TRAIT_SIZE
    mul x1, x20, x1
    bl _bzero
41:
    ldr x20, [x19, #COMP_NTIMPLS]
    cbz x20, 42f
    mov x0, #COMP_TIMPLS_OFF
    add x0, x19, x0
    lsl x1, x20, #6
    bl _bzero
42:
    mov x0, x19
    mov x1, #4096
    bl _bzero

    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
5:
    ldaxr x0, [x8]
    stlxr w9, x19, [x8]
    cbnz w9, 5b
    cbz x0, 6f
    mov x1, #COMP_SIZE
    bl _munmap
6:
    bl .Lensure_cache_atexit
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Acquire a cached 16 MiB MAP_JIT mapping or fall back to mmap.
.Ljit_acquire:
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
1:
    ldaxr x0, [x8]
    cbz x0, 2f
    stlxr w9, xzr, [x8]
    cbnz w9, 1b
    ret
2:
    clrex
    mov x0, #0
    mov x1, #MAP_JIT_BYTES
    mov x2, #SYS_PROT_RWX
    mov x3, #SYS_MAP_JIT_FLAGS
    mov x4, #-1
    mov x5, #0
    b _mmap

// Return a 16 MiB MAP_JIT mapping to the single-slot cache.
// Input: x0 = code ptr
.Ljit_release:
    cbz x0, 2f
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
1:
    ldaxr x10, [x8]
    stlxr w9, x0, [x8]
    cbnz w9, 1b
    cbz x10, 3f
    mov x0, x10
    mov x1, #MAP_JIT_BYTES
    b _munmap
3:
    adrp x8, .Lcomp_atexit_done@PAGE
    add x8, x8, .Lcomp_atexit_done@PAGEOFF
    ldar w9, [x8]
    cbz w9, .Lensure_cache_atexit
2:
    ret

.Lcomp_jit_cache_fini:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
    mov x9, #0
    swpal x9, x0, [x8]
    cbz x0, 1f
    mov x1, #COMP_SIZE
    bl _munmap
1:
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
    mov x9, #0
    swpal x9, x0, [x8]
    cbz x0, 2f
    mov x1, #MAP_JIT_BYTES
    bl _munmap
2:
    ldp x29, x30, [sp], #16
    ret

.Lensure_cache_atexit:
    adrp x8, .Lcomp_atexit_done@PAGE
    add x8, x8, .Lcomp_atexit_done@PAGEOFF
    ldar w9, [x8]
    cbnz w9, 9f
    mov w10, #1
    swpal w10, w9, [x8]
    cbnz w9, 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, .Lcomp_jit_cache_fini@PAGE
    add x0, x0, .Lcomp_jit_cache_fini@PAGEOFF
    mov x1, #0
    adrp x2, ___dso_handle@PAGE
    add x2, x2, ___dso_handle@PAGEOFF
    bl ___cxa_atexit
    ldp x29, x30, [sp], #16
9:
    ret

// Emit a debugger safepoint if COMP_DEBUG bit 8 is set and not inside eval (bit 10).
// Input: w0 = flags (0 = statement, 1 = explicit breakpoint()), x1 = optional Token* override (0 = COMP_POS)
.Lemit_dbg_safepoint:
    ldr x9, [x19, #COMP_DEBUG]
    tbz x9, #8, 9f
    tbnz x9, #10, 9f
    cbz x1, 0f
    mov x13, x1
    b 01f
0:
    ldr x10, [x19, #COMP_POS]
    ldr x11, [x19, #COMP_USER_TOK]
    cmp x10, x11
    b.lo 9f
    ldr x12, [x19, #COMP_TOK_CNT]
    cmp x10, x12
    b.hs 9f
    ldr x13, [x19, #COMP_TOKS]
    add x13, x13, x10, lsl #5
    ldr w14, [x13, #TOK_KIND_OFF]
    cbz w14, 9f
    cmp w14, #TOK_RBRACE
    b.eq 9f
    cmp w14, #TOK_SEMI
    b.eq 9f
01:

    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0
    ldr x21, [x13, #TOK_PTR_OFF]

    ldr x14, [x19, #COMP_SRC_PTR]
    ldr x15, [x19, #COMP_SRC_LEN]
    add x15, x14, x15
    mov x22, #1
    cmp x21, x14
    b.lo 2f
    cmp x21, x15
    b.hs 2f
    ldr w22, [x13, #TOK_LINE_OFF]
2:
    ldr x9, [x19, #COMP_CUR_FN_IDX]
    cmp x9, #0
    b.lt 3f
    add x10, x19, #COMP_FNS_OFF
    add x10, x10, x9, lsl #6
    ldr x1, [x10, #FNDEF_PTR_OFF]
    ldr w2, [x10, #FNDEF_LEN_OFF]
    uxtw x2, w2
    b 4f
3:
    adrp x1, .Ls_main_sym@PAGE
    add x1, x1, .Ls_main_sym@PAGEOFF
    mov x2, #6
4:
    mov x0, x22
    ldr x3, [x19, #COMP_SCOPE_PTR]
    ldr x4, [x19, #COMP_SCOPE_N]
    uxtw x5, w20
    bl _rush_dbg_add_site
    mov x23, x0

    mov w0, #0
    mov x1, x23
    bl .Lemit_mov64
    movz w0, #0xAA1D, lsl #16       // mov x1, x29
    movk w0, #0x03E1
    bl .Lemit
    movz w0, #0xAA13, lsl #16       // mov x2, x19
    movk w0, #0x03E2
    bl .Lemit
    adrp x0, _rush_dbg_hook@GOTPAGE
    ldr x0, [x0, _rush_dbg_hook@GOTPAGEOFF]
    bl .Lemit_local_call

    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
9:
    ret

// Publish compiled specializations to debugger dispatch table, or record __rush_dbg_eval__.
// Input: x19 = RushComp*
.Ldbg_post_compile:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]

    ldr x20, [x19, #COMP_NSPECS]
    mov x21, #0
    ldr x22, [x19, #COMP_CODE]
    ldr x23, [x19, #COMP_DEBUG]
1:
    cmp x21, x20
    b.hs 9f
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    add x24, x2, x21, lsl #5
    ldr x4, [x24, #FNSPEC_CODE_OFF]
    ldr x5, [x24, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 8f
    ldr w3, [x24, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 8f

    add x25, x22, x4, lsl #2        // code_addr
    add x6, x19, #COMP_FNS_OFF
    add x26, x6, x3, lsl #6         // FnDef*

    tbnz x23, #10, 5f
    ldr x0, [x26, #FNDEF_PTR_OFF]
    ldr w1, [x26, #FNDEF_LEN_OFF]
    uxtw x1, w1
    add x7, x19, #COMP_MASKS_OFF
    add x7, x7, x21, lsl #4
    ldp x2, x3, [x7]
    mov x4, x25
    bl _rush_dbg_publish_fn
    b 8f
5:
    ldr w6, [x26, #FNDEF_LEN_OFF]
    cmp w6, #17
    b.ne 8f
    ldr x0, [x26, #FNDEF_PTR_OFF]
    adrp x1, .Ls_dbg_eval_fn@PAGE
    add x1, x1, .Ls_dbg_eval_fn@PAGEOFF
    mov x2, #17
    bl _memcmp
    cbnz w0, 8f
    mov x0, x25
    ldr x1, [x24, #FNSPEC_RET_TY_OFF]
    bl _rush_dbg_set_eval_target
    b 9f
8:
    add x21, x21, #1
    b 1b
9:
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret


// =========================================================================
// Inline Assembly Mini-Assembler for ARM64:
// int .Lasm_emit_str_arm64(const char *x0_ptr, uint32_t w1_len) -> 0 ok, -1 err
// =========================================================================
.Lasm_parse_u64:
    // x0=p, x1=end -> x0=val, x1=next_p
    mov x2, #0
    cmp x0, x1
    b.hs 9f
    // Check 0x / 0X prefix
    ldrb w3, [x0]
    cmp w3, #'0'
    b.ne 2f
    add x4, x0, #1
    cmp x4, x1
    b.hs 2f
    ldrb w3, [x4]
    cmp w3, #'x'
    b.eq 1f
    cmp w3, #'X'
    b.ne 2f
1:
    add x0, x0, #2
11:
    cmp x0, x1
    b.hs 9f
    ldrb w3, [x0]
    cmp w3, #'0'
    b.lo 9f
    cmp w3, #'9'
    b.ls 12f
    cmp w3, #'a'
    b.lo 13f
    cmp w3, #'f'
    b.hi 9f
    sub w3, w3, #('a' - 10)
    b 14f
13:
    cmp w3, #'A'
    b.lo 9f
    cmp w3, #'F'
    b.hi 9f
    sub w3, w3, #('A' - 10)
    b 14f
12:
    sub w3, w3, #'0'
14:
    lsl x2, x2, #4
    orr x2, x2, x3
    add x0, x0, #1
    b 11b
2:
    cmp x0, x1
    b.hs 9f
    ldrb w3, [x0]
    cmp w3, #'0'
    b.lo 9f
    cmp w3, #'9'
    b.hi 9f
    mov x4, #10
    mul x2, x2, x4
    sub w3, w3, #'0'
    add x2, x2, x3
    add x0, x0, #1
    b 2b
9:
    mov x1, x0
    mov x0, x2
    ret

// x0=s, x1=slen, x2=lit, x3=litlen -> w0=1 if exact match else 0
.Lasm_eq:
    cmp x1, x3
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x2
    mov x2, x3
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

// x0=s, x1=slen, x2=pfx, x3=pfxlen -> w0=1 if starts with pfx else 0
.Lasm_pfx:
    cmp x1, x3
    b.lo 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x2
    mov x2, x3
    bl _memcmp
    cmp w0, #0
    cset w0, eq
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #0
    ret

.Lasm_emit_str_arm64:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    mov x20, x0                     // cur
    add x21, x0, w1, uxtw           // end

.Lasm64_loop:
    // Skip whitespace and ';'
    cmp x20, x21
    b.hs .Lasm64_ok
    ldrb w9, [x20]
    cmp w9, #' '
    b.eq 1f
    cmp w9, #'\t'
    b.eq 1f
    cmp w9, #'\n'
    b.eq 1f
    cmp w9, #'\r'
    b.eq 1f
    cmp w9, #';'
    b.ne 2f
1:
    add x20, x20, #1
    b .Lasm64_loop
2:
    mov x22, x20                    // stmt start
3:
    cmp x20, x21
    b.hs 4f
    ldrb w9, [x20]
    cmp w9, #';'
    b.eq 4f
    cmp w9, #'\n'
    b.eq 4f
    add x20, x20, #1
    b 3b
4:
    mov x23, x20                    // stmt end (trim trailing spaces)
5:
    cmp x23, x22
    b.ls 6f
    sub x9, x23, #1
    ldrb w10, [x9]
    cmp w10, #' '
    b.eq 51f
    cmp w10, #'\t'
    b.eq 51f
    cmp w10, #'\r'
    b.ne 6f
51:
    mov x23, x9
    b 5b
6:
    sub x24, x23, x22               // stmt len
    cbz x24, .Lasm64_loop

    // Check `.word <val>`
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_word@PAGE
    add x2, x2, .Ls_asm_word@PAGEOFF
    mov x3, #5
    bl .Lasm_pfx
    cbz w0, .Lasm64_chk_nop
    add x0, x22, #5
.Lasm64_word_sp:
    cmp x0, x23
    b.hs .Lasm64_err
    ldrb w9, [x0]
    cmp w9, #' '
    b.eq 7f
    cmp w9, #'\t'
    b.ne 8f
7:
    add x0, x0, #1
    b .Lasm64_word_sp
8:
    mov x1, x23
    bl .Lasm_parse_u64
    bl .Lemit
    b .Lasm64_loop

.Lasm64_chk_nop:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_nop@PAGE
    add x2, x2, .Ls_asm_nop@PAGEOFF
    mov x3, #3
    bl .Lasm_eq
    cbz w0, 10f
    movz w0, #0x201F
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
10:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_dmb@PAGE
    add x2, x2, .Ls_asm_dmb@PAGEOFF
    mov x3, #7
    bl .Lasm_eq
    cbz w0, 11f
    movz w0, #0x3BBF
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
11:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_isb@PAGE
    add x2, x2, .Ls_asm_isb@PAGEOFF
    mov x3, #3
    bl .Lasm_eq
    cbz w0, 12f
    movz w0, #0x3FDF
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
12:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_yield@PAGE
    add x2, x2, .Ls_asm_yield@PAGEOFF
    mov x3, #5
    bl .Lasm_eq
    cbz w0, 13f
    movz w0, #0x203F
    movk w0, #0xD503, lsl #16
    bl .Lemit
    b .Lasm64_loop
13:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_cntvct@PAGE
    add x2, x2, .Ls_asm_cntvct@PAGEOFF
    mov x3, #6
    bl .Lasm_eq
    cbnz w0, 131f
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mrs_cnt@PAGE
    add x2, x2, .Ls_asm_mrs_cnt@PAGEOFF
    mov x3, #18
    bl .Lasm_eq
    cbz w0, 14f
131:
    movz w0, #0xE040
    movk w0, #0xD53B, lsl #16
    bl .Lemit
    b .Lasm64_loop
14:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_add_r@PAGE
    add x2, x2, .Ls_asm_add_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 15f
    movz w0, #0x0000
    movk w0, #0x8B01, lsl #16
    bl .Lemit
    b .Lasm64_loop
15:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_sub_r@PAGE
    add x2, x2, .Ls_asm_sub_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 16f
    movz w0, #0x0000
    movk w0, #0xCB01, lsl #16
    bl .Lemit
    b .Lasm64_loop
16:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mul_r@PAGE
    add x2, x2, .Ls_asm_mul_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 17f
    movz w0, #0x7C00
    movk w0, #0x9B01, lsl #16
    bl .Lemit
    b .Lasm64_loop
17:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_and_r@PAGE
    add x2, x2, .Ls_asm_and_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 18f
    movz w0, #0x0000
    movk w0, #0x8A01, lsl #16
    bl .Lemit
    b .Lasm64_loop
18:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_orr_r@PAGE
    add x2, x2, .Ls_asm_orr_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 19f
    movz w0, #0x0000
    movk w0, #0xAA01, lsl #16
    bl .Lemit
    b .Lasm64_loop
19:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_eor_r@PAGE
    add x2, x2, .Ls_asm_eor_r@PAGEOFF
    mov x3, #14
    bl .Lasm_eq
    cbz w0, 20f
    movz w0, #0x0000
    movk w0, #0xCA01, lsl #16
    bl .Lemit
    b .Lasm64_loop
20:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_neg@PAGE
    add x2, x2, .Ls_asm_neg@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 21f
    movz w0, #0x03E0
    movk w0, #0xCB00, lsl #16
    bl .Lemit
    b .Lasm64_loop
21:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_rbit@PAGE
    add x2, x2, .Ls_asm_rbit@PAGEOFF
    mov x3, #11
    bl .Lasm_eq
    cbz w0, 22f
    movz w0, #0x0000
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
22:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_clz@PAGE
    add x2, x2, .Ls_asm_clz@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 23f
    movz w0, #0x1000
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
23:
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_rev@PAGE
    add x2, x2, .Ls_asm_rev@PAGEOFF
    mov x3, #10
    bl .Lasm_eq
    cbz w0, 24f
    movz w0, #0x0C00
    movk w0, #0xDAC0, lsl #16
    bl .Lemit
    b .Lasm64_loop
24:
    // mov x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_mov_i@PAGE
    add x2, x2, .Ls_asm_mov_i@PAGEOFF
    mov x3, #9
    bl .Lasm_pfx
    cbz w0, 25f
    add x0, x22, #9
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFFF
    movz w0, #0xD280, lsl #16
    orr w0, w0, w9, lsl #5
    bl .Lemit
    b .Lasm64_loop
25:
    // add x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_add_i@PAGE
    add x2, x2, .Ls_asm_add_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 26f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFF
    movz w0, #0x9100, lsl #16
    orr w0, w0, w9, lsl #10
    bl .Lemit
    b .Lasm64_loop
26:
    // sub x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_sub_i@PAGE
    add x2, x2, .Ls_asm_sub_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 27f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #0xFFF
    movz w0, #0xD100, lsl #16
    orr w0, w0, w9, lsl #10
    bl .Lemit
    b .Lasm64_loop
27:
    // lsl x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_lsl_i@PAGE
    add x2, x2, .Ls_asm_lsl_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, 28f
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #63
    mov w10, #64
    sub w10, w10, w9
    and w10, w10, #63               // immr = (64 - shift) & 63
    mov w11, #63
    sub w11, w11, w9                // imms = 63 - shift
    movz w0, #0xD340, lsl #16
    orr w0, w0, w10, lsl #16
    orr w0, w0, w11, lsl #10
    bl .Lemit
    b .Lasm64_loop
28:
    // lsr x0, x0, #imm
    mov x0, x22
    mov x1, x24
    adrp x2, .Ls_asm_lsr_i@PAGE
    add x2, x2, .Ls_asm_lsr_i@PAGEOFF
    mov x3, #13
    bl .Lasm_pfx
    cbz w0, .Lasm64_err
    add x0, x22, #13
    mov x1, x23
    bl .Lasm_parse_u64
    and w9, w0, #63
    movz w0, #0xFC00
    movk w0, #0xD340, lsl #16
    orr w0, w0, w9, lsl #16
    bl .Lemit
    b .Lasm64_loop

.Lasm64_ok:
    mov w0, #0
    b .Lasm64_ret
.Lasm64_err:
    mov w0, #-1
.Lasm64_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
