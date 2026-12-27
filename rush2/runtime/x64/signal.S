// Faults of the machine: stack overflow and stray addresses.
//
// The system calls the handler on the stack where the fault happened. After an overflow the guard pages are open and
// have room for it (rt__stack_prepare in windows.S). It calls nothing but routines of these files that take no lock, so it
// is safe wherever the fault happened.
//
// A stack overflow is a failed check like others: the handler fills the record of the failure, as rt_trapped
// does, and changes the interrupted registers: when it returns, the thread goes on in rt__unwind. That is
// possible only when no lock is held where it happened:
//   - in compiled code;
//   - in the runtime: whoever takes a lock has touched the stack below before.
// Inside of a library of the system the process has to end.
//
// Every other fault means that a rule of the language is broken already: there is a message, and the process ends with the
// number of the fault as its status, as the system would do it. Libraries handle some of their own faults, so those
// are left to them.
#include "rt.inc"

// Numbers of faults
#define FAULT_ACCESS 0xC0000005
#define FAULT_PAGE 0xC0000006           // a page could not be read
#define FAULT_OVERFLOW 0xC00000FD
#define FAULT_GUARD 0x80000001          // one of our guard pages, but not at the end of a stack that is in use

// struct EXCEPTION_RECORD
#define REPORT_CODE 0
#define REPORT_ADDRESS 40               // second number that comes with a fault of memory

// struct CONTEXT: the registers for numbers stand in the order of the processor
#define MACHINE_RAX 0x78
#define MACHINE_RSP 0x98
#define MACHINE_RBP 0xA0
#define MACHINE_RDI 0xB0
#define MACHINE_RIP 0xF8

#define GO_ON (-1)                      // what the handler answers: with the registers as they are now
#define ASK_NEXT 0                      // somebody else may handle it

TEXTS
Lrescue_text:
    .asciz "fatal: stack overflow while the memory of a failed task was given back\n"
Lno_handler:
    .asciz "fatal: this version of the system is not supported\n"

// Called once, before any other thread uses the runtime
INNER rt__faults_setup
    ENTER
    lea rdi, [rip + Lon_fault]
    call rt__handler_set
    test rax, rax
    jz 1f
    pop rbp
    ret
1:  lea rdi, [rip + Lno_handler]
    jmp rt__fatal

// Called by the system, with its convention: rcx = address of (EXCEPTION_RECORD, CONTEXT); rdi, rsi and xmm6..15 are kept as well
#define ON_FAULT_ROOM (10 * 16 + 16)
LOCAL Lon_fault
    push rbp
    mov rbp, rsp
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub rsp, ON_FAULT_ROOM + 8
    .irp i, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    vmovups [rsp + 16 * (\i - 6)], xmm\i
    .endr
    cld
    mov r12, [rcx]
    mov r13, [rcx + 8]
    call Lfault
    .irp i, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    vmovups xmm\i, [rsp + 16 * (\i - 6)]
    .endr
    add rsp, ON_FAULT_ROOM + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbx
    pop rbp
    ret

// r12 = EXCEPTION_RECORD, r13 = CONTEXT -> eax = GO_ON or ASK_NEXT
LOCAL Lfault
    ENTER
    sub rsp, 16
    mov eax, [r12 + REPORT_CODE]
    mov ecx, eax
    shr ecx, 28
    cmp ecx, 0xC                        // the others are messages and exceptions of programs
    je 1f
    cmp eax, FAULT_GUARD
    jne 9f
1:  THREAD rbx, 9f
    mov r14, [r13 + MACHINE_RIP]
    xor ecx, ecx
    cmp eax, FAULT_OVERFLOW
    sete cl
    mov [rsp], ecx
    jne 2f
    lea rax, [rbx + THREAD_RESCUE_END]
    cmp gs:[TEB_STACK_END], rax
    je 8f
2:  lea rdi, [r14 + 1]
    call rt__image_find
    test rax, rax
    jz 3f
    // Compiled code: it is the place of the failure. The tables speak of the address behind an instruction
    lea r15, [r14 + 1]
    cmp dword ptr [rsp], 0
    jne 6f
    jmp 5f
3:  xor r15d, r15d                      // the place is the call in compiled code, the first caller we meet
    mov rdi, r14
    call rt__is_foreign
    cmp dword ptr [rsp], 0
    je 4f
    test eax, eax
    jz 6f
    // The process ends
    call Lrecord
    mov rdi, rax
    call rt__trap_exit
4:  test eax, eax
    jnz 9f
    cmp qword ptr [rbx + THREAD_RUN], 0
    je 9f                               // nobody runs code that can fail
5:  call Lrecord
    mov rdi, rax
    call rt__trap_print
    mov edi, [r12 + REPORT_CODE]
    call rt__end
    // The thread goes on in rt__unwind when the handler returns
6:  call Lrecord
    lea rax, [rip + Lland]
    mov [r13 + MACHINE_RIP], rax
    mov [r13 + MACHINE_RDI], rbx
    and qword ptr [r13 + MACHINE_RSP], -16
    mov eax, GO_ON
    leave
    ret
8:  lea rdi, [rip + Lrescue_text]
    jmp rt__fatal
9:  mov eax, ASK_NEXT
    leave
    ret

// The interrupted thread arrives here. rdi = its record
LOCAL Lland
    cld
    jmp rt__unwind

// Fills the record of the failure. r15 = the place or 0, rbx = thread, r12, r13 = what the system said, r14 = the instruction
// -> rax = record
LOCAL Lrecord
    ENTER
    push rbx
    push r12
    mov eax, [r12 + REPORT_CODE]
    TRAP_RECORD rdi, rbx
    xor ecx, ecx
    mov [rdi + TRAP_SITE], rcx
    mov [rdi + TRAP_LEFT], rcx
    mov [rdi + TRAP_RIGHT], rcx
    mov [rdi + TRAP_TEXT_BYTES], ecx
    mov [rdi + TRAP_FORMS], ecx         // FORM_NONE
    mov [rdi + TRAP_PC], r15
    mov dword ptr [rdi + TRAP_KIND], KIND_STACK
    cmp eax, FAULT_OVERFLOW
    je 2f
    mov dword ptr [rdi + TRAP_KIND], KIND_FAULT
    cmp eax, FAULT_ACCESS
    je 1f
    cmp eax, FAULT_PAGE
    jne 2f                              // the other faults have no address
1:  mov dword ptr [rdi + TRAP_FORMS], FORM_ADDRESS
    call Laddress
    mov [rdi + TRAP_LEFT], rax
    // Code that has no frame record, or none yet: its caller stands on the stack only
2:  mov r12, rdi
    call Lreturn
    mov rsi, rax
    mov rdx, [r13 + MACHINE_RBP]
    mov rcx, rbx
    xor r8d, r8d
    call rt__trace
    mov rax, r12
    pop r12
    pop rbx
    pop rbp
    ret

// -> rax = the word at the top of the interrupted stack when it is a return address in a known image, else 0. r12 = record of the
// failure, r13 = CONTEXT, rbx = thread. Code with a frame record has locals or a saved register there
LOCAL Lreturn
    ENTER
    push rdi
    sub rsp, 8
    mov rax, [r13 + MACHINE_RSP]
    test al, 7
    jnz 8f
    mov rcx, [rbx + THREAD_STACK_LOW]
    cmp dword ptr [r12 + TRAP_KIND], KIND_STACK
    jne 1f
    mov rcx, [rbx + THREAD_STACK_END]   // the guard pages are open now
    add rcx, PAGE_BYTES
1:  mov rdx, [rbx + THREAD_STACK_HIGH]
    cmp rax, rcx
    jae 2f
    lea rcx, [rbx + THREAD_RESCUE_LOW]
    lea rdx, [rbx + THREAD_BYTES]
    cmp rax, rcx
    jb 8f
2:  cmp rax, rdx
    jae 8f
    mov rdi, [rax]
    call rt__image_find
    test rax, rax
    jz 8f
    lea rax, [rdi - 7]                  // the longest call there is
    cmp rax, rdx
    jb 8f
    cmp byte ptr [rdi - 5], 0xE8
    je 7f
    cmp byte ptr [rdi - 2], 0xFF
    je 7f
    cmp byte ptr [rdi - 3], 0xFF
    je 7f
    cmp byte ptr [rdi - 4], 0xFF
    je 7f
    cmp byte ptr [rdi - 6], 0xFF
    je 7f
    cmp byte ptr [rdi - 7], 0xFF
    jne 8f
7:  mov rax, rdi
    jmp 9f
8:  xor eax, eax
9:  mov rdi, [rbp - 8]
    leave
    ret

// -> rax = address of the access that failed. The processor does not tell one that cannot exist, and the system says -1 then: it
// is computed from the instruction at r14. Changes rcx rdx rsi r8..r11
LOCAL Laddress
    mov rax, [r12 + REPORT_ADDRESS]
    cmp rax, -1
    je 1f
    ret
    // Prefixes. r8d = the bits that choose registers above 7: 1 = base, 2 = index
1:  mov rsi, r14
    xor r8d, r8d
2:  movzx eax, byte ptr [rsi]
    inc rsi
    cmp eax, 0x66
    je 2b
    cmp eax, 0xF2
    je 2b
    cmp eax, 0xF3
    je 2b
    mov ecx, eax
    and ecx, 0xF0
    cmp ecx, 0x40
    jne 3f
    mov r8d, eax
    and r8d, 3
    jmp 2b
3:  cmp eax, 0xC5                       // code of AVX, short and long form
    jne 4f
    add rsi, 2
    jmp 7f
4:  cmp eax, 0xC4
    jne 5f
    movzx r8d, byte ptr [rsi]
    not r8d
    shr r8d, 5
    and r8d, 3
    add rsi, 3
    jmp 7f
5:  cmp eax, 0x0F
    jne 7f
    movzx eax, byte ptr [rsi]
    inc rsi
    and eax, 0xFD                       // 0F 38 and 0F 3A: one more byte
    cmp eax, 0x38
    jne 7f
    inc rsi
    // The operand: mode and base, then maybe an index
7:  movzx r9d, byte ptr [rsi]
    inc rsi
    mov r10d, r9d
    shr r10d, 6                         // mode
    cmp r10d, 3
    je 13f                              // no memory
    and r9d, 7
    xor r11d, r11d                      // the address
    cmp r9d, 4
    jne 9f
    movzx eax, byte ptr [rsi]
    inc rsi
    mov ecx, eax
    shr ecx, 6                          // scale
    mov r9d, eax
    and r9d, 7
    shr eax, 3
    and eax, 7
    mov edx, r8d
    and edx, 2
    lea eax, [rax + 4 * rdx]
    cmp eax, 4                          // this number means that there is none
    je 9f
    mov r11, [r13 + 8 * rax + MACHINE_RAX]
    shl r11, cl
9:  mov eax, r9d
    cmp eax, 5
    jne 10f
    test r10d, r10d
    jz 13f                              // no base: a fixed address, which the processor does not refuse
10: and r8d, 1
    lea eax, [rax + 8 * r8]
    add r11, [r13 + 8 * rax + MACHINE_RAX]
    dec r10d
    js 12f
    jz 11f
    movsxd rax, dword ptr [rsi]
    add r11, rax
    jmp 12f
11: movsx rax, byte ptr [rsi]
    add r11, rax
12: mov rax, r11
    sar rax, 47                         // 0 or -1: it can exist, so this was not it
    inc rax
    cmp rax, 1
    mov rax, r11
    ja 14f
13: mov rax, -1
14: ret
