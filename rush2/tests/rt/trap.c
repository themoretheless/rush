// Failed checks: records, messages, callers, faults of the machine, several images.
#include "rt.h"
#include <pthread.h>
#include <sys/mman.h>
#include <math.h>
#include <signal.h>

extern const char code_info[], code_sites[], code_stub[];
void code_main(void *), code_add(void *), code_places(void *), code_kinds(i64, i64, i64), code_start_down(void *);
void code_call(void *), code_more(void *), code_loop(void *), code_illegal(void);
i64 code_load(void *), code_at(i64, i64), code_probe(i64);

static char text[8192];

// The two parts are the same as in the whole message
static void parts_of(const Trap *t) {
    char part[1000];
    if (strncmp(text, "error: ", 7)) return;
    i64 n = rt_trap_message(t, part, sizeof part);
    CHECK(n > 0 && !memcmp(part, text + 7, (size_t)n) && text[7 + n] == '\n');
    const char *place = strstr(text + 7 + n, "\n  --> ");
    n = rt_trap_place(t, part, sizeof part);
    if (!place) { SAME(n, 0); return; }
    CHECK(n > 0 && !memcmp(part, place + 7, (size_t)n) && place[7 + n] == ':');
    CHECK(strcspn(place + 7 + n + 1, "0123456789") == 0 && strspn(place + 7 + n + 1, "0123456789") == strcspn(place + 7 + n + 1, " \n"));
    SAME(rt_trap_place(t, part, 3), 3);
    SAME(rt_trap_message(t, part, 0), 0);
}

static const char *text_of(const Trap *t) {
    memset(text, '#', sizeof text);
    i64 n = rt_trap_text(t, text, sizeof text - 1);
    CHECK(n > 0 && text[n - 1] == '\n' && text[n] == '#');
    text[n] = 0;
    parts_of(t);
    return text;
}

#define TEXT(t, want) do { const char *got_ = text_of(t); if (strcmp(got_, want)) { failures++; fprintf(stderr, "%s:%d: text is\n%s---- not\n%s----\n", __FILE__, __LINE__, got_, want); } } while (0)

static Task run(void (*fn)(void *), void *env, int kind) {
    static Task t;
    memset(&t, 0, 56);
    SAME(rt_run(&t, fn, env), 1);
    SAME(t.state, FAILED);
    SAME(t.trap.kind, kind);
    SAME(t.region.chunk, 0);
    return t;
}

// ---- checks -----------------------------------------------------------------------------------

static void test_shape(void) {
    i64 env[2] = {12, 10};
    Task t = run(code_main, env, 1);
    SAME(t.trap.left, 12);
    SAME(t.trap.right, 10);
    SAME(t.trap.depth, 2);
    TEXT(&t.trap,
         "error: index 12 is outside 0..10\n"
         "  --> prices.rush:14:9 in at\n"
         "   |  total += prices[i]\n"
         "   = i = 12, prices.len = 10\n"
         "  called from report at prices.rush:30:5\n"
         "  called from main at prices.rush:41:3\n");
    env[0] = 9;
    Task ok = {0};
    SAME(rt_run(&ok, code_main, env), 0);
    SAME(ok.state, FINISHED);
}

static void test_numbers(void) {
    i64 env[2] = {INT64_MAX, 1};
    Task t = run(code_add, env, 2);
    TEXT(&t.trap,
         "error: addition overflows: 9223372036854775807 + 1\n"
         "  --> prices.rush:15:11 in add\n"
         "   |  a + b\n"
         "   = a = 9223372036854775807, b = 1\n");
    env[0] = INT64_MIN;
    env[1] = -1;
    t = run(code_add, env, 2);
    TEXT(&t.trap,
         "error: addition overflows: -9223372036854775808 + -1\n"
         "  --> prices.rush:15:11 in add\n"
         "   |  a + b\n"
         "   = a = -9223372036854775808, b = -1\n");
}

static void places(void *k) { code_places(k); }

static void test_places(void) {
    static const char *line[] = {
        "-7 does not fit the target type", "a = -7, b = -0.125",
        "-5 does not fit the target type", "a = -5, b = -9",
        "-9223372036854775807 does not fit the target type", "a = -9223372036854775807, b = 42",
        "2.5 does not fit the target type", "a = 2.5",
        "1.0 does not fit the target type", "a = 1.0, b = -0.125",
        "0 does not fit the target type", "a = 0, b = 0",
    };
    for (i64 k = 0; k < 6; k++) {
        Task t = run(places, (void *)k, 6);
        char want[512];
        snprintf(want, sizeof want, "error: %s\n  --> lib/deep.rush:16:1 in places\n   |  x as i32\n   = %s\n", line[2 * k], line[2 * k + 1]);
        TEXT(&t.trap, want);
    }
}

static i64 kind_args[3];
static void kinds(void *env) { code_kinds(kind_args[0], kind_args[1], kind_args[2]); }

static void test_kinds(void) {
    static const char *line[] = {
        "index 3 is outside 0..2", "addition overflows: 3 + 2", "subtraction overflows: 3 - 2", "multiplication overflows: 3 * 2",
        "division by zero", "3 does not fit the target type", "assertion failed", "contract not met", "code marked as unreachable was reached",
        "slice bound 3 is outside 0..=2", "negation overflows: 3 has no positive counterpart", "shift count 3 is outside 0..2",
        "out of memory: 3 bytes were requested, the limit is 2", "stack overflow", "there is no value", "check failed",
    };
    for (int k = 0; k < 16; k++) {
        kind_args[0] = k; kind_args[1] = 3; kind_args[2] = 2;
        Task t = run(kinds, 0, k + 1);
        char want[256];
        snprintf(want, sizeof want, "error: %s\n  --> prices.rush:%d:2 in kinds\n", line[k], 101 + k);
        TEXT(&t.trap, want);
    }
    // Records without operands, as the GPU library and damaged tables may give them
    static const char *bare[] = {
        "index out of range", "addition overflows", "subtraction overflows", "multiplication overflows", "division by zero",
        "a number does not fit the target type", "assertion failed", "contract not met", "code marked as unreachable was reached",
        "slice bound out of range", "negation overflows", "shift count out of range", "out of memory", "stack overflow",
        "there is no value", "check failed", "illegal instruction",
    };
    for (int k = 0; k < 17; k++) {
        Trap t = {.kind = (u32)k + 1};
        char want[256];
        snprintf(want, sizeof want, "error: %s\n", bare[k]);
        TEXT(&t, want);
    }
    Trap odd = {.kind = 12345, .forms = 0x11, .left = 1, .right = 2};
    TEXT(&odd, "error: check failed\n");
    Trap half = {.kind = 1, .forms = 1, .left = 7};
    TEXT(&half, "error: index 7 is out of range\n");
}

static void test_floats(void) {
    static const struct { double x; const char *text; } list[] = {
        {0, "0.0"}, {-0.0, "-0.0"}, {3, "3.0"}, {0.1, "0.1"}, {1e20, "1e+20"}, {1e300, "1e+300"}, {5e-324, "4.94065645841247e-324"},
        {1.0 / 3, "0.3333333333333333"}, {2.0 / 3, "0.6666666666666666"}, {INFINITY, "inf"}, {-INFINITY, "-inf"}, {1.7976931348623157e308, "1.7976931348623157e+308"},
        {123456789012345680.0, "1.2345678901234568e+17"},
    };
    for (size_t i = 0; i < sizeof list / sizeof *list; i++) {
        Trap t = {.kind = 6, .forms = 2};
        memcpy(&t.left, &list[i].x, 8);
        const char *got = text_of(&t);
        char *end;
        double back = strtod(got + strlen("error: "), &end);
        CHECK(memcmp(&back, &list[i].x, 8) == 0 && strcmp(end, " does not fit the target type\n") == 0);
        if (strncmp(got + 7, list[i].text, strlen(list[i].text))) printf("  %s", got);
    }
    Trap t = {.kind = 6, .forms = 2};
    double nan = NAN;
    memcpy(&t.left, &nan, 8);
    TEXT(&t, "error: nan does not fit the target type\n");
}

// The buffer: every capacity gives the beginning of the text and nothing behind it
static void test_capacity(void) {
    i64 env[2] = {12, 10};
    Task t = run(code_main, env, 1);
    char full[512], part[512];
    i64 n = rt_trap_text(&t.trap, full, sizeof full);
    for (i64 room = 0; room <= n + 1; room++) {
        memset(part, '#', sizeof part);
        i64 k = rt_trap_text(&t.trap, part, room);
        SAME(k, room < n ? room : n);
        CHECK(memcmp(part, full, (size_t)k) == 0);
        for (size_t i = (size_t)k; i < sizeof part; i++) if (part[i] != '#') { CHECK(!"wrote behind the end"); break; }
    }
}

static void panic(void *p) { rt_panic(p, (i64)strlen(p)); }

static void test_panic(void) {
    Task t = run(panic, "the queue of orders is broken", 16);
    TEXT(&t.trap, "error: the queue of orders is broken\n");
    // The last character has two bytes, only one of them would fit: it is left out as a whole
    enum { FITS = sizeof ((Trap *)0)->text - 1 };
    char text[FITS + 10] = "";
    memset(text, 'x', FITS);
    memcpy(text + FITS, "\u00e4\u00e4", 4);
    t = run(panic, text, 16);
    SAME(t.trap.text_bytes, FITS);
    text[FITS] = 0;
    char want[FITS + 20];
    snprintf(want, sizeof want, "error: %s\n", text);
    TEXT(&t.trap, want);
    // The same for a message that does not fit into its buffer: "error: " and 3 bytes of a character of 2 + 2
    Trap u = {.kind = 16, .text_bytes = 4};
    memcpy(u.text, "\u00e4\u00e4", 4);
    char small[16];
    SAME(rt_trap_text(&u, small, 10), 9);
    SAME(rt_trap_text(&u, small, 11), 11);
    SAME(rt_trap_text(&u, small, 8), 7);
    SAME(rt_trap_text(&u, small, 0), 0);
    SAME(rt_trap_text(&u, small, -1), 0);
    SAME(rt_trap_text(&u, small, INT64_MIN), 0);
    // From compiled code: the place of the call
    void *call[4] = {rt_panic, "no price", (void *)8, 0};
    t = run(code_call, call, 16);
    TEXT(&t.trap, "error: no price\n  --> prices.rush:50:9 in call\n");
}

static void fail_site(void *site) { rt_fail(site, 700, 512); }

static void test_fail(void) {
    Task t = run(fail_site, (void *)code_sites, 1);
    SAME(t.trap.left, 700);
    // The place of the row is not shown without an address in the image; with one it is
    void *call[4] = {rt_fail, (void *)code_sites, (void *)700, (void *)512};
    t = run(code_call, call, 1);
    TEXT(&t.trap, "error: index 700 is outside 0..512\n  --> prices.rush:14:9\n   |  total += prices[i]\n   = i = 700, prices.len = 512\n");
    // A block without code: the row tells where it begins, the callers are those of the code
    static const struct {
        char magic[8]; u64 no_code[2]; u32 table[10], strings[2];   // traps, lines, functions, sites, files
        u32 site[8], files[2], n0, n1; char file[8]; u32 n2; char text[8]; u32 n3; char left[4]; u32 n4; char right[4];
    } own = {
        "RUSHINF1", {0, 0}, {0, 0, 0, 0, 0, 0, 1, 72, 2, 104}, {112, 44},
        {1, 1, 4, 13, 16, 28, 36, 72}, {0, 4}, 0, 7, "gpu.rsh", 8, "a[i] = 0", 1, "i", 1, "n"
    };
    call[1] = (void *)own.site;
    t = run(code_call, call, 1);
    TEXT(&t.trap, "error: index 700 is outside 0..512\n  --> gpu.rsh:4:13\n   |  a[i] = 0\n   = i = 700, n = 512\n");
}

// ---- nesting ---------------------------------------------------------------------------------------------

static void inner(void *env) {
    Task t = {0};
    SAME(rt_run(&t, code_main, env), 1);
    SAME(t.trap.kind, 1);
    ((i64 *)env)[1] = 77;
}

static void passes(void *env) {
    Task t = {0};
    if (rt_run(&t, code_main, env)) rt_trap_pass(&t.trap);
    CHECK(!"rt_trap_pass came back");
}

static void test_nested(void) {
    i64 env[2] = {12, 10};
    Task t = {0};
    SAME(rt_run(&t, inner, env), 0);
    SAME(env[1], 77);
    env[1] = 10;
    t = run(passes, env, 1);
    SAME(t.trap.left, 12);
    SAME(t.trap.depth, 2);
}

// The registers a function has to keep come back when code below it fails
static void test_registers(void) {
    i64 env[2] = {12, 10};
    Task t = {0};
    u64 args[4] = {(u64)&t, (u64)regs_spoil, (u64)env, 0};
    SAME(regs_check(rt_run, args, 0), 0);
    SAME(args[0], 1);
}

// ---- stack overflow and faults ----------------------------------------------------------------------------------

static const char *const overflow_text =
    "error: stack overflow\n"
    "  in down\n"
    "  called from down at lib/deep.rush:7:12 (24 times)\n"
    "  and %u more callers\n"
    "  called from down at lib/deep.rush:7:12 (7 times)\n"
    "  called from start at lib/deep.rush:3:1\n";

static void overflow(void) {
    Task t = run(code_start_down, 0, 14);
    CHECK(t.trap.depth > 1000);
    char want[512];
    snprintf(want, sizeof want, overflow_text, t.trap.depth - 32);
    TEXT(&t.trap, want);
}

static void *overflow_thread(void *unused) {
    for (int i = 0; i < 20; i++) overflow();
    return 0;
}

static void overflow_c(void *n) {
    volatile char room[256];
    memset((void *)room, 1, sizeof room);
    overflow_c((char *)n + room[7]);
    room[1] = 2;
}

static void overflow_c_child(void) {
    void *call[4] = {overflow_c, 0, 0, 0};
    Task t = {0};
    rt_run(&t, code_call, call);
}

static void test_overflow(void) {
    for (int i = 0; i < 20; i++) overflow();
    pthread_t th;
    CHECK(pthread_create(&th, 0, overflow_thread, 0) == 0);
    pthread_join(th, 0);
    char out[4096];
    // C code may hold a lock: the process ends, with a message
    SAME(in_child(overflow_c_child, out, sizeof out), 101);
    CHECK(strcmp(out, "error: stack overflow\n  --> prices.rush:50:9 in call\n") == 0);
}

// Every other fault ends the process with a message, also inside of a task
static void (*fault_fn)(void *);
static void *fault_env;
static void in_task(void *unused) { fault_fn(fault_env); }
static void fault_in_task(void) {
    Task t = {0};
    rt_out("output ", 7);
    rt_run(&t, in_task, 0);
}
static void fault_alone(void) { fault_fn(fault_env); }
static void c_fault(void *p) { *(volatile int *)p = 1; }
static void outside(void *env) { code_main(env); }

static void handler(int sig, siginfo_t *info, void *context) {
    static const char text[] = "former handler\n";
    write(2, text, sizeof text - 1);
    _exit(55);
}
// In a new process, because the handler has to be there before the runtime is used for the first time
static char *program;
static void with_handler(void) { execl(program, program, "handler", (char *)0); }
static int handler_main(void) {
    struct sigaction a = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO};
    sigaction(SIGSEGV, &a, 0);
    sigaction(SIGBUS, &a, 0);
    rt_image_add(code_info);
    fault_fn = (void (*)(void *))code_load;
    fault_in_task();
    return 1;
}

static void expect_fault(int line, void (*how)(void), void *fn, void *env, int status, const char *want) {
    char out[4096];
    fault_fn = (void (*)(void *))fn;
    fault_env = env;
    int got = in_child(how, out, sizeof out);
    if (got != status || strcmp(out, want)) {
        failures++;
        fprintf(stderr, "%s:%d: status %d, not %d\n%s---- not\n%s----\n", __FILE__, line, got, status, out, want);
    }
}
#define FAULT(how, fn, env, status, want) expect_fault(__LINE__, how, fn, env, status, want)

static void test_faults(void) {
    char want[500];
    FAULT(fault_in_task, code_load, (void *)0x1230, 1011, "error: memory fault at address 0x1230\n  in load\n");
    FAULT(fault_in_task, code_load, 0, 1011, "error: memory fault at address 0x0\n  in load\n");
    FAULT(fault_alone, code_load, 0, 1011, "error: memory fault at address 0x0\n  in load\n");
    FAULT(fault_in_task, code_illegal, 0, 1004, "error: illegal instruction\n  in illegal\n");
    char *page = mmap(0, 16384, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
    void *call[4] = {code_load, page + 8, 0, 0};
    snprintf(want, sizeof want, "error: memory fault at address %p\n  in load\n  called from call at prices.rush:50:9\n", (void *)(page + 8));
    FAULT(fault_in_task, code_call, call, NO_RIGHT, want);
    // C functions that compiled code calls
    char buffer[64];
    void *copy[4] = {memcpy, buffer, page, (void *)64};
    snprintf(want, sizeof want, "error: memory fault at address %p\n  --> prices.rush:50:9 in call\n", (void *)page);
    FAULT(fault_in_task, code_call, copy, NO_RIGHT, want);
    void *deeper[4] = {regs_c_fault, 0, 0, 0};
    FAULT(fault_in_task, code_call, deeper, 1011, "error: memory fault at address 0x0\n  --> prices.rush:50:9 in call\n");
    // A region that is none
    void *region[4] = {rt_region_more, page, (void *)16, (void *)16};
    snprintf(want, sizeof want, "error: memory fault at address %p\n  --> prices.rush:50:9 in call\n", (void *)(page + 40));
    FAULT(fault_in_task, code_call, region, NO_RIGHT, want);
    // Memory that was filled when it was given back
    char out[4096];
    fault_fn = (void (*)(void *))code_load;
    fault_env = (void *)0xA5A5A5A5A5A5A5A5;
    SAME(in_child(fault_in_task, out, sizeof out), 1011);
    CHECK(strstr(out, "(read from freed memory)\n  in load\n"));
    // Whoever handled faults before is asked; code that is not ours gets no message
    FAULT(with_handler, 0, 0, 55, "error: memory fault at address 0x0\n  in load\nformer handler\n");
    FAULT(fault_alone, c_fault, 0, 1011, "");
    munmap(page, 16384);
    // A failed check outside of every task ends the process
    i64 env[2] = {12, 10};
    FAULT(fault_alone, outside, env, 101, "error: index 12 is outside 0..10\n  --> prices.rush:14:9 in at\n   |  total += prices[i]\n   = i = 12, prices.len = 10\n"
          "  called from report at prices.rush:30:5\n  called from main at prices.rush:41:3\n");
}

// ---- memory ----------------------------------------------------------------------------------------------------------

static void test_memory(void) {
    Region r = {0};
    i64 env[2] = {(i64)&r, INT64_MAX - 64};
    Task t = run(code_more, env, 13);
    TEXT(&t.trap, "error: out of memory: 9223372036854775743 bytes were requested\n  --> prices.rush:60:13 in take\n  called from grow at prices.rush:61:5\n  called from more at lib/deep.rush:62:7\n");
    rt_memory_limit(1 << 20);
    env[1] = 2 << 20;
    t = run(code_more, env, 13);
    TEXT(&t.trap, "error: out of memory: 2097152 bytes were requested, the limit is 1048576\n  --> prices.rush:60:13 in take\n  called from grow at prices.rush:61:5\n  called from more at lib/deep.rush:62:7\n");
    rt_memory_limit(0);
}

// ---- images -------------------------------------------------------------------------------------------------------------

static void *copy_code(const char **block) {
    // The same code and tables once more at another place, as code made in memory
    i64 to_code = *(i64 *)(code_info + 8), bytes = *(i64 *)(code_info + 16);
    char *m = mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    memcpy(m, code_info + to_code, (size_t)bytes);
    static const u32 far[2] = {0x58000051, 0xD61F0220};     // ldr x17, #8 and br x17
    char *stub = m + (code_stub - (code_info + to_code));
    void *to = rt_symbol("rt_trapped", 10);
    memcpy(stub, far, 8);
    memcpy(stub + 8, &to, 8);
    memcpy(m + 32768, code_info, 8192);
    *(i64 *)(m + 32768 + 8) = -32768;
    CHECK(mprotect(m, 32768, PROT_READ | PROT_EXEC) == 0);
    *block = m + 32768;
    return m;
}

static void test_images(void) {
    enum { N = 200 };
    const char *block[N];
    char *code[N];
    for (int i = 0; i < N; i++) {
        code[i] = copy_code(&block[i]);
        CHECK(rt_image_add(block[i]) == 1);
    }
    // Reuse the first row with a different image while the rest stay live.
    // Both the first row and the last one must still be found by the handler.
    rt_image_remove(code_info);
    rt_image_remove(block[N - 1]);
    CHECK(rt_image_add(block[N - 1]) == 1);
    CHECK(rt_image_add(code_info) == 1);
    i64 at = (char *)code_at - (code_info + *(i64 *)(code_info + 8));
    for (int i = 0; i < N; i++) {
        i64 (*leaf)(i64, i64) = (i64 (*)(i64, i64))(code[i] + at);
        SAME(leaf(3, 4), 3);
        void *call[4] = {leaf, (void *)5, (void *)4, 0};
        Task t = run(code_call, call, 1);
        TEXT(&t.trap, "error: index 5 is outside 0..4\n  --> prices.rush:14:9 in at\n   |  total += prices[i]\n   = i = 5, prices.len = 4\n  called from call at prices.rush:50:9\n");
    }
    for (int i = 0; i < N; i += 2) rt_image_remove(block[i]);
    for (int i = 0; i < N; i++) {
        void *call[4] = {code[i] + at, (void *)5, (void *)4, 0};
        run(code_call, call, i % 2 ? 1 : 16);
    }
    for (int i = 1; i < N; i += 2) rt_image_remove(block[i]);
    for (int i = 0; i < N; i++) munmap(code[i], 65536);
    char junk[64] = "RUSHINF2";
    SAME(rt_image_add(junk), 0);
}

static void *add_and_remove(void *stop) {
    const char *block;
    void *code = copy_code(&block);
    while (!__atomic_load_n((int *)stop, __ATOMIC_ACQUIRE)) {
        rt_image_add(block);
        rt_image_remove(block);
    }
    munmap(code, 65536);
    return 0;
}

static void test_images_threads(void) {
    int stop = 0;
    pthread_t th[3];
    for (int i = 0; i < 3; i++) pthread_create(&th[i], 0, add_and_remove, &stop);
    i64 env[2] = {12, 10};
    for (int i = 0; i < 20000; i++) {
        Task t = {0};
        rt_run(&t, code_main, env);
        if (t.trap.kind != 1 || t.trap.depth != 2) { CHECK(!"lost an image"); break; }
    }
    __atomic_store_n(&stop, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < 3; i++) pthread_join(th[i], 0);
}

static void test_symbols(void) {
    CHECK(rt_symbol("rt_run", 6) == (void *)rt_run);
    CHECK(rt_symbol("rt_region_more", 14) == (void *)rt_region_more);
    CHECK(rt_symbol("rt_trapped", 10) != 0);
    CHECK(rt_symbol("rt_ru", 5) == 0);
    CHECK(rt_symbol("rt_run_", 7) == 0);
    CHECK(rt_symbol("rt_run\0", 7) == 0);
    CHECK(rt_symbol("", 0) == 0);
}

int main(int argc, char **argv) {
    if (argc > 1) return handler_main();
    program = argv[0];
    CHECK(rt_image_add(code_info) == 1);
    test_shape();
    test_numbers();
    test_places();
    test_kinds();
    test_floats();
    test_capacity();
    test_panic();
    test_fail();
    test_nested();
    test_registers();
    test_overflow();
    test_faults();
    test_memory();
    test_images();
    test_images_threads();
    test_symbols();
    SAME(rt_memory(2), 0);
    return finish("trap");
}
