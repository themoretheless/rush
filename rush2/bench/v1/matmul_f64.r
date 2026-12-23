// Product of two n x n matrices of f64, row-major, loop order i-k-j so the inner loop is an axpy.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn matmul(a: f64_buf, b: f64_buf, mut c: f64_buf, n: int) -> int {
  for i in 0..n * n { c[i] = 0.0 }
  for i in 0..n {
    let out = i * n
    for k in 0..n {
      let x = a[i * n + k]
      let line = k * n
      for j in 0..n { c[out + j] = c[out + j] + x * b[line + j] }
    }
  }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = f64_buf(n * n)
  mut b = f64_buf(n * n)
  mut c = f64_buf(n * n)
  mut x = seed
  for i in 0..n * n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = float((x >> 33) & 63) }
  for i in 0..n * n { x = x * 6364136223846793005 + 1442695040888963407; b[i] = float((x >> 33) & 63) }
  mut h = 0
  for r in 0..reps {
    matmul(a, b, c, n)
    mut i = 0
    while i < n * n { h = h * 31 + int(c[i]); i += 97 }
    a[r % (n * n)] = float(h & 63)
  }
  return h
}
main(arg(0), arg(1), arg(2))
