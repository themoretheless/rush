// Random programs
#include "model.h"

static uint64_t state;
uint64_t rnd64(void) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state * 0x2545f4914f6cdd1dull; }
void rnd_seed(uint64_t s) { state = s * 0x9e3779b97f4a7c15ull + 0x7f4a7c15ull; if (!state) state = 1; rnd64(); rnd64(); rnd64(); }
int rnd(int n) { return (int)((rnd64() >> 33) % (uint64_t)n); }

static Fn *f;
static int vis[80], nvis;                // variables that can be seen here
static int frozen[80];                   // number of exclusive aliases into the variable
static int pool[40], npool;              // types for variables
static int in_loop, budget;
static int focus = -1;                   // a variable that the next statements prefer, so that values travel

static int pick_type(void) { return pool[rnd(npool)]; }
static void add_pool(int t) { for (int i = 0; i < npool; i++) if (pool[i] == t) return; if (npool < 40) pool[npool++] = t; }

// Every program has a character of its own: some kinds of statements and values are missing, others are frequent, there are few types
static int ws[17], we[9];
static int weigh(const int *w, int n) {
    int all = 0;
    for (int i = 0; i < n; i++) all += w[i];
    if (!all) return rnd(n);
    int r = rnd(all);
    for (int i = 0; i < n; i++) { r -= w[i]; if (r < 0) return i; }
    return n - 1;
}
static void make_character(void) {
    static const int s0[17] = { [S_LET] = 12, [S_ASSIGN] = 12, [S_PUSH] = 14, [S_ADD] = 10, [S_BITS] = 3, [S_CLEAR] = 3, [S_EXCL] = 4, [S_USE] = 8, [S_IF] = 7, [S_LOOP] = 6,
                                [S_FOR] = 5, [S_FORMUT] = 3, [S_CALL] = 9, [S_REGION] = 3 };
    static const int e0[9] = { [E_PLACE] = 12, [E_SLICE] = 6, [E_LIST] = 5, [E_STRUCT] = 5, [E_CALL] = 7, [E_POP] = 3, [E_FMT] = 3, [E_TEXT] = 3, [E_INT] = 0 };
    static const int f[8] = { 0, 1, 1, 1, 1, 2, 3, 4 };
    int calm = rnd(4) == 0;
    for (int i = 0; i < 17; i++) ws[i] = s0[i] * (calm ? 1 : f[rnd(8)]);
    for (int i = 0; i < 9; i++) we[i] = e0[i] * (calm ? 1 : f[rnd(8)]);
}
static int make_struct(int n) {
    int nf = 1 + rnd(3), t = nty++;
    memset(&ty[t], 0, sizeof ty[t]);
    ty[t].kind = T_STRUCT;
    ty[t].elem = -1;
    snprintf(ty[t].name, 24, "S%d", n);
    for (int j = 0; j < nf; j++) { ty[t].ft[j] = rnd(6) == 0 ? INT : pick_type(); snprintf(ty[t].fn[j], 16, "f%d", j); }
    ty[t].nf = nf;
    type_finish(t);
    if (ty[t].words > 24 || !(ty[t].own | ty[t].see)) { nty--; return -1; }
    return t;
}
static void make_types(void) {
    types_reset();
    npool = 0;
    int theme = rnd(8);
    add_pool(STRING);
    if (theme != 1) add_pool(STR);
    if (theme == 0 || theme == 1 || theme >= 6) add_pool(type_of(T_LIST, STRING));
    if (theme == 0 || theme == 2 || theme >= 6) add_pool(type_of(T_LIST, STR));
    if (theme == 3) { add_pool(type_of(T_LIST, STRING)); add_pool(type_of(T_RUN, STRING)); }
    if (theme == 4) { add_pool(type_of(T_LIST, STRING)); add_pool(type_of(T_LIST, type_of(T_LIST, STRING))); }
    if (theme == 5) { add_pool(type_of(T_LIST, STRING)); add_pool(type_of(T_LIST, INT)); }
    int n = theme >= 5 ? 1 + rnd(theme == 7 ? 3 : 1) : rnd(2);
    for (int i = 0; i < n; i++) {
        int t = make_struct(i);
        if (t < 0) { i--; continue; }
        add_pool(t);
        if (rnd(2)) add_pool(type_of(T_LIST, t));
        if (rnd(4) == 0) add_pool(type_of(T_RUN, t));
    }
}

// ---- places ----
typedef struct { int var, ns; Step st[6]; } Cand;
static Cand cand[400];
static int ncand;
static void reach(int v, int t, int want, Cand c, int depth, int must) {
    if (t == want && ncand < 400) cand[ncand++] = c;
    if (depth >= 4 || c.ns >= 5) return;
    Type *y = &ty[t];
    if (y->kind == T_STRUCT) for (int i = 0; i < y->nf; i++) { Cand d = c; d.st[d.ns].k = ST_FIELD; d.st[d.ns++].f = i; reach(v, y->ft[i], want, d, depth + 1, must); }
    if (y->kind == T_LIST || (y->kind == T_RUN && !must)) { Cand d = c; d.st[d.ns].k = ST_ELEM; d.st[d.ns].ik = IX_RANDOM; d.ns++; reach(v, y->elem, want, d, depth + 1, must); }
}
static int in_par, par_floor;                    // variables in front of this number are outside of the parallel loop: nobody changes them
static int can_change(const Var *v, int i) { return i >= par_floor && (v->kind == V_MUT || v->kind == V_EXCL || (v->kind == V_LOCAL && !v->addr)); }
static Expr *gen_place(int want, int must) {
    ncand = 0;
    for (int i = 0; i < nvis; i++) {
        Var *v = &f->v[vis[i]];
        if (must && !can_change(v, vis[i])) continue;
        if (frozen[vis[i]] && rnd(12)) continue;
        Cand c = { .var = vis[i] };
        reach(vis[i], v->t, want, c, 0, must);
    }
    if (!ncand) return 0;
    // Short ones more often
    Cand *c = &cand[rnd(ncand)];
    for (int i = 0; i < 2; i++) { Cand *d = &cand[rnd(ncand)]; if (d->ns < c->ns) c = d; }
    if (focus >= 0 && rnd(2)) for (int i = 0; i < 6; i++) { Cand *d = &cand[rnd(ncand)]; if (d->var == focus) { c = d; break; } }
    Expr *e = expr_new(E_PLACE, want);
    e->var = c->var;
    e->ns = c->ns;
    memcpy(e->st, c->st, sizeof c->st);
    return e;
}

static Expr *gen_expr(int t, int depth);
static Expr *gen_call(int fn, int depth) {
    Fn *g = prog.f[fn];
    Expr *e = expr_new(E_CALL, g->ret);
    e->fn = fn;
    e->n = g->np;
    for (int i = 0; i < g->np; i++) {
        if (g->v[i].kind == V_MUT) {
            for (int k = 0; k < 3; k++) {
                e->x[i] = gen_place(g->v[i].t, 1);
                if (!e->x[i]) return 0;
                int twice = 0;
                for (int j = 0; j < i; j++) if (g->v[j].kind == V_MUT && e->x[j]->var == e->x[i]->var) twice = 1;
                if (!twice) break;
                if (k == 2 && rnd(10)) return 0;
            }
        } else e->x[i] = gen_expr(g->v[i].t, depth + 1);
    }
    return e;
}
static Expr *gen_text(int t) { Expr *e = expr_new(E_TEXT, t); e->val = rnd(20); return e; }
static Expr *gen_expr(int t, int depth) {
    Type *y = &ty[t];
    Expr *e;
    int text = y->kind == T_STR || y->kind == T_STRING;
    if (t == INT) { if (rnd(5) < 2 && (e = gen_place(INT, 0))) return e; e = expr_new(E_INT, INT); e->val = rnd(9); return e; }
    for (int tries = 0; tries < 6; tries++) {
        int k = weigh(we, 9);
        if (depth > 2 && (k == E_CALL || k == E_STRUCT || k == E_LIST)) k = E_TEXT;
        switch (k) {
        case E_PLACE: if ((e = gen_place(t, 0))) return e; continue;
        case E_SLICE:
            if (y->kind == T_STR) { e = rnd(3) ? gen_place(STRING, 0) : gen_place(STR, 0); if (!e) continue; if (rnd(2) || e->t == STR) { e->k = E_SLICE; e->t = STR; } return e; }
            if (y->kind == T_RUN) { e = gen_place(type_of(T_LIST, y->elem), 0); if (!e) e = gen_place(t, 0); if (!e) continue; if (rnd(2)) { e->k = E_SLICE; e->t = t; } return e; }
            continue;
        case E_FMT:
            if (!text) continue;
            e = rnd(4) ? gen_place(rnd(2) ? STR : STRING, 0) : gen_place(pick_type(), 0);
            if (!e) continue;
            e->k = E_FMT;
            e->t = t;
            return e;
        case E_TEXT: if (text) return gen_text(t); continue;
        case E_LIST:
            if (y->kind != T_LIST) continue;
            e = expr_new(E_LIST, t);
            e->n = depth > 1 ? rnd(2) : rnd(8) == 0 ? 0 : 1 + rnd(2);
            for (int i = 0; i < e->n; i++) e->x[i] = gen_expr(y->elem, depth + 1);
            return e;
        case E_STRUCT: if (y->kind == T_STRUCT) break; continue;
        case E_CALL: {
            int c[12], n = 0;
            for (int i = 0; i < prog.nf - 1; i++) if (prog.f[i]->ret == t) c[n++] = i;
            if (n && (e = gen_call(c[rnd(n)], depth))) return e;
            continue;
        }
        case E_POP: e = gen_place(type_of(T_LIST, t), 1); if (!e) continue; e->k = E_POP; e->t = t; return e;
        default: continue;
        }
        break;
    }
    if (text) return gen_text(t);
    if (y->kind == T_STRUCT) {
        e = expr_new(E_STRUCT, t);
        e->n = y->nf;
        for (int i = 0; i < e->n; i++) e->x[i] = gen_expr(y->ft[i], depth + 1);
        return e;
    }
    e = expr_new(E_LIST, t);
    if (y->kind == T_LIST && depth < 3) { e->n = 1; e->x[0] = gen_expr(y->elem, depth + 1); }
    return e;
}

// ---- statements ----
static int new_var(int t, int kind) {
    if (f->nv >= 78) return -1;
    Var *v = &f->v[f->nv];
    memset(v, 0, sizeof *v);
    snprintf(v->name, 16, "%c%d", kind == V_EXCL ? 'p' : kind == V_ELEM ? 'e' : 'v', f->nv);
    v->t = t;
    v->kind = kind;
    frozen[f->nv] = 0;
    return f->nv++;
}
static int list_types[40], nlist;
static int pick_list(int runs) {
    nlist = 0;
    for (int i = 0; i < npool; i++) if (ty[pool[i]].kind == T_LIST || (runs && ty[pool[i]].kind == T_RUN)) list_types[nlist++] = pool[i];
    return nlist ? list_types[rnd(nlist)] : -1;
}
static Block *gen_block(int n, int depth);

// Programs with tasks: one in four. Decided without rnd, so the others stay what they were
static int with_tasks;
static int open_tasks[80], nopen;
static Stmt *gen_task(int depth) {
    int what = rnd(8);
    if (what < 3 && nopen) {
        Stmt *s = stmt_new(S_JOIN);
        s->var = open_tasks[rnd(nopen)];
        if (rnd(5) && ty[f->v[s->var].t].own + ty[f->v[s->var].t].see) s->pl = gen_place(f->v[s->var].t, 1);
        return s;
    }
    if (what == 3 && depth < 3 && budget > 2) {
        Stmt *s = stmt_new(S_SCOPE);
        s->b1 = gen_block(2 + rnd(4), depth + 1);
        return s;
    }
    if (prog.nf < 2 || f->nv > 60) return 0;
    Stmt *s = stmt_new(S_SPAWN);
    if (!(s->e = gen_call(rnd(prog.nf - 1), 0))) return 0;
    if (rnd(3)) {
        int t = s->e->t;
        s->var = new_var(t < 0 ? INT : t, V_TASK);
        if (t < 0) f->v[s->var].t = INT;
        open_tasks[nopen++] = s->var;
    }
    for (int i = 0; i < s->e->n; i++) if (prog.f[s->e->fn]->v[i].kind == V_MUT && rnd(8)) frozen[s->e->x[i]->var]++;
    return s;
}

static Stmt *gen_stmt(int depth) {
    Stmt *s;
    if (with_tasks && rnd(4) == 0 && (s = gen_task(depth))) return s;
    for (int tries = 0; tries < 10; tries++) {
        int k = weigh(ws, 17);
        if ((k == S_IF || k == S_LOOP || k == S_FOR || k == S_FORMUT || k == S_REGION) && (depth > 3 || budget < 2)) continue;
        if ((k == S_LET || k == S_EXCL || k == S_FOR || k == S_FORMUT) && f->nv > 60) continue;
        if (k == S_LET && nvis > 4 && rnd(nvis) > 3) continue;
        s = stmt_new(k);
        switch (k) {
        case S_LET: {
            int t = pick_type();
            s->e = gen_expr(t, 0);
            s->flag = 1;
            int addr = s->e->k == E_PLACE && s->e->t == t && ty[t].kind == T_STRUCT && s->e->ns && rnd(3) == 0;
            s->var = new_var(t, V_LOCAL);
            f->v[s->var].addr = addr;
            vis[nvis++] = s->var;
            return s;
        }
        case S_ASSIGN: { int t = pick_type(); if (!(s->pl = gen_place(t, 1))) continue; s->e = gen_expr(t, 0); return s; }
        case S_PUSH: { int t = pick_list(0); if (t < 0 || !(s->pl = gen_place(t, 1))) continue; s->e = gen_expr(ty[t].elem, 0); return s; }
        case S_ADD: if (!(s->pl = gen_place(STRING, 1))) continue; s->e = gen_expr(STR, 1); return s;
        case S_BITS: if (!(s->pl = gen_place(INT, 1))) continue; return s;
        case S_CLEAR: { int t = pick_list(0); if (t < 0 || !(s->pl = gen_place(t, 1))) continue; return s; }
        case S_EXCL: {
            int t = pick_type();
            if (!(s->pl = gen_place(t, 1))) continue;
            s->var = new_var(t, V_EXCL);
            frozen[s->pl->var]++;
            vis[nvis++] = s->var;
            return s;
        }
        case S_USE: if (!(s->pl = gen_place(pick_type(), 0))) continue; return s;
        case S_IF: s->b1 = gen_block(1 + rnd(3), depth + 1); if (rnd(2)) s->b2 = gen_block(1 + rnd(3), depth + 1); return s;
        case S_LOOP: in_loop++; s->b1 = gen_block(1 + rnd(4), depth + 1); in_loop--; return s;
        case S_FOR: case S_FORMUT: {
            int m = k == S_FORMUT, t = pick_list(!m);
            if (t < 0 || !(s->pl = gen_place(t, m))) continue;
            s->var = new_var(ty[t].elem, m ? V_EXCL : V_ELEM);
            if (!m && ty[ty[t].elem].kind == T_STRUCT && rnd(3) == 0) f->v[s->var].addr = 1;
            int keep = nvis, was = frozen[s->pl->var];
            vis[nvis++] = s->var;
            if (m) frozen[s->pl->var]++;
            int loops = in_loop, floor = par_floor, tasks = nopen, par = in_par, was_open[80];
            memcpy(was_open, open_tasks, sizeof was_open);
            if (with_tasks && rnd(3) == 0) { s->flag |= PAR; par_floor = s->var; in_loop = nopen = 0; in_par = 1; }
            else in_loop++;
            s->b1 = gen_block(1 + rnd(4), depth + 1);
            in_loop = loops;
            par_floor = floor;
            nopen = tasks;
            memcpy(open_tasks, was_open, sizeof was_open);
            in_par = par;
            nvis = keep;
            frozen[s->pl->var] = was;
            return s;
        }
        case S_CALL: { int c = rnd(prog.nf); if (c == prog.nf - 1 || !(s->e = gen_call(c, 0))) continue; return s; }
        case S_REGION: s->b1 = gen_block(1 + rnd(4), depth + 1); return s;
        default: continue;
        }
    }
    s = stmt_new(S_USE);
    if (nvis && (s->pl = gen_place(f->v[vis[rnd(nvis)]].t, 0))) return s;
    return 0;
}
static void follow(const Stmt *s) {
    if (rnd(3) == 0) return;
    if (s->k == S_LET || s->k == S_EXCL) focus = s->var;
    else if (s->pl && (s->k == S_ASSIGN || s->k == S_PUSH || s->k == S_ADD)) focus = rnd(2) && s->e && s->e->var >= 0 ? s->e->var : s->pl->var;
}
static Block *gen_block(int n, int depth) {
    Block *b = block_new();
    int keep = nvis, was[80], tasks = nopen;
    memcpy(was, frozen, sizeof was);
    for (int i = 0; i < n && budget > 0; i++) { budget--; Stmt *s = gen_stmt(depth); if (s) { block_add(b, s); follow(s); } }
    if (depth) {
        int r = rnd(20);
        if (in_loop && r < 3) block_add(b, stmt_new(r == 0 ? S_BREAK : S_CONTINUE));
        else if (r == 3 && !in_par) { Stmt *s = stmt_new(S_RETURN); if (f->ret >= 0) s->e = gen_expr(f->ret, 0); block_add(b, s); }
    }
    nvis = keep;
    nopen = tasks;
    memcpy(frozen, was, sizeof was);
    return b;
}

static Stmt *print_var(int v) { Stmt *s = stmt_new(S_USE); s->pl = expr_new(E_PLACE, f->v[v].t); s->pl->var = v; return s; }
void generate(uint64_t seed) {
    rnd_seed(seed);
    memset(&prog, 0, sizeof prog);
    make_character();
    make_types();
    prog.opts = rnd(16);
    prog.nf = 1 + rnd(4);
    with_tasks = ((seed * 0x9e3779b97f4a7c15ull) >> 40 & 3) == 0;
    for (int i = 0; i < prog.nf; i++) {
        f = prog.f[i] = mem(sizeof(Fn));
        int last = i == prog.nf - 1;
        snprintf(f->name, 16, last ? "main" : "f%d", i);
        f->ret = last || rnd(3) == 0 ? -1 : pick_type();
        f->np = last ? 0 : 1 + rnd(3);
        for (int j = 0; j < f->np; j++) { int m = rnd(5) < 2; new_var(pick_type(), m ? V_MUT : V_READ); }
        if (!last && rnd(8) == 0) f->closed = 1;
    }
    for (int i = 0; i < prog.nf; i++) {
        f = prog.f[i];
        int last = i == prog.nf - 1;
        nvis = in_loop = nopen = par_floor = in_par = 0;
        focus = -1;
        memset(frozen, 0, sizeof frozen);
        for (int j = 0; j < f->np; j++) vis[nvis++] = j;
        budget = last ? 5 + rnd(14) : 2 + rnd(8);
        Block *start = block_new();
        if (last) for (int j = 0; j < 2 + rnd(3); j++) {
            int t = pick_type();
            Stmt *s = stmt_new(S_LET);
            s->e = gen_expr(t, 0);
            s->flag = 1;
            s->var = new_var(t, V_LOCAL);
            vis[nvis++] = s->var;
            block_add(start, s);
        }
        f->body = gen_block(budget, 0);
        for (int j = 0; j < f->body->n; j++) block_add(start, f->body->s[j]);
        f->body = start;
        // At the end most of what is there is used once more
        nvis = 0;
        for (int j = 0; j < f->nv; j++) { int top = j < f->np; for (int k = 0; k < start->n; k++) if (start->s[k]->k == S_LET && start->s[k]->var == j) top = 1; if (top) vis[nvis++] = j; }
        int often = last ? 2 : 6;
        for (int j = 0; j < nvis && j < 8; j++) if (rnd(often) == 0 || (last && rnd(3) == 0)) block_add(start, print_var(vis[j]));
        if (f->ret >= 0 && rnd(12)) { Stmt *s = stmt_new(S_RETURN); s->e = gen_expr(f->ret, 0); block_add(start, s); }
    }
}
