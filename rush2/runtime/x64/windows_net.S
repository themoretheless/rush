// TCP streams for Windows. Descriptors carry SOCKET_BIT and use closesocket,
// never CloseHandle. A live stream or listener owns one WSAStartup reference.
// Readiness and deadlines use the same wait loop as pipes (windows_wait.S).
#include "sys.inc"

#define AF_INET 2
#define AF_INET6 23
#define SOL_SOCKET 65535
#define SO_ERROR 0x1007
#define SOCKADDR_SIZE 32
#define FIONBIO 0x8004667e
#define WSA_OVERLAPPED_NO_INHERIT 0x81

// Winsock's BSD errors 10004..10071 use the same numbers as system.inc
// plus WSABASEERR. Keep errors outside that interval distinct.
INNER rt__sock_failure
    ENTER
    sub rsp, 32
    WIN WSAGetLastError
    leave
    jmp rt__sock_error

INNER rt__sock_error
    cmp eax, 10004
    jb 1f
    cmp eax, 10071
    ja 1f
    sub eax, 10000
    neg rax
    ret
1:  add eax, ERRNO_OWN
    neg rax
    ret

INNER rt__sock_start
    ENTER
    sub rsp, 32 + 416                  // WSADATA, 408 bytes on x64
    mov ecx, 0x0202
    lea rdx, [rsp + 32]
    WIN WSAStartup
    leave
    test eax, eax
    jnz rt__sock_error
    ret

// rdi is the original result. Balance the start also on a failed open.
INNER rt__sock_finish
    ENTER
    sub rsp, 48
    mov [rsp + 32], rdi
    WIN WSACleanup
    mov rax, [rsp + 32]
    leave
    ret

INNER rt__sock_close
    btr rdi, SOCKET_BIT
    ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN closesocket
    test eax, eax
    jz 1f
    call rt__sock_failure
1:  mov rdi, rax
    leave
    jmp rt__sock_finish

// rdi = new SOCKET. Adopt the handle, or close and drop its reference.
INNER rt__sock_adopt
    ENTER_5 48
    mov rbx, rdi
    mov rcx, rdi
    mov edx, 1                          // HANDLE_FLAG_INHERIT, also after accept
    xor r8d, r8d
    WIN SetHandleInformation
    test eax, eax
    jz 1f
    mov rcx, rbx
    mov edx, FIONBIO
    mov dword ptr [rsp + 32], 1
    lea r8, [rsp + 32]
    WIN ioctlsocket
    test eax, eax
    jnz 2f
    mov rax, rbx
    bts rax, SOCKET_BIT
    jmp 9f
1:  call rt__failed
    jmp 3f
2:  call rt__sock_failure
3:  mov r12, rax
    mov rdi, rbx
    call rt__sock_close
    mov rax, r12
9:  LEAVE_5 48
    ret

// rt_net_socket(family, kind). Only IP stream sockets are supported.
FUNC rt_net_socket
    PROBE
    cmp rsi, 1
    jne 8f
    cmp rdi, 4
    je 1f
    cmp rdi, 6
    jne 8f
1:  ENTER_5 48
    mov rbx, rdi
    call rt__sock_start
    test rax, rax
    js 9f
    mov ecx, AF_INET
    mov eax, AF_INET6
    cmp ebx, 4
    cmovne ecx, eax
    mov edx, 1                          // SOCK_STREAM
    mov r8d, 6                          // IPPROTO_TCP
    xor r9d, r9d
    mov dword ptr [rsp + 32], 0
    mov dword ptr [rsp + 40], WSA_OVERLAPPED_NO_INHERIT
    WIN WSASocketW
    cmp rax, -1
    je 2f
    mov rdi, rax
    call rt__sock_adopt
    jmp 9f
2:  call rt__sock_failure
    mov rdi, rax
    call rt__sock_finish
9:  LEAVE_5 48
    ret
8:  FAIL ENOTSUP
    ret

// rdi = RawAddr, rsi = sockaddr area. Return its size or zero.
INNER rt__sock_address
    xor eax, eax
    mov [rsi], rax
    mov [rsi + 8], rax
    mov dx, [rdi + ADDR_PORT]
    rol dx, 8
    mov [rsi + 2], dx
    cmp qword ptr [rdi + ADDR_FAMILY], 4
    jne 1f
    mov word ptr [rsi], AF_INET
    mov edx, [rdi + ADDR_HOST]
    mov [rsi + 4], edx
    mov eax, 16
    ret
1:  cmp qword ptr [rdi + ADDR_FAMILY], 6
    jne 2f
    mov word ptr [rsi], AF_INET6
    movdqu xmm0, [rdi + ADDR_HOST]
    movdqu [rsi + 8], xmm0
    mov edx, [rdi + ADDR_SCOPE]
    mov [rsi + 24], edx
    mov eax, 28
2:  ret

// rdi = sockaddr, rsi = RawAddr, rdx = bytes.
INNER rt__sock_raw
    cmp edx, 16
    jb 8f
    cmp word ptr [rdi], AF_INET
    jne 1f
    mov qword ptr [rsi + ADDR_FAMILY], 4
    mov eax, [rdi + 4]
    mov [rsi + ADDR_HOST], rax
    mov qword ptr [rsi + ADDR_HOST + 8], 0
    mov qword ptr [rsi + ADDR_SCOPE], 0
    jmp 2f
1:  cmp edx, 28
    jb 8f
    cmp word ptr [rdi], AF_INET6
    jne 8f
    mov qword ptr [rsi + ADDR_FAMILY], 6
    movdqu xmm0, [rdi + 8]
    movdqu [rsi + ADDR_HOST], xmm0
    mov eax, [rdi + 24]
    mov [rsi + ADDR_SCOPE], rax
2:  movzx eax, word ptr [rdi + 2]
    rol ax, 8
    mov [rsi + ADDR_PORT], rax
    xor eax, eax
    ret
8:  FAIL EINVAL
    ret

// select with a zero timeout. Only one entry of each fd_set (count,
// padding, SOCKET[64]) is in use. A failed connect signals exceptfds,
// a successful connect signals writefds. The caller checks SO_ERROR.
#define READ_SET 48
#define WRITE_SET 568
#define EXCEPT_SET 1088
#define INTERVAL 1608
INNER rt__sock_ready
    ENTER_5 1616
    btr rdi, SOCKET_BIT
    mov qword ptr [rsp + INTERVAL], 0
    lea rax, [rsp + INTERVAL]
    mov [rsp + 32], rax
    xor ecx, ecx
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    mov [rsp + READ_SET], rcx
    mov [rsp + WRITE_SET], rcx
    mov [rsp + EXCEPT_SET], rcx
    test esi, READY_READ
    jz 1f
    lea rdx, [rsp + READ_SET]
    mov dword ptr [rdx], 1
    mov [rdx + 8], rdi
1:  test esi, READY_WRITE
    jz 2f
    lea r8, [rsp + WRITE_SET]
    mov dword ptr [r8], 1
    mov [r8 + 8], rdi
    lea r9, [rsp + EXCEPT_SET]
    mov dword ptr [r9], 1
    mov [r9 + 8], rdi
2:  WIN select
    test eax, eax
    js 8f
    jz 9f
    mov eax, [rsp + READ_SET]
    mov ecx, [rsp + WRITE_SET]
    lea eax, [rax + rcx * 2]
    mov ecx, [rsp + EXCEPT_SET]
    lea eax, [rax + rcx * 4]
    jmp 9f
8:  call rt__sock_failure
9:  LEAVE_5 1616
    ret

// rt_net_connect(socket, address, deadline)
FUNC rt_net_connect
    PROBE
    ENTER_5 80
    mov rbx, rdi
    mov r12, rdx
    mov rdi, rsi
    lea rsi, [rsp + 48]
    call rt__sock_address
    test eax, eax
    jz 7f
    mov rcx, rbx
    btr rcx, SOCKET_BIT
    lea rdx, [rsp + 48]
    mov r8d, eax
    WIN connect
    test eax, eax
    jz 9f
    call rt__sock_failure
    cmp rax, -EAGAIN
    je 1f
    cmp rax, -EINPROGRESS
    jne 9f
1:  mov rdi, rbx
    mov esi, READY_WRITE
    mov rdx, r12
    call rt__wait_fd
    test rax, rax
    js 9f
    mov r13, rax
    mov rcx, rbx
    btr rcx, SOCKET_BIT
    mov edx, SOL_SOCKET
    mov r8d, SO_ERROR
    lea r9, [rsp + 48]
    mov dword ptr [rsp + 52], 4
    lea rax, [rsp + 52]
    mov [rsp + 32], rax
    WIN getsockopt
    test eax, eax
    jnz 8f
    mov eax, [rsp + 48]
    test eax, eax
    jz 2f
    call rt__sock_error
    jmp 9f
2:  test r13d, READY_WRITE
    jnz 9f
    FAIL ECONNREFUSED
    jmp 9f
7:  FAIL EINVAL
    jmp 9f
8:  call rt__sock_failure
9:  LEAVE_5 80
    ret

// rt_net_bind(socket, address)
FUNC rt_net_bind
    PROBE
    ENTER_5 64
    mov rbx, rdi
    mov rdi, rsi
    lea rsi, [rsp + 32]
    call rt__sock_address
    test eax, eax
    jz 8f
    mov rcx, rbx
    btr rcx, SOCKET_BIT
    lea rdx, [rsp + 32]
    mov r8d, eax
    WIN bind
    test eax, eax
    jz 9f
    call rt__sock_failure
    jmp 9f
8:  FAIL EINVAL
9:  LEAVE_5 64
    ret

FUNC rt_net_listen
    PROBE
    ENTER
    sub rsp, 32
    mov rcx, rdi
    btr rcx, SOCKET_BIT
    mov edx, esi
    WIN listen
    test eax, eax
    jz 1f
    call rt__sock_failure
1:  leave
    ret

// rt_net_accept(listener, peer address, deadline)
FUNC rt_net_accept
    PROBE
    ENTER_5 80
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
1:  mov rdi, rbx
    mov esi, READY_READ
    mov rdx, r13
    call rt__wait_fd
    test rax, rax
    js 9f
    mov rcx, rbx
    btr rcx, SOCKET_BIT
    lea rdx, [rsp + 48]
    mov dword ptr [rsp + 32], SOCKADDR_SIZE
    lea r8, [rsp + 32]
    WIN accept
    cmp rax, -1
    jne 2f
    call rt__sock_failure
    cmp rax, -EAGAIN
    je 1b
    jmp 9f
2:  mov r14, rax
    lea rdi, [rsp + 48]
    mov rsi, r12
    mov edx, [rsp + 32]
    call rt__sock_raw
    test rax, rax
    js 8f
    call rt__sock_start
    test rax, rax
    js 8f
    mov rdi, r14
    call rt__sock_adopt
    jmp 9f
8:  mov r15, rax
    mov rcx, r14
    WIN closesocket
    mov rax, r15
9:  LEAVE_5 80
    ret

.macro SOCKET_NAME name, fn
FUNC \name
    PROBE
    ENTER_5 80
    mov rbx, rsi
    mov rcx, rdi
    btr rcx, SOCKET_BIT
    lea rdx, [rsp + 48]
    mov dword ptr [rsp + 32], SOCKADDR_SIZE
    lea r8, [rsp + 32]
    WIN \fn
    test eax, eax
    jnz 1f
    lea rdi, [rsp + 48]
    mov rsi, rbx
    mov edx, [rsp + 32]
    call rt__sock_raw
    jmp 2f
1:  call rt__sock_failure
2:  LEAVE_5 80
    ret
.endm
SOCKET_NAME rt_net_local, getsockname
SOCKET_NAME rt_net_peer, getpeername

FUNC rt_net_shut
    PROBE
    ENTER
    sub rsp, 32
    mov rcx, rdi
    btr rcx, SOCKET_BIT
    lea edx, [rsi - 1]
    WIN shutdown
    test eax, eax
    jz 1f
    call rt__sock_failure
1:  leave
    ret

// rt_net_option(socket, which, value). Use an exclusive bind: SO_REUSEADDR
// on Windows would let another process claim an active listener.
FUNC rt_net_option
    PROBE
    ENTER
    sub rsp, 48
    mov rcx, rdi
    btr rcx, SOCKET_BIT
    mov [rsp + 40], edx
    mov edx, SOL_SOCKET
    mov r8d, -5                         // SO_EXCLUSIVEADDRUSE
    cmp rsi, 2
    je 5f
    mov r8d, 8                          // SO_KEEPALIVE
    cmp rsi, 4
    je 5f
    mov r8d, 0x1002                     // SO_RCVBUF
    cmp rsi, 6
    je 5f
    mov r8d, 0x1001                     // SO_SNDBUF
    cmp rsi, 7
    je 5f
    mov edx, 41
    mov r8d, 27                         // IPV6_V6ONLY
    cmp rsi, 8
    je 5f
    mov edx, 6
    mov r8d, 1                          // TCP_NODELAY
    cmp rsi, 1
    je 5f
    FAIL ENOTSUP
    jmp 9f
5:  lea r9, [rsp + 40]
    mov dword ptr [rsp + 32], 4
    WIN setsockopt
    test eax, eax
    jz 9f
    call rt__sock_failure
9:  leave
    ret

// recv/send use signed, 32-bit sizes and may complete a prefix.
.macro SOCKET_IO name, fn
INNER \name
    ENTER
    sub rsp, 32
    mov rcx, rdi
    btr rcx, SOCKET_BIT
    mov r8d, 0x7fffffff
    cmp rdx, r8
    cmovb r8, rdx
    mov rdx, rsi
    xor r9d, r9d
    WIN \fn
    test eax, eax
    jns 1f
    call rt__sock_failure
1:  leave
    ret
.endm
SOCKET_IO rt__sock_read, recv
SOCKET_IO rt__sock_write, send

// A plain net.Socket owns a null TLS resource. TLS is unavailable on
// this target. Only releasing an empty TLS resource can succeed.
FUNC rt_ssl_free_ssl
    xor eax, eax
    test rdi, rdi
    jz 1f
    FAIL ENOTSUP
1:  ret
