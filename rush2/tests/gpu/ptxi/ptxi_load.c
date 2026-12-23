// Text of PTX to decoded instructions. Everything that is not known to be valid is an error
#include "ptxi_in.h"
#include <ctype.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { T_END, T_ID, T_DOT, T_INT, T_F32, T_F64, T_STR, T_CHAR };

typedef struct Sym { struct Sym *next; char *name; int kind; Ty ty; int32_t place; int32_t count; int var; int line; int used; } Sym;
enum { S_REG, S_FAMILY, S_LABEL, S_LOCAL, S_PARAM, S_GLOBAL, S_TARGETS, S_ENTRY };
#define NHASH 4096

typedef struct {
    const char *p, *end;
    int line;
    int tok; char id[300]; uint64_t num; int minus; char ch; int glued;     // the token; glued = no space in front of it
    int tline;                                                              // its line
    jmp_buf fail; char *log; size_t log_size;
    int ptx, sm, card;
    const PtxMemory *mem;
    PtxModule *m; PtxEntry *e;
    Sym *glob[NHASH], *here[NHASH];
    int capcode, captargets, capimm, caplocal, capparam;
    int *fix_line; int32_t *fix_label; int capfix;                          // names of labels that jumps wait for
    char **label_name; int32_t *label_at; int nlabel, caplabel;
    char mods[12][24]; int nmods, mod;                                      // modifiers of the opcode
    char opname[24];
} P;

static void bad(P *p, const char *fmt, ...) {
    char t[400];
    va_list ap; va_start(ap, fmt); vsnprintf(t, sizeof t, fmt, ap); va_end(ap);
    if (p->log && p->log_size) snprintf(p->log, p->log_size, "line %d: %s", p->tline, t);
    longjmp(p->fail, 1);
}

static void *grow(void *q, int n, int *cap, size_t size) {
    if (n < *cap) return q;
    *cap = *cap ? *cap * 2 : 64;
    return realloc(q, (size_t)*cap * size);
}

// ---- words ------------------------------------------------------------------------------------------------------------
static int follow(int c) { return isalnum(c) || c == '_' || c == '$'; }

static int hexes(P *p, const char *s, int n, uint64_t *v) {
    *v = 0;
    for (int i = 0; i < n; i++) {
        if (s + i >= p->end || !isxdigit((unsigned char)s[i])) return 0;
        int c = tolower((unsigned char)s[i]);
        *v = *v * 16 + (uint64_t)(c <= '9' ? c - '0' : c - 'a' + 10);
    }
    return s + n >= p->end || !follow((unsigned char)s[n]);
}

static void next(P *p) {
    p->glued = 1;
    for (;;) {
        while (p->p < p->end && isspace((unsigned char)*p->p)) { if (*p->p == '\n') p->line++; p->p++; p->glued = 0; }
        if (p->p + 1 < p->end && p->p[0] == '/' && p->p[1] == '/') { while (p->p < p->end && *p->p != '\n') p->p++; p->glued = 0; continue; }
        if (p->p + 1 < p->end && p->p[0] == '/' && p->p[1] == '*') {
            p->p += 2;
            while (p->p + 1 < p->end && !(p->p[0] == '*' && p->p[1] == '/')) { if (*p->p == '\n') p->line++; p->p++; }
            if (p->p + 1 >= p->end) { p->tline = p->line; bad(p, "a comment without an end"); }
            p->p += 2; p->glued = 0; continue;
        }
        break;
    }
    p->tline = p->line;
    if (p->p >= p->end) { p->tok = T_END; return; }
    const char *s = p->p;
    unsigned char c = (unsigned char)*s;
    if (isalpha(c) || ((c == '_' || c == '$' || c == '%') && s + 1 < p->end && follow((unsigned char)s[1]))) {
        size_t n = 1;
        while (s + n < p->end && follow((unsigned char)s[n])) n++;
        if (n >= sizeof p->id) bad(p, "a name of more than 299 characters");
        memcpy(p->id, s, n); p->id[n] = 0;
        p->p += n; p->tok = T_ID; return;
    }
    if (c == '.' && s + 1 < p->end && follow((unsigned char)s[1])) {
        size_t n = 1;
        while (s + n < p->end && follow((unsigned char)s[n])) n++;
        if (n >= sizeof p->id) bad(p, "a word of more than 299 characters");
        memcpy(p->id, s + 1, n - 1); p->id[n - 1] = 0;
        p->p += n; p->tok = T_DOT; return;
    }
    if (isdigit(c)) {
        if (c == '0' && s + 1 < p->end && (s[1] == 'f' || s[1] == 'F')) {
            if (!hexes(p, s + 2, 8, &p->num)) bad(p, "0f needs exactly eight hexadecimal digits");
            p->p += 10; p->tok = T_F32; return;
        }
        if (c == '0' && s + 1 < p->end && (s[1] == 'd' || s[1] == 'D')) {
            if (!hexes(p, s + 2, 16, &p->num)) bad(p, "0d needs exactly sixteen hexadecimal digits");
            p->p += 18; p->tok = T_F64; return;
        }
        uint64_t v = 0; size_t n = 0; int base = 10;
        if (c == '0' && s + 1 < p->end && (s[1] == 'x' || s[1] == 'X')) { base = 16; n = 2; }
        else if (c == '0' && s + 1 < p->end && isdigit((unsigned char)s[1])) base = 8;
        size_t first = n;
        while (s + n < p->end && isxdigit((unsigned char)s[n])) {
            int d = tolower((unsigned char)s[n]); d = d <= '9' ? d - '0' : d - 'a' + 10;
            if (d >= base) break;
            if (v > (UINT64_MAX - (uint64_t)d) / (uint64_t)base) bad(p, "a number of more than 64 bits");
            v = v * (uint64_t)base + (uint64_t)d; n++;
        }
        if (n == first) bad(p, "a number without digits");
        if (s + n < p->end && s[n] == 'U') n++;
        if (s + n < p->end && (follow((unsigned char)s[n]) || s[n] == '.')) bad(p, "a malformed number");
        p->num = v; p->p += n; p->tok = T_INT; return;
    }
    if (c == '"') {
        size_t n = 1;
        while (s + n < p->end && s[n] != '"' && s[n] != '\n') n++;
        if (s + n >= p->end || s[n] != '"' || n >= sizeof p->id) bad(p, "a string without an end");
        memcpy(p->id, s + 1, n - 1); p->id[n - 1] = 0;
        p->p += n + 1; p->tok = T_STR; return;
    }
    if (!strchr("(){}[]<>,;:=+-@!|", c)) bad(p, "unexpected character '%c' (%d)", isprint(c) ? c : '?', c);
    p->ch = (char)c; p->p++; p->tok = T_CHAR;
}

static int is_ch(P *p, char c) { return p->tok == T_CHAR && p->ch == c; }
static int is_dot(P *p, const char *s) { return p->tok == T_DOT && !strcmp(p->id, s); }
static void need_ch(P *p, char c) { if (!is_ch(p, c)) bad(p, "expected '%c'", c); next(p); }
static int accept_ch(P *p, char c) { if (!is_ch(p, c)) return 0; next(p); return 1; }

// ---- names -------------------------------------------------------------------------------------------------------------
static const char *WORDS[] = { "abs", "activemask", "add", "addc", "alloca", "and", "applypriority", "atom", "bar", "barrier", "bfe", "bfi", "bfind", "bmsk", "bra", "brev", "brkpt",
    "brx", "call", "clz", "cnot", "copysign", "cos", "cvt", "cvta", "discard", "div", "dp2a", "dp4a", "elect", "ex2", "exit", "expect_tx", "fence", "fma", "fns", "getctarank", "isspacep",
    "istypep", "ld", "ldu", "lg2", "mad", "mad24", "madc", "mapa", "match", "max", "mbarrier", "membar", "min", "mov", "mul", "mul24", "multimem", "nanosleep", "neg", "not", "or", "pmevent",
    "popc", "prefetch", "prefetchu", "prmt", "rcp", "red", "redux", "rem", "ret", "retaddr", "rsqrt", "sad", "selp", "set", "setmaxnreg", "setp", "shf", "shfl", "shl", "shr", "sin", "slct",
    "spmma", "sqrt", "st", "stackrestore", "stacksave", "sub", "subc", "suld", "suq", "sured", "sust", "sync", "szext", "tanh", "tcgen05", "tensormap", "testp", "tex", "tld4", "trap", "txq",
    "vabsdiff", "vabsdiff2", "vabsdiff4", "vadd", "vadd2", "vadd4", "vavrg2", "vavrg4", "vmad", "vmax", "vmax2", "vmax4", "vmin", "vmin2", "vmin4", "vote", "vset", "vset2", "vset4", "vshl",
    "vshr", "vsub", "vsub2", "vsub4", "wgmma", "wmma", "xor", 0 };

static unsigned hash(const char *s) { unsigned h = 2166136261u; while (*s) h = (h ^ (unsigned char)*s++) * 16777619u; return h % NHASH; }
static Sym *find(Sym **t, const char *s) { for (Sym *q = t[hash(s)]; q; q = q->next) if (!strcmp(q->name, s)) return q; return 0; }

static Sym *declare(P *p, Sym **t, const char *s, int kind) {
    for (int i = 0; WORDS[i]; i++) if (!strcmp(WORDS[i], s)) bad(p, "'%s' is a word of PTX and cannot be a name", s);
    if (find(t, s)) bad(p, "'%s' is declared twice", s);
    if (s[0] == '%' && kind != S_REG && kind != S_FAMILY) bad(p, "'%s': only registers begin with %%", s);
    Sym *q = calloc(1, sizeof *q);
    q->name = strdup(s); q->kind = kind; q->line = p->tline;
    unsigned h = hash(s); q->next = t[h]; t[h] = q;
    return q;
}
static void forget(Sym **t) { for (int i = 0; i < NHASH; i++) { while (t[i]) { Sym *q = t[i]; t[i] = q->next; free(q->name); free(q); } } }

static int is_special(const char *s) {
    static const char *t[] = { "%tid", "%ntid", "%ctaid", "%nctaid", "%laneid", "%warpid", "%nwarpid", "%smid", "%nsmid", "%gridid", "%clock", "%clock64", "%lanemask_eq", "%envreg0", 0 };
    for (int i = 0; t[i]; i++) if (!strcmp(t[i], s)) return 1;
    return 0;
}

// Register by name: itself, or number N of a family %r<100>
static Sym *reg_find(P *p, const char *s, int32_t *place) {
    Sym *q = find(p->here, s);
    if (q && q->kind == S_REG) { *place = q->place; return q; }
    size_t n = strlen(s), k = n;
    while (k > 1 && isdigit((unsigned char)s[k - 1])) k--;
    if (k == n || (s[k] == '0' && k + 1 < n) || n - k > 8) return 0;
    char base[300]; memcpy(base, s, k); base[k] = 0;
    q = find(p->here, base);
    if (!q || q->kind != S_FAMILY || atoi(s + k) >= q->count) return 0;
    int size = TB(q->ty) == 1 ? 1 : TB(q->ty) / 8;
    *place = q->place + atoi(s + k) * size;
    return q;
}

// ---- types ----------------------------------------------------------------------------------------------------------------
static Ty type_of(const char *s) {
    static const struct { const char *s; Ty t; } t[] = { { "b8", TY(K_B, 8) }, { "b16", TY(K_B, 16) }, { "b32", TY(K_B, 32) }, { "b64", TY(K_B, 64) }, { "u8", TY(K_U, 8) }, { "u16", TY(K_U, 16) },
        { "u32", TY(K_U, 32) }, { "u64", TY(K_U, 64) }, { "s8", TY(K_S, 8) }, { "s16", TY(K_S, 16) }, { "s32", TY(K_S, 32) }, { "s64", TY(K_S, 64) }, { "f16", TY(K_F, 16) },
        { "f32", TY(K_F, 32) }, { "f64", TY(K_F, 64) }, { "bf16", TY(K_BF, 16) }, { "pred", TY(K_PRED, 1) }, { 0, 0 } };
    for (int i = 0; t[i].s; i++) if (!strcmp(t[i].s, s)) return t[i].t;
    return 0;
}
static const char *type_name(Ty t) {
    static char b[4][12]; static int at; at = (at + 1) & 3;
    static const char *k[] = { "?", "pred", "b", "u", "s", "f", "bf" };
    if (TK(t) == K_PRED) return "pred";
    snprintf(b[at], 12, "%s%d", k[TK(t)], TB(t)); return b[at];
}
static int is_int(Ty t) { return TK(t) == K_U || TK(t) == K_S; }

// Table of the manual: an operand of an instruction of type t may be a register of type r
static int fits(Ty t, Ty r) {
    if (TB(t) != TB(r)) return 0;
    if (TK(t) == K_PRED || TK(r) == K_PRED) return TK(t) == TK(r);
    if (TK(t) == K_B || TK(r) == K_B) return 1;
    if (is_int(t) && is_int(r)) return 1;
    return TK(t) == TK(r);
}

// ---- operands ----------------------------------------------------------------------------------------------------------------
static int32_t room(PtxEntry *e, int size, int count) {
    uint32_t at = (e->reg_bytes + (uint32_t)size - 1) & ~((uint32_t)size - 1);
    e->reg_bytes = at + (uint32_t)(size * count);
    return (int32_t)at;
}

static int32_t constant(P *p, uint64_t v, int bits) {
    PtxEntry *e = p->e;
    if (bits < 64) v &= (1ull << bits) - 1;
    for (int i = e->nimm - 1; i >= 0 && i > e->nimm - 200; i--) if (e->imm[i] == v && TB(e->imm_ty[i]) == bits) return e->imm_at[i];
    if (e->nimm == p->capimm) {
        p->capimm = p->capimm ? 2 * p->capimm : 64;
        e->imm = realloc(e->imm, (size_t)p->capimm * 8); e->imm_at = realloc(e->imm_at, (size_t)p->capimm * 4); e->imm_ty = realloc(e->imm_ty, (size_t)p->capimm * 2);
    }
    e->imm[e->nimm] = v; e->imm_ty[e->nimm] = TY(K_B, bits); e->imm_at[e->nimm] = room(e, bits / 8, 1);
    return e->imm_at[e->nimm++];
}

static int32_t number(P *p, Ty t, int minus) {
    int bits = TB(t);
    if (p->tok == T_F32 || p->tok == T_F64) {
        int w = p->tok == T_F32 ? 32 : 64;
        if (w != bits || is_int(t) || TK(t) == K_PRED) bad(p, "a floating number of %d bits for an operand of type .%s", w, type_name(t));
        if (minus) bad(p, "the sign belongs into the digits of the number");
        uint64_t v = p->num; next(p); return constant(p, v, bits);
    }
    if (p->tok != T_INT) bad(p, "expected a number");
    if (TK(t) == K_F || TK(t) == K_BF || TK(t) == K_PRED) bad(p, "a whole number for an operand of type .%s", type_name(t));
    uint64_t v = p->num;
    if (minus ? v > (1ull << (bits - 1)) : bits < 64 && v >> bits) bad(p, "%s%llu does not fit into .%s", minus ? "-" : "", (unsigned long long)v, type_name(t));
    next(p);
    return constant(p, minus ? 0 - v : v, bits);
}

static int32_t reg_named(P *p, Ty *have) {
    int32_t place = -1;
    if (p->tok != T_ID) bad(p, "expected a register");
    Sym *q = reg_find(p, p->id, &place);
    if (!q) bad(p, is_special(p->id) ? "%s can only be read with mov" : "'%s' is not declared", p->id);
    *have = q->ty; next(p); return place;
}

static int32_t reg(P *p, Ty t) {
    Ty have; char name[300]; snprintf(name, sizeof name, "%s", p->id);
    int32_t place = reg_named(p, &have);
    if (!fits(t, have)) bad(p, "%s is a register of type .%s, the instruction needs .%s", name, type_name(have), type_name(t));
    return place;
}

static int32_t source(P *p, Ty t) {
    int minus = accept_ch(p, '-');
    if (minus || p->tok == T_INT || p->tok == T_F32 || p->tok == T_F64) return number(p, t, minus);
    return reg(p, t);
}

static Var *var_find(P *p, const char *s, int *space) {
    Sym *q = find(p->here, s);
    if (q && q->kind == S_LOCAL) { *space = SP_LOCAL; return &p->e->local[q->var]; }
    if (q && q->kind == S_PARAM) { *space = SP_PARAM; return &p->e->param[q->var]; }
    if (q) return 0;
    q = find(p->glob, s);
    if (q && q->kind == S_GLOBAL) { *space = p->m->global[q->var].space; return &p->m->global[q->var]; }
    return 0;
}

static int64_t offset(P *p) {
    int minus = 0;
    if (accept_ch(p, '+')) { if (accept_ch(p, '-')) minus = 1; }
    else if (accept_ch(p, '-')) minus = 1;
    else return 0;
    if (p->tok != T_INT) bad(p, "expected the offset of an address");
    if (p->num > 2147483648u || (!minus && p->num > 2147483647u)) bad(p, "the offset of an address has 32 bits");
    int64_t v = (int64_t)p->num; next(p); return minus ? -v : v;
}

// [register + offset], [name + offset]
static void address(P *p, Ins *i, int bytes) {
    need_ch(p, '[');
    if (p->tok != T_ID) bad(p, "expected a register or the name of a variable as address");
    char name[300]; snprintf(name, sizeof name, "%s", p->id);
    int space; Var *v = p->id[0] == '%' ? 0 : var_find(p, p->id, &space);
    if (v) {
        next(p);
        if (i->space != space) bad(p, "%s is not in the state space of the instruction", name);
        i->a = -1; i->off = offset(p);
        if (i->off < 0 || (uint64_t)(i->off + bytes) > v->size) bad(p, "%s has %llu bytes, the access reaches over its end", name, (unsigned long long)v->size);
        if (((uint64_t)i->off | v->align) % (uint64_t)bytes && (i->off + (int64_t)v->addr) % bytes) bad(p, "%s+%lld is not aligned for %d bytes", name, (long long)i->off, bytes);
        i->off += (int64_t)v->addr;
    } else {
        Ty have; i->a = reg_named(p, &have);
        if (TB(have) != 64 || TK(have) == K_F) bad(p, "%s: an address is a register of 64 bits, .b64 .u64 or .s64", name);
        i->off = offset(p);
    }
    need_ch(p, ']');
}

// ---- modifiers ----------------------------------------------------------------------------------------------------------------
static const char *mod(P *p) { return p->mod < p->nmods ? p->mods[p->mod] : ""; }
static int take(P *p, const char *s) { if (strcmp(mod(p), s)) return 0; p->mod++; return 1; }
static int take_of(P *p, const char *const *t) { for (int i = 0; t[i]; i++) if (take(p, t[i])) return i; return -1; }
static Ty take_type(P *p) {
    Ty t = type_of(mod(p));
    if (!t) bad(p, *mod(p) ? "%s: '.%s' is not a type or not known here" : "%s needs a type%s", p->opname, mod(p));
    p->mod++; return t;
}
static void mods_end(P *p) { if (p->mod < p->nmods) bad(p, "%s: '.%s' is not known here", p->opname, mod(p)); }
static void needs(P *p, int ptx, int sm, const char *what) {
    if (p->ptx < ptx) bad(p, "%s needs .version %d.%d", what, ptx / 10, ptx % 10);
    if (p->sm < sm) bad(p, "%s needs the target sm_%d", what, sm);
}

// ---- the table of plain instructions -------------------------------------------------------------------------------------------
// Operands: d result; a source, r source but no number; D result of 32 bits; u source of 32 bits; w result, W source of double
// width; p predicate as result, q as source
typedef struct { const char *name, *types, *args; uint8_t op, sub; } Row;
#define INTS "u16 u32 u64 s16 s32 s64"
static const Row ROWS[] = {
    { "add", INTS, "daa", I_ADD, 0 }, { "sub", INTS, "daa", I_SUB, 0 }, { "mul.lo", INTS, "daa", I_MULLO, 0 }, { "mul.hi", INTS, "daa", I_MULHI, 0 },
    { "mul.wide", "u16 u32 s16 s32", "waa", I_MULWIDE, 0 }, { "mad.lo", INTS, "daaa", I_MADLO, 0 }, { "mad.hi", INTS, "daaa", I_MADHI, 0 }, { "mad.wide", "u16 u32 s16 s32", "waaW", I_MADWIDE, 0 },
    { "div", INTS, "daa", I_DIV, 0 }, { "rem", INTS, "daa", I_REM, 0 }, { "abs", "s16 s32 s64", "dr", I_ABS, 0 }, { "neg", "s16 s32 s64", "dr", I_NEG, 0 },
    { "min", INTS, "daa", I_MIN, 0 }, { "max", INTS, "daa", I_MAX, 0 }, { "popc", "b32 b64", "Dr", I_POPC, 0 }, { "clz", "b32 b64", "Dr", I_CLZ, 0 }, { "brev", "b32 b64", "dr", I_BREV, 0 },
    { "bfe", "u32 u64 s32 s64", "dauu", I_BFE, 0 }, { "bfi", "b32 b64", "daauu", I_BFI, 0 },
    { "and", "b16 b32 b64", "daa", I_AND, 0 }, { "or", "b16 b32 b64", "daa", I_OR, 0 }, { "xor", "b16 b32 b64", "daa", I_XOR, 0 }, { "not", "b16 b32 b64 pred", "dr", I_NOT, 0 },
    { "and", "pred", "drr", I_AND, 0 }, { "or", "pred", "drr", I_OR, 0 }, { "xor", "pred", "drr", I_XOR, 0 },
    { "shl", "b16 b32 b64", "dau", I_SHL, 0 }, { "shr", "b16 b32 b64 " INTS, "dau", I_SHR, 0 },
    { "shf.l.clamp", "b32", "daau", I_SHFLC, 0 }, { "shf.r.clamp", "b32", "daau", I_SHFRC, 0 }, { "shf.l.wrap", "b32", "daau", I_SHFL, 0 }, { "shf.r.wrap", "b32", "daau", I_SHFR, 0 },
    { "prmt", "b32", "daaa", I_PRMT, 0 }, { "selp", "b16 b32 b64 " INTS " f32 f64", "daaq", I_SELP, 0 },
    { "add.rn", "f32 f64", "daa", I_ADD, 0 }, { "sub.rn", "f32 f64", "daa", I_SUB, 0 }, { "mul.rn", "f32 f64", "daa", I_MULLO, 0 }, { "div.rn", "f32 f64", "daa", I_DIV, 0 },
    { "fma.rn", "f32 f64", "daaa", I_FMA, 0 }, { "sqrt.rn", "f32 f64", "dr", I_SQRT, 0 }, { "rcp.rn", "f32 f64", "dr", I_RCP, 0 },
    { "min", "f32 f64", "daa", I_MIN, 0 }, { "max", "f32 f64", "daa", I_MAX, 0 }, { "neg", "f32 f64", "dr", I_NEG, 0 }, { "abs", "f32 f64", "dr", I_ABS, 0 }, { "copysign", "f32 f64", "daa", I_COPYSIGN, 0 },
    { "setp.eq", "b16 b32 b64 " INTS " f32 f64", "paa", I_SETP, CC_EQ }, { "setp.ne", "b16 b32 b64 " INTS " f32 f64", "paa", I_SETP, CC_NE },
    { "setp.lt", INTS " f32 f64", "paa", I_SETP, CC_LT }, { "setp.le", INTS " f32 f64", "paa", I_SETP, CC_LE }, { "setp.gt", INTS " f32 f64", "paa", I_SETP, CC_GT }, { "setp.ge", INTS " f32 f64", "paa", I_SETP, CC_GE },
    { "setp.lo", "u16 u32 u64", "paa", I_SETP, CC_LT }, { "setp.ls", "u16 u32 u64", "paa", I_SETP, CC_LE }, { "setp.hi", "u16 u32 u64", "paa", I_SETP, CC_GT }, { "setp.hs", "u16 u32 u64", "paa", I_SETP, CC_GE },
    { "setp.equ", "f32 f64", "paa", I_SETP, CC_EQU }, { "setp.neu", "f32 f64", "paa", I_SETP, CC_NEU }, { "setp.ltu", "f32 f64", "paa", I_SETP, CC_LTU }, { "setp.leu", "f32 f64", "paa", I_SETP, CC_LEU },
    { "setp.gtu", "f32 f64", "paa", I_SETP, CC_GTU }, { "setp.geu", "f32 f64", "paa", I_SETP, CC_GEU }, { "setp.num", "f32 f64", "paa", I_SETP, CC_NUM }, { "setp.nan", "f32 f64", "paa", I_SETP, CC_NAN },
    { 0, 0, 0, 0, 0 } };

static int has_word(const char *list, const char *w) {
    size_t n = strlen(w);
    if (!n) return 0;
    for (const char *s = list; (s = strstr(s, w)); s += n) if ((s == list || s[-1] == ' ') && (s[n] == ' ' || !s[n])) return 1;
    return 0;
}

static int plain(P *p, Ins *i) {
    char full[100]; int n = snprintf(full, sizeof full, "%s", p->opname), ftz = 0;
    for (int k = 0; k + 1 < p->nmods; k++) {
        // .ftz stands directly in front of the type
        if (k + 2 == p->nmods && !strcmp(p->mods[k], "ftz")) { ftz = 1; continue; }
        n += snprintf(full + n, sizeof full - (size_t)n, ".%s", p->mods[k]);
    }
    const char *ty = p->nmods ? p->mods[p->nmods - 1] : "";
    int named = 0;
    if (ftz && strcmp(ty, "f32")) bad(p, ".ftz belongs to .f32");
    if (ftz && (!strcmp(p->opname, "selp") || !strcmp(p->opname, "copysign"))) bad(p, "%s does not take .ftz", p->opname);
    for (const Row *r = ROWS; r->name; r++) {
        if (strcmp(r->name, full)) continue;
        named = 1;
        if (!has_word(r->types, ty)) continue;
        i->op = r->op; i->sub = r->sub; i->ty = i->ty2 = type_of(ty); i->ftz = (uint8_t)ftz;
        if (i->op == I_PRMT || !strncmp(full, "shf", 3)) needs(p, 31, 32, full);
        Ty two = TB(i->ty) <= 32 ? TY(TK(i->ty), 2 * TB(i->ty)) : 0;
        int32_t *in[4] = { &i->a, &i->b, &i->c, &i->d2 }; int k = 0;
        for (const char *a = r->args; *a; a++) {
            if (a != r->args) need_ch(p, ',');
            switch (*a) {
            case 'd': i->d = reg(p, i->ty); break;
            case 'D': i->d = reg(p, TY(K_U, 32)); break;
            case 'w': i->d = reg(p, two); break;
            case 'p': i->d = reg(p, TY(K_PRED, 1)); if (is_ch(p, '|')) bad(p, "setp with two results is not supported"); break;
            case 'a': *in[k++] = source(p, i->ty); break;
            case 'r': *in[k++] = reg(p, i->ty); break;
            case 'u': *in[k++] = source(p, TY(K_U, 32)); break;
            case 'W': *in[k++] = source(p, two); break;
            case 'q': *in[k++] = reg(p, TY(K_PRED, 1)); break;
            }
        }
        return 1;
    }
    if (!p->nmods && has_word("add sub min max neg abs mul mad fma div sqrt and or xor not shl shr setp selp copysign popc clz rem", full)) bad(p, "%s needs a type", full);
    // Valid PTX, but nothing that has to give the bits of the CPU may use it
    for (int k = 0; k < p->nmods; k++) if (!strcmp(p->mods[k], "approx") || !strcmp(p->mods[k], "full")) bad(p, "%s.%s is not exact", p->opname, p->mods[k]);
    if ((!strcmp(ty, "f32") || !strcmp(ty, "f64")) && has_word("add sub mul fma div sqrt", full)) bad(p, "%s.%s without .rn: the assembler may fuse it", full, ty);
    if (named) bad(p, "%s does not exist with the type .%s", full, ty);
    return 0;
}

// ---- the other instructions ---------------------------------------------------------------------------------------------------
static const char *const SCOPES[] = { "cta", "cluster", "gpu", "sys", 0 };

static int take_space(P *p, int constant_too) {
    if (take(p, "global")) return SP_GLOBAL;
    if (take(p, "local")) return SP_LOCAL;
    if (take(p, "param")) return SP_PARAM;
    if (take(p, "shared")) return SP_SHARED;
    if (constant_too && take(p, "const")) return SP_CONST;
    return SP_GENERIC;
}

// Registers of loads and stores may be wider than the type when both are whole numbers or bits
static int32_t wide_reg(P *p, Ty t, Ty *have) {
    char name[300]; snprintf(name, sizeof name, "%s", p->id);
    int32_t place = reg_named(p, have);
    if (fits(t, *have)) return place;
    if (TK(*have) == K_PRED || TK(*have) == K_F || TK(t) == K_F || TK(t) == K_BF || TB(*have) < TB(t)) bad(p, "%s is a register of type .%s, it cannot be used with .%s", name, type_name(*have), type_name(t));
    return place;
}

static Ty memory_type(P *p) {
    Ty t = take_type(p);
    if (TK(t) == K_PRED || TK(t) == K_BF || t == TY(K_F, 16)) bad(p, "%s does not exist with .%s", p->opname, type_name(t));
    return t;
}

static void semantics(P *p, const char *second, const char *third) {
    if (take(p, "relaxed") || take(p, second) || (third && take(p, third))) {
        needs(p, 60, 70, "an access with .relaxed, .acquire or .release");
        if (take_of(p, SCOPES) < 0) bad(p, "%s with a memory order needs a scope", p->opname);
        if (!strcmp(p->mods[p->mod - 1], "cluster")) needs(p, 78, 90, ".cluster");
    }
}

static void load(P *p, Ins *i) {
    i->op = I_LD;
    int before = p->mod; semantics(p, "acquire", 0); int ordered = p->mod != before;
    i->space = (uint8_t)take_space(p, 1);
    if (ordered && i->space != SP_GLOBAL && i->space != SP_GENERIC && i->space != SP_SHARED) bad(p, "a memory order exists only for .global and .shared");
    if (i->space == SP_GLOBAL && take(p, "nc")) needs(p, 31, 32, "ld.global.nc");
    i->ty = memory_type(p); mods_end(p);
    i->d = wide_reg(p, i->ty, &i->dreg); need_ch(p, ',');
    address(p, i, TB(i->ty) / 8);
}

static void store(P *p, Ins *i) {
    i->op = I_ST;
    int before = p->mod; semantics(p, "release", 0); int ordered = p->mod != before;
    i->space = (uint8_t)take_space(p, 0);
    if (i->space == SP_PARAM) bad(p, "the parameters of a kernel are read only");
    if (ordered && i->space != SP_GLOBAL && i->space != SP_GENERIC && i->space != SP_SHARED) bad(p, "a memory order exists only for .global and .shared");
    i->ty = memory_type(p); mods_end(p);
    address(p, i, TB(i->ty) / 8); need_ch(p, ',');
    if (p->tok == T_ID) i->b = wide_reg(p, i->ty, &i->sreg);
    else { i->b = source(p, i->ty); i->sreg = i->ty; }
}

static void atomic(P *p, Ins *i) {
    static const char *const ops[] = { "add", "min", "max", "and", "or", "xor", "exch", "cas", 0 };
    if (take(p, "relaxed") || take(p, "acquire") || take(p, "release") || take(p, "acq_rel")) needs(p, 60, 70, "an atomic operation with a memory order");
    int sc = take_of(p, SCOPES);
    if (sc == 1) needs(p, 78, 90, ".cluster"); else if (sc >= 0) needs(p, 60, 60, "the scope of an atomic operation");
    i->space = (uint8_t)take_space(p, 0);
    if (i->space == SP_LOCAL || i->space == SP_PARAM) bad(p, "atomic operations exist only for .global and .shared");
    int op = take_of(p, ops);
    if (op < 0) bad(p, "unknown atomic operation '.%s'", mod(p));
    i->ty = take_type(p); mods_end(p);
    const char *allowed = op == AT_ADD ? "u32 s32 u64" : op == AT_MIN || op == AT_MAX ? "u32 s32 u64 s64" : "b32 b64";
    if (!has_word(allowed, type_name(i->ty))) bad(p, "atom.%s does not exist with .%s", ops[op], type_name(i->ty));
    i->op = op == 7 ? I_CAS : I_ATOM; i->sub = (uint8_t)op;
    i->d = reg(p, i->ty); need_ch(p, ',');
    address(p, i, TB(i->ty) / 8); need_ch(p, ',');
    i->b = source(p, i->ty);
    if (op == 7) { need_ch(p, ','); i->c = source(p, i->ty); }
}

static void convert(P *p, Ins *i) {
    static const char *const irnd[] = { "rni", "rzi", "rmi", "rpi", 0 };
    static const char *const frnd[] = { "rn", "rz", "rm", "rp", 0 };
    int ir = take_of(p, irnd), fr = ir < 0 ? take_of(p, frnd) : -1;
    int ftz = take(p, "ftz");
    if (take(p, "sat")) bad(p, "cvt.sat is not supported");
    Ty d = take_type(p), s = take_type(p); mods_end(p);
    if (TK(d) == K_B || TK(s) == K_B) bad(p, "cvt has no types without a sign");
    int df = TK(d) == K_F || TK(d) == K_BF, sf = TK(s) == K_F || TK(s) == K_BF;
    int bf = TK(d) == K_BF || TK(s) == K_BF;
    if (bf) {
        if (d == TY(K_BF, 16) && s == TY(K_F, 32)) needs(p, 70, 80, "cvt.bf16.f32");
        else if (d == TY(K_F, 32) && s == TY(K_BF, 16)) needs(p, 71, 90, "cvt.f32.bf16");
        else bad(p, "cvt.%s.%s does not exist", type_name(d), type_name(s));
    }
    // Whole numbers from floating ones, and floating ones made whole, take .rni and so on; .rn and so on where a result has to be rounded
    int needs_ir = sf && (!df || d == s) , needs_fr = (df && !sf) || (df && sf && TB(d) < TB(s));
    if (needs_ir && ir < 0) bad(p, "cvt.%s.%s needs one of .rni .rzi .rmi .rpi", type_name(d), type_name(s));
    if (!needs_ir && ir >= 0) bad(p, "cvt.%s.%s does not take .%s", type_name(d), type_name(s), irnd[ir]);
    if (needs_fr && fr < 0) bad(p, "cvt.%s.%s needs one of .rn .rz .rm .rp", type_name(d), type_name(s));
    if (!needs_fr && fr >= 0) bad(p, "cvt.%s.%s does not take .%s", type_name(d), type_name(s), frnd[fr]);
    if (fr > 0) bad(p, "only .rn is supported");
    if (ftz && s != TY(K_F, 32) && d != TY(K_F, 32)) bad(p, ".ftz belongs to .f32");
    i->ftz = (uint8_t)ftz;
    i->op = I_CVT; i->ty = d; i->ty2 = s; i->rnd = (uint8_t)(ir >= 0 ? R_RNI + ir : fr >= 0 ? R_RN + fr : R_NONE);
    // f16 and bf16 live in registers .b16, other floating numbers need registers of their size
    char name[300]; snprintf(name, sizeof name, "%s", p->id);
    if (TK(d) == K_BF) { i->d = reg(p, TY(K_B, 16)); i->dreg = TY(K_B, 16); } else i->d = wide_reg(p, d, &i->dreg);
    need_ch(p, ',');
    if (TK(s) == K_BF) { i->a = reg(p, TY(K_B, 16)); i->sreg = TY(K_B, 16); } else i->a = wide_reg(p, s, &i->sreg);
    if (df && TB(i->dreg) != TB(d)) bad(p, "%s has not the size of .%s", name, type_name(d));
    if (sf && TB(i->sreg) != TB(s)) bad(p, "the source has not the size of .%s", type_name(s));
}

static int special(const char *s) {
    static const char *const t[] = { "%tid", "%ntid", "%ctaid", "%nctaid", 0 };
    for (int i = 0; t[i]; i++) if (!strcmp(t[i], s)) return i;
    return -1;
}

static void move(P *p, Ins *i) {
    Ty t = take_type(p); mods_end(p);
    if (TB(t) == 8 || TK(t) == K_BF || t == TY(K_F, 16)) bad(p, "mov does not exist with .%s", type_name(t));
    i->op = I_MOV; i->ty = i->ty2 = t;
    if (is_ch(p, '{')) {                                            // mov.b64 {low, high}, source
        if (t != TY(K_B, 64)) bad(p, "a pair of registers needs mov.b64");
        next(p); i->op = I_SPLIT; i->d = reg(p, TY(K_B, 32)); need_ch(p, ','); i->d2 = reg(p, TY(K_B, 32)); need_ch(p, '}');
        need_ch(p, ','); i->a = reg(p, t);
        if (i->d == i->d2) bad(p, "both halves go into the same register");
        return;
    }
    i->d = reg(p, t); need_ch(p, ',');
    if (is_ch(p, '{')) {
        if (t != TY(K_B, 64)) bad(p, "a pair of registers needs mov.b64");
        next(p); i->op = I_JOIN; i->a = reg(p, TY(K_B, 32)); need_ch(p, ','); i->b = reg(p, TY(K_B, 32)); need_ch(p, '}');
        return;
    }
    if (p->tok == T_ID && special(p->id) >= 0) {
        i->op = I_SREG; i->sub = (uint8_t)(special(p->id) * 3);
        if (t != TY(K_U, 32)) bad(p, "%s is read with mov.u32", p->id);
        next(p);
        if (is_dot(p, "x")) i->sub += 0; else if (is_dot(p, "y")) i->sub += 1; else if (is_dot(p, "z")) i->sub += 2; else bad(p, "expected .x, .y or .z");
        next(p); return;
    }
    if (p->tok == T_ID && p->id[0] != '%') {
        int space; char name[300]; snprintf(name, sizeof name, "%s", p->id);
        Var *v = var_find(p, p->id, &space);
        if (!v) bad(p, "'%s' is not declared", name);
        if (TB(t) != 64 || TK(t) == K_F) bad(p, "the address of %s has 64 bits", name);
        next(p); i->a = constant(p, v->addr + (uint64_t)offset(p), 64); return;
    }
    i->a = TK(t) == K_PRED ? reg(p, t) : source(p, t);
}

static void address_kind(P *p, Ins *i) {
    int to = take(p, "to"), space = take_space(p, 1);
    if (space == SP_GENERIC || space == SP_PARAM) bad(p, "cvta needs a state space");
    if (space == SP_SHARED || space == SP_CONST) bad(p, "cvta for this state space is not supported");
    Ty t = take_type(p); mods_end(p);
    if (t != TY(K_U, 64)) bad(p, "cvta works on .u64");
    i->ty = i->ty2 = t; i->op = space == SP_GLOBAL ? I_MOV : to ? I_TOLOCAL : I_TOGENERIC;
    i->d = reg(p, t); need_ch(p, ',');
    if (p->tok == T_ID && p->id[0] != '%') {
        int have; Var *v = var_find(p, p->id, &have);
        if (!v || have != space) bad(p, "'%s' is no variable of this state space", p->id);
        next(p); i->a = constant(p, v->addr, 64);
    } else i->a = reg(p, t);
}

// ---- jumps -----------------------------------------------------------------------------------------------------------------------
// The label of a jump becomes a number of a name first, then a place in the code
static int32_t label_ref(P *p) {
    if (p->tok != T_ID || p->id[0] == '%') bad(p, "expected a label");
    for (int i = p->nlabel - 1; i >= 0 && i > p->nlabel - 50; i--) if (!strcmp(p->label_name[i], p->id)) { next(p); return i; }
    if (p->nlabel == p->caplabel) {
        p->caplabel = p->caplabel ? 2 * p->caplabel : 64;
        p->label_name = realloc(p->label_name, (size_t)p->caplabel * sizeof(char *)); p->label_at = realloc(p->label_at, (size_t)p->caplabel * 4);
    }
    p->label_name[p->nlabel] = strdup(p->id); p->label_at[p->nlabel] = p->tline; next(p);
    return p->nlabel++;
}

static void instruction(P *p, int guard, int neg) {
    if (p->tok != T_ID) bad(p, "expected an instruction");
    if (strlen(p->id) >= sizeof p->opname) bad(p, "unknown instruction '%s'", p->id);
    strcpy(p->opname, p->id); next(p);
    p->nmods = p->mod = 0;
    while (p->tok == T_DOT && p->glued) {
        if (p->nmods == 12 || strlen(p->id) > 23) bad(p, "unknown modifier '.%s'", p->id);
        strcpy(p->mods[p->nmods++], p->id); next(p);
    }
    Ins t = { 0 }; t.d = t.a = t.b = t.c = t.d2 = -1; t.guard = guard; t.neg = (uint8_t)neg; t.line = p->tline;
    const char *o = p->opname;
    if (!strcmp(o, "ld")) load(p, &t);
    else if (!strcmp(o, "st")) store(p, &t);
    else if (!strcmp(o, "atom")) atomic(p, &t);
    else if (!strcmp(o, "cvt")) convert(p, &t);
    else if (!strcmp(o, "cvta")) address_kind(p, &t);
    else if (!strcmp(o, "mov")) move(p, &t);
    else if (!strcmp(o, "bra")) { take(p, "uni"); mods_end(p); t.op = I_BRA; t.target = label_ref(p); }
    else if (!strcmp(o, "brx")) {
        if (!take(p, "idx")) bad(p, "brx needs .idx");
        take(p, "uni"); mods_end(p); needs(p, 60, 30, "brx.idx");
        t.op = I_BRX; t.a = reg(p, TY(K_U, 32)); need_ch(p, ',');
        Sym *q = p->tok == T_ID ? find(p->here, p->id) : 0;
        if (!q || q->kind != S_TARGETS) bad(p, "expected the label of a .branchtargets in front of the jump");
        t.target = q->place; t.count = q->count; next(p);
    }
    else if (!strcmp(o, "ret")) { take(p, "uni"); mods_end(p); t.op = I_EXIT; }
    else if (!strcmp(o, "exit")) { mods_end(p); t.op = I_EXIT; }
    else if (!strcmp(o, "trap")) { mods_end(p); t.op = I_TRAP; }
    else if (!strcmp(o, "fence")) {
        if (!take(p, "sc") && !take(p, "acq_rel") && !take(p, "acquire") && !take(p, "release")) bad(p, "fence needs .sc, .acq_rel, .acquire or .release");
        needs(p, 60, 70, "fence");
        if (take_of(p, SCOPES) < 0) bad(p, "fence needs a scope");
        mods_end(p); t.op = I_FENCE;
    }
    else if (!plain(p, &t)) {
        for (int i = 0; WORDS[i]; i++) if (!strcmp(WORDS[i], o)) {
            char full[200]; int n = snprintf(full, sizeof full, "%s", o);
            for (int k = 0; k < p->nmods; k++) n += snprintf(full + n, sizeof full - (size_t)n, ".%s", p->mods[k]);
            bad(p, "%s: this form does not exist or is not supported by the interpreter", full);
        }
        bad(p, "unknown instruction '%s'", o);
    }
    need_ch(p, ';');
    PtxEntry *e = p->e;
    e->code = grow(e->code, e->ncode, &p->capcode, sizeof(Ins));
    e->code[e->ncode++] = t;
}

// ---- declarations ----------------------------------------------------------------------------------------------------------------
static uint64_t alignment(P *p) {
    if (!is_dot(p, "align")) return 0;
    next(p);
    if (p->tok != T_INT || !p->num || (p->num & (p->num - 1)) || p->num > 65536) bad(p, ".align needs a power of two");
    uint64_t a = p->num; next(p); return a;
}

static Ty declared_type(P *p) {
    if (p->tok != T_DOT) bad(p, "expected a type");
    Ty t = type_of(p->id); if (!t) bad(p, "'.%s' is not a type", p->id);
    next(p); return t;
}

static void registers(P *p) {
    Ty t = declared_type(p);
    if (TB(t) == 8 || TK(t) == K_BF) bad(p, "there are no registers of type .%s", type_name(t));
    int size = TB(t) == 1 ? 1 : TB(t) / 8;
    do {
        if (p->tok != T_ID || p->id[0] != '%') bad(p, "expected the name of a register");
        if (is_special(p->id)) bad(p, "%s is a register of the machine", p->id);
        char name[300]; strcpy(name, p->id); next(p);
        int count = 0;
        if (accept_ch(p, '<')) {
            if (p->tok != T_INT || !p->num || p->num > 10000000) bad(p, "expected the number of registers");
            count = (int)p->num; next(p); need_ch(p, '>');
        }
        // %r<9> declares %r0 to %r8
        int32_t place; if (!count && reg_find(p, name, &place)) bad(p, "'%s' is declared twice", name);
        size_t base = strlen(name);
        for (int k = 0; count && k < NHASH; k++) for (Sym *o = p->here[k]; o; o = o->next)
            if (o->kind == S_REG && !strncmp(o->name, name, base) && isdigit((unsigned char)o->name[base]) && strspn(o->name + base, "0123456789") == strlen(o->name + base) && atoll(o->name + base) < count) bad(p, "'%s' is declared twice", o->name);
        Sym *q = declare(p, p->here, name, count ? S_FAMILY : S_REG);
        q->ty = t; q->count = count; q->place = room(p->e, size, count ? count : 1);
    } while (accept_ch(p, ','));
    need_ch(p, ';');
}

static void local_variable(P *p) {
    uint64_t align = alignment(p);
    Ty t = declared_type(p);
    if (TB(t) == 1 || p->tok != T_ID) bad(p, "expected a variable");
    PtxEntry *e = p->e;
    e->local = grow(e->local, e->nlocal, &p->caplocal, sizeof(Var));
    Var *v = &e->local[e->nlocal]; memset(v, 0, sizeof *v);
    v->name = strdup(p->id); v->space = SP_LOCAL; v->size = TB(t) / 8; v->align = align ? align : v->size;
    if (v->align < v->size) bad(p, "the alignment is smaller than the type");
    declare(p, p->here, p->id, S_LOCAL)->var = e->nlocal++;
    next(p);
    if (accept_ch(p, '[')) {
        if (p->tok != T_INT || !p->num || p->num > (1u << 24)) bad(p, "expected the size of an array");
        v->size *= p->num; next(p); need_ch(p, ']');
    }
    need_ch(p, ';');
    v->offset = v->addr = (e->local_bytes + v->align - 1) & ~(v->align - 1);
    e->local_bytes = (uint32_t)(v->offset + v->size);
}

static void parameters(P *p) {
    PtxEntry *e = p->e;
    need_ch(p, '(');
    while (!is_ch(p, ')')) {
        if (!is_dot(p, "param")) bad(p, "expected .param");
        next(p);
        uint64_t align = alignment(p);
        Ty t = declared_type(p);
        if (TB(t) == 1) bad(p, "a predicate cannot be a parameter");
        if (is_dot(p, "ptr")) {
            needs(p, 22, 0, ".ptr");
            if (t != TY(K_U, 64) && t != TY(K_B, 64) && t != TY(K_S, 64)) bad(p, ".ptr belongs to a parameter of 64 bits");
            next(p);
            if (is_dot(p, "global") || is_dot(p, "const") || is_dot(p, "local") || is_dot(p, "shared")) next(p);
            alignment(p);
        }
        if (p->tok != T_ID) bad(p, "expected the name of a parameter");
        e->param = grow(e->param, e->nparam, &p->capparam, sizeof(Var));
        Var *v = &e->param[e->nparam]; memset(v, 0, sizeof *v);
        v->name = strdup(p->id); v->space = SP_PARAM; v->size = TB(t) / 8; v->align = align ? align : v->size;
        if (v->align > 128) bad(p, "the alignment of a parameter is at most 128");
        declare(p, p->here, p->id, S_PARAM)->var = e->nparam++;
        next(p);
        if (accept_ch(p, '[')) {
            if (p->tok != T_INT || !p->num || p->num > 65536) bad(p, "expected the size of an array");
            v->size *= p->num; next(p); need_ch(p, ']');
        }
        v->offset = v->addr = (e->param_bytes + v->align - 1) & ~(v->align - 1);
        e->param_bytes = (uint32_t)(v->offset + v->size);
        if (accept_ch(p, ',')) { if (is_ch(p, ')')) bad(p, "expected a parameter"); }
        else if (!is_ch(p, ')')) bad(p, "expected ',' or ')'");
    }
    next(p);
    uint32_t most = p->ptx >= 81 && p->sm >= 90 ? 32764 : 4352;
    if (e->param_bytes > most) bad(p, "%u bytes of parameters, %u are allowed", e->param_bytes, most);
}

static void branch_targets(P *p, Sym *q) {
    PtxEntry *e = p->e;
    q->place = e->ntargets; q->count = 0;
    do {
        e->targets = grow(e->targets, e->ntargets, &p->captargets, 4);
        int32_t l = label_ref(p);
        e->targets[e->ntargets++] = l; q->count++;
    } while (accept_ch(p, ','));
    need_ch(p, ';');
}

static void body(P *p) {
    int after_label = 0;
    need_ch(p, '{');
    while (!is_ch(p, '}')) {
        if (p->tok == T_DOT) {
            if (is_dot(p, "reg")) { next(p); registers(p); }
            else if (is_dot(p, "local")) { next(p); local_variable(p); }
            else if (is_dot(p, "pragma")) {
                next(p);
                if (p->tok != T_STR || strcmp(p->id, "nounroll")) bad(p, "unknown .pragma");
                if (!after_label) bad(p, "the pragma nounroll stands directly behind the label of the loop");
                next(p); need_ch(p, ';');
            } else bad(p, "'.%s' is not known inside of a kernel", p->id);
            continue;
        }
        if (is_ch(p, '@')) {
            next(p); int neg = accept_ch(p, '!'); int32_t g = reg(p, TY(K_PRED, 1));
            instruction(p, g, neg); after_label = 0; continue;
        }
        if (p->tok != T_ID) bad(p, "expected an instruction");
        // A name in front of a colon is a label
        const char *s = p->p; while (s < p->end && (*s == ' ' || *s == '\t')) s++;
        if (s < p->end && *s == ':') {
            Sym *q = declare(p, p->here, p->id, S_LABEL);
            next(p); next(p);
            if (is_dot(p, "branchtargets")) { next(p); q->kind = S_TARGETS; branch_targets(p, q); after_label = 0; }
            else { q->place = p->e->ncode; after_label = 1; }
            continue;
        }
        instruction(p, -1, 0); after_label = 0;
    }
    next(p);
    PtxEntry *e = p->e;
    if (!e->ncode || e->code[e->ncode - 1].op > I_TRAP || e->code[e->ncode - 1].guard >= 0) bad(p, "the kernel does not end with ret, exit or a jump");
}

// ---- checks of a whole kernel ----------------------------------------------------------------------------------------------------
static void resolve(P *p) {
    PtxEntry *e = p->e;
    int32_t *at = malloc((size_t)(p->nlabel + 1) * 4);
    for (int i = 0; i < p->nlabel; i++) {
        Sym *q = find(p->here, p->label_name[i]);
        p->tline = p->label_at[i];
        if (!q || q->kind != S_LABEL) { free(at); bad(p, "there is no label '%s'", p->label_name[i]); }
        if (q->place >= e->ncode) { free(at); bad(p, "nothing stands behind the label '%s'", p->label_name[i]); }
        at[i] = q->place;
    }
    for (int i = 0; i < e->ncode; i++) if (e->code[i].op == I_BRA) e->code[i].target = at[e->code[i].target];
    for (int i = 0; i < e->ntargets; i++) e->targets[i] = at[e->targets[i]];
    free(at);
}

#define SETBIT(w, i) ((w)[(i) >> 6] |= 1ull << ((i) & 63))
#define HASBIT(w, i) ((w)[(i) >> 6] >> ((i) & 63) & 1)

static void flow(uint64_t *to, uint8_t *known, const uint64_t *from, size_t words, int *again) {
    if (!*known) { memcpy(to, from, words * 8); *known = 1; *again = 1; return; }
    for (size_t w = 0; w < words; w++) { uint64_t v = to[w] & from[w]; if (v != to[w]) { to[w] = v; *again = 1; } }
}

// Every register has to be written on every way to where it is read. Bits stand for places of registers
static void check_written(P *p) {
    PtxEntry *e = p->e;
    int n = e->ncode; size_t words = e->reg_bytes / 64 + 1;
    uint8_t *leader = calloc((size_t)n + 1, 1);
    leader[0] = 1;
    for (int i = 0; i < n; i++) {
        Ins *c = &e->code[i];
        if (c->op <= I_TRAP) leader[i + 1] = 1;
        if (c->op == I_BRA) leader[c->target] = 1;
        if (c->op == I_BRX) for (int k = 0; k < c->count; k++) leader[e->targets[c->target + k]] = 1;
    }
    int *block = malloc((size_t)(n + 1) * sizeof(int)), nb = 0;
    for (int i = 0; i < n; i++) { if (leader[i]) nb++; block[i] = nb - 1; }
    uint64_t *in = calloc((size_t)nb * words, 8), *now = malloc(words * 8);
    uint8_t *known = calloc((size_t)nb, 1);
    for (int i = 0; i < e->nimm; i++) SETBIT(in, e->imm_at[i]);
    known[0] = 1;
    char msg[200] = ""; int bad_line = 0;
    for (int again = 1, last = 0; again || last;) {
        // One more round after nothing changes any more finds the mistakes
        if (!again) last = 2;
        again = 0;
        for (int i = 0; i < n;) {
            int b = block[i], j = i;
            if (!known[b]) { while (j < n && block[j] == b) j++; i = j; continue; }
            memcpy(now, in + (size_t)b * words, words * 8);
            for (; j < n && block[j] == b; j++) {
                Ins *c = &e->code[j];
                if (last == 2) {
                    int32_t r[4] = { c->a, c->b, c->c, c->guard };
                    if (c->op == I_BFI) r[3] = c->d2;
                    for (int k = 0; k < 4; k++) if (r[k] >= 0 && !HASBIT(now, r[k]) && !msg[0]) { snprintf(msg, sizeof msg, "a register is read that is not written on every way to this place"); bad_line = c->line; }
                }
                if (c->guard < 0 && c->d >= 0) { SETBIT(now, c->d); if (c->op == I_SPLIT) SETBIT(now, c->d2); }
                if (c->op == I_BRA) flow(in + (size_t)block[c->target] * words, &known[block[c->target]], now, words, &again);
                if (c->op == I_BRX) for (int k = 0; k < c->count; k++) { int t = block[e->targets[c->target + k]]; flow(in + (size_t)t * words, &known[t], now, words, &again); }
            }
            Ins *c = &e->code[j - 1];
            if (j < n && (c->op > I_TRAP || c->guard >= 0)) flow(in + (size_t)block[j] * words, &known[block[j]], now, words, &again);
            i = j;
        }
        if (last == 2) break;
        if (!again) last = 1;
    }
    free(leader); free(block); free(in); free(now); free(known);
    if (msg[0]) { p->tline = bad_line; bad(p, "%s", msg); }
}

// ---- the module --------------------------------------------------------------------------------------------------------------------
static void global_variable(P *p, int space) {
    PtxModule *m = p->m;
    uint64_t align = alignment(p);
    Ty t = declared_type(p);
    if (TB(t) == 1 || TK(t) == K_BF || t == TY(K_F, 16) || p->tok != T_ID) bad(p, "expected a variable");
    m->global = realloc(m->global, (size_t)(m->nglobal + 1) * sizeof(Var));
    Var *v = &m->global[m->nglobal]; memset(v, 0, sizeof *v);
    v->name = strdup(p->id); v->space = space; v->size = TB(t) / 8; v->align = align ? align : v->size;
    if (v->align < v->size) bad(p, "the alignment is smaller than the type");
    declare(p, p->glob, p->id, S_GLOBAL)->var = m->nglobal++;
    next(p);
    uint64_t each = v->size, n = 1;
    if (accept_ch(p, '[')) {
        if (p->tok != T_INT || !p->num || p->num > (1u << 28)) bad(p, "expected the size of an array");
        n = p->num; v->size *= n; next(p); need_ch(p, ']');
    }
    uint8_t *host = 0;
    if (p->mem) { v->addr = p->mem->alloc(p->mem->user, v->size, v->align, &host); if (!host) bad(p, "no memory for %s", v->name); memset(host, 0, v->size); }
    if (accept_ch(p, '=')) {
        int list = accept_ch(p, '{'); uint64_t i = 0;
        do {
            int minus = accept_ch(p, '-');
            if (p->tok != T_INT || TK(t) == K_F) bad(p, "expected a whole number");
            if (minus ? p->num > (1ull << (8 * each - 1)) : each < 8 && p->num >> (8 * each)) bad(p, "the number does not fit into .%s", type_name(t));
            if (i >= n) bad(p, "more numbers than the variable has elements");
            uint64_t x = minus ? 0 - p->num : p->num;
            if (host) memcpy(host + i * each, &x, each);
            i++; next(p);
        } while (list && accept_ch(p, ','));
        if (list) need_ch(p, '}');
    }
    need_ch(p, ';');
}

static void entry(P *p) {
    PtxModule *m = p->m;
    if (p->tok != T_ID) bad(p, "expected the name of the kernel");
    declare(p, p->glob, p->id, S_ENTRY);
    m->entry = realloc(m->entry, (size_t)(m->nentry + 1) * sizeof(PtxEntry));
    p->e = &m->entry[m->nentry++]; memset(p->e, 0, sizeof(PtxEntry));
    p->e->name = strdup(p->id); next(p);
    p->capcode = p->captargets = p->capimm = p->caplocal = p->capparam = 0;
    if (is_ch(p, '(')) parameters(p);
    body(p);
    resolve(p);
    check_written(p);
    forget(p->here);
    for (int i = 0; i < p->nlabel; i++) free(p->label_name[i]);
    p->nlabel = 0;
}

static int decimal(P *p, const char *what) {
    while (p->p < p->end && isspace((unsigned char)*p->p)) { if (*p->p == '\n') p->line++; p->p++; }
    int a = 0, b = 0, n = 0;
    p->tline = p->line;
    if (sscanf(p->p, "%d.%d%n", &a, &b, &n) != 2 || !n) bad(p, "%s needs a number like 7.0", what);
    p->p += n; next(p); return a * 10 + b;
}

static void module(P *p) {
    static const struct { int sm, ptx; } first[] = { { 70, 60 }, { 72, 61 }, { 75, 63 }, { 80, 70 }, { 86, 71 }, { 87, 74 }, { 88, 90 }, { 89, 78 }, { 90, 78 }, { 100, 86 }, { 101, 86 }, { 103, 88 }, { 120, 87 }, { 121, 88 }, { 0, 0 } };
    next(p);
    if (!is_dot(p, "version")) bad(p, "a module begins with .version");
    p->ptx = decimal(p, ".version");
    if (!is_dot(p, "target")) bad(p, "expected .target behind .version");
    next(p);
    if (p->tok != T_ID || strncmp(p->id, "sm_", 3)) bad(p, "expected the target, like sm_80");
    p->sm = atoi(p->id + 3);
    int i = 0; while (first[i].sm && first[i].sm != p->sm) i++;
    if (!first[i].sm) bad(p, "unknown target %s", p->id);
    if (p->ptx < first[i].ptx) bad(p, "sm_%d needs .version %d.%d or later", p->sm, first[i].ptx / 10, first[i].ptx % 10);
    if (p->card && p->sm > p->card) bad(p, "the card is sm_%d, this text is for sm_%d", p->card, p->sm);
    next(p);
    if (!is_dot(p, "address_size")) bad(p, "expected .address_size behind .target");
    next(p);
    if (p->tok != T_INT || p->num != 64) bad(p, "only .address_size 64 is supported");
    next(p);
    while (p->tok != T_END) {
        int linked = 0;
        while (is_dot(p, "visible") || is_dot(p, "weak") || is_dot(p, "internal")) { linked = 1; next(p); }
        if (is_dot(p, "entry")) { next(p); entry(p); }
        else if (is_dot(p, "global")) { next(p); global_variable(p, SP_GLOBAL); }
        else if (is_dot(p, "const")) { next(p); global_variable(p, SP_CONST); }
        else bad(p, linked ? "expected .entry or a variable" : "expected .entry, .global or .const");
    }
    if (!p->m->nentry) bad(p, "the module has no kernel");
}

PtxModule *ptx_load(const char *text, size_t size, int sm, const PtxMemory *mem, char *log, size_t log_size) {
    P *p = calloc(1, sizeof *p);
    if (log_size) log[0] = 0;
    char *copy = malloc(size + 1); memcpy(copy, text, size); copy[size] = 0;    // the driver reads up to the zero byte
    p->p = copy; p->end = copy + strlen(copy); p->line = 1; p->card = sm; p->mem = mem; p->log = log; p->log_size = log_size;
    PtxModule *m = p->m = calloc(1, sizeof *m);
    if (setjmp(p->fail)) { ptx_free(m); m = 0; } else module(p);
    forget(p->here); forget(p->glob);
    for (int i = 0; i < p->nlabel; i++) free(p->label_name[i]);
    free(p->label_name); free(p->label_at); free(copy); free(p);
    return m;
}

static void free_vars(Var *v, int n) { for (int i = 0; i < n; i++) free(v[i].name); free(v); }
void ptx_free(PtxModule *m) {
    if (!m) return;
    for (int i = 0; i < m->nentry; i++) {
        PtxEntry *e = &m->entry[i];
        free_vars(e->param, e->nparam); free_vars(e->local, e->nlocal);
        free(e->name); free(e->code); free(e->targets); free(e->imm); free(e->imm_at); free(e->imm_ty);
    }
    free_vars(m->global, m->nglobal); free(m->entry); free(m);
}
PtxEntry *ptx_entry(PtxModule *m, const char *name) { for (int i = 0; i < m->nentry; i++) if (!strcmp(m->entry[i].name, name)) return &m->entry[i]; return 0; }
PtxEntry *ptx_entry_at(PtxModule *m, int i) { return i < m->nentry ? &m->entry[i] : 0; }
const char *ptx_entry_name(PtxEntry *e) { return e->name; }
int ptx_params(PtxEntry *e, uint32_t *bytes) { if (bytes) *bytes = e->param_bytes; return e->nparam; }
void ptx_param(PtxEntry *e, int i, uint32_t *offset, uint32_t *size) { *offset = (uint32_t)e->param[i].offset; *size = (uint32_t)e->param[i].size; }
