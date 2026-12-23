// Jacobi step on an n x n grid of f64: mean of four neighbours, two grids swapped every step.
// args: seed n steps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn step(src: f64_buf, mut dst: f64_buf, n: int) -> int {
  for i in 1..n - 1 {
    let up = (i - 1) * n
    let mid = i * n
    let down = (i + 1) * n
    for j in 1..n - 1 {
      dst[mid + j] = (src[up + j] + src[down + j] + src[mid + j - 1] + src[mid + j + 1]) * 0.25
    }
  }
  return 0
}
fn main(seed: int, n: int, steps: int) -> int {
  mut a = f64_buf(n * n)
  mut b = f64_buf(n * n)
  mut x = seed
  for i in 0..n * n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = float((x >> 33) & 4095); b[i] = a[i] }
  mut k = 0
  while k + 1 < steps { step(a, b, n); step(b, a, n); k += 2 }
  mut total = 0.0
  if k < steps { step(a, b, n); for i in 0..n * n { total += b[i] } } else { for i in 0..n * n { total += a[i] } }
  return int(total * 1024.0)
}
main(arg(0), arg(1), arg(2))
