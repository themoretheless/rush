// Beginning, end, output, input, time and questions to the system. Each case is a program of its own, started
// through rt_start the way the image writer does it (start_glue.S).
#include "rt.h"
#include <fcntl.h>
#include <signal.h>
#ifdef __linux__
#include <pty.h>
#else
#include <util.h>
#endif
#include <sys/ioctl.h>
#include <math.h>
#include <time.h>
#include <pthread.h>
#include <errno.h>

extern const char code_info[];
void code_main(void *), code_start_down(void *);
int start_glue(int argc, char **argv, char **envp, char **apple, const void *info, i64 (*entry)(void));

static const char *what;
static char *program;

static void put(const char *s) { rt_out(s, (i64)strlen(s)); }

static i64 entry(void) {
    if (!strcmp(what, "hello")) { put("hello\n"); return 0; }
    if (!strcmp(what, "status")) return 77;
    if (!strcmp(what, "wide")) return 0x1234567800000005;
    if (!strcmp(what, "args")) {
        for (i64 i = 0; i < rt_argc(); i++) { put(rt_argv(i)); put("|"); }
        CHECK(rt_argv(-1) == 0 && rt_argv(rt_argc()) == 0 && rt_argv(INT64_MAX) == 0);
        put(rt_env("RT_TEST_NAME") ? rt_env("RT_TEST_NAME") : "none");
        CHECK(rt_env("RT_TEST_NAME_2") == 0);
        return 0;
    }
    if (!strcmp(what, "fails")) { put("before "); i64 a[2] = {12, 10}; code_main(a); }
    if (!strcmp(what, "down")) code_start_down(0);
    if (!strcmp(what, "panic")) rt_panic("no more bread", 13);
    if (!strcmp(what, "numbers")) {
        rt_test_print(0); rt_test_print(-1); rt_test_print(INT64_MIN); rt_test_print(INT64_MAX); rt_test_print(10);
        rt_test_print_f64(1.5); rt_test_print_f64(-0.0); rt_test_print_f64(INFINITY);
        return 0;
    }
    if (!strcmp(what, "memory")) {
        u64 *p = rt_test_alloc(100000), sum = 0;
        for (int i = 0; i < 12500; i++) sum |= p[i];
        p[0] = 1;
        return sum == 0 ? 3 : 4;                    // its region is given back at the end
    }
    if (!strcmp(what, "echo")) {
        char b[7];
        put("? ");
        i64 n;
        while ((n = rt_in(b, 7)) > 0) rt_out(b, n);
        return n == 0 ? 0 : 1;
    }
    if (!strcmp(what, "big")) {
        static char line[1000];
        for (int i = 0; i < 1000; i++) line[i] = (char)('a' + i % 26);
        line[999] = '\n';
        for (int i = 0; i < 1000; i++) rt_out(line, 1 + i);
        static char huge[200000];
        memset(huge, 'z', sizeof huge);
        rt_out(huge, sizeof huge);
        put("end");
        return 0;
    }
    if (!strcmp(what, "slow")) { put("line 1\nrest"); usleep(50000); put(" of 2\n"); return 0; }
    if (!strcmp(what, "exit")) {                    // from a task on another thread, while others work
        static Task t[2] = {{.fn = (void (*)(void *))usleep, .env = (void *)100000}, {.fn = (void (*)(void *))rt_proc_exit, .env = (void *)7}};
        put("bye");
        rt_spawn(&t[0]);
        rt_spawn(&t[1]);
        rt_join(&t[1]);
    }
    if (!strcmp(what, "closed")) {                  // files get other numbers than 0 to 2, and writing to these is an error
        int fd = open(program, O_RDONLY), free_ones = 0;
        for (int i = 0; i < 3; i++) free_ones += fcntl(i, F_GETFD) < 0;
        return fd == 3 && free_ones == 0 && write(1, "x", 1) < 0 ? 21 : 22;
    }
    if (!strcmp(what, "unjoined")) {
        static Task t[4];
        for (int i = 0; i < 4; i++) { t[i].fn = (void (*)(void *))usleep; t[i].env = (void *)1000; rt_spawn(&t[i]); }
        return 6;
    }
    return 99;
}

// Runs this program again with one case -> status, text = what it wrote to standard output and error. closed = 1:
// without standard output, 2: without all three
static int run_case(const char *name, const char *input, char *text, size_t room, int closed) {
    int out[2], in[2];
    if (pipe(out) || pipe(in)) exit(2);
    pid_t pid = fork();
    if (pid == 0) {
        dup2(in[0], 0); dup2(out[1], 1); dup2(out[1], 2);
        close(in[0]); close(in[1]); close(out[0]); close(out[1]);
        if (closed) close(1);
        if (closed == 2) { close(0); close(2); }
        setenv("RT_TEST_NAME", "a value", 1);
        execl(program, program, name, "x y", (char *)0);
        _exit(98);
    }
    close(in[0]); close(out[1]);
    if (input) write(in[1], input, strlen(input));
    close(in[1]);
    size_t n = 0;
    ssize_t k;
    while ((k = read(out[0], text + n, room - 1 - n)) > 0) n += (size_t)k;
    text[n] = 0;
    close(out[0]);
    int status = 0;
    waitpid(pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1000 + WTERMSIG(status);
}

static void test_cases(void) {
    static char text[1 << 20], want[1000];
#define CASE(name, input, status, out) do { SAME(run_case(name, input, text, sizeof text, 0), status); \
        if (strcmp(text, out)) { failures++; fprintf(stderr, "%s: wrote\n%s\n", name, text); } } while (0)
    CASE("hello", 0, 0, "hello\n");
    CASE("status", 0, 77, "");
    CASE("wide", 0, 5, "");
    snprintf(want, sizeof want, "%s|args|x y|a value", program);
    CASE("args", 0, 0, want);
    CASE("fails", 0, 101, "before error: index 12 is outside 0..10\n  --> prices.rush:14:9 in at\n   |  total += prices[i]\n   = i = 12, prices.len = 10\n"
         "  called from report at prices.rush:30:5\n  called from main at prices.rush:41:3\n");
    SAME(run_case("down", 0, text, sizeof text, 0), 101);
    CHECK(strncmp(text, "error: stack overflow\n  in down\n", 32) == 0);
    CASE("panic", 0, 101, "error: no more bread\n");
    CASE("numbers", 0, 0, "0\n-1\n-9223372036854775808\n9223372036854775807\n10\n3ff8000000000000\n8000000000000000\n7ff0000000000000\n");
    CASE("memory", 0, 3, "");
    CASE("echo", "one two three\nfour", 0, "? one two three\nfour");
    CASE("unjoined", 0, 6, "");
    CASE("exit", 0, 7, "bye");
    SAME(run_case("big", 0, text, sizeof text, 0), 0);
    size_t at = 0;
    int bad = 0;
    for (int i = 0; i < 1000; i++) for (int k = 0; k <= i; k++) bad += text[at++] != (k == 999 ? '\n' : 'a' + k % 26);
    for (int i = 0; i < 200000; i++) bad += text[at++] != 'z';
    SAME(bad, 0);
    CHECK(strcmp(text + at, "end") == 0);
    // Output that cannot be written is not a success; other statuses stay
    SAME(run_case("hello", 0, text, sizeof text, 1), 1);
    CHECK(strstr(text, "error: standard output could not be written: ") == text);
    SAME(run_case("fails", 0, text, sizeof text, 1), 101);
    SAME(run_case("closed", 0, text, sizeof text, 2), 21);
}

// A person is watching: whole lines come at once
static void test_terminal(void) {
    int master;
    char text[200];
    pid_t pid = forkpty(&master, 0, 0, 0);
    if (pid == 0) { execl(program, program, "slow", (char *)0); _exit(98); }
    ssize_t n = read(master, text, sizeof text - 1);
    text[n > 0 ? n : 0] = 0;
    CHECK(strcmp(text, "line 1\r\nrest") == 0 || strcmp(text, "line 1\r\n") == 0);
    size_t have = strlen(text);
    while ((n = read(master, text + have, sizeof text - 1 - have)) > 0) have += (size_t)n;
    text[have] = 0;
    CHECK(strcmp(text, "line 1\r\nrest of 2\r\n") == 0);
    int status;
    waitpid(pid, &status, 0);
    SAME(status, 0);
}

// Output of several threads does not get mixed inside of one call, also when the reader is slow and the pipe
// does not wait
static void *writes(void *who) {
    char line[100];
    for (int i = 0; i < 2000; i++) {
        int n = snprintf(line, sizeof line, "thread %d line %d ....................................\n", (int)(i64)who, i);
        rt_out(line, n);
    }
    return 0;
}

static void test_threads(void) {
    int fd[2];
    if (pipe(fd)) exit(2);
    pid_t pid = fork();
    if (pid == 0) {
        dup2(fd[1], 1); close(fd[0]); close(fd[1]);
        fcntl(1, F_SETFL, O_NONBLOCK);
        pthread_t th[4];
        for (i64 i = 0; i < 4; i++) pthread_create(&th[i], 0, writes, (void *)i);
        for (int i = 0; i < 4; i++) pthread_join(th[i], 0);
        _exit((int)rt_flush());
    }
    close(fd[1]);
    FILE *f = fdopen(fd[0], "r");
    char line[200];
    int next[4] = {0}, bad = 0, who, i;
    while (fgets(line, sizeof line, f)) {
        if (sscanf(line, "thread %d line %d ....................................\n", &who, &i) != 2 || who < 0 || who > 3 || next[who] != i || strlen(line) < 50) { bad++; continue; }
        next[who]++;
    }
    fclose(f);
    SAME(bad, 0);
    for (int k = 0; k < 4; k++) SAME(next[k], 2000);
    int status;
    waitpid(pid, &status, 0);
    SAME(status, 0);
}

static void test_system(void) {
    i64 a = rt_now(), w = rt_wall(), c = rt_cycles();
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    CHECK(llabs(w - (ts.tv_sec * 1000000000ll + ts.tv_nsec)) < 1000000000);
    for (volatile int i = 0; i < 1000000; i++) {}
    CHECK(rt_now() > a && rt_now() - a < 1000000000);
    i64 used = rt_cycles() - c;
    CHECK(c == 0 || (used > 500000 && used < 100000000));
    unsigned char r[1000] = {0};
    rt_random(r, sizeof r);
    int zero = 0, tail = 0;
    for (int i = 0; i < 1000; i++) { zero += r[i] == 0; tail |= i > 990 ? r[i] : 0; }
    CHECK(zero < 40 && tail);
    memset(r, 7, sizeof r);
    rt_random(r + 1, 0);
    rt_random(r + 1, -5);
    CHECK(r[1] == 7);
    rt_random(r + 1, 1);
    CHECK(r[2] == 7 && r[0] == 7);
    u64 save;
    static sigset_t before, during, after;          // Linux has room for more signals than it writes
    pthread_sigmask(SIG_SETMASK, 0, &before);
    rt_signals_block(&save);
    pthread_sigmask(SIG_SETMASK, 0, &during);
    CHECK(sigismember(&during, SIGALRM) && sigismember(&during, SIGINT) && !sigismember(&during, SIGSEGV) && !sigismember(&during, SIGBUS) && !sigismember(&during, SIGILL));
    rt_signals_restore(&save);
    pthread_sigmask(SIG_SETMASK, 0, &after);
    CHECK(memcmp(&before, &after, sizeof before) == 0);
}

int main(int argc, char **argv, char **envp, char **apple) {
    program = argv[0];
    if (argc > 1) {
        what = argv[1];
        int status = start_glue(argc, argv, envp, apple, code_info, entry);
        return failures ? 97 : status;
    }
    signal(SIGPIPE, SIG_IGN);
    test_cases();
    test_terminal();
    test_threads();
    test_system();
    return finish("start");
}
