// Checksums next to the zlib of the system (-lz), libdeflate (-DDEFLATE) and the crc
// instruction in C, eight bytes after eight
#include "bench.h"
#include <arm_acle.h>
#include <zlib.h>
#ifdef DEFLATE
#include <libdeflate.h>
#else
#define libdeflate_crc32(c, p, n) 0
#define libdeflate_adler32(c, p, n) 0
#endif

u32 rk_crc32(u32, const u8 *, i64), rk_crc32c(u32, const u8 *, i64), rk_adler32(u32, const u8 *, i64);
static volatile u32 sink;

__attribute__((noinline)) static u32 c_crc32c(u32 c, const u8 *p, i64 n) {
  c = ~c;
  for (; n >= 8; n -= 8, p += 8) c = __crc32cd(c, *(const u64 *)p);
  for (; n; n--) c = __crc32cb(c, *p++);
  return ~c;
}

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  fast_core();
  rk_features();
  big = aligned_alloc(PAGE, 300l << 20);
  memset(big, 'a', 300l << 20);
  head("cycles per byte");
#define ONE const u8 *p = part(0, n);
#define LINE(name, other, own_code, other_code) ROW(name, other, 1, ({ ONE sink = own_code; }), ({ ONE sink = other_code; }))
  LINE("crc32", "zlib of macOS", rk_crc32(0, p, n), crc32(0, p, n));
  LINE("crc32", "libdeflate", rk_crc32(0, p, n), libdeflate_crc32(0, p, n));
  LINE("crc32c", "C, crc32cx", rk_crc32c(0, p, n), c_crc32c(0, p, n));
  LINE("adler32", "zlib of macOS", rk_adler32(1, p, n), adler32(1, p, n));
  LINE("adler32", "libdeflate", rk_adler32(1, p, n), libdeflate_adler32(1, p, n));
  puts("\ncycles per call for short arrays");
  static const long sizes[] = {1, 7, 16, 40, 64, 100, 200, 500, 1500};
  printf("%-22s", "bytes"); for (int i = 0; i < 9; i++) printf("%9ld", sizes[i]); puts("");
#define SHORT(name, code) printf("%-22s", name); for (int i = 0; i < 9; i++) { long n = sizes[i]; const u8 *p = big + 8192 + 3; cell(PER(n, ({ sink = code; })) * n); } puts("");
  SHORT("crc32", rk_crc32(0, p, n));
  SHORT("zlib of macOS", crc32(0, p, n));
  SHORT("libdeflate", libdeflate_crc32(0, p, n));
  SHORT("C, crc32cx", c_crc32c(0, p, n));
  SHORT("adler32", rk_adler32(1, p, n));
  SHORT("zlib of macOS", adler32(1, p, n));
  SHORT("libdeflate", libdeflate_adler32(1, p, n));
  return 0;
}
