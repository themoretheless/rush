// Softmax of a vector of f32 logits: maximum, exponent, sum, scale. exp() of `use math` is a call
// into libm per value.
// args: seed n reps
use math
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn softmax(x: f32_buf, mut out: f32_buf, n: int) -> int {
  mut top = x[0]
  for i in 1..n { if x[i] > top { top = x[i] } }
  mut sum = 0.0
  for i in 0..n { let e = exp(x[i] - top); out[i] = e; sum += e }
  let scale = 1.0 / sum
  for i in 0..n { out[i] = out[i] * scale }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut x = f32_buf(n)
  mut out = f32_buf(n)
  mut s = seed
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; x[i] = float((s >> 33) & 65535) / 4096.0 }
  mut total = 0.0
  for r in 0..reps {
    softmax(x, out, n)
    total += out[r % n] * float(n)
    x[r * 13 % n] = float(r & 15)
  }
  return int(total * 1000000.0)
}
main(arg(0), arg(1), arg(2))
