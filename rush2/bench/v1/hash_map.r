// Insert n integer keys into an open table that starts small, then look up hits and misses.
// Keys and values share one i64_buf, a stored key is key * 2 + 1 so that 0 means empty.
// The multiply hash is written out: hash_i64 is one CRC instruction, but a loop that calls it
// stays in the first pass. Map<int, int> of `use collections` is in hash_map_lib.r.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn grow(t: i64_buf, mut bigger: i64_buf, mask: int) -> int {
  for i in 0..len(t) >> 1 {
    let key = t[i * 2]
    if key != 0 {
      mut at = ((key * 0x1e3779b97f4a7c15) >> 40) & mask
      while bigger[at * 2] != 0 { at = (at + 1) & mask }
      bigger[at * 2] = key
      bigger[at * 2 + 1] = t[i * 2 + 1]
    }
  }
  return 0
}
/// Adds keys until the table is three quarters full; returns the index of the next key.
fn insert(mut t: i64_buf, cap: int, from: int, n: int, salt: int, mut used: i64_buf) -> int {
  let mask = cap - 1
  let limit = (cap >> 2) * 3
  mut count = used[0]
  mut i = from
  while i < n && count < limit {
    let key = (i ^ salt) * 1540483477 * 2 + 1
    mut at = ((key * 0x1e3779b97f4a7c15) >> 40) & mask
    mut seen = t[at * 2]
    while seen != 0 && seen != key { at = (at + 1) & mask; seen = t[at * 2] }
    count += seen == 0
    t[at * 2] = key
    t[at * 2 + 1] = t[at * 2 + 1] + i
    i += 1
  }
  used[0] = count
  return i
}
fn look_up(t: i64_buf, mask: int, n: int, salt: int) -> int {
  mut hits = 0
  for i in 0..2 * n {
    let key = (i ^ salt) * 1540483477 * 2 + 1
    mut at = ((key * 0x1e3779b97f4a7c15) >> 40) & mask
    mut seen = t[at * 2]
    while seen != 0 && seen != key { at = (at + 1) & mask; seen = t[at * 2] }
    // An empty slot holds the value 0
    hits += t[at * 2 + 1] & 7
  }
  return hits
}
fn once(n: int, salt: int) -> int {
  mut cap = 16
  mut used = i64_buf(1)
  mut t = i64_buf(cap * 2)
  mut i = insert(t, cap, 0, n, salt, used)
  while i < n {
    cap = cap * 2
    mut bigger = i64_buf(cap * 2)
    grow(t, bigger, cap - 1)
    t = bigger
    i = insert(t, cap, i, n, salt, used)
  }
  return look_up(t, cap - 1, n, salt) + used[0]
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
