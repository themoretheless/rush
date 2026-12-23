# GPU: kernels from RIR, launch, memory

One lowering for all machines: the body of `par(gpu) for` becomes an ordinary RIR function (closures expanded, checks in place, generics concrete), and the
GPU back ends translate this function. Facts and measurements: research report w-gpu.md. Language side: spec/06 section 6.5.

## 1. The kernel function

`func @name$gpu(i64 x, i64 y, i64 z, i64 env)`: indices of the round, address of the environment. All functions it calls are expanded or belong to the same module and are not recursive. The module passed to a GPU back end contains only what the kernel reaches. Allowed operations: all scalar
integer and float operations, comparisons, selects, loads and stores of all formats, `slot`, checks and traps, atomics on `i32` (and `i64` where the machine has them), `callx` of the mathematical functions in section 5. Vector operations are not used (the lowering for the GPU keeps lanes off).

Environment: a block of at most 4 KiB: captured numbers by value; for each captured run, list, tensor its address and lengths. The front end gives the list of offsets that hold addresses, with the bytes behind each and how they are used; the launcher translates them for the device. Data behind these addresses contains no further addresses (checked by the front end, `E0712`).

From the lowering to the back end goes a table (`GpuKernels` in `compiler/gpu_blob.r`), one row for each loop: `gpu_kernel_add(ks, function, always, rounds)`, then `gpu_kernel_field(ks, offset, name, is_address)` for its environment; every address must be there, a name is what
`rush kernel` shows. After the lowering `msl_kernels(ks, m)` or `ptx_kernels(ks, m)` replaces the functions by read-only data `NAME$kernel` and makes the record `NAME$launch` the loop is launched with. So no kernel reaches the back end for the processor.

## 2. Address spaces

An address in a kernel comes from the environment (device memory) or from `slot` (memory of the thread). The back end follows the values: `add`, `select`, `phi` keep the space; mixing both is an error of the front end (`ice`).

## 3. Checks

`chk`, `chkidx`, checked arithmetic, `trap`: if the condition fails, the thread enters the failure into the trap record of the launch and ends; it stores nothing after that. The host sees the record after the launch and fails the task with the same message as on the CPU.

**Trap record**: five 64-bit words, all ones before the launch: check, left (low, high half), right (low, high half). Checks are numbered from 0 in the text of a kernel, so the text does not depend on the rest of the program; the data of the kernel says which place in the source each one belongs to. Each word holds the linear round number in its upper 32 bits and 32 bits of data in the lower ones, and is changed only by an atomic minimum, so all five belong to the lowest failing round. (Round number first and data after it, as an earlier version of this text had it, mixes two rounds: measured in 384 of 400 launches.)
A launch has fewer than 2^32 - 1 rounds; longer loops are cut. Machines without a 64-bit minimum (before Apple8): 32-bit words with 24 bits of round number and 8 bits of data, launches of at most 2^24 - 1 rounds.

Conventions that all back ends share:

- **Linear round number** = `(z * ny + y) * nx + x`: `x` is the fastest index. The failing round with the lowest number is reported, whatever the order of the threads was. Rounds that do not fail run to their end; what they wrote stays. When a launch is cut into parts, the parts behind one with a failed check do not start.
- `left` and `right` are the operands of the check as `i64`: index and length for `chkidx`; both operands for checked arithmetic (`i32` operands sign extended for `s…t`, zero extended for `u…t`); for `chk` whose condition is an `icmp` the operands of this comparison (extended in the same way by the signedness of the condition; `eq`, `ne` as signed); otherwise 0. `trap` has 0 and 0.
- `chkidx` is exact for a negative length as well: it fails unless `0 <= i < n`.
- `extent` and the flags `ro nt any tag` change nothing.
- Addresses are naturally aligned for each access (a multiple of the size of the format). Neither Metal nor PTX defines anything else; the front end must not make kernels that read packed fields with wider loads.
- Atomics of kernels are relaxed and act between the rounds of one launch (scope = the device); `fence` is a full fence in this scope. Atomics on memory of a `slot` are ordinary operations.
- Each of `nx`, `ny`, `nz` is below 2^31, so the back ends may treat `x`, `y`, `z` as non-negative numbers of 31 bits. A longer range is passed as two indices: `i = y * 2^30 + x`.
- The environment is read only inside a kernel.

## 4. Launch

One call launches a loop, one call waits:

| routine (C convention) | |
| --- | --- |
| `rt_gpu_loop(record, env, env_bytes, rows, nrows, nx, ny, nz) -> 1 or 0` | 1 = launched; 0 = there is no GPU, the loop is too small for it, or the compiler of the vendor breaks down on the text (it does on some correct ones), so the processor runs it now. `record` is `NAME$launch`: four words, 0 (later the handle), address and bytes of `NAME$kernel`, 1 = `par(gpu: always)` |
| `rt_gpu_wait()` | waits for all launches of the task; when a check has failed the task fails with it. A load and a branch when nothing is pending |
| `rt_gpu_send()` | what is pending begins now, for a task that has other work before it waits |

Below them, for `rush kernel`, tests and tools:

| | |
| --- | --- |
| `rt_gpu_archive(folder)` | keeps compiled kernels as files in this folder, 0 = nowhere, which is the beginning. A program without it still profits from the system's own memory, but waits 5 to 20 ms for the first kernel instead of 1. The folder exists and belongs to the user alone: what lies there runs on the GPU. A damaged file, or one that others may write, is compiled anew |
| `rt_gpu_open() -> 0 or 1`, `rt_gpu_why() -> C string` | device and queue; loads the framework with `dlopen`, so programs without GPU code do not depend on it. Why there is no GPU |
| `rt_gpu_kernel(blob, bytes) -> handle` | the same data gives the same handle (table by a 128-bit hash). The compiler of the vendor runs at the first launch; its message is the text of the failure |
| `rt_gpu_launch(handle, env, env_bytes, rows, nrows, nx, ny, nz)` | launches whatever the size of the loop is |
| `rt_gpu_status(out) -> 0..3` | waits like `rt_gpu_wait` and says how it went: 1 = a check failed (`out`: row of its site, left, right, x, y, z, number of the check), 2 = the GPU did not finish, 3 = the task shall end and the rest of a launch did not run |
| `rt_gpu_plan(handle, env, env_bytes, nx, ny, nz, out) -> level` | which text a launch would take; operations of a round, whether that is a guess, launches pending |
| `rt_gpu_worth(handle, env, env_bytes, nx, ny, nz) -> 0 or 1` | the question `rt_gpu_loop` asks |
| `rt_gpu_keep(address, bytes)` `[2]` | nobody changes these bytes any more: a card with its own memory copies them once and keeps them until their block goes |
| `rt_gpu_off()` | no GPU for this process: `rush run --no-gpu` calls it before the program begins |
| `rt_gpu_name(out, room) -> bytes` | the name as text |
| `rt_gpu_info(out)` | 7 words: name, bytes it can use at the same time, shared memory, threads of a group, maker, 1 = no 64-bit minimum, bytes of its memory |
| `rt_gpu_stats(out)` | 5 words since the beginning: loops launched, rounds, bytes copied, ns the GPU worked, bytes of memory it can reach now. All 0 when nothing opened the GPU |

**A launch** returns at once. The environment is copied; a row of `rows` (24 bytes: offset in the environment, bytes behind the address, mode: 1 read, 2 written, 4 all of it is overwritten) lets the launcher translate the address. An address 0 or 0 bytes stay as they are. Launches of a task run in the order
of the program as far as they touch the same memory; those of several tasks share a command buffer. The GPU begins when about 0.5 ms of work is there, when 64 launches are pending, or when somebody waits.
Memory of regions is shared without a copy: a block becomes visible to the device at its first use and stays so. Everything else (frames, constants, variables of the program) is copied at the launch, or shared by whole pages from 64 KiB on, and copied back by `rt_gpu_wait`. So **a frame that a kernel only reads may change
or end at once**, all other memory of a launch has to wait for `rt_gpu_wait`. Addresses of one launch may overlap.

**The data of a kernel** (`compiler/gpu_blob.r`): up to three texts for the compiler of the vendor, which differ in what they assume about the numbers of the launch, and for each a small program over the environment and nx, ny, nz (`gpu_range.r`) that says whether this holds: 32-bit indices, checks that cannot fail. The launcher
takes the first text whose program holds; the last one always does. The last row of a program is the number of operations of a round. With it the launcher decides whether a loop is worth a launch (10^7 operations; 5 * 10^5 when the task has launches pending, because then the results stay where they are) and how long
a launch will take, with the time of an operation that it has measured for this kernel. A launch of more than about 100 ms is cut along its last axis into parts, and between them a task can be stopped. The places of the checks in the source stand in a small information block of the kernel (docs/runtime.md section 3).

**Failures.** Whoever fails while launches are pending waits for them first (`rt_fail_hook` of the runtime), since they use its memory. After `fork` only the parent has a GPU.

**Where the front end waits.** After a launch the lowering is in the state "pending" with the set of places that the launches write, those they read, and the regions they use. `rt_gpu_wait` stands before the first statement that reads or changes a written place or changes a read one (except frames that are only read), before a call that could, before an effect, before a region in the set ends or is emptied (also at the end of a loop round),
and at the return of the function unless only regions of the caller are used and the caller knows it (effect `gpu` of the callee: the caller is pending after the call). Joins unite the states; at the head of a loop with launches in its body "pending" is assumed. The first version may wait before every statement that is not a launch.

**Cards with memory of their own** `[2]`: the launcher copies the ranges of the rows with mode 1 to the card unless it has them, and `rt_gpu_wait` copies the written ones back, unless the next user is another launch. `gpu.keep(x)` marks a value that nobody changes any more: copied once. No page faults, no managed memory.

**What a launcher needs from the others** (written down for `compiler/cuda.r`, whose head says which of its functions stands behind which routine):

- In programs `runtime/arm64/cuda.S` launches, the twin of `gpu.S` for ARM64 Linux with the same routines (common part: `gpu_shared.inc`, `gpu_launch.inc`); `rt_gpu_maker` says whose texts it takes, and `gpu_start.r` makes those. It holds its lock only while something is handed to the driver. What follows is about `cuda.r`, which tools and tests use.
- `ptx_kernels(ks, m)` (`ptx_unit.r`) makes the data of the kernels. `cuda_blob` stands behind `rt_gpu_kernel`, `cuda_loop` behind `rt_gpu_loop` and `rt_gpu_launch`, `cuda_wait` with `cuda_site` behind `rt_gpu_status`.
- One thread at a time: the runtime holds a lock around every call.
- A launch may wait by itself: for the first part of a kernel whose speed is not known yet, between the parts of a long launch (there it asks the runtime whether the task has to end), when 100 ms of work or 64 calls are pending, and when the memory of the card is full.
- All launches of all tasks since the last wait are one batch. Who waits first ends it; the verdicts for the others are kept until they ask, with the results of `rt_gpu_status`.
- A task that fails or is cancelled still waits for its launches before its frames and regions go: results arrive there.
- Mode 4 has to be true: when the kernel has no checks the old bytes are never copied to the card, so an element that no round writes comes back as rubbish.
- The word of a block (`rt_block_of`) is not 0 while the card has something for it; then the hook runs before the block goes.

**Reductions** (docs/lanes.md section 1): light bodies: grid 32 x blocks, one number for each lane of each block, joined on the CPU. Heavy bodies: one thread for each round leaves its value, a second kernel behind a barrier in the same command buffer adds them with the grid 32 x blocks; at most 2^22 rounds in one launch.

## 5. Bits

- A subnormal `f32` counts as zero in a kernel: Metal and CUDA (`.ftz`) do it in hardware (Apple11 and later need `clamp` of the result, to be measured), the CPU version runs with FPCR.FZ set (`rt_par`, bit 62 of `grain`), functions carry `ftz`.
- Metal: safe math, `#pragma METAL fp contract(off)`, `fma()` where the RIR has `fma`, `precise::sqrt` (the plain one is not exact), `1 / precise::sqrt(x)` for `rsqrt`, `fmin` and `fmax` on operands whose subnormals are replaced by zero, with equal operands joined by OR (min) or AND (max) of their bits. PTX: `add.rn.ftz mul.rn.ftz fma.rn.ftz div.rn.ftz sqrt.rn.ftz`, never a form without `.rn`
  (the assembler may fuse those), never `.approx`.
- The functions of `math` are Rush code made of `+ - * / fma`, comparisons and conversions in `f32` and `i32`, and reach the kernel as ordinary RIR. `callx pure` is allowed only for `sqrtf floorf ceilf truncf roundf fminf fmaxf fmaf`, which are exact. So a kernel gives the bits of the CPU, and tests compare without tolerance.
- No `f64` in a kernel (`E0711`), except to copy it.

## 6. Files

`compiler/gpu_common.r` (expansion of calls, address spaces), `gpu_range.r`, `gpu_narrow.r`, `gpu_bound.r` (ranges of integers, 32-bit arithmetic, checks decided before the launch, loops without a limit), `gpu_shape.r` (structured control flow), `gpu_out.r` (cuts the body of a loop out of the RIR of its function; `gpu_out_table` makes the row for `ptx_kernels` and `msl_kernels`), `gpu_blob.r` (data of a kernel, table of the kernels of a program),
`msl.r`, `msl_expr.r`, `msl_unit.r` (Metal shading language), `ptx.r`, `ptx_ops.r`, `ptx_flow.r` (PTX for sm_80 and later), `ptx_unit.r` (all kernels of a program), `cuda.r`, `cuda_run.r`, `cuda_blob.r` (launch through the library of the CUDA driver), `runtime/arm64/gpu.S` (launch through `objc_msgSend`), `runtime/arm64/cuda.S` (through the library of the CUDA driver), `tests/gpu/` with kernels as RIR text: the interpreter of RIR gives the expected memory, Metal and an interpreter of PTX have to give the same. `tests/gpu/ptxi/` is this interpreter, which also refuses what is not valid PTX, `tests/gpu/fakecuda/` an imitation of the driver library that runs kernels in it. `tests/gpu/card/check.rush` with `cases.xz` checks a real card of NVIDIA. How: docs/cuda-check.md.

## 7. Good kernels

What the lowering can do for speed (measured on an M4 Max, docs in the report w-gpu.md):

- Leave the checks in. `0 <= i < n` with `i` made of x, y, z, loop counters, constants and numbers of the environment is decided before the launch and costs nothing; one that stays costs up to twice the time of a small loop body. Pass every length as a number of its own beside the address.
- Indices as `i64` are fine: they become 32-bit when the launch shows that they fit (a 64-bit multiplication costs four times as much, a division 2.6 times).
- Loops with one counter, a constant step and a limit from the environment need no counter of rounds.
- What a round adds up is a phi, not memory. No lanes, no unrolling: the compiler of the vendor does both.
- A division by a number that is not constant costs 10 to 25 multiplications.

## Ends of kernels

A kernel cannot be stopped from outside. Every thread therefore counts the rounds of all loops whose number the compiler cannot bound before the launch (counted loops with constant or environment limits below 2^24 in total need no counter). The counter is a part of the condition of the loop, not a `break` of its own
(measured: 5 to 16 percent instead of 68). After 2^24 rounds (`par(gpu, rounds: n)`) the thread writes the trap record (kind 16, "a kernel ran more than n rounds") and leaves. The launcher cuts a launch that would take longer than about 100 ms (measured on the first part) into parts along the last axis,
so that a cell can be stopped in between. `workgroup` memory begins as zero.


## From the loop to the launch

1. `low_gpu.r` (lowering). `par(gpu) for` is written twice: in order, which the kernel is cut out of, and for the threads (`par_go`). In front stands a condition that is 0, so without any kernel the threads run. In front of the first form the lowering writes down how many bytes every captured list, run, tensor and variable has (`spans`). Files, output, time, tasks in the body: `E0710`.
2. `gpu_out.r` cuts the innermost body into `NAME$gpu(x, y, z, env)`. Arrays and structures that only the round uses become slots of the kernel. A way that ends in `rt_panic` becomes a check that fails at the same place (its text is not put together).
3. `gpu_whole` (`gpu_start.r`) expands all calls. Regions that nobody uses go, blocks of a constant size whose address stays in the turn of the loop that took them become slots (`gpu_frames`), loads of an address from a structure of the function around become fields of the environment. Then it is known which fields are addresses; they are followed through additions, phis and the frame of the round. An address that comes from other memory is `E0712`, taking memory `E0713`, `f64` `E0711`.
4. `msl_kernels` makes the data, and `gst_wrap` puts environment, rows and `rt_gpu_loop` in front of the loop; 1 = launched; 0 = the threads.
5. `gpu_waits` (`gpu_wait.r`) writes the waits for all functions together: a data flow forwards over the blocks, "is a launch pending here". It waits in front of the first instruction that may see or change memory of a kernel or that does something outside; variables and arrays of the frame that no kernel writes count as harmless, checks too, for a kernel that failed before wins over them (`rt_gpu_leave`). A function that launches returns while its launches are pending when all its callers are known. 1000 dependent launches of 100,000 rounds: 2 to 8 ms, with a wait behind each one about 100 ms.

**Totals**: `low_total.r`, docs/lanes.md.

**Long launches** are cut into parts of about 100 ms by the measured price of an operation (25 ms when a loop has no known end), but never below the number of rounds that fills the GPU, 819 for each core: a part lasts as long as its longest round, so smaller ones only leave cores empty. A launch of a kernel with open loops that is expected to take more than 6 ms measures the price again with its first part, because it may do a hundred times more than the one before.

A line `note: this loop runs on the processor: ...` names a limit of the compiler: the greatest with its place, totals in loops over several ranges or of `f64`, memory whose size is not known in front of the loop. `rush --no-gpu` leaves all of it out.

## Windows

`runtime/arm64/window.S` serves the module `window`. AppKit is loaded by the first `rt_window_open`; its basics of messages are shared with the launcher (`objc.inc`). Everything happens on the first thread of the process, which runs `main`.

| | |
| --- | --- |
| `rt_window_open(title, bytes, width, height) -> handle` | above 0; -1 = another thread, -2 = no GPU or no AppKit, -3 = eight windows are open |
| `rt_window_next(handle, out) -> 1 or 0` | sleeps until the screen takes the next picture, takes all events; `out` is described by `FRAME_*` in the file. 0 = closed: by its button, Command W or Q, Quit in the Dock (the program ends its loop itself) |
| `rt_window_text(handle, out, room) -> bytes` | what was typed since the frame before |
| `rt_window_present(handle, pixels, width, height) -> 0..2` | a small kernel reads the pixels where they lie (from 64 KB on, when they begin at a multiple of 4) and writes them into the picture of the layer; when it returns, the memory belongs to the program again. 2 = through a copy, 0 = not shown |
| `rt_window_close(handle)` | |

The variable `RUSH_WINDOW` is for tests: `quiet` = behind the other windows, without the keyboard and without a place in the Dock, `hidden` = on no screen.
