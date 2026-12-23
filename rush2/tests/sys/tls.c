// rt_tls_open against a server on this machine (tls_server.py). Built twice: as it is delivered, where the certificate of the test must be
// refused, and with TLS_TEST, where a hook adds the authority of the test to those that the system trusts; all other checks stay as they are.
//   tls FOLDER PORT_GOOD PORT_OTHER_NAME PORT_OLD PORT_SILENT
#include <Security/Security.h>
#include <Security/SecProtocolOptions.h>
#include <arpa/inet.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
typedef struct { long family, port; unsigned char host[16]; long scope; } Addr;
extern long rt_tls_open(const char *host, long n, long port, Addr *a, long count, long deadline), rt_now(void);
extern long rt_io_read(long fd, void *to, long n, long deadline), rt_io_write(long fd, const void *from, long n, long deadline);
#define SECOND 1000000000l
static long checks, bad;
#define CHECK(x) do { checks++; if (!(x)) { bad++; printf("line %d: %s\n", __LINE__, #x); } } while (0)
static Addr here = {4, 0, {127, 0, 0, 1}, 0}, nobody = {4, 0, {127, 0, 0, 77}, 0};
#ifdef TLS_TEST
static const char *folder;
void tls_test_options(sec_protocol_options_t o) {
    sec_protocol_options_set_verify_block(o, ^(sec_protocol_metadata_t m, sec_trust_t t, sec_protocol_verify_complete_t done) {
        (void)m;
        char path[1000]; snprintf(path, sizeof path, "%s/ca.der", folder); static unsigned char d[8192];
        FILE *f = fopen(path, "rb"); long n = fread(d, 1, sizeof d, f); fclose(f);
        CFDataRef data = CFDataCreate(0, d, n); SecCertificateRef ca = SecCertificateCreateWithData(0, data);
        CFArrayRef list = CFArrayCreate(0, (const void **)&ca, 1, &kCFTypeArrayCallBacks); SecTrustRef ref = sec_trust_copy_ref(t);
        SecTrustSetAnchorCertificates(ref, list); SecTrustSetAnchorCertificatesOnly(ref, false);
        done(SecTrustEvaluateWithError(ref, 0));
        CFRelease(ref); CFRelease(list); CFRelease(ca); CFRelease(data);
    }, dispatch_get_global_queue(0, 0));
}
#endif
__attribute__((unused)) static int sockets(void) { int n = 0; struct stat s; for (int i = 3; i < 4096; i++) n += !fstat(i, &s) && S_ISSOCK(s.st_mode); return n; }
static long open_at(const char *host, long port, Addr *a, long count, long seconds) { return rt_tls_open(host, strlen(host), port, a, count, rt_now() + seconds * SECOND); }
#ifdef TLS_TEST
static long good;
// The server sends back what it gets, and closes when a line `end` comes
static void *talk(void *arg) {
    long mark = (long)arg; char out[100], in[100]; int n = snprintf(out, 100, "hello %ld\n", mark);
    long fd = open_at("localhost", good, &here, 1, 60);
    if (fd < 0) return (void *)fd;
    long got = 0, r = rt_io_write(fd, out, n, rt_now() + 60 * SECOND);
    while (r > 0 && got < n && (r = rt_io_read(fd, in + got, 100 - got, rt_now() + 60 * SECOND)) > 0) got += r;
    r = got == n && !memcmp(in, out, n) ? 0 : -1;
    close(fd); return (void *)r;
}
struct Flood { long fd, n; };
static void *flood(void *arg) {
    struct Flood *f = arg; static char b[1 << 20]; for (int i = 0; i < 1 << 20; i++) b[i] = i * 7;
    for (long left = f->n; left > 0; left -= 1 << 20) if (rt_io_write(f->fd, b, 1 << 20, rt_now() + 60 * SECOND) < 0) return (void *)1;
    return 0;
}
#endif
int main(int argc, char **argv) {
    (void)argc;
    long port = atol(argv[2]), other = atol(argv[3]), old = atol(argv[4]), silent = atol(argv[5]);
#ifndef TLS_TEST
    (void)other; (void)old;
    CHECK(open_at("localhost", port, &here, 1, 30) == -1005);           // nobody knows this authority
    Addr two[2] = {here, here};
    CHECK(open_at("localhost", port, two, 2, 30) == -1005);
#else
    folder = argv[1]; good = port;
    int before = sockets();
    for (int round = 0; round < 3; round++) {
        CHECK(!talk((void *)1l));
        CHECK(open_at("localhost", other, &here, 1, 30) == -1005);     // the certificate is for another name
        CHECK(open_at("localhost", old, &here, 1, 30) == -1005);       // it is no longer valid
        CHECK(open_at("127.0.0.1", port, &here, 1, 30) == -1005);      // and not for the number
    }
    long fd = open_at("localhost", port, &here, 1, 30); char b[100]; CHECK(fd > 2);
    CHECK(rt_io_write(fd, "bye\nend\n", 8, rt_now() + 30 * SECOND) == 8);
    long n = 0, r; while ((r = rt_io_read(fd, b + n, 100 - n, rt_now() + 30 * SECOND)) > 0) n += r;
    CHECK(r == 0 && n == 8 && !memcmp(b, "bye\nend\n", 8)); close(fd);
    fd = open_at("localhost", port, &here, 1, 30); CHECK(rt_io_read(fd, b, 100, rt_now() + SECOND / 5) == -ETIMEDOUT); close(fd);
    // 64 MB there and back, while the reader is slow at the beginning
    fd = open_at("localhost", port, &here, 1, 30); struct Flood f = {fd, 64 << 20}; pthread_t t; long s = rt_now();
    pthread_create(&t, 0, flood, &f); usleep(200000); static unsigned char in[1 << 18]; long all = 0, wrong = 0;
    while (all < f.n && (r = rt_io_read(fd, in, sizeof in, rt_now() + 60 * SECOND)) > 0) { for (long i = 0; i < r; i++) wrong += in[i] != (unsigned char)(((all + i) & 0xfffff) * 7); all += r; }
    void *x; pthread_join(t, &x); CHECK(!x && all == f.n && !wrong); double e = (rt_now() - s) / 1e9; close(fd);
    enum { M = 100 }; pthread_t many[M]; s = rt_now(); long failed = 0;
    for (long i = 0; i < M; i++) pthread_create(&many[i], 0, talk, (void *)i);
    for (int i = 0; i < M; i++) { pthread_join(many[i], &x); failed += x != 0; }
    CHECK(!failed); printf("64 MB there and back in %.2f s, %d connections at once in %.2f s\n", e, M, (rt_now() - s) / 1e9);
    // One that is closed while bytes are on their way
    for (int i = 0; i < 20; i++) { fd = open_at("localhost", port, &here, 1, 30); CHECK(fd > 0); static char z[100000]; rt_io_write(fd, z, 100000, rt_now() + SECOND * 30); if (i & 1) rt_io_read(fd, b, 100, rt_now() + SECOND * 30); close(fd); }
    long until = rt_now() + 20 * SECOND; while (sockets() > before && rt_now() < until) usleep(20000);
    CHECK(sockets() <= before);
#endif
    CHECK(open_at("localhost", silent, &here, 1, 1) == -ETIMEDOUT);     // takes the connection and says nothing
    CHECK(open_at("localhost", 1, &here, 1, 30) == -ECONNREFUSED);
    CHECK(open_at("", port, &here, 1, 30) == -EINVAL && rt_tls_open("a\0b", 3, port, &here, 1, rt_now()) == -EINVAL && open_at("localhost", 70000, &here, 1, 30) == -EINVAL);
    CHECK(rt_tls_open("localhost", 9, port, &here, 0, rt_now()) == -EINVAL); (void)nobody;
    printf("tls: %ld checks, %ld failed\n", checks, bad); return bad != 0;
}
