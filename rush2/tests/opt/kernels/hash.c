// Hashes of bytes: one byte at a time, eight bytes at a time, a table of 256 words
#include "kernel.h"

static KEEP uint64_t fnv(const uint8_t *s, int64_t n) {
    uint64_t h = 14695981039346656037u;
    for (int64_t i = 0; i < n; i++) h = (h ^ s[i]) * 1099511628211u;
    return h;
}

static uint64_t rotate(uint64_t x, int r) { return (x << r) | (x >> (64 - r)); }

static KEEP uint64_t mix(const uint64_t *p, int64_t n) {
    uint64_t h = 0x9E3779B97F4A7C15u;
    for (int64_t i = 0; i < n; i++) {
        uint64_t k = p[i] * 0xC2B2AE3D27D4EB4Fu;
        k = rotate(k, 31) * 0x9E3779B185EBCA87u;
        h = rotate(h ^ k, 27) * 0x9E3779B185EBCA87u + 0x85EBCA77C2B2AE63u;
    }
    h ^= h >> 33;
    h *= 0xC2B2AE3D27D4EB4Fu;
    h ^= h >> 29;
    return h;
}

static uint32_t table[256];

static KEEP void make_table(void) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) c = c & 1 ? (c >> 1) ^ 0xEDB88320u : c >> 1;
        table[i] = c;
    }
}

static KEEP uint32_t crc(const uint8_t *s, int64_t n) {
    uint32_t c = 0xFFFFFFFFu;
    for (int64_t i = 0; i < n; i++) c = table[(c ^ s[i]) & 255] ^ (c >> 8);
    return ~c;
}

int main(void) {
    static uint8_t s[256];
    for (int i = 0; i < 256; i++) s[i] = (uint8_t)(i * 37 + 11);
    make_table();
    rt_test_print((int64_t)fnv(s, 256));
    rt_test_print((int64_t)mix((const uint64_t *)s, 32));
    rt_test_print(crc(s, 256));
    return 0;
}
