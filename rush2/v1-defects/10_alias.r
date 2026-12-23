struct H { b: i64_buf }
fn keep(mut b: i64_buf) -> H { return H { b } }
mut b = i64_buf(1)
mut h = keep(b)
h.b[0] = 9
b[0]
