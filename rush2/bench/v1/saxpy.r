// y[i] += a * x[i] on f32 as a loop: the loop backend takes four elements a pass, but every one
// is widened to f64 and rounded back. Whole numbers and a in {-1, 1, 2, -2}: no rounding.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn saxpy(mut y: f32_buf, x: f32_buf, a: float, n: int) -> int {
  for i in 0..n { y[i] = y[i] + a * x[i] }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut x = f32_buf(n)
  mut y = f32_buf(n)
  mut s = seed
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; x[i] = float((s >> 33) & 15) }
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; y[i] = float((s >> 33) & 15) }
  let f = f64_buf[1.0, 2.0, -1.0, -2.0]
  mut h = seed
  for r in 0..reps {
    saxpy(y, x, f[r & 3], n)
    h = h * 31 + int(y[r % n])
  }
  return h
}
main(arg(0), arg(1), arg(2))
