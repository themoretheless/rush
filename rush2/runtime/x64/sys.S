// What the system layer makes from its own calls: streams, secrets, files that live as long as a region, time zones.
// Rules: sys.inc. Contract: docs/system.md
#include "sys.inc"

TEXTS
Lstream_words:
    .asciz "a file could not be written to its end: "
Lstream_help:
    .asciz "; `f.close()?` gives this as an error: "
Lzone_variable:
    .asciz "TZ"

// ---- streams ------------------------------------------------------------------------------------
// A descriptor with a buffer in front of it, for many small pieces. Closing it can write the rest when the task has failed
// already. The first error stays: everything after it is dropped

#define STREAM_FD 0
#define STREAM_USED 8                   // bytes that wait in the buffer
#define STREAM_ROOM 16
#define STREAM_ERROR 24                 // 0 or minus an error
#define STREAM_TOLD 32                  // 1: somebody has asked for the error
#define STREAM_BUFFER 48

// rt_stream_new(fd, room) -> stream. It has a descriptor of its own for the same open file; the caller keeps his
FUNC rt_stream_new
    PROBE
    ENTER_5
    mov r12, rsi
    cmp rsi, CHUNK
    ja 7f
    call rt__fd_copy
    test rax, rax
    js 9f
    mov rbx, rax
    lea rdi, [r12 + STREAM_BUFFER]
    call rt__heap_take
    test rax, rax
    jz 6f
    mov [rax + STREAM_FD], rbx
    mov [rax + STREAM_ROOM], r12
9:  LEAVE_5
    ret
6:  mov rdi, rbx
    call rt_fd_close
    FAIL ENOMEM
    jmp 9b
7:  FAIL EINVAL
    jmp 9b

// rt_stream_fd(stream) -> its descriptor, to read, to seek and to ask; the stream still owns it
FUNC rt_stream_fd
    test rdi, rdi                       // the handle of a resource that was closed is -1
    js 1f
    mov rax, [rdi + STREAM_FD]
    ret
1:  FAIL EBADF
    ret

// rt_stream_put(stream, from, n) -> 0, or the first error of this stream
FUNC rt_stream_put
    PROBE
    test rdi, rdi
    js 7f
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rax, [rbx + STREAM_ERROR]
    test rax, rax
    jnz 9f
    mov rcx, [rbx + STREAM_USED]
    mov rax, [rbx + STREAM_ROOM]
    sub rax, rcx                        // free
    cmp r13, rax
    jbe 1f
    call rt__stream_write
    test rax, rax
    jnz 9f
    xor ecx, ecx
    cmp r13, [rbx + STREAM_ROOM]
    jb 1f
    mov rdi, [rbx + STREAM_FD]          // a large piece goes past the buffer
    mov rsi, r12
    mov rdx, r13
    call rt_fd_write
    xor ecx, ecx
    test rax, rax
    cmovns rax, rcx
    mov [rbx + STREAM_ERROR], rax
    jmp 9f
1:  lea rdi, [rbx + rcx + STREAM_BUFFER]
    add rcx, r13
    mov [rbx + STREAM_USED], rcx
    mov rsi, r12
    mov rdx, r13
    call memmove
    xor eax, eax
9:  LEAVE_5
    ret
7:  FAIL EBADF
    ret

// rt_stream_flush(stream, told) -> 0: what waits in the buffer has gone to the system, or the first error.
// told = 1: the caller tells it to somebody, so closing does not end the task because of it
FUNC rt_stream_flush
    PROBE
    xor eax, eax
    test rdi, rdi
    js 1f                               // closed already: nothing waits
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    call rt__stream_write
    or [rbx + STREAM_TOLD], r12
    LEAVE_5
1:  ret

// rdi = stream. The same for ourselves; also with the stream in rbx
INNER rt__stream_write
    ENTER_5
    mov rdx, [rbx + STREAM_USED]
    test rdx, rdx
    jz 1f
    mov qword ptr [rbx + STREAM_USED], 0
    mov rdi, [rbx + STREAM_FD]
    lea rsi, [rbx + STREAM_BUFFER]
    call rt_fd_write
    test rax, rax
    jns 1f
    mov [rbx + STREAM_ERROR], rax
    mov qword ptr [rbx + STREAM_TOLD], 0
1:  mov rax, [rbx + STREAM_ERROR]
    LEAVE_5
    ret

// rt_stream_close(stream) -> 0 or the first error: everything is written, the descriptor and the stream are gone.
// This also runs when the owner of a stream goes away: an error nobody has asked for ends the task then
#define LOST_AREA (PATH_AREA + 512)
FUNC rt_stream_close
    PROBE
    ENTER_5 LOST_AREA
    mov rbx, rdi
    xor r13d, r13d                      // bytes of the message
    call rt__stream_write
    mov r12, rax
    test rax, rax
    jz 1f
    cmp qword ptr [rbx + STREAM_TOLD], 0
    jne 1f
    lea rdi, [rip + Lstream_words]
    mov rsi, rsp
    mov edx, 100
    call rt__text_give
    mov r13, rax
    mov rdi, r12
    neg rdi
    lea rsi, [rsp + r13]
    mov edx, 256
    call rt_error_text
    xor ecx, ecx
    test rax, rax
    cmovs rax, rcx
    add r13, rax
    lea rdi, [rip + Lstream_help]
    lea rsi, [rsp + r13]
    mov edx, 100
    call rt__text_give
    add r13, rax
    mov rdi, [rbx + STREAM_FD]
    lea rsi, [rsp + r13]                // last, because a long path is cut
    mov edx, PATH_AREA
    call rt_fd_path
    xor ecx, ecx
    test rax, rax
    cmovs rax, rcx
    add r13, rax
1:  mov rdi, [rbx + STREAM_FD]
    call rt_fd_close
    test r12, r12
    cmovz r12, rax
    mov rdi, rbx
    call rt__heap_give
    test r13, r13
    jz 2f
    mov rdi, rsp
    mov rsi, r13
    call rt_panic                       // does not return
2:  mov rax, r12
    LEAVE_5 LOST_AREA
    ret

// ---- files as memory ---------------------------------------------------------------------------------

// rt_file_map_into(region, fd, n, out) -> 0: *out is the address of the file in memory, to read. It stays until the region ends
FUNC rt_file_map_into
    PROBE
    ENTER_5 16
    mov r12, rdi
    mov r15, rcx
    mov rdi, rsi
    xor esi, esi
    xor ecx, ecx
    mov r13, rdx
    call rt_file_map
    cmp rax, -4095
    jae 9f                              // minus an error
    mov rbx, rax
    mov rdi, r12
    lea rsi, [rip + Lmap_end]
    mov rdx, rbx
    call rt_region_close
    mov [r15], rbx
    xor eax, eax
9:  LEAVE_5 16
    ret

// Closes such a mapping: rdi = its address
LOCAL Lmap_end
    ENTER
    call rt_file_unmap
    pop rbp
    ret

// ---- secrets --------------------------------------------------------------------------------------------
// Memory for a key or a password: its bytes are at the address that a caller gets, their number is in front of it.
// It lies outside of all regions, so that nothing copies it when a container grows, and it is overwritten at its end

#define SECRET_HEAD 16

// rt_secret_new(from, n) -> address of a copy, or of n zeros when from is 0
FUNC rt_secret_new
    PROBE
    ENTER_5
    cmp rsi, CHUNK
    ja 7f
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rsi + SECRET_HEAD]
    call rt__heap_take
    test rax, rax
    jz 8f
    mov [rax], r12
    add rax, SECRET_HEAD
    test rbx, rbx
    jz 9f
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r12
    rep movsb
9:  LEAVE_5
    ret
7:  FAIL EINVAL
    jmp 9b
8:  FAIL ENOMEM
    jmp 9b

// rt_secret_close(address) -> 0
FUNC rt_secret_close
    PROBE
    ENTER
    push rdi
    sub rsp, 8
    lea rdi, [rdi - SECRET_HEAD]
    mov rcx, [rdi]
    add rcx, SECRET_HEAD
    xor eax, eax
    rep stosb
    mov rdi, [rbp - 8]
    sub rdi, SECRET_HEAD
    call rt__heap_give
    xor eax, eax
    leave
    ret

// rt_wipe(at, n): zeros over memory that stays in use, for keys in the frame of a function that is about to return
FUNC rt_wipe
    mov rcx, rsi
    test rsi, rsi
    jle 1f
    xor eax, eax
    rep stosb
1:  ret

// ---- time zones -----------------------------------------------------------------------------------------------

// rt_zone_read(name, n, out, capacity): Windows has no files with the rules of the zones
FUNC rt_zone_read
    FAIL ENOENT
    ret

// rt_zone_local(out, capacity) -> bytes of the variable TZ, or of the rule of this machine: CET-1CEST,M3.5.0/2,M10.5.0/3
FUNC rt_zone_local
    PROBE
    ENTER_5 128
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + Lzone_variable]
    call rt_env
    test rax, rax
    jz 1f
    cmp byte ptr [rax], 0
    je 1f
    mov rdi, rax
    lea rcx, [rax + 1]
    cmp byte ptr [rax], ':'
    cmove rdi, rcx
    jmp 2f
1:  mov rdi, rsp
    call rt__zone_rule
    mov rdi, rsp
2:  mov rsi, r12
    mov rdx, r13
    call rt__text_give
    LEAVE_5 128
    ret
