// Apply an integer mixing function to every element of an array, in place, by par_chunks_mut on the
// runtime's pool of threads (RUSH_THREADS). `>>` is arithmetic, so a mask makes it logical.
// 256 chunks are the least that run in parallel: with fewer the runtime stays on one thread,
// whatever the size of a chunk (src/runtime/parallel_ranges.inc:65).
// args: seed n reps threads
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn mix_all(mut c: i64_buf) -> int {
  for i in 0..len(c) {
    mut x = c[i]
    for k in 0..8 {
      x = x * 6364136223846793005 + 1442695040888963407
      x = x ^ ((x >> 33) & 2147483647)
    }
    c[i] = x
  }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = (x >> 33) & 2147483647 }
  let part = (n + 255) / 256
  for r in 0..reps { par_chunks_mut(a, part, c => { mix_all(c) }) }
  mut h = 0
  for i in 0..n { h = h * 31 + a[i] }
  return h
}
main(arg(0), arg(1), arg(2))
