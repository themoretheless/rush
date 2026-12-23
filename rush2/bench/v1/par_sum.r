// Sum of a large i64 array on the runtime's pool of threads (RUSH_THREADS): 256 parts, each a loop
// of its own, added up by par_sum(). buf_iter(a) | par_sum() is in par_sum_lib.r.
// args: seed n reps threads
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn part(a: i64_buf, from: int, to: int) -> int {
  mut s = 0
  mut end = to
  if end > len(a) { end = len(a) }
  for i in from..end { s += a[i] }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  let step = (n + 255) / 256
  mut h = 0
  for r in 0..reps {
    h = h * 31 + (range_iter(0, 256) | map(k => part(a, k * step, (k + 1) * step)) | par_sum())
    a[r % n] = h & 1023
  }
  return h
}
main(arg(0), arg(1), arg(2))
