//! Bounded backpressure ring queues and hierarchical cancellation/byte-budget tokens.

/// # Hierarchical Cancellation Token (`CancelToken`)
///
/// Tree-structured cancellation, deadline, and byte-budget tracker.
///
/// ## Fields
/// - `cancelled: int` — non-zero once triggered or budget exceeded
/// - `budget_bytes: int` — byte limit (`0` = unlimited)
/// - `used_bytes: int` — cumulative bytes charged to this token
/// - `parent: CancelToken` — optional parent token link
/// - `has_parent: int` — `1` if `parent` is active
/// - `deadline_ns: int` — monotonic clock expiration timestamp (`0` = no deadline)
struct CancelToken {cancelled: int, budget_bytes: int, used_bytes: int, parent: CancelToken, has_parent: int, deadline_ns: int}

/// # Bounded Pipeline Queue (`PipeQueue`)
///
/// Bounded binary64 ring buffer queue with configurable overflow policy (`0=reject`, `1=drop_newest`, `2=drop_oldest`).
///
/// ## Fields
/// - `data: f64_buf` — backing ring buffer storage
/// - `head: int` — read index in `0..cap`
/// - `count: int` — current buffered element count
/// - `cap: int` — allocated ring capacity (`0` indicates invalid queue)
/// - `limit: int` — soft high-water limit (`1..cap`)
/// - `policy: int` — overflow mode (`0`, `1`, or `2`)
/// - `pushed: int` — cumulative accepted push count
/// - `popped: int` — cumulative pop count
/// - `dropped: int` — cumulative dropped element count
struct PipeQueue {data: f64_buf, head: int, count: int, cap: int, limit: int, policy: int, pushed: int, popped: int, dropped: int}

/// Creates a root cancellation token with an optional byte budget.
///
/// ## Params
/// - `budget_bytes: int` — maximum byte quota (`<= 0` means unlimited)
///
/// ## Returns
/// - `CancelToken` — uncancelled root token
pub fn cancel_token(budget_bytes: int) -> CancelToken {
  let cap = if budget_bytes < 0 { 0 } else { budget_bytes }
  return CancelToken { cancelled: 0, budget_bytes: cap, used_bytes: 0, has_parent: 0, deadline_ns: 0 }
}

/// Creates a child cancellation token linked to `parent` with its own byte budget.
///
/// ## Params
/// - `parent: CancelToken` — parent token
/// - `budget_bytes: int` — child byte quota (`<= 0` means unlimited)
///
/// ## Returns
/// - `CancelToken` — child token linked to `parent`
pub fn cancel_child(mut parent: CancelToken, budget_bytes: int) -> CancelToken {
  let cap = if budget_bytes < 0 { 0 } else { budget_bytes }
  return CancelToken { cancelled: 0, budget_bytes: cap, used_bytes: 0, parent: parent, has_parent: 1, deadline_ns: 0 }
}

/// Creates a cancellation token that automatically expires after `ms` milliseconds.
///
/// ## Params
/// - `ms: int` — relative timeout in milliseconds (`<= 0` yields pre-cancelled token)
///
/// ## Returns
/// - `CancelToken` — deadline-bearing cancellation token
pub fn cancel_timeout(ms: int) -> CancelToken {
  if ms <= 0 { return CancelToken { cancelled: 1, budget_bytes: 0, used_bytes: 0, has_parent: 0, deadline_ns: 0 } }
  let clamped = if ms > 1000000000000 { 1000000000000 } else { ms }
  return CancelToken { cancelled: 0, budget_bytes: 0, used_bytes: 0, has_parent: 0, deadline_ns: clock_ns() + clamped * 1000000 }
}

/// Creates a child token linked to `parent` that expires after `ms` milliseconds.
///
/// ## Params
/// - `parent: CancelToken` — parent token
/// - `ms: int` — relative timeout in milliseconds
///
/// ## Returns
/// - `CancelToken` — child deadline token
pub fn cancel_after(mut parent: CancelToken, ms: int) -> CancelToken {
  let clamped = if ms > 1000000000000 { 1000000000000 } else { ms }
  let dl = if ms <= 0 { 0 } else { clock_ns() + clamped * 1000000 }
  let cancelled = if ms <= 0 { 1 } else { 0 }
  return CancelToken { cancelled: cancelled, budget_bytes: 0, used_bytes: 0, parent: parent, has_parent: 1, deadline_ns: dl }
}

/// Manually triggers cancellation on token `t`.
///
/// ## Params
/// - `t: CancelToken` — mutable token to cancel
///
/// ## Returns
/// - `int` — `1`
pub fn cancel_trigger(mut t: CancelToken) -> int {
  t.cancelled = 1
  return 1
}

/// Checks whether `t` or any ancestor (up to depth 32) is cancelled, over budget, or expired.
///
/// ## Params
/// - `t: CancelToken` — token to inspect
///
/// ## Returns
/// - `int` — `1` if cancelled/expired/over-budget/too-deep, `0` if active
pub fn cancel_check(t: CancelToken) -> int {
  mut cur = t
  mut hops = 0
  mut now_loaded = 0
  mut now = 0
  while hops < 32 {
    if cur.cancelled { return 1 }
    if cur.budget_bytes > 0 && cur.used_bytes > cur.budget_bytes { return 1 }
    if cur.deadline_ns > 0 {
      if !now_loaded { now = clock_ns(); now_loaded = 1 }
      if now >= cur.deadline_ns { return 1 }
    }
    if !cur.has_parent { return 0 }
    cur = cur.parent
    hops += 1
  }
  return 1
}

/// Checks if charging `bytes` fits within `t` and all ancestor budgets (cancels overflowing node).
///
/// ## Params
/// - `t: CancelToken` — mutable token
/// - `bytes: int` — non-negative charge amount
///
/// ## Returns
/// - `int` — `1` if budget allows charge
///
/// ## Errors
/// - `0` — budget exceeded (affected token marked cancelled)
pub fn cancel_can_charge(mut t: CancelToken, bytes: int) -> int {
  if bytes < 0 { return 0 }
  mut cur = t
  mut hops = 0
  while hops < 32 {
    if cur.budget_bytes > 0 && bytes > cur.budget_bytes - cur.used_bytes {
      cur.cancelled = 1
      return 0
    }
    if !cur.has_parent { return 1 }
    cur = cur.parent
    hops += 1
  }
  return 0
}

/// Adds `bytes` to `used_bytes` on `t` and every ancestor token.
///
/// ## Params
/// - `t: CancelToken` — mutable token
/// - `bytes: int` — byte delta to record
///
/// ## Returns
/// - `int` — `1`
pub fn cancel_apply_charge(mut t: CancelToken, bytes: int) -> int {
  if bytes < 0 { return 0 }
  mut dst = t
  mut d = 0
  while d < 32 {
    if dst.used_bytes > 9223372036854775807 - bytes {
      dst.used_bytes = 9223372036854775807
    } else {
      dst.used_bytes += bytes
    }
    if !dst.has_parent { return 1 }
    dst = dst.parent
    d += 1
  }
  return 1
}

/// Verifies status and budget then atomically charges `bytes` across `t` and its ancestors.
///
/// ## Params
/// - `t: CancelToken` — mutable token
/// - `bytes: int` — non-negative byte count to charge
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — negative `bytes`, already cancelled, or budget exceeded
pub fn cancel_charge(mut t: CancelToken, bytes: int) -> int {
  if bytes < 0 { return 0 }
  if !t.has_parent {
    if t.cancelled { return 0 }
    if t.budget_bytes > 0 && t.used_bytes > t.budget_bytes { return 0 }
    if t.deadline_ns > 0 && clock_ns() >= t.deadline_ns { return 0 }
    if t.budget_bytes > 0 && bytes > t.budget_bytes - t.used_bytes {
      t.cancelled = 1
      return 0
    }
    return cancel_apply_charge(t, bytes)
  }
  if cancel_check(t) { return 0 }
  if !cancel_can_charge(t, bytes) { return 0 }
  return cancel_apply_charge(t, bytes)
}

/// Returns the configured byte budget on `t` (`0` means unlimited).
///
/// ## Params
/// - `t: CancelToken` — target token
///
/// ## Returns
/// - `int` — byte budget
pub fn cancel_budget(t: CancelToken) -> int { return t.budget_bytes }

/// Updates the byte budget on `t` when `budget_bytes >= 0`.
///
/// ## Params
/// - `t: CancelToken` — mutable token
/// - `budget_bytes: int` — new budget (`>= 0`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — negative `budget_bytes`
pub fn cancel_set_budget(mut t: CancelToken, budget_bytes: int) -> int {
  if budget_bytes < 0 { return 0 }
  t.budget_bytes = budget_bytes
  return 1
}

/// Returns the total bytes currently charged to `t`.
///
/// ## Params
/// - `t: CancelToken` — target token
///
/// ## Returns
/// - `int` — bytes charged
pub fn cancel_used(t: CancelToken) -> int { return t.used_bytes }

// policy: 0 = reject when full (backpressure), 1 = drop_newest, 2 = drop_oldest.

/// Allocates a bounded `PipeQueue` with capacity `cap` and overflow `policy` (`0..2`).
///
/// ## Params
/// - `cap: int` — ring buffer capacity (`1..33554432`)
/// - `policy: int` — `0` (reject), `1` (drop newest), or `2` (drop oldest)
///
/// ## Returns
/// - `PipeQueue` — initialized queue
///
/// ## Errors
/// - `PipeQueue { cap: 0, ... }` — invalid `cap`, invalid `policy`, or allocation failure
pub fn pipe_queue(cap: int, policy: int) -> PipeQueue {
  if cap < 1 || cap > 33554432 || policy < 0 || policy > 2 {
    return PipeQueue { data: f64_buf(0), head: 0, count: 0, cap: 0, limit: 0, policy: 0, pushed: 0, popped: 0, dropped: 0 }
  }
  mut buf = f64_buf(cap)
  if len(buf) != cap {
    return PipeQueue { data: f64_buf(0), head: 0, count: 0, cap: 0, limit: 0, policy: 0, pushed: 0, popped: 0, dropped: 0 }
  }
  return PipeQueue { data: buf, head: 0, count: 0, cap: cap, limit: cap, policy: policy, pushed: 0, popped: 0, dropped: 0 }
}

/// Returns the current number of buffered elements in `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — active element count
///
/// ## Errors
/// - `-1` — invalid queue state
pub fn pipe_len(q: PipeQueue) -> int {
  if q.cap < 1 || len(q.data) != q.cap || q.count < 0 || q.count > q.cap { return -1 }
  return q.count
}

/// Returns the backing ring-buffer capacity of `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — capacity in elements
pub fn pipe_cap(q: PipeQueue) -> int { return q.cap }

/// Returns the active soft high-water limit (`<= cap`) of `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — soft limit
pub fn pipe_limit(q: PipeQueue) -> int { return q.limit }

/// Sets the soft high-water `limit` (`1..cap`) on `q`.
///
/// ## Params
/// - `q: PipeQueue` — mutable queue
/// - `limit: int` — new soft limit (`1 <= limit <= q.cap`)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid queue or out-of-range `limit`
pub fn pipe_set_limit(mut q: PipeQueue, limit: int) -> int {
  if q.cap < 1 || len(q.data) != q.cap || limit < 1 || limit > q.cap { return 0 }
  q.limit = limit
  return 1
}

/// Returns the active overflow policy (`0`, `1`, or `2`) of `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — overflow policy code
pub fn pipe_policy(q: PipeQueue) -> int { return q.policy }

/// Updates the overflow `policy` (`0..2`) on `q`.
///
/// ## Params
/// - `q: PipeQueue` — mutable queue
/// - `policy: int` — `0` (reject), `1` (drop newest), or `2` (drop oldest)
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid queue or invalid policy
pub fn pipe_set_policy(mut q: PipeQueue, policy: int) -> int {
  if q.cap < 1 || len(q.data) != q.cap || policy < 0 || policy > 2 { return 0 }
  q.policy = policy
  return 1
}

/// Returns total items accepted into `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — cumulative pushed item count
pub fn pipe_pushed(q: PipeQueue) -> int { return q.pushed }

/// Returns total items popped from `q`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — cumulative popped item count
pub fn pipe_popped(q: PipeQueue) -> int { return q.popped }

/// Returns total items dropped by `q` overflow policies.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `int` — cumulative dropped item count
pub fn pipe_dropped(q: PipeQueue) -> int { return q.dropped }

/// Returns a unified counters snapshot of `q` as `[pushed, popped, dropped, queued]`.
///
/// ## Params
/// - `q: PipeQueue` — target queue
///
/// ## Returns
/// - `i64_buf` — four counters: accepted pushes, pops (processed), overflow drops, currently queued
pub fn pipe_stats(q: PipeQueue) -> i64_buf {
  mut out = i64_buf(4)
  out[0] = q.pushed
  out[1] = q.popped
  out[2] = q.dropped
  out[3] = q.count
  return out
}

/// Pushes `value` into `q`, enforcing high-water `limit` and overflow policy.
///
/// ## Params
/// - `q: PipeQueue` — mutable target queue
/// - `value: float` — scalar value to enqueue
///
/// ## Returns
/// - `int` — `1` if accepted or dropped silently under policy `1`/`2`
///
/// ## Errors
/// - `0` — invalid queue or rejected because queue is full under policy `0`
pub fn pipe_push(mut q: PipeQueue, value: float) -> int {
  if q.cap < 1 || len(q.data) != q.cap || q.head < 0 || q.head >= q.cap || q.count < 0 || q.count > q.cap || q.limit < 1 || q.limit > q.cap { return 0 }
  if q.count >= q.limit {
    if q.policy == 0 { return 0 }
    if q.policy == 1 {
      q.dropped += 1
      return 1
    }
    let drop = q.count - q.limit + 1
    mut nh = q.head + drop
    if nh >= q.cap { nh -= q.cap }
    q.head = nh
    q.count -= drop
    q.dropped += drop
  }
  mut tail = q.head + q.count
  if tail >= q.cap { tail -= q.cap }
  q.data[tail] = value
  q.count += 1
  q.pushed += 1
  return 1
}

/// Pushes `value` into `q` only if cancellation token `ct` is still active.
///
/// ## Params
/// - `q: PipeQueue` — mutable target queue
/// - `value: float` — scalar value to enqueue
/// - `ct: CancelToken` — cancellation guard
///
/// ## Returns
/// - `int` — `1` on push success
///
/// ## Errors
/// - `0` — token cancelled or `pipe_push` rejected
pub fn pipe_push_ct(mut q: PipeQueue, value: float, ct: CancelToken) -> int {
  if cancel_check(ct) { return 0 }
  return pipe_push(q, value)
}

/// Pops the oldest value from `q` into `out[pos]`.
///
/// ## Params
/// - `q: PipeQueue` — mutable queue
/// - `out: f64_buf` — destination buffer
/// - `pos: int` — element index in `out` to overwrite
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid or empty queue, or out-of-bounds `pos`
pub fn pipe_pop_into(mut q: PipeQueue, mut out: f64_buf, pos: int) -> int {
  if q.cap < 1 || len(q.data) != q.cap || q.head < 0 || q.head >= q.cap || q.count < 1 || q.count > q.cap { return 0 }
  if pos < 0 || pos >= len(out) { return 0 }
  out[pos] = q.data[q.head]
  mut nh = q.head + 1
  if nh >= q.cap { nh = 0 }
  q.head = nh
  q.count -= 1
  q.popped += 1
  return 1
}

/// # Pipeline Queue Builder (`PipeQueueBuilder`)
///
/// Fluent configuration builder for `PipeQueue` (`pipe_with_cap`, `pipe_with_policy`, `pipe_with_limit`, `pipe_build`).
///
/// ## Fields
/// - `cap: int` — requested ring buffer capacity
/// - `policy: int` — overflow mode (`0`, `1`, or `2`)
/// - `limit: int` — soft high-water limit (`<= 0` defaults to `cap`)
struct PipeQueueBuilder { cap: int, policy: int, limit: int }

/// Starts a fluent `PipeQueue` builder with ring capacity `cap`.
///
/// ## Params
/// - `cap: int` — ring buffer capacity
///
/// ## Returns
/// - `PipeQueueBuilder` — default queue builder (`policy = 0`, `limit = cap`)
pub fn pipe_builder(cap: int) -> PipeQueueBuilder {
  return PipeQueueBuilder { cap: cap, policy: 0, limit: cap }
}

fn _pipe_build_impl(b: PipeQueueBuilder) -> PipeQueue {
  mut q = pipe_queue(b.cap, b.policy)
  if q.cap > 0 && b.limit > 0 && b.limit < q.cap {
    pipe_set_limit(q, b.limit)
  }
  return q
}

derive_builder_with!(PipeQueueBuilder, pipe, PipeQueue, _pipe_build_impl)

/// # Cancellation Token Builder (`CancelBuilder`)
///
/// Fluent configuration builder for `CancelToken` (`cancel_with_budget`, `cancel_with_timeout`, `cancel_build`).
///
/// ## Fields
/// - `budget: int` — maximum byte quota (`0` = unlimited)
/// - `timeout: int` — relative timeout in ms (`<= 0` = no deadline)
struct CancelBuilder { budget: int, timeout: int }

/// Starts a fluent `CancelToken` builder.
///
/// ## Returns
/// - `CancelBuilder` — empty builder
pub fn cancel_builder() -> CancelBuilder {
  return CancelBuilder { budget: 0, timeout: 0 }
}

fn _cancel_build_impl(b: CancelBuilder) -> CancelToken {
  let cap = if b.budget < 0 { 0 } else { b.budget }
  let dl = if b.timeout > 0 {
    let clamped = if b.timeout > 1000000000000 { 1000000000000 } else { b.timeout }
    clock_ns() + clamped * 1000000
  } else {
    0
  }
  return CancelToken { cancelled: 0, budget_bytes: cap, used_bytes: 0, has_parent: 0, deadline_ns: dl }
}

derive_builder_with!(CancelBuilder, cancel, CancelToken, _cancel_build_impl)

