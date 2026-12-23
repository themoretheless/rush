int shared = 300;
const char *const table[] = {"zero", "one", "two"};
int common_one[10];
int weakling(void) { return 2; }
double weights[4] = {1, 0.5, 2.25, 9};
static int inc(int x) { return x + 1; }
int twice(int x) { return 2 * x; }
int other(int x) { return x * 100 + shared; }
int (*ops[3])(int) = {inc, twice, other};
_Thread_local int tls_other = 1000;
int undefined_thing(int);
int nobody_calls_this(int x) { return undefined_thing(x); }
