// Metal resources are local to this execution. Check generation reuse,
// byte staging, async lifetime, full precision and shutdown drainage.
fn check_native_metal() -> int {
  if io_mtl_close(0) != -22 || io_mtl_wait(-1) != -22 || len(io_mtl_name(42)) != 0 { return 1 }
  if len(io_mtl_view_u8(0)) != 0 || len(io_mtl_view_f64(-1)) != 0 { return 33 }
  mut empty = io_mtl_view_i64(0)
  mut adjacent = i64_buf(1)
  adjacent[0] = 1337
  empty[0] = 1
  if len(empty) != 0 || empty[0] != 0 || adjacent[0] != 1337 { return 38 }
  let d = io_mtl_open()
  if d <= 0 { return 77 }
  if io_mtl_buffer(d, 0) != -22 || io_mtl_buffer(d, -1) != -22 { return 2 }
  if io_mtl_buffer(d, 268435457) != -22 { return 18 }
  let a = io_mtl_buffer(d, 17)
  mut f = io_mtl_view_f64(a)
  if len(f) != 2 { return 3 }
  f[0] = 3.25
  let v = io_mtl_view_i64(a)
  if v[0] != io_bits(3.25) { return 4 }
  if len(io_mtl_view_u8(a)) != 0 { return 34 }
  // More calls than the ARM descriptor pool holds. Repeated requests
  // must share the original descriptor and preserve its backing pages.
  for i in irange(0,65537) {
    let same = io_mtl_view_i64(a)
    if len(same) != 2 || same[0] != v[0] { return 35 }
  }
  if io_mtl_close(a) != 0 { return 5 }
  let b = io_mtl_buffer(d, 17)
  if a == b || io_mtl_info(a, 0) != -22 || f[0] != 3.25 { return 6 }
  if len(io_mtl_view_i64(a)) != 0 { return 36 }
  let p = io_mtl_compile(d, "kernel void inc(device uchar *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] += 1; }", "inc")
  if p <= 0 { return 7 }
  mut bytes = io_mtl_view_u8(b)
  if len(bytes) != 17 { return 8 }
  for i in irange(0,17) { bytes[i] = i + 10 }
  mut ids = i64_buf(1)
  ids[0] = b
  if io_mtl_run(p, ids, 1, -1, 1, 1) != -22 || io_mtl_run(p, ids, 2147483647, 2, 1, 1) != -22 { return 9 }
  let ticket = io_mtl_dispatch_async(p, ids, 17, 1, 1, 8)
  if ticket <= 0 || io_mtl_close(b) != -22 || io_mtl_run(p, ids, 17, 1, 1, 8) != -22 { return 10 }
  if len(io_mtl_view_u8(b)) != 0 { return 37 }
  mut host = u8_buf(18)
  if io_mtl_upload(b, 0, host, 0, 1) != -22 || io_mtl_read(b, 0, host, 0, 1) != -22 { return 11 }
  if io_mtl_wait(ticket) != 0 || io_mtl_wait(ticket) != -22 { return 12 }
  for i in irange(0,17) { if bytes[i] != i + 11 { return 13 } }
  if io_mtl_read(b, 0, host, 1, 17) != 17 || host[17] != 27 { return 14 }
  host[0] = 87
  if io_mtl_upload(b, 1, host, 0, 1) != 1 || bytes[1] != 87 { return 15 }
  let second = io_mtl_dispatch_async(p, ids, 17, 1, 1, 8)
  if second <= 0 || io_mtl_close(d) != 0 || io_mtl_wait(second) != -22 || bytes[1] != 88 { return 16 }
  let snapshot = check_snapshot()
  if snapshot != 1337 { return snapshot }
  let full = check_full_table()
  if full != 1337 { return full }
  // Leave a live fence behind. Execution teardown must wait before unmapping.
  let dev = io_mtl_open()
  let pipe = io_mtl_compile(dev, "kernel void fill(device uint *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] = i; }", "fill")
  ids[0] = io_mtl_buffer(dev, 4096)
  if io_mtl_dispatch_async(pipe, ids, 1024, 1, 1, 64) <= 0 { return 17 }
  return 1337
}

// Release asynchronously retained objects only after command completion.
// Mutating the caller's binding list cannot redirect a pending command.
fn check_snapshot() -> int {
  let d = io_mtl_open()
  let p = io_mtl_compile(d, "kernel void twice(device const uchar *a [[buffer(0)]], device const uchar *b [[buffer(1)]], device uchar *out [[buffer(2)]], uint i [[thread_position_in_grid]]) { out[i] = a[i] + b[i]; }", "twice")
  let a = io_mtl_buffer(d, 19)
  let b = io_mtl_buffer(d, 19)
  mut src = io_mtl_view_u8(a)
  mut dst = io_mtl_view_u8(b)
  mut ids = i64_buf(3)
  ids[0] = a; ids[1] = a; ids[2] = b
  for i in irange(0,19) { src[i] = i + 131 }
  let f = io_mtl_dispatch_async(p, ids, 19, 1, 1, 8)
  if f <= 0 { return 19 }
  ids[0] = b; ids[1] = 0; ids[2] = 0
  if io_mtl_close(a) != -22 || io_mtl_close(p) != 0 || io_mtl_wait(f) != 0 { return 20 }
  for i in irange(0,19) { if dst[i] != (((i + 131) * 2) & 255) { return 21 } }
  if io_mtl_close(a) != 0 || io_mtl_close(d) != 0 { return 22 }
  return 1337
}

// No free handle remains. Async must fail before submission, while the
// synchronous path can borrow the validated objects without a public ID.
fn check_full_table() -> int {
  let d = io_mtl_open()
  let p = io_mtl_compile(d, "kernel void bump(device long *xs [[buffer(0)]]) { xs[0] += 1; }", "bump")
  let a = io_mtl_buffer(d, 8)
  let x = io_mtl_view_i64(a)
  mut ids = i64_buf(1)
  ids[0] = a
  for i in irange(0,2044) {
    if io_mtl_buffer(d, 8) <= 0 { return 23 }
  }
  let last = io_mtl_buffer(d, 8)
  if last <= 0 || io_mtl_buffer(d, 8) != -12 { return 27 }
  if io_mtl_dispatch_async(p, ids, 1, 1, 1, 1) != -12 { return 24 }
  if io_mtl_run(p, ids, 1, 1, 1, 1) != 0 || x[0] != 1 { return 25 }
  // Recycle the last slot from a buffer to a fence, then to another
  // fence. Closing the first fence must finish its write before reuse.
  if io_mtl_close(last) != 0 { return 28 }
  let f = io_mtl_dispatch_async(p, ids, 1, 1, 1, 1)
  if f <= 0 || f == last || io_mtl_close(last) != -22 { return 29 }
  if io_mtl_buffer(d, 8) != -12 || io_mtl_close(f) != 0 || x[0] != 2 { return 30 }
  let g = io_mtl_dispatch_async(p, ids, 1, 1, 1, 1)
  if g <= 0 || g == f || io_mtl_wait(f) != -22 || io_mtl_close(a) != -22 { return 31 }
  if io_mtl_wait(g) != 0 || x[0] != 3 { return 32 }
  if io_mtl_close(d) != 0 { return 26 }
  return 1337
}

check_native_metal()
