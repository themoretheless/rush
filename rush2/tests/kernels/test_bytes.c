// Search, count, compare and UTF-8 check against simple loops
#include "harness.h"

i64 rk_find_byte(const u8 *, i64, int); i64 rk_find_pair(const u8 *, i64, int, int, i64); i64 rk_count_byte(const u8 *, i64, int);
i64 rk_find_difference(const u8 *, const u8 *, i64); int rk_compare_bytes(const u8 *, const u8 *, i64); int rk_equal_secret(const u8 *, const u8 *, i64);
i64 rk_utf8_check(const u8 *, i64); i64 rk_utf8_count(const u8 *, i64);

static i64 find_byte(const u8 *p, i64 n, int b) { for (i64 i = 0; i < n; i++) if (p[i] == b) return i; return -1; }
static i64 find_pair(const u8 *p, i64 n, int a, int b, i64 d) { for (i64 i = 0; i + d < n; i++) if (p[i] == a && p[i + d] == b) return i; return -1; }
static i64 count_byte(const u8 *p, i64 n, int b) { i64 c = 0; for (i64 i = 0; i < n; i++) c += p[i] == b; return c; }
static i64 difference(const u8 *p, const u8 *q, i64 n) { for (i64 i = 0; i < n; i++) if (p[i] != q[i]) return i; return -1; }

// Table 3-7 of the Unicode standard
static i64 sequence(const u8 *p, i64 n) {
  int a = p[0];
#define IN(i, lo, hi) (n > (i) && p[i] >= (lo) && p[i] <= (hi))
#define MORE(i) IN(i, 0x80, 0xbf)
  if (a <= 0x7f) return 1;
  if (a >= 0xc2 && a <= 0xdf) return MORE(1) ? 2 : 0;
  if (a == 0xe0) return IN(1, 0xa0, 0xbf) && MORE(2) ? 3 : 0;
  if (a == 0xed) return IN(1, 0x80, 0x9f) && MORE(2) ? 3 : 0;
  if (a >= 0xe1 && a <= 0xef) return MORE(1) && MORE(2) ? 3 : 0;
  if (a == 0xf0) return IN(1, 0x90, 0xbf) && MORE(2) && MORE(3) ? 4 : 0;
  if (a >= 0xf1 && a <= 0xf3) return MORE(1) && MORE(2) && MORE(3) ? 4 : 0;
  if (a == 0xf4) return IN(1, 0x80, 0x8f) && MORE(2) && MORE(3) ? 4 : 0;
  return 0;
}
static i64 utf8(const u8 *p, i64 n) { for (i64 i = 0; i < n;) { i64 k = sequence(p + i, n - i); if (!k) return i; i += k; } return -1; }

static i64 put(u8 *p, u32 c) {
  if (c < 0x80) return p[0] = (u8)c, 1;
  if (c < 0x800) return p[0] = (u8)(0xc0 | c >> 6), p[1] = 0x80 | (c & 63), 2;
  if (c < 0x10000) return p[0] = (u8)(0xe0 | c >> 12), p[1] = 0x80 | (c >> 6 & 63), p[2] = 0x80 | (c & 63), 3;
  return p[0] = (u8)(0xf0 | c >> 18), p[1] = 0x80 | (c >> 12 & 63), p[2] = 0x80 | (c >> 6 & 63), p[3] = 0x80 | (c & 63), 4;
}

static u32 character(int kind) {
  int k = kind < 4 ? kind : (int)below(4);
  u32 c = k == 0 ? below(0x80) : k == 1 ? 0x80 + below(0x780) : k == 2 ? 0x800 + below(0xf800) : 0x10000 + below(0x100000);
  return c >= 0xd800 && c < 0xe000 ? 0x20ac : c;
}

static void test_search(void) {
  for (i64 n = 0; n <= 700; n += n < 300 ? 1 : 37) for (int round = 0; round < 12; round++) {
    Guarded gp = guarded(n, round & 1), gq = guarded(n, round & 2);
    u8 *p = gp.p, *q = gq.p;
    int kinds = round < 4 ? 3 : round < 8 ? 40 : 256, base = round & 4 ? 0x7e : 0;
    for (i64 i = 0; i < n; i++) p[i] = (u8)(base + below(kinds));
    for (int k = 0; k < 6; k++) {
      int a = (u8)(base + below(kinds)), b = (u8)(base + below(kinds));
      i64 d = 1 + (k & 1 ? 0 : below(20)), r;
      r = (i64)CALL(rk_find_byte, P(p), n, a | (k & 1 ? 0xabc00 : 0)).x0;
      CHECK(r == find_byte(p, n, a), "find_byte n=%lld: %lld, should be %lld", n, r, find_byte(p, n, a));
      r = (i64)CALL(rk_find_pair, P(p), n, a, b, d).x0;
      CHECK(r == find_pair(p, n, a, b, d), "find_pair n=%lld d=%lld: %lld, should be %lld", n, d, r, find_pair(p, n, a, b, d));
      r = (i64)CALL(rk_count_byte, P(p), n, a).x0;
      CHECK(r == count_byte(p, n, a), "count_byte n=%lld: %lld, should be %lld", n, r, count_byte(p, n, a));
    }
    // one hit at every place, the rest differs
    if (n) {
      i64 at = below(n);
      memset(p, 7, n); p[at] = 9;
      CHECK(rk_find_byte(p, n, 9) == at, "find_byte single n=%lld at=%lld", n, at);
      CHECK(rk_count_byte(p, n, 7) == n - 1, "count_byte n=%lld", n);
      if (at + 3 < n) { p[at + 3] = 5; CHECK(rk_find_pair(p, n, 9, 5, 3) == at, "find_pair single n=%lld at=%lld", n, at); }
    }
    memcpy(q, p, n);
    for (int k = 0; k < 4; k++) {
      i64 r = (i64)CALL(rk_find_difference, P(p), P(q), n).x0, want = difference(p, q, n);
      CHECK(r == want, "find_difference n=%lld: %lld, should be %lld", n, r, want);
      int c = (int)CALL(rk_compare_bytes, P(p), P(q), n).x0, m = memcmp(p, q, n);
      CHECK(c == (m > 0) - (m < 0), "compare_bytes n=%lld: %d, should be %d", n, c, m);
      CHECK((int)CALL(rk_equal_secret, P(p), P(q), n).x0 == (m == 0), "equal_secret n=%lld", n);
      if (n) q[below(n)] ^= 1 << below(8);
    }
    drop(gp), drop(gq);
  }
  i64 many = 3 << 20;                    // more than 255 rounds of a counter
  u8 *p = malloc(many);
  memset(p, 0x80, many);
  CHECK(rk_count_byte(p, many - 5, 0x80) == many - 5, "count_byte of a long array");
  CHECK(rk_utf8_count(p, many - 5) == 0, "utf8_count of a long array");
  memset(p, 0xf0, many);
  CHECK(rk_utf8_count(p, many - 5) == many - 5, "utf8_count of a long array");
  free(p);
}

static void check_text(const u8 *p, i64 n) {
  i64 r = rk_utf8_check(p, n), want = utf8(p, n);
  CHECK(r == want, "utf8_check n=%lld: %lld, should be %lld", n, r, want);
}

static void test_utf8(void) {
  // Cross the transition between mixed blocks and ASCII in both directions.
  // Include all cuts of a four-byte sequence at the ends of the groups.
  static u8 mixed[4096];
  for (int prefix = 0; prefix <= 1024; prefix += 512) {
    for (int n = 64; n <= 2048; n += 64) {
      memset(mixed, ' ', sizeof mixed);
      for (int i = prefix; i < prefix + n; i += 4) put(mixed + i, 0x1f603);
      check_text(mixed, sizeof mixed);
      for (int k = -4; k <= 4; k++) {
        int at = prefix + n + k;
        u8 saved = mixed[at];
        for (int ch = 0; ch < 256; ch += 7) {
          mixed[at] = (u8)ch;
          check_text(mixed, sizeof mixed);
          check_text(mixed, at + 1);
        }
        mixed[at] = saved;
      }
    }
  }
  // every sequence of two and three bytes, behind other text and across the borders of blocks
  static u8 text[256];
  for (int before = 58; before <= 64; before += 3) for (int first = 0; first < 2; first++) {
    memset(text, 'a', sizeof text);
    if (first) put(text, 0x20ac);        // no block is ASCII alone
    for (u32 v = 0; v < 1 << 24; v += v % 0x10000 < 0x100 || (v >> 8 & 0x3f) == 0 ? 1 : 0x3d) {
      text[before] = (u8)(v >> 16), text[before + 1] = (u8)(v >> 8), text[before + 2] = (u8)v;
      check_text(text, before + 3 + (v & 1));
    }
    for (u32 v = 0; v < 1 << 16; v++) { text[before] = (u8)(v >> 8), text[before + 1] = (u8)v; check_text(text, before + 2); check_text(text, before + 40); }
  }
  static const u8 edge[] = {0x00, 0x7f, 0x80, 0x8f, 0x90, 0x9f, 0xa0, 0xbf, 0xc0, 0xff};
  memset(text, 'a', sizeof text);
  for (int before = 0; before <= 130; before++) for (int a = 0xe0; a < 256; a++) for (int i = 0; i < 10; i++) for (int j = 0; j < 10; j++) for (int k = 0; k < 10; k++) {
    u8 *p = text + before;
    p[0] = (u8)a, p[1] = edge[i], p[2] = edge[j], p[3] = edge[k];
    check_text(text, before + 1 + (i + j + k) % 6);
    memset(p, 'a', 4);
  }
  for (int round = 0; round < 60000; round++) {
    static u8 buffer[1200];
    i64 n = 0, most = below(round % 10 ? 260 : 1100);
    int kind = (int)below(8);
    while (n < most) n += put(buffer + n, character(kind == 5 && below(8) ? 0 : kind));
    i64 cut = round & 1 ? below(4) : 0;  // often in the middle of a character
    if (cut <= n) n -= cut;
    Guarded g = guarded(n, true);
    memcpy(g.p, buffer, n);
    i64 r = (i64)CALL(rk_utf8_check, P(g.p), n).x0, want = utf8(g.p, n);
    CHECK(r == want, "utf8_check n=%lld kind=%d: %lld, should be %lld", n, kind, r, want);
    if (want < 0) {
      i64 count = 0;
      for (i64 i = 0; i < n; i++) count += (g.p[i] & 0xc0) != 0x80;
      r = (i64)CALL(rk_utf8_count, P(g.p), n).x0;
      CHECK(r == count, "utf8_count n=%lld: %lld, should be %lld", n, r, count);
    }
    for (int k = 0; k < 6 && n; k++) {
      i64 at = below(n); u8 old = g.p[at];
      g.p[at] = below(3) ? old ^ (u8)(1 << below(8)) : (u8)rnd();
      check_text(g.p, n);
      if (below(2)) g.p[at] = old;
    }
    drop(g);
  }
}

int main(void) {
  rk_features();
  test_search();
  test_utf8();
  return finish("bytes");
}
