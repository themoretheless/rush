// Kernels for comparing generated code: each one is a function of its own, called from bench.c
#include <stdint.h>
#include <stddef.h>

typedef struct { double x, y, z; } Vec3;
typedef struct { double x, y, z, vx, vy, vz, mass; } Body;
typedef struct Node { struct Node *next; int64_t value; } Node;
typedef struct { uint64_t key; int64_t value; } Slot;
typedef struct { double cx, cy, cz, r2; } Sphere;

int64_t k_sum(const int64_t *a, int64_t n);
int64_t k_sum32(const int32_t *a, int64_t n);
double k_fsum(const double *a, int64_t n);
double k_dot(const double *a, const double *b, int64_t n);
float k_dotf(const float *a, const float *b, int64_t n);
void k_saxpy(double *restrict y, const double *restrict x, double a, int64_t n);
int64_t k_fib(int64_t n);
uint64_t k_gcd(uint64_t a, uint64_t b);
int64_t k_collatz(int64_t limit);
int64_t k_sieve(uint8_t *mark, int64_t n);
void k_matmul(double *restrict c, const double *restrict a, const double *restrict b, int64_t n);
int64_t k_search(const int64_t *a, int64_t n, const int64_t *keys, int64_t m);
uint32_t k_fnv(const uint8_t *p, int64_t n);
uint64_t k_hash8(const uint8_t *p, int64_t n);
int64_t k_probe(const Slot *t, uint64_t mask, const uint64_t *keys, int64_t n);
void k_insertion(int32_t *a, int64_t n);
int64_t k_atoi(const char *p, int64_t n);
int64_t k_itoa(char *out, const uint64_t *v, int64_t n);
int64_t k_list(const Node *p);
void k_prefix(int64_t *a, int64_t n);
void k_histogram(uint32_t *h, const uint8_t *p, int64_t n);
int64_t k_mandel(int64_t w, int64_t h, int64_t most);
void k_nbody(Body *b, int64_t n, double dt);
int64_t k_sphere(const Sphere *s, int64_t n, const Vec3 *from, const Vec3 *dir, double *t);
void k_frames(double *restrict out, const double *restrict in, int64_t n);
int64_t k_vm(const int32_t *code, int64_t *r);
int64_t k_live(const int64_t *a, int64_t n);
void k_quick(int64_t *a, int64_t lo, int64_t hi);
int64_t k_utf8(const uint8_t *p, int64_t n);
uint32_t k_crc(const uint32_t *t, const uint8_t *p, int64_t n);
void k_sha(uint32_t *state, const uint8_t *block);
int64_t k_lines(const uint8_t *p, int64_t n);
void k_mul128(uint64_t *restrict r, const uint64_t *a, int64_t n, uint64_t b);
int64_t k_queens(int64_t n, int64_t all, int64_t cols, int64_t d1, int64_t d2);

// Called by k_live and by nobody else; it does little and lives in another file
int64_t helper(int64_t x, int64_t i);
