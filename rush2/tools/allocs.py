"""allocs.py ALL.c   changes a program that sub2c.py has written: at its end it names the lines that asked for the most memory, in MB

The compiler from the seed gives nothing back, so every table that is made anew for each function counts."""
import re, sys
p = sys.argv[1]; s = open(p).read()
head = '''
struct r_site { const char* f; int l; long n, times; struct r_site* next; };
static struct r_site r_other = { "?", 0 }, *r_cur = &r_other, *r_all = &r_other;
static void* r_calloc(size_t a, size_t b) { r_cur->n += a * b; r_cur->times++; return (calloc)(a, b); }
static int r_more(const void* a, const void* b) { long x = (*(struct r_site**)a)->n, y = (*(struct r_site**)b)->n; return x < y ? 1 : x > y ? -1 : 0; }
static void r_tellall(void) { static struct r_site* t[20000]; int n = 0; for (struct r_site* q = r_all; q && n < 20000; q = q->next) t[n++] = q; qsort(t, n, sizeof t[0], r_more);
  long sum = 0; for (int i = 0; i < n; i++) sum += t[i]->n; fprintf(stderr, "%8.1f MB in all\\n", sum / 1e6);
  for (int i = 0; i < n && i < 45; i++) fprintf(stderr, "%8.1f MB %9ld times %s:%d\\n", t[i]->n / 1e6, t[i]->times, t[i]->f, t[i]->l); }
#define calloc(a, b) r_calloc(a, b)
'''
i = s.index("static void* r_new("); s = s[:i] + head + s[i:]
marks = [m.start() for m in re.finditer(r'(?m)^#line \d+ "([^"]+)"', s) if not m[0].endswith('base.r"')]
k = marks[0]
macro = "#define R_FROM(e) ({ static struct r_site zq_ = { __FILE__, __LINE__ }; if (!zq_.next) { zq_.next = r_all; r_all = &zq_; } r_cur = &zq_; e; })\n"
for f, n in (("f_ints_new", 1), ("f_ints_push", 2), ("f_ints_room", 2), ("f_ints_fill", 3), ("f_bytes_new", 1), ("f_bytes_room", 2), ("f_put", 2), ("f_put_slice", 4), ("b_i64_buf", 1), ("b_u8_buf", 1), ("r_new", 1)):
    a = ", ".join("abcd"[:n]); macro += "#define %s(%s) R_FROM((%s)(%s))\n" % (f, a, f, a)
s = s[:k] + macro + s[k:]
s = re.sub(r"(?m)^(int main\([^{]*\{)", r"\1 atexit(r_tellall);", s)
open(p, "w").write(s)
