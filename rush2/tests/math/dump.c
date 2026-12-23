// dump N: prints arguments and results of all functions of std/math as bits, for the comparison with the source on
// another machine (onmodel.py, the compiler). Special values first, then N random points for each function and type.
#include "math_both.c"
#include <stdio.h>

static const float sf[] = { 0.0f, 0x1p-149f, 0x1p-126f, 0x1p-30f, 0.5f, 0x1.fffffep-1f, 1.0f, 2.0f, 3.0f, 7.5f, 100.0f, 1e10f, 0x1.fffffep127f, INFINITY, NAN };
static const double sd[] = { 0.0, 0x1p-1074, 0x1p-1022, 0x1p-60, 0.5, 0x1.fffffffffffffp-1, 1.0, 2.0, 3.0, 7.5, 1000.0, 1e22, 0x1.fffffffffffffp1023, INFINITY, NAN };
enum { NS = sizeof sf / sizeof *sf };
static uint64_t state = 1;
static uint64_t next(void) {
    uint64_t z = (state += 0x9e3779b97f4a7c15ull);
    z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9ull;
    z = (z ^ z >> 27) * 0x94d049bb133111ebull;
    return z ^ z >> 31;
}
static double pick(double low, double high) { return low + (high - low) * ((double)(next() >> 11) * 0x1p-53); }

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 20;
#define EACH(low, high, T, special, call, two) \
    for (int i = 0; i < 2 * NS + n; i++) { \
        T x = i < 2 * NS ? (i & 1 ? -special[i >> 1] : special[i >> 1]) : (T)pick(low, high); \
        T y = !two ? 0 : i < 2 * NS ? special[next() % NS] : (T)pick(low, high); \
        call; \
    }
#define F(name, a, b, low, high) \
    EACH(low, high, float, sf, printf(#name " f32 %x 0 %x\n", bits_u32_f32(x), bits_u32_f32(name##_f32(x))), 0) \
    EACH(low, high, double, sd, printf(#name " f64 %llx 0 %llx\n", (unsigned long long)bits_u64_f64(x), (unsigned long long)bits_u64_f64(name##_f64(x))), 0)
#define G(name, a, b, low, high) \
    EACH(low, high, float, sf, printf(#name " f32 %x %x %x\n", bits_u32_f32(x), bits_u32_f32(y), bits_u32_f32(name##_f32(x, y))), 1) \
    EACH(low, high, double, sd, printf(#name " f64 %llx %llx %llx\n", (unsigned long long)bits_u64_f64(x), (unsigned long long)bits_u64_f64(y), (unsigned long long)bits_u64_f64(name##_f64(x, y))), 1)
#include "speed_list.h"
    return 0;
}
