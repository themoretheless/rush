// Other programs on Windows: starting, waiting, ending. Rules and numbers: sys.inc. Contract: docs/system.md
#include "sys.inc"

#define PROCESS_GROUP 32                // bit: signals go to all it started
#define ENDED_SIGNAL 256                // added to the number of the signal that ended a program
#define SIGKILL 9
// Windows has no signals. A program that we end gets this status with the number of the signal in its lowest byte
#define ENDED_BY_US 0x52530000

// What is known about a program that was started: the number stays taken as long as its handle is open
#define CHILD_NEXT 0
#define CHILD_NUMBER 8                  // 32 bits
#define CHILD_HANDLE 16
#define CHILD_JOB 24                    // everything that it starts, 0 = no group
#define CHILD_BYTES 32

ZEROS_SHARED rt__children_lock, 4, 2
ZEROS_SHARED rt__children, 8, 3

#define MOST_UNITS 32767                // of a command line, the limit of the system
#define MOST_ENV 0x100000               // bytes of all variables

// rdi = process -> rax = its record, 0 = none of ours
INNER rt__child
    ENTER
    push rbx
    push r12
    mov ebx, edi
    lea rdi, [rip + rt__children_lock]
    call rt__lock_take
    mov r12, [rip + rt__children]
1:  test r12, r12
    jz 2f
    cmp [r12 + CHILD_NUMBER], ebx
    je 2f
    mov r12, [r12 + CHILD_NEXT]
    jmp 1b
2:  lea rdi, [rip + rt__children_lock]
    call rt__lock_give
    mov rax, r12
    pop r12
    pop rbx
    pop rbp
    ret

// ---- starting --------------------------------------------------------------------------------------------------------

// frame of rt_proc_start
#define PS_INFO 80                      // struct STARTUPINFOEXW: 104 bytes and the address of the list
#define PS_LIST 184                     // = PS_INFO + 104
#define PS_ANSWER 192                   // struct PROCESS_INFORMATION
#define PS_THREE 216                    // inherited handles for 0, 1, 2
#define PS_JOB 240
#define PS_LIST_BYTES 248
#define PS_LINE 256                     // command line, path of the program, directory, variables: memory of rt__heap_take
#define PS_PROGRAM 264
#define PS_PLACE 272
#define PS_ENV 280
#define PS_START 288
#define PS_ROOM 304

// rt_proc_start(start) -> the program, for the calls below. It sees 0, 1, 2 as given and no other handle of ours. Its arguments
// become one command line, as every program of Windows takes it apart
FUNC rt_proc_start
    PROBE
    ENTER_5 PS_ROOM
    mov r15, rdi
    lea rdi, [rsp + PS_INFO]
    mov ecx, (PS_START - PS_INFO) / 8
    xor eax, eax
    rep stosq
    mov dword ptr [rsp + PS_INFO], 112
    mov dword ptr [rsp + PS_INFO + 60], 0x100 // STARTF_USESTDHANDLES

    // The path of the program
    mov rdi, WIDE_BYTES
    call rt__heap_take
    mov [rsp + PS_PROGRAM], rax
    test rax, rax
    jz 90f
    mov rdi, [r15 + START_PROGRAM]
    mov rsi, [r15 + START_PROGRAM_BYTES]
    cmp rsi, 3
    jb 91f
    cmp byte ptr [rdi + 1], ':'
    je 1f
    cmp word ptr [rdi], 0x2F2F
    jne 91f                             // names are looked for by rt_program_find
1:  mov rdx, rax
    call rt__wide
    test rax, rax
    js 99f
    mov rcx, [rsp + PS_PROGRAM]
    lea rcx, [rcx + 2 * rax]
    call Lcommands
    je 93f

    // The command line
    mov rdi, 2 * MOST_UNITS + 2
    call rt__heap_take
    mov [rsp + PS_LINE], rax
    test rax, rax
    jz 90f
    mov r12, rax                        // where the next unit goes
    lea r13, [rax + 2 * MOST_UNITS - 2]
    mov rdi, [r15 + START_PROGRAM]
    mov rsi, [r15 + START_PROGRAM_BYTES]
    call Largument
    test rax, rax
    js 99f
    mov rcx, [rsp + PS_LINE]            // cmd.exe would take a `/` in its own name for an option
11: cmp word ptr [rcx], '/'
    jne 12f
    mov word ptr [rcx], '\\'
12: add rcx, 2
    cmp rcx, r12
    jb 11b
    mov rbx, [r15 + START_ARGS]
    mov r14, [r15 + START_ARGS_COUNT]
2:  test r14, r14
    jz 3f
    cmp r12, r13
    jae 92f
    mov word ptr [r12], ' '
    add r12, 2
    mov rdi, [rbx]
    mov rsi, [rbx + 8]
    call Largument
    test rax, rax
    js 99f
    add rbx, 16
    dec r14
    jmp 2b
3:  mov word ptr [r12], 0

    // The variables
    cmp qword ptr [r15 + START_ENV_COUNT], -1
    je 4f
    call Lvariables
    test rax, rax
    js 99f
    mov [rsp + PS_ENV], rax

    // The directory
4:  mov rdi, [r15 + START_PLACE]
    test rdi, rdi
    js 5f
    call Lplace_text
    test rax, rax
    js 99f
    mov [rsp + PS_PLACE], rax

    // Its three descriptors, as handles that it inherits. Each one is new: the list below must not name one twice
5:  xor ebx, ebx
6:  mov rdi, [r15 + START_IN + 8 * rbx]
    cmp rdi, START_JOINED
    jne 61f
    mov rdi, [r15 + START_OUT]
    mov eax, 1
    jmp 62f
61: mov eax, ebx
62: cmp rdi, START_OURS
    jne 63f
    mov edi, eax
63: call rt__inherited
    test rax, rax
    js 99f
    mov [rsp + PS_THREE + 8 * rbx], rax
    mov [rsp + PS_INFO + 80 + 8 * rbx], rax
    inc ebx
    cmp ebx, 3
    jb 6b
    // A group is a job; the program is in it from its first instruction on
    test qword ptr [r15 + START_HOW], 1
    jz 7f
    xor ecx, ecx
    xor edx, edx
    WIN CreateJobObjectW
    mov [rsp + PS_JOB], rax
    test rax, rax
    jz 98f
7:  xor ecx, ecx
    mov edx, 2
    xor r8d, r8d
    lea r9, [rsp + PS_LIST_BYTES]
    WIN InitializeProcThreadAttributeList
    mov rdi, [rsp + PS_LIST_BYTES]
    call rt__heap_take
    test rax, rax
    jz 90f
    mov [rsp + PS_LIST], rax
    mov rcx, rax
    mov edx, 2
    xor r8d, r8d
    lea r9, [rsp + PS_LIST_BYTES]
    WIN InitializeProcThreadAttributeList
    test eax, eax
    jz 98f
    mov r8d, 0x20002                    // PROC_THREAD_ATTRIBUTE_HANDLE_LIST
    lea r9, [rsp + PS_THREE]
    mov eax, 24
    call Lattribute
    jz 98f
    cmp qword ptr [rsp + PS_JOB], 0
    je 8f
    mov r8d, 0x2000D                    // PROC_THREAD_ATTRIBUTE_JOB_LIST
    lea r9, [rsp + PS_JOB]
    mov eax, 8
    call Lattribute
    jz 98f
8:  mov rcx, [rsp + PS_PROGRAM]
    mov rdx, [rsp + PS_LINE]
    xor r8d, r8d
    xor r9d, r9d
    mov qword ptr [rsp + 32], 1         // the handles of the list
    mov qword ptr [rsp + 40], 0x80400   // EXTENDED_STARTUPINFO_PRESENT, CREATE_UNICODE_ENVIRONMENT
    mov rax, [rsp + PS_ENV]
    mov [rsp + 48], rax
    mov rax, [rsp + PS_PLACE]
    mov [rsp + 56], rax
    lea rax, [rsp + PS_INFO]
    mov [rsp + 64], rax
    lea rax, [rsp + PS_ANSWER]
    mov [rsp + 72], rax
    WIN CreateProcessW
    test eax, eax
    jz 98f
    mov rcx, [rsp + PS_ANSWER + 8]      // its first thread
    WIN CloseHandle
    mov edi, CHILD_BYTES
    call rt__heap_take
    test rax, rax
    jz 89f
    mov rbx, rax
    mov eax, [rsp + PS_ANSWER + 16]
    mov [rbx + CHILD_NUMBER], eax
    mov rax, [rsp + PS_ANSWER]
    mov [rbx + CHILD_HANDLE], rax
    mov rax, [rsp + PS_JOB]
    mov [rbx + CHILD_JOB], rax
    mov qword ptr [rsp + PS_JOB], 0
    lea rdi, [rip + rt__children_lock]
    call rt__lock_take
    mov rax, [rip + rt__children]
    mov [rbx + CHILD_NEXT], rax
    mov [rip + rt__children], rbx
    lea rdi, [rip + rt__children_lock]
    call rt__lock_give
    mov eax, [rbx + CHILD_NUMBER]
    mov rcx, [r15 + START_HOW]
    and ecx, 1
    shl rcx, PROCESS_GROUP
    or rax, rcx
    jmp 99f
89: mov rcx, [rsp + PS_ANSWER]          // nobody could wait for it
    mov edx, ENDED_BY_US + SIGKILL
    WIN TerminateProcess
    mov rcx, [rsp + PS_ANSWER]
    WIN CloseHandle
90: FAIL ENOMEM
    jmp 99f
91: FAIL EINVAL
    jmp 99f
92: FAIL E2BIG
    jmp 99f
93: FAIL EACCES
    jmp 99f
98: call rt__failed
    // Everything that was only needed for the start
99: mov r12, rax
    mov rcx, [rsp + PS_LIST]
    test rcx, rcx
    jz 1f
    WIN DeleteProcThreadAttributeList
1:  xor ebx, ebx
2:  mov rcx, [rsp + PS_THREE + 8 * rbx]
    test rcx, rcx
    jz 3f
    WIN CloseHandle
3:  inc ebx
    cmp ebx, 3
    jb 2b
    mov rcx, [rsp + PS_JOB]
    test rcx, rcx
    jz 4f
    WIN CloseHandle
4:  mov rdi, [rsp + PS_LIST]
    call rt__heap_give
    mov rdi, [rsp + PS_LINE]
    call rt__heap_give
    mov rdi, [rsp + PS_PROGRAM]
    call rt__heap_give
    mov rdi, [rsp + PS_PLACE]
    call rt__heap_give
    mov rdi, [rsp + PS_ENV]
    call rt__heap_give
    mov rax, r12
    LEAVE_5 PS_ROOM
    ret

// In the frame of rt_proc_start: r8 = number, r9 = value, eax = its bytes -> flags: zero = it did not work
LOCAL Lattribute
    mov rcx, [rsp + 8 + PS_LIST]
    ENTER
    sub rsp, 64
    xor edx, edx
    mov [rsp + 32], rax
    mov [rsp + 40], rdx
    mov [rsp + 48], rdx
    WIN UpdateProcThreadAttribute
    test eax, eax
    leave
    ret

// rcx = end of a path in UTF-16 -> flags: equal = .bat or .cmd, which cmd.exe would run: it reads arguments in a way of its own, so
// one could be a command
LOCAL Lcommands
    mov rax, [rcx - 8]
    mov rdx, 0x0020002000200000
    or rax, rdx
    mov rdx, 0x007400610062002E         // .bat
    cmp rax, rdx
    je 1f
    mov rdx, 0x0064006D0063002E         // .cmd
    cmp rax, rdx
1:  ret

// rdi = text, rsi = bytes, rdx = where it goes in UTF-16, ecx = room in units -> rax = units, or minus an error: also when a
// zero is in it
LOCAL Lunits
    ENTER_5 48
    mov rbx, rdx
    xor eax, eax
    test rsi, rsi
    jz 9f
    mov r8, rdi
    mov r9d, esi
    mov [rsp + 32], rdx
    mov [rsp + 40], rcx
    mov ecx, 65001
    mov edx, 8                          // not UTF-8 is an error
    WIN MultiByteToWideChar
    test eax, eax
    jz 8f
    xor ecx, ecx
1:  cmp word ptr [rbx + 2 * rcx], 0
    je 7f
    inc ecx
    cmp ecx, eax
    jb 1b
9:  LEAVE_5 48
    ret
7:  FAIL EINVAL
    jmp 9b
8:  FAIL EILSEQ
    jmp 9b

// One argument goes to the command line: rdi = text, rsi = bytes, r12 = where, r13 = end of the room -> rax = 0 or minus an error, r12 is
// behind it. The rules are those of CommandLineToArgvW: 2n + 1 backslashes and a quote are n backslashes and a quote that is
// text, 2n and a quote are n and the end of the quotes, others stand for themselves
LOCAL Largument
    ENTER_5
    mov r14, rdi
    mov r15, rsi
    cmp rsi, 3 * MOST_UNITS
    ja 8f
    lea rdi, [2 * rsi + 2]
    call rt__heap_take
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rdi, r14
    mov rsi, r15
    mov rdx, rax
    lea ecx, [r15 + 1]
    call Lunits
    test rax, rax
    js 6f
    mov r14, rax                        // units
    lea rcx, [2 * rax + 2]              // the most there can be of them, with the quotes
    lea rcx, [r12 + 2 * rcx]
    cmp rcx, r13
    ja 5f
    // Quotes are needed for an empty one and for blanks
    mov edx, 1
    test r14, r14
    jz 2f
    xor edx, edx
    xor ecx, ecx
1:  movzx eax, word ptr [rbx + 2 * rcx]
    inc rcx
    cmp eax, ' '
    je 11f
    cmp eax, '"'
    je 11f
    sub eax, 9                          // tab, line feed, vertical tab
    cmp eax, 3
    jb 11f
    cmp rcx, r14
    jb 1b
    jmp 2f
11: mov edx, 1
2:  test edx, edx
    jz 21f
    mov word ptr [r12], '"'
    add r12, 2
21: xor ecx, ecx                        // unit
    xor r8d, r8d                        // backslashes in a row
3:  cmp rcx, r14
    jae 4f
    movzx eax, word ptr [rbx + 2 * rcx]
    inc rcx
    cmp eax, '\\'
    jne 31f
    inc r8
    jmp 33f
31: cmp eax, '"'
    jne 32f
    inc r8                              // as many again, and one more in front of the quote
    call Lslashes
32: xor r8d, r8d
33: mov [r12], ax
    add r12, 2
    jmp 3b
4:  test edx, edx
    jz 41f
    call Lslashes
    mov word ptr [r12], '"'
    add r12, 2
41: xor eax, eax
    jmp 6f
5:  FAIL E2BIG
6:  mov r14, rax
    mov rdi, rbx
    call rt__heap_give
    mov rax, r14
9:  mov [rbp - 16], r12                 // it is changed for the caller
    LEAVE_5
    ret
7:  FAIL ENOMEM
    jmp 9b
8:  FAIL E2BIG
    jmp 9b

// r8 backslashes go to r12
LOCAL Lslashes
    test r8, r8
    jz 1f
    mov word ptr [r12], '\\'
    add r12, 2
    dec r8
    jmp Lslashes
1:  ret

// r15 = start: its variables as Windows wants them -> rax = memory of rt__heap_take, or minus an error
LOCAL Lvariables
    ENTER_5
    mov r12, [r15 + START_ENV]
    mov r13, [r15 + START_ENV_COUNT]
    cmp r13, MOST_ENV
    ja 8f
    mov rcx, r13
    lea rdx, [r12 + 8]
    mov eax, 2                          // units: an empty block has two zeros
1:  test rcx, rcx
    jz 2f
    cmp qword ptr [rdx], MOST_ENV
    ja 8f
    add rax, [rdx]
    inc rax
    add rdx, 16
    dec rcx
    jmp 1b
2:  cmp rax, MOST_ENV
    ja 8f
    lea rdi, [2 * rax]
    call rt__heap_take
    test rax, rax
    jz 7f
    mov rbx, rax
    mov r14, rax
3:  test r13, r13
    jz 4f
    mov rdi, [r12]
    mov rsi, [r12 + 8]
    add r12, 16
    dec r13
    test rsi, rsi                       // an empty one would end the block
    jz 3b
    mov rdx, r14
    lea ecx, [rsi + 1]
    call Lunits
    test rax, rax
    js 5f
    lea r14, [r14 + 2 * rax + 2]
    jmp 3b
4:  mov rax, rbx
9:  LEAVE_5
    ret
5:  mov r14, rax
    mov rdi, rbx
    call rt__heap_give
    mov rax, r14
    jmp 9b
7:  FAIL ENOMEM
    jmp 9b
8:  FAIL E2BIG
    jmp 9b

// rdi = open directory -> rax = its path in UTF-16, memory of rt__heap_take, or minus an error
LOCAL Lplace_text
    ENTER_5 PATH_AREA
    mov rsi, rsp
    mov edx, PATH_AREA - 1
    call rt_fd_path
    test rax, rax
    js 9f
    mov r12, rax
    mov edi, WIDE_BYTES
    call rt__heap_take
    test rax, rax
    jz 7f
    mov rbx, rax
    mov rdi, rsp
    mov rsi, r12
    mov rdx, rax
    call rt__wide
    test rax, rax
    js 8f
    mov rax, rbx
9:  LEAVE_5 PATH_AREA
    ret
7:  FAIL ENOMEM
    jmp 9b
8:  mov r12, rax
    mov rdi, rbx
    call rt__heap_give
    mov rax, r12
    jmp 9b

TEXTS
Lnothing:
    .asciz "NUL"

// rdi = descriptor or START_NOTHING -> rax = a new handle of the same that a program can inherit, or minus an error. What this
// process does not have itself is nothing as well
INNER rt__inherited
    ENTER_5 64
    xor r12d, r12d                      // 1 = the handle in rbx is only for this
    cmp rdi, START_NOTHING
    je 1f
    call rt__fd_handle
    mov rbx, rax
    inc rax
    cmp rax, 1
    ja 2f
1:  lea rdi, [rip + Lnothing]
    mov esi, 3
    mov edx, FILE_READS + FILE_DATA_WRITE
    mov ecx, NEW_OPEN
    xor r8d, r8d
    call rt__open_any
    test rax, rax
    js 9f
    mov rbx, rax
    mov r12d, 1
2:  mov rcx, -1
    mov rdx, rbx
    mov r8, rcx
    lea r9, [rsp + 56]
    mov qword ptr [rsp + 32], 0
    mov qword ptr [rsp + 40], 1         // it is inherited
    mov qword ptr [rsp + 48], 2
    WIN DuplicateHandle
    test eax, eax
    mov rax, [rsp + 56]
    jnz 3f
    call rt__failed
3:  test r12d, r12d
    jz 9f
    mov rdi, rbx
    mov rsi, rax
    call rt__close_with
9:  LEAVE_5 64
    ret

// ---- what one can do with a program --------------------------------------------------------------------------------------------

// rdi = process -> rax = its record; 0 and rdx = minus an error when it is none of ours
LOCAL Lours
    mov rdx, -EINVAL
    test rdi, rdi
    js 1f
    cmp edi, 1
    jbe 1f
    ENTER
    call rt__child
    mov rdx, -ECHILD
    pop rbp
    ret
1:  xor eax, eax
    ret

// rt_proc_watch(process) -> a descriptor that can be read from as soon as the program has ended
FUNC rt_proc_watch
    PROBE
    ENTER
    call Lours
    test rax, rax
    jz 1f
    mov rdi, [rax + CHILD_HANDLE]
    call rt__fd_copy
    pop rbp
    ret
1:  mov rax, rdx
    pop rbp
    ret

// rt_proc_wait(process, deadline) -> its status, or ENDED_SIGNAL + the signal that ended it. It may be asked again
FUNC rt_proc_wait
    PROBE
    ENTER_5 48
    mov r12, rsi
    call Lours
    test rax, rax
    jz 7f
    mov rbx, [rax + CHILD_HANDLE]
    mov rdi, rbx
    mov esi, READY_READ
    mov rdx, r12
    call rt__wait_fd
    test rax, rax
    js 9f
    mov rcx, rbx
    lea rdx, [rsp + 32]
    WIN GetExitCodeProcess
    test eax, eax
    jz 6f
    mov edi, [rsp + 32]
    call Lstatus
9:  LEAVE_5 48
    ret
6:  call rt__failed
    jmp 9b
7:  mov rax, rdx
    jmp 9b

// edi = how a program of Windows ended -> rax = its status. Those that do not fit in a byte are 255, faults are the signals that
// other systems have for them
LOCAL Lstatus
    mov eax, edi
    cmp eax, 255
    jbe 3f
    xor eax, ENDED_BY_US
    cmp eax, 255
    jbe 2f
    lea rcx, [rip + Lfaults]
1:  mov eax, [rcx + 4]
    test eax, eax
    jz 4f
    cmp edi, [rcx]
    lea rcx, [rcx + 8]
    jne 1b
2:  add eax, ENDED_SIGNAL
3:  ret
4:  mov eax, 255
    ret

.section .rodata, "a", @progbits
.balign 4
Lfaults:
    .long 0xC0000005, 11,  0xC00000FD, 11,  0xC000001D, 4,  0xC0000096, 4,  0xC0000094, 8,  0xC0000095, 8
    .long 0xC000008E, 8,  0xC0000409, 6,  0x80000003, 5,  0xC000013A, 2,  0, 0

// rt_proc_signal(process, signal) -> 0. Windows can only end a program, so the signals that ask for that do it at once: SIGHUP,
// SIGINT, SIGQUIT, SIGKILL, SIGTERM. 0 only looks whether it is ours. A program that has ended gets nothing
FUNC rt_proc_signal
    PROBE
    ENTER_5
    mov r12, rsi
    cmp rsi, 15
    ja 8f
    mov eax, 0x820F
    bt eax, r12d
    jnc 8f
    call Lours
    test rax, rax
    jz 7f
    mov rbx, rax
    test r12, r12
    jz 6f
    lea edx, [r12 + ENDED_BY_US]
    mov rcx, [rbx + CHILD_JOB]
    sub rsp, 32
    test rcx, rcx
    jz 1f
    WIN TerminateJobObject
    jmp 2f
1:  mov rcx, [rbx + CHILD_HANDLE]
    WIN TerminateProcess
2:  add rsp, 32
    test eax, eax
    jnz 6f
    call rt__failed
    mov r12, rax
    mov rdi, [rbx + CHILD_HANDLE]       // one that has ended refuses: that is no error
    mov esi, READY_READ
    xor edx, edx
    call rt__ready
    test eax, eax
    mov rax, r12
    jz 9f
6:  xor eax, eax
9:  LEAVE_5
    ret
7:  mov rax, rdx
    jmp 9b
8:  FAIL EINVAL
    jmp 9b

// rt_proc_end(process) -> 0: when it still runs it is killed with all it started, and nothing of it is left
FUNC rt_proc_end
    PROBE
    ENTER_5 32
    mov r12, rdi
    call Lours
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, r12
    mov esi, SIGKILL
    call rt_proc_signal
    lea rdi, [rip + rt__children_lock]
    call rt__lock_take
    lea rcx, [rip + rt__children]
1:  mov rax, [rcx]
    test rax, rax
    jz 3f
    cmp rax, rbx
    je 2f
    lea rcx, [rax + CHILD_NEXT]
    jmp 1b
2:  mov rax, [rbx + CHILD_NEXT]
    mov [rcx], rax
3:  lea rdi, [rip + rt__children_lock]
    call rt__lock_give
    mov rcx, [rbx + CHILD_HANDLE]       // its files are free when it is really gone
    mov edx, -1
    WIN WaitForSingleObject
    mov rcx, [rbx + CHILD_HANDLE]
    WIN CloseHandle
    mov rcx, [rbx + CHILD_JOB]
    test rcx, rcx
    jz 4f
    WIN CloseHandle
4:  mov rdi, rbx
    call rt__heap_give
9:  xor eax, eax
    LEAVE_5 32
    ret

// rt_proc_id() -> number of this process
FUNC rt_proc_id
    PROBE
    ENTER
    sub rsp, 32
    WIN GetCurrentProcessId
    mov eax, eax
    leave
    ret
