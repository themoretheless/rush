#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "rush.h"

#define CHECK(expr) do { \
    if (!(expr)) { \
        fprintf(stderr, "gather_alias.c:%d: %s\n", __LINE__, #expr); \
        return 1; \
    } \
} while (0)

enum { RAW, SPANS, IDS, OUT, X, Y, BUFFERS };

static int64_t gather(RushAsmBuf *b, int64_t count) {
    return rush_io_gather8(&b[RAW], &b[SPANS], &b[IDS], 0, count,
                           &b[OUT], &b[X], &b[Y]);
}

static int check_gather(void) {
    // One allocation with adjacent views, including an unaligned i64 table.
    unsigned char data[58] = {42, [41] = 90};
    const int64_t table[] = {1, 0, 1};
    memcpy(data + 9, table, sizeof(table));
    RushAsmBuf b[BUFFERS] = {
        {data, 9, 1}, {data + 9, 3, 8}, {data + 33, 1, 8},
        {data + 41, 1, 1}, {data + 42, 1, 8}, {data + 50, 1, 8}
    };
    unsigned char before[sizeof(data)];
    memcpy(before, data, sizeof(data));

    // Every output/input and output/output pair, including byte/word views.
    for (int dst = OUT; dst <= Y; ++dst) {
        for (int src = RAW; src < dst; ++src) {
            RushAsmBuf saved = b[dst];
            size_t bytes = (size_t)(b[src].len * b[src].elem_size);
            for (int tail = 0; tail <= 1; ++tail) {
                b[dst].data = (unsigned char *)b[src].data + (tail ? bytes - 1 : 0);
                CHECK(gather(b, 1) == -22);
                CHECK(memcmp(before, data, sizeof(data)) == 0);
            }
            b[dst] = saved;
        }
        // A writable view must never overwrite a descriptor, including its own.
        for (int header = RAW; header <= Y; ++header) {
            RushAsmBuf saved = b[dst], snapshot[BUFFERS];
            b[dst].data = &b[header].elem_size;
            memcpy(snapshot, b, sizeof(b));
            CHECK(gather(b, 1) == -22);
            CHECK(memcmp(snapshot, b, sizeof(b)) == 0);
            CHECK(memcmp(before, data, sizeof(data)) == 0);
            b[dst] = saved;
        }
    }

    // Read-only aliases are valid. ids reads the zero prefix count.
    b[IDS].data = data + 17;
    CHECK(gather(b, 1) == 1 && data[41] == 42);
    int64_t x, y;
    memcpy(&x, data + 42, sizeof(x));
    memcpy(&y, data + 50, sizeof(y));
    CHECK(x == 0 && y == 1);

    b[IDS] = (RushAsmBuf){NULL, 0, 8};
    b[X] = (RushAsmBuf){data + 10, 0, 8};
    b[Y] = (RushAsmBuf){NULL, 0, 8};
    CHECK(gather(b, 0) == 0);
    CHECK(gather(b, 1) == -22);
    b[SPANS].len = INT64_MAX;
    CHECK(gather(b, 0) == -22);
    return 0;
}

static int check_concat(void) {
    unsigned char data[24] = {42, 43};
    int64_t n = 2;
    memcpy(data + 16, &n, sizeof(n));
    RushAsmBuf src = {data, 8, 1};
    RushAsmBuf dst = {data + 8, 8, 1};
    RushAsmBuf spans = {data + 16, 1, 8};
    unsigned char before[sizeof(data)];
    memcpy(before, data, sizeof(data));
    for (int i = 0; i <= 16; ++i) {
        if (i == 8) continue;
        dst.data = data + i;
        CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22);
        CHECK(memcmp(before, data, sizeof(data)) == 0);
    }
    dst.data = &spans.len;
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22 && spans.len == 1);
    dst.data = &dst.len;
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22 && dst.len == 8);
    dst.data = data + 8;
    CHECK(rush_io_concat8(&dst, 6, &src, &spans) == 8);
    CHECK(data[14] == 42 && data[15] == 43);
    CHECK(rush_io_concat8(&src, 0, &dst, &spans) == 2);

    RushAsmBuf empty = {data + 12, 0, 1};
    RushAsmBuf none = {NULL, 0, 8};
    CHECK(rush_io_concat8(&dst, 8, &empty, &none) == 8);
    CHECK(rush_io_concat8(&empty, 0, &dst, &none) == 0);
    CHECK(rush_io_concat8(&empty, 0, &empty, &none) == -22);
    CHECK(rush_io_concat8(&dst, 9, &empty, &none) == -22);

    // Invalid external descriptors must fail before the first access.
    RushAsmBuf invalid[] = {
        {NULL, 1, 1}, {data, -1, 1}, {data, 1, 8}, {data, 0, 8},
        {(void *)(INTPTR_MAX - 3), 8, 1},
        {(void *)(UINTPTR_MAX - 3), 8, 1}
    };
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); ++i) {
        CHECK(rush_io_concat8(&dst, 0, &invalid[i], &none) == -22);
        CHECK(rush_io_concat8(&invalid[i], 0, &src, &none) == -22);
    }
    spans.len = INT64_C(1) << 61;
    CHECK(rush_io_concat8(&dst, 0, &src, &spans) == -22);
    return 0;
}

int main(void) {
    CHECK(check_gather() == 0);
    CHECK(check_concat() == 0);
    puts("Gather and concat alias checks passed");
    return 0;
}
