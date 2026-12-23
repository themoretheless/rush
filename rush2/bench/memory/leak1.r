fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn once(b: u8_buf) -> int { let s = str_from_u8(b, 0, 16); return len(s) }
mut b = u8_buf(64)
mut h = 0
for r in 0..arg(0) { h += region { once(b) } }
h
