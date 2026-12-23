// Two fields out of an eight-field record: strided loads and an integer multiply-add.
// args: seed n reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

/// Upper 31 bits of a 64-bit linear congruential generator, the same in every implementation.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> i64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) as i64
    }
}

#[derive(Clone, Copy)]
#[allow(dead_code)]
struct Order {
    id: i64,
    user: i64,
    product: i64,
    quantity: i64,
    cents: i64,
    discount: i64,
    created: i64,
    status: i64,
}

#[inline(never)]
fn revenue(orders: &[Order]) -> i64 {
    orders.iter().map(|o| o.quantity * o.cents - o.discount).sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut orders: Vec<Order> = (0..n as i64)
        .map(|id| Order {
            id,
            user: rng.next(),
            product: rng.next(),
            quantity: rng.next() & 15,
            cents: rng.next() & 0xffff,
            discount: rng.next() & 255,
            created: id * 60,
            status: id & 3,
        })
        .collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(revenue(&orders));
        orders[r % n].cents = h & 0xffff;
    }
    println!("{h}");
}
