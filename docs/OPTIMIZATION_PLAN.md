# Rush: план оптимизации модулей

Цель: единый стиль, 0 аллокаций на горячем пути, эффективность, SOLID, DRY, DAG, скорость, безопасность как приоритет №1.

Область: все модули Rush (JIT, runtime, kernels, stdlib, packages, x86_64 backend).
Статус: в работе (часть задач итераций 3–4 уже закрыта; текущая волна — итерация 1 `runtime.S` и `#3.4` в `packages/llm`).

## Принципы оптимизации (единый стандарт)

1. **Безопасность превыше всего** — никаких изменений семантики, типов, проверок до исполнения, кодов ошибок. Все оптимизации обратимы и покрыты тестами.
2. **0 аллокаций на горячем пути** — keine `malloc`/`calloc`/`aligned_alloc`/`mmap` в циклах исполнения; аллокация только при инициализации/сессии.
3. **DRY** — одна реализация каждого алгоритма (FMA, CRC, softmax, dot), общая для JIT/AOT/Rust-stand и kernels.
4. **SOLID** — чёткое разделение компиляции, исполнения, памяти, ввода-вывода; модули не знают о внутренностях друг друга.
5. **DAG** — зависимости между модулями ацикличны; компилятор не зависит от runtime, runtime не зависит от пакетов.
6. **Скорость** — замеряется `make bench` / `make bench-rust`; изменения без подтверждённого выигрыша откатываются.

## Инвентарь модулей (по дереву)

| Директория | Содержимое | Статус аудита |
|---|---|---|
| `src/compiler/` | JIT-компилятор, лексер, парсер, IR, SSA, regalloc, konstanta, induction, periodic, recurrence, codegen_x64, symtab | аудит завершён (15 пунктов) |
| `src/runtime/` | Многопоточный runtime, арены, каналы, группы задач, reactor, IO, файловый IO, сеть, процессы | аудит завершён (18 пунктов) |
| `src/kernels/` | SIMD, matvec, vectors, gather/scatter, topk, bitmaps, Metal, ORT, records, grams | аудит завершён (14 пунктов) |
| `src/net/` | AEAD, digest, compression, TLS, QUIC | аудит завершён (п.2.16-2.17) |
| `std/` | Встроенные модули Rush (math, collections, linq, json, result) | аудит завершён (п.3.10-3.11) |
| `packages/llm/` | LLM inference, attention, KV, sampling, RoPE | аудит завершён (п.3.3, 3.4, 3.5, 3.8, 3.9) |
| `packages/gfx/` | 2D/3D графика, растризация, меши | аудит завершён (п.3.12) |
| `packages/*` (http, json, yaml, serde, log, otlp, hub, airbug) | Прикладные библиотеки | не аудированы |
| `bench/` | Нативныеベンчи, Rust-stand, результаты | аудит пробелов завершён (раздел 5) |
| `tools/pkg/` | Пакетный менеджер на Rust | не аудирован |
| `include/rush.h` | Публичный C-ABI | не аудирован |

## Приоритетные итерации реализации

### Итерация 1: Безопасность и 0 аллокаций на горячем пути (runtime)

Модули: `src/runtime/runtime.S`, `src/runtime/region.inc`, `src/runtime/reactor.S`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 1.1 | 🟢 Готово — Убрать `memset` всего префикса арены при reset; zero-on-alloc запрошенного диапазона с `_g_arena_prim_dirty` (`runtime.S`: `ARENA_ZERO_PREFIX` в `_rush_asm_arena_alloc`/`.Laa_serial`, `asm_jit_compile` 1.275 → 1.259 us/cycle, `test`/`test-reload` 0.06 MiB зелёные) | `runtime.S` | 0 аллокаций, безопасность | Med-High на повторном exec | Med |
| 1.2 | Пул overflow slabs (free-list 1-2 slabs) вместо calloc/free на каждый exec | `runtime.S:2101-2136` | 0 аллокаций, DRY | Med | Med (примечание: primary slab уже 32 MiB; кэш overflow без Mach-O деструктора потёк бы при `dlclose` в `test-reload`) |
| 1.3 | 🟢 Готово — Spawn задач из group-owned 8 KiB slab (63 слота/slab) без `aligned_alloc` на каждую задачу (`defs.inc`, `runtime.S`; `par_fib_forkjoin` медиана 1.121 → 0.910 ms, −18.8%, `test`/`test-async`/`test-reload` зелёные) | `runtime.S`, `defs.inc` | 0 аллокаций, SOLID | High на мелких задачах | Med |
| 1.4 | 🟢 Готово — Helping wait в `par_range`: основной поток tail-steal'ит unclaimed чанки вместо yield (`par_sum` медиана 0.001709 → 0.001542 ms, `test`/`test-std`/`test-async` зелёные) | `runtime.S` | Скорость, DAG | High | Low-Med |
| 1.5 | 🟢 Готово — Канал: сохранять pause через yield; fast-path `limit == cap` без чтения `CH_DEQ_OFF` (`_rush_chan_send`/`_recv` и `_ct`; `mpmc_channel_100k` 7-run медиана 110.33 vs 107.72 M msgs/s, `test`/`test-async`/`test-std` зелёные) | `runtime.S` | Скорость | Med | Low |
| 1.6 | 🟢 Готово — Reactor: 4 KiB slab-пул тикетов (63 слота/slab, `.Lticket_alloc`/`.Lticket_free` вместо `_malloc`/`_free` в `_rush_io_wait`, `_rush_io_sleep`, `.Lrm_ev_unref`, `.Lkcc_call`; полный `_free` slab-ов в `_rush_fiber_pool_shutdown`; `test-async` PASS, `test-reload` RSS `+0.05 MiB`) | `reactor.S` | 0 аллокаций | Med | Med |
| 1.7 | 🟢 Готово — Per-worker кэш стеков файберов (`FIBER_WCACHE_MAX=4`, 64B-stride BSS `_g_fiber_wcache`, без локов/атомиков на быстром пути через `_rush_worker_id`; полный `_munmap`-дрейн в `_rush_fiber_pool_shutdown`; глобальный fallback оставлен под `_g_stack_pool_mu` для защиты от ABA/UAF при `_munmap`; `test-async` PASS, `test-reload` RSS `+0.05..0.06 MiB`, `200×4` spawn/join медиана `1957 us` vs `1945 us`) | `reactor.S`, `runtime.S` | 0 аллокаций, SOLID | Med при много fiber | Low-Med |

**Критерии завершения итерации 1:** `make test-reload` проходит (RSS не растёт за 40 циклов), `make bench` не медленнее базовой линии, `make test` 12/12 наборов зелёных.

### Итерация 2: JIT-компилятор (заголовок скорости, 0 аллокаций в сгенерированном коде)

Модули: `src/compiler/ir/driver.inc`, `src/compiler/ir/regalloc.inc`, `src/compiler/ir/optimize.inc`, `src/compiler/jit/emitter.inc`, `src/compiler/jit/loops.inc`, `src/compiler/constants.inc`, `src/compiler/symbols.inc`, `src/compiler/impl.inc`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 2.1 | 🟢 Готово — Identity-folding уже реализован в `src/compiler/ir/graph.inc:223-411` (`x+0`, `x-0`, `x*0`, `x*1`, `x/1`, `x%1`, `x&0`, `x&-1`, `x|0`, `x^0`, `x<<0`, `x>>0`) | `ir/graph.inc:223-411` | DRY, скорость | Med | Low-Med |
| 2.2 | Регистровые локалы >6: промоутить loop-carried слоты в x19-x28 / d8-d15 | `jit/emitter.inc:363-451` | Скорость, 0 аллокаций | High | Med |
| 2.3 | SSA для main/async/top-level циклов (снять гейт `COMP_REG_LOCALS`) | `ir/driver.inc:80-90` | Скорость | High | Med-High |
| 2.4 | Spill в SSA regalloc вместо полного bail при давлении регистров | `ir/regalloc.inc:239-337` | Безопасность, скорость | Med | High |
| 2.5 | Bounds-check hoist: убрать per-access `cmp/b.hs` когда индекс = счётчик `for` | `jit/postfix.inc:445-479`, `ir/arm64.inc:1233-1330` | Скорость | High/Med | Med |
| 2.6 | Расширить fast-version eligibility: depth >6, step>1, вектор f32 | `ir/versions.inc:14-83, 544-608` | Скорость | Med | Low-Med |
| 2.7 | Константный фолдинг в SSA вместо peephole с капом 63 инструкции | `constants.inc:1-125` | DRY, скорость | Med | Low-Med |
| 2.8 | Хеш-индексы полей/структур вместо линейного поиска (metods/fields) | `symbols.inc:940-1028`, `impl.inc:371-446` | Скорость компиляции | Med | Med |
| 2.9 | Двойная компиляции SSA-циклов: предскан годности до первой эмиссии | `ir/driver.inc:2-5, 66-183` | Скорость компиляции | High | High |
| 2.10 | Лексер: диспетч ключевых слов по первым двум байтам; CRC в хвосте NEON scan | `lexer.S:216-368, 1042-1084` | Скорость компиляции | Low-Med | Low-Med |

**Критерии завершения итерации 2:** `make bench` compile+exec+free не растёт; `--disasm` подтверждает отсутствие `ldur/stur` на loop back-edge для приоритетных сценариев; `make test` зелёное.

### Итерация 3: Kernels и stdlib (горячие пути вычислений)

Модули: `src/kernels/matvec.S`, `src/kernels/simd.S`, `src/kernels/vectors.S`, `std/math.r`, `std/collections.r`, `std/linq.r`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 3.1 | 🟢 Готово — NEON 4-row `f64` matvec fast-path в `_rush_asm_f64_matmul` (`cols == 1`) + маршрутизация `matvec_into` → `f64_matmul(..., 1)` (`std/math.r:323-326`, `src/kernels/matvec.S:307-485`; `512×512×200`: `156.5 → 5.3 ms`, 29.5× быстрее, checksum `25396712`, `336` edge-форм, `test-std`, `test-aot`, `x86_64` зелёные) | `std/math.r:323-326`, `src/kernels/matvec.S` | Скорость, 0 аллокаций | High | Med |
| 3.2 | Регистрация `vec4_dot4`/`vec4_dot_many` builtin-ами JIT + AOT | `simd.S:162-237`, `aot.inc:44-62` | DRY, скорость | High | Low |
| 3.3 | 🟢 Готово — Векторный branchless 4-wide `NEON_EXPF_4S` (Cody-Waite + Horner 6-й степени, NaN/underflow/overflow guards) в `_rush_asm_f32_softmax` (`f64` sum) и `_rush_asm_f32_swiglu` (`src/kernels/matvec.S:1472-1760`; `4096×2000`: softmax `18.85 → 5.26 ms` 3.59×, checksum `399621`; swiglu `18.71 → 3.90 ms` 4.80×, checksum `2235586`; `< 1e-5` на `-100..10000`, `test-std`, `test-aot` зелёные) | `src/kernels/matvec.S` | Скорость | High | Med |
| 3.4 | 🟢 Готово — RoPE: инкрементный `inv_step = pow(base, -2/head_dim)`, один `___sincos_stret`, кэш `cos/sin` на стеке (`half <= 128`) и NEON 2-pair rotate (`ld2`/`st2` + NeoX) в `src/kernels/matvec.S:1701-1940` (`32×128×5000`: neox `14.1 → 4.3 ms` 3.30×, checksum `-200236`; il `13.1 → 4.7 ms` 2.76×, checksum `3674`; `test-std`, `test-aot`, edge `hd=2,6,512` зелёные; плюс инкрементный `inv_step` в `llm.r`) | `src/kernels/matvec.S`, `llm.r` | Скорость | Med-High | Med |
| 3.5 | 🟢 Готово — `f64` matmul: 4×4 register-blocked micro-kernel + параллельный `_rush_par_try_exec` (`src/kernels/matvec.S:487-708`; `128×128×20`: `4.31 → 2.61 ms`, 1.65× быстрее, checksum `524026`, `336` edge-форм, `test-std`, `test-aot` зелёные) | `src/kernels/matvec.S` | Скорость, DAG | High | Med |
| 3.6 | 🟢 Готово — Q8/Q4 matvec: 4-row unroll с общими загрузками `x` (`Q_ACC8_ROW`, `Q4_ACC16_ROW` с `x[0..15]`/`x[16..31]` в `v4..v7`) и 3-инструкционной `faddp`-редукцией в `src/kernels/matvec.S:1206-1480` (`512×512×1000` `4T`: Q8 `23.9 → 21.0 ms` −12.0%, Q4 `24.1 → 21.7 ms` −10.0%, `21` edge-форма, `test-std`, `test-aot` зелёные) | `src/kernels/matvec.S` | Скорость | Med | Low-Med |
| 3.7 | 🟢 Готово — `Map`/`Set`: SwissTable 7-bit H2-теги + triangular probing (`step += 1; idx = (idx + step) & mask`) во всех 9 циклах `std/collections.r:350-845` (clustered `4k` `115 → 96 us` −16.5%, seq `20k` `531 → 543 us` в шуме, checksum `599990000`, `test-impl-ops 22/22`) | `collections.r:350-845` | Скорость, безопасность | Med | High |
| 3.8 | 🟢 Готово — LINQ distinct/union/group_by: presized capacity `n*2` (`distinct`/`union` готовы в `std/linq.r`; `group_by` замерен и откачен без выигрыша) | `linq.r` | 0 аллокаций, DRY | Med | Low |

**Критерии завершения итерации 3:** Битовое равенство с текущими результатами на тестовых наборах; `make bench` улучшение на целевых сценариях; `make test` зелёное.

### Итерация 4: packages/llm и packages/gfx (прикладные горячие пути)

Модули: `packages/llm/src/llm.r`, `packages/llm/src/kv.r`, `packages/gfx/src/mesh.r`, `packages/gfx/src/gfx2d.r`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 4.1 | 🟢 Готово — Bounded-heap sampling вместо сортировки всего словаря (`sample_token`/`f32_sample_token`: 17.5×–23.6× быстрее, тесты в `packages/llm/tests/test.r`) | `llm.r:542-887` | Скорость, 0 аллокаций | Med-High | Med |
| 4.2 | 🟢 Готово — 0-alloc GQA online softmax в `kv_f32_attention_into` (`packages/llm/src/kv.r:540-581`: убраны аллокации `ms`/`ls`, срезы `q_h`/`out_h` вынесены наружу цикла по `t`, регистровые `m`/`l`; `32/8/128/256×100`: `60.35 → 51.92 ms` −14.0%, checksum `118`, `test-std` и `test-packages` зелёные; нативное C/ASM fused-ядро при необходимости вынести отдельно) | `packages/llm/src/kv.r:540-581` | Скорость, DRY | Med-High | Med |
| 4.3 | 🟢 Готово — Incremental u/v в растризаторе меша; прямые записи пикселей (`uy_dy`/`vy_dy` вынесены, −6.9%) | `mesh.r:335-363` | Скорость | Med-High | Low-Med |
| 4.4 | 🟢 Готово — Opaque `fill_circle` через buf_copy паттерн `fill_rect` (43.2× быстрее) | `gfx2d.r:233-274` | Скорость, DRY | Medium | Low |
| 4.5 | 🟢 Готово — `ClipScratch3`, `clip_scratch3()` и `draw_mesh3_with_clip` (8 args) в `packages/gfx/src/mesh.r:397-492`, `examples/mesh.r` переиспользует буферы вне цикла 17×17 (`sha256` PNG побайтно идентичен `26d12be4...7477f0a`), тесты в `packages/gfx/tests/test.r:100-115`; `test-std` и `test-packages` PASS | `mesh.r:397-492` | 0 аллокаций | Medium | Low |

### Итерация 5: x86_64 backend и CLI cold-start

Модули: `src/native/x86_64/`, `src/compiler/codegen_x64.S`, `src/compiler/main.S`, `Makefile`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 5.1 | `vec4_dot`/`dot4`/`dot_many` в регистрах с FMA3 + CPUID dispatch | `native/x86_64/simd.S` | Скорость, безопасность | High | Med |
| 5.2 | Induction-collapse `while i<k` → max/min на x64 | `native/x86_64/statements.inc` | Скорость | High | Low |
| 5.3 | Константный оценщик (expr + присваивания) вместо только литрела 42 | `native/x86_64/runtime.S` | Скорость | High | Med |
| 5.4 | Periodic-folding pipeline на x64 (регистровый аккумулятор/курсор) | `native/x86_64/pipeline.inc` | Скорость | High | Med |
| 5.5 | Recurrence мемоизация `f(n-a)+f(n-b)` на x64 | `native/x86_64/` + `recurrence.inc` порт | Скорость | High | Med-High |
| 5.6 | FMA-fusion `c+a*b` на x64 (vfmadd231sd) | `operators.inc`, `scalars.inc` | Скорость | Med-High | Low |
| 5.7 | CLI cold-start: кэш токенов stdlib, пул mapping, cross без mkdtemp/clang файлов | `main.S`, `native/x86_64/runtime.S`, `cli.inc` | 0 аллокаций, скорость старта | High | Med |
| 5.8 | Build: `-march=x86-64-v2/v3`, `-dead_strip`, LPT-порядок, отдельная цель probe | `build.mk`, `Makefile` | Скорость сборки | Low-Med | Low |

### Итерация 6: Бенч-покрытие и воспроизводимость

Модули: `bench/`, `bench/rust/`

| № | Задача | Принцип |
|---|--------|---------|
| 6.1 | x86_64 вариант стенда Rust (SSE/AVX dot_inline, путь к `build/x86_64/librush_asm.a`) | Скорость, безопасность измерений |
| 6.2 | Сценарии: sum/folded, sum/fn, par_sum, inc/1000 x20000, fib/34, par_fib/34, mpmc/100k, dot/1M, dot/batch, FMA/CLI, compile+exec+free | Воспроизводимость |
| 6.3 | ARM-сценарии которых нет: u8_crc32 64K/1M, doti8/dot32 large n, compile-time с `use math`, CLI cold start, crypto микро-бенч | Полнота покрытия |

## Единый стиль кода (стандарт для всех правок)

- **Безопасность**: перед любой правкой коммитится базовый бенч + тест; после правки сверяется бит-в-бит с эталоном ARM64.
- **0 аллокаций**: горячие циклы не содержат `malloc`/`calloc`/`aligned_alloc`/`mmap`/`munmap`; аллокация только в init/сессии.
- **DRY**: одна реализация FMA, CRC32, softmax, dot, sampling — общая для JIT/AOT/kernels.
- **SOLID**: компилятор не знает о runtime; runtime не знает о пакетах; kernels не знают о языке.
- **DAG**: зависимости модулей ацикличны; нет циклических `#include` между подсистемами.
- **Комментарии**: короткие, без `@inheritdoc`, без ссылок на ИИ/Claude, без атрибуции в коммитах (по CLAUDE.md репозитория).
- **Форматирование**: `dotnet format`-аналог — только по диффу с базой; нет реформатирования целых файлов без надобности.

## Метрики успеха (до/после)

| Метрика | До (база `make bench` 2026-12-21) | Цель после итераций |
|---|---|---|
| `asm_jit_compile` (compile+exec+free) | 1.64 us/cycle | ≤ 1.2 us/cycle |
| `prepared sum (folded)` | 0.97 ns/exec | ≤ 0.7 ns/exec |
| `par_pipeline_sum` par_sum | 0.002 ms | улучшение ≥ 20% |
| `mpmc_channel_100k` | 0.74 M msgs/s | ≥ 1.5 M msgs/s |
| `neon_vec4_dot_1m` | 0.97 ns/dot | ≤ 0.7 ns/dot |
| RSS рост `test-reload` (40 циклов) | 0.12 MiB | ≤ 0.05 MiB |
| `make test` | 12/12 наборов | 12/12 наборов (не регрессирует) |

## Следующий шаг

Нужно выбрать первую итерацию и первый модуль для практической реализации. Рекомендую начать с **Итерации 1, модуль `src/runtime/runtime.S`** — здесь सबसे высокий выигрыш на скорость и 0 аллокаций, и риск контролируем существующими тестами (`test-reload`, `bench`).

Хотите, чтобы я приступил к реализации первой итерации (runtime: reset арены, пул slabs, spawn slab, helping wait), или предпочитаете начать с другого модуля?