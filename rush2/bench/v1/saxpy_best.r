// y[i] += a * x[i] on f32 by the assembly kernel behind `f32_axpy`.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn main(seed: int, n: int, reps: int) -> int {
  mut x = f32_buf(n)
  mut y = f32_buf(n)
  mut s = seed
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; x[i] = float((s >> 33) & 15) }
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; y[i] = float((s >> 33) & 15) }
  let f = f64_buf[1.0, 2.0, -1.0, -2.0]
  mut h = seed
  for r in 0..reps {
    f32_axpy(y, x, f[r & 3])
    h = h * 31 + int(y[r % n])
  }
  return h
}
main(arg(0), arg(1), arg(2))
