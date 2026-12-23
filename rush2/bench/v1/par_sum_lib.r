// Sum of a large i64 array with par_sum() on the runtime's pool of threads (RUSH_THREADS).
// args: seed n reps threads
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + (buf_iter(a) | par_sum())
    a[r % n] = h & 1023
  }
  return h
}
main(arg(0), arg(1), arg(2))
