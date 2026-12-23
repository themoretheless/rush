// Test harness: an evaluator of RIR text that shares no code with the compiler.
//
//   eval [-q] A.rir            runs every function whose name starts with "main", prints what happened
//   eval -d A.rir B.rir ...    pairs: runs both files and reports every difference
//
// It is strict where a machine is not: every access must lie inside one block of memory, a store must not hit
// what a load marked `ro` has read, and a sticky flag must not be read across a call.
#include <math.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t i64;
typedef uint64_t u64;
typedef union {
    i64 x; int32_t w; float s; double d;
    uint8_t b[16]; int8_t sb[16]; uint16_t h[8]; int16_t sh[8]; uint32_t u[4]; int32_t i[4]; u64 q[2]; i64 l[2];
    float f[4]; double e[2];
} V;

enum { NONE, I32, I64, F32, F64, VEC };
enum { M_U8, M_I8, M_U16, M_I16, M_U32, M_I32, M_I64, M_F16, M_BF16, M_F32, M_F64, M_VEC };

#define OPS(X) X(const) X(param) X(proj) X(phi) X(slot) X(addr) X(undef) \
    X(add) X(sub) X(mul) X(and) X(or) X(xor) X(shl) X(shr) X(sar) X(ror) X(sdiv) X(udiv) X(srem) X(urem) X(smulh) X(umulh) \
    X(smin) X(smax) X(umin) X(umax) X(neg) X(not) X(clz) X(ctz) X(popcnt) X(bswap) X(rbit) X(abs) X(sext8) X(sext16) X(zext8) X(zext16) \
    X(sext) X(zext) X(trunc) X(saddt) X(ssubt) X(smult) X(uaddt) X(usubt) X(umult) \
    X(fadd) X(fsub) X(fmul) X(fdiv) X(fmin) X(fmax) X(fneg) X(fabs) X(fsqrt) X(ffloor) X(fceil) X(ftrunc) X(fround) X(fma) X(fms) X(fnma) \
    X(sitof) X(uitof) X(ftosi) X(ftoui) X(fext) X(fcut) X(bits) X(icmp) X(fcmp) X(select) X(load) X(store) X(mcopy) X(mfill) \
    X(aload) X(astore) X(aadd) X(aand) X(aor) X(axor) X(aswap) X(acas) X(fence) X(extent) X(chkidx) X(chk) X(call) X(callp) X(callx) \
    X(br) X(jmp) X(ret) X(switch) X(trap) X(unreachable) \
    X(vsplat) X(vext) X(vins) X(vadd) X(vsub) X(vmul) X(vmla) X(vand) X(vor) X(vxor) X(vnot) X(vbsl) X(vshl) X(vshr) X(vsar) \
    X(vcmeq) X(vcmgt) X(vcmge) X(vcmhi) X(vcmhs) X(vsmin) X(vsmax) X(vumin) X(vumax) X(vneg) X(vabs) X(vaddv) X(vsminv) X(vsmaxv) X(vuminv) X(vumaxv) \
    X(vtbl) X(vzip1) X(vzip2) X(vuzp1) X(vuzp2) X(vrev) X(vcnt) X(vextq) X(vsxtl) X(vuxtl) X(vxtn) X(vshrn) X(vaddp) X(vsdot) X(vudot) \
    X(vfadd) X(vfsub) X(vfmul) X(vfdiv) X(vfma) X(vfnma) X(vfneg) X(vfabs) X(vfsqrt) X(vfmin) X(vfmax) X(vfcmeq) X(vfcmgt) X(vfcmge) \
    X(vfaddv) X(vfminv) X(vfmaxv) X(vffloor) X(vfceil) X(vftrunc) X(vfround) X(vsitof) X(vuitof) X(vftosi) X(vftoui) X(vfext) X(vfcut) \
    X(vsqadd) X(vsqsub) X(vuqadd) X(vuqsub) X(vsqxtn) X(vuqxtn) X(vsqxtun) X(qcclr) X(chkqc) X(prefetch) \
    X(loadn) X(storen)
enum {
#define X(n) O_##n,
    OPS(X)
#undef X
    O_LAST
};
static const char* const op_names[] = {
#define X(n) #n,
    OPS(X)
#undef X
};

typedef struct { int op, ty, k, cc, from, scale, ro, nt, tag, site, n; int r, a, b, c; i64 x; int* list; int name; } Ins;
typedef struct { int start, end, id; } Blk;                 // instructions [start, end)
typedef struct { int reg; V v; } Lit;
typedef struct {
    int name, np, nr, ptypes[32], rtypes[32], regs, nb, nl;
    Blk* blk; Lit* lit;
} Fn;
typedef struct { int name; i64 size; int mode, align, nrel; uint8_t* bytes; i64* rel; int* relname; uint8_t* at; } Dat;
typedef struct { char* names[4096]; int nn; Ins* ins; int ni, ci; Fn* fn; int nf; Dat* dat; int nd; const char* file; } Mod;

static const char* p;
static int line;
static Mod* M;

static void die(const char* f, ...) {
    va_list a; va_start(a, f);
    fprintf(stderr, "%s:%d: ", M ? M->file : "", line); vfprintf(stderr, f, a); fprintf(stderr, "\n"); exit(2);
}

// ---- reader ---------------------------------------------------------------------
static void ws(void) { for (;; p++) { if (*p == '\n') line++; else if (*p == ';') { while (*p && *p != '\n') p++; p--; } else if (*p != ' ' && *p != '\t' && *p != '\r') return; } }
static void bl(void) { while (*p == ' ' || *p == '\t') p++; }
static int opt(char c) { bl(); if (*p == c) { p++; return 1; } return 0; }
static void need(char c) { if (!opt(c)) die("expected '%c', found '%.20s'", c, p); }
static int isw(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '$'; }
static char wbuf[256];
static char* word(void) { bl(); int n = 0; while (isw(*p) && n < 255) wbuf[n++] = *p++; wbuf[n] = 0; return wbuf; }
static i64 num(void) {
    bl(); int neg = opt('-'); if (!neg) opt('+');
    u64 v = 0; if (!(*p >= '0' && *p <= '9')) die("expected a number, found '%.20s'", p);
    if (p[0] == '0' && p[1] == 'x') { p += 2; while (isw(*p)) { int c = *p++; v = v * 16 + (c <= '9' ? c - '0' : (c & 31) + 9); } }
    else while (*p >= '0' && *p <= '9') v = v * 10 + (*p++ - '0');
    return neg ? -v : v;
}
static int intern(const char* s) { for (int i = 0; i < M->nn; i++) if (!strcmp(M->names[i], s)) return i; M->names[M->nn] = strdup(s); return M->nn++; }
static int name(void) { need('@'); int n = 0; while (isw(*p) || *p == '.') wbuf[n++] = *p++; wbuf[n] = 0; return intern(wbuf); }
static int type(const char* w) { return !strcmp(w, "i32") ? I32 : !strcmp(w, "i64") ? I64 : !strcmp(w, "f32") ? F32 : !strcmp(w, "f64") ? F64 : !strcmp(w, "v") ? VEC : NONE; }
static int memfmt(const char* w) { static const char* n[] = { "u8", "i8", "u16", "i16", "u32", "i32", "i64", "f16", "bf16", "f32", "f64", "v" }; for (int i = 0; i < 12; i++) if (!strcmp(w, n[i])) return i; die("unknown format %s", w); return 0; }

static int *regmap, nregmap, *blkmap, nblkmap;
static Fn* F;
static int reg_of(i64 n) {
    if (n >= nregmap) { int m = (int)n * 2 + 64; regmap = realloc(regmap, m * sizeof(int)); for (int i = nregmap; i < m; i++) regmap[i] = -1; nregmap = m; }
    if (regmap[n] < 0) regmap[n] = F->regs++;
    return regmap[n];
}
static int blk_of(i64 n) {
    if (n >= nblkmap) { int m = (int)n * 2 + 64; blkmap = realloc(blkmap, m * sizeof(int)); for (int i = nblkmap; i < m; i++) blkmap[i] = -1; nblkmap = m; }
    if (blkmap[n] < 0) { blkmap[n] = F->nb; F->blk = realloc(F->blk, (F->nb + 1) * sizeof(Blk)); F->blk[F->nb].start = -1; F->blk[F->nb].id = (int)n; F->nb++; }
    return blkmap[n];
}
static int rblk(void) { need('b'); return blk_of(num()); }
static int val(int ty) {
    bl();
    if (*p == '%') { p++; return reg_of(num()); }
    if (*p == 'n') { word(); return -1; }
    V v; memset(&v, 0, sizeof v); v.x = num();
    F->lit = realloc(F->lit, (F->nl + 1) * sizeof(Lit)); F->lit[F->nl].reg = F->regs; F->lit[F->nl++].v = v;
    return F->regs++;
}
static void place(Ins* v) {
    v->a = val(I64); need('['); bl(); v->b = -1; v->scale = 0; v->x = 0;
    if (*p == '%') { v->b = val(I64); if (opt('*')) { i64 s = num(); while ((1 << v->scale) < s) v->scale++; } }
    bl(); if (*p != ']') v->x = num();
    need(']');
    for (;;) { bl(); if (!(*p >= 'a' && *p <= 'z')) return; char* w = word(); if (!strcmp(w, "ro")) v->ro = 1; else if (!strcmp(w, "nt")) v->nt = 1; else if (!strcmp(w, "any")) { /* the bytes exist, nobody may have written them */ } else if (!strcmp(w, "tag")) v->tag = (int)num(); else die("unknown flag %s", w); }
}
static void add_list(Ins* v, int* cap, int x) { if (v->n == *cap) { *cap = *cap * 2 + 4; v->list = realloc(v->list, *cap * sizeof(int)); } v->list[v->n++] = x; }
static void attrs(void) { for (;;) { bl(); if (!(*p >= 'a' && *p <= 'z')) return; if (!strcmp(word(), "vararg")) num(); } }

static int shape_of(const char* w) { return !strcmp(w, "16b") ? 0 : !strcmp(w, "8h") ? 1 : !strcmp(w, "4s") ? 2 : !strcmp(w, "2d") ? 3 : (die("unknown shape %s", w), 0); }
static int arity(int op) {
    if (op >= O_add && op <= O_umax) return 2;
    if (op >= O_neg && op <= O_trunc) return 1;
    if (op >= O_saddt && op <= O_umult) return 2;
    if (op >= O_fadd && op <= O_fmax) return 2;
    if (op >= O_fneg && op <= O_fround) return 1;
    if (op >= O_fma && op <= O_fnma) return 3;
    if (op >= O_sitof && op <= O_bits) return 1;
    switch (op) {
    case O_icmp: case O_fcmp: return 2;
    case O_select: case O_mcopy: case O_mfill: case O_acas: return 3;
    case O_aload: return 1;
    case O_astore: case O_aadd: case O_aand: case O_aor: case O_axor: case O_aswap: return 2;
    case O_chkidx: case O_extent: return 2; case O_chk: return 1;
    case O_vsplat: case O_vext: case O_vnot: case O_vshl: case O_vshr: case O_vsar: case O_vneg: case O_vabs: case O_vaddv: case O_vsminv: case O_vsmaxv: case O_vuminv: case O_vumaxv:
    case O_vrev: case O_vcnt: case O_vsxtl: case O_vuxtl: case O_vshrn: case O_vfneg: case O_vfabs: case O_vfsqrt: case O_vfaddv: case O_vfminv: case O_vfmaxv: case O_vffloor: case O_vfceil:
    case O_vftrunc: case O_vfround: case O_vsitof: case O_vuitof: case O_vftosi: case O_vftoui: case O_vfext: case O_prefetch: return 1;
    case O_vmla: case O_vbsl: case O_vsdot: case O_vudot: case O_vfma: case O_vfnma: return 3;
    }
    if (op >= O_vsplat && op <= O_vsqxtun) return 2;
    return 0;
}
static int has_count(int op) { return op == O_vext || op == O_vins || op == O_vshl || op == O_vshr || op == O_vsar || op == O_vrev || op == O_vextq || op == O_vsxtl || op == O_vuxtl || op == O_vshrn || op == O_vfext || op == O_extent; }

static void ins(void) {
    if (M->ni == M->ci) { M->ci = M->ci * 2 + 256; M->ins = realloc(M->ins, M->ci * sizeof(Ins)); }
    Ins* v = &M->ins[M->ni]; memset(v, 0, sizeof *v); v->a = v->b = v->c = v->r = -1; v->site = -1;
    int num_ = -1, cap = 0;
    if (opt('%')) { num_ = (int)num(); need('='); }
    char* w = word(); int op = 0; while (op < O_LAST && strcmp(w, op_names[op])) op++;
    if (op == O_LAST) die("unknown operation %s", w);
    v->op = op;
    if (op == O_icmp || op == O_fcmp) {
        static const char* cc[] = { "eq", "ne", "lt", "le", "gt", "ge", "ult", "ule", "ugt", "uge" };
        need('.'); w = word(); while (v->cc < 10 && strcmp(w, cc[v->cc])) v->cc++; need('.'); v->from = type(word()); v->ty = I32;
    } else if (op == O_load || op == O_store) {
        need('.'); v->k = memfmt(word()); if (op == O_load) v->ty = v->k <= M_I64 ? I64 : v->k <= M_F32 ? F32 : v->k == M_F64 ? F64 : VEC;
        if (opt('.')) v->ty = type(word());
    } else {
        if (num_ >= 0) { need('.'); v->ty = type(word()); }
        if ((op >= O_sitof && op <= O_ftoui) || op == O_bits) { need('.'); v->from = type(word()); }
        if ((op >= O_vsplat && op <= O_vsqxtun) || op == O_loadn || op == O_storen) { need('.'); v->k = shape_of(word()); }
    }
    int want = v->from ? v->from : v->ty ? v->ty : I64;
    if (op == O_const || op == O_param) v->x = num();
    else if (op == O_phi) while (opt('[')) { add_list(v, &cap, rblk()); add_list(v, &cap, val(v->ty)); need(']'); }
    else if (op == O_slot) { v->x = num(); word(); v->k = (int)num(); }
    else if (op == O_addr) v->name = name();
    else if (op == O_proj) {
        v->a = val(I64); need(','); v->x = num();
        // Behind a load of records: the same load for another field, nothing stands between the two
        for (int i = M->ni - 1; i >= 0 && (M->ins[i].op == O_loadn); i--) if (M->ins[i].r == v->a && !M->ins[i].scale) { v->op = O_loadn; v->k = M->ins[i].k; v->a = M->ins[i].a; v->scale = (int)v->x; v->x = M->ins[i].x; break; }
    }
    else if (op == O_loadn) { v->a = val(I64); need(','); v->x = num(); bl(); if (*p == 'a') word(); }
    else if (op == O_storen) { do add_list(v, &cap, val(I64)); while (opt(',')); }
    else if (op == O_load) place(v);
    else if (op == O_store) { v->c = val(v->k <= M_I64 ? I64 : v->k <= M_F32 ? F32 : F64); need(','); place(v); }
    else if (op == O_call || op == O_callp || op == O_callx) {
        if (op != O_callp) v->name = name();
        need('('); while (!opt(')')) { add_list(v, &cap, val(I64)); opt(','); } attrs();
    } else if (op == O_br) { v->a = val(I32); need(','); v->b = rblk(); need(','); v->c = rblk(); }
    else if (op == O_jmp) v->b = rblk();
    else if (op == O_ret) { bl(); while (*p != '\n' && *p != ';' && *p != '}' && *p) { add_list(v, &cap, val(I64)); if (!opt(',')) break; bl(); } }
    else if (op == O_switch) { v->a = val(I64); need(','); v->c = rblk(); v->x = 0; static i64 keys[4096]; while (opt('[')) { keys[v->n / 2] = num(); add_list(v, &cap, 0); add_list(v, &cap, rblk()); need(']'); }
        i64* ks = malloc(8 * (v->n / 2 + 1)); memcpy(ks, keys, 8 * (v->n / 2)); v->x = (i64)ks; }
    else if (op == O_trap || op == O_chkqc) { word(); v->site = (int)num(); }
    else {
        int n = arity(op);
        for (int i = 0; i < n; i++) { if (i) need(','); int u = val(op == O_select && i == 0 ? I32 : want); if (i == 0) v->a = u; else if (i == 1) v->b = u; else v->c = u; }
        if ((op >= O_saddt && op <= O_umult) || op == O_chk || op == O_chkidx) { need(','); word(); v->site = (int)num(); }
        else if (has_count(op)) { need(','); v->x = num(); }
    }
    if (num_ >= 0) v->r = reg_of(num_);
    M->ni++;
}

static int types(int* t) { int n = 0; need('('); while (!opt(')')) { t[n++] = type(word()); opt(','); } return n; }
static void func(void) {
    M->fn = realloc(M->fn, (M->nf + 1) * sizeof(Fn)); F = &M->fn[M->nf++]; memset(F, 0, sizeof *F);
    F->name = name(); F->np = types(F->ptypes); need('-'); need('>'); F->nr = types(F->rtypes); attrs(); need('{');
    for (int i = 0; i < nregmap; i++) regmap[i] = -1;
    for (int i = 0; i < nblkmap; i++) blkmap[i] = -1;
    int cur = -1;
    for (;;) {
        ws(); if (opt('}')) break;
        if (*p == 'b' && p[1] >= '0' && p[1] <= '9') { if (cur >= 0) F->blk[cur].end = M->ni; cur = rblk(); need(':'); F->blk[cur].start = M->ni; const char* q = p; if (strcmp(word(), "independent")) p = q; }
        else { if (cur < 0) die("instruction outside of a block"); ins(); }
    }
    if (cur >= 0) F->blk[cur].end = M->ni;
    for (int i = 0; i < F->nb; i++) if (F->blk[i].start < 0) die("block b%d is not defined", F->blk[i].id);
}
static void data(void) {
    M->dat = realloc(M->dat, (M->nd + 1) * sizeof(Dat)); Dat* d = &M->dat[M->nd++]; memset(d, 0, sizeof *d);
    d->name = name(); word(); d->align = (int)num(); bl();
    if (*p == 'r') { word(); d->mode = 1; bl(); }
    if (*p == 'z') { word(); d->size = num(); d->bytes = calloc(1, d->size + 1); d->mode = 2; return; }
    int hex = 0; if (*p == 'x') { p++; hex = 1; }
    need('"'); int cap = 64; d->bytes = malloc(cap);
    while (*p != '"') {
        int c;
        if (hex || *p == '\\') { if (!hex) p++; int a = p[0], b = p[1]; p += 2; c = (a <= '9' ? a - '0' : (a & 31) + 9) * 16 + (b <= '9' ? b - '0' : (b & 31) + 9); } else c = *p++;
        if (d->size == cap) d->bytes = realloc(d->bytes, cap *= 2);
        d->bytes[d->size++] = c;
    }
    p++;
    for (bl(); *p == 'p'; bl()) { word(); d->rel = realloc(d->rel, 8 * (d->nrel + 1)); d->relname = realloc(d->relname, 4 * (d->nrel + 1)); d->rel[d->nrel] = num(); d->relname[d->nrel++] = name(); }
}
static Mod* load(const char* file) {
    FILE* f = fopen(file, "rb"); if (!f) { perror(file); exit(2); }
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f); char* t = malloc(n + 2); n = fread(t, 1, n, f); t[n] = 0; fclose(f);
    M = calloc(1, sizeof *M); M->file = file; p = t; line = 1;
    for (;;) { ws(); if (!*p) break; char* w = word(); if (!strcmp(w, "func")) func(); else if (!strcmp(w, "data")) data(); else die("expected func or data, found '%.20s'", p); }
    return M;
}

// ---- memory -----------------------------------------------------------------------
typedef struct { uint8_t *lo, *hi; uint8_t* ro; } Block;
static Block* mem; static int nmem, cmem, last;
static jmp_buf out_of_task;
static char* text; static size_t ntext, ctext;
static u64 steps, limit; static int qc, qc_valid;
enum { DONE, TRAP, FAULT, ENDLESS };
static char why[256];

static void say(const char* f, ...) { va_list a; va_start(a, f); if (ntext + 200 > ctext) text = realloc(text, ctext = ctext * 2 + 4096); ntext += vsnprintf(text + ntext, 200, f, a); }
static void fault(const char* f, ...) { va_list a; va_start(a, f); vsnprintf(why, sizeof why, f, a); longjmp(out_of_task, FAULT); }
static int cmp_blk(const void* a, const void* b) { const Block *x = a, *y = b; return x->lo < y->lo ? -1 : x->lo > y->lo; }
static uint8_t* take(i64 n, int align) {
    if (n < 0 || n > (1 << 28)) fault("strange size %lld", (long long)n);
    if (align < 16) align = 16;
    uint8_t* q = malloc(n + 2 * align + 64); q = (uint8_t*)(((u64)q + 32 + align - 1) & -(u64)align);
    for (i64 i = 0; i < n; i++) q[i] = (uint8_t)(0xA5 ^ (i * 7));
    if (nmem == cmem) mem = realloc(mem, (cmem = cmem * 2 + 16) * sizeof(Block));
    mem[nmem].lo = q; mem[nmem].hi = q + n; mem[nmem].ro = 0; nmem++; qsort(mem, nmem, sizeof(Block), cmp_blk); last = 0;
    return q;
}
static void drop(uint8_t* q) { for (int i = 0; i < nmem; i++) if (mem[i].lo == q) { free(mem[i].ro); memmove(mem + i, mem + i + 1, (nmem - i - 1) * sizeof(Block)); nmem--; last = 0; return; } }
static uint8_t* at(i64 a, i64 n, int write, int ro) {
    uint8_t* q = (uint8_t*)a;
    if (nmem == 0 || q < mem[last].lo || q + n > mem[last].hi) {
        int i = 0; while (i < nmem && !(q >= mem[i].lo && q + n <= mem[i].hi)) i++;
        if (i == nmem) {
            for (i = 0; i < nmem; i++) if (q + n > mem[i].lo - 4096 && q < mem[i].hi + 4096) fault("%s of %lld bytes at %lld of a block of %lld bytes", write ? "store" : "load", (long long)n, (long long)(q - mem[i].lo), (long long)(mem[i].hi - mem[i].lo));
            fault("%s of %lld bytes at address %llx", write ? "store" : "load", (long long)n, (unsigned long long)a);
        }
        last = i;
    }
    Block* b = &mem[last];
    if (ro && !write) { if (!b->ro) b->ro = calloc(1, b->hi - b->lo); memset(b->ro + (q - b->lo), 1, n); }
    if (write && b->ro) for (i64 i = 0; i < n; i++) if (b->ro[q - b->lo + i]) fault("store into memory that was read as ro");
    return q;
}

// ---- meaning of the operations ------------------------------------------------------
static void trap(int site) { snprintf(why, sizeof why, "site %d", site); longjmp(out_of_task, TRAP); }
static i64 sat(double x, double lo, double hi, i64 l, i64 h) { return x != x ? 0 : x <= lo ? l : x >= hi ? h : (i64)x; }
static i64 to_si(double x, int w) { x = trunc(x); return w == 32 ? sat(x, -2147483648.0, 2147483647.0, INT32_MIN, INT32_MAX) : sat(x, -0x1p63, 0x1p63, INT64_MIN, INT64_MAX); }
static u64 to_ui(double x, int w) { x = trunc(x); if (x != x || x <= 0) return 0; if (w == 32) return x >= 4294967295.0 ? UINT32_MAX : (u64)x; return x >= 0x1p64 ? UINT64_MAX : (u64)x; }
static double mn(double a, double b) { return a != a ? b : b != b ? a : a == b ? (signbit(a) ? a : b) : a < b ? a : b; }
static double mx(double a, double b) { return a != a ? b : b != b ? a : a == b ? (signbit(a) ? b : a) : a > b ? a : b; }
static int icc(int cc, i64 a, i64 b, u64 ua, u64 ub) {
    switch (cc) { case 0: return a == b; case 1: return a != b; case 2: return a < b; case 3: return a <= b; case 4: return a > b; case 5: return a >= b; case 6: return ua < ub; case 7: return ua <= ub; case 8: return ua > ub; default: return ua >= ub; }
}
static int fcc(int cc, double a, double b) { switch (cc) { case 0: return a == b; case 1: return a != b; case 2: return a < b; case 3: return a <= b; case 4: return a > b; default: return a >= b; } }

static i64 ibin(int op, i64 a, i64 b, int w, int site) {
    u64 m = w == 32 ? 0xffffffffu : ~0ull, ua = a & m, ub = b & m; i64 min = w == 32 ? INT32_MIN : INT64_MIN; int s = (int)(b & (w - 1));
    __int128 r;
    switch (op) {
    case O_add: return (u64)a + b; case O_sub: return (u64)a - b; case O_mul: return (u64)a * b; case O_and: return a & b; case O_or: return a | b; case O_xor: return a ^ b;
    case O_shl: return (u64)a << s; case O_shr: return ua >> s; case O_sar: return a >> s; case O_ror: return s ? (ua >> s) | (ua << (w - s)) : a;
    case O_sdiv: return b == 0 ? 0 : (a == min && b == -1) ? min : a / b; case O_srem: return b == 0 ? a : (a == min && b == -1) ? 0 : a % b;
    case O_udiv: return ub == 0 ? 0 : ua / ub; case O_urem: return ub == 0 ? ua : ua % ub;
    case O_smulh: return (i64)(((__int128)a * b) >> w); case O_umulh: return (i64)(((unsigned __int128)ua * ub) >> w);
    case O_smin: return a < b ? a : b; case O_smax: return a > b ? a : b; case O_umin: return ua < ub ? ua : ub; case O_umax: return ua > ub ? ua : ub;
    case O_saddt: r = (__int128)a + b; break; case O_ssubt: r = (__int128)a - b; break; case O_smult: r = (__int128)a * b; break;
    case O_uaddt: r = (__int128)ua + ub; if (r > (__int128)m) trap(site); return (i64)r;
    case O_usubt: if (ua < ub) trap(site); return ua - ub;
    case O_umult: { unsigned __int128 q = (unsigned __int128)ua * ub; if (q > m) trap(site); return (i64)q; }
    default: return 0;
    }
    if (r < min || r > -(__int128)min - 1) trap(site);
    return (i64)r;
}
static i64 iun(int op, i64 a, int w) {
    u64 ua = w == 32 ? (uint32_t)a : (u64)a;
    switch (op) {
    case O_neg: return -(u64)a; case O_not: return ~a; case O_clz: return ua ? __builtin_clzll(ua) - (64 - w) : w; case O_ctz: return ua ? __builtin_ctzll(ua) : w; case O_popcnt: return __builtin_popcountll(ua);
    case O_bswap: return w == 32 ? __builtin_bswap32((uint32_t)a) : __builtin_bswap64(a); case O_rbit: return w == 32 ? __builtin_bitreverse32((uint32_t)a) : __builtin_bitreverse64(a);
    case O_abs: return a < 0 ? -(u64)a : a; case O_sext8: return (int8_t)a; case O_sext16: return (int16_t)a; case O_zext8: return (uint8_t)a; case O_zext16: return (uint16_t)a;
    }
    return 0;
}
static uint16_t to_bf16(float f) { uint32_t u; memcpy(&u, &f, 4); if (f != f) return 0x7fc0; uint32_t r = u & 0xffff; u >>= 16; if (r > 0x8000 || (r == 0x8000 && (u & 1))) u++; return (uint16_t)u; }

static i64 lane(const V* v, int sh, int i, int sign) { switch (sh) { case 0: return sign ? v->sb[i] : v->b[i]; case 1: return sign ? v->sh[i] : v->h[i]; case 2: return sign ? v->i[i] : (i64)v->u[i]; default: return v->l[i]; } }
static void put(V* v, int sh, int i, i64 x) { switch (sh) { case 0: v->b[i] = (uint8_t)x; break; case 1: v->h[i] = (uint16_t)x; break; case 2: v->u[i] = (uint32_t)x; break; default: v->q[i] = x; } }
static i64 clampq(__int128 r, int bits, int sign) {
    __int128 lo = sign ? -((__int128)1 << (bits - 1)) : 0, hi = sign ? ((__int128)1 << (bits - 1)) - 1 : ((__int128)1 << bits) - 1;
    if (r < lo) { qc = 1; return (i64)lo; } if (r > hi) { qc = 1; return (i64)(u64)hi; } return (i64)r;
}
static double fl(const V* v, int sh, int i) { return sh == 2 ? v->f[i] : v->e[i]; }
static void pf(V* v, int sh, int i, double x) { if (sh == 2) v->f[i] = (float)x; else v->e[i] = x; }

static V vec(const Ins* I, V a, V b, V c) {
    V r; memset(&r, 0, sizeof r); int sh = I->k, n = 16 >> sh, bits = 8 << sh, op = I->op, x = (int)I->x; i64 s;
#define EACH for (int i = 0; i < n; i++)
    switch (op) {
    case O_vsplat: EACH { if (sh == 3) r.q[i] = a.x; else put(&r, sh, i, a.x); } break;
    case O_vext: if (I->ty == F32) r.s = a.f[x]; else if (I->ty == F64) r.d = a.e[x]; else r.x = lane(&a, sh, x, 0); break;
    case O_vins: r = a; put(&r, sh, x, b.x); break;
    case O_vadd: EACH put(&r, sh, i, lane(&a, sh, i, 0) + (u64)lane(&b, sh, i, 0)); break;
    case O_vsub: EACH put(&r, sh, i, lane(&a, sh, i, 0) - (u64)lane(&b, sh, i, 0)); break;
    case O_vmul: if (sh == 3) fault("vmul.2d"); EACH put(&r, sh, i, lane(&a, sh, i, 0) * (u64)lane(&b, sh, i, 0)); break;
    case O_vmla: if (sh == 3) fault("vmla.2d"); EACH put(&r, sh, i, lane(&a, sh, i, 0) * (u64)lane(&b, sh, i, 0) + lane(&c, sh, i, 0)); break;
    case O_vand: r.q[0] = a.q[0] & b.q[0]; r.q[1] = a.q[1] & b.q[1]; break;
    case O_vor: r.q[0] = a.q[0] | b.q[0]; r.q[1] = a.q[1] | b.q[1]; break;
    case O_vxor: r.q[0] = a.q[0] ^ b.q[0]; r.q[1] = a.q[1] ^ b.q[1]; break;
    case O_vnot: r.q[0] = ~a.q[0]; r.q[1] = ~a.q[1]; break;
    case O_vbsl: for (int i = 0; i < 2; i++) r.q[i] = (a.q[i] & b.q[i]) | (~a.q[i] & c.q[i]); break;
    case O_vshl: if (x < 0 || x >= bits) fault("shift count"); EACH put(&r, sh, i, (u64)lane(&a, sh, i, 0) << x); break;
    case O_vshr: if (x < 0 || x >= bits) fault("shift count"); EACH put(&r, sh, i, (u64)lane(&a, sh, i, 0) >> x); break;
    case O_vsar: if (x < 0 || x >= bits) fault("shift count"); EACH put(&r, sh, i, lane(&a, sh, i, 1) >> (x > 63 ? 63 : x)); break;
    case O_vcmeq: EACH put(&r, sh, i, lane(&a, sh, i, 1) == lane(&b, sh, i, 1) ? -1 : 0); break;
    case O_vcmgt: EACH put(&r, sh, i, lane(&a, sh, i, 1) > lane(&b, sh, i, 1) ? -1 : 0); break;
    case O_vcmge: EACH put(&r, sh, i, lane(&a, sh, i, 1) >= lane(&b, sh, i, 1) ? -1 : 0); break;
    case O_vcmhi: EACH put(&r, sh, i, (u64)lane(&a, sh, i, 0) > (u64)lane(&b, sh, i, 0) ? -1 : 0); break;
    case O_vcmhs: EACH put(&r, sh, i, (u64)lane(&a, sh, i, 0) >= (u64)lane(&b, sh, i, 0) ? -1 : 0); break;
    case O_vsmin: case O_vsmax: case O_vumin: case O_vumax: {
        if (sh == 3) fault("vmin.2d"); int sg = op == O_vsmin || op == O_vsmax, lo = op == O_vsmin || op == O_vumin;
        EACH { i64 u = lane(&a, sh, i, sg), v = lane(&b, sh, i, sg); put(&r, sh, i, (u < v) == lo ? u : v); } break; }
    case O_vneg: EACH put(&r, sh, i, -(u64)lane(&a, sh, i, 0)); break;
    case O_vabs: EACH { s = lane(&a, sh, i, 1); put(&r, sh, i, s < 0 ? -(u64)s : s); } break;
    case O_vaddv: { u64 t = 0; EACH t += lane(&a, sh, i, 0); if (sh == 3) r.x = t; else r.x = t & ((1ull << bits) - 1); break; }
    case O_vsminv: case O_vsmaxv: case O_vuminv: case O_vumaxv: {
        if (sh == 3) fault("vminv.2d"); int sg = op == O_vsminv || op == O_vsmaxv, lo = op == O_vsminv || op == O_vuminv; i64 t = lane(&a, sh, 0, sg);
        EACH { i64 u = lane(&a, sh, i, sg); if ((u < t) == lo) t = u; } r.x = (uint32_t)t; break; }
    case O_vtbl: for (int i = 0; i < 16; i++) r.b[i] = b.b[i] < 16 ? a.b[b.b[i]] : 0; break;
    case O_vzip1: EACH put(&r, sh, i, lane(i & 1 ? &b : &a, sh, i / 2, 0)); break;
    case O_vzip2: EACH put(&r, sh, i, lane(i & 1 ? &b : &a, sh, n / 2 + i / 2, 0)); break;
    case O_vuzp1: EACH put(&r, sh, i, lane(i < n / 2 ? &a : &b, sh, 2 * (i % (n / 2)), 0)); break;
    case O_vuzp2: EACH put(&r, sh, i, lane(i < n / 2 ? &a : &b, sh, 2 * (i % (n / 2)) + 1, 0)); break;
    case O_vrev: { int g = x / bits; EACH put(&r, sh, i, lane(&a, sh, i / g * g + g - 1 - i % g, 0)); break; }
    case O_vcnt: for (int i = 0; i < 16; i++) r.b[i] = __builtin_popcount(a.b[i]); break;
    case O_vextq: for (int i = 0; i < 16; i++) r.b[i] = i + x < 16 ? a.b[i + x] : b.b[i + x - 16]; break;
    case O_vsxtl: EACH if (i < n / 2) put(&r, sh + 1, i, lane(&a, sh, i + x * n / 2, 1)); break;
    case O_vuxtl: EACH if (i < n / 2) put(&r, sh + 1, i, lane(&a, sh, i + x * n / 2, 0)); break;
    case O_vxtn: case O_vsqxtn: case O_vuqxtn: case O_vsqxtun: for (int i = 0; i < n; i++) {
        if (i >= n / 2 && I->b < 0) break;
        const V* q = i < n / 2 ? &a : &b; int j = i % (n / 2);
        if (op == O_vxtn) put(&r, sh, i, lane(q, sh + 1, j, 0));
        else if (op == O_vuqxtn) put(&r, sh, i, clampq((unsigned __int128)(u64)lane(q, sh + 1, j, 0), bits, 0));
        else put(&r, sh, i, clampq(lane(q, sh + 1, j, 1), bits, op == O_vsqxtn)); } break;
    case O_vshrn: if (x < 1 || x > bits) fault("shift count"); for (int i = 0; i < n / 2; i++) put(&r, sh, i, (u64)lane(&a, sh + 1, i, 0) >> x); break;
    case O_vaddp: EACH { const V* q = i < n / 2 ? &a : &b; int j = 2 * (i % (n / 2)); put(&r, sh, i, lane(q, sh, j, 0) + (u64)lane(q, sh, j + 1, 0)); } break;
    case O_vsdot: for (int i = 0; i < 16; i++) { if (i % 4 == 0) r.i[i / 4] = c.i[i / 4]; r.u[i / 4] += (uint32_t)(a.sb[i] * b.sb[i]); } break;
    case O_vudot: for (int i = 0; i < 16; i++) { if (i % 4 == 0) r.i[i / 4] = c.i[i / 4]; r.u[i / 4] += (uint32_t)(a.b[i] * b.b[i]); } break;
    case O_vfadd: EACH if (sh == 2) r.f[i] = a.f[i] + b.f[i]; else r.e[i] = a.e[i] + b.e[i]; break;
    case O_vfsub: EACH if (sh == 2) r.f[i] = a.f[i] - b.f[i]; else r.e[i] = a.e[i] - b.e[i]; break;
    case O_vfmul: EACH if (sh == 2) r.f[i] = a.f[i] * b.f[i]; else r.e[i] = a.e[i] * b.e[i]; break;
    case O_vfdiv: EACH if (sh == 2) r.f[i] = a.f[i] / b.f[i]; else r.e[i] = a.e[i] / b.e[i]; break;
    case O_vfma: EACH if (sh == 2) r.f[i] = fmaf(a.f[i], b.f[i], c.f[i]); else r.e[i] = fma(a.e[i], b.e[i], c.e[i]); break;
    case O_vfnma: EACH if (sh == 2) r.f[i] = fmaf(-a.f[i], b.f[i], c.f[i]); else r.e[i] = fma(-a.e[i], b.e[i], c.e[i]); break;
    case O_vfneg: EACH pf(&r, sh, i, -fl(&a, sh, i)); break;
    case O_vfabs: EACH pf(&r, sh, i, fabs(fl(&a, sh, i))); break;
    case O_vfsqrt: EACH if (sh == 2) r.f[i] = sqrtf(a.f[i]); else r.e[i] = sqrt(a.e[i]); break;
    case O_vfmin: EACH pf(&r, sh, i, mn(fl(&a, sh, i), fl(&b, sh, i))); break;
    case O_vfmax: EACH pf(&r, sh, i, mx(fl(&a, sh, i), fl(&b, sh, i))); break;
    case O_vfcmeq: EACH put(&r, sh, i, fl(&a, sh, i) == fl(&b, sh, i) ? -1 : 0); break;
    case O_vfcmgt: EACH put(&r, sh, i, fl(&a, sh, i) > fl(&b, sh, i) ? -1 : 0); break;
    case O_vfcmge: EACH put(&r, sh, i, fl(&a, sh, i) >= fl(&b, sh, i) ? -1 : 0); break;
    case O_vfaddv: if (sh == 2) r.s = (a.f[0] + a.f[1]) + (a.f[2] + a.f[3]); else r.d = a.e[0] + a.e[1]; break;
    case O_vfminv: if (sh == 2) r.s = (float)mn(mn(a.f[0], a.f[1]), mn(a.f[2], a.f[3])); else r.d = mn(a.e[0], a.e[1]); break;
    case O_vfmaxv: if (sh == 2) r.s = (float)mx(mx(a.f[0], a.f[1]), mx(a.f[2], a.f[3])); else r.d = mx(a.e[0], a.e[1]); break;
    case O_vffloor: EACH pf(&r, sh, i, floor(fl(&a, sh, i))); break;
    case O_vfceil: EACH pf(&r, sh, i, ceil(fl(&a, sh, i))); break;
    case O_vftrunc: EACH pf(&r, sh, i, trunc(fl(&a, sh, i))); break;
    case O_vfround: EACH pf(&r, sh, i, rint(fl(&a, sh, i))); break;
    case O_vsitof: EACH if (sh == 2) r.f[i] = (float)a.i[i]; else r.e[i] = (double)a.l[i]; break;
    case O_vuitof: EACH if (sh == 2) r.f[i] = (float)a.u[i]; else r.e[i] = (double)a.q[i]; break;
    case O_vftosi: EACH put(&r, sh, i, to_si(fl(&a, sh, i), bits)); break;
    case O_vftoui: EACH put(&r, sh, i, to_ui(fl(&a, sh, i), bits)); break;
    case O_vfext: r.e[0] = a.f[2 * x]; r.e[1] = a.f[2 * x + 1]; break;
    case O_vfcut: r.f[0] = (float)a.e[0]; r.f[1] = (float)a.e[1]; if (I->b >= 0) { r.f[2] = (float)b.e[0]; r.f[3] = (float)b.e[1]; } break;
    case O_vsqadd: EACH put(&r, sh, i, clampq((__int128)lane(&a, sh, i, 1) + lane(&b, sh, i, 1), bits, 1)); break;
    case O_vsqsub: EACH put(&r, sh, i, clampq((__int128)lane(&a, sh, i, 1) - lane(&b, sh, i, 1), bits, 1)); break;
    case O_vuqadd: EACH put(&r, sh, i, clampq((__int128)(u64)lane(&a, sh, i, 0) + (u64)lane(&b, sh, i, 0), bits, 0)); break;
    case O_vuqsub: EACH put(&r, sh, i, clampq((__int128)(u64)lane(&a, sh, i, 0) - (u64)lane(&b, sh, i, 0), bits, 0)); break;
    default: fault("operation %s", op_names[op]);
    }
#undef EACH
    return r;
}

// ---- running ------------------------------------------------------------------------
static Fn* find(int n) { for (int i = 0; i < M->nf; i++) if (M->fn[i].name == n) return &M->fn[i]; return 0; }
static int depth_;
static void setint(V* r, int ty, i64 x) { memset(r, 0, sizeof *r); r->x = ty == I32 ? (i64)(uint32_t)x | 0x5a5a5a5a00000000 : x; }
static i64 getint(const V* r, int ty) { return ty == I32 ? r->w : r->x; }

static void run(Fn* f, V* args, V* res) {
    if (++depth_ > 2000) fault("too deep");
    V* r = malloc((f->regs + 1) * sizeof(V)); for (int i = 0; i < f->regs; i++) { r[i].q[0] = 0xdeadbeefdeadbeef; r[i].q[1] = 0xdeadbeefdeadbeef; }
    int* tys = calloc(f->regs + 1, sizeof(int));
    for (int i = 0; i < f->nl; i++) r[f->lit[i].reg] = f->lit[i].v;
    uint8_t* slots[256]; int slotreg[256], ns = 0;
    V rest[32];                                              // further results of the last call
    int b = 0, from = -1; static V tmp[4096];
    for (;;) {
        int pc = f->blk[b].start, n = 0;
        while (M->ins[pc].op == O_phi) {
            Ins* I = &M->ins[pc]; int k = 0; while (k < I->n && I->list[k] != from) k += 2;
            if (k >= I->n) fault("phi in b%d has no entry for b%d", f->blk[b].id, from < 0 ? -1 : f->blk[from].id);
            tmp[n++] = r[I->list[k + 1]]; pc++;
        }
        for (int i = 0; i < n; i++) { Ins* I = &M->ins[f->blk[b].start + i]; r[I->r] = tmp[i]; if (I->ty == I32) r[I->r].i[1] = 0x5a5a5a5a; tys[I->r] = I->ty; }
        steps += n;
        for (;; pc++) {
            if (pc >= f->blk[b].end) fault("block b%d has no end", f->blk[b].id);
            Ins* I = &M->ins[pc]; V *R = I->r >= 0 ? &r[I->r] : 0, *A = I->a >= 0 ? &r[I->a] : 0, *B = I->b >= 0 && I->op != O_jmp && I->op != O_br ? &r[I->b] : 0; int op = I->op, ty = I->ty, w = ty == I32 ? 32 : 64;
            if (++steps > limit) longjmp(out_of_task, ENDLESS);
            if (op >= O_add && op <= O_umax) { setint(R, ty, ibin(op, getint(A, ty), getint(B, ty), w, 0)); continue; }
            if (op >= O_saddt && op <= O_umult) { setint(R, ty, ibin(op, getint(A, ty), getint(B, ty), w, I->site)); continue; }
            if (op >= O_neg && op <= O_zext16) { setint(R, ty, iun(op, getint(A, ty), w)); continue; }
            if (op >= O_vsplat && op <= O_vsqxtun) { V z; memset(&z, 0, sizeof z); V t = vec(I, *A, B ? *B : z, I->c >= 0 ? r[I->c] : z); if (ty == I32) t.i[1] = 0x5a5a5a5a; *R = t; continue; }
            switch (op) {
            case O_const: if (ty == I32) setint(R, ty, I->x); else { memset(R, 0, 16); R->x = I->x; } break;
            case O_param: *R = args[I->x]; if (ty == I32) R->i[1] = 0x5a5a5a5a; break;
            case O_undef: memset(R, 0x5a, 16); break;
            case O_slot: { int i = 0; while (i < ns && slotreg[i] != I->r) i++; if (i == ns) { slotreg[ns] = I->r; slots[ns++] = take(I->x, I->k); } R->x = (i64)slots[i]; break; }
            case O_addr: { int i = 0; while (i < M->nd && M->dat[i].name != I->name) i++; R->x = i < M->nd ? (i64)M->dat[i].at : (i64)find(I->name); if (!R->x) fault("no such name %s", M->names[I->name]); break; }
            case O_proj: *R = rest[I->x]; break;
            case O_sext: R->x = A->w; break;
            case O_zext: R->x = (uint32_t)A->w; break;
            case O_trunc: setint(R, I32, A->x); break;
#define FB(o32, o64) if (ty == F32) { float s = o32; memset(R, 0, 16); R->s = s; } else { double d = o64; memset(R, 0, 16); R->d = d; } break
            case O_fadd: FB(A->s + B->s, A->d + B->d); case O_fsub: FB(A->s - B->s, A->d - B->d); case O_fmul: FB(A->s * B->s, A->d * B->d); case O_fdiv: FB(A->s / B->s, A->d / B->d);
            case O_fmin: FB((float)mn(A->s, B->s), mn(A->d, B->d)); case O_fmax: FB((float)mx(A->s, B->s), mx(A->d, B->d));
            case O_fneg: FB(-A->s, -A->d); case O_fabs: FB(fabsf(A->s), fabs(A->d)); case O_fsqrt: FB(sqrtf(A->s), sqrt(A->d)); case O_ffloor: FB(floorf(A->s), floor(A->d)); case O_fceil: FB(ceilf(A->s), ceil(A->d));
            case O_ftrunc: FB(truncf(A->s), trunc(A->d)); case O_fround: FB(rintf(A->s), rint(A->d));
            case O_fma: FB(fmaf(A->s, B->s, r[I->c].s), fma(A->d, B->d, r[I->c].d)); case O_fms: FB(fmaf(A->s, B->s, -r[I->c].s), fma(A->d, B->d, -r[I->c].d)); case O_fnma: FB(fmaf(-A->s, B->s, r[I->c].s), fma(-A->d, B->d, r[I->c].d));
            case O_sitof: { i64 x = getint(A, I->from); if (ty == F32) { float s = I->from == I32 ? (float)(int32_t)x : (float)x; memset(R, 0, 16); R->s = s; } else R->d = (double)x; break; }
            case O_uitof: { u64 x = I->from == I32 ? (uint32_t)A->w : (u64)A->x; if (ty == F32) { float s = (float)x; memset(R, 0, 16); R->s = s; } else R->d = (double)x; break; }
            case O_ftosi: setint(R, ty, to_si(I->from == F32 ? A->s : A->d, w)); break;
            case O_ftoui: setint(R, ty, (i64)to_ui(I->from == F32 ? A->s : A->d, w)); break;
            case O_fext: { double d = A->s; R->d = d; break; }
            case O_fcut: { float s = (float)A->d; memset(R, 0, 16); R->s = s; break; }
            case O_bits: { V t = *A; if (ty == F32) { memset(R, 0, 16); R->w = t.w; } else if (ty == I32) setint(R, I32, t.w); else R->x = t.x; break; }
            case O_icmp: { int t = I->from; i64 x = getint(A, t), y = getint(B, t); setint(R, I32, icc(I->cc, x, y, t == I32 ? (uint32_t)x : (u64)x, t == I32 ? (uint32_t)y : (u64)y)); break; }
            case O_fcmp: setint(R, I32, I->from == F32 ? fcc(I->cc, A->s, B->s) : fcc(I->cc, A->d, B->d)); break;
            case O_select: { V t = A->w != 0 ? *B : r[I->c]; *R = t; break; }
            case O_load: {
                static const int sz[] = { 1, 1, 2, 2, 4, 4, 8, 2, 2, 4, 8, 16 }; i64 a = A->x + (B ? (i64)((u64)B->x << I->scale) : 0) + I->x; uint8_t* q = at(a, sz[I->k], 0, I->ro); V t; memset(&t, 0, sizeof t);
                memcpy(&t, q, sz[I->k]);
                switch (I->k) { case M_U8: setint(R, ty, t.b[0]); break; case M_I8: setint(R, ty, t.sb[0]); break; case M_U16: setint(R, ty, t.h[0]); break; case M_I16: setint(R, ty, t.sh[0]); break; case M_U32: setint(R, ty, t.u[0]); break; case M_I32: setint(R, ty, t.i[0]); break;
                case M_F16: { __fp16 h; memcpy(&h, &t, 2); memset(R, 0, 16); R->s = h; break; } case M_BF16: memset(R, 0, 16); R->u[0] = (uint32_t)t.h[0] << 16; break; default: *R = t; } break; }
            case O_store: {
                static const int sz[] = { 1, 1, 2, 2, 4, 4, 8, 2, 2, 4, 8, 16 }; i64 a = A->x + (B ? (i64)((u64)B->x << I->scale) : 0) + I->x; uint8_t* q = at(a, sz[I->k], 1, 0); V t = r[I->c];
                if (I->k == M_F16) { __fp16 h = t.s; memcpy(q, &h, 2); } else if (I->k == M_BF16) { uint16_t h = to_bf16(t.s); memcpy(q, &h, 2); } else memcpy(q, &t, sz[I->k]); break; }
            case O_loadn: {
                uint8_t* q = at(A->x, 16 * I->x, 0, 0); int z = 1 << I->k; V t; memset(&t, 0, sizeof t);
                for (int i = 0; i < 16 / z; i++) memcpy(t.b + i * z, q + (i * I->x + I->scale) * z, z);
                *R = t; break;
            }
            case O_storen: {
                int n = I->n - 1, z = 1 << I->k; uint8_t* q = at(r[I->list[0]].x, 16 * n, 1, 0);
                for (int j = 0; j < n; j++) for (int i = 0; i < 16 / z; i++) memcpy(q + (i * n + j) * z, r[I->list[j + 1]].b + i * z, z);
                break;
            }
            case O_mcopy: { i64 k = r[I->c].x; if (k) memmove(at(A->x, k, 1, 0), at(B->x, k, 0, 0), k); break; }
            case O_mfill: { i64 k = r[I->c].x; if (k) memset(at(A->x, k, 1, 0), (int)B->x, k); break; }
            case O_aload: { V t; memset(&t, 0, 16); memcpy(&t, at(A->x, w / 8, 0, 0), w / 8); setint(R, ty, ty == I32 ? t.w : t.x); break; }
            case O_astore: { int k = tys[I->b] == I32 ? 4 : 8; memcpy(at(A->x, k, 1, 0), B, k); break; }
            case O_aadd: case O_aand: case O_aor: case O_axor: case O_aswap: case O_acas: {
                uint8_t* q = at(A->x, w / 8, 1, 0); V t; memset(&t, 0, 16); memcpy(&t, q, w / 8); i64 o = ty == I32 ? t.w : t.x, y = getint(B, ty), z = op == O_aadd ? o + (u64)y : op == O_aand ? o & y : op == O_aor ? o | y : op == O_axor ? o ^ y : op == O_aswap ? y : o == y ? getint(&r[I->c], ty) : o;
                memcpy(q, &z, w / 8); setint(R, ty, o); break; }
            case O_fence: case O_prefetch: break;
            case O_chkidx: if (A->x < 0 || A->x >= B->x) trap(I->site); break;
            case O_extent: break;
            case O_chk: if (A->w == 0) trap(I->site); break;
            case O_qcclr: qc = 0; qc_valid = 1; break;
            case O_chkqc: if (!qc_valid) fault("chkqc without qcclr or across a call"); if (qc) trap(I->site); break;
            case O_trap: trap(I->site); break;
            case O_unreachable: fault("unreachable was reached"); break;
            case O_call: case O_callp: case O_callx: {
                V a[32], out[32]; memset(out, 0, sizeof out); qc_valid = 0;
                int k0 = op == O_callp; for (int i = k0; i < I->n; i++) a[i - k0] = r[I->list[i]];
                const char* nm = op == O_callp ? "" : M->names[I->name];
                if (op == O_callx) {
                    if (!strcmp(nm, "rt_test_print")) say("%lld\n", (long long)a[0].x);
                    else if (!strcmp(nm, "rt_test_print_f64")) { if (a[0].d != a[0].d) say("nan\n"); else say("%016llx\n", (long long)a[0].x); }
                    else if (!strcmp(nm, "rt_test_alloc")) out[0].x = (i64)take(a[0].x, 16);
                    else fault("unknown C function %s", nm);
                } else {
                    Fn* g = op == O_callp ? (Fn*)r[I->list[0]].x : find(I->name); if (!g) fault("no function %s", nm);
                    run(g, a, out);
                }
                if (R) *R = out[0]; memcpy(rest, out, sizeof rest); qc_valid = 0; break; }
            case O_br: from = b; b = A->w != 0 ? I->b : I->c; goto next;
            case O_jmp: from = b; b = I->b; goto next;
            case O_switch: { from = b; int to = I->c; i64* ks = (i64*)I->x; for (int i = 0; i < I->n / 2; i++) if (ks[i] == A->x) { to = I->list[2 * i + 1]; break; } b = to; goto next; }
            case O_ret: for (int i = 0; i < I->n; i++) res[i] = r[I->list[i]]; for (int i = 0; i < ns; i++) drop(slots[i]); free(r); free(tys); depth_--; return;
            default: fault("operation %s", op_names[op]);
            }
        }
    next:;
    }
}

typedef struct { int state; char why[256]; char* text; V res[32]; int nr, types[32]; u64 steps; } Result;
static Result task(Mod* m, Fn* f) {
    Result q; memset(&q, 0, sizeof q); M = m; ntext = 0; steps = 0; depth_ = 0; qc_valid = 0; why[0] = 0;
    while (nmem) { free(mem[--nmem].ro); } last = 0;
    q.state = setjmp(out_of_task);
    if (q.state == 0) {
        for (int i = 0; i < m->nd; i++) { Dat* d = &m->dat[i]; d->at = take(d->size, d->align); memcpy(d->at, d->bytes, d->size); }
        for (int i = 0; i < m->nd; i++) for (int k = 0; k < m->dat[i].nrel; k++) { int j = 0; while (j < m->nd && m->dat[j].name != m->dat[i].relname[k]) j++; i64 a = j < m->nd ? (i64)m->dat[j].at : (i64)find(m->dat[i].relname[k]); memcpy(m->dat[i].at + m->dat[i].rel[k], &a, 8); }
        run(f, 0, q.res);
    }
    memcpy(q.why, why, sizeof why); q.text = strndup(text ? text : "", ntext); q.nr = f->nr; memcpy(q.types, f->rtypes, sizeof q.types); q.steps = steps;
    return q;
}
static const char* const states[] = { "ok", "trap", "fault", "endless" };
static int same(V a, V b, int ty) { return ty == I32 ? a.w == b.w : ty == F32 ? a.w == b.w || (a.s != a.s && b.s != b.s) : ty == F64 ? a.x == b.x || (a.d != a.d && b.d != b.d) : ty == VEC ? !memcmp(&a, &b, 16) : a.x == b.x; }

int main(int argc, char** argv) {
    int i = 1, diff = 0, quiet = 0, bad = 0, tasks = 0, traps = 0; u64 before = 0, after = 0; limit = 400000000;
    for (; i < argc && argv[i][0] == '-'; i++) { if (argv[i][1] == 'd') diff = 1; if (argv[i][1] == 'q') quiet = 1; if (argv[i][1] == 'l') limit = strtoull(argv[i] + 2, 0, 10); }
    for (; i < argc; i += diff ? 2 : 1) {
        Mod *a = load(argv[i]), *b = diff ? load(argv[i + 1]) : 0;
        for (int f = 0; f < a->nf; f++) {
            if (strncmp(a->names[a->fn[f].name], "main", 4) || a->fn[f].np) continue;
            Result x = task(a, &a->fn[f]); tasks++; traps += x.state == TRAP;
            if (!diff) {
                printf("%s: %s%s%s", a->names[a->fn[f].name], states[x.state], x.state ? " " : "", x.state == TRAP ? x.why : x.state == FAULT ? x.why : "");
                for (int k = 0; k < x.nr && x.state == DONE; k++) { if (x.types[k] == I32) printf(" %d", x.res[k].w); else if (x.types[k] == F32) printf(" %.9g", x.res[k].s); else if (x.types[k] == F64) printf(" %.17g", x.res[k].d); else printf(" %lld", (long long)x.res[k].x); }
                printf("  [%llu steps]\n", (unsigned long long)x.steps); if (!quiet) fputs(x.text, stdout);
                bad |= x.state == FAULT; continue;
            }
            Fn* g = 0; for (int k = 0; k < b->nf; k++) if (!strcmp(b->names[b->fn[k].name], a->names[a->fn[f].name])) g = &b->fn[k];
            if (!g) { printf("%s: %s is missing\n", argv[i + 1], a->names[a->fn[f].name]); bad++; continue; }
            Result y = task(b, g); before += x.steps; after += y.steps;
            int ok = x.state == y.state;
            if (x.state == FAULT || x.state == ENDLESS) { printf("%s: %s: the program itself is wrong: %s %s\n", argv[i], a->names[a->fn[f].name], states[x.state], x.why); bad++; continue; }
            if (ok && x.state == DONE) { ok = !strcmp(x.text, y.text); for (int k = 0; k < x.nr; k++) ok &= same(x.res[k], y.res[k], x.types[k]); }
            // A trap may overtake nothing that was printed, and nothing that was printed may be lost
            if (ok && x.state == TRAP) ok = !strcmp(x.text, y.text);
            if (!ok) { bad++; printf("%s: %s: %s %s instead of %s %s\n", argv[i + 1], a->names[a->fn[f].name], states[y.state], y.why, states[x.state], x.why); if (!quiet && x.state == y.state) printf("--- expected\n%s--- got\n%s", x.text, y.text); }
            free(x.text); free(y.text);
        }
    }
    if (diff) printf("%d tasks, %d of them trap, %d differ, steps %llu -> %llu\n", tasks, traps, bad, (unsigned long long)before, (unsigned long long)after);
    return bad != 0;
}
