// One private debugger mapping per CLI run. No mutable global state.
// A generation survives as long as a frame can point into its image.
#define DB_VERSIONS 64
#define DB_BP_LIMIT 256
#define DB_FRAMES 1024
#define DB_CMD_SIZE 8192

#define DG_OWNER 0
#define DG_PROGRAM 8
#define DG_PREFIX 16
#define DG_COUNT 20
#define DG_NAMES 24
#define DG_TARGETS (DG_NAMES+NAME_SIZE*NAME_LIMIT)
#define DG_RECORDS (DG_TARGETS+8*FN_LIMIT)
#define DG_SIZE (DG_RECORDS+DF_SIZE*FN_LIMIT)

#define DF_NAME 0
#define DF_START 8
#define DF_END 12
#define DF_RESULT 16
#define DF_ARITY 20
#define DF_TYPES 24
#define DF_MUT (DF_TYPES+2*PARAM_LIMIT)
#define DF_SIZE (DF_MUT+8)

#define DB_HOOK 0
#define DB_ACTIVE 8
#define DB_THREAD 16
#define DB_PATH 24
#define DB_LENGTH 32
#define DB_FLAGS 40
#define DB_GENERATION 44
#define DB_DEPTH 48
#define DB_TARGET 52
#define DB_MODE 56
#define DB_NUM_BP 60
#define DB_FP 64
#define DB_SITE 72
#define DB_ARENA_END 80
#define DB_KEY 88
#define DB_ARG 96
#define DB_VALUE 104
#define DB_LINE 120
#define DB_STOPS 116
#define DB_BREAKS 128
#define DB_STACK (DB_BREAKS+DB_BP_LIMIT*4)
#define DB_INPUT (DB_STACK+DB_FRAMES*16)
#define DB_SOURCE (DB_INPUT+DB_CMD_SIZE)
#define DB_TEMP (DB_SOURCE+MAX_SOURCE+16)
#define DB_GENS (DB_TEMP+MAX_SOURCE+16)
#define DB_SIZE (DB_GENS+DB_VERSIONS*DG_SIZE)
#define DB_RUN 0
#define DB_STEP 1
#define DB_NEXT 2
#define DB_FINISH 3

// Read-only statement metadata, embedded behind a jump in the code.
#define DS_GEN 0
#define DS_NAME 8
#define DS_LINE 16
#define DS_COUNT 20
#define DS_BP 24
#define DS_LOCALS 32
#define DBL_NAME 0
#define DBL_TYPE 8
#define DBL_SLOT 12
#define DBL_MUT 14
#define DBL_SIZE 16
