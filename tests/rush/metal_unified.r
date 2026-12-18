// Pure-Rush Apple Silicon Unified Memory (CPU <-> Metal GPU) zero-copy + async overlap test
let dev = io_mtl_open()
let src1 = "kernel void k(device long *a [[buffer(0)]], device long *b [[buffer(1)]], uint id [[thread_position_in_grid]]) { b[id] = a[id] * 3 + 7; }"
let pipe1 = io_mtl_compile(dev, src1, "k")

let n = 64
let ba = io_mtl_buffer(dev, n * 8)
let bb = io_mtl_buffer(dev, n * 8)
mut a = io_mtl_view_i64(ba)
mut b = io_mtl_view_i64(bb)

mut i = 0
while i < n { a[i] = i; i += 1 }
mut bind = i64_buf(2)
bind[0] = ba; bind[1] = bb
let rc1 = io_mtl_run(pipe1, bind, n, 1, 1, n)

mut sum1 = 0
i = 0
while i < n { sum1 += b[i]; i += 1 }

// Async double-buffer overlap
let ba1 = io_mtl_buffer(dev, n * 8)
let bb1 = io_mtl_buffer(dev, n * 8)
mut a1 = io_mtl_view_i64(ba1)
mut b1 = io_mtl_view_i64(bb1)
let f0 = io_mtl_dispatch_async(pipe1, bind, n, 1, 1, n)
i = 0
while i < n { a1[i] = i + 10; i += 1 }
mut bind1 = i64_buf(2)
bind1[0] = ba1; bind1[1] = bb1
let f1 = io_mtl_dispatch_async(pipe1, bind1, n, 1, 1, n)
let w0 = io_mtl_wait(f0)
let w1 = io_mtl_wait(f1)

mut sum2 = 0
i = 0
while i < n { sum2 += b[i] + b1[i]; i += 1 }

io_mtl_close(bb1); io_mtl_close(ba1)
io_mtl_close(bb); io_mtl_close(ba)
io_mtl_close(pipe1); io_mtl_close(dev)

// sum1 == 6496, sum2 == 6496 + (6496 + 30*64) == 14912
if rc1 == 0 && w0 == 0 && w1 == 0 && sum1 == 6496 && sum2 == 14912 { 1337 } else { 0 }
