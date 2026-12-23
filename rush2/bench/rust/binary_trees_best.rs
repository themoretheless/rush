// The same trees in one vector of index pairs that keeps its capacity: an arena without a crate.
// args: seed depth reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

/// Indices of the children, 0 = none: slot 0 of the arena is never a child.
#[derive(Clone, Copy)]
struct Node {
    left: u32,
    right: u32,
}

fn build(arena: &mut Vec<Node>, depth: i64) -> u32 {
    let (left, right) =
        if depth == 0 { (0, 0) } else { (build(arena, depth - 1), build(arena, depth - 1)) };
    arena.push(Node { left, right });
    arena.len() as u32 - 1
}

fn count(arena: &[Node], at: u32) -> i64 {
    let n = arena[at as usize];
    if n.left == 0 { 1 } else { 1 + count(arena, n.left) + count(arena, n.right) }
}

fn main() {
    let (seed, depth, reps) = (arg(1), arg(2), arg(3));
    let mut arena = Vec::with_capacity(2 << depth);
    let mut h = seed;
    for _ in 0..reps {
        arena.clear();
        arena.push(Node { left: 0, right: 0 });
        let root = build(&mut arena, depth - (h & 1));
        h = h.wrapping_mul(31).wrapping_add(count(&arena, root));
    }
    println!("{h}");
}
