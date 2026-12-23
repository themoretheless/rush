// Sum of f64 in strict left-to-right order. Values are whole numbers below 2^20,
// so every order gives the same exact sum.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn sum(a: f64_buf) -> float {
  mut s = 0.0
  for i in 0..len(a) { s += a[i] }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = f64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = float((x >> 33) & 1048575) }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + int(sum(a))
    a[r % n] = float(h & 1048575)
  }
  return h
}
main(arg(0), arg(1), arg(2))
