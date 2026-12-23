readonly struct P { x: int, y: int }
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
mut a = array(4, P { x: 1, y: 2 })
for r in 0..arg(0) { a[r & 3] = P { x: r, y: 2 } }
a[1].x
