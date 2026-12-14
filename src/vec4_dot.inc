// Inline vec4 dot for ARM64 clients. x0 and x1 each point to four f64.
// Returns d0. Clobbers v0-v3, preserves flags and general registers.
    ldp q0, q1, [x0]
    ldp q2, q3, [x1]
    fmul v0.2d, v0.2d, v2.2d
    fmla v0.2d, v1.2d, v3.2d
    faddp d0, v0.2d
