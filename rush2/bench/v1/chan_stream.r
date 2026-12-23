// One thread sends numbers, one receives them, through a bounded channel of 1024 places.
// args: seed count
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn produce(ch: chan, seed: int, count: int) -> int {
  mut x = seed
  for i in 0..count {
    x = x * 6364136223846793005 + 1442695040888963407
    send(ch, (x >> 33) & 2147483647)
  }
  return 0
}
fn main(seed: int, count: int) -> int {
  let ch = chan(1024)
  let t = spawn produce(ch, seed, count)
  mut h = 0
  for i in 0..count { h = h * 31 + recv(ch) }
  await t
  return h
}
main(arg(0), arg(1))
