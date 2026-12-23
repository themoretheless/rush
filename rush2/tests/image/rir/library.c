// A program in C that uses library.rir: linked with it, and once more through dlopen
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

double lib_mix(long, double, int, float);
long lib_calls(void);
long lib_pick(const long *, long);

int main(int n, char **a) {
    long values[3] = {10, 20, 30};
    printf("%.2f %.2f\n", lib_mix(2, 3.5, 3, 1.5f), lib_mix(-1, 0, 2, 0.25f));
    printf("%ld %ld\n", lib_calls(), lib_pick(values, 2));
    void *lib = dlopen(a[1], RTLD_NOW);
    printf("%d %d\n", dlsym(lib, "lib_pick") == (void *)lib_pick, dlsym(lib, "inner") == 0);
    fflush(stdout);
    if (n > 2) lib_pick(values, atoi(a[2]));
    return 14;
}
