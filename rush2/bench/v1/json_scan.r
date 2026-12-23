// Validating pass over a JSON document: no tree, a few totals. One loop with an explicit stack:
// recursive functions over a state buffer pay a full frame per call in v1.
// args: seed records reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
// String literals of v1 are raw, there are no escapes: ' stands for a quote, ^ for a backslash
// and ~ for a line break.
fn put(mut out: u8_buf, w: int, s: str) -> int {
  for k in 0..len(s) {
    mut c = s[k]
    if c == 39 { c = 34 }
    if c == 94 { c = 92 }
    if c == 126 { c = 10 }
    out[w + k] = c
  }
  return w + len(s)
}
fn num(mut out: u8_buf, w: int, v: int) -> int { return w + u8_write_int(out, w, v) }
fn document(mut out: u8_buf, seed: int, records: int) -> int {
  mut x = seed
  mut w = put(out, 0, "[")
  for i in 0..records {
    x = x * 6364136223846793005 + 1442695040888963407
    let a = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407
    let b = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407
    let c = (x >> 33) & 2147483647
    if i > 0 { w = put(out, w, ",") }
    w = num(out, put(out, w, "~  {'id': "), a)
    w = num(out, put(out, w, ", 'name': 'user "), b)
    w = num(out, put(out, w, "', 'score': -"), c & 1023)
    w = num(out, put(out, w, "."), c & 7)
    w = num(out, put(out, w, ", 'tags': ['a"), c & 63)
    w = put(out, w, "', 'say ^'hi^''], 'active': ")
    if (c & 8) == 0 { w = put(out, w, "true") } else { w = put(out, w, "false") }
    w = put(out, w, ", 'parent': null}")
  }
  return put(out, w, "~]~")
}
fn scan(t: u8_buf, n: int, mut stack: u8_buf, mut totals: i64_buf) -> int {
  mut i = 0
  mut depth = 0
  mut nodes = 0
  mut text = 0
  mut digits = 0
  // 0 a value, 1 a value or ], 2 a key or }, 3 a key, 4 what follows a value
  mut state = 0
  mut c = 0
  while 1 {
    c = t[i]
    while c == 32 || c == 10 || c == 13 || c == 9 { i += 1; c = t[i] }
    if state == 4 {
      if depth == 0 { break }
      i += 1
      let inside = stack[depth - 1]
      if c == 44 { state = 0; if inside == 123 { state = 3 } }
      else {
        if c != inside + 2 { return 0 }
        depth -= 1
      }
    } else if (state == 2 && c == 125) || (state == 1 && c == 93) {
      i += 1
      depth -= 1
      state = 4
    } else {
      i += 1
      if state < 2 { nodes += 1 }
      if c == 34 {
        let start = i
        c = t[i]
        while c != 34 {
          if c == 92 { i += 2 } else { if c < 32 { return 0 }; i += 1 }
          c = t[i]
        }
        text += i - start
        i += 1
        if state < 2 { state = 4 } else {
          c = t[i]
          while c == 32 || c == 10 || c == 13 || c == 9 { i += 1; c = t[i] }
          if c != 58 { return 0 }
          i += 1
          state = 0
        }
      } else if state >= 2 { return 0 }
      else if c == 123 || c == 91 {
        if depth == 256 { return 0 }
        stack[depth] = c
        depth += 1
        if c == 123 { state = 2 } else { state = 1 }
      } else if c == 45 || (c >= 48 && c <= 57) {
        mut v = 0
        let negative = c == 45
        if negative == 0 { v = c - 48 }
        c = t[i]
        while (c >= 48 && c <= 57) || c == 46 { if c != 46 { v = v * 10 + c - 48 }; i += 1; c = t[i] }
        if negative { digits -= v } else { digits += v }
        state = 4
      } else if c == 116 {
        if t[i] != 114 || t[i + 1] != 117 || t[i + 2] != 101 { return 0 }
        i += 3
        state = 4
      } else if c == 102 {
        if t[i] != 97 || t[i + 1] != 108 || t[i + 2] != 115 || t[i + 3] != 101 { return 0 }
        i += 4
        state = 4
      } else if c == 110 {
        if t[i] != 117 || t[i + 1] != 108 || t[i + 2] != 108 { return 0 }
        i += 3
        state = 4
      } else { return 0 }
    }
  }
  totals[0] = nodes
  totals[1] = text
  totals[2] = digits
  return i == n
}
fn main(seed: int, records: int, reps: int) -> int {
  // Zero bytes behind the document stop every inner loop: 0 is no space, digit or string byte
  mut text = u8_buf(records * 160 + reps + 16)
  mut n = document(text, seed, records)
  mut stack = u8_buf(256)
  mut totals = i64_buf(3)
  mut h = n
  for r in 0..reps {
    assert(scan(text, n, stack, totals))
    h = h * 31 + totals[0] * 7 + totals[1] * 3 + totals[2]
    if (h & 1) == 0 { text[n] = 32 } else { text[n] = 10 }
    n += 1
  }
  return h
}
main(arg(0), arg(1), arg(2))
