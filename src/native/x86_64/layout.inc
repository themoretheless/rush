#include "lazy_imports.inc"
#include "defs.inc"
// Immutable, widened range descriptor with cached unsigned element count.
#define RX_RLEN 8
#define RX_START (16+RNG_START_OFF)
#define RX_END (16+RNG_END_OFF)
#define RX_STEP (16+RNG_STEP_OFF)
#define RX_FLAGS (16+RNG_FLAGS_OFF)
#define RX_DEFERRED (RNG_FROM_END_START|RNG_FROM_END_END|RNG_OPEN_START|RNG_OPEN_END)
// Compiler registers: r13 context, r14 token, r15 output, r12d result type.
// The immutable descriptor copies code, size, result, feature bits and literal.
#define CODE 0
#define SIZE 8
#define RESULT 16
#define LIMIT 24
// Immutable JIT header, distinct from the compiler context above.
// A constant owns the literal slot, a local arena owns its byte bound.
#define RX_PAYLOAD 24
#define SOURCE 32
#define TOKENS 40
#define UNWIND 48
#define STACK_FLOOR 56
#define STD_TOKENS 64
#define STD_WORK 120
#define STD_MASK 128
#define STD_MATH 1
#define HEADER_SIZE 80
#define DEPTH 100
#define MAX_DEPTH 256
#define NFNS 72
#define NNAMES 80
#define NAME_BASE (SHORT_HASH+2*SHORT_SOURCE*4)
#define NAME_CAP (NAME_BASE+8)
#define LOCAL_NAMES (NAME_CAP+8)
#define FN_CAP (NAME_CAP+4)
#define F_DEFAULTS 128
#define F_PARAMS 8
#define F_ASYNC 116
#define F_LAMBDA 118
#define F_TASKS (F_DEFAULTS+4*PARAM_LIMIT)
#define F_DYN_TRANSFER (F_TASKS+2)
#define F_SCOPED (F_TASKS+4)
#define F_EXPLICIT (F_TASKS+8)
#define F_BOUND (F_EXPLICIT+8)
#define F_ACTUAL (F_BOUND+4*PARAM_LIMIT)
#define F_SCRATCH (F_ACTUAL+2*PARAM_LIMIT)
#define FN_SIZE (F_SCRATCH+8)
#define SCRATCH_USES 1
#define SCRATCH_BLOCKED 2
#define SCRATCH_SAFE 4
#define FN_LIMIT 2048
#define NAME_LIMIT 8192
#define NAME_SHIFT 7
#define NAME_SIZE (1<<NAME_SHIFT)
#if (NAME_LIMIT & (NAME_LIMIT-1)) || NAME_LIMIT+256 > 65536
#error "Name probes require a power of two and 16-bit bound arguments"
#endif
#define MAP_BASE 160
#define POOL_END 168
#define FIXUP_COUNT (STD_MASK+4)
#define FIXUPS 176
// Keep common source spans and name probes on the hot context page.
// One source byte yields at most one token. Imported names always use
// the full table, including when the importing expression is tiny.
#define SPANS (EN_CLOSE+8)
#define SHORT_SOURCE 64
#define TRACE_FIXUP (SPANS+8)
#define LOCK_KIND (TRACE_FIXUP+8)
#define ACTIVE_REGIONS (LOCK_KIND+4)
#define PRODUCT_END (ACTIVE_REGIONS+4)     // output position after a bare a*b
#define COLLAPSED (PRODUCT_END+8)          // last loop turned into a formula
#define SHORT_SPANS (COLLAPSED+8)
#define SHORT_HASH (SHORT_SPANS+SHORT_SOURCE*8)
#define FIXUP_LIMIT 65536
#define RX_EMIT 16
#define RX_STATUS 32
#define RX_CLI 64
#define RX_TOOLS 4096

// Source spans pack a byte offset and a capped length (0..257).
#define SOURCE_BITS 22
#define MAX_SOURCE (1<<SOURCE_BITS)
#if SOURCE_BITS > 23
#error "Token lengths need at least nine bits"
#endif
#define MAX_CODE 4194304
#ifndef SHORT_CODE
#define SHORT_CODE 32768
#endif
#define RX_CODE_FULL -2
// Local frame. One bit per slot, distinct rows for different shadow types.
#define LIVE 0
#define NSLOTS 8
#define FRAME_OWNER 12
#define LOOP 16
#define DEAD 24
#define RETTYPE 28
#define SLOTS 32
#define MOVED (SLOTS + 64*16)
#define TK_READONLY 122
#define ST_KIND 20
#define ST_READONLY 28
#define ST_READING 4
#define ST_NEEDS_COPY 8
#define F_MUT 112
#define F_READONLY 114
#define TYPE_PARAMS (MOVED + 8)
#define SUBSTITUTIONS (TYPE_PARAMS + 8)
#define PARAM_BASE (ARRAY_BASE*2)
#define PARAM_LIMIT 16
#define CALL_FLAGS (8+2*PARAM_LIMIT)
#define DYN_ARG_MASK 4
#define CALL_DYN_TRANSFER (CALL_FLAGS+DYN_ARG_MASK)
#define CALL_CAPTURE_BORROWS (CALL_FLAGS+8)
#define CALL_BORROWS (CALL_CAPTURE_BORROWS+8)
#define REGIONS (SUBSTITUTIONS + 4*PARAM_LIMIT)
#define REG_PARENT 0
#define REG_SLOT 8
#define REG_DEPTH 16
#define REG_LIVE 24
#define REG_KIND 32
#define LAMBDA_PARENT (REGIONS+8)
#define LAMBDA_FN (LAMBDA_PARENT+8)
#define BORROWED (LAMBDA_FN+8)
#define LOCAL_BYTES (BORROWED+8)
#define LOCAL_TRIPS (LOCAL_BYTES+4)
#define LOCAL_SLOT (LOCAL_TRIPS+4)
#define DISCARD_BLOCK (LOCAL_SLOT+4)
#define DEBUG_NAME (DISCARD_BLOCK+4)
#define FRAME_DYN_TRANSFER (DEBUG_NAME+4)
#define FRAME_HAS_MARK (FRAME_DYN_TRANSFER+2)
#define REGION_CALL_MARK (-8*(64+1))
#define FRESH_BUFFERS (FRAME_DYN_TRANSFER+4)
#define FRAME_SCRATCH (FRESH_BUFFERS+8)
#define STAGE_RETURNS (FRAME_SCRATCH+8)
#define STAGE_DEPTH (STAGE_RETURNS+8)
#define FRAME_SIZE (STAGE_DEPTH+8)
#define LAMBDA_BASE 65536
#define F_RESULT_TOKEN 32
#define F_NPARAMS 48
#define F_CODE_END 52
#define F_TPARAMS 120
#define NAME 0
#define TYPE 8
#define MUT 12
#define TK_INT_CAST 90
#define TK_FLOAT_CAST 91
#define TK_ABS 92
#define TK_SQRT 93
#define TK_ASM 94
#define TK_STRING 95
#define STEP 16
#define FEATURES 20
#define LITERAL 88
// Native x86_64 widens buffer elements to eight-byte slots. Keep a
// single demand-paged mapping and bound each reservation independently.
#define ARENA_SIZE (1024*1024*1024)
#define ARENA_OBJECT_LIMIT (256*1024*1024)
#if ARENA_OBJECT_LIMIT > ARENA_SIZE || ARENA_SIZE > 0x7fffffff
#error Invalid native arena bounds
#endif
#define TASK_TYPE TY_TASK
#define RX_IO 8
#define TK_LEN 96
#define TK_I64 97
#define TK_F64 98
#define TK_U8 99
#define TK_STR 100
#define TK_F32 102
#define NSTRUCTS 96
#define STRUCTS (LOCAL_NAMES+SHORT_SOURCE*NAME_SIZE)
#define STRUCT_LIMIT 176
#define ST_ARGS 544
#define ST_ARITY (ST_ARGS+8*4)
#define ST_ABSTRACT (ST_ARITY+4)
#define STRUCT_SIZE (ST_ABSTRACT+4)
#define ST_END 8
#define ST_COUNT 16
#define ST_FIELDS 32
#define TK_MUTEX 125
#define RX_MAY_FORK 524288
#define RX_REFLECTION 4194304
#define RX_HOST_CALL 1048576
#define RX_REPEAT_EFFECTS (4|RX_HOST_CALL|RX_IO|RX_TOOLS|RX_MAY_FORK|RX_TASKS|RX_GROUP)
#define RX_NO_MODULES 262144
#define RX_LOCKED 131072
#define TK_PAR_FOR 123
#define TK_CHUNKS 124
#define PAR_EACH 2
#define PAR_USE_ARENA 128
#define RX_CHUNK 65536
#define TK_ARRAY 103
#define ARRAY_BASE 256
#define OWNER 104
#define IMPL 112
#define TK_RANGE_ITER 104
// Extra fields in the session descriptor. The first 32 bytes remain a program.
#define RX_INIT 32
#define RX_QUERY 40
#define RX_ARENA 48
// Only a session holds an arena in its descriptor. Ordinary JIT images
// can record a shorter text extent when they carry a symbol table.
#define RX_TEXT_SIZE RX_ARENA
#define RX_STATE 56
#define RX_KEY 64
#define RX_BASE 72
#define RX_SESSION_SIZE HEADER_SIZE
#define COMPILE_INIT 136
#define COMPILE_QUERY COMPILE_INIT+8
#define COMPILE_KEY COMPILE_QUERY+8
#define TK_CHANNEL 105
#define TK_SEND 106
#define TK_RECV 107
#define TK_TRY_RECV 108
#define TK_CLOSE 109
#define TK_CAP 110
#define TK_LIMIT 111
#define TK_SET_LIMIT 112
#define TK_LENGTH 113
#define TK_ATOMIC 114
#define TK_LOAD 115
#define TK_STORE 116
#define TK_ADD 117
#define TK_SUB 118
#define TK_SWAP 119
#define TK_CAS 120
#define Q_LOCK 8
#define Q_CLOSED 12
#define Q_HEAD 16
#define Q_COUNT 24
#define Q_CAP 32
#define Q_LIMIT 40
#define Q_WAITERS 48
#define Q_VALUES (Q_WAITERS+8)
#define TK_TOOL 121

#include "traits_layout.inc"
#define RX_REPORT 0x1000000
#define RX_REPORT_JSON 0x2000000
#define ERR_TOKEN TRAITS_END
#define ERR_SUGGEST (ERR_TOKEN+8)
#define ERR_CODE (ERR_SUGGEST+8)
#define ERR_GOT (ERR_CODE+4)
#define ERR_EXPECT (ERR_GOT+4)
#define ERR_PARAM (ERR_EXPECT+4)
#define RX_INSPECT 0x4000000
#define CLI_DISASM 0x40000000
#define CLI_ARM64 0x80000000
#define RX_DEBUG 0x10000000
#define RX_DEBUG_JSON 0x20000000
// Lock reachability is compile-local. One bit per possible payload ID.
#define LOCK_NAME (ERR_PARAM+4)
#define LOCK_GRAPH (LOCK_NAME+8)
#define LOCK_TYPES (ARRAY_BASE+TY_STRUCT_BASE+STRUCT_LIMIT)
#define LOCK_STRIDE 64
#if LOCK_TYPES > 8*LOCK_STRIDE
#error "Lock reachability row too small"
#endif
#define INSPECT_COUNT (LOCK_GRAPH+LOCK_STRIDE*LOCK_TYPES)
#define FUNCTIONS ((INSPECT_COUNT+11)&-8)
#ifndef SHORT_FNS
#define SHORT_FNS 64
#endif
// Inclusive start and exclusive end in the active generated image.
#define PC_START 0
#define PC_END 4
#define PC_LINE 8
#define PC_LEN 12
#define PC_NAME 16
// The arena header belongs to one execution, including its workers.
#define ARENA_CANCEL 8
#define ARENA_BUSY 12
#define ARENA_MARK 16
#define ARENA_WORKERS 24
#define ARENA_BOUND 32
#define ARENA_SESSION 40
#define ARENA_DATA (ARENA_SESSION+RX_SESSION_SIZE)
#define WORKER_LIMIT 256

// Enum specializations carry up to two type arguments and 32 variants.
#define EN_BASE (PARAM_BASE+2*PARAM_LIMIT)
#define EN_LIMIT 64
#define MUTEX_BASE (EN_BASE+EN_LIMIT)
#define TYPE_LIMIT (MUTEX_BASE+LOCK_TYPES)
// Function signatures use 16-bit IDs. Concrete receivers also serve as
// byte-sized dynamic tags. Reserve 0xff for unused trait arguments.
#if TY_STRUCT_BASE+STRUCT_LIMIT > ARRAY_BASE || TYPE_LIMIT > TY_CONST
#error "Overlapping native type ranges"
#endif
#define EN_NAME 0
#define EN_END 8
#define EN_COUNT 16
#define EN_ARITY 20
#define EN_ARG0 24
#define EN_ARG1 28
#define EN_PARAM0 32
#define EN_PARAM1 40
#define EN_FIELDS 48
#define EN_SIZE (EN_FIELDS+32*16)
#define EN_CLOSE (FIXUPS+8)
#define NENUMS 84
#define ENUMS (STRUCTS + STRUCT_SIZE*STRUCT_LIMIT)
#define ENUM_END (ENUMS+EN_LIMIT*EN_SIZE)

#define IO_NUMERIC 64
#define RX_METAL 0x08000000
#define IO_SIZE 48
#define IO_NAME 19

// AOT fixup payload. Values below REF_LOW address widened literals.
#define REF_LOW 0x10000000
#define REF_HIGH (REF_LOW+1)
#define REF_SPAWN (REF_LOW+2)
#define REF_WAIT (REF_LOW+3)
#define REF_CHANNEL (REF_LOW+4)
#define REF_TOOL (REF_LOW+5)
#define REF_IO 0x20000000
#define REF_MATH 0x30000000
#define REF_PARALLEL (REF_LOW+6)
#define REF_DIAGNOSTIC (REF_LOW+7)
#define REF_FMA (REF_LOW+10)
#define REF_CANCEL_CHECK (REF_LOW+11)
// Public buffer references point at length. Buffer storage and slice
// storage share one descriptor. Strings retain their inline encoding.
// Only lease-enabled programs attach a slot pointer to each descriptor.
#define BUF_OWNER -24
#define LEASE_SLICE 0
#define LEASE_VIEW -1
#define LEASE_ARRAY 16
#define BUF_DATA -16
#define BUF_INIT -8
#define RX_VIEWS 256
#define RX_LOCAL 512
#define RX_REGION 1024
#define RX_TASKS 2048
#define ZERO_BLOCK 128
#define LOCAL_SIZE 1024
#define LOCAL_EXTENT 8192
#define RX_EXTENDED 8388608
#define ARENA_IO 28
#define RX_LEASE 128
#define RX_TRACK 16384
#define REF_LEASE_BUFFER (REF_LOW+8)
#define REF_WAIT_MANY (REF_LOW+9)
// Non-session executions use the same feature word as the session header.
#define ARENA_FEATURES (ARENA_SESSION+FEATURES)
#define RX_GROUP 32768
#define RX_GROUP_MASK (RX_GROUP|RX_TASKS)
