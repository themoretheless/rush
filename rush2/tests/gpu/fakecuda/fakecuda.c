// An imitation of the driver library of NVIDIA for tests. Kernels run in the interpreter of PTX (../ptxi); every call is
// checked against the documentation of the driver and written into a log. It is as unfriendly as the real one may be:
// work on a stream runs as late as possible, device memory has addresses the host cannot use and begins with garbage,
// an error of a kernel shows up at a later call and stays.
//
// FAKECUDA="world=linux sm=80 seed=0 total=8G driver=12080 cost=0 threads=1024 fail=cuMemAlloc:3:2"
//   world     ats (1/1/1: the card reads the page tables of the host), hmm (1/1/0), linux (0/1/0), windows (0/0/0),
//             jetson (0/0/0, integrated), none (no card)
//   seed      0 = threads run together, otherwise in random order and with interruptions
//   cost      picoseconds for one executed instruction of one thread, for the clock fake_now
//   fail      the third call of cuMemAlloc returns error 2
//   dry       1 = kernels are not executed, for grids that are too large
//   grid      most blocks in y and z (65535)
//   sleep     microseconds of real time every kernel takes while somebody waits for an event; other threads can call meanwhile
//   unaligned 1 = kernels may use addresses that are no multiple of the size
// The numbers of the errors are those of the driver API in the manual of CUDA 10.2, the last one that prints them.
#include "../ptxi/ptxi.h"
#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/mach_vm.h>
#endif
#include <pthread.h>
#include <time.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int E;
#define API __attribute__((visibility("default")))
enum { OK = 0, INVALID_VALUE = 1, OUT_OF_MEMORY = 2, NOT_INITIALIZED = 3, NO_DEVICE = 100, INVALID_DEVICE = 101, INVALID_CONTEXT = 201, INVALID_PTX = 218, INVALID_HANDLE = 400,
    NOT_FOUND = 500, NOT_READY = 600, ILLEGAL_ADDRESS = 700, LAUNCH_TIMEOUT = 702, ALREADY_REGISTERED = 712, NOT_REGISTERED = 713, MISALIGNED = 716, LAUNCH_FAILED = 719, NOT_SUPPORTED = 801 };

// ---- settings and log ---------------------------------------------------------------------------------------------------
static struct { char world[16]; int sm, driver, threads, dry, unaligned, sleep; unsigned grid; uint64_t seed, total, cost; char fail[40]; int fail_at, fail_with; } S;
static int ready, count_fail;
static char *log_; static size_t log_n, log_cap;
static uint64_t clock_ns, launches, issued, executed, copied_in, copied_out;
static E dead;                      // the error of a kernel; all calls return it from then on
static char why[700];               // what was wrong, for people

static void note(const char *fmt, ...) {
    char t[800]; va_list ap; va_start(ap, fmt); vsnprintf(t, sizeof t, fmt, ap); va_end(ap);
    size_t n = strlen(t);
    if (log_n + n + 2 > log_cap) { log_cap = (log_cap + n) * 2 + 4096; log_ = realloc(log_, log_cap); }
    memcpy(log_ + log_n, t, n); log_n += n; log_[log_n++] = '\n'; log_[log_n] = 0;
}
static void setup(void) {
    if (ready) return;
    ready = 1;
    strcpy(S.world, "linux"); S.sm = 80; S.driver = 12080; S.threads = 1024; S.grid = 65535; S.total = 8ull << 30;
    const char *s = getenv("FAKECUDA");
    char w[400]; snprintf(w, sizeof w, "%s", s ? s : "");
    for (char *t = strtok(w, " "); t; t = strtok(0, " ")) {
        char *v = strchr(t, '='); if (!v) continue;
        *v++ = 0;
        if (!strcmp(t, "world")) snprintf(S.world, sizeof S.world, "%s", v);
        else if (!strcmp(t, "sm")) S.sm = atoi(v);
        else if (!strcmp(t, "seed")) S.seed = strtoull(v, 0, 0);
        else if (!strcmp(t, "driver")) S.driver = atoi(v);
        else if (!strcmp(t, "threads")) S.threads = atoi(v);
        else if (!strcmp(t, "dry")) S.dry = atoi(v);
        else if (!strcmp(t, "sleep")) S.sleep = atoi(v);
        else if (!strcmp(t, "unaligned")) S.unaligned = atoi(v);
        else if (!strcmp(t, "grid")) S.grid = (unsigned)atoi(v);
        else if (!strcmp(t, "cost")) S.cost = strtoull(v, 0, 0);
        else if (!strcmp(t, "total")) { char *e; S.total = strtoull(v, &e, 0); if (*e == 'G') S.total <<= 30; else if (*e == 'M') S.total <<= 20; else if (*e == 'K') S.total <<= 10; }
        else if (!strcmp(t, "fail")) sscanf(v, "%39[^:]:%d:%d", S.fail, &S.fail_at, &S.fail_with);
        else { fprintf(stderr, "fakecuda: unknown setting %s\n", t); abort(); }
    }
}
static int world(const char *w) { return !strcmp(S.world, w); }

// Every function begins with it: errors that stay, errors on demand
static E enter(const char *name) {
    setup();
    if (S.fail_at && !strcmp(S.fail, name) && ++count_fail == S.fail_at) { note("%s -> %d (on demand)", name, S.fail_with); return S.fail_with; }
    return dead;
}
static E wrong(E e, const char *name, const char *what) { snprintf(why, sizeof why, "%s: %s", name, what); note("%s -> %d: %s", name, e, what); return e; }
#define ENTER(n) pthread_once(&big_once, big_make); pthread_mutex_lock(&big); __attribute__((cleanup(unlock), unused)) int held_; do { E e_ = enter(n); if (e_) return e_; } while (0)
#define NEED(c, e, n, w) do { if (!(c)) return wrong(e, n, w); } while (0)

// ---- objects ----------------------------------------------------------------------------------------------------------------
enum { O_DEVICE = 1, O_HOST, O_MAPPED, O_MODULE };
typedef struct Obj { uint64_t at, size; uint8_t *host; int kind; void *owner; struct Obj *next; } Obj;  // at = address on the device
#define UNMAPPED (1ull << 63)       // registered memory without an address on the device begins here
static Obj *objs;
static uint64_t next_at = 0x0000000200000000ull, used;
typedef struct { uint32_t magic; int live; } Head;
typedef struct Stream { Head h; } Stream;
typedef struct Module { Head h; PtxModule *m; } Module;
typedef struct Function { Head h; Module *m; PtxEntry *e; } Function;
typedef struct Op { int kind; uint64_t dst, src, n; uint8_t *data, value; uint32_t grid[3], block[3]; Function *f; struct Op *next; } Op;
enum { OP_IN, OP_OUT, OP_SET, OP_RUN, OP_EVENT };
#define M_EVENT 0x45454545
typedef struct Event { Head h; int pending; unsigned flags; uint64_t when; int recorded; } Event;
// The driver may be called from several threads
static pthread_mutex_t big; static pthread_once_t big_once = PTHREAD_ONCE_INIT;
static void big_make(void) { pthread_mutexattr_t a; pthread_mutexattr_init(&a); pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE); pthread_mutex_init(&big, &a); }
static void unlock(int *x) { (void)x; pthread_mutex_unlock(&big); }
static Op *first_op, **last_op = &first_op;
static int inited, retained, live_streams, live_modules, live_objs;
static __thread void *current;
static Head context = { 0xC0C0C0C0, 0 };
#define M_STREAM 0x57575757
#define M_MODULE 0x4D4D4D4D
#define M_FUNCTION 0x46464646

static uint64_t place(uint64_t size, uint64_t align) { uint64_t a = (next_at + align - 1) & ~(align - 1); next_at = (a + size + 0x20000) & ~0xffffull; return a; }
static Obj *object(uint64_t at, uint64_t size, uint8_t *host, int kind) { Obj *o = calloc(1, sizeof *o); o->at = at; o->size = size; o->host = host; o->kind = kind; o->next = objs; objs = o; live_objs++; return o; }
static Obj *obj_at(uint64_t p) { for (Obj **q = &objs; *q; q = &(*q)->next) if (p - (*q)->at < (*q)->size) { Obj *o = *q; *q = o->next; o->next = objs; objs = o; return o; } return 0; }
static Obj *host_obj(uint64_t p) { for (Obj *o = objs; o; o = o->next) if ((o->kind == O_HOST || o->kind == O_MAPPED) && p - (uint64_t)o->host < o->size) return o; return 0; }
static void drop(Obj *o) { for (Obj **q = &objs; *q; q = &(*q)->next) if (*q == o) { *q = o->next; free(o); live_objs--; return; } }

// What a kernel can reach: objects of the device, and in two worlds all memory of the host
static struct { uint64_t page; int write; } known[256];
static uint8_t *find(void *user, uint64_t p, int write, uint64_t *low, uint64_t *high) {
    (void)user;
    Obj *o = p < UNMAPPED ? obj_at(p) : 0;
    if (o) { *low = o->at; *high = o->at + o->size; return o->host; }
    if (!world("ats") && !world("hmm")) return 0;
    uint64_t page = p >> 14; unsigned k = page & 255;
    if (known[k].page != page || (write && !known[k].write)) {
#ifdef __APPLE__
        mach_vm_address_t a = p; mach_vm_size_t n = 0; vm_region_basic_info_data_64_t info; mach_msg_type_number_t c = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t port = 0;
        if (mach_vm_region(mach_task_self(), &a, &n, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &c, &port)) return 0;
        if (a > p || !(info.protection & VM_PROT_READ) || (write && !(info.protection & VM_PROT_WRITE))) return 0;
#else
        FILE *f = fopen("/proc/self/maps", "r"); char l[600]; int may = 0; unsigned long long from, to; char w;
        while (f && fgets(l, sizeof l, f)) if (sscanf(l, "%llx-%llx %*c%c", &from, &to, &w) == 3 && p >= from && p < to) may = 1 + (w == 'w');
        if (f) fclose(f);
        if (!may || (write && may < 2)) return 0;
#endif
        known[k].page = page; known[k].write = write;
    }
    *low = page << 14; *high = (page + 1) << 14; return (uint8_t *)(uintptr_t)*low;
}
static uint64_t alloc_module(void *user, uint64_t size, uint64_t align, uint8_t **host) { *host = malloc(size); uint64_t a = place(size, align < 256 ? 256 : align); object(a, size, *host, O_MODULE)->owner = user; return a; }
static void drop_module(void *owner) { for (Obj *o = objs, *n; o; o = n) { n = o->next; if (o->kind == O_MODULE && o->owner == owner) { free(o->host); drop(o); } } }

// ---- work on the stream ----------------------------------------------------------------------------------------------------------
static void push(Op v) { Op *o = malloc(sizeof *o); *o = v; o->next = 0; *last_op = o; last_op = &o->next; }

static void run_one(void) {
    Op *o = first_op; first_op = o->next; if (!first_op) last_op = &first_op;
    if (!dead) {
        if (o->kind == OP_IN) { Obj *d = obj_at(o->dst); memcpy(d->host + (o->dst - d->at), o->data ? o->data : (uint8_t *)o->src, o->n); clock_ns += o->n / 12; }
        else if (o->kind == OP_OUT) { Obj *d = obj_at(o->src); memcpy((void *)o->dst, d->host + (o->src - d->at), o->n); clock_ns += o->n / 12; }
        else if (o->kind == OP_EVENT) { Event *e = (Event *)o->dst; e->when = clock_ns; }
        else if (o->kind == OP_SET) { Obj *d = obj_at(o->dst); memset(d->host + (o->dst - d->at), o->value, o->n); }
        else {
            PtxLaunch l; memset(&l, 0, sizeof l);
            memcpy(l.grid, o->grid, 12); memcpy(l.block, o->block, 12); l.params = o->data;
            l.mem.find = find; l.seed = S.seed ? S.seed * 1000003 + launches : 0; l.max_steps = 1ull << 33; l.unaligned = S.unaligned;
            memset(known, 0, sizeof known);
            launches++;
            if (S.dry) l.executed = (uint64_t)l.grid[0] * l.grid[1] * l.grid[2] * l.block[0] * l.block[1] * l.block[2];
            else if (ptx_run(o->f->e, &l)) {
                dead = strstr(l.err, "not aligned") ? MISALIGNED : strstr(l.err, "too long") ? LAUNCH_TIMEOUT : strstr(l.err, "outside") ? ILLEGAL_ADDRESS : LAUNCH_FAILED;
                snprintf(why, sizeof why, "%s: %s", ptx_entry_name(o->f->e), l.err); note("kernel fails -> %d: %s", dead, why);
            }
            issued += l.issued; executed += l.executed; clock_ns += 4000 + l.executed * S.cost / 1000;
        }
    }
    if (o->kind == OP_EVENT) ((Event *)o->dst)->pending--;
    free(o->data); free(o);
}
static E drain(void) { while (first_op) run_one(); return dead; }
static void maybe(void) { if (S.seed && first_op && (launches * 7 + log_n) % 5 == S.seed % 5) run_one(); }

// ---- start --------------------------------------------------------------------------------------------------------------------------
static E cuInit(unsigned flags) { ENTER("cuInit"); NEED(!flags, INVALID_VALUE, "cuInit", "flags must be 0"); note("cuInit"); if (world("none")) return NO_DEVICE; inited = 1; return OK; }
#define INITED(n) NEED(inited, NOT_INITIALIZED, n, "cuInit comes first")
#define CONTEXT(n) INITED(n); NEED(current == &context && context.live, INVALID_CONTEXT, n, "this thread has no current context")
static E cuDriverGetVersion(int *v) { ENTER("cuDriverGetVersion"); *v = S.driver; return OK; }
static E cuDeviceGetCount(int *n) { ENTER("cuDeviceGetCount"); INITED("cuDeviceGetCount"); *n = 1; return OK; }
static E cuDeviceGet(int *d, int i) { ENTER("cuDeviceGet"); INITED("cuDeviceGet"); NEED(i == 0, INVALID_DEVICE, "cuDeviceGet", "there is one card"); *d = 0; return OK; }
static E cuDeviceGetName(char *s, int n, int d) { ENTER("cuDeviceGetName"); INITED("cuDeviceGetName"); NEED(d == 0, INVALID_DEVICE, "cuDeviceGetName", "device"); snprintf(s, (size_t)n, "Imitation sm_%d", S.sm); return OK; }
static E cuDeviceTotalMem(size_t *n, int d) { ENTER("cuDeviceTotalMem"); INITED("cuDeviceTotalMem"); NEED(d == 0, INVALID_DEVICE, "cuDeviceTotalMem", "device"); *n = S.total; return OK; }
static E cuDeviceGetAttribute(int *v, int a, int d) {
    ENTER("cuDeviceGetAttribute"); INITED("cuDeviceGetAttribute"); NEED(d == 0, INVALID_DEVICE, "cuDeviceGetAttribute", "device");
    int ats = world("ats"), hmm = world("hmm"), lin = world("linux");
    switch (a) {
    case 1: *v = 1024; break; case 6: case 7: *v = (int)S.grid; break; case 16: *v = 80; break; case 17: *v = 0; break; case 18: *v = world("jetson"); break; case 41: *v = 1; break;
    case 75: *v = S.sm / 10; break; case 76: *v = S.sm % 10; break; case 83: *v = 1; break; case 86: *v = ats; break; case 88: *v = ats || hmm; break; case 89: *v = ats || hmm || lin; break;
    case 91: *v = 0; break; case 99: *v = 1; break; case 100: *v = ats; break; case 122: *v = 1; break;
    default: return wrong(INVALID_VALUE, "cuDeviceGetAttribute", "attribute that the imitation does not know");
    }
    return OK;
}
static E cuDevicePrimaryCtxSetFlags(int d, unsigned f) { const char *me = "cuDevicePrimaryCtxSetFlags"; ENTER(me); INITED(me); NEED(d == 0, INVALID_DEVICE, me, "device"); NEED(!(f & ~0x1fu), INVALID_VALUE, me, "flags"); return OK; }
static E cuDevicePrimaryCtxRetain(void **c, int d) { const char *me = "cuDevicePrimaryCtxRetain"; ENTER(me); INITED(me); NEED(d == 0, INVALID_DEVICE, me, "device"); retained++; context.live = 1; *c = &context; note("%s", me); return OK; }
static E cuDevicePrimaryCtxRelease(int d) { const char *me = "cuDevicePrimaryCtxRelease"; pthread_once(&big_once, big_make); pthread_mutex_lock(&big); __attribute__((cleanup(unlock), unused)) int held_; setup(); NEED(d == 0 && retained, INVALID_CONTEXT, me, "no context"); drain(); if (!--retained) context.live = 0; note("%s", me); return OK; }
static E cuCtxSetCurrent(void *c) { ENTER("cuCtxSetCurrent"); INITED("cuCtxSetCurrent"); NEED(!c || c == &context, INVALID_CONTEXT, "cuCtxSetCurrent", "context"); current = c; return OK; }

// ---- kernels --------------------------------------------------------------------------------------------------------------------------
static E cuModuleLoadDataEx(void **m, const void *image, unsigned n, int *opt, void **val) {
    const char *me = "cuModuleLoadDataEx"; ENTER(me); CONTEXT(me); NEED(m && image, INVALID_VALUE, me, "null");
    char *info = 0, *err = 0; size_t ni = 0, ne = 0;
    for (unsigned i = 0; i < n; i++) {
        if (opt[i] == 3) info = val[i]; else if (opt[i] == 4) ni = (unsigned)(uintptr_t)val[i]; else if (opt[i] == 5) err = val[i]; else if (opt[i] == 6) ne = (unsigned)(uintptr_t)val[i];
        else if (opt[i] == 7) NEED((uintptr_t)val[i] <= 4, INVALID_VALUE, me, "level of optimisation"); else if (opt[i] != 12) return wrong(INVALID_VALUE, me, "unknown option");
    }
    if (info && ni) info[0] = 0;
    if (err && ne) err[0] = 0;
    char msg[600]; Module *q = calloc(1, sizeof *q); PtxMemory mem = { q, find, alloc_module };
    PtxModule *p = ptx_load(image, strlen(image), S.sm, &mem, msg, sizeof msg);
    if (!p) { drop_module(q); free(q); if (err && ne) snprintf(err, ne, "ptx application ptx input, %s", msg); snprintf(why, sizeof why, "%s", msg); note("%s -> %d: %s", me, INVALID_PTX, msg); return INVALID_PTX; }
    q->h.magic = M_MODULE; q->h.live = 1; q->m = p; *m = q; live_modules++;
    clock_ns += 20000000; note("%s", me); return OK;
}
static E cuModuleGetFunction(void **f, Module *m, const char *name) {
    const char *me = "cuModuleGetFunction"; ENTER(me); CONTEXT(me); NEED(m && m->h.magic == M_MODULE && m->h.live, INVALID_HANDLE, me, "module");
    PtxEntry *e = ptx_entry(m->m, name); NEED(e, NOT_FOUND, me, name);
    Function *q = calloc(1, sizeof *q); q->h.magic = M_FUNCTION; q->h.live = 1; q->m = m; q->e = e; *f = q; return OK;
}
static E cuModuleUnload(Module *m) { const char *me = "cuModuleUnload"; ENTER(me); CONTEXT(me); NEED(m && m->h.magic == M_MODULE && m->h.live, INVALID_HANDLE, me, "module"); drain(); m->h.live = 0; drop_module(m); ptx_free(m->m); live_modules--; note("%s", me); return OK; }
static E cuFuncGetAttribute(int *v, int a, Function *f) { const char *me = "cuFuncGetAttribute"; ENTER(me); CONTEXT(me); NEED(f && f->h.magic == M_FUNCTION && f->m->h.live, INVALID_HANDLE, me, "function"); NEED(a == 0, INVALID_VALUE, me, "attribute"); *v = S.threads; return OK; }

typedef struct { unsigned grid[3], block[3], shared; Stream *stream; void *attrs; unsigned num; } Config;
_Static_assert(sizeof(Config) == 56, "layout of CUlaunchConfig");
static E cuLaunchKernelEx(const Config *c, Function *f, void **params, void **extra) {
    const char *me = "cuLaunchKernelEx";
    ENTER(me); CONTEXT(me); NEED(c, INVALID_VALUE, me, "no configuration"); NEED(f && f->h.magic == M_FUNCTION && f->m->h.live, INVALID_HANDLE, me, "function");
    NEED(c->stream && c->stream->h.magic == M_STREAM && c->stream->h.live, INVALID_HANDLE, me, "stream"); NEED(!extra, INVALID_VALUE, me, "extra"); NEED(!c->num, INVALID_VALUE, me, "attributes"); NEED(!c->shared, INVALID_VALUE, me, "shared memory");
    uint64_t t = (uint64_t)c->block[0] * c->block[1] * c->block[2];
    NEED(c->grid[0] && c->grid[1] && c->grid[2] && t, INVALID_VALUE, me, "a size is 0");
    NEED(c->grid[0] <= 2147483647u && c->grid[1] <= S.grid && c->grid[2] <= S.grid, INVALID_VALUE, me, "too many blocks");
    NEED(c->block[0] <= 1024 && c->block[1] <= 1024 && c->block[2] <= 64 && t <= (uint64_t)S.threads, INVALID_VALUE, me, "too many threads in a block");
    uint32_t bytes; int n = ptx_params(f->e, &bytes);
    Op o; memset(&o, 0, sizeof o); o.kind = OP_RUN; o.f = f; memcpy(o.grid, c->grid, 12); memcpy(o.block, c->block, 12);
    o.data = malloc(bytes + 1); memset(o.data, 0xEE, bytes);
    for (int i = 0; i < n; i++) { uint32_t at, size; ptx_param(f->e, i, &at, &size); if (!params || !params[i]) { free(o.data); return wrong(INVALID_VALUE, me, "a parameter is missing"); } memcpy(o.data + at, params[i], size); }
    char words[200]; int k = 0; words[0] = 0;       // the parameters of 32 bits: nx ny nz x0 y0 z0
    for (int i = 0; i < n; i++) { uint32_t at, size; ptx_param(f->e, i, &at, &size); if (size == 4 && k < 150) k += snprintf(words + k, sizeof words - (size_t)k, " %u", *(uint32_t *)(o.data + at)); }
    note("%s %s grid %u %u %u block %u %u %u of%s", me, ptx_entry_name(f->e), c->grid[0], c->grid[1], c->grid[2], c->block[0], c->block[1], c->block[2], words);
    push(o); maybe(); return OK;
}

// ---- streams -------------------------------------------------------------------------------------------------------------------------------
static E cuStreamCreate(Stream **s, unsigned flags) { const char *me = "cuStreamCreate"; ENTER(me); CONTEXT(me); NEED(flags <= 1, INVALID_VALUE, me, "flags"); *s = calloc(1, sizeof **s); (*s)->h.magic = M_STREAM; (*s)->h.live = 1; live_streams++; note("%s", me); return OK; }
#define STREAM(n) NEED(s && s->h.magic == M_STREAM && s->h.live, INVALID_HANDLE, n, "stream")
static E cuStreamDestroy(Stream *s) { const char *me = "cuStreamDestroy"; ENTER(me); CONTEXT(me); STREAM(me); drain(); s->h.live = 0; live_streams--; note("%s", me); return OK; }
static E cuStreamSynchronize(Stream *s) { const char *me = "cuStreamSynchronize"; ENTER(me); CONTEXT(me); STREAM(me); E e = drain(); note("%s -> %d", me, e); return e; }
static E cuStreamQuery(Stream *s) { const char *me = "cuStreamQuery"; ENTER(me); CONTEXT(me); STREAM(me); clock_ns += 300; if (first_op) { run_one(); return dead ? dead : NOT_READY; } return dead; }

// ---- events --------------------------------------------------------------------------------------------------------------------------------
#define EVENT(n) NEED(v && v->h.magic == M_EVENT && v->h.live, INVALID_HANDLE, n, "event")
static E cuEventCreate(Event **v, unsigned flags) { const char *me = "cuEventCreate"; ENTER(me); CONTEXT(me); NEED(flags <= 1, INVALID_VALUE, me, "flags"); *v = calloc(1, sizeof **v); (*v)->h.magic = M_EVENT; (*v)->h.live = 1; (*v)->flags = flags; note("%s %u", me, flags); return OK; }
static E cuEventRecord(Event *v, Stream *s) { const char *me = "cuEventRecord"; ENTER(me); CONTEXT(me); STREAM(me); EVENT(me); Op o; memset(&o, 0, sizeof o); o.kind = OP_EVENT; o.dst = (uint64_t)v; v->pending++; v->recorded = 1; push(o); note("%s", me); return OK; }
static E cuEventQuery(Event *v) { const char *me = "cuEventQuery"; ENTER(me); CONTEXT(me); EVENT(me); clock_ns += 300; if (v->pending) { if (!S.sleep) run_one(); return dead ? dead : NOT_READY; } return dead; }
static E cuEventSynchronize(Event *v) {
    const char *me = "cuEventSynchronize"; ENTER(me); CONTEXT(me); EVENT(me); note("%s", me);
    while (v->pending && !dead) {
        int kernel = first_op->kind == OP_RUN;
        if (S.sleep && kernel) { pthread_mutex_unlock(&big); struct timespec t = { S.sleep / 1000000, S.sleep % 1000000 * 1000L }; nanosleep(&t, 0); pthread_mutex_lock(&big); if (!v->pending || !first_op) break; }
        run_one();
    }
    return dead;
}
static E cuEventElapsedTime(float *ms, Event *a, Event *v) { const char *me = "cuEventElapsedTime"; ENTER(me); CONTEXT(me); EVENT(me); NEED(a && a->h.magic == M_EVENT && a->recorded && v->recorded, INVALID_HANDLE, me, "events that were not recorded"); if (a->pending || v->pending) return NOT_READY; *ms = (float)((double)(v->when - a->when) * 1e-6); return OK; }

// ---- memory ---------------------------------------------------------------------------------------------------------------------------------
static E cuMemAlloc(uint64_t *p, size_t n) {
    ENTER("cuMemAlloc"); CONTEXT("cuMemAlloc"); NEED(n, INVALID_VALUE, "cuMemAlloc", "0 bytes");
    if (used + n > S.total) { note("cuMemAlloc %zu -> %d", n, OUT_OF_MEMORY); return OUT_OF_MEMORY; }
    uint8_t *h = malloc(n); memset(h, 0xCD, n); *p = place(n, 65536); object(*p, n, h, O_DEVICE); used += n; note("cuMemAlloc %zu", n); return OK;
}
static E cuMemFree(uint64_t p) {
    ENTER("cuMemFree"); CONTEXT("cuMemFree"); Obj *o = obj_at(p); NEED(o && o->at == p && o->kind == O_DEVICE, INVALID_VALUE, "cuMemFree", "not the start of an allocation");
    drain(); o = obj_at(p); used -= o->size; note("cuMemFree %llu", (unsigned long long)o->size); free(o->host); drop(o); return OK;
}
static E cuMemGetInfo(size_t *f, size_t *t) { ENTER("cuMemGetInfo"); CONTEXT("cuMemGetInfo"); *f = S.total - used; *t = S.total; return OK; }
static E cuMemHostAlloc(void **p, size_t n, unsigned f) {
    const char *me = "cuMemHostAlloc"; ENTER(me); CONTEXT(me); NEED(n && f <= 7, INVALID_VALUE, me, "flags"); uint8_t *h = 0; if (posix_memalign((void **)&h, 65536, n)) return OUT_OF_MEMORY;
    memset(h, 0xCD, n); object((uint64_t)h, n, h, O_HOST); *p = h; note("%s %zu", me, n); return OK;
}
static E cuMemFreeHost(void *p) { const char *me = "cuMemFreeHost"; ENTER(me); CONTEXT(me); Obj *o = host_obj((uint64_t)p); NEED(o && o->host == p && o->kind == O_HOST, INVALID_VALUE, me, "not from cuMemHostAlloc"); drain(); free(p); drop(o); note("%s", me); return OK; }
static E cuMemHostRegister(void *p, size_t n, unsigned f) {
    const char *me = "cuMemHostRegister"; ENTER(me); CONTEXT(me); NEED(n && f <= 15, INVALID_VALUE, me, "flags"); NEED(!((uintptr_t)p & 4095) && !(n & 4095), INVALID_VALUE, me, "whole pages are the careful choice");
    for (Obj *o = objs; o; o = o->next) if (o->kind != O_DEVICE && o->kind != O_MODULE && (uint64_t)p < (uint64_t)o->host + o->size && (uint64_t)o->host < (uint64_t)p + n) return wrong(ALREADY_REGISTERED, me, "this memory is registered already");
    object(f & 2 ? place(n, 65536) : UNMAPPED + (uint64_t)p, n, p, O_MAPPED); note("%s %zu %u", me, n, f); return OK;
}
static E cuMemHostUnregister(void *p) { const char *me = "cuMemHostUnregister"; ENTER(me); CONTEXT(me); Obj *o = host_obj((uint64_t)p); NEED(o && o->host == p && o->kind == O_MAPPED, NOT_REGISTERED, me, "not registered"); drain(); drop(o); note("%s", me); return OK; }
static E cuMemHostGetDevicePointer(uint64_t *d, void *p, unsigned f) { const char *me = "cuMemHostGetDevicePointer"; ENTER(me); CONTEXT(me); Obj *o = host_obj((uint64_t)p); NEED(!f && o && o->at < UNMAPPED, INVALID_VALUE, me, "not mapped"); *d = o->at + ((uint64_t)p - (uint64_t)o->host); return OK; }

static Obj *device_range(uint64_t p, uint64_t n) { Obj *o = p < UNMAPPED ? obj_at(p) : 0; return o && o->kind != O_MAPPED && o->kind != O_HOST && p - o->at + n <= o->size ? o : 0; }
// 1 = pinned as a whole, 0 = not at all, -1 = partly
static int pinned(uint64_t p, uint64_t n) {
    for (Obj *o = objs; o; o = o->next) if (o->kind == O_HOST || o->kind == O_MAPPED) { uint64_t a = (uint64_t)o->host; if (p >= a && p + n <= a + o->size) return 1; if (p < a + o->size && a < p + n) return -1; }
    return 0;
}
static E cuMemcpyHtoDAsync(uint64_t d, const void *h, size_t n, Stream *s) {
    const char *me = "cuMemcpyHtoDAsync"; ENTER(me); CONTEXT(me); STREAM(me); NEED(n && device_range(d, n), INVALID_VALUE, me, "not device memory");
    int how = pinned((uint64_t)h, n); NEED(how >= 0, INVALID_VALUE, me, "partly registered memory");
    Op o; memset(&o, 0, sizeof o); o.kind = OP_IN; o.dst = d; o.src = (uint64_t)h; o.n = n;
    if (!how) { o.data = malloc(n); memcpy(o.data, h, n); }         // pageable memory is read before the call returns
    copied_in += n; note("%s %zu %s", me, n, how ? "pinned" : "pageable"); push(o); maybe(); return OK;
}
static E cuMemcpyDtoHAsync(void *h, uint64_t d, size_t n, Stream *s) {
    const char *me = "cuMemcpyDtoHAsync"; ENTER(me); CONTEXT(me); STREAM(me); NEED(n && device_range(d, n), INVALID_VALUE, me, "not device memory");
    int how = pinned((uint64_t)h, n); NEED(how >= 0, INVALID_VALUE, me, "partly registered memory");
    Op o; memset(&o, 0, sizeof o); o.kind = OP_OUT; o.dst = (uint64_t)h; o.src = d; o.n = n;
    copied_out += n; note("%s %zu %s", me, n, how ? "pinned" : "pageable"); push(o); if (!how) return drain(); maybe(); return OK;     // a copy into pageable memory blocks
}
static E cuMemsetD8Async(uint64_t d, unsigned char v, size_t n, Stream *s) { const char *me = "cuMemsetD8Async"; ENTER(me); CONTEXT(me); STREAM(me); NEED(n && device_range(d, n), INVALID_VALUE, me, "not device memory"); Op o; memset(&o, 0, sizeof o); o.kind = OP_SET; o.dst = d; o.n = n; o.value = v; note("%s %zu", me, n); push(o); return OK; }
static E cuGetErrorString(E e, const char **s) {
    static const struct { E e; const char *s; } t[] = { { 0, "no error" }, { 1, "invalid argument" }, { 2, "out of memory" }, { 3, "initialization error" }, { 100, "no CUDA-capable device is detected" }, { 201, "invalid device context" }, { 218, "a PTX JIT compilation failed" },
        { 400, "invalid resource handle" }, { 500, "named symbol not found" }, { 700, "an illegal memory access was encountered" }, { 702, "the launch timed out and was terminated" }, { 716, "misaligned address" }, { 719, "unspecified launch failure" }, { 801, "operation not supported" } };
    for (size_t i = 0; i < sizeof t / sizeof *t; i++) if (t[i].e == e) { *s = t[i].s; return OK; }
    *s = "unknown error"; return OK;
}

// ---- the only way in ---------------------------------------------------------------------------------------------------------------------------
API E cuGetProcAddress_v2(const char *name, void **p, int version, uint64_t flags, int *status) {
    setup();
#define F(f) { #f, (void *)f }
    static const struct { const char *name; void *p; } t[] = { F(cuInit), F(cuDriverGetVersion), F(cuDeviceGetCount), F(cuDeviceGet), F(cuDeviceGetName), F(cuDeviceTotalMem), F(cuDeviceGetAttribute), F(cuDevicePrimaryCtxSetFlags),
        F(cuDevicePrimaryCtxRetain), F(cuDevicePrimaryCtxRelease), F(cuCtxSetCurrent), F(cuModuleLoadDataEx), F(cuModuleGetFunction), F(cuModuleUnload), F(cuFuncGetAttribute), F(cuLaunchKernelEx), F(cuStreamCreate), F(cuStreamDestroy),
        F(cuStreamSynchronize), F(cuStreamQuery), F(cuMemAlloc), F(cuMemFree), F(cuMemGetInfo), F(cuMemHostAlloc), F(cuMemFreeHost), F(cuMemHostRegister), F(cuMemHostUnregister), F(cuMemHostGetDevicePointer),
        F(cuMemcpyHtoDAsync), F(cuMemcpyDtoHAsync), F(cuMemsetD8Async), F(cuGetErrorString), F(cuEventCreate), F(cuEventRecord), F(cuEventQuery), F(cuEventSynchronize), F(cuEventElapsedTime) };
    if (!name || !p || flags || version > S.driver) return INVALID_VALUE;
    *p = 0; if (status) *status = 1;
    for (size_t i = 0; i < sizeof t / sizeof *t; i++) if (!strcmp(t[i].name, name)) { *p = t[i].p; if (status) *status = 0; return OK; }
    return OK;
}

// ---- for the tests -----------------------------------------------------------------------------------------------------------------------------
// Blocks of memory as the runtime makes them: a multiple of 1 MiB, with a word for the library of the GPU
typedef struct Block { uint64_t start, bytes, word; struct Block *next; } Block;
static Block *blocks;
API void *fake_block_new(uint64_t bytes) {
    bytes = (bytes + 0xfffff) & ~0xfffffull; if (!bytes) bytes = 1 << 20;
    Block *b = calloc(1, sizeof *b); void *p; if (posix_memalign(&p, 1 << 20, bytes)) abort();
    memset(p, 0xAB, bytes); b->start = (uint64_t)p; b->bytes = bytes; b->next = blocks; blocks = b; return p;
}
API int fake_block_of(uint64_t p, uint64_t *out) { for (Block *b = blocks; b; b = b->next) if (p - b->start < b->bytes) { out[0] = b->start; out[1] = b->bytes; out[2] = (uint64_t)&b->word; return 1; } return 0; }
API void fake_block_free(uint64_t start) { for (Block **q = &blocks; *q; q = &(*q)->next) if ((*q)->start == start) { Block *b = *q; *q = b->next; free((void *)b->start); free(b); return; } abort(); }
static int stop_at, stop_asked;
API void fake_stop_at(int n) { stop_at = n; stop_asked = 0; }
API int fake_stop(int64_t task) { (void)task; return stop_at && ++stop_asked >= stop_at; }      // yes from the n-th question on
API uint64_t fake_now(void) { return clock_ns += 100; }
API const char *fake_log(void) { return log_ ? log_ : ""; }
API void fake_log_clear(void) { log_n = 0; if (log_) log_[0] = 0; }
API const char *fake_why(void) { return why; }
// 0 launches, 1 executed by threads, 2 issued by groups, 3 bytes in, 4 bytes out, 5 objects, 6 modules, 7 streams, 8 contexts, 9 bytes of the card in use, 10 the error that stays
API uint64_t fake_count(int i) { uint64_t t[] = { launches, executed, issued, copied_in, copied_out, (uint64_t)live_objs, (uint64_t)live_modules, (uint64_t)live_streams, (uint64_t)retained, used, (uint64_t)dead }; return i >= 0 && i < 11 ? t[i] : 0; }
API void fake_sleep(int us) { setup(); S.sleep = us; }
API void fake_seed(uint64_t s) { setup(); S.seed = s; }
API void fake_cost(uint64_t s) { setup(); S.cost = s; }
