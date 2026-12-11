# `rush` — 100% Pure ARM64 Assembly Native Engine for Rush

Полностью автономный нативный движок Rush на чистом ARM64 assembly (`.S`) для Apple Silicon без единого `.c`-файла и без зависимости от Rust. Единственная системная библиотека при линковке — `/usr/lib/libSystem.B.dylib`.

## Архитектура и файлы

- `src/defs.inc` — системные константы macOS ARM64 (`SYS_MAP_JIT_FLAGS`, `SYS_PROT_RWX`, `SYS_CLOCK_MONOTONIC_RAW`), смещения структур (`RushWorkDeque`, `RushTaskGroup`, `RushJitTask`, `RushChannel`, `RushToken`, `RushAsmBuf`, `RushAsmStr`, `RushAsmResult`), коды токенов и типов.
- `src/io.S` — системный I/O (`_write`, `_open`/`_lseek`/`_read`), форматирование чисел (`i64`, `u64`, `f64`, hex), монотонное время (`_clock_gettime_nsec_np`) и рапорт ISA (`_rush_isa_report`).
- `src/simd.S` — векторизованное сканирование лексера (`_rush_simd_skip_ws`, `_rush_simd_scan_ident` через NEON 16B `cmeq` + `shrn` + `rbit`/`clz`), векторная математика NEON (`_rush_simd_vec4_dot`, `_rush_simd_vec4_add`, `_rush_simd_vec4_fma`, `_rush_simd_f64_sum`), строковые/байтовые примитивы (`_rush_asm_str_hash`, `_rush_asm_u8_hash`, `_rush_asm_u8_eq`, `_rush_asm_u8_find`, `_rush_asm_u8_find_byte`) и аппаратное хэширование CRC32 (`crc32cx`/`crc32cb`).
- `src/runtime.S` — многопоточный lock-free runtime + runtime буферов/структур:
  - пул потоков с work-stealing очередями Chase-Lev на ARMv8.1 LSE атомиках (`casal`, `ldaddal`, `swpal`);
  - структурированный параллелизм (`RushTaskGroup`, `_rush_jit_spawn`, `_rush_jit_await`, `_rush_task_all`, `_rush_task_race`);
  - ограниченный MPMC-канал Vyukov (`_rush_chan_create`, `_rush_chan_send`, `_rush_chan_recv`, `_rush_chan_close`, `_rush_chan_free`) на LSE `casal`;
  - многоядерный исполнитель диапазонов `_rush_par_range_exec` для `par_sum`, `par_count` и `par_for`;
  - типизированные буферы и pointer `struct` (`_rush_asm_arena_alloc`/`_reset`, `_rush_asm_buf_alloc`, `_rush_asm_struct_alloc`, `_rush_asm_buf_fill_i64`/`_f64`/`_u8`, `_rush_asm_buf_copy`, `_rush_asm_u8_write_str`, `_rush_asm_u8_write_int`).
- `src/lexer.S` — NEON-ускоренный лексер `_rush_lex`, строковые литералы `"..."`, побитовые/сдвиговые токены (`&`, `^`, `<<`, `>>`, `%=`), `.`, ключевое слово `struct`, float-литералы (`_strtod`) и хэши CRC32.
- `src/jit_compiler.S` — рекурсивно-нисходящий компилятор с прямым эмиттером машинного кода ARM64 в память `MAP_JIT` (`_pthread_jit_write_protect_np`, `_sys_icache_invalidate`), pointer-`struct`, типизированными буферами (`i64_buf`, `f64_buf`, `u8_buf`, `len`, `buf_fill`, `buf_copy`), `irange`, inline `crc32cx` для `hash_i64`, 5-битной специализацией `fn`/`async fn`, аппаратным слиянием FMA (`fmadd`/`fmsub`), замыканиями и конвейерами `par_sum`/`par_count`/`par_for`, дизассемблером `_rush_asm_disasm` и многократно используемым C-ABI (`_rush_asm_compile`, `_rush_asm_exec`, `_rush_asm_free`).
- `src/main.S` — CLI (`--isa`, `--disasm`, `--threads N`, `-e`, `<script.r>`).
- `tests/test_main.S` — 12 наборов тестов на чистом ARM64 `.S`.
- `bench/bench_main.S` — бенчмарки на чистом ARM64 `.S`.

## Современные инструкции ARM64

- **ARMv8.1 LSE**: `casal`, `ldaddal`, `swpal` в work-stealing пуле, группах задач и Vyukov MPMC-каналах.
- **NEON / AdvSIMD**: 16-байтовое сканирование лексера, двухполосная и горизонтальная редукция `fmla.2d`, `fadd.2d`, `faddp.2d`.
- **FMA**: автоматическая свёртка `c + a * b` в `fmadd d0, d1, d0, d2` и `c - a * b` в `fmsub d0, d1, d0, d2`.
- **CRC32**: `crc32cx` / `crc32cb` для хэширования идентификаторов, строк, байтовых срезов (`u8_hash`, `str_hash`) и inline 1-инструкционный `hash_i64`.
- **Apple Silicon JIT & Runtime**: `MAP_JIT` (`0x1802`) + W^X `_pthread_jit_write_protect_np` + `_sys_icache_invalidate` + `yield`.

## Сборка, тесты, C-ABI и CLI

```sh
make all      # собирает build/rush-asm, build/librush_asm.a и symbol-isolated build/librush_asm.dylib
make test     # прогоняет 12/12 наборов тестов (tests/test_main.S)
make bench    # прогоняет 5 нативных бенчмарков (bench/bench_main.S)
```

`build/librush_asm.dylib` экспортирует только три функции C-ABI: `rush_asm_compile`, `rush_asm_exec`, `rush_asm_free`.

Примеры запуска CLI:

```sh
./build/rush-asm --isa
./build/rush-asm --disasm -e 'fn f(a, b, c) { return c + a * b }; f(2.0, 3.0, 5.0)'
./build/rush-asm --threads 8 -e 'range_iter(0, 100000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | par_sum()'
./build/rush-asm path/to/script.r
```

## Результаты бенчмарков (Apple M4 Max, 16 ядер)

| Бенчмарк | Метрика | Результат |
| --- | --- | --- |
| `par_pipeline_sum` (1M элементов) | `sum()` 1T ASM-JIT / `par_sum()` 16T | `1.16 ms` / `0.51 ms` (**2.27x** ускорение, результат `666667333333`) |
| `par_fib_forkjoin` (`fib(34)`) | 1T ASM-JIT / multi-core fork-join | `27.39 ms` / `4.34 ms` (**6.31x** ускорение, результат `5702887`) |
| `mpmc_channel_100k` (4P/4C, 100k сообщений) | пропускная способность / задержка | `3.79 M msgs/s`, `26.36 ms` (сумма `1250050000`) |
| `neon_vec4_dot_1m` (1M вызовов) | на операцию | **0.78 ns/dot** (`0.776 ms`) |
| `asm_jit_compile` (1000 компиляций) | время на компиляцию / размер кода | `216.79 us/compile`, `188 bytes` |
