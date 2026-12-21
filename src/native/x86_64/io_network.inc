// Darwin stream descriptors. The caller owns a successful descriptor and
// drives completion through io_poll and io_socket. Errors are negative errno.
#define NET_AF4          2
#define NET_AF6          30
#define NET_TCP          6
#define NET_STREAM       1
#define NET_UDP          17
#define NET_DGRAM        2
#define NET_UDP_LISTEN   -1
#define NET_UDP_DIAL     -2
#define NET_SOL_SOCKET   0xffff
#define NET_REUSEADDR    4
#define NET_NOSIGPIPE    0x1022
#define NET_ERROR        0x1007
#define NET_NODELAY      1
#define NET_NUMERICHOST  4
#define NET_NOROUTE      65

// Shared with the parent side of an io_spawn socket pair. Preserve existing
// file status flags. Return libc's status, leaving errno for the caller.
LcloseOnExec:
    movl $2,%esi                    // F_SETFD
    movl $1,%edx                    // FD_CLOEXEC
    xorl %eax,%eax
    jmp _fcntl
LstreamSetup:
    pushq %rdi
    callq LcloseOnExec
    testl %eax,%eax
    jnz 1f
    movl (%rsp),%edi
    movl $NET_SOL_SOCKET,%esi
    movl $NET_NOSIGPIPE,%edx
    callq LsocketEnable
    testl %eax,%eax
    jnz 1f
    movl (%rsp),%edi
    movl $3,%esi                    // F_GETFL
    xorl %eax,%eax
    callq _fcntl
    testl %eax,%eax
    js 1f
    movl (%rsp),%edi
    movl $4,%esi                    // F_SETFL
    movl %eax,%edx
    orl $SYS_O_NONBLOCK,%edx
    xorl %eax,%eax
    callq _fcntl
1:  popq %rdi
    retq

// edi = fd, esi = listener backlog or zero for a connected stream.
LtcpSetup:
    pushq %rsi
    callq LstreamSetup
    popq %rsi
    testl %eax,%eax
    jnz 2f
    testl %esi,%esi
    jz 1f
    movl $NET_SOL_SOCKET,%esi
    movl $NET_REUSEADDR,%edx
    jmp LsocketEnable
1:  movl $NET_TCP,%esi
    movl $NET_NODELAY,%edx
LsocketEnable:
    pushq $1
    movq %rsp,%rcx
    movl $4,%r8d
    callq _setsockopt
    addq $8,%rsp
2:  retq

// A numeric address needs no resolver or heap memory. Reuse the scratch
// sockaddr as addrinfo hints only on the fallback path (names, IPv6 scope).
#define NET_HEAD 48
#define NET_HOST 64
#define NET_FRAME (NET_HOST+1040)
Llisten:
    leaq -1(%rdx),%rax
    cmpq $4095,%rax
    ja Linvalid
    jmp LnetAddress
Ldial:
    testq %rsi,%rsi
    jz Linvalid
    xorl %edx,%edx
LnetAddress:
    cmpq $65535,%rsi
    ja Linvalid
    movq (%rdi),%rax
    cmpq $1024,%rax
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $NET_FRAME,%rsp
    movl %edx,%r13d
    movl %esi,%r12d
    rolw $8,%r12w
    leaq NET_HOST(%rsp),%rsi
    callq LpackName
    testq %rax,%rax
    jnz LtcpDone
    pxor %xmm0,%xmm0
    movdqa %xmm0,(%rsp)
    movdqa %xmm0,16(%rsp)
    leaq NET_HOST(%rsp),%rsi
    leaq 8(%rsp),%rdx
    callq LnumericIp
    testq %rax,%rax
    jnz LnetResolve
    cmpl $4,%ecx
    jne 1f
    movl 8(%rsp),%eax
    movl %eax,4(%rsp)
    movl $0,8(%rsp)
    movb $16,(%rsp)
    movb $NET_AF4,1(%rsp)
    jmp 2f
1:  movb $28,(%rsp)
    movb $NET_AF6,1(%rsp)
2:  movq %rsp,%rdi
    callq LnetOpen
    jmp LtcpDone

LnetResolve:
    pxor %xmm0,%xmm0
    movdqa %xmm0,(%rsp)
    movdqa %xmm0,16(%rsp)
    movdqa %xmm0,32(%rsp)
    testl %r13d,%r13d
    jz 1f
    cmpl $NET_UDP_DIAL,%r13d
    je 1f
    // A listener never uses DNS, including failed numeric conversions.
    movl $NET_NUMERICHOST,(%rsp)
1:  movl $NET_STREAM,8(%rsp)
    movl $NET_TCP,12(%rsp)
    testl %r13d,%r13d
    jns 2f
    movl $NET_DGRAM,8(%rsp)
    movl $NET_UDP,12(%rsp)
2:  leaq NET_HOST(%rsp),%rdi
    xorl %esi,%esi
    movq %rsp,%rdx
    leaq NET_HEAD(%rsp),%rcx
    callq _getaddrinfo
    testl %eax,%eax
    movq $-NET_NOROUTE,%rax
    jnz LtcpDone
    movq NET_HEAD(%rsp),%rbx
    testq %rbx,%rbx
    jz LtcpDone
LtcpNext:
    movq 32(%rbx),%rdi               // ai_addr
    testq %rdi,%rdi
    jz 1f
    movl 16(%rbx),%ecx               // ai_addrlen
    cmpl $16,%ecx
    jb 1f
    cmpb (%rdi),%cl
    jne 1f
    movzbl 1(%rdi),%edx
    cmpl 4(%rbx),%edx               // ai_family
    jne 1f
    cmpl $NET_AF4,%edx
    jne 2f
    cmpl $16,%ecx
    jne 1f
    jmp 3f
2:  cmpl $NET_AF6,%edx
    jne 1f
    cmpl $28,%ecx
    jne 1f
3:  callq LnetOpen
    testq %rax,%rax
    jns LtcpRelease
1:  movq 40(%rbx),%rbx              // ai_next
    testq %rbx,%rbx
    jnz LtcpNext
LtcpRelease:
    movq %rax,%r12
    movq NET_HEAD(%rsp),%rdi
    callq _freeaddrinfo
    movq %r12,%rax
LtcpDone:
    addq $NET_FRAME,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq

// rdi = checked sockaddr, r12w = network-order port, r13d = backlog.
LnetOpen:
    movw %r12w,2(%rdi)
    pushq %rbx
    pushq %rdi
    subq $8,%rsp
    movzbl 1(%rdi),%edi
    movl $NET_STREAM,%esi
    movl $NET_TCP,%edx
    testl %r13d,%r13d
    jns 6f
    movl $NET_DGRAM,%esi
    movl $NET_UDP,%edx
6:  callq _socket
    callq Lresult32
    testq %rax,%rax
    js 4f
    movl %eax,%ebx
    movl %ebx,%edi
    movl %r13d,%esi
    testl %esi,%esi
    jns 6f
    callq LstreamSetup
    testl %eax,%eax
    jnz 3f
    cmpl $NET_UDP_DIAL,%r13d
    je 7f
    movl %ebx,%edi
    movl $NET_SOL_SOCKET,%esi
    movl $NET_REUSEADDR,%edx
    callq LsocketEnable
    jmp 7f
6:  callq LtcpSetup
7:
    testl %eax,%eax
    jnz 3f
    movl %ebx,%edi
    movq 8(%rsp),%rsi
    movzbl (%rsi),%edx
    testl %r13d,%r13d
    jz 1f
    cmpl $NET_UDP_DIAL,%r13d
    je 1f
    callq _bind
    testl %eax,%eax
    jnz 3f
    cmpl $NET_UDP_LISTEN,%r13d
    je 2f
    movl %ebx,%edi
    movl %r13d,%esi
    callq _listen
    testl %eax,%eax
    jnz 3f
    jmp 2f
1:  callq _connect
    callq Lresult32
    testq %rax,%rax
    jz 2f
    cmpq $-EINPROGRESS,%rax
    jne 5f
2:  movl %ebx,%eax
    jmp 4f
3:  callq Lresult32
5:  callq LtcpDiscard
4:  addq $16,%rsp
    popq %rbx
    retq

// A failed close must never overwrite the original socket error.
LtcpDiscard:
    pushq %rax
    movl %ebx,%edi
    callq _close
    popq %rax
    retq
Laccept:
    CHECK_FD
    pushq %rbx
    movl %edi,%ebx
1:  movl %ebx,%edi
    xorl %esi,%esi
    xorl %edx,%edx
    callq _accept
    callq Lresult32
    cmpq $-EINTR,%rax
    je 1b
    testq %rax,%rax
    js 3f
    movl %eax,%ebx
    movl %ebx,%edi
    xorl %esi,%esi
    callq LtcpSetup
    testl %eax,%eax
    jnz 2f
    movl %ebx,%eax
    jmp 3f
2:  callq Lresult32
    callq LtcpDiscard
3:  popq %rbx
    retq

// io_socket(fd,0) consumes SO_ERROR. Mode 1 reports the local port.
Lsocket:
    CHECK_FD
    cmpq $1,%rsi
    ja Linvalid
    subq $136,%rsp
    testl %esi,%esi
    jnz 1f
    movl $NET_SOL_SOCKET,%esi
    movl $NET_ERROR,%edx
    movq %rsp,%rcx
    leaq 128(%rsp),%r8
    movl $4,(%r8)
    callq _getsockopt
    testl %eax,%eax
    jnz 4f
    cmpl $4,128(%rsp)
    jne 3f
    movl (%rsp),%eax
    negq %rax
    jmp 5f
1:  movq %rsp,%rsi
    leaq 128(%rsp),%rdx
    movl $128,(%rdx)
    callq _getsockname
    testl %eax,%eax
    jnz 4f
    cmpl $4,128(%rsp)
    jb 3f
    cmpb $NET_AF4,1(%rsp)
    je 2f
    cmpb $NET_AF6,1(%rsp)
    jne 3f
2:  movzwl 2(%rsp),%eax
    rolw $8,%ax
    jmp 5f
3:  callq Linvalid
    jmp 5f
4:  callq Lresult32
5:  addq $136,%rsp
    retq
Lshutdown:
    CHECK_FD
    cmpq $2,%rsi
    ja Linvalid
    pushq %rbp
    callq _shutdown
    popq %rbp
    jmp Lresult32

// rsi = checked C string, rdx = 16-byte destination. Return 0 and the
// parsed width in ecx or -EINVAL. Also serves io_ip_bytes.
LnumericIp:
    pushq %rsi
    pushq %rdx
    subq $8,%rsp
    movl $NET_AF4,%edi
    callq _inet_pton
    cmpl $1,%eax
    movl $4,%ecx
    je 1f
    movl $NET_AF6,%edi
    movq 16(%rsp),%rsi
    movq 8(%rsp),%rdx
    callq _inet_pton
    cmpl $1,%eax
    movl $16,%ecx
    jne 2f
1:  xorl %eax,%eax
    addq $24,%rsp
    retq
2:  addq $24,%rsp
    jmp Linvalid

// Parse complete numeric literals only. Publish bytes only on success,
// preserving the tail for IPv4 and the entire buffer on invalid input.
LipBytes:
    cmpq $16,(%rsi)
    jb Linvalid
    cmpq $45,(%rdi)
    ja Linvalid
    pushq %rsi
    subq $64,%rsp
    movq %rsp,%rsi
    callq Lpath
    testq %rax,%rax
    jnz 2f
    movq %rsp,%rsi
    leaq 48(%rsp),%rdx
    callq LnumericIp
    testq %rax,%rax
    jnz 2f
    movq 64(%rsp),%rdi
    movq BUF_DATA(%rdi),%rdi
    leaq 48(%rsp),%rsi
    movq %rcx,%rax
    callq Lwiden
2:  addq $72,%rsp
    retq
