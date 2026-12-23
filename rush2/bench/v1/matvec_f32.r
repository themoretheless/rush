// Dense f32 matrix times vector, one dot product a row, as loops.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn matvec(w: f32_buf, x: f32_buf, mut out: f32_buf, n: int) -> int {
  for i in 0..n {
    let row = i * n
    mut s = 0.0
    for j in 0..n { s += w[row + j] * x[j] }
    out[i] = s
  }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut w = f32_buf(n * n)
  mut x = f32_buf(n)
  mut out = f32_buf(n)
  mut s = seed
  for i in 0..n * n { s = s * 6364136223846793005 + 1442695040888963407; w[i] = float((s >> 33) & 7) }
  for i in 0..n { s = s * 6364136223846793005 + 1442695040888963407; x[i] = float((s >> 33) & 7) }
  mut h = 0
  for r in 0..reps {
    matvec(w, x, out, n)
    mut i = 0
    while i < n { h = h * 31 + int(out[i]); i += 17 }
    x[r % n] = float(h & 7)
  }
  return h
}
main(arg(0), arg(1), arg(2))
