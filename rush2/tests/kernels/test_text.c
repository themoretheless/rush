// Base64 and hexadecimal digits against simple code
#include "harness.h"

i64 rk_base64_encode(const u8 *, i64, u8 *, int); i64 rk_base64_decode(const u8 *, i64, u8 *, int);
i64 rk_hex_encode(const u8 *, i64, u8 *, int); i64 rk_hex_decode(const u8 *, i64, u8 *);

static const char *alphabet(int flags) { return flags & 1 ? "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_" : "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"; }

static i64 encode(const u8 *p, i64 n, u8 *out, int flags) {
  const char *a = alphabet(flags);
  i64 k = 0;
  for (i64 i = 0; i < n; i += 3) {
    u32 v = (u32)p[i] << 16 | (i + 1 < n ? p[i + 1] << 8 : 0) | (i + 2 < n ? p[i + 2] : 0);
    for (int j = 0; j < 4; j++) if (i * 4 + j * 3 < n * 4) out[k++] = (u8)a[v >> (18 - 6 * j) & 63];   // j * 6 bits lie before the end
    if (!(flags & 2)) while (k & 3) out[k++] = '=';
  }
  return k;
}

static i64 decode(const u8 *p, i64 n, u8 *out, int flags) {
  i64 all = n, k = 0;
  if (!(flags & 2)) {
    if (n & 3) return -1 - n;
    for (int j = 0; j < 2 && n && p[n - 1] == '='; j++) n--;
  }
  if ((n & 3) == 1) return -1 - all;
  u32 v = 0;
  for (i64 i = 0; i < n; i++) {
    const char *c = p[i] ? strchr(alphabet(flags), p[i]) : 0;
    if (!c) return -1 - i;
    v = v << 6 | (u32)(c - alphabet(flags));
    if ((i & 3) == 3) out[k++] = (u8)(v >> 16), out[k++] = (u8)(v >> 8), out[k++] = (u8)v;
  }
  if ((n & 3) == 2) { if (v & 15) return -n; out[k++] = (u8)(v >> 4); }
  if ((n & 3) == 3) { if (v & 3) return -n; out[k++] = (u8)(v >> 10); out[k++] = (u8)(v >> 2); }
  return k;
}

static int digit(u8 c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
static i64 unhex(const u8 *p, i64 n, u8 *out) {
  if (n & 1) return -1 - n;
  for (i64 i = 0; i < n; i++) { if (digit(p[i]) < 0) return -1 - i; if (i & 1) out[i / 2] = (u8)(digit(p[i - 1]) << 4 | digit(p[i])); }
  return n / 2;
}

int main(void) {
  rk_features();
  static u8 want[2000];
  for (i64 n = 0; n <= 420; n++) for (int round = 0; round < 24; round++) {
    int flags = round & 3;
    Guarded raw = guarded(n, round & 4);
    for (i64 i = 0; i < n; i++) raw.p[i] = (u8)rnd();
    i64 k = encode(raw.p, n, want, flags);
    Guarded text = guarded(k, round & 4), back = guarded(n, round & 4);
    i64 r = (i64)CALL(rk_base64_encode, P(raw.p), n, P(text.p), flags).x0;
    CHECK(r == k && !memcmp(text.p, want, k), "base64_encode n=%lld flags=%d: %lld, should be %lld", n, flags, r, k);
    r = (i64)CALL(rk_base64_decode, P(text.p), k, P(back.p), flags).x0;
    CHECK(r == n && !memcmp(back.p, raw.p, n), "base64_decode n=%lld flags=%d: %lld", n, flags, r);
    for (int j = 0; j < 6 && k; j++) {   // one character changed, most of them to one near the alphabet
      i64 at = below(4) ? below(k) : k - 1 - below(k < 4 ? k : 4); u8 old = text.p[at];
      text.p[at] = below(2) ? (u8)rnd() : (u8)("=+/-_ \n,.@[`{z"[below(14)]);
      static u8 a[2000], b[2000];
      i64 w = decode(text.p, k, a, flags);
      r = rk_base64_decode(text.p, k, b, flags);
      CHECK(r == w && (w < 0 || !memcmp(a, b, w)), "base64_decode of a changed text n=%lld flags=%d at=%lld (%02x): %lld, should be %lld", k, flags, at, text.p[at], r, w);
      text.p[at] = old;
    }
    if (k) { i64 cut = below(k); static u8 a[2000], b[2000]; i64 w = decode(text.p, cut, a, flags); r = rk_base64_decode(text.p, cut, b, flags); CHECK(r == w && (w < 0 || !memcmp(a, b, w)), "base64_decode of a cut text %lld flags=%d: %lld, should be %lld", cut, flags, r, w); }
    drop(text);

    text = guarded(2 * n, round & 4);
    r = (i64)CALL(rk_hex_encode, P(raw.p), n, P(text.p), flags & 1).x0;
    bool ok = r == 2 * n;
    for (i64 i = 0; i < n; i++) ok &= text.p[2 * i] == (flags & 1 ? "0123456789ABCDEF" : "0123456789abcdef")[raw.p[i] >> 4] && text.p[2 * i + 1] == (flags & 1 ? "0123456789ABCDEF" : "0123456789abcdef")[raw.p[i] & 15];
    CHECK(ok, "hex_encode n=%lld", n);
    memset(back.p, 0, n);
    r = (i64)CALL(rk_hex_decode, P(text.p), 2 * n, P(back.p)).x0;
    CHECK(r == n && !memcmp(back.p, raw.p, n), "hex_decode n=%lld: %lld", n, r);
    for (int j = 0; j < 6 && n; j++) {
      i64 at = below(2 * n), length = 2 * n - (j == 5); u8 old = text.p[at];
      text.p[at] = (u8)rnd();
      static u8 a[2000], b[2000];
      i64 w = unhex(text.p, length, a);
      r = rk_hex_decode(text.p, length, b);
      CHECK(r == w && (w < 0 || !memcmp(a, b, w)), "hex_decode of a changed text n=%lld at=%lld (%02x): %lld, should be %lld", length, at, text.p[at], r, w);
      text.p[at] = old;
    }
    drop(raw), drop(text), drop(back);
  }
  return finish("text");
}
