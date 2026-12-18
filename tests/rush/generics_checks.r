use math

// Forward reference: concrete struct using generic struct declared later
struct Scene { holder: Box<Vec3>, id: int }
struct ForwardA { b: ForwardB }
struct ForwardB { k: int }

struct Box<T> { value: T }
struct Pair<A, B> { first: A, second: B }
struct Wrap<T> { inner: Box<T>, weight: int }
struct Bag<T> { items: Box<T>[] }
struct Node<T> { val: T, next: Node<T> }
struct Even<T> { val: T, next: Odd<T> }
struct Odd<T> { val: T, next: Even<T> }
struct Octet<A, B, C, D, E, F, G, H> { a: A, b: B, c: C, d: D, e: E, f: F, g: G, h: H }
struct Job<T> { handle: Task<T>, id: int }
readonly struct ReadBox<T> { val: T, tag: int }
struct Tagged<T> { readonly key: int, val: T }

fn id<T>(x: T) -> T { return x }
fn swap<A, B>(p: Pair<A, B>) -> Pair<B, A> {
  return Pair<B, A> { first: p.second, second: p.first }
}
fn zero_box<T>() -> Box<T> { return Box<T> { } }
fn first_box_val<T>(arr: Box<T>[]) -> T { return arr[0].value }
fn first_elem<T>(mut xs: T[]) -> T { return xs[0] }
fn inner_unbox<T>(b: Box<T>) -> T { return b.value }
fn outer_shadow<T>(x: T) -> T { return inner_unbox(Box<T> { value: x }) }
fn shadow_test() -> int {
  let id = array(2, Box { value: 33 })
  return id[1].value
}
fn add<T>(a: T, b: T) -> T { return a + b }

fn rep_add<T>(n: int, acc: T, delta: T) -> T {
  if n <= 0 { return acc }
  return rep_add(n - 1, acc + delta, delta)
}

fn wrap_box<T>(mut x: T) -> Box<T> { return Box<T> { value: x } }
fn wrap_twice<T>(x: T) -> Box<Box<T>> {
  return wrap_box(wrap_box(x))
}

fn octet_pick<A, B, C, D, E, F, G, H>(o: Octet<A, B, C, D, E, F, G, H>) -> H {
  return o.h
}

async fn async_id<T>(x: T) -> T { return x }
async fn make_box<T>(v: T) -> Box<T> { return Box<T> { value: v } }
async fn make_box_arr<T>(n: int, v: T) -> Box<T>[] { return array(n, Box<T> { value: v }) }
async fn make_nested_box(v: int) -> Box<Box<int>> { return Box { value: Box { value: v } } }
fn wait_it<T>(t: Task<T>) -> T { return await t }
fn wait_unbox<T>(t: Task<Box<T>>) -> T { return t | await | .value }
fn spawn_box<T>(x: T) -> Task<Box<T>> { return spawn { Box<T> { value: x } } }
fn unwrap_nested_first<T>(xs: Box<Box<T>>[]) -> T { return xs[0].value.value }

fn main() -> int {
  // 1. Explicit and inferred generic struct literals + int->float widening
  let b1 = Box<int> { value: 40 }
  let b2 = Box { value: 2 }
  let bf = Box<float> { value: 12 }
  if b1.value != 40 || b2.value != 2 || int(bf.value) != 12 { return 1 }

  // 2. Mutation on generic struct fields
  mut mb = Box { value: 5 }
  mb.value = 10
  mb.value += 7
  if mb.value != 17 { return 2 }

  // 3. Multi-param structs, inferred nested literals, and swap
  let p = Pair { first: 11, second: 2.5 }
  let sp = swap(p)
  let sp2 = swap<float, int>(sp)
  if sp2.first != 11 || int(sp2.second * 2.0) != 5 { return 3 }

  let w = Wrap { inner: Box { value: 7 }, weight: 3 }
  if w.inner.value != 7 || w.weight != 3 { return 4 }

  // 4. 0-arg generic fn + let/mut annotations
  let zb: Box<int> = zero_box<int>()
  let zf: Box<float> = zero_box<float>()
  mut wid: float = 3
  let cval: i64 = 4
  if zb.value != 0 || zf.value != 0.0 || int(wid) != 3 || cval != 4 { return 5 }

  // 5. Generic arrays T[] and Bag<T>
  mut arr: Box<int>[] = array(3, Box { value: 9 })
  arr[0] = Box { value: 15 }
  if first_elem(arr).value != 15 { return 6 }
  let bag = Bag { items: arr }
  if first_box_val(bag.items) != 15 || bag.items[1].value != 9 { return 6 }

  // 6. Generic fn with +, recursion, generic calling generic, and Vec3
  let si = add(20, 22)
  let sf = add<float>(1, 2.5)
  let sv = add(vec3(1, 2, 3), vec3(4, 5, 6))
  if si != 42 || int(sf * 2.0) != 7 || int(sv.x + sv.y + sv.z) != 21 { return 7 }

  let ra = rep_add(4, 1, 3)
  let rf = rep_add(3, 0.5, 1.5)
  if ra != 13 || int(rf) != 5 { return 8 }

  let wt = wrap_twice(88)
  if wt.value.value != 88 || outer_shadow(51) != 51 || int(outer_shadow(3.5) * 2.0) != 7 { return 9 }

  // 7. Forward references & self/mutually recursive generic structs
  let sc = Scene { holder: Box { value: vec3(3, 4, 5) }, id: 1 }
  let fa = ForwardA { b: ForwardB { k: 6 } }
  mut n2 = Node<int> { val: 20 }
  let n1 = Node { val: 10, next: n2 }
  mut od = Odd<int> { val: 77 }
  let ev = Even { val: 66, next: od }
  if int(sc.holder.value.z) != 5 || fa.b.k != 6 || n1.next.val != 20 || ev.next.val != 77 { return 10 }

  // 8. 8-parameter generic struct and fn
  let oct = Octet { a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 99 }
  if octet_pick(oct) != 99 { return 11 }

  // 9. Local variable shadowing of generic function name with [] and < comparison disambiguation
  if shadow_test() != 33 || id(44) != 44 { return 12 }
  let cmp_a = 3
  let cmp_b = 7
  if !(cmp_a < cmp_b) || !(id<int>(4) < 5) { return 20 }

  // 10. async fn / spawn with inferred and explicit generic type args + Task<T>
  let t1 = async_id(10)
  let t2 = spawn async_id<float>(5)
  let t3 = spawn async_id(2.5)
  if await t1 != 10 || int(await t2 + (t3 | await) + (async_id(2.5) | await)) != 10 { return 13 }

  // 11. First-class Task<T>, unified | await | .field | [idx] | fn chains, >> / >>> nested closing, Box<Box<int>>[], task_race
  let bi = make_box(21) | await
  let bf2 = make_box(4.5) | await
  let bv = await make_box(vec3(1, 2, 9))
  if bi.value != 21 || int(bf2.value * 2.0) != 9 || int(bv.value.z) != 9 { return 14 }
  if make_box(21) | await | .value != 21 || make_box(4.5) | await | .value | int != 4 { return 22 }

  let tb: Task<Box<int>> = make_box(77)
  let b_unwrapped: Box<int> = tb | await
  if b_unwrapped.value != 77 { return 15 }

  let tn: Task<Box<Box<int>>> = make_nested_box(81)
  let nested_arr: Box<Box<int>>[] = array(2, tn | await)
  if unwrap_nested_first(nested_arr) != 81 { return 21 }
  if make_nested_box(81) | await | .value.value != 81 { return 23 }

  if wait_it(make_box(61)).value != 61 || wait_unbox(spawn_box(34)) != 34 { return 16 }

  let j = Job { handle: make_box(19), id: 1 }
  if j.id != 1 || j.handle | await | .value != 19 || j | .handle | await | .value != 19 { return 17 }

  if make_box_arr(3, 12) | await | [1].value != 12 { return 18 }

  // 12. Generic, multi-arg, cast, range_iter pipe composition & < disambiguation
  if 10 | make_box | await | inner_unbox != 10 { return 24 }
  if 20 | add(22) != 42 || 1 | add<float>(2.5) | int != 3 { return 25 }
  if await make_box(15) | inner_unbox != 15 { return 26 }
  if range_iter(0, 5) | map(x => x * 2) | sum() | add(10) != 30 { return 27 }
  let lim = 50
  if !(42 | id < 50) || !(42 | id < lim) { return 28 }

  let raced = task_race(make_box(55), make_box(55))
  if raced.value != 55 { return 19 }

  // 13. Auto-await (parallel lazy Task<T> + automatic unboxing on consumption)
  let pa = make_box(10)
  let pb = make_box(20)
  if pa.value + pb.value != 30 { return 29 }
  if (10 | make_box | .value | add(5)) != 15 { return 30 }
  if (10 | make_box | inner_unbox) != 10 { return 31 }
  if (10 | async_id | add(22)) != 32 { return 32 }
  if j.handle.value != 19 || (j | .handle | .value) != 19 { return 33 }
  if make_box_arr(3, 12)[1].value != 12 || (make_box_arr(3, 12) | [1].value) != 12 { return 34 }
  let b_auto: Box<int> = make_box(77)
  let auto_arr = array(2, tn)
  if b_auto.value != 77 || auto_arr[0].value.value != 81 { return 35 }
  if !(async_id(1)) || -async_id(5) != -5 || int(async_id(4.5)) != 4 { return 36 }
  if (make_box(4.5) | .value | int) != 4 { return 37 }
  if (range_iter(0, async_id(5)) | sum()) != 10 { return 38 }
  if Box<int> { value: async_id(9) }.value != 9 { return 39 }
  if (10
    | make_box.value
    | add(5)) != 15 { return 40 }
  if (10 | wrap_box.value | add(5)) != 15 { return 41 }
  if (3 | make_box_arr(12)[1].value) != 12 { return 42 }

  // 14. Generic const struct & struct update (explicit and inferred)
  let rb1 = ReadBox { val: 50, tag: 1 }
  let rb2 = ReadBox<int> { ..rb1, tag: 2 }
  let rb3 = ReadBox { ..rb2, val: 99 }
  if rb1.val != 50 || rb1.tag != 1 || rb2.val != 50 || rb2.tag != 2 || rb3.val != 99 || rb3.tag != 2 { return 43 }
  mut tg = Tagged { key: 5, val: 1.5 }
  tg.val = 3.5
  if tg.key != 5 || int(tg.val * 2.0) != 7 { return 44 }
  let tg2 = Tagged { ..tg, key: 7 }
  if tg2.key != 7 || int(tg2.val * 2.0) != 7 { return 44 }

  // 15. Generic struct field shorthand (inferred & explicit)
  let value = 77
  let bs = Box { value }
  let bse = Box<int> { value }
  let first = 1
  let second = 2.5
  let ps = Pair { first, second }
  if bs.value != 77 || bse.value != 77 || ps.first != 1 || int(ps.second * 2.0) != 5 { return 45 }

  return 1337
}

main()
