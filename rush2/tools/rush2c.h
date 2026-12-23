// What the C text of rush2c.py needs: checks, conversions, memory, reductions. The meaning is that of docs/ir.md.
#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#pragma STDC FP_CONTRACT OFF

#ifndef TRAP
#define TRAP(line) (fprintf(stderr, "check failed in line %d\n", line), abort())
#endif
#define CHECK(c, line) do { if (!(c)) TRAP(line); } while (0)
typedef struct { int64_t a, b; } Range;

#ifdef FAST
#define IDX(i, n, line) (i)
#define SLICE(a, b, n, line) (void)0
#else
#define IDX(i, n, line) ({ int64_t i__ = (i); if ((uint64_t)i__ >= (uint64_t)(n)) TRAP(line); i__; })
#define SLICE(a, b, n, line) CHECK(0 <= (a) && (a) <= (b) && (b) <= (n), line)
#endif

#define ADD_I(a, b, line) ({ int64_t r__; if (__builtin_add_overflow((int64_t)(a), (int64_t)(b), &r__)) TRAP(line); r__; })
#define SUB_I(a, b, line) ({ int64_t r__; if (__builtin_sub_overflow((int64_t)(a), (int64_t)(b), &r__)) TRAP(line); r__; })
#define MUL_I(a, b, line) ({ int64_t r__; if (__builtin_mul_overflow((int64_t)(a), (int64_t)(b), &r__)) TRAP(line); r__; })
#define ADD_U(a, b, line) ({ uint64_t r__; if (__builtin_add_overflow((uint64_t)(a), (uint64_t)(b), &r__)) TRAP(line); r__; })
#define SUB_U(a, b, line) ({ uint64_t r__; if (__builtin_sub_overflow((uint64_t)(a), (uint64_t)(b), &r__)) TRAP(line); r__; })
#define MUL_U(a, b, line) ({ uint64_t r__; if (__builtin_mul_overflow((uint64_t)(a), (uint64_t)(b), &r__)) TRAP(line); r__; })
#define DIV_I(a, b, line) ({ int64_t b__ = (b); if (b__ == 0) TRAP(line); (int64_t)(a) / b__; })
#define REM_I(a, b, line) ({ int64_t b__ = (b); if (b__ == 0) TRAP(line); (int64_t)(a) % b__; })
#define DIV_U(a, b, line) ({ uint64_t b__ = (b); if (b__ == 0) TRAP(line); (uint64_t)(a) / b__; })
#define REM_U(a, b, line) ({ uint64_t b__ = (b); if (b__ == 0) TRAP(line); (uint64_t)(a) % b__; })
#define ABS_I(a, line) ({ int64_t a__ = (a); a__ < 0 ? SUB_I(0, a__, line) : a__; })
#define SHIFT(n, bits, line) ({ int64_t n__ = (n); CHECK((uint64_t)n__ < bits, line); n__; })
#define NARROW(T, x, line) ({ int64_t x__ = (x); T y__ = (T)x__; if ((int64_t)y__ != x__) TRAP(line); y__; })

// Checked conversions T(x): the range of an integer type in the source type
#define TO_X(T, lo, hi, x, line) ({ __auto_type x__ = (x); CHECK(x__ >= lo && x__ < hi, line); (T)x__; })
#define TO_I(x, line) _Generic((x), float: TO_X(int64_t, -0x1p63, 0x1p63, x, line), double: TO_X(int64_t, -0x1p63, 0x1p63, x, line), \
    uint64_t: ({ uint64_t u__ = (uint64_t)(x); CHECK(u__ >> 63 == 0, line); (int64_t)u__; }), default: (int64_t)(x))
#define TO_INT(x, line) TO_I(x, line)
#define TO_U64(x, line) _Generic((x), float: TO_X(uint64_t, 0.0, 0x1p64, x, line), double: TO_X(uint64_t, 0.0, 0x1p64, x, line), \
    default: ({ int64_t s__ = (int64_t)(x); CHECK(s__ >= 0, line); (uint64_t)s__; }))
#define TO_I32(x, line) _Generic((x), float: TO_X(int32_t, -0x1p31, 0x1p31, x, line), double: TO_X(int32_t, -0x1p31, 0x1p31, x, line), default: NARROW(int32_t, x, line))
#define TO_U32(x, line) _Generic((x), float: TO_X(uint32_t, 0.0, 0x1p32, x, line), double: TO_X(uint32_t, 0.0, 0x1p32, x, line), default: NARROW(uint32_t, x, line))
#define TO_U16(x, line) NARROW(uint16_t, x, line)
#define TO_U8(x, line) NARROW(uint8_t, x, line)
#define TO_I16(x, line) NARROW(int16_t, x, line)
#define TO_I8(x, line) NARROW(int8_t, x, line)
#define TO_F32(x, line) ((float)(x))
#define TO_F64(x, line) ((double)(x))

static inline uint32_t bits_u32_f32(float x) { uint32_t r; memcpy(&r, &x, 4); return r; }
static inline int32_t bits_i32_f32(float x) { int32_t r; memcpy(&r, &x, 4); return r; }
static inline float bits_f32_u32(uint32_t x) { float r; memcpy(&r, &x, 4); return r; }
static inline float bits_f32_i32(int32_t x) { float r; memcpy(&r, &x, 4); return r; }
static inline uint64_t bits_u64_f64(double x) { uint64_t r; memcpy(&r, &x, 8); return r; }
static inline int64_t bits_int_f64(double x) { int64_t r; memcpy(&r, &x, 8); return r; }
static inline double bits_f64_u64(uint64_t x) { double r; memcpy(&r, &x, 8); return r; }
static inline double bits_f64_int(int64_t x) { double r; memcpy(&r, &x, 8); return r; }

#if defined(__aarch64__)
static inline int32_t sat_i32_f32(float x) { return vcvts_s32_f32(x); }
static inline uint32_t sat_u32_f32(float x) { return vcvts_u32_f32(x); }
static inline int64_t sat_int_f64(double x) { return vcvtd_s64_f64(x); }
static inline uint64_t sat_u64_f64(double x) { return vcvtd_u64_f64(x); }
static inline int64_t sat_int_f32(float x) { return vcvtd_s64_f64((double)x); }
static inline int32_t sat_i32_f64(double x) { int64_t v = vcvtd_s64_f64(x); return v > INT32_MAX ? INT32_MAX : v < INT32_MIN ? INT32_MIN : (int32_t)v; }
#else
#define SATURATE(T, lo, hi, x) ((x) != (x) ? 0 : (x) <= lo ? (T)lo : (x) >= hi ? (T)((uint64_t)hi - 1) : (T)(x))
static inline int32_t sat_i32_f32(float x) { return x != x ? 0 : x < -0x1p31f ? INT32_MIN : x >= 0x1p31f ? INT32_MAX : (int32_t)x; }
static inline uint32_t sat_u32_f32(float x) { return !(x > 0) ? 0 : x >= 0x1p32f ? UINT32_MAX : (uint32_t)x; }
static inline int64_t sat_int_f64(double x) { return x != x ? 0 : x < -0x1p63 ? INT64_MIN : x >= 0x1p63 ? INT64_MAX : (int64_t)x; }
static inline uint64_t sat_u64_f64(double x) { return !(x > 0) ? 0 : x >= 0x1p64 ? UINT64_MAX : (uint64_t)x; }
static inline int64_t sat_int_f32(float x) { return sat_int_f64(x); }
static inline int32_t sat_i32_f64(double x) { return x != x ? 0 : x < -0x1p31 ? INT32_MIN : x >= 0x1p31 ? INT32_MAX : (int32_t)x; }
#endif

#define MINMAX(name, T) \
    static inline T MIN_##name(T a, T b) { return a < b ? a : b; } \
    static inline T MAX_##name(T a, T b) { return a > b ? a : b; }
MINMAX(INT, int64_t) MINMAX(U64, uint64_t) MINMAX(I32, int32_t) MINMAX(U32, uint32_t) MINMAX(U8, uint8_t) MINMAX(U16, uint16_t) MINMAX(I16, int16_t) MINMAX(I8, int8_t)

#define CLZ64(x) ({ uint64_t x__ = (uint64_t)(x); x__ ? __builtin_clzll(x__) : 64; })
#define CTZ64(x) ({ uint64_t x__ = (uint64_t)(x); x__ ? __builtin_ctzll(x__) : 64; })
#define CLZ32(x) ({ uint32_t x__ = (uint32_t)(x); x__ ? __builtin_clz(x__) : 32; })
#define CTZ32(x) ({ uint32_t x__ = (uint32_t)(x); x__ ? __builtin_ctz(x__) : 32; })
#define CLZ16(x) (CLZ32((uint16_t)(x)) - 16)
#define CLZ8(x) (CLZ32((uint8_t)(x)) - 24)
#define ROTL32(x, n) ({ uint32_t x__ = (x); int64_t n__ = (n) & 31; (x__ << n__) | (x__ >> (-n__ & 31)); })
#define ROTR32(x, n) ({ uint32_t x__ = (x); int64_t n__ = (n) & 31; (x__ >> n__) | (x__ << (-n__ & 31)); })
#define ROTL64(x, n) ({ uint64_t x__ = (x); int64_t n__ = (n) & 63; (x__ << n__) | (x__ >> (-n__ & 63)); })
#define ROTR64(x, n) ({ uint64_t x__ = (x); int64_t n__ = (n) & 63; (x__ >> n__) | (x__ << (-n__ & 63)); })

// Memory: a region that is reset as a whole, like the regions of the language
static char *region_base, *region_cur, *region_end;
static void *region_alloc(int64_t bytes) {
    bytes = (bytes + 63) & ~(int64_t)63;
    if (region_cur == 0 || region_cur + bytes > region_end) {
        int64_t size = bytes > (1 << 26) ? bytes : (1 << 26);
        region_base = region_cur = aligned_alloc(16384, (size_t)((size + 16383) & ~(int64_t)16383));
        region_end = region_base + size;
        if (region_base == 0) { fprintf(stderr, "out of memory\n"); abort(); }
    }
    void *p = region_cur;
    region_cur += bytes;
    return p;
}
static inline void region_reset(void) { region_cur = region_base; }
#define ALLOC(T, n) ((T *)region_alloc((int64_t)((n) > 0 ? (n) : 1) * (int64_t)sizeof(T)))
#define GROW(l, k) do { if ((l).n + (k) > (l).cap) { int64_t c_ = (l).cap * 2 > (l).n + (k) ? (l).cap * 2 : (l).n + (k); if (c_ < 8) c_ = 8; \
    void *q_ = region_alloc(c_ * (int64_t)sizeof *(l).p); if ((l).n) memcpy(q_, (l).p, (size_t)(l).n * sizeof *(l).p); (l).p = q_; (l).cap = c_; } } while (0)

// sorted() until std/core has its own: floats in total order
#define BEFORE(T, t, key) static int before_##t(const void *a, const void *b) { T x = *(const T *)a, y = *(const T *)b; return (key(x) > key(y)) - (key(x) < key(y)); }
#define SAME(x) (x)
#define KEY_F32(x) ({ int32_t k_ = bits_i32_f32(x); x != x ? INT32_MAX : k_ < 0 ? k_ ^ INT32_MAX : k_; })
#define KEY_F64(x) ({ int64_t k_ = bits_int_f64(x); x != x ? INT64_MAX : k_ < 0 ? k_ ^ INT64_MAX : k_; })
BEFORE(int64_t, int, SAME) BEFORE(uint64_t, u64, SAME) BEFORE(int32_t, i32, SAME) BEFORE(uint32_t, u32, SAME) BEFORE(float, f32, KEY_F32) BEFORE(double, f64, KEY_F64)

// What a loop adds up, spec 6.1: below 16 rounds in order, otherwise 32 lanes in blocks of 16384 rounds, whose totals are added in
// the same way. x: the values of the rounds.
#define ADD_UP(T, t, fmaT) \
    static T fold_##t(T *l) { for (int w = 16; w; w >>= 1) for (int j = 0; j < w; j++) l[j] += l[j + w]; return l[0]; } \
    static T add_up_##t(T v, const T *x, int64_t n) { \
        if (n < 16) { for (int64_t i = 0; i < n; i++) v += x[i]; return v; } \
        int64_t nb = (n + 16383) / 16384; T few[8], *b = nb <= 8 ? few : malloc((size_t)nb * sizeof(T)); \
        for (int64_t k = 0; k < nb; k++) { \
            T l[32]; for (int j = 0; j < 32; j++) l[j] = (T)-0.0; \
            int64_t i = k * 16384, e = n < i + 16384 ? n : i + 16384; \
            for (; i + 32 <= e; i += 32) for (int j = 0; j < 32; j++) l[j] += x[i + j]; \
            for (; i < e; i++) l[i & 31] += x[i]; \
            b[k] = fold_##t(l); } \
        v += add_up_##t((T)-0.0, b, nb); if (b != few) free(b); return v; } \
    static T dot_##t(const T *x, const T *y, int64_t n) { \
        if (n < 16) { T v = 0; for (int64_t i = 0; i < n; i++) v = fmaT(x[i], y[i], v); return v; } \
        int64_t nb = (n + 16383) / 16384; T few[8], *b = nb <= 8 ? few : malloc((size_t)nb * sizeof(T)); \
        for (int64_t k = 0; k < nb; k++) { \
            T l[32]; for (int j = 0; j < 32; j++) l[j] = (T)-0.0; \
            int64_t i = k * 16384, e = n < i + 16384 ? n : i + 16384; \
            for (; i + 32 <= e; i += 32) for (int j = 0; j < 32; j++) l[j] = fmaT(x[i + j], y[i + j], l[j]); \
            for (; i < e; i++) l[i & 31] = fmaT(x[i], y[i], l[i & 31]); \
            b[k] = fold_##t(l); } \
        T v = 0 + add_up_##t((T)-0.0, b, nb); if (b != few) free(b); return v; }
ADD_UP(float, f32, fmaf)
ADD_UP(double, f64, fma)
