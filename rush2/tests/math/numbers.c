// The numbers that the C translation of a file tests/math/same_*.rush gives, in hexadecimal digits
#include "same.c"
int main(void) {
    list_u64 l = numbers();
    for (int64_t i = 0; i < l.n; i++) printf("%llx\n", (unsigned long long)l.p[i]);
    return l.n == 0;
}
