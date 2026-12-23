// SHA-2 against the text of FIPS 180-4 written down in C, and against its examples
#include "harness.h"

void rk_sha256(const u8 *, i64, u8 *), rk_sha384(const u8 *, i64, u8 *), rk_sha512(const u8 *, i64, u8 *);
void rk_sha256_start(u32 *), rk_sha384_start(u64 *), rk_sha512_start(u64 *);
void rk_sha256_blocks(u32 *, const u8 *, i64), rk_sha512_blocks(u64 *, const u8 *, i64), rk_sha256_blocks_2(u32 *, const u8 *, u32 *, const u8 *, i64);
void rk_sha256_end(u32 *, const u8 *, i64, u64, u8 *), rk_sha384_end(u64 *, const u8 *, i64, u64, u8 *), rk_sha512_end(u64 *, const u8 *, i64, u64, u8 *);

static int prime(int k) { int p = 2; for (;; p++) { int d = 2; while (p % d) d++; if (d == p && !k--) return p; } }
// the first 64 bits of the fraction of the square or cube root
static u64 fraction(int n, int power) {
  u64 whole = 1, f = 0;
  while ((power == 2 ? (whole + 1) * (whole + 1) : (whole + 1) * (whole + 1) * (whole + 1)) <= (u64)n) whole++;
  for (int bit = 63; bit >= 0; bit--) {
    // (whole + f / 2^64)^power <= n, with 256 bits in limbs of 32
    u64 t = f | 1ull << bit;
    u32 x[3] = {(u32)t, (u32)(t >> 32), (u32)whole}, a[9] = {1};
    for (int p = 0; p < power; p++) {
      u32 b[9] = {0};
      for (int i = 0; i < 3; i++) { u64 carry = 0; for (int j = 0; i + j < 9; j++) { u64 v = (u64)x[i] * a[j] + b[i + j] + carry; b[i + j] = (u32)v; carry = v >> 32; } }
      memcpy(a, b, sizeof a);
    }
    bool below_n = a[2 * power + 1] == 0 && a[2 * power] < (u32)n;   // equality cannot happen for primes
    if (below_n) f = t;
  }
  return f;
}

static u64 k_table[80], start_512[8], start_384[8];
#define R64(x, n) ((x) >> (n) | (x) << (64 - (n)))
#define R32(x, n) ((x) >> (n) | (x) << (32 - (n)))
#define ROUNDS(T, count, W, R, s0a, s0b, s0c, s1a, s1b, s1c, S0a, S0b, S0c, S1a, S1b, S1c, K) \
  for (int t = 16; t < count; t++) W[t] = (R(W[t - 2], s1a) ^ R(W[t - 2], s1b) ^ W[t - 2] >> s1c) + W[t - 7] + (R(W[t - 15], s0a) ^ R(W[t - 15], s0b) ^ W[t - 15] >> s0c) + W[t - 16]; \
  T a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], k = h[7]; \
  for (int t = 0; t < count; t++) { \
    T t1 = k + (R(e, S1a) ^ R(e, S1b) ^ R(e, S1c)) + ((e & f) ^ (~e & g)) + (K) + W[t], t2 = (R(a, S0a) ^ R(a, S0b) ^ R(a, S0c)) + ((a & b) ^ (a & c) ^ (b & c)); \
    k = g, g = f, f = e, e = d + t1, d = c, c = b, b = a, a = t1 + t2; } \
  h[0] += a, h[1] += b, h[2] += c, h[3] += d, h[4] += e, h[5] += f, h[6] += g, h[7] += k;
static void block_256(u32 *h, const u8 *p) { u32 w[64]; for (int i = 0; i < 16; i++) w[i] = (u32)p[4 * i] << 24 | p[4 * i + 1] << 16 | p[4 * i + 2] << 8 | p[4 * i + 3]; ROUNDS(u32, 64, w, R32, 7, 18, 3, 17, 19, 10, 2, 13, 22, 6, 11, 25, (u32)(k_table[t] >> 32)) }
static void block_512(u64 *h, const u8 *p) { u64 w[80]; for (int i = 0; i < 16; i++) { w[i] = 0; for (int j = 0; j < 8; j++) w[i] = w[i] << 8 | p[8 * i + j]; } ROUNDS(u64, 80, w, R64, 1, 8, 7, 19, 61, 6, 28, 34, 39, 14, 18, 41, k_table[t]) }

static void sha(int bits, const u8 *p, i64 n, u8 *out) {
  static u8 text[1 << 16];
  int block = bits == 256 ? 64 : 128;
  i64 all = (n + 1 + block / 8 + block - 1) / block * block;
  memcpy(text, p, n);
  memset(text + n, 0, all - n);
  text[n] = 0x80;
  for (int i = 0; i < 8; i++) text[all - 1 - i] = (u8)((u64)n * 8 >> 8 * i);
  if (bits == 256) {
    u32 h[8]; for (int i = 0; i < 8; i++) h[i] = (u32)(start_512[i] >> 32);
    for (i64 i = 0; i < all; i += 64) block_256(h, text + i);
    for (int i = 0; i < 32; i++) out[i] = (u8)(h[i / 4] >> (24 - 8 * (i % 4)));
  } else {
    u64 h[8]; memcpy(h, bits == 384 ? start_384 : start_512, 64);
    for (i64 i = 0; i < all; i += 128) block_512(h, text + i);
    for (int i = 0; i < bits / 8; i++) out[i] = (u8)(h[i / 8] >> (56 - 8 * (i % 8)));
  }
}

static const char *hex(const u8 *p, int n) { static char s[129]; for (int i = 0; i < n; i++) sprintf(s + 2 * i, "%02x", p[i]); return s; }

int main(void) {
  rk_features();
  for (int i = 0; i < 80; i++) k_table[i] = fraction(prime(i), 3);
  for (int i = 0; i < 8; i++) start_512[i] = fraction(prime(i), 2), start_384[i] = fraction(prime(i + 8), 2);
  u8 out[64], want[64];
  rk_sha256((const u8 *)"abc", 3, out);
  CHECK(!strcmp(hex(out, 32), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"), "sha256(abc) = %s", hex(out, 32));
  rk_sha384((const u8 *)"abc", 3, out);
  CHECK(!strcmp(hex(out, 48), "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7"), "sha384(abc) = %s", hex(out, 48));
  rk_sha512((const u8 *)"abc", 3, out);
  CHECK(!strcmp(hex(out, 64), "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"), "sha512(abc) = %s", hex(out, 64));
  static const struct { int bits; void *whole; } kinds[] = {{256, rk_sha256}, {384, rk_sha384}, {512, rk_sha512}};
  for (int k = 0; k < 3; k++) for (i64 n = 0; n <= 1500; n += n < 600 ? 1 : 53) {
    int size = kinds[k].bits / 8, block = k ? 128 : 64;
    Guarded g = guarded(n, n & 1), o = guarded(size, !(n & 2));
    for (i64 i = 0; i < n; i++) g.p[i] = (u8)rnd();
    CALL(kinds[k].whole, P(g.p), n, P(o.p));
    sha(kinds[k].bits, g.p, n, want);
    CHECK(!memcmp(o.p, want, size), "sha%d n=%lld: %s", kinds[k].bits, n, hex(o.p, size));
    // in pieces
    u64 state[8];
    if (k == 0) CALL(rk_sha256_start, P(state)); else CALL(k == 1 ? (void *)rk_sha384_start : (void *)rk_sha512_start, P(state));
    i64 blocks = n / block, first = below(blocks + 1);
    void *step = k ? (void *)rk_sha512_blocks : (void *)rk_sha256_blocks, *end = k == 0 ? (void *)rk_sha256_end : k == 1 ? (void *)rk_sha384_end : (void *)rk_sha512_end;
    CALL(step, P(state), P(g.p), first);
    CALL(step, P(state), P(g.p + first * block), blocks - first);
    memset(o.p, 0, size);
    CALL(end, P(state), P(g.p + blocks * block), n - blocks * block, n, P(o.p));
    CHECK(!memcmp(o.p, want, size), "sha%d in pieces n=%lld: %s", kinds[k].bits, n, hex(o.p, size));
    drop(g), drop(o);
  }
  for (i64 blocks = 0; blocks < 20; blocks++) {
    Guarded a = guarded(blocks * 64, true), b = guarded(blocks * 64, false);
    for (i64 i = 0; i < blocks * 64; i++) a.p[i] = (u8)rnd(), b.p[i] = (u8)rnd();
    u32 s[2][8], w[2][8];
    for (int i = 0; i < 16; i++) s[0][i] = w[0][i] = (u32)rnd();
    CALL(rk_sha256_blocks_2, P(s[0]), P(a.p), P(s[1]), P(b.p), blocks);
    for (i64 i = 0; i < blocks; i++) block_256(w[0], a.p + 64 * i), block_256(w[1], b.p + 64 * i);
    CHECK(!memcmp(s, w, sizeof s), "sha256_blocks_2 of %lld blocks", blocks);
    drop(a), drop(b);
  }
  return finish("sha");
}
