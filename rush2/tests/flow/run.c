// The machine: runs the code of lower.c. Memory is a set of buffers in regions; a buffer that was given back or whose region has ended
// must not be touched again. Without answers everything is copied into a region that never ends: that is the meaning of the program
#include "model.h"

int trace_run;
enum { ALIVE, FREED, ENDED };
typedef struct { I *w; int n, reg, next, st, freg, fep; } Buf;
typedef struct { int alive, epoch, first, owner; } Reg;       // owner: the thread that may take and give memory here, 0 = nobody asks
typedef struct { int buf, off; } Addr;
typedef struct { int fn, var[400], slot[600], reg[200], frame[200], open[200], nopen, D, R[8], T, level, serial; Addr al[400]; } Act;

static Buf bufs[60000];
static int nbuf;
static I words[1 << 20];
static int nwords;
static Reg regs[8000];
static int nreg;
static Act acts[400];
static int depth, serials;
// Tasks: they run at some moment between their start and the place where they are awaited, each as a thread of its own. What they make for
// places outside lies in regions of theirs until they are awaited; then the regions become part of the ones they stand for
typedef struct { Act act; int fn, state, var, serial, me, drop, np, line, D, Dto, Dep, R[8], Rto[8], Rep[8], how, reg, t; uint64_t rs, h; I res[64]; } Task;
enum { WAITING, RUNNING, HAS_ENDED, JOINED };
static Task tasks[120];
static int ntasks, waiting, me, threads, running;
static uint64_t ts, log_h;
// Parallel loops that run: their rounds come in any order, each as a thread. For a region outside a round has one of its own that stands for it
typedef struct { int serial, scope, n, at, order[8], me, ns, real[40], own[40], round[40]; uint64_t rs, h, hs[8]; } Par;
static Par pars[60];
static int npar;
static Run *R;
static int ref, tight;
static uint64_t rs;
static I alive;

static uint32_t roll(void) { rs = rs * 6364136223846793005ull + 1442695040888963407ull; return (uint32_t)(rs >> 33); }

static void fail(const char *fmt, ...) {
    if (R->fail || R->cut) return;                      // a run that was cut short says nothing any more
    va_list a;
    va_start(a, fmt);
    vsnprintf(R->msg, sizeof R->msg, fmt, a);
    va_end(a);
    R->fail = 1;
}
static int reg_new(void) {
    if (nreg >= 8000) { R->cut = 1; return 1; }
    regs[nreg].alive = 1;
    regs[nreg].epoch = 0;
    regs[nreg].first = 0;
    regs[nreg].owner = me;
    return nreg++;
}
static void reg_reset(int r) {
    for (int b = regs[r].first; b; b = bufs[b].next) {
        if (bufs[b].st == ALIVE) { bufs[b].st = ENDED; alive -= bufs[b].n; }
        else if (bufs[b].st == FREED && bufs[b].freg != r && regs[bufs[b].freg].alive && regs[bufs[b].freg].epoch == bufs[b].fep)
            fail("a free list keeps memory of a region that has ended");
    }
    regs[r].first = 0;
    regs[r].epoch++;
}
static void reg_end(int r) { reg_reset(r); regs[r].alive = 0; }

static int buf_new(int r, int n) {
    if (nbuf >= 60000 || nwords + n > (1 << 20)) { R->cut = 1; return 0; }
    if (!regs[r].alive) { fail("memory is taken from a region that has ended"); return 0; }
    if (regs[r].owner && regs[r].owner != me && !ref) { fail("memory is taken from a region of another task"); return 0; }
    Buf *b = &bufs[nbuf];
    b->w = words + nwords;
    memset(b->w, 0, n * sizeof(I));
    nwords += n;
    b->n = n;
    b->reg = r;
    b->st = ALIVE;
    b->next = regs[r].first;
    regs[r].first = nbuf;
    alive += n;
    if (alive > R->peak) R->peak = alive;
    return nbuf++;
}
static void buf_give(int b, int r) {
    if (!b) return;
    if (bufs[b].st != ALIVE) { fail("memory is given back twice"); return; }
    if (bufs[b].reg == 0) { fail("constant memory is given back"); return; }
    if (!regs[r].alive) { fail("memory is given back to a region that has ended"); return; }
    if (regs[r].owner && regs[r].owner != me && !ref) { fail("memory is given back to a region of another task"); return; }
    bufs[b].st = FREED;
    bufs[b].freg = r;
    bufs[b].fep = regs[r].epoch;
    alive -= bufs[b].n;
}
static I *look(Addr a, int n, const char *what) {
    static I zero[64];
    if (a.buf <= 0 || a.buf >= nbuf) { fail("%s of a wrong address", what); return zero; }
    Buf *b = &bufs[a.buf];
    if (b->st != ALIVE) { fail(b->st == FREED ? "%s of memory that was given back" : "%s of memory whose region has ended", what); return zero; }
    if (a.off < 0 || a.off + n > b->n) { fail("%s outside of a buffer", what); return zero; }
    return b->w + a.off;
}
static I rd(Addr a, int i) { a.off += i; return *look(a, 1, "read"); }
static void wr(Addr a, int i, I v) {
    a.off += i;
    if (a.buf && bufs[a.buf].reg == 0) { fail("write into constant memory"); return; }
    I *p = look(a, 1, "write");
    if (!R->fail) *p = v;
}

// The address of a place; buf 0 = there is no such element
static Addr where(Act *a, const RPlace *p) {
    Addr x;
    int t = p->t0;
    if (p->who >= ALIAS) x = a->al[p->who - ALIAS];
    else {
        x.buf = a->var[p->who];
        x.off = 0;
        if (code[a->fn].va[p->who]) { Addr q = x; x.buf = (int)rd(q, 0); x.off = (int)rd(q, 1); }
    }
    for (int i = 0; i < p->n && x.buf; i++) {
        const RStep *s = &p->st[i];
        if (s->k == ST_FIELD) x.off += s->f;
        else {
            int run = ty[t].kind == T_RUN || ty[t].kind == T_STR;
            I b = rd(x, 0), off = run ? rd(x, 1) : 0, len = run ? rd(x, 2) : rd(x, 1);
            if (len <= 0 || R->fail) return (Addr){0, 0};
            I k = s->slot < 0 ? len - 1 : a->slot[s->slot] % len;
            x.buf = (int)b;
            x.off = (int)(off + k * ty[s->t].words);
        }
        t = s->t;
    }
    return x;
}

static void copy_val(int t, Addr x, int how, int reg) {
    Type *y = &ty[t];
    if (y->kind == T_STRUCT) { for (int i = 0; i < y->nf; i++) copy_val(y->ft[i], (Addr){x.buf, x.off + y->off[i]}, how, reg); return; }
    if (y->kind == T_INT || R->fail) return;
    int view = y->kind == T_STR || y->kind == T_RUN;
    if (view && how < 2) return;
    int w = y->kind == T_STR || y->kind == T_STRING ? 1 : ty[y->elem].words;
    I b = rd(x, 0), off = view ? rd(x, 1) : 0, len = view ? rd(x, 2) : rd(x, 1);
    if (len == 0) { wr(x, 0, 0); wr(x, 1, 0); wr(x, 2, 0); return; }
    int nb = buf_new(reg, (int)len * w);
    if (R->fail || R->cut) return;
    I *from = look((Addr){(int)b, (int)off}, (int)len * w, "read");
    if (R->fail) return;
    memcpy(bufs[nb].w, from, len * w * sizeof(I));
    R->copies++;
    R->words += (int)len * w;
    wr(x, 0, nb);
    wr(x, 1, view ? 0 : len);
    wr(x, 2, len);
    if (w != 1 || (y->kind != T_STR && y->kind != T_STRING)) for (I i = 0; i < len; i++) copy_val(y->elem, (Addr){nb, (int)i * w}, how, reg);
}
static void free_val(int t, Addr x, int reg) {
    Type *y = &ty[t];
    if (R->fail) return;
    if (y->kind == T_STRUCT) { for (int i = 0; i < y->nf; i++) free_val(y->ft[i], (Addr){x.buf, x.off + y->off[i]}, reg); return; }
    if (y->kind != T_STRING && y->kind != T_LIST) return;
    I b = rd(x, 0), len = rd(x, 1), cap = rd(x, 2);
    if (cap == 0) return;
    if (y->kind == T_LIST && ty[y->elem].own) for (I i = 0; i < len; i++) free_val(y->elem, (Addr){(int)b, (int)i * ty[y->elem].words}, reg);
    buf_give((int)b, reg);
}
static uint64_t mix(uint64_t h, uint64_t v) { h ^= v + 0x9e3779b97f4a7c15ull + (h << 6) + (h >> 2); return h * 0xff51afd7ed558ccdull; }
static uint64_t render(int t, Addr x, uint64_t h) {
    Type *y = &ty[t];
    if (R->fail) return h;
    if (y->kind == T_INT) return mix(h, (uint64_t)rd(x, 0));
    if (y->kind == T_STRUCT) { for (int i = 0; i < y->nf; i++) h = render(y->ft[i], (Addr){x.buf, x.off + y->off[i]}, h); return h; }
    int view = y->kind == T_STR || y->kind == T_RUN;
    I b = rd(x, 0), off = view ? rd(x, 1) : 0, len = view ? rd(x, 2) : rd(x, 1);
    h = mix(h, (uint64_t)len + 77);
    int e = y->kind == T_STR || y->kind == T_STRING ? INT : y->elem;
    for (I i = 0; i < len && !R->fail; i++) h = render(e, (Addr){(int)b, (int)(off + i * ty[e].words)}, h);
    return h;
}

static int stand_in(const Act *a, int real, int from) {
    if (ref || regs[real].owner == me || !regs[real].owner) return real;
    for (int k = from - 1; k >= 0; k--) {
        Par *p = &pars[k];
        if (p->serial != a->serial) continue;
        for (int i = 0; i < p->ns; i++) if (p->real[i] == real && p->round[i] == p->order[p->at]) return p->own[i];
        if (p->ns >= 40) { R->cut = 1; return real; }
        p->real[p->ns] = real;
        p->round[p->ns] = p->order[p->at];
        return p->own[p->ns++] = reg_new();
    }
    return real;
}
static int region0(Act *a, int r);
static int region(Act *a, int r) { return stand_in(a, region0(a, r), npar); }
static int region0(Act *a, int r) {
    if (r >= 0) {
        for (int i = 0; i < a->nopen; i++) if (a->open[i] == r) return a->reg[r];
        fail("the answer names a scope that is not open");
        return 1;
    }
    if (r == MR_TASK) return a->T;
    if (r == MR_D) { if (!a->D) fail("the answer names D, but the function has no region for its result"); return a->D; }
    if (r <= MR_P0 && r > MR_P0 - 8) { if (!a->R[MR_P0 - r]) fail("the answer names the region of a parameter that was not handed over"); return a->R[MR_P0 - r]; }
    fail("a region that does not exist: %d", r);
    return 1;
}

// The value a get brings: its words in `out`
static void bring(Act *a, int fl, int t, int st, const RPlace *src, int sa, int sb, Ans *an, I *out) {
    Addr s = where(a, src);
    int how = an ? an->how : 2, reg = 0;
    if (R->fail) return;
    if (how) reg = an ? region(a, an->reg) : 1;
    Type *y = &ty[t];
    if (fl & MF_ADDR) {
        if (s.buf && how) {
            I tmp[64];
            memcpy(tmp, look(s, y->words, "read"), y->words * sizeof(I));
            int nb = buf_new(reg, y->words);
            if (R->fail || R->cut) return;
            memcpy(bufs[nb].w, tmp, y->words * sizeof(I));
            s = (Addr){nb, 0};
            copy_val(t, s, how, reg);
        }
        out[0] = s.buf;
        out[1] = s.off;
        return;
    }
    for (int i = 0; i < y->words; i++) out[i] = 0;
    if (!s.buf) return;
    int from = ty[st].kind, is_look = (from == T_STRING && y->kind == T_STR) || (from == T_LIST && y->kind == T_RUN);
    if (is_look || sa >= 0) {
        I b = rd(s, 0), off = is_look ? 0 : rd(s, 1), len = is_look ? rd(s, 1) : rd(s, 2);
        int w = y->kind == T_STR ? 1 : ty[y->elem].words;
        if (sa >= 0) { I k = a->slot[sa] % (len + 1); off += k * w; len = a->slot[sb] % (len - k + 1); }
        if (R->fail || len == 0) return;
        if (how == 2 || (how && is_look)) {
            int nb = buf_new(reg, (int)len * w);
            if (R->cut || R->fail) return;
            I *p = look((Addr){(int)b, (int)off}, (int)len * w, "read");
            if (R->fail) return;
            memcpy(bufs[nb].w, p, len * w * sizeof(I));
            R->copies++;
            R->words += (int)len * w;
            if (y->kind == T_RUN) for (I i = 0; i < len; i++) copy_val(y->elem, (Addr){nb, (int)i * w}, how, reg);
            b = nb;
            off = 0;
        }
        out[0] = b;
        out[1] = off;
        out[2] = len;
        return;
    }
    memcpy(out, look(s, y->words, "read"), y->words * sizeof(I));
    if (how && !R->fail) {
        // The copy is made in a frame of its own
        int tmp = buf_new(2, y->words);
        if (R->cut || R->fail) return;
        memcpy(bufs[tmp].w, out, y->words * sizeof(I));
        copy_val(t, (Addr){tmp, 0}, how, reg);
        memcpy(out, bufs[tmp].w, y->words * sizeof(I));
        bufs[tmp].st = ENDED;
        alive -= y->words;
    }
}
static void clear_words(Addr x, int n) { if (x.buf) for (int i = 0; i < n; i++) wr(x, i, 0); }

static void scope_begin(Act *a, int s) {
    a->reg[s] = reg_new();
    a->frame[s] = reg_new();
    a->open[a->nopen++] = s;
}
static void scope_pop(Act *a) {
    int s = a->open[--a->nopen];
    reg_end(a->reg[s]);
    reg_end(a->frame[s]);
}
static void make_text(Addr d, int t, int n, uint64_t h, int reg) {
    int nb = buf_new(reg, n);
    if (R->fail || R->cut) return;
    for (int i = 0; i < n; i++) { bufs[nb].w[i] = (I)(h >> (i * 5) & 31) + 97; }
    wr(d, 0, nb);
    wr(d, 1, t == STRING ? n : 0);
    wr(d, 2, n);
}

static void grow(Act *a, Ins *i, Ans *an, Addr d, int w, int extra) {
    I b = rd(d, 0), len = rd(d, 1), cap = rd(d, 2);
    int reg = an ? region(a, an->reg) : 1;
    if (R->fail) return;
    if (len + extra > cap) {
        I room = tight ? len + extra : (len + extra) * 2;
        int nb = buf_new(reg, (int)room * w);
        if (R->cut || R->fail) return;
        if (len) { I *p = look((Addr){(int)b, 0}, (int)len * w, "read"); if (R->fail) return; memcpy(bufs[nb].w, p, len * w * sizeof(I)); }
        if (cap && an && an->giv) buf_give((int)b, reg);
        wr(d, 0, nb);
        wr(d, 2, room);
    } else for (int k = 0; k < extra * w; k++) wr((Addr){(int)b, (int)len * w}, k, 0);
    wr(d, 1, len + extra);
    (void)i;
}

static void log_add(uint64_t h) {
    if (running) { log_h = mix(log_h, h); return; }
    if (R->nlog >= 4000) { R->cut = 1; return; }
    R->lline[R->nlog] = R->line;
    R->log[R->nlog++] = h;
}
static void call(Act *a, Ins *i, Ans *tab);
static void spawn(Act *a, Ins *i, Ans *tab);
static void await(Act *a, int var);
static void run_task(Task *t);
static void reg_join(int r, int to, int epoch);
static void par_begin(Act *a, const Ins *i) {
    Addr d = where(a, &i->d);
    int run = ty[i->d.n ? i->d.st[i->d.n - 1].t : i->d.t0].kind == T_RUN;
    if (npar >= 60) R->cut = 1;
    if (R->fail || R->cut) return;
    Par *p = &pars[npar++];
    memset(p, 0, sizeof *p);
    I len = d.buf ? rd(d, run ? 2 : 1) : 0;
    p->serial = a->serial;
    p->scope = i->a;
    p->n = len > 6 ? 6 : (int)len;
    p->at = -1;
    p->me = me;
    p->rs = rs;
    for (int k = 0; k < p->n; k++) p->order[k] = k;
    if (!ref) for (int k = p->n - 1; k > 0; k--) {
        ts = ts * 6364136223846793005ull + 1442695040888963407ull;
        int j = (int)((ts >> 33) % (uint64_t)(k + 1)), x = p->order[k];
        p->order[k] = p->order[j];
        p->order[j] = x;
    }
}
// The next round, -1 = the loop ends
static int par_next(Act *a) {
    Par *p = &pars[npar - 1];
    if (npar == 0 || p->serial != a->serial) { fail("a parallel loop was left"); return -1; }
    int s = p->scope;
    if (p->at >= 0) { p->hs[p->order[p->at]] = log_h; log_h = p->h; running--; }
    p->at++;
    if (p->at < p->n) {
        int k = p->order[p->at];
        me = ++threads;
        rs = (p->rs + (uint64_t)k * 77) * 0x9e3779b97f4a7c15ull;
        p->h = log_h;
        log_h = 11;
        running++;
        regs[a->reg[s]].owner = regs[a->frame[s]].owner = me;
        return k;
    }
    me = p->me;
    rs = p->rs * 31 + 7;
    regs[a->reg[s]].owner = regs[a->frame[s]].owner = me;
    npar--;
    for (int k = 0; k < p->n; k++) {
        log_add(p->hs[k]);
        for (int i = 0; i < p->ns; i++) if (p->round[i] == k && !R->fail) { int to = stand_in(a, p->real[i], npar); regs[p->own[i]].owner = me; reg_join(p->own[i], to, regs[to].epoch); }
    }
    return -1;
}
static void run_fn(Act *a) {
    Code *C = &code[a->fn];
    Ans *tab = ref ? 0 : ans[a->fn];
    int pc = 0;
    while (!R->fail && !R->cut) {
        Ins *i = &C->c[pc++];
        Ans *an = i->pt >= 0 && tab ? &tab[i->pt] : 0;
        R->line = i->line;
        if (++R->steps > 3000) { R->cut = 1; return; }
        if (waiting && !ref && running < 20) {
            ts = ts * 6364136223846793005ull + 1442695040888963407ull;
            if (ts >> 61 == 0) { int n = (int)((ts >> 33) % (uint64_t)ntasks); for (int k = 0; k < ntasks; k++) if (tasks[(n + k) % ntasks].state == WAITING) { run_task(&tasks[(n + k) % ntasks]); break; } }
            if (R->fail || R->cut) return;
            R->line = i->line;
        }
        if (trace_run > 1) fprintf(stderr, "    fn %d op %d line %d\n", a->fn, i->op, i->line);
        switch (i->op) {
        case I_DEF:
            // Parameters have been made by the caller
            if (i->a < C->nv && !(i->a < prog.f[inst_fn[a->fn]]->np && a->var[i->a] > 0)) a->var[i->a] = buf_new(a->frame[C->vs[i->a]], C->va[i->a] ? 2 : ty[C->vt[i->a]].words);
            break;
        case I_TEXT: {
            Addr s = {0, 0};
            uint64_t h = 0x12345678abcdefull * (i->a + 3);
            int n = i->a % 4 + 1;
            if (i->b) { s = where(a, &i->s); h = s.buf ? render(i->st, s, 1) : 5; n = (int)(h >> 60) % 4 + 1; }
            Addr d = where(a, &i->d);
            if (R->fail || !d.buf) break;
            if (i->t == INT) { wr(d, 0, i->a); break; }
            if (i->t == STR && !i->b) { wr(d, 0, 1); wr(d, 1, i->a % 5); wr(d, 2, n); break; }
            make_text(d, i->t, n, h, an ? region(a, an->reg) : 1);
            break;
        }
        case I_LIST: {
            Addr d = where(a, &i->d);
            if (!d.buf || !i->n) break;
            int nb = buf_new(an ? region(a, an->reg) : 1, i->n * ty[ty[i->t].elem].words);
            if (R->cut || R->fail) break;
            wr(d, 0, nb);
            wr(d, 1, i->n);
            wr(d, 2, i->n);
            break;
        }
        case I_GET: {
            I w[64];
            bring(a, i->fl, i->t, i->st, &i->s, i->a, i->b, an, w);
            if (R->fail || R->cut) break;
            if (i->fl & MF_ADDR) { Addr f = {a->var[i->d.who], 0}; wr(f, 0, w[0]); wr(f, 1, w[1]); }
            else {
                Addr d = where(a, &i->d);
                if (d.buf) for (int k = 0; k < ty[i->t].words; k++) wr(d, k, w[k]);
            }
            if (an && an->clr) { Addr s = where(a, &i->s); clear_words(s, ty[i->st].words); }
            if (an && an->how && (i->fl & MF_OUT) && an->giv) { Addr s = where(a, &i->s); if (s.buf) free_val(i->st, s, region(a, an->tmp)); }
            break;
        }
        case I_READINT: {
            Addr s = where(a, &i->s), d = where(a, &i->d);
            I v = s.buf ? rd(s, 0) : 0;
            if (d.buf) wr(d, 0, v);
            break;
        }
        case I_SET: {
            Addr d = where(a, &i->d);
            if (!d.buf) break;
            if (an && an->giv) free_val(i->t, d, region(a, an->reg));
            clear_words(d, ty[i->t].words);
            break;
        }
        case I_APPEND: { Addr d = where(a, &i->d); if (d.buf) grow(a, i, an, d, ty[ty[i->t].elem].words, 1); break; }
        case I_ADDTEXT: {
            Addr d = where(a, &i->d), v = where(a, &i->s);
            if (!d.buf || !v.buf || R->fail) break;
            I len = rd(v, 2), old = rd(d, 1);
            if (len == 0 || old > 30) break;
            grow(a, i, an, d, 1, (int)len);
            for (I k = 0; k < len && !R->fail && !R->cut; k++) wr((Addr){(int)rd(d, 0), (int)(old + k)}, 0, rd((Addr){(int)rd(v, 0), (int)(rd(v, 1) + k)}, 0));
            break;
        }
        case I_BITS: { Addr d = where(a, &i->d); if (d.buf) wr(d, 0, rd(d, 0) + 1); break; }
        case I_CLEAR: { Addr d = where(a, &i->d); if (d.buf) wr(d, 1, 0); break; }
        case I_SHRINK: { Addr d = where(a, &i->d); if (d.buf && rd(d, 1) > 0) wr(d, 1, rd(d, 1) - 1); break; }
        case I_USE: {
            Addr d = where(a, &i->d);
            uint64_t h = d.buf ? render(i->t, d, 7) : 3;
            log_add(h);
            break;
        }
        case I_DROP: {
            int v = i->a;
            if (an && an->giv) { Addr x = {a->var[v], 0}; if (C->va[v]) x = (Addr){(int)rd(x, 0), (int)rd(x, 1)}; if (x.buf) free_val(C->vt[v], x, region(a, an->reg)); }
            if (bufs[a->var[v]].st == ALIVE) { bufs[a->var[v]].st = ENDED; alive -= bufs[a->var[v]].n; }
            break;
        }
        case I_EXCL: a->al[i->a] = where(a, &i->d); break;
        case I_CALL: call(a, i, tab); break;
        case I_SPAWN: spawn(a, i, tab); break;
        case I_AWAIT: await(a, i->a); break;
        case I_RET: return;
        case I_JMP: pc = i->a; break;
        case I_MAYBE: pc = roll() % 16 < 9 ? i->a : i->b; break;
        case I_PAR: par_begin(a, i); break;
        case I_EACH: {
            if (i->fl) { int k = par_next(a); a->slot[i->c] = k < 0 ? 0 : k; pc = k >= 0 ? i->a : i->b; break; }
            Addr d = where(a, &i->d);
            int run = ty[i->d.n ? i->d.st[i->d.n - 1].t : i->d.t0].kind == T_RUN;
            I len = d.buf ? rd(d, run ? 2 : 1) : 0;
            a->slot[i->c]++;
            pc = a->slot[i->c] < len && a->slot[i->c] < 6 ? i->a : i->b;
            break;
        }
        case I_RAND: a->slot[i->a] = i->c ? -1 : i->b >= 0 ? i->b : (int)(roll() & 0xffff); break;
        case I_ENTER: scope_begin(a, i->a); break;
        case I_ROUND: while (a->nopen && a->open[a->nopen - 1] != i->a) scope_pop(a); reg_reset(a->reg[i->a]); reg_reset(a->frame[i->a]); break;
        case I_LEAVE: while (a->nopen) { int s = a->open[a->nopen - 1]; scope_pop(a); if (s == i->a) break; } break;
        }
    }
}

static void act_begin(Act *b, const Act *a, const Code *G) {
    b->nopen = 0;
    b->level = a->level + 1;
    b->serial = ++serials;
    b->T = a->T;
    for (int v = 0; v < G->nv; v++) b->var[v] = 0;
    for (int k = 0; k < 8; k++) b->R[k] = 0;
    scope_begin(b, 0);
}

// Everything in region r belongs to region `to` from now on
static void reg_join(int r, int to, int epoch) {
    if (R->fail || r == to) return;
    if (!regs[to].alive || regs[to].epoch != epoch) { fail("a region of a task is joined to one that has ended"); return; }
    if (regs[to].owner && regs[to].owner != me) { fail("a region of a task is joined to one of another task"); return; }
    int last = 0;
    for (int b = regs[r].first; b; b = bufs[b].next) { bufs[b].reg = to; last = b; }
    if (last) { bufs[last].next = regs[to].first; regs[to].first = regs[r].first; }
    for (int b = 1; b < nbuf; b++) if (bufs[b].st == FREED && bufs[b].freg == r) { bufs[b].freg = to; bufs[b].fep = epoch; }
    regs[r].first = 0;
    regs[r].alive = 0;
}

static void spawn(Act *a, Ins *i, Ans *tab) {
    Code *G = &code[i->a];
    Ans *an = tab ? &tab[i->pt] : 0;
    if (ntasks >= 120) { R->cut = 1; return; }
    if (a->level >= 9) { clear_words((Addr){a->var[i->b], 0}, i->fl || i->t < 0 ? 1 : ty[i->t].words); return; }
    Task *t = &tasks[ntasks++];
    Act *b = &t->act;
    int mine = me;
    t->fn = b->fn = i->a;
    t->state = RUNNING;
    t->var = i->b;
    t->serial = a->serial;
    t->drop = i->fl;
    t->np = i->n;
    t->t = i->t;
    t->line = i->line;
    t->rs = rs ^ 0x5851f42d4c957f2dull;
    t->h = 7;
    t->me = me = ++threads;
    t->D = reg_new();
    act_begin(b, a, G);
    b->T = t->D;
    for (int k = 0; k < i->n && !R->fail && !R->cut; k++) {
        I w[64];
        int addr = G->va[k], pt = i->at[k], n = addr ? 2 : ty[pt].words, mem = ty[pt].own || ty[pt].see;
        t->R[k] = 0;
        if (i->af[k] & MF_MUT) {
            Addr x = where(a, &i->arg[k]);
            if (!x.buf) x = (Addr){buf_new(b->frame[0], ty[pt].words), 0};
            w[0] = x.buf;
            w[1] = x.off;
            b->R[k] = 1;
            if (an && mem) { me = mine; t->Rto[k] = region(a, an[k].reg); me = t->me; t->Rep[k] = regs[t->Rto[k]].epoch; b->R[k] = t->R[k] = reg_new(); }
        } else {
            RPlace p = i->arg[k];
            int st = p.n ? p.st[p.n - 1].t : p.t0;
            // A copy for the task is made before it starts, by the one who starts it
            me = mine;
            bring(a, i->af[k] & 0xffff, pt, st, &p, i->af[k] & 1 << 21 ? p.st[7].slot : -1, p.st[6].slot, an && mem ? &an[k] : 0, w);
            me = t->me;
            // What is passed by address lies in the record of the task: the variable it came from may end before
            if (addr && w[0] && !R->fail && !R->cut) {
                I v[64];
                memcpy(v, look((Addr){(int)w[0], (int)w[1]}, ty[pt].words, "read"), ty[pt].words * sizeof(I));
                w[0] = buf_new(b->frame[0], ty[pt].words);
                w[1] = 0;
                if (!R->cut && !R->fail) memcpy(bufs[w[0]].w, v, ty[pt].words * sizeof(I));
            }
        }
        if (R->fail || R->cut) break;
        b->var[k] = buf_new(b->frame[0], n);
        if (R->fail || R->cut) break;
        memcpy(bufs[b->var[k]].w, w, n * sizeof(I));
    }
    b->D = t->D;
    me = mine;
    if (R->fail || R->cut) return;
    int mem = i->t >= 0 && (ty[i->t].own || ty[i->t].see);
    t->Dto = an && mem && !i->fl ? region(a, an[i->n].tmp) : 1;
    t->Dep = regs[t->Dto].epoch;
    t->how = an && mem && !i->fl ? an[i->n].how : 0;
    t->reg = t->how ? region(a, an[i->n].reg) : 0;
    if (an) for (int k = 0; k < i->n; k++) if (an[k].clr) clear_words(where(a, &i->arg[k]), ty[i->at[k]].words);
    t->state = WAITING;
    waiting++;
    if (ref) run_task(t);
}
static void run_task(Task *t) {
    int mine = me, line = R->line;
    uint64_t was = rs, h = log_h;
    t->state = RUNNING;
    waiting--;
    running++;
    me = t->me;
    rs = t->rs;
    log_h = t->h;
    run_fn(&t->act);
    if (!R->fail && !R->cut && t->t >= 0 && code[t->fn].res >= 0) memcpy(t->res, bufs[t->act.var[code[t->fn].res]].w, ty[t->t].words * sizeof(I));
    while (t->act.nopen && !R->fail) scope_pop(&t->act);
    t->h = log_h;
    t->state = HAS_ENDED;
    running--;
    me = mine;
    rs = was;
    log_h = h;
    if (!R->fail) R->line = line;
}
// The owner waits for all tasks that variable `var` stands for
static void await(Act *a, int var) {
    for (int k = 0; k < ntasks && !R->fail && !R->cut; k++) {
        Task *t = &tasks[k];
        if (t->serial != a->serial || t->var != var || t->state == JOINED) continue;
        if (t->state == WAITING) run_task(t);
        if (R->fail || R->cut) return;
        t->state = JOINED;
        log_add(t->h);
        for (int j = 0; j < t->np; j++) if (t->R[j]) reg_join(t->R[j], t->Rto[j], t->Rep[j]);
        if (ref) { if (!t->drop && t->t >= 0) for (int j = 0; j < ty[t->t].words; j++) wr((Addr){a->var[var], 0}, j, t->res[j]); continue; }
        if (t->drop || t->t < 0) { reg_end(t->D); continue; }
        reg_join(t->D, t->Dto, t->Dep);
        Addr d = {a->var[var], 0};
        for (int j = 0; j < ty[t->t].words && !R->fail; j++) wr(d, j, t->res[j]);
        if (t->how && !R->fail) copy_val(t->t, d, t->how, t->reg);
    }
}

static void call(Act *a, Ins *i, Ans *tab) {
    Code *G = &code[i->a];
    Ans *an = tab ? &tab[i->pt] : 0;
    if (a->level >= 9 || depth >= 390) {
        if (i->b >= 0) clear_words((Addr){a->var[i->b], 0}, ty[i->t].words);
        return;
    }
    Act *b = &acts[depth++];
    b->fn = i->a;
    act_begin(b, a, G);
    for (int k = 0; k < i->n && !R->fail && !R->cut; k++) {
        I w[64];
        int addr = G->va[k], t = i->at[k], n = addr ? 2 : ty[t].words;
        if (i->af[k] & MF_MUT) {
            Addr x = where(a, &i->arg[k]);
            if (!x.buf) x = (Addr){buf_new(2, ty[t].words), 0};
            w[0] = x.buf;
            w[1] = x.off;
            b->R[k] = an ? region(a, an[k].reg) : 1;
        } else {
            RPlace p = i->arg[k];
            int st = p.n ? p.st[p.n - 1].t : p.t0;
            bring(a, i->af[k] & 0xffff, t, st, &p, i->af[k] & 1 << 21 ? p.st[7].slot : -1, p.st[6].slot, an && (ty[t].own || ty[t].see) ? &an[k] : 0, w);
        }
        if (R->fail || R->cut) break;
        b->var[k] = buf_new(b->frame[0], n);
        if (R->fail || R->cut) break;
        memcpy(bufs[b->var[k]].w, w, n * sizeof(I));
    }
    b->D = an ? region(a, an[i->n].tmp) : 1;
    b->T = stand_in(a, a->T, npar);                     // in a round of a parallel loop its own
    int line = R->line;
    if (!R->fail && !R->cut) run_fn(b);
    I res[64];
    if (i->b >= 0 && !R->fail && !R->cut) memcpy(res, bufs[b->var[G->res]].w, ty[i->t].words * sizeof(I));
    while (b->nopen && !R->fail) scope_pop(b);
    depth--;
    if (R->fail || R->cut) return;
    R->line = line;
    if (an) for (int k = 0; k < i->n; k++) if (an[k].clr) clear_words(where(a, &i->arg[k]), ty[i->at[k]].words);
    if (i->b >= 0) {
        Addr d = {a->var[i->b], 0};
        for (int k = 0; k < ty[i->t].words; k++) wr(d, k, res[k]);
        if (an && an[i->n].how) copy_val(i->t, d, an[i->n].how, region(a, an[i->n].reg));
    }
}

void run_prog(Run *r, int reference, uint64_t seed) {
    R = r;
    memset(r, 0, offsetof(Run, log));
    r->nlog = 0;
    r->peak = r->left = 0;
    ref = reference;
    tight = seed & 1;
    rs = seed * 0x9e3779b97f4a7c15ull + 12345;
    nbuf = 1;
    nwords = 0;
    nreg = 0;
    alive = 0;
    me = 0;
    reg_new();                                          // 0: constants
    ntasks = waiting = running = serials = npar = 0;
    me = threads = 1;
    ts = seed * 0xd1342543de82ef95ull + 99;
    reg_new();                                          // 1: the region of the task
    reg_new();                                          // 2: registers
    regs[2].owner = 0;
    int c = buf_new(0, 16);
    for (int i = 0; i < 16; i++) bufs[c].w[i] = 97 + i;
    depth = 1;
    Act *a = &acts[0];
    int m = prog.nf - 1;
    a->fn = m;
    a->nopen = 0;
    for (int v = 0; v < code[m].nv; v++) a->var[v] = 0;
    a->D = a->T = 1;
    a->level = 1;
    a->serial = 0;
    scope_begin(a, 0);
    run_fn(a);
    r->left = alive;
    while (a->nopen && !r->fail && !r->cut) scope_pop(a);
}
