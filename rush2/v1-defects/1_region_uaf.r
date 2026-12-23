struct H { b: i64_buf }
impl H { fn grow(mut self) -> int { self.b = i64_buf(16); self.b[0] = 42; return 0 } }
mut h = H { b: i64_buf(1) }
region { h.grow(); 0 }
region { mut z = i64_buf(64); for i in 0..64 { z[i] = 7 }; z[0] }
h.b[0]
