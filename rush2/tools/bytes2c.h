// What the C text of bytes2c.py needs: checks that end the attempt around them, memory, text. The kinds are those of docs/ir.md.
#pragma once
#include <setjmp.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif

typedef struct { const uint8_t *p; int64_t n; } Str;
typedef struct { Str text; int64_t kind; } Err;

// ---- failures
typedef struct Frame { jmp_buf buf; struct Frame *up; char *cur, *mark; } Frame;
static Frame *frame_top;
static int trap_kind, trap_line, trap_count;              // the count: failures that an `attempt` caught
static __attribute__((noinline, noreturn, cold)) void trap(int kind, int line) {
    trap_kind = kind, trap_line = line;
    if (!frame_top) { fflush(stdout); fprintf(stderr, "trap: kind %d in line %d\n", kind, line); exit(101); }
    longjmp(frame_top->buf, 1);
}
#ifdef FAST
#define CHECK(kind, c, line) ((void)0)
#else
#define CHECK(kind, c, line) ((c) ? (void)0 : trap(kind, line))
#endif
#define ASSERT(c, line) ((c) ? (void)0 : trap(16, line))
#define IDX(i, n, line) ({ int64_t i__ = (int64_t)(i); CHECK(1, (uint64_t)i__ < (uint64_t)(n), line); i__; })
#define PART(a, b, n, line) CHECK(1, 0 <= (a) && (a) <= (b) && (b) <= (n), line)

#ifdef FAST
#define ADD_I(a, b, line) ((int64_t)(a) + (int64_t)(b))
#define SUB_I(a, b, line) ((int64_t)(a) - (int64_t)(b))
#define MUL_I(a, b, line) ((int64_t)(a) * (int64_t)(b))
#define ADD_U(a, b, line) ((uint64_t)(a) + (uint64_t)(b))
#define SUB_U(a, b, line) ((uint64_t)(a) - (uint64_t)(b))
#define MUL_U(a, b, line) ((uint64_t)(a) * (uint64_t)(b))
#else
#define OVER(f, T, a, b, line, kind) ({ T r__; if (__builtin_expect(f((T)(a), (T)(b), &r__), 0)) trap(kind, line); r__; })
#define ADD_I(a, b, line) OVER(__builtin_add_overflow, int64_t, a, b, line, 2)
#define SUB_I(a, b, line) OVER(__builtin_sub_overflow, int64_t, a, b, line, 3)
#define MUL_I(a, b, line) OVER(__builtin_mul_overflow, int64_t, a, b, line, 4)
#define ADD_U(a, b, line) OVER(__builtin_add_overflow, uint64_t, a, b, line, 2)
#define SUB_U(a, b, line) OVER(__builtin_sub_overflow, uint64_t, a, b, line, 3)
#define MUL_U(a, b, line) OVER(__builtin_mul_overflow, uint64_t, a, b, line, 4)
#endif
#define DIV(T, a, b, line) ({ T a__ = (a), b__ = (b); CHECK(5, b__ != 0, line); a__ / b__; })
#define REM(T, a, b, line) ({ T a__ = (a), b__ = (b); CHECK(5, b__ != 0, line); a__ % b__; })
#define SHIFT(n, bits, line) ({ int64_t n__ = (int64_t)(n); CHECK(12, (uint64_t)n__ < bits, line); n__; })
#define NARROW(T, x, line) ({ int64_t x__ = (int64_t)(x); T y__ = (T)x__; CHECK(6, (int64_t)y__ == x__, line); y__; })
#define TO_INT_U(x, line) ({ uint64_t x__ = (x); CHECK(6, x__ >> 63 == 0, line); (int64_t)x__; })
#define TO_U64_I(x, line) ({ int64_t x__ = (x); CHECK(6, x__ >= 0, line); (uint64_t)x__; })

#define CLZ64(x) ({ uint64_t x__ = (uint64_t)(x); (int64_t)(x__ ? __builtin_clzll(x__) : 64); })
#define CTZ64(x) ({ uint64_t x__ = (uint64_t)(x); (int64_t)(x__ ? __builtin_ctzll(x__) : 64); })
#define ROTL(T, bits, x, n) ({ T x__ = (x); int64_t n__ = (n) & (bits - 1); (T)((x__ << n__) | (x__ >> (-n__ & (bits - 1)))); })
#define ROTR(T, bits, x, n) ({ T x__ = (x); int64_t n__ = (n) & (bits - 1); (T)((x__ >> n__) | (x__ << (-n__ & (bits - 1)))); })
#define MINOF(a, b) ({ __auto_type a__ = (a); __auto_type b__ = (b); b__ < a__ ? b__ : a__; })
#define MAXOF(a, b) ({ __auto_type a__ = (a); __auto_type b__ = (b); b__ > a__ ? b__ : a__; })
#define SAT(T, lo, hi, x) ({ __int128 x__ = (x); (T)(x__ < (__int128)(lo) ? (__int128)(lo) : x__ > (__int128)(hi) ? (__int128)(hi) : x__); })

// ---- memory: a range of addresses for everything; `region { }` gives back what its block took. A list from outside that
// grows in a region gets its new place in a second range, which is never given back
#define MEM_SIZE ((int64_t)1 << 38)
static char *mem_base, *mem_cur, *mem_mark, *old_cur;
static int64_t mem_calls, mem_peak;
static void mem_begin(void) {
    mem_base = mem_cur = mem_mark = mmap(0, (size_t)MEM_SIZE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    if (mem_base == MAP_FAILED) { fprintf(stderr, "no memory\n"); exit(70); }
    old_cur = mem_base + MEM_SIZE;
}
static __attribute__((noinline)) void *mem_more(int64_t n, int64_t size, int line) {
    if (n < 0 || (size && n > ((int64_t)1 << 47) / size)) trap(13, line);
    int64_t bytes = (n * size + 15) & ~(int64_t)15;
    if (bytes > MEM_SIZE - (mem_cur - mem_base)) trap(13, line);
    void *p = mem_cur;
    mem_cur += bytes, mem_calls++;
    if (mem_cur - mem_base > mem_peak) mem_peak = mem_cur - mem_base;
    return p;
}
#define ALLOC(T, n, line) ((T *)mem_more(n, (int64_t)sizeof(T), line))
#define LIST(T) struct { T *p; int64_t n, cap; }
static __attribute__((noinline)) void grow(void *list, int64_t size, int64_t more, int line) {
    LIST(char) *l = list;
    int64_t want = l->n + more, twice = l->cap * 2, c = twice > want ? twice : want;
    if (more < 0 || more > ((int64_t)1 << 47)) trap(13, line);
    if (c < 8) c = 8;
    char *old = l->p, *q;
    if (old && (old < mem_mark || old >= mem_base + MEM_SIZE)) {
        int64_t bytes = (c * size + 15) & ~(int64_t)15;
        if (bytes > mem_base + 2 * MEM_SIZE - old_cur) trap(13, line);
        q = old_cur, old_cur += bytes, mem_calls++;
    } else q = mem_more(c, size, line);
    if (l->n) memcpy(q, old, (size_t)(l->n * size));
    l->p = q, l->cap = c;
}
#define ROOM(l, k, line) do { if ((k) > (l).cap - (l).n) grow(&(l), (int64_t)sizeof *(l).p, k, line); } while (0)
struct quiet { int64_t calls; int line; };
static inline void quiet_end(struct quiet *q) { if (mem_calls != q->calls) { fprintf(stderr, "a function with noalloc in line %d took memory\n", q->line); abort(); } }
#ifdef FAST
#define NOALLOC(line)
#else
#define NOALLOC(line) struct quiet quiet__ __attribute__((cleanup(quiet_end))) = { mem_calls, line };
#endif

// ---- text
typedef struct { uint8_t *p; int64_t n, cap; } Text;
#define STR(s) ((Str){ (const uint8_t *)(s), sizeof(s) - 1 })
static inline Str text_str(Text t) { return (Str){ t.p, t.n }; }
static inline bool str_eq(Str a, Str b) { return a.n == b.n && (a.n == 0 || memcmp(a.p, b.p, (size_t)a.n) == 0); }
static void text_add(Text *t, const void *p, int64_t n) { if (n) { ROOM(*t, n, 0); memcpy(t->p + t->n, p, (size_t)n); t->n += n; } }
static void text_pad(Text *t, char c, int64_t n) { for (; n > 0; n--) text_add(t, &c, 1); }
// fill, align ('<' '>' '^' or 0), width, zero, kind (0 or x X b o)
static void text_place(Text *t, const char *s, int64_t n, char fill, char align, int64_t width, bool number) {
    int64_t left = width > n ? width - n : 0, a = align ? align : number ? '>' : '<';
    int64_t front = a == '>' ? left : a == '^' ? left / 2 : 0;
    text_pad(t, fill, front); text_add(t, s, n); text_pad(t, fill, left - front);
}
static void text_num(Text *t, uint64_t v, bool minus, char fill, char align, int64_t width, bool zero, char kind) {
    char b[80]; int i = 80, base = kind == 'x' || kind == 'X' ? 16 : kind == 'b' ? 2 : kind == 'o' ? 8 : 10;
    do { b[--i] = (kind == 'X' ? "0123456789ABCDEF" : "0123456789abcdef")[v % (uint64_t)base]; v /= (uint64_t)base; } while (v);
    if (zero) { while (80 - i < width - minus && i > 1) b[--i] = '0'; }
    if (minus) b[--i] = '-';
    text_place(t, b + i, 80 - i, fill, align, width, true);
}
static bool utf8_ok(const uint8_t *p, int64_t n) {
    for (int64_t i = 0; i < n;) {
        uint8_t c = p[i];
        int k = c < 0x80 ? 1 : c >= 0xc2 && c < 0xe0 ? 2 : c >= 0xe0 && c < 0xf0 ? 3 : c >= 0xf0 && c < 0xf5 ? 4 : 0;
        if (!k || i + k > n) return false;
        for (int j = 1; j < k; j++) if ((p[i + j] & 0xc0) != 0x80) return false;
        if (c == 0xe0 && p[i + 1] < 0xa0 || c == 0xed && p[i + 1] > 0x9f || c == 0xf0 && p[i + 1] < 0x90 || c == 0xf4 && p[i + 1] > 0x8f) return false;
        i += k;
    }
    return true;
}

// ---- the world outside: files and arguments for the programs of the tests
static int arg_count; static char **arg_list;
static Str *arg_texts(void) {
    Str *t = ALLOC(Str, arg_count, 0);
    for (int i = 1; i < arg_count; i++) t[i - 1] = (Str){ (uint8_t *)arg_list[i], (int64_t)strlen(arg_list[i]) };
    return t;
}
static bool file_read(Str path, Text *out) {
    char name[4096]; if (path.n >= 4096) return false;
    memcpy(name, path.p, (size_t)path.n); name[path.n] = 0;
    FILE *f = fopen(name, "rb"); if (!f) return false;
    fseek(f, 0, SEEK_END); int64_t n = ftell(f); fseek(f, 0, SEEK_SET);
    out->p = ALLOC(uint8_t, n ? n : 1, 0); out->cap = n; out->n = (int64_t)fread(out->p, 1, (size_t)n, f);
    fclose(f); return out->n == n;
}
static bool file_write(Str path, const uint8_t *p, int64_t n) {
    char name[4096]; if (path.n >= 4096) return false;
    memcpy(name, path.p, (size_t)path.n); name[path.n] = 0;
    FILE *f = fopen(name, "wb"); if (!f) return false;
    bool ok = n == 0 || fwrite(p, 1, (size_t)n, f) == (size_t)n;
    return fclose(f) == 0 && ok;
}

// ---- memory of secrets as in runtime/arm64/sys.S: a copy outside of all regions, overwritten before it is given back
static int64_t rt_secret_new(int64_t from, int64_t n) {
    if (n < 0) return -22;
    int64_t *p = malloc((size_t)n + 16);
    if (!p) return -12;
    *p = n;
    if (from) memcpy(p + 2, (void *)from, (size_t)n); else memset(p + 2, 0, (size_t)n);
    return (int64_t)(p + 2);
}
static int64_t rt_secret_close(int64_t at) {
    int64_t *p = (int64_t *)at - 2;
    volatile uint8_t *q = (uint8_t *)at;
    for (int64_t i = 0; i < *p; i++) q[i] = 0;
    free(p);
    return 0;
}
static void rt_wipe(int64_t at, int64_t n) { volatile uint8_t *q = (uint8_t *)at; for (int64_t i = 0; i < n; i++) q[i] = 0; }
