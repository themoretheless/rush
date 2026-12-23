#include "kernels.h"

// ---- sums over arrays --------------------------------------------------------------------
int64_t k_sum(const int64_t *a, int64_t n) {
    int64_t s = 0;
    for (int64_t i = 0; i < n; i++) s += a[i];
    return s;
}

int64_t k_sum32(const int32_t *a, int64_t n) {
    int64_t s = 0;
    for (int64_t i = 0; i < n; i++) s += a[i];
    return s;
}

double k_fsum(const double *a, int64_t n) {
    double s = 0;
    for (int64_t i = 0; i < n; i++) s += a[i];
    return s;
}

double k_dot(const double *a, const double *b, int64_t n) {
    double s = 0;
    for (int64_t i = 0; i < n; i++) s += a[i] * b[i];
    return s;
}

float k_dotf(const float *a, const float *b, int64_t n) {
    float s = 0;
    for (int64_t i = 0; i < n; i++) s = __builtin_fmaf(a[i], b[i], s);
    return s;
}

void k_saxpy(double *restrict y, const double *restrict x, double a, int64_t n) {
    for (int64_t i = 0; i < n; i++) y[i] = __builtin_fma(a, x[i], y[i]);
}

void k_prefix(int64_t *a, int64_t n) {
    int64_t s = 0;
    for (int64_t i = 0; i < n; i++) {
        s += a[i];
        a[i] = s;
    }
}

void k_histogram(uint32_t *h, const uint8_t *p, int64_t n) {
    for (int64_t i = 0; i < n; i++) h[p[i]]++;
}

// ---- integers --------------------------------------------------------------------------------
int64_t k_fib(int64_t n) { return n < 2 ? n : k_fib(n - 1) + k_fib(n - 2); }

uint64_t k_gcd(uint64_t a, uint64_t b) {
    while (b != 0) {
        uint64_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

int64_t k_collatz(int64_t limit) {
    int64_t best = 0, at = 0;
    for (int64_t i = 1; i < limit; i++) {
        int64_t n = i, steps = 0;
        while (n != 1) {
            n = (n & 1) ? 3 * n + 1 : n >> 1;
            steps++;
        }
        if (steps > best) {
            best = steps;
            at = i;
        }
    }
    return at * 1000 + best;
}

int64_t k_sieve(uint8_t *mark, int64_t n) {
    for (int64_t i = 0; i < n; i++) mark[i] = 1;
    mark[0] = mark[1] = 0;
    for (int64_t i = 2; i * i < n; i++)
        if (mark[i])
            for (int64_t j = i * i; j < n; j += i) mark[j] = 0;
    int64_t c = 0;
    for (int64_t i = 0; i < n; i++) c += mark[i];
    return c;
}

int64_t k_queens(int64_t n, int64_t all, int64_t cols, int64_t d1, int64_t d2) {
    if (cols == all) return 1;
    int64_t found = 0, open = all & ~(cols | d1 | d2);
    while (open) {
        int64_t bit = open & -open;
        open ^= bit;
        found += k_queens(n, all, cols | bit, (d1 | bit) << 1, (d2 | bit) >> 1);
    }
    return found;
}

#ifndef TRANSLATE       // written by hand in hand.rir: products of 128 bits
void k_mul128(uint64_t *restrict r, const uint64_t *a, int64_t n, uint64_t b) {
    uint64_t carry = 0;
    for (int64_t i = 0; i < n; i++) {
        unsigned __int128 t = (unsigned __int128)a[i] * b + carry;
        r[i] = (uint64_t)t;
        carry = (uint64_t)(t >> 64);
    }
    r[n] = carry;
}
#endif

// ---- matrices -----------------------------------------------------------------------------------
void k_matmul(double *restrict c, const double *restrict a, const double *restrict b, int64_t n) {
    for (int64_t i = 0; i < n; i++)
        for (int64_t k = 0; k < n; k++) {
            double x = a[i * n + k];
            for (int64_t j = 0; j < n; j++) c[i * n + j] = __builtin_fma(x, b[k * n + j], c[i * n + j]);
        }
}

// ---- searching --------------------------------------------------------------------------------------
int64_t k_search(const int64_t *a, int64_t n, const int64_t *keys, int64_t m) {
    int64_t sum = 0;
    for (int64_t i = 0; i < m; i++) {
        int64_t lo = 0, hi = n, key = keys[i];
        while (lo < hi) {
            int64_t mid = lo + ((hi - lo) >> 1);
            if (a[mid] < key) lo = mid + 1;
            else hi = mid;
        }
        sum += lo;
    }
    return sum;
}

int64_t k_probe(const Slot *t, uint64_t mask, const uint64_t *keys, int64_t n) {
    int64_t sum = 0;
    for (int64_t i = 0; i < n; i++) {
        uint64_t k = keys[i];
        uint64_t h = (k * 0x9E3779B97F4A7C15ull) >> 20 & mask;
        while (t[h].key != 0) {
            if (t[h].key == k) {
                sum += t[h].value;
                break;
            }
            h = (h + 1) & mask;
        }
    }
    return sum;
}

int64_t k_list(const Node *p) {
    int64_t s = 0;
    while (p) {
        s += p->value;
        p = p->next;
    }
    return s;
}

// ---- bytes ----------------------------------------------------------------------------------------------
uint32_t k_fnv(const uint8_t *p, int64_t n) {
    uint32_t h = 2166136261u;
    for (int64_t i = 0; i < n; i++) h = (h ^ p[i]) * 16777619u;
    return h;
}

#ifndef TRANSLATE
static uint64_t mix(uint64_t a, uint64_t b) {
    unsigned __int128 t = (unsigned __int128)a * b;
    return (uint64_t)t ^ (uint64_t)(t >> 64);
}

uint64_t k_hash8(const uint8_t *p, int64_t n) {
    uint64_t h = 0x243F6A8885A308D3ull ^ (uint64_t)n;
    while (n >= 16) {
        uint64_t a = *(const uint64_t *)p, b = *(const uint64_t *)(p + 8);
        h = mix(a ^ 0x13198A2E03707344ull, b ^ h);
        p += 16;
        n -= 16;
    }
    uint64_t a = 0, b = 0;
    if (n >= 8) {
        a = *(const uint64_t *)p;
        b = *(const uint64_t *)(p + n - 8);
    } else if (n >= 4) {
        a = *(const uint32_t *)p;
        b = *(const uint32_t *)(p + n - 4);
    } else if (n > 0) {
        a = p[0] | (uint64_t)p[n >> 1] << 8 | (uint64_t)p[n - 1] << 16;
    }
    return mix(a ^ 0xA4093822299F31D0ull, b ^ h);
}
#endif

int64_t k_atoi(const char *p, int64_t n) {
    int64_t sum = 0, i = 0;
    while (i < n) {
        int64_t neg = 0, x = 0;
        while (i < n && p[i] == ' ') i++;
        if (i < n && p[i] == '-') {
            neg = 1;
            i++;
        }
        while (i < n && p[i] >= '0' && p[i] <= '9') {
            x = x * 10 + (p[i] - '0');
            i++;
        }
        sum += neg ? -x : x;
        i++;
    }
    return sum;
}

int64_t k_itoa(char *out, const uint64_t *v, int64_t n) {
    char *p = out;
    for (int64_t i = 0; i < n; i++) {
        char buf[24];
        int64_t k = 24;
        uint64_t x = v[i];
        do {
            buf[--k] = (char)('0' + x % 10);
            x /= 10;
        } while (x);
        while (k < 24) *p++ = buf[k++];
        *p++ = '\n';
    }
    return p - out;
}

int64_t k_utf8(const uint8_t *p, int64_t n) {
    int64_t i = 0, sum = 0;
    while (i < n) {
        uint32_t c = p[i];
        if (c < 0x80) {
            sum += c;
            i += 1;
        } else if (c < 0xE0) {
            if (i + 1 >= n || (p[i + 1] & 0xC0) != 0x80) return -1;
            sum += (c & 31) << 6 | (p[i + 1] & 63);
            i += 2;
        } else if (c < 0xF0) {
            if (i + 2 >= n || (p[i + 1] & 0xC0) != 0x80 || (p[i + 2] & 0xC0) != 0x80) return -1;
            sum += (c & 15) << 12 | (p[i + 1] & 63) << 6 | (p[i + 2] & 63);
            i += 3;
        } else {
            if (i + 3 >= n || (p[i + 1] & 0xC0) != 0x80 || (p[i + 2] & 0xC0) != 0x80 || (p[i + 3] & 0xC0) != 0x80) return -1;
            sum += (c & 7) << 18 | (p[i + 1] & 63) << 12 | (p[i + 2] & 63) << 6 | (p[i + 3] & 63);
            i += 4;
        }
    }
    return sum;
}

uint32_t k_crc(const uint32_t *t, const uint8_t *p, int64_t n) {
    uint32_t c = 0xFFFFFFFFu;
    for (int64_t i = 0; i < n; i++) c = t[(c ^ p[i]) & 255] ^ (c >> 8);
    return ~c;
}

int64_t k_lines(const uint8_t *p, int64_t n) {
    int64_t lines = 0, words = 0;
    int in = 0;
    for (int64_t i = 0; i < n; i++) {
        uint8_t c = p[i];
        lines += c == '\n';
        if (c == ' ' || c == '\n' || c == '\t') in = 0;
        else if (!in) {
            in = 1;
            words++;
        }
    }
    return lines * 1000000 + words;
}

static uint32_t ror(uint32_t x, int n) { return x >> n | x << (32 - n); }
static const uint32_t K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

void k_sha(uint32_t *state, const uint8_t *block) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) w[i] = __builtin_bswap32(((const uint32_t *)block)[i]);
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ w[i - 15] >> 3;
        uint32_t s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ w[i - 2] >> 10;
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t t1 = h + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
        uint32_t t2 = (ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d; state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

// ---- sorting ------------------------------------------------------------------------------------------------
void k_insertion(int32_t *a, int64_t n) {
    for (int64_t i = 1; i < n; i++) {
        int32_t x = a[i];
        int64_t j = i;
        while (j > 0 && a[j - 1] > x) {
            a[j] = a[j - 1];
            j--;
        }
        a[j] = x;
    }
}

void k_quick(int64_t *a, int64_t lo, int64_t hi) {
    while (lo < hi) {
        int64_t p = a[lo + ((hi - lo) >> 1)], i = lo, j = hi;
        while (i <= j) {
            while (a[i] < p) i++;
            while (a[j] > p) j--;
            if (i <= j) {
                int64_t t = a[i];
                a[i] = a[j];
                a[j] = t;
                i++;
                j--;
            }
        }
        if (j - lo < hi - i) {
            k_quick(a, lo, j);
            lo = i;
        } else {
            k_quick(a, i, hi);
            hi = j;
        }
    }
}

// ---- floating point -----------------------------------------------------------------------------------------------
int64_t k_mandel(int64_t w, int64_t h, int64_t most) {
    int64_t total = 0;
    for (int64_t py = 0; py < h; py++)
        for (int64_t px = 0; px < w; px++) {
            double cx = (double)px / (double)w * 3.0 - 2.0, cy = (double)py / (double)h * 2.0 - 1.0;
            double x = 0, y = 0;
            int64_t i = 0;
            while (i < most) {
                double xx = x * x, yy = y * y;
                if (xx + yy > 4.0) break;
                y = 2.0 * x * y + cy;
                x = xx - yy + cx;
                i++;
            }
            total += i;
        }
    return total;
}

void k_nbody(Body *b, int64_t n, double dt) {
    for (int64_t i = 0; i < n; i++) {
        for (int64_t j = i + 1; j < n; j++) {
            double dx = b[i].x - b[j].x, dy = b[i].y - b[j].y, dz = b[i].z - b[j].z;
            double d2 = dx * dx + dy * dy + dz * dz;
            double mag = dt / (d2 * __builtin_sqrt(d2));
            b[i].vx -= dx * b[j].mass * mag;
            b[i].vy -= dy * b[j].mass * mag;
            b[i].vz -= dz * b[j].mass * mag;
            b[j].vx += dx * b[i].mass * mag;
            b[j].vy += dy * b[i].mass * mag;
            b[j].vz += dz * b[i].mass * mag;
        }
    }
    for (int64_t i = 0; i < n; i++) {
        b[i].x += dt * b[i].vx;
        b[i].y += dt * b[i].vy;
        b[i].z += dt * b[i].vz;
    }
}

int64_t k_sphere(const Sphere *s, int64_t n, const Vec3 *from, const Vec3 *dir, double *t) {
    double near = 1e30;
    int64_t hit = -1;
    for (int64_t i = 0; i < n; i++) {
        double ox = s[i].cx - from->x, oy = s[i].cy - from->y, oz = s[i].cz - from->z;
        double b = ox * dir->x + oy * dir->y + oz * dir->z;
        double c = ox * ox + oy * oy + oz * oz - s[i].r2;
        double disc = b * b - c;
        if (disc < 0) continue;
        double q = __builtin_sqrt(disc), t0 = b - q, t1 = b + q;
        double at = t0 > 1e-4 ? t0 : t1;
        if (at > 1e-4 && at < near) {
            near = at;
            hit = i;
        }
    }
    *t = near;
    return hit;
}

// Many values alive at once: products of 3 by 4 matrices
void k_frames(double *restrict out, const double *restrict in, int64_t n) {
    double a = 1, b = 0, c = 0, d = 0, e = 0, f = 1, g = 0, h = 0, k = 0, l = 0, m = 1, o = 0;
    for (int64_t i = 0; i < n; i++) {
        const double *p = in + 12 * i;
        double a2 = a * p[0] + b * p[4] + c * p[8], b2 = a * p[1] + b * p[5] + c * p[9], c2 = a * p[2] + b * p[6] + c * p[10], d2 = a * p[3] + b * p[7] + c * p[11] + d;
        double e2 = e * p[0] + f * p[4] + g * p[8], f2 = e * p[1] + f * p[5] + g * p[9], g2 = e * p[2] + f * p[6] + g * p[10], h2 = e * p[3] + f * p[7] + g * p[11] + h;
        double k2 = k * p[0] + l * p[4] + m * p[8], l2 = k * p[1] + l * p[5] + m * p[9], m2 = k * p[2] + l * p[6] + m * p[10], o2 = k * p[3] + l * p[7] + m * p[11] + o;
        a = a2; b = b2; c = c2; d = d2; e = e2; f = f2; g = g2; h = h2; k = k2; l = l2; m = m2; o = o2;
    }
    out[0] = a; out[1] = b; out[2] = c; out[3] = d; out[4] = e; out[5] = f; out[6] = g; out[7] = h; out[8] = k; out[9] = l; out[10] = m; out[11] = o;
}

// ---- control ---------------------------------------------------------------------------------------------------------------
// op, d, a, b in four numbers
int64_t k_vm(const int32_t *code, int64_t *r) {
    int64_t pc = 0, steps = 0;
    for (;;) {
        const int32_t *i = code + 4 * pc;
        pc++;
        steps++;
        switch (i[0]) {
        case 0: r[i[1]] = i[2]; break;
        case 1: r[i[1]] = r[i[2]]; break;
        case 2: r[i[1]] = r[i[2]] + r[i[3]]; break;
        case 3: r[i[1]] = r[i[2]] - r[i[3]]; break;
        case 4: r[i[1]] = r[i[2]] * r[i[3]]; break;
        case 5: r[i[1]] = r[i[2]] + i[3]; break;
        case 6: r[i[1]] = r[i[2]] ^ r[i[3]]; break;
        case 7: r[i[1]] = r[i[2]] >> (i[3] & 63); break;
        case 8: if (r[i[1]] < r[i[2]]) pc = i[3]; break;
        case 9: if (r[i[1]] != 0) pc = i[3]; break;
        case 10: pc = i[3]; break;
        case 11: r[i[1]] = r[i[2]] & r[i[3]]; break;
        default: return steps;
        }
    }
}

int64_t k_live(const int64_t *a, int64_t n) {
    int64_t s = 0, t = 1, u = 2, v = 3, w = 4, x = 5;
    for (int64_t i = 0; i < n; i++) {
        int64_t y = helper(a[i], i);
        s += y; t ^= s; u += t; v -= u; w += v ^ y; x += w;
    }
    return s ^ t ^ u ^ v ^ w ^ x;
}
