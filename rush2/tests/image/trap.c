// Failed checks, written the way a back end does: the cold call of rt_trapped stands behind a
// label that objof.py turns into a row of the table, T$SITE$LEFT$RIGHT$LEAF
typedef long i64;
void rt_test_print(i64);

// Index in x1, length in x2, a frame record exists
__attribute__((noinline)) i64 element(const i64 *a, i64 i, i64 n) {
    i64 r;
    __asm__ volatile("cmp %1, %2\n b.lo 1f\n mov x1, %1\n mov x2, %2\n T$0$257$513$0: bl _rt_trapped\n1: ldr %0, [%3, %1, lsl #3]\n"
                     : "=r"(r) : "r"(i), "r"(n), "r"(a) : "x1", "x2", "x30", "cc", "memory");
    return r;
}

// No frame record: x16 holds the return address. The right operand is the number 7
__attribute__((naked, noinline)) i64 halve(i64 x) {
    __asm__("tbnz x0, #0, 1f\n asr x0, x0, #1\n ret\n1: mov x16, x30\n T$1$1$1795$1: bl _rt_trapped");
}

static const i64 numbers[5] = {10, 20, 30, 40, 50};
__attribute__((noinline)) i64 sum(i64 from, i64 to) {
    i64 s = 0;
    for (i64 i = from; i < to; i++) s += element(numbers, i, 5);
    return s + 1;
}

i64 good(void) { rt_test_print(sum(0, 5)); rt_test_print(halve(84)); return 7; }
i64 bad_index(void) { rt_test_print(sum(0, 5)); rt_test_print(sum(3, 9)); return 7; }
i64 bad_leaf(void) { rt_test_print(halve(84)); i64 r = halve(77); rt_test_print(r); return r; }
