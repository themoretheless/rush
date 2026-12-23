// Push into Vec<int> of `use collections`.
// args: seed n reps
use collections
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn collect(mut seed: i64_buf, n: int) -> int {
  mut x = seed[0]
  mut v = vec_new(0)
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    let y = (x >> 33) & 2147483647
    if (y & 7) != 0 { v.push(y) }
  }
  seed[0] = x
  return v.len() + v.get(v.len() / 2)
}
fn main(seed: int, n: int, reps: int) -> int {
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps { h = h * 31 + region { collect(state, n) } }
  return h
}
main(arg(0), arg(1), arg(2))
