// What the harness needs on Linux. The numbers of errors are those of macOS on every system (docs/system.md); this file is the last one
// that is included, so they replace those of Linux
#include <pty.h>
#include <sys/syscall.h>
#define st_mtimespec st_mtim
#define UNLINKED_DIRECTORY EISDIR
#define SOCKET_PATH_MOST 108
#define TEMP "/tmp"
#define SH_FOUND 11                     // /usr/bin/sh
static int renamex_np(const char *a, const char *b, unsigned how) { return (int)syscall(SYS_renameat2, AT_FDCWD, a, AT_FDCWD, b, how); }
#undef EAGAIN
#define EAGAIN 35
#undef ELOOP
#define ELOOP 62
#undef ENAMETOOLONG
#define ENAMETOOLONG 63
#undef ENOTEMPTY
#define ENOTEMPTY 66
#undef ENOTSUP
#define ENOTSUP 45
#undef ETIMEDOUT
#define ETIMEDOUT 60
#undef ECANCELED
#define ECANCELED 89
#undef ECONNREFUSED
#define ECONNREFUSED 61
#define ENOTCAPABLE 107
