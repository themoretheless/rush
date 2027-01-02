// Shared by the tests of the kernels: memory with guard pages on both sides, calls that
// check the registers, random numbers, cycles of the thread.
#pragma once
#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

typedef uint8_t u8;
typedef int8_t i8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef int32_t i32;
typedef uint64_t u64;
typedef int64_t i64;

u64 rk_features(void);
void rk_features_set(u64 bits);
extern u64 checked_call(void *fn, const u64 ints[16], double floats[16], u64 *result);

static long failures, checks;

#define FAIL(...) do { if (failures++ < 20) { printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); puts(""); } } while (0)
#define CHECK(c, ...) do { checks++; if (!(c)) FAIL(__VA_ARGS__); } while (0)

// ---- calls ------------------------------------------------------------------------
typedef struct { u64 x0; double v[2]; } Result;

static Result call_n(const char *name, void *fn, const double *floats, int nf, const u64 *ints, int ni) {
  u64 x[16] = {0};
  double v[16] = {0};
  for (int i = 0; i < ni; i++) x[i] = ints[i];
  for (int i = 0; i < nf; i++) v[2 * i] = floats[i];
  Result r;
  u64 broken = checked_call(fn, x, v, &r.x0);
  if (broken) FAIL("%s breaks register rule %llu", name, (unsigned long long)broken);
  r.v[0] = v[0], r.v[1] = v[1];
  return r;
}
#define P(p) ((u64)(uintptr_t)(p))
// CALL(function, integers...) and CALLF(function, (floats...), integers...)
#define CALL(fn, ...) call_n(#fn, (void *)(fn), 0, 0, (u64[]){__VA_ARGS__}, sizeof((u64[]){__VA_ARGS__}) / 8)
#define CALLF(fn, fl, ...) call_n(#fn, (void *)(fn), (double[]){UNPACK fl}, sizeof((double[]){UNPACK fl}) / 8, (u64[]){__VA_ARGS__}, sizeof((u64[]){__VA_ARGS__}) / 8)
#define UNPACK(...) __VA_ARGS__
static inline double f32_bits(float f) { union { float f[2]; double d; } u = {{f, 0}}; return u.d; }
static inline float first_f32(Result r) { float f; memcpy(&f, r.v, 4); return f; }

// ---- memory whose neighbours cannot be touched -------------------------------------------
enum { PAGE = 16384 };
typedef struct { u8 *map; size_t bytes; u8 *p; } Guarded;

// end: the last byte stands right before the guard page; otherwise the first one right after one
static Guarded guarded(size_t bytes, bool end) {
  size_t body = (bytes + PAGE - 1) / PAGE * PAGE;
  if (!body) body = PAGE;
  Guarded g;
  g.bytes = body + 2 * PAGE;
  g.map = mmap(0, g.bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
  if (g.map == MAP_FAILED) { perror("mmap"); exit(2); }
  mprotect(g.map, PAGE, PROT_NONE);
  mprotect(g.map + PAGE + body, PAGE, PROT_NONE);
  g.p = end ? g.map + PAGE + body - bytes : g.map + PAGE;
  return g;
}
static void drop(Guarded g) { munmap(g.map, g.bytes); }

// ---- random numbers ------------------------------------------------------------------------
static __thread u64 seed = 88172645463325252ull;
static inline u64 rnd(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed * 0x9E3779B97F4A7C15ull; }
static inline long below(long n) { return n <= 0 ? 0 : (long)((rnd() >> 11) % (u64)n); }
static inline double unit(void) { return (double)(rnd() >> 11) * 0x1p-53; }

// ---- time -------------------------------------------------------------------------------------
extern int thread_selfcounts(int, void *, size_t);
typedef struct { u64 instructions, cycles; } Counts;
#ifdef __APPLE__
static inline Counts counts(int level) { Counts c[4]; memset(c, 0, sizeof c); thread_selfcounts(2, c, 32); return c[level]; }
static inline double seconds(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) * 1e-9; }
static void fast_core(void) { pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); }

#else
// Linux correctness runs have no Darwin thread counters.
static inline double seconds(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) abort();
    return t.tv_sec + t.tv_nsec * 1e-9;
}
static void fast_core(void) {}
#endif

// Fewest cycles, instructions and seconds of a piece of code over many rounds on a performance core
typedef struct { double cycles, instructions, seconds; } Cost;
#ifdef __APPLE__
#define MEASURE(cost, budget, rounds, code) do { \
  (cost) = (Cost){1e300, 1e300, 1e300}; \
  double begin_ = seconds(); \
  for (int round_ = 0; round_ < 1000 && (round_ < 3 || seconds() - begin_ < (budget)); round_++) { \
    Counts e0_ = counts(1), p0_ = counts(0); double t0_ = seconds(); \
    for (long rep_ = 0; rep_ < (rounds); rep_++) { code; __asm__ volatile("" ::: "memory"); } \
    double t1_ = seconds(); Counts p1_ = counts(0), e1_ = counts(1); \
    if (e1_.cycles - e0_.cycles > 4000 + (p1_.cycles - p0_.cycles) / 100) continue; \
    double c_ = (double)(p1_.cycles - p0_.cycles) / (rounds), i_ = (double)(p1_.instructions - p0_.instructions) / (rounds), s_ = (t1_ - t0_) / (rounds); \
    if (c_ < (cost).cycles) (cost).cycles = c_; \
    if (i_ < (cost).instructions) (cost).instructions = i_; \
    if (s_ < (cost).seconds) (cost).seconds = s_; \
  } } while (0)

#else
#define MEASURE(cost, budget, rounds, code) do { \
  (cost) = (Cost){NAN, NAN, INFINITY}; \
  double start_ = seconds(); \
  for (int round_ = 0; round_ < 1000 && (round_ < 3 || seconds() - start_ < (budget)); ++round_) { \
    double t0_ = seconds(); \
    for (long rep_ = 0; rep_ < (rounds); ++rep_) { code; __asm__ volatile("" ::: "memory"); } \
    (cost).seconds = fmin((cost).seconds, (seconds() - t0_) / (rounds)); \
  } } while (0)
#endif

static int finish(const char *name) {
  printf("%s: %ld checks, %ld failures\n", name, checks, failures);
  return failures != 0;
}
