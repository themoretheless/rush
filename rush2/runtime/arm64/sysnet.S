// Waiting for descriptors, queues of events, the network. Rules and numbers: sys.inc.
//
// Everything that may take long ends at a deadline or when the task is cancelled. There is one place where a
// thread sleeps because of a descriptor, rt__wait_fd; it tells the pool, so that other tasks go on meanwhile.
// The calls rt_io_* and rt_net_* want descriptors that do not wait by themselves (OPEN_NO_WAIT, sockets, pipes).
#include "sys.inc"

#define POLLIN 0x1
#define POLLOUT 0x4
#define POLLERR 0x8
#define POLLHUP 0x10
#define POLLNVAL 0x20

#ifdef __ELF__
#define SO_REUSEADDR 2
#define SO_ERROR 4
#define SO_BROADCAST 6
#define SO_SNDBUF 7
#define SO_RCVBUF 8
#define SO_KEEPALIVE 9
#define SO_REUSEPORT 15
#define SO_RCVTIMEO 20
#define SO_SNDTIMEO 21
#define TCP_KEEPALIVE 4                 // TCP_KEEPIDLE
#define IPV6_V6ONLY 26
#define AF_INET6 10
#define SOCKADDR_FAMILY 0
#define FAMILY_WORD(bytes, family) (family)
#define SOCKADDR_UN_BYTES 110
#define EAI_AGAIN -3
#define EAI_NODATA -5
#define EAI_NONAME -2
#define POLLRDHUP 0x2000                // the other side writes no more; macOS says POLLHUP
#else
#define SO_REUSEADDR 0x4
#define SO_KEEPALIVE 0x8
#define SO_BROADCAST 0x20
#define SO_REUSEPORT 0x200
#define SO_RCVTIMEO 0x1006
#define SO_SNDTIMEO 0x1005
#define SO_SNDBUF 0x1001
#define SO_RCVBUF 0x1002
#define SO_ERROR 0x1007
#define TCP_KEEPALIVE 0x10
#define IPV6_V6ONLY 27
#define AF_INET6 30
#define SOCKADDR_FAMILY 1               // the first byte is the size
#define FAMILY_WORD(bytes, family) ((bytes) | (family) << 8)
#define SOCKADDR_UN_BYTES 106
#define EAI_AGAIN 2
#define EAI_NODATA 7
#define EAI_NONAME 8
#define POLLRDHUP 0
#endif
#define IPPROTO_TCP 6
#define TCP_NODELAY 0x1
#define IPPROTO_IPV6 41
#define AF_UNIX 1
#define AF_INET 2
#define SOCKADDR_AREA 128               // sockaddr_storage
#define SOCKADDR_PORT 2
#define SOCKADDR_IN_HOST 4
#define SOCKADDR_IN_BYTES 16
#define SOCKADDR_IN6_HOST 8
#define SOCKADDR_IN6_SCOPE 24
#define SOCKADDR_IN6_BYTES 28
#define SOCKADDR_PATH 2                 // of sockaddr_un

#define SIG_DFL 0

// Looking up a name: shared by the task that asks and a thread that waits for the system
#define LOOKUP_STATE 0                  // 32 bits: 1 = the answer is there
#define LOOKUP_USERS 4                  // 32 bits: the last one frees it
#define LOOKUP_ANSWER 8                 // number of addresses or minus an error
#define LOOKUP_HOST 16
#define LOOKUP_ADDRS (LOOKUP_HOST + NAME_AREA)
#define LOOKUP_MOST 32
#define LOOKUP_BYTES (LOOKUP_ADDRS + LOOKUP_MOST * ADDR_BYTES)
#define PTHREAD_ATTR_AREA 64
// struct addrinfo
#define AI_FAMILY 4
#define AI_SOCKTYPE 8
#ifdef __ELF__
// glibc places ai_addr before ai_canonname. Darwin reverses them.
#define AI_ADDR 24
#else
#define AI_ADDR 32
#endif
#define AI_NEXT 40
#define AI_BYTES 48

// ---- waiting ------------------------------------------------------------------------------------------

// A thread that sleeps for a descriptor also watches a waker of its own, so that rt_cancel can wake it: a descriptor
// that can be read from after rt__waker_ring until rt__waker_calm. Reuse wakers while the wait set is active.
#define WAITERS_LOCK 0
#define WAITERS_KEPT 4                  // 32 bits: number of the wakers below
#define WAITERS_FIRST 8                 // those who sleep
#define WAITERS_WAKERS 16               // 32 bits each
#define WAKERS_KEPT 16
#define WAITERS_BYTES (WAITERS_WAKERS + 4 * WAKERS_KEPT)
#define WITHOUT_WAKER_MS 50

// Of one that sleeps, in the frame of rt__wait_fd
#define WAITER_POLL 0                   // two struct pollfd: the descriptor, the waker
#define WAITER_NEXT 16
#define WAITER_PREV 24                  // address of the word that points here
#define WAITER_WAKER 32
#define WAITER_BYTES 48

ZEROS Lwaiters, WAITERS_BYTES, 3

// w0 = descriptor, x1 = READY_READ and READY_WRITE, x2 = deadline -> x0 = READY_* bits, or minus an error:
// ETIMEDOUT, ECANCELED. With READY_SURE it goes on waiting when the task is asked to end. The deadline of a scope around the
// code is a way to ask
INNER rt__wait_fd
    PROBE
    FRAME_10 WAITER_BYTES
    mov w19, w0
    mov x21, x2
    mov w24, w1
    ubfx w9, w1, #0, #1                 // POLLIN is 1
    ubfx w10, w1, #1, #1
    orr w20, w9, w10, lsl #2
#ifdef __ELF__
    orr w20, w20, w9, lsl #13           // POLLRDHUP
#endif
    mov w25, #1                         // descriptors to look at
    mov w26, #0
    stp w19, w20, [sp, #WAITER_POLL]    // what happens is in the upper half of the second word
    tbnz w24, #6, 0f
    mov x0, x21
    bl _rt_deadline
    mov x21, x0
    bl _rt_cancelled
    cbnz w0, 8f
0:  mov x9, #FOREVER
    cmp x21, x9
    b.eq 12f
    bl _rt_now
    subs x9, x21, x0
    b.vs 1f
    b.le 1f
    NUMBER x10, 1000000
    cmp x9, x10
    b.lt 1f
12: strh wzr, [sp, #(WAITER_POLL + 6)]
    mov x0, sp
    mov w1, #1
    mov w2, #1
    bl _poll
    CHECKED_ONCE
    cmp x0, #0
    b.le 1f
    ldrh w9, [sp, #(WAITER_POLL + 6)]
    cbz w9, 1f
    mov x23, #-EBADF
    tbnz w9, #5, 10f
    and w10, w9, #POLLIN
    ubfx w11, w9, #2, #1
    orr w23, w10, w11, lsl #1
    mov w10, #(POLLERR | POLLHUP | POLLRDHUP)
    tst w9, w10
    b.eq 10f
    orr w23, w23, #READY_END
    b 10f
1:  tbnz w24, #6, 2f
    bl _rt_cancelled
    cbnz w0, 8f
2:  cbnz w26, 3f
    bl Lwaiter_enter
    cinc w25, w25, eq
    cset w26, ne
    add w26, w26, #1                    // 1: entered, 2: there is no waker left
    b 1b                                // it may have been asked to end before it was entered
3:  mov w22, #-1
    mov x9, #FOREVER
    cmp x21, x9
    b.eq 5f
    bl _rt_now
    mov w22, #0
    subs x9, x21, x0
    b.vs 4f
    b.le 4f
    NUMBER x10, 999999                  // milliseconds, rounded up: waking up early would only cost a round more
    add x9, x9, x10
    add x10, x10, #1
    udiv x9, x9, x10
    mov x10, #0x7fffffff
    cmp x9, x10
    csel x22, x9, x10, lo
5:  mov w9, #WITHOUT_WAKER_MS
    cmp w26, #2
    ccmp w22, w9, #0, eq                // unsigned, so -1 is long
    csel w22, w9, w22, hi               // then it looks up now and then
    bl _rt_block_begin
4:  strh wzr, [sp, #(WAITER_POLL + 6)]
    strh wzr, [sp, #(WAITER_POLL + 14)]
    mov x0, sp
    mov w1, w25
    mov w2, w22
    bl _poll
    CHECKED_ONCE
    mov x23, x0
    cbz w22, 6f
    bl _rt_block_end
6:  cmn x23, #EINTR
    b.eq 1b
    tbnz x23, #63, 7f
    ldrh w9, [sp, #(WAITER_POLL + 6)]
    cbz w9, 9f
    mov x23, #-EBADF
    tbnz w9, #5, 7f                     // POLLNVAL
    and w10, w9, #POLLIN
    ubfx w11, w9, #2, #1
    orr w23, w10, w11, lsl #1
    mov w10, #(POLLERR | POLLHUP | POLLRDHUP)
    tst w9, w10
    b.eq 7f
    orr w23, w23, #READY_END
7:  cmp w25, #1
    b.eq 10f
    bl Lwaiter_leave
10: mov x0, x23
    FRAME_10_END
    ret
8:  mov x23, #-ECANCELED
    b 7b
9:  // Nothing yet: somebody has woken it, or time is over
    cmp w25, #1
    b.eq 11f
    ldrh w9, [sp, #(WAITER_POLL + 14)]
    cbz w9, 11f
    ldr x0, [sp, #WAITER_WAKER]
    bl _rt__waker_calm
11: mov x23, #-ETIMEDOUT
    cbz w22, 7b                         // it was only a look, after the time was over
    b 1b

// The routines below work on the frame of rt__wait_fd, x9 = its sp

// Enters the thread among those who sleep. Flags: eq = done, ne = no waker could be made for it
LOCAL Lwaiter_enter
    mov x9, sp
    ENTER_6
    mov x19, x9
    ADDRESS x20, Lwaiters
    mov x0, x20
    bl _os_unfair_lock_lock
    ldr w9, [x20, #WAITERS_KEPT]
    cbz w9, 2f
    sub w9, w9, #1
    str w9, [x20, #WAITERS_KEPT]
    add x10, x20, #WAITERS_WAKERS
    ldr w21, [x10, w9, uxtw #2]
1:  mov w9, #POLLIN
    stp w21, w9, [x19, #(WAITER_POLL + 8)]
    str x21, [x19, #WAITER_WAKER]
    ldr x9, [x20, #WAITERS_FIRST]
    add x10, x20, #WAITERS_FIRST
    stp x9, x10, [x19, #WAITER_NEXT]
    str x19, [x20, #WAITERS_FIRST]
    cbz x9, 4f
    add x10, x19, #WAITER_NEXT
    str x10, [x9, #WAITER_PREV]
4:  mov x0, x20
    bl _os_unfair_lock_unlock
    dmb ish                             // it is entered before it looks whether it was asked to end
    cmp x0, x0
5:  LEAVE_6
    ret
2:  mov x0, x20                         // a new one, without the lock
    bl _os_unfair_lock_unlock
    bl _rt__waker_new
    mov x21, x0
    tbnz x0, #63, 3f
    mov x0, x20
    bl _os_unfair_lock_lock
    b 1b
3:  cmp x21, #0                         // ne
    b 5b

// The counterpart
LOCAL Lwaiter_leave
    mov x9, sp
    ENTER_6
    mov x19, x9
    ADDRESS x20, Lwaiters
    mov x0, x20
    bl _os_unfair_lock_lock
    ldp x9, x10, [x19, #WAITER_NEXT]
    str x9, [x10]
    cbz x9, 1f
    str x10, [x9, #WAITER_PREV]
1:  ldr x21, [x19, #WAITER_WAKER]
    ldr x10, [x20, #WAITERS_FIRST]
    cbz x10, 4f
    ldr w9, [x20, #WAITERS_KEPT]
    cmp w9, #WAKERS_KEPT
    b.eq 2f
    add x10, x20, #WAITERS_WAKERS
    str w21, [x10, w9, uxtw #2]
    add w9, w9, #1
    str w9, [x20, #WAITERS_KEPT]
    mov x21, #-1
2:  mov x0, x20
    bl _os_unfair_lock_unlock
    tbnz x21, #63, 3f
    mov x0, x21
    bl _close
3:  LEAVE_6
    ret

4:  // Last sleeper. Detach the idle descriptors before dropping the lock.
    sub sp, sp, #64
    ldr w22, [x20, #WAITERS_KEPT]
    str wzr, [x20, #WAITERS_KEPT]
    cbz w22, 6f
    add x10, x20, #WAITERS_WAKERS
    mov w9, w22
5:  sub w9, w9, #1
    ldr w11, [x10, w9, uxtw #2]
    str w11, [sp, w9, uxtw #2]
    cbnz w9, 5b
6:  mov x0, x20
    bl _os_unfair_lock_unlock
    mov w0, w21
7:  bl _close
    cbz w22, 8f
    sub w22, w22, #1
    ldr w0, [sp, w22, uxtw #2]
    b 7b
8:  add sp, sp, #64
    LEAVE_6
    ret

// Some tasks have been asked to end: everybody who sleeps for a descriptor looks whether he is meant. Part of rt_cancel
INNER rt__waiters_wake
    PROBE
    ENTER_6
    dmb ish                             // the wish comes before the look at the list
    ADDRESS x20, Lwaiters
    mov x0, x20
    bl _os_unfair_lock_lock
    ldr x19, [x20, #WAITERS_FIRST]
1:  cbz x19, 2f
    ldr x0, [x19, #WAITER_WAKER]
    bl _rt__waker_ring
    ldr x19, [x19, #WAITER_NEXT]
    b 1b
2:  mov x0, x20
    bl _os_unfair_lock_unlock
    LEAVE_6
    ret

// In the child of a fork: the wakers are those of the parent, and nobody else sleeps there. Part of rt_after_fork
INNER rt__waiters_forget
    ADDRESS x9, Lwaiters
    str xzr, [x9]                       // the lock and the number of wakers
    str xzr, [x9, #WAITERS_FIRST]
    ret

// rt_fd_ready(fd, what, deadline) -> READY_* bits. what: READY_READ, READY_WRITE or both
FUNC rt_fd_ready
    b _rt__wait_fd

// ---- reading and writing with a deadline ----------------------------------------------------------------

// rt_io_read(fd, to, n, deadline) -> bytes read, 0 = the other side has finished
FUNC rt_io_read
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #CHUNK
    cmp x2, x9
    csel x21, x2, x9, lo
    mov x22, x3
    bl _rt_cancelled
    cbnz w0, 3f
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _read
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.ne 2f
    mov x0, x19
    mov x1, #READY_READ
    mov x2, x22
    bl _rt__wait_fd
    tbz x0, #63, 1b
2:  LEAVE_6
    ret
3:  mov x0, #-ECANCELED
    b 2b

// rt_io_recv(fd, to, n) -> bytes read, 0 = EOF, or minus errno (for blocking sockets with SO_RCVTIMEO)
FUNC rt_io_recv
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #CHUNK
    cmp x2, x9
    csel x21, x2, x9, lo
    bl _rt_block_begin
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _read
    CHECKED_LONG 1b
    mov x22, x0
    bl _rt_block_end
    mov x0, x22
    LEAVE_6
    ret

// rt_io_put(fd, from, n) -> bytes that went, at least one, or minus an error: EAGAIN when there is no room now
FUNC rt_io_put
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x9, #CHUNK
    cmp x2, x9
    csel x21, x2, x9, lo
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _write
    CHECKED_LONG 1b
    LEAVE_6
    ret

// rt_io_write(fd, from, n, deadline) -> n: everything is written, or minus an error. After an error nobody
// knows how much arrived: the connection is of no more use
FUNC rt_io_write
    mov x5, x3
    mov x3, #0
    mov x4, #0
    b _rt_io_write2

// rt_io_write2(fd, a, bytes of a, b, bytes of b, deadline) -> bytes of both: two pieces that travel together
FUNC rt_io_write2
    FRAME_10 32
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x4
    mov x24, x5
    adds x25, x2, x4
    b.mi 7f
    b.vs 7f
    bl _rt_cancelled
    cbnz w0, 6f
1:  // At most CHUNK bytes at once, both pieces included
    mov x9, #CHUNK
    cmp x21, x9
    csel x10, x21, x9, lo
    sub x11, x9, x10
    cmp x23, x11
    csel x11, x23, x11, lo
    cbz x21, 2f
    cbz x11, 10f
    stp x20, x10, [sp]
    stp x22, x11, [sp, #16]
    mov w2, #2
    mov x0, x19
    mov x1, sp
    bl _writev
    b 11f
10: mov x0, x19
    mov x1, x20
    mov x2, x10
    bl _write
    b 11f
2:  cbz x23, 8f
    mov x0, x19
    mov x1, x22
    mov x2, x11
    bl _write
11: CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.eq 5f
    cmp x0, #0
    b.lt 9f
    b.eq 4f
    cmp x0, x21
    csel x9, x0, x21, lo                // so much of the first piece
    add x20, x20, x9
    sub x21, x21, x9
    sub x0, x0, x9
    add x22, x22, x0
    sub x23, x23, x0
    orr x9, x21, x23
    cbz x9, 8f
    b 1b
4:  mov x0, #-EIO
    b 9f
5:  mov x0, x19
    mov x1, #READY_WRITE
    mov x2, x24
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 9f
6:  mov x0, #-ECANCELED
    b 9f
7:  mov x0, #-EINVAL
    b 9f
8:  mov x0, x25
9:  FRAME_10_END
    ret

// ---- a task that belongs to a value ----
// The value owns a bell: a record with a scope of its own, in which the task is started. When the value closes, the task hears of it through its
// queue, and the closing ends when the task has. So the function that started it need not wait, and nothing that the task uses goes away under
// it. The record comes from malloc, because it is closed after a failure too
#define BELL_QUEUE 0
#define BELL_SCOPE 16
#define BELL_BYTES (BELL_SCOPE + SCOPE_BYTES)

// rt_bell_new(queue) -> bell. The queue belongs to the caller and has to live longer
FUNC rt_bell_new
    ENTER_6
    mov x19, x0
    mov x0, #BELL_BYTES
    bl _malloc
    cbz x0, 1f
    str x19, [x0, #BELL_QUEUE]
    LEAVE_6
    ret
1:  mov x0, #-ENOMEM
    LEAVE_6
    ret

// rt_bell_scope(bell) -> scope of the code: tasks that are started from now on belong to the bell, until rt_scope_back(scope). Around the scope
// of the bell is that of the task that runs, which lives longer than its values
FUNC rt_bell_scope
    ENTER_6
    mov x19, x0
    bl _rt__thread
    ldr x20, [x0, #THREAD_SCOPE]
    ldr x9, [x0, #THREAD_RUN]
    add x9, x9, #RUN_SCOPE
    str x9, [x0, #THREAD_SCOPE]
    add x0, x19, #BELL_SCOPE
    NUMBER x1, FOREVER
    bl _rt_scope_begin
    mov x0, x20
    LEAVE_6
    ret

// rt_bell_end(bell) -> 0: tells the task to end and waits until it has
FUNC rt_bell_end
    ENTER_6
    mov x19, x0
    ldr x0, [x19, #BELL_QUEUE]
    bl _rt_queue_wake
    bl _rt__thread
    mov x20, x0
    ldr x21, [x20, #THREAD_SCOPE]
    add x0, x19, #BELL_SCOPE
    str x0, [x20, #THREAD_SCOPE]
    bl _rt_scope_end
    str x21, [x20, #THREAD_SCOPE]
    mov x0, x19
    bl _free
    mov x0, #0
    LEAVE_6
    ret

// ---- signals of the process ------------------------------------------------------------------------------------

// rt_signal_default(signal) -> 0: it does again what the system does with it
FUNC rt_signal_default
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, #SIG_DFL
    bl _signal
    cmn x0, #1
    mov x0, #0
    b.ne 1f
    bl _rt__errno
1:  ldp x29, x30, [sp], #16
    ret

// ---- sockets ----------------------------------------------------------------------------------------------------

// x0 = ADDR record, x1 = area of SOCKADDR_AREA bytes -> x0 = bytes of the address of the system, or minus EINVAL.
// Changes x0, x9..x12 only
INNER rt__addr_system
    movi v16.2d, #0
    stp q16, q16, [x1]
    ldp x9, x10, [x0, #ADDR_FAMILY]
    lsr x11, x10, #16
    cbnz x11, 9f
    rev16 w10, w10
    strh w10, [x1, #SOCKADDR_PORT]
    cmp x9, #4
    b.eq 1f
    cmp x9, #6
    b.ne 9f
    mov w9, #FAMILY_WORD(SOCKADDR_IN6_BYTES, AF_INET6)
    strh w9, [x1]
    ldp x11, x12, [x0, #ADDR_HOST]
    stp x11, x12, [x1, #SOCKADDR_IN6_HOST]
    ldr x11, [x0, #ADDR_SCOPE]
    str w11, [x1, #SOCKADDR_IN6_SCOPE]
    mov x0, #SOCKADDR_IN6_BYTES
    ret
1:  mov w9, #FAMILY_WORD(SOCKADDR_IN_BYTES, AF_INET)
    strh w9, [x1]
    ldr w11, [x0, #ADDR_HOST]
    str w11, [x1, #SOCKADDR_IN_HOST]
    mov x0, #SOCKADDR_IN_BYTES
    ret
9:  mov x0, #-EINVAL
    ret

// x0 = address of the system, x1 = ADDR record, which may be 0. A family that is neither 4 nor 6 is told as 0.
// Changes x9..x12 only
LOCAL Lfrom_system
    cbz x1, 3f
    stp xzr, xzr, [x1, #ADDR_FAMILY]
    stp xzr, xzr, [x1, #ADDR_HOST]
    str xzr, [x1, #ADDR_SCOPE]
    ldrb w9, [x0, #SOCKADDR_FAMILY]
    ldrh w10, [x0, #SOCKADDR_PORT]
    rev16 w10, w10
    cmp w9, #AF_INET
    b.eq 1f
    cmp w9, #AF_INET6
    b.ne 3f
    mov x9, #6
    stp x9, x10, [x1, #ADDR_FAMILY]
    ldp x11, x12, [x0, #SOCKADDR_IN6_HOST]
    stp x11, x12, [x1, #ADDR_HOST]
    ldr w11, [x0, #SOCKADDR_IN6_SCOPE]
    str x11, [x1, #ADDR_SCOPE]
    ret
1:  mov x9, #4
    stp x9, x10, [x1, #ADDR_FAMILY]
    ldr w11, [x0, #SOCKADDR_IN_HOST]
    str x11, [x1, #ADDR_HOST]
3:  ret

// x0 = new socket or minus an error -> x0 = the same or another number, ready for this layer: it does not wait,
// is not inherited, and writing to somebody who left is an error, no signal
INNER rt__socket_ready
    tbnz x0, #63, 9f
    FRAME 16
    bl _rt__fd_high
    tbnz x0, #63, 1f
    mov x19, x0
    mov w1, #F_SETFD
    mov x2, #FD_CLOEXEC
    bl _rt__fcntl
    tbnz x0, #63, 2f
    mov x0, x19
    mov w1, #F_SETFL
    mov x2, #(O_NONBLOCK | O_RDWR)
    bl _rt__fcntl
    tbnz x0, #63, 2f
    mov x0, x19
    bl _rt__quiet_socket
    mov x0, x19
1:  FRAME_END
9:  ret
2:  mov x20, x0
    mov x0, x19
    bl _close
    mov x0, x20
    b 1b

// x0 = socket, w1 = level, w2 = option, x3 = value -> 0 or minus an error
LOCAL Lset_option
    sub sp, sp, #32
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    str x3, [sp]
    mov x3, sp
    mov w4, #4
    bl _setsockopt
    CHECKED_ONCE
    ldp x29, x30, [sp, #16]
    add sp, sp, #32
    ret

// rt_net_socket(family, kind) -> socket. family 4, 6, or 1 = inside the machine; kind 1: stream, 2: single messages
FUNC rt_net_socket
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w9, #AF_INET
    cmp x0, #4
    b.eq 1f
    mov w9, #AF_INET6
    cmp x0, #6
    b.eq 1f
    mov w9, #AF_UNIX
    cmp x0, #1
    b.ne 2f
1:  sub x10, x1, #1
    cmp x10, #1
    b.hi 2f
    mov w0, w9
    mov w2, #0
    bl _socket
    CHECKED_ONCE
    bl _rt__socket_ready
3:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 3b

// x0 = socket, x1 = address of the system, x2 = its bytes, x3 = deadline -> 0 the connection stands
INNER rt__connect
    FRAME 16
    mov x19, x0
    mov x20, x3
    bl _connect
    CHECKED_ONCE
    cbz x0, 3f
    cmn x0, #EISCONN
    b.eq 2f
    // After a signal the attempt goes on as well
    cmn x0, #EINPROGRESS
    b.eq 1f
    cmn x0, #EINTR
    b.eq 1f
    cmn x0, #EALREADY
    b.ne 3f
1:  mov x0, x19
    mov x1, #READY_WRITE
    mov x2, x20
    bl _rt__wait_fd
    tbnz x0, #63, 3f
    mov w9, #4
    stp wzr, w9, [sp]
    mov x0, x19
    mov w1, #SOL_SOCKET
    mov w2, #SO_ERROR
    mov x3, sp
    add x4, sp, #4
    bl _getsockopt
    CHECKED_ONCE
    cbnz x0, 3f
    ldrsw x0, [sp]
    neg x0, x0
#ifdef __ELF__
    // SO_ERROR carries a native errno even when getsockopt itself succeeded.
    bl _rt__error_own
#endif
    b 3f
2:  mov x0, #0
3:  FRAME_END
    ret

// rt_net_connect(socket, address, deadline) -> 0
FUNC rt_net_connect
    FRAME SOCKADDR_AREA
    mov x19, x0
    mov x20, x2
    mov x0, x1
    mov x1, sp
    bl _rt__addr_system
    tbnz x0, #63, 1f
    mov x2, x0
    mov x0, x19
    mov x1, sp
    mov x3, x20
    bl _rt__connect
1:  FRAME_END
    ret

// rt_net_bind(socket, address) -> 0
FUNC rt_net_bind
    FRAME SOCKADDR_AREA
    mov x19, x0
    mov x0, x1
    mov x1, sp
    bl _rt__addr_system
    tbnz x0, #63, 1f
    mov x2, x0
    mov x0, x19
    mov x1, sp
    bl _bind
    CHECKED_ONCE
1:  FRAME_END
    ret

// x0 = area of SOCKADDR_AREA bytes, x1 = path, x2 = its bytes -> x0 = bytes of the address or minus an error
LOCAL Lunix_address
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x2, [sp, #16]
    mov w9, #FAMILY_WORD(0, AF_UNIX)
    strh w9, [x0], #SOCKADDR_PATH
    mov x3, #(SOCKADDR_UN_BYTES - SOCKADDR_PATH)
    cbz x2, 2f
    bl _rt__area_fill
    cbnz x0, 1f
    ldr x0, [sp, #16]
    add x0, x0, #(SOCKADDR_PATH + 1)
1:  ldp x29, x30, [sp], #32
    ret
2:  mov x0, #-EINVAL
    b 1b

// rt_net_unix(path, n, waiting, deadline) -> socket of a connection inside of the machine. waiting 0: to the one that
// listens at this path; otherwise the socket listens there itself, with so many places in its queue
FUNC rt_net_unix
    FRAME SOCKADDR_AREA
    mov x19, x2
    mov x20, x3
    mov x2, x1
    mov x1, x0
    mov x0, sp
    bl Lunix_address
    tbnz x0, #63, 9f
    mov x21, x0
#ifndef __ELF__
    strb w21, [sp]                      // the size stands in front
#endif
    mov x0, #1
    mov x1, #1
    bl _rt_net_socket
    tbnz x0, #63, 9f
    mov x22, x0
    mov x1, sp
    cbz x19, 1f
    mov w2, w21
    bl _bind
    CHECKED_ONCE
    cbnz x0, 2f
    mov x0, x22
    mov x1, x19
    bl _rt_net_listen
    b 2f
1:  mov x2, x21
    mov x3, x20
    bl _rt__connect
    cmn x0, #EAGAIN                     // Linux: the queue of the listener is full. macOS refuses then
    mov x9, #-ECONNREFUSED
    csel x0, x9, x0, eq
2:  cbz x0, 3f
    mov x23, x0
    mov x0, x22
    bl _close
    mov x22, x23
3:  mov x0, x22
9:  FRAME_END
    ret

// rt_net_listen(socket, waiting) -> 0. waiting: how many connections may stand in the queue
FUNC rt_net_listen
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _listen
    CHECKED_ONCE
    ldp x29, x30, [sp], #16
    ret

// rt_net_accept(socket, address, deadline) -> socket of the next connection; address = who it is, or 0
FUNC rt_net_accept
    FRAME (SOCKADDR_AREA + 16)
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl _rt_cancelled
    cbnz w0, 4f
1:  mov w9, #SOCKADDR_AREA
    str w9, [sp, #SOCKADDR_AREA]
    str xzr, [sp]
    mov x0, x19
    mov x1, sp
    add x2, sp, #SOCKADDR_AREA
    bl _accept
    CHECKED 1b
    cmn x0, #ECONNABORTED               // it left again before its turn came
    b.eq 1b
    cmn x0, #EAGAIN
    b.ne 2f
    mov x0, x19
    mov x1, #READY_READ
    mov x2, x21
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 3f
2:  bl _rt__socket_ready
    tbnz x0, #63, 3f
    mov x22, x0
    mov x0, sp
    mov x1, x20
    bl Lfrom_system
    mov x0, x22
3:  FRAME_END
    ret
4:  mov x0, #-ECANCELED
    b 3b

// rt_net_send_to(socket, from, n, address, deadline) -> n: one message
FUNC rt_net_send_to
    FRAME SOCKADDR_AREA
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x4
    mov x0, x3
    mov x1, sp
    bl _rt__addr_system
    tbnz x0, #63, 2f
    mov x23, x0
1:  mov x0, x19
    mov x1, x20
    mov x2, x21
    mov w3, #0
    mov x4, sp
    mov w5, w23
    bl _sendto
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.ne 2f
    mov x0, x19
    mov x1, #READY_WRITE
    mov x2, x22
    bl _rt__wait_fd
    tbz x0, #63, 1b
2:  FRAME_END
    ret

// rt_net_read_from(socket, to, n, address, deadline) -> bytes of the next message; what does not fit is lost
FUNC rt_net_read_from
    FRAME (SOCKADDR_AREA + 16)
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x4
    bl _rt_cancelled
    cbnz w0, 4f
1:  mov w9, #SOCKADDR_AREA
    str w9, [sp, #SOCKADDR_AREA]
    str xzr, [sp]
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov w3, #0
    mov x4, sp
    add x5, sp, #SOCKADDR_AREA
    bl _recvfrom
    CHECKED_LONG 1b
    cmn x0, #EAGAIN
    b.ne 2f
    mov x0, x19
    mov x1, #READY_READ
    mov x2, x23
    bl _rt__wait_fd
    tbz x0, #63, 1b
    b 3f
2:  tbnz x0, #63, 3f
    mov x24, x0
    mov x0, sp
    mov x1, x22
    bl Lfrom_system
    mov x0, x24
3:  FRAME_END
    ret
4:  mov x0, #-ECANCELED
    b 3b

.macro WHOSE_ADDRESS name, function
FUNC \name
    FRAME (SOCKADDR_AREA + 16)
    mov x19, x1
    mov w9, #SOCKADDR_AREA
    str w9, [sp, #SOCKADDR_AREA]
    str xzr, [sp]
    mov x1, sp
    add x2, sp, #SOCKADDR_AREA
    bl \function
    CHECKED_ONCE
    cbnz x0, 1f
    mov x0, sp
    mov x1, x19
    bl Lfrom_system
    mov x0, #0
1:  FRAME_END
    ret
.endm

// rt_net_local(socket, address) -> 0: the address on this side, with the port the system chose
WHOSE_ADDRESS rt_net_local, _getsockname
// rt_net_peer(socket, address) -> 0: the address of the other side
WHOSE_ADDRESS rt_net_peer, _getpeername

// rt_net_shut(socket, how) -> 0. how 1: no more reading, 2: no more writing, 3: both
FUNC rt_net_shut
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub x1, x1, #1
    cmp x1, #2
    b.hi 2f
    bl _shutdown
    CHECKED_ONCE
1:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 1b

CONSTANTS
.p2align 2
Loptions: // level, option
    .short IPPROTO_TCP, TCP_NODELAY     // 1: small pieces leave at once
    .short SOL_SOCKET, SO_REUSEADDR     // 2: the address may still have old connections
    .short SOL_SOCKET, SO_REUSEPORT     // 3: several listeners share it
    .short SOL_SOCKET, SO_KEEPALIVE     // 4: a silent connection is tested, 5 says after how many seconds
    .short IPPROTO_TCP, TCP_KEEPALIVE
    .short SOL_SOCKET, SO_RCVBUF        // 6, 7: bytes the system keeps for the program
    .short SOL_SOCKET, SO_SNDBUF
    .short IPPROTO_IPV6, IPV6_V6ONLY    // 8: no IPv4 through this socket
    .short SOL_SOCKET, SO_BROADCAST     // 9
#define OPTIONS 9

// rt_net_option(socket, which, value) -> 0
FUNC rt_net_option
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub x9, x1, #1
    cmp x9, #OPTIONS
    b.hs 2f
    mov x3, x2
    ADDRESS x10, Loptions
    add x10, x10, x9, lsl #2
    ldrh w1, [x10]
    ldrh w2, [x10, #2]
    bl Lset_option
1:  ldp x29, x30, [sp], #16
    ret
2:  mov x0, #-EINVAL
    b 1b

// x19 = socket. The frame holds the requested timeval, both old values and a socklen_t.
.macro GET_TIMEOUT option, offset
    mov x0, x19
    mov w1, #SOL_SOCKET
    mov w2, #\option
    add x3, sp, #\offset
    add x4, sp, #48
    mov w9, #16
    str w9, [x4]
    bl _getsockopt
    CHECKED_ONCE
.endm

.macro SET_TIMEOUT option, offset
    mov x0, x19
    mov w1, #SOL_SOCKET
    mov w2, #\option
    add x3, sp, #\offset
    mov w4, #16
    bl _setsockopt
    CHECKED_ONCE
.endm

// rt_net_blocking(socket, timeout_ms) -> 0 or minus errno. A nonpositive timeout disables it.
// Clear O_NONBLOCK last so a failed setsockopt cannot change how the descriptor waits.
FUNC rt_net_blocking
    FRAME 64
    mov x19, x0
    mov x20, x1
    mov w1, #F_GETFL
    mov x2, #0
    bl _rt__fcntl
    tbnz x0, #63, 2f
    bic x21, x0, #O_NONBLOCK
    GET_TIMEOUT SO_RCVTIMEO, 16
    cbnz x0, 2f
    GET_TIMEOUT SO_SNDTIMEO, 32
    cbnz x0, 2f
    mov x9, #0
    mov x10, #0
    cmp x20, #0
    b.le 1f
    mov x11, #1000
    udiv x9, x20, x11
    msub x10, x9, x11, x20
    mul x10, x10, x11
1:  stp x9, x10, [sp]
    SET_TIMEOUT SO_RCVTIMEO, 0
    cbnz x0, 2f
    SET_TIMEOUT SO_SNDTIMEO, 0
    cbnz x0, 3f
    mov x0, x19
    mov w1, #F_SETFL
    mov x2, x21
    bl _rt__fcntl
    cbz x0, 2f
    // Best effort rollback of the options, preserving the first error.
    mov x22, x0
    SET_TIMEOUT SO_SNDTIMEO, 32
    b 4f
3:  mov x22, x0
4:  SET_TIMEOUT SO_RCVTIMEO, 16
    mov x0, x22
2:  FRAME_END
    ret

// ---- names of machines ----------------------------------------------------------------------------------------------

// rt_net_lookup(host, n, out, most, deadline) -> number of addresses, best first, with port 0; or minus ERR_NO_HOST,
// ERR_LOOKUP. The system function for this cannot be interrupted, so a thread of its own waits for it: when nobody wants
// the answer any more, the thread frees what is left
FUNC rt_net_lookup
    FRAME_10 (PTHREAD_ATTR_AREA + 32)
    mov x19, x2
    mov x20, x3
    mov x21, x4
    mov x23, x0
    mov x24, x1
    bl _rt_cancelled
    cbnz w0, 7f
    mov x0, #1
    mov x1, #LOOKUP_BYTES
    bl _calloc
    cbz x0, 6f
    mov x22, x0
    add x0, x22, #LOOKUP_HOST
    mov x1, x23
    mov x2, x24
    mov x3, #NAME_AREA
    bl _rt__area_fill
    mov x25, x0
    cbnz x0, 5f
    mov w9, #2
    str w9, [x22, #LOOKUP_USERS]
    add x0, sp, #16
    bl _pthread_attr_init
    add x0, sp, #16
    mov w1, #DETACHED
    bl _pthread_attr_setdetachstate
    mov x0, sp
    bl _rt_signals_block                // the new thread gets no signals
    add x0, sp, #8
    add x1, sp, #16
    ADDRESS x2, Llookup
    mov x3, x22
    bl _pthread_create
    sxtw x25, w0
    mov x0, sp
    bl _rt_signals_restore
    add x0, sp, #16
    bl _pthread_attr_destroy
    neg x25, x25
    cbnz x25, 5f                        // the only user is this one
1:  add x9, x22, #LOOKUP_STATE
    ldar w9, [x9]
    cbnz w9, 3f
    bl _rt_cancelled
    mov x25, #-ECANCELED
    cbnz w0, 4f
    mov x2, #FOREVER
    cmp x21, x2
    b.eq 2f
    bl _rt_now
    mov x25, #-ETIMEDOUT
    subs x2, x21, x0
    b.vs 4f
    b.le 4f
2:  add x0, x22, #LOOKUP_STATE
    mov w1, #0
    bl _rt_wait
    b 1b
3:  ldr x25, [x22, #LOOKUP_ANSWER]
    tbnz x25, #63, 4f
    cmp x25, x20
    csel x25, x25, x20, lt
    mov w9, #ADDR_BYTES
    mul x2, x25, x9
    mov x0, x19
    add x1, x22, #LOOKUP_ADDRS
    bl _memcpy
4:  mov x0, x22
    bl Llookup_leave
    b 8f
5:  mov x0, x22
    bl _free
8:  mov x0, x25
9:  FRAME_10_END
    ret
6:  mov x0, #-ENOMEM
    b 9b
7:  mov x0, #-ECANCELED
    b 9b

// x0 = record: this side does not need it any more
LOCAL Llookup_leave
    add x9, x0, #LOOKUP_USERS
    mov w10, #-1
    ldaddal w10, w11, [x9]
    cmp w11, #1
    b.ne 1f
    b _free
1:  ret

// The thread: x0 = record
LOCAL Llookup
    FRAME (AI_BYTES + 16)
    mov x19, x0
    movi v16.2d, #0
    stp q16, q16, [sp]
    str q16, [sp, #32]
    mov w9, #1                          // one entry for each address, not one for each kind of socket
    str w9, [sp, #AI_SOCKTYPE]
    str xzr, [sp, #AI_BYTES]
    add x0, x19, #LOOKUP_HOST
    mov x1, #0
    mov x2, sp
    add x3, sp, #AI_BYTES
    bl _getaddrinfo
    mov x20, #-ERR_NO_HOST
    cbz w0, 1f
    cmp w0, #EAI_NONAME
    b.eq 4f
    cmp w0, #EAI_NODATA
    b.eq 4f
    mov x20, #-ERR_LOOKUP
    b 4f
1:  ldr x21, [sp, #AI_BYTES]
    mov x20, #0
    add x22, x19, #LOOKUP_ADDRS
2:  cbz x21, 3f
    cmp x20, #LOOKUP_MOST
    b.eq 3f
    ldr x0, [x21, #AI_ADDR]
    ldr x21, [x21, #AI_NEXT]
    cbz x0, 2b
    mov x1, x22
    bl Lfrom_system
    ldr x9, [x22, #ADDR_FAMILY]
    cbz x9, 2b
    add x22, x22, #ADDR_BYTES
    add x20, x20, #1
    b 2b
3:  ldr x0, [sp, #AI_BYTES]
    cbz x0, 5f
    bl _freeaddrinfo
5:  cmp x20, #0
    mov x9, #-ERR_NO_HOST
    csel x20, x9, x20, eq
4:  str x20, [x19, #LOOKUP_ANSWER]
    add x9, x19, #LOOKUP_STATE
    mov w10, #1
    stlr w10, [x9]
    add x0, x19, #LOOKUP_STATE
    mov w1, #1
    bl _rt_wake
    mov x0, x19
    bl Llookup_leave
    mov x0, #0
    FRAME_END
    ret
