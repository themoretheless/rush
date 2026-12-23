#!/usr/bin/env python3
"""Development aid: translates the compiler subset of Rush to C with bounds checks and source lines.

Rush 1 answers a read outside a buffer with 0, which hides mistakes of a compiler written in it.
The same sources built through this file stop at the first such access and say where.
Nothing that ships depends on it.   usage: sub2c.py OUT.c FILE.r..."""
import os, re, sys

TOK = re.compile(r'''(?P<ws>[ \t\r]+)|(?P<com>//[^\n]*)|(?P<nl>\n)|(?P<num>0x[0-9A-Fa-f]+|\d+\.\d+(?:[eE][-+]?\d+)?|\d+)|(?P<id>[A-Za-z_]\w*)|(?P<str>"(?:[^"\\]|\\.)*")|(?P<op>\.\.=?|->|=>|==|!=|<=|>=|&&|\|\||<<=?|>>=?|[-+*/%&^]=|[-+*/%&^~!<>=(){}\[\],.:;])''')
BASIC = {'int': 'int64_t', 'bool': 'int64_t', 'float': 'double', 'str': 'const RStr*', 'i64_buf': 'RI64*', 'u8_buf': 'RU8*', 'f64_buf': 'RF64*'}
PREC = {'||': 1, '&&': 2, '^': 3, '&': 4, '==': 5, '!=': 5, '<': 6, '<=': 6, '>': 6, '>=': 6, '<<': 8, '>>': 8, '+': 9, '-': 9, '*': 10, '/': 10, '%': 10}

class T:
    def __init__(s, k, v, f, l, nl): s.k, s.v, s.f, s.l, s.nl = k, v, f, l, nl

def lex(files):
    out = []
    for f in files:
        text, p, line, nl = open(f).read(), 0, 1, True
        while p < len(text):
            m = TOK.match(text, p)
            if not m: sys.exit(f'{f}:{line}: unexpected character {text[p]!r}')
            k, v = m.lastgroup, m.group()
            p = m.end()
            if k == 'nl': line += 1; nl = True
            elif k not in ('ws', 'com'): out.append(T(k, v, f, line, nl)); nl = False
    out.append(T('eof', '', files[-1], line, True))
    return out

class P:
    def __init__(s, toks): s.t, s.i, s.structs, s.protos, s.bodies, s.main = toks, 0, [], [], [], []; s.names = set(BASIC)
    def cur(s): return s.t[s.i]
    def at(s, v): return s.t[s.i].v == v and s.t[s.i].k != 'str'
    def fail(s, m): c = s.cur(); sys.exit(f'{c.f}:{c.l}: {m}, found {c.v!r}')
    def eat(s, v):
        if not s.at(v): s.fail(f'expected {v!r}')
        s.i += 1
    def opt(s, v):
        if s.at(v): s.i += 1; return True
        return False
    def ident(s):
        c = s.cur()
        if c.k != 'id': s.fail('expected a name')
        s.i += 1; return c.v
    def type(s):
        n = s.ident()
        return BASIC.get(n) or f's_{n}*'
    def program(s):
        for j, c in enumerate(s.t):
            if c.v == 'struct' and c.nl: s.names.add(s.t[j + 1].v)
        while s.cur().k != 'eof':
            if s.opt('struct'): s.struct()
            elif s.opt('fn'): s.fn()
            elif s.opt(';'): pass
            else: s.main.append(s.line() + '(void)(' + s.expr(0) + ');')
    def line(s): c = s.cur(); return f'\n#line {c.l} "{c.f}"\n'
    def struct(s):
        n = s.ident(); s.eat('{'); fs = []
        while not s.opt('}'):
            f = s.ident(); s.eat(':'); fs.append(f'{s.type()} {f}_;'); s.opt(',')
        s.structs.append((n, fs))
    def fn(s):
        ln = s.line(); n = s.ident(); s.eat('('); ps = []
        while not s.opt(')'):
            s.opt('mut'); p = s.ident(); s.eat(':'); ps.append(f'{s.type()} {p}_'); s.opt(',')
        r = s.type() if s.opt('->') else 'int64_t'
        sig = f'static {r} f_{n}({", ".join(ps) or "void"})'
        s.protos.append(sig + ';')
        s.bodies.append(ln + sig + s.block(tail='return 0;' if r in ('int64_t', 'double') else 'return (void*)0;'))
    def block(s, tail=''):
        s.eat('{'); o = ['{']
        while not s.opt('}'): o.append(s.stmt())
        return ' '.join(o) + ' ' + tail + '}'
    def stmt(s):
        if s.opt(';'): return ''
        ln = s.line()
        if s.at('let') or s.at('mut'):
            s.i += 1; n = s.ident(); ty = '__auto_type'
            if s.opt(':'): ty = s.type()
            s.eat('='); return f'{ln}{ty} {n}_ = {s.expr(0)}; (void){n}_;'
        if s.opt('if'):
            o = f'{ln}if ({s.expr(0)}) {s.block()}'
            while s.opt('else'):
                if s.opt('if'): o += f' else if ({s.expr(0)}) {s.block()}'
                else: o += f' else {s.block()}'; break
            return o
        if s.opt('while'): return f'{ln}while ({s.expr(0)}) {s.block()}'
        if s.opt('for'):
            n = s.ident(); s.eat('in')
            if s.at('irange'): s.i += 1; s.eat('('); a = s.expr(0); s.eat(','); b = s.expr(0); s.eat(')')
            else: a = s.expr(9); s.eat('..'); b = s.expr(9)
            return f'{ln}for (int64_t {n}_ = {a}, {n}_end = {b}; {n}_ < {n}_end; {n}_++) {s.block()}'
        if s.opt('return'):
            c = s.cur()
            if c.nl or c.v in ('}', ';'): return ln + 'return 0;'
            return f'{ln}return {s.expr(0)};'
        if s.opt('break'): return ln + 'break;'
        if s.opt('continue'): return ln + 'continue;'
        e = s.expr(0)
        if s.cur().v in ('=', '+=', '-=', '*=', '/=', '%=', '&=', '^=', '<<=', '>>=') and s.cur().k == 'op':
            op = s.cur().v; s.i += 1; v = s.expr(0)
            place = split_at(e)
            if place and re.search(r'\bf_\w+\(', v):
                # The seed takes the buffer and the index first; a right side that puts another buffer there loses the store
                b, i = place
                return f'{ln}{{ __auto_type r_b = {b}; int64_t r_i = {i}; __auto_type r_v = {v}; if (r_b != {b}) r_stop(__FILE__, __LINE__, "the right side has replaced the buffer", 0, 0); R_AT(r_b, r_i) {op} r_v; }}'
            return f'{ln}{e} {op} {v};'
        return f'{ln}(void)({e});'
    def expr(s, lim):
        a = s.unary()
        while True:
            c = s.cur(); p = PREC.get(c.v) if c.k == 'op' else None
            if p is None or p <= lim or (c.nl and c.v in ('-', '&', '*', '<')): return a
            s.i += 1; b = s.expr(p)
            if c.v in ('<<', '>>'): a = f'{"R_SHL" if c.v == "<<" else "R_SHR"}({a}, {b})'
            elif c.v in ('+', '-', '*'): a = f'R_{ {"+": "ADD", "-": "SUB", "*": "MUL"}[c.v]}({a}, {b})'
            elif c.v in ('/', '%'): a = f'R_{"DIV" if c.v == "/" else "REM"}({a}, {b})'
            else: a = f'({a} {c.v} {b})'
    def unary(s):
        for o in ('-', '!', '~'):
            if s.opt(o): return f'({o}{s.unary()})' if o != '-' else f'R_SUB(0, {s.unary()})'
        return s.post(s.prim())
    def args(s):
        s.eat('('); a = []
        while not s.opt(')'): a.append(s.expr(0)); s.opt(',')
        return a
    def prim(s):
        c = s.cur(); s.i += 1
        if c.k == 'num': return c.v + ('LL' if '.' not in c.v else '')
        if c.k == 'str': b = c.v[1:-1].replace('\\"', '"'); return 'R_STR("%s", %d)' % (''.join('\\%03o' % x for x in b.encode()), len(b.encode()))
        if c.v == '(' : e = s.expr(0); s.eat(')'); return f'({e})'
        if c.v == 'if':
            q = s.expr(0); s.eat('{'); a = s.expr(0); s.eat('}'); s.eat('else')
            if s.at('if'): return f'({q} ? {a} : {s.prim()})'
            s.eat('{'); b = s.expr(0); s.eat('}'); return f'({q} ? {a} : {b})'
        if c.v in ('true', 'false'): return '1LL' if c.v == 'true' else '0LL'
        if c.k != 'id': s.i -= 1; s.fail('expected an expression')
        if s.at('{') and c.v in s.names:
            s.i += 1; o = []
            while not s.opt('}'): f = s.ident(); s.eat(':'); o.append(f'p->{f}_ = {s.expr(0)};'); s.opt(',')
            return f'({{ s_{c.v}* p = r_new(sizeof(s_{c.v})); {" ".join(o)} p; }})'
        if s.at('(') :
            a = s.args()
            if c.v == 'asm':
                m = re.match(r'R_STR\("(.*?)", \d+\)', a[0]); w = bytes(int(x, 8) for x in m.group(1).split('\\')[1:]).decode()
                n = int(re.search(r'0x0?BAD([0-9A-Fa-f]{4})', w).group(1), 16)
                return f'rt_ext_{n:04x}({", ".join("(int64_t)(" + x + ")" for x in a[1:])})'
            if c.v in ('len', 'i64_buf', 'u8_buf', 'f64_buf', 'buf_copy', 'int', 'float', 'assert') or c.v.startswith('io_'):
                return f'b_{c.v}({", ".join(a)})'
            return f'f_{c.v}({", ".join(a)})'
        return c.v + '_'
    def post(s, e):
        while True:
            if s.opt('.'): e = f'{e}->{s.ident()}_'
            elif s.at('[') and not s.cur().nl: s.i += 1; i = s.expr(0); s.eat(']'); e = f'R_AT({e}, {i})'
            else: return e

def split_at(e):
    """Buffer and index of a place that ends with an index, or None"""
    if not e.startswith('R_AT(') or not e.endswith(')'): return None
    depth, comma, quote = 0, 0, False
    for k, c in enumerate(e):
        if c == '"': quote = not quote
        if quote: continue
        if c in '([': depth += 1
        elif c in ')]': depth -= 1
        elif c == ',' and depth == 1: comma = k
        if depth == 0 and k > 4 and k < len(e) - 1: return None
    return e[5:comma], e[comma + 1:-1]


PRE = r'''// made by tools/sub2c.py
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
typedef struct { int64_t* d; int64_t n, es; } RI64;
typedef struct { uint8_t* d; int64_t n, es; } RU8;
typedef struct { double* d; int64_t n, es; } RF64;
typedef struct { int64_t n; const uint8_t* d; } RStr;
static int r_argc; static char** r_argv;
static __attribute__((noreturn, noinline)) void r_stop(const char* f, int l, const char* m, int64_t a, int64_t b) {
    fflush(stdout); fprintf(stderr, "%s:%d: %s (%lld, %lld)\n", f, l, m, (long long)a, (long long)b); abort(); }
static void* r_new(size_t n) { void* p = calloc(1, n); if (!p) abort(); return p; }
#define R_STR(s, l) ({ static const RStr s_ = { l, (const uint8_t*)(s) }; &s_; })
static inline int64_t* r_ai(RI64* b, int64_t i, const char* f, int l) { if (!b) r_stop(f, l, "null buffer", 0, 0); if ((uint64_t)i >= (uint64_t)b->n) r_stop(f, l, "index out of range", i, b->n); return &b->d[i]; }
static inline uint8_t* r_au(RU8* b, int64_t i, const char* f, int l) { if (!b) r_stop(f, l, "null buffer", 0, 0); if ((uint64_t)i >= (uint64_t)b->n) r_stop(f, l, "index out of range", i, b->n); return &b->d[i]; }
static inline double* r_af(RF64* b, int64_t i, const char* f, int l) { if ((uint64_t)i >= (uint64_t)b->n) r_stop(f, l, "index out of range", i, b->n); return &b->d[i]; }
static inline const uint8_t* r_as(const RStr* b, int64_t i, const char* f, int l) { if ((uint64_t)i >= (uint64_t)b->n) r_stop(f, l, "index out of range of a string", i, b->n); return &b->d[i]; }
#define R_AT(b, i) (*_Generic((b), RI64*: r_ai, RU8*: r_au, RF64*: r_af, const RStr*: r_as)(b, i, __FILE__, __LINE__))
#define R_WRAP(op, a, b) _Generic((a) op (b), double: (a) op (b), default: (int64_t)((uint64_t)(a) op (uint64_t)(b)))
#ifdef R_TELL  // names every place once where a sum leaves 64 bits or a shift is too wide: the new compiler stops there
static void r_tell(const char* what, const char* f, int l) { static struct { const char* f; int l; } seen[4096]; static int n;
  for (int i = 0; i < n; i++) if (seen[i].l == l && seen[i].f == f) return;
  if (n < 4096) { seen[n].f = f; seen[n++].l = l; } fprintf(stderr, "WRAPS %s:%d %s\n", f, l, what); }
static inline int64_t r_see_add(int64_t a, int64_t b, const char* f, int l) { int64_t r; if (__builtin_add_overflow(a, b, &r)) r_tell("add", f, l); return r; }
static inline int64_t r_see_sub(int64_t a, int64_t b, const char* f, int l) { int64_t r; if (__builtin_sub_overflow(a, b, &r)) r_tell("sub", f, l); return r; }
static inline int64_t r_see_mul(int64_t a, int64_t b, const char* f, int l) { int64_t r; if (__builtin_mul_overflow(a, b, &r)) r_tell("mul", f, l); return r; }
static inline int64_t r_wide(int64_t n, const char* f, int l) { if (n & ~63LL) r_tell("shift", f, l); return n & 63; }
#define R_SEE(op, w, a, b) _Generic((a) op (b), double: (a) op (b), default: r_see_##w((int64_t)(a), (int64_t)(b), __FILE__, __LINE__))
#define R_ADD(a, b) R_SEE(+, add, a, b)
#define R_SUB(a, b) R_SEE(-, sub, a, b)
#define R_MUL(a, b) R_SEE(*, mul, a, b)
#define R_WIDE(b) r_wide(b, __FILE__, __LINE__)
#define R_SHL(a, b) ((int64_t)((uint64_t)(int64_t)(a) << R_WIDE(b)))
#define R_SHR(a, b) ((int64_t)(a) >> R_WIDE(b))
#else
#define R_ADD(a, b) R_WRAP(+, a, b)
#define R_SUB(a, b) R_WRAP(-, a, b)
#define R_MUL(a, b) R_WRAP(*, a, b)
#define R_SHL(a, b) ((int64_t)((uint64_t)(int64_t)(a) << ((b) & 63)))
#define R_SHR(a, b) ((int64_t)(a) >> ((b) & 63))
#endif
static inline int64_t r_div(int64_t a, int64_t b, const char* f, int l) { if (!b) r_stop(f, l, "division by zero", a, b); return b == -1 ? (int64_t)(0 - (uint64_t)a) : a / b; }
static inline int64_t r_rem(int64_t a, int64_t b, const char* f, int l) { if (!b) r_stop(f, l, "division by zero", a, b); return b == -1 ? 0 : a % b; }
#define R_DIV(a, b) r_div(a, b, __FILE__, __LINE__)
#define R_REM(a, b) r_rem(a, b, __FILE__, __LINE__)
static RI64* b_i64_buf(int64_t n) { RI64* b = r_new(sizeof *b); b->d = calloc(n > 0 ? n : 1, 8); b->n = n; b->es = 8; return b; }
static RU8* b_u8_buf(int64_t n) { RU8* b = r_new(sizeof *b); b->d = calloc(n > 0 ? n : 1, 1); b->n = n; b->es = 1; return b; }
static RF64* b_f64_buf(int64_t n) { RF64* b = r_new(sizeof *b); b->d = calloc(n > 0 ? n : 1, 8); b->n = n; b->es = 8; return b; }
#define b_len(X_) ((X_)->n)
#define b_int(x) ((int64_t)(x))
#define b_float(x) ((double)(x))
#define b_assert(c, m) do_assert(!!(c), m, __FILE__, __LINE__)
static int64_t do_assert(int c, const RStr* m, const char* f, int l) { if (!c) { fflush(stdout); fprintf(stderr, "%s:%d: assertion failed: %.*s\n", f, l, (int)m->n, m->d); exit(1); } return 0; }
#define b_buf_copy(D_, I_, S_, J_, N_) r_copy((D_)->d, (D_)->n, I_, (S_)->d, (S_)->n, J_, N_, sizeof *(D_)->d, __FILE__, __LINE__)
static int64_t r_copy(void* d, int64_t dn, int64_t di, void* s, int64_t sn, int64_t si, int64_t n, int64_t es, const char* f, int l) {
    if (di < 0 || si < 0 || n < 0 || di + n > dn || si + n > sn) r_stop(f, l, "copy out of range", di + n, dn);
    memmove((char*)d + di * es, (char*)s + si * es, n * es); return n; }
static int64_t b_io_argc(void) { return r_argc - 1; }
static const RStr* b_io_arg(int64_t i) { RStr* s = r_new(sizeof *s); const char* a = i + 1 < r_argc ? r_argv[i + 1] : ""; s->n = strlen(a); s->d = (const uint8_t*)a; return s; }
static char* r_c(const RStr* s) { char* p = r_new(s->n + 1); memcpy(p, s->d, s->n); return p; }
static int64_t b_io_open(const RStr* p, int64_t mode) { return open(r_c(p), mode == 0 ? O_RDONLY : O_RDWR | O_CREAT, 0644); }
static int64_t b_io_close(int64_t fd) { return close((int)fd); }
static int64_t b_io_truncate(int64_t fd, int64_t n) { return ftruncate((int)fd, n); }
static int64_t b_io_read(int64_t fd, RU8* b, int64_t at, int64_t n) { if (at + n > b->n) n = b->n - at; return read((int)fd, b->d + at, n); }
static int64_t b_io_write(int64_t fd, RU8* b, int64_t at, int64_t n) { if (at + n > b->n) n = b->n - at; return write((int)fd, b->d + at, n); }
extern int64_t rt_ext_0001(int64_t);
'''
def main():
    """With PARTS=N the functions are spread over OUT.0.c .. OUT.N-1.c, which are compiled one by one: clang needs 6 GB for the whole compiler in one"""
    out, files = sys.argv[1], sys.argv[2:]
    parts = int(os.environ.get('PARTS', '1'))
    p = P(lex(files)); p.program()
    used = {}
    for b in p.bodies:
        for m in re.finditer(r'rt_ext_([0-9a-f]{4})\(', b): used[m.group(1)] = 1
    pre = PRE.replace('extern int64_t rt_ext_0001(int64_t);\n', ''.join(f'extern int64_t rt_ext_{n}(int64_t, int64_t);\n' for n in sorted(used)))
    head = ''.join(f'typedef struct s_{n} s_{n};\n' for n, _ in p.structs) + ''.join(f'struct s_{n} {{ {" ".join(fs)} }};\n' for n, fs in p.structs)
    main = '\nint main(int c, char** v) { r_argc = c; r_argv = v; setvbuf(stdout, 0, _IOFBF, 1 << 16);' + ''.join(x.replace('(void)(f_main())', 'int64_t rc = f_main(); fflush(stdout); return (int)rc') for x in p.main) + '\nreturn 0; }\n'
    # Functions of one file are private to it; those of several are not, and the arguments of the program stand in the first one
    share = (lambda t: re.sub(r'^((?:\n#line [^\n]*\n)?)static ', r'\1', t)) if parts > 1 else (lambda t: t)
    size = sum(map(len, p.bodies)) // parts + 1; groups = [[] for _ in range(parts)]; n = 0
    for b in p.bodies: groups[min(n // size, parts - 1)].append(b); n += len(b)
    for k, g in enumerate(groups):
        here = pre if parts == 1 else pre.replace('static int r_argc; static char** r_argv;', 'int r_argc; char** r_argv;' if k == 0 else 'extern int r_argc; extern char** r_argv;')
        with open(out if parts == 1 else f'{out}.{k}.c', 'w') as o:
            o.write(here + head + '\n'.join(map(share, p.protos)) + '\n' + '\n'.join(map(share, g)) + (main if k == 0 else ''))
if __name__ == '__main__': main()
