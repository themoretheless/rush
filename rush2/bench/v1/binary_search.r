// Random lookups in a sorted array of i64. The loop compiler turns `if c { base += half }` into a
// conditional select, so the search has no unpredictable branch. The product form,
// base += half * (a[base + half] <= key), takes 1.4 times as long.
// args: seed n queries
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn find_all(a: i64_buf, n: int, x0: int, queries: int) -> int {
  mut x = x0
  mut h = 0
  for q in 0..queries {
    x = x * 6364136223846793005 + 1442695040888963407
    let key = (x >> 33) & 2147483647
    mut base = 0
    mut size = n
    while size > 1 {
      let half = size >> 1
      if a[base + half] <= key { base += half }
      size -= half
    }
    base += a[base] < key
    h += base
    if base < n && a[base] == key { h += base }
  }
  return h
}
fn main(seed: int, n: int, queries: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  let gap = 2147483648 / n
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = i * gap + ((x >> 33) & 2147483647) % gap }
  return find_all(a, n, x, queries)
}
main(arg(0), arg(1), arg(2))
