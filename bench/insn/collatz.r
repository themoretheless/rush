fn f(n: int) -> int { mut m = 0; for i in 1..n { mut x = i; mut c = 0; while x != 1 { if x % 2 == 0 { x = x / 2 } else { x = 3 * x + 1 }; c += 1 }; if c > m { m = c } }; return m }
f(100000)
