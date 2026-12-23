// Byte kernels next to libSystem and plain C loops as clang compiles them. With -DRUST and a
// library of its standard functions also next to Rust.
#include "bench.h"

i64 rk_find_byte(const u8 *, i64, int); i64 rk_find_pair(const u8 *, i64, int, int, i64); i64 rk_count_byte(const u8 *, i64, int);
i64 rk_find_difference(const u8 *, const u8 *, i64); int rk_compare_bytes(const u8 *, const u8 *, i64);
i64 rk_utf8_check(const u8 *, i64); i64 rk_utf8_count(const u8 *, i64);
#ifdef RUST
i64 rust_utf8(const u8 *, i64); i64 rust_chars(const u8 *, i64); i64 rust_count(const u8 *, i64, u8);
#else
#define rust_utf8(p, n) 0
#define rust_chars(p, n) 0
#define rust_count(p, n, b) 0
#endif
static volatile i64 sink;

__attribute__((noinline)) static i64 c_count(const u8 *p, i64 n, u8 b) { i64 c = 0; for (i64 i = 0; i < n; i++) c += p[i] == b; return c; }
__attribute__((noinline)) static i64 c_pair(const u8 *p, i64 n, u8 a, u8 b) { for (const u8 *q = p, *end = p + n - 1; (q = memchr(q, a, end - q)); q++) if (q[1] == b) return q - p; return -1; }

static void fill_text(const char *pattern) { size_t k = strlen(pattern); for (size_t i = 0; i + k < 256u << 20; i += k) memcpy(big + i, pattern, k); }

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  fast_core();
  rk_features();
  big = aligned_alloc(PAGE, 300l << 20);
  memset(big, 'a', 300l << 20);
  head("cycles per byte");
#define ONE const u8 *p = part(0, n); (void)p;
#define BOTH const u8 *p = part(0, n), *q = part(1, n);
  ROW("find a byte", "memchr", 1, ({ ONE sink = rk_find_byte(p, n, 'z'); }), ({ ONE sink = (i64)memchr(p, 'z', n); }));
  ROW("find a pair", "memchr and test", 1, ({ ONE sink = rk_find_pair(p, n, 'z', 'y', 1); }), ({ ONE sink = c_pair(p, n, 'z', 'y'); }));
  ROW("count a byte", "C", 1, ({ ONE sink = rk_count_byte(p, n, 'a'); }), ({ ONE sink = c_count(p, n, 'a'); }));
  ROW("count a byte", "Rust", 1, ({ ONE sink = rk_count_byte(p, n, 'a'); }), ({ ONE sink = rust_count(p, n, 'a'); }));
  ROW("find a difference", "memcmp", 2, ({ BOTH sink = rk_find_difference(p, q, n); }), ({ BOTH sink = memcmp(p, q, n); }));
  ROW("UTF-8, ASCII", "Rust from_utf8", 1, ({ ONE sink = rk_utf8_check(p, n); }), ({ ONE sink = rust_utf8(p, n); }));
  fill_text("\u0421\u044a\u0435\u0448\u044c \u0436\u0435 \u0435\u0449\u0451 \u044d\u0442\u0438\u0445 \u043c\u044f\u0433\u043a\u0438\u0445 bread, \u65e5\u672c\u8a9e\u306e\u6587\u7ae0 and \U0001f600. ");
  ROW("UTF-8, mixed", "Rust from_utf8", 1, ({ ONE sink = rk_utf8_check(p, n & ~15l); }), ({ ONE sink = rust_utf8(p, n & ~15l); }));
  ROW("count characters", "Rust chars().count()", 1, ({ ONE sink = rk_utf8_count(p, n); }), ({ ONE sink = rust_chars(p, n); }));
  puts("\ncycles per call for short arrays");
  memset(big, 'a', 1 << 20);
  static const long sizes[] = {1, 7, 12, 20, 40, 63, 100, 200};
  printf("%-22s", "bytes"); for (int i = 0; i < 8; i++) printf("%9ld", sizes[i]); puts("");
#define SHORT(name, code) printf("%-22s", name); for (int i = 0; i < 8; i++) { long n = sizes[i]; const u8 *p = big + 8192 + 3, *q = big + 65536 + 5; (void)q; cell(PER(n, code) * n); } puts("");
  SHORT("find a byte", ({ sink = rk_find_byte(p, n, 'z'); }));
  SHORT("memchr", ({ sink = (i64)memchr(p, 'z', n); }));
  SHORT("compare", ({ sink = rk_compare_bytes(p, q, n); }));
  SHORT("memcmp", ({ sink = memcmp(p, q, n); }));
  SHORT("count a byte", ({ sink = rk_count_byte(p, n, 'a'); }));
  SHORT("UTF-8, ASCII", ({ sink = rk_utf8_check(p, n); }));
  SHORT("Rust from_utf8", ({ sink = rust_utf8(p, n); }));
  fill_text("\u0421\u044a\u0435\u0448\u044c ");
  SHORT("UTF-8, Cyrillic", ({ sink = rk_utf8_check(p, n); }));
  SHORT("Rust from_utf8", ({ sink = rust_utf8(p, n); }));
  return 0;
}
