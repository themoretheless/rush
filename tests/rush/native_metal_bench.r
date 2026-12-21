// Return nanoseconds per verified GPU dispatch. Precompile and warm the
// same pipeline for both modes. Pass any argument to overlap two batches.
fn bench_metal(async_pair: int) -> int {
    let d = io_mtl_open()
    if d <= 0 { return -1 }
    let p = io_mtl_compile(d, "kernel void bump(device long *xs [[buffer(0)]], uint i [[thread_position_in_grid]]) { xs[i] += 3; }", "bump")
    let n = 65536
    let loops = 128
    let a = io_mtl_buffer(d, n * 8)
    let b = io_mtl_buffer(d, n * 8)
    if p <= 0 || a <= 0 || b <= 0 { return -2 }
    mut x = io_mtl_view_i64(a)
    mut y = io_mtl_view_i64(b)
    mut aa = i64_buf(1)
    mut bb = i64_buf(1)
    aa[0] = a
    bb[0] = b
    for i in irange(0, n) { x[i] = i; y[i] = i + 7 }
    if io_mtl_run(p, aa, n, 1, 1, 256) != 0 || io_mtl_run(p, bb, n, 1, 1, 256) != 0 { return -3 }
    let start = clock_ns()
    for i in irange(0, loops) {
        if async_pair != 0 {
            let f = io_mtl_dispatch_async(p, aa, n, 1, 1, 256)
            let g = io_mtl_dispatch_async(p, bb, n, 1, 1, 256)
            if f <= 0 || g <= 0 || io_mtl_wait(f) != 0 || io_mtl_wait(g) != 0 { return -4 }
        } else {
            if io_mtl_run(p, aa, n, 1, 1, 256) != 0 || io_mtl_run(p, bb, n, 1, 1, 256) != 0 { return -5 }
        }
    }
    let elapsed = clock_ns() - start
    for i in irange(0, n) {
        let expected = i + 3 * (loops + 1)
        if x[i] != expected || y[i] != expected + 7 { return -6 }
    }
    io_mtl_close(a)
    io_mtl_close(b)
    io_mtl_close(p)
    io_mtl_close(d)
    return elapsed / (2 * loops)
}
bench_metal(io_argc())
