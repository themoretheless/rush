// SHA-256 of a buffer in Rush. All values are 64 bits wide: a word is doubled into both halves,
// then one shift is a rotation, and one mask at the end replaces the wrap-around of u32.
// The package crypto spells each rotation as two shifts, a mask and an addition (sha256_lib.r).
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn constants(mut k: i64_buf) -> int {
  k[0] = 0x428a2f98; k[1] = 0x71374491; k[2] = 0xb5c0fbcf; k[3] = 0xe9b5dba5; k[4] = 0x3956c25b; k[5] = 0x59f111f1
  k[6] = 0x923f82a4; k[7] = 0xab1c5ed5; k[8] = 0xd807aa98; k[9] = 0x12835b01; k[10] = 0x243185be; k[11] = 0x550c7dc3
  k[12] = 0x72be5d74; k[13] = 0x80deb1fe; k[14] = 0x9bdc06a7; k[15] = 0xc19bf174; k[16] = 0xe49b69c1; k[17] = 0xefbe4786
  k[18] = 0x0fc19dc6; k[19] = 0x240ca1cc; k[20] = 0x2de92c6f; k[21] = 0x4a7484aa; k[22] = 0x5cb0a9dc; k[23] = 0x76f988da
  k[24] = 0x983e5152; k[25] = 0xa831c66d; k[26] = 0xb00327c8; k[27] = 0xbf597fc7; k[28] = 0xc6e00bf3; k[29] = 0xd5a79147
  k[30] = 0x06ca6351; k[31] = 0x14292967; k[32] = 0x27b70a85; k[33] = 0x2e1b2138; k[34] = 0x4d2c6dfc; k[35] = 0x53380d13
  k[36] = 0x650a7354; k[37] = 0x766a0abb; k[38] = 0x81c2c92e; k[39] = 0x92722c85; k[40] = 0xa2bfe8a1; k[41] = 0xa81a664b
  k[42] = 0xc24b8b70; k[43] = 0xc76c51a3; k[44] = 0xd192e819; k[45] = 0xd6990624; k[46] = 0xf40e3585; k[47] = 0x106aa070
  k[48] = 0x19a4c116; k[49] = 0x1e376c08; k[50] = 0x2748774c; k[51] = 0x34b0bcb5; k[52] = 0x391c0cb3; k[53] = 0x4ed8aa4a
  k[54] = 0x5b9cca4f; k[55] = 0x682e6ff3; k[56] = 0x748f82ee; k[57] = 0x78a5636f; k[58] = 0x84c87814; k[59] = 0x8cc70208
  k[60] = 0x90befffa; k[61] = 0xa4506ceb; k[62] = 0xbef9a3f7; k[63] = 0xc67178f2
  return 0
}
fn compress(mut s: i64_buf, b: u8_buf, at: int, k: i64_buf, mut w: i64_buf) -> int {
  for i in 0..16 {
    let p = at + i * 4
    w[i] = (b[p] << 24) + (b[p + 1] << 16) + (b[p + 2] << 8) + b[p + 3]
  }
  for i in 16..64 {
    let x = w[i - 15] * 4294967297
    let y = w[i - 2] * 4294967297
    let s0 = (x >> 7) ^ (x >> 18) ^ (w[i - 15] >> 3)
    let s1 = (y >> 17) ^ (y >> 19) ^ (w[i - 2] >> 10)
    w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 4294967295
  }
  mut a = s[0]
  mut c1 = s[1]
  mut c = s[2]
  mut d = s[3]
  mut e = s[4]
  mut f = s[5]
  mut g = s[6]
  mut h = s[7]
  for i in 0..64 {
    let ee = e * 4294967297
    let aa = a * 4294967297
    let t1 = h + ((ee >> 6) ^ (ee >> 11) ^ (ee >> 25)) + (g ^ (e & (f ^ g))) + k[i] + w[i]
    let t2 = ((aa >> 2) ^ (aa >> 13) ^ (aa >> 22)) + ((a & c1) ^ (c & (a ^ c1)))
    h = g
    g = f
    f = e
    e = (d + t1) & 4294967295
    d = c
    c = c1
    c1 = a
    a = (t1 + t2) & 4294967295
  }
  s[0] = (s[0] + a) & 4294967295
  s[1] = (s[1] + c1) & 4294967295
  s[2] = (s[2] + c) & 4294967295
  s[3] = (s[3] + d) & 4294967295
  s[4] = (s[4] + e) & 4294967295
  s[5] = (s[5] + f) & 4294967295
  s[6] = (s[6] + g) & 4294967295
  s[7] = (s[7] + h) & 4294967295
  return 0
}
fn sha256(data: u8_buf, n: int, mut s: i64_buf, k: i64_buf, mut w: i64_buf, mut last: u8_buf) -> int {
  s[0] = 0x6a09e667; s[1] = 0xbb67ae85; s[2] = 0x3c6ef372; s[3] = 0xa54ff53a
  s[4] = 0x510e527f; s[5] = 0x9b05688c; s[6] = 0x1f83d9ab; s[7] = 0x5be0cd19
  mut at = 0
  while n - at >= 64 { compress(s, data, at, k, w); at += 64 }
  let rest = n - at
  buf_fill(last, 0)
  buf_copy(last, 0, data, at, rest)
  last[rest] = 128
  mut end = 64
  if rest >= 56 { end = 128 }
  for i in 0..8 { last[end - 1 - i] = ((n * 8) >> (i * 8)) & 255 }
  compress(s, last, 0, k, w)
  if end == 128 { compress(s, last, 64, k, w) }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = (x >> 33) & 255 }
  mut s = i64_buf(8)
  mut k = i64_buf(64)
  mut w = i64_buf(64)
  mut last = u8_buf(128)
  constants(k)
  mut h = 0
  for r in 0..reps {
    sha256(data, n, s, k, w, last)
    for i in 0..8 { h = h * 31 + s[i] }
    data[r % n] = h & 255
  }
  return h
}
main(arg(0), arg(1), arg(2))
