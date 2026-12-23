// Standard output, standard error, standard input.
//
// Output is collected in a buffer that all threads share, under a lock. It is written when it is full, at
// rt_flush, before standard input is read, when a task fails, at the end, and at line ends when a
// person is watching (a console). An error is remembered: rt_flush tells it, and the program ends with status 1.
#include "rt.inc"

#define OUT_LOCK 0                      // 32 bits each
#define OUT_KIND 4                      // 0 = not looked yet, 1 = a file or a pipe, 2 = a console
#define OUT_USED 8
#define OUT_ERROR 16                    // the first error number
#define OUT_BUFFER 32
#define OUT_ROOM 65536

#define ERR_PIPE 32
#define LEFT_STATUS 141                 // as shells show a program that wrote to a closed pipe

ZEROS_SHARED rt__output, OUT_BUFFER + OUT_ROOM, 7

// edi = file, rsi = address, rdx = bytes: writes all of it -> eax = 0, or the number of the error. When nobody reads
// any more the program ends here, without a word
INNER rt__write_all
    ENTER
    call rt__write
    cmp eax, ERR_PIPE
    je 1f
    pop rbp
    ret
1:  mov edi, LEFT_STATUS
    call rt__end

// rbx = output, its lock is held: writes what the buffer has
INNER rt__out_write
    mov rdx, [rbx + OUT_USED]
    test rdx, rdx
    jnz 1f
    ret
1:  ENTER
    mov qword ptr [rbx + OUT_USED], 0   // also when it fails: the same bytes would fail again
    mov edi, 1
    lea rsi, [rbx + OUT_BUFFER]
    call rt__write_all
    pop rbp
    jmp rt__out_error

// eax = 0 or the number of an error, rbx = output
INNER rt__out_error
    mov eax, eax
    cmp qword ptr [rbx + OUT_ERROR], 0
    jne 1f
    mov [rbx + OUT_ERROR], rax
1:  ret

// rt_out(address, bytes): standard output
FUNC rt_out
    test rsi, rsi
    jg 1f
    ret
1:  PROBE
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    lea rbx, [rip + rt__output]
    mov rdi, rbx
    call rt__lock_take
    mov r14d, [rbx + OUT_KIND]
    test r14d, r14d
    jnz 2f
    mov edi, 1
    call rt__is_console
    lea r14d, [rax + 1]
    mov [rbx + OUT_KIND], r14d
2:  mov rax, [rbx + OUT_USED]
    mov ecx, OUT_ROOM
    sub rcx, rax
    cmp r13, rcx
    jbe 3f
    call rt__out_write
    xor eax, eax
    cmp r13, OUT_ROOM
    jb 3f
    mov edi, 1                          // more than the buffer holds: no need to copy it
    mov rsi, r12
    mov rdx, r13
    call rt__write_all
    call rt__out_error
    jmp 5f
3:  lea rcx, [rax + r13]
    mov [rbx + OUT_USED], rcx
    lea rdi, [rbx + rax + OUT_BUFFER]
    mov rsi, r12
    mov rdx, r13
    call Lcopy
    cmp r14d, 2
    jne 5f
4:  dec r13                             // is there the end of a line?
    cmp byte ptr [r12 + r13], '\n'
    je 6f
    test r13, r13
    jnz 4b
    jmp 5f
6:  call rt__out_write
5:  mov rdi, rbx
    call rt__lock_give
    LEAVE_5
    ret

// rdi = to, rsi = from, rdx = bytes, at least one. Most texts are short
LOCAL Lcopy
    cmp rdx, 16
    jb 2f
    vmovups xmm1, [rsi + rdx - 16]
    lea r8, [rdi + rdx - 16]
    xor eax, eax
    sub rdx, 16
    jbe 3f
1:  vmovups xmm0, [rsi + rax]
    vmovups [rdi + rax], xmm0
    add rax, 16
    cmp rax, rdx
    jb 1b
3:  vmovups [r8], xmm1
    ret
2:  mov rcx, rdx
    rep movsb
    ret

// rt_flush() -> 0, or the number of the first error of standard output
FUNC rt_flush
    PROBE
    ENTER_5
    lea rbx, [rip + rt__output]
    mov rdi, rbx
    call rt__lock_take
    call rt__out_write
    mov r12, [rbx + OUT_ERROR]
    mov rdi, rbx
    call rt__lock_give
    mov rax, r12
    LEAVE_5
    ret

// rt_err(address, bytes): standard error, at once
FUNC rt_err
    PROBE
    jmp rt__err

// The same for the runtime itself. It does not touch the stack below: the handler of faults comes here too, and it has only the
// room that is kept for it
INNER rt__err
    mov rdx, rsi
    mov rsi, rdi
    mov edi, 2
    jmp rt__write_all

// rt_in(address, bytes) -> bytes read from standard input, 0 = its end, negative = - number of the error
FUNC rt_in
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    call rt_flush
    mov rdi, r12
    mov rsi, r13
    call rt__read
    LEAVE_5
    ret

// ---- tests of the back ends -------------------------------------------------------------------------------

ZEROS Ltest_region, REGION_BYTES, 4

// rt_test_print(number): the number and a line end
FUNC rt_test_print
    ENTER
    sub rsp, 32
    mov rsi, rsp
    call rt__digits
    jmp rt__test_line

// rt_test_print_f64(number): its bits as 16 hexadecimal digits and a line end
FUNC rt_test_print_f64
    ENTER
    sub rsp, 32
    vmovq rdi, xmm0
    mov rsi, rsp
    call rt__hex
    jmp rt__test_line

// rax, rdx = text on the stack, which ends at rsp + 20 at the latest; the frame of the two routines above
INNER rt__test_line
    mov byte ptr [rax + rdx], '\n'
    mov rdi, rax
    lea rsi, [rdx + 1]
    call rt_out
    leave
    ret

// rt_test_alloc(bytes) -> address of zero memory in the region of the task. Outside of tasks there is one
// region for all
FUNC rt_test_alloc
    ENTER_5
    mov r12, rdi
    call rt__thread
    mov rax, [rax + THREAD_TASK]
    lea rdi, [rip + Ltest_region]
    test rax, rax
    cmovnz rdi, rax                     // TASK_REGION is 0
    mov rsi, r12
    mov edx, 16
    call rt_region_more
    mov rbx, rax
    mov rdi, rax
    mov rcx, r12
    xor eax, eax
    rep stosb
    mov rax, rbx
    LEAVE_5
    ret
