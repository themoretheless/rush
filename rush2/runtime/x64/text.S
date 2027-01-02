// The message of a failure:
//
//   error: index 12 is outside 0..10
//     --> prices.rush:14:9
//      |  total += prices[i]
//      = i = 12, prices.len = 10
//     called from report at prices.rush:30:5
//     called from main at prices.rush:41:3
//
// A check inside of the library shows the innermost line of the program behind the arrow and its own place below it (`in std/..`).
//
// All local routines write through Lput: r12 = where the next byte goes, r13 = end of the buffer.
// What does not fit is left out. They share r14 = record of the failure, r15 = information block,
// rbx = offset in its code. What a routine needs beyond a call lies in its frame.
#include "rt.inc"

TEXTS
Lt_error:       .asciz "error: "
Lt_place:       .asciz "\n  --> "
Lt_source:      .asciz "\n   |  "
Lt_values:      .asciz "\n   = "
Lt_equal:       .asciz " = "
Lt_comma:       .asciz ", "
Lt_in:          .asciz "\n  in "
Lt_inside:      .asciz " in "
Lt_caller:      .asciz "\n  called from "
Lt_at:          .asciz " at "
Lt_times_open:  .asciz " ("
Lt_times:       .asciz " times)"
Lt_and:         .asciz "\n  and "
Lt_more:        .asciz " more callers"
Lt_one_more:    .asciz " more caller"
Lt_address:     .asciz "0x"
Lt_freed:       .asciz " (read from freed memory)"
Lt_limit:       .asciz ", the limit is "
Lt_infinite:    .asciz "inf"
Lt_nan:         .asciz "nan"

// The first lines by kind, three for each: both values are known, only the left one, none. The byte 1
// stands for the left value, 2 for the right one. All stand in one row of texts
.macro PATTERNS both, left, none
    .asciz "\both"
    .asciz "\left"
    .asciz "\none"
.endm

Lpatterns:
    PATTERNS "index \1 is outside 0..\2", "index \1 is out of range", "index out of range"
    PATTERNS "addition overflows: \1 + \2", "addition overflows", "addition overflows"
    PATTERNS "subtraction overflows: \1 - \2", "subtraction overflows", "subtraction overflows"
    PATTERNS "multiplication overflows: \1 * \2", "multiplication overflows", "multiplication overflows"
    PATTERNS "division by zero", "division by zero", "division by zero"
    PATTERNS "\1 does not fit the target type", "\1 does not fit the target type", "a number does not fit the target type"
    PATTERNS "assertion failed", "assertion failed", "assertion failed"
    PATTERNS "contract not met", "contract not met", "contract not met"
    PATTERNS "code marked as unreachable was reached", "code marked as unreachable was reached", "code marked as unreachable was reached"
    PATTERNS "slice bound \1 is outside 0..=\2", "slice bound \1 is out of range", "slice bound out of range"
    PATTERNS "negation overflows: \1 has no positive counterpart", "negation overflows: \1 has no positive counterpart", "negation overflows"
    PATTERNS "shift count \1 is outside 0..\2", "shift count \1 is out of range", "shift count out of range"
    PATTERNS "out of memory: \1 bytes were requested", "out of memory: \1 bytes were requested", "out of memory"
    PATTERNS "stack overflow", "stack overflow", "stack overflow"
    PATTERNS "there is no value", "there is no value", "there is no value"
    PATTERNS "check failed", "check failed", "check failed"
    PATTERNS "memory fault at address \1", "memory fault at address \1", "illegal instruction"
    PATTERNS "tensor dimensions differ (\1 and \2)", "tensor dimensions differ", "tensor dimensions differ"

.macro PUTZ label
    lea rdi, [rip + \label]
    call Lputz
.endm

// ---- the routines -------------------------------------------------------------------------------------------------

#define WANTED_ALL 0
#define WANTED_SAID 1
#define WANTED_PLACE 2

// rt_trap_text(trap, buffer, capacity) -> bytes written, at most the capacity. The text ends with a
// line end, not with a zero byte; cut only where the buffer ends
FUNC rt_trap_text
    mov ecx, WANTED_ALL
    jmp rt__trap_write

// The two parts an Error is made of. rt_trap_message(trap, buffer, capacity) -> bytes written: what happened, without
// "error: " in front
FUNC rt_trap_message
    mov ecx, WANTED_SAID
    jmp rt__trap_write

// rt_trap_place(trap, buffer, capacity) -> bytes written: file:line, nothing when no table knows it
FUNC rt_trap_place
    mov ecx, WANTED_PLACE
    jmp rt__trap_write

// rdi = record, rsi = buffer, rdx = its size, ecx = WANTED_* -> rax = bytes, whole characters only
INNER rt__trap_write
    ENTER_5 16
    mov r14, rdi
    mov r12, rsi
    xor eax, eax
    test rdx, rdx
    cmovle rdx, rax
    lea r13, [rsi + rdx]
    mov [rsp], rsi
    cmp ecx, WANTED_SAID
    je 1f
    ja 2f
    call Lput_all
    jmp 3f
1:  call Lput_said
    jmp 3f
2:  call Lput_short
3:  mov rdi, [rsp]
    mov rax, r12
    sub rax, rdi
    cmp r12, r13
    jb 4f
    mov rsi, rax                        // it is full: a character may have been cut
    call rt__text_whole
4:  LEAVE_5 16
    ret

// Everything there is to say
LOCAL Lput_all
    ENTER
    test dword ptr [r14 + TRAP_FORMS], FORMS_PLAIN
    jnz 1f
    PUTZ Lt_error
1:  call Lput_head
    call Lput_where
    call Lput_callers
    mov al, '\n'
    call Lput_byte
    pop rbp
    ret

// What happened. The text of a panic stands for the sentence of its kind, that of an assertion or a contract behind it
LOCAL Lput_said
    ENTER
    push 0
    push 0
    cmp dword ptr [r14 + TRAP_TEXT_BYTES], 0
    jne 1f
    cmp dword ptr [r14 + TRAP_KIND], KIND_OTHER
    jne 1f
    call Lsite_text
    test rsi, rsi
    jnz 8f
1:  call Lput_head
    cmp dword ptr [r14 + TRAP_TEXT_BYTES], 0
    jne 9f
    mov eax, [r14 + TRAP_KIND]
    sub eax, KIND_ASSERT
    cmp eax, 1                          // the next one is that of contracts
    ja 9f
    call Lsite_text
    test rsi, rsi
    jz 9f
    mov [rbp - 8], rdi
    mov [rbp - 16], rsi
    mov al, ':'
    call Lput_byte
    mov al, ' '
    call Lput_byte
    mov rdi, [rbp - 8]
    mov rsi, [rbp - 16]
8:  call Lput
9:  leave
    ret

// -> rdi, rsi = source text of the check, no bytes when nobody knows it
LOCAL Lsite_text
    ENTER
    call Lfind_site
    xor esi, esi
    test rax, rax
    jz 1f
    mov edi, [rax + SITE_TEXT]
    call Lstring
1:  pop rbp
    ret

// File and line of the check or of the call that failed
LOCAL Lput_short
    ENTER
    call Lfind_site
    test r15, r15
    jz 9f
    call Lauthor
    test rax, rax
    jnz 1f
    call Lfind_site
    test rax, rax
    jnz 2f
    call Lline_row
    test rax, rax
    jz 9f
1:  mov esi, [rax + 4]
    movzx edi, word ptr [rax + 10]
    jmp 3f
2:  mov edi, [rax + SITE_FILE]
    mov esi, [rax + SITE_LINE]
3:  call Lput_line
9:  pop rbp
    ret

// ---- writing ------------------------------------------------------------------------------------

// rdi = address, rsi = bytes
LOCAL Lput
    mov rcx, r13
    sub rcx, r12
    cmp rsi, rcx
    cmovb rcx, rsi
    mov rsi, rdi
    mov rdi, r12
    rep movsb
    mov r12, rdi
    ret

// rdi = C string
LOCAL Lputz
    mov al, [rdi]
    test al, al
    jz 1f
    cmp r12, r13
    jae 1f
    mov [r12], al
    inc r12
    inc rdi
    jmp Lputz
1:  ret

// al = byte
LOCAL Lput_byte
    cmp r12, r13
    jae 1f
    mov [r12], al
    inc r12
1:  ret

// rdi = signed number
LOCAL Lput_number
    ENTER
    sub rsp, 32
    mov rsi, rsp
    call rt__digits
    mov rdi, rax
    mov rsi, rdx
    call Lput
    leave
    ret

// rdi = number: 0x and its hexadecimal digits without leading zeros
LOCAL Lput_address
    ENTER
    sub rsp, 32
    mov [rsp + 16], rdi
    PUTZ Lt_address
    mov rdi, [rsp + 16]
    mov rsi, rsp
    call rt__hex
1:  cmp byte ptr [rax], '0'
    jne 2f
    cmp rdx, 1
    je 2f
    inc rax
    dec rdx
    jmp 1b
2:  mov rdi, rax
    mov rsi, rdx
    call Lput
    leave
    ret

// rdi = value, esi = its form
LOCAL Lput_value
    cmp esi, FORM_FLOAT
    je Lput_float
    cmp esi, FORM_ADDRESS
    je Lput_address
    jmp Lput_number

// ---- floats ------------------------------------------------------------------------------------------------------
// A float is m * 2^e. Its text has 15 digits, or 16 or 17 when fewer would be read as another number; zeros at the end are left
// out, and a power of ten stands behind it when it is below 10^-4 or has more digits than there are.
//
// All is computed with whole numbers of 1152 bits: value = N / D * 10^k with 1 <= N / D < 10, and half the distance to the next
// float above is P / D * 10^k. Each step takes one digit off N, and then both N and P become ten times as large. What is
// left tells whether the text so far lies nearer to this float than to its neighbours.

#define BIG_WORDS 18
#define BIG_BYTES (8 * BIG_WORDS)
#define FLOAT_N 0
#define FLOAT_D BIG_BYTES
#define FLOAT_P (2 * BIG_BYTES)
#define FLOAT_T (3 * BIG_BYTES)
#define FLOAT_DIGITS (4 * BIG_BYTES)    // 24 bytes
#define FLOAT_BITS (FLOAT_DIGITS + 24)
#define FLOAT_EVEN (FLOAT_BITS + 8)     // 32 bits each: 1 = m is even, a text just between two floats is read as this one
#define FLOAT_EDGE (FLOAT_BITS + 12)    // 1 = the distance to the next float below is only half of that above
#define FLOAT_UP (FLOAT_BITS + 16)      // 1 = the last digit has to be rounded up
#define FLOAT_ROOM (FLOAT_BITS + 32)
#define LEAST_DIGITS 15
#define MOST_DIGITS 17

// rdi = bits of a float
LOCAL Lput_float
    ENTER
    push rbx
    push r14
    push r15
    sub rsp, FLOAT_ROOM + 8
    mov [rsp + FLOAT_BITS], rdi
    mov rax, rdi
    shr rax, 52
    and eax, 0x7FF
    mov rbx, rdi
    shl rbx, 12
    shr rbx, 12                         // m without its first bit
    mov r14d, eax
    test rbx, rbx
    jz 1f
    cmp eax, 0x7FF
    jne 1f
    PUTZ Lt_nan
    jmp 9f
1:  test rdi, rdi
    jns 2f
    mov al, '-'
    call Lput_byte
2:  cmp r14d, 0x7FF
    jne 3f
    PUTZ Lt_infinite
    jmp 9f
3:  mov rax, rbx
    or rax, r14
    jnz 4f
    mov al, '0'
    call Lput_byte
    xor r14d, r14d                      // k
    mov r15d, 1                         // digits that were written
    jmp 8f
4:  xor eax, eax
    test rbx, rbx
    jnz 5f
    cmp r14d, 1
    seta al
5:  mov [rsp + FLOAT_EDGE], eax
    test r14d, r14d
    jz 6f
    bts rbx, 52
    dec r14d
6:  sub r14d, 1074                      // e
    mov eax, ebx
    not eax
    and eax, 1
    mov [rsp + FLOAT_EVEN], eax
    mov rdi, rbx
    mov esi, r14d
    mov rdx, rsp
    call Lfloat_begin
    mov r14d, eax                       // k
    call Lfloat_digits                  // rsp + 8 = the numbers there
    mov r15d, eax                       // how many digits
    lea rdi, [rsp + FLOAT_DIGITS]
    cmp dword ptr [rsp + FLOAT_UP], 0
    je 7f
    call Lfloat_up
    add r14d, eax
7:  call Lfloat_text
8:  // Only digits: the point tells that it is a float
    test r15d, r15d
    jz 9f
    mov al, '.'
    call Lput_byte
    mov al, '0'
    call Lput_byte
9:  add rsp, FLOAT_ROOM + 8
    pop r15
    pop r14
    pop rbx
    pop rbp
    ret

// rdi = m, esi = e, rdx = the numbers: makes N, D and P -> eax = k
LOCAL Lfloat_begin
    ENTER_5 16
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov rdi, rdx
    xor eax, eax
    mov ecx, 3 * BIG_WORDS
    rep stosq
    mov [r14 + FLOAT_N], r12
    mov qword ptr [r14 + FLOAT_D], 1
    mov qword ptr [r14 + FLOAT_P], 1
    // The logarithm: bits * 0.30103, at most one away from the truth
    bsr rax, r12
    add eax, r13d
    imul eax, eax, 1233
    sar eax, 12
    mov ebx, eax                        // k
    mov r15d, eax
1:  test r15d, r15d
    jz 3f
    js 2f
    lea rdi, [r14 + FLOAT_D]
    call Lbig_ten
    dec r15d
    jmp 1b
2:  lea rdi, [r14 + FLOAT_N]
    call Lbig_ten
    lea rdi, [r14 + FLOAT_P]
    call Lbig_ten
    inc r15d
    jmp 1b
    // Four times as large, so that half the distance above and below are whole numbers
3:  xor esi, esi
    test r13d, r13d
    cmovns esi, r13d
    mov r15d, esi                       // for N and P
    lea rdi, [r14 + FLOAT_N]
    add esi, 2
    call Lbig_shift
    lea rdi, [r14 + FLOAT_P]
    lea esi, [r15 + 1]
    call Lbig_shift
    mov esi, r13d
    neg esi
    mov eax, 0
    cmovs esi, eax
    lea rdi, [r14 + FLOAT_D]
    add esi, 2
    call Lbig_shift
    // N < D: k is one lower. N >= 10 D: one higher
4:  lea rdi, [r14 + FLOAT_N]
    lea rsi, [r14 + FLOAT_D]
    call Lbig_compare
    jae 5f
    lea rdi, [r14 + FLOAT_N]
    call Lbig_ten
    lea rdi, [r14 + FLOAT_P]
    call Lbig_ten
    dec ebx
    jmp 4b
5:  lea rdi, [r14 + FLOAT_T]
    lea rsi, [r14 + FLOAT_D]
    mov ecx, BIG_WORDS
    rep movsq
    lea rdi, [r14 + FLOAT_T]
    call Lbig_ten
    lea rdi, [r14 + FLOAT_N]
    lea rsi, [r14 + FLOAT_T]
    call Lbig_compare
    jb 6f
    lea rdi, [r14 + FLOAT_D]
    call Lbig_ten
    inc ebx
    jmp 5b
6:  mov eax, ebx
    LEAVE_5 16
    ret

// The numbers stand right above the return address -> eax = number of digits
LOCAL Lfloat_digits
    lea rax, [rsp + 8]
    ENTER_5
    mov r14, rax
    xor r12d, r12d
1:  mov byte ptr [r14 + r12 + FLOAT_DIGITS], '0'
2:  lea rdi, [r14 + FLOAT_N]
    lea rsi, [r14 + FLOAT_D]
    call Lbig_compare
    jb 3f
    lea rdi, [r14 + FLOAT_N]
    lea rsi, [r14 + FLOAT_D]
    call Lbig_sub
    inc byte ptr [r14 + r12 + FLOAT_DIGITS]
    jmp 2b
3:  inc r12d
    cmp r12d, LEAST_DIGITS
    jb 7f
    // Up or down: twice the rest against D, and when they are equal the last digit becomes even
    lea rsi, [r14 + FLOAT_N]
    call Lbig_twice
    lea rdi, [r14 + FLOAT_T]
    lea rsi, [r14 + FLOAT_D]
    call Lbig_compare
    seta r13b
    movzx r13d, r13b
    jne 4f
    movzx r13d, byte ptr [r14 + r12 + FLOAT_DIGITS - 1]
    and r13d, 1
4:  mov [r14 + FLOAT_UP], r13d
    cmp r12d, MOST_DIGITS
    je 8f
    // How far the text is away: the rest, or what it lacks to D
    lea rsi, [r14 + FLOAT_N]
    test r13d, r13d
    jz 5f
    lea rdi, [r14 + FLOAT_T]
    lea rsi, [r14 + FLOAT_D]
    mov ecx, BIG_WORDS
    rep movsq
    lea rdi, [r14 + FLOAT_T]
    lea rsi, [r14 + FLOAT_N]
    call Lbig_sub
    lea rsi, [r14 + FLOAT_T]
    jmp 6f
5:  cmp dword ptr [r14 + FLOAT_EDGE], 0
    je 6f
    call Lbig_twice
    lea rsi, [r14 + FLOAT_T]
6:  mov rdi, rsi
    lea rsi, [r14 + FLOAT_P]
    call Lbig_compare
    jb 8f
    jne 7f
    cmp dword ptr [r14 + FLOAT_EVEN], 0
    jne 8f
7:  lea rdi, [r14 + FLOAT_N]
    call Lbig_ten
    lea rdi, [r14 + FLOAT_P]
    call Lbig_ten
    jmp 1b
8:  mov eax, r12d
    LEAVE_5
    ret

// rsi = number: twice as much goes to FLOAT_T, r14 = the numbers
LOCAL Lbig_twice
    lea rdi, [r14 + FLOAT_T]
    mov ecx, BIG_WORDS
    rep movsq
    lea rdi, [r14 + FLOAT_T]
    mov esi, 1
    // continues

// rdi = number, esi = bits, at least one: * 2^bits. Changes rax rcx rdx r8 r9
LOCAL Lbig_shift
    mov ecx, esi
    mov r8d, esi
    shr r8d, 6                          // whole words
    and ecx, 63
    mov edx, BIG_WORDS - 1
1:  xor eax, eax
    mov r9, rdx
    sub r9, r8
    js 3f
    mov rax, [rdi + 8 * r9]
    shl rax, cl
    test r9, r9
    jz 3f
    test ecx, ecx
    jz 3f
    mov r9, [rdi + 8 * r9 - 8]
    push rcx
    neg ecx
    shr r9, cl                          // by 64 - bits
    pop rcx
    or rax, r9
3:  mov [rdi + 8 * rdx], rax
    dec edx
    jns 1b
    ret

// rdi = number: * 10. Changes rax rcx rdx r8
LOCAL Lbig_ten
    xor ecx, ecx
    xor r8d, r8d
1:  mov eax, 10
    mul qword ptr [rdi + 8 * rcx]
    add rax, r8
    adc rdx, 0
    mov [rdi + 8 * rcx], rax
    mov r8, rdx
    inc ecx
    cmp ecx, BIG_WORDS
    jb 1b
    ret

// rdi, rsi = numbers -> flags as after cmp. Changes rax rcx
LOCAL Lbig_compare
    mov ecx, BIG_WORDS
1:  mov rax, [rdi + 8 * rcx - 8]
    cmp rax, [rsi + 8 * rcx - 8]
    jne 2f
    dec ecx
    jnz 1b                              // at the end they are equal, and so say the flags of dec: zero, no carry
    cmp ecx, ecx
2:  ret

// rdi, rsi = numbers: the second one is taken off the first one. Changes rax rcx rdx
LOCAL Lbig_sub
    mov ecx, BIG_WORDS
    xor edx, edx
1:  mov rax, [rsi + 8 * rdx]
    sbb [rdi + 8 * rdx], rax
    inc rdx                             // both leave the carry alone
    dec ecx
    jnz 1b
    ret

// rdi = digits, r15 = how many: the last one becomes one larger -> eax = 1: the text is a power of ten now, and k one larger
LOCAL Lfloat_up
    mov eax, r15d
1:  dec eax
    js 2f
    inc byte ptr [rdi + rax]
    cmp byte ptr [rdi + rax], '9'
    jbe 3f
    mov byte ptr [rdi + rax], '0'
    jmp 1b
2:  mov byte ptr [rdi], '1'
    mov eax, 1
    ret
3:  xor eax, eax
    ret

// rdi = digits, r15 = how many, r14 = k -> r15 = 0: a point or an exponent stands in the text
LOCAL Lfloat_text
    ENTER
    push rbx
    push rdi
    mov ebx, r15d
1:  cmp byte ptr [rdi + rbx - 1], '0'   // the first one never is
    jne 2f
    dec ebx
    jmp 1b
2:  cmp r14d, -4
    jl 7f
    cmp r14d, r15d
    jge 7f
    test r14d, r14d
    js 5f
    // Digits in front of the point, zeros where there are none left
    lea r15d, [r14 + 1]
    mov esi, ebx
    cmp esi, r15d
    cmova esi, r15d
    call Lput
    mov ecx, r15d
    sub ecx, ebx
    jbe 3f
    call Lput_zeros
    jmp 9f
3:  je 9f
    mov al, '.'
    call Lput_byte
    mov rdi, [rbp - 16]
    mov eax, r15d
    add rdi, rax
    mov esi, ebx
    sub esi, eax
    call Lput
    xor r15d, r15d
    jmp 9f
5:  mov al, '0'
    call Lput_byte
    mov al, '.'
    call Lput_byte
    mov ecx, r14d
    not ecx                             // -1 has none
    test ecx, ecx
    jz 6f
    call Lput_zeros
6:  mov rdi, [rbp - 16]
    mov esi, ebx
    call Lput
    xor r15d, r15d
    jmp 9f
    // One digit, the others behind the point, the exponent with two digits at least
7:  mov al, [rdi]
    call Lput_byte
    dec ebx
    jz 8f
    mov al, '.'
    call Lput_byte
    mov rdi, [rbp - 16]
    inc rdi
    mov esi, ebx
    call Lput
8:  mov al, 'e'
    call Lput_byte
    mov al, '+'
    mov ecx, '-'
    test r14d, r14d
    cmovs eax, ecx
    call Lput_byte
    mov ebx, r14d
    neg ebx
    cmovs ebx, r14d
    cmp ebx, 10
    jae 4f
    mov al, '0'
    call Lput_byte
4:  mov edi, ebx
    call Lput_number
    xor r15d, r15d
9:  pop rdi
    pop rbx
    pop rbp
    ret

// ecx = how many, at least one
LOCAL Lput_zeros
    mov al, '0'
    call Lput_byte
    dec ecx
    jnz Lput_zeros
    ret

// ---- what the tables say --------------------------------------------------------------------------------

// edi = number of a string of block r15 -> rdi = address, rsi = bytes. A number
// the table does not have is the empty string
LOCAL Lstring
    mov eax, [r15 + INFO_STRINGS]
    mov ecx, [r15 + INFO_STRINGS + 4]
    add rax, r15
    mov edi, edi
    lea rdx, [rdi + 4]
    cmp rdx, rcx
    ja 1f
    mov esi, [rax + rdi]
    add rdx, rsi
    cmp rdx, rcx
    ja 1f
    lea rdi, [rax + rdi + 4]
    ret
1:  xor esi, esi
    ret

LOCAL Lput_string
    call Lstring
    jmp Lput

// edi = file, esi = line, edx = column: name:line:column
LOCAL Lput_place
    ENTER
    push rdx
    push rdx
    call Lput_line
    mov al, ':'
    call Lput_byte
    mov edi, [rbp - 8]
    call Lput_number
    leave
    ret

// edi = file, esi = line: name:line
LOCAL Lput_line
    ENTER
    push rsi
    push rsi
    cmp edi, [r15 + INFO_FILES]
    jae 1f
    mov eax, [r15 + INFO_FILES + 4]
    add rax, r15
    mov edi, [rax + 4 * rdi]
    call Lput_string
1:  mov al, ':'
    call Lput_byte
    mov edi, [rbp - 8]
    call Lput_number
    leave
    ret

// rbx = offset in the code of r15 -> rax = row of the line table for exactly this return address, 0 = none
LOCAL Lline_row
    ENTER
    mov eax, [r15 + INFO_LINES + 4]
    lea rdi, [r15 + rax]
    mov esi, [r15 + INFO_LINES]
    mov edx, LINE_ROW_BYTES
    mov ecx, ebx
    call rt__row_find
    test rax, rax
    jz 1f
    xor ecx, ecx
    cmp [rax], ebx
    cmovne rax, rcx
1:  pop rbp
    ret

// rbx = return address offset in r15 -> rax = row of the function before it or 0
LOCAL Lfunction_row
    ENTER
    mov eax, [r15 + INFO_FUNCTIONS + 4]
    lea rdi, [r15 + rax]
    mov esi, [r15 + INFO_FUNCTIONS]
    mov edx, FUNCTION_ROW_BYTES
    lea ecx, [rbx - 1]
    call rt__row_find
    test rax, rax
    jz 1f
    mov ecx, [rax]                      // start, size
    add ecx, [rax + 4]
    cmp ebx, ecx
    jbe 1f
    xor eax, eax
1:  pop rbp
    ret

LOCAL Lput_function
    ENTER
    call Lfunction_row
    test rax, rax
    jz 1f
    mov edi, [rax + 8]
    call Lput_string
    mov eax, 1
1:  pop rbp
    ret

// rdi = return address -> r15 = information block, rbx = offset in the code; r15 = 0: not known
LOCAL Lfind
    ENTER
    mov rbx, rdi
    call rt__image_find
    mov r15, rax
    sub rbx, rdx
    pop rbp
    ret

// ---- the parts of the message ------------------------------------------------------------------------------

// The first line
LOCAL Lput_head
    ENTER
    push rbx
    sub rsp, 8
    mov esi, [r14 + TRAP_TEXT_BYTES]
    test esi, esi
    jnz 7f
    mov eax, [r14 + TRAP_KIND]
    dec eax
    mov ecx, KIND_OTHER - 1
    cmp eax, KIND_FAULT
    cmovae eax, ecx
    // Bit zero tags a detached site. Use the extra row of texts only
    // for a named dimension, without changing the reported trap kind.
    cmp eax, KIND_SLICE - 1
    jne 1f
    mov rcx, [r14 + TRAP_SITE]
    and rcx, -2
    jz 1f
    cmp word ptr [rcx + SITE_SHAPE], 0
    je 1f
    mov eax, KIND_FAULT
1:
    lea eax, [rax + 2 * rax]
    mov ecx, [r14 + TRAP_FORMS]
    test ecx, 0xF
    jz 2f
    test ecx, 0xF0
    jnz 3f
    inc eax
    jmp 3f
2:  add eax, 2
3:  lea rbx, [rip + Lpatterns]          // eax = so many texts stand in front of the one we want
4:  test eax, eax
    jz 5f
    inc rbx
    cmp byte ptr [rbx - 1], 0
    jne 4b
    dec eax
    jmp 4b
5:  movzx eax, byte ptr [rbx]
    inc rbx
    test eax, eax
    jz 8f
    cmp eax, 2
    ja 6f
    mov rdi, [r14 + 8 * rax + TRAP_LEFT - 8]
    lea ecx, [4 * rax - 4]
    mov esi, [r14 + TRAP_FORMS]
    shr esi, cl
    and esi, 0xF
    call Lput_value
    jmp 5b
6:  call Lput_byte
    jmp 5b
7:  mov eax, TRAP_TEXT_MAX
    cmp esi, eax
    cmova esi, eax
    lea rdi, [r14 + TRAP_TEXT]
    call Lput
8:  cmp dword ptr [r14 + TRAP_KIND], KIND_MEMORY
    jne 9f
    cmp qword ptr [r14 + TRAP_RIGHT], 0
    je 10f
    PUTZ Lt_limit
    mov rdi, [r14 + TRAP_RIGHT]
    call Lput_number
    jmp 10f
9:  cmp dword ptr [r14 + TRAP_KIND], KIND_FAULT
    jne 10f
    // The highest byte does not count
    mov rax, [r14 + TRAP_LEFT]
    shr rax, 20
    and eax, 0xFFFFFFF
    cmp eax, 0xA5A5A5A
    jne 10f
    PUTZ Lt_freed
10: add rsp, 8
    pop rbx
    pop rbp
    ret

// -> r15 = information block, 0 = none knows the place, rbx = offset; rax = row of the check, 0 = none
LOCAL Lfind_site
    ENTER
    mov rdi, [r14 + TRAP_PC]
    call Lfind
    mov rax, [r14 + TRAP_SITE]
    test al, 1                          // when its image is gone, nobody may look at the row
    jz 1f
    dec rax
    mov ecx, [rax + SITE_BLOCK]
    mov r15, rax
    sub r15, rcx
1:  pop rbp
    ret

// After Lfind_site, rax = the row it gave: the place of the failure -> eax = 1, edi, esi, edx = file, line, column for
// Lput_place; eax = 0: no table knows it
LOCAL Lown_place
    test rax, rax
    jz 1f
    mov edi, [rax + SITE_FILE]
    mov esi, [rax + SITE_LINE]
    mov edx, [rax + SITE_COLUMN]
    mov eax, 1
    ret
1:  ENTER
    call Lline_row
    pop rbp
    test rax, rax
    jz 2f
    // continues

// rax = row of a line or of a context -> the same
LOCAL Lrow_place
    mov esi, [rax + 4]
    movzx edx, word ptr [rax + 8]
    movzx edi, word ptr [rax + 10]
    mov eax, 1
2:  ret

// edi = number of a file of block r15 -> eax = 1 when it belongs to the library: its name begins with std/
LOCAL Lof_library
    xor eax, eax
    cmp edi, [r15 + INFO_FILES]
    jae 1f
    mov eax, [r15 + INFO_FILES + 4]
    add rax, r15
    mov edi, [rax + 4 * rdi]
    call Lstring
    xor eax, eax
    cmp rsi, 4
    jb 1f
    cmp dword ptr [rdi], 0x2F647473
    sete al
1:  ret

// edi = number of a context of block r15 -> rax = its row, 0 = there is none
LOCAL Lcontext
    xor eax, eax
    dec edi
    cmp edi, [r15 + INFO_CONTEXTS]
    jae 1f                              // 0 as well
    mov eax, [r15 + INFO_CONTEXTS + 4]
    add rax, r15
    shl rdi, 4
    add rax, rdi
1:  ret

// rax = row of a line or 0 -> rax = row of the innermost context around it whose call stands in a file of the program, edx = context
// of that call; rax = 0: there is none
LOCAL Lauthor_within
    test rax, rax
    jnz 1f
    ret
1:  ENTER
    push rbx
    sub rsp, 8
    mov edi, [rax + LINE_CONTEXT]
2:  call Lcontext
    mov rbx, rax
    test rax, rax
    jz 3f
    movzx edi, word ptr [rbx + 10]
    call Lof_library
    mov edx, [rbx + CONTEXT_UP]
    test eax, eax
    jz 3f
    mov edi, edx
    jmp 2b
3:  mov rax, rbx
    add rsp, 8
    pop rbx
    pop rbp
    ret

// edi = context of a place in the code at r15, rbx: writes the name of the function that the place belongs to. eax = 0: nobody knows it
LOCAL Lput_owner
    test edi, edi
    jz Lput_function
    call Lcontext
    test rax, rax
    jz 1f
    mov edi, [rax + CONTEXT_NAME]
    call Lput_string
    mov eax, 1
1:  ret

// edi = context of a place in the code at r15, rbx: a line for each call that was expanded around it
LOCAL Lput_contexts
    ENTER
    push rbx
    push r14
    mov r14, rax
1:  call Lcontext
    mov r14, rax
    test rax, rax
    jz 2f
    PUTZ Lt_caller
    mov edi, [r14 + CONTEXT_UP]
    call Lput_owner
    cmp dword ptr [r14 + 4], 0
    je 3f                               // code that nobody wrote has calls without a place
    PUTZ Lt_at
    mov rax, r14
    call Lrow_place
    call Lput_place
3:  mov edi, [r14 + CONTEXT_UP]
    jmp 1b
2:  pop r14
    pop rbx
    pop rbp
    ret

// edi = context of the place that was just written: " in " and the function it stands in, nothing when nobody knows it
LOCAL Lput_inside
    ENTER
    push r12
    push rdi
    PUTZ Lt_inside
    mov edi, [rbp - 16]
    call Lput_owner
    test eax, eax
    jnz 1f
    mov r12, [rbp - 8]
1:  leave
    ret

// After Lfind_site, rax = the row it gave: a failure inside of the library is one of the call that led there. rax = row of the
// innermost call in a file of the program, edx = its context, r15, rbx = its code; rax = 0: it did not happen in the library, or
// nobody of the program called it
LOCAL Lauthor
    ENTER
    sub rsp, 16                         // number of the caller, how many there are
    call Lown_place
    test eax, eax
    jz 8f
    call Lof_library
    test eax, eax
    jz 8f
    // Calls that were expanded into this code come before the callers
    call Lline_row
    call Lauthor_within
    test rax, rax
    jnz 9f
    mov eax, [r14 + TRAP_DEPTH]
    mov ecx, TRAP_INNER
    cmp eax, ecx
    cmova eax, ecx
    mov [rsp + 4], eax
    mov dword ptr [rsp], 0
1:  mov edi, [rsp]
    cmp edi, [rsp + 4]
    jae 8f
    inc dword ptr [rsp]
    call Lcaller
    mov rdi, rax
    call Lfind
    test r15, r15
    jz 1b
    call Lline_row
    test rax, rax
    jz 1b
    mov [rsp + 8], rax
    movzx edi, word ptr [rax + 10]
    call Lof_library
    test eax, eax
    mov rax, [rsp + 8]
    mov edx, [rax + LINE_CONTEXT]
    jz 9f
    call Lauthor_within
    test rax, rax
    jnz 9f
    jmp 1b
8:  xor eax, eax
9:  leave
    ret

// Where it happened, the source text, names and values
LOCAL Lput_where
    ENTER
    sub rsp, 16
#define WHERE_ROW 0
#define WHERE_COUNT 8                   // 32 bits: operands written so far
    call Lfind_site
    test r15, r15
    jz 9f
    call Lauthor
    test rax, rax
    jz 5f
    // The line of the program first, then the one of the library
    mov [rsp + WHERE_ROW], rax
    mov [rsp + WHERE_COUNT], edx        // its context for a moment
    PUTZ Lt_place
    mov rax, [rsp + WHERE_ROW]
    call Lrow_place
    call Lput_place
    mov edi, [rsp + WHERE_COUNT]
    call Lput_inside
    PUTZ Lt_in
    call Lfind_site
    call Lown_place
    call Lput_place
    jmp 9f
5:  call Lfind_site
    mov [rsp + WHERE_ROW], rax
    test rax, rax
    jz 6f
    PUTZ Lt_place
    mov rax, [rsp + WHERE_ROW]
    call Lown_place
    call Lput_place
    // rt_fail gives the row of a check that ran somewhere else: then the code that called it is not where the check stands
    mov eax, [r15 + INFO_TRAPS + 4]
    lea rdi, [r15 + rax]
    mov esi, [r15 + INFO_TRAPS]
    mov edx, TRAP_ROW_BYTES
    mov ecx, ebx
    call rt__row_find
    test rax, rax
    jz 3f
    cmp [rax], ebx
    jne 3f
    call Lline_row
    xor edi, edi
    test rax, rax
    jz 4f
    mov edi, [rax + LINE_CONTEXT]
4:  call Lput_inside
3:  mov rax, [rsp + WHERE_ROW]
    mov edi, [rax + SITE_TEXT]
    call Lstring
    test rsi, rsi
    jz 1f
    PUTZ Lt_source
    mov rax, [rsp + WHERE_ROW]
    mov edi, [rax + SITE_TEXT]
    call Lput_string
1:  mov rax, [rsp + WHERE_ROW]
    xor ecx, ecx
    mov edi, [rax + SITE_LEFT]
    mov rsi, [r14 + TRAP_LEFT]
    mov edx, [r14 + TRAP_FORMS]
    and edx, 0xF
    call Lput_operand
    mov ecx, eax
    mov rax, [rsp + WHERE_ROW]
    mov edi, [rax + SITE_RIGHT]
    mov rsi, [r14 + TRAP_RIGHT]
    mov edx, [r14 + TRAP_FORMS]
    shr edx, 4
    and edx, 0xF
    call Lput_operand
    jmp 9f
    // Not a check: a call that failed, or an instruction no table knows
6:  call Lline_row
    test rax, rax
    jz 7f
    mov [rsp + WHERE_ROW], rax
    PUTZ Lt_place
    mov rax, [rsp + WHERE_ROW]
    call Lrow_place
    call Lput_place
    mov rax, [rsp + WHERE_ROW]
    mov edi, [rax + LINE_CONTEXT]
    call Lput_inside
    jmp 9f
7:  mov [rsp + WHERE_ROW], r12
    PUTZ Lt_in
    call Lput_function
    test eax, eax
    jnz 9f
    mov r12, [rsp + WHERE_ROW]
9:  leave
    ret

// edi = name, rsi = value, edx = form, ecx = operands so far -> eax = operands now. Without name or value there is nothing to say
LOCAL Lput_operand
    mov eax, ecx
    test edi, edi
    jz 1f
    test edx, edx
    jnz 2f
1:  ret
2:  ENTER
    push rdi
    push rsi
    push rdx
    push rcx
    lea rdi, [rip + Lt_values]
    lea rax, [rip + Lt_comma]
    test ecx, ecx
    cmovnz rdi, rax
    call Lputz
    mov edi, [rbp - 8]
    call Lput_string
    PUTZ Lt_equal
    mov rdi, [rbp - 16]
    mov esi, [rbp - 24]
    call Lput_value
    mov eax, [rbp - 32]
    inc eax
    leave
    ret

// The first expansion of a recursive call can have a different PC.
// rdi = inner PC, rax = outer PC -> outer PC if it is the same inline
// call (image, owner, file, line and column), 0 otherwise.
LOCAL Linline_repeat
    ENTER
    sub rsp, 48
    mov [rsp], rdi
    mov [rsp + 8], rax
    mov rdi, rax
    call Lfind
    test r15, r15
    jz 1f
    call Lline_row
    test rax, rax
    jz 1f
    mov rcx, [rax + 4]
    test ecx, ecx
    jz 1f
    mov [rsp + 16], r15
    mov [rsp + 24], rcx
    mov edi, [rax + LINE_CONTEXT]
    call Lcontext
    test rax, rax
    jz 1f
    mov ecx, [rax + CONTEXT_NAME]
    mov [rsp + 32], ecx
    mov rdi, [rsp]
    call Lfind
    cmp r15, [rsp + 16]
    jne 1f
    call Lline_row
    test rax, rax
    jz 1f
    cmp dword ptr [rax + LINE_CONTEXT], 0
    jne 1f                              // don't skip an intervening inline caller
    mov rcx, [rax + 4]
    cmp rcx, [rsp + 24]
    jne 1f
    call Lfunction_row
    test rax, rax
    jz 1f
    mov ecx, [rax + 8]
    cmp ecx, [rsp + 32]
    jne 1f
    mov rax, [rsp + 8]
    leave
    ret
1:  xor eax, eax
    leave
    ret

// The callers. Equal ones that follow each other are one line with their number
#define CALLERS_AT 0                    // 32 bits each: number of the caller
#define CALLERS_ALL 4
#define CALLERS_SAME 8                  // equal ones
#define CALLERS_ADDRESS 16
#define CALLERS_ROW 24
LOCAL Lput_callers
    ENTER
    sub rsp, 32
    // Calls that were expanded around the place of the failure
    call Lfind_site
    test r15, r15
    jz 8f
    call Lline_row
    test rax, rax
    jz 8f
    mov edi, [rax + LINE_CONTEXT]
    call Lput_contexts
8:  mov eax, [r14 + TRAP_DEPTH]
    mov [rsp + CALLERS_ALL], eax
    mov dword ptr [rsp + CALLERS_AT], 0
1:  mov ecx, [rsp + CALLERS_AT]
    mov eax, [rsp + CALLERS_ALL]
    cmp ecx, eax
    jae 9f
    // Between the inner and the outer ones there is a gap
    cmp ecx, TRAP_INNER
    jne 2f
    sub eax, TRAP_INNER + TRAP_OUTER
    jle 2f
    add [rsp + CALLERS_AT], eax
    mov [rsp + CALLERS_SAME], eax
    PUTZ Lt_and
    mov edi, [rsp + CALLERS_SAME]
    call Lput_number
    lea rdi, [rip + Lt_more]
    lea rax, [rip + Lt_one_more]
    cmp dword ptr [rsp + CALLERS_SAME], 1
    cmove rdi, rax
    call Lputz
2:  mov edi, [rsp + CALLERS_AT]
    call Lcaller
    mov [rsp + CALLERS_ADDRESS], rax
    mov dword ptr [rsp + CALLERS_SAME], 1
3:  mov edi, [rsp + CALLERS_AT]
    add edi, [rsp + CALLERS_SAME]
    mov eax, [rsp + CALLERS_ALL]
    cmp edi, eax
    jae 4f
    cmp edi, TRAP_INNER
    jne 5f
    cmp eax, TRAP_INNER + TRAP_OUTER
    ja 4f                               // the gap begins here
5:  call Lcaller
    mov rdi, [rsp + CALLERS_ADDRESS]
    cmp rax, rdi
    je 12f
    call Linline_repeat
    test rax, rax
    jz 4f
    mov [rsp + CALLERS_ADDRESS], rax
    inc dword ptr [rsp + CALLERS_SAME]
    jmp 4f
12: inc dword ptr [rsp + CALLERS_SAME]
    jmp 3b
4:  mov eax, [rsp + CALLERS_SAME]
    add [rsp + CALLERS_AT], eax
    PUTZ Lt_caller
    mov rdi, [rsp + CALLERS_ADDRESS]
    call Lfind
    mov qword ptr [rsp + CALLERS_ROW], 0
    test r15, r15
    jz 6f
    call Lline_row
    mov [rsp + CALLERS_ROW], rax
    xor edi, edi
    test rax, rax
    jz 10f
    mov edi, [rax + LINE_CONTEXT]
10: call Lput_owner
    test eax, eax
    jz 6f
    mov rax, [rsp + CALLERS_ROW]
    test rax, rax
    jz 7f
    cmp dword ptr [rax + 4], 0
    je 7f
    PUTZ Lt_at
    mov rax, [rsp + CALLERS_ROW]
    call Lrow_place
    call Lput_place
    jmp 7f
6:  mov rdi, [rsp + CALLERS_ADDRESS]
    call Lput_address
7:  cmp dword ptr [rsp + CALLERS_SAME], 1
    je 11f
    PUTZ Lt_times_open
    mov edi, [rsp + CALLERS_SAME]
    call Lput_number
    PUTZ Lt_times
11: mov rax, [rsp + CALLERS_ROW]
    test rax, rax
    jz 1b
    mov edi, [rax + LINE_CONTEXT]
    call Lput_contexts
    jmp 1b
9:  leave
    ret

// edi = number of a caller -> rax = its return address
LOCAL Lcaller
    lea eax, [rdi - TRAP_INNER]
    and eax, TRAP_OUTER - 1
    add eax, TRAP_INNER
    cmp edi, TRAP_INNER
    cmovb eax, edi
    mov rax, [r14 + 8 * rax + TRAP_CALLERS]
    ret

// ---- for all files ----------------------------------------------------------------------------------------

// rdi = signed number, rsi = room for 20 bytes -> rax = address of its text, rdx = bytes. The lowest number
// has no positive counterpart, so the digits are made from the unsigned size of the number
INNER rt__digits
    lea r8, [rsi + 20]
    mov r9, r8
    mov rax, rdi
    neg rax
    cmovs rax, rdi
    mov ecx, 10
1:  xor edx, edx
    div rcx
    add edx, '0'
    dec r9
    mov [r9], dl
    test rax, rax
    jnz 1b
    test rdi, rdi
    jns 2f
    dec r9
    mov byte ptr [r9], '-'
2:  mov rax, r9
    mov rdx, r8
    sub rdx, r9
    ret

// rdi = number, rsi = room for 16 bytes -> rax = that address, rdx = 16: sixteen hexadecimal digits
INNER rt__hex
    xor ecx, ecx
1:  rol rdi, 4
    mov eax, edi
    and eax, 15
    lea edx, [rax + 'a' - 10]
    add eax, '0'
    cmp eax, '9'
    cmova eax, edx
    mov [rsi + rcx], al
    inc ecx
    cmp ecx, 16
    jb 1b
    mov rax, rsi
    mov edx, 16
    ret

// rdi = text, rsi = its bytes, rdx = room -> rax = bytes that fit without a cut character
INNER rt__text_cut
    cmp rsi, rdx
    ja 1f
    mov rax, rsi
    ret
1:  movzx ecx, byte ptr [rdi + rdx]     // the first byte that is left out: does a character begin there?
    and ecx, 0xC0
    cmp ecx, 0x80
    je 2f
    mov rax, rdx
    ret
2:  mov rsi, rdx
    jmp rt__text_whole

// rdi = text, rsi = its bytes -> rax = bytes without the beginning of a character at the end
INNER rt__text_whole
    mov rax, rsi
1:  test rax, rax
    jz 3f
    dec rax
    movzx ecx, byte ptr [rdi + rax]
    mov edx, ecx
    and edx, 0xC0
    cmp edx, 0x80
    je 1b                               // looks for the byte the last character begins with
    xor ecx, 0xFF
    bsr edx, ecx                        // not lzcnt: the message for old processors comes here as well
    mov ecx, -1
    cmovz edx, ecx
    mov ecx, 7
    sub ecx, edx                        // ones at the top: 0 = one byte, else the bytes it has
    mov edx, 1
    cmp ecx, edx
    cmovb ecx, edx
    add rcx, rax
    cmp rcx, rsi
    cmovbe rax, rsi
    ret
3:  mov rax, rsi
    ret
