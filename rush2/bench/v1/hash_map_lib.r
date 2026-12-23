// Insert n integer keys into Map<int, int> of `use collections`, then look up hits and misses.
// args: seed n reps
use collections
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn once(n: int, salt: int) -> int {
  mut map = map_new(0, 0)
  for i in 0..n {
    let key = (i ^ salt) * 1540483477
    map.insert(key, map.get_or(key, 0) + i)
  }
  mut hits = 0
  for i in 0..2 * n { hits += map.get_or((i ^ salt) * 1540483477, 0) & 7 }
  return hits + map.len()
}
fn main(seed: int, n: int, reps: int) -> int {
  mut x = seed
  mut h = 0
  for r in 0..reps {
    x = x * 6364136223846793005 + 1442695040888963407
    let salt = (x >> 33) & 2147483647
    h = h * 31 + region { once(n, salt) }
  }
  return h
}
main(arg(0), arg(1), arg(2))
