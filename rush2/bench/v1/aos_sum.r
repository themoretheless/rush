// Two fields out of an eight-field record: strided loads and an integer multiply-add.
// The readonly struct is stored by value, 64 bytes apart, exactly like the Rust array.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
readonly struct Order { id: int, user: int, product: int, quantity: int, cents: int, discount: int, created: int, status: int }
fn revenue(orders: Order[], n: int) -> int {
  mut s = 0
  for i in 0..n { s += orders[i].quantity * orders[i].cents - orders[i].discount }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut orders = array(n, Order { id: 0 })
  mut x = seed
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407; let user = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407; let product = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407; let quantity = (x >> 33) & 15
    x = x * 6364136223846793005 + 1442695040888963407; let cents = (x >> 33) & 65535
    x = x * 6364136223846793005 + 1442695040888963407; let discount = (x >> 33) & 255
    orders[i] = Order { id: i, user: user, product: product, quantity: quantity, cents: cents, discount: discount, created: i * 60, status: i & 3 }
  }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + revenue(orders, n)
    let o = orders[r % n]
    orders[r % n] = Order { ..o, cents: h & 65535 }
  }
  return h
}
main(arg(0), arg(1), arg(2))
