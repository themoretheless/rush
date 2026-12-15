// Bounded backpressure ring queues and hierarchical cancellation/budget tokens.
struct CancelToken {priv cancelled:int, priv budget_bytes:int, priv used_bytes:int, priv parent:CancelToken, priv has_parent:int, priv deadline_ns:int}
struct PipeQueue {priv data:f64_buf, priv head:int, priv count:int, priv cap:int, priv limit:int, priv policy:int, priv pushed:int, priv popped:int, priv dropped:int}

fn cancel_token(budget_bytes:int) -> CancelToken {
  let cap=if budget_bytes<0 {0} else {budget_bytes}
  return CancelToken{cancelled:0,budget_bytes:cap,used_bytes:0,has_parent:0,deadline_ns:0}
}
fn cancel_child(mut parent:CancelToken, budget_bytes:int) -> CancelToken {
  let cap=if budget_bytes<0 {0} else {budget_bytes}
  return CancelToken{cancelled:0,budget_bytes:cap,used_bytes:0,parent:parent,has_parent:1,deadline_ns:0}
}
fn cancel_timeout(ms:int) -> CancelToken {
  if ms<=0 {return CancelToken{cancelled:1,budget_bytes:0,used_bytes:0,has_parent:0,deadline_ns:0}}
  let clamped=if ms>1000000000000 {1000000000000} else {ms}
  return CancelToken{cancelled:0,budget_bytes:0,used_bytes:0,has_parent:0,deadline_ns:clock_ns()+clamped*1000000}
}
fn cancel_after(mut parent:CancelToken, ms:int) -> CancelToken {
  let clamped=if ms>1000000000000 {1000000000000} else {ms}
  let dl=if ms<=0 {0} else {clock_ns()+clamped*1000000}
  let cancelled=if ms<=0 {1} else {0}
  return CancelToken{cancelled:cancelled,budget_bytes:0,used_bytes:0,parent:parent,has_parent:1,deadline_ns:dl}
}
fn cancel_trigger(mut t:CancelToken) -> int {
  t.cancelled=1
  return 1
}
fn cancel_check(t:CancelToken) -> int {
  mut cur=t
  mut hops=0
  while hops<32 {
    if cur.cancelled {return 1}
    if cur.budget_bytes>0 && cur.used_bytes>cur.budget_bytes {return 1}
    if cur.deadline_ns>0 && clock_ns()>=cur.deadline_ns {return 1}
    if !cur.has_parent {return 0}
    cur=cur.parent
    hops+=1
  }
  return 1
}
fn cancel_can_charge(mut t:CancelToken, bytes:int) -> int {
  mut cur=t
  mut hops=0
  while hops<32 {
    if cur.budget_bytes>0 && bytes>cur.budget_bytes-cur.used_bytes {
      cur.cancelled=1
      return 0
    }
    if !cur.has_parent {return 1}
    cur=cur.parent
    hops+=1
  }
  return 1
}
fn cancel_apply_charge(mut t:CancelToken, bytes:int) -> int {
  mut dst=t
  mut d=0
  while d<32 {
    dst.used_bytes+=bytes
    if !dst.has_parent {return 1}
    dst=dst.parent
    d+=1
  }
  return 1
}
fn cancel_charge(mut t:CancelToken, bytes:int) -> int {
  if cancel_check(t) || bytes<0 {return 0}
  if !cancel_can_charge(t,bytes) {return 0}
  return cancel_apply_charge(t,bytes)
}
fn cancel_budget(t:CancelToken) -> int {return t.budget_bytes}
fn cancel_set_budget(mut t:CancelToken, budget_bytes:int) -> int {
  if budget_bytes<0 {return 0}
  t.budget_bytes=budget_bytes
  return 1
}
fn cancel_used(t:CancelToken) -> int {return t.used_bytes}

// policy: 0 = reject when full (backpressure), 1 = drop_newest, 2 = drop_oldest.
fn pipe_queue(cap:int, policy:int) -> PipeQueue {
  if cap<1 || cap>33554432 || policy<0 || policy>2 {
    return PipeQueue{data:f64_buf(0),head:0,count:0,cap:0,limit:0,policy:0,pushed:0,popped:0,dropped:0}
  }
  mut buf=f64_buf(cap)
  if len(buf)!=cap {
    return PipeQueue{data:f64_buf(0),head:0,count:0,cap:0,limit:0,policy:0,pushed:0,popped:0,dropped:0}
  }
  return PipeQueue{data:buf,head:0,count:0,cap:cap,limit:cap,policy:policy,pushed:0,popped:0,dropped:0}
}
fn pipe_len(q:PipeQueue) -> int {
  if q.cap<1 || len(q.data)!=q.cap || q.count<0 || q.count>q.cap {return -1}
  return q.count
}
fn pipe_cap(q:PipeQueue) -> int {return q.cap}
fn pipe_limit(q:PipeQueue) -> int {return q.limit}
fn pipe_set_limit(mut q:PipeQueue, limit:int) -> int {
  if q.cap<1 || len(q.data)!=q.cap || limit<1 || limit>q.cap {return 0}
  q.limit=limit
  return 1
}
fn pipe_policy(q:PipeQueue) -> int {return q.policy}
fn pipe_set_policy(mut q:PipeQueue, policy:int) -> int {
  if q.cap<1 || policy<0 || policy>2 {return 0}
  q.policy=policy
  return 1
}
fn pipe_pushed(q:PipeQueue) -> int {return q.pushed}
fn pipe_popped(q:PipeQueue) -> int {return q.popped}
fn pipe_dropped(q:PipeQueue) -> int {return q.dropped}
fn pipe_push(mut q:PipeQueue, value:float) -> int {
  if q.cap<1 || len(q.data)!=q.cap || q.head<0 || q.head>=q.cap || q.count<0 || q.count>q.cap || q.limit<1 || q.limit>q.cap {return 0}
  if q.count>=q.limit {
    if q.policy==0 {return 0}
    if q.policy==1 {
      q.dropped+=1
      return 1
    }
    while q.count>=q.limit {
      q.head=(q.head+1)%q.cap
      q.count-=1
      q.dropped+=1
    }
  }
  let tail=(q.head+q.count)%q.cap
  q.data[tail]=value
  q.count+=1
  q.pushed+=1
  return 1
}
fn pipe_push_ct(mut q:PipeQueue, value:float, ct:CancelToken) -> int {
  if cancel_check(ct) {return 0}
  return pipe_push(q,value)
}
fn pipe_pop_into(mut q:PipeQueue, mut out:f64_buf, pos:int) -> int {
  if q.cap<1 || len(q.data)!=q.cap || q.head<0 || q.head>=q.cap || q.count<1 || q.count>q.cap {return 0}
  if pos<0 || pos>=len(out) {return 0}
  out[pos]=q.data[q.head]
  q.head=(q.head+1)%q.cap
  q.count-=1
  q.popped+=1
  return 1
}
