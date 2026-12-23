// Start of a process, one argument read, one line printed. Subtracted from every other workload.
// args: seed
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
arg(0)
