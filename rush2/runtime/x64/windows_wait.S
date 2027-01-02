// Waiting for descriptors on Windows. Rules and numbers: sys.inc. Contract: docs/system.md.
//
// A pipe of Windows cannot be waited for: the system only says how much there is in it now. So a thread looks, and sleeps between
// the looks, longer and longer up to a tick of the system clock. The end of a program is waited for, because its handle can be;
// what a program wrote before its end is in the pipes then
#include "sys.inc"

#define LOOKS_BUSY 40                   // looks that follow each other at once
#define NAP 1                           // milliseconds; the clock of the system makes up to 15 of them
#define FULL_LOOKS 48                   // after so many looks a full pipe is tried all the same, see rt__ready

// rdi = descriptor, esi = READY_READ, READY_WRITE, edx = looks that found nothing -> eax = READY_* that hold now, 0 = none
#define PIPE_STATUS 40                  // frame: arguments, struct IO_STATUS_BLOCK, struct FILE_PIPE_LOCAL_INFORMATION
#define PIPE_FACTS 56
INNER rt__ready
    bt rdi, SOCKET_BIT
    jc rt__sock_ready
    ENTER_5 96
    mov r12d, esi
    mov r13d, edx
    call rt__fd_handle
    mov rbx, rax
    mov rcx, rax
    WIN GetFileType
    cmp eax, 3
    je 2f
    test eax, eax
    jz 1f
    mov eax, r12d                       // files and consoles: the call itself waits
    and eax, READY_READ + READY_WRITE
    jmp 9f
1:  mov rcx, rbx                        // a program
    xor edx, edx
    WIN WaitForSingleObject
    mov ecx, eax
    xor eax, eax
    cmp ecx, 0x102                      // it still runs
    je 9f
    mov eax, READY_READ
    test ecx, ecx
    jz 9f
    mov eax, r12d                       // nothing at all: the call itself tells the error
    and eax, READY_READ + READY_WRITE
    or eax, READY_END
    jmp 9f
2:  mov rcx, rbx
    lea rdx, [rsp + PIPE_STATUS]
    lea r8, [rsp + PIPE_FACTS]
    mov r9d, 40
    mov dword ptr [rsp + 32], 24        // FilePipeLocalInformation
    WIN NtQueryInformationFile
    test eax, eax
    js 5f
    xor eax, eax
    mov ecx, [rsp + PIPE_FACTS + 32]    // 3 = the other side is there
    test r12d, READY_READ
    jz 3f
    cmp dword ptr [rsp + PIPE_FACTS + 20], 0
    jne 4f
    cmp ecx, 3
    je 9f
    mov eax, READY_READ + READY_END
    jmp 9f
4:  mov eax, READY_READ
    jmp 9f
    // The room in a pipe is told without what the other side is about to read. It may say 0 although the reader waits
3:  cmp ecx, 3
    mov ecx, READY_WRITE + READY_END
    cmovne eax, ecx
    jne 9f
    cmp dword ptr [rsp + PIPE_FACTS + 28], 0
    jne 31f
    cmp r13d, FULL_LOOKS
    jb 9f
31: mov eax, READY_WRITE
    jmp 9f
5:  mov eax, r12d                       // it cannot be asked: the call itself finds out
    and eax, READY_READ + READY_WRITE
    or eax, READY_END
9:  LEAVE_5 96
    ret

// rdi = handle of a program or 0, rsi = deadline, edx = looks so far: sleeps a little -> eax = 0, or minus an error: ETIMEDOUT
INNER rt__nap
    ENTER_5 32
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14d, 100
    mov rax, FOREVER
    cmp r12, rax
    je 1f
    call rt_now
    mov rcx, r12
    sub rcx, rax
    jle 8f
    mov rax, rcx
    xor edx, edx
    mov ecx, 1000000
    div rcx
    inc rax
    cmp rax, r14
    cmovb r14, rax
1:  test rbx, rbx
    jnz 3f
    cmp r13d, LOOKS_BUSY
    jae 2f
    WIN SwitchToThread
    jmp 7f
2:  mov ecx, NAP
    WIN Sleep
    jmp 7f
3:  mov rcx, rbx
    mov edx, r14d
    cmp r13d, LOOKS_BUSY
    jae 4f
    xor edx, edx
4:  WIN WaitForSingleObject
7:  xor eax, eax
    jmp 9f
8:  mov rax, -ETIMEDOUT
9:  LEAVE_5 32
    ret

// rdi = descriptor, esi = READY_*, rdx = deadline -> rax = READY_* that hold, or minus an error: ETIMEDOUT, ECANCELED. While it waits the
// thread does not count as one that computes
INNER rt__wait_fd
    ENTER_5 16
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    xor edx, edx
    call rt__ready
    test eax, eax
    jnz 9f
    call rt_block_begin
    xor r14d, r14d                      // looks
    xor r15d, r15d                      // a program: its handle
    bt rbx, SOCKET_BIT
    jc 1f
    mov rcx, rbx
    call rt__waitable
    cmovnz r15, rbx
1:  test r12d, READY_SURE
    jnz 2f
    call rt_cancelled
    test eax, eax
    mov rax, -ECANCELED
    jnz 8f
2:  mov rdi, r15
    mov rsi, r13
    mov edx, r14d
    call rt__nap
    test rax, rax
    js 8f
    cmp r14d, 1000
    adc r14d, 0
    mov rdi, rbx
    mov esi, r12d
    mov edx, r14d
    call rt__ready
    test eax, eax
    jz 1b
8:  mov rbx, rax
    call rt_block_end
    mov rax, rbx
9:  LEAVE_5 16
    ret

// rcx = descriptor -> flags: not zero = the handle of a program
INNER rt__waitable
    ENTER
    sub rsp, 32
    mov rdi, rcx
    call rt__fd_handle
    mov rcx, rax
    WIN GetFileType
    cmp eax, 0
    sete al
    test al, al
    leave
    ret

// rt_fd_ready(fd, what, deadline) -> READY_* that hold, or minus an error
FUNC rt_fd_ready
    PROBE
    jmp rt__wait_fd

// rt_io_read(fd, to, n, deadline) -> bytes read, 0 = the end
FUNC rt_io_read
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
1:  mov rdi, rbx
    mov esi, READY_READ
    mov rdx, r14
    call rt__wait_fd
    test rax, rax
    js 9f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    bt rdi, SOCKET_BIT
    jnc 2f
    call rt__sock_read
    cmp rax, -EAGAIN
    je 1b
    jmp 9f
2:  call rt_fd_read
9:  LEAVE_5
    ret

// rt_io_recv(fd, to, n) -> bytes read, 0 = the end
FUNC rt_io_recv
    PROBE
    bt rdi, SOCKET_BIT
    jc rt__sock_read
    jmp rt_fd_read

// rt_net_blocking(socket, timeout_ms) -> 0 or minus errno (not supported on Windows x64 yet)
FUNC rt_net_blocking
    mov rax, -EINVAL
    ret

// rt_io_put(fd, from, n) -> bytes there was room for now, or minus an error: EAGAIN when there was none
FUNC rt_io_put
    PROBE
    bt rdi, SOCKET_BIT
    jc rt__sock_write
    ENTER_5 96
    mov r12, rsi
    mov r13, rdx
    mov r15, rdi
    call rt__fd_handle
    mov rbx, rax
    mov rcx, rax
    WIN GetFileType
    cmp eax, 3
    jne 5f
    mov rcx, rbx
    lea rdx, [rsp + PIPE_STATUS]
    lea r8, [rsp + PIPE_FACTS]
    mov r9d, 40
    mov dword ptr [rsp + 32], 24
    WIN NtQueryInformationFile
    test eax, eax
    js 5f
    mov eax, [rsp + PIPE_FACTS + 28]
    mov r14, r13
    cmp r13, rax
    cmova r13, rax                      // so much goes in without waiting
    test eax, eax
    jnz 5f
    // Perhaps the reader waits for more than there is room: one page is tried without waiting
    mov edi, 1                          // PIPE_NOWAIT
    call Lpipe_way
    mov rcx, rbx
    mov rdx, r12
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    mov qword ptr [rsp + 32], 0
    mov r8d, 4096
    cmp r14, r8
    cmovb r8, r14
    WIN WriteFile
    mov r14d, [rsp + 40]
    test eax, eax
    jnz 1f
    call rt__failed
    mov r14, rax
1:  xor edi, edi
    call Lpipe_way
    mov rax, r14
    test rax, rax
    mov rcx, -EAGAIN
    cmovz rax, rcx
    jmp 9f
5:  mov rdi, r15
    mov rsi, r12
    mov rdx, r13
    call rt_fd_write
9:  LEAVE_5 96
    ret

// rbx = handle of a pipe, edi = 0 or PIPE_NOWAIT
LOCAL Lpipe_way
    ENTER
    sub rsp, 48
    mov [rsp + 32], edi
    mov rcx, rbx
    lea rdx, [rsp + 32]
    xor r8d, r8d
    xor r9d, r9d
    WIN SetNamedPipeHandleState
    leave
    ret

// rt_io_write(fd, from, n, deadline) -> n: everything is written, or minus an error
FUNC rt_io_write
    PROBE
    ENTER_5 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov [rsp], rdx
1:  mov rax, [rsp]
    test r13, r13
    jz 9f
    mov rdi, rbx
    mov esi, READY_WRITE
    mov rdx, r14
    call rt__wait_fd
    test rax, rax
    js 9f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call rt_io_put
    cmp rax, -EAGAIN
    je 1b
    test rax, rax
    js 9f
    add r12, rax
    sub r13, rax
    jmp 1b
9:  LEAVE_5 16
    ret

// rt_io_write2(fd, a, na, b, nb, deadline) -> na + nb: two pieces behind each other
FUNC rt_io_write2
    PROBE
    ENTER_5 16
    mov rbx, rdi
    mov r12, rcx
    mov r13, r8
    mov r14, r9
    mov [rsp], rdx
    mov rcx, r9
    call rt_io_write
    test rax, rax
    js 9f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call rt_io_write
    test rax, rax
    js 9f
    add rax, [rsp]
9:  LEAVE_5 16
    ret

// ---- queues --------------------------------------------------------------------------------------------------------------
// One thread that waits for several descriptors. A lock, because rt_queue_wake comes from other threads

#define WATCHES 256
#define WATCH_FD 0                      // a row: descriptor, READY_* (0 = the row is free), token, looks that found nothing
#define WATCH_WHAT 8
#define WATCH_TOKEN 16
#define WATCH_LOOKS 24
#define WATCH_BYTES 32
#define QUEUE_LOCK 0
#define QUEUE_WOKEN 4                   // 32 bits
#define QUEUE_ROWS 8                    // rows in use, the free ones between them included
#define QUEUE_HEAD 16

// rt_queue_new() -> queue, a descriptor for rt_fd_close
FUNC rt_queue_new
    PROBE
    ENTER
    mov edi, QUEUE_HEAD + WATCHES * WATCH_BYTES
    call rt__heap_take
    test rax, rax
    jz 1f
    bts rax, QUEUE_BIT
    pop rbp
    ret
1:  FAIL ENOMEM
    pop rbp
    ret

// rt_queue_watch(queue, fd, what, token) -> 0
FUNC rt_queue_watch
    PROBE
    btr rdi, QUEUE_BIT
    jnc 8f
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call rt__lock_take
    lea rcx, [rbx + QUEUE_HEAD]
    mov rdx, [rbx + QUEUE_ROWS]
    xor r8d, r8d                        // a free row
1:  test rdx, rdx
    jz 3f
    cmp qword ptr [rcx + WATCH_WHAT], 0
    cmove r8, rcx
    je 2f
    cmp [rcx + WATCH_FD], r12           // the same once more: the new token counts
    jne 2f
    mov rax, [rcx + WATCH_WHAT]
    xor rax, r13
    test eax, READY_READ + READY_WRITE
    cmovz r8, rcx
    jz 4f
2:  add rcx, WATCH_BYTES
    dec rdx
    jmp 1b
3:  test r8, r8
    jnz 4f
    mov rax, -ENOMEM
    cmp qword ptr [rbx + QUEUE_ROWS], WATCHES
    jae 5f
    inc qword ptr [rbx + QUEUE_ROWS]
    mov r8, rcx
4:  mov [r8 + WATCH_FD], r12
    mov [r8 + WATCH_WHAT], r13
    mov [r8 + WATCH_TOKEN], r14
    mov qword ptr [r8 + WATCH_LOOKS], 0
    xor eax, eax
5:  mov r12, rax
    mov rdi, rbx
    call rt__lock_give
    mov rax, r12
    LEAVE_5
    ret
8:  FAIL EBADF
    ret

// rt_queue_forget(queue, fd, what) -> 0
FUNC rt_queue_forget
    PROBE
    btr rdi, QUEUE_BIT
    jnc 8f
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    call rt__lock_take
    lea rcx, [rbx + QUEUE_HEAD]
    mov rdx, [rbx + QUEUE_ROWS]
1:  test rdx, rdx
    jz 3f
    cmp [rcx + WATCH_FD], r12
    jne 2f
    test [rcx + WATCH_WHAT], r13
    jz 2f
    mov qword ptr [rcx + WATCH_WHAT], 0
2:  add rcx, WATCH_BYTES
    dec rdx
    jmp 1b
3:  mov rdi, rbx
    call rt__lock_give
    xor eax, eax
    LEAVE_5
    ret
8:  FAIL EBADF
    ret

// rt_queue_wake(queue) -> 0: the thread that waits gets an event READY_WAKE
FUNC rt_queue_wake
    btr rdi, QUEUE_BIT
    mov dword ptr [rdi + QUEUE_WOKEN], 1
    xor eax, eax
    ret

// rt_queue_signal(queue, signal, token): Windows has no signals
FUNC rt_queue_signal
    FAIL ENOTSUP
    ret

// rt_queue_wait(queue, out, most, deadline) -> number of events HAPPENED_*, or minus an error
FUNC rt_queue_wait
    PROBE
    btr rdi, QUEUE_BIT
    jnc 8f
    ENTER_5 48
    mov rbx, rdi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    mov [rsp + 16], rcx
    mov qword ptr [rsp + 24], 0         // looks
    call rt_block_begin
1:  mov rdi, rbx
    call rt__lock_take
    xor r12d, r12d                      // events
    xor r13d, r13d                      // row
    mov qword ptr [rsp + 32], 0         // a program that can be waited for
    xor eax, eax
    xchg [rbx + QUEUE_WOKEN], eax
    test eax, eax
    jz 2f
    mov r8, [rsp]
    mov qword ptr [r8 + HAPPENED_TOKEN], 0
    mov qword ptr [r8 + HAPPENED_WHAT], READY_WAKE
    mov qword ptr [r8 + HAPPENED_COUNT], 1
    mov qword ptr [r8 + HAPPENED_WHO], 0
    inc r12
2:  cmp r13, [rbx + QUEUE_ROWS]
    jae 5f
    cmp r12, [rsp + 8]
    jae 5f
    mov r14, r13
    shl r14, 5
    lea r14, [rbx + r14 + QUEUE_HEAD]
    inc r13
    mov r15, [r14 + WATCH_WHAT]
    test r15, r15
    jz 2b
    mov rdi, [r14 + WATCH_FD]
    mov esi, r15d
    mov rdx, [r14 + WATCH_LOOKS]
    call rt__ready
    test eax, eax
    jnz 3f
    inc qword ptr [r14 + WATCH_LOOKS]
    cmp qword ptr [rsp + 32], 0
    jne 2b
    mov rcx, [r14 + WATCH_FD]
    call rt__waitable
    jz 2b
    mov rax, [r14 + WATCH_FD]
    mov [rsp + 32], rax
    jmp 2b
3:  mov qword ptr [r14 + WATCH_LOOKS], 0
    mov r8, r12
    shl r8, 5
    add r8, [rsp]
    mov rcx, [r14 + WATCH_TOKEN]
    mov [r8 + HAPPENED_TOKEN], rcx
    mov ecx, eax
    mov [r8 + HAPPENED_WHAT], rcx
    mov qword ptr [r8 + HAPPENED_COUNT], 0
    mov rcx, [r14 + WATCH_FD]
    mov [r8 + HAPPENED_WHO], rcx
    inc r12
    test r15d, READY_ONCE
    jz 2b
    mov qword ptr [r14 + WATCH_WHAT], 0
    jmp 2b
5:  mov rdi, rbx
    call rt__lock_give
    test r12, r12
    jnz 7f
    call rt_cancelled
    test eax, eax
    mov r12, -ECANCELED
    jnz 7f
    // The program is waited for a moment only, because the pipes have to be looked at
    mov rdx, [rsp + 24]
    inc qword ptr [rsp + 24]
    mov rdi, [rsp + 32]
    mov rsi, [rsp + 16]
    call rt__nap_short
    mov r12, rax
    test rax, rax
    js 7f
    jmp 1b
7:  call rt_block_end
    mov rax, r12
    LEAVE_5 48
    ret
8:  FAIL EBADF
    ret

// As rt__nap, but never longer than a tick
INNER rt__nap_short
    ENTER_5 32
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor edi, edi
    test rbx, rbx
    jz 1f
    cmp r13, LOOKS_BUSY
    jb 1f
    mov rax, FOREVER
    cmp r12, rax
    je 2f
    call rt_now
    cmp rax, r12
    jge 3f
2:  mov rcx, rbx
    mov edx, NAP
    WIN WaitForSingleObject
    xor eax, eax
    jmp 9f
3:  mov rax, -ETIMEDOUT
    jmp 9f
1:  mov rsi, r12
    mov edx, r13d
    call rt__nap
9:  LEAVE_5 32
    ret
