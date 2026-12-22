// Every way to wait for another task, about 0.3 s each. make test-idle counts
// the instructions: a waiter that spins costs a core, one that sleeps next to
// none.
async fn slow(ms: int) -> int { io_sleep(ms); return ms }
fn feed(ch: chan) -> int { io_sleep(300); ch.send(7); return 0 }
fn drain(ch: chan) -> int { io_sleep(300); return ch.recv() }

mut empty = chan(4)
let feeder = spawn feed(empty)
let received = empty.recv()
let fed = await feeder

mut full = chan(2)
let drainer = spawn drain(full)
full.send(1); full.send(2); full.send(3)
let drained = await drainer

let first = task_race(slow(300), slow(400))

let task = slow(350)
io_sleep(50)
let awaited = await task

received + fed + drained + first + awaited
