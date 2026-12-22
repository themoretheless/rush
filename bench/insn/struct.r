struct P { x: int, y: int }
fn f(n: int) -> int { mut p = P { x: 1, y: 2 }; for i in 0..n { p.x = p.x * 3 + p.y; p.y = p.y ^ i }; return p.x }
f(5000000)
