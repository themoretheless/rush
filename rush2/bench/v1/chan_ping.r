// Two threads pass a number back and forth through two bounded channels.
// args: seed trips
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn peer(ping: chan, pong: chan, trips: int) -> int {
  for i in 0..trips { send(pong, recv(ping) * 3 + 1) }
  return 0
}
fn main(seed: int, trips: int) -> int {
  let ping = chan(1)
  let pong = chan(1)
  let t = spawn peer(ping, pong, trips)
  mut x = seed
  mut h = 0
  for i in 0..trips {
    x = x * 6364136223846793005 + 1442695040888963407
    send(ping, (h ^ ((x >> 33) & 2147483647)) & 65535)
    h = h * 31 + recv(pong)
  }
  await t
  return h
}
main(arg(0), arg(1))
