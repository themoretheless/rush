// ChaCha20 and Poly1305 against the text of RFC 8439 written down in C, its examples, and a storm
// of signals during the streaming kernels
#include "harness.h"
#include <signal.h>
#include <sys/time.h>

i64 rk_chacha20(const u8 *, const u8 *, u32, const u8 *, u8 *, i64), rk_chacha20_neon(const u8 *, const u8 *, u32, const u8 *, u8 *, i64);
void rk_hchacha20(const u8 *, const u8 *, u8 *), rk_poly1305(const u8 *, const u8 *, i64, u8 *);
#define AEAD(name) i64 name(const u8 *key, const u8 *nonce, const u8 *extra, i64, const u8 *p, i64 n, u8 *out, u8 *tag)
AEAD(rk_chacha20_poly1305_seal); AEAD(rk_chacha20_poly1305_open); AEAD(rk_chacha20_poly1305_seal_neon); AEAD(rk_chacha20_poly1305_open_neon);

// ---- by the book ------------------------------------------------------------------------------
static u32 word(const u8 *p) { u32 w; memcpy(&w, p, 4); return w; }
static u32 left(u32 x, int n) { return x << n | x >> (32 - n); }
static void quarter(u32 *a, u32 *b, u32 *c, u32 *d) {
  *a += *b, *d = left(*d ^ *a, 16), *c += *d, *b = left(*b ^ *c, 12);
  *a += *b, *d = left(*d ^ *a, 8), *c += *d, *b = left(*b ^ *c, 7);
}
static void block(const u8 *key, const u8 *nonce, u32 counter, u8 *out, bool sum) {
  u32 s[16] = {0x61707865, 0x3320646e, 0x79622d32, 0x6b206574}, x[16];
  for (int i = 0; i < 8; i++) s[4 + i] = word(key + 4 * i);
  s[12] = counter;
  for (int i = 0; i < 3; i++) s[13 + i] = word(nonce + 4 * i);
  memcpy(x, s, 64);
  for (int i = 0; i < 10; i++) {
    for (int k = 0; k < 4; k++) quarter(x + k, x + 4 + k, x + 8 + k, x + 12 + k);
    for (int k = 0; k < 4; k++) quarter(x + k, x + 4 + (k + 1) % 4, x + 8 + (k + 2) % 4, x + 12 + (k + 3) % 4);
  }
  if (sum) for (int i = 0; i < 16; i++) x[i] += s[i];
  memcpy(out, x, 64);
}
static void cipher(const u8 *key, const u8 *nonce, u32 counter, const u8 *p, u8 *out, i64 n) {
  for (i64 i = 0; i < n; i += 64) { u8 k[64]; block(key, nonce, counter++, k, true); for (i64 j = i; j < n && j < i + 64; j++) out[j] = p[j] ^ k[j - i]; }
}
// digits of eight bits
typedef struct { u32 h[17], r[17]; u8 pad[16]; } Poly;
static void poly_start(Poly *a, const u8 *key) {
  memset(a, 0, sizeof *a);
  for (int i = 0; i < 16; i++) a->r[i] = key[i];
  for (int i = 3; i < 16; i += 4) a->r[i] &= 15;
  for (int i = 4; i < 16; i += 4) a->r[i] &= 252;
  memcpy(a->pad, key + 16, 16);
}
static void poly_block(Poly *a, const u8 *p, int n, int top) {
  u32 carry = 0, x[17];
  for (int i = 0; i < 17; i++) { carry += a->h[i] + (i < n ? p[i] : i == n ? top : 0); a->h[i] = carry & 255, carry >>= 8; }
  for (int i = 0; i < 17; i++) { x[i] = 0; for (int j = 0; j < 17; j++) x[i] += a->h[j] * (j <= i ? a->r[i - j] : 320 * a->r[i + 17 - j]); }
  for (int round = 0; round < 2; round++) {
    carry = 0;
    for (int i = 0; i < 16; i++) { carry += x[i]; x[i] = carry & 255, carry >>= 8; }
    carry += x[16], x[16] = carry & 3, x[0] += 5 * (carry >> 2);
  }
  carry = 0;
  for (int i = 0; i < 17; i++) { carry += x[i]; a->h[i] = carry & 255, carry >>= 8; }
}
static void poly_end(Poly *a, u8 *tag) {
  // subtract 2^130 - 5 while there is something to subtract
  for (int round = 0; round < 3; round++) {
    u32 g[17], carry = 5;
    for (int i = 0; i < 17; i++) { carry += a->h[i]; g[i] = carry & 255, carry >>= 8; }
    if (g[16] >= 4) { g[16] -= 4; memcpy(a->h, g, sizeof g); }
  }
  u32 carry = 0;
  for (int i = 0; i < 16; i++) { carry += a->h[i] + a->pad[i]; tag[i] = (u8)carry, carry >>= 8; }
}
static void poly(const u8 *key, const u8 *p, i64 n, u8 *tag) {
  Poly a; poly_start(&a, key);
  for (i64 i = 0; i < n; i += 16) poly_block(&a, p + i, n - i < 16 ? (int)(n - i) : 16, 1);
  poly_end(&a, tag);
}
static void padded(Poly *a, const u8 *p, i64 n) { for (i64 i = 0; i < n; i += 16) { u8 b[16] = {0}; memcpy(b, p + i, n - i < 16 ? n - i : 16); poly_block(a, b, 16, 1); } }
static void seal(const u8 *key, const u8 *nonce, const u8 *extra, i64 en, const u8 *p, i64 n, u8 *out, u8 *tag) {
  u8 first[64]; block(key, nonce, 0, first, true);
  cipher(key, nonce, 1, p, out, n);
  Poly a; poly_start(&a, first);
  padded(&a, extra, en), padded(&a, out, n);
  u64 sizes[2] = {en, n};
  poly_block(&a, (u8 *)sizes, 16, 1);
  poly_end(&a, tag);
}

static void fill(u8 *p, i64 n) { for (i64 i = 0; i < n; i++) p[i] = (u8)rnd(); }
static const char *hex(const u8 *p, int n) { static char s[200]; for (int i = 0; i < n; i++) sprintf(s + 2 * i, "%02x", p[i]); return s; }

static void test_examples(void) {
  static const char text[] = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
  u8 key[32], out[200], tag[16];
  for (int i = 0; i < 32; i++) key[i] = (u8)(0x80 + i);
  // 2.8.2
  static const u8 nonce[12] = {7, 0, 0, 0, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47}, extra[12] = {0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7};
  rk_chacha20_poly1305_seal(key, nonce, extra, 12, (const u8 *)text, 114, out, tag);
  CHECK(!strcmp(hex(tag, 16), "1ae10b594f09e26a7e902ecbd0600691"), "tag of 2.8.2: %s", hex(tag, 16));
  CHECK(!strcmp(hex(out, 16), "d31a8d34648e60db7b86afbc53ef7ec2"), "text of 2.8.2: %s", hex(out, 16));
  // 2.5.2
  static const u8 one_time[32] = {0x85, 0xd6, 0xbe, 0x78, 0x57, 0x55, 0x6d, 0x33, 0x7f, 0x44, 0x52, 0xfe, 0x42, 0xd5, 0x06, 0xa8, 0x01, 0x03, 0x80, 0x8a, 0xfb, 0x0d, 0xb2, 0xfd, 0x4a, 0xbf, 0xf6, 0xaf, 0x41, 0x49, 0xf5, 0x1b};
  rk_poly1305(one_time, (const u8 *)"Cryptographic Forum Research Group", 34, tag);
  CHECK(!strcmp(hex(tag, 16), "a8061dc1305136c6c22b8baf0c0127a9"), "tag of 2.5.2: %s", hex(tag, 16));
  // draft-irtf-cfrg-xchacha, 2.2.1
  for (int i = 0; i < 32; i++) key[i] = (u8)i;
  rk_hchacha20(key, (const u8[16]){0, 0, 0, 9, 0, 0, 0, 0x4a, 0, 0, 0, 0, 0x31, 0x41, 0x59, 0x27}, out);
  CHECK(!strcmp(hex(out, 32), "82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc"), "hchacha20: %s", hex(out, 32));
  // counters: the last block is number 2^32 - 1
  u8 p[130] = {0}, q[130] = {0};
  CHECK(rk_chacha20(key, nonce, 0xfffffffe, p, out, 128) == 1 && rk_chacha20(key, nonce, 0xfffffffe, p, q, 129) == 0 && !q[0], "the end of the counter");
  CHECK(!rk_chacha20_poly1305_seal(key, nonce, extra, 0, p, (1ll << 38) - 63, q, tag) && !rk_chacha20_poly1305_open(key, nonce, extra, 0, p, -1, q, tag), "texts beyond the limit");
}

static void test_poly(void) {
  for (i64 n = 0; n <= 400; n++) for (int round = 0; round < 8; round++) {
    Guarded g = guarded(n, round & 1), k = guarded(32, round & 2);
    fill(g.p, n), fill(k.p, 32);
    if (round > 3) memset(g.p, 255, n);
    if (round > 5) memset(k.p, 255, 32);
    if (round == 7 && n) g.p[0] = 0xfb;
    u8 tag[16], want[16];
    CALL(rk_poly1305, P(k.p), P(g.p), n, P(tag));
    poly(k.p, g.p, n, want);
    CHECK(!memcmp(tag, want, 16), "poly1305 n=%lld round=%d: %s", n, round, hex(tag, 16));
    drop(g), drop(k);
  }
  // sums at and around 2^130 - 5: r = 1 is not allowed by the clamp, r = 4 is
  for (int low = 0; low < 256; low++) {
    u8 key[32] = {4}, text[48], tag[16], want[16];
    memset(text, 255, 48), text[32] = (u8)low;
    rk_poly1305(key, text, 48, tag), poly(key, text, 48, want);
    CHECK(!memcmp(tag, want, 16), "poly1305 near the modulus, %d", low);
  }
}

static void test_cipher(void) {
  static const struct { const char *name; void *fn, *seal, *open; } kinds[] = {
    {"chacha20", rk_chacha20, rk_chacha20_poly1305_seal, rk_chacha20_poly1305_open},
    {"chacha20_neon", rk_chacha20_neon, rk_chacha20_poly1305_seal_neon, rk_chacha20_poly1305_open_neon}};
  for (i64 n = 0; n <= 5000; n += n < 700 ? 1 : n < 2200 ? 13 : 211) for (int round = 0; round < 4; round++) {
    int k = round & 1;
    u8 key[32], tag[16], right[16];
    i64 en = below(round < 2 ? 20 : 300);
    u32 counter = round < 2 ? (u32)rnd() >> 1 : (u32)(0x100000000 - (n + 63) / 64 - below(3) * 7);
    if ((n + 63) / 64 == 0 && round >= 2) counter = 0xffffffff;
    fill(key, 32);
    Guarded nonce = guarded(12, round & 1), extra = guarded(en, round & 2), a = guarded(n, round & 1), b = guarded(n, round & 2), t = guarded(16, round & 1);
    fill(nonce.p, 12), fill(extra.p, en), fill(a.p, n);
    u8 *want = malloc(n + 1), *back = malloc(n + 1);
    cipher(key, nonce.p, counter, a.p, want, n);
    i64 r = (i64)CALL(kinds[k].fn, P(key), P(nonce.p), counter | 0xabc00000000, P(a.p), P(b.p), n).x0;
    CHECK(r == 1 && !memcmp(b.p, want, n), "%s n=%lld counter=%u", kinds[k].name, n, counter);
    memcpy(back, a.p, n);
    CALL(kinds[k].fn, P(key), P(nonce.p), counter, P(back), P(back), n);
    CHECK(!memcmp(back, want, n), "%s in place n=%lld", kinds[k].name, n);

    seal(key, nonce.p, extra.p, en, a.p, n, want, right);
    r = (i64)CALL(kinds[k].seal, P(key), P(nonce.p), P(extra.p), en, P(a.p), n, P(b.p), P(t.p)).x0;
    CHECK(r == 1 && !memcmp(b.p, want, n) && !memcmp(t.p, right, 16), "%s_poly1305 seal n=%lld extra=%lld", kinds[k].name, n, en);
    r = (i64)CALL(kinds[k].open, P(key), P(nonce.p), P(extra.p), en, P(b.p), n, P(back), P(t.p)).x0;
    CHECK(r == 1 && !memcmp(back, a.p, n), "%s_poly1305 open n=%lld extra=%lld", kinds[k].name, n, en);
    int place = (int)below(3);
    u8 *where = place == 0 && n ? b.p + below(n) : place == 1 && en ? extra.p + below(en) : t.p + below(16), bit = (u8)(1 << below(8));
    *where ^= bit;
    r = (i64)CALL(kinds[k].open, P(key), P(nonce.p), P(extra.p), en, P(b.p), n, P(b.p), P(t.p)).x0;
    bool zero = true;
    for (i64 i = 0; i < n; i++) zero &= !b.p[i];
    CHECK(r == 0 && zero, "%s_poly1305 open of a forged text n=%lld", kinds[k].name, n);
    if (place == 1 && en) *where ^= bit;
    memcpy(b.p, a.p, n);
    CALL(kinds[k].seal, P(key), P(nonce.p), P(extra.p), en, P(b.p), n, P(b.p), P(tag));
    CHECK(!memcmp(b.p, want, n) && !memcmp(tag, right, 16), "%s_poly1305 seal in place n=%lld", kinds[k].name, n);
    r = (i64)CALL(kinds[k].open, P(key), P(nonce.p), P(extra.p), en, P(b.p), n, P(b.p), P(tag)).x0;
    CHECK(r == 1 && !memcmp(b.p, a.p, n), "%s_poly1305 open in place n=%lld", kinds[k].name, n);
    free(want), free(back), drop(nonce), drop(extra), drop(a), drop(b), drop(t);
  }
}

// ---- signals ----------------------------------------------------------------------------------
static volatile long signals;
static volatile double use;
static void handler(int s) { (void)s; signals++; use = use * 1.5 + 1; }

static void test_signals(void) {
  struct sigaction act = {.sa_handler = handler, .sa_flags = SA_RESTART}, old;
  sigaction(SIGALRM, &act, &old);
  struct itimerval often = {{0, 20}, {0, 20}}, never = {{0, 0}, {0, 0}};
  enum { N = 200000 };
  u8 *a = malloc(N), *b = malloc(N), *want = malloc(N), key[32], nonce[12], tag[16], right[16];
  fill(a, N), fill(key, 32), fill(nonce, 12);
  seal(key, nonce, 0, 0, a, N, want, right);
  double end = seconds() + 6;
  long rounds = 0;
  setitimer(ITIMER_REAL, &often, 0);
  while (seconds() < end && signals < 40000) {
    rounds++;
    memcpy(b, a, N);
    rk_chacha20_poly1305_seal(key, nonce, 0, 0, b, N, b, tag);
    CHECK(!memcmp(b, want, N) && !memcmp(tag, right, 16), "seal between signals, round %ld", rounds);
    CHECK(rk_chacha20_poly1305_open(key, nonce, 0, 0, b, N, b, tag) == 1 && !memcmp(a, b, N), "open between signals, round %ld", rounds);
  }
  setitimer(ITIMER_REAL, &never, 0);
  sigaction(SIGALRM, &old, 0);
  printf("%ld signals during %ld rounds\n", signals, rounds);
  free(a), free(b), free(want);
}

int main(void) {
  rk_features();
  test_examples();
  test_poly();
  test_cipher();
  test_signals();
  return finish("chacha");
}
