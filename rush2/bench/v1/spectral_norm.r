// Largest singular value of an implicit matrix: strict-order f64 sums over 1/(int expression).
// args: seed n rounds
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn mul_a(v: f64_buf, mut out: f64_buf, n: int) -> int {
  for i in 0..n {
    mut s = 0.0
    for j in 0..n { s += 1.0 / float((((i + j) * (i + j + 1)) >> 1) + i + 1) * v[j] }
    out[i] = s
  }
  return 0
}
fn mul_at(v: f64_buf, mut out: f64_buf, n: int) -> int {
  for i in 0..n {
    mut s = 0.0
    for j in 0..n { s += 1.0 / float((((i + j) * (i + j + 1)) >> 1) + j + 1) * v[j] }
    out[i] = s
  }
  return 0
}
fn main(seed: int, n: int, rounds: int) -> int {
  mut u = f64_buf(n)
  mut v = f64_buf(n)
  mut t = f64_buf(n)
  for i in 0..n { u[i] = 1.0 + float(i * seed % 7) * 0.01 }
  for r in 0..rounds {
    mul_a(u, t, n)
    mul_at(t, v, n)
    mul_a(v, t, n)
    mul_at(t, u, n)
  }
  mut uv = 0.0
  mut vv = 0.0
  for i in 0..n { uv += u[i] * v[i]; vv += v[i] * v[i] }
  return int(sqrt(uv / vv) * 1000000000000.0)
}
main(arg(0), arg(1), arg(2))
