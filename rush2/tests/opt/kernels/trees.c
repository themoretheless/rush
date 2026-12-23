// Binary trees whose nodes come from an arena that moves a pointer
#include "kernel.h"

struct arena { uint8_t *cur, *end; int64_t blocks; };
struct node { struct node *left, *right; };

static KEEP uint8_t *more(struct arena *a, int64_t n) {
    int64_t size = n > 4096 ? n : 4096;
    uint8_t *p = rt_test_alloc(size);
    a->cur = p + n;
    a->end = p + size;
    a->blocks++;
    return p;
}

static uint8_t *take(struct arena *a, int64_t n) {
    uint8_t *p = a->cur;
    if (n > a->end - p) return more(a, n);
    a->cur = p + n;
    return p;
}

static KEEP struct node *make(struct arena *a, int64_t depth) {
    struct node *t = (struct node *)take(a, sizeof *t);
    if (depth == 0) {
        t->left = 0;
        t->right = 0;
        return t;
    }
    t->left = make(a, depth - 1);
    t->right = make(a, depth - 1);
    return t;
}

static KEEP struct node *pair(struct arena *a) {
    struct node *t = (struct node *)take(a, sizeof *t);
    struct node *l = (struct node *)take(a, sizeof *l);
    struct node *r = (struct node *)take(a, sizeof *r);
    l->left = l->right = r->left = r->right = 0;
    t->left = l;
    t->right = r;
    return t;
}

static KEEP int64_t count(const struct node *t) { return t->left ? 1 + count(t->left) + count(t->right) : 1; }

int main(void) {
    struct arena a = {0, 0, 0};
    rt_test_print(count(make(&a, 9)));
    rt_test_print(count(pair(&a)));
    rt_test_print(a.blocks);
    return 0;
}
