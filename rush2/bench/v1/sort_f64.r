// Sort random f64 values of both signs: the quicksort of sort_i64.r over an f64_buf.
// There are no NaN and no zeros in the data, so `<` is a total order here.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn quicksort(mut a: f64_buf, n: int, mut stack: i64_buf) -> int {
  mut top = 0
  mut lo = 0
  mut hi = n - 1
  while 1 {
    while hi - lo > 24 {
      let mid = lo + ((hi - lo) >> 1)
      mut x = a[lo]
      mut y = a[mid]
      mut z = a[hi]
      if y < x { let t = x; x = y; y = t }
      if z < y { let t = y; y = z; z = t }
      if y < x { let t = x; x = y; y = t }
      if lo > 0 && a[lo - 1] == y {
        // The previous border holds the same key, so nothing here is smaller: set the equal ones
        // aside. Without this step a few distinct keys would take n^2 time.
        mut e = lo
        for k in lo..hi + 1 {
          let v = a[k]
          a[k] = a[e]
          a[e] = v
          e += v <= y
        }
        lo = e
        continue
      }
      // Branch-free Lomuto partition: every element is swapped, the border moves by a comparison.
      // A Hoare partition with its two scanning loops mispredicts and takes 2.5 times as long.
      a[lo] = x
      a[mid] = a[hi - 1]
      a[hi - 1] = z
      a[hi] = y
      mut i = lo
      for k in lo..hi {
        let v = a[k]
        a[k] = a[i]
        a[i] = v
        i += v < y
      }
      a[hi] = a[i]
      a[i] = y
      mut j = i - 1
      i += 1
      // The larger part waits, so the stack never holds more than 64 pairs
      if j - lo > hi - i {
        stack[top] = lo
        stack[top + 1] = j
        lo = i
      } else {
        stack[top] = i
        stack[top + 1] = hi
        hi = j
      }
      top += 2
    }
    if top == 0 { break }
    top -= 2
    lo = stack[top]
    hi = stack[top + 1]
  }
  for i in 1..n {
    let x = a[i]
    mut j = i - 1
    while j >= 0 && a[j] > x { a[j + 1] = a[j]; j -= 1 }
    a[j + 1] = x
  }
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
  mut a = f64_buf(n)
  mut stack = i64_buf(256)
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps {
    fill(a, n, state)
    quicksort(a, n, stack)
    h = sample(a, n, h)
  }
  return h
}
main(arg(0), arg(1), arg(2))
