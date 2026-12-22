// Run the same packed-buffer contract against both static libraries.
#define _DARWIN_C_SOURCE
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "rush.h"

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "packed.c:%d failed %s\n", __LINE__, #expr); \
    exit(1); \
} } while (0)

static RushAsmBuf bytes(void *ptr, int64_t n) {
    return (RushAsmBuf){ptr, n, 1};
}
static RushAsmBuf words(void *ptr, int64_t n) {
    return (RushAsmBuf){ptr, n, 8};
}

static void check_text(void) {
    unsigned char text[] = "x\tA\rBC\v1234567 12345678\f\0Q";
    unsigned char target[] = "bc";
    int64_t keys[4] = {0};
    RushAsmBuf b = bytes(text, sizeof text - 1), t = bytes(target, 2), out = words(keys, 4);
    CHECK(rush_io_token8(&b, 1, b.len - 1, &t) == 1);
    CHECK(rush_io_token8(&b, 1, 4, &t) == 0);
    CHECK(rush_io_token8(&b, -1, 0, &t) == -22);
    CHECK(rush_io_token8(&b, b.len, 0, &t) == 0);
    CHECK(rush_io_token8(&b, 1, INT64_MAX, &t) == -22);
    t.len = 0;
    CHECK(rush_io_token8(&b, 0, b.len, &t) == -22);
    t.len = 2;
    CHECK(rush_io_words8(&b, 1, b.len - 1, &out) == 4);
    CHECK(keys[0] == 0x161 && keys[1] == 0x16263);
    CHECK(keys[2] == 0x0131323334353637 && keys[3] == 0x10071);
    CHECK(rush_io_words8(&b, 0, b.len, &out) == -22);
    CHECK(rush_io_words8(&b, b.len, 1, &out) == -22);
    text[0] = 0xff;
    CHECK(rush_io_token8(&b, 0, b.len, &t) == -1);
    CHECK(rush_io_words8(&b, 0, b.len, &out) == -1);
    text[0] = 'x';
    text[7] = 0xff;
    CHECK(rush_io_token8(&b, 0, b.len, &t) == 1);
}

static void check_ramp(void) {
    int64_t data[7] = {42, 0, 0, 0, 0, 0, 43};
    RushAsmBuf out = words(data, 7);
    CHECK(rush_io_ramp64(&out, 1, 5, INT64_MAX, 1, 0) == 5);
    CHECK(data[1] == INT64_MAX && data[2] == INT64_MIN && data[5] == INT64_MIN + 3);
    CHECK(rush_io_ramp64(&out, 1, 5, 7, -3, 2) == 5);
    CHECK(data[0] == 42 && data[6] == 43);
    for (int i = 1; i < 6; ++i) CHECK(data[i] == (i % 2 ? 7 : 4));
    CHECK(rush_io_ramp64(&out, 1, 5, 7, -3, -1) == -22);
    CHECK(rush_io_ramp64(&out, 7, 0, 7, -3, 1) == 0);
    CHECK(rush_io_ramp64(&out, INT64_MIN, 0, 7, -3, 1) == -22);
    CHECK(rush_io_ramp64(&out, 7, -1, 7, -3, 1) == -22);
    CHECK(rush_io_ramp64(NULL, 0, 0, 0, 0, 0) == -22);
}

static int64_t span(int64_t pos, int64_t size) {
    return (pos << 32) | size;
}

static void check_tables(void) {
    unsigned char text[] = "pABcde", output[9] = {0};
    int64_t table[] = {span(17, 2), 1, span(0, 1), span(1, 2), span(0, 0),
                       span(3, 1), span(4, 2)};
    int64_t rows[] = {-1, 18, 17}, offsets[5] = {0}, lengths[5] = {0};
    RushAsmBuf src = bytes(text, 6), dst = bytes(output, 8), spans = words(table, 7);
    RushAsmBuf ids = words(rows, 3), x = words(offsets, 5), y = words(lengths, 5);
    CHECK(rush_io_gather8(&src, &spans, &ids, 1, 2, &dst, &x, &y) == 6);
    CHECK(memcmp(output, "pcdeAB", 6) == 0);
    CHECK(memcmp(offsets, ((int64_t[]){0, 1, 2, 4, 6}), sizeof offsets) == 0);
    CHECK(memcmp(lengths, ((int64_t[]){1, 1, 2, 2, 0}), sizeof lengths) == 0);
    CHECK(rush_io_gather8(&src, &spans, &ids, 3, 0, &dst, &x, &y) == 1);
    CHECK(rush_io_gather8(&src, &spans, &ids, 1, 2, &dst, &x, &x) == -22);
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, &y) == -22);
    CHECK(rush_io_gather8(&src, &spans, &ids, 2, 2, &dst, &x, &y) == -22);
    output[0] = 0;
    y.len = 4;
    CHECK(rush_io_gather8(&src, &spans, &ids, 1, 2, &dst, &x, &y) == -22);
    CHECK(output[0] == 0);
    y.len = 5;
    table[0] = 0;
    CHECK(rush_io_gather8(&src, &spans, &ids, 1, 2, &dst, &x, &y) == -22);
    table[0] = 2;
    table[1] = -1;
    CHECK(rush_io_gather8(&src, &spans, &ids, 1, 2, &dst, &x, &y) == -22);
    spans = words(table + 2, 5);
    CHECK(rush_io_concat8(&dst, 2, &src, &spans) == 8);
    CHECK(memcmp(output + 2, text, 6) == 0);
    CHECK(rush_io_concat8(&dst, 3, &src, &spans) == -22);
    CHECK(rush_io_concat8(&dst, -1, &src, &spans) == -22);
    CHECK(rush_io_concat8(&dst, 0, &dst, &spans) == -22);
    table[3] = -1;
    memset(output, 0, sizeof output);
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22);
    CHECK(output[0] == 'p' && output[1] == 0);
}

static int64_t record_oracle(const unsigned char *data, size_t n, unsigned char sep,
                             const RushAsmStr *key) {
    int64_t count = 0;
    for (size_t start = 0; start < n;) {
        size_t end = start;
        while (end < n && data[end] != sep) ++end;
        for (size_t pos = start; key->len <= end - pos; ++pos) {
            if (!key->len || !memcmp(data + pos, key->bytes, key->len)) {
                ++count;
                break;
            }
        }
        start = end + 1;
    }
    return count;
}

// Each payload has a writable page between two inaccessible pages.
// Keep the input tables, output tables and needle independently guarded.
enum { SOURCE, TARGET, KEY, TABLE, ROWS, OFFSETS, LENGTHS, PAGES };
typedef struct {
    unsigned char *mapping;
    size_t page;
    int at_end;
} Guards;

static void *edge(Guards g, size_t index, size_t n) {
    CHECK(index < PAGES && n <= g.page);
    return g.mapping + (2 * index + 1) * g.page + (g.at_end ? g.page - n : 0);
}

static void check_guarded_ramp(Guards g, size_t n, size_t off) {
    if (n + off > g.page / 8) return;
    int64_t *data = edge(g, TARGET, (n + off) * 8);
    RushAsmBuf out = words(data, n + off);
    const int64_t period = off == 0 ? 0 : (int64_t)off;
    if (off) data[off - 1] = 13;
    CHECK(rush_io_ramp64(&out, off, n, INT64_MAX - 2, 3, period) == (int64_t)n);
    for (size_t i = 0; i < n; ++i) {
        uint64_t k = period ? i % (size_t)period : i;
        CHECK((uint64_t)data[off + i] == (uint64_t)INT64_MAX - 2 + 3 * k);
    }
    CHECK(rush_io_ramp64(&out, off, n + 1, 0, 0, 0) == -22);
    if (off) CHECK(data[off - 1] == 13);
    if (n) CHECK(data[off] == INT64_MAX - 2);
}

static void check_guarded_text(Guards g, size_t n, size_t off) {
    unsigned char *base = edge(g, SOURCE, off + n), *data = base + off;
    unsigned char *needle = edge(g, KEY, n ? n : 1);
    RushAsmBuf src = bytes(base, off + n), key = bytes(needle, n ? n : 1);
    memset(base, 0xff, off);
    memset(data, 'A', n);
    memset(needle, 'a', key.len);
    CHECK(rush_io_token8(&src, off, n, &key) == (n != 0));
    CHECK(rush_io_token8(&src, off, n + 1, &key) == -22);
    needle[key.len - 1] = 'b';
    CHECK(rush_io_token8(&src, off, n, &key) == 0);
    needle[0] = 'z';
    CHECK(rush_io_token8(&src, off, n, &key) == 0);

    // One seven-byte word per block, plus a possible final short word.
    // The lower-case packed key has a leading marker byte, even for NUL.
    const unsigned char pattern[] = "AbC\0DEf\t";
    const uint64_t full = UINT64_C(0x0161626300646566);
    const size_t count = (n + 7) / 8;
    int64_t *keys = edge(g, TARGET, count * 8);
    RushAsmBuf out = words(keys, count);
    for (size_t i = 0; i < n; ++i) data[i] = pattern[i % 8];
    CHECK(rush_io_words8(&src, off, n, &out) == (int64_t)count);
    for (size_t i = 0; i < count; ++i) {
        size_t remaining = n - 8 * i;
        size_t shift = remaining < 7 ? 8 * (7 - remaining) : 0;
        CHECK((uint64_t)keys[i] == (full >> shift));
    }
    CHECK(rush_io_words8(&src, off, n + 1, &out) == -22);
    if (!n) return;
    RushAsmBuf short_out = words(edge(g, TARGET, (count - 1) * 8), count - 1);
    CHECK(rush_io_words8(&src, off, n, &short_out) == -22);
    data[n - 1] = 0xff;
    CHECK(rush_io_token8(&src, off, n, &key) == -1);
    CHECK(rush_io_words8(&src, off, n, &out) == -1);
}

static void check_guarded_copy(Guards g, size_t n, size_t off) {
    unsigned char *base = edge(g, SOURCE, n + off), *data = base + off;
    unsigned char *out = edge(g, TARGET, n + off);
    for (size_t i = 0; i < n; ++i) data[i] = (unsigned char)(i * 73 + 19);
    memset(out, 0xab, n + off);
    RushAsmBuf src = bytes(base, n + off), dst = bytes(out, n + off);
    int64_t *field = edge(g, TABLE, 8);
    *field = span(off, n);
    RushAsmBuf spans = words(field, 1);
    CHECK(rush_io_concat8(&dst, off, &src, &spans) == dst.len);
    CHECK(memcmp(data, out + off, n) == 0);
    if (off) CHECK(out[off - 1] == 0xab);
    CHECK(rush_io_concat8(&dst, off + 1, &src, &spans) == -22);

    int64_t *table = edge(g, TABLE, 24), *rows = edge(g, ROWS, 8 * (off + 1));
    int64_t *offset = edge(g, OFFSETS, 8), *length = edge(g, LENGTHS, 8);
    table[0] = 1;
    table[1] = 0;
    table[2] = span(off, n);
    rows[off] = 0;
    spans = words(table, 3);
    RushAsmBuf ids = words(rows, off + 1), x = words(offset, 1), y = words(length, 1);
    out = edge(g, TARGET, n);
    dst = bytes(out, n);
    memset(out, 0xab, n);
    *offset = *length = -1;
    CHECK(rush_io_gather8(&src, &spans, &ids, off, 1, &dst, &x, &y) == (int64_t)n);
    CHECK(*offset == 0 && *length == (int64_t)n && memcmp(data, out, n) == 0);
    *offset = *length = -1;
    CHECK(rush_io_gather8(&src, &spans, &ids, off + 1, 1, &dst, &x, &y) == -22);
    table[2] = span(off, n + 1);
    CHECK(rush_io_gather8(&src, &spans, &ids, off, 1, &dst, &x, &y) == -22);
    CHECK(*offset == -1 && *length == -1);
}

static void check_guarded_records(Guards g, size_t n) {
    unsigned char *data = edge(g, SOURCE, n);
    RushAsmBuf src = bytes(data, n);
    for (size_t i = 0; i < n; ++i) {
        size_t pos = (g.at_end ? g.page - n : 0) + i;
        data[i] = (pos % 21 < 2) ? 0 : (unsigned char)('a' + pos % 5);
    }
    for (size_t m = 0; m <= 32; ++m) {
        // Keep the public uint64_t header aligned. For multiples of 8
        // the last needle byte is immediately adjacent to the guard.
        size_t padded = (m + 7) & ~(size_t)7;
        RushAsmStr *key = edge(g, KEY, sizeof *key + padded);
        key->len = m;
        for (size_t i = 0; i < m; ++i) key->bytes[i] = (unsigned char)('a' + i % 5);
        CHECK(rush_asm_u8_count_records(&src, INT64_MAX, 256, key) ==
              record_oracle(data, n, 0, key));
        if (m) key->bytes[m / 2] = 0;
        CHECK(rush_asm_u8_count_records(&src, (int64_t)n - 1, -256, key) ==
              record_oracle(data, n ? n - 1 : 0, 0, key));
    }
    RushAsmStr *oversize = edge(g, KEY, sizeof *oversize);
    oversize->len = n + 1;
    CHECK(rush_asm_u8_count_records(&src, n, 0, oversize) == 0);
}

// The payload of an invalid descriptor is inaccessible. Validation must
// finish before the first load or store, even for a non-empty request.
static void check_guarded_errors(Guards g) {
    RushAsmBuf malformed[][2] = {
        {words(g.mapping, 1), bytes(g.mapping, 1)},
        {bytes(g.mapping, -1), words(g.mapping, -1)},
        {bytes(g.mapping, INT64_MAX), words(g.mapping, INT64_MAX)},
        {bytes(NULL, 1), words(NULL, 1)}
    };
    unsigned char data = 'a';
    int64_t table[] = {1, 0, 1}, row = 0, offset = -1, len = -1;
    RushAsmBuf src = bytes(&data, 1), dst = bytes(edge(g, TARGET, 1), 1);
    RushAsmBuf spans = words(table, 3), ids = words(&row, 1);
    RushAsmBuf x = words(&offset, 1), y = words(&len, 1);
    RushAsmStr *key = edge(g, KEY, sizeof *key);
    key->len = 0;
    CHECK(rush_asm_u8_count_records(&src, 1, 0, key) == 1);
    unsigned char *out = dst.data;
    *out = 0xab;
    for (size_t i = 0; i < sizeof malformed / sizeof *malformed; ++i) {
        RushAsmBuf *bad_byte = &malformed[i][0], *bad_word = &malformed[i][1];
        CHECK(rush_io_token8(bad_byte, 0, 1, &src) == -22);
        CHECK(rush_io_token8(&src, 0, 1, bad_byte) == -22);
        CHECK(rush_io_words8(bad_byte, 0, 1, &x) == -22);
        CHECK(rush_io_words8(&src, 0, 1, bad_word) == -22);
        CHECK(rush_io_ramp64(bad_word, 0, 1, 0, 1, 0) == -22);
        CHECK(rush_io_concat8(&dst, 0, &src, bad_word) == -22);
        CHECK(rush_io_gather8(&src, &spans, bad_word, 0, 1, &dst, &x, &y) == -22);
        CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, bad_word) == -22);
        CHECK(offset == -1 && len == -1 && *out == 0xab);
        CHECK(rush_asm_u8_count_records(bad_byte, 1, 0, key) == 0);
    }
    CHECK(rush_asm_u8_count_records(&src, 1, 0, NULL) == 0);
    CHECK(rush_asm_u8_count_records(NULL, 1, 0, NULL) == 0);
}

static void check_pages(void) {
    const long page_size = sysconf(_SC_PAGESIZE);
    CHECK(page_size >= 4096);
    const size_t page = (size_t)page_size, total = (2 * PAGES + 1) * page;
    unsigned char *map = mmap(NULL, total, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    CHECK(map != MAP_FAILED);
    for (size_t i = 0; i < PAGES; ++i)
        CHECK(mprotect(map + (2 * i + 1) * page, page, PROT_READ | PROT_WRITE) == 0);

    const size_t extra[] = {511, 512, 513, 1023, 1024, 1025, 2047, 2048, 2049,
                            page / 8 - 1, page / 8, page - 1, page};
    const size_t offsets[] = {0, 1, 7, 15};
    for (int side = 0; side < 2; ++side) {
        Guards g = {map, page, side};
        check_guarded_errors(g);
        for (size_t i = 0; i < 258 + sizeof extra / sizeof *extra; ++i) {
            size_t n = i < 258 ? i : extra[i - 258];
            check_guarded_records(g, n);
            for (size_t j = 0; j < sizeof offsets / sizeof *offsets; ++j) {
                size_t off = offsets[j];
                if (off > page - n) continue;
                check_guarded_ramp(g, n, off);
                check_guarded_text(g, n, off);
                check_guarded_copy(g, n, off);
            }
        }
    }
    CHECK(munmap(map, total) == 0);
}

// Validate malformed external descriptors before accessing their data.
static void check_malformed(void) {
    int64_t table[] = {1, 0, 2}, id = 0, offset = 0, len = 0;
    unsigned char data[32] = {1, 2};
    RushAsmBuf src = bytes(data, 8), dst = bytes(data + 1, 8), spans = words(table, 3);
    RushAsmBuf ids = words(&id, 1), x = words(&offset, 1), y = words(&len, 1);
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, &y) == -22);
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22);
    dst = bytes(data + 8, 8);
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, &y) == 2);
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, NULL) == -22);
    x.data = data;
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, &y) == -22);
    x.data = &offset;
    dst.data = &src;
    CHECK(rush_io_gather8(&src, &spans, &ids, 0, 1, &dst, &x, &y) == -22);
    dst.data = table;
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22);
    CHECK(rush_io_ramp64(&src, 0, 1, 0, 0, 0) == -22);
    x.len = INT64_MAX;
    CHECK(rush_io_ramp64(&x, 0, 1, 0, 0, 0) == -22);
    src.len = -1;
    CHECK(rush_io_token8(&src, 0, 1, &dst) == -22);
    src = bytes(NULL, 1);
    CHECK(rush_io_words8(&src, 0, 1, &x) == -22);
    src = bytes(NULL, 0);
    x = words(NULL, 0);
    CHECK(rush_io_words8(&src, 0, 0, &x) == 0);
}

int main(void) {
    check_text();
    check_ramp();
    check_tables();
    check_pages();
    check_malformed();
    puts("Packed C ABI passed (ramp, token, words, concat, gather, records, guard pages)");
    return 0;
}
