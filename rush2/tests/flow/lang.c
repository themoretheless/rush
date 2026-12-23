// Types, programs as trees, text form, parser
#include "model.h"

Type ty[64];
int nty;
Prog prog;

static char *arena;
static size_t used, room;
void *mem(size_t n) {
    n = (n + 15) & ~15ul;
    if (!arena) { room = 64 << 20; arena = malloc(room); }
    if (used + n > room) { fprintf(stderr, "arena full\n"); exit(2); }
    void *p = arena + used;
    used += n;
    memset(p, 0, n);
    return p;
}
void mem_reset(void) { used = 0; }

void type_finish(int t) {
    Type *y = &ty[t];
    y->own = y->see = y->parts = 0;
    if (y->kind == T_INT) y->words = 1;
    if (y->kind == T_STR) { y->words = 3; y->see = 1; y->parts = 1; }
    if (y->kind == T_STRING) { y->words = 3; y->own = 1; y->parts = 1; }
    if (y->kind == T_LIST) { y->words = 3; y->own = 1; y->see = ty[y->elem].see; y->parts = ty[y->elem].parts ? 2 : 1; }
    if (y->kind == T_RUN) { y->words = 3; y->see = 1; y->parts = 1; }
    if (y->kind == T_STRUCT) {
        y->words = 0;
        for (int i = 0; i < y->nf; i++) {
            Type *f = &ty[y->ft[i]];
            y->off[i] = y->words;
            y->words += f->words;
            y->own |= f->own;
            y->see |= f->see;
            y->parts += f->parts;
        }
    }
    y->big = y->kind == T_STRUCT && y->words > 7;
}
int type_of(int kind, int elem) {
    for (int i = 0; i < nty; i++) if (ty[i].kind == kind && ty[i].elem == elem && kind != T_STRUCT) return i;
    memset(&ty[nty], 0, sizeof ty[0]);
    ty[nty].kind = kind;
    ty[nty].elem = elem;
    type_finish(nty);
    return nty++;
}
void types_reset(void) {
    nty = 0;
    type_of(T_INT, -1);
    type_of(T_STR, -1);
    type_of(T_STRING, -1);
}
const char *type_name(int t) {
    static char buf[8][80];
    static int at;
    char *b = buf[at++ & 7];
    Type *y = &ty[t];
    if (y->kind == T_INT) return "int";
    if (y->kind == T_STR) return "str";
    if (y->kind == T_STRING) return "String";
    if (y->kind == T_LIST) { snprintf(b, 80, "List<%s>", type_name(y->elem)); return b; }
    if (y->kind == T_RUN) { snprintf(b, 80, "[%s]", type_name(y->elem)); return b; }
    return y->name;
}

Block *block_new(void) { return mem(sizeof(Block)); }
void block_add(Block *b, Stmt *s) {
    if (b->n == b->cap) {
        Stmt **n = mem((b->cap * 2 + 8) * sizeof *n);
        memcpy(n, b->s, b->n * sizeof *n);
        b->s = n;
        b->cap = b->cap * 2 + 8;
    }
    b->s[b->n++] = s;
}
Stmt *stmt_new(int k) { Stmt *s = mem(sizeof *s); s->k = k; s->var = -1; return s; }
Expr *expr_new(int k, int t) { Expr *e = mem(sizeof *e); e->k = k; e->t = t; e->var = -1; return e; }

// Type of a place after the first n steps
int type_after(const Fn *f, const Expr *e, int n) {
    int t = f->v[e->var].t;
    for (int i = 0; i < n; i++) t = e->st[i].k == ST_FIELD ? ty[t].ft[e->st[i].f] : ty[t].elem;
    return t;
}

// ---- text ----
// The parser hides the names of a block that has ended behind a quote
static const char *name_of(const Fn *f, int v) { return f->v[v].name + (f->v[v].name[0] == '\''); }
static void put_place(FILE *o, const Fn *f, const Expr *e) {
    fprintf(o, "%s", name_of(f, e->var));
    int t = f->v[e->var].t;
    for (int i = 0; i < e->ns; i++) {
        if (e->st[i].k == ST_FIELD) { fprintf(o, ".%s", ty[t].fn[e->st[i].f]); t = ty[t].ft[e->st[i].f]; }
        else {
            if (e->st[i].ik == IX_RANDOM) fprintf(o, "[?]");
            else if (e->st[i].ik == IX_CONST) fprintf(o, "[%d]", e->st[i].iv);
            else fprintf(o, "[%s]", name_of(f, e->st[i].iv));
            t = ty[t].elem;
        }
    }
}
static void put_expr(FILE *o, const Fn *f, const Expr *e) {
    switch (e->k) {
    case E_INT: fprintf(o, "%d", e->val); break;
    case E_TEXT: fprintf(o, "\"%.*s\"", e->val % 4 + 1, "abcd"); break;
    case E_PLACE: put_place(o, f, e); break;
    case E_SLICE: put_place(o, f, e); fprintf(o, "[..]"); break;
    case E_POP: put_place(o, f, e); fprintf(o, ".pop()"); break;
    case E_FMT: fprintf(o, "fmt("); put_place(o, f, e); fprintf(o, ")"); break;
    case E_LIST: fprintf(o, "["); for (int i = 0; i < e->n; i++) { if (i) fprintf(o, ", "); put_expr(o, f, e->x[i]); } fprintf(o, "]"); break;
    case E_STRUCT:
        fprintf(o, "%s { ", ty[e->t].name);
        for (int i = 0; i < e->n; i++) { if (i) fprintf(o, ", "); fprintf(o, "%s: ", ty[e->t].fn[i]); put_expr(o, f, e->x[i]); }
        fprintf(o, " }");
        break;
    case E_CALL:
        fprintf(o, "%s(", prog.f[e->fn]->name);
        for (int i = 0; i < e->n; i++) { if (i) fprintf(o, ", "); if (prog.f[e->fn]->v[i].kind == V_MUT) fprintf(o, "mut "); put_expr(o, f, e->x[i]); }
        fprintf(o, ")");
        break;
    }
}
static int line;
static void put_block(FILE *o, const Fn *f, const Block *b, int depth);
void (*print_mark)(FILE *o, int line);   // adds something at the end of each line
static void end_line(FILE *o) { if (print_mark) print_mark(o, line); fprintf(o, "\n"); }
static void put_stmt(FILE *o, const Fn *f, Stmt *s, int depth) {
    s->line = ++line;
    fprintf(o, "%*s", depth * 4, "");
    switch (s->k) {
    case S_LET: fprintf(o, "%s %s: %s = ", s->flag & 1 ? "mut" : "let", name_of(f, s->var), type_name(f->v[s->var].t)); put_expr(o, f, s->e); if (f->v[s->var].addr) fprintf(o, " by address"); break;
    case S_ASSIGN: put_place(o, f, s->pl); fprintf(o, " = "); put_expr(o, f, s->e); break;
    case S_PUSH: put_place(o, f, s->pl); fprintf(o, ".push("); put_expr(o, f, s->e); fprintf(o, ")"); break;
    case S_ADD: put_place(o, f, s->pl); fprintf(o, " += "); put_expr(o, f, s->e); break;
    case S_BITS: put_place(o, f, s->pl); fprintf(o, " += 1"); break;
    case S_CLEAR: put_place(o, f, s->pl); fprintf(o, ".clear()"); break;
    case S_EXCL: fprintf(o, "let %s = mut ", name_of(f, s->var)); put_place(o, f, s->pl); break;
    case S_USE: fprintf(o, "print("); put_place(o, f, s->pl); fprintf(o, ")"); break;
    case S_IF: fprintf(o, "if ? {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; if (s->b2 && s->b2->n) { fprintf(o, "%*s} else {", depth * 4, ""); end_line(o); put_block(o, f, s->b2, depth + 1); ++line; } fprintf(o, "%*s}", depth * 4, ""); break;
    case S_LOOP: fprintf(o, "while ? {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; fprintf(o, "%*s}", depth * 4, ""); break;
    case S_REGION: fprintf(o, "region {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; fprintf(o, "%*s}", depth * 4, ""); break;
    case S_FOR: fprintf(o, "%sfor %s in ", s->flag & PAR ? "par " : "", name_of(f, s->var)); put_place(o, f, s->pl); if (f->v[s->var].addr) fprintf(o, " by address"); fprintf(o, " {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; fprintf(o, "%*s}", depth * 4, ""); break;
    case S_FORMUT: fprintf(o, "%sfor %s in mut ", s->flag & PAR ? "par " : "", name_of(f, s->var)); put_place(o, f, s->pl); fprintf(o, " {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; fprintf(o, "%*s}", depth * 4, ""); break;
    case S_BREAK: fprintf(o, "break"); break;
    case S_CONTINUE: fprintf(o, "continue"); break;
    case S_RETURN: fprintf(o, "return"); if (s->e) { fprintf(o, " "); put_expr(o, f, s->e); } break;
    case S_CALL: put_expr(o, f, s->e); break;
    case S_SPAWN: if (s->var >= 0) fprintf(o, "task %s = ", name_of(f, s->var)); else fprintf(o, "spawn "); put_expr(o, f, s->e); break;
    case S_JOIN: if (s->pl) { put_place(o, f, s->pl); fprintf(o, " = "); } fprintf(o, "join %s", name_of(f, s->var)); break;
    case S_SCOPE: fprintf(o, "scope {"); end_line(o); put_block(o, f, s->b1, depth + 1); ++line; fprintf(o, "%*s}", depth * 4, ""); break;
    }
    end_line(o);
}
static void put_block(FILE *o, const Fn *f, const Block *b, int depth) { for (int i = 0; i < b->n; i++) put_stmt(o, f, b->s[i], depth); }

// Also gives every statement the number of its line, which is the node in the trace
void print_prog(FILE *o) {
    line = 0;
    for (int t = 0; t < nty; t++) {
        if (ty[t].kind != T_STRUCT) continue;
        ++line;
        fprintf(o, "struct %s { ", ty[t].name);
        for (int i = 0; i < ty[t].nf; i++) fprintf(o, "%s%s: %s", i ? ", " : "", ty[t].fn[i], type_name(ty[t].ft[i]));
        fprintf(o, " }\n");
    }
    for (int i = 0; i < prog.nf; i++) {
        Fn *f = prog.f[i];
        f->line = ++line;
        fprintf(o, "%sfn %s(", f->closed ? "closed " : "", f->name);
        for (int j = 0; j < f->np; j++) fprintf(o, "%s%s%s: %s", j ? ", " : "", f->v[j].kind == V_MUT ? "mut " : "", name_of(f, j), type_name(f->v[j].t));
        fprintf(o, ")");
        if (f->ret >= 0) fprintf(o, " -> %s", type_name(f->ret));
        fprintf(o, " {");
        end_line(o);
        put_block(o, f, f->body, 1);
        ++line;
        fprintf(o, "}\n");
    }
}

// ---- parser ----
static const char *src, *at;
static char tok[64];
static int lno;
static Fn *cur;
static void bad(const char *what) { fprintf(stderr, "line %d: %s near '%s'\n", lno, what, tok); exit(2); }
static void next(void) {
    for (;;) {
        while (*at == ' ' || *at == '\t' || *at == '\r' || *at == '\n') { if (*at == '\n') lno++; at++; }
        if (at[0] == '/' && at[1] == '/') { while (*at && *at != '\n') at++; continue; }
        break;
    }
    int n = 0;
    if (!*at) { tok[0] = 0; return; }
    if ((*at >= 'a' && *at <= 'z') || (*at >= 'A' && *at <= 'Z') || *at == '_') {
        while ((*at >= 'a' && *at <= 'z') || (*at >= 'A' && *at <= 'Z') || *at == '_' || (*at >= '0' && *at <= '9')) { if (n < 60) tok[n++] = *at; at++; }
    } else if (*at >= '0' && *at <= '9') { while (*at >= '0' && *at <= '9') { if (n < 60) tok[n++] = *at; at++; } }
    else if (*at == '"') { do { if (n < 60) tok[n++] = *at; at++; } while (*at && *at != '"'); if (*at) at++; }
    else if (at[0] == '-' && at[1] == '>') { tok[n++] = '-'; tok[n++] = '>'; at += 2; }
    else if (at[0] == '+' && at[1] == '=') { tok[n++] = '+'; tok[n++] = '='; at += 2; }
    else if (at[0] == '.' && at[1] == '.') { tok[n++] = '.'; tok[n++] = '.'; at += 2; }
    else tok[n++] = *at++;
    tok[n] = 0;
}
static int is(const char *s) { return !strcmp(tok, s); }
static void want(const char *s) { if (!is(s)) { char m[80]; snprintf(m, 80, "'%s' expected", s); bad(m); } next(); }
static int accept(const char *s) { if (is(s)) { next(); return 1; } return 0; }

static int parse_type(void) {
    if (accept("int")) return INT;
    if (accept("str")) return STR;
    if (accept("String")) return STRING;
    if (accept("List")) { want("<"); int t = parse_type(); want(">"); return type_of(T_LIST, t); }
    if (accept("[")) { int t = parse_type(); want("]"); return type_of(T_RUN, t); }
    for (int i = 0; i < nty; i++) if (ty[i].kind == T_STRUCT && is(ty[i].name)) { next(); return i; }
    bad("type expected");
    return 0;
}
static int find_var(const char *s) { for (int i = cur->nv - 1; i >= 0; i--) if (!strcmp(cur->v[i].name, s)) return i; return -1; }
static int new_var(const char *s, int t, int kind) {
    if (cur->nv >= 80) bad("too many variables");
    Var *v = &cur->v[cur->nv];
    memset(v, 0, sizeof *v);
    snprintf(v->name, 16, "%s", s);
    v->t = t;
    v->kind = kind;
    return cur->nv++;
}
static Expr *parse_expr(int want_t);
static Expr *parse_place(void) {
    Expr *e = expr_new(E_PLACE, 0);
    e->var = find_var(tok);
    if (e->var < 0) bad("unknown variable");
    next();
    e->t = cur->v[e->var].t;
    for (;;) {
        if (is(".")) {
            next();
            if (is("pop")) { next(); want("("); want(")"); e->k = E_POP; e->t = ty[e->t].elem; return e; }
            if (is("push") || is("clear")) return e;
            int f = -1;
            for (int i = 0; i < ty[e->t].nf; i++) if (is(ty[e->t].fn[i])) f = i;
            if (f < 0) bad("unknown field");
            next();
            e->st[e->ns].k = ST_FIELD;
            e->st[e->ns++].f = f;
            e->t = ty[e->t].ft[f];
        } else if (is("[")) {
            next();
            if (is("..")) { next(); want("]"); e->k = E_SLICE; Type *y = &ty[e->t]; e->t = y->kind == T_STRING || y->kind == T_STR ? STR : type_of(T_RUN, y->elem); return e; }
            Step *s = &e->st[e->ns++];
            s->k = ST_ELEM;
            if (is("?")) s->ik = IX_RANDOM;
            else if (tok[0] >= '0' && tok[0] <= '9') { s->ik = IX_CONST; s->iv = atoi(tok); }
            else { s->ik = IX_COUNTER; s->iv = find_var(tok); if (s->iv < 0) bad("unknown counter"); }
            next();
            want("]");
            e->t = ty[e->t].elem;
        } else return e;
    }
}
static Expr *parse_expr(int want_t) {
    if (tok[0] >= '0' && tok[0] <= '9') { Expr *e = expr_new(E_INT, INT); e->val = atoi(tok); next(); return e; }
    if (tok[0] == '"') { Expr *e = expr_new(E_TEXT, want_t == STRING ? STRING : STR); e->val = (int)strlen(tok) + 2; next(); return e; }
    if (accept("[")) {
        Expr *e = expr_new(E_LIST, want_t);
        while (!accept("]")) { if (e->n) want(","); e->x[e->n] = parse_expr(ty[want_t].elem); e->n++; }
        return e;
    }
    if (is("fmt")) { next(); want("("); Expr *e = parse_place(); want(")"); if (e->k != E_PLACE) bad("a place is needed"); e->k = E_FMT; e->t = want_t == STR ? STR : STRING; return e; }
    for (int i = 0; i < nty; i++) if (ty[i].kind == T_STRUCT && is(ty[i].name)) {
        next();
        want("{");
        Expr *e = expr_new(E_STRUCT, i);
        e->n = ty[i].nf;
        for (int j = 0; j < e->n; j++) { if (j) want(","); want(ty[i].fn[j]); want(":"); e->x[j] = parse_expr(ty[i].ft[j]); }
        want("}");
        return e;
    }
    if (find_var(tok) < 0) for (int i = 0; i < prog.nf; i++) if (is(prog.f[i]->name)) {
        next();
        want("(");
        Expr *e = expr_new(E_CALL, prog.f[i]->ret);
        e->fn = i;
        e->n = prog.f[i]->np;
        for (int j = 0; j < e->n; j++) { if (j) want(","); accept("mut"); e->x[j] = parse_expr(prog.f[i]->v[j].t); }
        want(")");
        return e;
    }
    return parse_place();
}
static Block *parse_block(void);
static Stmt *parse_stmt(void) {
    Stmt *s;
    int l = lno;
    if (is("let") || is("mut")) {
        int m = is("mut");
        char name[64];
        next();
        strcpy(name, tok);
        next();
        int t = -1;
        if (accept(":")) t = parse_type();
        want("=");
        if (accept("mut")) { s = stmt_new(S_EXCL); s->pl = parse_place(); s->var = new_var(name, s->pl->t, V_EXCL); s->line = l; return s; }
        s = stmt_new(S_LET);
        s->e = parse_expr(t);
        s->var = new_var(name, t < 0 ? s->e->t : t, V_LOCAL);
        s->flag = m;
        if (accept("by")) { want("address"); cur->v[s->var].addr = 1; }
    } else if (accept("if")) {
        want("?");
        s = stmt_new(S_IF);
        s->b1 = parse_block();
        if (accept("else")) s->b2 = parse_block();
    } else if (accept("while")) { want("?"); s = stmt_new(S_LOOP); s->b1 = parse_block(); }
    else if (accept("region")) { s = stmt_new(S_REGION); s->b1 = parse_block(); }
    else if (is("for") || is("par")) {
        int par = accept("par") ? PAR : 0;
        char name[64];
        want("for");
        strcpy(name, tok);
        next();
        want("in");
        int m = accept("mut");
        s = stmt_new(m ? S_FORMUT : S_FOR);
        s->flag = par;
        s->pl = parse_place();
        int keep = cur->nv;
        (void)keep;
        s->var = new_var(name, ty[s->pl->t].elem, m ? V_EXCL : V_ELEM);
        if (accept("by")) { want("address"); cur->v[s->var].addr = 1; }
        s->b1 = parse_block();
    } else if (accept("scope")) { s = stmt_new(S_SCOPE); s->b1 = parse_block(); }
    else if (is("task") || is("spawn")) {
        int named = is("task");
        char name[64];
        next();
        if (named) { strcpy(name, tok); next(); want("="); }
        s = stmt_new(S_SPAWN);
        s->e = parse_expr(-1);
        if (s->e->k != E_CALL) bad("a call is needed");
        if (named) s->var = new_var(name, s->e->t < 0 ? INT : s->e->t, V_TASK);
    } else if (accept("join")) { s = stmt_new(S_JOIN); s->var = find_var(tok); if (s->var < 0) bad("unknown task"); next(); }
    else if (accept("break")) s = stmt_new(S_BREAK);
    else if (accept("continue")) s = stmt_new(S_CONTINUE);
    else if (accept("return")) { s = stmt_new(S_RETURN); if (cur->ret >= 0) s->e = parse_expr(cur->ret); }
    else if (accept("print")) { want("("); s = stmt_new(S_USE); s->pl = parse_place(); want(")"); }
    else if (find_var(tok) < 0) { s = stmt_new(S_CALL); s->e = parse_expr(-1); if (s->e->k != E_CALL) bad("statement expected"); }
    else {
        Expr *p = parse_place();
        if (accept("push")) { s = stmt_new(S_PUSH); s->pl = p; want("("); s->e = parse_expr(ty[p->t].elem); want(")"); }
        else if (accept("clear")) { s = stmt_new(S_CLEAR); s->pl = p; want("("); want(")"); }
        else if (accept("+=")) {
            if (p->t == INT) { s = stmt_new(S_BITS); s->pl = p; parse_expr(INT); }
            else { s = stmt_new(S_ADD); s->pl = p; s->e = parse_expr(STR); }
        } else if (is("=") && !strncmp(at, " join ", 6)) { next(); next(); s = stmt_new(S_JOIN); s->pl = p; s->var = find_var(tok); if (s->var < 0) bad("unknown task"); next(); }
        else { want("="); if (p->t == INT) { s = stmt_new(S_BITS); s->pl = p; parse_expr(INT); } else { s = stmt_new(S_ASSIGN); s->pl = p; s->e = parse_expr(p->t); } }
    }
    s->line = l;
    return s;
}
static Block *parse_block(void) {
    Block *b = block_new();
    want("{");
    int n = cur->nv;
    while (!accept("}")) { if (!tok[0]) bad("'}' expected"); block_add(b, parse_stmt()); }
    // Names end with their block: hide them
    for (int i = n; i < cur->nv; i++) if (cur->v[i].name[0] != '\'') { char t[20]; snprintf(t, 20, "'%s", cur->v[i].name); memcpy(cur->v[i].name, t, 15); cur->v[i].name[15] = 0; }
    return b;
}
// Headers first, so that functions can call each other
static void parse_head(void) {
    int closed = accept("closed");
    want("fn");
    Fn *f = mem(sizeof *f);
    cur = f;
    f->line = lno;
    f->closed = closed;
    snprintf(f->name, 16, "%s", tok);
    next();
    want("(");
    while (!accept(")")) {
        if (f->np) want(",");
        int m = accept("mut");
        char name[64];
        strcpy(name, tok);
        next();
        want(":");
        int t = parse_type();
        new_var(name, t, m ? V_MUT : V_READ);
        f->np++;
    }
    f->ret = accept("->") ? parse_type() : -1;
}
int parse_prog(const char *text) {
    types_reset();
    memset(&prog, 0, sizeof prog);
    src = at = text;
    lno = 1;
    next();
    while (accept("struct")) {
        int t = nty++;
        memset(&ty[t], 0, sizeof ty[t]);
        ty[t].kind = T_STRUCT;
        ty[t].elem = -1;
        snprintf(ty[t].name, 24, "%s", tok);
        next();
        want("{");
        while (!accept("}")) {
            if (ty[t].nf) want(",");
            snprintf(ty[t].fn[ty[t].nf], 16, "%s", tok);
            next();
            want(":");
            int y = parse_type();
            ty[t].ft[ty[t].nf++] = y;
        }
        type_finish(t);
    }
    const char *at0 = at;
    char tok0[64];
    int lno0 = lno;
    strcpy(tok0, tok);
    while (tok[0]) {
        parse_head();
        prog.f[prog.nf++] = cur;
        if (!is("{")) bad("'{' expected");
        int depth = 0;
        do { if (is("{")) depth++; if (is("}")) depth--; next(); } while (depth && tok[0]);
    }
    at = at0;
    lno = lno0;
    strcpy(tok, tok0);
    for (int i = 0; i < prog.nf; i++) {
        Fn *f = prog.f[i];
        parse_head();
        cur = f;
        f->body = parse_block();
    }
    return prog.nf;
}
