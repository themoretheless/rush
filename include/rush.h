#ifndef RUSH_H
#define RUSH_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RUSH_ABI_VERSION 1

/* Expression / variable type tags returned in RushAsmResult.type. */
#define RUSH_TY_INT        0
#define RUSH_TY_FLOAT      1
#define RUSH_TY_ATOMIC_I64 3
#define RUSH_TY_CHAN       4
#define RUSH_TY_I64_BUF    5
#define RUSH_TY_F64_BUF    6
#define RUSH_TY_U8_BUF     7
#define RUSH_TY_STR        8
#define RUSH_TY_CLI_PRINT  9
#define RUSH_TY_F32_BUF    10
#define RUSH_TY_RANGE      11

/* Compiler / execution flags passed to rush_asm_compile and rush_asm_eval. */
#define RUSH_FLAG_DISASM    (1u << 0)
#define RUSH_FLAG_IO        (1u << 1)
#define RUSH_FLAG_STATUS    (1u << 2)
#define RUSH_FLAG_EMIT      (1u << 3)
#define RUSH_FLAG_CHECK     (1u << 4)
#define RUSH_FLAG_CLI       (1u << 5)
#define RUSH_FLAG_AI        (1u << 6)
#define RUSH_FLAG_INSPECT   (1u << 7)
#define RUSH_FLAG_DEBUG     (1u << 8)
#define RUSH_FLAG_CODE_MODE (1u << 12)
#define RUSH_FLAG_TEST      (1u << 13)

/* Opaque handles. */
typedef struct RushAsmProg RushAsmProg;
typedef struct RushSession RushSession;

/* Result layout returned by rush_asm_exec / rush_asm_eval (32 bytes). */
typedef struct RushAsmResult {
    int64_t  ok;
    int64_t  type;
    uint64_t val_bits;
    uint64_t jit_bytes;
} RushAsmResult;

/* Length-prefixed byte string passed to rush_asm_session_run_str. */
typedef struct RushAsmStr {
    uint64_t      len;
    unsigned char bytes[];
} RushAsmStr;

/* Typed buffer runtime header passed to byte/I/O kernels (24 bytes). */
typedef struct RushAsmBuf {
    void    *data;
    int64_t  len;
    int64_t  elem_size;
} RushAsmBuf;

/* Four-lane f64 dot-product result returned by rush_simd_vec4_dot4. */
typedef struct RushVec4Dot4 {
    double d0;
    double d1;
    double d2;
    double d3;
} RushVec4Dot4;

#if defined(__cplusplus)
static_assert(sizeof(RushAsmResult) == 32, "RushAsmResult must be 32 bytes");
static_assert(sizeof(RushAsmStr) == 8, "RushAsmStr header must be 8 bytes");
static_assert(offsetof(RushAsmStr, len) == 0, "RushAsmStr.len offset must be 0");
static_assert(offsetof(RushAsmStr, bytes) == 8, "RushAsmStr.bytes offset must be 8");
static_assert(sizeof(RushAsmBuf) == 24, "RushAsmBuf must be 24 bytes");
static_assert(offsetof(RushAsmBuf, data) == 0, "RushAsmBuf.data offset must be 0");
static_assert(offsetof(RushAsmBuf, len) == 8, "RushAsmBuf.len offset must be 8");
static_assert(offsetof(RushAsmBuf, elem_size) == 16, "RushAsmBuf.elem_size offset must be 16");
static_assert(sizeof(RushVec4Dot4) == 32, "RushVec4Dot4 must be 32 bytes");
#elif defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(RushAsmResult) == 32, "RushAsmResult must be 32 bytes");
_Static_assert(sizeof(RushAsmStr) == 8, "RushAsmStr header must be 8 bytes");
_Static_assert(offsetof(RushAsmStr, len) == 0, "RushAsmStr.len offset must be 0");
_Static_assert(offsetof(RushAsmStr, bytes) == 8, "RushAsmStr.bytes offset must be 8");
_Static_assert(sizeof(RushAsmBuf) == 24, "RushAsmBuf must be 24 bytes");
_Static_assert(offsetof(RushAsmBuf, data) == 0, "RushAsmBuf.data offset must be 0");
_Static_assert(offsetof(RushAsmBuf, len) == 8, "RushAsmBuf.len offset must be 8");
_Static_assert(offsetof(RushAsmBuf, elem_size) == 16, "RushAsmBuf.elem_size offset must be 16");
_Static_assert(sizeof(RushVec4Dot4) == 32, "RushVec4Dot4 must be 32 bytes");
#endif

/* Host callback signature for --code-mode tool dispatch. */
typedef RushAsmStr *(*RushCodeModeHandler)(const char *tool,
                                           size_t      tool_len,
                                           const char *args_json,
                                           size_t      args_len);

/* --- Shared & static library core C-ABI (librush_asm.dylib / .a) --- */

RushAsmProg *rush_asm_compile(const char *src, size_t len, uint32_t flags);
int          rush_asm_exec(RushAsmProg *prog, RushAsmResult *out);
void         rush_asm_free(RushAsmProg *prog);
void         rush_code_mode_set_handler(RushCodeModeHandler handler);

/* --- Static library extensions (librush_asm.a) --- */

int          rush_asm_eval(const char *src, size_t len, uint32_t flags, RushAsmResult *out);
int          rush_asm_try_constant(const RushAsmProg *prog, int64_t *out);
int          rush_asm_exec_i64_many(RushAsmProg *prog, int64_t *out, size_t n);

/* Synchronous stateful session API (init() + query(state, arg) -> int). */
RushSession *rush_asm_session_new(const char *source, size_t len);
int          rush_asm_session_run(RushSession *session, int64_t arg, int64_t *out);
int          rush_asm_session_run_str(RushSession *session, const RushAsmStr *key, int64_t *out);
void         rush_asm_session_free(RushSession *session);

/* RUSH_ABI_VERSION of the linked library: compare it with the header's. */
int          rush_abi_version(void);

/* NEON / FMA f64x4 dot-product kernels. */
double       rush_simd_vec4_dot(const double a[4], const double b[4]);
RushVec4Dot4 rush_simd_vec4_dot4(const double a0[4], const double b0[4],
                                 const double a1[4], const double b1[4],
                                 const double a2[4], const double b2[4],
                                 const double a3[4], const double b3[4]);
void         rush_simd_vec4_dot_many(double *out, const double *a, const double *b, size_t n);

/* Packed byte and I/O kernels. The caller supplies live headers, storage
 * and strings for the duration of a call. Byte buffers have elem_size 1,
 * integer tables have elem_size 8. A writable descriptor must be distinct
 * from every other argument. Its entire nonempty data span must be disjoint
 * from the other spans and headers. Adjacent spans and read-only aliases
 * are valid. Overlap errors return -22 before writing. A later invalid
 * row or span may leave a copied prefix. Invalid record counts return 0. */
int64_t      rush_io_concat8(RushAsmBuf *dst, int64_t off,
                             const RushAsmBuf *src, const RushAsmBuf *spans);
int64_t      rush_io_gather8(const RushAsmBuf *raw, const RushAsmBuf *spans,
                             const RushAsmBuf *ids, int64_t start, int64_t count,
                             RushAsmBuf *out, RushAsmBuf *x, RushAsmBuf *y);
int64_t      rush_io_ramp64(RushAsmBuf *out, int64_t start, int64_t count,
                            int64_t value, int64_t step, int64_t period);
int64_t      rush_io_token8(const RushAsmBuf *bytes, int64_t start, int64_t size,
                            const RushAsmBuf *lowercase_token);
int64_t      rush_io_words8(const RushAsmBuf *bytes, int64_t start, int64_t size,
                            RushAsmBuf *out);
int64_t      rush_asm_u8_count_records(const RushAsmBuf *buf, int64_t end,
                                       int64_t sep, const RushAsmStr *needle);

#ifdef __cplusplus
}
#endif

#endif /* RUSH_H */
