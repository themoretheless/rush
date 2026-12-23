// In the ordinary program there are no attack functions (tests/mcp/probe.r has them for the test build).
fn probe_compile(mut v: Worker) { }
fn probe_call(mut v: Worker, n: int, path: Bytes, h: int) { play_trap(v, n, "name", "there is no such function") }
