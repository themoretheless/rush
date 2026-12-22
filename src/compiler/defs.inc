#ifndef RUSH_ASM_DEFS_INC
#define RUSH_ASM_DEFS_INC

// macOS ARM64 Darwin Verified System Constants
#define SYS_SC_NPROCESSORS_ONLN 58
#define SYS_CLOCK_MONOTONIC_RAW 4
#define SYS_O_RDONLY            0
#define SYS_O_NONBLOCK          4
#define WRITE_CHUNK_BYTES       512     // stack buffer of the escaping writers
#define SYS_SEEK_SET            0
#define SYS_SEEK_END            2
#define SYS_PROT_RWX            7
#define SYS_MAP_JIT_FLAGS       0x1802

// Pool & Concurrency Sizes
#define RUSH_MAX_WORKERS        128
#define RUSH_DEQUE_CAP          4096
#define RUSH_DEQUE_MASK         4095
#define RUSH_GLOBAL_CAP         16384

// Worker Deque layout (size = 64 + 64 + 4096*16 = 65664 bytes, 64B aligned)
#define DQ_TOP_OFF              0
#define DQ_BOT_OFF              64
#define DQ_BUF_OFF              128
#define DQ_SIZE                 65664

// Structured Task Group layout (size = 64 bytes)
#define GRP_CANCEL_OFF          0
#define GRP_ACTIVE_OFF          4
#define GRP_CLEANUP_HEAD_OFF    8       // linked list of task slabs (slab[0] = next)
#define GRP_PREV_OFF            16
#define GRP_SLAB_CUR_OFF        24      // next free RushJitTask* in active slab
#define GRP_SLAB_END_OFF        32      // end of active slab
#define GRP_SLAB_LOCK_OFF       40      // os_unfair_lock (4 bytes)
#define GRP_SIZE                64
#define TASK_SLAB_BYTES         8192    // 64B header + 63 * 128B task slots
#define TASK_SLAB_FIRST_OFF     64
#define TASK_SLAB_END_OFF       (64 + 63 * TASK_SIZE) // 8128

// Async JIT Task layout (size = 128 bytes, 64B aligned)
#define TASK_DONE_OFF           0
#define TASK_CANCEL_OFF         4
#define TASK_RESULT_OFF         8
#define TASK_GROUP_OFF          16
#define TASK_FN_OFF             24
#define TASK_ARG0_OFF           32
#define TASK_ARG1_OFF           40
#define TASK_ARG2_OFF           48
#define TASK_ARG3_OFF           56
#define TASK_NEXT_OFF           64
#define TASK_IS_FLOAT_OFF       72
#define TASK_CLAIMED_OFF        76
#define TASK_WAITERS_OFF        80      // atomic head: 0=none, 1=WAITERS_DONE, else Fiber*
#define TASK_SIZE               128

// Stackful Fiber layout (160 KiB total = 16 KiB metadata page + 16 KiB PROT_NONE guard + 128 KiB stack)
#define FIBER_GUARD_OFF         16384
#define FIBER_GUARD_SIZE        16384
#define FIBER_STACK_SIZE        163840
#define FIBER_POOL_MAX          64
#define FIBER_CTX_OFF           0       // 176B: x19..x28, x29, x30, sp, d8..d15
#define FIBER_SCHED_CTX_OFF     176     // 176B
#define FIBER_TASK_OFF          352
#define FIBER_PARK_FN_OFF       360
#define FIBER_PARK_ARG_OFF      368
#define FIBER_WAIT_NEXT_OFF     376
#define FIBER_IO_RES_OFF        384
#define FIBER_POOL_NEXT_OFF     392
#define FIBER_WAIT_TASK_OFF     400
#define FIBER_REGION_OFF        408

// Darwin ARM64 kqueue, pollfd, mmap & errno constants
#define KEVENT_SIZE             32
#define KEV_IDENT_OFF           0
#define KEV_FILTER_OFF          8
#define KEV_FLAGS_OFF           10
#define KEV_FFLAGS_OFF          12
#define KEV_DATA_OFF            16
#define KEV_UDATA_OFF           24
#define EVFILT_READ             -1
#define EVFILT_WRITE            -2
#define EVFILT_TIMER            -7
#define EVFILT_USER             -10
#define EV_ADD                  0x1
#define EV_DELETE               0x2
#define EV_ONESHOT              0x10
#define EV_CLEAR                0x20
#define EV_EOF                  0x8000
#define EV_ERROR                0x4000
#define NOTE_TRIGGER            0x1000000
#define PROT_RW                 3
#define MAP_PRIV_ANON           0x1002
#define EAGAIN                  35
#define EINTR                   4
#define EINPROGRESS             36
#define ETIMEDOUT               60
#define RUSH_SSL_DYLIB          "/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib"

// Shared LocalEntry offsets (used by jit_compiler.S and debugger.S)
#define LOC_HASH_OFF            0
#define LOC_PTR_OFF             8
#define LOC_LEN_OFF             16
#define LOC_TY_OFF              20
#define LOC_SLOT_OFF            24
#define LOC_MUT_OFF             28
#define LOC_MUT_BIT             1       // bit 0: mut (reassignable)
#define LOC_MOVED_BIT           2       // bit 1: moved/frozen (dead until reassigned)
#define LOC_UNDECL_BIT          4       // bit 2: declared on some paths only (unreadable until declared again)
#define LOC_SIZE                32

// Shared RushAsmProg offsets (used by jit_compiler.S and debugger.S)
#define PROG_CODE_OFF           0
#define PROG_RET_TY_OFF         8
#define PROG_BYTES_OFF          16
#define PROG_STR_HEAD_OFF       24
#define PROG_MODE_OFF           32
#define PROG_BITS_OFF           40
#define PROG_SYMTAB_OFF         48
#define PROG_NSYMS_OFF          56
#define PROG_SIZE               64
#define POLLIN                  0x1
#define POLLOUT                 0x4
#define POLLERR                 0x8
#define POLLHUP                 0x10

// Separate the two hot counters and read-mostly metadata by 128 bytes.
#define CH_ENQ_OFF              0
#define CH_DEQ_OFF              128
#define CH_CLOSED_OFF           256
#define CH_CAP_OFF              264
#define CH_MASK_OFF             272
#define CH_SLOTS_OFF            280
#define CH_PAUSE_OFF            288     // u32, initial retry delay
#define CH_YIELD_OFF            292     // u32, delay before sched_yield
#define CH_LIMIT_OFF            296     // u64, dynamic soft capacity limit [1..cap]
#define CH_SIZE                 384
// Per slot (16 bytes): [0]=seq, [8]=val
#define CH_SLOT_SIZE            16
#define CH_SLOT_SEQ_OFF         0
#define CH_SLOT_VAL_OFF         8

#define MAX_RELOCS              65536
#define MAX_RETURNS             128

// Token layout (32 bytes):
// [0]=kind (u32), [4]=len (u32), [8]=ptr (const char*), [16]=i64_val / f64_bits / hash (u64),
// [24]=saw_nl (u32, 0 or 1), [28]=line (u32, 1-based source line)
#define TOK_KIND_OFF            0
#define TOK_LEN_OFF             4
#define TOK_PTR_OFF             8
#define TOK_VAL_OFF             16
#define TOK_EXTRA_OFF           24
#define TOK_LINE_OFF            28
#define TOK_SIZE                32

// Token Kinds
#define TOK_EOF                 0
#define TOK_INT                 1
#define TOK_FLOAT               2
#define TOK_IDENT               3
#define TOK_STRING              4

#define TOK_KW_FN               10
#define TOK_KW_ASYNC            11
#define TOK_KW_AWAIT            12
#define TOK_KW_SPAWN            13
#define TOK_KW_LET              14
#define TOK_KW_MUT              15
#define TOK_KW_READONLY         16
#define TOK_KW_IF               17
#define TOK_KW_ELSE             18
#define TOK_KW_WHILE            19
#define TOK_KW_FOR              20
#define TOK_KW_IN               21
#define TOK_KW_RETURN           22
#define TOK_KW_BREAK            23
#define TOK_KW_TRUE             24
#define TOK_KW_FALSE            25
#define TOK_KW_STRUCT           26
#define TOK_KW_ENUM             27
#define TOK_KW_MATCH            28
#define TOK_KW_REGION           29

#define TOK_LPAREN              30
#define TOK_RPAREN              31
#define TOK_LBRACE              32
#define TOK_RBRACE              33
#define TOK_LBRACKET            34
#define TOK_RBRACKET            35
#define TOK_COMMA               36
#define TOK_SEMI                37
#define TOK_COLON               38
#define TOK_NEWLINE             39

#define TOK_PLUS                40
#define TOK_MINUS               41
#define TOK_STAR                42
#define TOK_SLASH               43
#define TOK_PERCENT             44
#define TOK_EQ                  45
#define TOK_EQEQ                46
#define TOK_NEQ                 47
#define TOK_LT                  48
#define TOK_LE                  49
#define TOK_GT                  50
#define TOK_GE                  51
#define TOK_AND                 52
#define TOK_OR                  53
#define TOK_BANG                54
#define TOK_PLUS_EQ             55
#define TOK_MINUS_EQ            56
#define TOK_STAR_EQ             57
#define TOK_SLASH_EQ            58
#define TOK_PIPE                59
#define TOK_FAT_ARROW           60
#define TOK_ARROW               61
#define TOK_DOT                 62
#define TOK_AMP                 63
#define TOK_CARET               64
#define TOK_SHL                 65
#define TOK_SHR                 66
#define TOK_PERCENT_EQ          67
#define TOK_KW_SCOPE            68
#define TOK_QUESTION            69
#define TOK_KW_IMPL             70
#define TOK_KW_TRAIT            71
#define TOK_KW_DYN              72
#define TOK_KW_TYPE             73
#define TOK_KW_CONTINUE         74
#define TOK_KW_LOOP             75
#define TOK_DOTDOT              76
#define TOK_DOTDOT_EQ           77
#define TOK_TILDE               78
#define TOK_AMP_EQ              79
#define TOK_PIPE_EQ             80
#define TOK_CARET_EQ            81
#define TOK_SHL_EQ              82
#define TOK_SHR_EQ              83
#define TOK_KW_AS               84
#define TOK_KW_IS               85

// Single-owner session region. Chunks beyond the primary are linked.
#define REGION_PRIMARY          0
#define REGION_USED             8
#define REGION_EXTRA            16
#define REGION_SIZE             24
#define REGION_CAPACITY         1048576

// Expression / variable types in direct ARM64 JIT
#define TY_INT                  0
#define TY_FLOAT                1
#define TY_ATOMIC_I64           3
#define TY_CHAN                 4
#define TY_I64_BUF              5
#define TY_F64_BUF              6
#define TY_U8_BUF               7
#define TY_STR                  8
#define TY_CLI_PRINTED          9
#define TY_F32_BUF              10
#define TY_RANGE                11
#define TY_STRUCT_BASE          16
// Argument classes in a builtin signature (see .Lemit_checked_gp). They
// share the nibble space of the value types above and are never a type.
#define SIG_BUF64               13      // i64_buf or f64_buf
#define SIG_BUF                 14      // any element buffer
#define SIG_NUM                 15      // int, or float converted to int
#define TY_CONST                8192
#define TY_TASK                 16384
#define TY_TASK_INT             (TY_TASK | TY_INT)
#define TY_TASK_FLOAT           (TY_TASK | TY_FLOAT)
#define TY_ARRAY                32768

// First-class Range runtime header (32 bytes):
// [0]=start (i64), [8]=end (i64), [16]=step (i64), [24]=flags (i64)
#define RNG_START_OFF           0
#define RNG_END_OFF             8
#define RNG_STEP_OFF            16
#define RNG_FLAGS_OFF           24
#define RNG_SIZE                32
#define RNG_INCL_BIT            1
#define RNG_FROM_END_START      2
#define RNG_FROM_END_END        4
#define RNG_OPEN_START          8
#define RNG_OPEN_END            16
#define RNG_REV_BIT             32

// Typed buffer runtime header (24 bytes): [0]=data, [8]=len, [16]=elem_size
#define BUF_DATA_OFF            0
#define BUF_LEN_OFF             8
#define BUF_ES_OFF              16
#define BUF_SIZE                24

// String literal runtime object: [0]=len (u64), [8]=bytes..., NUL-terminated
#define STR_LEN_OFF             0
#define STR_DATA_OFF            8

// Par range kind
#define PAR_KIND_SUM_I64        0
#define PAR_KIND_SUM_F64        1
#define PAR_KIND_COUNT          2
#define PAR_KIND_FOR            3

// Eval result struct (32 bytes):
// [0]=ok (i64), [8]=type (i64), [16]=val_bits (u64), [24]=jit_bytes (u64)
#define RES_OK_OFF              0
#define RES_TY_OFF              8
#define RES_VAL_OFF             16
#define RES_BYTES_OFF           24
#define RES_SIZE                32

// Compiler Diagnostic Error Codes
#define ERR_GENERIC             0
#define ERR_SYNTAX              1
#define ERR_NESTING             2
#define ERR_NUM_SUFFIX          3
#define ERR_UNDEFINED           10
#define ERR_USE_AFTER_MOVE      11
#define ERR_IMMUTABLE           12
#define ERR_PRIVATE             13
#define ERR_DUPLICATE           14
#define ERR_UNDECLARED          15
#define ERR_TYPE_MISMATCH       20
#define ERR_ARITY               21
#define ERR_FIELD               22
#define ERR_REGION_ESCAPE       30
#define ERR_MUT_ALIAS           31
#define ERR_CONCURRENCY         32
#define ERR_SCOPE_ESCAPE        33

#endif // RUSH_ASM_DEFS_INC
