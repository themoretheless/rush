// Tests of runtime/arm64/{sys,sysnet,sysproc,door}.S from C. harness [group]
#include "sys.h"
#include <fcntl.h>
#include <dirent.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>

#ifdef __linux__
#include "linux.h"
#else
#include <util.h>
#define UNLINKED_DIRECTORY EPERM
#define SOCKET_PATH_MOST 104
#define TEMP "/private/tmp"
#define SH_FOUND 7
int renamex_np(const char *, const char *, unsigned);
#endif
extern char **environ;
static char place[1024];                // a directory for the tests, the working directory
static int base;                        // open on it

void sys_call_spoiled(void *fn) {
#define NAME(n) if (fn == (void *)n) fprintf(stderr, "registers changed by " #n "\n");
    ALL(NAME)
    failures++;
}

static i64 file(const char *name, const char *text) {
    int f = open(name, O_CREAT | O_WRONLY | O_TRUNC, 0644);
    write(f, text, strlen(text)); close(f);
    return 0;
}
static i64 name_open(int dir, const char *name, int how) { return C5(rt_name_open, dir, name, strlen(name), how, 0644); }
static i64 path_open(int dir, const char *path, int how) { return C4(rt_path_open, dir, path, strlen(path), how); }
static i64 any_open(const char *path, int how) { return C4(rt_any_open, path, strlen(path), how, 0644); }
static void drop(i64 fd) { if (fd > 2) SAME(C1(rt_fd_close, fd), 0); }
static i64 inode(i64 fd) { struct stat s; return fstat((int)fd, &s) ? -1 : (i64)s.st_ino; }
static int open_count(void) { int n = 0; for (int i = 0; i < 4096; i++) n += fcntl(i, F_GETFD) != -1; return n; }

// A region ends that has a stream with an error. how: nobody has asked for it, it was seen, the task has failed already
static int lose_how, lose_end; static Task lose_task;
static void lose(void *env) {
    Region *r = (Region *)&lose_task; (void)env;
    i64 f = name_open(base, "stream.bin", O_READ), s = C2(rt_stream_new, f, 100); drop(f);
    rt_region_close(r, rt_stream_close, s); C3(rt_stream_put, s, "abc", 3);
    if (lose_how == 1) SAME(C2(rt_stream_flush, s, 1), -EBADF);
    if (lose_how == 0) SAME(C2(rt_stream_flush, s, 0), -EBADF);         // nobody was told
    if (lose_how == 2) rt_panic("the first failure", 17);
    rt_region_free(r); lose_end = 1;
}

static void test_streams(void) {
    // Pieces of every size against a copy in memory
    static char want[3 << 20], got[3 << 20]; size_t n = 0; char piece[9000];
    i64 f = name_open(base, "stream.bin", O_WRITE | O_MAKE | O_CUT), s = C2(rt_stream_new, f, 4096); CHECK(s > 0); CHECK(C1(rt_stream_fd, s) > f); drop(f); f = C1(rt_stream_fd, s);
    for (int i = 0; i < 1500; i++) {
        size_t k = i % 37 == 0 ? 4096 + (size_t)i % 3 - 1 : i % 101 == 0 ? 8999 : (size_t)(i * 7) % 700;
        memset(piece, i, k); memcpy(want + n, piece, k); n += k;
        SAME(C3(rt_stream_put, s, piece, k), 0);
        if (i % 400 == 0) SAME(C2(rt_stream_flush, s, 1), 0);
    }
    SAME(C1(rt_stream_close, s), 0); SAME(C2(rt_fd_info, f, piece), -EBADF);
    f = name_open(base, "stream.bin", O_READ); size_t have = 0; i64 k; while ((k = C3(rt_fd_read, f, got + have, sizeof got - have)) > 0) have += (size_t)k;
    SAME(have, n); CHECK(!memcmp(got, want, n)); drop(f);
    // The first error stays
    f = name_open(base, "stream.bin", O_READ); s = C2(rt_stream_new, f, 100); drop(f);
    SAME(C3(rt_stream_put, s, "abc", 3), 0); SAME(C2(rt_stream_flush, s, 1), -EBADF); SAME(C3(rt_stream_put, s, "abc", 3), -EBADF); SAME(C1(rt_stream_close, s), -EBADF);
    f = name_open(base, "stream.bin", O_WRITE); s = C2(rt_stream_new, f, 0); drop(f); SAME(C3(rt_stream_put, s, "x", 1), 0); SAME(C3(rt_stream_put, s, "", 0), 0); SAME(C1(rt_stream_close, s), 0);
    SAME(C2(rt_stream_new, 1, -1), -EINVAL); SAME(C2(rt_stream_new, 9999, 10), -EBADF);
    // An error nobody has asked for ends the task when the owner of the stream goes away; one that was seen does not
    char said[4000]; int start = open_count();
    for (lose_how = 0; lose_how < 3; lose_how++) {
        lose_end = 0; memset(&lose_task, 0, sizeof lose_task); SAME(rt_run(&lose_task, lose, 0), lose_how != 1); SAME(lose_end, lose_how == 1);
        if (lose_how == 1) continue;
        k = rt_trap_text((char *)&lose_task + sys_task_trap, said, sizeof said - 1); CHECK(k > 0); said[k > 0 ? k : 0] = 0;
        CHECK(strstr(said, lose_how ? "the first failure" : "a file could not be written to its end: Bad file descriptor; `f.close()?` gives this as an error: /")); CHECK((strstr(said, "stream.bin") != 0) == (lose_how == 0));
    }
    SAME(open_count(), start);
    // A file in memory for as long as a region lives
    Region r = { 0 }; f = name_open(base, "stream.bin", O_READ);
    char *m = 0; SAME(C4(rt_file_map_into, &r, f, n, &m), 0); CHECK(m && !memcmp(m + 1, want + 1, n - 1)); drop(f);
    SAME(C4(rt_file_map_into, &r, 99999, 5, &m), -EBADF); rt_region_free(&r); SAME(msync(m, 16384, MS_ASYNC), -1);
}

static void bound_seen(void *env) {
    u64 p[2]; (void)env;
    SAME(C3(rt_bound, 0, 0, p), 1); CHECK(p[1] == 11 && !memcmp((char *)p[0], "fs.read:in/", 11));
    SAME(C3(rt_bound, 0, 1, p), 0); SAME(C3(rt_bound, 1, 1, p), 1); CHECK(p[1] == 3 && !memcmp((char *)p[0], "net", 3));
    SAME(C3(rt_bound, 1, 2, p), 0); SAME(C3(rt_bound, 2, 0, p), -1);
}

static void test_bounds(void) {
    u64 p[2]; SAME(C3(rt_bound, 0, 0, p), -1);
    u64 outer[6] = { 0, 2, (u64)"fs.read:./", 10, (u64)"net", 3 }, inner[4] = { 0, 1, (u64)"fs.read:in/", 11 };
    rt_uses_begin(outer); SAME(C3(rt_bound, 0, 0, p), 1); SAME(p[1], 10); rt_uses_begin(inner);
    bound_seen(0);
    // A task begins with the bounds of the code that started it
    static Task t; memset(&t, 0, sizeof t); t.fn = bound_seen; rt_spawn(&t); rt_join(&t);
    rt_uses_end(inner); SAME(C3(rt_bound, 1, 0, p), -1); rt_uses_end(outer); SAME(C3(rt_bound, 0, 0, p), -1);
}

static volatile int alarms;
static void on_alarm(int s) { (void)s; alarms++; }
static void alarm_every(int us) {
    struct sigaction a = { .sa_handler = on_alarm };        // without SA_RESTART
    sigaction(SIGALRM, &a, 0);
    struct itimerval t = { { 0, us }, { 0, us } };
    setitimer(ITIMER_REAL, &t, 0);
}

// ---- descriptors --------------------------------------------------------------------------------
static void test_fds(void) {
    i64 f = name_open(base, "a.txt", O_WRITE | O_MAKE | O_CUT);
    CHECK(f > 2);
    CHECK(fcntl((int)f, F_GETFD) & FD_CLOEXEC);
    SAME(C3(rt_fd_write, f, "hello world", 11), 11);
    SAME(C3(rt_fd_write, f, "", 0), 0);
    SAME(C4(rt_fd_write_at, f, "W", 1, 6), 1);
    SAME(C4(rt_fd_write_at, f, "W", 1, -1), -EINVAL);
    { i64 e = C4(rt_fd_write_at, f, "WW", 2, INT64_MAX); CHECK(e == -EFBIG || e == -EINVAL); }
    SAME(C3(rt_fd_read, f, place, 1), -EBADF);
    SAME(C3(rt_fd_seek, f, 0, 1), 11);
    SAME(C3(rt_fd_seek, f, -1, 0), -EINVAL);
    SAME(C3(rt_fd_seek, f, 0, 3), -EINVAL);
    SAME(C2(rt_fd_sync, f, 0), 0);
    SAME(C2(rt_fd_sync, f, 1), 0);
    SAME(C2(rt_fd_mode, f, 0600), 0);
    drop(f);
    SAME(C1(rt_fd_close, f), -EBADF);
    char b[4096];
    f = name_open(base, "a.txt", O_READ);
    SAME(C3(rt_fd_read, f, b, 100), 11);
    CHECK(!memcmp(b, "hello World", 11));
    SAME(C3(rt_fd_read, f, b, 100), 0);
    SAME(C4(rt_fd_read_at, f, b, 5, 6), 5);
    CHECK(!memcmp(b, "World", 5));
    SAME(C4(rt_fd_read_at, f, b, 5, 11), 0);
    SAME(C2(rt_fd_cut, f, 3), -EINVAL);
    Info i;
    SAME(C2(rt_fd_info, f, &i), 0);
    struct stat s; fstat((int)f, &s);
    SAME(i.kind, K_FILE); SAME(i.size, 11); SAME(i.mode, 0600); SAME(i.links, 1); SAME(i.id, s.st_ino); SAME(i.device, s.st_dev);
    SAME(i.modified, s.st_mtimespec.tv_sec * 1000000000ll + s.st_mtimespec.tv_nsec);
#ifdef __APPLE__
    SAME(i.created, s.st_birthtimespec.tv_sec * 1000000000ll + s.st_birthtimespec.tv_nsec);
#else
    CHECK(i.created > 0 && i.created <= i.changed);
#endif
    SAME(i.user, getuid()); SAME(i.allocated, s.st_blocks * 512);
    i64 n = C3(rt_fd_path, f, b, sizeof b);
    char want[2048]; snprintf(want, sizeof want, "%s/a.txt", place);
    SAME(n, strlen(want)); CHECK(!memcmp(b, want, (size_t)n));
    SAME(C3(rt_fd_path, f, b, n - 1), -ERANGE);
    SAME(C3(rt_fd_path, f, b, n), n);
    drop(f);
    SAME(C2(rt_fd_info, 987654, &i), -EBADF);
    f = name_open(base, "a.txt", O_READ | O_WRITE);
    SAME(C2(rt_fd_cut, f, 5), 0);
    SAME(C3(rt_fd_seek, f, 0, 2), 5);
    SAME(C2(rt_fd_cut, f, -1), -EINVAL);
    drop(f);
    f = name_open(base, "a.txt", O_WRITE | O_END);
    SAME(C3(rt_fd_write, f, "!!", 2), 2);
    drop(f);
    f = name_open(base, "a.txt", O_READ);
    SAME(C3(rt_fd_read, f, b, 100), 7);
    CHECK(!memcmp(b, "hello!!", 7));
    drop(f);
    // Wishes that contradict themselves
    SAME(name_open(base, "a.txt", O_READ | O_CUT), -EINVAL);
    SAME(name_open(base, "a.txt", O_READ | O_MAKE), -EINVAL);
    SAME(name_open(base, "a.txt", 0), -EINVAL);
    SAME(name_open(base, "a.txt", O_WRITE | O_NEW), -EEXIST);
    // Descriptors 0 to 2 are never given away
    int keep = dup(0); close(0);
    f = name_open(base, "a.txt", O_READ);
    CHECK(f > 2); drop(f);
    i64 p[2];
    SAME(C1(rt_pipe, p), 0); CHECK(p[0] > 2 && p[1] > 2); drop(p[0]); drop(p[1]);
    dup2(keep, 0); close(keep);
    CHECK(C1(rt_fd_limit, 4096) >= 256);
    SAME(C1(rt_fd_is_term, base), 0);
}

static void *feeder(void *a) {
    int fd = (int)(i64)a;
    sigset_t all; sigfillset(&all); pthread_sigmask(SIG_BLOCK, &all, 0);
    for (int i = 0; i < 20; i++) { usleep(5000); write(fd, "x", 1); }
    close(fd);
    return 0;
}
static void *eater(void *a) {
    int fd = (int)(i64)a; char b[70000]; i64 sum = 0, n;
    sigset_t all; sigfillset(&all); pthread_sigmask(SIG_BLOCK, &all, 0);
    while (usleep(300), (n = read(fd, b, 50000)) > 0) sum += n;
    return (void *)sum;
}
static void test_interrupted(void) {
    i64 p[2]; char b[100]; pthread_t t;
    SAME(C1(rt_pipe, p), 0);
    pthread_create(&t, 0, feeder, (void *)p[1]);
    alarm_every(700);
    int got = 0; i64 n;
    while ((n = C3(rt_fd_read, p[0], b, sizeof b)) > 0) got += (int)n;
    SAME(n, 0); SAME(got, 20); CHECK(alarms > 20);
    pthread_join(t, 0); drop(p[0]);
    // The same for a reader with a time limit, and for a writer of two pieces
    SAME(C1(rt_pipe, p), 0); SAME(C1(rt_fd_adopt, p[0]), 0);
    pthread_create(&t, 0, feeder, (void *)p[1]);
    got = 0; alarms = 0;
    while ((n = C4(rt_io_read, p[0], b, sizeof b, FOREVER)) > 0) got += (int)n;
    SAME(n, 0); SAME(got, 20); CHECK(alarms > 20);
    pthread_join(t, 0); drop(p[0]);
    SAME(C1(rt_pipe, p), 0); SAME(C1(rt_fd_adopt, p[1]), 0);
    pthread_create(&t, 0, eater, (void *)p[0]);
    size_t big = 3 << 20; char *m = malloc(big); memset(m, 7, big);
    SAME(C6(rt_io_write2, p[1], m, 100001, m, big, FOREVER), 100001 + big);
    SAME(C4(rt_io_write, p[1], m, big, FOREVER), big);
    drop(p[1]);
    void *sum; pthread_join(t, &sum);
    SAME((i64)sum, 100001 + 2 * big); drop(p[0]);
    setitimer(ITIMER_REAL, &(struct itimerval){0}, 0);
    // Nobody reads any more: an error, no signal
    SAME(C1(rt_pipe, p), 0); drop(p[0]);
    SAME(C3(rt_fd_write, p[1], "x", 1), -EPIPE);
    SAME(C4(rt_io_write, p[1], "x", 1, FOREVER), -EPIPE);
    drop(p[1]); free(m);
}

// ---- names and directories -----------------------------------------------------------------------
static void test_names(void) {
    file("plain.txt", "plain");
    symlink("plain.txt", "link.txt"); symlink("/etc/hosts", "far.txt"); symlink(".", "loop"); symlink("nowhere", "dangling");
    mkfifo("fifo", 0600); mkdir("sub", 0755);
    link("plain.txt", "second.txt");
    SAME(name_open(base, "link.txt", O_READ), -ELOOP);
    SAME(name_open(base, "far.txt", O_READ), -ELOOP);
    SAME(name_open(base, "dangling", O_WRITE | O_MAKE), -ELOOP);
    SAME(name_open(base, "loop", O_READ | O_DIR), -ENOTDIR);
    SAME(name_open(base, "fifo", O_READ), -E_KIND);
    SAME(name_open(base, "fifo", O_READ | O_WRITE), -E_KIND);
    SAME(name_open(base, "plain.txt", O_WRITE), -E_NAMES);
    i64 f = name_open(base, "plain.txt", O_READ); CHECK(f > 2); drop(f);
    f = name_open(base, "plain.txt", O_WRITE | O_ANY); CHECK(f > 2); drop(f);
    unlink("second.txt");
    f = name_open(base, "plain.txt", O_WRITE); CHECK(f > 2); drop(f);
    f = name_open(base, "sub", O_READ); CHECK(f > 2); drop(f);
    SAME(name_open(base, "sub", O_WRITE), -EISDIR);
    SAME(name_open(base, "missing", O_READ), -ENOENT);
    const char *bad[] = { "", ".", "..", "a/b", "/", "sub/", "/etc/hosts" };
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        SAME(name_open(base, bad[i], O_READ), -EINVAL);
        Info n; SAME(C4(rt_name_info, base, bad[i], strlen(bad[i]), &n), -EINVAL);
        SAME(C4(rt_name_remove, base, bad[i], strlen(bad[i]), 0), -EINVAL);
        SAME(C4(rt_name_make, base, bad[i], strlen(bad[i]), 0755), -EINVAL);
        SAME(C7(rt_name_rename, base, "plain.txt", 9, base, bad[i], strlen(bad[i]), 0), -EINVAL);
        SAME(C7(rt_name_rename, base, bad[i], strlen(bad[i]), base, "x", 1, 0), -EINVAL);
        SAME(C4(rt_name_clone, 0, base, bad[i], strlen(bad[i])), -EINVAL);
        SAME(C5(rt_link_read, base, bad[i], strlen(bad[i]), place, 0), -EINVAL);
    }
    SAME(C5(rt_name_open, base, "plain.txt\0.png", 14, O_READ, 0), -EINVAL);
    SAME(C5(rt_name_open, base, "plain.txt", -1, O_READ, 0), -ENAMETOOLONG);
    char longest[300]; memset(longest, 'n', 300);
    f = C5(rt_name_open, base, longest, 255, O_WRITE | O_NEW, 0600); CHECK(f > 2); drop(f);
    SAME(C5(rt_name_open, base, longest, 256, O_WRITE | O_NEW, 0600), -ENAMETOOLONG);
    SAME(C4(rt_name_remove, base, longest, 255, 0), 0);
    // Permission bits: only those, whatever else is in the number
    f = C5(rt_name_open, base, "bits", 4, O_WRITE | O_NEW, 0xffffffffffff0000ull | 0640); CHECK(f > 2);
    Info i; SAME(C2(rt_fd_info, f, &i), 0); SAME(i.mode, 0640); drop(f);
    SAME(C4(rt_name_info, base, "link.txt", 8, &i), 0); SAME(i.kind, K_LINK);
    SAME(C4(rt_name_info, base, "fifo", 4, &i), 0); SAME(i.kind, K_PIPE);
    SAME(C4(rt_name_info, base, "sub", 3, &i), 0); SAME(i.kind, K_DIR);
    char b[2000];
    SAME(C5(rt_link_read, base, "far.txt", 7, b, sizeof b), 10); CHECK(!memcmp(b, "/etc/hosts", 10));
    SAME(C5(rt_link_read, base, "plain.txt", 9, b, sizeof b), -EINVAL);
    SAME(C4(rt_name_make, base, "sub", 3, 0755), -EEXIST);
    SAME(C4(rt_name_make, base, "new", 3, 0700), 0);
    SAME(C4(rt_name_remove, base, "new", 3, 0), -UNLINKED_DIRECTORY);
    SAME(C7(rt_name_rename, base, "plain.txt", 9, base, "sub", 3, 0), -EISDIR);
    SAME(C7(rt_name_rename, base, "plain.txt", 9, base, "bits", 4, 1), -EEXIST);
    SAME(C7(rt_name_rename, base, "plain.txt", 9, base, "bits", 4, 0), 0);
    SAME(C4(rt_name_info, base, "plain.txt", 9, &i), -ENOENT);
    f = name_open(base, "bits", O_READ);
    i64 cloned = C4(rt_name_clone, f, base, "copy", 4);     // most volumes of Linux cannot do it; then nothing is left of the attempt
    if (cloned == -ENOTSUP) SAME(C4(rt_name_info, base, "copy", 4, &i), -ENOENT);
    else { SAME(cloned, 0); SAME(C4(rt_name_clone, f, base, "copy", 4), -EEXIST); }
    drop(f);
    SAME(C4(rt_name_remove, base, "new", 3, 1), 0);
    SAME(C4(rt_name_remove, base, "dangling", 8, 0), 0);
    // A listing against that of the C library, with names of every length and many bytes
    mkdir("many", 0755); int many = open("many", O_RDONLY);
    i64 sum = 0; int made = 0; (void)sum;
    for (int k = 0; k < 3000; k++) {
        char n[256]; int l = 1 + k % 250; memset(n, 'a' + k % 26, 256); snprintf(n + (l > 6 ? l - 6 : 0), 8, "%d", k); n[l > 6 ? 250 : 7] = 0;
        if (k % 7 == 0) { mkdirat(many, n, 0755); } else { int q = openat(many, n, O_CREAT | O_WRONLY, 0600); if (k % 5 == 0) ftruncate(q, k); close(q); }
        made++;
    }
    symlinkat("x", many, "\xd0\xb6-link"); made++;
    for (int cap = 8192; cap <= 1 << 18; cap *= 32) {
        char *area = malloc((size_t)cap + 64); memset(area, 0x55, (size_t)cap + 64);
        int d = openat(many, ".", O_RDONLY); int seen = 0, dirs = 0, links = 0; i64 n; sum = 0;
        while ((n = C3(rt_dir_read, d, area, cap)) > 0) {
            char *p = area;
            for (i64 k = 0; k < n; k++) {
                Entry *e = (Entry *)p; struct stat s; char name[300];
                CHECK((char *)e + 40 + e->bytes <= area + cap);
                memcpy(name, e->name, (size_t)e->bytes); name[e->bytes] = 0;
                if (fstatat(many, name, &s, AT_SYMLINK_NOFOLLOW)) { failures++; perror(name); break; }
                if ((i64)s.st_ino != e->id || (e->kind == K_FILE && s.st_size != e->size) || s.st_mtimespec.tv_sec != e->modified / 1000000000) failures++;
                if (S_ISDIR(s.st_mode) != (e->kind == K_DIR)) failures++;
                seen++; dirs += e->kind == K_DIR; links += e->kind == K_LINK; if (e->kind == K_FILE) sum += e->size;
                p += (40 + e->bytes + 7) & ~7;
            }
        }
        SAME(n, 0); SAME(seen, made); SAME(links, 1); CHECK(dirs > 400);
        for (int k = 0; k < 64; k++) if (area[cap + k] != 0x55) { failures++; break; }
        close(d); free(area);
    }
    close(many);
    SAME(C3(rt_dir_read, base, b, 100), -EINVAL);
    f = name_open(base, "bits", O_READ); char big[8192];
    SAME(C3(rt_dir_read, f, big, sizeof big), -ENOTDIR); drop(f);
}

static void test_map(void) {
    char *m; char b[8];
    file("map.bin", "0123456789");
    i64 f = name_open(base, "map.bin", O_READ | O_WRITE);
    m = (char *)C4(rt_file_map, f, 0, 10, 0); CHECK((i64)m > 0); CHECK(!memcmp(m, "0123456789", 10)); SAME(C2(rt_file_unmap, m, 10), 0);
    m = (char *)C4(rt_file_map, f, 0, 10, 1); m[0] = 'X'; SAME(C2(rt_file_unmap, m, 10), 0);
    SAME(C4(rt_fd_read_at, f, b, 1, 0), 1); SAME(b[0], '0');
    m = (char *)C4(rt_file_map, f, 0, 10, 2); m[0] = 'Y'; SAME(C3(rt_file_advise, m, 10, 1), 0); SAME(C2(rt_file_unmap, m, 10), 0);
    SAME(C4(rt_fd_read_at, f, b, 1, 0), 1); SAME(b[0], 'Y');
    SAME(C4(rt_file_map, f, 0, 0, 0), -EINVAL);
    SAME(C4(rt_file_map, f, 0, 10, 3), -EINVAL);
    SAME(C3(rt_file_advise, m, 10, 9), -EINVAL);
    // A clone keeps the content whatever happens to the file, and has no name
    i64 c = C1(rt_file_clone, f);
    if (c == -ENOTSUP) { printf("  this volume cannot share the content of files\n"); drop(f); return; }
    CHECK(c > 2);
    m = (char *)C4(rt_file_map, c, 0, 10, 1);
    SAME(C4(rt_fd_write_at, f, "ZZZZ", 4, 0), 4); SAME(C2(rt_fd_cut, f, 0), 0);
    CHECK(!memcmp(m, "Y123456789", 10));
    struct stat s; fstat((int)c, &s); SAME(s.st_nlink, 0); SAME(s.st_size, 10);
    drop(c); drop(f); munmap(m, 10);
    SAME(C1(rt_file_clone, base), -E_KIND); SAME(C4(rt_name_clone, base, base, "tree", 4), -E_KIND);
}

// ---- paths below a directory --------------------------------------------------------------------------
static volatile int racing;
static void *swapper(void *a) {
    (void)a;
    while (racing) { renamex_np("jail/data", "jail/evil", 2); renamex_np("jail/data", "jail/evil", 2); }
    return 0;
}
static void *mover(void *a) {
    (void)a;
    while (racing) { rename("jail/deep/er", "outside/er"); rename("outside/er", "jail/deep/er"); }
    return 0;
}
static void test_paths(void) {
    mkdir("jail", 0755); mkdir("jail/data", 0755); mkdir("jail/deep", 0755); mkdir("jail/deep/er", 0755); mkdir("outside", 0755);
    file("jail/data/f.txt", "inside"); file("outside/f.txt", "secret"); file("jail/deep/er/f.txt", "deeper"); file("jail/top.txt", "top");
    symlink("../../outside/f.txt", "jail/data/out.txt"); symlink("../top.txt", "jail/data/up.txt"); symlink("../outside", "jail/evil");
    char abs[2048]; snprintf(abs, sizeof abs, "%s/jail/top.txt", place); symlink(abs, "jail/data/abs.txt");
    symlink("data", "jail/same"); mkfifo("jail/fifo", 0600); symlink("self", "jail/self");
    int j = open("jail", O_RDONLY), secret = open("outside/f.txt", O_RDONLY);
    i64 hidden = inode(secret), f;
    const char *good[] = { "data/f.txt", "data/up.txt", "same/f.txt", "./data//f.txt", "data/../top.txt", "deep/er/f.txt", "data", "." };
    for (size_t i = 0; i < sizeof good / sizeof *good; i++) { f = path_open(j, good[i], O_READ); CHECK(f > 2); CHECK(inode(f) != hidden); drop(f); }
    const char *evil[] = { "data/out.txt", "../outside/f.txt", "data/../../outside/f.txt", "evil/f.txt", "evil", "data/abs.txt", "..", "/etc/hosts", "same/../../outside/f.txt", "deep/er/../../../outside/f.txt" };
    for (size_t i = 0; i < sizeof evil / sizeof *evil; i++) {
        SAME(path_open(j, evil[i], O_READ), -ENOTCAPABLE);
        SAME(path_open(j, evil[i], O_WRITE), -ENOTCAPABLE);
    }
    SAME(path_open(j, "fifo", O_READ), -E_KIND);
    SAME(path_open(j, "self", O_READ), -ELOOP);
    SAME(path_open(j, "", O_READ), -EINVAL);
    SAME(path_open(j, "none/f.txt", O_READ), -ENOENT);
    SAME(path_open(j, "top.txt/f.txt", O_READ), -ENOTDIR);
    SAME(path_open(j, "new.txt", O_WRITE | O_MAKE), -EINVAL);
    SAME(path_open(j, "top.txt", O_WRITE | O_CUT), -EINVAL);
    SAME(C4(rt_path_open, j, "top.txt\0/../../outside/f.txt", 26, O_READ), -EINVAL);
    char longest[1100]; for (int i = 0; i < 1100; i++) longest[i] = i % 2 ? '/' : '.';
    f = C4(rt_path_open, j, longest, 1023, O_READ); CHECK(f > 2); drop(f);
    SAME(C4(rt_path_open, j, longest, 1024, O_READ), -ENAMETOOLONG);
    SAME(C4(rt_path_open, j, longest, 1ull << 63, O_READ), -ENAMETOOLONG);
    // Without a directory: from the root, and no link at all
    snprintf(abs, sizeof abs, "%s/jail/data/f.txt", place);
    f = path_open(-1, abs, O_READ); CHECK(f > 2); drop(f);
    snprintf(abs, sizeof abs, "%s/jail/same/f.txt", place);
    SAME(path_open(-1, abs, O_READ), -ELOOP);
    SAME(path_open(-1, "jail/top.txt", O_READ), -EINVAL);
    // Others change the directory while we look: what was opened is never outside
    pthread_t t, u; racing = 1;
    pthread_create(&t, 0, swapper, 0); pthread_create(&u, 0, mover, 0);
    int in = 0, refused = 0, missing = 0;
    for (int i = 0; i < 60000; i++) {
        f = path_open(j, i % 3 ? "data/f.txt" : i % 2 ? "deep/er/../../data/f.txt" : "deep/er/f.txt", O_READ);
        if (f >= 0) { in++; if (inode(f) == hidden) { failures++; fprintf(stderr, "a race led outside\n"); break; } close((int)f); }
        else if (f == -ENOTCAPABLE) refused++;
        else if (f == -ENOENT) missing++;
        else { SAME(f, 0); break; }
    }
    racing = 0; pthread_join(t, 0); pthread_join(u, 0);
    printf("  races: %d opened inside, %d refused, %d missing, 0 outside\n", in, refused, missing);
    CHECK(in > 1000 && refused > 100);
    close(j); close(secret);
    // As every other program does it
    f = any_open("jail/data/out.txt", O_READ); CHECK(f > 2); SAME(inode(f), hidden); drop(f);
    f = any_open("/dev/null", O_WRITE); CHECK(f > 2); drop(f);
    f = any_open("jail/made.txt", O_WRITE | O_MAKE); CHECK(f > 2); drop(f);
    Info i;
    SAME(C4(rt_any_info, "jail/data/up.txt", 16, &i, 1), 0); SAME(i.kind, K_FILE);
    SAME(C4(rt_any_info, "jail/data/up.txt", 16, &i, 0), 0); SAME(i.kind, K_LINK);
    SAME(C4(rt_any_info, "/dev/null", 9, &i, 0), 0); SAME(i.kind, K_DEVICE);
    char r[2048], want[2048]; i64 n;
    n = C2(rt_here, r, sizeof r); SAME(n, strlen(place)); CHECK(!memcmp(r, place, (size_t)n));
    struct { const char *from, *to; } real[] = { { "/tmp", TEMP }, { "/", "/" }, { "/no/such/place", "/no/such/place" }, { "/tmp/no-such/x/", TEMP "/no-such/x/" }
#ifdef __APPLE__
        , { "/TMP", TEMP }
#endif
    };
    for (size_t k = 0; k < sizeof real / sizeof *real; k++) { n = C4(rt_real_path, real[k].from, strlen(real[k].from), r, sizeof r); SAME(n, strlen(real[k].to)); if (n > 0) CHECK(!memcmp(r, real[k].to, (size_t)n)); }
    snprintf(abs, sizeof abs, "%s/jail/evil/later/on", place); snprintf(want, sizeof want, "%s/outside/later/on", place);
    n = C4(rt_real_path, abs, strlen(abs), r, sizeof r); SAME(n, strlen(want)); if (n > 0) CHECK(!memcmp(r, want, (size_t)n));
    SAME(C4(rt_real_path, "relative", 8, r, sizeof r), -EINVAL);
    memset(longest, 'x', 1100); for (int k = 0; k < 1100; k += 200) longest[k] = '/';
    CHECK(C4(rt_real_path, longest, 1023, r, sizeof r) == 1023);
    SAME(C4(rt_real_path, longest, 1024, r, sizeof r), -ENAMETOOLONG);
}

// ---- rights, private directory, variables, programs ----------------------------------------------------
static int child(int (*fn)(void)) {
    fflush(stdout); fflush(stderr);
    pid_t p = fork();
    if (p == 0) _exit(fn());
    int s; waitpid(p, &s, 0);
    return WIFEXITED(s) ? WEXITSTATUS(s) : 1000 + WTERMSIG(s);
}
static int rights_child(void) {
    Text t; failures = 0;
    SAME(C1(rt_rights, &t), 0); SAME(t.n, 0);
    static char big[70000]; SAME(C2(rt_rights_set, big, 70000), -E2BIG);
    SAME(C2(rt_rights_set, "allow fs.read:/x/\n", 18), 0);
    SAME(C2(rt_rights_set, "all\n", 4), -E_LOCKED);
    SAME(C1(rt_rights, &t), 0); SAME(t.n, 18); CHECK(!memcmp(t.at, "allow fs.read:/x/\n", 18));
    return failures;
}
static int rights_write(void) {
    Text t; signal(SIGBUS, SIG_DFL); signal(SIGSEGV, SIG_DFL);
    C2(rt_rights_set, "none", 4); C1(rt_rights, &t);
    *(volatile char *)t.at = 'x';
    return 0;
}
static char private_path[1024];
static int private_child(void) {
    char a[1024], b[1024]; failures = 0;
    i64 n = C3(rt_private_dir, a, sizeof a, 1); CHECK(n > 0); a[n > 0 ? n : 0] = 0;
    SAME(C3(rt_private_dir, b, sizeof b, 1), n); CHECK(!memcmp(a, b, (size_t)n));
    struct stat s; CHECK(!stat(a, &s) && S_ISDIR(s.st_mode) && (s.st_mode & 0777) == 0700);
    char q[1100]; snprintf(q, sizeof q, "%s/in", a); mkdir(q, 0755); snprintf(q, sizeof q, "%s/in/file", a); file(q, "x");
    snprintf(q, sizeof q, "%s/link", a); symlink(place, q);
    int f = open("private", O_CREAT | O_WRONLY | O_TRUNC, 0600); write(f, a, (size_t)n); close(f);
    pid_t p = fork();
    if (p == 0) {       // a fork has its own, and does not remove that of its parent
        n = C3(rt_private_dir, b, sizeof b, 1); if (n <= 0 || !memcmp(a, b, (size_t)n)) _exit(9);
        exit(0);
    }
    int st; waitpid(p, &st, 0); SAME(st, 0);
    CHECK(!stat(a, &s));
    exit(failures);     // and not _exit: the end of a program
}
static void test_secrets(void) {
    char *a = (char *)C2(rt_secret_new, "key 1234", 8), *z = (char *)C2(rt_secret_new, 0, 40);
    CHECK((i64)a > 0 && !((u64)a & 15) && !memcmp(a, "key 1234", 8)); CHECK((i64)z > 0 && !z[0] && !memcmp(z, z + 1, 39));
    SAME(C2(rt_secret_new, "x", -1), -EINVAL); SAME(C1(rt_secret_close, z), 0);
    // Freed memory keeps what stood in it, but for the words that the list of free pieces uses
    char *big = (char *)C2(rt_secret_new, 0, 1000); memset(big, 'k', 1000); SAME(C1(rt_secret_close, big), 0);
    int left = 0; for (int i = 48; i < 1000; i++) left += ((volatile char *)big)[i] == 'k'; SAME(left, 0);
    char w[64]; memset(w, 7, 64); C2(rt_wipe, w + 3, 50); CHECK(w[2] == 7 && !w[3] && !memcmp(w + 3, w + 4, 49) && w[53] == 7); C2(rt_wipe, w, 0); C2(rt_wipe, w, -1); CHECK(w[0] == 7);
    SAME(C1(rt_secret_close, a), 0); a = (char *)C2(rt_secret_new, "", 0); CHECK((i64)a > 0); SAME(C1(rt_secret_close, a), 0);
}

static void test_facts(void) {
    SAME(child(rights_child), 0);
    int r = child(rights_write); CHECK(r == 1000 + SIGBUS || r == 1000 + SIGSEGV);
    SAME(child(private_child), 0);
    int f = open("private", O_RDONLY); private_path[read(f, private_path, 1000)] = 0; close(f);
    CHECK(access(private_path, F_OK)); CHECK(!access("a.txt", F_OK));
    Text t; char b[4096]; i64 n;
    SAME(C3(rt_env_text, "SYS_TEST", 8, &t), 0); SAME(t.n, 7); CHECK(!memcmp(t.at, "value=1", 7));
    SAME(C3(rt_env_text, "SYS_EMPTY", 9, &t), 0); SAME(t.n, 0);
    SAME(C3(rt_env_text, "SYS_TES", 7, &t), -ENOENT);
    SAME(C3(rt_env_text, "SYS_TEST=value", 14, &t), -ENOENT);
    SAME(C3(rt_env_text, "", 0, &t), -ENOENT);
    int k = 0; while (C2(rt_env_at, k, &t) == 0) { CHECK(!strcmp(environ[k], t.at) && t.n == (i64)strlen(t.at)); k++; }
    CHECK(!environ[k]); SAME(C2(rt_env_at, -1, &t), -ENOENT); SAME(C2(rt_env_at, 1ll << 40, &t), -ENOENT);
    n = C4(rt_program_find, "sh", 2, b, sizeof b); SAME(n, SH_FOUND); CHECK(!memcmp(b + n - 7, "/bin/sh", 7));
    n = C4(rt_program_find, "/bin/echo", 9, b, sizeof b); SAME(n, 9);
    SAME(C4(rt_program_find, "no-such-program", 15, b, sizeof b), -ENOENT);
    SAME(C4(rt_program_find, "/etc/hosts", 10, b, sizeof b), -EACCES);
    SAME(C4(rt_program_find, "/bin", 4, b, sizeof b), -EACCES);
    SAME(C4(rt_program_find, "bin/sh", 6, b, sizeof b), -EINVAL);
    SAME(C4(rt_program_find, "../sh", 5, b, sizeof b), -EINVAL);
    SAME(C4(rt_program_find, "", 0, b, sizeof b), -EINVAL);
    SAME(C4(rt_program_find, "s\0h", 3, b, sizeof b), -EINVAL);
    // Directories of PATH that depend on where one stands do not count
    char *old = strdup(getenv("PATH")); mkdir("bin", 0755); file("bin/sh", "#!/bin/sh\n"); chmod("bin/sh", 0755); file("bin/dull", ""); chmod("bin/dull", 0644);
    setenv("PATH", ".:bin::/nowhere:/bin", 1); n = C4(rt_program_find, "sh", 2, b, sizeof b); SAME(n, 7);
    snprintf(b, sizeof b, "%s/bin:/bin", place); setenv("PATH", b, 1);
    n = C4(rt_program_find, "sh", 2, b, sizeof b); SAME(n, strlen(place) + 7);
    SAME(C4(rt_program_find, "dull", 4, b, sizeof b), -EACCES);
    setenv("PATH", "", 1); SAME(C4(rt_program_find, "sh", 2, b, sizeof b), -ENOENT);
    unsetenv("PATH"); SAME(C4(rt_program_find, "sh", 2, b, sizeof b), SH_FOUND);
    setenv("PATH", old, 1); free(old);
    // The machine
    u64 v = 0; SAME(C4(rt_fact, "hw.memsize", 10, &v, 8), 8); CHECK(v >= 1ull << 30);
    SAME(C4(rt_fact, "hw.nothing", 10, &v, 8), -ENOENT);
    i64 c0 = C1(rt_clock_cpu, 0), c1 = C1(rt_clock_cpu, 1); CHECK(c0 > 0 && c1 > 0 && c1 <= C1(rt_clock_cpu, 0) + 20 * MS);
    n = C3(rt_error_text, ENOENT, b, sizeof b); SAME(n, 25); CHECK(!memcmp(b, "No such file or directory", 25));
    SAME(C3(rt_error_text, ENOENT, b, 5), -ERANGE);
    CHECK(C3(rt_error_text, 99999, b, sizeof b) > 0);
    static char zone[65536];
    int zones = !access("/usr/share/zoneinfo/Europe/Berlin", R_OK);
    if (zones) { n = C4(rt_zone_read, "Europe/Berlin", 13, zone, sizeof zone); CHECK(n > 100 && !memcmp(zone, "TZif", 4));
    SAME(C4(rt_zone_read, "Europe/Berlin", 13, zone, 100), -ERANGE);
    SAME(C4(rt_zone_read, "Europe", 6, zone, sizeof zone), -EISDIR); }
    const char *bad[] = { "", "/", "../../../etc/passwd", "Europe//Berlin", "Europe/", "/etc/hosts", "Europe/..", "Eu.rope", "a b" };
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) SAME(C4(rt_zone_read, bad[i], strlen(bad[i]), zone, sizeof zone), -EINVAL);
    SAME(C4(rt_zone_read, "Mars/Base", 9, zone, sizeof zone), -ENOENT);
    unsetenv("TZ"); n = C2(rt_zone_local, b, sizeof b); CHECK(n >= 3); b[n > 0 ? n : 0] = 0; printf("  zone of this machine: %s\n", b);
    setenv("TZ", ":America/New_York", 1); n = C2(rt_zone_local, b, sizeof b); SAME(n, 16); CHECK(!memcmp(b, "America/New_York", 16));
    setenv("TZ", "/usr/share/zoneinfo/Asia/Tokyo", 1); n = C2(rt_zone_local, b, sizeof b); SAME(n, 10); CHECK(!memcmp(b, "Asia/Tokyo", 10));
    unsetenv("TZ");
    // The terminal
    int a, s; struct winsize w = { 40, 132, 0, 0 }; struct termios t0, t1, t2;
    CHECK(!openpty(&a, &s, 0, 0, &w)); SAME(C1(rt_fd_is_term, s), 1); SAME(C1(rt_term_size, s), 132 * 65536 + 40);
    tcgetattr(s, &t0); i64 h = C1(rt_term_raw, s); CHECK(h > 0); tcgetattr(s, &t1); CHECK(!(t1.c_lflag & (ICANON | ECHO)));
    SAME(C1(rt_term_restore, h), 0); tcgetattr(s, &t2); CHECK(t2.c_lflag == t0.c_lflag);
    close(a); close(s); SAME(C1(rt_term_size, base), -ENOTTY); SAME(C1(rt_term_raw, base), -ENOTTY);
}

// ---- waiting, cancelling, queues ---------------------------------------------------------------------------------
static i64 waited[64]; static i64 wait_pipe[2]; static volatile i64 woken_at[64];
static void sleeper(void *env) {
    i64 i = (i64)env; char b[8];
    waited[i] = C4(rt_io_read, wait_pipe[0], b, 8, FOREVER);
    woken_at[i] = rt_now();
}
static void sleepers(void *env) {
    static Task t[64]; (void)env;
    memset(t, 0, sizeof t);
    for (int i = 0; i < 64; i++) { t[i].fn = sleeper; t[i].env = (void *)(i64)i; waited[i] = 1; rt_spawn(&t[i]); }
    usleep(100000);
    // One of them: the others go on sleeping
    SAME(rt_is_finished(&t[7]), 0); rt_yield(); rt_spin();
    i64 at = rt_now(); rt_cancel(&t[7]); while (!rt_is_finished(&t[7])) rt_yield(); SAME(rt_join(&t[7]), 0); i64 one = woken_at[7] - at; SAME(waited[7], -ECANCELED); SAME(waited[8], 1);
    CHECK(one < 5000 * MS);
    at = rt_now(); for (int i = 0; i < 64; i++) if (i != 7) rt_cancel(&t[i]);
    for (int i = 63; i >= 0; i--) if (i != 7) { SAME(rt_join(&t[i]), 0); SAME(waited[i], -ECANCELED); }
    printf("  cancelled: one after %.1f us, 63 after %.1f us\n", one / 1e3, (rt_now() - at) / 1e3);
}
static void lookup_cancelled(void *env) { (void)env; Addr a[4]; waited[0] = C5(rt_net_lookup, "localhost", 9, a, 4, FOREVER); }
static void canceller(void *env) { rt_cancel((Task *)env); }
static void *ringer(void *a) { usleep(30000); C1(rt_queue_wake, (i64)a); return 0; }
static void test_waiting(void) {
    i64 p[2]; char b[8];
    SAME(C1(rt_pipe, p), 0); SAME(C1(rt_fd_adopt, p[0]), 0);
    i64 t0 = rt_now(); SAME(C3(rt_fd_ready, p[0], R_READ, t0 + 20 * MS), -ETIMEDOUT); i64 d = rt_now() - t0; CHECK(d >= 20 * MS && d < 5000 * MS);
    t0 = rt_now(); SAME(C4(rt_io_read, p[0], b, 8, t0 - 1), -ETIMEDOUT); CHECK(rt_now() - t0 < 200 * MS);
    SAME(C4(rt_io_read, p[0], b, 8, INT64_MIN), -ETIMEDOUT);
    SAME(C3(rt_fd_ready, p[1], R_WRITE, FOREVER), R_WRITE);
    write((int)p[1], "ab", 2); SAME(C3(rt_fd_ready, p[0], R_READ, 0), R_READ); SAME(C4(rt_io_read, p[0], b, 8, 0), 2);
    drop(p[1]); i64 w = C3(rt_fd_ready, p[0], R_READ, FOREVER); CHECK(w & R_END); SAME(C4(rt_io_read, p[0], b, 8, FOREVER), 0); drop(p[0]);
    SAME(C3(rt_fd_ready, p[0], R_READ, FOREVER), -EBADF);
    // Cancelling
    SAME(C1(rt_pipe, wait_pipe), 0); SAME(C1(rt_fd_adopt, wait_pipe[0]), 0);
    static Task all; SAME(rt_run(&all, sleepers, 0), 0);
    int before = open_count(); SAME(rt_run(&all, sleepers, 0), 0); CHECK(open_count() <= before);
    drop(wait_pipe[0]); drop(wait_pipe[1]);
    (void)lookup_cancelled; (void)canceller;
    // Queues
    i64 q = C0(rt_queue_new); CHECK(q > 2);
    Event e[80];
    t0 = rt_now(); SAME(C4(rt_queue_wait, q, e, 80, t0 + 10 * MS), -ETIMEDOUT);
    pthread_t t; pthread_create(&t, 0, ringer, (void *)q);
    SAME(C4(rt_queue_wait, q, e, 80, FOREVER), 1); SAME(e[0].what, R_WAKE); pthread_join(t, 0);
    SAME(C4(rt_queue_wait, q, e, 80, 0), -ETIMEDOUT);
    SAME(C1(rt_pipe, p), 0);
    SAME(C4(rt_queue_watch, q, p[0], R_READ, 4711), 0); SAME(C4(rt_queue_wait, q, e, 80, 0), -ETIMEDOUT);
    write((int)p[1], "abc", 3);
    for (int i = 0; i < 2; i++) { SAME(C4(rt_queue_wait, q, e, 80, FOREVER), 1); SAME(e[0].token, 4711); SAME(e[0].what, R_READ); SAME(e[0].count, 3); SAME(e[0].who, p[0]); }
    SAME(C3(rt_queue_forget, q, p[0], R_READ | R_WRITE), 0); SAME(C4(rt_queue_wait, q, e, 80, 0), -ETIMEDOUT);
    SAME(C4(rt_queue_watch, q, p[0], R_READ | R_ONCE, 1), 0); SAME(C4(rt_queue_wait, q, e, 80, FOREVER), 1); SAME(C4(rt_queue_wait, q, e, 80, 0), -ETIMEDOUT);
    SAME(C4(rt_queue_watch, q, p[0], R_READ, 2), 0); drop(p[1]); SAME(C4(rt_queue_wait, q, e, 80, FOREVER), 1); SAME(e[0].what, R_READ | R_END); drop(p[0]);
    SAME(C4(rt_queue_wait, q, e, 80, 0), -ETIMEDOUT);
    SAME(C4(rt_queue_watch, q, 99999, R_READ, 1), -EBADF);
    SAME(C4(rt_queue_wait, q, e, 0, 0), -EINVAL);
    SAME(C3(rt_queue_signal, q, SIGUSR1, 5), 0); kill(getpid(), SIGUSR1); kill(getpid(), SIGUSR1);
    SAME(C4(rt_queue_wait, q, e, 80, rt_now() + 1000 * MS), 1); SAME(e[0].what, R_SIGNAL); SAME(e[0].token, 5); SAME(e[0].who, SIGUSR1); CHECK(e[0].count >= 1);
    SAME(C1(rt_signal_default, SIGUSR1), 0); SAME(C3(rt_queue_signal, q, 9, 5), -EINVAL);
    // Closing one queue must not invalidate another queue's wake source.
    i64 sibling = C0(rt_queue_new); CHECK(sibling > 2);
    drop(q);
    SAME(C1(rt_queue_wake, sibling), 0);
    SAME(C4(rt_queue_wait, sibling, e, 80, rt_now() + 1000 * MS), 1);
    SAME(e[0].what, R_WAKE);
    drop(sibling);
    int baseline = open_count();
    for (int j = 0; j < 32; ++j) {
        i64 next_queue = C0(rt_queue_new); CHECK(next_queue > 2);
        SAME(C1(rt_queue_wake, next_queue), 0);
        drop(next_queue);
    }
    SAME(open_count(), baseline);
}

// ---- the network ------------------------------------------------------------------------------------------------------
static Addr local4(int port) { Addr a = { 4, port, { 127, 0, 0, 1 }, 0 }; return a; }
static i64 listener(int family, Addr *at) {
    i64 s = C2(rt_net_socket, family, 1); CHECK(s > 2);
    Addr a = local4(0); if (family == 6) { a.family = 6; memset(a.host, 0, 16); a.host[15] = 1; }
    SAME(C2(rt_net_bind, s, &a), 0); SAME(C2(rt_net_listen, s, 128), 0); SAME(C2(rt_net_local, s, at), 0);
    CHECK(at->port > 0 && at->family == family);
    return s;
}
static void *echo_one(void *a) {
    i64 s = (i64)a; char *b = malloc(1 << 16); Addr who; i64 n, sum = 0;
    i64 c = C3(rt_net_accept, s, &who, FOREVER);
    while ((n = C4(rt_io_read, c, b, 1 << 16, FOREVER)) > 0) { if (C4(rt_io_write, c, b, n, FOREVER) != n) break; sum += n; }
    C1(rt_fd_close, c); free(b);
    return (void *)sum;
}
static void *send_all(void *a) {
    i64 s = (i64)a; size_t n = 8 << 20; char *m = malloc(n); for (size_t i = 0; i < n; i++) m[i] = (char)(i * 31 >> 3);
    i64 k = C6(rt_io_write2, s, m, 12345, m + 12345, n - 12345, FOREVER); C2(rt_net_shut, s, 2); free(m);
    return (void *)k;
}
#define MANY 1000
static i64 many_port; static volatile int many_stop; static int many_open[2 * MANY], many_taken;
static void *many_server(void *a) {     // one thread, one queue
    i64 s = (i64)a, q = C0(rt_queue_new); C4(rt_queue_watch, q, s, R_READ, -1); static Event e[64]; char b[256];
    while (!many_stop) {
        i64 n = C4(rt_queue_wait, q, e, 64, rt_now() + 200 * MS);
        for (i64 i = 0; i < n; i++) {
            if (e[i].token == -1) { i64 c; while ((c = C3(rt_net_accept, s, 0, 0)) > 0) { C4(rt_queue_watch, q, c, R_READ, c); many_open[many_taken++] = (int)c; } }
            else { i64 k = C4(rt_io_read, e[i].token, b, sizeof b, 0); if (k > 0) C4(rt_io_write, e[i].token, b, k, FOREVER); }
        }
    }
    drop(q);
    for (int i = 0; i < many_taken; i++) close(many_open[i]);
    return 0;
}
static void test_net(void) {
    Addr at, who; char b[256];
    for (int family = 4; family <= 6; family += 2) {
        i64 s = listener(family, &at); pthread_t t, u; void *sum;
        SAME(C3(rt_net_accept, s, &who, rt_now() + 5 * MS), -ETIMEDOUT);
        pthread_create(&t, 0, echo_one, (void *)s);
        i64 c = C2(rt_net_socket, family, 1); SAME(C3(rt_net_connect, c, &at, rt_now() + 1000 * MS), 0);
        SAME(C2(rt_net_peer, c, &who), 0); CHECK(!memcmp(&who, &at, sizeof at));
        SAME(C3(rt_net_option, c, 1, 1), 0);
        pthread_create(&u, 0, send_all, (void *)c);
        size_t got = 0, n = 8 << 20; int bad = 0; static char buf[1 << 16]; i64 k;
        while ((k = C4(rt_io_read, c, buf, sizeof buf, rt_now() + 2000 * MS)) > 0) { for (i64 i = 0; i < k; i++) bad += buf[i] != (char)((got + (size_t)i) * 31 >> 3); got += (size_t)k; }
        SAME(k, 0); SAME(got, n); SAME(bad, 0);
        pthread_join(t, &sum); SAME((i64)sum, n); pthread_join(u, &sum); SAME((i64)sum, n);
        drop(c); drop(s);
        // Nobody listens there any more
        c = C2(rt_net_socket, family, 1); SAME(C3(rt_net_connect, c, &at, FOREVER), -ECONNREFUSED); drop(c);
    }
    // A listener that does not take its connections: the time limit ends it
    i64 s = C2(rt_net_socket, 4, 1); at = local4(0); SAME(C2(rt_net_bind, s, &at), 0); SAME(C2(rt_net_listen, s, 1), 0); SAME(C2(rt_net_local, s, &at), 0);
    i64 c[8]; int late = 0; for (int i = 0; i < 8; i++) { c[i] = C2(rt_net_socket, 4, 1); late += C3(rt_net_connect, c[i], &at, rt_now() + 20 * MS) == -ETIMEDOUT; }
    CHECK(late > 0); for (int i = 0; i < 8; i++) drop(c[i]); drop(s);
    // Addresses that are none
    Addr bad = local4(70000); s = C2(rt_net_socket, 4, 1); SAME(C3(rt_net_connect, s, &bad, FOREVER), -EINVAL); bad.port = 80; bad.family = 5; SAME(C3(rt_net_connect, s, &bad, FOREVER), -EINVAL); drop(s);
    SAME(C2(rt_net_socket, 5, 1), -EINVAL); SAME(C2(rt_net_socket, 4, 3), -EINVAL); SAME(C3(rt_net_option, 0, 10, 1), -EINVAL); SAME(C2(rt_net_shut, 0, 4), -EINVAL);
    // Blocking socket read with OS receive timeout (rt_net_blocking + rt_io_recv)
    {
        Addr baddr, bwho; char bbuf[16];
        i64 bs = listener(4, &baddr);
        i64 bc = C2(rt_net_socket, 4, 1);
        SAME(C3(rt_net_connect, bc, &baddr, rt_now() + 1000 * MS), 0);
        i64 ba = C3(rt_net_accept, bs, &bwho, rt_now() + 1000 * MS);
        CHECK(ba > 2);
        SAME(C2(rt_net_blocking, ba, 50), 0);
        SAME(C4(rt_io_write, bc, "ok", 2, FOREVER), 2);
        SAME(C3(rt_io_recv, ba, bbuf, sizeof bbuf), 2);
        CHECK(!memcmp(bbuf, "ok", 2));
        SAME(C3(rt_io_recv, ba, bbuf, sizeof bbuf), -EAGAIN);
        drop(bc);
        SAME(C3(rt_io_recv, ba, bbuf, sizeof bbuf), 0);
        drop(ba); drop(bs);
        CHECK(C2(rt_net_blocking, -1, 50) < 0);
    }
    // Single messages
    i64 x = C2(rt_net_socket, 4, 2), y = C2(rt_net_socket, 4, 2); at = local4(0); SAME(C2(rt_net_bind, x, &at), 0); SAME(C2(rt_net_local, x, &at), 0);
    SAME(C5(rt_net_send_to, y, "ping", 4, &at, FOREVER), 4); SAME(C5(rt_net_read_from, x, b, 256, &who, rt_now() + 1000 * MS), 4); CHECK(!memcmp(b, "ping", 4) && who.family == 4);
    SAME(C5(rt_net_read_from, x, b, 256, &who, rt_now() + 5 * MS), -ETIMEDOUT); drop(x); drop(y);
    // Inside of the machine, by path
    char path[2000]; snprintf(path, sizeof path, "/tmp/rush-sys-%d", getpid());
    s = C4(rt_net_unix, path, strlen(path), 8, FOREVER); CHECK(s > 2); pthread_t t; void *sum; pthread_create(&t, 0, echo_one, (void *)s);
    x = C4(rt_net_unix, path, strlen(path), 0, FOREVER); CHECK(x > 2); SAME(C4(rt_io_write, x, "hi", 2, FOREVER), 2); SAME(C4(rt_io_read, x, b, 9, FOREVER), 2);
    drop(x); pthread_join(t, &sum); SAME((i64)sum, 2); drop(s); unlink(path);
    SAME(C4(rt_net_unix, path, strlen(path), 0, FOREVER), -ENOENT); memset(path, 'x', 300);
    SAME(C4(rt_net_unix, path, SOCKET_PATH_MOST, 0, FOREVER), -ENAMETOOLONG); SAME(C4(rt_net_unix, path, 0, 0, FOREVER), -EINVAL); SAME(C4(rt_net_unix, "a\0b", 3, 0, FOREVER), -EINVAL);
    // Names of machines
    Addr many[8]; i64 n = C5(rt_net_lookup, "localhost", 9, many, 8, FOREVER); CHECK(n >= 1);
    for (i64 i = 0; i < n; i++) CHECK(many[i].family == 4 ? many[i].host[0] == 127 : many[i].host[15] == 1);
    n = C5(rt_net_lookup, "127.0.0.1", 9, many, 8, FOREVER); SAME(n, 1); SAME(many[0].family, 4);
    SAME(C5(rt_net_lookup, "a\0b", 3, many, 8, FOREVER), -EINVAL); memset(path, 'x', 300); SAME(C5(rt_net_lookup, path, 300, many, 8, FOREVER), -ENAMETOOLONG);
    n = C5(rt_net_lookup, "no such host", 12, many, 8, FOREVER); SAME(n, -E_NO_HOST);
    // Many connections at once
    s = listener(4, &at); fcntl((int)s, F_SETFL, O_NONBLOCK); many_port = at.port; pthread_create(&t, 0, many_server, (void *)s);
    static i64 con[MANY]; int echoed = 0; C1(rt_fd_limit, 4 * MANY); i64 t0 = rt_now();
    for (int i = 0; i < MANY; i++) { con[i] = C2(rt_net_socket, 4, 1); if (con[i] < 0 || C3(rt_net_connect, con[i], &at, rt_now() + 5000 * MS)) { failures++; perror("connect"); break; } }
    i64 t1 = rt_now();
    for (int round = 0; round < 3; round++) {
        for (int i = 0; i < MANY; i++) { char m[32]; int l = snprintf(m, 32, "%d:%d", round, i); C4(rt_io_write, con[i], m, l, FOREVER); }
        for (int i = 0; i < MANY; i++) { char m[32], r[64]; int l = snprintf(m, 32, "%d:%d", round, i); echoed += C4(rt_io_read, con[i], r, 64, rt_now() + 5000 * MS) == l && !memcmp(m, r, (size_t)l); }
    }
    i64 t2 = rt_now(); SAME(echoed, 3 * MANY);
    printf("  %d connections: opened in %.1f ms, %d echoes in %.1f ms\n", MANY, (t1 - t0) / 1e6, 3 * MANY, (t2 - t1) / 1e6);
    many_stop = 1; pthread_join(t, 0); for (int i = 0; i < MANY; i++) close((int)con[i]); drop(s);
}

// ---- other programs ---------------------------------------------------------------------------------------------------------
#define T(s) { s, sizeof(s) - 1 }
static i64 status;
static i64 run(const char *program, Text *args, i64 n, char *out, i64 room, i64 place_fd, Text *env, i64 env_n) {
    i64 p[2]; C1(rt_pipe, p);
    Start s = { { program, (i64)strlen(program) }, args, n, env, env_n, place_fd, -1, p[1], -3, 0 };
    i64 id = C1(rt_proc_start, &s); close((int)p[1]);
    if (id < 0) { close((int)p[0]); return id; }
    i64 k = 0, m; while ((m = C3(rt_fd_read, p[0], out + k, room - k)) > 0) k += m;
    close((int)p[0]); status = C2(rt_proc_wait, id, FOREVER); C1(rt_proc_end, id); return status < 0 ? status : k;
}
static void test_programs(void) {
    char out[1 << 16]; i64 n;
    n = run("/bin/echo", (Text[]){ T("a b"), T("$HOME"), T("*"), T("") }, 4, out, sizeof out, -1, 0, -1);
    SAME(n, 13); CHECK(!memcmp(out, "a b $HOME * \n", 13)); SAME(status, 0);
    n = run("/bin/sh", (Text[]){ T("-c"), T("echo out; echo err >&2; exit 3") }, 2, out, sizeof out, -1, 0, -1); SAME(n, 8); SAME(status, 3);
    n = run("/bin/sh", (Text[]){ T("-c"), T("kill -9 $$") }, 2, out, sizeof out, -1, 0, -1); SAME(status, 256 + 9);
    n = run("/bin/pwd", 0, 0, out, sizeof out, base, 0, -1); SAME(n, strlen(place) + 1); CHECK(!memcmp(out, place, strlen(place)));
    n = run("/usr/bin/env", 0, 0, out, sizeof out, -1, (Text[]){ T("A=1"), T("B=x y") }, 2); SAME(n, 10); CHECK(!memcmp(out, "A=1\nB=x y\n", 10));
    n = run("/usr/bin/env", 0, 0, out, sizeof out, -1, 0, 0); SAME(n, 0);
    n = run("/usr/bin/env", 0, 0, out, sizeof out, -1, 0, -1); out[n] = 0; CHECK(strstr(out, "SYS_TEST=value=1") != 0);
    // It gets no descriptor but its three, although ours are open, and no blocked or ignored signals
    int extra = open("/etc/hosts", O_RDONLY); signal(SIGPIPE, SIG_IGN); signal(SIGTERM, SIG_IGN);
    n = run("/bin/ls", (Text[]){ T("/dev/fd/") }, 1, out, sizeof out, -1, 0, -1); out[n > 0 ? n : 0] = 0; CHECK(strlen(out) <= 10);
    n = run("/bin/sh", (Text[]){ T("-c"), T("kill -TERM $$; echo alive") }, 2, out, sizeof out, -1, 0, -1); SAME(n, 0); SAME(status, 256 + SIGTERM);
    signal(SIGTERM, SIG_DFL); signal(SIGPIPE, SIG_DFL); close(extra);
    // Input, a second pipe for errors
    i64 in[2], po[2], pe[2]; C1(rt_pipe, in); C1(rt_pipe, po); C1(rt_pipe, pe);
    Start s = { T("/bin/sh"), (Text[]){ T("-c"), T("cat; echo bad >&2") }, 2, 0, -1, -1, in[0], po[1], pe[1], 0 };
    i64 id = C1(rt_proc_start, &s); CHECK(id > 1); drop(in[0]); drop(po[1]); drop(pe[1]);
    SAME(C3(rt_fd_write, in[1], "given", 5), 5); drop(in[1]); SAME(C3(rt_fd_read, po[0], out, 99), 5); SAME(C3(rt_fd_read, pe[0], out, 99), 4); drop(po[0]); drop(pe[0]);
    SAME(C2(rt_proc_wait, id, FOREVER), 0); SAME(C2(rt_proc_wait, id, FOREVER), 0); SAME(C1(rt_proc_end, id), 0); SAME(C2(rt_proc_wait, id, FOREVER), -ECHILD);
    // Time limits, signals to one and to all it started
    Start z = { T("/bin/sh"), (Text[]){ T("-c"), T("sleep 100 & sleep 100") }, 2, 0, -1, -1, -1, -1, -1, 1 };
    id = C1(rt_proc_start, &z); CHECK(id >> 32 == 1); i64 t0 = rt_now(); SAME(C2(rt_proc_wait, id, t0 + 30 * MS), -ETIMEDOUT); CHECK(rt_now() - t0 >= 30 * MS);
    i64 end = C1(rt_proc_watch, id); SAME(C3(rt_fd_ready, end, R_READ, 0), -ETIMEDOUT); SAME(C2(rt_proc_signal, id, SIGTERM), 0);
    CHECK(C3(rt_fd_ready, end, R_READ, FOREVER) & R_READ); SAME(C2(rt_proc_wait, id, FOREVER), 256 + SIGTERM); drop(end);
    end = C1(rt_proc_watch, id); CHECK(C3(rt_fd_ready, end, R_READ, 0) & R_READ); drop(end);          // also when it has ended before
    i64 other = C1(rt_proc_start, &z); CHECK((other & 0x7fffffff) != (id & 0x7fffffff)); SAME(C1(rt_proc_end, other), 0); SAME(C1(rt_proc_end, id), 0);
    SAME(C2(rt_proc_wait, other, 0), -ECHILD); SAME(C1(rt_proc_watch, 1), -EINVAL); SAME(C2(rt_proc_wait, 0, 0), -EINVAL);
    // Numbers that stand for processes of others: refused before the system sees them. Tried with 0, which sends nothing
    i64 others[] = { 1, 0, 1ll << 32, 1ll << 32 | 1, 0xffffffffll, 1ll << 32 | 0xffffffffll };
    for (int i = 0; i < 6; i++) SAME(C2(rt_proc_signal, others[i], 0), -EINVAL);
    // What a program left running goes on after its end. This one reads until we close the pipe
    i64 pl[2], keep[2]; C1(rt_pipe, pl); C1(rt_pipe, keep);
    Start left = { T("/bin/sh"), (Text[]){ T("-c"), T("exec 3<&0; cat <&3 >/dev/null 2>&1 & echo $!") }, 2, 0, -1, -1, keep[0], pl[1], -1, 1 };
    id = C1(rt_proc_start, &left); drop(pl[1]); drop(keep[0]); n = C3(rt_fd_read, pl[0], out, 30); out[n > 0 ? n : 0] = 0; drop(pl[0]);
    SAME(C2(rt_proc_wait, id, FOREVER), 0); SAME(C1(rt_proc_end, id), 0); SAME(C3(rt_fd_write, keep[1], "x", 1), 1); CHECK(atoi(out) > 1 && !kill(atoi(out), 0)); drop(keep[1]);
    // Writing without waiting: as much as there is room for
    static char big[1 << 20]; memset(big, 'x', sizeof big); i64 went = 0; C1(rt_pipe, pl); C1(rt_fd_adopt, pl[1]);
    while ((n = C3(rt_io_put, pl[1], big, sizeof big)) > 0) went += n;
    SAME(n, -EAGAIN); CHECK(went >= 512 && went <= 1 << 20); drop(pl[0]); SAME(C3(rt_io_put, pl[1], big, 10), -EPIPE); drop(pl[1]);
    // Mistakes
    SAME(run("/no/such/program", 0, 0, out, 10, -1, 0, -1), -ENOENT); SAME(run("/etc/hosts", 0, 0, out, 10, -1, 0, -1), -EACCES);
    SAME(run("echo", 0, 0, out, 10, -1, 0, -1), -EINVAL); SAME(run("/bin/echo", (Text[]){ { "a\0b", 3 } }, 1, out, 10, -1, 0, -1), -EINVAL);
    SAME(run("/bin/echo", (Text[]){ { big, sizeof big } }, 1, out, 10, -1, 0, -1), -E2BIG); SAME(run("/bin/echo", (Text[]){ { big, -5 } }, 1, out, 10, -1, 0, -1), -E2BIG);
    SAME(run("/bin/echo", 0, 1ll << 40, out, 10, -1, 0, -1), -E2BIG);
    static Text lots[2000]; for (int i = 0; i < 2000; i++) lots[i] = (Text){ "0123456789", 10 };
    n = run("/bin/echo", lots, 2000, out, sizeof out, -1, 0, -1); SAME(n, 22000);
    SAME(C0(rt_proc_id), getpid());
}

// ---- the channel ---------------------------------------------------------------------------------------------------------------
static int chan[2];
static int all_read(int fd, char *b, size_t n) { size_t k = 0; while (k < n) { ssize_t r = read(fd, b + k, n - k); if (r <= 0) return -1; k += (size_t)r; } return 0; }
static void answer(int fd, const char *text, u32 n, int *fds, int count, int pieces) {
    char *m = malloc(n + 5); m[0] = 'A'; memcpy(m + 1, &n, 4); memcpy(m + 5, text, n);
    size_t at = 0, total = n + 5; int first = 1;
    while (at < total) {
        size_t k = pieces ? 1 + at % 3 : total - at; if (k > total - at) k = total - at;
        struct iovec v = { m + at, k }; union { struct cmsghdr h; char room[64]; } c; struct msghdr h = { 0, 0, &v, 1, 0, 0, 0 };
        if (first && count) { memset(&c, 0, sizeof c); h.msg_control = &c; h.msg_controllen = (socklen_t)CMSG_SPACE((size_t)count * 4); c.h.cmsg_len = (socklen_t)CMSG_LEN((size_t)count * 4); c.h.cmsg_level = SOL_SOCKET; c.h.cmsg_type = SCM_RIGHTS; memcpy(CMSG_DATA(&c.h), fds, (size_t)count * 4); }
        ssize_t r = sendmsg(fd, &h, 0); if (r <= 0) break; at += (size_t)r; first = 0;
    }
    free(m);
}
static char killed[32]; static u32 killed_n;
static void *server(void *a) {
    (void)a; char h[5]; static char q[5 << 20];
    while (!all_read(chan[1], h, 5)) {
        u32 n; memcpy(&n, h + 1, 4); if (n > sizeof q || all_read(chan[1], q, n)) break;
        if (n >= 4 && !memcmp(q, "open", 4)) { int f = open("a.txt", O_RDONLY); answer(chan[1], "ok", 2, &f, 1, 0); close(f); }
        else if (n >= 5 && !memcmp(q, "spawn", 5)) { int p[4]; pipe(p); pipe(p + 2); answer(chan[1], "ok\0" "17", 5, p, 4, 1); for (int i = 0; i < 4; i++) close(p[i]); }
        else if (n >= 5 && !memcmp(q, "later", 5)) { int s[2]; socketpair(AF_UNIX, SOCK_STREAM, 0, s); answer(chan[1], "later", 5, s, 1, 0); close(s[0]); usleep(20000); int f = open("a.txt", O_RDONLY); answer(s[1], "ok", 2, &f, 1, 1); close(f); close(s[1]); }
        else if (n >= 4 && !memcmp(q, "five", 4)) { int f = open("a.txt", O_RDONLY); int g[5] = { f, f, f, f, f }; answer(chan[1], "ok", 2, g, 5, 0); close(f); }
        else if (n >= 4 && n < 32 && !memcmp(q, "kill", 4)) { memcpy(killed, q, killed_n = n); answer(chan[1], "ok", 2, 0, 0, 0); }
        else if (n >= 4 && !memcmp(q, "half", 4)) { write(chan[1], "A\x09\0\0\0abc", 8); break; }
        else if (n >= 4 && !memcmp(q, "huge", 4)) { write(chan[1], "A\xff\xff\xff\xff", 5); }
        else answer(chan[1], q, n, 0, 0, n < 100);
    }
    close(chan[1]);
    return 0;
}
static i64 ask(const char *q, i64 n, Answer *a) { return C4(rt_ask, q, n, 'Q', a); }
static void *asker(void *arg) {
    i64 bad = 0; char q[64];
    for (int i = 0; i < 2000; i++) { Answer a; int l = snprintf(q, 64, "thread %lld question %d", (i64)arg, i); if (ask(q, l, &a) || a.bytes != l || memcmp(a.text, q, (size_t)l)) bad++; else C1(rt_answer_drop, a.text); }
    return (void *)bad;
}
static void open_channel(pthread_t *t) { socketpair(AF_UNIX, SOCK_STREAM, 0, chan); pthread_create(t, 0, server, 0); C1(rt_channel, chan[0]); }
static void test_channel(void) {
    pthread_t t, u[8]; Answer a; void *bad; char b[100];
    SAME(C0(rt_channel_is), 0); SAME(ask("x", 1, &a), -E_SERVER);
    open_channel(&t); SAME(C0(rt_channel_is), 1);
    i64 t0 = rt_now(); for (int i = 0; i < 1000; i++) { ask("hello", 5, &a); C1(rt_answer_drop, a.text); } i64 t1 = rt_now();
    printf("  a question to a server in another thread: %.1f us\n", (t1 - t0) / 1e6);
    SAME(ask("hello\0there", 11, &a), 0); SAME(a.bytes, 11); SAME(a.kind, 'A'); CHECK(!memcmp(a.text, "hello\0there", 11)); SAME(a.fds[0], -1); C1(rt_answer_drop, a.text);
    SAME(ask("", 0, &a), 0); SAME(a.bytes, 0); C1(rt_answer_drop, a.text);
    int before = open_count();
    SAME(ask("open", 4, &a), 0); CHECK(a.fds[0] > 2); SAME(a.fds[1], -1); CHECK(fcntl((int)a.fds[0], F_GETFD) & FD_CLOEXEC); CHECK(C3(rt_fd_read, a.fds[0], b, 99) > 0); drop(a.fds[0]); C1(rt_answer_drop, a.text);
    SAME(ask("spawn", 5, &a), 0); SAME(a.bytes, 5); for (int i = 0; i < 4; i++) { CHECK(a.fds[i] > 2); drop(a.fds[i]); } C1(rt_answer_drop, a.text);
    // A program that the server started is ended by the server
    SAME(C2(rt_proc_signal, 1ll << 33 | 17, SIGTERM), 0); SAME(killed_n, 10); CHECK(!memcmp(killed, "kill\0" "17\0" "15", 10));
    SAME(C1(rt_proc_end, 1ll << 33 | 123456), 0); SAME(killed_n, 13); CHECK(!memcmp(killed, "kill\0" "123456\0" "9", 13)); SAME(C2(rt_proc_wait, 1ll << 33 | 17, 0), -EINVAL);
    SAME(ask("later", 5, &a), 0); i64 l = a.fds[0]; C1(rt_answer_drop, a.text); Answer c;
    SAME(C3(rt_answer_wait, l, rt_now() + 2 * MS, &c), -ETIMEDOUT); SAME(C3(rt_answer_wait, l, FOREVER, &c), 0); CHECK(c.fds[0] > 2); drop(c.fds[0]); C1(rt_answer_drop, c.text); SAME(C3(rt_answer_wait, l, FOREVER, &c), -E_SERVER); drop(l);
    SAME(open_count(), before);
    char *big = malloc(4 << 20); memset(big, 'b', 4 << 20); SAME(ask(big, 4 << 20, &a), 0); SAME(a.bytes, 4 << 20); CHECK(!memcmp(a.text, big, 4 << 20)); C1(rt_answer_drop, a.text); free(big);
    for (i64 i = 0; i < 8; i++) pthread_create(&u[i], 0, asker, (void *)i);
    for (int i = 0; i < 8; i++) { pthread_join(u[i], &bad); SAME((i64)bad, 0); }
    // Answers that make no sense: an error now and from then on, nothing left open
    const char *odd[] = { "five", "half", "huge" };
    for (int i = 0; i < 3; i++) {
        SAME(ask(odd[i], 4, &a), -E_SERVER); CHECK(!a.text); SAME(ask("hello", 5, &a), -E_SERVER);
        close(chan[0]); pthread_join(t, 0); open_channel(&t);
    }
    SAME(ask("hello", 5, &a), 0); C1(rt_answer_drop, a.text);
    C1(rt_channel, -1); close(chan[0]); pthread_join(t, 0); SAME(C0(rt_channel_is), 0);
    // The end of a program over a pipe
    i64 p[2]; C1(rt_pipe, p); write((int)p[1], "E\x04\0\0\0abcd", 9); SAME(C3(rt_answer_wait, p[0], FOREVER, &a), 0); SAME(a.kind, 'E'); SAME(a.bytes, 4); C1(rt_answer_drop, a.text); drop(p[1]); SAME(C3(rt_answer_wait, p[0], FOREVER, &a), -E_SERVER); drop(p[0]);
}

// ---- numbers that nobody would pass ------------------------------------------------------------------------------------------------
static u64 seed = 88172645463325252ull;
static u64 next(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed; }
static void test_random(void) {
    static char text[3000], out[3000]; const char *part[] = { "a.txt", "jail", "..", "/", ".", "data", "f.txt", "fifo", "evil", "", "\xff", "sub", "link.txt", "self", "\xe2\x80\xae" };
    int j = open("jail", O_RDONLY), secret = open("outside/f.txt", O_RDONLY); i64 hidden = inode(secret); int before = open_count(), opened = 0;
    for (int i = 0; i < 40000; i++) {
        i64 n = 0; for (int k = (int)(next() % 9); k >= 0; k--) { const char *p = part[next() % 15]; size_t l = strlen(p); memcpy(text + n, p, l); n += (i64)l; if (next() % 3) text[n++] = '/'; }
        if (next() % 11 == 0) text[next() % (u64)(n + 1)] = (char)next();
        if (next() % 50 == 0) n = (i64)next();
        i64 f = C4(rt_path_open, j, text, n, i % 2 ? O_READ : next() % 1024); if (f >= 0) { opened++; CHECK(inode(f) != hidden); close((int)f); } else CHECK(f > -2000);
        if (n < 0 || n > 2999) continue;
        f = C5(rt_name_open, base, text, n, next() % 1024 & ~(u64)(O_MAKE | O_NEW | O_CUT), 0); if (f >= 0) close((int)f); else CHECK(f > -2000);
        i64 r = C4(rt_real_path, text, n, out, next() % 1500); CHECK(r > -2000 && r < 1500);
        r = C4(rt_program_find, text, n, out, next() % 1500); CHECK(r > -2000 && r < 1500);
        r = C4(rt_zone_read, text, n, out, 100); CHECK(r > -2000 && r <= 100);
    }
    CHECK(opened > 100); SAME(open_count(), before); close(j); close(secret);
}

int main(int argc, char **argv) {
    if (sys_task_bytes > sizeof(Task)) { printf("sys: a task record has %llu bytes now\n", (unsigned long long)sys_task_bytes); return 2; }
    setvbuf(stdout, 0, _IOLBF, 0);
    char t[] = "/tmp/rush-sys-XXXXXX"; if (!mkdtemp(t) || !realpath(t, place) || chdir(place)) { perror("mkdtemp"); return 2; }
    base = open(".", O_RDONLY); file("a.txt", "hello"); setenv("SYS_TEST", "value=1", 1); setenv("SYS_EMPTY", "", 1);
    struct { const char *name; void (*fn)(void); } groups[] = { { "descriptors", test_fds }, { "streams", test_streams }, { "bounds", test_bounds }, { "interrupted", test_interrupted }, { "names", test_names }, { "maps", test_map }, { "paths", test_paths }, { "facts", test_facts }, { "secrets", test_secrets },
        { "waiting", test_waiting }, { "network", test_net }, { "programs", test_programs }, { "channel", test_channel }, { "random", test_random } };
    // Darwin libc keeps process-wide resolver sockets. Establish its baseline
    // without calling Rush so that even a first-call runtime leak is visible.
#ifdef __APPLE__
    struct addrinfo *addresses = NULL;
    if (!getaddrinfo("localhost", NULL, NULL, &addresses)) freeaddrinfo(addresses);
#endif
    int start = open_count();
    for (size_t i = 0; i < sizeof groups / sizeof *groups; i++) {
        if (argc > 1 && strcmp(argv[1], groups[i].name) && !(i < 7 && !strcmp(argv[1], "random"))) continue;
        int f = failures; i64 at = rt_now(); groups[i].fn();
        SAME(open_count(), start);
        printf("%-12s %s, %.0f ms\n", groups[i].name, failures > f ? "FAILED" : "passed", (rt_now() - at) / 1e6);
    }
    printf("sys: %d checks, %d failed, %d descriptors more than at the start\n", checks, failures, open_count() - start);
    close(base);
    chdir("/"); char c[1200]; snprintf(c, sizeof c, "/bin/rm -rf %s", place); if (strstr(place, "rush-sys-")) system(c);
    return failures != 0;
}
