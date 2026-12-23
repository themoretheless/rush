// Programs become traces (the text form of compiler/mttext.r) and code for the machine. Both have the same variables and decision points
#include "model.h"

Code code[24];
int ninst, inst_fn[24], inst_closed[24];
char *trace;
int ntrace;
static int cap;
static void emit(const char *fmt, ...) {
    if (ntrace + 600 > cap) { cap = cap * 2 + (1 << 20); trace = realloc(trace, cap); }
    va_list a;
    va_start(a, fmt);
    ntrace += vsnprintf(trace + ntrace, 600, fmt, a);
    va_end(a);
}

// A place: variable, path as text, how it is reached, the same for the machine
typedef struct { int who, way, t; char path[120]; RPlace r; } P;
// A value: nothing (a constant) or what is at a place. look: a container or String where a view is wanted; slice: only a part
typedef struct { int have, t, look, slice, a, b; P p; } Val;

static Fn *F;
static int closed;                       // the instance being built is closed
// The closed instance of function fn: what runs as a task and what is called through a table
static int closed_of(int fn) {
    if (prog.f[fn]->closed) return fn;
    for (int i = prog.nf; i < ninst; i++) if (inst_fn[i] == fn) return i;
    inst_fn[ninst] = fn;
    inst_closed[ninst] = 1;
    return ninst++;
}
// The instance of function fn that is called from here: a closed function calls closed ones where several arguments may be changed
static int instance(int fn) {
    int muts = 0;
    for (int i = 0; i < prog.f[fn]->np; i++) if (prog.f[fn]->v[i].kind == V_MUT && (ty[prog.f[fn]->v[i].t].own || ty[prog.f[fn]->v[i].t].see)) muts++;
    if (!closed || muts < 2 || prog.f[fn]->closed) return fn;
    return closed_of(fn);
}
enum { DYN = 40 };                       // instance DYN + f stands for a call of closed function f of which only the type is known
static Code *C;
static int tv[80];                       // variable of the program -> variable of the trace or ALIAS + alias
static int blk, nblk, dead, node;
static int pos[600];
static int ends[400], nends;             // variables that end with their block
static struct { int out, next, first, scope, task; } loops[16];
// Tasks that may still run: the variable of the trace that holds what they use, their exclusive aliases. joined: surely awaited already
static struct { int var, na, al[40], joined; } tk[100];
static int ntk, scope_task;              // the entry that takes tasks without a name
static char is_task[400];
static int nloops, here;
static int opts;                         // choices for the whole program: 1 look at field 0, 2 temporaries end too, 4 drops before return, 8 values through temporaries

static Ins *ins(int op) {
    if (C->n == C->cap) { C->cap = C->cap * 2 + 256; C->c = realloc(C->c, C->cap * sizeof(Ins)); }
    Ins *i = &C->c[C->n++];
    memset(i, 0, sizeof *i);
    i->op = op;
    i->line = node;
    i->pt = -1;
    return i;
}
static const char *who_name(int who) {
    static char b[8][16];
    static int at;
    char *s = b[at++ & 7];
    if (who >= ALIAS) snprintf(s, 16, "x%d", who - ALIAS); else snprintf(s, 16, "%d", who);
    return s;
}
static const char *path_of(const P *p) { return p->path[0] ? p->path : "."; }
static const char *class_of(int t) { return ty[t].own ? "owned" : ty[t].see ? "view" : "plain"; }

static int new_block(void) { return nblk++; }
static void at_block(int b) { emit("at %d\n", b); blk = b; pos[b] = C->n; dead = 0; }
static void edge(int to) { emit("edge %d %d\n", blk, to); }
static void go_to(int to) { edge(to); ins(I_JMP)->a = to; dead = 1; }

static int trace_var(const char *kind, int t, int addr) {
    emit("var %s %s %d\n", kind, class_of(t), node);
    C->vt[C->nv] = t;
    C->va[C->nv] = addr;
    C->vs[C->nv] = here;
    ins(I_DEF)->a = C->nv;
    return C->nv++;
}
static P var_place(int who, int t) {
    P p;
    memset(&p, 0, sizeof p);
    p.who = who;
    p.t = t;
    p.r.who = who;
    p.r.t0 = t;
    return p;
}
static P temp(int t, int addr) {
    int v = trace_var("temp", t, addr);
    if (opts & 2) ends[nends++] = v;
    return var_place(v, t);
}
static void step_field(P *p, int f) {
    if (!(p->way & MF_THRU)) snprintf(p->path + strlen(p->path), 12, p->path[0] ? ".%d" : "%d", f);
    p->r.st[p->r.n].k = ST_FIELD;
    p->r.st[p->r.n].f = ty[p->t].off[f];
    p->t = ty[p->t].ft[f];
    p->r.st[p->r.n++].t = p->t;
}
static void step_elem(P *p, int slot) {
    if (ty[p->t].kind == T_RUN) p->way |= MF_THRU;
    else if (!(p->way & MF_THRU)) snprintf(p->path + strlen(p->path), 12, p->path[0] ? ".0.*" : "0.*");
    p->r.st[p->r.n].k = ST_ELEM;
    p->r.st[p->r.n].slot = slot;
    p->t = p->t == STR || p->t == STRING ? INT : ty[p->t].elem;
    p->r.st[p->r.n++].t = p->t;
}
static int slot_new(int constant) {
    Ins *i = ins(I_RAND);
    i->a = C->nslot++;
    i->b = constant;
    return i->a;
}
static P place(const Expr *e) {
    P p = var_place(tv[e->var], F->v[e->var].t);
    for (int i = 0; i < e->ns; i++) {
        if (e->st[i].k == ST_FIELD) step_field(&p, e->st[i].f);
        else step_elem(&p, slot_new(e->st[i].ik == IX_CONST ? e->st[i].iv : -1));
    }
    return p;
}

static int bits(int t) { return ty[t].own * MV_OWN + ty[t].see * MV_SEE; }
static int flat(int t) { return t == STRING || (ty[t].kind == T_LIST && !bits(ty[t].elem)); }
static int flags_of(int t, const Val *v) {
    int fl = v->p.way & (MF_EACH | MF_OUT), inner = t == STR ? 0 : ty[t].kind == T_RUN ? bits(ty[t].elem) : 0;
    if (v->look) {
        if (v->p.way & MF_THRU) fl |= MF_THRU | MV_SEE; else fl |= MF_LOOK | inner;
        if (!inner) fl |= MF_FLAT;
    } else {
        fl |= (v->p.way & MF_THRU) | bits(t);
        if (flat(t)) fl |= MF_FLAT;
    }
    if (v->slice) fl |= MF_PART;
    if (v->p.who < ALIAS && !is_task[v->p.who] && ty[C->vt[v->p.who]].parts == 1) fl |= MF_ONLY;
    return fl;
}
static const char *look_path(const Val *v) {
    static char b[4][130];
    static int at;
    if (!v->look || (v->p.way & MF_THRU) || !(opts & 1)) return path_of(&v->p);
    char *s = b[at++ & 3];
    snprintf(s, 130, v->p.path[0] ? "%s.0" : "0", v->p.path);
    return s;
}

// The place d gets the value v
static void store(const P *d, const Val *v, int more) {
    if (!v->have) return;
    int fl = flags_of(d->t, v) | more;
    if (d->t == INT) {
        emit("use %s %s %d\n", who_name(v->p.who), path_of(&v->p), node);
        Ins *i = ins(I_READINT);
        i->d = d->r;
        i->s = v->p.r;
        return;
    }
    emit("get %s %s %s %s %d %d\n", who_name(d->who), path_of(d), who_name(v->p.who), look_path(v), fl, node);
    Ins *i = ins(I_GET);
    i->pt = C->npt++;
    i->fl = fl;
    i->t = d->t;
    i->st = v->p.t;
    i->d = d->r;
    i->s = v->p.r;
    i->a = v->slice ? v->a : -1;
    i->b = v->b;
}
static void use(const P *p) {
    // Through an exclusive alias also when it is a number: rule X has to see it
    if (bits(p->t) || p->r.n || p->who >= ALIAS) emit("use %s %s %d\n", who_name(p->who), path_of(p), node);
}
static void into(const P *d, const Expr *e);
static void call(const Expr *e, int res, int task);

// The value of an expression where type t is wanted: held by a place, a temporary one if need be
static Val value(const Expr *e, int t) {
    Val v;
    memset(&v, 0, sizeof v);
    v.t = t;
    if (e->k == E_PLACE || e->k == E_SLICE) {
        v.have = 1;
        v.p = place(e);
        int k = ty[v.p.t].kind, to = ty[t].kind;
        v.look = (k == T_STRING && to == T_STR) || (k == T_LIST && to == T_RUN);
        if (e->k == E_SLICE) { v.slice = 1; v.a = slot_new(-1); v.b = slot_new(-1); }
        return v;
    }
    P x = temp(t, 0);
    into(&x, e);
    v.have = 1;
    v.p = x;
    return v;
}

// The value of an expression goes into a place that has nothing yet
static void into(const P *d, const Expr *e) {
    Ins *i;
    switch (e->k) {
    case E_INT: i = ins(I_TEXT); i->d = d->r; i->t = INT; i->a = e->val; return;
    case E_TEXT:
        if (d->t == STRING) emit("new %s %s own %d\n", who_name(d->who), path_of(d), node);
        i = ins(I_TEXT);
        i->pt = d->t == STRING ? C->npt++ : -1;
        i->d = d->r;
        i->t = d->t;
        i->a = e->val;
        return;
    case E_FMT: {
        P s = place(e);
        use(&s);
        emit("new %s %s %s %d\n", who_name(d->who), path_of(d), d->t == STRING ? "own" : "see", node);
        i = ins(I_TEXT);
        i->pt = C->npt++;
        i->d = d->r;
        i->t = d->t;
        i->b = 1;
        i->s = s.r;
        i->st = s.t;
        return;
    }
    case E_PLACE: case E_SLICE: { Val v = value(e, d->t); store(d, &v, 0); return; }
    case E_LIST: {
        if (!e->n) { i = ins(I_LIST); i->d = d->r; i->t = d->t; return; }
        emit("new %s %s own %d\n", who_name(d->who), path_of(d), node);
        i = ins(I_LIST);
        i->pt = C->npt++;
        i->d = d->r;
        i->t = d->t;
        i->n = e->n;
        for (int k = 0; k < e->n; k++) { int s = slot_new(k); P x = *d; step_elem(&x, s); into(&x, e->x[k]); }
        return;
    }
    case E_STRUCT: for (int k = 0; k < e->n; k++) { P x = *d; step_field(&x, k); into(&x, e->x[k]); } return;
    case E_CALL: {
        if (d->who < ALIAS && !d->r.n) { call(e, d->who, -1); return; }
        P r = temp(d->t, 0);
        call(e, r.who, -1);
        Val v = { .have = 1, .t = d->t, .p = r };
        store(d, &v, 0);
        return;
    }
    case E_POP: {
        P c = place(e), x = c;
        step_elem(&x, -1);
        x.way |= MF_OUT;
        Val v = { .have = 1, .t = d->t, .p = x };
        if (d->t == INT) store(d, &v, 0); else store(d, &v, 0);
        emit("write %s %s %d %d\n", who_name(x.who), path_of(&x), MF_SHORT, node);
        i = ins(I_SHRINK);
        i->d = c.r;
        return;
    }
    }
}

static int excl(const P *p);
// task: the entry of tk that waits for it, -1 = an ordinary call
static void call(const Expr *e, int res, int task) {
    Fn *g = prog.f[e->fn];
    Val v[8];
    P m[8];
    for (int i = 0; i < g->np; i++) if (g->v[i].kind != V_MUT) v[i] = value(e->x[i], g->v[i].t);
    for (int i = 0; i < g->np; i++) if (g->v[i].kind == V_MUT) m[i] = place(e->x[i]);
    if (task >= 0) for (int i = 0; i < g->np; i++) if (g->v[i].kind == V_MUT) {
        m[i] = var_place(excl(&m[i]), m[i].t);
        if (tk[task].na < 40) tk[task].al[tk[task].na++] = m[i].who;
    }
    int first = C->npt;
    C->npt += g->np + 1;
    int to = task >= 0 ? closed_of(e->fn) : instance(e->fn);
    emit("call %d ", g->closed || task >= 0 ? DYN + to : to);
    if (task >= 0) emit("%d %d", res, MF_TASK | (g->ret < 0 ? 0 : bits(g->ret) | (g->ret == STR || flat(g->ret) || (ty[g->ret].kind == T_RUN && !bits(ty[g->ret].elem)) ? MF_FLAT : 0)));
    else if (res < 0) emit("- 0"); else emit("%d %d", res, bits(g->ret) | (g->ret == STR || flat(g->ret) || (ty[g->ret].kind == T_RUN && !bits(ty[g->ret].elem)) ? MF_FLAT : 0));
    emit(" %d :", node);
    Ins *c = ins(task >= 0 ? I_SPAWN : I_CALL);
    c->a = to;
    c->b = res;
    c->pt = first;
    c->n = g->np;
    c->t = g->ret;
    for (int i = 0; i < g->np; i++) {
        int t = g->v[i].t, fl;
        if (i) emit(" ,");
        c->at[i] = t;
        if (g->v[i].kind == V_MUT) {
            c->arg[i] = m[i].r;
            c->af[i] = MF_MUT;
            if (bits(t)) emit(" %s %s %d", who_name(m[i].who), path_of(&m[i]), MF_MUT | bits(t)); else emit(" -");
            continue;
        }
        fl = flags_of(t, &v[i]);
        if (g->v[i].addr) fl |= MF_ADDR;
        c->arg[i] = v[i].p.r;
        c->af[i] = fl;
        if (v[i].look) c->af[i] |= 1 << 20;
        if (v[i].slice) { c->af[i] |= 1 << 21; c->arg[i].st[7].slot = v[i].a; c->arg[i].st[6].slot = v[i].b; }
        if (bits(t)) emit(" %s %s %d", who_name(v[i].p.who), look_path(&v[i]), fl); else emit(" -");
    }
    emit("\n");
}

static void drops(int from) {
    for (int i = nends - 1; i >= from; i--) {
        emit("drop %d %d\n", ends[i], node);
        Ins *d = ins(I_DROP);
        d->a = ends[i];
        d->pt = C->npt++;
    }
}
static int enter(const char *kind) {
    emit("enter %s %d\n", kind, node);
    int s = C->ns++;
    C->sup[s] = here;
    here = s;
    ins(I_ENTER)->a = s;
    return s;
}
static void leave(void) { emit("leave\n"); here = C->sup[here]; }

static void block(const Block *b);
static int task_var(int t);
static void await_one(int i);
static void body_of_loop(const Stmt *s, int scope, int head, int out, void (*first)(const Stmt *, void *), void *arg) {
    loops[nloops].out = out;
    loops[nloops].next = head;
    loops[nloops].first = nends;
    loops[nloops].task = ntk;
    loops[nloops++].scope = scope;
    int base = nends;
    if (first) first(s, arg);
    if (s->flag & PAR) scope_task = task_var(INT);           // tasks that a round starts end with it
    block(s->b1);
    if (s->flag & PAR) { ntk--; if (!dead) await_one(ntk); }
    if (!dead) {
        node = s->line;
        drops(base);
        ins(I_ROUND)->a = scope;
        go_to(head);
    }
    nends = base;
    nloops--;
}
typedef struct { P c; int slot; } Each;
static void first_each(const Stmt *s, void *arg) {
    Each *x = arg;
    int t = F->v[s->var].t, addr = F->v[s->var].addr;
    int e = trace_var("local", t, addr);
    tv[s->var] = e;
    P d = var_place(e, t), el = x->c;
    step_elem(&el, x->slot);
    el.way |= MF_EACH;
    Val v = { .have = 1, .t = t, .p = el };
    store(&d, &v, addr ? MF_ADDR : 0);
    if (bits(t)) ends[nends++] = e;
}
static int excl(const P *p) {
    emit("excl %s %s %d\n", who_name(p->who), path_of(p), node);
    Ins *i = ins(I_EXCL);
    i->a = C->na;
    i->d = p->r;
    return ALIAS + C->na++;
}
static void first_mut(const Stmt *s, void *arg) {
    Each *x = arg;
    P el = x->c;
    step_elem(&el, x->slot);
    tv[s->var] = excl(&el);
}

// The variable of the trace for tasks; its type is that of the result
static int task_var(int t) {
    int x = trace_var("local", t, 0);
    ntrace--;
    while (trace[ntrace - 1] != '\n') ntrace--;
    emit("var local resource %d\n", node);
    is_task[x] = 1;
    tk[ntk].var = x;
    tk[ntk].na = tk[ntk].joined = 0;
    return ntk++;
}
static void await_one(int i) {
    if (tk[i].joined) return;
    emit("use %d . %d\n", tk[i].var, node);
    for (int k = 0; k < tk[i].na; k++) emit("use %s . %d\n", who_name(tk[i].al[k]), node);
    ins(I_AWAIT)->a = tk[i].var;
}
static void await_from(int from) { for (int i = ntk - 1; i >= from; i--) await_one(i); }
static int bare_spawn(const Block *b) {
    for (int i = 0; b && i < b->n; i++) {
        const Stmt *s = b->s[i];
        if (s->k == S_SPAWN && s->var < 0) return 1;
        if (s->k != S_SCOPE && !(s->flag & PAR) && (bare_spawn(s->b1) || bare_spawn(s->b2))) return 1;
    }
    return 0;
}

static void assign(const Stmt *s) {
    P d;
    Val v;
    int other = s->e->k == E_PLACE && s->e->var != s->pl->var && !(opts & 8);
    memset(&v, 0, sizeof v);
    if (other) v = value(s->e, s->pl->t);
    else if (s->e->k == E_PLACE || s->e->k == E_SLICE) {
        Val w = value(s->e, s->pl->t);
        P x = temp(s->pl->t, 0);
        store(&x, &w, 0);
        v.have = 1;
        v.t = x.t;
        v.p = x;
    } else v = value(s->e, s->pl->t);
    d = place(s->pl);
    emit("set %s %s %d\n", who_name(d.who), path_of(&d), node);
    Ins *i = ins(I_SET);
    i->pt = C->npt++;
    i->d = d.r;
    i->t = d.t;
    store(&d, &v, 0);
}
static void append(const P *c, int op) {
    emit("append %s %s %d\n", who_name(c->who), path_of(c), node);
    Ins *i = ins(op);
    i->pt = C->npt++;
    i->d = c->r;
    i->t = c->t;
}

static void stmt(const Stmt *s) {
    node = s->line;
    Ins *i;
    switch (s->k) {
    case S_LET: {
        int t = F->v[s->var].t, addr = F->v[s->var].addr;
        Val v;
        if (addr) {
            v = value(s->e, t);
            tv[s->var] = trace_var("local", t, 1);
            P d = var_place(tv[s->var], t);
            store(&d, &v, MF_ADDR);
        } else if ((opts & 8) && s->e->k != E_PLACE) {
            v = value(s->e, t);
            tv[s->var] = trace_var("local", t, 0);
            P d = var_place(tv[s->var], t);
            store(&d, &v, 0);
        } else {
            int x = trace_var("local", t, 0);
            P d = var_place(x, t);
            into(&d, s->e);
            tv[s->var] = x;
        }
        if (bits(t)) ends[nends++] = tv[s->var];
        return;
    }
    case S_ASSIGN: assign(s); return;
    case S_PUSH: {
        int t = ty[s->pl->t].elem;
        if ((s->e->k == E_TEXT || s->e->k == E_FMT || s->e->k == E_INT) && !(opts & 8)) {
            P c = place(s->pl);
            if (s->e->k == E_FMT) { P src = place(s->e); use(&src); (void)src; }
            append(&c, I_APPEND);
            step_elem(&c, -1);
            into(&c, s->e);
            return;
        }
        Val v = value(s->e, t);
        P c = place(s->pl);
        append(&c, I_APPEND);
        step_elem(&c, -1);
        store(&c, &v, 0);
        return;
    }
    case S_ADD: {
        Val v = value(s->e, STR);
        P x = v.p;
        if (v.look || v.slice || v.p.r.n) { x = temp(STR, 0); store(&x, &v, 0); }
        P d = place(s->pl);
        append(&d, I_ADDTEXT);
        C->c[C->n - 1].s = x.r;
        use(&x);
        return;
    }
    case S_BITS: {
        P d = place(s->pl);
        emit("write %s %s 0 %d\n", who_name(d.who), path_of(&d), node);
        i = ins(I_BITS);
        i->d = d.r;
        return;
    }
    case S_CLEAR: {
        P d = place(s->pl), x = d;
        step_elem(&x, -1);
        emit("write %s %s %d %d\n", who_name(d.who), path_of(&x), MF_SHORT, node);
        i = ins(I_CLEAR);
        i->d = d.r;
        return;
    }
    case S_EXCL: { P d = place(s->pl); tv[s->var] = excl(&d); return; }
    case S_USE: {
        P d = place(s->pl);
        use(&d);
        i = ins(I_USE);
        i->d = d.r;
        i->t = d.t;
        return;
    }
    case S_IF: {
        int yes = new_block(), no = s->b2 && s->b2->n ? new_block() : -1, out = new_block();
        edge(yes);
        edge(no >= 0 ? no : out);
        i = ins(I_MAYBE);
        i->a = yes;
        i->b = no >= 0 ? no : out;
        at_block(yes);
        block(s->b1);
        int live = !dead || no < 0;
        if (!dead) go_to(out);
        if (no >= 0) { at_block(no); block(s->b2); if (!dead) { live = 1; go_to(out); } }
        dead = 1;
        if (live) at_block(out);
        return;
    }
    case S_LOOP: {
        int head = new_block(), in = new_block(), out = new_block(), sc = enter("loop");
        go_to(head);
        at_block(head);
        edge(in);
        edge(out);
        i = ins(I_MAYBE);
        i->a = in;
        i->b = out;
        at_block(in);
        body_of_loop(s, sc, head, out, 0, 0);
        leave();
        at_block(out);
        ins(I_LEAVE)->a = sc;
        return;
    }
    case S_FOR: case S_FORMUT: {
        Each x;
        if (s->k == S_FOR) {
            Val v = value(s->pl, s->pl->t);
            P h = temp(s->pl->t, 0);
            store(&h, &v, 0);
            x.c = h;
        } else { P p = place(s->pl); x.c = var_place(excl(&p), p.t); }
        x.slot = slot_new(0);
        C->c[C->n - 1].c = 1;
        int head = new_block(), in = new_block(), out = new_block(), sc = enter(s->flag & PAR ? "task" : "loop"), was = scope_task;
        if (s->flag & PAR) { i = ins(I_PAR); i->a = sc; i->c = x.slot; i->d = x.c.r; }
        go_to(head);
        at_block(head);
        edge(in);
        edge(out);
        i = ins(I_EACH);
        i->b = s->flag & PAR;
        i->fl = i->b;
        i->a = in;
        i->b = out;
        i->c = x.slot;
        i->d = x.c.r;
        at_block(in);
        body_of_loop(s, sc, head, out, s->k == S_FOR ? first_each : first_mut, &x);
        scope_task = was;
        leave();
        at_block(out);
        ins(I_LEAVE)->a = sc;
        return;
    }
    case S_REGION: {
        int sc = enter("region");
        block(s->b1);
        leave();
        if (!dead) { int b = new_block(); go_to(b); at_block(b); ins(I_LEAVE)->a = sc; }
        return;
    }
    case S_BREAK: await_from(loops[nloops - 1].task); drops(loops[nloops - 1].first); go_to(loops[nloops - 1].out); return;
    case S_CONTINUE: await_from(loops[nloops - 1].task); drops(loops[nloops - 1].first); ins(I_ROUND)->a = loops[nloops - 1].scope; go_to(loops[nloops - 1].next); return;
    case S_RETURN:
        if (s->e) { P d = var_place(C->res, F->ret); if (s->e->k == E_CALL) { Val v = value(s->e, F->ret); store(&d, &v, 0); } else into(&d, s->e); }
        await_from(0);
        if (opts & 4) drops(0);
        emit("return %d\n", node);
        ins(I_RET);
        dead = 1;
        return;
    case S_CALL: call(s->e, -1, -1); return;
    case S_SPAWN: {
        int k = s->var >= 0 ? task_var(F->v[s->var].t) : scope_task;
        if (s->var >= 0) tv[s->var] = tk[k].var;
        call(s->e, tk[k].var, k);
        C->c[C->n - 1].fl = s->var < 0;                      // nobody wants the result
        return;
    }
    case S_JOIN: {
        for (int i = 0; i < ntk; i++) if (tk[i].var == tv[s->var]) { await_one(i); tk[i].joined = 1; }
        if (!s->pl) return;
        P r = var_place(tv[s->var], F->v[s->var].t), d = place(s->pl);
        strcpy(r.path, "0");
        Val v = { .have = 1, .t = r.t, .p = r };
        emit("set %s %s %d\n", who_name(d.who), path_of(&d), node);
        i = ins(I_SET);
        i->pt = C->npt++;
        i->d = d.r;
        i->t = d.t;
        store(&d, &v, 0);
        return;
    }
    case S_SCOPE: {
        int was = scope_task;
        scope_task = task_var(INT);
        block(s->b1);
        if (!dead) await_one(scope_task);
        ntk--;
        scope_task = was;
        return;
    }
    }
}
static void block(const Block *b) {
    int first = nends, tasks = b == F->body ? 0 : ntk;       // the tasks of a function without a name are awaited before its variables end
    char was[100];
    for (int i = 0; i < ntk; i++) was[i] = (char)tk[i].joined;
    for (int i = 0; i < b->n && !dead; i++) stmt(b->s[i]);
    if (!dead) { await_from(tasks); drops(first); }
    nends = first;
    ntk = tasks;
    for (int i = 0; i < ntk; i++) tk[i].joined = was[i];
}

static void function(int n) {
    F = prog.f[inst_fn[n]];
    closed = inst_closed[n];
    C = &code[n];
    C->n = C->nv = C->na = C->ns = C->nslot = C->npt = 0;
    C->res = -1;
    node = F->line;
    here = 0;
    C->ns = 1;
    C->sup[0] = -1;
    nblk = nends = nloops = dead = ntk = 0;
    memset(is_task, 0, sizeof is_task);
    emit("fn %d %s%s\n", n, F->name, closed ? " closed" : "");
    emit("at 0\n");
    blk = 0;
    pos[nblk++] = 0;
    for (int i = 0; i < F->np; i++) {
        Var *v = &F->v[i];
        if (v->kind == V_READ) v->addr = ty[v->t].big;
        emit("param %s %s %d\n", v->kind == V_MUT ? "mut" : "read", class_of(v->t), F->line);
        C->vt[C->nv] = v->t;
        C->va[C->nv] = v->kind == V_MUT || v->addr;
        C->vs[C->nv] = 0;
        tv[i] = C->nv++;
    }
    if (F->ret >= 0) {
        emit("result %s %d\n", class_of(F->ret), F->line);
        C->vt[C->nv] = F->ret;
        C->va[C->nv] = 0;
        C->vs[C->nv] = 0;
        C->res = C->nv++;
    }
    for (int i = 0; i < C->nv; i++) ins(I_DEF)->a = i;
    if (bare_spawn(F->body)) scope_task = task_var(INT);
    block(F->body);
    if (!dead) await_from(0);
    if (!dead) { emit("return %d\n", node); ins(I_RET); }
    emit("end\n");
    for (int i = 0; i < C->n; i++) {
        Ins *x = &C->c[i];
        if (x->op == I_JMP) x->a = pos[x->a];
        if (x->op == I_MAYBE || x->op == I_EACH) { x->a = pos[x->a]; x->b = pos[x->b]; }
    }
}

// Adds the traces of the program to `trace`
void lower_prog(void) {
    opts = prog.opts;
    for (int i = 0; i < prog.nf; i++) for (int j = 0; j < prog.f[i]->np; j++) if (prog.f[i]->v[j].kind == V_READ) prog.f[i]->v[j].addr = ty[prog.f[i]->v[j].t].big;
    ninst = prog.nf;
    for (int i = 0; i < prog.nf; i++) { inst_fn[i] = i; inst_closed[i] = prog.f[i]->closed; }
    for (int i = 0; i < ninst; i++) function(i);
    for (int i = 0; i < ninst; i++) {
        const Fn *f = prog.f[inst_fn[i]];
        if (!inst_closed[i]) continue;
        emit("extern %d %s %d\n", DYN + i, f->name, f->np);
        for (int j = 0; j < f->np; j++) if (bits(f->v[j].t)) emit("open %d %d %d\n", j, bits(f->v[j].t), f->v[j].kind == V_MUT);
        if (f->ret >= 0 && bits(f->ret)) emit("open -1 %d 0\n", bits(f->ret));
    }
}
