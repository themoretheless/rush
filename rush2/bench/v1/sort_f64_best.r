// Radix sort of the bit patterns: one byte buffer seen as f64 and as i64 (u8_as_f64, u8_as_i64).
// The bits below the sign of a negative number are flipped, which puts integers in float order.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn radix_sort(mut a: i64_buf, mut spare: i64_buf, n: int, mut counts: i64_buf) -> int {
  buf_fill(counts, 0)
  for i in 0..n {
    let x = a[i]
    counts[x & 2047] += 1
    counts[2048 + ((x >> 11) & 2047)] += 1
    counts[4096 + ((x >> 22) & 2047)] += 1
    counts[6144 + ((x >> 33) & 2047)] += 1
    counts[8192 + ((x >> 44) & 2047)] += 1
    // The top digit is signed: 512 shifts it into the table with negative keys first
    counts[10240 + (x >> 55) + 512] += 1
  }
  mut swaps = 0
  for p in 0..6 {
    let base = p * 2048
    mut at = 0
    mut single = 0
    for k in 0..2048 {
      let c = counts[base + k]
      if c == n { single = 1 }
      counts[base + k] = at
      at += c
    }
    if single == 0 {
      if (swaps & 1) == 0 { pass(a, spare, n, counts, base, p * 11) } else { pass(spare, a, n, counts, base, p * 11) }
      swaps += 1
    }
  }
  if swaps & 1 { buf_copy(a, 0, spare, 0, n) }
  return 0
}
fn pass(a: i64_buf, mut out: i64_buf, n: int, mut counts: i64_buf, base: int, shift: int) -> int {
  if shift == 55 {
    for i in 0..n { let x = a[i]; let d = base + (x >> 55) + 512; let at = counts[d]; out[at] = x; counts[d] = at + 1 }
    return 0
  }
  for i in 0..n { let x = a[i]; let d = base + ((x >> shift) & 2047); let at = counts[d]; out[at] = x; counts[d] = at + 1 }
  return 0
}
fn flip(mut k: i64_buf, n: int) -> int {
  for i in 0..n { k[i] = k[i] ^ ((k[i] >> 63) & 9223372036854775807) }
  return 0
}
fn fill(mut a: f64_buf, n: int, mut state: i64_buf) -> int {
  mut x = state[0]
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    let hi = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407
    a[i] = float((hi << 31) ^ ((x >> 33) & 2147483647)) / 4611686018427387904.0 * 2.0 - 1.0
  }
  state[0] = x
  return 0
}
fn sample(a: f64_buf, n: int, h0: int) -> int {
  mut h = h0
  mut ok = 1
  for i in 1..n { ok = ok & (a[i - 1] <= a[i]) }
  assert(ok)
  mut i = 0
  while i < n { h = h * 31 + int(a[i] * 1000000000000000.0); i += 997 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut bytes = u8_buf(n * 8)
  mut a = u8_as_f64(bytes, 0, n)
  mut keys = u8_as_i64(bytes, 0, n)
  mut spare = i64_buf(n)
  mut counts = i64_buf(12288)
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps {
    fill(a, n, state)
    flip(keys, n)
    radix_sort(keys, spare, n, counts)
    flip(keys, n)
    h = sample(a, n, h)
  }
  return h
}
main(arg(0), arg(1), arg(2))
