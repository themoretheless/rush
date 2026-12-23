// Hash table with open addressing: insert, look up, grow
#include "kernel.h"

struct table { int64_t *keys, *values; int64_t mask, n; };

static uint64_t scramble(int64_t k) {
    uint64_t x = (uint64_t)k * 0x9E3779B97F4A7C15u;
    return x ^ (x >> 32);
}

static KEEP int64_t get(const struct table *t, int64_t key) {
    const int64_t *keys = t->keys;
    uint64_t mask = (uint64_t)t->mask, i = scramble(key) & mask;
    while (keys[i] != 0) {
        if (keys[i] == key) return t->values[i];
        i = (i + 1) & mask;
    }
    return -1;
}

static void put(struct table *t, int64_t key, int64_t value) {
    int64_t *keys = t->keys, *values = t->values;
    uint64_t mask = (uint64_t)t->mask, i = scramble(key) & mask;
    while (keys[i] != 0 && keys[i] != key) i = (i + 1) & mask;
    if (keys[i] == 0) t->n++;
    keys[i] = key;
    values[i] = value;
}

static KEEP void init(struct table *t, int64_t size) {
    int64_t *keys = rt_test_alloc(size * 8);
    for (int64_t i = 0; i < size; i++) keys[i] = 0;
    t->keys = keys;
    t->values = rt_test_alloc(size * 8);
    t->mask = size - 1;
    t->n = 0;
}

static KEEP void grow(struct table *t) {
    struct table b;
    init(&b, (t->mask + 1) * 2);
    const int64_t *keys = t->keys, *values = t->values;
    int64_t last = t->mask;
    for (int64_t i = 0; i <= last; i++)
        if (keys[i]) put(&b, keys[i], values[i]);
    *t = b;
}

static KEEP void insert(struct table *t, int64_t key, int64_t value) {
    if ((t->n + 1) * 4 > (t->mask + 1) * 3) grow(t);
    put(t, key, value);
}

int main(void) {
    struct table t;
    init(&t, 16);
    for (int64_t i = 1; i <= 300; i++) insert(&t, i * i % 1009 + 1, i);
    int64_t s = 0;
    for (int64_t i = 1; i <= 1100; i++) s = join(s, 3, get(&t, i));
    rt_test_print(s);
    rt_test_print(t.n);
    return 0;
}
