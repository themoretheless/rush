// The beginning and the end of a program, and what it can ask the system.
#include "rt.inc"

#define ARGS_COUNT 0
#define ARGS_LIST 8                     // 0 = nobody has asked yet

#define WORDS_BYTES 128                 // what the system says about an error

ZEROS Largs, 16, 3

TEXTS
Loutput_text:
    .asciz "error: standard output could not be written: "
Lend_text:
    .asciz "\n"
Lrandom_text:
    .asciz "the system gave no random numbers"
Lold_processor:
    .asciz "fatal: this processor is too old for the program, it needs x86-64-v3: AVX2, FMA, BMI2, LZCNT, MOVBE and F16C\n"
Lno_registers:
    .asciz "fatal: the system does not let programs use the registers of AVX, which this program needs\n"

// The image writer lets a program begin with a jump to this routine: rdi = information block, rsi = entry,
// fn() -> int. The value it returns is the status. Does not return
#define START_ENTRY TASK_BYTES          // and behind it room for the value
#define START_VALUE (TASK_BYTES + 8)
FUNC rt_start
    ENTER
    sub rsp, TASK_BYTES + 16
    mov r12, rdi
    mov [rsp + START_ENTRY], rsi
    call rt__processor_test             // first: every other routine may use what it looks for
    call rt__files_open
    mov rdi, r12
    call rt_image_add
    mov rdi, rsp                        // the task begins with an empty region
    mov ecx, REGION_BYTES / 8
    xor eax, eax
    rep stosq
    mov rdi, rsp
    lea rsi, [rip + Lenter]
    lea rdx, [rsp + START_ENTRY]
    call rt_run
    test eax, eax
    jnz 2f
    // Resources of the task are closed, its memory is given back
    lea rdi, [rip + rt_region_free]
    mov rsi, rsp
    lea r8, [rsp + TASK_TRAP]
    xor r9d, r9d
    xor r10d, r10d
    xor r11d, r11d
    call rt__guard
    test eax, eax
    jnz 2f
    mov edi, [rsp + START_VALUE]
1:  call rt__output_end
    mov edi, eax
    call rt__exit
2:  call rt_flush
    lea rdi, [rsp + TASK_TRAP]
    call rt__trap_print
    mov edi, FAILED_STATUS
    jmp 1b

// rdi = address of (entry, place for its value)
LOCAL Lenter
    ENTER
    push rbx
    sub rsp, 8
    mov rbx, rdi
    call [rbx]
    mov [rbx + 8], rax
    add rsp, 8
    pop rbx
    pop rbp
    ret

// rt_proc_exit(status): the process ends now. Output is written, resources stay open. Does not return
FUNC rt_proc_exit
    PROBE
    ENTER
    call rt__output_end
    mov edi, eax
    call rt__exit

// edi = status -> eax = status of a program that has written all its output. Eight bits of it count, as on the other
// systems: larger ones are for what Windows says about a program that crashed
INNER rt__output_end
    ENTER_5
    movzx ebx, dil
    call rt_flush
    test eax, eax
    jz 1f
    mov edi, eax
    call Loutput_error
    mov eax, 1
    test ebx, ebx
    cmovz ebx, eax                      // a program that lost its output has not succeeded
1:  call rt__files_end
    mov eax, ebx
    LEAVE_5
    ret

// edi = number of an error
LOCAL Loutput_error
    ENTER
    push rbx
    sub rsp, WORDS_BYTES + 8
    mov ebx, edi
    lea rdi, [rip + Loutput_text]
    call Lsay
    mov edi, ebx
    mov rsi, rsp
    call rt__error_words
    mov rdi, rsp
    call Lsay
    lea rdi, [rip + Lend_text]
    call Lsay
    mov rbx, [rbp - 8]
    leave
    ret

// rdi = C string: to standard error
LOCAL Lsay
    ENTER
    call rt__length
    mov rsi, rax
    call rt__err
    pop rbp
    ret

// ---- the processor ---------------------------------------------------------------------------------------

// What cpuid says: SSE3, SSSE3, FMA, CMPXCHG16B, SSE4.1, SSE4.2, MOVBE, POPCNT, OSXSAVE, AVX, F16C
#define NEEDED_1 ((1 << 0) + (1 << 9) + (1 << 12) + (1 << 13) + (1 << 19) + (1 << 20) + (1 << 22) + (1 << 23) + (1 << 28) + (1 << 29))
#define HAS_XSAVE (1 << 27)
#define NEEDED_7 ((1 << 3) + (1 << 5) + (1 << 8)) // BMI1, AVX2, BMI2
#define NEEDED_MORE ((1 << 0) + (1 << 5)) // LAHF, LZCNT
#define NEEDED_STATE 6                  // the system keeps xmm and the upper halves of ymm

// Compiled code is made for level v3 of the processor. An older one would stop somewhere with an illegal instruction
INNER rt__processor_test
    push rbx
    xor eax, eax
    cpuid
    cmp eax, 7
    jb 1f
    mov eax, 1
    cpuid
    mov r8d, ecx
    and ecx, NEEDED_1
    cmp ecx, NEEDED_1
    jne 1f
    mov eax, 7
    xor ecx, ecx
    cpuid
    and ebx, NEEDED_7
    cmp ebx, NEEDED_7
    jne 1f
    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000001
    jb 1f
    mov eax, 0x80000001
    cpuid
    and ecx, NEEDED_MORE
    cmp ecx, NEEDED_MORE
    jne 1f
    test r8d, HAS_XSAVE
    jz 2f
    xor ecx, ecx
    xgetbv
    and eax, NEEDED_STATE
    cmp eax, NEEDED_STATE
    jne 2f
    pop rbx
    ret
1:  lea rdi, [rip + Lold_processor]
    jmp rt__fatal
2:  lea rdi, [rip + Lno_registers]
    jmp rt__fatal

// ---- arguments ----------------------------------------------------------------------------------------------

// rt_args(count, list): what rt_argc and rt_argv say; for programs that the compiler runs in its own process
FUNC rt_args
    mov [rip + Largs + ARGS_COUNT], rdi
    mov [rip + Largs + ARGS_LIST], rsi
    ret

FUNC rt_argc
    PROBE
    ENTER
    call rt__args
    pop rbp
    ret

// rt_argv(i) -> C string, 0 = there is no such argument
FUNC rt_argv
    PROBE
    ENTER
    push rdi
    sub rsp, 8
    call rt__args
    mov rcx, [rbp - 8]
    leave
    cmp rcx, rax
    jae 1f
    mov rax, [rdx + 8 * rcx]
    ret
1:  xor eax, eax
    ret

// -> rax = number of arguments, rdx = list. The command line is divided when somebody asks for the first time
INNER rt__args
    movsxd rax, dword ptr [rip + Largs + ARGS_COUNT]
    mov rdx, [rip + Largs + ARGS_LIST]
    test rdx, rdx
    jz 1f
    ret
1:  ENTER
    call rt__arguments
    mov [rip + Largs + ARGS_COUNT], rax
    mov [rip + Largs + ARGS_LIST], rdx
    pop rbp
    ret

// ---- random numbers -------------------------------------------------------------------------------------------------

// rt_random(address, bytes): from the system, good enough for keys. The task fails when it gives none
FUNC rt_random
    PROBE
    ENTER
    test rsi, rsi
    jle 1f
    call rt__entropy
    test eax, eax
    jnz 2f
1:  pop rbp
    ret
2:  lea rdi, [rip + Lrandom_text]
    call rt__raise_text
