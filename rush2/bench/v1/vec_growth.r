// Push into a growable buffer that starts empty. The growth is written out over an i64_buf:
// Vec<int>.push of `use collections` is a call per element (see vec_growth_lib.r).
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn collect(mut seed: i64_buf, n: int) -> int {
  mut x = seed[0]
  mut cap = 4
  mut size = 0
  mut data = i64_buf(cap)
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    let y = (x >> 33) & 2147483647
    if (y & 7) != 0 {
      if size == cap {
        cap = cap * 2
        mut bigger = i64_buf(cap)
        buf_copy(bigger, 0, data, 0, size)
        data = bigger
      }
      data[size] = y
      size += 1
    }
  }
  seed[0] = x
  return size + data[size / 2]
}
fn main(seed: int, n: int, reps: int) -> int {
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps { h = h * 31 + region { collect(state, n) } }
  return h
}
main(arg(0), arg(1), arg(2))
