// Singly linked list of boxes: build by pushing in front, reverse in place, walk, free.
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

struct Node {
    value: i64,
    next: Option<Box<Node>>,
}

fn build(rng: &mut Rng, n: i64) -> Option<Box<Node>> {
    let mut head = None;
    for _ in 0..n {
        head = Some(Box::new(Node { value: rng.next(), next: head }));
    }
    head
}

fn reverse(mut list: Option<Box<Node>>) -> Option<Box<Node>> {
    let mut done = None;
    while let Some(mut node) = list {
        list = std::mem::replace(&mut node.next, done);
        done = Some(node);
    }
    done
}

fn walk(list: &Option<Box<Node>>) -> i64 {
    let mut h = 0i64;
    let mut at = list;
    while let Some(node) = at {
        h = h.wrapping_mul(31).wrapping_add(node.value);
        at = &node.next;
    }
    h
}

/// The compiler-made destructor recurses once per node, so take the list apart in a loop.
fn release(mut list: Option<Box<Node>>) {
    while let Some(node) = list {
        list = node.next;
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2), arg(3));
    let mut rng = Rng(seed);
    let mut h = 0i64;
    for _ in 0..reps {
        let list = reverse(build(&mut rng, n));
        h ^= walk(&list);
        release(list);
    }
    println!("{h}");
}
