// Running sum of i64 into a second array: a chain of additions with one store each.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn prefix_sum(a: i64_buf, mut out: i64_buf, n: int) -> int {
  mut s = 0
  for i in 0..n { s += a[i]; out[i] = s }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut out = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  mut h = 0
  for r in 0..reps {
    prefix_sum(a, out, n)
    h = h * 31 + (out[n - 1] ^ out[r % n])
    a[r % n] = h & 1048575
  }
  return h
}
main(arg(0), arg(1), arg(2))
