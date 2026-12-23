// How many newline bytes a buffer holds, as a loop.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn lines(data: u8_buf, n: int) -> int {
  mut c = 0
  for i in 0..n { c += data[i] == 10 }
  return c
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = ((x >> 33) & 2147483647) % 96 + 10 }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + lines(data, n)
    data[r % n] = h & 15
  }
  return h
}
main(arg(0), arg(1), arg(2))
