// rt_axpy_f32(x=rdi, y=rsi, n=rdx, a_bits=rcx)
FUNC rt_axpy_f32
    movd xmm1, ecx
    test rdx, rdx
    jle 9f
1:  movss xmm0, [rdi]
    mulss xmm0, xmm1
    addss xmm0, [rsi]
    movss [rsi], xmm0
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 1b
9:  ret

// rt_axpy_f64(x=rdi, y=rsi, n=rdx, a_bits=rcx)
FUNC rt_axpy_f64
    movq xmm1, rcx
    test rdx, rdx
    jle 9f
1:  movsd xmm0, [rdi]
    mulsd xmm0, xmm1
    addsd xmm0, [rsi]
    movsd [rsi], xmm0
    add rdi, 8
    add rsi, 8
    dec rdx
    jnz 1b
9:  ret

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

// rt_dot_add_f32_lanes(x=rdi, y=rsi, n=rdx, lanes=rcx)
FUNC rt_dot_add_f32_lanes
    xor r8d, r8d
    cmp r8, rdx
    jge 9f
1:  mov r9, r8
    and r9d, 31
    movss xmm0, [rdi + r8 * 4]
    mulss xmm0, [rsi + r8 * 4]
    addss xmm0, [rcx + r9 * 4]
    movss [rcx + r9 * 4], xmm0
    inc r8
    cmp r8, rdx
    jl 1b
9:  ret

// rt_dot_add_f64_lanes(x=rdi, y=rsi, n=rdx, lanes=rcx)
FUNC rt_dot_add_f64_lanes
    xor r8d, r8d
    cmp r8, rdx
    jge 9f
1:  mov r9, r8
    and r9d, 31
    movsd xmm0, [rdi + r8 * 8]
    mulsd xmm0, [rsi + r8 * 8]
    addsd xmm0, [rcx + r9 * 8]
    movsd [rcx + r9 * 8], xmm0
    inc r8
    cmp r8, rdx
    jl 1b
9:  ret
