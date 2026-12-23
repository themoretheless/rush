// Sum of f64 with eight running sums written out by hand: v1 has no vector type.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn sum(a: f64_buf) -> float {
  mut s0 = 0.0
  mut s1 = 0.0
  mut s2 = 0.0
  mut s3 = 0.0
  mut s4 = 0.0
  mut s5 = 0.0
  mut s6 = 0.0
  mut s7 = 0.0
  let rounds = len(a) >> 3
  for r in 0..rounds {
    let i = r * 8
    s0 += a[i]
    s1 += a[i + 1]
    s2 += a[i + 2]
    s3 += a[i + 3]
    s4 += a[i + 4]
    s5 += a[i + 5]
    s6 += a[i + 6]
    s7 += a[i + 7]
  }
  mut s = ((s0 + s1) + (s2 + s3)) + ((s4 + s5) + (s6 + s7))
  for i in rounds * 8..len(a) { s += a[i] }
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
