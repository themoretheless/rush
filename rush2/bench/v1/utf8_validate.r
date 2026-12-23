// Strict UTF-8 validation of mixed text, one loop over the bytes. The library form,
// utf8_valid_bytes of `use collections`, calls a helper per non-ASCII character.
// args: seed chars reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn put(mut out: u8_buf, w: int, c: int) -> int {
  if c < 128 { out[w] = c; return 1 }
  if c < 2048 { out[w] = 192 + (c >> 6); out[w + 1] = 128 + (c & 63); return 2 }
  if c < 65536 { out[w] = 224 + (c >> 12); out[w + 1] = 128 + ((c >> 6) & 63); out[w + 2] = 128 + (c & 63); return 3 }
  out[w] = 240 + (c >> 18)
  out[w + 1] = 128 + ((c >> 12) & 63)
  out[w + 2] = 128 + ((c >> 6) & 63)
  out[w + 3] = 128 + (c & 63)
  return 4
}
fn make_text(mut out: u8_buf, seed: int, chars: int) -> int {
  mut x = seed
  mut left = 0
  mut script = 0
  out[0] = 32
  mut w = 1
  for i in 0..chars {
    if left == 0 {
      x = x * 6364136223846793005 + 1442695040888963407
      left = 1 + ((x >> 33) & 15)
      x = x * 6364136223846793005 + 1442695040888963407
      script = (x >> 33) & 7
    }
    left -= 1
    x = x * 6364136223846793005 + 1442695040888963407
    let y = (x >> 33) & 2147483647
    mut c = 32 + y % 95
    if script >= 4 { c = 0x410 + y % 64 }
    if script == 6 { c = 0x4e00 + y % 0x5000 }
    if script == 7 { c = 0x1f600 + y % 64 }
    w += put(out, w, c)
  }
  return w
}
fn valid(s: u8_buf, n: int) -> int {
  mut p = 0
  while p < n {
    let a = s[p]
    if a < 128 { p += 1 } else {
      if a < 194 { return 0 }
      let b = s[p + 1]
      if a < 224 {
        if p + 2 > n || (b & 192) != 128 { return 0 }
        p += 2
      } else {
        let c = s[p + 2]
        if a < 240 {
          if p + 3 > n || (b & 192) != 128 || (c & 192) != 128 { return 0 }
          if (a == 224 && b < 160) || (a == 237 && b >= 160) { return 0 }
          p += 3
        } else {
          let d = s[p + 3]
          if a > 244 || p + 4 > n || (b & 192) != 128 || (c & 192) != 128 || (d & 192) != 128 { return 0 }
          if (a == 240 && b < 144) || (a == 244 && b >= 144) { return 0 }
          p += 4
        }
      }
    }
  }
  return 1
}
fn main(seed: int, chars: int, reps: int) -> int {
  mut data = u8_buf(chars * 4 + 1)
  let n = make_text(data, seed, chars)
  mut h = n
  for r in 0..reps {
    h = h * 31 + valid(data, n)
    data[0] = 32 + (h & 63)
  }
  return h
}
main(arg(0), arg(1), arg(2))
