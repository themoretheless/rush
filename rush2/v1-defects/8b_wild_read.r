struct H { b: i64_buf }
impl H { fn grow(mut self, n: int) -> int { self.b = i64_buf(n); return 0 } }
struct Fake { a: int, b: int, c: int, d: int }
fn mk(a: int) -> Fake { return Fake { a: a, b: a, c: a, d: a } }
mut h = H { b: i64_buf(1) }
region { h.grow(4); 0 }
region { mut f = mk(1099511627776); h.b[100000000] + f.a * 0 }
