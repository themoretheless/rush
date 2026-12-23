// Uses the library of plugin.c, linked and opened by hand
#include <dlfcn.h>
#include <stdio.h>
long plug_add(long, long), plug_adder(long), plug_calls(void);
int main(int argc, char **argv) {
    printf("%ld %ld\n", plug_add(5, 7), plug_adder(41));
    fflush(stdout);
    plug_calls();
    void *h = dlopen(argv[1], RTLD_NOW);
    long (*add)(long, long) = (long (*)(long, long))dlsym(h, "plug_add");
    printf("%d %d %d\n", h != 0, add == plug_add, dlsym(h, "inner") == 0);
    return (int)add(10, 3);
}
