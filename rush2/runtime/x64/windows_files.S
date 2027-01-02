// Files and directories on Windows. Rules: sys.inc. Contract: docs/system.md
#include "sys.inc"

#define FACTS_SIZE 52                   // struct BY_HANDLE_FILE_INFORMATION
#define TIME_1970 116444736000000000    // in units of 100 ns since 1601

// ---- small things ---------------------------------------------------------------------------------------------------

// rdi = bytes -> rax = zeros, 0 = the system has none
INNER rt__heap_take
    ENTER
    push rdi
    sub rsp, 40
    WIN GetProcessHeap
    mov rcx, rax
    mov edx, 8                          // zeros
    mov r8, [rbp - 8]
    WIN HeapAlloc
    leave
    ret

// rdi = address of rt__heap_take or 0
INNER rt__heap_give
    ENTER
    push rdi
    sub rsp, 40
    WIN GetProcessHeap
    mov rcx, rax
    xor edx, edx
    mov r8, [rbp - 8]
    WIN HeapFree
    leave
    ret

// -> rax = minus the number of the last error of Windows
INNER rt__failed
    ENTER
    sub rsp, 32
    WIN GetLastError
    mov edi, eax
    call rt__error_number
    neg rax
    leave
    ret

// edi = NTSTATUS of a failure -> rax = minus the number of the error
INNER rt__status_failed
    cmp edi, 0xC00000BA                 // these two would come out as "no permission"
    je 1f
    cmp edi, 0xC0000056
    je 2f
    ENTER
    sub rsp, 32
    mov ecx, edi
    WIN RtlNtStatusToDosError
    mov edi, eax
    call rt__error_number
    neg rax
    leave
    ret
1:  FAIL EISDIR
    ret
2:  FAIL ENOENT                         // somebody has removed it, and somebody still has it open
    ret

// rdi = descriptor -> rax = its handle, WIN_INVALID (-1) when it is none
INNER rt__fd_handle
    cmp rdi, 2
    jbe 1f
    mov rax, rdi
    test dil, 3
    jnz 2f
    bt rdi, QUEUE_BIT
    jc 2f
    bt rdi, SOCKET_BIT
    jc 2f
    ret
1:  jmp rt__file
2:  mov rax, -1
    ret

// rdi = text, rsi = bytes, rdx = area of WIDE_UNITS -> rax = units, or minus an error. A zero stands behind them, every `/` is
// a `\`. A `:` stands only behind the letter of a drive, C:/x or //?/C:/x: anywhere else Windows takes what follows as the name of a
// stream that no list of files shows
INNER rt__wide
    ENTER_5 48
    mov rbx, rdx
    xor r13d, r13d
    cmp rsi, PATH_AREA
    jae 8f
    test rsi, rsi
    jz 5f
    mov r12, rsi
    mov ecx, 65001
    mov edx, 8                          // not UTF-8 is an error
    mov r8, rdi
    mov r9d, esi
    mov [rsp + 32], rbx
    mov dword ptr [rsp + 40], WIDE_UNITS - 1
    WIN MultiByteToWideChar
    mov r13d, eax
    test eax, eax
    jz 7f
    xor ecx, ecx
1:  movzx eax, word ptr [rbx + 2 * rcx]
    test eax, eax
    jz 6f
    cmp eax, ':'
    je 3f
    cmp eax, '/'
    jne 2f
    mov word ptr [rbx + 2 * rcx], '\\'
2:  inc rcx
    cmp rcx, r13
    jb 1b
5:  mov word ptr [rbx + 2 * r13], 0
    mov rax, r13
    jmp 9f
3:  cmp rcx, 1
    je 2b
    jb 6f
    cmp word ptr [rbx + 2 * rcx - 4], '\\'
    jne 6f
    lea rax, [rcx + 1]
    cmp rax, r13
    jae 2b
    cmp word ptr [rbx + 2 * rax], '/'
    je 2b
    cmp word ptr [rbx + 2 * rax], '\\'
    je 2b
6:  FAIL EINVAL
    jmp 9f
7:  FAIL EILSEQ
    jmp 9f
8:  FAIL ENAMETOOLONG
9:  LEAVE_5 48
    ret

// The same for one name in a directory. Not empty, not . or .., and none of the signs that mean something in a path of
// Windows: `:` would open a stream behind a file, `\` another directory. A point or a blank at the end would make a name that no
// other program can open
INNER rt__wide_name
    ENTER_5
    mov rbx, rdx
    mov r12, rdi
    mov r13, rsi
    dec rsi
    cmp rsi, 3 * 255
    jae 8f
    xor ecx, ecx
1:  movzx eax, byte ptr [r12 + rcx]
    cmp eax, ' '
    jb 8f
    cmp eax, '"'
    je 8f
    cmp eax, '*'
    je 8f
    cmp eax, '/'
    je 8f
    cmp eax, ':'
    je 8f
    cmp eax, '<'
    je 8f
    cmp eax, '>'
    je 8f
    cmp eax, '?'
    je 8f
    cmp eax, '\\'
    je 8f
    cmp eax, '|'
    je 8f
    inc rcx
    cmp rcx, r13
    jb 1b
    cmp eax, '.'
    je 8f
    cmp eax, ' '
    je 8f
    mov rdi, r12
    mov rsi, r13
    call rt__wide
    cmp rax, 255
    jle 9f
    FAIL ENAMETOOLONG
    jmp 9f
8:  FAIL EINVAL
9:  LEAVE_5
    ret

// rdi = text that ends with a zero, rsi = out, rdx = its room -> rax = bytes, or minus ERANGE when it does not fit
INNER rt__text_give
    xor eax, eax
1:  cmp byte ptr [rdi + rax], 0
    je 2f
    inc rax
    jmp 1b
2:  cmp rax, rdx
    ja 3f
    mov rcx, rax
    xchg rdi, rsi
    rep movsb
    ret
3:  FAIL ERANGE
    ret

// rdi = text in UTF-16 with a zero, rsi = area for a C string of three bytes for each unit: UTF-8 with `/`
INNER rt__narrow
    push rbx
    mov rbx, rsi
    xchg rdi, rsi
1:  call rt__utf8_next
    cmp eax, '\\'
    jne 2f
    mov byte ptr [rdi - 1], '/'
2:  test eax, eax
    jnz 1b
    mov byte ptr [rdi], 0
    pop rbx
    ret

// rdi = 64 bits of a time of Windows -> rax = nanoseconds since 1970, at the limit of the type when they do not fit, 0 = not known
INNER rt__nanos
    xor eax, eax
    test rdi, rdi
    jz 1f
    mov rax, TIME_1970
    sub rdi, rax
    imul rax, rdi, 100
    jno 1f
    sar rdi, 63
    mov rax, FOREVER
    xor rax, rdi
1:  ret

// ---- opening ----------------------------------------------------------------------------------------------------------

#define OPEN_HANDLE 96                  // frame of rt__nt_open: below it the arguments
#define OPEN_STATUS 112
#define OPEN_OBJECT 128
#define OPEN_ROOM 176

// rdi = open directory or 0, rsi = UNICODE_STRING, edx = rights, ecx = NEW_*, r8d = FOR_* -> rax = handle or minus an error
INNER rt__nt_open
    ENTER_5 OPEN_ROOM
    lea r9, [rsp + OPEN_OBJECT]
    mov qword ptr [r9], 48
    mov [r9 + 8], rdi
    mov [r9 + 16], rsi
    mov qword ptr [r9 + 24], 0x40       // big and small letters are the same
    mov qword ptr [r9 + 32], 0
    mov qword ptr [r9 + 40], 0
    xor eax, eax
    mov [rsp + 32], rax
    mov qword ptr [rsp + 40], 0x80      // an ordinary file
    mov qword ptr [rsp + 48], 7         // others may read, write and remove it
    mov [rsp + 56], rcx
    or r8d, FOR_WAITING + FOR_BACKUP
    mov [rsp + 64], r8
    mov [rsp + 72], rax
    mov [rsp + 80], rax
    mov r8, r9
    or edx, FILE_SYNCHRONIZE + FILE_LOOK
    lea rcx, [rsp + OPEN_HANDLE]
    lea r9, [rsp + OPEN_STATUS]
    WIN NtCreateFile
    test eax, eax
    js 1f
    mov rax, [rsp + OPEN_HANDLE]
    jmp 2f
1:  mov edi, eax
    call rt__status_failed
2:  LEAVE_5 OPEN_ROOM
    ret

// rdi = handle -> rax = 0: no link, 1: a link, 2: something else that a driver answers for, as a file that lies in a cloud
INNER rt__is_link
    ENTER
    sub rsp, 48
    mov rcx, rdi
    mov edx, 9                          // FileAttributeTagInfo
    lea r8, [rsp + 32]
    mov r9d, 8
    WIN GetFileInformationByHandleEx
    mov ecx, eax
    xor eax, eax
    test ecx, ecx
    jz 1f
    test dword ptr [rsp + 32], ATTRIBUTE_LINK
    jz 1f
    mov eax, 2
    test dword ptr [rsp + 36], 0x20000000 // it stands for another name
    jz 1f
    mov eax, 1
1:  leave
    ret

// rdi = open directory or 0, rsi = UNICODE_STRING, edx = rights, ecx = NEW_*, r8d = FOR_*, r9d = 1: a link is an answer, 0: it is
// ELOOP -> rax = handle or minus an error. Never follows a link
INNER rt__open_plain
    ENTER_5 32
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov r15d, r8d
    mov [rsp + 16], ecx
    mov [rsp + 20], r9d
    or r8d, FOR_LINK
    call rt__nt_open
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, rax
    call rt__is_link
    cmp eax, 1
    jb 7f
    ja 2f
    cmp dword ptr [rsp + 20], 0
    jne 7f
    mov r14, -ELOOP
    jmp 8f
    // The driver has to see an ordinary opening
2:  mov rcx, rbx
    WIN CloseHandle
    mov rdi, r12
    mov rsi, r13
    mov edx, r14d
    mov ecx, NEW_OPEN
    mov r8d, r15d
    call rt__nt_open
    jmp 9f
7:  mov rax, rbx
    jmp 9f
8:  mov rcx, rbx
    WIN CloseHandle
    mov rax, r14
9:  LEAVE_5 32
    ret

// edi = OPEN_* -> rax = 0 or minus an error, edx = rights, ecx = NEW_*, r8d = FOR_*
INNER rt__open_flags
    test edi, OPEN_APPEND + OPEN_CREATE + OPEN_NEW + OPEN_CUT
    jz 1f
    test edi, OPEN_WRITE
    jz 9f                               // these change something: without the right to write there is none
1:  xor r8d, r8d
    xor edx, edx
    test edi, OPEN_DIRECTORY
    jz 1f
    mov r8d, FOR_DIRECTORY
1:  test edi, OPEN_READ
    jz 1f
    mov edx, FILE_READS
1:  test edi, OPEN_WRITE
    jz 3f
    mov eax, FILE_WRITES
    test edi, OPEN_APPEND
    jz 2f
    mov eax, FILE_WRITES - FILE_DATA_WRITE // the system puts everything at the end then
2:  or edx, eax
    test r8d, r8d
    jnz 3f
    mov r8d, FOR_FILE
3:  test edx, edx
    jnz 4f
    test r8d, r8d
    jz 9f
    mov edx, FILE_TRAVERSE              // a directory whose names one wants to use
4:  mov ecx, NEW_CREATE
    test edi, OPEN_NEW
    jnz 5f
    mov ecx, NEW_OPEN_IF
    test edi, OPEN_CREATE
    jnz 5f
    mov ecx, NEW_OPEN
5:  test edi, OPEN_CUT
    jz 6f
    or edx, FILE_DATA_WRITE
6:  xor eax, eax
    ret
9:  FAIL EINVAL
    ret

// rdi = new handle or minus an error, esi = OPEN_*: what was in it goes away when that is asked for -> rax = the handle or an error
INNER rt__open_cut
    mov rax, rdi
    test rdi, rdi
    js 1f
    test esi, OPEN_CUT
    jz 1f
    ENTER
    push rbx
    sub rsp, 8
    mov rbx, rdi
    xor esi, esi
    call rt_fd_cut
    test rax, rax
    mov rdi, rbx
    mov rsi, rax
    cmovz rax, rbx
    jz 2f
    call rt__close_with
2:  mov rbx, [rbp - 8]
    leave
1:  ret

// rdi = handle, rsi = result -> rax = that result, the handle is closed
INNER rt__close_with
    ENTER
    push rsi
    sub rsp, 40
    mov rcx, rdi
    WIN CloseHandle
    mov rax, [rbp - 8]
    leave
    ret

// rdi = path, rsi = bytes, edx = rights, ecx = NEW_*, r8d = FOR_* -> rax = handle or minus an error. Relative paths begin at the
// working directory, links are followed unless FOR_LINK is there
#define ANY_NAME 32                     // UNICODE_STRING of the system, which wants it back
#define ANY_ROOM (48 + WIDE_BYTES)
INNER rt__open_any
    ENTER_5 ANY_ROOM
    mov r12d, edx
    mov r13d, ecx
    mov r14d, r8d
    lea rdx, [rsp + 48]
    call rt__wide
    test rax, rax
    js 9f
    jz 8f
    lea rcx, [rsp + 48]
    lea rdx, [rsp + ANY_NAME]
    xor r8d, r8d
    xor r9d, r9d
    WIN RtlDosPathNameToNtPathName_U_WithStatus
    test eax, eax
    js 7f
    xor edi, edi
    lea rsi, [rsp + ANY_NAME]
    mov edx, r12d
    mov ecx, r13d
    mov r8d, r14d
    call rt__nt_open
    mov rbx, rax
    lea rcx, [rsp + ANY_NAME]
    WIN RtlFreeUnicodeString
    mov rax, rbx
9:  LEAVE_5 ANY_ROOM
    ret
7:  mov edi, eax
    call rt__status_failed
    jmp 9b
8:  FAIL ENOENT
    jmp 9b

// rdi = open directory or 0, rsi = name, rdx = bytes, r8d = rights, ecx = NEW_*, r9d = FOR_*, r10d = 1: a link is an answer
// -> rax = handle or minus an error
#define NAME_ROOM (16 + WIDE_BYTES)
INNER rt__open_name
    ENTER_5 NAME_ROOM
    mov r12, rdi
    mov r13d, r8d
    mov r14d, ecx
    mov r15d, r9d
    mov ebx, r10d
    mov rdi, rsi
    mov rsi, rdx
    lea rdx, [rsp + 16]
    call rt__wide_name
    test rax, rax
    js 9f
    lea rcx, [rsp + 16]
    add eax, eax
    mov [rsp], ax
    mov [rsp + 2], ax
    mov [rsp + 8], rcx
    mov rdi, r12
    mov rsi, rsp
    mov edx, r13d
    mov ecx, r14d
    mov r8d, r15d
    mov r9d, ebx
    call rt__open_plain
9:  LEAVE_5 NAME_ROOM
    ret

// rdi = new handle or minus an error, esi = OPEN_* -> rax = the handle when it is a file or a directory, otherwise it is closed:
// ERR_KIND. To write to a file it must have one name only, because the others may stand where this program has no
// business: ERR_NAMES. OPEN_ANY_KIND allows everything
INNER rt__only_files
    mov rax, rdi
    test rdi, rdi
    js 9f
    test esi, OPEN_ANY_KIND
    jnz 9f
    ENTER_5 32 + 64
    mov rbx, rdi
    mov r12d, esi
    mov rcx, rdi
    WIN GetFileType
    mov rsi, -ERR_KIND
    cmp eax, 1
    jne 7f
    test r12d, OPEN_WRITE
    jz 8f
    mov rcx, rbx
    lea rdx, [rsp + 32]
    WIN GetFileInformationByHandle
    test eax, eax
    jz 8f
    mov rsi, -ERR_NAMES
    cmp dword ptr [rsp + 32 + 40], 1
    ja 7f                               // 0: it was removed meanwhile, nobody can see it any more
8:  mov rax, rbx
    jmp 6f
7:  mov rdi, rbx
    call rt__close_with
6:  LEAVE_5 32 + 64
9:  ret

// ---- descriptors ----------------------------------------------------------------------------------------------------------

// rt_fd_read(fd, to, n) -> bytes read, 0 = the end
FUNC rt_fd_read
    PROBE
    test rdi, rdi
    jz 1f
    mov rcx, -1
    jmp rt__read_file
1:  mov rdi, rsi
    mov rsi, rdx
    ENTER
    call rt__read
    pop rbp
    ret

// rt_fd_read_at(fd, to, n, offset) -> bytes read, 0 = the end. The place of the descriptor stays
FUNC rt_fd_read_at
    PROBE
    test rcx, rcx
    jns rt__read_file
    FAIL EINVAL
    ret

// rcx = offset, -1 = the present place
INNER rt__read_file
    ENTER_5 48 + 48
    mov r12, rcx
    mov r13, rsi
    mov r14, rdx
    call rt__fd_handle
    mov rbx, rax
    xor eax, eax
    test r14, r14
    jz 9f
    test r12, r12
    js 1f
    mov rdi, rbx
    call rt__place
    mov r15, rax
1:  mov rcx, rbx
    mov rdx, r13
    mov r8d, CHUNK
    cmp r14, r8
    cmovb r8, r14
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    lea rdi, [rsp + 48]                 // struct OVERLAPPED: the offset
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], r12
    mov [rdi + 24], rax
    test r12, r12
    cmovs rdi, rax
    mov [rsp + 32], rdi
    WIN ReadFile
    test eax, eax
    mov eax, [rsp + 40]
    jnz 6f
    WIN GetLastError
    cmp eax, 38                         // the end of a file
    je 4f
    cmp eax, 109                        // nobody writes to this pipe any more
    je 4f
    cmp eax, 1
    je 5f
    mov edi, eax
    call rt__error_number
    neg rax
    cmp rax, -EINTR
    je 1b
    jmp 6f
4:  xor eax, eax
    jmp 6f
5:  FAIL EISDIR
6:  test r12, r12
    js 9f
    mov r14, rax
    mov rdi, rbx
    mov rsi, r15
    call rt__place_set
    mov rax, r14
9:  LEAVE_5 48 + 48
    ret

// rdi = handle -> rax = its place, -1 = it has none
INNER rt__place
    ENTER
    sub rsp, 48
    mov rcx, rdi
    xor edx, edx
    lea r8, [rsp + 32]
    mov r9d, 1
    WIN SetFilePointerEx
    test eax, eax
    mov rax, [rsp + 32]
    jnz 1f
    mov rax, -1
1:  leave
    ret

// rdi = handle, rsi = place
INNER rt__place_set
    ENTER
    sub rsp, 32
    mov rcx, rdi
    mov rdx, rsi
    xor r8d, r8d
    xor r9d, r9d
    test rsi, rsi
    js 1f
    WIN SetFilePointerEx
1:  leave
    ret

// rt_fd_write(fd, from, n) -> n: everything is written, or minus an error
FUNC rt_fd_write
    PROBE
    cmp rdi, 2
    ja 1f
    ENTER
    push rdx
    sub rsp, 8
    call rt__write
    neg rax
    cmovz rax, [rbp - 8]
    leave
    ret
1:  mov rcx, -1
    jmp rt__write_file

// rt_fd_write_at(fd, from, n, offset) -> n: everything is written, or minus an error
FUNC rt_fd_write_at
    PROBE
    test rcx, rcx
    js 1f
    lea rax, [rcx + rdx]
    test rax, rax
    jns rt__write_file
1:  FAIL EINVAL
    ret

INNER rt__write_file
    ENTER_5 48 + 64
    mov r12, rcx
    mov r13, rsi
    mov r14, rdx
    mov [rsp + 96], rdx
    call rt__fd_handle
    mov rbx, rax
    test r12, r12
    js 1f
    mov rdi, rbx
    call rt__place
    mov r15, rax
1:  mov rax, [rsp + 96]
    test r14, r14
    jz 6f
    mov rcx, rbx
    mov rdx, r13
    mov r8d, CHUNK
    cmp r14, r8
    cmovb r8, r14
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    lea rdi, [rsp + 48]
    xor eax, eax
    mov [rdi], rax
    mov [rdi + 8], rax
    mov [rdi + 16], r12
    mov [rdi + 24], rax
    test r12, r12
    cmovs rdi, rax
    mov [rsp + 32], rdi
    WIN WriteFile
    test eax, eax
    jz 3f
    mov eax, [rsp + 40]
    test eax, eax
    jz 4f                               // nothing was written and no reason given: it would go on for ever
    add r13, rax
    sub r14, rax
    test r12, r12
    js 1b
    add r12, rax
    jmp 1b
3:  call rt__failed
    cmp rax, -EINTR
    je 1b
    jmp 6f
4:  FAIL EIO
6:  test r12, r12
    js 9f
    mov r14, rax
    mov rdi, rbx
    mov rsi, r15
    call rt__place_set
    mov rax, r14
9:  LEAVE_5 48 + 64
    ret

// rt_fd_close(fd) -> 0
FUNC rt_fd_close
    PROBE
    bt rdi, QUEUE_BIT
    jc 2f
    bt rdi, SOCKET_BIT
    jc rt__sock_close
    cmp rdi, 2
    jbe 1f                              // these three stay open as long as the program
    test dil, 3
    jnz 3f
    ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN CloseHandle
    test eax, eax
    mov eax, 0
    jnz 4f
    call rt__failed
4:  leave
    ret
1:  xor eax, eax
    ret
2:  btr rdi, QUEUE_BIT
    ENTER
    call rt__heap_give
    xor eax, eax
    pop rbp
    ret
3:  FAIL EBADF
    ret

// rt_fd_seek(fd, offset, from) -> place from the start; from: 0 the start, 1 the present place, 2 the end
FUNC rt_fd_seek
    PROBE
    cmp rdx, 2
    ja 8f
    ENTER_5 48
    mov r12, rsi
    mov r13, rdx
    call rt__fd_handle
    mov rbx, rax
    mov rcx, rax
    WIN GetFileType
    cmp eax, 1
    jne 7f
    mov rcx, rbx
    mov rdx, r12
    lea r8, [rsp + 32]
    mov r9d, r13d
    WIN SetFilePointerEx
    test eax, eax
    mov rax, [rsp + 32]
    jnz 9f
    call rt__failed
9:  LEAVE_5 48
    ret
7:  FAIL ESPIPE
    jmp 9b
8:  FAIL EINVAL
    ret

// rdi = handle, esi = class, rdx = record, ecx = bytes -> rax = 0 or minus an error
INNER rt__file_set
    ENTER
    sub rsp, 32
    mov r8, rdx
    mov r9d, ecx
    mov edx, esi
    mov rcx, rdi
    WIN SetFileInformationByHandle
    test eax, eax
    mov eax, 0
    jnz 1f
    call rt__failed
1:  leave
    ret

// rt_fd_cut(fd, size) -> 0: the file has this size now
FUNC rt_fd_cut
    PROBE
    ENTER
    push rsi
    sub rsp, 8
    call rt__fd_handle
    mov rdi, rax
    mov esi, 6                          // FileEndOfFileInfo
    lea rdx, [rbp - 8]
    mov ecx, 8
    call rt__file_set
    leave
    ret

// rt_fd_sync(fd, how) -> 0. There is no weaker order than "it is on the disk"
FUNC rt_fd_sync
    PROBE
    ENTER
    sub rsp, 32
    call rt__fd_handle
    mov rcx, rax
    WIN FlushFileBuffers
    test eax, eax
    mov eax, 0
    jnz 1f
    call rt__failed
1:  leave
    ret

// rt_fd_info(fd, info) -> 0, the record INFO_* is filled
FUNC rt_fd_info
    PROBE
    ENTER
    push rsi
    sub rsp, 8
    call rt__fd_handle
    mov rdi, rax
    mov rsi, [rbp - 8]
    call rt__info_fill
    leave
    ret

#define INFO_BASIC 32                   // frame of rt__info_fill: FileBasicInfo, FileStandardInfo, BY_HANDLE_FILE_INFORMATION
#define INFO_STANDARD 80
#define INFO_HANDLE 112
#define INFO_ROOM 176

// rdi = handle, rsi = INFO record to fill -> rax = 0 or minus an error
INNER rt__info_fill
    ENTER_5 INFO_ROOM
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    mov ecx, INFO_BYTES / 8
    xor eax, eax
    rep stosq
    mov rcx, rbx
    WIN GetFileType
    mov ecx, FILE_DEVICE
    cmp eax, 2
    je 1f
    mov ecx, FILE_PIPE
    cmp eax, 3
    je 1f
    cmp eax, 1
    jne 7f
    mov rcx, rbx
    lea rdx, [rsp + INFO_HANDLE]
    WIN GetFileInformationByHandle
    test eax, eax
    jz 8f
    mov rcx, rbx
    xor edx, edx
    lea r8, [rsp + INFO_BASIC]
    mov r9d, 40
    WIN GetFileInformationByHandleEx
    test eax, eax
    jz 8f
    mov rcx, rbx
    mov edx, 1
    lea r8, [rsp + INFO_STANDARD]
    mov r9d, 24
    WIN GetFileInformationByHandleEx
    test eax, eax
    jz 8f
    mov rdi, rbx
    call rt__is_link
    mov edx, [rsp + INFO_BASIC + 32]    // attributes
    mov ecx, FILE_LINK
    cmp eax, 1
    je 2f
    mov ecx, FILE_DIRECTORY
    test edx, ATTRIBUTE_DIRECTORY
    jnz 2f
    mov ecx, FILE_PLAIN
2:  mov [r12 + INFO_KIND], rcx
    mov eax, 0755
    mov ecx, 0644
    test edx, ATTRIBUTE_DIRECTORY
    cmovz eax, ecx
    mov ecx, eax
    and ecx, 0555
    test edx, ATTRIBUTE_READ_ONLY
    cmovnz eax, ecx
    mov [r12 + INFO_MODE], rax
    mov rax, [rsp + INFO_STANDARD + 8]
    mov [r12 + INFO_SIZE], rax
    mov rax, [rsp + INFO_STANDARD]
    mov [r12 + INFO_ALLOCATED], rax
    mov eax, [rsp + INFO_STANDARD + 16]
    mov [r12 + INFO_LINKS], rax
    mov rdi, [rsp + INFO_BASIC]
    call rt__nanos
    mov [r12 + INFO_CREATED], rax
    mov rdi, [rsp + INFO_BASIC + 8]
    call rt__nanos
    mov [r12 + INFO_ACCESSED], rax
    mov rdi, [rsp + INFO_BASIC + 16]
    call rt__nanos
    mov [r12 + INFO_MODIFIED], rax
    mov rdi, [rsp + INFO_BASIC + 24]
    call rt__nanos
    mov [r12 + INFO_CHANGED], rax
    mov eax, [rsp + INFO_HANDLE + 28]
    mov [r12 + INFO_DEVICE], rax
    mov eax, [rsp + INFO_HANDLE + 44]
    shl rax, 32
    mov ecx, [rsp + INFO_HANDLE + 48]
    or rax, rcx
    mov [r12 + INFO_ID], rax
    xor eax, eax
    jmp 9f
1:  mov [r12 + INFO_KIND], rcx
    mov qword ptr [r12 + INFO_LINKS], 1
    xor eax, eax
    jmp 9f
7:  FAIL EBADF
    jmp 9f
8:  call rt__failed
9:  LEAVE_5 INFO_ROOM
    ret

// rt_fd_mode(fd, mode) -> 0: permission bits of the file. Windows has one of them: nobody may write
FUNC rt_fd_mode
    PROBE
    ENTER_5 32 + 64
    mov r12, rsi
    call rt__fd_handle
    mov rbx, rax
    lea rsi, [rsp + 80]                 // an empty name: the same file again, now with the right to set this
    mov qword ptr [rsi], 0
    mov qword ptr [rsi + 8], 0
    mov rdi, rax
    mov edx, FILE_SET
    mov ecx, NEW_OPEN
    xor r8d, r8d
    call rt__nt_open
    test rax, rax
    js 9f
    mov rbx, rax
    mov rcx, rax
    xor edx, edx
    lea r8, [rsp + 32]
    mov r9d, 40
    WIN GetFileInformationByHandleEx
    test eax, eax
    jz 8f
    mov ecx, [rsp + 32 + 32]
    and ecx, 0xFFFFFFFE
    test r12d, 0200
    jnz 1f
    test ecx, ATTRIBUTE_DIRECTORY       // it means something else for them
    jnz 1f
    or ecx, ATTRIBUTE_READ_ONLY
1:  test ecx, ecx
    mov eax, 0x80
    cmovz ecx, eax
    xor eax, eax                        // times: 0 = as they are
    lea rdx, [rsp + 32]
    mov [rdx], rax
    mov [rdx + 8], rax
    mov [rdx + 16], rax
    mov [rdx + 24], rax
    mov [rdx + 32], rcx
    mov rdi, rbx
    xor esi, esi
    mov ecx, 40
    call rt__file_set
    jmp 7f
8:  call rt__failed
7:  mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 32 + 64
    ret

// rt_fd_path(fd, out, capacity) -> bytes of the path under which the file is known now
#define FINAL_ROOM (32 + 5 * WIDE_UNITS + 8)
FUNC rt_fd_path
    PROBE
    ENTER_5 FINAL_ROOM
    mov r12, rsi
    mov r13, rdx
    call rt__fd_handle
    mov rcx, rax
    lea rdx, [rsp + 32]
    mov r8d, WIDE_UNITS
    xor r9d, r9d
    WIN GetFinalPathNameByHandleW
    test eax, eax
    jz 7f
    cmp eax, WIDE_UNITS
    jae 8f
    // \\?\C:\dir, \\?\UNC\machine\share
    lea rdi, [rsp + 32]
    mov rax, 0x5C003F005C005C
    cmp [rdi], rax
    jne 1f
    add rdi, 8
    mov rax, 0x5C0043004E0055
    cmp [rdi], rax
    jne 1f
    add rdi, 4                          // the path of a machine begins with two of them
    mov word ptr [rdi], '\\'
1:  lea rsi, [rsp + 32 + 2 * WIDE_UNITS]
    call rt__narrow
    lea rdi, [rsp + 32 + 2 * WIDE_UNITS]
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
    jmp 9f
7:  call rt__failed
    jmp 9f
8:  FAIL ENAMETOOLONG
9:  LEAVE_5 FINAL_ROOM
    ret

// rt_fd_is_term(fd) -> 1 a person may sit at the other end
FUNC rt_fd_is_term
    PROBE
    ENTER
    sub rsp, 48
    call rt__fd_handle
    mov rcx, rax
    lea rdx, [rsp + 32]
    WIN GetConsoleMode
    test eax, eax
    setnz al
    movzx eax, al
    leave
    ret

// rt_fd_limit(n) -> how many descriptors this process may have: Windows has no limit that a program comes near to
FUNC rt_fd_limit
    mov eax, 0x1000000
    cmp rdi, rax
    cmovb rax, rdi
    ret

// rt_fd_adopt(fd) -> 0. The calls rt_io_* ask first what there is, so a descriptor needs nothing for them
FUNC rt_fd_adopt
    xor eax, eax
    ret

// rt_pipe(out) -> 0: two words of 64 bits, the end to read from and the end to write to
FUNC rt_pipe
    PROBE
    ENTER_5 48
    mov rbx, rdi
    lea rcx, [rsp + 32]
    lea rdx, [rsp + 40]
    xor r8d, r8d
    mov r9d, 0x10000                    // bytes it holds
    WIN CreatePipe
    test eax, eax
    jz 1f
    mov rax, [rsp + 32]
    mov rcx, [rsp + 40]
    mov [rbx], rax
    mov [rbx + 8], rcx
    xor eax, eax
    jmp 2f
1:  call rt__failed
2:  LEAVE_5 48
    ret

// ---- names in an open directory -----------------------------------------------------------------------------------------
// A name is one part of a path, so none of these can leave the directory, whatever others do to it meanwhile

// rt_name_open(directory, name, n, how, mode) -> descriptor. A link is never followed: ELOOP
FUNC rt_name_open
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov edi, ecx
    call rt__open_flags
    test rax, rax
    js 9f
    mov r9d, r8d
    mov r8d, edx
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    xor r10d, r10d
    call rt__open_name
    mov rdi, rax
    mov esi, r14d
    call rt__only_files
    mov rdi, rax
    mov esi, r14d
    call rt__open_cut
9:  LEAVE_5
    ret

// rt_name_make(directory, name, n, mode) -> 0: a new directory
FUNC rt_name_make
    PROBE
    ENTER
    mov r8d, FILE_TRAVERSE
    mov ecx, NEW_CREATE
    mov r9d, FOR_DIRECTORY
    xor r10d, r10d
    call rt__open_name
    test rax, rax
    js 1f
    mov rdi, rax
    xor esi, esi
    call rt__close_with
1:  pop rbp
    ret

// rt_name_info(directory, name, n, info) -> 0. Of a link itself, not of what it leads to
FUNC rt_name_info
    PROBE
    ENTER_5
    mov rbx, rcx
    mov r8d, FILE_LOOK
    mov ecx, NEW_OPEN
    xor r9d, r9d
    mov r10d, 1
    call rt__open_name
    test rax, rax
    js 1f
    mov r12, rax
    mov rdi, rax
    mov rsi, rbx
    call rt__info_fill
    mov rdi, r12
    mov rsi, rax
    call rt__close_with
1:  LEAVE_5
    ret

// rt_name_remove(directory, name, n, kind) -> 0. kind 0: a file or a link, 1: an empty directory
FUNC rt_name_remove
    PROBE
    ENTER_5 32 + 16
    mov r12, rcx
    mov r8d, FILE_DELETE
    mov ecx, NEW_OPEN
    xor r9d, r9d
    mov r10d, 1
    call rt__open_name
    test rax, rax
    js 9f
    mov rbx, rax
    mov rcx, rax
    mov edx, 9                          // FileAttributeTagInfo
    lea r8, [rsp + 32]
    mov r9d, 8
    WIN GetFileInformationByHandleEx
    test eax, eax
    jz 7f
    mov rdi, rbx
    call rt__is_link
    mov ecx, [rsp + 32]
    cmp eax, 1
    je 1f                               // a link to a directory is a link
    test ecx, ATTRIBUTE_DIRECTORY
    jz 1f
    mov rax, -EISDIR
    test r12, r12
    jz 8f
    jmp 2f
1:  mov rax, -ENOTDIR
    test r12, r12
    jnz 8f
    // The name is gone at once, also when somebody has the file open, and also when it is read-only
2:  mov dword ptr [rsp + 32], 0x13
    mov rdi, rbx
    mov esi, 21                         // FileDispositionInfoEx
    lea rdx, [rsp + 32]
    mov ecx, 4
    call rt__file_set
    cmp rax, -(ERRNO_OWN + 87)         // this disk does not know that
    je 3f
    cmp rax, -EINVAL
    je 3f
    cmp rax, -ENOTSUP
    jne 8f
3:  mov dword ptr [rsp + 32], 1
    mov rdi, rbx
    mov esi, 4                          // FileDispositionInfo
    lea rdx, [rsp + 32]
    mov ecx, 1
    call rt__file_set
    jmp 8f
7:  call rt__failed
8:  mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 32 + 16
    ret

// rt_name_rename(directory, name, n, to directory, to name, n, how) -> 0. how 0: what had the new name is replaced in one step,
// 1: the new name must be free
#define RENAME_STATUS 48                // frame: the arguments of NtSetInformationFile, its answer, struct FILE_RENAME_INFORMATION
#define RENAME_RECORD 64
#define RENAME_ROOM (RENAME_RECORD + 32 + WIDE_BYTES)
FUNC rt_name_rename
    PROBE
    mov rax, [rsp + 8]                  // the seventh argument
    ENTER_5 RENAME_ROOM
    mov r12, rcx
    mov r13, r8
    mov r14, r9
    mov r15, rax
    mov r8d, FILE_DELETE
    mov ecx, NEW_OPEN
    xor r9d, r9d
    mov r10d, 1
    call rt__open_name
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, r13
    mov rsi, r14
    lea rdx, [rsp + RENAME_RECORD + 20]
    call rt__wide_name
    test rax, rax
    js 8f
    lea r14d, [rax + rax]
    mov ecx, 0x43                       // replace, at once also when it is open, also a read-only one
    test r15, r15
    jz 1f
    mov ecx, 2
1:  mov [rsp + RENAME_RECORD], rcx
    mov [rsp + RENAME_RECORD + 8], r12
    mov [rsp + RENAME_RECORD + 16], r14d
    mov dword ptr [rsp + 32], 65        // FileRenameInformationEx
    call Lrename
    cmp eax, 0xC0000003                 // this system or disk does not know that
    je 2f
    cmp eax, 0xC000000D
    je 2f
    cmp eax, 0xC0000010
    je 2f
    cmp eax, 0xC00000BB
    jne 3f
2:  xor ecx, ecx
    test r15, r15
    setz cl
    mov [rsp + RENAME_RECORD], rcx
    mov dword ptr [rsp + 32], 10        // FileRenameInformation
    call Lrename
3:  mov edi, eax
    xor eax, eax
    test edi, edi
    jns 8f
    call rt__status_failed
8:  mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 RENAME_ROOM
    ret

// In the frame of rt_name_rename -> eax = NTSTATUS
LOCAL Lrename
    lea r8, [rsp + 8 + RENAME_RECORD]
    lea rdx, [rsp + 8 + RENAME_STATUS]
    mov eax, [rsp + 8 + 32]
    ENTER
    sub rsp, 48
    mov [rsp + 32], eax
    mov rcx, rbx
    lea r9d, [r14 + 20 + 2]
    WIN NtSetInformationFile
    leave
    ret

// rt_name_clone(fd, directory, name, n), rt_file_clone(fd): only some volumes could do it, copying is up to the library
FUNC rt_name_clone
    FAIL ENOTSUP
    ret

FUNC rt_file_clone
    FAIL ENOTSUP
    ret

// rt_link_read(directory, name, n, out, capacity) -> bytes: where a link leads, as it is written in it
#define LINK_AREA 48                    // frame: arguments, bytes that came, struct REPARSE_DATA_BUFFER
#define LINK_ROOM (LINK_AREA + WIDE_BYTES * 2 + 3 * WIDE_UNITS + 8)
FUNC rt_link_read
    PROBE
    ENTER_5 LINK_ROOM + 32
    mov r12, rcx
    mov r13, r8
    mov r8d, FILE_LOOK
    mov ecx, NEW_OPEN
    xor r9d, r9d
    mov r10d, 1
    call rt__open_name
    test rax, rax
    js 9f
    mov rbx, rax
    mov rcx, rax
    mov edx, 0x900A8                    // FSCTL_GET_REPARSE_POINT
    xor r8d, r8d
    xor r9d, r9d
    lea rax, [rsp + LINK_AREA + 32]
    mov [rsp + 32], rax
    mov qword ptr [rsp + 40], WIDE_BYTES * 2
    lea rax, [rsp + LINK_AREA + 16]
    mov [rsp + 48], rax
    mov qword ptr [rsp + 56], 0
    WIN DeviceIoControl
    test eax, eax
    jz 7f
    lea rdi, [rsp + LINK_AREA + 32]
    lea rsi, [rdi + 20]
    cmp dword ptr [rdi], 0xA000000C     // a symbolic link
    je 1f
    lea rsi, [rdi + 16]
    cmp dword ptr [rdi], 0xA0000003     // a place where another directory hangs
    jne 6f
1:  movzx ecx, word ptr [rdi + 12]      // the name for people
    movzx edx, word ptr [rdi + 14]
    test edx, edx
    jnz 2f
    movzx ecx, word ptr [rdi + 8]
    movzx edx, word ptr [rdi + 10]
2:  lea eax, [rcx + rdx]
    cmp eax, 2 * WIDE_BYTES - 32
    ja 5f
    cmp edx, WIDE_BYTES - 2
    ja 5f
    lea rdi, [rsi + rcx]
    mov word ptr [rdi + rdx], 0
    lea rsi, [rsp + LINK_AREA + 32 + 2 * WIDE_BYTES]
    call rt__narrow
    lea rdi, [rsp + LINK_AREA + 32 + 2 * WIDE_BYTES]
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
    jmp 8f
5:  FAIL ENAMETOOLONG
    jmp 8f
6:  FAIL EINVAL
    jmp 8f
7:  call rt__failed
    cmp rax, -(ERRNO_OWN + 4390)       // it is no link
    mov rcx, -EINVAL
    cmove rax, rcx
8:  mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 LINK_ROOM + 32
    ret

// rt_dir_read(fd, out, capacity) -> number of entries, 0 = the end. An entry is ENTRY_HEAD bytes and the name, filled up with
// zeros to a multiple of 8. The order is that of the volume. . and .. are left out
FUNC rt_dir_read
    PROBE
    ENTER_5 48
    cmp rdx, LIST_AREA_MIN
    jb 8f
    mov r12, rsi                        // where the next entry goes
    mov r14, rdx
    call rt__fd_handle
    mov rbx, rax
    // The system writes into the second half, from there the entries move forward. One of ours is at most a third longer than one
    // of the system, so it never reaches what was not read yet
    shr r14, 1
    and r14, -16
    lea r13, [r12 + r14]                // entry of the system
    cmp r14, 0x10000
    mov eax, 0x10000
    cmova r14, rax                      // some machines in the network refuse more
1:  mov rcx, rbx
    mov edx, 10                         // FileIdBothDirectoryInfo
    mov r8, r13
    mov r9d, r14d
    WIN GetFileInformationByHandleEx
    test eax, eax
    jz 7f
    xor r15d, r15d                      // entries
    mov r14, r13
2:  mov ecx, [r14 + 60]                 // bytes of the name
    lea rsi, [r14 + 104]
    cmp ecx, 2 * 255
    ja 6f
    cmp ecx, 4
    ja 4f
    cmp word ptr [rsi], '.'
    jne 4f
    cmp ecx, 2
    je 5f
    cmp word ptr [rsi + 2], '.'
    je 5f
    // All fields are taken first: the name goes over them, and the zero behind it may lie in the next entry
4:  mov eax, [r14 + 56]
    mov edx, FILE_PLAIN
    test eax, ATTRIBUTE_LINK
    jz 41f
    test dword ptr [r14 + 64], 0x20000000 // kind of the reparse point
    jnz 42f
41: test eax, ATTRIBUTE_DIRECTORY
    jz 43f
    mov edx, FILE_DIRECTORY
    jmp 43f
42: mov edx, FILE_LINK
43: mov rdi, [r14 + 24]
    call rt__nanos
    mov r8, [r14 + 40]
    mov r9, [r14 + 96]
    mov r10d, [r14]
    mov [r12 + ENTRY_KIND], rdx
    mov [r12 + ENTRY_SIZE], r8
    mov [r12 + ENTRY_MODIFIED], rax
    mov [r12 + ENTRY_ID], r9
    lea rdi, [r12 + ENTRY_HEAD]
    mov r8, rdi
    lea r11, [rsi + rcx]                // end of the name
3:  cmp rsi, r11
    jae 31f
    call Lname_sign
    jmp 3b
31: mov rax, rdi
    sub rax, r8
    mov [r12 + ENTRY_NAME_BYTES], rax
32: test dil, 7
    jz 33f
    mov byte ptr [rdi], 0
    inc rdi
    jmp 32b
33: mov r12, rdi
    inc r15
    jmp 51f
5:  mov r10d, [r14]
51: test r10d, r10d
    jz 52f
    add r14, r10
    jmp 2b
52: mov rax, r15
    test r15, r15
    jnz 9f
    mov r14d, LIST_AREA_MIN / 2         // only . and ..: once more
    jmp 1b
6:  FAIL EIO
    jmp 9f
7:  WIN GetLastError
    mov edi, eax
    xor eax, eax
    cmp edi, 18                         // no more
    je 9f
    cmp edi, 2                          // an empty volume
    je 9f
    call rt__error_number
    neg rax
    cmp rax, -(ERRNO_OWN + 87)
    mov rcx, -ENOTDIR
    cmove rax, rcx
    cmp rax, -EINVAL
    cmove rax, rcx
    jmp 9f
8:  FAIL EINVAL
9:  LEAVE_5 48
    ret

// Of rt_dir_read: one character of the name, rsi = where, r11 = its end, rdi = where it goes. Changes rax rcx rdx
LOCAL Lname_sign
    movzx eax, word ptr [rsi]
    add rsi, 2
    lea ecx, [rax - 0xD800]
    cmp ecx, 0x800
    jae 2f
    mov eax, 0xFFFD                     // half a pair
    cmp ecx, 0x400
    jae 2f
    cmp rsi, r11
    jae 2f
    movzx edx, word ptr [rsi]
    sub edx, 0xDC00
    cmp edx, 0x400
    jae 2f
    add rsi, 2
    shl ecx, 10
    lea eax, [rcx + rdx + 0x10000]
2:  test eax, eax
    jnz 3f
    mov eax, 0xFFFD
3:  jmp rt__utf8

// ---- files as memory -----------------------------------------------------------------------------------------------------------

// rt_file_map(fd, offset, n, how) -> address. how 0: to read, 1: to change privately, 2: changes go to the file. The offset is a
// multiple of 64 KiB
FUNC rt_file_map
    PROBE
    cmp rcx, 2
    ja 8f
    test rsi, 0xFFFF
    jnz 8f
    test rdx, rdx
    jle 8f
    ENTER_5 48
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call rt__fd_handle
    mov rcx, rax
    xor edx, edx
    lea rax, [rip + Lmap_ways]
    movzx r8d, byte ptr [rax + 2 * r14]
    movzx r15d, byte ptr [rax + 2 * r14 + 1]
    xor r9d, r9d
    mov [rsp + 32], r9
    mov [rsp + 40], r9
    WIN CreateFileMappingW
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rcx, rax
    mov edx, r15d
    mov r8, r12
    shr r8, 32
    mov r9d, r12d
    mov [rsp + 32], r13
    WIN MapViewOfFile
    test rax, rax
    jnz 1f
    call rt__failed
1:  mov rdi, rbx                        // the view holds it
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 48
    ret
7:  call rt__failed
    jmp 9b
8:  FAIL EINVAL
    ret

.section .rodata, "a", @progbits
Lmap_ways:                              // PAGE_*, FILE_MAP_*
    .byte 2, 4,  8, 1,  4, 6

// rt_file_unmap(address, n) -> 0
FUNC rt_file_unmap
    PROBE
    ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN UnmapViewOfFile
    test eax, eax
    mov eax, 0
    jnz 1f
    call rt__failed
1:  leave
    ret

// rt_file_advise(address, n, how) -> 0: the system finds out by itself
FUNC rt_file_advise
    dec rdx
    cmp rdx, 3
    ja 1f
    xor eax, eax
    ret
1:  FAIL EINVAL
    ret

// ---- the terminal ---------------------------------------------------------------------------------------------------------------

// rt_term_size(fd) -> columns * 65536 + lines
FUNC rt_term_size
    PROBE
    ENTER
    sub rsp, 64
    call rt__fd_handle
    mov rcx, rax
    lea rdx, [rsp + 32]                 // struct CONSOLE_SCREEN_BUFFER_INFO: the window stands at 10
    WIN GetConsoleScreenBufferInfo
    test eax, eax
    jz 1f
    movsx eax, word ptr [rsp + 32 + 14]
    movsx ecx, word ptr [rsp + 32 + 10]
    sub eax, ecx
    inc eax
    shl eax, 16
    movsx ecx, word ptr [rsp + 32 + 16]
    movsx edx, word ptr [rsp + 32 + 12]
    sub ecx, edx
    lea eax, [rax + rcx + 1]
    leave
    ret
1:  FAIL ENOTTY
    leave
    ret

#define RAW_FD 0                        // what rt_term_raw remembers
#define RAW_STATE 8

// rt_term_raw(fd) -> handle: keys arrive one by one, as the sequences that other terminals send, and are not shown.
// rt_term_restore(handle) ends that
FUNC rt_term_raw
    PROBE
    ENTER_5 48
    call rt__fd_handle
    mov r12, rax
    mov rcx, rax
    lea rdx, [rsp + 32]
    WIN GetConsoleMode
    test eax, eax
    jz 7f
    mov edi, 16
    call rt__heap_take
    test rax, rax
    jz 8f
    mov rbx, rax
    mov [rbx + RAW_FD], r12
    mov eax, [rsp + 32]
    mov [rbx + RAW_STATE], rax
    and eax, 0xFFFFFFF8                 // not line by line, not shown, Ctrl-C is a key
    or eax, 0x200
    mov rcx, r12
    mov edx, eax
    WIN SetConsoleMode
    test eax, eax
    mov rax, rbx
    jnz 9f
    call rt__failed
    mov r12, rax
    mov rdi, rbx
    call rt__heap_give
    mov rax, r12
9:  LEAVE_5 48
    ret
7:  FAIL ENOTTY
    jmp 9b
8:  FAIL ENOMEM
    jmp 9b

// rt_term_restore(handle) -> 0. The handle is gone
FUNC rt_term_restore
    PROBE
    ENTER
    push rdi
    sub rsp, 40
    mov rcx, [rdi + RAW_FD]
    mov edx, [rdi + RAW_STATE]
    WIN SetConsoleMode
    mov rdi, [rbp - 8]
    call rt__heap_give
    xor eax, eax
    leave
    ret

// ---- facts ---------------------------------------------------------------------------------------------------------------------------

// rt_clock_cpu(which) -> nanoseconds of computing. which 0: of the process, 1: of this thread
FUNC rt_clock_cpu
    PROBE
    ENTER
    sub rsp, 80
    mov rcx, -1                         // this process, this thread
    lea rax, [rsp + 48]
    mov [rsp + 32], rax
    lea r9, [rsp + 56]
    lea r8, [rsp + 64]
    lea rdx, [rsp + 72]
    test rdi, rdi
    jnz 1f
    WIN GetProcessTimes
    jmp 2f
1:  mov rcx, -2
    WIN GetThreadTimes
2:  mov rax, [rsp + 48]
    add rax, [rsp + 56]
    imul rax, rax, 100
    leave
    ret

// rt_error_text(code, out, capacity) -> bytes: what is known about an error
FUNC rt_error_text
    PROBE
    ENTER_5 128
    mov r12, rsi
    mov r13, rdx
    mov rsi, rsp
    call rt__error_words
    mov rdi, rsp
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
    LEAVE_5 128
    ret

TEXTS
Lfact_memory:
    .asciz "hw.memsize"
Lfact_cores:
    .asciz "hw.logicalcpu"

// rt_fact(name, n, out, bytes) -> bytes of the answer: hw.memsize and hw.logicalcpu are known
FUNC rt_fact
    PROBE
    ENTER_5
    mov rbx, rdx
    mov r12, rcx
    mov r13, rdi
    mov r14, rsi
    cmp r12, 8
    jb 8f
    lea rdx, [rip + Lfact_memory]
    call Lsame
    jne 1f
    call rt__machine_memory
    jmp 2f
1:  lea rdx, [rip + Lfact_cores]
    call Lsame
    jne 7f
    call rt__machine_facts
    mov eax, [rip + rt__machine + MACHINE_FAST]
2:  mov [rbx], rax
    mov eax, 8
9:  LEAVE_5
    ret
7:  FAIL ENOENT
    jmp 9b
8:  FAIL ERANGE
    jmp 9b

// r13 = text, r14 = bytes, rdx = C string -> flags: equal
LOCAL Lsame
    xor ecx, ecx
1:  movzx eax, byte ptr [rdx + rcx]
    cmp rcx, r14
    je 2f
    cmp al, [r13 + rcx]
    jne 3f
    inc rcx
    jmp 1b
2:  test eax, eax
3:  ret

// rdi = descriptor -> rax = a new one for the same open file, or minus an error
INNER rt__fd_copy
    ENTER
    sub rsp, 64
    call rt__fd_handle
    mov rcx, -1                         // this process
    mov rdx, rax
    mov r8, rcx
    lea r9, [rsp + 56]
    mov qword ptr [rsp + 32], 0
    mov qword ptr [rsp + 40], 0         // other programs do not inherit it
    mov qword ptr [rsp + 48], 2         // with the same rights
    WIN DuplicateHandle
    test eax, eax
    mov rax, [rsp + 56]
    jnz 1f
    call rt__failed
1:  leave
    ret

// ---- the zone of this machine ----------------------------------------------------------------------------------------------------

#define ZONE_BIAS 32                    // frame of rt__zone_rule: struct TIME_ZONE_INFORMATION
#define ZONE_STANDARD_DATE (ZONE_BIAS + 68)
#define ZONE_STANDARD_BIAS (ZONE_BIAS + 84)
#define ZONE_DAYLIGHT_DATE (ZONE_BIAS + 152)
#define ZONE_DAYLIGHT_BIAS (ZONE_BIAS + 168)
#define ZONE_ROOM (32 + 176)

// rdi = area of 128 bytes: the rule of the zone as in the variable TZ, a C string. Its names are the offsets: Windows has only
// names in the language of the user
INNER rt__zone_rule
    ENTER_5 ZONE_ROOM
    mov rbx, rdi
    lea rcx, [rsp + ZONE_BIAS]
    WIN GetTimeZoneInformation
    cmp eax, -1
    jne 1f
    mov dword ptr [rbx], 0x30435455     // UTC0
    mov byte ptr [rbx + 4], 0
    jmp 9f
1:  mov r12d, [rsp + ZONE_BIAS]
    add r12d, [rsp + ZONE_STANDARD_BIAS]
    call Loffset
    cmp word ptr [rsp + ZONE_DAYLIGHT_DATE + 2], 0
    je 8f                               // no summer time
    cmp word ptr [rsp + ZONE_DAYLIGHT_DATE], 0
    jne 8f                              // for one year only
    mov r12d, [rsp + ZONE_BIAS]
    add r12d, [rsp + ZONE_DAYLIGHT_BIAS]
    call Loffset
    lea r13, [rsp + ZONE_DAYLIGHT_DATE]
    call Lchange
    lea r13, [rsp + ZONE_STANDARD_DATE]
    call Lchange
8:  mov byte ptr [rbx], 0
9:  LEAVE_5 ZONE_ROOM
    ret

// r12d = minutes that are missing to UTC, rbx = where the text goes: <+02:30>-2:30
LOCAL Loffset
    ENTER
    mov word ptr [rbx], 0x2B3C          // <+
    mov ecx, '-'
    test r12d, r12d
    jle 1f
    mov [rbx + 1], cl
1:  add rbx, 2
    mov eax, r12d
    neg eax
    cmovs eax, r12d
    mov r14d, eax
    call Lclock
    mov byte ptr [rbx], '>'
    inc rbx
    test r12d, r12d
    jns 2f
    mov byte ptr [rbx], '-'
    inc rbx
2:  call Lclock
    pop rbp
    ret

// r14d = minutes: hours, and the minutes when there are some
LOCAL Lclock
    ENTER
    mov eax, r14d
    xor edx, edx
    mov ecx, 60
    div ecx
    mov r15d, edx
    call Ltwo
    test r15d, r15d
    jz 1f
    mov byte ptr [rbx], ':'
    inc rbx
    mov eax, r15d
    call Ltwo
1:  pop rbp
    ret

// eax = number below 100: two digits
LOCAL Ltwo
    xor edx, edx
    mov ecx, 10
    div ecx
    add eax, '0'
    add edx, '0'
    mov [rbx], al
    mov [rbx + 1], dl
    add rbx, 2
    ret

// r13 = SYSTEMTIME: ,M3.5.0/02
LOCAL Lchange
    ENTER
    mov word ptr [rbx], 0x4D2C          // ,M
    add rbx, 2
    movzx eax, word ptr [r13 + 2]
    call Ltwo
    mov byte ptr [rbx], '.'
    movzx eax, word ptr [r13 + 6]
    add eax, '0'
    mov [rbx + 1], al
    mov byte ptr [rbx + 2], '.'
    movzx eax, word ptr [r13 + 4]
    add eax, '0'
    mov [rbx + 3], al
    mov byte ptr [rbx + 4], '/'
    add rbx, 5
    movzx eax, word ptr [r13 + 8]
    imul r14d, eax, 60
    movzx eax, word ptr [r13 + 10]
    add r14d, eax
    call Lclock
    pop rbp
    ret
