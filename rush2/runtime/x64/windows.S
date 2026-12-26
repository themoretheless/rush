// What Windows does: memory, sleeping, clocks, files, arguments, stacks, faults. This is the only file that names functions
// of the system; the others call the routines here.
//
// A function of Windows keeps rbx rbp rdi rsi r12..r15 and xmm6..15 and needs 32 bytes at rsp that belong to it (WIN in rt.inc).
// Numbers of errors are those of macOS, as everywhere in the runtime: they are what the library knows. An error of Windows
// that has no such number is its own + ERRNO_OWN.
#include "rt.inc"

#define ERR_INTR 4
#define ERR_IO 5
#define ERR_BADF 9
#define ERR_PIPE 32

#define WIN_INVALID (-1)                // no handle
#define WIN_BROKEN_PIPE 109
#define WIN_HANDLE_EOF 38
#define WIN_NO_DATA 232
#define WIN_ABORTED 995                 // Ctrl-C while somebody types

#define MEM_COMMIT_RESERVE 0x3000
#define MEM_COMMIT 0x1000
#define MEM_DECOMMIT 0x4000
#define MEM_RELEASE 0x8000
#define PAGE_NONE 1
#define PAGE_RW 4
#define PAGE_RW_GUARD 0x104
#define GRAIN 0x10000                   // addresses of allocations are multiples of this
#define MAP_TRIES 64

#define FACTS_BASE 0                    // struct MEMORY_BASIC_INFORMATION
#define FACTS_ALLOCATION 8
#define FACTS_SIZE 24
#define FACTS_BYTES 48

ZEROS Lnext, 8, 3                       // where the last large map ended
ZEROS Lmost, 8, 3                       // bytes the program may have, 0 = not known yet
ZEROS Lused, 8, 3                       // bytes it has

// ---- memory ------------------------------------------------------------------------------------------------

// rdi = bytes, rsi = alignment, a power of two -> rax = address of fresh zero memory, 0 = the system has none
INNER rt__map
    ENTER_5 32
    lea r12, [rdi + PAGE_BYTES - 1]
    and r12, -PAGE_BYTES
    mov r13, rsi
    mov rdi, r12
    call rt__room_take
    test eax, eax
    jz 9f
    cmp r13, GRAIN
    ja 1f
    xor ecx, ecx
    call Lfresh
    jmp 7f
    // Most maps are multiples of the same alignment, so the place behind the last one usually is free and right
1:  mov rcx, [rip + Lnext]
    lea rax, [r13 - 1]
    test rcx, rcx
    jz 2f
    test rcx, rax
    jnz 2f
    call Lfresh
    test rax, rax
    jnz 6f
    // Otherwise a place is looked for: room for any beginning is reserved and given back, and the part we want is taken.
    // Another thread may be faster than we are
2:  mov ebx, MAP_TRIES
3:  lea rdx, [r12 + r13]
    xor eax, eax
    cmp rdx, r12
    jb 7f                               // more than there can be
    xor ecx, ecx
    mov r8d, 0x2000                     // MEM_RESERVE
    mov r9d, PAGE_NONE
    WIN VirtualAlloc
    test rax, rax
    jz 7f
    lea r14, [rax + r13 - 1]
    mov rcx, r13
    neg rcx
    and r14, rcx
    mov rcx, rax
    xor edx, edx
    mov r8d, MEM_RELEASE
    WIN VirtualFree
    mov rcx, r14
    call Lfresh
    test rax, rax
    jnz 6f
    dec ebx
    jnz 3b
    jmp 7f
6:  lea rcx, [rax + r12]
    mov [rip + Lnext], rcx
7:  mov rbx, rax
    test rax, rax
    jnz 8f
    mov rdi, r12
    call rt__room_give
8:  mov rax, rbx
9:  LEAVE_5 32
    ret

// rcx = address or 0, r12 = bytes -> rax = address or 0
LOCAL Lfresh
    ENTER
    sub rsp, 32
    mov rdx, r12
    mov r8d, MEM_COMMIT_RESERVE
    mov r9d, PAGE_RW
    WIN VirtualAlloc
    leave
    ret

// rdi = bytes, rsi = address where they have to begin -> rax = that address, 0 = something is there already
INNER rt__map_at
    ENTER_5 32
    lea r12, [rdi + PAGE_BYTES - 1]
    and r12, -PAGE_BYTES
    mov r13, rsi
    xor ebx, ebx
    test r13, GRAIN - 1                 // the system would begin at the multiple below
    jnz 9f
    mov rdi, r12
    call rt__room_take
    test eax, eax
    jz 9f
    mov rcx, r13
    mov rdx, r12
    mov r8d, MEM_COMMIT_RESERVE
    mov r9d, PAGE_RW
    WIN VirtualAlloc
    mov rbx, rax
    test rax, rax
    jnz 9f
    mov rdi, r12
    call rt__room_give
9:  mov rax, rbx
    LEAVE_5 32
    ret

// rdi = address, rsi = bytes: memory of rt__map, also with what rt__map_at has put behind it. The system takes back whole
// allocations only, so each one is asked for its size. -> eax = 0, or 1: something there was not ours
INNER rt__unmap
    ENTER_5 32 + FACTS_BYTES
    mov r12, rdi
    lea r13, [rsi + PAGE_BYTES - 1]
    and r13, -PAGE_BYTES
    xor ebx, ebx
1:  test r13, r13
    jz 9f
    mov rdi, r12
    call Lfacts
    jz 8f
    mov r14, [rsp + 32 + FACTS_SIZE]
    cmp [rsp + 32 + FACTS_ALLOCATION], r12
    jne 3f
    // Where the allocation ends: its pages need not be alike
2:  cmp r14, r13
    ja 3f
    lea rdi, [r12 + r14]
    call Lfacts
    jz 8f
    cmp [rsp + 32 + FACTS_ALLOCATION], r12
    jne 4f
    add r14, [rsp + 32 + FACTS_SIZE]
    jmp 2b
    // A part of an allocation: the memory goes back, the addresses stay taken
3:  cmp r14, r13
    cmova r14, r13
    mov rcx, r12
    mov rdx, r14
    mov r8d, MEM_DECOMMIT
    jmp 5f
4:  mov rcx, r12
    xor edx, edx
    mov r8d, MEM_RELEASE
5:  WIN VirtualFree
    test eax, eax
    jz 8f
    mov rdi, r14
    call rt__room_give
    add r12, r14
    sub r13, r14
    jmp 1b
8:  mov ebx, 1
9:  mov eax, ebx
    LEAVE_5 32 + FACTS_BYTES
    ret

// rdi = address: what the system knows about it goes to the area of rt__unmap, which lies above the return address and the room
// for callees -> flags: zero = nothing
LOCAL Lfacts
    lea rdx, [rsp + 8 + 32]
    ENTER
    sub rsp, 32
    mov rcx, rdi
    mov r8d, FACTS_BYTES
    WIN VirtualQuery
    test rax, rax
    leave
    ret

// rdi = bytes -> eax = 1: the program may have them. A program that takes memory without end must not take the machine with
// it: what it has may not pass a limit, RUSH_MEMORY_MB in the environment, otherwise three quarters of the memory of the machine
INNER rt__room_take
    ENTER
    push rbx
    sub rsp, 8
    mov rbx, rdi
    mov rax, [rip + Lmost]
    test rax, rax
    jnz 1f
    call rt__room_all
1:  mov rcx, rbx
    lock xadd [rip + Lused], rcx
    add rcx, rbx
    jc 2f
    cmp rcx, rax
    ja 2f
    mov eax, 1
    jmp 3f
2:  neg rbx
    lock add [rip + Lused], rbx
    xor eax, eax
3:  add rsp, 8
    pop rbx
    pop rbp
    ret

// rdi = bytes that went back, or never came
INNER rt__room_give
    lock sub [rip + Lused], rdi
    ret

// -> rax = Lmost
INNER rt__room_all
    ENTER
    sub rsp, 32 + 32                    // up to 15 digits
    lea rcx, [rip + Lmost_name]
    lea rdx, [rsp + 32]
    mov r8d, 16
    WIN GetEnvironmentVariableW
    dec eax
    cmp eax, 14
    ja 3f                               // not set, or longer than any sensible number
    lea rcx, [rsp + 32]
    xor eax, eax
1:  movzx edx, word ptr [rcx]
    sub edx, '0'
    cmp edx, 9
    ja 2f
    lea rax, [rax + 4 * rax]
    lea rax, [rdx + 2 * rax]
    add rcx, 2
    jmp 1b
2:  mov rdx, rax
    shr rdx, 43
    jnz 3f
    shl rax, 20
    jnz 4f
3:  call rt__machine_memory
    lea rax, [rax + 2 * rax]
    shr rax, 2
4:  mov [rip + Lmost], rax
    leave
    ret

// -> rax = bytes of memory the machine has
INNER rt__machine_memory
    ENTER
    sub rsp, 32 + 64                    // struct MEMORYSTATUSEX
    lea rcx, [rsp + 32]
    mov dword ptr [rcx], 64
    WIN GlobalMemoryStatusEx
    test eax, eax
    mov rax, [rsp + 32 + 8]
    jnz 1f
    mov eax, 0x40000000                 // a careful guess
1:  leave
    ret

// rt_code_flush(address, bytes): instructions were written there. This processor sees that by itself
FUNC rt_code_flush
    ret

// ---- facts about the machine ------------------------------------------------------------------------

// Fills rt__machine. Which cores are slower than others is not looked for: they count as fast ones
INNER rt__machine_facts
    ENTER
    sub rsp, 32 + 48                    // struct SYSTEM_INFO
    lea rcx, [rsp + 32]
    WIN GetSystemInfo
    mov eax, [rsp + 32 + 32]
    cmp eax, 1
    adc eax, 0                          // at least the one we run on
    mov [rip + rt__machine + MACHINE_FAST], eax
    mov dword ptr [rip + rt__machine + MACHINE_SLOW], 0
    call rt__machine_memory
    mov [rip + rt__machine + MACHINE_MEMORY], rax
    leave
    ret

// ---- locks -------------------------------------------------------------------------------------------
// 32 bits: 0 = free, 1 = taken, 2 = taken and somebody may sleep. Whoever has slept takes it as 2, because others
// may still do

#define LOCK_LOOKS 100

// rdi = address
INNER rt__lock_take
    mov ecx, 1
    xor eax, eax
    lock cmpxchg [rdi], ecx
    jne 1f
    ret
1:  mov edx, LOCK_LOOKS                 // these locks are held for some hundred instructions
2:  pause
    mov eax, [rdi]
    test eax, eax
    jnz 3f
    lock cmpxchg [rdi], ecx
    je 5f
3:  dec edx
    jnz 2b
    ENTER
    push rbx
    sub rsp, 40
    mov rbx, rdi
4:  mov eax, 2
    xchg [rbx], eax
    test eax, eax
    jz 6f
    mov dword ptr [rbp - 16], 2
    mov rcx, rbx
    lea rdx, [rbp - 16]
    mov r8d, 4
    mov r9d, -1                         // no limit
    WIN WaitOnAddress
    jmp 4b
6:  mov rbx, [rbp - 8]
    leave
5:  ret

INNER rt__lock_give
    xor eax, eax
    xchg [rdi], eax
    cmp eax, 2
    je 1f
    ret
1:  ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN WakeByAddressSingle
    leave
    ret

// ---- threads -------------------------------------------------------------------------------------------

// -> rax = byte offset of a new slot in the block of every thread, 0 = none that can be read directly. The system hands
// out the lowest free one
INNER rt__key_new
    ENTER
    sub rsp, 32
    WIN TlsAlloc
    cmp eax, TEB_SLOTS_COUNT
    jae 1f
    lea eax, [8 * rax + TEB_SLOTS]
    leave
    ret
1:  xor eax, eax
    leave
    ret

// The stack of a thread. Windows usually gives it memory page by page: one guard page wanders down before what is in use.
// Compiled code may touch a frame of many pages at its far end first, and routines of the system are given addresses in such
// frames, so guard pages must not be left behind in the middle. All of the stack becomes memory at once (the system
// counts it, but no page is there before it is used), and the guard pages stand still at its end, more than any frame has that does
// not touch the pages between: 1 MiB, see compiler/x64frm.r. The first touch there is the overflow. The system opens all
// of them then, so the handler has STACK_SPARE at least.
#define STACK_SPARE 0x20000
#define STACK_GUARD (0x100000 + STACK_SPARE)

// rdi = record of this thread: prepares its stack and notes the borders -> eax = 1, 0 = the system does not want that
INNER rt__stack_prepare
    ENTER_5 32 + 16
    mov r12, rdi
    mov r13, gs:[TEB_STACK_END]
    mov rax, gs:[TEB_STACK_HIGH]
    mov [r12 + THREAD_STACK_END], r13
    mov [r12 + THREAD_STACK_HIGH], rax
    // A small stack gives half of its addresses
    sub rax, r13
    shr rax, 1
    and rax, -PAGE_BYTES
    mov r14d, STACK_GUARD
    cmp rax, r14
    cmovb r14, rax                      // bytes of the guard pages
    lea rax, [r13 + PAGE_BYTES]         // the lowest page of a stack always stays without memory
    add rax, r14
    mov [r12 + THREAD_STACK_LOW], rax
    lea rax, [r14 - PAGE_BYTES]
    mov [r12 + THREAD_GUARANTEE], rax
    mov [rsp + 32], eax
    lea rcx, [rsp + 32]
    WIN SetThreadStackGuarantee
    test eax, eax
    jz 9f
    lea rcx, [r13 + PAGE_BYTES]
    mov rdx, rsp
    and rdx, -PAGE_BYTES
    sub rdx, rcx
    mov rbx, rdx
    mov r8d, MEM_COMMIT
    mov r9d, PAGE_RW
    WIN VirtualAlloc
    test rax, rax
    jz 9f
    // The guard pages from before are ordinary ones now
    lea rcx, [r13 + PAGE_BYTES]
    mov rdx, rbx
    mov r8d, PAGE_RW
    lea r9, [rsp + 32]
    WIN VirtualProtect
    test eax, eax
    jz 9f
    mov rdi, r12
    call rt__stack_guard
    test eax, eax
    jz 9f
    mov rcx, [r12 + THREAD_STACK_LOW]
    mov gs:[TEB_STACK_LOW], rcx
9:  LEAVE_5 32 + 16
    ret

// rdi = record of a thread: guard pages at the end of its ordinary stack, also when an overflow has opened them -> eax = 0:
// the system does not want that
INNER rt__stack_guard
    ENTER
    sub rsp, 32 + 16
    mov rcx, [rdi + THREAD_STACK_END]
    add rcx, PAGE_BYTES
    mov rdx, [rdi + THREAD_STACK_LOW]
    sub rdx, rcx
    mov r8d, PAGE_RW_GUARD
    lea r9, [rsp + 32]
    WIN VirtualProtect
    leave
    ret

// rdi = new record of a thread: the pages below its stack for cleaning up -> eax = 0: the system does not want that. They open
// like those of the ordinary stack; whoever comes there ends the process
INNER rt__rescue_guard
    ENTER
    push rbx
    sub rsp, 32 + 24
    mov rbx, rdi
    lea rcx, [rbx + THREAD_RESCUE_END]
    mov edx, PAGE_BYTES
    mov r8d, PAGE_NONE
    lea r9, [rsp + 32]
    WIN VirtualProtect
    test eax, eax
    jz 1f
    lea rcx, [rbx + THREAD_RESCUE_GUARD]
    mov edx, RESCUE_GUARD_BYTES
    mov r8d, PAGE_RW_GUARD
    lea r9, [rsp + 32]
    WIN VirtualProtect
1:  mov rbx, [rbp - 8]
    leave
    ret

// ---- faults ----------------------------------------------------------------------------------------------

// rdi = handler, a function with the convention of Windows: it is asked first at every fault -> rax = 0: not possible
INNER rt__handler_set
    ENTER
    sub rsp, 32
    mov rdx, rdi
    mov ecx, 1
    WIN AddVectoredExceptionHandler
    leave
    ret

// rdi = address of an instruction -> eax = 1: it belongs to a library, 0: to this program, or to no file at all
INNER rt__is_foreign
    ENTER_5 32 + 16
    mov rcx, rdi
    lea rdx, [rsp + 32]
    WIN RtlPcToFileHeader
    mov rbx, rax
    lea rcx, [rip + rt__is_foreign]
    lea rdx, [rsp + 32]
    WIN RtlPcToFileHeader
    xor ecx, ecx
    cmp rax, rbx
    setne cl
    xor eax, eax
    test rbx, rbx
    cmovnz eax, ecx
    LEAVE_5 32 + 16
    ret

// ---- the end ---------------------------------------------------------------------------------------------

ZEROS_SHARED rt__at_end, 8, 3            // a routine that is called before that, 0 = none

// edi = status: the process ends, libraries are told. Does not return
INNER rt__exit
    ENTER
    sub rsp, 32
    mov [rbp - 8], edi
    mov rax, [rip + rt__at_end]
    test rax, rax
    jz 1f
    call rax
1:  mov ecx, [rbp - 8]
    WIN ExitProcess
    ud2

// edi = status: the process ends without another step of anybody. Does not return
INNER rt__end
    ENTER
    push rdi
    sub rsp, 32 + 8
    WIN GetCurrentProcess
    mov rcx, rax
    mov edx, [rbp - 8]
    WIN TerminateProcess
    ud2

// ---- random numbers and clocks -------------------------------------------------------------------------------

// The library with ProcessPrng is a file that the system opens and maps, which is a fifth of what the start and the end of a small
// process cost. Few programs ask for random numbers, so it is loaded when the first one does.
#define LOAD_FROM_SYSTEM 0x800          // LOAD_LIBRARY_SEARCH_SYSTEM32: from nowhere else
#define LOAD_STACK 0x10000              // what loading may need of the stack, with room to spare

ZEROS Lprng, 8, 3                       // address of ProcessPrng, 0 = not asked for yet

TEXTS
    .p2align 1
Lprng_file:
    .irpc c, bcryptprimitives.dll
    .ascii "\c\0"
    .endr
    .short 0
Lprng_name:
    .asciz "ProcessPrng"

// rdi = address, rsi = bytes: from the system -> eax = 0, 1 = it gave none. No lock may be held: the stack can end here
INNER rt__entropy
    mov rax, [rip + Lprng]
    test rax, rax
    jz 2f
1:  ENTER
    sub rsp, 32
    mov rcx, rdi
    mov rdx, rsi
    call rax
    xor ecx, ecx
    test eax, eax
    sete cl
    mov eax, ecx
    leave
    ret
2:  mov eax, PAGE_BYTES                 // as PROBE
3:  mov rcx, rsp
    sub rcx, rax
    cmp byte ptr [rcx], 0
    add eax, PAGE_BYTES
    cmp eax, LOAD_STACK
    jbe 3b
    ENTER
    push rdi
    push rsi
    sub rsp, 32
    lea rcx, [rip + Lprng_file]
    xor edx, edx
    mov r8d, LOAD_FROM_SYSTEM
    WIN LoadLibraryExW
    test rax, rax
    jz 4f
    mov rcx, rax
    lea rdx, [rip + Lprng_name]
    WIN GetProcAddress
4:  mov rdi, [rbp - 8]
    mov rsi, [rbp - 16]
    leave
    test rax, rax
    jz 5f
    mov [rip + Lprng], rax              // two threads that come here at once find the same address
    jmp 1b
5:  mov eax, 1
    ret

#define HAS_RDRAND (1 << 30)
#define SEED_TRIES 16

// rdi = address of 8 bytes for the secret of the process -> eax = 0, 1 = there is nothing to make it from. The processor gives them, so
// that no library is needed for it; one that has no such instruction, or answers with zeros or ones only (some did after a sleep), is
// not believed, and the system is asked
INNER rt__seed
    push rbx
    mov eax, 1
    cpuid
    pop rbx
    test ecx, HAS_RDRAND
    jz Lseed_system
    mov ecx, SEED_TRIES
1:  rdrand rax
    jnc 2f
    lea rdx, [rax + 1]
    cmp rdx, 1
    ja 3f
2:  dec ecx
    jnz 1b
    jmp Lseed_system
3:  mov [rdi], rax
    xor eax, eax
    ret

LOCAL Lseed_system
    mov esi, 8
    jmp rt__entropy

ZEROS Lfrequency, 8, 3                  // of the counter, per second

// rt_now() -> nanoseconds, never backwards
FUNC rt_now
    PROBE
    ENTER
    sub rsp, 32 + 16
    lea rcx, [rsp + 32]
    WIN QueryPerformanceCounter
    mov rcx, [rip + Lfrequency]
    test rcx, rcx
    jz 2f
1:  mov eax, 1000000000
    mul qword ptr [rsp + 32]            // 128 bits: after some weeks 64 are not enough
    div rcx
    leave
    ret
2:  lea rcx, [rsp + 40]
    WIN QueryPerformanceFrequency
    mov rcx, [rsp + 40]
    mov [rip + Lfrequency], rcx
    jmp 1b

// rt_wall() -> nanoseconds since 1970
FUNC rt_wall
    PROBE
    ENTER
    sub rsp, 32 + 16
    lea rcx, [rsp + 32]
    WIN GetSystemTimePreciseAsFileTime
    mov rax, [rsp + 32]                 // tenths of microseconds since 1601
    movabs rcx, 116444736000000000
    sub rax, rcx
    imul rax, rax, 100
    leave
    ret

// rt_cycles() -> cycles this thread has used, 0 = the system does not tell
FUNC rt_cycles
    PROBE
    ENTER
    sub rsp, 32 + 16
    mov qword ptr [rsp + 32], 0
    WIN GetCurrentThread
    mov rcx, rax
    lea rdx, [rsp + 32]
    WIN QueryThreadCycleTime
    mov rax, [rsp + 32]
    leave
    ret

// ---- standard files ------------------------------------------------------------------------------------------
// Files are numbers here, 0 input, 1 output, 2 error. A console gets UTF-16 from us, whatever its code page is, and the code
// page stays as the user had it. A character can come in several calls; its first bytes wait here for the rest

#define FILE_NONE 1                     // kinds: there is no such file; a file or a pipe; a console
#define FILE_PLAIN 2
#define FILE_CONSOLE 3
#define WRITE_MOST 0x1000000            // in one call: the system may refuse more for a pipe
#define SAY_ROOM 4096
#define TYPED_ROOM 4096                 // units of 16 bits

ZEROS_SHARED rt__files, 24, 3           // handles
ZEROS_SHARED rt__file_kinds, 12, 2      // 32 bits each, 0 = not looked yet
ZEROS Lconsole_lock, 4, 2
ZEROS Lcut_count, 12, 2                 // bytes that wait, 32 bits for each file
ZEROS Lcut, 24, 3
ZEROS Lsaid, SAY_ROOM + 8, 3
ZEROS Lsaid_wide, 2 * SAY_ROOM + 16, 3
ZEROS Ltyped_wide, 2 * TYPED_ROOM + 2, 3
ZEROS Ltyped, 3 * TYPED_ROOM, 3
ZEROS Ltyped_from, 4, 2                 // the rest of what was typed: beginning and end in Ltyped
ZEROS Ltyped_to, 4, 2
ZEROS Ltyped_half, 4, 2                 // first half of a pair, the other one comes with the next call

// Looks at all three, before the program can open anything: a file of the program never becomes its standard output
INNER rt__files_open
    ENTER
    xor edi, edi
    call rt__file
    mov edi, 1
    call rt__file
    mov edi, 2
    call rt__file
    pop rbp
    ret

// edi = file -> rax = handle, edx = FILE_*
INNER rt__file
    lea rcx, [rip + rt__file_kinds]
    mov edx, [rcx + 4 * rdi]
    test edx, edx
    jz 1f
    lea rcx, [rip + rt__files]
    mov rax, [rcx + 8 * rdi]
    ret
1:  ENTER_5 32 + 16
    mov ebx, edi
    mov r13d, FILE_NONE
    mov ecx, -10
    sub ecx, ebx                        // STD_INPUT_HANDLE and the next two
    WIN GetStdHandle
    mov r12, rax
    lea rcx, [rax + 1]
    cmp rcx, 1
    jbe 2f                              // 0 or WIN_INVALID
    mov rcx, r12
    lea rdx, [rsp + 32]
    WIN GetConsoleMode
    mov r13d, FILE_CONSOLE
    test eax, eax
    jnz 2f
    mov r13d, FILE_PLAIN
    mov rcx, r12
    WIN GetFileType
    test eax, eax
    jnz 2f
    WIN GetLastError                    // 0 = it exists, only its type is not known
    test eax, eax
    mov ecx, FILE_NONE
    cmovnz r13d, ecx
2:  lea rcx, [rip + rt__files]
    mov [rcx + 8 * rbx], r12
    lea rcx, [rip + rt__file_kinds]
    mov [rcx + 4 * rbx], r13d
    mov rax, r12
    mov edx, r13d
    LEAVE_5 32 + 16
    ret

// edi = file -> eax = 1: a person is watching
INNER rt__is_console
    ENTER
    call rt__file
    xor eax, eax
    cmp edx, FILE_CONSOLE
    sete al
    pop rbp
    ret

// edi = file, rsi = address, rdx = bytes: writes all of it -> eax = 0, or the number of the error
INNER rt__write
    ENTER_5 48
    mov r13, rsi
    mov r14, rdx
    mov ebx, edi
    call rt__file
    mov r12, rax
    mov eax, ERR_BADF
    cmp edx, FILE_NONE
    je 9f
    cmp edx, FILE_CONSOLE
    je 5f
1:  xor eax, eax
    test r14, r14
    jz 9f
    mov rcx, r12
    mov rdx, r13
    mov r8d, WRITE_MOST
    cmp r14, r8
    cmovb r8, r14
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    mov qword ptr [rsp + 32], 0
    WIN WriteFile
    test eax, eax
    jz 3f
    mov eax, [rsp + 40]
    add r13, rax
    sub r14, rax
    test eax, eax
    jnz 1b
    // The other side reads slowly and the pipe does not wait by itself
    mov ecx, 1
    WIN Sleep
    jmp 1b
3:  WIN GetLastError
    mov edi, eax
    call rt__error_number
    cmp eax, ERR_INTR
    je 1b
    jmp 9f
5:  mov edi, ebx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    call rt__say
9:  LEAVE_5 48
    ret

// edi = file, a console, rsi = its handle, rdx = address, rcx = bytes of UTF-8 -> eax = 0 or the number of an error
INNER rt__say
    ENTER_5 32
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    lea rdi, [rip + Lconsole_lock]
    call rt__lock_take
1:  xor eax, eax
    test r14, r14
    jz 9f
    // What waits, and as much of the text as fits behind it
    lea rdx, [rip + Lcut_count]
    mov ecx, [rdx + 4 * rbx]
    lea rdx, [rip + Lcut]
    mov rax, [rdx + 8 * rbx]
    lea rdi, [rip + Lsaid]
    mov [rdi], rax
    add rdi, rcx
    mov r15d, SAY_ROOM
    sub r15, rcx
    cmp r14, r15
    cmovb r15, r14
    mov rsi, r13
    add r13, r15
    sub r14, r15
    mov rax, rcx
    mov rcx, r15
    rep movsb
    add r15, rax                        // bytes in Lsaid
    lea rdi, [rip + Lsaid]
    mov rsi, r15
    call rt__text_whole
    lea rdx, [rip + Lsaid]
    mov rcx, [rdx + rax]
    lea rdx, [rip + Lcut]
    mov [rdx + 8 * rbx], rcx
    sub r15, rax
    lea rdx, [rip + Lcut_count]
    mov [rdx + 4 * rbx], r15d
    mov rsi, r12
    mov rdi, rax
    call rt__say_said
    test eax, eax
    jz 1b
9:  mov ebx, eax
    lea rdi, [rip + Lconsole_lock]
    call rt__lock_give
    mov eax, ebx
    LEAVE_5 32
    ret

// rdi = bytes in Lsaid, whole characters, rsi = handle -> eax = 0 or the number of an error
INNER rt__say_said
    ENTER_5 48
    mov r12, rsi
    xor eax, eax
    test rdi, rdi
    jz 9f
    mov ecx, 65001                      // UTF-8; what is none becomes U+FFFD
    xor edx, edx
    lea r8, [rip + Lsaid]
    mov r9d, edi
    lea r13, [rip + Lsaid_wide]
    mov [rsp + 32], r13
    mov dword ptr [rsp + 40], SAY_ROOM + 8
    WIN MultiByteToWideChar
    mov r14d, eax
1:  xor eax, eax
    test r14d, r14d
    jz 9f
    mov rcx, r12
    mov rdx, r13
    mov r8d, r14d
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    mov qword ptr [rsp + 32], 0
    WIN WriteConsoleW
    test eax, eax
    jz 2f
    mov eax, [rsp + 40]
    test eax, eax
    jz 3f
    lea r13, [r13 + 2 * rax]
    sub r14d, eax
    jmp 1b
2:  WIN GetLastError
    mov edi, eax
    call rt__error_number
    jmp 9f
3:  mov eax, ERR_IO
9:  LEAVE_5 48
    ret

// The program ends: a character of which only the beginning has come is shown as U+FFFD
INNER rt__files_end
    ENTER_5
    mov ebx, 1
1:  lea rdx, [rip + Lcut_count]
    cmp dword ptr [rdx + 4 * rbx], 0
    je 2f
    mov dword ptr [rdx + 4 * rbx], 0
    lea rdx, [rip + Lsaid]
    mov dword ptr [rdx], 0xBDBFEF
    mov edi, ebx
    call rt__file
    mov rsi, rax
    mov edi, 3
    call rt__say_said
2:  inc ebx
    cmp ebx, 2
    jbe 1b
    LEAVE_5
    ret

// rdi = address, rsi = bytes -> rax = bytes read from standard input, 0 = its end, negative = - number of the error
INNER rt__read
    ENTER_5 48
    mov r13, rdi
    mov r14, rsi
    xor edi, edi
    call rt__file
    mov r12, rax
    xor eax, eax
    cmp edx, FILE_NONE                  // nothing can be read from it
    je 9f
    test r14, r14
    jle 9f
    cmp edx, FILE_CONSOLE
    je 5f
1:  mov rcx, r12
    mov rdx, r13
    mov r8d, 0x40000000
    cmp r14, r8
    cmovb r8, r14
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    mov qword ptr [rsp + 32], 0
    WIN ReadFile
    test eax, eax
    jz 2f
    mov eax, [rsp + 40]
    test eax, eax
    jnz 9f
    // Nothing: the end of a file, but in a pipe only somebody who has written nothing
    mov rcx, r12
    WIN GetFileType
    cmp eax, 3
    je 1b
    xor eax, eax
    jmp 9f
2:  WIN GetLastError
    mov edi, eax
    xor eax, eax
    cmp edi, WIN_BROKEN_PIPE            // nobody writes any more
    je 9f
    cmp edi, WIN_HANDLE_EOF
    je 9f
    call rt__error_number
    neg rax
    jmp 9f
5:  mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    call rt__listen
9:  LEAVE_5 48
    ret

// rdi = handle of a console, rsi = address, rdx = bytes -> as rt__read. A line is typed in UTF-16 and ends with CR LF; the
// program gets UTF-8 and LF, like from every other terminal
INNER rt__listen
    ENTER_5 48
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
1:  mov ecx, [rip + Ltyped_from]
    mov eax, [rip + Ltyped_to]
    sub eax, ecx
    jnz 7f
    mov rcx, r12
    lea rdx, [rip + Ltyped_wide]
    mov r8d, TYPED_ROOM - 1
    lea r9, [rsp + 40]
    mov dword ptr [r9], 0
    mov qword ptr [rsp + 32], 0
    WIN ReadConsoleW
    test eax, eax
    jz 3f
    mov r15d, [rsp + 40]
    test r15d, r15d
    jnz 2f
    WIN GetLastError
    cmp eax, WIN_ABORTED
    je 1b
    xor eax, eax
    jmp 9f
2:  lea rbx, [rip + Ltyped_wide]
    cmp word ptr [rbx], 26              // Ctrl-Z at the beginning of a line
    je 8f
    lea r8, [rbx + 2 * r15]             // the end
    lea rdi, [rip + Ltyped]
4:  cmp rbx, r8
    jae 6f
    movzx eax, word ptr [rbx]
    add rbx, 2
    cmp eax, 13
    jne 5f
    cmp rbx, r8
    jae 5f
    cmp word ptr [rbx], 10
    je 4b
5:  call Lunit
    jmp 4b
6:  mov dword ptr [rip + Ltyped_from], 0
    lea rax, [rip + Ltyped]
    sub rdi, rax
    mov [rip + Ltyped_to], edi
    jmp 1b
7:  cmp r14, rax
    cmova r14, rax
    lea rsi, [rip + Ltyped]
    add rsi, rcx
    mov rdi, r13
    mov rcx, r14
    rep movsb
    add [rip + Ltyped_from], r14d
    mov rax, r14
    jmp 9f
8:  xor eax, eax
    jmp 9f
3:  WIN GetLastError
    mov edi, eax
    call rt__error_number
    neg rax
9:  LEAVE_5 48
    ret

// eax = unit of UTF-16, rdi = where its text goes: a first half of a pair waits in Ltyped_half for the second one
LOCAL Lunit
    mov ecx, [rip + Ltyped_half]
    mov dword ptr [rip + Ltyped_half], 0
    lea edx, [rax - 0xD800]
    cmp edx, 0x400
    jb 2f
    sub edx, 0x400
    cmp edx, 0x400
    jb 3f
    test ecx, ecx
    jz rt__utf8
    push rax                            // the half before has no other one
    mov eax, 0xFFFD
    call rt__utf8
    pop rax
    jmp rt__utf8
2:  mov [rip + Ltyped_half], eax
    test ecx, ecx
    jnz 4f
    ret
3:  test ecx, ecx
    jz 4f
    sub ecx, 0xD800
    shl ecx, 10
    lea eax, [rcx + rdx + 0x10000]
    jmp rt__utf8
4:  mov eax, 0xFFFD
    jmp rt__utf8

// eax = character, rdi = where it goes -> rdi behind it. Changes rax and rcx only
INNER rt__utf8
    cmp eax, 0x80
    jae 1f
    mov [rdi], al
    inc rdi
    ret
1:  mov ecx, eax
    cmp eax, 0x800
    jae 2f
    shr ecx, 6
    or ecx, 0xC0
    mov [rdi], cl
    inc rdi
    jmp 4f
2:  cmp eax, 0x10000
    jae 3f
    shr ecx, 12
    or ecx, 0xE0
    mov [rdi], cl
    inc rdi
    jmp 5f
3:  shr ecx, 18
    or ecx, 0xF0
    mov [rdi], cl
    mov ecx, eax
    shr ecx, 12
    and ecx, 0x3F
    or ecx, 0x80
    mov [rdi + 1], cl
    add rdi, 2
5:  mov ecx, eax
    shr ecx, 6
    and ecx, 0x3F
    or ecx, 0x80
    mov [rdi], cl
    inc rdi
4:  and eax, 0x3F
    or eax, 0x80
    mov [rdi], al
    inc rdi
    ret

// rsi = text in UTF-16 with a zero behind it, rdi = where it goes: one character, half a pair becomes U+FFFD
// -> eax = 0 at the zero, else the character; both addresses behind it. Changes rax rcx rdx only
INNER rt__utf8_next
    movzx eax, word ptr [rsi]
    test eax, eax
    jz 3f
    add rsi, 2
    lea ecx, [rax - 0xD800]
    cmp ecx, 0x800
    jae 2f
    mov eax, 0xFFFD
    cmp ecx, 0x400
    jae 2f
    movzx edx, word ptr [rsi]
    sub edx, 0xDC00
    cmp edx, 0x400
    jae 2f
    add rsi, 2
    shl ecx, 10
    lea eax, [rcx + rdx + 0x10000]
2:  mov edx, eax
    call rt__utf8
    mov eax, edx
3:  ret

// ---- errors ------------------------------------------------------------------------------------------------

// Pairs: error of Windows, number
.section .rodata, "a", @progbits
.p2align 1
Lerrors:
    .short 1, 45,  2, 2,  3, 2,  4, 24,  5, 13,  6, 9,  8, 12,  14, 12,  19, 30,  29, 5,  32, 35,  33, 35,  39, 28,  109, 32,  112, 28
    .short 232, 32,  233, 32,  995, 4,  1117, 5
    .short 15, 2,  17, 18,  21, 6,  50, 45,  53, 2,  67, 2,  80, 17,  87, 22,  111, 63,  112, 28,  123, 22,  126, 2,  130, 22,  131, 22,  145, 66,  161, 22
    .short 183, 17,  193, 8,  206, 63,  216, 86,  223, 27,  267, 20,  1223, 13,  1314, 1,  1463, 62,  1920, 13,  1921, 62
    .short 1167, 6,  1450, 12,  1455, 12,  0, 5
Lerrors_end:

// edi = error of Windows -> rax = its number
INNER rt__error_number
    lea rcx, [rip + Lerrors]
    lea rdx, [rip + Lerrors_end]
1:  movzx eax, word ptr [rcx]
    cmp eax, edi
    je 2f
    add rcx, 4
    cmp rcx, rdx
    jb 1b
    lea eax, [rdi + ERRNO_OWN]
    ret
2:  movzx eax, word ptr [rcx + 2]
    ret

.macro WORDS number, text
    .byte \number
    .asciz "\text"
.endm
TEXTS
Lerror_words:
    WORDS 2, "No such file or directory"
    WORDS 4, "Interrupted system call"
    WORDS 5, "Input/output error"
    WORDS 6, "Device not configured"
    WORDS 9, "Bad file descriptor"
    WORDS 12, "Cannot allocate memory"
    WORDS 13, "Permission denied"
    WORDS 28, "No space left on device"
    WORDS 30, "Read-only file system"
    WORDS 32, "Broken pipe"
    WORDS 35, "Resource temporarily unavailable"
    .byte 0
Lerror_unknown:
    .asciz "Unknown error: "
Lerror_own:
    .asciz "error of Windows: "
Lmost_name:
    .short 'R', 'U', 'S', 'H', '_', 'M', 'E', 'M', 'O', 'R', 'Y', '_', 'M', 'B', 0

// edi = number of an error, rsi = area of 64 bytes at least: what is known about it, as a C string
INNER rt__error_words
    lea rcx, [rip + Lerror_words]
1:  movzx eax, byte ptr [rcx]
    inc rcx
    test eax, eax
    jz 4f
    cmp eax, edi
    je 3f
2:  inc rcx
    cmp byte ptr [rcx - 1], 0
    jne 2b
    jmp 1b
3:  mov al, [rcx]
    mov [rsi], al
    inc rcx
    inc rsi
    test al, al
    jnz 3b
    ret
4:  lea rcx, [rip + Lerror_unknown]
    lea rdx, [rip + Lerror_own]
    mov eax, edi
    sub eax, ERRNO_OWN
    cmovae edi, eax
    cmovae rcx, rdx
5:  mov al, [rcx]
    inc rcx
    test al, al
    jz 6f
    mov [rsi], al
    inc rsi
    jmp 5b
6:  ENTER
    push rbx
    sub rsp, 24
    mov rbx, rsi
    mov edi, edi
    mov rsi, rsp
    call rt__digits
    mov rsi, rax
    mov rdi, rbx
    mov rcx, rdx
    rep movsb
    mov byte ptr [rdi], 0
    mov rbx, [rbp - 8]
    leave
    ret

// ---- arguments -----------------------------------------------------------------------------------------------

// -> rax = number of arguments, rdx = list of C strings in UTF-8 with a zero behind it. The command line is one text here; it
// is divided by the rules of CommandLineToArgvW:
//   - the first argument is the name of the program: up to the next blank, or in quotes up to the next quote
//   - blanks separate arguments, unless they stand between quotes
//   - 2n backslashes in front of a quote are n of them, and the quote counts; 2n + 1 are n and a quote that is text
//   - three quotes in a row are one that is text, and the same holds for two at the end of a part in quotes
INNER rt__arguments
    ENTER_5 32
    WIN GetCommandLineW
    mov r12, rax
    mov rcx, rax
1:  add rcx, 2
    cmp word ptr [rcx - 2], 0
    jne 1b
    sub rcx, rax
    shr rcx, 1                          // units with the zero
    lea r13, [8 * rcx + 16]             // no more arguments than units
    lea rdi, [rcx + 2 * rcx]            // no more than 3 bytes for each
    lea rdi, [rdi + rcx + 16]           // and the zeros behind the arguments
    add rdi, r13
    mov esi, PAGE_BYTES
    call rt__map
    test rax, rax
    jz 9f
    mov r14, rax                        // the list
    lea rdi, [rax + r13]                // the texts
    mov r13, rax                        // where the next address goes
    mov rsi, r12
    mov [r13], rdi
    add r13, 8
    cmp word ptr [rsi], '"'
    je 3f
2:  movzx eax, word ptr [rsi]
    cmp eax, ' '
    je 5f
    cmp eax, 9
    je 5f
    call rt__utf8_next
    test eax, eax
    jnz 2b
    jmp 5f
3:  add rsi, 2
4:  cmp word ptr [rsi], '"'
    je 3f
    call rt__utf8_next
    test eax, eax
    jnz 4b
    jmp 5f
3:  add rsi, 2
5:  mov byte ptr [rdi], 0
    inc rdi
    call Lblanks
    jz 8f
    // The other ones
6:  mov [r13], rdi
    add r13, 8
    xor ebx, ebx                        // quotes: 1 = between two of them
    xor r15d, r15d                      // backslashes right in front
7:  movzx eax, word ptr [rsi]
    test eax, eax
    jz 13f
    cmp eax, '\\'
    je 10f
    cmp eax, '"'
    je 11f
    xor r15d, r15d
    test ebx, ebx
    jnz 12f
    cmp eax, ' '
    je 13f
    cmp eax, 9
    je 13f
12: call rt__utf8_next
    jmp 7b
10: inc r15d
    jmp 12b
11: add rsi, 2
    mov ecx, r15d
    shr ecx, 1
    sub rdi, rcx                        // backslashes have one byte each
    test r15d, 1
    mov r15d, 0
    jz 14f
    mov byte ptr [rdi - 1], '"'
    jmp 15f
14: inc ebx
15: cmp word ptr [rsi], '"'
    jne 16f
    add rsi, 2
    inc ebx
    cmp ebx, 3
    jne 15b
    mov byte ptr [rdi], '"'
    inc rdi
    xor ebx, ebx
    jmp 15b
16: cmp ebx, 2
    jne 7b
    xor ebx, ebx
    jmp 7b
13: mov byte ptr [rdi], 0
    inc rdi
    call Lblanks
    jnz 6b
8:  mov rax, r13
    sub rax, r14
    shr rax, 3
    mov rdx, r14
    LEAVE_5 32
    ret
9:  lea rdi, [rip + Lno_arguments]
    jmp rt__fatal

TEXTS
Lno_arguments:
    .asciz "fatal: no memory for the arguments of the program\n"
.section .text.rt__arguments, "ax", @progbits

// rsi = place in a text -> rsi behind the blanks there; flags of the comparison: zero = the end of the text
LOCAL Lblanks
    movzx eax, word ptr [rsi]
    add rsi, 2
    cmp eax, ' '
    je Lblanks
    cmp eax, 9
    je Lblanks
    sub rsi, 2
    test eax, eax
    ret

ZEROS Lenvironment, 8, 3                // all of it in UTF-8: NAME=VALUE, a zero behind each, an empty one at the end

// rt_env(name) -> C string, 0 = not set. The name is a C string. The answer stays valid, so all of them are made once. Big and
// small letters of ASCII are the same in names, as everywhere on this system
FUNC rt_env
    PROBE
    ENTER_5
    mov r12, rdi
    call rt__environment
    mov rsi, rax
2:  cmp byte ptr [rsi], 0
    je 8f
    xor ecx, ecx
3:  movzx eax, byte ptr [rsi + rcx]
    movzx edx, byte ptr [r12 + rcx]
    test edx, edx
    jz 5f
    lea edi, [rax - 'a']
    lea r8d, [rax - 32]
    cmp edi, 26
    cmovb eax, r8d
    lea edi, [rdx - 'a']
    lea r8d, [rdx - 32]
    cmp edi, 26
    cmovb edx, r8d
    inc rcx
    cmp eax, edx
    je 3b
4:  inc rsi                             // the next one
    cmp byte ptr [rsi - 1], 0
    jne 4b
    jmp 2b
5:  cmp eax, '='
    jne 4b
    test rcx, rcx                       // names of the system begin with this sign
    jz 4b
    lea rax, [rsi + rcx + 1]
    jmp 9f
8:  xor eax, eax
9:  LEAVE_5
    ret

// -> rax = Lenvironment
INNER rt__environment
    mov rax, [rip + Lenvironment]
    test rax, rax
    jnz 9f
    ENTER_5 32
    WIN GetEnvironmentStringsW
    test rax, rax
    jz 8f
    mov r12, rax
    mov rcx, rax
1:  add rcx, 2                          // two zeros in a row are the end
    cmp dword ptr [rcx - 2], 0
    jne 1b
    sub rcx, rax
    lea rdi, [rcx + rcx + 16]
    mov esi, PAGE_BYTES
    call rt__map
    test rax, rax
    jz 7f
    mov r13, rax
    mov rdi, rax
    mov rsi, r12
2:  call rt__utf8_next
    test eax, eax
    jnz 2b
    mov byte ptr [rdi], 0
    inc rdi
    add rsi, 2
    cmp word ptr [rsi], 0
    jne 2b
    mov byte ptr [rdi], 0
    mov rcx, r12
    WIN FreeEnvironmentStringsW
    mov rax, r13
    mov [rip + Lenvironment], rax
    LEAVE_5 32
    ret
7:  mov rcx, r12
    WIN FreeEnvironmentStringsW
8:  lea rax, [rip + Lno_environment]       // asked again the next time
    LEAVE_5 32
9:  ret

ZEROS Lno_environment, 1, 0
