// Build a complete binary tree, count its nodes, free it: allocator throughput and pointer walks.
// args: seed depth reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

struct Node {
    left: Option<Box<Node>>,
    right: Option<Box<Node>>,
}

fn build(depth: i64) -> Node {
    if depth == 0 {
        return Node { left: None, right: None };
    }
    Node { left: Some(Box::new(build(depth - 1))), right: Some(Box::new(build(depth - 1))) }
}

fn count(node: &Node) -> i64 {
    match (&node.left, &node.right) {
        (Some(l), Some(r)) => 1 + count(l) + count(r),
        _ => 1,
    }
}

fn main() {
    let (seed, depth, reps) = (arg(1), arg(2), arg(3));
    let mut h = seed;
    for _ in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(count(&build(depth - (h & 1))));
    }
    println!("{h}");
}
