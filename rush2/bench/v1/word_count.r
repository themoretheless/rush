// Split a text on spaces and count every word in an open table of spans into the text.
// args: seed words reps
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
fn grow(offs: i64_buf, lens: i64_buf, counts: i64_buf, hashes: i64_buf, mut o2: i64_buf, mut l2: i64_buf, mut c2: i64_buf, mut h2: i64_buf) -> int {
  let mask = len(o2) - 1
  for i in 0..len(offs) {
    if counts[i] != 0 {
      mut at = hashes[i] & mask
      while c2[at] != 0 { at = (at + 1) & mask }
      o2[at] = offs[i]
      l2[at] = lens[i]
      c2[at] = counts[i]
      h2[at] = hashes[i]
    }
  }
  return 0
}
fn count(text: u8_buf, n: int) -> int {
  mut cap = 1024
  mut offs = i64_buf(cap)
  mut lens = i64_buf(cap)
  mut counts = i64_buf(cap)
  mut hashes = i64_buf(cap)
  mut used = 0
  mut i = 0
  while i < n {
    while i < n && text[i] == 32 { i += 1 }
    let start = i
    mut h = 0
    while i < n && text[i] != 32 { h = (h ^ text[i]) * 1099511628211; i += 1 }
    let size = i - start
    if size > 0 {
      h = h ^ (h >> 32)
      let mask = cap - 1
      mut at = h & mask
      mut found = 0
      while found == 0 && counts[at] != 0 {
        if hashes[at] == h && lens[at] == size {
          let o = offs[at]
          mut k = 0
          while k < size && text[o + k] == text[start + k] { k += 1 }
          if k == size { found = 1 }
        }
        if found == 0 { at = (at + 1) & mask }
      }
      counts[at] += 1
      if found == 0 {
        offs[at] = start
        lens[at] = size
        hashes[at] = h
        used += 1
        if used * 2 > cap {
          mut o2 = i64_buf(cap * 2)
          mut l2 = i64_buf(cap * 2)
          mut c2 = i64_buf(cap * 2)
          mut h2 = i64_buf(cap * 2)
          grow(offs, lens, counts, hashes, o2, l2, c2, h2)
          offs = o2
          lens = l2
          counts = c2
          hashes = h2
          cap = cap * 2
        }
      }
    }
  }
  mut sum = used * 1000000
  for j in 0..cap { sum += counts[j] * counts[j] % 1009 * lens[j] }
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
