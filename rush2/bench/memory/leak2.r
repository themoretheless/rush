fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn once(n: int) -> int { mut a = i64_buf(n); a[0] = n; return a[0] }
mut h = 0
for r in 0..arg(0) { h += region { once(100) } }
h
