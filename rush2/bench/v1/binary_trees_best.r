// The same tree as pairs of indices in one array that is kept between repetitions; slot 0 of
// `used` counts the nodes, node 0 means "no child".
// args: seed depth reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn build(mut tree: i64_buf, mut used: i64_buf, depth: int) -> int {
  mut left = 0
  mut right = 0
  if depth > 0 {
    left = build(tree, used, depth - 1)
    right = build(tree, used, depth - 1)
  }
  let at = used[0]
  tree[at * 2] = left
  tree[at * 2 + 1] = right
  used[0] = at + 1
  return at
}
fn count(tree: i64_buf, at: int) -> int {
  let left = tree[at * 2]
  if left == 0 { return 1 }
  return 1 + count(tree, left) + count(tree, tree[at * 2 + 1])
}
fn main(seed: int, depth: int, reps: int) -> int {
  mut tree = i64_buf(4 << depth)
  mut used = i64_buf(1)
  mut h = seed
  for r in 0..reps {
    used[0] = 1
    let root = build(tree, used, depth - (h & 1))
    h = h * 31 + count(tree, root)
  }
  return h
}
main(arg(0), arg(1), arg(2))
