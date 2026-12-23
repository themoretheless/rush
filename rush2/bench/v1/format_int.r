// Integers to decimal text, one per line, into a reused buffer (src/runtime/byte_writers.inc).
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn format_all(xs: i64_buf, n: int, mut out: u8_buf) -> int {
  mut w = 0
  for i in 0..n { w += u8_write_int(out, w, xs[i]); out[w] = 10; w += 1 }
  return w
}
fn sample(out: u8_buf, end: int, h0: int) -> int {
  mut h = h0
  mut i = 0
  while i < end { h = h * 31 + out[i]; i += 61 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut xs = i64_buf(n)
  mut out = u8_buf(n * 21)
  mut x = seed
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    let y = (x >> 33) & 2147483647
    if (y & 1) == 0 { xs[i] = y >> (y & 31) } else { xs[i] = -y }
  }
  mut h = 0
  for r in 0..reps {
    let end = format_all(xs, n, out)
    h = sample(out, end, h * 31 + end)
    xs[r % n] = h & 16777215
  }
  return h
}
main(arg(0), arg(1), arg(2))
