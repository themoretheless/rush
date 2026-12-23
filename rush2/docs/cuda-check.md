# Checking the CUDA side on a real card

Kernels and launcher have only run on an imitation of the driver so far. No card, no `ptxas` and no Linux machine has seen them. If you have a card
of NVIDIA from 2020 or later (sm_80) with driver 525 or later, you can close that gap.

## 1. The kernels: any machine, Linux or Windows, Python 3.8

Copy two files into one folder: `tests/gpu/card/check.py` and `tests/gpu/card/cases.xz` (1.1 MB). Nothing is compiled, no toolkit is needed.

    python3 check.py

It gives 289 launches to the driver, each whole and in two parts, and compares every byte with the expected memory. **Send back all of its output**, also
when it says that everything agrees: the first line names card and driver, and the line `at the limit 2^-126` tells something the manual leaves open.
`--only WORD` repeats the cases whose name contains the word. "other NaN" is no mistake.

## 2. The launcher in programs: ARM64 Linux with a card (Grace, DGX Spark, Jetson)

`runtime/arm64/cuda.S` runs only there; for x86-64 there is no launcher yet. You need the repository and a `rush` built for ARM64 Linux.

    for p in matmul spheres functions stencil own tree totals loss picture; do echo "$p: $(rush tests/gpu/rush/$p.rush 2>&1 | tail -1)"; done

Each program compares the GPU with the processor by itself. Right is `0 wrong, N launches` with N of at least 1; without launches the GPU was not used. These
three have to end with status 101 and the text behind them: `index` (index 700 is outside 0..8), `total_fails` (index 140002), `total_overflow` (addition overflows).
**Send back** the output of all twelve, `nvidia-smi`, and `uname -a`. When a program stops with "the GPU stopped a kernel", its message has the number
of the driver's error; that number matters most.
