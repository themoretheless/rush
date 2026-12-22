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
#define COMP_ASM_END_MAIN       3672  // word after the latest inline asm in the main code region
#define COMP_ASM_END_FN         3680  // word after the latest inline asm in the fn code region
#define COMP_STACK_LIMIT        3688  // lowest sp the recursive parser may reach (0 = unchecked)
#define COMP_ABORT_FP           3696  // compile driver frame RUSH_STACK_GUARD unwinds to
#define COMP_ABORT_REGS         3704  // the driver's x20..x28 at that point (72 bytes)
#define COMP_REDUCTIONS         3776  // loops .Lreduce_induction has collapsed so far
// Which locals every path has declared (jit/symbols.inc, LOC_UNDECL_BIT)
#define COMP_FLOW_EXIT          3784  // 1 after return/break/continue until the enclosing block ends
#define COMP_BLOCK_PRE          3792  // slots declared on every path where the innermost branch or loop began
#define COMP_BLOCK_END          3800  // slots declared where the latest block or if-chain ended (all ones: no way out)
#define COMP_RETYPED            3808  // slots whose type a `let` changed in place since the current else-arm began
#define COMP_SHADOWS            3816  // slots that took a name over for another type until their block ends
#define COMP_LOOP_KEEP          3824  // counters the current loop stored before its first test
#define COMP_SHADOW_SEQ         3832  // names taken over so far: a loop that did it is not for the loop backend
#define COMP_CALL_SEQ           3840  // plain calls of program functions compiled so far (COMP_CALL_HINTS)
#define COMP_DISASM             3848  // 1 when compiled with --disasm: the loop backend names what it left alone
// AOT placeholder words: kind in the high half, COMP_AOT_EXTERNALS index in the low half
#define AOT_CALL                0x0200
#define AOT_LITERAL             0x0201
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
// The specialization each plain call went to, for the loop backend, which
// reads the tokens of a loop a second time. Direct mapped by token index.
#define COMP_CALL_HINTS         5111808 // 0x4E0000: 512 * 16 = 8192B
#define CALL_HINTS              512
#define HINT_TOK                0       // u32 token of the function name
#define HINT_SPEC               4       // u16 specialization the call went to
#define HINT_RET                6       // u16 type of the result as the call saw it
#define HINT_SEQ                8       // u32 COMP_CALL_SEQ when written, never 0
#define HINT_SCOPE              12      // u32 COMP_SCOPE_PTR: which body was being compiled
#define COMP_IR_OFF             5242880 // 1 MiB working area of the loop backend (ir/data.inc)
#define COMP_SIZE               6291456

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
.Ls_tensor_iter:    .asciz "tensor_iter"
.Ls_tensor_type:    .asciz "Tensor"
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
.Ls_vec4_dot_many:  .asciz "vec4_dot_many"
.Ls_vec4_dot4:      .asciz "vec4_dot4"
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
#include "../inspect_strings.inc"

.Ls_at_line:        .asciz "rush-asm: line "
.Ls_at_column:      .asciz ", column "
.Ls_at_param:       .asciz ", incompatible type for argument "
.Ls_bad_token:       .asciz "rush-asm: error near source byte "
.Ls_disasm_hdr:     .asciz "=== ARM64 JIT Disassembly ===\n"
.Ls_disasm_main:    .asciz "<main>:\n"
.Ls_disasm_fn:      .asciz "<fn "
.Ls_disasm_fn_end:  .asciz ">:\n"
.Ls_disasm_pre:     .asciz "  0x"
.Ls_loop_at:        .asciz "; loop at "
.Ls_loop_stop:      .asciz " is left to the first pass: stopped at "
.Ls_loop_fit:       .asciz " is left to the first pass: understood, but it does not fit\n"
.Ls_loop_spilled:   .asciz " keeps some values on the stack\n"
.Ls_loop_colon:     .asciz ":"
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
