# The compiler compiled by itself

`rush tools/make.rush self FOLDER` writes the sources as a package of Rush 2 (`FOLDER/c`) and the library it needs (`FOLDER/std`). Then:

```
build/rush check --unproved --std FOLDER/std FOLDER/c
build/rush build --unproved --std FOLDER/std -o FOLDER/rush1 FOLDER/c
```

The files of `compiler/` stay in the part of the language that Rush 1 reads (`compiler/base.r`). `tools/self.rush` changes what differs in the text:

- `i64_buf(n)`, `u8_buf(n)` become `i64_new(n)`, `u8_new(n)`; `s[i]` of a text is a byte, `str_at(s, i)`; a changed argument gets its `mut` at the call.
- Sums that wrap on purpose are written with `+% -% *%`. `compiler/self/wraps.txt` lists them, each with its reason. A build with `-DR_TELL` (`tools/sub2c.rush`) names every place where a sum wraps or a read leaves its table; what is not in the list is a mistake that Rush 1 hides.
- `compiler/self/host2.rush` has the functions of `host1.r`. A buffer is an address and a length, as in Rush 1: a copy shows the same elements, its memory lives as long as the program. The routines of `tools/host_arm64.S`, on Windows `tools/host_x64.S`, are linked.

Two names for one structure would mean two values in Rush 2. The sources were searched for `let x = a.b` of a structure that is changed afterwards: all places only read, or take the old table before a new one is stored.

Arguments are values in Rush 2, taken in the order in which they are written: `f(g, h(mut g))` gives `f` the `g` from before `h`, where Rush 1 gives it the one that `h` has left. The converter puts `g` behind the others by its name, `f(x: h(mut g), g: g)`, and reads `g.t.d[h(mut g)]` as `at_late(h(mut g), g.t.d)`. `tools/self_order.rush` lists such places.

`tools/make.rush self FOLDER rirc` takes the back end alone, `rushc` the front end alone. The self-compiled back end gives the same optimised modules, machine code and answers of the verifier as the one from the seed for all modules of `tests/rir`, in 0.42 of its instructions, with and without `-m`. Factors of hashes, twelve digits or more, are written with `*%` by the converter itself.

On Windows this is how `rush.exe` is made (docs/windows.md): `tools/make.rush` compiles the sources with the `rush.exe` that is there, lets the new one compute the constants and tables of the library and compiles once more with them inside. The next round gives the same
file byte for byte. The tables belong to the library that lies inside, so they are computed without `--std`: the folder `FOLDER/std` has one file more, `core/host2.rush`. `compiler/self/alone.r` says what this compiler goes without: the server for agents and the sandbox.
