// x = rdi, y = rsi, n = rdx, scalar bits or lane pointer = rcx.
// These entry points replace O_FMA. Keep one rounding in both loops.
.macro AXPY name, t, bytes, width, load, src
FUNC \name
    test rdx, rdx
    jle 9f
    \load xmm1, \src
    vbroadcasts\t ymm1, xmm1
    cmp rdx, \width
    jb 2f
1:  vmovup\t ymm0, [rdi]
    vfmadd213p\t ymm0, ymm1, [rsi]
    vmovup\t [rsi], ymm0
    add rdi, 32
    add rsi, 32
    sub rdx, \width
    cmp rdx, \width
    jae 1b
2:  test rdx, rdx
    jz 4f
3:  vmovs\t xmm0, [rdi]
    vfmadd213s\t xmm0, xmm1, [rsi]
    vmovs\t [rsi], xmm0
    add rdi, \bytes
    add rsi, \bytes
    dec rdx
    jnz 3b
4:  vzeroupper
9:  ret
.endm
AXPY rt_axpy_f32, s, 4, 8, vmovd, ecx
AXPY rt_axpy_f64, d, 8, 4, vmovq, rcx

// rt_scale_f32(x=rdi, out=rsi, n=rdx, a_bits=rcx)
FUNC rt_scale_f32
    movd xmm1, ecx
    test rdx, rdx
    jle 9f
1:  movss xmm0, [rdi]
    mulss xmm0, xmm1
    movss [rsi], xmm0
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 1b
9:  ret

// rt_scale_f64(x=rdi, out=rsi, n=rdx, a_bits=rcx)
FUNC rt_scale_f64
    movq xmm1, rcx
    test rdx, rdx
    jle 9f
1:  movsd xmm0, [rdi]
    mulsd xmm0, xmm1
    movsd [rsi], xmm0
    add rdi, 8
    add rsi, 8
    dec rdx
    jnz 1b
9:  ret

// Lane i holds the sum for indices congruent to i modulo 32.
// A vector never straddles the wrap. Preserve any incoming partial sums.
.macro DOT_LANES name, t, bytes, width
FUNC \name
    xor r8d, r8d
    cmp rdx, \width
    jl 2f
1:  mov r9d, r8d
    and r9d, 31
    vmovup\t ymm0, [rdi + r8 * \bytes]
    vmovup\t ymm1, [rsi + r8 * \bytes]
    vfmadd213p\t ymm0, ymm1, [rcx + r9 * \bytes]
    vmovup\t [rcx + r9 * \bytes], ymm0
    add r8, \width
    sub rdx, \width
    cmp rdx, \width
    jge 1b
2:  test rdx, rdx
    jle 4f
3:  mov r9d, r8d
    and r9d, 31
    vmovs\t xmm0, [rdi + r8 * \bytes]
    vmovs\t xmm1, [rsi + r8 * \bytes]
    vfmadd213s\t xmm0, xmm1, [rcx + r9 * \bytes]
    vmovs\t [rcx + r9 * \bytes], xmm0
    inc r8
    dec rdx
    jnz 3b
4:  vzeroupper
    ret
.endm
DOT_LANES rt_dot_add_f32_lanes, s, 4, 8
DOT_LANES rt_dot_add_f64_lanes, d, 8, 4
