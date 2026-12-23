// The routines behind compiler/self/host2.rush on x86-64: tools/host_arm64.S for a compiler that runs on Windows. A buffer is
// { address of the elements, length }. The convention and the macros are those of runtime/x64/rt.inc.
//
// Functions of C that the compiler calls by their name stand at the end, made of routines of the runtime: rt_symbol finds
// them in the same table.
#include "../runtime/x64/rt.inc"

// rt_ext_0101(buffer, v { address, number of elements }): exchanges them with what the buffer shows
FUNC rt_ext_0101
    mov rcx, [rsi]
    mov rax, [rcx]
    mov rdx, [rcx + 8]
    xchg rax, [rdi]
    xchg rdx, [rdi + 8]
    mov [rcx], rax
    mov [rcx + 8], rdx
    ret

// rt_ext_0002(v { address, 8 arguments, 3 results }) -> the first result
FUNC rt_ext_0002
    ENTER
    push rbx
    sub rsp, 16 + 8
    mov rbx, [rdi]
    mov rax, [rbx + 56]
    mov rcx, [rbx + 64]
    mov [rsp], rax
    mov [rsp + 8], rcx
    mov rdi, [rbx + 8]
    mov rsi, [rbx + 16]
    mov rdx, [rbx + 24]
    mov rcx, [rbx + 32]
    mov r8, [rbx + 40]
    mov r9, [rbx + 48]
    call [rbx]
    mov [rbx + 72], rax
    mov [rbx + 80], rdx
    vmovq [rbx + 88], xmm0
    mov rbx, [rbp - 8]
    leave
    ret

// rt_ext_0003(name) -> address of a C function, 0 = there is none: all that this program has stand in the table of rt_symbol,
// where the compiler has looked already
FUNC rt_ext_0003
    xor eax, eax
    ret

// rt_ext_0004(v { to, from, bytes })
FUNC rt_ext_0004
    mov rcx, [rdi]
    mov rdi, [rcx]
    mov rsi, [rcx + 8]
    mov rdx, [rcx + 16]
    jmp memmove

// ---- floating point --------------------------------------------------------------------------------------------------------

// One operation on numbers given as bits, see host_float in compiler/host1.r. The results are those of the machine code that
// the compiler makes, on every machine.
// rt_ext_0005(v { operation, a, b, c, address }) -> bits of the result, an integer or the outcome of a comparison
FUNC rt_ext_0005
    mov r8, [rdi]
    mov r9, [r8]
    mov rax, [r8 + 8]
    vmovq xmm0, rax
    vmovq xmm1, [r8 + 16]
    vmovq xmm2, [r8 + 24]
    vxorps xmm3, xmm3, xmm3
    cmp r9, 54
    ja Lno_operation
    lea rcx, [rip + Loperations]
    jmp [rcx + 8 * r9]

.macro BINARY number, name
Lop\number:
    \name\()ss xmm0, xmm0, xmm1
    jmp Lresult32
.endm
.macro BINARY64 number, name
Lop\number:
    \name\()sd xmm0, xmm0, xmm1
    jmp Lresult64
.endm
    BINARY 0, vadd
    BINARY64 1, vadd
    BINARY 2, vsub
    BINARY64 3, vsub
    BINARY 4, vmul
    BINARY64 5, vmul
    BINARY 6, vdiv
    BINARY64 7, vdiv

// The smaller and the larger number: a number wins over what is none, -0 is less than 0
.macro CHOICE number, name, zeros, kind, result
Lop\number:
    vucomis\kind xmm0, xmm1
    jp 1f
    je 2f
    \name\()s\kind xmm0, xmm0, xmm1
    jmp \result
1:  vucomis\kind xmm1, xmm1
    jp \result                          // b is no number: a
    vmovaps xmm0, xmm1
    jmp \result
2:  \zeros xmm0, xmm0, xmm1
    jmp \result
.endm
    CHOICE 8, vmin, vorps, s, Lresult32
    CHOICE 9, vmin, vorps, d, Lresult64
    CHOICE 10, vmax, vandps, s, Lresult32
    CHOICE 11, vmax, vandps, d, Lresult64

Lop12:
    btc eax, 31
    ret
Lop13:
    btc rax, 63
    ret
Lop14:
    btr eax, 31
    ret
Lop15:
    btr rax, 63
    ret
Lop16:
    vsqrtss xmm0, xmm0, xmm0
    jmp Lresult32
Lop17:
    vsqrtsd xmm0, xmm0, xmm0
    jmp Lresult64

.macro ROUND number, how
Lop\number:
    vroundss xmm0, xmm0, xmm0, \how
    jmp Lresult32
.endm
.macro ROUND64 number, how
Lop\number:
    vroundsd xmm0, xmm0, xmm0, \how
    jmp Lresult64
.endm
    ROUND 18, 9                         // down
    ROUND64 19, 9
    ROUND 20, 10                        // up
    ROUND64 21, 10
    ROUND 22, 11                        // to zero
    ROUND64 23, 11
    ROUND 24, 8                         // to the nearest, halves to even
    ROUND64 25, 8

.macro TERNARY number, name, kind, result
Lop\number:
    \name\kind xmm0, xmm1, xmm2
    jmp \result
.endm
    TERNARY 26, vfmadd213s, s, Lresult32 // a * b + c
    TERNARY 27, vfmadd213s, d, Lresult64
    TERNARY 28, vfmsub213s, s, Lresult32 // a * b - c
    TERNARY 29, vfmsub213s, d, Lresult64
    TERNARY 30, vfnmadd213s, s, Lresult32 // c - a * b
    TERNARY 31, vfnmadd213s, d, Lresult64

Lop32:
    vcvtsi2ss xmm0, xmm3, eax
    jmp Lresult32
Lop33:
    vcvtsi2sd xmm0, xmm3, eax
    jmp Lresult64
Lop36:
    mov eax, eax
Lop34:
    vcvtsi2ss xmm0, xmm3, rax
    jmp Lresult32
Lop37:
    mov eax, eax
Lop35:
    vcvtsi2sd xmm0, xmm3, rax
    jmp Lresult64
// Numbers of 64 bits without a sign: a large one is halved first, the bit that falls out still counts for rounding
.macro UNSIGNED number, kind, result
Lop\number:
    test rax, rax
    js 1f
    vcvtsi2s\kind xmm0, xmm3, rax
    jmp \result
1:  mov ecx, eax
    and ecx, 1
    shr rax, 1
    or rax, rcx
    vcvtsi2s\kind xmm0, xmm3, rax
    vadds\kind xmm0, xmm0, xmm0
    jmp \result
.endm
    UNSIGNED 38, s, Lresult32
    UNSIGNED 39, d, Lresult64

// To integers: what does not fit becomes the nearest number that does, what is no number becomes 0
Lop40:
    vcvtss2sd xmm0, xmm0, xmm0
Lop41:
    vucomisd xmm0, xmm0
    jp Lno_operation
    vminsd xmm0, xmm0, [rip + Lmost_i32]
    vmaxsd xmm0, xmm0, [rip + Lleast_i32]
    vcvttsd2si eax, xmm0
    ret
Lop42:
    vcvtss2sd xmm0, xmm0, xmm0
Lop43:
    vucomisd xmm0, xmm0
    jp Lno_operation
    vcvttsd2si rax, xmm0
    vucomisd xmm0, [rip + Ltwo_63]
    jb 1f
    mov rax, 0x7FFFFFFFFFFFFFFF
1:  ret
Lop44:
    vcvtss2sd xmm0, xmm0, xmm0
Lop45:
    vmaxsd xmm0, xmm0, xmm3             // the second operand when one is no number
    vminsd xmm0, xmm0, [rip + Lmost_u32]
    vcvttsd2si rax, xmm0
    ret
Lop46:
    vcvtss2sd xmm0, xmm0, xmm0
Lop47:
    vmaxsd xmm0, xmm0, xmm3
    vucomisd xmm0, [rip + Ltwo_63]
    jae 1f
    vcvttsd2si rax, xmm0
    ret
1:  mov rax, -1
    vucomisd xmm0, [rip + Ltwo_64]
    jae 2f
    vsubsd xmm0, xmm0, [rip + Ltwo_63]
    vcvttsd2si rax, xmm0
    btc rax, 63
2:  ret

Lop48:
    vcvtss2sd xmm0, xmm0, xmm0
    jmp Lresult64
Lop49:
    vcvtsd2ss xmm0, xmm0, xmm0
    jmp Lresult32
Lop52:
    vcvtph2ps xmm0, xmm0
    jmp Lresult32
Lop53:
    vcvtps2ph xmm0, xmm0, 0
    vmovd eax, xmm0
    movzx eax, ax
    ret

// 0 = equal, 1 = less, 2 = greater, 3 = not ordered
Lop50:
    vucomiss xmm0, xmm1
    jmp 1f
Lop51:
    vucomisd xmm0, xmm1
1:  mov eax, 3
    jp 2f
    mov eax, 0
    je 2f
    mov eax, 1
    jb 2f
    mov eax, 2
2:  ret

// A function of one or two numbers
Lop54:
    ENTER
    call [r8 + 32]
    vmovq rax, xmm0
    pop rbp
    ret

Lresult32:
    vmovd eax, xmm0
    ret
Lresult64:
    vmovq rax, xmm0
    ret
Lno_operation:
    xor eax, eax
    ret

.section .rodata, "a", @progbits
.balign 8
Lmost_i32:
    .double 2147483647.0
Lleast_i32:
    .double -2147483648.0
Lmost_u32:
    .double 4294967295.0
Ltwo_63:
    .double 9223372036854775808.0
Ltwo_64:
    .double 18446744073709551616.0

.section .data.operations, "aw", @progbits
.balign 8
Loperations:
    .irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27
    .quad Lop\i
    .endr
    .irp i, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54
    .quad Lop\i
    .endr

// ---- functions of C --------------------------------------------------------------------------------------------------------
// Results are 0 or -1, as there; why something failed is not told

#define HOW_FOLDER (1 + 64)             // rt_any_open: read, directory

// rdi = C string with a path -> rax = descriptor of the folder it stands in or minus an error, rsi = its last part, rdx = bytes of that
INNER rt__host_place
    ENTER_5
    mov rbx, rdi
    xor eax, eax                        // bytes, and bytes in front of the last part
    xor r12d, r12d
1:  mov cl, [rbx + rax]
    test cl, cl
    jz 3f
    inc rax
    cmp cl, '/'
    je 2f
    cmp cl, 92
    jne 1b
2:  mov r12, rax
    jmp 1b
3:  mov r13, rax
    sub r13, r12
    mov rdi, rbx
    mov rsi, r12
    test r12, r12
    jnz 4f
    lea rdi, [rip + Lhere]
    mov esi, 1
4:  mov edx, HOW_FOLDER
    xor ecx, ecx
    call rt_any_open
    lea rsi, [rbx + r12]
    mov rdx, r13
    LEAVE_5
    ret

.section .rodata, "a", @progbits
Lhere:
    .ascii "."

// rdi = descriptor, rsi = result of a routine of the runtime: closes it -> rax = 0 or -1
INNER rt__host_done
    ENTER
    push rsi
    sub rsp, 8
    call rt_fd_close
    mov rax, [rbp - 8]
    sar rax, 63
    leave
    ret

FUNC mkdir
    ENTER_5
    call rt__host_place
    test rax, rax
    js 1f
    mov rbx, rax
    mov rdi, rax
    mov ecx, 0755
    call rt_name_make
    mov rdi, rbx
    mov rsi, rax
    call rt__host_done
    jmp 2f
1:  mov rax, -1
2:  LEAVE_5
    ret

FUNC unlink
    ENTER_5
    call rt__host_place
    test rax, rax
    js 1f
    mov rbx, rax
    mov rdi, rax
    xor ecx, ecx
    call rt_name_remove
    mov rdi, rbx
    mov rsi, rax
    call rt__host_done
    jmp 2f
1:  mov rax, -1
2:  LEAVE_5
    ret

// rename(from, to): what had the new name is replaced in one step
FUNC rename
    ENTER_5 16
    mov r15, rsi
    call rt__host_place
    test rax, rax
    js 1f
    mov rbx, rax
    mov r12, rsi
    mov r13, rdx
    mov rdi, r15
    call rt__host_place
    test rax, rax
    js 2f
    mov r14, rax
    mov rdi, rbx
    mov r8, rsi
    mov r9, rdx
    mov rsi, r12
    mov rdx, r13
    mov rcx, rax
    mov qword ptr [rsp], 0
    call rt_name_rename
    mov rdi, r14
    mov rsi, rax
    call rt__host_done
2:  mov rdi, rbx
    mov rsi, rax
    call rt__host_done
    jmp 3f
1:  mov rax, -1
3:  LEAVE_5 16
    ret

FUNC getpid
    jmp rt_proc_id

// Files of Windows have no owner that the runtime would tell: INFO_OWNER is 0 as well
FUNC geteuid
    xor eax, eax
    ret

FUNC _exit
    jmp rt_proc_exit

SYMBOL_ROW memset                       // runtime/x64/copy.S has it under this name
