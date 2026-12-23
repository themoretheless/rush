// Text: numbers from digits, words, lower case, the end of a string
#include "kernel.h"

static int is_space(uint8_t c) { return c == ' ' || c == '\n' || c == '\t' || c == '\r'; }
static int is_digit(uint8_t c) { return c >= '0' && c <= '9'; }

static KEEP int64_t parse(const uint8_t *s, int64_t n, int64_t *at) {
    int64_t i = *at, x = 0, sign = 1;
    while (i < n && is_space(s[i])) i++;
    if (i < n && s[i] == '-') {
        sign = -1;
        i++;
    }
    while (i < n && is_digit(s[i])) x = x * 10 + (s[i++] - '0');
    *at = i;
    return x * sign;
}

static KEEP int64_t words(const uint8_t *s, int64_t n) {
    int64_t c = 0;
    int inside = 0;
    for (int64_t i = 0; i < n; i++) {
        if (is_space(s[i])) inside = 0;
        else if (!inside) {
            inside = 1;
            c++;
        }
    }
    return c;
}

static KEEP void lower(uint8_t *s, int64_t n) {
    for (int64_t i = 0; i < n; i++)
        if (s[i] >= 'A' && s[i] <= 'Z') s[i] += 32;
}

static KEEP int64_t length(const uint8_t *s) {
    int64_t n = 0;
    while (s[n]) n++;
    return n;
}

int main(void) {
    static uint8_t s[] = "  12 -345 Hello World\t999999 THE end 7 ";
    int64_t n = length(s), at = 0;
    rt_test_print(n);
    rt_test_print(parse(s, n, &at));
    rt_test_print(parse(s, n, &at));
    rt_test_print(at);
    rt_test_print(words(s, n));
    lower(s, n);
    int64_t h = 0;
    for (int64_t i = 0; i < n; i++) h = join(h, 131, s[i]);
    rt_test_print(h);
    return 0;
}
