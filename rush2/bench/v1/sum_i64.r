// Sum of 64-bit integers: a reduction that may be split into lanes freely.
// An indexed loop is the fastest form v1 has: `for x in a` stays in the first pass (14 instructions
// an element against 5) and `buf_iter(a) | sum()` takes 9.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn sum(a: i64_buf) -> int {
  mut s = 0
  for i in 0..len(a) { s += a[i] }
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
