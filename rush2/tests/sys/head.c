// rt_head_fields against a slow way of the same rules, with damaged heads in front of a page that cannot be read; then how long it takes
//   head [HEADS]
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/mman.h>
#include <time.h>
typedef struct { uint32_t name, name_end, value, value_end; } Field;
extern long rt_head_fields(const uint8_t *t, long n, long from, Field *out, long room, long *place);
static int sign(int c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c && strchr("!#$%&'*+-.^_`|~", c)); }
static int control(int c) { return (c < 32 && c != 9) || c == 127; }
static long slow(const uint8_t *t, long n, long from, Field *out, long room, long *place) {
    long p = from, count = 0;
    for (;;) {
        long line = p;
        while (p < n && sign(t[p])) p++;
        if (p >= n) { *place = n; return -1; }
        if (p == line && t[p] == 13) {
            if (p + 1 >= n) { *place = n; return -1; }
            if (t[p + 1] != 10) { *place = p; return -2; }
            *place = p + 2; return count;
        }
        if (t[p] != ':' || p == line) { *place = p; return -3; }
        long name_end = p, v = ++p;
        while (p < n && !control(t[p])) p++;
        if (p >= n) { *place = n; return -1; }
        if (t[p] != 13) { *place = p; return -2; }
        if (p + 1 >= n) { *place = n; return -1; }
        if (t[p + 1] != 10) { *place = p; return -2; }
        if (count >= room) { *place = line; return -4; }
        long e = p;
        while (v < e && (t[v] == ' ' || t[v] == 9)) v++;
        while (e > v && (t[e - 1] == ' ' || t[e - 1] == 9)) e--;
        out[count++] = (Field){line, name_end, v, e};
        p += 2;
    }
}
static uint64_t seed = 88172645463325252ull;
static uint32_t rnd(uint32_t n) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return (seed >> 20) % n; }
static double now(void) { struct timespec t; clock_gettime(CLOCK_UPTIME_RAW, &t); return t.tv_sec * 1e9 + t.tv_nsec; }
static const char *names[] = {"host", "user-agent", "accept", "accept-encoding", "accept-language", "cookie", "content-type", "content-length", "cache-control", "x", "access-control-allow-origin", "sec-ch-ua-platform", "X-A-Very-Long-Name-Of-A-Header-That-Nobody-Has-Ever-Written-Before-In-A-Program"};
static int make(uint8_t *b) {
    int n = 0, lines = rnd(24);
    for (int i = 0; i < lines; i++) {
        const char *s = names[rnd(13)]; int l = strlen(s); memcpy(b + n, s, l); n += l; b[n++] = ':';
        for (int k = rnd(4); k > 0; k--) b[n++] = rnd(8) ? ' ' : 9;
        int v = rnd(8) ? rnd(60) : rnd(400);
        for (int k = 0; k < v; k++) b[n++] = rnd(12) ? 33 + rnd(94) : rnd(3) ? ' ' : 128 + rnd(128);
        for (int k = rnd(6) ? 0 : rnd(5); k > 0; k--) b[n++] = ' ';
        b[n++] = 13; b[n++] = 10;
    }
    b[n++] = 13; b[n++] = 10;
    for (int k = rnd(3) ? 0 : rnd(100); k > 0; k--) b[n++] = rnd(256);
    return n;
}
int main(int argc, char **argv) {
    long page = 16384, size = 4 * page;
    uint8_t *area = mmap(0, size + 2 * page, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    mprotect(area, page, PROT_NONE); mprotect(area + page + size, page, PROT_NONE);
    uint8_t *low = area + page, *high = low + size;
    static uint8_t b[20000]; Field a[64], c[64]; long checks = 0, good = 0, kinds[5] = {0};
    long rounds = argc > 1 ? atol(argv[1]) : 400000;
    for (long r = 0; r < rounds; r++) {
        int n = make(b);
        for (int k = rnd(4); k > 0 && n > 1; k--) switch (rnd(5)) {        // damage
            case 0: b[rnd(n)] = rnd(256); break;
            case 1: b[rnd(n)] = "\r\n :\t\0\x7f"[rnd(7)]; break;
            case 2: n = 1 + rnd(n); break;
            case 3: { int at = rnd(n); memmove(b + at, b + at + 1, n - at - 1); n--; break; }
            default: { int at = rnd(n); memmove(b + at + 1, b + at, n - at); b[at] = "\r\n :\t\0"[rnd(6)]; n++; break; } }
        uint8_t *t = rnd(2) ? high - n : low + rnd(70); long from = rnd(4) ? 0 : rnd(n + 1), room = rnd(8) ? 64 : rnd(24), p1 = -9, p2 = -9;
        memcpy(t, b, n);
        long x = rt_head_fields(t, n, from, a, room, &p1), y = slow(t, n, from, c, room, &p2);
        checks++;
        if (x != y || p1 != p2 || (x > 0 && memcmp(a, c, x * sizeof(Field)))) { printf("differs: %ld at %ld, %ld at %ld, n %d from %ld room %ld\n", x, p1, y, p2, n, from, room); return 1; }
        if (x >= 0) good++; else kinds[-x]++;
    }
    printf("%ld heads, %ld good, more %ld, line %ld, name %ld, many %ld: the same as the slow way\n", checks, good, kinds[1], kinds[2], kinds[3], kinds[4]);
    // Twenty lines as browsers and proxies write them
    const char *h = "Host: www.example.com\r\nUser-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36\r\n"
        "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8\r\nAccept-Language: en-US,en;q=0.5\r\nAccept-Encoding: gzip, deflate, br\r\nConnection: keep-alive\r\n"
        "Referer: https://www.example.com/index.html\r\nCookie: session=0123456789abcdef0123456789abcdef; theme=dark; lang=en\r\nUpgrade-Insecure-Requests: 1\r\nCache-Control: max-age=0\r\n"
        "Sec-Fetch-Dest: document\r\nSec-Fetch-Mode: navigate\r\nSec-Fetch-Site: same-origin\r\nSec-Fetch-User: ?1\r\nDNT: 1\r\nX-Forwarded-For: 203.0.113.7\r\nX-Forwarded-Proto: https\r\n"
        "X-Request-Id: 7f3b2c1e-0d4a-4a8e-9c55-1d2e3f405162\r\nIf-None-Match: \"5d8c72a5edda8d6a\"\r\nContent-Length: 0\r\n\r\n";
    long n = strlen(h), place; memcpy(low, h, n);
    double best = 1e18, slowest = 1e18;
    for (int k = 0; k < 2000; k++) { double s = now(); for (int i = 0; i < 100; i++) { rt_head_fields(low, n, 0, a, 64, &place); __asm__ volatile("" ::: "memory"); } double e = now() - s; if (e < best) best = e; }
    for (int k = 0; k < 300; k++) { double s = now(); for (int i = 0; i < 100; i++) { slow(low, n, 0, a, 64, &place); __asm__ volatile("" ::: "memory"); } double e = now() - s; if (e < slowest) slowest = e; }
    printf("20 lines, %ld bytes: %.0f ns, the slow way %.0f ns\n", n, best / 100, slowest / 100);
    // A different head each time, so that nobody can learn where the lines end
    enum { M = 512 }; static uint8_t many[M][2048] __attribute__((aligned(64))); static long len[M]; long bytes = 0;
    for (int i = 0; i < M; i++) { int m = 0; for (int l = 0; l < 20; l++) { const char *s = names[rnd(12)]; m += sprintf((char *)many[i] + m, "%s: ", s); for (int v = 4 + rnd(rnd(4) ? 30 : 120); v > 0; v--) many[i][m++] = 33 + rnd(90); many[i][m++] = 13; many[i][m++] = 10; } many[i][m++] = 13; many[i][m++] = 10; len[i] = m; bytes += m; }
    best = 1e18;
    for (int k = 0; k < 400; k++) { double s = now(); for (int i = 0; i < M; i++) if (rt_head_fields(many[i], len[i], 0, a, 64, &place) != 20) abort(); double e = now() - s; if (e < best) best = e; }
    printf("%d different heads of 20 lines, %ld bytes on average: %.0f ns each\n", M, bytes / M, best / M);
}
