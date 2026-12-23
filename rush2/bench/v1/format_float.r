// Shortest text that reads back as the same f64, one per line, into a reused buffer (io_shortest).
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn format_all(xs: f64_buf, n: int, mut out: u8_buf) -> int {
  mut w = 0
  for i in 0..n { w += io_shortest(out, w, xs[i]); out[w] = 10; w += 1 }
  return w
}
fn sample(out: u8_buf, end: int, h0: int) -> int {
  mut h = h0
  mut i = 0
  while i < end { h = h * 31 + out[i]; i += 61 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut xs = f64_buf(n)
  mut out = u8_buf(n * 32)
  mut x = seed
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    xs[i] = float((x >> 33) & 2147483647) / 2147483648.0 * 1000.0 + 1.0
  }
  mut h = 0
  for r in 0..reps {
    let end = format_all(xs, n, out)
    h = sample(out, end, h * 31 + end)
    xs[r % n] = float(h & 16777215) * 0.0001 + 1.0
  }
  return h
}
main(arg(0), arg(1), arg(2))
