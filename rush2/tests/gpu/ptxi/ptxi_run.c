// Runs a kernel. All threads of a block that stand at the same instruction execute it together, each register is an array
// with one element for every thread. The group with the lowest place in the text goes first: so threads that took different
// ways meet again behind them. With a seed groups and threads are chosen at random and are interrupted anywhere.
#include "ptxi_in.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#pragma STDC FP_CONTRACT OFF
#define LOCAL_WINDOW 0x0000200000000000ull      // generic addresses of the memory of a thread
#define NAN32 0x7fffffffu
#define NAN64 0x7fffffffffffffffull
#define SMALL 0x1p-126f                         // the smallest normal f32

// GCC on the Linux test host lacks Clang's bitreverse builtins.
static uint64_t reverse_bits(uint64_t value, int width) {
    uint64_t result = 0;
    for (int bit = 0; bit < width; ++bit) {
        result = (result << 1) | (value & 1);
        value >>= 1;
    }
    return result;
}

typedef struct {
    PtxEntry *e; PtxLaunch *l;
    int n;                                      // threads of a block
    uint8_t *regs;
    uint8_t *local;
    int *idx, m, dense;                         // the threads that execute now, m of them; dense = all of the block
    uint32_t *pc;
    uint32_t tid[3], ctaid[3];
    uint8_t *host; uint64_t low, high; int writable;        // the object used last
    uint64_t rnd;
    int stop; const Ins *at;
} X;

static uint64_t roll(X *x) { x->rnd = x->rnd * 6364136223846793005ull + 1442695040888963407ull; return x->rnd >> 29; }

#define REG(at) ((void *)(x->regs + (size_t)(at) * (size_t)x->n))
#define EACH(S) do { if (x->dense) { int n_ = x->n; for (int t = 0; t < n_; t++) { S; } } else { int m_ = x->m; const int *q_ = x->idx; for (int k_ = 0; k_ < m_; k_++) { int t = q_[k_]; S; } } } while (0)

static void fault(X *x, int t, const char *what, uint64_t address) {
    if (x->stop) return;
    x->stop = 1;
    snprintf(x->l->err, sizeof x->l->err, "line %d, block %u %u %u, thread %u %u %u: %s (address 0x%llx)", x->at->line, x->ctaid[0], x->ctaid[1], x->ctaid[2],
        (unsigned)t % x->l->block[0], (unsigned)t / x->l->block[0] % x->l->block[1], (unsigned)t / x->l->block[0] / x->l->block[1], what, (unsigned long long)address);
}

// ---- floating point --------------------------------------------------------------------------------------------------------
static inline float f32_of(uint32_t v) { float f; memcpy(&f, &v, 4); return f; }
static inline uint32_t of_f32(float f) { uint32_t v; memcpy(&v, &f, 4); return v; }
static inline double f64_of(uint64_t v) { double f; memcpy(&f, &v, 8); return f; }
static inline uint64_t of_f64(double f) { uint64_t v; memcpy(&v, &f, 8); return v; }
// Results that are not a number have always the same bits: nobody may rely on others
static inline float nf(float v) { return v != v ? f32_of(NAN32) : v; }
static inline double nd(double v) { return v != v ? f64_of(NAN64) : v; }
static inline float minf_(float a, float b) { return a != a ? nf(b) : b != b ? a : a < b ? a : b < a ? b : f32_of(of_f32(a) | of_f32(b)); }
static inline float maxf_(float a, float b) { return a != a ? nf(b) : b != b ? a : a > b ? a : b > a ? b : f32_of(of_f32(a) & of_f32(b)); }
static inline double mind_(double a, double b) { return a != a ? nd(b) : b != b ? a : a < b ? a : b < a ? b : f64_of(of_f64(a) | of_f64(b)); }
static inline double maxd_(double a, double b) { return a != a ? nd(b) : b != b ? a : a > b ? a : b > a ? b : f64_of(of_f64(a) & of_f64(b)); }

static float half_to_float(uint16_t h) { __fp16 f; memcpy(&f, &h, 2); return nf((float)f); }
static uint16_t float_to_half(float v) { if (v != v) return 0x7fff; __fp16 f = (__fp16)v; uint16_t h; memcpy(&h, &f, 2); return h; }
static uint16_t double_to_half(double v) { if (v != v) return 0x7fff; __fp16 f = (__fp16)v; uint16_t h; memcpy(&h, &f, 2); return h; }
static uint16_t float_to_bf(float v) {
    if (v != v) return 0x7fff;
    uint32_t u = of_f32(v), rest = u & 0xffff; u >>= 16;
    return (uint16_t)(u + (rest > 0x8000 || (rest == 0x8000 && (u & 1))));
}

// ---- arithmetic -----------------------------------------------------------------------------------------------------------------
// What the manual leaves open gets numbers that no test expects
static uint64_t odd(const X *x) { return 0x9e3779b97f4a7c15ull ^ (uint64_t)x->at->line * 0x5bd1e995ull; }

#define T1(T, E) { T *d = REG(i->d); const T *a = REG(i->a); EACH(T A = a[t]; d[t] = (T)(E)); }
#define T2(T, E) { T *d = REG(i->d); const T *a = REG(i->a), *b = REG(i->b); EACH(T A = a[t]; T B = b[t]; d[t] = (T)(E)); }
#define T3(T, E) { T *d = REG(i->d); const T *a = REG(i->a), *b = REG(i->b), *c = REG(i->c); EACH(T A = a[t]; T B = b[t]; T C = c[t]; d[t] = (T)(E)); }
#define BITS2(E) switch (TB(i->ty)) { case 1: T2(uint8_t, E) break; case 16: T2(uint16_t, E) break; case 32: T2(uint32_t, E) break; default: T2(uint64_t, E) }
#define IS_S (TK(i->ty) == K_S)
#define IS_F (TK(i->ty) == K_F)
#define INT2(E) switch (TB(i->ty) + IS_S) { case 16: T2(uint16_t, E) break; case 17: T2(int16_t, E) break; case 32: T2(uint32_t, E) break; case 33: T2(int32_t, E) break; case 64: T2(uint64_t, E) break; default: T2(int64_t, E) }

static inline uint32_t clamp32(uint32_t c, uint32_t w) { return c > w ? w : c; }
static void shift(X *x, const Ins *i) {
    const uint32_t *b = REG(i->b); int left = i->op == I_SHL;
#define SH(T, U, W) { T *d = REG(i->d); const T *a = REG(i->a); \
    if (left) EACH(uint32_t c = clamp32(b[t], W); d[t] = (T)(c >= W ? 0 : (U)a[t] << c)); \
    else EACH(uint32_t c = clamp32(b[t], W); d[t] = (T)(c >= W ? (a[t] < 0 ? (T)-1 : 0) : a[t] >> c)); }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wtautological-compare"
    switch (TB(i->ty) + IS_S) {
    case 16: SH(uint16_t, uint32_t, 16) break; case 17: SH(int16_t, uint32_t, 16) break;
    case 32: SH(uint32_t, uint32_t, 32) break; case 33: SH(int32_t, uint32_t, 32) break;
    case 64: SH(uint64_t, uint64_t, 64) break; default: SH(int64_t, uint64_t, 64)
    }
#pragma clang diagnostic pop
}

static void divide(X *x, const Ins *i) {
    uint64_t z = odd(x); int rem = i->op == I_REM;
#define DU(T) T2(T, B == 0 ? (T)z : rem ? A % B : A / B)
#define DS(T, U) T2(T, B == 0 ? (T)z : B == -1 && A == (T)((U)1 << (sizeof(T) * 8 - 1)) ? (T)(z >> 7) : rem ? A % B : A / B)
    switch (TB(i->ty) + IS_S) {
    case 16: DU(uint16_t) break; case 17: DS(int16_t, uint16_t) break; case 32: DU(uint32_t) break; case 33: DS(int32_t, uint32_t) break;
    case 64: DU(uint64_t) break; default: DS(int64_t, uint64_t)
    }
}

static void wide(X *x, const Ins *i) {
    int add = i->op == I_MADWIDE;
#define WI(T, D, S) { D *d = REG(i->d); const T *a = REG(i->a), *b = REG(i->b); const D *c = add ? REG(i->c) : 0; EACH(D v = (D)((S)a[t] * (S)b[t]); d[t] = (D)(add ? v + c[t] : v)); }
    switch (TB(i->ty) + IS_S) {
    case 16: WI(uint16_t, uint32_t, uint32_t) break; case 17: WI(int16_t, uint32_t, int32_t) break;
    case 32: WI(uint32_t, uint64_t, uint64_t) break; default: WI(int32_t, uint64_t, int64_t)
    }
}

static void high(X *x, const Ins *i) {
    int mad = i->op == I_MADHI;
    if (mad) { fault(x, x->idx[0], "mad.hi is not supported", 0); return; }
    switch (TB(i->ty) + IS_S) {
    case 16: T2(uint16_t, (uint32_t)A * B >> 16) break; case 17: T2(int16_t, (int32_t)A * B >> 16) break;
    case 32: T2(uint32_t, (uint64_t)A * B >> 32) break; case 33: T2(int32_t, (int64_t)A * B >> 32) break;
    case 64: T2(uint64_t, (unsigned __int128)A * B >> 64) break; default: T2(int64_t, (__int128)A * B >> 64)
    }
}

static void count_bits(X *x, const Ins *i) {
    uint32_t *d = REG(i->d);
    if (TB(i->ty) == 32) { const uint32_t *a = REG(i->a); if (i->op == I_POPC) EACH(d[t] = (uint32_t)__builtin_popcount(a[t])); else EACH(d[t] = a[t] ? (uint32_t)__builtin_clz(a[t]) : 32); }
    else { const uint64_t *a = REG(i->a); if (i->op == I_POPC) EACH(d[t] = (uint32_t)__builtin_popcountll(a[t])); else EACH(d[t] = a[t] ? (uint32_t)__builtin_clzll(a[t]) : 64); }
}

static void funnel(X *x, const Ins *i) {
    uint32_t *d = REG(i->d); const uint32_t *a = REG(i->a), *b = REG(i->b), *c = REG(i->c);
    int clamp = i->op == I_SHFLC || i->op == I_SHFRC, left = i->op == I_SHFL || i->op == I_SHFLC;
    EACH(uint32_t s = clamp ? clamp32(c[t], 32) : c[t] & 31; uint64_t v = (uint64_t)b[t] << 32 | a[t]; d[t] = left ? (uint32_t)(v << s >> 32) : (uint32_t)(v >> s));
}

static void permute(X *x, const Ins *i) {
    uint32_t *d = REG(i->d); const uint32_t *a = REG(i->a), *b = REG(i->b), *c = REG(i->c);
    EACH(uint64_t v = (uint64_t)b[t] << 32 | a[t]; uint32_t r = 0;
        for (int k = 0; k < 4; k++) { uint32_t s = c[t] >> (4 * k) & 15; uint32_t y = (uint32_t)(v >> (8 * (s & 7))) & 255; if (s & 8) y = y & 128 ? 255 : 0; r |= y << (8 * k); }
        d[t] = r);
}

static void field(X *x, const Ins *i) {
    int bits = TB(i->ty), sign = IS_S;
    const uint32_t *b = REG(i->b), *c = REG(i->c);
    EACH(uint64_t a = bits == 32 ? ((const uint32_t *)REG(i->a))[t] : ((const uint64_t *)REG(i->a))[t];
        uint32_t pos = b[t] & 255; uint32_t len = c[t] & 255; uint64_t r = 0; int msb = bits - 1;
        uint32_t last = pos + len - 1 > (uint32_t)msb ? (uint32_t)msb : pos + len - 1;
        uint64_t top = !sign || !len ? 0 : a >> last & 1;
        for (uint32_t k = 0; k <= (uint32_t)msb; k++) r |= (k < len && pos + k <= (uint32_t)msb ? a >> (pos + k) & 1 : top) << k;
        if (bits == 32) ((uint32_t *)REG(i->d))[t] = (uint32_t)r; else ((uint64_t *)REG(i->d))[t] = r);
}

static void compare(X *x, const Ins *i) {
    uint8_t *d = REG(i->d);
#define CMP(T, E) { const T *a = REG(i->a), *b = REG(i->b); EACH(T A = a[t]; T B = b[t]; d[t] = (uint8_t)(E)); }
#define ALL(E) switch (TB(i->ty) + IS_S + 2 * IS_F) { case 16: CMP(uint16_t, E) break; case 17: CMP(int16_t, E) break; case 32: CMP(uint32_t, E) break; case 33: CMP(int32_t, E) break; \
        case 34: CMP(float, E) break; case 64: CMP(uint64_t, E) break; case 65: CMP(int64_t, E) break; default: CMP(double, E) }
#define FLT(E) if (TB(i->ty) == 32) CMP(float, E) else CMP(double, E)
    switch (i->sub) {
    case CC_EQ: ALL(A == B) break;
    case CC_NE: if (IS_F) { FLT(A < B || A > B) } else { ALL(A != B) } break;        // false when one is not a number
    case CC_LT: ALL(A < B) break; case CC_LE: ALL(A <= B) break; case CC_GT: ALL(A > B) break; case CC_GE: ALL(A >= B) break;
    case CC_EQU: FLT(!(A < B || A > B)) break; case CC_NEU: FLT(!(A == B)) break; case CC_LTU: FLT(!(A >= B)) break; case CC_LEU: FLT(!(A > B)) break;
    case CC_GTU: FLT(!(A <= B)) break; case CC_GEU: FLT(!(A < B)) break; case CC_NUM: FLT(A == A && B == B) break; case CC_NAN: FLT(A != A || B != B) break;
    }
}

static void select_(X *x, const Ins *i) {
    const uint8_t *c = REG(i->c);
#define SEL(T) { T *d = REG(i->d); const T *a = REG(i->a), *b = REG(i->b); EACH(d[t] = c[t] ? a[t] : b[t]); }
    switch (TB(i->ty)) { case 16: SEL(uint16_t) break; case 32: SEL(uint32_t) break; default: SEL(uint64_t) }
}

// ---- conversions ------------------------------------------------------------------------------------------------------------------
static int64_t load_int(const void *r, Ty reg, Ty ty, int t) {
    uint64_t v = TB(reg) == 16 ? ((const uint16_t *)r)[t] : TB(reg) == 32 ? ((const uint32_t *)r)[t] : ((const uint64_t *)r)[t];
    int cut = 64 - TB(ty);
    return TK(ty) == K_S ? (int64_t)(v << cut) >> cut : (int64_t)(v << cut >> cut);
}
static void save_int(void *r, Ty reg, Ty ty, int t, uint64_t v) {
    int cut = 64 - TB(ty);
    v = TK(ty) == K_S ? (uint64_t)((int64_t)(v << cut) >> cut) : v << cut >> cut;
    if (TB(reg) == 16) ((uint16_t *)r)[t] = (uint16_t)v; else if (TB(reg) == 32) ((uint32_t *)r)[t] = (uint32_t)v; else ((uint64_t *)r)[t] = v;
}
static double round_to(double v, int how) { return how == R_RNI ? rint(v) : how == R_RZI ? trunc(v) : how == R_RMI ? floor(v) : ceil(v); }

// Out of range: the nearest number. Not a number: 0 for .f32 to 32 bits and less, otherwise the highest bit alone
static uint64_t float_to_int(double v, Ty d, Ty s, int how) {
    int bits = TB(d);
    if (v != v) return TB(s) == 64 || bits == 64 ? 1ull << (bits - 1) : 0;
    v = round_to(v, how);
    if (TK(d) == K_S) {
        double lim = ldexp(1, bits - 1);
        if (v >= lim) return (1ull << (bits - 1)) - 1;
        if (v < -lim) return 0 - (1ull << (bits - 1));
        return (uint64_t)(int64_t)v;
    }
    if (v <= 0) return 0;
    if (v >= ldexp(1, bits)) return bits == 64 ? ~0ull : (1ull << bits) - 1;
    return (uint64_t)v;
}

static void convert(X *x, const Ins *i) {
    void *d = REG(i->d); const void *a = REG(i->a);
    Ty to = i->ty, from = i->ty2, dr = i->dreg, sr = i->sreg;
    int df = TK(to) == K_F || TK(to) == K_BF, sf = TK(from) == K_F || TK(from) == K_BF;
    if (!df && !sf) {
        if (to == TY(K_U, 32) && TB(sr) == 64) { EACH(((uint32_t *)d)[t] = (uint32_t)((const uint64_t *)a)[t]); }
        else if (from == TY(K_U, 32) && TB(dr) == 64 && TB(sr) == 32) { EACH(((uint64_t *)d)[t] = ((const uint32_t *)a)[t]); }
        else if (from == TY(K_S, 32) && TB(dr) == 64 && TB(sr) == 32 && TB(to) == 64) { EACH(((int64_t *)d)[t] = ((const int32_t *)a)[t]); }
        else EACH(save_int(d, dr, to, t, (uint64_t)load_int(a, sr, from, t)));
        return;
    }
    if (df && !sf) {
        int uns = TK(from) == K_U && TB(from) == 64;
        if (TB(to) == 32) EACH(int64_t v = load_int(a, sr, from, t); ((float *)d)[t] = uns ? (float)(uint64_t)v : (float)v);
        else if (TB(to) == 64) EACH(int64_t v = load_int(a, sr, from, t); ((double *)d)[t] = uns ? (double)(uint64_t)v : (double)v);
        else EACH(int64_t v = load_int(a, sr, from, t); ((uint16_t *)d)[t] = float_to_half(uns ? (float)(uint64_t)v : (float)v));
        return;
    }
    if (df && to == from) {
        if (TB(to) == 32) EACH(((float *)d)[t] = nf((float)round_to(((const float *)a)[t], i->rnd)));
        else if (TB(to) == 64) EACH(((double *)d)[t] = nd(round_to(((const double *)a)[t], i->rnd)));
        else EACH(((uint16_t *)d)[t] = float_to_half((float)round_to(half_to_float(((const uint16_t *)a)[t]), i->rnd)));
        return;
    }
    if (df) {
        EACH(
            double v = TB(from) == 64 ? ((const double *)a)[t] : TB(from) == 32 ? (double)((const float *)a)[t] : TK(from) == K_BF ? (double)f32_of((uint32_t)((const uint16_t *)a)[t] << 16) : (double)half_to_float(((const uint16_t *)a)[t]);
            if (TB(to) == 64) ((double *)d)[t] = nd(v); else if (TB(to) == 32) ((float *)d)[t] = nf((float)v);
            else if (TK(to) == K_BF) ((uint16_t *)d)[t] = float_to_bf((float)v); else ((uint16_t *)d)[t] = TB(from) == 64 ? double_to_half(v) : float_to_half((float)v));
        return;
    }
    EACH(double v = TB(from) == 64 ? ((const double *)a)[t] : TB(from) == 32 ? (double)((const float *)a)[t] : (double)half_to_float(((const uint16_t *)a)[t]);
        save_int(d, dr, to, t, float_to_int(v, to, from, i->rnd)));
}

// ---- memory ------------------------------------------------------------------------------------------------------------------------
static uint8_t *memory(X *x, const Ins *i, int t, uint64_t p, int bytes, int write) {
    if ((p & (uint64_t)(bytes - 1)) && !x->l->unaligned) { fault(x, t, "not aligned", p); return 0; }
    int space = i->space;
    if (space == SP_GENERIC) { if (p - LOCAL_WINDOW < (1ull << 32)) { p -= LOCAL_WINDOW; space = SP_LOCAL; } else space = SP_GLOBAL; }
    if (space == SP_LOCAL) {
        if (i->op == I_ATOM || i->op == I_CAS) { fault(x, t, "an atomic operation on memory of a thread", p); return 0; }
        if (p >= x->e->local_bytes || p + (uint64_t)bytes > x->e->local_bytes) { fault(x, t, "outside of the memory of the thread", p); return 0; }
        return x->local + (size_t)t * x->e->local_bytes + p;
    }
    if (space == SP_PARAM) {
        if (p >= x->e->param_bytes || p + (uint64_t)bytes > x->e->param_bytes) { fault(x, t, "outside of the parameters", p); return 0; }
        return (uint8_t *)(uintptr_t)(x->l->params + p);
    }
    if (space == SP_SHARED) { fault(x, t, "shared memory is not supported", p); return 0; }
    if (p >= x->low && p + (uint64_t)bytes <= x->high && (!write || x->writable)) return x->host + (p - x->low);
    uint8_t *h = x->l->mem.find(x->l->mem.user, p, write, &x->low, &x->high);
    if (!h || p + (uint64_t)bytes > x->high) { x->low = x->high = 0; fault(x, t, write ? "writes outside of all objects of the device" : "reads outside of all objects of the device", p); return 0; }
    x->host = h; x->writable = write;
    return h + (p - x->low);
}

static uint64_t raw(const uint8_t *q, int bytes) { uint64_t v = 0; memcpy(&v, q, (size_t)bytes); return v; }

static void load(X *x, const Ins *i) {
    int bytes = TB(i->ty) / 8; const uint64_t *a = i->a >= 0 ? REG(i->a) : 0; void *d = REG(i->d);
    Ty as = TK(i->ty) == K_F ? TY(K_B, TB(i->ty)) : i->ty;
    EACH(uint8_t *q = memory(x, i, t, (a ? a[t] : 0) + (uint64_t)i->off, bytes, 0); if (!q) return;
        if (bytes == 4 && TB(i->dreg) == 32) memcpy((uint32_t *)d + t, q, 4); else if (bytes == 8) memcpy((uint64_t *)d + t, q, 8); else save_int(d, i->dreg, as, t, raw(q, bytes)));
}

static void store(X *x, const Ins *i) {
    int bytes = TB(i->ty) / 8, from = TB(i->sreg) / 8; const uint64_t *a = i->a >= 0 ? REG(i->a) : 0; const uint8_t *b = REG(i->b);
    EACH(uint8_t *q = memory(x, i, t, (a ? a[t] : 0) + (uint64_t)i->off, bytes, 1); if (!q) return; memcpy(q, b + (size_t)t * (size_t)from, (size_t)bytes));
}

static void atomic(X *x, const Ins *i) {
    int bytes = TB(i->ty) / 8; const uint64_t *a = i->a >= 0 ? REG(i->a) : 0; uint8_t *d = REG(i->d); const uint8_t *b = REG(i->b), *c = i->c >= 0 ? REG(i->c) : 0;
    // Nobody knows the order of threads
    if (x->l->seed) { for (int k = x->m - 1; k > 0; k--) { int o = (int)(roll(x) % (uint64_t)(k + 1)); int s = x->idx[k]; x->idx[k] = x->idx[o]; x->idx[o] = s; } }
    for (int k = 0; k < x->m; k++) {
        int t = x->idx[k];
        uint8_t *q = memory(x, i, t, (a ? a[t] : 0) + (uint64_t)i->off, bytes, 1);
        if (!q) return;
        uint64_t old = raw(q, bytes), v = raw(b + (size_t)t * (size_t)bytes, bytes), w = old;
        if (i->op == I_CAS) { if (old == v) w = raw(c + (size_t)t * (size_t)bytes, bytes); }
        else switch (i->sub) {
            case AT_ADD: w = old + v; break; case AT_AND: w = old & v; break; case AT_OR: w = old | v; break; case AT_XOR: w = old ^ v; break; case AT_EXCH: w = v; break;
            default: {
                int less = IS_S ? (bytes == 4 ? (int32_t)v < (int32_t)old : (int64_t)v < (int64_t)old) : v < old;
                w = (i->sub == AT_MIN) == less ? v : old;
            }
        }
        memcpy(q, &w, (size_t)bytes); memcpy(d + (size_t)t * (size_t)bytes, &old, (size_t)bytes);
    }
}

static void special(X *x, const Ins *i) {
    uint32_t *d = REG(i->d); const uint32_t *b = x->l->block; int k = i->sub % 3;
    if (i->sub < 3) EACH(uint32_t v = (uint32_t)t; d[t] = k == 0 ? v % b[0] : k == 1 ? v / b[0] % b[1] : v / b[0] / b[1]);
    else { uint32_t v = i->sub < 6 ? b[k] : i->sub < 9 ? x->ctaid[k] : x->l->grid[k]; EACH(d[t] = v); }
}

// ---- .ftz ---------------------------------------------------------------------------------------------------------------------------
// Subnormal operands and results count as zero, with their sign. A result a hair below the smallest normal number would be
// rounded up to it: the processors of ARM flush before they round, the manual of PTX does not say what a card does. An
// RTX 5090 rounds to 24 bits first (docs/cuda-check.md). Here it is zero, and l->close counts these cases
static inline float flush_(float v) { return fabsf(v) < SMALL ? copysignf(0, v) : v; }

static int32_t flushed(X *x, int32_t from, int k) {
    if (from < 0) return from;
    int32_t to = (int32_t)((x->e->reg_bytes + 3) & ~3u) + 4 * k;
    float *d = REG(to); const float *a = REG(from);
    EACH(d[t] = flush_(a[t]));
    return to;
}

static void execute(X *x, const Ins *i);
static void execute_ftz(X *x, const Ins *o) {
    Ins c = *o, *i = &c;
    i->ftz = 0;
    if (o->op != I_CVT || o->ty2 == TY(K_F, 32)) i->a = flushed(x, o->a, 0);
    if (o->op != I_CVT) { i->b = flushed(x, o->b, 1); i->c = flushed(x, o->c, 2); }
    execute(x, i);
    if (o->op == I_SETP || TK(o->ty) != K_F || TB(o->ty) != 32) return;
    float *d = REG(i->d); const float *a = REG(i->a), *b = REG(i->b >= 0 ? i->b : i->a), *q = REG(i->c >= 0 ? i->c : i->a);
    if (o->op == I_MULLO || o->op == I_DIV || o->op == I_FMA) {
        uint64_t near = 0;
        EACH(if (fabsf(d[t]) == SMALL) {
            double v = o->op == I_DIV ? (double)a[t] / b[t] : o->op == I_FMA ? (double)a[t] * b[t] + q[t] : (double)a[t] * b[t];
            if (fabs(v) < 0x1p-126) { d[t] = copysignf(0, d[t]); near++; }
        });
        x->l->close += near;
    }
    EACH(d[t] = flush_(d[t]));
}

// ---- one instruction ------------------------------------------------------------------------------------------------------------------
static void execute(X *x, const Ins *i) {
    if (i->ftz) { execute_ftz(x, i); return; }
    switch (i->op) {
    case I_ADD: if (IS_F) { if (TB(i->ty) == 32) T2(float, nf(A + B)) else T2(double, nd(A + B)) } else BITS2(A + B) break;
    case I_SUB: if (IS_F) { if (TB(i->ty) == 32) T2(float, nf(A - B)) else T2(double, nd(A - B)) } else BITS2(A - B) break;
    case I_MULLO: if (IS_F) { if (TB(i->ty) == 32) T2(float, nf(A * B)) else T2(double, nd(A * B)) } else if (TB(i->ty) == 16) T2(uint16_t, (uint32_t)A * B) else BITS2(A * B) break;
    case I_MULHI: case I_MADHI: high(x, i); break;
    case I_MULWIDE: case I_MADWIDE: wide(x, i); break;
    case I_MADLO: if (TB(i->ty) == 16) T3(uint16_t, (uint32_t)A * B + C) else if (TB(i->ty) == 32) T3(uint32_t, A * B + C) else T3(uint64_t, A * B + C) break;
    case I_DIV: if (!IS_F) { divide(x, i); break; } if (TB(i->ty) == 32) T2(float, nf(A / B)) else T2(double, nd(A / B)) break;
    case I_REM: divide(x, i); break;
    case I_ABS: if (IS_F) { if (TB(i->ty) == 32) T1(float, nf(fabsf(A))) else T1(double, nd(fabs(A))) } else if (TB(i->ty) == 16) T1(uint16_t, A >> 15 ? 0 - A : A) else if (TB(i->ty) == 32) T1(uint32_t, A >> 31 ? 0 - A : A) else T1(uint64_t, A >> 63 ? 0 - A : A) break;
    case I_NEG: if (IS_F) { if (TB(i->ty) == 32) T1(float, nf(-A)) else T1(double, nd(-A)) } else if (TB(i->ty) == 16) T1(uint16_t, 0 - A) else if (TB(i->ty) == 32) T1(uint32_t, 0 - A) else T1(uint64_t, 0 - A) break;
    case I_MIN: if (IS_F) { if (TB(i->ty) == 32) T2(float, minf_(A, B)) else T2(double, mind_(A, B)) } else INT2(A < B ? A : B) break;
    case I_MAX: if (IS_F) { if (TB(i->ty) == 32) T2(float, maxf_(A, B)) else T2(double, maxd_(A, B)) } else INT2(A > B ? A : B) break;
    case I_POPC: case I_CLZ: count_bits(x, i); break;
    case I_BREV: if (TB(i->ty) == 32) T1(uint32_t, reverse_bits(A, 32)) else T1(uint64_t, reverse_bits(A, 64)) break;
    case I_AND: BITS2(A & B) break; case I_OR: BITS2(A | B) break; case I_XOR: BITS2(A ^ B) break;
    case I_NOT: if (TB(i->ty) == 1) T1(uint8_t, !A) else if (TB(i->ty) == 16) T1(uint16_t, ~A) else if (TB(i->ty) == 32) T1(uint32_t, ~A) else T1(uint64_t, ~A) break;
    case I_SHL: case I_SHR: shift(x, i); break;
    case I_SHFL: case I_SHFR: case I_SHFLC: case I_SHFRC: funnel(x, i); break;
    case I_PRMT: permute(x, i); break;
    case I_BFE: field(x, i); break;
    case I_SETP: compare(x, i); break;
    case I_SELP: select_(x, i); break;
    case I_MOV: switch (TB(i->ty)) { case 1: T1(uint8_t, A) break; case 16: T1(uint16_t, A) break; case 32: T1(uint32_t, A) break; default: T1(uint64_t, A) } break;
    case I_SPLIT: { uint32_t *d = REG(i->d), *h = REG(i->d2); const uint64_t *a = REG(i->a); EACH(uint64_t v = a[t]; d[t] = (uint32_t)v; h[t] = (uint32_t)(v >> 32)); } break;
    case I_JOIN: { uint64_t *d = REG(i->d); const uint32_t *a = REG(i->a), *b = REG(i->b); EACH(d[t] = (uint64_t)b[t] << 32 | a[t]); } break;
    case I_SREG: special(x, i); break;
    case I_FMA: if (TB(i->ty) == 32) T3(float, nf(fmaf(A, B, C))) else T3(double, nd(fma(A, B, C))) break;
    case I_SQRT: if (TB(i->ty) == 32) T1(float, nf(sqrtf(A))) else T1(double, nd(sqrt(A))) break;
    case I_RCP: if (TB(i->ty) == 32) T1(float, nf(1.0f / A)) else T1(double, nd(1.0 / A)) break;
    case I_COPYSIGN: if (TB(i->ty) == 32) T2(float, nf(copysignf(B, A))) else T2(double, nd(copysign(B, A))) break;
    case I_CVT: convert(x, i); break;
    case I_TOGENERIC: T1(uint64_t, A + LOCAL_WINDOW) break;
    case I_TOLOCAL: T1(uint64_t, A - LOCAL_WINDOW) break;
    case I_LD: load(x, i); break;
    case I_ST: store(x, i); break;
    case I_ATOM: case I_CAS: atomic(x, i); break;
    case I_FENCE: break;
    default: fault(x, x->idx[0], "an instruction that the interpreter cannot execute", 0);
    }
}

// Only the threads whose guard is true
static void guarded(X *x, const Ins *i) {
    int *idx = x->idx, m = x->m, dense = x->dense; int *some = malloc((size_t)m * sizeof(int)), k = 0; const uint8_t *g = REG(i->guard);
    for (int j = 0; j < m; j++) if ((g[idx[j]] != 0) != (i->neg != 0)) some[k++] = idx[j];
    if (k) { x->idx = some; x->m = k; x->dense = k == x->n; execute(x, i); }
    x->idx = idx; x->m = m; x->dense = dense; free(some);
}

#define GONE UINT32_MAX

static void jump(X *x, const Ins *i, uint32_t at) {
    const uint8_t *g = i->guard >= 0 ? REG(i->guard) : 0; const uint32_t *a = i->op == I_BRX ? REG(i->a) : 0;
    for (int k = 0; k < x->m; k++) {
        int t = x->idx[k];
        if (g && (g[t] != 0) == (i->neg != 0)) { x->pc[t] = at + 1; continue; }
        if (i->op == I_BRA) x->pc[t] = (uint32_t)i->target;
        else if (i->op == I_EXIT) x->pc[t] = GONE;
        else if (i->op == I_TRAP) { fault(x, t, "trap", 0); return; }
        else { if (a[t] >= (uint32_t)i->count) { fault(x, t, "the index of brx.idx has no target", a[t]); return; } x->pc[t] = (uint32_t)x->e->targets[(uint32_t)i->target + a[t]]; }
    }
}

static void block(X *x) {
    PtxEntry *e = x->e; int n = x->n; uint64_t steps = 0, most = x->l->max_steps ? x->l->max_steps : 1ull << 40;
    memset(x->pc, 0, (size_t)n * 4);
    // Memory of a thread holds anything at the start
    if (e->local_bytes) memset(x->local, 0xa5 ^ (int)(x->ctaid[0] * 29 & 255), (size_t)n * e->local_bytes);
    while (!x->stop) {
        uint32_t at = GONE, wait = GONE; int live = 0;
        for (int t = 0; t < n; t++) { uint32_t p = x->pc[t]; if (p < at) at = p; live += p != GONE; }
        if (!live) return;
        if (x->l->seed && roll(x) % 4 == 0) { int k = (int)(roll(x) % (uint64_t)live); for (int t = 0; t < n; t++) if (x->pc[t] != GONE && k-- == 0) at = x->pc[t]; }
        x->m = 0;
        for (int t = 0; t < n; t++) {
            uint32_t p = x->pc[t];
            if (p == at) { if (!x->l->seed || roll(x) % 8) x->idx[x->m++] = t; }
            else if (p > at && p < wait) wait = p;
        }
        if (!x->m) continue;
        x->dense = x->m == n;
        uint64_t slice = x->l->seed ? 1 + roll(x) % 40 : UINT64_MAX;
        for (;;) {
            const Ins *i = &e->code[at]; x->at = i;
            x->l->issued++; x->l->executed += (uint64_t)x->m;
            if (++steps > most) { fault(x, x->idx[0], "the kernel runs too long", 0); return; }
            if (i->op <= I_TRAP) {
                jump(x, i, at);
                // Nobody waits elsewhere and all go the same way: no need to look for groups
                if (x->stop) return;
                if (x->m == live && !x->l->seed) {
                    uint32_t p = x->pc[x->idx[0]]; int k = 1;
                    while (k < x->m && x->pc[x->idx[k]] == p) k++;
                    if (k == x->m && p != GONE) { at = p; continue; }
                }
                break;
            }
            if (i->guard >= 0) guarded(x, i); else execute(x, i);
            if (x->stop) return;
            at++;
            if (at == wait || --slice == 0) { for (int k = 0; k < x->m; k++) x->pc[x->idx[k]] = at; break; }
        }
    }
}

int ptx_run(PtxEntry *e, PtxLaunch *l) {
    X x_ = { 0 }, *x = &x_;
    x->e = e; x->l = l; x->rnd = l->seed; l->err[0] = 0; l->issued = l->executed = l->close = 0;
    uint64_t n = (uint64_t)l->block[0] * l->block[1] * l->block[2];
    if (!n || l->block[0] > 1024 || l->block[1] > 1024 || l->block[2] > 64 || n > 1024) { snprintf(l->err, sizeof l->err, "blocks of %u x %u x %u threads are not possible", l->block[0], l->block[1], l->block[2]); return 1; }
    if (!l->grid[0] || !l->grid[1] || !l->grid[2] || l->grid[0] > 2147483647u || l->grid[1] > 65535 || l->grid[2] > 65535) { snprintf(l->err, sizeof l->err, "a grid of %u x %u x %u blocks is not possible", l->grid[0], l->grid[1], l->grid[2]); return 1; }
    x->n = (int)n;
    x->regs = calloc(e->reg_bytes + 16u, n); x->local = malloc((size_t)n * (e->local_bytes + 1u));
    x->idx = malloc(n * sizeof(int)); x->pc = malloc(n * 4);
    for (int k = 0; k < e->nimm; k++) {
        uint8_t *r = REG(e->imm_at[k]); size_t s = TB(e->imm_ty[k]) / 8;
        for (size_t t = 0; t < n; t++) memcpy(r + t * s, &e->imm[k], s);
    }
    for (x->ctaid[2] = 0; x->ctaid[2] < l->grid[2] && !x->stop; x->ctaid[2]++)
        for (x->ctaid[1] = 0; x->ctaid[1] < l->grid[1] && !x->stop; x->ctaid[1]++)
            for (x->ctaid[0] = 0; x->ctaid[0] < l->grid[0] && !x->stop; x->ctaid[0]++) block(x);
    free(x->regs); free(x->local); free(x->idx); free(x->pc);
    return x->stop;
}
