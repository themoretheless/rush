// The system layer as C sees it: docs/system.md. Every call goes through sys_call, which compares the registers
// that a routine has to leave alone.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>

typedef int64_t i64;
typedef uint64_t u64;
typedef uint32_t u32;

enum { E_NO_HOST = 1001, E_LOOKUP = 1002, E_LOCKED = 1003, E_TRUST = 1005, E_TLS = 1006, E_KIND = 1007, E_NAMES = 1008, E_SERVER = 1009 };
enum { O_READ = 1, O_WRITE = 2, O_END = 4, O_MAKE = 8, O_NEW = 16, O_CUT = 32, O_DIR = 64, O_LAST = 128, O_NOWAIT = 256, O_ANY = 512 };
enum { K_OTHER, K_FILE, K_DIR, K_LINK, K_PIPE, K_SOCKET, K_DEVICE };
enum { R_READ = 1, R_WRITE = 2, R_END = 4, R_ONCE = 8, R_WAKE = 16, R_SIGNAL = 32 };
#define FOREVER INT64_MAX

typedef struct { i64 kind, size, modified, accessed, changed, created, id, device, links, mode, user, group, allocated; } Info;
typedef struct { i64 kind, size, modified, id, bytes; char name[]; } Entry;
typedef struct { i64 family, port; unsigned char host[16]; i64 scope; } Addr;
typedef struct { i64 token, what, count, who; } Event;
typedef struct { const char *at; i64 n; } Text;
typedef struct { Text program; Text *args; i64 arg_count; Text *env; i64 env_count, place, in, out, err, how; } Start;
typedef struct { char *text; i64 bytes, kind, fds[4]; } Answer;

i64 sys_call(void *fn, ...) __attribute__((visibility("default")));
i64 sys_call7(void *fn, u64 a, u64 b, u64 c, u64 d, u64 e, u64 f, u64 g) 
#ifdef __APPLE__
    __asm("_sys_call");
#else
    __asm("sys_call");
#endif
#define A1(a, ...) (u64)(a)
#define PICK(x) (u64)(x)
#define C0(f) sys_call7((void *)f, 0, 0, 0, 0, 0, 0, 0)
#define C1(f, a) sys_call7((void *)f, PICK(a), 0, 0, 0, 0, 0, 0)
#define C2(f, a, b) sys_call7((void *)f, PICK(a), PICK(b), 0, 0, 0, 0, 0)
#define C3(f, a, b, c) sys_call7((void *)f, PICK(a), PICK(b), PICK(c), 0, 0, 0, 0)
#define C4(f, a, b, c, d) sys_call7((void *)f, PICK(a), PICK(b), PICK(c), PICK(d), 0, 0, 0)
#define C5(f, a, b, c, d, e) sys_call7((void *)f, PICK(a), PICK(b), PICK(c), PICK(d), PICK(e), 0, 0)
#define C6(f, a, b, c, d, e, g) sys_call7((void *)f, PICK(a), PICK(b), PICK(c), PICK(d), PICK(e), PICK(g), 0)
#define C7(f, a, b, c, d, e, g, h) sys_call7((void *)f, PICK(a), PICK(b), PICK(c), PICK(d), PICK(e), PICK(g), PICK(h))

#define ALL(X) \
    X(rt_answer_drop) X(rt_answer_wait) X(rt_any_info) X(rt_any_open) X(rt_ask) X(rt_channel) X(rt_channel_is) X(rt_clock_cpu) \
    X(rt_dir_read) X(rt_env_at) X(rt_env_text) X(rt_error_text) X(rt_fact) X(rt_fd_adopt) X(rt_fd_close) X(rt_fd_cut) X(rt_fd_info) \
    X(rt_fd_is_term) X(rt_fd_limit) X(rt_fd_mode) X(rt_fd_path) X(rt_fd_read) X(rt_fd_read_at) X(rt_fd_ready) X(rt_fd_seek) \
    X(rt_fd_sync) X(rt_fd_write) X(rt_fd_write_at) X(rt_file_advise) X(rt_file_clone) X(rt_file_map) X(rt_file_unmap) X(rt_here) \
    X(rt_io_put) X(rt_io_read) X(rt_io_recv) X(rt_io_write) X(rt_io_write2) X(rt_link_read) X(rt_name_clone) X(rt_name_info) X(rt_name_make) X(rt_name_open) \
    X(rt_name_remove) X(rt_name_rename) X(rt_net_accept) X(rt_net_bind) X(rt_net_connect) X(rt_net_listen) X(rt_net_local) \
    X(rt_net_lookup) X(rt_net_option) X(rt_net_blocking) X(rt_net_peer) X(rt_net_read_from) X(rt_net_send_to) X(rt_net_shut) X(rt_net_socket) \
    X(rt_net_unix) X(rt_path_open) X(rt_pipe) X(rt_private_dir) X(rt_proc_end) X(rt_proc_id) X(rt_proc_signal) X(rt_proc_start) \
    X(rt_proc_wait) X(rt_proc_watch) X(rt_program_find) X(rt_queue_forget) X(rt_queue_new) X(rt_queue_signal) X(rt_queue_wait) X(rt_queue_wake) \
    X(rt_queue_watch) X(rt_real_path) X(rt_bound) X(rt_stream_new) X(rt_stream_put) X(rt_stream_flush) X(rt_stream_close) X(rt_stream_fd) X(rt_file_map_into) X(rt_rights) X(rt_rights_set) X(rt_secret_new) X(rt_secret_close) X(rt_wipe) X(rt_signal_default) X(rt_term_raw) X(rt_term_restore) \
    X(rt_term_size) X(rt_zone_local) X(rt_zone_read)
#define DECLARE(name) extern void name(void);
ALL(DECLARE)

// Of the runtime
typedef struct Task { _Alignas(16) char region[48]; u32 state, waiters; void (*fn)(void *); void *env; u64 rest[246]; } Task;
extern const u64 sys_task_trap;                     // where its failure stands
extern const u64 sys_task_bytes;                    // TASK_BYTES of rt.inc: the harness makes records that are larger than needed
typedef struct { _Alignas(16) u64 word[6]; } Region;
void rt_region_free(Region *r);
void *rt_region_close(Region *r, void (*fn)(void), i64 value);
void rt_panic(const char *text, i64 n); i64 rt_trap_text(void *trap, char *out, i64 room);
void rt_uses_begin(void *record); void rt_uses_end(void *record);
int rt_run(Task *t, void (*fn)(void *), void *env);
void rt_spawn(Task *t);
int rt_join(Task *t);
void rt_cancel(Task *t);
int rt_cancelled(void);
int rt_is_finished(Task *t);
void rt_yield(void);
void rt_spin(void);
i64 rt_now(void);
void rt_threads_set(i64 n);

static int failures, checks;
#define CHECK(c) do { checks++; if (!(c)) { failures++; fprintf(stderr, "%s:%d: not true: %s\n", __FILE__, __LINE__, #c); } } while (0)
#define SAME(a, b) do { checks++; i64 a_ = (i64)(a), b_ = (i64)(b); if (a_ != b_) { failures++; fprintf(stderr, "%s:%d: %s is %lld, not %lld\n", __FILE__, __LINE__, #a, (long long)a_, (long long)b_); } } while (0)
#define MS 1000000ll
