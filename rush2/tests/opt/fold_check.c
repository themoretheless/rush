// The reference for tests/opt/fold_harness.r
#include <stdint.h>
#include <stdio.h>
static int64_t E(int i) {
    static const int64_t t[] = {31, 32, 33, 63, 64, 65, 127, 128, 255, 32768, 65535, 2147483647, -2147483648LL, 2147483648LL, 4294967295LL, 4294967296LL, INT64_MAX, INT64_MIN, INT64_MIN + 1, INT64_MAX - 1, 81985529216486895LL, -81985529216486896LL};
    return i < 12 ? i - 4 : t[i - 12];
}
#define TY(NAME, S, U, W, SW, UW, FMT)                                                                                    \
    static S un_##NAME(int op, S a) {                                                                                     \
        U u = (U)a; U r = 0; int n = 0;                                                                                   \
        switch (op) {                                                                                                     \
        case 30: return (S)(0 - u); case 31: return ~a;                                                                   \
        case 32: for (n = W; u; u >>= 1) n--; return n;                                                                   \
        case 33: if (!u) return W; while (!(u & 1)) u >>= 1, n++; return n;                                               \
        case 34: for (; u; u >>= 1) n += u & 1; return n;                                                                 \
        case 35: for (int i = 0; i < W / 8; i++) r = (r << 8) | ((u >> (8 * i)) & 255); return (S)r;                      \
        case 36: for (int i = 0; i < W; i++) r = (r << 1) | ((u >> i) & 1); return (S)r;                                  \
        case 37: return a < 0 ? (S)(0 - u) : a; case 38: return (int8_t)a; case 39: return (int16_t)a;                    \
        case 40: return (uint8_t)a; case 41: return (uint16_t)a; }                                                        \
        return 0; }                                                                                                       \
    static S bin_##NAME(int op, S a, S b) {                                                                               \
        U u = (U)a, v = (U)b; int n = v & (W - 1);                                                                        \
        S q = b == 0 ? 0 : b == -1 ? (S)(0 - u) : a / b; U p = v == 0 ? 0 : u / v;                                        \
        switch (op) {                                                                                                     \
        case 10: return (S)(u + v); case 11: return (S)(u - v); case 12: return (S)(u * v);                               \
        case 13: return a & b; case 14: return a | b; case 15: return a ^ b;                                              \
        case 16: return (S)(u << n); case 17: return (S)(u >> n); case 18: return a >> n;                                 \
        case 19: return n ? (S)((u >> n) | (u << (W - n))) : a;                                                           \
        case 20: return q; case 21: return (S)p; case 22: return (S)(u - (U)q * v); case 23: return (S)(u - p * v);       \
        case 24: return (S)(((SW)a * b) >> W); case 25: return (S)(((UW)u * v) >> W);                                     \
        case 26: return a < b ? a : b; case 27: return a > b ? a : b;                                                     \
        case 28: return u < v ? a : b; case 29: return u > v ? a : b; }                                                   \
        return 0; }                                                                                                       \
    static void row_##NAME(S a, S b) {                                                                                    \
        U u = (U)a, v = (U)b, ur; S r;                                                                                    \
        for (int op = 10; op < 30; op++) printf(FMT " ", bin_##NAME(op, a, b));                                           \
        printf("%d%d%d", !__builtin_add_overflow(a, b, &r), !__builtin_sub_overflow(a, b, &r), !__builtin_mul_overflow(a, b, &r)); \
        printf("%d%d%d", !__builtin_add_overflow(u, v, &ur), !__builtin_sub_overflow(u, v, &ur), !__builtin_mul_overflow(u, v, &ur)); \
        int c[] = {a == b, a != b, a < b, a <= b, a > b, a >= b, u < v, u <= v, u > v, u >= v};                           \
        for (int i = 0; i < 10; i++) printf("%d%d%d", c[i], c[i], c[i]);                                                  \
        printf("\n"); }
TY(32, int32_t, uint32_t, 32, int64_t, uint64_t, "%08x")
TY(64, int64_t, uint64_t, 64, __int128, unsigned __int128, "%016llx")
int main(void) {
    for (int i = 0; i < 34; i++) {
        int32_t a = (int32_t)E(i);
        for (int op = 30; op < 42; op++) printf("%08x\n", un_32(op, a));
        printf("%08x\n", (int32_t)E(i));
        for (int j = 0; j < 34; j++) row_32(a, (int32_t)E(j));
    }
    for (int i = 0; i < 34; i++) {
        int64_t a = E(i);
        for (int op = 30; op < 42; op++) printf("%016llx\n", (long long)un_64(op, a));
        printf("%016llx\n%016llx\n", (long long)(int32_t)a, (long long)(uint32_t)a);
        for (int j = 0; j < 34; j++) row_64(a, E(j));
    }
}
