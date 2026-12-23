// The same list as indices into two arrays that are kept between repetitions.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn once(mut state: i64_buf, mut values: i64_buf, mut nexts: i64_buf, n: int) -> int {
  mut x = state[0]
  mut head = -1
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    values[i] = (x >> 33) & 2147483647
    nexts[i] = head
    head = i
  }
  state[0] = x
  mut done = -1
  while head >= 0 {
    let next = nexts[head]
    nexts[head] = done
    done = head
    head = next
  }
  mut h = 0
  while done >= 0 {
    h = h * 31 + values[done]
    done = nexts[done]
  }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut state = i64_buf(1)
  mut values = i64_buf(n)
  mut nexts = i64_buf(n)
  state[0] = seed
  mut h = 0
  for r in 0..reps { h = h ^ once(state, values, nexts, n) }
  return h
}
main(arg(0), arg(1), arg(2))
