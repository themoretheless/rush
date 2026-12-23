// Sort random i64 keys with i64_sort of `use collections`, a heapsort.
// args: seed n reps
use collections
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn fill(mut a: i64_buf, n: int, mut state: i64_buf) -> int {
  mut x = state[0]
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    let hi = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407
    a[i] = (hi << 31) ^ ((x >> 33) & 2147483647)
  }
  state[0] = x
  return 0
}
fn sample(a: i64_buf, n: int, h0: int) -> int {
  mut h = h0
  mut ok = 1
  for i in 1..n { ok = ok & (a[i - 1] <= a[i]) }
  assert(ok)
  mut i = 0
  while i < n { h = h * 31 + a[i]; i += 997 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps {
    fill(a, n, state)
    i64_sort(a, n)
    h = sample(a, n, h)
  }
  return h
}
main(arg(0), arg(1), arg(2))
