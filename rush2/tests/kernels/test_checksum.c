// Checksums against the definitions, one bit or one byte at a time
#include "harness.h"

u32 rk_crc32(u32, const u8 *, i64), rk_crc32c(u32, const u8 *, i64), rk_adler32(u32, const u8 *, i64);
u32 rk_crc32_combine(u32, u32, u64), rk_crc32c_combine(u32, u32, u64), rk_adler32_combine(u32, u32, u64);

static u32 cyclic(u32 crc, const u8 *p, i64 n, u32 polynomial) {
  crc = ~crc;
  for (i64 i = 0; i < n; i++) { crc ^= p[i]; for (int k = 0; k < 8; k++) crc = crc >> 1 ^ (crc & 1 ? polynomial : 0); }
  return ~crc;
}
static u32 crc32(u32 crc, const u8 *p, i64 n) { return cyclic(crc, p, n, 0xedb88320); }
static u32 crc32c(u32 crc, const u8 *p, i64 n) { return cyclic(crc, p, n, 0x82f63b78); }
static u32 adler32(u32 adler, const u8 *p, i64 n) {
  u32 a = adler & 0xffff, b = adler >> 16;
  for (i64 i = 0; i < n; i++) a = (a + p[i]) % 65521, b = (b + a) % 65521;
  return b << 16 | a;
}

static const struct { const char *name; void *own, *join; u32 (*right)(u32, const u8 *, i64); u32 start, of_digits; } kinds[] = {
  {"crc32", rk_crc32, rk_crc32_combine, crc32, 0, 0xcbf43926},
  {"crc32c", rk_crc32c, rk_crc32c_combine, crc32c, 0, 0xe3069283},
  {"adler32", rk_adler32, rk_adler32_combine, adler32, 1, 0x091e01de},
};

int main(void) {
  rk_features();
  for (int k = 0; k < 3; k++) {
    const char *name = kinds[k].name;
    CHECK((u32)CALL(kinds[k].own, kinds[k].start, P("123456789"), 9).x0 == kinds[k].of_digits, "%s of the digits", name);
    for (i64 n = 0; n <= 3000; n += n < 900 ? 1 : 61) for (int round = 0; round < 4; round++) {
      Guarded g = guarded(n, round & 1);
      for (i64 i = 0; i < n; i++) g.p[i] = round == 3 ? 255 : (u8)rnd();
      u32 start = k < 2 ? (u32)rnd() : below(65521) << 16 | below(65521);
      if (round == 3 && k == 2) start = 65520u << 16 | 65520;
      // the register above the 32 bits of the start holds anything
      u32 r = (u32)CALL(kinds[k].own, start | 0xabcd00000000, P(g.p), n).x0, want = kinds[k].right(start, g.p, n);
      CHECK(r == want, "%s n=%lld: %08x, should be %08x", name, n, r, want);
      i64 cut = below(n + 1);
      u32 a = kinds[k].right(kinds[k].start, g.p, cut), b = kinds[k].right(kinds[k].start, g.p + cut, n - cut);
      r = (u32)CALL(kinds[k].join, a | 0x7700000000, b | 0x6600000000, n - cut).x0;
      want = kinds[k].right(kinds[k].start, g.p, n);
      CHECK(r == want, "%s of pieces %lld and %lld: %08x, should be %08x", name, cut, n - cut, r, want);
      drop(g);
    }
    // sums at their limits, many rounds
    i64 many = 40 << 20;
    u8 *p = malloc(many + 64);
    for (int round = 0; round < 3; round++) {
      if (round == 0) memset(p, 255, many + 64); else for (i64 i = 0; i < many; i += 8) { u64 x = rnd(); memcpy(p + i, &x, 8); }
      i64 n = round == 2 ? 3 << 20 : 1 << 20 | 977;
      u32 r = (u32)CALL(kinds[k].own, kinds[k].start, P(p + round), n).x0, want = kinds[k].right(kinds[k].start, p + round, n);
      CHECK(r == want, "%s of %lld bytes: %08x, should be %08x", name, n, r, want);
    }
    // a long second piece, by joining twice
    u32 (*own)(u32, const u8 *, i64) = kinds[k].own, (*join)(u32, u32, u64) = kinds[k].join;
    CHECK(join(own(kinds[k].start, p, 12345), own(kinds[k].start, p + 12345, many - 12345), many - 12345) == own(kinds[k].start, p, many), "%s of a long second piece", name);
    // lengths beyond 32 bits: zeros, by doubling
    u32 zeros = own(kinds[k].start, (u8[1]){0}, 1), x = own(kinds[k].start, p, 100);
    for (u64 n = 1; n < 1ull << 50; n *= 2) {
      u32 half = zeros;
      zeros = join(half, half, n);
      CHECK(join(join(x, half, n), half, n) == join(x, zeros, 2 * n), "%s of 2^%d zeros", name, __builtin_ctzll(n) + 1);
      if (k == 2) CHECK(zeros == (2 * n % 65521 << 16 | 1), "adler32 of zeros");
      if (n == 1 << 11) CHECK(zeros == kinds[k].right(kinds[k].start, (u8[1 << 12]){0}, 1 << 12), "%s of 4096 zeros", name);
    }
    free(p);
  }
  return finish("checksum");
}
