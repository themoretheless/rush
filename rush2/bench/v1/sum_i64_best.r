// Sum of 64-bit integers with four running sums written out by hand: v1 has no vector type.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn sum(a: i64_buf) -> int {
  mut s0 = 0
  mut s1 = 0
  mut s2 = 0
  mut s3 = 0
  let rounds = len(a) >> 2
  for r in 0..rounds {
    let i = r * 4
    s0 += a[i]
    s1 += a[i + 1]
    s2 += a[i + 2]
    s3 += a[i + 3]
  }
  mut s = s0 + s1 + s2 + s3
  for i in rounds * 4..len(a) { s += a[i] }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + sum(a)
    a[r % n] = h & 1048575
  }
  return h
}
main(arg(0), arg(1), arg(2))
