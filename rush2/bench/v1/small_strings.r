// Many short strings: format a key, keep it, then compare and hash every one, then free all.
// v1 has no formatting into a string, so a scratch buffer is filled and copied into a new str.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn hash_of(s: str) -> int {
  mut h = 5381
  for i in 0..len(s) { h = (h * 33) ^ s[i] }
  return h
}
fn once(mut state: i64_buf, n: int, h0: int) -> int {
  mut h = h0
  mut x = state[0]
  mut keys = array(n, "")
  mut scratch = u8_buf(64)
  u8_write_str(scratch, 0, "user:")
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    mut w = 5 + u8_write_int(scratch, 5, (x >> 33) & 1048575)
    w += u8_write_str(scratch, w, "/name")
    keys[i] = str_from_u8(scratch, 0, w)
  }
  state[0] = x
  mut equal = 0
  for i in 1..n { if keys[i] == keys[i - 1] { equal += 1 } }
  for i in 0..n { h = h * 31 + hash_of(keys[i]) }
  return h ^ equal
}
fn main(seed: int, n: int, reps: int) -> int {
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps { h = region { once(state, n, h) } }
  return h
}
main(arg(0), arg(1), arg(2))
