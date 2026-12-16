// Compile-time macro & reflection checks (returns 1337 on success)

// 1. Struct + methods generation with $Name, $T, ${Name}_suffix
comptime fn make_vec2(Name, T) {
  struct $Name { x: $T, y: $T }
  fn ${Name}_add(a: $Name, b: $Name) -> $Name {
    return $Name { x: a.x + b.x, y: a.y + b.y }
  }
  fn ${Name}_len2(self: $Name) -> $T {
    return self.x * self.x + self.y * self.y
  }
}

make_vec2!(Vec2i, int)
make_vec2!(Vec2f, f64)

// 2. Reflection: comptime for f in @fields(T), @name(T), @size_of(T)
comptime fn derive_eq(T) {
  fn ${T}_eq(a: $T, b: $T) -> int {
    comptime for f in @fields(T) {
      if a.${f.name} != b.${f.name} { return 0 }
    }
    return 1
  }
  fn ${T}_type_name() -> str { return @name(T) }
  fn ${T}_byte_size() -> int { return @size_of(T) }
}

struct User { id: int, age: int, score: int }
derive_eq!(User)

// Verify make_vec2!
let a = Vec2i { x: 1, y: 2 }
let b = Vec2i { x: 2, y: 2 }
let c = Vec2i_add(a, b)
mut ok = 1
if Vec2i_len2(c) != 25 { ok = 0 }

let vf = Vec2f { x: 3.0, y: 4.0 }
if Vec2f_len2(vf) != 25.0 { ok = 0 }

// Verify derive_eq! + @fields(User)
let u1 = User { id: 10, age: 30, score: 100 }
let u2 = User { id: 10, age: 30, score: 100 }
let u3 = User { id: 10, age: 31, score: 100 }
if User_eq(u1, u2) != 1 { ok = 0 }
if User_eq(u1, u3) != 0 { ok = 0 }

// Verify @name(User) and @size_of(User)
if len(User_type_name()) != 4 { ok = 0 }
if User_byte_size() != 24 { ok = 0 }

mut res = 0
if ok { res = 1337 }
res
