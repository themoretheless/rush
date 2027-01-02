// A failed check: the record of the failure and the list of callers.
//
// The cold code of a check is one instruction, call rt_trapped. Everything else about it stands in
// the tables of the image: what was checked, where in the source, and in which registers the operands are.
#include "rt.inc"

// All registers as they were at the check, those for numbers in the order of the processor: rax rcx rdx rbx rsp rbp rsi rdi r8..
#define CONTEXT_R 0
#define CONTEXT_RSP 32
#define CONTEXT_RBP 40
#define CONTEXT_V 128
#define CONTEXT_BYTES 384

// Where an operand is: kind + (number << 8), L_* in compiler/obj.r
#define PLACE_X 1
#define PLACE_W 2
#define PLACE_CONST 3
#define PLACE_STACK 4
#define PLACE_D 5
#define PLACE_S 6
#define PLACE_STACK_W 7
#define PLACE_STACK_D 8
#define PLACE_STACK_S 9

// Called by compiled code. Does not return. The stack is as the code had it, a multiple of 8 only. Code without a frame record
// has pushed a word in front of the call: how many bytes behind that word its own return address lies, + 1 when the rbp of
// the caller was saved right below that address
FUNC rt_trapped
    sub rsp, CONTEXT_BYTES
    mfence                              // atomic stores in front of a check may still wait in the core (xl_is_followed)
    mov [rsp + CONTEXT_R], rax
    mov [rsp + CONTEXT_R + 8], rcx
    mov [rsp + CONTEXT_R + 16], rdx
    mov [rsp + CONTEXT_R + 24], rbx
    lea rax, [rsp + CONTEXT_BYTES + 8]
    mov [rsp + CONTEXT_RSP], rax
    mov [rsp + CONTEXT_RBP], rbp
    mov [rsp + CONTEXT_R + 48], rsi
    mov [rsp + CONTEXT_R + 56], rdi
    .irp i, 8, 9, 10, 11, 12, 13, 14, 15
    mov [rsp + CONTEXT_R + 8 * \i], r\i
    .endr
    .irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    vmovups [rsp + CONTEXT_V + 16 * \i], xmm\i
    .endr
    mov r12, rsp
    and rsp, -16
    sub rsp, 32                         // [rsp] = first caller, when there is no frame record, [rsp + 8] = place of the right operand
    mov qword ptr [rsp], 0
    call rt__thread
    mov rbx, rax
    TRAP_RECORD r13, rbx
    mov r14, [r12 + CONTEXT_BYTES]      // the return address
    xor eax, eax
    mov dword ptr [r13 + TRAP_KIND], KIND_OTHER // what is known when there are no tables
    mov [r13 + TRAP_FORMS], eax
    mov [r13 + TRAP_SITE], rax
    mov [r13 + TRAP_LEFT], rax
    mov [r13 + TRAP_RIGHT], rax
    mov [r13 + TRAP_PC], r14
    mov [r13 + TRAP_TEXT_BYTES], eax
    mov rdi, r14
    call rt__image_find
    test rax, rax
    jz 1f
    mov r15, rax
    sub r14, rdx
    mov eax, [r15 + INFO_TRAPS + 4]
    lea rdi, [r15 + rax]
    mov esi, [r15 + INFO_TRAPS]
    mov edx, TRAP_ROW_BYTES
    mov ecx, r14d
    call rt__row_find
    test rax, rax
    jz 1f
    cmp [rax], r14d
    jne 1f
    mov ecx, [rax + 4]                  // site + (leaf << 31)
    mov r14d, [rax + 8]                 // places of the operands
    mov eax, [rax + 12]
    mov [rsp + 8], eax
    btr ecx, 31
    jnc 3f
    // The way to the caller
    mov rax, [r12 + CONTEXT_RSP]
    mov rdx, [rax]
    mov esi, edx
    and rdx, -8
    lea rax, [rax + rdx + 8]            // where the return address lies
    mov rdi, [rax]
    mov [rsp], rdi
    test esi, 1
    jz 3f
    mov rbp, [rax - 8]
3:  cmp ecx, [r15 + INFO_SITES]
    jae 1f
    mov eax, [r15 + INFO_SITES + 4]
    add r15, rax
    shl rcx, 5                          // SITE_ROW_BYTES
    add r15, rcx
    movzx eax, word ptr [r15 + SITE_KIND]
    mov [r13 + TRAP_KIND], eax
    mov [r13 + TRAP_SITE], r15
    mov edi, r14d
    call Loperand
    mov [r13 + TRAP_LEFT], rax
    mov r14d, edx
    mov edi, [rsp + 8]
    call Loperand
    mov [r13 + TRAP_RIGHT], rax
    shl edx, 4
    or edx, r14d
    mov [r13 + TRAP_FORMS], edx
1:  mov rdi, r13
    mov rsi, [rsp]
    mov rdx, rbp
    mov rcx, rbx
    xor r8d, r8d
    call rt__trace
    mov rdi, rbx
    jmp rt__unwind

// edi = place of an operand, r12 = the registers -> rax = value, edx = its form. Changes only these, rcx and xmm0
LOCAL Loperand
    movzx ecx, dil
    mov eax, edi
    shr eax, 8
    mov edx, FORM_SIGNED
    cmp ecx, PLACE_CONST
    je 3f
    ja 4f
    test ecx, ecx
    jz 9f
    cmp eax, 15
    ja 9f
    mov rax, [r12 + 8 * rax]
    cmp ecx, PLACE_W
    jne 1f
    movsxd rax, eax
1:  ret
3:  movsxd rax, edi
    sar rax, 8
    ret
4:  cmp ecx, PLACE_STACK_S
    ja 9f
    cmp ecx, PLACE_D
    je 5f
    cmp ecx, PLACE_S
    je 5f
    add rax, [r12 + CONTEXT_RSP]
    cmp ecx, PLACE_STACK
    je 6f
    cmp ecx, PLACE_STACK_W
    je 7f
    jmp 8f
5:  cmp eax, 15
    ja 9f
    shl eax, 4
    lea rax, [r12 + rax + CONTEXT_V]
    jmp 8f
6:  mov rax, [rax]
    ret
7:  movsxd rax, dword ptr [rax]
    ret
8:  mov edx, FORM_FLOAT
    cmp ecx, PLACE_S
    je 2f
    cmp ecx, PLACE_STACK_S
    je 2f
    mov rax, [rax]
    ret
2:  vmovss xmm0, dword ptr [rax]
    vcvtss2sd xmm0, xmm0, xmm0
    vmovq rax, xmm0
    ret
9:  xor eax, eax
    xor edx, edx                        // FORM_NONE
    ret

// A routine of the runtime cannot do what compiled code asked for. rdi = kind, rsi = left, rdx = right
// value, ecx = their forms; rbp = the frame record of the routine: the first return address in a
// known image is the place of the failure. Does not return
INNER rt__raise
    and rsp, -16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    call rt__thread
    mov rbx, rax
    TRAP_RECORD rdi, rbx
    xor eax, eax
    mov [rdi + TRAP_KIND], r12d
    mov [rdi + TRAP_FORMS], r15d
    mov [rdi + TRAP_SITE], rax
    mov [rdi + TRAP_LEFT], r13
    mov [rdi + TRAP_RIGHT], r14
    mov [rdi + TRAP_TEXT_BYTES], eax
    jmp rt__raised

// rdi = record without the place, rbx = record of the thread, rbp = innermost frame record: the first return address in a known
// image is the place. The task fails. Does not return
INNER rt__raised
    mov qword ptr [rdi + TRAP_PC], 0
    xor esi, esi
    mov rdx, rbp
    mov rcx, rbx
    xor r8d, r8d
    call rt__trace
    mov rdi, rbx
    jmp rt__unwind

// rdi = C string: the calling task fails with this text. Does not return
INNER rt__raise_text
    ENTER
    call rt__length
    mov rsi, rax
    jmp rt__raise_words

// rdi = C string -> rax = its bytes. Keeps rdi
INNER rt__length
    xor eax, eax
1:  cmp byte ptr [rdi + rax], 0
    je 2f
    inc rax
    jmp 1b
2:  ret

// rt_panic(text, bytes): the calling task fails with this text, cut to TRAP_TEXT_MAX bytes. Does not return
FUNC rt_panic
    ENTER
    jmp rt__raise_words

// The same behind a frame record
INNER rt__raise_words
    and rsp, -16
    mov r12, rdi
    mov r13, rsi
    call rt__thread
    mov rbx, rax
    TRAP_RECORD r14, rbx
    xor eax, eax
    mov dword ptr [r14 + TRAP_KIND], KIND_OTHER
    mov [r14 + TRAP_FORMS], eax
    mov [r14 + TRAP_SITE], rax
    mov [r14 + TRAP_LEFT], rax
    mov [r14 + TRAP_RIGHT], rax
    mov rdi, r12
    mov rsi, r13
    mov edx, TRAP_TEXT_MAX
    call rt__text_cut
    mov [r14 + TRAP_TEXT_BYTES], eax
    mov rcx, rax
    lea rdi, [r14 + TRAP_TEXT]
    mov rsi, r12
    rep movsb
    mov rdi, r14
    jmp rt__raised

// rt_fail(site, left, right): as a failed check with this row of an information block; for checks that ran
// somewhere else, on the GPU. The row may stand in a small block of its own (SITE_BLOCK). Does not return
FUNC rt_fail
    ENTER
    and rsp, -16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    call rt__thread
    mov rbx, rax
    TRAP_RECORD rdi, rbx
    movzx eax, word ptr [r12 + SITE_KIND]
    mov [rdi + TRAP_KIND], eax
    mov dword ptr [rdi + TRAP_FORMS], FORM_SIGNED + (FORM_SIGNED << 4)
    cmp dword ptr [r12 + SITE_BLOCK], 1 // not 0: + 1
    cmc
    adc r12, 0
    mov [rdi + TRAP_SITE], r12
    mov [rdi + TRAP_LEFT], r13
    mov [rdi + TRAP_RIGHT], r14
    mov dword ptr [rdi + TRAP_TEXT_BYTES], 0
    jmp rt__raised

// rt_trap_pass(trap): the calling task fails with the record of another one, the task it waited for.
// Does not return
FUNC rt_trap_pass
    ENTER
    and rsp, -16
    mov r12, rdi
    call rt__thread
    mov rbx, rax
    TRAP_RECORD rdi, rbx
    mov rsi, r12
    cmp rdi, rsi
    je 1f                               // it is there already
    mov ecx, TRAP_BYTES / 8
    rep movsq
1:  mov rdi, rbx
    jmp rt__unwind

// ---- callers --------------------------------------------------------------------------------------

// Walks the frame records up to the run frame and notes return addresses in known images. The
// others belong to the runtime and to C functions between compiled ones. Nothing in the chain is
// believed: a record has to lie further out than the one before, inside of the same stack.
// Safe in the handler of faults.
// rdi = record; TRAP_PC = 0: the first address is the place of the failure, not a caller
// rsi = return address that comes before all records, 0 = none
// rdx = innermost frame record, rcx = record of the thread, r8d = callers the record has already
#define FRAME_START 0                   // borders of the image found last: none
#define FRAME_END 8
#define FRAME_HIGH 16                   // of the last record there can be
#define FRAME_RUN 24
INNER rt__trace
    ENTER_5 32
    mov r12, rdi
    mov r13, rdx
    mov r14d, r8d                       // callers so far
    mov r15, rsp                        // the record before
    mov rax, [rcx + THREAD_RUN]
    mov [rsp + FRAME_RUN], rax
    mov rax, [rcx + THREAD_STACK_HIGH]
    mov rdi, rdx
    sub rdi, rcx
    lea rdx, [rcx + THREAD_BYTES]       // it cleans up on its other stack
    cmp rdi, THREAD_BYTES
    cmovb rax, rdx
    sub rax, 16
    mov [rsp + FRAME_HIGH], rax
    mov qword ptr [rsp + FRAME_START], 1
    mov qword ptr [rsp + FRAME_END], 0
    mov rbx, rsi
    test rbx, rbx
    jnz 3f
2:  cmp r13, [rsp + FRAME_RUN]
    je 7f
    test r13, 7
    jnz 7f
    cmp r13, r15
    jbe 7f
    cmp r13, [rsp + FRAME_HIGH]
    ja 7f
    mov r15, r13
    mov rbx, [r13 + 8]
    mov r13, [r13]
3:  cmp rbx, [rsp + FRAME_START]
    jbe 5f
    cmp rbx, [rsp + FRAME_END]
    jbe 4f
5:  mov rdi, rbx
    call rt__image_find
    test rax, rax
    jz 2b
    mov [rsp + FRAME_START], rdx
    mov [rsp + FRAME_END], rcx
4:  cmp qword ptr [r12 + TRAP_PC], 0
    jne 6f
    mov [r12 + TRAP_PC], rbx
    jmp 2b
6:  lea eax, [r14 - TRAP_INNER]
    and eax, TRAP_OUTER - 1
    add eax, TRAP_INNER
    cmp r14d, TRAP_INNER
    cmovb eax, r14d
    mov [r12 + 8 * rax + TRAP_CALLERS], rbx
    inc r14d
    jmp 2b
7:  mov [r12 + TRAP_DEPTH], r14d
    LEAVE_5 32
    ret

// rdi = record of a failure nobody handles: writes the message and ends the process
INNER rt__trap_exit
    ENTER
    push rbx
    sub rsp, 8
    mov rbx, rdi
    call rt_flush
    mov rdi, rbx
    call rt__trap_print
    call rt__files_end
    mov edi, FAILED_STATUS
    call rt__end

// rdi = record: writes the message to standard error
INNER rt__trap_print
    ENTER
    sub rsp, MESSAGE_BYTES / 2          // one page after the other is touched
    mov byte ptr [rsp], 0
    sub rsp, MESSAGE_BYTES / 2
    mov rsi, rsp
    mov edx, MESSAGE_BYTES
    call rt_trap_text
    mov rsi, rax
    mov rdi, rsp
    call rt__err
    leave
    ret
