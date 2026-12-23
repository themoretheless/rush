// Hashes and ciphers next to CommonCrypto, and to OpenSSL when -DOPENSSL is given
//   bench_crypto [seconds of a cell [skip memory [hash|aes|chacha]]]
#include "bench.h"
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonDigest.h>
#ifdef OPENSSL
#include <openssl/evp.h>
#include <openssl/sha.h>
#endif

void rk_sha256(const u8 *, i64, u8 *), rk_sha512(const u8 *, i64, u8 *);
void rk_sha256_blocks_2(u32 *, const u8 *, u32 *, const u8 *, i64);
i64 rk_aes_expand(const u8 *, i64, u8 *);
void rk_aes_encrypt(const u8 *, int, const u8 *, u8 *, i64), rk_aes_ctr(const u8 *, int, u8 *, const u8 *, u8 *, i64);
i64 rk_gcm_start(const u8 *, i64, u8 *);
i64 rk_gcm_seal(const u8 *, const u8 *, const u8 *, i64, const u8 *, i64, u8 *, u8 *), rk_gcm_open(const u8 *, const u8 *, const u8 *, i64, const u8 *, i64, u8 *, u8 *);
i64 rk_chacha20(const u8 *, const u8 *, u32, const u8 *, u8 *, i64), rk_chacha20_neon(const u8 *, const u8 *, u32, const u8 *, u8 *, i64);
void rk_poly1305(const u8 *, const u8 *, i64, u8 *);
#define AEAD(name) i64 name(const u8 *, const u8 *, const u8 *, i64, const u8 *, i64, u8 *, u8 *)
AEAD(rk_chacha20_poly1305_seal); AEAD(rk_chacha20_poly1305_open); AEAD(rk_chacha20_poly1305_seal_neon); AEAD(rk_chacha20_poly1305_open_neon);
static u8 key[32], tag[16];

static void hashes(void) {
  u8 out[64];
  u32 state[2][8] = {{1}, {2}};
  head("cycles per byte");
#define ONE const u8 *p = part(0, n);
  ROW("SHA-256", "CommonCrypto", 1, ({ ONE rk_sha256(p, n, out); }), ({ ONE CC_SHA256(p, (CC_LONG)n, out); }));
#ifdef OPENSSL
  ROW("SHA-256", "OpenSSL", 1, ({ ONE rk_sha256(p, n, out); }), ({ ONE SHA256(p, n, out); }));
#endif
  ROW("SHA-256, two streams", "CommonCrypto", 1, ({ ONE rk_sha256_blocks_2(state[0], p, state[1], p + n / 2, n / 128); }), ({ ONE CC_SHA256(p, (CC_LONG)n, out); }));
  ROW("SHA-512", "CommonCrypto", 1, ({ ONE rk_sha512(p, n, out); }), ({ ONE CC_SHA512(p, (CC_LONG)n, out); }));
#ifdef OPENSSL
  ROW("SHA-512", "OpenSSL", 1, ({ ONE rk_sha512(p, n, out); }), ({ ONE SHA512(p, n, out); }));
#endif
  puts("\ncycles per call for short messages");
  static const long sizes[] = {1, 32, 64, 128, 256, 1024};
  printf("%-22s", "bytes"); for (int i = 0; i < 6; i++) printf("%9ld", sizes[i]); puts("");
#define SHORT(name, code) printf("%-22s", name); for (int i = 0; i < 6; i++) { long n = sizes[i]; const u8 *p = big + 8192 + 3; cell(PER(n, ({ code; })) * n); } puts("");
  SHORT("SHA-256", rk_sha256(p, n, out));
  SHORT("CommonCrypto", CC_SHA256(p, (CC_LONG)n, out));
  SHORT("SHA-512", rk_sha512(p, n, out));
  SHORT("CommonCrypto", CC_SHA512(p, (CC_LONG)n, out));
}

// Not in the headers of the system, but in its library
CCCryptorStatus CCCryptorGCMOneshotEncrypt(CCAlgorithm, const void *key, size_t, const void *iv, size_t, const void *extra, size_t, const void *in, size_t, void *out, void *tag, size_t);

#ifdef OPENSSL
static void openssl(EVP_CIPHER_CTX *c, const u8 *p, u8 *o, long n, bool with_tag) {
  int k;
  EVP_EncryptInit_ex(c, 0, 0, 0, (u8[16]){1});
  for (long i = 0; i < n; i += 1 << 30) EVP_EncryptUpdate(c, o + i, &k, p + i, (int)(n - i < 1 << 30 ? n - i : 1 << 30));
  if (with_tag) { EVP_EncryptFinal_ex(c, o + n, &k); EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_AEAD_GET_TAG, 16, tag); }
}
static EVP_CIPHER_CTX *start(const EVP_CIPHER *kind) { EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new(); EVP_EncryptInit_ex(c, kind, 0, key, (u8[16]){1}); return c; }
#endif

#define TWO const u8 *p = part(0, n); u8 *o = part(1, n);
#define CELLS(name, code) printf("%-22s", name); for (int i = 0; i < 6; i++) { long n = sizes[i]; const u8 *p = big + 8192 + 3; u8 *o = big + 65536 + 5; cell(PER(n, ({ code; })) * n); } puts("");
static void aes(void) {
  static u8 w[240], context[512] __attribute__((aligned(16)));
  for (int bytes = 16; bytes <= 32; bytes += 16) {
    int rounds = (int)rk_aes_expand(key, bytes, w);
    rk_gcm_start(key, bytes, context);
    CCCryptorRef system = 0;
    CCCryptorCreateWithMode(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, (u8[16]){1}, key, bytes, 0, 0, 0, kCCModeOptionCTR_BE, &system);
    size_t moved;
    char title[40]; sprintf(title, "AES-%d, cycles per byte", 8 * bytes);
    head(title);
    ROW("blocks alone", "CommonCrypto CTR", 2, ({ TWO rk_aes_encrypt(w, rounds, p, o, n / 16); }), ({ TWO CCCryptorUpdate(system, p, n, o, n, &moved); }));
    ROW("counter mode", "CommonCrypto CTR", 2, ({ TWO rk_aes_ctr(w, rounds, (u8[16]){1}, p, o, n); }), ({ TWO CCCryptorUpdate(system, p, n, o, n, &moved); }));
    ROW("GCM seal", "CommonCrypto", 2, ({ TWO rk_gcm_seal(context, key, 0, 0, p, n, o, tag); }), ({ TWO CCCryptorGCMOneshotEncrypt(kCCAlgorithmAES, key, bytes, (u8[12]){1}, 12, 0, 0, p, n, o, tag, 16); }));
    ROW("GCM open", "", 3, ({ TWO u8 *q = part(2, n); static long ready; if (ready != n) { rk_gcm_seal(context, key, 0, 0, p, n, o, tag); ready = n; } if (!rk_gcm_open(context, key, 0, 0, o, n, q, tag)) puts("forged?"); }), 0);
    rk_gcm_start(key, bytes, context);
#ifdef OPENSSL
    EVP_CIPHER_CTX *c = start(bytes == 16 ? EVP_aes_128_ctr() : EVP_aes_256_ctr()), *g = start(bytes == 16 ? EVP_aes_128_gcm() : EVP_aes_256_gcm());
    ROW("counter mode", "OpenSSL", 2, ({ TWO rk_aes_ctr(w, rounds, (u8[16]){1}, p, o, n); }), ({ TWO openssl(c, p, o, n, false); }));
    ROW("GCM seal", "OpenSSL", 2, ({ TWO rk_gcm_seal(context, key, 0, 0, p, n, o, tag); }), ({ TWO openssl(g, p, o, n, true); }));
#endif
    puts("\ncycles per call for short texts");
    static const long sizes[] = {16, 64, 100, 256, 1400, 16384};
    printf("%-22s", "bytes"); for (int i = 0; i < 6; i++) printf("%9ld", sizes[i]); puts("");
    CELLS("GCM seal", rk_gcm_seal(context, key, 0, 0, p, n, o, tag));
    CELLS("CommonCrypto", CCCryptorGCMOneshotEncrypt(kCCAlgorithmAES, key, bytes, (u8[12]){1}, 12, 0, 0, p, n, o, tag, 16));
#ifdef OPENSSL
    CELLS("OpenSSL", openssl(g, p, o, n, true));
#endif
    CELLS("key for GCM", rk_gcm_start(key, bytes, context));
  }
}

static void chacha(void) {
#ifdef OPENSSL
  EVP_CIPHER_CTX *c = start(EVP_chacha20()), *g = start(EVP_chacha20_poly1305());
  EVP_MAC_CTX *m = EVP_MAC_CTX_new(EVP_MAC_fetch(0, "POLY1305", 0));
  size_t k;
#else
#define openssl(c, p, o, n, t) 0
#endif
  head("cycles per byte");
  ROW("ChaCha20", "OpenSSL", 2, ({ TWO rk_chacha20(key, key, 0, p, o, n); }), ({ TWO openssl(c, p, o, n, false); }));
  ROW("ChaCha20, NEON", "", 2, ({ TWO rk_chacha20_neon(key, key, 0, p, o, n); }), 0);
#ifdef OPENSSL
  ROW("Poly1305", "OpenSSL", 1, ({ ONE rk_poly1305(key, p, n, tag); }), ({ ONE EVP_MAC_init(m, key, 32, 0); EVP_MAC_update(m, p, n); EVP_MAC_final(m, tag, &k, 16); }));
#endif
  ROW("both, seal", "OpenSSL", 2, ({ TWO rk_chacha20_poly1305_seal(key, key, 0, 0, p, n, o, tag); }), ({ TWO openssl(g, p, o, n, true); }));
  ROW("both, seal, NEON", "", 2, ({ TWO rk_chacha20_poly1305_seal_neon(key, key, 0, 0, p, n, o, tag); }), 0);
#define OPENED(fn) ({ TWO u8 *q = part(2, n); static long ready; if (ready != n) { rk_chacha20_poly1305_seal(key, key, 0, 0, p, n, o, tag); ready = n; } if (!fn(key, key, 0, 0, o, n, q, tag)) puts("forged?"); })
  ROW("both, open", "", 3, OPENED(rk_chacha20_poly1305_open), 0);
  ROW("both, open, NEON", "", 3, OPENED(rk_chacha20_poly1305_open_neon), 0);
  puts("\ncycles per call for short texts");
  static const long sizes[] = {16, 64, 100, 256, 1400, 16384};
  printf("%-22s", "bytes"); for (int i = 0; i < 6; i++) printf("%9ld", sizes[i]); puts("");
  CELLS("ChaCha20", rk_chacha20(key, key, 0, p, o, n));
  CELLS("OpenSSL", openssl(c, p, o, n, false));
  CELLS("both, seal", rk_chacha20_poly1305_seal(key, key, 0, 0, p, n, o, tag));
  CELLS("both, seal, NEON", rk_chacha20_poly1305_seal_neon(key, key, 0, 0, p, n, o, tag));
  CELLS("OpenSSL", openssl(g, p, o, n, true));
}

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2 && *argv[2] != '0';
  fast_core();
  rk_features();
  big = aligned_alloc(PAGE, 600l << 20);
  memset(big, 'a', 600l << 20);
  const char *only = argc > 3 ? argv[3] : "";
  if (!*only || !strcmp(only, "hash")) hashes();
  if (!*only || !strcmp(only, "aes")) aes();
  if (!*only || !strcmp(only, "chacha")) chacha();
  return 0;
}
