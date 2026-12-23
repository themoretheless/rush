// Base64 and hexadecimal digits next to simple C, and to OpenSSL when -DOPENSSL is given
#include "bench.h"
#ifdef OPENSSL
#include <openssl/evp.h>
#endif

i64 rk_base64_encode(const u8 *, i64, u8 *, int); i64 rk_base64_decode(const u8 *, i64, u8 *, int);
i64 rk_hex_encode(const u8 *, i64, u8 *, int); i64 rk_hex_decode(const u8 *, i64, u8 *);
static volatile i64 sink;

static const u8 letters[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static u8 values[256];
__attribute__((noinline)) static void c_encode(const u8 *p, i64 n, u8 *o) { for (i64 i = 0; i + 2 < n; i += 3, o += 4) { u32 v = (u32)p[i] << 16 | p[i + 1] << 8 | p[i + 2]; o[0] = letters[v >> 18]; o[1] = letters[v >> 12 & 63]; o[2] = letters[v >> 6 & 63]; o[3] = letters[v & 63]; } }
__attribute__((noinline)) static i64 c_decode(const u8 *p, i64 n, u8 *o) { u8 bad = 0; for (i64 i = 0; i + 3 < n; i += 4, o += 3) { u32 a = values[p[i]], b = values[p[i + 1]], c = values[p[i + 2]], d = values[p[i + 3]], v = a << 18 | b << 12 | c << 6 | d; bad |= a | b | c | d; o[0] = (u8)(v >> 16); o[1] = (u8)(v >> 8); o[2] = (u8)v; } return bad >> 6; }
__attribute__((noinline)) static void c_hex(const u8 *p, i64 n, u8 *o) { for (i64 i = 0; i < n; i++) o[2 * i] = "0123456789abcdef"[p[i] >> 4], o[2 * i + 1] = "0123456789abcdef"[p[i] & 15]; }
__attribute__((noinline)) static i64 c_unhex(const u8 *p, i64 n, u8 *o) { u8 bad = 0; for (i64 i = 0; i + 1 < n; i += 2) { u8 a = values[p[i]], b = values[p[i + 1]]; bad |= a | b; o[i / 2] = (u8)(a << 4 | b); } return bad >> 4; }

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  fast_core();
  rk_features();
  big = aligned_alloc(PAGE, 600l << 20);
  memset(big, 'A', 600l << 20);
  memset(values, 255, 256);
  for (int i = 0; i < 64; i++) values[letters[i]] = (u8)i;
  head("cycles per byte of data");
// the output lies far away, so that it never becomes the input of a larger size
#define TWO(in, out) const u8 *p = big; u8 *o = big + (300l << 20) + 1024;
  ROW("base64 encode", "C, table", 2.34, ({ TWO(1, 1.34) sink = rk_base64_encode(p, n, o, 0); }), ({ TWO(1, 1.34) c_encode(p, n, o); }));
#define ONLY_A memset(big, 'A', 600l << 20);   // valid in all three
  ONLY_A
  ROW("base64 decode", "C, table", 2.34, ({ TWO(1.34, 1) sink = rk_base64_decode(p, n * 4 / 3 & ~3l, o, 0); }), ({ TWO(1.34, 1) sink = c_decode(p, n * 4 / 3 & ~3l, o); }));
#ifdef OPENSSL
  ROW("base64 encode", "OpenSSL", 2.34, ({ TWO(1, 1.34) sink = rk_base64_encode(p, n, o, 0); }), ({ TWO(1, 1.34) EVP_EncodeBlock(o, p, (int)n); }));
  ONLY_A
  ROW("base64 decode", "OpenSSL", 2.34, ({ TWO(1.34, 1) sink = rk_base64_decode(p, n * 4 / 3 & ~3l, o, 0); }), ({ TWO(1.34, 1) sink = EVP_DecodeBlock(o, p, (int)(n * 4 / 3 & ~3l)); }));
#endif
  ROW("hex encode", "C, table", 3, ({ TWO(1, 2) sink = rk_hex_encode(p, n, o, 0); }), ({ TWO(1, 2) c_hex(p, n, o); }));
  memset(values, 255, 256);
  for (int i = 0; i < 10; i++) values['0' + i] = (u8)i;
  for (int i = 0; i < 6; i++) values['a' + i] = values['A' + i] = (u8)(10 + i);
  ONLY_A
  ROW("hex decode", "C, table", 3, ({ TWO(2, 1) sink = rk_hex_decode(p, 2 * n, o); }), ({ TWO(2, 1) sink = c_unhex(p, 2 * n, o); }));
  return 0;
}
