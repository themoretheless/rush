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

// 3. Built-in flexible builder codegen: derive_builder!, derive_builder_as!, derive_builder_with!
derive_builder!(User)

let ub = User { id: 0, age: 0, score: 0 }
  | User_builder()
  | User_with_id(7)
  | User_with_age(25)
  | User_with_score(99)
  | User_build()
if ub.id != 7 || ub.age != 25 || ub.score != 99 { ok = 0 }

struct Config { pub name: str, pub port: int, scale: float }
derive_builder_as!(Config, cfg)

let c1 = Config { name: "", port: 80, scale: 1.0 }
  | cfg_builder()
  | cfg_with_name("rush")
  | cfg_with_port(8080)
  | cfg_with_scale(2.5)
  | cfg_build()
if !str_eq(c1.name, "rush") || c1.port != 8080 || c1.scale < 2.49 || c1.scale > 2.51 { ok = 0 }

fn clamp_config(mut c: Config) -> Config {
  if c.port <= 0 { c.port = 3000 }
  if c.scale <= 0.0 { c.scale = 1.0 }
  return c
}
derive_builder_with!(Config, vcfg, Config, clamp_config)

let c2 = Config { name: "app", port: -5, scale: 0.0 }
  | vcfg_from()
  | vcfg_with_name("api")
  | vcfg_build()
if !str_eq(c2.name, "api") || c2.port != 3000 || c2.scale < 0.99 || c2.scale > 1.01 { ok = 0 }

derive_builder_default!(Config, dcfg)
let c3 = dcfg_builder()
  | dcfg_with_name("auto")
  | dcfg_with_port(9090)
  | dcfg_build()
if !str_eq(c3.name, "auto") || c3.port != 9090 || c3.scale < -0.01 || c3.scale > 0.01 { ok = 0 }

// 4. Lifted comptime limits: 20-field struct (previously capped at 16)
struct BigStruct {
  f0: int, f1: int, f2: int, f3: int, f4: int,
  f5: int, f6: int, f7: int, f8: int, f9: int,
  f10: int, f11: int, f12: int, f13: int, f14: int,
  f15: int, f16: int, f17: int, f18: int, f19: int
}
derive_eq!(BigStruct)
derive_builder_default!(BigStruct, big)
if BigStruct_byte_size() != 160 { ok = 0 }
let bs1 = big_builder() | big_with_f0(1) | big_with_f19(42) | big_build()
let bs2 = big_builder() | big_with_f0(1) | big_with_f19(42) | big_build()
let bs3 = big_builder() | big_with_f0(1) | big_with_f19(99) | big_build()
if bs1.f0 != 1 || bs1.f19 != 42 { ok = 0 }
if BigStruct_eq(bs1, bs2) != 1 { ok = 0 }
if BigStruct_eq(bs1, bs3) != 0 { ok = 0 }

mut res = 0
if ok { res = 1337 }
res
