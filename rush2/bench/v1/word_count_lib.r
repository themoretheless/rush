// Split a text on spaces and count every word in Map<str, int> of `use collections`.
// args: seed words reps
use collections
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn make_text(mut out: u8_buf, seed: int, words: int) -> int {
  mut x = seed
  mut w = 0
  for k in 0..words {
    x = x * 6364136223846793005 + 1442695040888963407
    let a = (x >> 33) & 4095
    x = x * 6364136223846793005 + 1442695040888963407
    let b = (x >> 33) & 4095
    mut id = a
    if b < a { id = b }
    let size = 2 + id % 8
    for i in 0..size { out[w] = 97 + id % 26; w += 1; id = id * 7 + 5 }
    out[w] = 32
    w += 1
  }
  return w
}
fn count(text: u8_buf, n: int) -> int {
  mut seen = map_new("", 0)
  mut i = 0
  while i < n {
    while i < n && text[i] == 32 { i += 1 }
    let start = i
    while i < n && text[i] != 32 { i += 1 }
    if i > start {
      let w = str_from_u8(text, start, i - start)
      seen.insert(w, seen.get_or(w, 0) + 1)
    }
  }
  mut sum = seen.len() * 1000000
  let words = seen.keys()
  let counts = seen.values()
  for j in 0..seen.len() { sum += counts[j] * counts[j] % 1009 * len(words[j]) }
  return sum
}
fn main(seed: int, words: int, reps: int) -> int {
  mut text = u8_buf(words * 10)
  let n = make_text(text, seed, words)
  mut h = 0
  for r in 0..reps { h = h * 31 + region { count(text, n - r) } }
  return h
}
main(arg(0), arg(1), arg(2))
