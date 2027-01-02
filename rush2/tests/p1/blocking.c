// Reject receive and send timeouts independently in the loopback test.
#include <errno.h>
#include <sys/socket.h>
#include <sys/time.h>

static int fail_timeout(int fd, int level, int opt, const void *value, socklen_t size) {
    if (level == SOL_SOCKET && size == sizeof(struct timeval)) {
        const struct timeval *t = value;
        if ((opt == SO_RCVTIMEO && t->tv_usec == 37000) ||
            (opt == SO_SNDTIMEO && t->tv_usec == 41000)) {
            errno = EPERM;
            return -1;
        }
    }
    return setsockopt(fd, level, opt, value, size);
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } hook = {fail_timeout, setsockopt};
