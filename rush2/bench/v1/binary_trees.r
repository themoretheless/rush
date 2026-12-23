// Build a complete binary tree, count its nodes, free it. Every tree lives in a `region`,
// so an allocation is a bump of a pointer and the release is one step.
// args: seed depth reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
struct Node { left: Node, right: Node }
fn build(depth: int) -> Node {
  if depth == 0 { return Node { } }
  return Node { left: build(depth - 1), right: build(depth - 1) }
}
fn count(n: Node) -> int {
  if n.left == 0 { return 1 }
  return 1 + count(n.left) + count(n.right)
}
fn main(seed: int, depth: int, reps: int) -> int {
  mut h = seed
  for r in 0..reps { h = h * 31 + region { count(build(depth - (h & 1))) } }
  return h
}
main(arg(0), arg(1), arg(2))
