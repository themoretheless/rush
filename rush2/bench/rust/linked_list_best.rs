// The same list as indices into one vector that keeps its capacity.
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

const NONE: u32 = u32::MAX;

struct Node {
    value: i64,
    next: u32,
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut nodes: Vec<Node> = Vec::with_capacity(n);
    let mut h = 0i64;
    for _ in 0..reps {
        nodes.clear();
        let mut head = NONE;
        for i in 0..n {
            nodes.push(Node { value: rng.next(), next: head });
            head = i as u32;
        }
        let mut done = NONE;
        while head != NONE {
            let node = &mut nodes[head as usize];
            (head, node.next, done) = (node.next, done, head);
        }
        let mut sum = 0i64;
        while done != NONE {
            let node = &nodes[done as usize];
            sum = sum.wrapping_mul(31).wrapping_add(node.value);
            done = node.next;
        }
        h ^= sum;
    }
    println!("{h}");
}
