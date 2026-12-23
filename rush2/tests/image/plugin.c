// The functions of a library that is made here and used by a program of the C compiler
typedef long i64;
void rt_test_print(i64);
static i64 calls;
__attribute__((noinline)) static i64 inner(i64 x) { return x * 3; }
i64 plug_add(i64 a, i64 b) { calls += 1; return inner(a) + b; }
i64 plug_adder(i64 a) { calls += 1; return a + 1; }
i64 plug_calls(void) { rt_test_print(calls); return calls; }
