// Dot product of f32 written as a loop. Every element is widened to f64: v1 has no f32 arithmetic.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn dot(a: f32_buf, b: f32_buf) -> float {
  mut s = 0.0
  for i in 0..len(a) { s += a[i] * b[i] }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = f32_buf(n)
  mut b = f32_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = float((x >> 33) & 15) }
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; b[i] = float((x >> 33) & 15) }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + int(dot(a, b))
    a[r % n] = float(h & 15)
  }
  return h
}
main(arg(0), arg(1), arg(2))
