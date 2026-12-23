// What the C++ text of rush2cpp.py needs: checks, memory, containers, text, chains. The meaning is that of spec/.
#pragma once
#include <algorithm>
#include <array>
#include <bit>
#include <cstdarg>
#include <limits>
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <initializer_list>
#include <tuple>
#include <type_traits>
#include <utility>
#pragma STDC FP_CONTRACT OFF

// ---- failures
struct Trap { int kind; const char *what; int line; const char *fn; char text[300]; };
static const char *test_name = "";
[[noreturn]] __attribute__((cold, noinline)) static void trap(int kind, int line, const char *fn, const char *fmt, ...) {
    Trap t; t.kind = kind; t.line = line; t.fn = fn; t.what = "";
    va_list a; va_start(a, fmt); vsnprintf(t.text, sizeof t.text, fmt, a); va_end(a);
    throw t;
}
#define CHECK(c, line, ...) do { if (__builtin_expect(!(c), 0)) trap(7, line, __func__, __VA_ARGS__); } while (0)

#ifdef FAST
#define CHECKED 0
#else
#define CHECKED 1
#endif
static inline int64_t idx(int64_t i, int64_t n, int line, const char *fn) { if (CHECKED && __builtin_expect((uint64_t)i >= (uint64_t)n, 0)) trap(1, line, fn, "index %lld is outside 0..%lld", (long long)i, (long long)n); return i; }
#define IDX(i, n, line) idx(i, n, line, __func__)
static inline int64_t add_i(int64_t a, int64_t b, int line, const char *fn) { int64_t r; if (__builtin_add_overflow(a, b, &r) && CHECKED) trap(2, line, fn, "%lld + %lld", (long long)a, (long long)b); return r; }
static inline int64_t sub_i(int64_t a, int64_t b, int line, const char *fn) { int64_t r; if (__builtin_sub_overflow(a, b, &r) && CHECKED) trap(3, line, fn, "%lld - %lld", (long long)a, (long long)b); return r; }
static inline int64_t mul_i(int64_t a, int64_t b, int line, const char *fn) { int64_t r; if (__builtin_mul_overflow(a, b, &r) && CHECKED) trap(4, line, fn, "%lld * %lld", (long long)a, (long long)b); return r; }
static inline uint64_t add_u(uint64_t a, uint64_t b, int line, const char *fn) { uint64_t r; if (__builtin_add_overflow(a, b, &r) && CHECKED) trap(2, line, fn, "%llu + %llu", (unsigned long long)a, (unsigned long long)b); return r; }
static inline uint64_t sub_u(uint64_t a, uint64_t b, int line, const char *fn) { uint64_t r; if (__builtin_sub_overflow(a, b, &r) && CHECKED) trap(3, line, fn, "%llu - %llu", (unsigned long long)a, (unsigned long long)b); return r; }
static inline uint64_t mul_u(uint64_t a, uint64_t b, int line, const char *fn) { uint64_t r; if (__builtin_mul_overflow(a, b, &r) && CHECKED) trap(4, line, fn, "%llu * %llu", (unsigned long long)a, (unsigned long long)b); return r; }
#define ADD_I(a, b, line) add_i(a, b, line, __func__)
#define SUB_I(a, b, line) sub_i(a, b, line, __func__)
#define MUL_I(a, b, line) mul_i(a, b, line, __func__)
#define ADD_U(a, b, line) add_u(a, b, line, __func__)
#define SUB_U(a, b, line) sub_u(a, b, line, __func__)
#define MUL_U(a, b, line) mul_u(a, b, line, __func__)
template <class T> static inline T div_(T a, T b, int line, const char *fn) {
    if (b == 0) trap(5, line, fn, "a division by 0");
    if (std::is_signed_v<T> && b == T(-1)) { if (a == std::numeric_limits<T>::min()) trap(5, line, fn, "overflow in a division"); return T(0 - a); }
    return a / b; }
template <class T> static inline T rem_(T a, T b, int line, const char *fn) { if (b == 0) trap(5, line, fn, "a division by 0"); if (std::is_signed_v<T> && b == T(-1)) return 0; return a % b; }
#define DIV(T, a, b, line) div_<T>(a, b, line, __func__)
#define REM(T, a, b, line) rem_<T>(a, b, line, __func__)
static inline int64_t shift_(int64_t n, int bits, int line, const char *fn) { if ((uint64_t)n >= (uint64_t)bits) trap(12, line, fn, "a shift by %lld", (long long)n); return n; }
#define SHIFT(n, bits, line) shift_(n, bits, line, __func__)

// T(x) with a check: integers from integers, integers from floats (towards zero)
template <class T, class S> static inline T to_int(S x, int line, const char *fn) {
    if constexpr (std::is_same_v<S, bool>) return T(x);
    else if constexpr (std::is_floating_point_v<S>) {
        constexpr int bits = sizeof(T) * 8 - (std::is_signed_v<T> ? 1 : 0);
        double top = std::ldexp(1.0, bits), low = std::is_signed_v<T> ? -top : 0.0, d = std::trunc((double)x);
        if (!(d >= low && d < top)) trap(6, line, fn, "%g does not fit", (double)x);
        return (T)d;
    } else {
        T y = (T)x;
        if ((S)y != x || ((y < T(0)) != (x < S(0)))) trap(6, line, fn, "%lld does not fit", (long long)x);
        return y;
    }
}
#define TO(T, x, line) to_int<T>(x, line, __func__)
template <class T, class S> static inline T saturating(S x) {
    if constexpr (std::is_floating_point_v<S>) {
        constexpr int bits = sizeof(T) * 8 - (std::is_signed_v<T> ? 1 : 0);
        double top = std::ldexp(1.0, bits), low = std::is_signed_v<T> ? -top : 0.0, d = (double)x;
        if (d != d) return 0;
        if (d <= low) return std::numeric_limits<T>::min();
        if (d >= top) return std::numeric_limits<T>::max();
        return (T)d;
    } else {
        __int128 v = x, lo = std::numeric_limits<T>::min(), hi = std::numeric_limits<T>::max();
        return (T)(v < lo ? lo : v > hi ? hi : v);
    }
}
template <class T, class S> static inline T from_bits(S x) { T r{}; if constexpr (sizeof(T) == sizeof(S)) memcpy(&r, &x, sizeof r); else abort(); return r; }      // the other size stands in a branch that never runs

// ---- memory: one region that is reset by the test runner
static char *region_cur, *region_end;
struct Chunk { Chunk *next; int64_t size; };
static Chunk *region_chunks;
static int64_t region_taken = 0;
static __attribute__((noinline)) void *region_more(int64_t bytes) {
    int64_t size = bytes > (1 << 25) ? bytes + 64 : (1 << 25);
    // memory is only given back between tests, so there is a limit: RUSH_MEMORY_MB, at most and otherwise 3 GiB
    static const int64_t most = [] { const char *e = getenv("RUSH_MEMORY_MB"); long long m = e ? atoll(e) : 3072; return (int64_t)(m > 0 && m < 3072 ? m : 3072) << 20; }();
    if (size < 0 || size > most - region_taken) { fprintf(stderr, "more than %lld MB of memory\n", (long long)(most >> 20)); std::_Exit(137); }
    region_taken += size + 64;
    char *p = (char *)malloc((size_t)size + 64);
    if (!p) trap(13, 0, "alloc", "no memory for %lld bytes", (long long)bytes);
    ((Chunk *)p)->next = region_chunks; ((Chunk *)p)->size = size; region_chunks = (Chunk *)p;
    char *q = (char *)(((uintptr_t)p + sizeof(Chunk) + 15) & ~(uintptr_t)15);
    region_cur = q + ((bytes + 15) & ~(int64_t)15); region_end = p + size;
    return q;
}
static inline void *region_alloc(int64_t bytes) {
    char *q = region_cur; int64_t b = (bytes + 15) & ~(int64_t)15;
    if (__builtin_expect(q == nullptr || region_end - q < b, 0)) return region_more(bytes);
    region_cur = q + b; return q;
}
static void region_reset() { region_taken = 0; while (region_chunks) { Chunk *n = region_chunks->next; free(region_chunks); region_chunks = n; } region_cur = region_end = nullptr; }
template <class T> static T *alloc(int64_t n, int line = 0) {
    if (n < 0 || (unsigned __int128)n * sizeof(T) > ((unsigned __int128)1 << 40)) trap(13, line, "alloc", "%lld elements", (long long)n);
    return (T *)region_alloc(n * (int64_t)sizeof(T)); }

// ---- options, results
struct Unit { bool operator==(const Unit &) const { return true; } };
template <class T> struct Opt { bool some = false; T v{}; };
template <class T> static bool operator==(const Opt<T> &a, const Opt<T> &b) { return a.some == b.some && (!a.some || a.v == b.v); }
template <class T> static bool operator<(const Opt<T> &a, const Opt<T> &b) { return a.some != b.some ? !a.some : a.some && a.v < b.v; }

struct Str { const uint8_t *p = nullptr; int64_t n = 0; };
static inline Str S_(const char *s, int64_t n) { return Str{(const uint8_t *)s, n}; }
static inline bool operator==(Str a, Str b) { return a.n == b.n && (a.n == 0 || memcmp(a.p, b.p, (size_t)a.n) == 0); }
static inline int str_cmp(Str a, Str b) { int64_t n = a.n < b.n ? a.n : b.n; int c = n ? memcmp(a.p, b.p, (size_t)n) : 0; return c ? c : a.n < b.n ? -1 : a.n > b.n; }
static inline bool operator<(Str a, Str b) { return str_cmp(a, b) < 0; }

// ---- runs and lists
template <class T> struct Run { T *p = nullptr; int64_t n = 0; T *begin() const { return p; } T *end() const { return p + n; } };
template <class T> struct List { T *p = nullptr; int64_t n = 0, cap = 0; T *begin() const { return p; } T *end() const { return p + n; } };
template <class T, int64_t N> struct Arr { T a[N ? N : 1]; T *begin() { return a; } const T *begin() const { return a; } };
template <class T, int R> struct Tensor { T *p = nullptr; Arr<int64_t, R> d{}; int64_t len() const { int64_t k = 1; for (int i = 0; i < R; i++) k *= d.a[i]; return k; } };
using String = List<uint8_t>;
template <class T> static Run<T> run(const List<T> &l) { return {l.p, l.n}; }
template <class T> static Run<T> run(const Run<T> &l) { return l; }
template <class T, int64_t N> static Run<T> run(const Arr<T, N> &l) { return {(T *)l.a, N}; }
template <class T, int R> static Run<T> run(const Tensor<T, R> &t) { return {t.p, t.len()}; }
static inline Run<uint8_t> run(Str s) { return {(uint8_t *)s.p, s.n}; }
static inline Str str(const String &s) { return {s.p, s.n}; }
static inline Str str(Str s) { return s; }
template <class T> static bool operator==(Run<T> a, Run<T> b) { if (a.n != b.n) return false; for (int64_t i = 0; i < a.n; i++) if (!(a.p[i] == b.p[i])) return false; return true; }
template <class T> static bool operator==(const List<T> &a, const List<T> &b) { return run(a) == run(b); }
template <class T, int64_t N> static bool operator==(const Arr<T, N> &a, const Arr<T, N> &b) { return run(a) == run(b); }
template <class T, int R> static bool operator==(const Tensor<T, R> &a, const Tensor<T, R> &b) { return a.d == b.d && run(a) == run(b); }
template <class T> static bool operator<(Run<T> a, Run<T> b) { for (int64_t i = 0; i < a.n && i < b.n; i++) { if (a.p[i] < b.p[i]) return true; if (b.p[i] < a.p[i]) return false; } return a.n < b.n; }
template <class T> static bool operator<(const List<T> &a, const List<T> &b) { return run(a) < run(b); }
template <class T, int64_t N> static bool operator<(const Arr<T, N> &a, const Arr<T, N> &b) { return run(a) < run(b); }
static inline char32_t char_from(int64_t v, int line, const char *fn) { if (v < 0 || v > 0x10ffff || (v >= 0xd800 && v < 0xe000)) trap(6, line, fn, "%lld is no character", (long long)v); return (char32_t)v; }

// ---- copies of owned values
template <class T> static const T &deep(const T &x) { return x; }
template <class T> static List<T> deep(const List<T> &l);
template <class T> static Run<T> deep(const Run<T> &l) { return l; }
template <class T, int64_t N> static Arr<T, N> deep(const Arr<T, N> &a) { Arr<T, N> r; for (int64_t i = 0; i < N; i++) r.a[i] = deep(a.a[i]); return r; }
template <class T, int R> static Tensor<T, R> deep(const Tensor<T, R> &t) { Tensor<T, R> r = t; int64_t n = t.len(); r.p = alloc<T>(n); for (int64_t i = 0; i < n; i++) r.p[i] = t.p[i]; return r; }
template <class T> static Opt<T> deep(const Opt<T> &o) { return o.some ? Opt<T>{true, deep(o.v)} : Opt<T>{}; }
template <class... A> static std::tuple<A...> deep(const std::tuple<A...> &t) { return std::apply([](const auto &...x) { return std::tuple<A...>(deep(x)...); }, t); }
template <class T> static List<T> deep(const List<T> &l) { List<T> r; r.p = alloc<T>(l.n); r.n = r.cap = l.n; if constexpr (std::is_arithmetic_v<T>) { if (l.n) memcpy(r.p, l.p, (size_t)l.n * sizeof(T)); } else for (int64_t i = 0; i < l.n; i++) r.p[i] = deep(l.p[i]); return r; }
template <class T> static List<T> list_of(Run<T> l) { return deep(List<T>{l.p, l.n, l.n}); }
static inline String string_of(Str s) { return deep(String{(uint8_t *)s.p, s.n, s.n}); }
template <class T, int64_t N> static Arr<T, N> arr_of(Run<T> l, int line) { if (l.n != N) trap(10, line, "array", "%lld elements where %lld are wanted", (long long)l.n, (long long)N); Arr<T, N> r; for (int64_t i = 0; i < N; i++) r.a[i] = l.p[i]; return r; }
template <class T> static List<T> repeat_(int64_t n, const T &v, int line) { List<T> r; r.p = alloc<T>(n, line); r.n = r.cap = n; for (int64_t i = 0; i < n; i++) r.p[i] = i ? deep(v) : v; return r; }

template <class T> static __attribute__((noinline)) void grow(List<T> &l, int64_t k) {
    int64_t c = l.cap * 2 > l.n + k ? l.cap * 2 : l.n + k; if (c < 8) c = 8;
    T *q = alloc<T>(c); if (l.n) memcpy((void *)q, (void *)l.p, (size_t)l.n * sizeof(T)); l.p = q; l.cap = c; }
template <class T> static inline void push(List<T> &l, T v) { if (__builtin_expect(l.n >= l.cap, 0)) grow(l, 1); l.p[l.n++] = v; }
template <class T> static void extend(List<T> &l, Run<T> r) { if (l.n + r.n > l.cap) grow(l, r.n); for (int64_t i = 0; i < r.n; i++) l.p[l.n + i] = deep(r.p[i]); l.n += r.n; }
template <class T> static Opt<T> pop(List<T> &l) { if (!l.n) return {}; return {true, l.p[--l.n]}; }
template <class T> static void insert(List<T> &l, int64_t i, T v, int line) { if (i < 0 || i > l.n) trap(1, line, "insert", "position %lld of %lld", (long long)i, (long long)l.n); push(l, v); for (int64_t j = l.n - 1; j > i; j--) l.p[j] = l.p[j - 1]; l.p[i] = v; }
template <class T> static T remove(List<T> &l, int64_t i, int line) { idx(i, l.n, line, "remove"); T v = l.p[i]; for (int64_t j = i; j + 1 < l.n; j++) l.p[j] = l.p[j + 1]; l.n--; return v; }
template <class T> static T swap_remove(List<T> &l, int64_t i, int line) { idx(i, l.n, line, "swap_remove"); T v = l.p[i]; l.p[i] = l.p[--l.n]; return v; }
template <class T> static void truncate(List<T> &l, int64_t n) { if (n < l.n) l.n = n < 0 ? 0 : n; }
template <class T> static void reserve(List<T> &l, int64_t k) { if (l.n + k > l.cap) grow(l, k); }
template <class T> static void resize(List<T> &l, int64_t n, const T &v, int line) { if (n < 0) trap(13, line, "resize", "%lld elements", (long long)n); if (n > l.cap) grow(l, n - l.n); for (int64_t j = l.n; j < n; j++) l.p[j] = v; l.n = n; }
template <class T> static List<T> with_capacity(int64_t n, int line) { List<T> r; r.p = alloc<T>(n, line); r.cap = n; return r; }
template <class T, class F> static void retain(List<T> &l, F f) { int64_t k = 0; for (int64_t i = 0; i < l.n; i++) if (f(l.p[i])) l.p[k++] = l.p[i]; l.n = k; }
template <class T> static Run<T> part(Run<T> r, int64_t a, int64_t b, int line, const char *fn) { if (a < 0 || a > b || b > r.n) trap(10, line, fn, "%lld..%lld is outside 0..%lld", (long long)a, (long long)b, (long long)r.n); return {r.p + a, b - a}; }
static inline Str part(Str r, int64_t a, int64_t b, int line, const char *fn) { if (a < 0 || a > b || b > r.n) trap(10, line, fn, "%lld..%lld is outside 0..%lld", (long long)a, (long long)b, (long long)r.n);
    if ((a < r.n && (r.p[a] & 0xc0) == 0x80) || (b < r.n && (r.p[b] & 0xc0) == 0x80)) trap(10, line, fn, "a cut inside of a character"); return {r.p + a, b - a}; }
template <class T> static void copy_run(Run<T> a, Run<T> b, int line) { if (a.n != b.n) trap(10, line, "copy", "%lld elements into %lld", (long long)b.n, (long long)a.n); if (a.p <= b.p) for (int64_t i = 0; i < a.n; i++) a.p[i] = deep(b.p[i]); else for (int64_t i = a.n; i-- > 0;) a.p[i] = deep(b.p[i]); }
template <class T> static void fill_run(Run<T> a, const T &v) { for (int64_t i = 0; i < a.n; i++) a.p[i] = v; }
template <class T, class F> static void sort_(Run<T> r, F less) { std::stable_sort(r.p, r.p + r.n, less); }
template <class T> static bool total_less(const T &a, const T &b) { if constexpr (std::is_floating_point_v<T>) { if (a != a) return false; if (b != b) return true; if (a == b) return std::signbit(a) && !std::signbit(b); return a < b; } else return a < b; }
template <class... A> static bool total_less(const std::tuple<A...> &a, const std::tuple<A...> &b) {
    bool res = false, done = false;
    [&]<size_t... I>(std::index_sequence<I...>) { ((done ? void() : (void)(total_less(std::get<I>(a), std::get<I>(b)) ? (res = true, done = true) : total_less(std::get<I>(b), std::get<I>(a)) ? (done = true) : false)), ...); }(std::index_sequence_for<A...>{});
    return res; }
template <class T> static bool order_less(T x) { if constexpr (std::is_same_v<T, bool>) return x; else if constexpr (std::is_arithmetic_v<T>) return x < 0; else return x.tag == 0; }
template <class T> static int64_t lower_bound_(Run<T> r, const T &v) { int64_t lo = 0, hi = r.n; while (lo < hi) { int64_t m = lo + (hi - lo) / 2; if (r.p[m] < v) lo = m + 1; else hi = m; } return lo; }
template <class T> static int64_t upper_bound_(Run<T> r, const T &v) { int64_t lo = 0, hi = r.n; while (lo < hi) { int64_t m = lo + (hi - lo) / 2; if (v < r.p[m]) hi = m; else lo = m + 1; } return lo; }
template <class T, class F> static int64_t partition_point_(Run<T> r, F f) { int64_t lo = 0, hi = r.n; while (lo < hi) { int64_t m = lo + (hi - lo) / 2; if (f(r.p[m])) lo = m + 1; else hi = m; } return lo; }

template <class T, int R> static Tensor<T, R> tensor_make(Arr<int64_t, R> d, int line) { Tensor<T, R> t; t.d = d; unsigned __int128 n = 1; for (int i = 0; i < R; i++) { if (d.a[i] < 0) trap(13, line, "tensor", "a negative size"); n *= (unsigned __int128)d.a[i]; if (n > ((unsigned __int128)1 << 40)) trap(13, line, "tensor", "too many elements"); } t.p = alloc<T>((int64_t)n, line); return t; }
template <class T, int R> static Tensor<T, R> tensor_full(Arr<int64_t, R> d, const T &v, int line) { Tensor<T, R> t = tensor_make<T, R>(d, line); int64_t n = t.len(); for (int64_t i = 0; i < n; i++) t.p[i] = v; return t; }
template <class T, int R> static Tensor<T, R - 1> tensor_row(const Tensor<T, R> &t, int64_t i, int line, const char *fn) { idx(i, t.d.a[0], line, fn); Tensor<T, R - 1> r; int64_t k = 1; for (int j = 1; j < R; j++) { r.d.a[j - 1] = t.d.a[j]; k *= t.d.a[j]; } r.p = t.p + i * k; return r; }
template <class T, int R> static Tensor<T, R> tensor_rows(const Tensor<T, R> &t, int64_t a, int64_t b, int line, const char *fn) { if (a < 0 || a > b || b > t.d.a[0]) trap(10, line, fn, "rows %lld..%lld of %lld", (long long)a, (long long)b, (long long)t.d.a[0]); Tensor<T, R> r = t; int64_t k = 1; for (int j = 1; j < R; j++) k *= t.d.a[j]; r.p = t.p + a * k; r.d.a[0] = b - a; return r; }

// ---- errors, results
struct Error { Str text; int32_t kind = 0; int64_t status = 0; };
template <class T> struct Res { bool ok = false; T v{}; Error e{}; };
template <class T> static Res<T> deep(const Res<T> &o) { return o.ok ? Res<T>{true, deep(o.v), {}} : o; }
template <class T> static bool operator==(const Res<T> &a, const Res<T> &b) { return a.ok == b.ok && (!a.ok || a.v == b.v); }
static inline bool operator==(const Error &a, const Error &b) { return a.text == b.text && a.kind == b.kind; }

// ---- text
static inline void put(String &w, Str s) { if (w.n + s.n > w.cap) grow(w, s.n); if (s.n) memcpy(w.p + w.n, s.p, (size_t)s.n); w.n += s.n; }
static inline void put_char(String &w, char32_t c) {
    uint8_t b[4]; int n;
    if (c < 0x80) { b[0] = (uint8_t)c; n = 1; } else if (c < 0x800) { b[0] = 0xc0 | c >> 6; b[1] = 0x80 | (c & 63); n = 2; }
    else if (c < 0x10000) { b[0] = 0xe0 | c >> 12; b[1] = 0x80 | (c >> 6 & 63); b[2] = 0x80 | (c & 63); n = 3; }
    else { b[0] = 0xf0 | c >> 18; b[1] = 0x80 | (c >> 12 & 63); b[2] = 0x80 | (c >> 6 & 63); b[3] = 0x80 | (c & 63); n = 4; }
    put(w, {b, n}); }
static inline Str char_str(char32_t c) { String w; put_char(w, c); return str(w); }
static inline int64_t utf8_len(Str s, int64_t i) { uint8_t b = s.p[i]; return b < 0x80 ? 1 : b < 0xe0 ? 2 : b < 0xf0 ? 3 : 4; }
static inline char32_t utf8_at(Str s, int64_t i) { const uint8_t *q = s.p + i; uint8_t b = q[0]; if (b < 0x80) return b; if (b < 0xe0) return (b & 31) << 6 | (q[1] & 63); if (b < 0xf0) return (b & 15) << 12 | (q[1] & 63) << 6 | (q[2] & 63); return (b & 7) << 18 | (q[1] & 63) << 12 | (q[2] & 63) << 6 | (q[3] & 63); }
static bool utf8_valid(Run<uint8_t> r) { int64_t i = 0; while (i < r.n) { uint8_t b = r.p[i]; int k = b < 0x80 ? 1 : b >= 0xc2 && b < 0xe0 ? 2 : b >= 0xe0 && b < 0xf0 ? 3 : b >= 0xf0 && b < 0xf5 ? 4 : 0; if (!k || i + k > r.n) return false;
        for (int j = 1; j < k; j++) if ((r.p[i + j] & 0xc0) != 0x80) return false;
        if (k == 3 && ((b == 0xe0 && r.p[i + 1] < 0xa0) || (b == 0xed && r.p[i + 1] >= 0xa0))) return false;
        if (k == 4 && ((b == 0xf0 && r.p[i + 1] < 0x90) || (b == 0xf4 && r.p[i + 1] >= 0x90))) return false;
        i += k; } return true; }
static Opt<int64_t> str_find(Str s, Str t) { if (t.n == 0) return {true, 0}; for (int64_t i = 0; i + t.n <= s.n; i++) if (s.p[i] == t.p[0] && memcmp(s.p + i, t.p, (size_t)t.n) == 0) return {true, i}; return {}; }
static Opt<int64_t> str_rfind(Str s, Str t) { for (int64_t i = s.n - t.n; i >= 0; i--) if (t.n == 0 || memcmp(s.p + i, t.p, (size_t)t.n) == 0) return {true, i}; return {}; }
static inline bool starts_with(Str s, Str t) { return s.n >= t.n && (t.n == 0 || memcmp(s.p, t.p, (size_t)t.n) == 0); }
static inline bool ends_with(Str s, Str t) { return s.n >= t.n && (t.n == 0 || memcmp(s.p + s.n - t.n, t.p, (size_t)t.n) == 0); }
static inline bool is_space(uint8_t c) { return c == ' ' || (c >= 9 && c <= 13); }
static inline Str trim_start(Str s) { while (s.n && is_space(s.p[0])) { s.p++; s.n--; } return s; }
static inline Str trim_end(Str s) { while (s.n && is_space(s.p[s.n - 1])) s.n--; return s; }
static inline Str slice(Str s, int64_t a, int64_t b) { a = a < 0 ? 0 : a > s.n ? s.n : a; b = b < a ? a : b > s.n ? s.n : b; while (a > 0 && a < s.n && (s.p[a] & 0xc0) == 0x80) a--; while (b > a && b < s.n && (s.p[b] & 0xc0) == 0x80) b--; return {s.p + a, b - a}; }
static List<Str> split(Str s, Str sep) { List<Str> r; int64_t a = 0; if (sep.n) for (;;) { Opt<int64_t> i = str_find({s.p + a, s.n - a}, sep); if (!i.some) break; push(r, Str{s.p + a, i.v}); a += i.v + sep.n; } push(r, Str{s.p + a, s.n - a}); return r; }
static List<Str> split_whitespace(Str s) { List<Str> r; int64_t i = 0; for (;;) { while (i < s.n && is_space(s.p[i])) i++; if (i >= s.n) return r; int64_t a = i; while (i < s.n && !is_space(s.p[i])) i++; push(r, Str{s.p + a, i - a}); } }
static List<Str> lines(Str s) { List<Str> r; int64_t a = 0; for (int64_t i = 0; i < s.n; i++) if (s.p[i] == '\n') { int64_t e = i > a && s.p[i - 1] == '\r' ? i - 1 : i; push(r, Str{s.p + a, e - a}); a = i + 1; } if (a < s.n) push(r, Str{s.p + a, s.n - a}); return r; }
static List<char32_t> chars(Str s) { List<char32_t> r; for (int64_t i = 0; i < s.n; i += utf8_len(s, i)) push(r, utf8_at(s, i)); return r; }
static String replace(Str s, Str a, Str b) { String w; List<Str> ps = split(s, a); for (int64_t i = 0; i < ps.n; i++) { if (i) put(w, b); put(w, ps.p[i]); } return w; }
static String lower_ascii(Str s) { String w = string_of(s); for (auto &c : run(w)) if (c >= 'A' && c <= 'Z') c += 32; return w; }
static String upper_ascii(Str s) { String w = string_of(s); for (auto &c : run(w)) if (c >= 'a' && c <= 'z') c -= 32; return w; }
static inline Opt<int64_t> to_digit(char32_t c, int64_t radix) { int64_t d = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'z' ? c - 'a' + 10 : c >= 'A' && c <= 'Z' ? c - 'A' + 10 : 99; if (d < radix) return {true, d}; return {}; }
static Res<int64_t> parse_int(Str s) {
    Str t = s; bool neg = t.n && t.p[0] == '-'; if (t.n && (t.p[0] == '-' || t.p[0] == '+')) { t.p++; t.n--; }
    int radix = 10; if (t.n > 2 && t.p[0] == '0' && (t.p[1] == 'x' || t.p[1] == 'b' || t.p[1] == 'o')) { radix = t.p[1] == 'x' ? 16 : t.p[1] == 'b' ? 2 : 8; t.p += 2; t.n -= 2; }
    __int128 v = 0; bool any = false;
    for (int64_t i = 0; i < t.n; i++) { if (t.p[i] == '_' && any) continue; auto d = to_digit(t.p[i], radix); if (!d.some) return {false, 0, {S_("no number", 9), 7}}; v = v * radix + d.v; any = true; if (v > ((__int128)1 << 64)) return {false, 0, {S_("too large", 9), 7}}; }
    if (neg) v = -v;
    if (!any || v > INT64_MAX || v < INT64_MIN) return {false, 0, {S_("no number", 9), 7}};
    return {true, (int64_t)v, {}}; }
static Res<double> parse_float(Str s) {
    char b[600]; if (s.n == 0 || s.n > 500) return {false, 0, {S_("no number", 9), 7}};
    int64_t k = 0; for (int64_t i = 0; i < s.n; i++) { uint8_t c = s.p[i]; if (c == '_') continue; if (!((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '-' || c == '+')) return {false, 0, {S_("no number", 9), 7}}; b[k++] = (char)c; }
    b[k] = 0; char *e; double v = strtod(b, &e); if (*e || e == b) return {false, 0, {S_("no number", 9), 7}};
    return {true, v, {}}; }

struct Fmt { char32_t fill = ' '; char align = 0; bool plus = false, alt = false, zero = false; int64_t width = 0, digits = -1; char kind = 0; };
static void put_padded(String &w, Str s, const Fmt &f, bool number) {
    int64_t n = 0; for (int64_t i = 0; i < s.n; i += utf8_len(s, i)) n++;
    int64_t pad = f.width - n; if (pad <= 0) { put(w, s); return; }
    if (f.zero && number && !f.align) { if (s.n && (s.p[0] == '-' || s.p[0] == '+')) { put(w, {s.p, 1}); s.p++; s.n--; } if (s.n > 1 && s.p[0] == '0' && (s.p[1] == 'x' || s.p[1] == 'b' || s.p[1] == 'o')) { put(w, {s.p, 2}); s.p += 2; s.n -= 2; } while (pad-- > 0) put_char(w, '0'); put(w, s); return; }
    char al = f.align ? f.align : number ? '>' : '<'; int64_t a = al == '<' ? 0 : al == '>' ? pad : pad / 2;
    for (int64_t i = 0; i < a; i++) put_char(w, f.fill); put(w, s); for (int64_t i = a; i < pad; i++) put_char(w, f.fill); }
static void put_int(String &w, unsigned __int128 v, bool neg, const Fmt &f) {
    char b[140]; int k = 140; int radix = f.kind == 'x' || f.kind == 'X' ? 16 : f.kind == 'b' ? 2 : f.kind == 'o' ? 8 : 10;
    do { b[--k] = (f.kind == 'X' ? "0123456789ABCDEF" : "0123456789abcdef")[(int)(v % radix)]; v /= radix; } while (v);
    if (f.alt && radix != 10) { b[--k] = radix == 16 ? 'x' : radix == 2 ? 'b' : 'o'; b[--k] = '0'; }
    if (neg) b[--k] = '-'; else if (f.plus) b[--k] = '+';
    put_padded(w, {(uint8_t *)b + k, 140 - k}, f, true); }
template <class T> static void shortest(char *b, T x) { for (int p = 1; p <= 17; p++) { snprintf(b, 64, "%.*e", p - 1, (double)x); if ((T)strtod(b, nullptr) == x) return; } }
template <class T> static void put_float(String &w, T x, const Fmt &f) {
    char b[800]; int k = 0;
    if (x != x) { put_padded(w, S_("NaN", 3), f, true); return; }
    if (std::isinf(x)) { put_padded(w, x < 0 ? S_("-inf", 4) : f.plus ? S_("+inf", 4) : S_("inf", 3), f, true); return; }
    if (f.kind == 'e') { if (f.digits >= 0) snprintf(b, sizeof b, "%s%.*e", f.plus && !std::signbit(x) ? "+" : "", (int)f.digits, (double)x); else shortest(b, x); char *e = strchr(b, 'e'); int ex = atoi(e + 1); snprintf(e + 1, 20, "%d", ex); put_padded(w, S_(b, (int64_t)strlen(b)), f, true); return; }
    if (f.digits >= 0) { snprintf(b, sizeof b, "%s%.*f", f.plus && !std::signbit(x) ? "+" : "", (int)f.digits, (double)x); put_padded(w, S_(b, (int64_t)strlen(b)), f, true); return; }
    char s[64]; shortest(s, x); bool neg = s[0] == '-'; char *m = s + neg; char *e = strchr(m, 'e'); int ex = atoi(e + 1); *e = 0;
    char dg[40]; int n = 0; for (char *q = m; *q; q++) if (*q != '.') dg[n++] = *q;
    if (neg) b[k++] = '-'; else if (f.plus) b[k++] = '+';
    if (ex >= 16 || ex < -5) { b[k++] = dg[0]; if (n > 1) { b[k++] = '.'; for (int i = 1; i < n; i++) b[k++] = dg[i]; } k += snprintf(b + k, 20, "e%d", ex); }
    else if (ex < 0) { b[k++] = '0'; b[k++] = '.'; for (int i = -1; i > ex; i--) b[k++] = '0'; for (int i = 0; i < n; i++) b[k++] = dg[i]; }
    else { for (int i = 0; i <= ex || i < n; i++) { if (i == ex + 1) b[k++] = '.'; b[k++] = i < n ? dg[i] : '0'; } if (n <= ex + 1) { b[k++] = '.'; b[k++] = '0'; } }
    put_padded(w, {(uint8_t *)b, k}, f, true); }
static void put_quoted(String &w, Str s) { put_char(w, '"'); for (int64_t i = 0; i < s.n; i++) { uint8_t c = s.p[i]; if (c == '"' || c == '\\') { put_char(w, '\\'); push(w, c); } else if (c == '\n') put(w, S_("\\n", 2)); else if (c == '\t') put(w, S_("\\t", 2)); else if (c == '\r') put(w, S_("\\r", 2)); else if (c < 32) { char b[12]; int k = snprintf(b, 12, "\\u{%x}", c); put(w, S_(b, k)); } else push(w, c); } put_char(w, '"'); }

// show(w, x, inside, format): the text of a value; types of the program have functions of their own
template <class T> static void show(String &w, const T &x, bool in, const Fmt &f);
template <class T> static void show_run(String &w, Run<T> r) { put_char(w, '['); for (int64_t i = 0; i < r.n; i++) { if (i) put(w, S_(", ", 2)); show(w, r.p[i], true, Fmt{}); } put_char(w, ']'); }
template <class T> struct Shower { static void go(String &w, const T &x, bool in, const Fmt &f) {
    if constexpr (std::is_same_v<T, bool>) put_padded(w, x ? S_("true", 4) : S_("false", 5), f, false);
    else if constexpr (std::is_same_v<T, char32_t>) { String t; if (in || f.kind == '?') { put_char(t, '\''); put_char(t, x); put_char(t, '\''); } else put_char(t, x); put_padded(w, str(t), f, false); }
    else if constexpr (std::is_floating_point_v<T>) put_float(w, x, f);
    else if constexpr (std::is_integral_v<T>) { if (f.kind == 0 && f.digits >= 0) put_float(w, (double)x, f); else put_int(w, std::is_signed_v<T> && x < 0 && f.kind && f.kind != '?' ? (unsigned __int128)(uint64_t)(int64_t)x : x < 0 ? -(unsigned __int128)(__int128)x : (unsigned __int128)x, x < 0 && !(f.kind && f.kind != '?'), f); }
    else show_nom(w, x); } };
template <> struct Shower<Str> { static void go(String &w, Str x, bool in, const Fmt &f) { if (in || f.kind == '?') { String t; put_quoted(t, x); put_padded(w, str(t), f, false); } else { Str s = x; if (f.digits >= 0) { int64_t i = 0, k = 0; while (i < s.n && k < f.digits) { i += utf8_len(s, i); k++; } s.n = i; } put_padded(w, s, f, false); } } };
template <class T> struct Shower<List<T>> { static void go(String &w, const List<T> &x, bool in, const Fmt &f) { if constexpr (std::is_same_v<T, uint8_t>) Shower<Str>::go(w, str(x), in, f); else show_run(w, run(x)); } };
template <class T> struct Shower<Run<T>> { static void go(String &w, const Run<T> &x, bool, const Fmt &) { show_run(w, x); } };
template <class T, int64_t N> struct Shower<Arr<T, N>> { static void go(String &w, const Arr<T, N> &x, bool, const Fmt &) { show_run(w, run(x)); } };
template <class T, int R> struct Shower<Tensor<T, R>> { static void go(String &w, const Tensor<T, R> &x, bool, const Fmt &f) { if constexpr (R == 1) show_run(w, Run<T>{x.p, x.d.a[0]}); else { put_char(w, '['); for (int64_t i = 0; i < x.d.a[0]; i++) { if (i) put(w, S_(", ", 2)); auto r = tensor_row(x, i, 0, ""); Shower<Tensor<T, R - 1>>::go(w, r, true, f); } put_char(w, ']'); } } };
template <class T> struct Shower<Opt<T>> { static void go(String &w, const Opt<T> &x, bool, const Fmt &) { if (!x.some) { put(w, S_("None", 4)); return; } put(w, S_("Some(", 5)); show(w, x.v, true, Fmt{}); put_char(w, ')'); } };
template <> struct Shower<Unit> { static void go(String &w, const Unit &, bool, const Fmt &) { put(w, S_("()", 2)); } };
template <> struct Shower<Error> { static void go(String &w, const Error &e, bool in, const Fmt &f) { Shower<Str>::go(w, e.text, in, f); } };
template <class T> struct Shower<Res<T>> { static void go(String &w, const Res<T> &x, bool, const Fmt &) { put(w, x.ok ? S_("Ok(", 3) : S_("Err(", 4)); if (x.ok) show(w, x.v, true, Fmt{}); else show(w, x.e, true, Fmt{}); put_char(w, ')'); } };
template <class... A> struct Shower<std::tuple<A...>> { static void go(String &w, const std::tuple<A...> &x, bool, const Fmt &) { put_char(w, '('); int i = 0; std::apply([&](const auto &...y) { ((put(w, i++ ? S_(", ", 2) : S_("", 0)), show(w, y, true, Fmt{})), ...); }, x); put_char(w, ')'); } };
template <class T> static void show(String &w, const T &x, bool in, const Fmt &f) { Shower<T>::go(w, x, in, f); }
template <class T> static void show_padded(String &w, const T &x, const Fmt &f) { if constexpr (std::is_arithmetic_v<T> || std::is_same_v<T, Str> || std::is_same_v<T, String>) show(w, x, false, f); else { String t; show(t, x, false, f); put_padded(w, str(t), f, false); } }

// ---- integers
template <class T> static inline T abs_(T x, int line) { if constexpr (std::is_integral_v<T>) { if (x < 0) { if (x == std::numeric_limits<T>::min()) trap(3, line, "abs", "overflow"); return T(-x); } return x; } else return std::fabs(x); }
template <class T> static inline T min_(T a, T b) { if constexpr (std::is_floating_point_v<T>) { if (a != a) return b; if (b != b) return a; if (a == b) return std::signbit(a) ? a : b; return a < b ? a : b; } else return b < a ? b : a; }
template <class T> static inline T max_(T a, T b) { if constexpr (std::is_floating_point_v<T>) { if (a != a) return b; if (b != b) return a; if (a == b) return std::signbit(a) ? b : a; return a > b ? a : b; } else return a < b ? b : a; }
template <class T> static inline T fmin_fast(T a, T b) { return min_(a, b); }
static inline int64_t div_floor(int64_t a, int64_t b, int line) { if (b == 0) trap(5, line, "div_floor", "a division by 0"); int64_t q = a / b; return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q; }
static inline int64_t div_ceil(int64_t a, int64_t b, int line) { if (b == 0) trap(5, line, "div_ceil", "a division by 0"); int64_t q = a / b; return (a % b != 0 && (a < 0) == (b < 0)) ? q + 1 : q; }
static inline int64_t rem_euclid(int64_t a, int64_t b, int line) { if (b == 0) trap(5, line, "rem_euclid", "a division by 0"); int64_t r = a % b; return r < 0 ? r + (b < 0 ? -b : b) : r; }
static inline int64_t mod_floor(int64_t a, int64_t b, int line) { if (b == 0) trap(5, line, "mod_floor", "a division by 0"); int64_t r = a % b; return r != 0 && (r < 0) != (b < 0) ? r + b : r; }
template <class T> static T ipow(T x, int64_t n, int line) { __int128 r = 1; for (int64_t i = 0; i < n; i++) { r *= x; if (r > (__int128)std::numeric_limits<T>::max() || r < (__int128)std::numeric_limits<T>::min()) trap(4, line, "pow", "overflow"); } return (T)r; }
template <class T> static inline int64_t clz(T x) { using U = std::make_unsigned_t<T>; U u = (U)x; return u == 0 ? sizeof(T) * 8 : __builtin_clzll((uint64_t)u) - (64 - sizeof(T) * 8); }
template <class T> static inline int64_t ctz(T x) { using U = std::make_unsigned_t<T>; U u = (U)x; return u == 0 ? sizeof(T) * 8 : __builtin_ctzll((uint64_t)u); }
template <class T> static inline int64_t popcount(T x) { return __builtin_popcountll((uint64_t)(std::make_unsigned_t<T>)x); }
template <class T> static inline T rotl(T x, int64_t n) { using U = std::make_unsigned_t<T>; int b = sizeof(T) * 8; n = ((n % b) + b) % b; return n ? (T)((U)x << n | (U)x >> (b - n)) : x; }
template <class T> static T gcd_(T a, T b) { while (b) { T t = a % b; a = b; b = t; } return a < 0 ? -a : a; }
template <class T> static inline T le_bytes(Run<uint8_t> r, int line) { if (r.n != (int64_t)sizeof(T)) trap(10, line, "from_le_bytes", "%lld bytes", (long long)r.n); T x; memcpy(&x, r.p, sizeof x); return x; }
template <class T> static inline Arr<uint8_t, (int64_t)sizeof(T)> to_le(T x) { Arr<uint8_t, (int64_t)sizeof(T)> r; memcpy(r.a, &x, sizeof x); return r; }

// ---- chains: next() gives an option; positions from the back where it is possible
template <class T> struct ItRun { using E = T; T *p, *q; Opt<T> next() { if (p == q) return {}; return {true, *p++}; } Opt<T> back() { if (p == q) return {}; return {true, *--q}; } int64_t size() const { return q - p; } };
struct ItRange { using E = int64_t; int64_t a, b; Opt<int64_t> next() { if (a >= b) return {}; return {true, a++}; } Opt<int64_t> back() { if (a >= b) return {}; return {true, --b}; } int64_t size() const { return b > a ? b - a : 0; } };
template <class I, class F> struct ItMap { I i; F f; using E = std::decay_t<decltype(std::declval<F>()(std::declval<typename I::E>()))>; Opt<E> next() { auto x = i.next(); if (!x.some) return {}; return {true, f(x.v)}; } Opt<E> back() { auto x = i.back(); if (!x.some) return {}; return {true, f(x.v)}; } int64_t size() const { return i.size(); } };
template <class I, class F> struct ItFilter { I i; F f; using E = typename I::E; Opt<E> next() { for (;;) { auto x = i.next(); if (!x.some || f(x.v)) return x; } } Opt<E> back() { for (;;) { auto x = i.back(); if (!x.some || f(x.v)) return x; } } };
template <class I, class F> struct ItFilterMap { I i; F f; using O = std::decay_t<decltype(std::declval<F>()(std::declval<typename I::E>()))>; using E = decltype(O::v); Opt<E> next() { for (;;) { auto x = i.next(); if (!x.some) return {}; auto y = f(x.v); if (y.some) return y; } } };
template <class I> struct ItEnum { I i; int64_t k = 0; using E = std::tuple<int64_t, typename I::E>; Opt<E> next() { auto x = i.next(); if (!x.some) return {}; return {true, E{k++, x.v}}; } Opt<E> back() { int64_t n = i.size(); auto x = i.back(); if (!x.some) return {}; return {true, E{k + n - 1, x.v}}; } int64_t size() const { return i.size(); } };
template <class I, class J> struct ItZip { I i; J j; using E = std::tuple<typename I::E, typename J::E>; Opt<E> next() { auto x = i.next(); if (!x.some) return {}; auto y = j.next(); if (!y.some) return {}; return {true, E{x.v, y.v}}; } int64_t size() const { return std::min(i.size(), j.size()); } };
template <class I> struct ItRev { I i; using E = typename I::E; Opt<E> next() { return i.back(); } Opt<E> back() { return i.next(); } int64_t size() const { return i.size(); } };
template <class I> struct ItStep { I i; int64_t n; bool first = true; using E = typename I::E; Opt<E> next() { if (first) { first = false; return i.next(); } for (int64_t k = 1; k < n; k++) if (!i.next().some) return {}; return i.next(); } };
template <class I> struct ItTake { I i; int64_t n; using E = typename I::E; Opt<E> next() { if (n <= 0) return {}; n--; return i.next(); } };
template <class I> struct ItSkip { I i; int64_t n; using E = typename I::E; Opt<E> next() { while (n > 0) { n--; if (!i.next().some) return {}; } return i.next(); } };
template <class I, class F> struct ItTakeWhile { I i; F f; bool end = false; using E = typename I::E; Opt<E> next() { if (end) return {}; auto x = i.next(); if (x.some && f(x.v)) return x; end = true; return {}; } };
template <class I, class F> struct ItSkipWhile { I i; F f; bool on = false; using E = typename I::E; Opt<E> next() { for (;;) { auto x = i.next(); if (!x.some || on || !f(x.v)) { on = true; return x; } } } };
template <class I, class J> struct ItChain { I i; J j; bool second = false; using E = typename I::E; Opt<E> next() { if (!second) { auto x = i.next(); if (x.some) return x; second = true; } return j.next(); } };
template <class T> struct ItWindows { Run<T> r; int64_t n; int64_t k = 0; using E = Run<T>; Opt<E> next() { if (k + n > r.n) return {}; return {true, Run<T>{r.p + k++, n}}; } int64_t size() const { return std::max<int64_t>(0, r.n - n + 1 - k); } };
template <class T> struct ItChunks { Run<T> r; int64_t n; int64_t k = 0; using E = Run<T>; Opt<E> next() { if (k >= r.n) return {}; int64_t m = std::min(n, r.n - k); Run<T> x{r.p + k, m}; k += n; return {true, x}; } int64_t size() const { return (r.n - k + n - 1) / n; } };
template <class T, int64_t N> struct ItArrays { Run<T> r; int64_t k = 0; using E = Arr<T, N>; Opt<E> next() { if (k + N > r.n) return {}; E x; for (int64_t i = 0; i < N; i++) x.a[i] = r.p[k + i]; k += N; return {true, x}; } int64_t size() const { return (r.n - k) / N; } };
template <class I, class A, class F> struct ItScan { I i; A a; F f; using E = A; Opt<E> next() { auto x = i.next(); if (!x.some) return {}; a = f(a, x.v); return {true, a}; } };
template <class I> struct ItDedup { I i; bool has = false; typename I::E last{}; using E = typename I::E; Opt<E> next() { for (;;) { auto x = i.next(); if (!x.some) return {}; if (has && last == x.v) continue; has = true; last = x.v; return x; } } };
template <class I, class F> struct ItInspect { I i; F f; using E = typename I::E; Opt<E> next() { auto x = i.next(); if (x.some) f(x.v); return x; } };

template <class T> static ItRun<T> iter(const List<T> &l) { return {l.p, l.p + l.n}; }
template <class T> static ItRun<T> iter(const Run<T> &l) { return {l.p, l.p + l.n}; }
template <class T, int64_t N> static ItRun<T> iter(const Arr<T, N> &l) { return {(T *)l.a, (T *)l.a + N}; }
template <class T> static ItRun<T> iter(const Tensor<T, 1> &l) { return {l.p, l.p + l.d.a[0]}; }
static inline ItRange iter(const ItRange &r) { return r; }
template <class I> static auto iter(const I &i) -> decltype(std::declval<I>().next(), I(i)) { return i; }
template <class I, class F> static auto flat(I i, F f) { using L = std::decay_t<decltype(f(i.next().v))>; using E = typename decltype(iter(std::declval<L>()))::E; List<E> r; for (;;) { auto x = i.next(); if (!x.some) return r; auto l = f(x.v); auto j = iter(l); for (;;) { auto y = j.next(); if (!y.some) break; push(r, y.v); } } }

template <class I> static auto collect(I i) { List<typename I::E> r; for (;;) { auto x = i.next(); if (!x.some) return r; push(r, deep(x.v)); } }
template <class S, class I> static S sum_int(I i, int line) { __int128 s = 0; for (;;) { auto x = i.next(); if (!x.some) break; s += x.v; } if (s > (__int128)std::numeric_limits<S>::max() || s < (__int128)std::numeric_limits<S>::min()) trap(2, line, "sum", "the total does not fit"); return (S)s; }
// what a loop adds up, spec 6.1
template <class T> static T add_up(T v, const T *x, int64_t n) {
    if (n < 16) { for (int64_t i = 0; i < n; i++) v += x[i]; return v; }
    List<T> parts; for (int64_t a = 0; a < n; a += 16384) { int64_t m = std::min<int64_t>(16384, n - a); T l[32]; for (T &q : l) q = (T)-0.0; for (int64_t i = 0; i < m; i++) l[i % 32] += x[a + i]; for (int w = 16; w; w >>= 1) for (int j = 0; j < w; j++) l[j] += l[j + w]; push(parts, l[0]); }
    return v + add_up<T>((T)-0.0, parts.p, parts.n); }
template <class T, class I> static T sum_float(I i) { List<T> l; for (;;) { auto x = i.next(); if (!x.some) break; push(l, (T)x.v); } return add_up<T>(0, l.p, l.n); }
template <class T, class I> static T product_(I i) { T s = 1; for (;;) { auto x = i.next(); if (!x.some) return s; s *= x.v; } }
template <class I> static int64_t count_(I i) { int64_t n = 0; while (i.next().some) n++; return n; }
template <class I> static auto min_of(I i) { auto m = i.next(); if (m.some) for (;;) { auto x = i.next(); if (!x.some) break; if constexpr (std::is_floating_point_v<decltype(x.v)>) m.v = min_(m.v, x.v); else if (x.v < m.v) m = x; } return m; }
template <class I> static auto max_of(I i) { auto m = i.next(); if (m.some) for (;;) { auto x = i.next(); if (!x.some) break; if constexpr (std::is_floating_point_v<decltype(x.v)>) m.v = max_(m.v, x.v); else if (m.v < x.v) m = x; } return m; }
template <class I, class F> static auto min_by_(I i, F before) { auto m = i.next(); if (m.some) for (;;) { auto x = i.next(); if (!x.some) break; if (order_less(before(x.v, m.v))) m = x; } return m; }
template <class I, class F> static auto max_by_(I i, F before) { auto m = i.next(); if (m.some) for (;;) { auto x = i.next(); if (!x.some) break; if (order_less(before(m.v, x.v))) m = x; } return m; }
template <class I, class F> static auto min_by_key_(I i, F f) { auto m = i.next(); if (m.some) { auto k = f(m.v); for (;;) { auto x = i.next(); if (!x.some) break; auto j = f(x.v); if (total_less(j, k)) { m = x; k = j; } } } return m; }
template <class I, class F> static auto max_by_key_(I i, F f) { auto m = i.next(); if (m.some) { auto k = f(m.v); for (;;) { auto x = i.next(); if (!x.some) break; auto j = f(x.v); if (total_less(k, j)) { m = x; k = j; } } } return m; }
template <class I, class F> static bool any_(I i, F f) { for (;;) { auto x = i.next(); if (!x.some) return false; if (f(x.v)) return true; } }
template <class I, class F> static bool all_(I i, F f) { for (;;) { auto x = i.next(); if (!x.some) return true; if (!f(x.v)) return false; } }
template <class I, class F> static auto find_(I i, F f) { for (;;) { auto x = i.next(); if (!x.some || f(x.v)) return x; } }
template <class I, class F> static Opt<int64_t> position_(I i, F f) { for (int64_t k = 0;; k++) { auto x = i.next(); if (!x.some) return {}; if (f(x.v)) return {true, k}; } }
template <class I, class A, class F> static A fold_(I i, A a, F f) { for (;;) { auto x = i.next(); if (!x.some) return a; a = f(a, x.v); } }
template <class I, class F> static auto reduce_(I i, F f) { auto m = i.next(); if (m.some) for (;;) { auto x = i.next(); if (!x.some) break; m.v = f(m.v, x.v); } return m; }
template <class I> static auto last_(I i) { auto m = i.next(); for (;;) { auto x = i.next(); if (!x.some) return m; m = x; } }
template <class I> static auto nth_(I i, int64_t n) { for (;;) { auto x = i.next(); if (!x.some || n-- <= 0) return x; } }
template <class I, class F> static void for_each_(I i, F f) { for (;;) { auto x = i.next(); if (!x.some) return; f(x.v); } }
template <class I> static String join_(I i, Str sep) { String w; bool first = true; for (;;) { auto x = i.next(); if (!x.some) return w; if (!first) put(w, sep); first = false; show(w, x.v, false, Fmt{}); } }
template <class I, class F> static auto partition_(I i, F f) { List<typename I::E> a, b; for (;;) { auto x = i.next(); if (!x.some) return std::make_tuple(a, b); if (f(x.v)) push(a, x.v); else push(b, x.v); } }
template <class I> static auto unzip_(I i) { using E = typename I::E; List<std::tuple_element_t<0, E>> a; List<std::tuple_element_t<1, E>> b; for (;;) { auto x = i.next(); if (!x.some) return std::make_tuple(a, b); push(a, std::get<0>(x.v)); push(b, std::get<1>(x.v)); } }

// ---- pools, maps
template <class T> struct Handle { uint32_t index = 0, generation = 0; bool operator==(const Handle &o) const { return index == o.index && generation == o.generation; } bool operator<(const Handle &o) const { return index != o.index ? index < o.index : generation < o.generation; } };
template <class T> struct Slot { uint32_t generation = 0; bool used = false; T v{}; };
template <class T> struct Pool { List<Slot<T>> slots; List<uint32_t> free; int64_t used = 0; };
template <class T> static Pool<T> deep(const Pool<T> &p) { Pool<T> r; r.used = p.used; r.free = deep(p.free); r.slots = with_capacity<Slot<T>>(p.slots.n, 0); for (int64_t i = 0; i < p.slots.n; i++) push(r.slots, Slot<T>{p.slots.p[i].generation, p.slots.p[i].used, deep(p.slots.p[i].v)}); return r; }
template <class T> static Handle<T> pool_insert(Pool<T> &p, T v) { p.used++; if (p.free.n) { uint32_t i = p.free.p[--p.free.n]; p.slots.p[i].used = true; p.slots.p[i].v = v; return {i, p.slots.p[i].generation}; } push(p.slots, Slot<T>{1, true, v}); return {(uint32_t)(p.slots.n - 1), 1}; }
template <class T> static bool pool_has(const Pool<T> &p, Handle<T> h) { return (int64_t)h.index < p.slots.n && p.slots.p[h.index].used && p.slots.p[h.index].generation == h.generation; }
template <class T> static T &pool_at(const Pool<T> &p, Handle<T> h, int line, const char *fn) { if (!pool_has(p, h)) trap(8, line, fn, "a stale handle"); return p.slots.p[h.index].v; }
template <class T> static Opt<T> pool_get(const Pool<T> &p, Handle<T> h) { if (!pool_has(p, h)) return {}; return {true, p.slots.p[h.index].v}; }
template <class T> static Opt<T> pool_remove(Pool<T> &p, Handle<T> h) { if (!pool_has(p, h)) return {}; auto &s = p.slots.p[h.index]; s.used = false; s.generation++; push(p.free, h.index); p.used--; return {true, s.v}; }
template <class T> struct ItPool { const Pool<T> *p; int64_t k = 0; using E = std::tuple<Handle<T>, T>; Opt<E> next() { while (k < p->slots.n && !p->slots.p[k].used) k++; if (k >= p->slots.n) return {}; auto &s = p->slots.p[k]; return {true, E{Handle<T>{(uint32_t)k++, s.generation}, s.v}}; } int64_t size() const { return p->used; } };

static inline uint64_t mix64(uint64_t h) { h ^= h >> 32; h *= 0x9E3779B97F4A7C15ull; h ^= h >> 29; return h; }
template <class T> static uint64_t hash_(const T &x) { if constexpr (std::is_arithmetic_v<T>) { uint64_t u = 0; memcpy(&u, &x, sizeof x); return mix64(u + 0x51); } else return hash_nom(x); }
static inline uint64_t hash_(const Str &s) { uint64_t h = 1469598103934665603ull; for (int64_t i = 0; i < s.n; i++) h = (h ^ s.p[i]) * 1099511628211ull; return mix64(h); }
static inline uint64_t hash_(const String &s) { return hash_(str(s)); }
template <class T> static uint64_t hash_(const Handle<T> &h) { return mix64((uint64_t)h.index << 32 | h.generation); }
template <class T> static uint64_t hash_(const Opt<T> &h) { return h.some ? mix64(hash_(h.v) + 1) : 7; }
template <class T, int64_t N> static uint64_t hash_(const Arr<T, N> &a) { uint64_t h = 5; for (int64_t i = 0; i < N; i++) h = mix64(h * 31 + hash_(a.a[i])); return h; }
template <class T> static uint64_t hash_(const List<T> &a) { uint64_t h = 5; for (int64_t i = 0; i < a.n; i++) h = mix64(h * 31 + hash_(a.p[i])); return h; }
template <class... A> static uint64_t hash_(const std::tuple<A...> &t) { uint64_t h = 3; std::apply([&](const auto &...x) { ((h = mix64(h * 31 + hash_(x))), ...); }, t); return h; }
// keeps the order of insertion; removing closes the hole at once
template <class K, class V> struct Map { List<K> k; List<V> v; List<int32_t> t; };
template <class K, class V> static Map<K, V> deep(const Map<K, V> &m) { return {deep(m.k), deep(m.v), deep(m.t)}; }
template <class K, class V> static void map_rebuild(Map<K, V> &m, int64_t n) { m.t = repeat_<int32_t>(n, -1, 0); for (int64_t i = 0; i < m.k.n; i++) { uint64_t h = hash_(m.k.p[i]); while (m.t.p[h & (uint64_t)(n - 1)] >= 0) h++; m.t.p[h & (uint64_t)(n - 1)] = (int32_t)i; } }
template <class K, class V> static int64_t map_find(const Map<K, V> &m, const K &k) { if (!m.t.n) return -1; uint64_t h = hash_(k); for (;;) { int32_t i = m.t.p[h & (uint64_t)(m.t.n - 1)]; if (i < 0) return -1; if (m.k.p[i] == k) return i; h++; } }
template <class K, class V> static V &map_put(Map<K, V> &m, const K &k, const V &v, bool replace) { int64_t i = map_find(m, k); if (i >= 0) { if (replace) m.v.p[i] = v; return m.v.p[i]; } push(m.k, k); push(m.v, v); if (m.k.n * 2 > m.t.n) map_rebuild(m, m.t.n ? m.t.n * 2 : 8); else { uint64_t h = hash_(k); while (m.t.p[h & (uint64_t)(m.t.n - 1)] >= 0) h++; m.t.p[h & (uint64_t)(m.t.n - 1)] = (int32_t)(m.k.n - 1); } return m.v.p[m.k.n - 1]; }
template <class K, class V> static V &map_at(const Map<K, V> &m, const K &k, int line, const char *fn) { int64_t i = map_find(m, k); if (i < 0) trap(8, line, fn, "a key that is not in the map"); return m.v.p[i]; }
template <class K, class V> static Opt<V> map_get(const Map<K, V> &m, const K &k) { int64_t i = map_find(m, k); if (i < 0) return {}; return {true, m.v.p[i]}; }
template <class K, class V> static Opt<V> map_remove(Map<K, V> &m, const K &k) { int64_t i = map_find(m, k); if (i < 0) return {}; V v = m.v.p[i]; remove(m.k, i, 0); remove(m.v, i, 0); map_rebuild(m, m.t.n); return {true, v}; }
template <class K, class V> struct ItMapPairs { const Map<K, V> *m; int64_t i = 0; using E = std::tuple<K, V>; Opt<E> next() { if (i >= m->k.n) return {}; E e{m->k.p[i], m->v.p[i]}; i++; return {true, e}; } int64_t size() const { return m->k.n - i; } };
template <class I, class F> static auto group_by_(I i, F f) { using E = typename I::E; using K = std::decay_t<decltype(f(std::declval<E>()))>; Map<K, List<E>> m; for (;;) { auto x = i.next(); if (!x.some) return m; push(map_put(m, f(x.v), List<E>{}, false), x.v); } }
template <class I> static auto to_map_(I i) { using E = typename I::E; Map<std::tuple_element_t<0, E>, std::tuple_element_t<1, E>> m; for (;;) { auto x = i.next(); if (!x.some) return m; map_put(m, std::get<0>(x.v), std::get<1>(x.v), true); } }

// ---- vectors
template <class T, int N> struct Simd { T a[N]; };

static int args_count; static char **args_text;
static void out_text(Str s, FILE *f) { fwrite(s.p, 1, (size_t)s.n, f); }

// ---- vectors, only what the packers use
template <class S, class T> static S simd_load(Run<T> v, int64_t i, int line) {
    S r;
    int64_t n = sizeof(S) / sizeof(T);
    if (i < 0 || i > v.n - n) trap(4, line, __func__, "a vector beyond the end");
    memcpy(&r, v.p + i, sizeof r);
    return r;
}
template <class S, class T> static void simd_store(S x, Run<T> v, int64_t i, int line) {
    int64_t n = sizeof(S) / sizeof(T);
    if (i < 0 || i > v.n - n) trap(4, line, __func__, "a vector beyond the end");
    memcpy(v.p + i, &x, sizeof x);
}
template <int N> static Simd<uint8_t, N> simd_lookup(Simd<uint8_t, N> t, Simd<uint8_t, N> at) {
    Simd<uint8_t, N> r;
    for (int i = 0; i < N; i++) r.a[i] = at.a[i] < N ? t.a[at.a[i]] : 0;
    return r;
}

// ---- files, only what a program needs to show its pictures
[[maybe_unused]] static Res<Unit> write_file(Str name, Run<uint8_t> data) {
    std::string s((const char *)name.p, name.n);
    FILE *f = fopen(s.c_str(), "wb");
    if (!f) return {false, {}, Error{S_("the file cannot be written", 26), 0}};
    bool ok = fwrite(data.p, 1, data.n, f) == (size_t)data.n;
    if (fclose(f) != 0 || !ok) return {false, {}, Error{S_("the file cannot be written", 26), 0}};
    return {true};
}
[[maybe_unused]] static Res<List<uint8_t>> read_file(Str name) {
    std::string s((const char *)name.p, name.n);
    FILE *f = fopen(s.c_str(), "rb");
    if (!f) return {false, {}, Error{S_("there is no such file", 21), 1}};
    List<uint8_t> out;
    for (int c; (c = fgetc(f)) != EOF;) push(out, (uint8_t)c);
    fclose(f);
    return {true, out};
}
