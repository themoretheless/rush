// model fuzz SEED N [-off BITS] [-solver PATH]   random programs: the answers of the solver against the meaning
// model show SEED                                 the program with this seed as text
// model run FILE [-off BITS]                      a program in a file
// model shrink SEED|FILE [-off BITS]              makes a failing program small
// model check FILE, mark FILE, file FILE          programs with the answers as comments: compares them, prints them, only runs the programs
#include "model.h"

Ans *ans[24];
int nerr, err_kind[64], err_line[64];
static const char *solver = "./solve";
static long long off;
static int streams = 4, verbose, show_kind;
static char tmp1[200], tmp2[200];

static long num(const char **p) {
    while (**p == ' ' || **p == '\n') (*p)++;
    int neg = **p == '-';
    if (neg) (*p)++;
    long v = 0;
    while (**p >= '0' && **p <= '9') v = v * 10 + *(*p)++ - '0';
    return neg ? -v : v;
}
// Reads the answers for one program. 0 = the text does not fit
int read_answers(const char **p) {
    nerr = 0;
    for (;;) {
        while (**p == '\n') (*p)++;
        if (**p == 'a') {
            (*p)++;
            int i = (int)num(p), n = (int)num(p);
            num(p);
            num(p);
            if (i < 0 || i >= 24 || n != code[i].npt) { fprintf(stderr, "instance %d: %d points, %d expected\n", i, n, code[i].npt); return 0; }
            ans[i] = mem((n + 1) * sizeof(Ans));
            for (int k = 0; k < n; k++) { Ans *a = &ans[i][k]; a->how = (int)num(p); a->reg = (int)num(p); a->giv = (int)num(p); a->tmp = (int)num(p); a->clr = (int)num(p); }
        } else if (**p == 'e') {
            (*p)++;
            int k = (int)num(p);
            num(p);
            int l = (int)num(p);
            num(p);
            if (nerr < 64) { err_kind[nerr] = k; err_line[nerr++] = l; }
        } else if (**p == '.') { (*p) += 2; return 1; }
        else { fprintf(stderr, "unexpected answer: %.40s\n", *p); return 0; }
    }
}
// Gives the statements the numbers of their lines
static void number_lines(void) { static FILE *null; if (!null) null = fopen("/dev/null", "w"); print_prog(null); }
static char *slurp(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { fprintf(stderr, "cannot read %s\n", path); exit(2); }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    rewind(f);
    char *b = malloc(n + 1);
    b[fread(b, 1, n, f)] = 0;
    fclose(f);
    return b;
}
static void solve_start(void) { ntrace = 0; }
static void solve_add(void) {
    lower_prog();
    trace = realloc(trace, ntrace + (1 << 20));
    ntrace += snprintf(trace + ntrace, 100, "off %lld\n---\n", off);
}
static char *solve_all(void) {
    FILE *f = fopen(tmp1, "w");
    fwrite(trace, 1, ntrace, f);
    fclose(f);
    char cmd[700];
    snprintf(cmd, sizeof cmd, "%s < %s > %s", solver, tmp1, tmp2);
    int rc = system(cmd);
    if (rc) { fprintf(stderr, "the solver failed: %d (%s)\n", rc, tmp1); exit(3); }
    return slurp(tmp2);
}

static Run ra, rb;
static long total_copies, total_words, ref_copies, ref_words;
// 0 = fits, 1 = fails (rb.msg), for one stream of decisions
static int check(uint64_t seed) {
    run_prog(&ra, 1, seed);
    if (ra.fail) { snprintf(rb.msg, sizeof rb.msg, "the meaning run fails: %s", ra.msg); rb.line = ra.line; return 2; }
    run_prog(&rb, 0, seed);
    ref_copies += ra.copies;
    ref_words += ra.words;
    total_copies += rb.copies;
    total_words += rb.words;
    if (rb.fail) return 1;
    int n = ra.nlog < rb.nlog ? ra.nlog : rb.nlog;
    for (int i = 0; i < n; i++) if (ra.log[i] != rb.log[i]) { snprintf(rb.msg, sizeof rb.msg, "print at line %d shows something else", ra.lline[i]); rb.line = ra.lline[i]; return 1; }
    if (ra.nlog != rb.nlog && !ra.cut && !rb.cut) { snprintf(rb.msg, sizeof rb.msg, "different number of prints"); return 1; }
    return 0;
}
static int check_all(uint64_t seed) {
    for (int i = 0; i < streams; i++) { int r = check(seed * 31 + i); if (r) return r; }
    return 0;
}

// ---- shrinking ----
static Block *blocks[2000];
static int nblocks;
static void collect(Block *b) {
    if (!b || nblocks >= 2000) return;
    blocks[nblocks++] = b;
    for (int i = 0; i < b->n; i++) { collect(b->s[i]->b1); collect(b->s[i]->b2); }
}
static void collect_all(void) { nblocks = 0; for (int i = 0; i < prog.nf; i++) collect(prog.f[i]->body); }
static uint64_t stream_seed;
static int still_fails(void) {
    solve_start();
    number_lines();
    solve_add();
    char *text = solve_all();
    const char *p = text;
    int ok = read_answers(&p);
    free(text);
    if (!ok) return 0;
    if (show_kind) { for (int i = 0; i < nerr; i++) if (err_kind[i] == show_kind) return 1; return 0; }
    if (nerr) return 0;
    for (int i = 0; i < streams * 4; i++) if (check(stream_seed * 31 + i) == 1) return 1;
    return 0;
}
static int uses_var(const Expr *e, int v) {
    if (!e) return 0;
    if (e->var == v) return 1;
    for (int i = 0; i < e->n; i++) if (uses_var(e->x[i], v)) return 1;
    return 0;
}
static int block_uses(const Block *b, int v) {
    if (!b) return 0;
    for (int i = 0; i < b->n; i++) { Stmt *s = b->s[i]; if ((s->k == S_JOIN && s->var == v) || uses_var(s->pl, v) || uses_var(s->e, v) || block_uses(s->b1, v) || block_uses(s->b2, v)) return 1; }
    return 0;
}
static int shrink_expr(Expr **pe) {
    Expr *e = *pe;
    if (!e) return 0;
    if (e->t >= 0 && e->k != E_TEXT && e->k != E_INT && !(e->k == E_LIST && !e->n)) {
        Expr *n = 0;
        if (e->t == INT) n = expr_new(E_INT, INT);
        else if (ty[e->t].kind == T_STR || ty[e->t].kind == T_STRING) n = expr_new(E_TEXT, e->t);
        else if (ty[e->t].kind == T_LIST || ty[e->t].kind == T_RUN) n = expr_new(E_LIST, e->t);
        if (n) { *pe = n; if (still_fails()) return 1; *pe = e; }
    }
    int done = 0;
    for (int i = 0; i < e->n; i++) {
        if (e->k == E_CALL && prog.f[e->fn]->v[i].kind == V_MUT) continue;
        done |= shrink_expr(&e->x[i]);
    }
    if (e->k == E_LIST && e->n > 1) { int n = e->n; e->n = 1; if (still_fails()) return 1; e->n = n; }
    return done;
}
static int shrink_once(void) {
    int done = 0;
    collect_all();
    for (int b = nblocks - 1; b >= 0; b--) for (int i = blocks[b]->n - 1; i >= 0; i--) {
        Block *k = blocks[b];
        if (i >= k->n) continue;
        Stmt *s = k->s[i];
        int need = 0;
        if (s->var >= 0 && (s->k == S_LET || s->k == S_EXCL || s->k == S_SPAWN)) for (int j = i + 1; j < k->n; j++) { Stmt *u = k->s[j]; if ((u->k == S_JOIN && u->var == s->var) || uses_var(u->pl, s->var) || uses_var(u->e, s->var) || block_uses(u->b1, s->var) || block_uses(u->b2, s->var)) need = 1; }
        if (!need) {
            memmove(&k->s[i], &k->s[i + 1], (k->n - i - 1) * sizeof(Stmt *));
            k->n--;
            if (still_fails()) { done = 1; continue; }
            memmove(&k->s[i + 1], &k->s[i], (k->n - i) * sizeof(Stmt *));
            k->n++;
            k->s[i] = s;
        }
        // The content of a block in its stead
        if (s->b1 && (s->k == S_IF || s->k == S_LOOP || s->k == S_REGION || s->k == S_SCOPE)) for (int way = 0; way < 2; way++) {
            Block *in = way ? s->b2 : s->b1;
            if (!in) continue;
            Block save = *k;
            Block *n = block_new();
            for (int j = 0; j < k->n; j++) if (j != i) block_add(n, k->s[j]); else for (int q = 0; q < in->n; q++) if (in->s[q]->k != S_BREAK && in->s[q]->k != S_CONTINUE) block_add(n, in->s[q]);
            *k = *n;
            if (still_fails()) { done = 1; break; }
            *k = save;
        }
        if (s->flag & PAR) { s->flag -= PAR; if (still_fails()) done = 1; else s->flag += PAR; }
        if (s->b2) { Block *q = s->b2; s->b2 = 0; if (still_fails()) done = 1; else s->b2 = q; }
        if (s->k != S_CALL && s->k != S_SPAWN) done |= shrink_expr(&s->e);
        else for (int j = 0; j < s->e->n; j++) if (prog.f[s->e->fn]->v[j].kind != V_MUT) done |= shrink_expr(&s->e->x[j]);
    }
    for (int bit = 0; bit < 4; bit++) if (prog.opts >> bit & 1) { prog.opts ^= 1 << bit; if (still_fails()) done = 1; else prog.opts ^= 1 << bit; }
    for (int i = 0; i < prog.nf; i++) if (prog.f[i]->closed) { prog.f[i]->closed = 0; if (still_fails()) done = 1; else prog.f[i]->closed = 1; }
    return done;
}

static int calls_fn(const Expr *e, int fn) {
    if (!e) return 0;
    if (e->k == E_CALL && e->fn == fn) return 1;
    for (int i = 0; i < e->n; i++) if (calls_fn(e->x[i], fn)) return 1;
    return 0;
}
static void renumber(Expr *e, int fn) { if (!e) return; if (e->k == E_CALL && e->fn > fn) e->fn--; for (int i = 0; i < e->n; i++) renumber(e->x[i], fn); }
// Functions that nobody calls
static void drop_functions(void) {
    for (int k = prog.nf - 2; k >= 0; k--) {
        int used = 0;
        for (int i = 0; i < prog.nf; i++) {
            if (i == k) continue;
            nblocks = 0;
            collect(prog.f[i]->body);
            for (int b = 0; b < nblocks; b++) for (int j = 0; j < blocks[b]->n; j++) if (calls_fn(blocks[b]->s[j]->e, k)) used = 1;
        }
        if (used) continue;
        for (int i = k; i < prog.nf - 1; i++) prog.f[i] = prog.f[i + 1];
        prog.nf--;
        collect_all();
        for (int b = 0; b < nblocks; b++) for (int j = 0; j < blocks[b]->n; j++) renumber(blocks[b]->s[j]->e, k);
    }
}
// ---- files with many programs ----
// The answers at a line of the program: what is copied, where memory is made, what is given back
static const char *reg_name(int r) {
    static char b[8][12];
    static int at;
    char *s = b[at++ & 7];
    if (r == MR_TASK) return "T";
    if (r == MR_STATIC) return "static";
    if (r == MR_D) return "D";
    if (r >= 0) snprintf(s, 12, "F%d", r); else if (r <= MR_S0) snprintf(s, 12, "S%d", MR_S0 - r); else snprintf(s, 12, "R%d", MR_P0 - r);
    return s;
}
static char notes[24][32];
static int note_n[24], nnote;
static void note(const char *what, int reg) {
    char b[32];
    if (reg == 1 << 30) snprintf(b, 32, "%s", what); else snprintf(b, 32, "%s %s", what, reg_name(reg));
    for (int i = 0; i < nnote; i++) if (!strcmp(notes[i], b)) { note_n[i]++; return; }
    if (nnote == 24) return;
    memcpy(notes[nnote], b, 32);
    note_n[nnote++] = 1;
}
static void marks(FILE *o, int line) {
    enum { NO = 1 << 30 };
    nnote = 0;
    for (int f = 0; f < prog.nf; f++) for (int i = 0; i < code[f].n; i++) {
        Ins *x = &code[f].c[i];
        if (x->line != line || x->pt < 0) continue;
        Ans *a = &ans[f][x->pt];
        if (x->op == I_TEXT || x->op == I_LIST) note("new", a->reg);
        if (x->op == I_GET) { if (a->how) note(a->how == 2 ? "deep" : "copy", a->reg); if (a->clr) note("clear", NO); if (a->giv) note("give", NO); }
        if (x->op == I_SET || x->op == I_DROP) { if (a->giv) note("give", NO); }
        if (x->op == I_APPEND || x->op == I_ADDTEXT) note(a->giv ? "grow" : "append", a->reg);
        if (x->op == I_CALL || x->op == I_SPAWN) {
            for (int k = 0; k < x->n; k++) if (!(x->af[k] & MF_MUT) && (ty[x->at[k]].own || ty[x->at[k]].see)) { if (a[k].how) note(a[k].how == 2 ? "deep" : "copy", a[k].reg); if (a[k].clr) note("clear", NO); }
            if (x->b >= 0 && a[x->n].how) note(a[x->n].how == 2 ? "deep" : "copy", a[x->n].reg);
        }
    }
    for (int i = 0; i < nerr; i++) if (err_line[i] == line) { char b[32]; snprintf(b, 32, "error %d", err_kind[i]); note(b, NO); }
    for (int i = 0; i < nnote; i++) { fprintf(o, "%s%s", i ? ", " : " // ", notes[i]); if (note_n[i] > 1) fprintf(o, " x%d", note_n[i]); }
}

// what = 0: compares the marks, 1: prints the programs with marks, 2: only runs them. A program begins with a line "# title"
static int many(const char *path, int what) {
    char *all = slurp(path);
    int bad = 0, count = 0;
    for (char *p = all; *p; ) {
        if (*p != '#') { p++; continue; }
        char *nl = strchr(p, '\n'), *end = strstr(nl, "\n#");
        if (!end) end = p + strlen(p); else end++;
        char title[200];
        snprintf(title, 200, "%.*s", (int)(nl - p - 2), p + 2);
        char *text = malloc(end - nl), *out = 0;
        memcpy(text, nl + 1, end - nl - 1);
        text[end - nl - 1] = 0;
        size_t on = 0;
        mem_reset();
        parse_prog(text);
        prog.opts = getenv("OPTS") ? atoi(getenv("OPTS")) : 0;
        number_lines();
        solve_start();
        solve_add();
        char *answers = solve_all();
        const char *q = answers;
        count++;
        if (!read_answers(&q)) return 3;
        free(answers);
        FILE *o = open_memstream(&out, &on);
        print_mark = marks;
        print_prog(o);
        print_mark = 0;
        fclose(o);
        int r = 0;
        for (int i = 0; i < 60 && !r && !nerr; i++) r = check(i);
        if (what == 1) printf("# %s\n%s\n", title, out);
        if (r) { printf("%s: %s, line %d\n", title, rb.msg, rb.line); bad++; }
        else if (what == 0) {
            // Line by line, so that the first difference can be shown
            const char *a = text, *b = out;
            int l = 1;
            while (*a == *b && *a) { if (*a == '\n') l++; a++; b++; }
            while (*a == '\n') a++;
            if (*a || *b) {
                while (a > text && a[-1] != '\n') a--;
                while (b > out && b[-1] != '\n') b--;
                printf("%s, line %d\n  expected %.*s\n  answered %.*s\n", title, l, (int)strcspn(a, "\n"), a, (int)strcspn(b, "\n"), b);
                bad++;
            }
        }
        free(text);
        free(out);
        p = end;
    }
    if (what != 1) printf("%s: %d programs, %d wrong\n", path, count, bad);
    return bad != 0;
}

// Many programs of a file, the solver runs once for all of them. Every program has to be right; errors are listed with -v
static int table(const char *path) {
    char *all = slurp(path);
    static char *text[20000], title[20000][120];
    int n = 0, bad = 0, refused = 0;
    for (char *p = all; *p && n < 20000; ) {
        if (*p != '#') { p++; continue; }
        char *nl = strchr(p, '\n'), *end = strstr(nl, "\n#");
        if (!end) end = p + strlen(p); else end++;
        snprintf(title[n], 120, "%.*s", (int)(nl - p - 2), p + 2);
        text[n] = malloc(end - nl);
        memcpy(text[n], nl + 1, end - nl - 1);
        text[n++][end - nl - 1] = 0;
        p = end;
    }
    for (int at = 0; at < n; at += 400) {
        int m = n - at < 400 ? n - at : 400;
        solve_start();
        for (int i = at; i < at + m; i++) { mem_reset(); parse_prog(text[i]); prog.opts = i * 7 & 15; number_lines(); solve_add(); }
        char *answers = solve_all();
        const char *q = answers;
        for (int i = at; i < at + m; i++) {
            mem_reset();
            parse_prog(text[i]);
            prog.opts = i * 7 & 15;
            number_lines();
            ntrace = 0;
            lower_prog();
            if (!read_answers(&q)) return 3;
            if (nerr) { refused++; if (verbose) printf("%s: error %d, line %d\n", title[i], err_kind[0], err_line[0]); continue; }
            int r = 0;
            for (int k = 0; k < streams * 4 && !r; k++) r = check(i * 31 + k);
            if (r) { bad++; if (bad <= 20) printf("%s: %s, line %d (options %d)\n", title[i], rb.msg, rb.line, prog.opts); }
        }
        free(answers);
    }
    printf("tables: %d programs, %d refused, %d wrong; copies %ld of %ld, words %ld of %ld\n", n, refused, bad, total_copies, ref_copies, total_words, ref_words);
    return bad != 0;
}

static void show_failure(int r) {
    print_prog(stdout);
    printf("options %d; %s, line %d\n", prog.opts, rb.msg, rb.line);
    (void)r;
}

static int fuzz(uint64_t seed, int count, int quiet) {
    long bad = 0, refused = 0, done = 0, kinds[8] = {0};
    uint64_t first = 0;
    enum { BATCH = 400 };
    for (int at = 0; at < count; at += BATCH) {
        int n = count - at < BATCH ? count - at : BATCH;
        solve_start();
        for (int i = 0; i < n; i++) { mem_reset(); generate(seed + at + i); number_lines(); solve_add(); }
        char *text = solve_all();
        const char *p = text;
        for (int i = 0; i < n; i++) {
            mem_reset();
            generate(seed + at + i);
            number_lines();
            ntrace = 0;
            lower_prog();
            if (!read_answers(&p)) { fprintf(stderr, "seed %llu\n", (unsigned long long)(seed + at + i)); return 3; }
            done++;
            if (nerr) {
                refused++;
                for (int k = 0; k < nerr; k++) { kinds[err_kind[k] & 7]++; if (err_kind[k] == show_kind) printf("seed %llu: error %d at line %d\n", (unsigned long long)(seed + at + i), err_kind[k], err_line[k]); }
                continue;
            }
            int r = check_all(seed + at + i);
            if (r) {
                bad++;
                if (!first) first = seed + at + i;
                if (!quiet && bad <= 5) printf("seed %llu: %s, line %d\n", (unsigned long long)(seed + at + i), rb.msg, rb.line);
            }
        }
        free(text);
        if (quiet && bad) break;
    }
    printf("programs %ld, refused %ld (changed %ld, exclusive %ld, moved %ld, region %ld), failures %ld", done, refused, kinds[1], kinds[2], kinds[3], kinds[4], bad);
    if (first) printf(", first seed %llu", (unsigned long long)first);
    printf("; copies %ld of %ld, words %ld of %ld\n", total_copies, ref_copies, total_words, ref_words);
    return bad != 0;
}

int main(int argc, char **argv) {
    const char *cmd = argc > 1 ? argv[1] : "", *what = argc > 2 ? argv[2] : "1";
    int count = 1000, quiet = 0;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-off")) off = atoll(argv[++i]);
        else if (!strcmp(argv[i], "-solver")) solver = argv[++i];
        else if (!strcmp(argv[i], "-streams")) streams = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-q")) quiet = 1;
        else if (!strcmp(argv[i], "-kind")) show_kind = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-v")) verbose = 1;
        else if (!strcmp(argv[i], "-t")) trace_run++;
        else count = atoi(argv[i]);
    }
    const char *dir = getenv("TMPDIR");
    snprintf(tmp1, 200, "%s/flow%d.trace", dir ? dir : "/tmp", getpid());
    snprintf(tmp2, 200, "%s/flow%d.answers", dir ? dir : "/tmp", getpid());
    int rc = 0;
    if (!strcmp(cmd, "fuzz")) rc = fuzz(strtoull(what, 0, 10), count, quiet);
    else if (!strcmp(cmd, "check")) rc = many(what, 0);
    else if (!strcmp(cmd, "mark")) rc = many(what, 1);
    else if (!strcmp(cmd, "table")) rc = table(what);
    else if (!strcmp(cmd, "file")) rc = many(what, 2);
    else {
        int number = what[0] >= '0' && what[0] <= '9';
        stream_seed = number ? strtoull(what, 0, 10) : 1;
        if (number) generate(stream_seed);
        else { char *t = slurp(what); parse_prog(t); prog.opts = getenv("OPTS") ? atoi(getenv("OPTS")) : 0; }
        if (!strcmp(cmd, "show")) print_prog(stdout);
        else if (!strcmp(cmd, "traces")) {                       // the traces of N programs, for the solver alone
            uint64_t seed = strtoull(what, 0, 10);
            solve_start();
            for (int i = 0; i < count; i++) { mem_reset(); generate(seed + i); number_lines(); solve_add(); }
            fwrite(trace, 1, ntrace, stdout);
        } else if (!strcmp(cmd, "trace")) { print_prog(stdout); solve_start(); solve_add(); printf("%s", trace); }
        else if (!strcmp(cmd, "run")) {
            print_prog(stdout);
            solve_start();
            solve_add();
            char *text = solve_all();
            const char *p = text;
            if (!read_answers(&p)) rc = 3;
            else {
                for (int i = 0; i < nerr; i++) printf("error %d at line %d\n", err_kind[i], err_line[i]);
                char cmd2[700];
                snprintf(cmd2, sizeof cmd2, "%s -v < %s", solver, tmp1);
                if (verbose) { fflush(stdout); if (system(cmd2)) rc = 3; }
                if (!nerr) { rc = check_all(stream_seed); if (rc) printf("%s, line %d\n", rb.msg, rb.line); else printf("copies %ld of %ld, words %ld of %ld\n", total_copies, ref_copies, total_words, ref_words); }
            }
        } else if (!strcmp(cmd, "shrink")) {
            if (!still_fails()) { printf("does not fail\n"); rc = 1; }
            else { for (int i = 0; i < 8 && shrink_once(); i++) {} if (!show_kind) drop_functions(); if (!still_fails()) printf("changed by dropping functions\n"); show_failure(0); }
        } else { fprintf(stderr, "model fuzz|show|trace|run|shrink …\n"); rc = 2; }
    }
    unlink(tmp1);
    unlink(tmp2);
    return rc;
}
