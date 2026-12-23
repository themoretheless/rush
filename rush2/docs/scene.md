# Pictures and moving bodies: how fast, how much memory

Measured on 23 December 2026 on an M4 Max (12 fast cores) with other work on it, load average 57 to 78. The clock says little then, so
the first column is processor time: runs with 6 rounds minus runs with 1, best of three (`python3 tests/std/scene/speed.py`). The other two
are the best of 40 to 200 rounds on the clock (`rush run -m --threads N tests/std/scene/wall.rush`). To be measured again on a quiet machine.

One million triangles (a ball, 888,000 of them in the picture), 1920 x 1080:

| | processor, one core | clock, 1 thread | clock, 12 threads | target |
| --- | --- | --- | --- | --- |
| `object_ids` | 26 ms, 107 M cycles, 618 M instructions | 25 ms | 15.5 ms | 15 ms one core, 4.5 ms all |
| `raster`, 1 sample | 74 ms, 271 M cycles | 65 ms | 20 ms | |
| `raster`, 4 samples | 152 ms, 557 M cycles | 129 ms | 47 ms | |

Where the cycles of `object_ids` went before the last change of the compiler (101 M): corners 19 M, triangles in batches with their tiles 34 M, planes 18 M, edges and pixels 34 M.
Since masks keep the width of their lanes, a row of four pixels is 23 instructions and has nothing superfluous but one check of the
counter; the whole did not get measurably faster by it, so the rows are not what costs most. Next would be the triangles in batches and the planes.
Triangles that look away are drawn on purpose: a mesh that is inside out has to be seen.
Above 4 threads `object_ids` gets no faster here; whether that is memory or the load is open (measured at a load of 190).

`path_trace`, 960 x 540, 64 samples, 6 bounces, at a load of 190: 18 s of processor time; on the GPU, with the same bits, 1.0 s at best, 4 to 5 s mostly.

Memory: a pile of 60 bodies of all forms has its peak of 2.2 MB after 500 steps and after 12,000, one step takes about 0.5 ms; a film of 640 x 360
stays at 11.7 MB for 2 and for 160 pictures. tests/scene.sh checks both. All lists of `World` belong to it and are filled anew; two of them are copied
and not swapped, because with `swap` the compiler took a new list in each step (28 KB).
