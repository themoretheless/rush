// A nonuniform grid exercises both SIMD blocks and the last byte.
// Check modulo-256 results outside the timed region after 256 sends.
fn bytes_bench(mode: int) -> int {
    let d = io_mtl_open()
    if d <= 0 { return -1 }
    let p = io_mtl_compile(d, "kernel void bump(device uchar *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] += 1; }", "bump")
    let n = 65537
    let a = io_mtl_buffer(d, n)
    let b = io_mtl_buffer(d, n)
    if p <= 0 || a <= 0 || b <= 0 { return -1 }
    mut x = io_mtl_view_u8(a)
    mut y = io_mtl_view_u8(b)
    mut aa = i64_buf(1)
    mut bb = i64_buf(1)
    aa[0] = a; bb[0] = b
    for i in irange(0, n) { x[i] = i & 255; y[i] = (i + 7) & 255 }
    if io_mtl_run(p, aa, n, 1, 1, 256) != 0 || io_mtl_run(p, bb, n, 1, 1, 256) != 0 { return -2 }
    let start = clock_ns()
    let loops = 128
    for i in irange(0, loops) {
        if mode != 0 {
            let f = io_mtl_dispatch_async(p, aa, n, 1, 1, 256)
            let g = io_mtl_dispatch_async(p, bb, n, 1, 1, 256)
            if f <= 0 || g <= 0 || io_mtl_wait(f) != 0 || io_mtl_wait(g) != 0 { return -3 }
        } else {
            if io_mtl_run(p, aa, n, 1, 1, 256) != 0 || io_mtl_run(p, bb, n, 1, 1, 256) != 0 { return -4 }
        }
    }
    let elapsed = clock_ns() - start
    for i in irange(0, n) {
        if x[i] != ((i + loops + 1) & 255) || y[i] != ((i + 7 + loops + 1) & 255) { return -5 }
    }
    io_mtl_close(d)
    return elapsed / (2 * loops)
}
bytes_bench(io_argc())
