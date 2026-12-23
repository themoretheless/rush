// The loops of kernels.py in C, without the checks: what clang -O3 is asked to compile
#include <stdint.h>
typedef int64_t i64;
#define R restrict
i64 c_sum_i64(const i64* a, i64 n) { i64 s = 0; for (i64 i = 0; i < n; i++) s += a[i]; return s; }
i64 c_sum_i32(const int* a, i64 n) { i64 s = 0; for (i64 i = 0; i < n; i++) s += a[i]; return s; }
i64 c_dot_i8(const int8_t* a, const int8_t* b, i64 n, i64 m) { i64 s = 0; for (i64 i = 0; i < n; i++) s += (i64)a[i] * b[i]; return s; }
void c_saxpy_f32(const float* R x, float* R y, i64 n, i64 m, float k) { for (i64 i = 0; i < n; i++) y[i] = y[i] + x[i] * k; }
void c_saxpy_f64(const double* R x, double* R y, i64 n, i64 m, double k) { for (i64 i = 0; i < n; i++) y[i] = y[i] + x[i] * k; }
void c_convert(const short* R a, float* R b, i64 n, float k) { for (i64 i = 0; i < n; i++) b[i] = (float)a[i] * k; }
i64 c_count_over(const int* a, i64 n, i64 t) { i64 s = 0; for (i64 i = 0; i < n; i++) if (a[i] > t) s++; return s; }
i64 c_least_most(const int* a, i64 n) { i64 l = INT64_MAX, h = INT64_MIN; for (i64 i = 0; i < n; i++) { if (a[i] < l) l = a[i]; if (a[i] > h) h = a[i]; } return h - l; }
void c_clamp(const uint8_t* R a, uint8_t* R b, i64 n, i64 lo, i64 hi) { for (i64 i = 0; i < n; i++) { i64 x = a[i]; if (x < lo) x = lo; if (x > hi) x = hi; b[i] = (uint8_t)x; } }
void c_prefix(const int* R a, i64* R b, i64 n) { i64 s = 0; for (i64 i = 0; i < n; i++) { s += a[i]; b[i] = s; } }
void c_reverse(const int* R a, int* R b, i64 n, i64 m) { for (i64 i = 0; i < n; i++) b[i] = a[n - 1 - i]; }
void c_matmul(const double* R a, const double* R b, double* R c, i64 n) { for (i64 i = 0; i < n; i++) for (i64 k = 0; k < n; k++) { double x = a[i * n + k]; for (i64 j = 0; j < n; j++) c[i * n + j] = __builtin_fma(x, b[k * n + j], c[i * n + j]); } }
void c_stencil(const float* R a, float* R b, i64 n, float k) { for (i64 i = 1; i < n - 1; i++) b[i] = (a[i - 1] + a[i] + a[i + 1]) * k; }
void c_histogram(const uint8_t* R a, i64* R h, i64 n) { for (i64 i = 0; i < n; i++) h[a[i]]++; }
i64 c_gather(const uint32_t* R a, const i64* R w, i64 n, i64 m) { i64 s = 0; for (i64 i = 0; i < n; i++) s += w[a[i]]; return s; }
i64 c_count_byte(const uint8_t* a, i64 n, i64 t) { i64 s = 0; for (i64 i = 0; i < n; i++) s += a[i] == t; return s; }
void c_blend(const uint8_t* R a, uint8_t* R b, i64 n, i64 k) { i64 k1 = k & 255, k2 = 256 - k1; for (i64 i = 0; i < n; i++) b[i] = (uint8_t)((a[i] * k1 + b[i] * k2 + 128) >> 8); }
struct P { double x, y, z, w; };
double c_structs(const struct P* a, i64 n) { double s = 0; for (i64 i = 0; i < n; i++) s += a[i].x * a[i].y + a[i].z; return s; }
i64 c_triangle(const int* a, i64 n) { i64 s = 0; for (i64 i = 0; i < n; i++) for (i64 j = 0; j <= i; j++) s += a[i * n + j]; return s; }
i64 c_find(const int* a, i64 n, i64 t) { for (i64 i = 0; i < n; i++) if (a[i] == t) return i; return -1; }
void c_interleave(const short* R a, const short* R b, short* R c, i64 n) { for (i64 i = 0; i < n; i++) { c[2 * i] = a[i]; c[2 * i + 1] = b[i]; } }
float c_sum_f32(const float* a, i64 n) {
    float s[8] = { 0 };
    for (i64 i = 0; i + 8 <= n; i += 8) for (int q = 0; q < 8; q++) s[q] += a[i + q];
    return ((s[0] + s[1]) + (s[2] + s[3])) + ((s[4] + s[5]) + (s[6] + s[7]));
}
