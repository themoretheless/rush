# Checking the CUDA side on a real card

The kernels agree on one real card (section 1). The launcher has only run on an imitation of the driver so far, on no ARM64 Linux machine with a
card. If you have a card of NVIDIA from 2020 or later (sm_80) with driver 525 or later, you can add to that.

## 1. The kernels: any machine, Linux or Windows

Copy two files into one folder: `tests/gpu/card/check.rush` and `tests/gpu/card/cases.xz` (1.1 MB). With a `rush` for the machine,
`rush --allow fs.read --allow fs.write --allow proc --allow env check.rush cases.xz` does everything by itself (it needs `cc` and `xz`).
Without one, the part of `check.rush` that talks to the driver can be taken out and compiled alone; that
needs a C compiler and `xz`, no toolkit of NVIDIA.

Linux:

    xz -dk cases.xz
    sed -n '/^const HELPER_C/,/^"""$/p' check.rush | sed '1d;$d' >check.c
    cc -O2 check.c -o check -ldl
    ./check cases

Windows, in PowerShell, with the `xz` that comes with Git and clang from LLVM:

    & "$env:ProgramFiles\Git\mingw64\bin\xz.exe" -dk cases.xz
    ((Get-Content -Raw check.rush) -split '"""')[1] | Set-Content check.c
    & "$env:ProgramFiles\LLVM\bin\clang.exe" -O2 check.c -o check.exe
    .\check.exe cases

It gives 289 launches to the driver, each whole and in two parts, and compares every byte with the expected memory. A line `DIFFERENT` tells of every
launch that is wrong. The line with `#` counts: launches done (578 is all), as expected, with other bits of NaN (no mistake), different. When it ends with
status 3, the driver failed and the process could not go on: `check cases "" N` continues, N is the first number behind the last `#`. `check cases WORD`
repeats the cases whose name contains the word. **Send back all of its output**, also when nothing differs.

Results so far:

| card | driver | system | done | as expected | other NaN | different |
| --- | --- | --- | --- | --- | --- | --- |
| GeForce RTX 5090 (sm_120) | 13050 | Windows x86-64 | 578 | 524 | 54 | 0 |

**At the limit 2^-126**, the smallest normal number, the manual leaves open what `.ftz` does with a result a hair below. The last line of the output tells.
The RTX 5090 rounds to 24 bits first and flushes then: 2^-126 (1 - 2^-24), which has 24 bits, becomes zero; 2^-126 (1 - 2^-26) becomes 2^-126, in `mul` and
in `fma`. `tests/gpu/ptxi` gives zero for both, like the processors of ARM, which flush before they round. So here a card and an ARM processor can differ.

## 2. The launcher in programs: ARM64 Linux with a card (Grace, DGX Spark, Jetson)

`runtime/arm64/cuda.S` runs only there; for x86-64 there is no launcher yet. You need the repository and a `rush` built for ARM64 Linux.

    for p in matmul spheres functions stencil own tree totals loss picture; do echo "$p: $(rush tests/gpu/rush/$p.rush 2>&1 | tail -1)"; done

Each program compares the GPU with the processor by itself. Right is `0 wrong, N launches` with N of at least 1; without launches the GPU was not used. These
three have to end with status 101 and the text behind them: `index` (index 700 is outside 0..8), `total_fails` (index 140002), `total_overflow` (addition overflows).
**Send back** the output of all twelve, `nvidia-smi`, and `uname -a`. When a program stops with "the GPU stopped a kernel", its message has the number
of the driver's error; that number matters most.
