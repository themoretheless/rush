struct P { x: int, y: int }
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn once(n: int) -> int { let p = P { x: n, y: 2 }; return p.x + p.y }
mut h = 0
for r in 0..arg(0) { h += region { once(r) } }
h
