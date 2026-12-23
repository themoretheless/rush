// AES and its modes against the text of FIPS 197 and SP 800-38D written down in C, and against
// published examples
#include "harness.h"

i64 rk_aes_expand(const u8 *, i64, u8 *); void rk_aes_invert(const u8 *, int, u8 *);
void rk_aes_encrypt(const u8 *, int, const u8 *, u8 *, i64), rk_aes_decrypt(const u8 *, int, const u8 *, u8 *, i64);
void rk_aes_ctr(const u8 *, int, u8 *, const u8 *, u8 *, i64);
i64 rk_gcm_start(const u8 *, i64, u8 *); void rk_ghash(const u8 *, u8 *, const u8 *, i64);
i64 rk_gcm_seal(const u8 *, const u8 *, const u8 *, i64, const u8 *, i64, u8 *, u8 *), rk_gcm_open(const u8 *, const u8 *, const u8 *, i64, const u8 *, i64, u8 *, u8 *);

// ---- by the book ------------------------------------------------------------------------------
static u8 box[256];
static u8 twice(u8 x) { return (u8)(x << 1 ^ (x >> 7) * 0x1b); }
static u8 times(u8 x, u8 y) { u8 r = 0; for (; y; y >>= 1, x = twice(x)) if (y & 1) r ^= x; return r; }
static void make_box(void) {
  for (int x = 0; x < 256; x++) {
    u8 inverse = 0;
    for (int y = 1; y < 256; y++) if (times((u8)x, (u8)y) == 1) inverse = (u8)y;
    u8 r = 0x63;
    for (int k = 0; k < 5; k++) r ^= (u8)(inverse << k | inverse >> (8 - k));
    box[x] = r;
  }
}
static int expand(const u8 *key, int bytes, u8 *w) {
  int nk = bytes / 4, rounds = nk + 6;
  memcpy(w, key, bytes);
  u8 constant = 1;
  for (int i = nk; i < 4 * (rounds + 1); i++) {
    u8 t[4]; memcpy(t, w + 4 * i - 4, 4);
    if (i % nk == 0) { u8 a = t[0]; t[0] = box[t[1]] ^ constant, t[1] = box[t[2]], t[2] = box[t[3]], t[3] = box[a]; constant = twice(constant); }
    else if (nk == 8 && i % 8 == 4) for (int j = 0; j < 4; j++) t[j] = box[t[j]];
    for (int j = 0; j < 4; j++) w[4 * i + j] = w[4 * (i - nk) + j] ^ t[j];
  }
  return rounds;
}
static void encrypt_block(const u8 *w, int rounds, const u8 *in, u8 *out) {
  u8 s[16], t[16];
  for (int i = 0; i < 16; i++) s[i] = in[i] ^ w[i];
  for (int r = 1; r <= rounds; r++) {
    for (int i = 0; i < 16; i++) t[i] = box[s[(i + 4 * (i % 4)) % 16]];
    for (int c = 0; c < 16; c += 4) for (int j = 0; j < 4; j++) {
      u8 a = t[c + j], b = t[c + (j + 1) % 4], d = t[c + (j + 2) % 4], e = t[c + (j + 3) % 4];
      s[c + j] = (r == rounds ? a : twice(a) ^ twice(b) ^ b ^ d ^ e) ^ w[16 * r + c + j];
    }
  }
  memcpy(out, s, 16);
}
static void ctr(const u8 *w, int rounds, u8 *counter, int width, const u8 *in, u8 *out, i64 n) {
  for (i64 i = 0; i < n; i += 16) {
    u8 k[16];
    encrypt_block(w, rounds, counter, k);
    for (i64 j = i; j < n && j < i + 16; j++) out[j] = in[j] ^ k[j - i];
    for (int j = 15; j >= 16 - width && !++counter[j]; j--) ;
  }
}
static void multiply(u8 *x, const u8 *h) {
  u8 z[16] = {0}, v[16];
  memcpy(v, h, 16);
  for (int i = 0; i < 128; i++) {
    if (x[i / 8] >> (7 - i % 8) & 1) for (int j = 0; j < 16; j++) z[j] ^= v[j];
    int low = v[15] & 1;
    for (int j = 15; j; j--) v[j] = (u8)(v[j] >> 1 | v[j - 1] << 7);
    v[0] = (u8)(v[0] >> 1 ^ low * 0xe1);
  }
  memcpy(x, z, 16);
}
static void hash(const u8 *h, u8 *x, const u8 *p, i64 n) { for (i64 i = 0; i < n; i += 16) { for (i64 j = i; j < n && j < i + 16; j++) x[j - i] ^= p[j]; multiply(x, h); } }
static void seal(const u8 *key, int bytes, const u8 *nonce, const u8 *extra, i64 en, const u8 *p, i64 n, u8 *out, u8 *tag) {
  u8 w[240], h[16] = {0}, counter[16] = {0}, x[16] = {0}, sizes[16];
  int rounds = expand(key, bytes, w);
  encrypt_block(w, rounds, h, h);
  memcpy(counter, nonce, 12), counter[15] = 1;
  encrypt_block(w, rounds, counter, tag);
  counter[15] = 2;
  ctr(w, rounds, counter, 4, p, out, n);
  hash(h, x, extra, en), hash(h, x, out, n);
  for (int i = 0; i < 8; i++) sizes[7 - i] = (u8)((u64)en * 8 >> 8 * i), sizes[15 - i] = (u8)((u64)n * 8 >> 8 * i);
  hash(h, x, sizes, 16);
  for (int i = 0; i < 16; i++) tag[i] ^= x[i];
}

static void fill(u8 *p, i64 n) { for (i64 i = 0; i < n; i++) p[i] = (u8)rnd(); }
static void unhex(const char *s, u8 *out) { for (; *s; s += 2) sscanf(s, "%2hhx", out++); }

static void test_examples(void) {
  // FIPS 197 appendix C
  static const char *right[] = {"69c4e0d86a7b0430d8cdb78070b4c55a", "dda97ca4864cdfe06eaf70a0ec0d7191", "8ea2b7ca516745bfeafc49904b496089"};
  u8 key[32], text[16], want[16], out[16], w[240], v[240];
  for (int i = 0; i < 32; i++) key[i] = (u8)i;
  for (int i = 0; i < 16; i++) text[i] = (u8)(i * 0x11);
  for (int k = 0; k < 3; k++) {
    unhex(right[k], want);
    int rounds = (int)rk_aes_expand(key, 16 + 8 * k, w);
    rk_aes_encrypt(w, rounds, text, out, 1);
    CHECK(rounds == 10 + 2 * k && !memcmp(out, want, 16), "example of FIPS 197 with %d bytes", 16 + 8 * k);
    rk_aes_invert(w, rounds, v);
    rk_aes_decrypt(v, rounds, out, out, 1);
    CHECK(!memcmp(out, text, 16), "example of FIPS 197 back, with %d bytes", 16 + 8 * k);
  }
  // test case 4 of the paper that proposed the mode
  u8 context[512], p[60], c[60], sealed[60], extra[20], nonce[12], tag[16], good[16];
  unhex("feffe9928665731c6d6a8f9467308308", key), unhex("cafebabefacedbaddecaf888", nonce), unhex("feedfacedeadbeeffeedfacedeadbeefabaddad2", extra);
  unhex("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39", p);
  unhex("42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091", sealed);
  unhex("5bc94fbc3221a5db94fae95ae7121a47", good);
  rk_gcm_start(key, 16, context);
  rk_gcm_seal(context, nonce, extra, 20, p, 60, c, tag);
  CHECK(!memcmp(c, sealed, 60) && !memcmp(tag, good, 16), "test case 4 of GCM");
  for (int bytes = 0; bytes < 80; bytes++) if (bytes != 16 && bytes != 24 && bytes != 32) CHECK(!rk_aes_expand(key, bytes, w) && !rk_gcm_start(key, bytes, context), "keys of %d bytes", bytes);
  CHECK(!rk_gcm_seal(context, nonce, extra, 0, p, (1ll << 36) - 31, c, tag) && !rk_gcm_open(context, nonce, extra, 0, p, -1, c, tag), "texts beyond the limit");
}

static void test_blocks(void) {
  for (int round = 0; round < 300; round++) {
    int bytes = 16 + 8 * (round % 3), blocks = (int)below(40);
    u8 w[240], v[240], own[240], key[32];
    fill(key, 32);
    int rounds = expand(key, bytes, w);
    Guarded gk = guarded(bytes, round & 1);
    memcpy(gk.p, key, bytes);
    i64 r = (i64)CALL(rk_aes_expand, P(gk.p), bytes, P(own)).x0;
    CHECK(r == rounds && !memcmp(own, w, 16 * (rounds + 1)), "aes_expand of %d bytes", bytes);
    Guarded a = guarded(16 * blocks, round & 1), b = guarded(16 * blocks, round & 2);
    fill(a.p, 16 * blocks);
    CALL(rk_aes_encrypt, P(own), rounds, P(a.p), P(b.p), blocks);
    bool ok = true;
    for (int i = 0; i < blocks; i++) { u8 one[16]; encrypt_block(w, rounds, a.p + 16 * i, one); ok &= !memcmp(one, b.p + 16 * i, 16); }
    CHECK(ok, "aes_encrypt of %d blocks, %d rounds", blocks, rounds);
    CALL(rk_aes_invert, P(own), rounds, P(v));
    CALL(rk_aes_decrypt, P(v), rounds, P(b.p), P(b.p), blocks);
    CHECK(!memcmp(a.p, b.p, 16 * blocks), "aes_decrypt of %d blocks, %d rounds", blocks, rounds);
    drop(gk), drop(a), drop(b);
  }
}

static void test_ctr(void) {
  for (i64 n = 0; n <= 700; n += n < 300 ? 1 : 23) for (int round = 0; round < 6; round++) {
    u8 key[32], w[240], counter[16], right[16];
    fill(key, 32), fill(counter, 16);
    int rounds = expand(key, 16 + 8 * (round % 3), w);
    // counters close to a carry into the higher parts
    if (round >= 2) memset(counter + (round == 2 ? 12 : round == 3 ? 8 : round == 4 ? 1 : 0), 255, round == 2 ? 4 : round == 3 ? 8 : round == 4 ? 15 : 16), counter[15] = (u8)(256 - 1 - below(40));
    memcpy(right, counter, 16);
    Guarded a = guarded(n, round & 1), b = guarded(n, round & 2);
    u8 *want = malloc(n + 1);
    fill(a.p, n);
    ctr(w, rounds, right, 16, a.p, want, n);
    u8 own[16]; memcpy(own, counter, 16);
    CALL(rk_aes_ctr, P(w), rounds, P(own), P(a.p), P(b.p), n);
    CHECK(!memcmp(b.p, want, n) && !memcmp(own, right, 16), "aes_ctr n=%lld, %d rounds", n, rounds);
    memcpy(own, counter, 16);
    i64 cut = below(n / 16 + 1) * 16;
    rk_aes_ctr(w, rounds, own, a.p, a.p, cut), rk_aes_ctr(w, rounds, own, a.p + cut, a.p + cut, n - cut);
    CHECK(!memcmp(a.p, want, n) && !memcmp(own, right, 16), "aes_ctr in place and in pieces n=%lld", n);
    free(want), drop(a), drop(b);
  }
}

static void test_gcm(void) {
  static u8 context[512] __attribute__((aligned(16)));
  for (i64 n = 0; n <= 1100; n += n < 420 ? 1 : 41) for (int round = 0; round < 6; round++) {
    u8 key[32], tag[16], right[16], h[16] = {0}, w[240];
    int bytes = 16 + 8 * (round % 3);
    i64 en = round == 0 ? 0 : below(round == 1 ? 400 : 40);
    fill(key, 32);
    i64 r = (i64)CALL(rk_gcm_start, P(key), bytes, P(context)).x0;
    CHECK(r == bytes / 4 + 6, "gcm_start");
    Guarded nonce = guarded(12, round & 1), extra = guarded(en, round & 2), a = guarded(n, round & 1), b = guarded(n, round & 2), t = guarded(16, round & 1);
    fill(nonce.p, 12), fill(extra.p, en), fill(a.p, n);
    u8 *want = malloc(n + 1);
    seal(key, bytes, nonce.p, extra.p, en, a.p, n, want, right);
    r = (i64)CALL(rk_gcm_seal, P(context), P(nonce.p), P(extra.p), en, P(a.p), n, P(b.p), P(t.p)).x0;
    CHECK(r == 1 && !memcmp(b.p, want, n) && !memcmp(t.p, right, 16), "gcm_seal n=%lld extra=%lld key=%d", n, en, bytes);
    u8 *back = malloc(n + 1);
    r = (i64)CALL(rk_gcm_open, P(context), P(nonce.p), P(extra.p), en, P(b.p), n, P(back), P(t.p)).x0;
    CHECK(r == 1 && !memcmp(back, a.p, n), "gcm_open n=%lld extra=%lld key=%d", n, en, bytes);
    // any bit changed anywhere
    int place = (int)below(3); i64 at;
    u8 *where = place == 0 && n ? b.p + (at = below(n)) : place == 1 && en ? extra.p + (at = below(en)) : t.p + (at = below(16)), bit = (u8)(1 << below(8));
    *where ^= bit;
    r = (i64)CALL(rk_gcm_open, P(context), P(nonce.p), P(extra.p), en, P(b.p), n, P(b.p), P(t.p)).x0;
    bool zero = true;
    for (i64 i = 0; i < n; i++) zero &= !b.p[i];
    CHECK(r == 0 && zero, "gcm_open of a forged text n=%lld", n);
    // in place
    if (place == 1 && en) *where ^= bit;
    memcpy(b.p, a.p, n);
    rk_gcm_seal(context, nonce.p, extra.p, en, b.p, n, b.p, tag);
    CHECK(!memcmp(b.p, want, n) && !memcmp(tag, right, 16), "gcm_seal in place n=%lld", n);
    r = rk_gcm_open(context, nonce.p, extra.p, en, b.p, n, b.p, tag);
    CHECK(r == 1 && !memcmp(b.p, a.p, n), "gcm_open in place n=%lld", n);
    // the hash alone, in two pieces
    expand(key, bytes, w), encrypt_block(w, bytes / 4 + 6, h, h);
    u8 x[16], y[16]; fill(x, 16), memcpy(y, x, 16);
    i64 cut = below(n / 16 + 1) * 16;
    CALL(rk_ghash, P(context), P(x), P(a.p), cut);
    CALL(rk_ghash, P(context), P(x), P(a.p + cut), n - cut);
    hash(h, y, a.p, n);
    CHECK(!memcmp(x, y, 16), "ghash n=%lld", n);
    free(want), free(back), drop(nonce), drop(extra), drop(a), drop(b), drop(t);
  }
}

int main(void) {
  rk_features();
  make_box();
  test_examples();
  test_blocks();
  test_ctr();
  test_gcm();
  return finish("aes");
}
