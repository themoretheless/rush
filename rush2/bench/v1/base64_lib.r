// Base64 encoding with the code of packages/encoding/src/base64.r, copied: a chain of branches
// and a call per symbol.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn _b64_char(v: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 { return 43 }
    return 47
}

pub fn base64_encode_into(
    src: u8_buf,
    off: int,
    n: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    if n < 0 || off < 0 || off > len(src) || n > len(src) - off { return -1 }
    if dst_off < 0 || dst_off > len(dst) { return -1 }
    if n == 0 { return 0 }
    if n > 6917529027641081853 { return -1 }
    let groups = (n - 1) / 3 + 1
    let need = groups * 4
    if need > len(dst) - dst_off { return -1 }
    mut i = 0
    mut w = dst_off
    let full_end = n - 2
    while i < full_end {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let b2 = src[off + i + 2] & 255
        let triple = (b0 << 16) + (b1 << 8) + b2
        dst[w] = _b64_char((triple >> 18) & 63)
        dst[w + 1] = _b64_char((triple >> 12) & 63)
        dst[w + 2] = _b64_char((triple >> 6) & 63)
        dst[w + 3] = _b64_char(triple & 63)
        i += 3
        w += 4
    }
    let rem = n - i
    if rem == 1 {
        let b0 = src[off + i] & 255
        dst[w] = _b64_char((b0 >> 2) & 63)
        dst[w + 1] = _b64_char((b0 & 3) << 4)
        dst[w + 2] = 61
        dst[w + 3] = 61
        w += 4
    } else if rem == 2 {
        let b0 = src[off + i] & 255
        let b1 = src[off + i + 1] & 255
        let triple = (b0 << 16) + (b1 << 8)
        dst[w] = _b64_char((triple >> 18) & 63)
        dst[w + 1] = _b64_char((triple >> 12) & 63)
        dst[w + 2] = _b64_char((triple >> 6) & 63)
        dst[w + 3] = 61
        w += 4
    }
    return w - dst_off
}

fn sample(out: u8_buf, end: int, h0: int) -> int {
  mut h = h0
  mut i = 0
  while i < end { h = h * 31 + out[i]; i += 61 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut out = u8_buf((n + 2) / 3 * 4)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = (x >> 33) & 255 }
  mut h = 0
  for r in 0..reps {
    let end = base64_encode_into(data, 0, n, out, 0)
    h = sample(out, end, h) * 31 + out[end - 1] * 7 + out[end - 2]
    data[r % n] = h & 255
  }
  return h
}
main(arg(0), arg(1), arg(2))
