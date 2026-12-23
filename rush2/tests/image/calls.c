// Calls of the system with arguments in registers and on the stack, constants and data with
// addresses in them, 100 MB of zeros
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef long i64;
void rt_test_print(i64); void rt_out(const char *, i64);

static const char *const names[] = {"zero", "one", "two", "three"};
static const char **chosen = (const char **)&names[2];
static i64 counter = 7;
static char room[100 << 20];

__attribute__((noinline)) i64 helper(i64 x) { counter += x; return counter; }
__attribute__((noinline)) i64 many(i64 a, i64 b, i64 c, i64 d, i64 e, i64 f, i64 g, i64 h, i64 i, i64 j) {
    return a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h + 9 * i + 10 * j;
}
static int down(const void *a, const void *b) { return *(const int *)b - *(const int *)a; }

i64 demo(void) {
    char text[200];
    int n = snprintf(text, sizeof text, "%s %s %d %.3f %ld %ld %ld %ld %ld\n", *chosen, names[3], 5, sin(1.0), 1L, 2L, 3L, 4L, 5L);
    rt_out(text, n);
    int v[] = {3, 9, 1, 7};
    qsort(v, 4, sizeof v[0], down);
    rt_test_print(v[0] * 1000 + v[1] * 100 + v[2] * 10 + v[3]);
    i64 *p = malloc(800), s = 0;
    for (int i = 0; i < 100; i++) p[i] = i;
    for (int i = 0; i < 100; i++) s += p[i];
    free(p);
    rt_test_print(s);
    rt_test_print(many(1, 2, 3, 4, 5, 6, 7, 8, 9, 10));
    s = 0;
    for (i64 i = 0; i < sizeof room; i += 4 << 20) { s += room[i]; room[i] = 1; }
    for (i64 i = 0; i < sizeof room; i += 1 << 20) s += room[i];
    rt_test_print(s);
    helper(20);
    return helper(3) + (i64)strlen(names[3]) - 1;
}
