// Singly linked list: build by pushing in front, reverse in place, walk. The list is freed with
// its region. The two helper calls are not a choice: the move checker of v1 rejects
// `Node { next: head }` and `head.next = done` in a loop, even when the variable is assigned again
// right after, while a call argument is not a move.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
struct Node { value: int, next: Node }
fn cons(value: int, mut next: Node) -> Node { return Node { value: value, next: next } }
fn link(mut node: Node, mut next: Node) -> Node { node.next = next; return node }
fn once(mut state: i64_buf, n: int) -> int {
  mut x = state[0]
  mut head = Node { }.next
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    head = cons((x >> 33) & 2147483647, head)
  }
  state[0] = x
  mut done = Node { }.next
  while head != 0 {
    mut next = head.next
    done = link(head, done)
    head = next
  }
  mut h = 0
  while done != 0 {
    h = h * 31 + done.value
    done = done.next
  }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut state = i64_buf(1)
  state[0] = seed
  mut h = 0
  for r in 0..reps { h = h ^ region { once(state, n) } }
  return h
}
main(arg(0), arg(1), arg(2))
