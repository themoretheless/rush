readonly struct P { x: int, y: int, z: int, w: int }
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
mut a = array(4, P { x: 1, y: 2, z: 0, w: 0 })
for r in 0..arg(0) { let o = a[r & 3]; a[r & 3] = P { ..o, y: r } }
a[1].x
