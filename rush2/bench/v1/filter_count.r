// How many i64 values lie in a half-open interval. The product of two comparisons keeps the loop
// free of branches: `&&` compiles to jumps, which random data mispredicts.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn within(a: i64_buf, n: int, lo: int, hi: int) -> int {
  mut c = 0
  for i in 0..n { c += (a[i] >= lo) & (a[i] < hi) }
  return c
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  mut h = 0
  for r in 0..reps {
    let lo = h & 1073741823
    h = h * 31 + within(a, n, lo, lo + 1073741824)
    a[r % n] = h & 2147483647
  }
  return h
}
main(arg(0), arg(1), arg(2))
