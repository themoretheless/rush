// Regions: every routine by itself, then random sequences whose memory is checked word by word.
#include "rt.h"
#include <stdarg.h>
#include <stdatomic.h>
#include <pthread.h>
#include <sys/mman.h>

static Task failed_task;

static int kind_of(void (*fn)(void *), void *env) {
    memset(&failed_task, 0, 56);
    return rt_run(&failed_task, fn, env) ? (int)failed_task.trap.kind : 0;
}

// Nothing may be left after a test
// Threads of the pool give back what they keep before they sleep, which on a busy machine may be a moment later
static void nothing_left(const char *where) {
    u64 left = rt_memory(2);
    // On a busy machine a thread may get its turn late, so there is time; what is lost never comes back
    int waits = 0;
    for (; waits < 100000 && left != 0; waits++) { usleep(100); left = rt_memory(2); }
    if (waits > 2000 && !left) printf("  %s: a thread gave its memory back after %d waits\n", where, waits);
    if (left) { failures++; fprintf(stderr, "%s: %llu bytes are still in use\n", where, left); }
}

// ---- each routine ------------------------------------------------------------------------------------

static void test_more(void) {
    Region r = {0};
    char *p = take(&r, 100);
    CHECK(((u64)p & 15) == 0);
    SAME(r.cur, p + 112);
    SAME(r.total, 4096);
    // Chunks grow with the region up to 1 MiB
    u64 want = 4096;
    for (int i = 0; i < 12; i++) {
        SAME(r.total, want);
        r.cur = r.end;                              // full
        take(&r, 16);
        u64 more = want + 1;
        while (more & (more - 1)) more += more & -more;
        want += more > 1 << 20 ? 1 << 20 : more;
    }
    rt_region_free(&r);
    Region zero = {0};
    CHECK(memcmp(&r, &zero, sizeof r) == 0);
    rt_region_free(&r);
    // The size decides when it is larger
    for (u64 size = 16; size < 40 << 20; size = size * 3 / 2 + 16) {
        char *q = rt_region_more(&r, size, 16);
        CHECK(((u64)q & 15) == 0);
        memset(q, 1, size);
        q[size - 1] = 2;
        rt_region_free(&r);
    }
    // Alignments
    for (u64 align = 1; align <= 4 << 20; align *= 2) {
        for (u64 size = 0; size < 3 << 20; size = size * 5 + 1) {
            char *a = rt_region_more(&r, size, align), *b = rt_region_more(&r, size, align);
            CHECK(((u64)a & (align - 1)) == 0 && ((u64)b & (align - 1)) == 0);
            CHECK(a + size <= b || b + size <= a);
            memset(a, 1, size); memset(b, 1, size);
        }
        rt_region_free(&r);
    }
    nothing_left("more");
}

static u64 huge_size, huge_align;
static void huge(void *r) { rt_region_more(r, huge_size, huge_align); }
static void huge_grow(void *r) {
    void *p = take(r, 64);
    rt_region_grow(r, p, 64, huge_size);
}

static void test_sizes(void) {
    static const u64 bad[] = {1ull << 47, (1ull << 47) + 1, 1ull << 48, 1ull << 62, INT64_MAX, INT64_MAX - 15, 1ull << 63, (1ull << 63) + 16, UINT64_MAX,
                              UINT64_MAX - 15, UINT64_MAX - 16, UINT64_MAX - 159, UINT64_MAX - 160, UINT64_MAX - 4096};
    Region r = {0};
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        huge_size = bad[i]; huge_align = 16;
        SAME(kind_of(huge, &r), 13);
        SAME(failed_task.trap.left, bad[i]);
        SAME(kind_of(huge_grow, &r), 13);
        huge_size = 16; huge_align = bad[i] & -bad[i];
        if (huge_align >= 1ull << 47) SAME(kind_of(huge, &r), 13);
        huge_size = bad[i]; huge_align = 4096;
        SAME(kind_of(huge, &r), 13);
    }
    huge_size = (1ull << 47) - 1; huge_align = 16;              // allowed, but there is no such memory
    SAME(kind_of(huge, &r), 13);
    CHECK(take(&r, 32) != 0);
    rt_region_free(&r);
    nothing_left("sizes");
}

static void test_frame(void) {
    // The first area is memory of the frame
    char room[512] __attribute__((aligned(16)));
    Region r = {.cur = (u64)room, .end = (u64)room + sizeof room, .first = (u64)room};
    CHECK(take(&r, 500) == room);
    SAME(r.chunk, 0);
    rt_region_reset(&r);
    CHECK(take(&r, 100) == room);
    char *p = take(&r, 500);
    CHECK(p < room || p >= room + sizeof room);
    SAME(r.total, 4096);
    rt_region_reset(&r);
    CHECK(take(&r, 100) == p);
    rt_region_free(&r);
    nothing_left("frame");
}

static void test_reset(void) {
    Region r = {0};
    char *p = take(&r, 64);
    rt_region_reset(&r);
    CHECK(take(&r, 64) == p);
    for (int i = 0; i < 100; i++) take(&r, 1000);
    u64 newest = r.chunk;
    rt_region_reset(&r);
    SAME(r.chunk, newest);
    CHECK(r.total == 65536 && (r.end & 0xFFFF) == 0 && r.end - r.cur >= 65536 - 160);
    char *big = rt_region_more(&r, 5 << 20, 16);
    memset(big, 1, 5 << 20);
    rt_region_reset(&r);
    SAME(r.total, 65536);
    rt_region_free(&r);
    // A region that has only a large chunk keeps it
    big = rt_region_more(&r, 5 << 20, 16);
    rt_region_reset(&r);
    for (int i = 0; i < 10; i++) {
        CHECK(take(&r, 5 << 20) == big);
        memset(big, i, 5 << 20);
        rt_region_reset(&r);
    }
    rt_region_free(&r);
    rt_region_reset(&r);
    SAME(r.cur, 0);
    nothing_left("reset");
}

// ---- resources -----------------------------------------------------------------------------------------

static u64 closed[1000];
static int closed_n;
static u64 closes(u64 value) { closed[closed_n++] = value; return value * 10; }

static void closed_are(int n, ...) {
    va_list list;
    va_start(list, n);
    SAME(closed_n, n);
    for (int i = 0; i < n; i++) SAME(closed[i], va_arg(list, int));
    va_end(list);
    closed_n = 0;
}

static void test_close(void) {
    Region r = {0};
    closed_n = 0;
    for (u64 i = 0; i < 300; i++) { rt_region_close(&r, closes, i); take(&r, 100); }
    rt_region_free(&r);
    SAME(closed_n, 300);
    for (u64 i = 0; i < 300; i++) SAME(closed[i], 299 - i);
    closed_n = 0;
    // Closed once, whoever does it; the entry stays until its variable ends
    Entry *a = rt_region_close(&r, closes, 1), *b = rt_region_close(&r, closes, 2), *c = rt_region_close(&r, closes, 3);
    SAME((u64)a & 15, 0);
    SAME(b->value, 2);
    SAME(rt_entry_close(b), 20);
    SAME(b->value, -1);
    SAME(rt_entry_close(b), 0);
    closed_are(1, 2);
    rt_entry_end(b);
    closed_are(0);
    rt_entry_end(a);
    closed_are(1, 1);
    rt_region_reset(&r);
    closed_are(1, 3);
    // What moves is the newest one of its new region
    Region r2 = {0};
    a = rt_region_close(&r, closes, 1); b = rt_region_close(&r, closes, 2); c = rt_region_close(&r, closes, 3);
    rt_region_close(&r2, closes, 4);
    rt_entry_move(b, &r2);
    rt_entry_move(a, &r);
    rt_region_free(&r);
    closed_are(2, 1, 3);
    Region r3 = {0};
    rt_entry_move(b, &r3);                          // a region without a chunk
    CHECK(r3.chunk != 0);
    rt_region_free(&r2);
    closed_are(1, 4);
    rt_region_free(&r3);
    closed_are(1, 2);
    (void)c;
    // One file after the other in a region that lives long
    rt_region_close(&r, closes, 7);
    u64 total = r.total, cur = r.cur;
    for (int i = 0; i < 100000; i++) { Entry *e = rt_region_close(&r, closes, 9); rt_entry_end(e); closed_n = 0; }
    SAME(r.total, total);
    SAME(r.cur, cur);
    rt_region_free(&r);
    closed_are(1, 7);
    nothing_left("close");
}

// A message in a region of its own
typedef struct { Region *slot; char **text; } Sends;
static void sends_and_fails(void *env) {
    Sends *s = env;
    Region own = {0}, r = {0};
    take(&own, 100);
    char *p = take(&r, 5000);
    *s->text = strcpy(p + 4990, "message");
    rt_region_close(&r, closes, 5);
    char *q = take(&r, 200);
    take(&r, 16);
    rt_region_give(&r, q, 200);                     // a table of pieces goes along
    rt_region_hand(s->slot, &r);
    SAME(r.chunk, 0);
    SAME(r.total, 0);
    rt_panic("sent", 4);
}

static void test_hand(void) {
    Region slot = {0}, home = {0}, none = {0};
    char *text;
    for (int round = 0; round < 3; round++) {
        Sends s = {&slot, &text};
        closed_n = 0;
        SAME(kind_of(sends_and_fails, &s), 16);
        SAME(closed_n, 0);
        CHECK(slot.total & 1);
        if (round == 0) { rt_region_free(&slot); closed_are(1, 5); continue; }      // nobody receives it
        u64 total = (slot.total & ~1ull) + home.total;
        rt_region_join(&home, &slot);
        SAME(home.total, total);
        SAME(slot.total, 1);
        CHECK(strcmp(text, "message") == 0);
    }
    rt_region_free(&home);
    closed_are(2, 5, 5);
    rt_region_hand(&slot, &none);
    SAME(slot.total, 1);
    rt_region_join(&home, &slot);
    SAME(home.chunk, 0);
    nothing_left("hand");
}

// Entries of several regions against a list that is easy to understand. The numbers of what was closed are compared
// one by one
typedef struct { Entry *entry; u64 id; int region, open; } Held;
static _Thread_local u64 *log_ids;
static _Thread_local int log_n;
static u64 logs(u64 id) { log_ids[log_n++] = id; return id + 5; }

static void *entries_run(void *seed_) {
    enum { REGIONS = 5, MOST = 400 };
    u64 seed = (u64)seed_, id = 0;
    Region r[REGIONS] = {{0}};
    Held held[MOST];                                // the oldest first, those of all regions
    int n = 0, wrong = 0;
    log_ids = malloc(sizeof(u64) * MOST);
    for (int round = 0; round < 60000; round++) {
        int k = (int)(dice(&seed) % REGIONS), j = n ? (int)(dice(&seed) % (u32)n) : 0;
        u32 what = dice(&seed) % 100;
        log_n = 0;
        if (what < 45 && n < MOST) {
            ++id;
            held[n++] = (Held){rt_region_close(&r[k], logs, id), id, k, 1};
        } else if (what < 55 && n) {
            u64 got = rt_entry_close(held[j].entry);
            wrong += held[j].open ? log_n != 1 || log_ids[0] != held[j].id || got != held[j].id + 5 : log_n != 0 || got != 0;
            wrong += held[j].entry->value != (u64)-1;
            held[j].open = 0;
        } else if (what < 80 && n) {
            rt_entry_end(held[j].entry);
            wrong += held[j].open ? log_n != 1 || log_ids[0] != held[j].id : log_n != 0;
            memmove(&held[j], &held[j + 1], sizeof(Held) * (size_t)(--n - j));
        } else if (what < 95 && n) {
            rt_entry_move(held[j].entry, &r[k]);
            Held h = held[j];
            h.region = k;
            memmove(&held[j], &held[j + 1], sizeof(Held) * (size_t)(n - 1 - j));
            held[n - 1] = h;
            wrong += log_n;
        } else if (what < 97) {
            // The entries of the child become the newest of the parent
            int to = (int)(dice(&seed) % REGIONS), m = 0, moved = 0;
            if (to == k) continue;
            Held child[MOST];
            for (int i = 0; i < n; i++) if (held[i].region == k) { child[moved] = held[i]; child[moved++].region = to; } else held[m++] = held[i];
            memcpy(&held[m], child, sizeof(Held) * (size_t)moved);
            rt_region_join(&r[to], &r[k]);
            wrong += log_n;
        } else {
            if (what & 1) rt_region_free(&r[k]); else rt_region_reset(&r[k]);
            int m = 0, at = 0;
            for (int i = n; i-- > 0;) if (held[i].region == k && held[i].open) wrong += at >= log_n || log_ids[at++] != held[i].id;
            wrong += at != log_n;
            for (int i = 0; i < n; i++) if (held[i].region != k) held[m++] = held[i];
            n = m;
        }
    }
    for (int k = 0; k < REGIONS; k++) rt_region_free(&r[k]);
    free(log_ids);
    return (void *)(u64)wrong;
}

// One thread opens, another one closes: entries go from thread to thread and back to the chunks they came from
static _Atomic u64 open_sum;
static u64 counts_down(u64 value) { atomic_fetch_sub(&open_sum, value); return 0; }
static void opens(void *env) {
    Region *own = env;
    for (u64 i = 1; i <= 300; i++) { atomic_fetch_add(&open_sum, i); rt_region_close(own, counts_down, i); }
}

static void test_entries(void) {
    enum { N = 8 };
    pthread_t th[N];
    for (u64 i = 0; i < N; i++) pthread_create(&th[i], 0, entries_run, (void *)(i * 0x9E3779B97F4A7C15 + 3));
    for (int i = 0; i < N; i++) { void *wrong; pthread_join(th[i], &wrong); SAME(wrong, 0); }
    nothing_left("entries");
    for (int round = 0; round < 50; round++) {
        Task t[20] = {{{0}}};
        Region all = {0};
        for (int i = 0; i < 20; i++) { t[i].fn = opens; t[i].env = &t[i].region; rt_spawn(&t[i]); }
        for (int i = 0; i < 20; i++) {
            SAME(rt_join(&t[i]), 0);
            if (i & 1) rt_region_join(&all, &t[i].region); else rt_region_free(&t[i].region);
        }
        SAME(open_sum, 10 * 45150);
        rt_region_free(&all);
        SAME(open_sum, 0);
    }
    nothing_left("entries of tasks");
}

// Threads that need a new chunk for entries at the same moment: every chunk goes back when all entries are closed
static _Atomic int at_once;
static void *first_entry(void *unused) {
    (void)unused;
    Region r = {0};
    atomic_fetch_sub(&at_once, 1);
    while (atomic_load(&at_once) > 0) { }
    rt_region_close(&r, counts_down, 0);
    rt_region_free(&r);
    return 0;
}
static void test_entries_at_once(int rounds) {
    enum { N = 4 };
    for (int round = 0; round < rounds; round++) {
        pthread_t th[N];
        atomic_store(&at_once, N);
        for (int i = 0; i < N; i++) pthread_create(&th[i], 0, first_entry, 0);
        for (int i = 0; i < N; i++) pthread_join(th[i], 0);
        if (rt_memory(2) != 0) break;
    }
    nothing_left("entries at once");
}

// What rounds of a parallel loop do with a list outside that gets new values again and again: each unit of rounds takes the new ones
// from its own region and gives the old ones, memory of the outer region, to its own. The free pieces of the outer region are dealt out
// before, so its size stays the same whatever the number of loops
#define STANDS 128
static u64 stand_in(int turns, int most, int empty) {
    static u64 *held[2000];
    static u32 size[2000];
    static Region own[STANDS];
    Region outer = {0};
    u64 seed = 77, early = 0, peak = 0, alive = 0;
    memset(size, 0, sizeof size);
    for (int turn = 0; turn < turns; turn++) {
        memset(own, 0, sizeof own);
        rt_region_deal(&outer, own, STANDS, sizeof(Region));
        for (int i = 0; i < 2000; i++) {
            Region *mine = &own[i * STANDS / 2000];
            mine->total |= 1;
            u32 n = empty && turn % empty == empty - 1 ? 0 : 16 * (1 + dice(&seed) % (u32)most);
            u64 *p = n ? take(mine, n) : 0;
            if (n) { p[0] = (u64)i * 7 + 1; p[n / 8 - 1] = (u64)i * 7 + 1; }
            if (size[i]) {
                if (held[i][0] != (u64)i * 7 + 1 || held[i][size[i] / 8 - 1] != (u64)i * 7 + 1) { CHECK(!"a value was overwritten"); return 0; }
                rt_region_give(mine, held[i], size[i]);
            }
            alive += n; alive -= size[i];
            held[i] = p;
            size[i] = n;
        }
        if (alive > peak) peak = alive;
        for (int k = 0; k < STANDS; k++) if (own[k].total) {
            rt_region_join(&outer, &own[k]);
            CHECK(own[k].chunk == 0 && own[k].first == 0 && own[k].cur == 0 && own[k].total == 1);
        }
        if (turn == turns / 10) early = outer.total;
    }
    u64 total = outer.total;
    for (int i = 0; i < 2000; i++) if (size[i]) CHECK(held[i][0] == (u64)i * 7 + 1 && held[i][size[i] / 8 - 1] == (u64)i * 7 + 1);
    rt_region_free(&outer);
    if (getenv("RT_SHOW")) fprintf(stderr, "stand-ins, up to %d bytes: %llu KiB alive, region %llu KiB after %d loops, %llu KiB after %d\n", 16 * most, peak >> 10, early >> 10, turns / 10, total >> 10, turns);
    CHECK(total <= early + early / 4 + (1 << 20));
    return total;
}
static void test_stand_in(void) {
    stand_in(3000, 1, 0);
    stand_in(3000, 8, 0);
    stand_in(2000, 100, 7);
    stand_in(300, 3000, 0);
    // A region that has nothing but an entry
    Region parent = {0}, child = {0};
    closed_n = 0;
    rt_region_close(&child, closes, 5);
    rt_region_join(&parent, &child);
    rt_region_free(&child);
    SAME(closed_n, 0);
    rt_region_free(&parent);
    SAME(closed_n, 1);
    nothing_left("stand-ins");
}

static void test_join(void) {
    // All sizes of parent and child
    for (int up = 0; up < 60; up += 7) for (int down = 0; down < 60; down += 5) {
        Region parent = {0};
        closed_n = 0;
        u64 *a[60], *b[60];
        for (int i = 0; i < up; i++) { a[i] = take(&parent, 8 * (u64)(i * 20 + 8)); a[i][0] = (u64)i; a[i][i * 20 + 7] = (u64)i; }
        if (up & 1) rt_region_close(&parent, closes, 1);
        {
            Region child = {0};
            for (int i = 0; i < down; i++) { b[i] = take(&child, 8 * (u64)(i * 10 + 8)); b[i][0] = (u64)i; b[i][i * 10 + 7] = (u64)i; }
            if (down & 1) { rt_region_close(&child, closes, 2); rt_region_close(&child, closes, 3); }
            u64 total = parent.total + child.total;
            rt_region_join(&parent, &child);
            Region zero = {0};
            CHECK(memcmp(&child, &zero, sizeof child) == 0);
            SAME(parent.total, total);
        }
        u64 *more[20];
        for (int i = 0; i < 20; i++) { more[i] = take(&parent, 200); memset(more[i], 0xFF, 200); }
        for (int i = 0; i < up; i++) CHECK(a[i][0] == (u64)i && a[i][i * 20 + 7] == (u64)i);
        for (int i = 0; i < down; i++) CHECK(b[i][0] == (u64)i && b[i][i * 10 + 7] == (u64)i);
        rt_region_free(&parent);
        SAME(closed_n, (up & 1) + 2 * (down & 1));
        if (down & 1) CHECK(closed[0] == 3 && closed[1] == 2);
        if (up & 1) SAME(closed[closed_n - 1], 1);
    }
    nothing_left("join");
}

// ---- pieces that come back ----------------------------------------------------------------------------------

static void test_give(void) {
    Region r = {0};
    char *a = take(&r, 64), *b = take(&r, 64);
    rt_region_give(&r, b, 64);
    CHECK(take(&r, 64) == b);
    rt_region_give(&r, b, 60);                      // sizes are rounded
    rt_region_give(&r, a, 64);
    CHECK(take(&r, 128) == a);
    rt_region_give(&r, 0, 0);
    rt_region_free(&r);
    // The table disappears with a reset, also in memory of the frame
    char room[4096] __attribute__((aligned(16)));
    Region f = {.cur = (u64)room, .end = (u64)room + sizeof room, .first = (u64)room};
    for (int round = 0; round < 5; round++) {
        char *p = take(&f, 1024), *q = take(&f, 1024), *s = take(&f, 1024);
        CHECK(p == room && q == room + 1024 && s == room + 2048);
        rt_region_give(&f, p, 1024);                // brings the table
        CHECK(f.first & 1);
        rt_region_give(&f, q, 1024);
        char *t = take(&f, 1000), *u = take(&f, 1000);
        CHECK(t >= room && t + 1000 <= room + sizeof room && u >= room && u + 1000 <= room + sizeof room);
        memset(t, 1, 1000); memset(u, 2, 1000); memset(s, 3, 1024);
        CHECK(t[999] == 1 && u[0] == 2 && u[999] == 2 && s[0] == 3);
        SAME(f.chunk, 0);
        rt_region_reset(&f);
        CHECK(f.first == (u64)room && f.cur == (u64)room && f.end == (u64)room + sizeof room);
    }
    nothing_left("give");
}

// Bit 1 of `total`: the region gets buffers whose owner nobody knows. What lies in none of its chunks is left alone
static void test_give_doubt(void) {
    static const u64 sizes[] = {600, 5000, 40000, 300000, 900000, 5000000};
    for (int i = 0; i < 6; i++) {
        u64 n = (sizes[i] + 15) & ~15ull;
        Region mine = {0}, other = {0};
        char *own = take(&mine, n), *table = take(&mine, 4096);
        for (int k = 0; k < 6; k++) { take(&mine, 3000); take(&mine, 70000); }      // several chunks
        char *foreign = take(&other, n);
        take(&other, 64);
        mine.total |= 2;
        rt_region_give(&mine, table, 4096);             // the first piece that comes back holds the table
        rt_region_give(&mine, foreign, n);
        rt_region_give(&mine, own, n);
        int again = 0, wrong = 0;
        for (u64 taken = 0; taken < 60 * n + (4 << 20); taken += n) {      // the pieces are looked at when the chunk is full
            char *p = take(&mine, n);
            again |= p + n > own && p < own + n;
            wrong |= p + n > foreign && p < foreign + n;
        }
        CHECK(!wrong);
        if (n <= 40000) CHECK(again);                   // a large piece goes back with its chunk
        CHECK(mine.total & 2);
        rt_region_free(&other);
        rt_region_free(&mine);
    }
    nothing_left("give to a region with doubts");
}

// A region that lives long and replaces its values comes to rest, whatever the sizes are
static u64 some_size(int how, u64 *seed) {
    u32 k = dice(seed);
    switch (how) {
    case 0: return 16 + k % 500;
    case 1: return 16 + k % 5000;
    case 2: return 16 + k % 100000;
    case 3: return 16ull << k % 12;
    case 4: { u64 n = 1; while (dice(seed) % 40 && n < 2000) n++; return n; }       // like texts, 40 on average
    case 5: return (16ull + k % 16) << (k >> 8) % 13;
    case 6: return k & 1 ? 48 : 3000;
    default: return 16 + (u64)(k % 1000) * ((k >> 12) % 1000);
    }
}

static void test_replace(void) {
    enum { LIVE = 1000, ROUNDS = 400000 };
    static void *live[LIVE];
    static u64 size[LIVE];
    for (int how = 0; how < 8; how++) {
        Region r = {0};
        u64 seed = 7, now = 0, most = 0, early = 0;
        for (int i = 0; i < LIVE; i++) { size[i] = some_size(how, &seed); live[i] = take(&r, size[i]); now += size[i]; }
        for (int i = 0; i < ROUNDS; i++) {
            u32 k = dice(&seed) % LIVE;
            rt_region_give(&r, live[k], size[k]);
            now -= size[k];
            size[k] = some_size(how, &seed);
            live[k] = take(&r, size[k]);
            now += size[k];
            if (now > most) most = now;
            if (i == ROUNDS / 8) early = r.total;
        }
        printf("  replacing, sizes %d: %llu KiB alive, region %llu KiB after %d rounds, %llu KiB after %d\n", how, most >> 10, early >> 10, ROUNDS / 8, r.total >> 10, ROUNDS);
        CHECK(r.total < 4 * most && r.total <= early + early / 8);
        rt_region_free(&r);
    }
    nothing_left("replace");
}

static void test_grow(void) {
    Region r = {0};
    // One list alone grows in place as long as its chunk has room
    u64 *p = rt_region_grow(&r, (void *)16, 0, 64), *first = p;
    for (u64 n = 64; n < 3840; n += 64) { u64 *q = rt_region_grow(&r, p, n, n + 64); CHECK(q == p); p = q; }
    CHECK(p == first);
    rt_region_give(&r, p, 3840);
    SAME(r.cur, first);
    rt_region_free(&r);
    // Up to 64 MiB, contents stay
    u64 n = 32;
    p = rt_region_grow(&r, (void *)16, 0, n);
    for (u64 i = 0; i < n / 8; i++) p[i] = i;
    while (n < 64 << 20) {
        p = rt_region_grow(&r, p, n, 2 * n);
        for (u64 i = n / 8; i < n / 4; i++) p[i] = i;
        n *= 2;
        u64 bad = 0;
        for (u64 i = 0; i < n / 8; i += 1 + n / 8000) bad += p[i] != i;
        SAME(bad, 0);
    }
    printf("  a list of 64 MiB: the region holds %llu MiB\n", r.total >> 20);
    CHECK(r.total < 72 << 20);
    // Smaller again
    CHECK(rt_region_grow(&r, p, n, 1000) == p);
    CHECK(p[100] == 100);
    rt_region_free(&r);
    // Two lists take turns
    u64 *a = 0, *b = 0, na = 0, nb = 0;
    for (int i = 0; i < 24; i++) {
        u64 ma = na ? na * 2 : 32, mb = nb ? nb * 2 : 32;
        a = rt_region_grow(&r, a, na, ma);
        for (u64 k = na / 8; k < ma / 8; k += 1) a[k] = k;
        b = rt_region_grow(&r, b, nb, mb);
        for (u64 k = nb / 8; k < mb / 8; k += 1) b[k] = ~k;
        na = ma; nb = mb;
        if (na > 32 << 20) break;
    }
    u64 bad = 0;
    for (u64 k = 0; k < na / 8; k++) bad += a[k] != k;
    for (u64 k = 0; k < nb / 8; k++) bad += b[k] != ~k;
    SAME(bad, 0);
    printf("  two lists of %llu MiB: the region holds %llu MiB\n", na >> 20, r.total >> 20);
    CHECK(r.total < 3 * na);
    rt_region_free(&r);
    // The only chunk of a region is a large one that comes back
    for (int i = 0; i < 10; i++) {
        char *big = rt_region_more(&r, 3 << 20, 16);
        big[0] = 1;
        rt_region_give(&r, big, 3 << 20);
        SAME(r.chunk, 0);
        SAME(r.total, 0);
        if (i & 1) take(&r, 16);
        if (i & 1) rt_region_free(&r);
    }
    nothing_left("grow");
}

// ---- which registers stay ---------------------------------------------------------------------------------------

static void test_registers(void) {
    static Region r;
    u64 args[4];
#define KEEPS(fn, ...) do { u64 a_[4] = {__VA_ARGS__}; memcpy(args, a_, 32); SAME(regs_check(fn, args, 1), 0); } while (0)
    for (int round = 0; round < 2; round++) {
        for (u64 size = 16; size < 3 << 20; size = size * 3 + 16) {
            KEEPS(rt_region_more, (u64)&r, size, 16);
            KEEPS(rt_region_more, (u64)&r, size, 64);
            u64 p = args[0];
            KEEPS(rt_region_give, (u64)&r, p, size);
            KEEPS(rt_region_more, (u64)&r, size, 16);
        }
        KEEPS(rt_region_reset, (u64)&r);
        KEEPS(rt_region_more, (u64)&r, 100, 16);
        KEEPS(rt_region_reset, (u64)&r);
        KEEPS(rt_region_free, (u64)&r);
        KEEPS(rt_region_free, (u64)&r);
        for (int i = 0; i < 100; i++) KEEPS(rt_region_more, (u64)&r, 40000, 16);
        KEEPS(rt_region_free, (u64)&r);
        rt_debug(1);
    }
    rt_debug(0);
    nothing_left("registers");
}

// ---- random sequences ---------------------------------------------------------------------------------------------

// Every word of a piece holds the number of the piece and its place, so an overlap or a move shows
typedef struct { u64 *at, words, id; int region; } Piece;

static void piece_fill(Piece *p, u64 from) {
    for (u64 i = from; i < p->words; i++) p->at[i] = p->id << 24 ^ i;
}

static int piece_wrong(const Piece *p) {
    u64 bad = 0;
    for (u64 i = 0; i < p->words; i++) bad |= p->at[i] ^ (p->id << 24 ^ i);
    return bad != 0;
}

typedef struct { u64 seed; int rounds, regions, pieces, wrong; u64 max_words; } Run;

static u64 random_words(Run *u) {
    u32 k = dice(&u->seed) % 1000;
    u64 n = k < 900 ? 2 + dice(&u->seed) % 60 : k < 990 ? 2 + dice(&u->seed) % 4000 : 2 + dice(&u->seed) % u->max_words;
    return n;
}

static void *random_run(void *env) {
    Run *u = env;
    int n = 0, wrong = 0;
    Region *r = alloca(sizeof(Region) * (size_t)u->regions);
    memset(r, 0, sizeof(Region) * (size_t)u->regions);
    Piece *piece = malloc(sizeof(Piece) * (size_t)u->pieces);
    for (int i = 0; i < u->rounds; i++) {
        u32 what = dice(&u->seed) % 1000;
        int k = (int)(dice(&u->seed) % (u32)u->regions);
        if (what < 550 && n < u->pieces) {
            Piece *p = &piece[n++];
            p->words = random_words(u);
            p->id = (u64)i + 1;
            p->region = k;
            u64 align = what < 20 ? 16ull << dice(&u->seed) % 9 : 16;
            p->at = align == 16 ? take(&r[k], p->words * 8) : rt_region_more(&r[k], p->words * 8, align);
            wrong += ((u64)p->at & (align - 1)) != 0;
            piece_fill(p, 0);
        } else if (what < 750 && n) {
            int j = (int)(dice(&u->seed) % (u32)n);
            wrong += piece_wrong(&piece[j]);
            rt_region_give(&r[piece[j].region], piece[j].at, piece[j].words * 8);
            piece[j] = piece[--n];
        } else if (what < 990 && n) {
            Piece *p = &piece[dice(&u->seed) % (u32)n];
            u64 old = p->words, new = dice(&u->seed) % 8 ? old * 2 : 2 + dice(&u->seed) % old;
            if (new > u->max_words) new = old;
            p->at = rt_region_grow(&r[p->region], p->at, old * 8, new * 8);
            p->words = new < old ? new : old;
            wrong += piece_wrong(p);
            p->words = new;
            piece_fill(p, old < new ? old : new);
        } else {
            // The region ends, begins again, or is joined to another one
            int to = what < 993 ? (int)(dice(&u->seed) % (u32)u->regions) : k;
            int m = 0;
            for (int j = 0; j < n; j++) {
                if (piece[j].region == k) { wrong += piece_wrong(&piece[j]); if (to == k) continue; piece[j].region = to; }
                piece[m++] = piece[j];
            }
            n = m;
            if (to != k) rt_region_join(&r[to], &r[k]);
            else if (what & 1) rt_region_free(&r[k]);
            else rt_region_reset(&r[k]);
        }
    }
    for (int j = 0; j < n; j++) wrong += piece_wrong(&piece[j]);
    for (int k = 0; k < u->regions; k++) rt_region_free(&r[k]);
    free(piece);
    u->wrong = wrong;
    return 0;
}

static void test_random(void) {
    for (u64 seed = 1; seed <= 12; seed++) {
        Run u = {seed * 0x9E3779B97F4A7C15, 40000, 1 + (int)seed * 3, 2000, 0, seed % 3 ? 4000 : 400000};
        random_run(&u);
        SAME(u.wrong, 0);
    }
    nothing_left("random");
    rt_debug(1);
    Run u = {77, 40000, 10, 1000, 0, 100000};
    random_run(&u);
    SAME(u.wrong, 0);
    rt_debug(0);
    nothing_left("random, watched");
}

static void test_threads(void) {
    enum { N = 12 };
    pthread_t th[N];
    Run u[N];
    for (int i = 0; i < N; i++) {
        u[i] = (Run){(u64)i * 0x9E3779B97F4A7C15 + 5, 60000, 8, 1500, 0, 200000};
        pthread_create(&th[i], 0, random_run, &u[i]);
    }
    for (int i = 0; i < N; i++) { pthread_join(th[i], 0); SAME(u[i].wrong, 0); }
    nothing_left("threads");
}

// A million small ones and some huge ones, sorted by address: no two overlap
static int by_address(const void *a, const void *b) {
    u64 x = **(u64 *const *)a, y = **(u64 *const *)b;
    return x < y ? -1 : x > y;
}

static void test_million(void) {
    enum { N = 1000000, HUGE_ONES = 6 };
    typedef struct { u64 at, size; } Span;
    Span *s = malloc(sizeof(Span) * (N + HUGE_ONES));
    const Span **sorted = malloc(sizeof(Span *) * (N + HUGE_ONES));
    Region r = {0};
    u64 seed = 3;
    int n = 0;
    for (int i = 0; i < N; i++) {
        u64 size = 1 + dice(&seed) % 96;
        s[n++] = (Span){(u64)take(&r, size), size};
        if (i % (N / HUGE_ONES) == 5) { u64 big = 30ull << 20; s[n++] = (Span){(u64)take(&r, big), big}; }
    }
    for (int i = 0; i < n; i++) sorted[i] = &s[i];
    qsort(sorted, (size_t)n, sizeof *sorted, by_address);
    int bad = 0;
    for (int i = 1; i < n; i++) bad += sorted[i - 1]->at + sorted[i - 1]->size > sorted[i]->at;
    for (int i = 0; i < n; i++) bad += (s[i].at & 15) != 0;
    SAME(bad, 0);
    u64 out[3];
    for (int i = 0; i < n; i += 1000) {
        CHECK(rt_block_of((void *)s[i].at, out) == 1);
        CHECK(out[0] <= s[i].at && s[i].at + s[i].size <= out[0] + out[1] && (out[0] & 0xFFFFF) == 0 && out[2] > out[0] && out[2] < out[0] + 160);
    }
    rt_region_free(&r);
    free(s);
    free(sorted);
    CHECK(rt_block_of(&seed, out) == 0);
    CHECK(rt_block_of(0, out) == 0);
    CHECK(rt_block_of((void *)UINT64_MAX, out) == 0);
    nothing_left("million");
}

// ---- limits -----------------------------------------------------------------------------------------------------------

static void eat(void *env) {
    Region r = {0};
    u64 *n = env;
    for (;;) { char *p = take(&r, 1000); p[0] = 1; p[999] = 1; *n += 1000; }
}

static void *eat_thread(void *env) {
    u64 *out = env;
    for (int i = 0; i < 30; i++) {
        Task t = {0};
        u64 n = 0;
        if (rt_run(&t, eat, &n) != 1 || t.trap.kind != 13) out[1]++;
        out[0] += n;
    }
    return 0;
}

static int limit_stop;
static void *limit_watch(void *env) {
    u64 limit = *(u64 *)env, worst = 0;
    while (!__atomic_load_n(&limit_stop, __ATOMIC_ACQUIRE)) { u64 now = rt_memory(0); if (now > worst) worst = now; }
    return (void *)(u64)(worst > limit);
}

static void open_many(void *env) {
    Region r = {0};
    for (u64 *n = env;; ++*n) { atomic_fetch_add(&open_sum, 1); rt_region_close(&r, counts_down, 1); }
}

static void test_limit(void) {
    u64 limit = 24 << 20, n = 0;
    rt_memory_limit(limit);
    Task t = {0};
    SAME(rt_run(&t, eat, &n), 1);
    SAME(t.trap.kind, 13);
    SAME(t.trap.right, limit);
    CHECK(n > limit / 10 * 8);
    printf("  limit 24 MiB: one thread could use %llu KiB\n", n >> 10);
    nothing_left("limit");
    enum { N = 8 };
    pthread_t th[N], watch;
    u64 out[N][2] = {{0}};
    limit_stop = 0;
    pthread_create(&watch, 0, limit_watch, &limit);
    for (int i = 0; i < N; i++) pthread_create(&th[i], 0, eat_thread, out[i]);
    for (int i = 0; i < N; i++) { pthread_join(th[i], 0); SAME(out[i][1], 0); }
    __atomic_store_n(&limit_stop, 1, __ATOMIC_RELEASE);
    void *over;
    pthread_join(watch, &over);
    CHECK(over == 0);
    nothing_left("limit, threads");
    // Everything can be used again, in chunks of any size: free ones of other sizes do not stand in the way
    for (u64 size = 1000; size < limit * 2 / 3; size *= 3) {
        Region r = {0};
        CHECK(rt_region_more(&r, size, 16) != 0);
        rt_region_free(&r);
    }
    Region r = {0};
    rt_region_more(&r, limit - (1 << 20), 16);
    rt_region_free(&r);
    // A resource that gets no entry any more is closed at once
    u64 opened = 0;
    closed_n = 0;
    SAME(rt_run(&t, open_many, &opened), 1);
    SAME(t.trap.kind, 13);
    SAME(t.trap.left, sizeof(Entry));
    CHECK(opened > limit / sizeof(Entry) / 10 * 9);
    SAME(open_sum, 0);
    nothing_left("limit, entries");
    rt_memory_limit(0);
}

// ---- watching freed memory, damaged headers ---------------------------------------------------------------------------------

static void test_watched(void) {
    rt_debug(1);
    Region r = {0};
    u64 *p = take(&r, 64);
    CHECK(p[0] == 0xA5A5A5A5A5A5A5A5);
    p[3] = 1;
    rt_region_reset(&r);
    CHECK(p[3] == 0xA5A5A5A5A5A5A5A5);
    u64 *q = take(&r, 640), *s = take(&r, 640);
    q[3] = q[79] = s[0] = 1;
    rt_region_give(&r, q, 640);
    CHECK(q[79] == 0xA5A5A5A5A5A5A5A5);
    r.cur = r.end;
    q = take(&r, 340);
    for (int i = 0; i < 42; i++) SAME(q[i], 0xA5A5A5A5A5A5A5A5);
    rt_region_free(&r);
    SAME(rt_debug(0), 1);
    SAME(rt_debug(0), 0);
    nothing_left("watched");
}

static Shared shared = {.region = {.total = 1}};
static Shared other = {.region = {.total = 1}};
static void only_lock(void *read) { if (read) rt_lock_read(&other); else rt_lock(&other); }

static int damage_what;
static void damage(void) {
    Region r = {0}, r2 = {0};
    u64 *p = take(&r, 64);
    switch (damage_what) {
    case 0: p[-3] = 1; rt_region_free(&r); break;                                // the stamp
    case 1: p[-3] = 1; rt_region_reset(&r); break;
    case 2: rt_region_free(&r); p[-3] ^= 8; take(&r2, 64); break;                // of a free chunk
    case 3: p[-3] ^= 63 ^ 64; rt_region_free(&r); rt_memory_limit(1 << 20); break;        // another size
    case 4: { Region copy = r; rt_region_free(&r); rt_region_free(&copy); break; }        // twice
    case 5: { u64 *q = take(&r, 1024); take(&r, 16); rt_region_give(&r, q, 1024); q[70] = 7; r.cur = r.end; take(&r, 400); break; }
    case 6: { u64 *q = take(&r, 1024); take(&r, 16); rt_region_give(&r, q, 1024); q[71] = 32; r.cur = r.end; take(&r, 400); break; }
    case 7: { u64 *q = take(&r, 1024); take(&r, 16); rt_region_give(&r, q, 1024); q[0] = 16; q[1] = 1; rt_region_reset(&r); break; }
    case 8: { u64 out[3]; rt_block_of(p, out); ((u64 *)out[0])[0] ^= 4; rt_region_free(&r); rt_memory_limit(1 << 20); break; }
    case 10: { Entry *e = rt_region_close(&r, closes, 1); rt_entry_end(e); rt_entry_end(e); break; }
    case 11: { Entry *e = rt_region_close(&r, closes, 1); rt_region_free(&r); rt_entry_close(e); break; }
    case 12: { Entry *e = rt_region_close(&r, closes, 1); rt_entry_end(e); rt_entry_move(e, &r); break; }
    case 13: { Entry *e = rt_region_close(&r, closes, 1); e->back = &e->next; rt_entry_end(e); break; }
    case 14: { Entry *e = rt_region_close(&r, closes, 1); rt_entry_end(e); e->stamp ^= 1; rt_region_close(&r, closes, 2); break; }
    case 15: { rt_region_close(&r, closes, 1)->stamp ^= 1; rt_region_free(&r); break; }
    case 21: take(&r2, 16); rt_region_hand(&r2, &r); break;
    case 16: rt_unlock(&shared); break;
    case 17: rt_unlock_read(&shared); break;
    case 18: rt_lock(&shared); rt_unlock_read(&shared); break;
    case 19: { Task t = {0}; rt_run(&t, only_lock, 0); break; }
    case 20: { Task t = {0}; rt_run(&t, only_lock, &t); break; }
    case 9: { char room[64] __attribute__((aligned(16))); Region c = {.first = (u64)room, .cur = (u64)room, .end = (u64)room + 64}; take(&c, 500); rt_region_join(&r, &c); break; }
    }
}

static void test_damaged(void) {
    char out[1000];
    for (damage_what = 0; damage_what < 22; damage_what++) {
        int status = in_child(damage, out, sizeof out);
        if (status != 1006 || strncmp(out, "fatal: ", 7)) { failures++; fprintf(stderr, "damage %d: status %d, %s\n", damage_what, status, out); }
    }
}

// ---- the word for the GPU, memory that goes back ------------------------------------------------------------------------------------

static int hook_calls;
static void hook(u64 word, void *block, u64 bytes) {
    CHECK(word == 4711 && bytes >= 5 << 20 && ((u64)block & 0xFFFFF) == 0);
    hook_calls++;
}

static void test_blocks(void) {
    rt_block_hook(hook);
    Region r = {0};
    char *p = rt_region_more(&r, 5 << 20, 16);
    u64 out[3];
    CHECK(rt_block_of(p + (5 << 20) - 1, out) == 1);
    *(u64 *)out[2] = 4711;
    // The GPU knows the block with its size: it must not grow where it is
    char *q = rt_region_grow(&r, p, 5 << 20, 9 << 20);
    CHECK(q != p);
    rt_region_free(&r);
    rt_memory_keep(0);
    SAME(hook_calls, 1);
    SAME(rt_memory(3), 0);
    rt_memory_limit(1ull << 40);
    SAME(rt_memory(0), 0);
    rt_memory_limit(0);
    rt_memory_keep(256 << 20);
    rt_block_hook(0);
    CHECK(rt_block_of(p, out) == 0);
}

// ---- shared values --------------------------------------------------------------------------------------------------------------------

static u64 shared_sum;

static void half(void *env) {
    rt_lock(&other);
    rt_lock(&shared);
    take(&shared.region, 100);
    if (env) rt_unlock(&shared);
    rt_panic("half", 4);
}

static void twice(void *env) { rt_lock(&shared); rt_lock(&shared); }
static void just_lock(void *env) { rt_lock(env); rt_unlock(env); }

static void *lock_thread(void *n) {
    Region mine = {0};
    take(&mine, 16);
    for (i64 i = 0; i < (i64)n; i++) {
        rt_lock(&shared);
        u64 *p = take(&shared.region, 48);
        p[0] = 1;
        shared_sum += p[0];
        if (i % 100 == 0) rt_region_reset(&shared.region);
        rt_unlock(&shared);
    }
    rt_region_free(&mine);
    return 0;
}

// ---- readers --------------------------------------------------------------------------------------------------------------

// A value of two numbers that are the same whenever nobody is changing it
static Shared table = {.region = {.total = 1}};
static i64 left_n, right_n;
static atomic_int readers_now, readers_most, table_wrong, marks;

static void reads_table(u64 *seed) {
    rt_lock_read(&table);
    int n = atomic_fetch_add(&readers_now, 1) + 1, most = atomic_load(&readers_most);
    while (n > most && !atomic_compare_exchange_weak(&readers_most, &most, n)) {}
    i64 left = left_n;
    if (dice(seed) % 400 == 0) usleep(60);          // now and then so long that the others go to sleep
    atomic_fetch_add(&table_wrong, left != right_n);
    atomic_fetch_sub(&readers_now, 1);
}

static void changes_table(u64 *seed) {
    atomic_fetch_add(&table_wrong, atomic_load(&readers_now) != 0);
    left_n++;
    if (dice(seed) % 400 == 0) usleep(60);
    right_n++;
    atomic_fetch_add(&table_wrong, atomic_load(&readers_now) != 0 || left_n != right_n);
}

static void *table_thread(void *seed_) {
    u64 seed = (u64)seed_;
    for (int i = 0; i < 6000; i++) {
        if (dice(&seed) % 100 < 80) { reads_table(&seed); rt_unlock_read(&table); }
        else { rt_lock(&table); changes_table(&seed); rt_unlock(&table); }
    }
    return 0;
}

// The same with tasks that fail while they are inside: a reader leaves nothing behind, a writer a mark that every other
// one runs into, until somebody makes a new value
static void table_task(void *env) {
    u64 *seed = env;
    if (dice(seed) % 100 < 50) { reads_table(seed); if (dice(seed) % 20 == 0) rt_panic("read", 4); rt_unlock_read(&table); }
    else { rt_lock(&table); changes_table(seed); if (dice(seed) % 20 == 0) { left_n = -1; rt_panic("changed", 7); } rt_unlock(&table); }
}

static void *failing_thread(void *seed_) {
    u64 seed = (u64)seed_;
    for (int i = 0; i < 4000; i++) {
        Task t = {0};
        if (!rt_run(&t, table_task, &seed) || t.trap.text_bytes == 4) continue;
        atomic_fetch_add(&marks, t.trap.text_bytes != 7);
        rt_lock_reset(&table);
        left_n = right_n = 0;
        rt_unlock(&table);
    }
    return 0;
}

// Nobody is kept outside for ever: one that wants to read among many that change, and the other way round
static atomic_int turns_stop;
static void *turns_thread(void *read) {
    while (!atomic_load(&turns_stop)) {
        if (read) { rt_lock_read(&table); spin(200); rt_unlock_read(&table); }
        else { rt_lock(&table); spin(200); rt_unlock(&table); }
    }
    return 0;
}

static void read_twice(void *env) { rt_lock_read(&table); rt_lock_read(&table); }
static void read_and_change(void *env) { rt_lock_read(&table); rt_lock(&table); }
static void change_and_read(void *env) { rt_lock(&table); rt_lock_read(&table); }
static Shared many_values[9];
static void read_many(void *env) { for (i64 i = 0; i < (i64)env; i++) rt_lock_read(&many_values[i]); }
static void read_in_order(void *env) {
    // Given back in another order than they were taken
    for (int i = 0; i < 8; i++) rt_lock_read(&many_values[i]);
    for (int i = 0; i < 8; i++) rt_unlock_read(&many_values[i * 3 % 8]);
}
static void read_and_fail_inside(void *env) {
    // A run frame gives back only what was locked under it
    rt_lock_read(&many_values[0]);
    SAME(kind_of(read_many, (void *)2), 16);
    SAME(many_values[0].lock, 1);
    SAME(many_values[1].lock, 0);
    rt_unlock_read(&many_values[0]);
}

static void test_readers(void) {
    enum { N = 10 };
    pthread_t th[N];
    for (u64 i = 0; i < N; i++) pthread_create(&th[i], 0, table_thread, (void *)(i * 0x9E3779B97F4A7C15 + 5));
    for (int i = 0; i < N; i++) pthread_join(th[i], 0);
    SAME(table_wrong, 0);
    SAME(table.lock, 0);
    CHECK(readers_most > 1);
    for (u64 i = 0; i < N; i++) pthread_create(&th[i], 0, failing_thread, (void *)(i * 0x9E3779B97F4A7C15 + 7));
    for (int i = 0; i < N; i++) pthread_join(th[i], 0);
    CHECK(table.lock == 0 || table.lock == MARKED);
    CHECK(marks > 0);
    rt_lock_reset(&table);
    rt_unlock(&table);
    for (int read = 0; read < 2; read++) {
        atomic_store(&turns_stop, 0);
        for (int i = 0; i < N; i++) pthread_create(&th[i], 0, turns_thread, (void *)(u64)read);
        for (int i = 0; i < 100; i++) {
            if (read) { rt_lock(&table); rt_unlock(&table); } else { rt_lock_read(&table); rt_unlock_read(&table); }
        }
        atomic_store(&turns_stop, 1);
        for (int i = 0; i < N; i++) pthread_join(th[i], 0);
        SAME(table.lock, 0);
    }
    char text[200];
    static void (*const twice_in[])(void *) = {read_twice, read_and_change, change_and_read};
    for (int i = 0; i < 3; i++) {
        SAME(kind_of(twice_in[i], 0), 16);
        text[rt_trap_text(&failed_task.trap, text, 199)] = 0;
        CHECK(strcmp(text, "error: this task holds the lock of the value already\n") == 0);
        SAME(table.lock, i < 2 ? 0 : MARKED);
    }
    rt_lock_reset(&table);
    rt_unlock(&table);
    SAME(kind_of(read_many, (void *)9), 16);
    text[rt_trap_text(&failed_task.trap, text, 199)] = 0;
    CHECK(strcmp(text, "error: this task reads too many locked values at the same time\n") == 0);
    SAME(kind_of(read_in_order, 0), 0);
    SAME(kind_of(read_and_fail_inside, 0), 0);
    for (int i = 0; i < 9; i++) SAME(many_values[i].lock, 0);
}

static void test_shared(void) {
    // The region belongs to the value, a task that fails does not take it along
    SAME(kind_of(half, (void *)1), 16);
    CHECK(shared.region.chunk != 0 && (shared.region.total & 1) && shared.lock == 0);
    CHECK(other.lock == MARKED && other.holder == 0);
    SAME(kind_of(just_lock, &shared), 0);
    SAME(kind_of(just_lock, &other), 16);
    char text[200];
    text[rt_trap_text(&failed_task.trap, text, 199)] = 0;
    CHECK(strcmp(text, "error: a task failed while it changed this value\n") == 0);
    SAME(kind_of(just_lock, &other), 16);
    rt_lock_reset(&other);
    rt_unlock(&other);
    SAME(kind_of(just_lock, &other), 0);
    // Both locked, both marked
    SAME(kind_of(half, 0), 16);
    CHECK(other.lock == MARKED && shared.lock == MARKED);
    rt_lock_reset(&other);
    rt_lock_reset(&shared);
    CHECK(shared.region.cur == shared.region.chunk + 32);
    rt_unlock(&other);                                          // not the newest one
    rt_unlock(&shared);
    SAME(kind_of(twice, 0), 16);
    text[rt_trap_text(&failed_task.trap, text, 199)] = 0;
    CHECK(strcmp(text, "error: this task holds the lock of the value already\n") == 0);
    rt_lock_reset(&shared);
    rt_unlock(&shared);
    // Join in both directions
    Region r = {0};
    char *p = take(&r, 100);
    strcpy(p, "abc");
    rt_lock(&shared);
    rt_region_join(&shared.region, &r);
    CHECK((shared.region.total & 1) && r.total == 0 && strcmp(p, "abc") == 0);
    rt_region_join(&r, &shared.region);
    CHECK(shared.region.total == 1 && (r.total & 1) == 0 && shared.region.chunk == 0);
    rt_region_join(&shared.region, &r);
    CHECK(shared.region.total == 4097 || shared.region.total == 4096 * 2 + 1);
    rt_unlock(&shared);
    rt_region_free(&r);
    enum { N = 10, ROUNDS = 30000 };
    pthread_t th[N];
    for (int i = 0; i < N; i++) pthread_create(&th[i], 0, lock_thread, (void *)ROUNDS);
    for (int i = 0; i < N; i++) pthread_join(th[i], 0);
    SAME(shared_sum, N * ROUNDS);
    rt_region_free(&shared.region);
    rt_region_free(&other.region);
    nothing_left("shared");
}

int main(void) {
    // Race the first initialization before the main thread has a record.
    test_entries_at_once(1);
    test_more();
    test_sizes();
    test_frame();
    test_reset();
    test_close();
    test_join();
    test_stand_in();
    test_entries();
    test_entries_at_once(1500);
    test_hand();
    test_give();
    test_give_doubt();
    test_replace();
    test_grow();
    test_registers();
    test_random();
    test_threads();
    test_million();
    test_limit();
    test_watched();
    test_damaged();
    test_blocks();
    test_shared();
    test_readers();
    // All blocks can go back to the system
    rt_memory_keep(0);
    rt_memory_limit(0);
    SAME(rt_memory(0), 0);
    // With every block released, probe both sides of the low directory
    // boundary and the final entries in the 47- and 48-bit address spaces.
    u64 out[3];
    const int bits[] = {38, 47, 48};
    for (int i = 0; i < 3; i++) {
        u64 edge = 1ull << bits[i];
        CHECK(rt_block_of((void *)(edge - 1), out) == 0);
        CHECK(rt_block_of((void *)edge, out) == 0);
    }
    return finish("region");
}
