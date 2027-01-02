// How a program comes to files, places and variables on Windows. Rules and numbers: sys.inc. Contract: docs/system.md.
//
// What a program may open is decided in the library (std/rights.rush). Here are the facts the decision needs, and calls that
// cannot be led astray between the look and the use. Cells do not exist here yet, so there is no channel to a server
#include "sys.inc"

#define RIGHTS_BYTES 0x10000            // its pages can be read only once it is given
#define RIGHTS_SET 0                    // 32 bits: 0 nobody has given anything, 1 it is being written, 2 done
#define RIGHTS_COUNT 8
#define RIGHTS_TEXT 16

#define PRIVATE_BYTES (8 + PATH_AREA)

ZEROS Lrights_area, RIGHTS_BYTES, 16
ZEROS Lprivate_lock, 4, 2
ZEROS Lprivate, PATH_AREA, 3            // the private directory of this process, with a zero behind it

TEXTS
Lpath_variable:
    .asciz "PATH"
Lhere:
    .asciz "."
Lall:
    .ascii "all"

// ---- what the process may open ---------------------------------------------------------------------------

// rush run on Windows uses a separate executable. The driver refuses
// --expect-http there. An ordinary client always uses its status policy.
FUNC rt_http_match
    xor eax, eax
    ret

// rt_rights_set(text, n) -> 0, or -ERR_LOCKED: they were given before. Whoever starts the program calls this once,
// before any code of the program runs. The form of the text: docs/system.md
FUNC rt_rights_set
    PROBE
    ENTER_5 48
    mov r12, rdi
    mov r13, rsi
    cmp rsi, RIGHTS_BYTES - RIGHTS_TEXT
    ja 8f
    lea rbx, [rip + Lrights_area]
    cmp dword ptr [rbx], 0              // not with cmpxchg: afterwards the page cannot be written
    jne 7f
    xor eax, eax
    mov ecx, 1
    lock cmpxchg [rbx], ecx
    jne 7f
    mov [rbx + RIGHTS_COUNT], r13
    lea rdi, [rbx + RIGHTS_TEXT]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov dword ptr [rbx], 2
    mov rcx, rbx
    mov edx, RIGHTS_BYTES
    mov r8d, 2                          // to read
    lea r9, [rsp + 32]
    WIN VirtualProtect
    test eax, eax
    mov eax, 0
    jnz 9f
    call rt__failed
9:  LEAVE_5 48
    ret
7:  FAIL ERR_LOCKED
    jmp 9b
8:  FAIL E2BIG
    jmp 9b

// rt_rights(out) -> 0: address and bytes of the text. An executable that nobody gave rights to may do whatever its user may
FUNC rt_rights
    lea rax, [rip + Lall]
    mov ecx, 3
    lea rdx, [rip + Lrights_area]
    cmp dword ptr [rdx], 0
    je 1f
    lea rax, [rdx + RIGHTS_TEXT]
    xor ecx, ecx
    cmp dword ptr [rdx], 2
    jne 1f
    mov rcx, [rdx + RIGHTS_COUNT]
1:  mov [rdi], rax
    mov [rdi + 8], rcx
    xor eax, eax
    ret

// rt_bound(record, i, out) -> 1: address and bytes of the right at place i in a bound that holds now, record 0 is that of the
// innermost function with `uses`. 0 = it has no more rights, -1 = no more functions. The records: rt_uses_begin
FUNC rt_bound
    PROBE
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    call rt_uses
1:  test rax, rax
    jz 3f
    test r12, r12
    jz 2f
    mov rax, [rax]
    dec r12
    jmp 1b
2:  cmp r13, [rax + 8]
    jae 4f
    shl r13, 4
    mov rcx, [rax + r13 + 16]
    mov rdx, [rax + r13 + 24]
    mov [r14], rcx
    mov [r14 + 8], rdx
    mov eax, 1
    jmp 5f
3:  mov rax, -1
    jmp 5f
4:  xor eax, eax
5:  LEAVE_5
    ret

// ---- paths -----------------------------------------------------------------------------------------------------

// rt_path_open(directory, path, n, how) -> descriptor of a file or directory that exists. The path has any number
// of parts, but neither `..` nor a link leads out of the directory: every part is opened in the one before it, a link is ELOOP,
// `..` ENOTCAPABLE. Without a directory (-1) the path begins with a drive, as C:/, or with //machine/share/. New files are made
// with rt_name_open, emptying one is left to rt_fd_cut: both only when it is known what was opened
FUNC rt_path_open
    PROBE
    ENTER_5 16
    mov r12, rsi                        // what is left of the path
    lea r13, [rsi + rdx]
    mov r14d, ecx
    mov rbx, rdi                        // directory that is open now
    mov qword ptr [rsp], 0              // 1 = it is ours
    test ecx, OPEN_CREATE + OPEN_NEW + OPEN_CUT
    jnz 8f
    test rdx, rdx
    jz 8f
    test rdi, rdi
    jns 2f
    // The part that is no directory of another one: C:/ or //machine/share
    call Lroot_part
    test rax, rax
    jz 8f
    mov rdi, r12
    mov rsi, rax
    add r12, rax
    mov edx, FILE_TRAVERSE
    mov ecx, NEW_OPEN
    mov r8d, FOR_DIRECTORY
    mov rax, r12
1:  cmp rax, r13                        // the path is the root itself: with the rights that are asked for
    jae 11f
    cmp byte ptr [rax], '/'
    jne 12f
    inc rax
    jmp 1b
11: mov edi, r14d
    call rt__open_flags
    test rax, rax
    js 9f
    mov rdi, r12
    sub rdi, rsi
12: call rt__open_any
    test rax, rax
    js 9f
    mov rbx, rax
    mov qword ptr [rsp], 1
2:  cmp r12, r13
    jae 7f
    cmp byte ptr [r12], '/'
    jne 3f
    inc r12
    jmp 2b
    // One part, up to the next slash
3:  mov r15, r12
4:  inc r15
    cmp r15, r13
    jae 5f
    cmp byte ptr [r15], '/'
    jne 4b
5:  mov rdx, r15
    sub rdx, r12
    cmp rdx, 1
    jne 51f
    cmp byte ptr [r12], '.'
    jne 51f
    mov r12, r15
    jmp 2b
51: cmp rdx, 2
    jne 52f
    cmp byte ptr [r12], '.'
    jne 52f
    cmp byte ptr [r12 + 1], '.'
    je 6f
52: mov edi, OPEN_DIRECTORY
    mov rax, r15                        // is it the last one?
53: cmp rax, r13
    jae 54f
    cmp byte ptr [rax], '/'
    jne 55f
    inc rax
    jmp 53b
54: mov edi, r14d
55: call rt__open_flags
    test rax, rax
    js 91f
    mov r9d, r8d
    mov r8d, edx
    mov rdx, r15
    sub rdx, r12
    mov rsi, r12
    mov rdi, rbx
    xor r10d, r10d
    call rt__open_name
    mov r12, r15
    mov r15, rax
    call Lleave
    mov rax, r15
    test rax, rax
    js 9f
    mov rbx, rax
    mov qword ptr [rsp], 1
    jmp 2b
6:  FAIL ENOTCAPABLE
91: mov r15, rax
    call Lleave
    mov rax, r15
    jmp 9f
    // The end of the path
7:  cmp qword ptr [rsp], 0
    je 71f
    mov rdi, rbx
    mov esi, r14d
    call rt__only_files
    jmp 9f
71: mov rdi, rbx                        // the directory itself, which stays with the caller
    call rt__fd_copy
    jmp 9f
8:  FAIL EINVAL
9:  LEAVE_5 16
    ret

// In the frame of rt_path_open: the directory in rbx is closed when it is ours
LOCAL Lleave
    cmp qword ptr [rsp + 8], 0
    jne 1f
    ret
1:  ENTER
    sub rsp, 32
    mov rcx, rbx
    WIN CloseHandle
    leave
    ret

// r12 = path, r13 = its end -> rax = bytes of C:/ or //machine/share, 0 = it does not begin like that. Keeps the rest
LOCAL Lroot_part
    mov rcx, r13
    sub rcx, r12
    xor eax, eax
    cmp rcx, 3
    jb 9f
    movzx edx, byte ptr [r12]
    or edx, 0x20
    sub edx, 'a'
    cmp edx, 26
    jae 1f
    cmp byte ptr [r12 + 1], ':'
    jne 9f
    cmp byte ptr [r12 + 2], '/'
    jne 9f
    mov eax, 3
9:  ret
1:  cmp word ptr [r12], 0x2F2F
    jne 9b
    mov edx, 2                          // slashes that are still to come, the one behind the share or the end
    mov ecx, 2
2:  lea r8, [r12 + rcx]
    cmp r8, r13
    jae 3f
    cmp byte ptr [r8], '/'
    jne 4f
    dec edx
    jz 5f
4:  inc rcx
    jmp 2b
3:  cmp edx, 1
    jne 9b
5:  mov eax, ecx
    ret

// rt_any_open(path, n, how, mode) -> descriptor: as every other program opens it, links are followed, all kinds are allowed. For
// processes that may do what their user may do
FUNC rt_any_open
    PROBE
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov edi, edx
    call rt__open_flags
    test rax, rax
    js 9f
    mov rdi, r12
    mov rsi, r13
    test r14d, OPEN_LAST_LINK
    jz 1f
    or r8d, FOR_LINK
1:  call rt__open_any
    test rax, rax
    js 9f
    mov rbx, rax
    test r14d, OPEN_LAST_LINK
    jz 2f
    mov rdi, rax
    call rt__is_link
    cmp eax, 1
    je 8f
2:  mov rdi, rbx
    mov esi, r14d
    call rt__open_cut
9:  LEAVE_5
    ret
8:  mov rdi, rbx
    mov rsi, -ELOOP
    call rt__close_with
    jmp 9b

// rt_any_info(path, n, info, follow) -> 0: the record INFO_* is filled. follow 0: of a link itself
FUNC rt_any_info
    PROBE
    ENTER_5
    mov r12, rdx
    xor r8d, r8d
    mov eax, FOR_LINK
    test rcx, rcx
    cmovz r8d, eax
    mov edx, FILE_LOOK
    mov ecx, NEW_OPEN
    call rt__open_any
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, rax
    mov rsi, r12
    call rt__info_fill
    mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5
    ret

// rt_real_path(path, n, out, capacity) -> bytes: the path without links, as the system would report it. What does
// not exist yet keeps its text. For the rights that a program is started with, not for deciding about a path
// that somebody can change meanwhile
FUNC rt_real_path
    PROBE
    ENTER_5 2 * PATH_AREA
    mov r12, rdx
    mov r13, rcx
    cmp rsi, PATH_AREA
    jae 7f
    test rsi, rsi
    jz 8f
    mov r14, rsi                        // so much of the text is looked for
    mov r15, rsi
    mov rcx, rsi
    mov rsi, rdi
    mov rdi, rsp
    rep movsb
    xor ecx, ecx
1:  cmp byte ptr [rsp + rcx], '\\'
    jne 2f
    mov byte ptr [rsp + rcx], '/'
2:  inc rcx
    cmp rcx, r15
    jb 1b
3:  mov rdi, rsp
    mov rsi, r14
    lea rdx, [rsp + PATH_AREA]
    call rt__real
    test rax, rax
    jns 5f
    cmp rax, -ENOENT
    je 31f
    cmp rax, -ENOTDIR
    jne 9f
    // Without its last part. The slash behind a drive stays
31: mov rcx, r14
32: test rcx, rcx
    jz 9f
    dec rcx
    cmp byte ptr [rsp + rcx], '/'
    jne 32b
    test rcx, rcx
    jz 9f
    cmp byte ptr [rsp + rcx - 1], ':'
    jne 33f
    lea rdx, [rcx + 1]
    cmp rdx, r14
    jae 9f                              // the drive itself is not there
    mov rcx, rdx
33: mov r14, rcx
    jmp 3b
5:  mov rbx, rax
    // rbx bytes that exist, then the rest of the text with one slash between them
    cmp r14, r15
    jae 6f
    lea rdi, [rsp + PATH_AREA + rbx]
    cmp byte ptr [rdi - 1], '/'
    je 51f
    mov byte ptr [rdi], '/'
    inc rdi
51: lea rsi, [rsp + r14]
    mov rcx, r15
    sub rcx, r14
52: cmp byte ptr [rsi], '/'
    jne 53f
    inc rsi
    dec rcx
    jnz 52b
53: lea rax, [rsp + 2 * PATH_AREA - 1]
    sub rax, rdi
    cmp rcx, rax
    ja 7f
    rep movsb
    mov byte ptr [rdi], 0
6:  lea rdi, [rsp + PATH_AREA]
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
9:  LEAVE_5 2 * PATH_AREA
    ret
7:  FAIL ENAMETOOLONG
    jmp 9b
8:  FAIL EINVAL
    jmp 9b

// rdi = path that exists, rsi = bytes, rdx = area of PATH_AREA -> rax = bytes of the path without links, a C string; or minus an error
INNER rt__real
    ENTER_5
    mov r12, rdx
    mov edx, FILE_LOOK
    mov ecx, NEW_OPEN
    xor r8d, r8d
    call rt__open_any
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, rax
    mov rsi, r12
    mov edx, PATH_AREA - 1
    call rt_fd_path
    test rax, rax
    js 1f
    mov byte ptr [r12 + rax], 0
1:  mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5
    ret

// rt_here(out, capacity) -> bytes of the path of the working directory, without links
FUNC rt_here
    PROBE
    ENTER_5 PATH_AREA
    mov r12, rdi
    mov r13, rsi
    lea rdi, [rip + Lhere]
    mov esi, 1
    mov rdx, rsp
    call rt__real
    test rax, rax
    js 9f
    mov rdi, rsp
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
9:  LEAVE_5 PATH_AREA
    ret

// ---- the private directory ----------------------------------------------------------------------------------------

// rt_private_dir(out, capacity, make) -> bytes of the path of a directory for this process alone. It is made at the first
// call with make = 1 and removed with everything in it when the process ends; make = 0: 0 while there is none
FUNC rt_private_dir
    PROBE
    ENTER_5 32 + WIDE_BYTES + 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    lea rdi, [rip + Lprivate_lock]
    call rt__lock_take
    lea rbx, [rip + Lprivate]
    cmp byte ptr [rbx], 0
    jne 5f
    xor eax, eax
    test r14, r14
    jz 6f
    mov ecx, PATH_AREA - 40
    lea rdx, [rsp + 32]
    WIN GetTempPathW                    // a `\` is the last sign
    mov rcx, -ENOENT
    test eax, eax
    jz 7f
    cmp eax, PATH_AREA - 40
    jae 7f
    lea r14, [rsp + 32 + 2 * rax]
    lea rdi, [rsp + 32 + WIDE_BYTES]
    mov esi, 8
    call rt__entropy
    // rush- and 16 digits
    mov rax, 0x0068007300750072
    mov [r14], rax
    mov word ptr [r14 + 8], '-'
    mov rdx, [rsp + 32 + WIDE_BYTES]
    mov ecx, 16
    lea rdi, [r14 + 10]
2:  mov eax, edx
    and eax, 15
    cmp eax, 10
    lea r8d, [rax + 'a' - 10]
    lea eax, [rax + '0']
    cmovae eax, r8d
    mov [rdi], ax
    add rdi, 2
    shr rdx, 4
    dec ecx
    jnz 2b
    mov word ptr [rdi], 0
    lea rcx, [rsp + 32]
    xor edx, edx                        // the directory for such files belongs to this user, and what is made in it as well
    WIN CreateDirectoryW
    test eax, eax
    jz 8f
    lea rdi, [rsp + 32]
    call Lprivate_note
    lea rax, [rip + Lprivate_remove]
    mov [rip + rt__at_end], rax
5:  mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call rt__text_give
6:  mov r12, rax
    lea rdi, [rip + Lprivate_lock]
    call rt__lock_give
    mov rax, r12
    LEAVE_5 32 + WIDE_BYTES + 16
    ret
7:  mov rax, rcx
    jmp 6b
8:  call rt__failed
    jmp 6b

// rdi = path in UTF-16: goes to Lprivate when it fits, three bytes for a unit at most
LOCAL Lprivate_note
    ENTER_5 3 * WIDE_UNITS + 8
    mov rsi, rsp
    call rt__narrow
    mov rdi, rsp
    lea rsi, [rip + Lprivate]
    mov edx, PATH_AREA - 1
    call rt__text_give
    LEAVE_5 3 * WIDE_UNITS + 8
    ret

// At the end of the process
LOCAL Lprivate_remove
    ENTER
    lea rdi, [rip + Lprivate]
    call rt__remove_tree
    pop rbp
    ret

// rdi = path, a C string: the directory goes away with everything in it. Links are removed, not followed
INNER rt__remove_tree
    ENTER_5
    mov r12, rdi
    xor r13d, r13d
1:  cmp byte ptr [r12 + r13], 0
    je 2f
    inc r13
    jmp 1b
2:  mov rdi, r12
    mov rsi, r13
    mov edx, OPEN_READ + OPEN_DIRECTORY + OPEN_LAST_LINK
    xor ecx, ecx
    call rt_any_open
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, rax
    call rt__empty_folder
    mov rcx, rbx
    sub rsp, 32
    WIN CloseHandle
    add rsp, 32
    // The directory itself, by its name in the one above it
    mov rcx, r13
3:  dec rcx
    jle 9f
    cmp byte ptr [r12 + rcx], '/'
    jne 3b
    lea r14, [r12 + rcx + 1]
    sub r13, rcx
    dec r13
    mov rdi, r12
    lea rsi, [rcx + 1]
    mov edx, OPEN_DIRECTORY
    xor ecx, ecx
    call rt_any_open
    test rax, rax
    js 9f
    mov rbx, rax
    mov rdi, rax
    mov rsi, r14
    mov rdx, r13
    mov ecx, 1
    call rt_name_remove
    mov rcx, rbx
    sub rsp, 32
    WIN CloseHandle
    add rsp, 32
9:  LEAVE_5
    ret

// rdi = open directory: everything in it is removed. Its area is memory of its own, because this calls itself
INNER rt__empty_folder
    ENTER_5
    mov rbx, rdi
    mov edi, 0x8000
    call rt__heap_take
    test rax, rax
    jz 9f
    mov r12, rax
1:  mov rdi, rbx
    mov rsi, r12
    mov edx, 0x8000
    call rt_dir_read
    test rax, rax
    jle 8f
    mov r14, rax
    mov r13, r12
2:  cmp qword ptr [r13 + ENTRY_KIND], FILE_DIRECTORY
    jne 3f
    mov rdi, rbx
    lea rsi, [r13 + ENTRY_HEAD]
    mov rdx, [r13 + ENTRY_NAME_BYTES]
    mov ecx, OPEN_READ + OPEN_DIRECTORY
    xor r8d, r8d
    call rt_name_open
    test rax, rax
    js 3f
    mov r15, rax
    mov rdi, rax
    call rt__empty_folder
    mov rdi, r15
    call rt_fd_close
3:  mov rdi, rbx
    lea rsi, [r13 + ENTRY_HEAD]
    mov rdx, [r13 + ENTRY_NAME_BYTES]
    xor ecx, ecx
    cmp qword ptr [r13 + ENTRY_KIND], FILE_DIRECTORY
    sete cl
    call rt_name_remove
    mov rax, [r13 + ENTRY_NAME_BYTES]
    lea r13, [r13 + rax + ENTRY_HEAD + 7]
    and r13, -8
    dec r14
    jnz 2b
    jmp 1b
8:  mov rdi, r12
    call rt__heap_give
9:  LEAVE_5
    ret

// ---- variables and programs -----------------------------------------------------------------------------------------

// rt_env_text(name, n, out) -> 0: address and bytes of the value of a variable, or -ENOENT
FUNC rt_env_text
    PROBE
    ENTER_5 NAME_AREA
    mov rbx, rdx
    dec rsi
    cmp rsi, NAME_AREA - 2              // empty, or longer than any that means something
    ja 8f
    lea rcx, [rsi + 1]
    mov rsi, rdi
    mov rdi, rsp
1:  mov al, [rsi]
    inc rsi
    cmp al, '='
    je 8f
    test al, al
    jz 8f
    mov [rdi], al
    inc rdi
    dec rcx
    jnz 1b
    mov byte ptr [rdi], 0
    mov rdi, rsp
    call rt_env
    test rax, rax
    jz 8f
    mov [rbx], rax
    mov rdi, rax
    call Lbytes
    mov [rbx + 8], rax
    xor eax, eax
9:  LEAVE_5 NAME_AREA
    ret
8:  FAIL ENOENT
    jmp 9b

// rdi = C string -> rax = its bytes
LOCAL Lbytes
    xor eax, eax
1:  cmp byte ptr [rdi + rax], 0
    je 2f
    inc rax
    jmp 1b
2:  ret

// rt_env_at(i, out) -> 0: address and bytes of the variable at place i as NAME=value, or -ENOENT behind the last. Those whose
// name begins with = belong to the system
FUNC rt_env_at
    PROBE
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    test rdi, rdi
    js 8f
    call rt__environment
    mov rdi, rax
1:  cmp byte ptr [rdi], 0
    je 8f
    call Lbytes_at
    cmp byte ptr [rdi], '='
    je 2f
    dec r12
    js 3f
2:  lea rdi, [rdi + rax + 1]
    jmp 1b
3:  mov [r13], rdi
    mov [r13 + 8], rax
    xor eax, eax
9:  LEAVE_5
    ret
8:  FAIL ENOENT
    jmp 9b
LOCAL Lbytes_at
    xor eax, eax
1:  cmp byte ptr [rdi + rax], 0
    je 2f
    inc rax
    jmp 1b
2:  ret

// rt_program_find(name, n, out, capacity) -> bytes of the path of a program. A name is looked for in the directories of PATH, of
// which only those that begin with a drive count; a path must begin with a drive itself. `.exe` may be left out. Files of
// commands (.bat, .cmd) are no programs: cmd.exe would read their arguments in a way that nobody can make safe
#define FIND_PATH 0
#define FIND_INFO (PATH_AREA + 16)
#define FIND_ROOM (FIND_INFO + 112)
FUNC rt_program_find
    PROBE
    ENTER_5 FIND_ROOM
    mov r12, rdi
    mov r13, rsi
    mov [rsp + PATH_AREA], rdx
    mov [rsp + PATH_AREA + 8], rcx
    dec rsi
    cmp rsi, PATH_AREA - 8
    ja 8f
    xor ecx, ecx
    xor edx, edx
1:  movzx eax, byte ptr [r12 + rcx]
    test eax, eax
    jz 8f
    cmp eax, '/'
    je 11f
    cmp eax, '\\'
    je 11f
    cmp eax, ':'
    jne 12f
11: mov edx, 1
12: inc rcx
    cmp rcx, r13
    jb 1b
    xor ebx, ebx                        // bytes in front of the name
    test edx, edx
    jz 2f
    cmp r13, 3
    jb 8f
    cmp byte ptr [r12 + 1], ':'
    je 13f
    cmp byte ptr [r12], '/'
    je 13f
    cmp byte ptr [r12], '\\'
    jne 8f
13: call Lprogram_test
    test rax, rax
    js 9f
    jmp 7f
2:  lea rdi, [rip + Lpath_variable]
    call rt_env
    mov r14, rax                        // next directory of the list
    mov r15, -ENOENT
    test rax, rax
    jz 6f
3:  xor ebx, ebx
    xor ecx, ecx
4:  movzx eax, byte ptr [r14 + rcx]
    test eax, eax
    jz 5f
    cmp eax, ';'
    je 5f
    inc rcx
    cmp eax, '"'                        // some put a directory in quotes
    je 4b
    cmp rbx, PATH_AREA - 8
    jae 4b
    mov [rsp + rbx], al
    inc rbx
    jmp 4b
5:  add r14, rcx
    cmp rbx, 3
    jb 51f
    cmp byte ptr [rsp + 1], ':'
    jne 51f
    lea rax, [rbx + r13]
    cmp rax, PATH_AREA - 8
    ja 51f
    mov byte ptr [rsp + rbx], '/'
    inc rbx
    call Lprogram_test
    test rax, rax
    jns 7f
    cmp rax, -ENOENT
    je 51f
    cmp rax, -ENOTDIR
    cmovne r15, rax                     // it is there but cannot be started: that is told when no other is found
51: cmp byte ptr [r14], 0
    je 6f
    inc r14
    jmp 3b
6:  mov rax, r15
    jmp 9f
7:  lea rdi, [rsp + FIND_PATH]
    mov rsi, [rsp + PATH_AREA]
    mov rdx, [rsp + PATH_AREA + 8]
    call rt__text_give
9:  LEAVE_5 FIND_ROOM
    ret
8:  FAIL EINVAL
    jmp 9b

// In the frame of rt_program_find: rbx bytes of a directory stand there, the name r12, r13 goes behind them. With .exe behind it,
// or as it is, that is a program? -> rax = 0 or minus an error
LOCAL Lprogram_test
    lea r8, [rsp + 8 + FIND_PATH]
    ENTER_5
    mov r15, r8
    lea rdi, [r15 + rbx]
    mov rsi, r12
    mov rcx, r13
    rep movsb
    mov byte ptr [rdi], 0
    lea r14, [rbx + r13]
    xor ecx, ecx
1:  cmp byte ptr [r15 + rcx], '\\'
    jne 2f
    mov byte ptr [r15 + rcx], '/'
2:  inc rcx
    cmp rcx, r14
    jb 1b
    call Lending
    je 3f
    mov dword ptr [r15 + r14], 0x6578652E // .exe
    mov byte ptr [r15 + r14 + 4], 0
    lea r12, [r14 + 4]
    call Lplain
    test rax, rax
    jz 9f
    mov byte ptr [r15 + r14], 0
    mov r12, r14
    call Lplain
    test rax, rax
    jnz 9f
    mov rax, -EACCES                    // there is such a file, but Windows cannot start it
    jmp 9f
3:  mov r12, r14
    call Lplain
9:  LEAVE_5
    ret

// r15 = path, r14 = bytes -> flags: equal = it ends with .exe or .com
LOCAL Lending
    cmp r14, 5
    jb 1f
    mov eax, [r15 + r14 - 4]
    or eax, 0x20202000
    cmp eax, 0x6578652E
    je 1f
    cmp eax, 0x6D6F632E
1:  ret

// r15 = path, r12 = bytes, the record at FIND_INFO -> rax = 0: it is a file
LOCAL Lplain
    ENTER_5 112
    mov rdi, r15
    mov rsi, r12
    mov rdx, rsp
    mov ecx, 1
    call rt_any_info
    test rax, rax
    js 9f
    xor eax, eax
    cmp qword ptr [rsp + INFO_KIND], FILE_PLAIN
    je 9f
    mov rax, -EACCES
9:  LEAVE_5 112
    ret

// ---- the channel to a server that opens things for this process: there is none on Windows yet ------------------------------

FUNC rt_channel
    FAIL ENOTSUP
    ret

FUNC rt_channel_is
    xor eax, eax
    ret

FUNC rt_ask
    FAIL ERR_SERVER
    ret

FUNC rt_answer_wait
    FAIL ERR_SERVER
    ret

FUNC rt_answer_drop
    xor eax, eax
    ret
