// Smallest and largest i64 of an array in one pass.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn min_max(a: i64_buf, n: int) -> int {
  mut lo = 9223372036854775807
  mut hi = -9223372036854775807
  for i in 0..n {
    let x = a[i]
    if x < lo { lo = x }
    if x > hi { hi = x }
  }
  return lo ^ hi
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + min_max(a, n)
    a[r % n] = h & 2147483647
  }
  return h
}
main(arg(0), arg(1), arg(2))
