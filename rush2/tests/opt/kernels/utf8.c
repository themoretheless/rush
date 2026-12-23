// Characters of a UTF-8 text, tokens of an expression and its value
#include "kernel.h"

static KEEP int64_t decode(const uint8_t *s, int64_t n, int64_t *bad) {
    int64_t sum = 0, i = 0;
    while (i < n) {
        uint32_t c = s[i];
        if (c < 0x80) {
            i += 1;
        } else if (c < 0xE0 && i + 1 < n) {
            c = (c & 31) << 6 | (s[i + 1] & 63u);
            i += 2;
        } else if (c < 0xF0 && i + 2 < n) {
            c = (c & 15) << 12 | (s[i + 1] & 63u) << 6 | (s[i + 2] & 63u);
            i += 3;
        } else if (i + 3 < n) {
            c = (c & 7) << 18 | (s[i + 1] & 63u) << 12 | (s[i + 2] & 63u) << 6 | (s[i + 3] & 63u);
            i += 4;
        } else {
            *bad += 1;
            c = 0xFFFD;
            i += 1;
        }
        sum = join(sum, 31, c);
    }
    return sum;
}

struct reader { const uint8_t *s; int64_t i, n; };

static int peek(struct reader *r) { return r->i < r->n ? r->s[r->i] : 0; }

static KEEP int64_t sum_of(struct reader *r);

static KEEP int64_t factor(struct reader *r) {
    if (peek(r) == '(') {
        r->i++;
        int64_t x = sum_of(r);
        if (peek(r) == ')') r->i++;
        return x;
    }
    int64_t x = 0;
    while (peek(r) >= '0' && peek(r) <= '9') {
        x = x * 10 + peek(r) - '0';
        r->i++;
    }
    return x;
}

static KEEP int64_t product(struct reader *r) {
    int64_t x = factor(r);
    for (;;) {
        switch (peek(r)) {
        case '*': r->i++; x *= factor(r); break;
        case '/': { r->i++; int64_t y = factor(r); x = y ? x / y : 0; break; }
        case '%': { r->i++; int64_t y = factor(r); x = y ? x % y : 0; break; }
        default: return x;
        }
    }
}

static KEEP int64_t sum_of(struct reader *r) {
    int64_t x = product(r);
    while (peek(r) == '+' || peek(r) == '-') {
        int minus = peek(r) == '-';
        r->i++;
        int64_t y = product(r);
        x = minus ? x - y : x + y;
    }
    return x;
}

int main(void) {
    static const uint8_t s[] = "abc \xc3\xa4\xe2\x82\xac\xf0\x9f\x98\x80 end \xe2";
    static const uint8_t e[] = "12*(3+4)-100/7%5+(2*(8-3))*11";
    int64_t bad = 0;
    rt_test_print(decode(s, sizeof s - 1, &bad));
    rt_test_print(bad);
    struct reader r = {e, 0, sizeof e - 1};
    rt_test_print(sum_of(&r));
    return 0;
}
