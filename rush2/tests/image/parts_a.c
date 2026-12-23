// Two object files of a C compiler: jump tables, thread variables, constructors, common and weak
// symbols, literals, tables of functions. parts_b.c holds the other half
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
extern int shared, common_one[10];
extern const char *const table[];
extern double weights[4];
typedef int (*op)(int);
extern op ops[3];
int other(int), twice(int);
_Thread_local int tls = 41;
static _Thread_local long tls_zero;
_Thread_local char tls_text[100] = "thread text";
extern _Thread_local int tls_other;
static int inited;
__attribute__((constructor)) static void init(void) { inited = 77; }
static int up(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static void *run(void *p) {
    tls += 1; tls_zero += 2; tls_other += 5; strcat(tls_text, "!");
    printf("thread %d %ld %d %s\n", tls, tls_zero, tls_other, tls_text);
    return (void *)(long)tls;
}
static int choose(int x) {
    switch (x) {
    case 0: return 5; case 1: return 9; case 2: return 1; case 3: return 100; case 4: return 7;
    case 5: return 13; case 6: return 77; case 7: return other(x); default: return -1;
    }
}
__attribute__((weak)) int weakling(void) { return 1; }
extern int absent(void) __attribute__((weak_import));
int main(int argc, char **argv) {
    int v[] = {5, 2, 9, 1};
    qsort(v, 4, 4, up);
    printf("%d %d %d %d argc %d %s\n", v[0], v[1], v[2], v[3], argc, argc > 1 ? argv[1] : "-");
    printf("%d %s %s %d\n", shared, table[0], table[2], other(3));
    for (int i = 0; i < 9; i++) printf("%d ", choose(i));
    printf("\n");
    common_one[3] = 4;
    printf("common %d %d\n", common_one[3], twice(common_one[3]));
    printf("%.3f %.3f %d\n", weights[2] * 2, sin(weights[1]), ops[1](10));
    pthread_t t; void *r;
    pthread_create(&t, 0, run, 0); pthread_join(t, &r); run(0);
    printf("inited %d weak %d absent %p\n", inited, weakling(), (void *)absent);
    FILE *f = fopen("/nonexistent/x", "r");
    printf("%p errno %d %s\n", (void *)f, errno, strerror(errno));
    fflush(stdout);
    fprintf(stderr, "to stderr %f\n", fabs(-2.5));
    return shared & 255;
}
