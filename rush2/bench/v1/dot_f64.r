// Dot product of f64 in strict order. `s += a * b` rounds twice like Rust;
// `s = s + a * b` would be one fused operation, which has a longer latency on this core.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn dot(a: f64_buf, b: f64_buf) -> float {
  mut s = 0.0
  for i in 0..len(a) { s += a[i] * b[i] }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = f64_buf(n)
  mut b = f64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = float((x >> 33) & 4095) }
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; b[i] = float((x >> 33) & 4095) }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + int(dot(a, b))
    a[r % n] = float(h & 4095)
  }
  return h
}
main(arg(0), arg(1), arg(2))
