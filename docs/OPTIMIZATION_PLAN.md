# Rush: план оптимизации модулей

Цель: единый стиль, 0 аллокаций на горячем пути, эффективность, SOLID, DRY, DAG, скорость, безопасность как приоритет №1.

Область: все модули Rush (JIT, runtime, kernels, stdlib, packages, x86_64 backend).
Статус: в работе (итерации 1, 3, 4, 6 закрыты полностью; в итерации 2 закрыты 9/10 — `2.7` в рамках контракта, остаётся `2.4` ограниченный spill; в итерации 5 закрыты 8/9 — остаётся `5.7` ленивая загрузка редких импортов).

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
| 1.2 | 🟢 Готово — Пул до 2 overflow slabs по 32 MiB (`_g_arena_ovf_pool` / `_g_arena_ovf_list` / `_g_arena_ovf_dirty`) с `ARENA_ZERO_PREFIX` в `.Laa_slow`/`.Laa_new_ovf`/`.Laa_serial` и деструктором `_rush_arena_ovf_shutdown` в `__DATA,__mod_term_func` (+ вызов из `_rush_pool_shutdown`); `> 256 KiB` блоки остаются в `_g_arena_head` с немедленным `_free`; `test 12/12`, `test-rust 29/29`, `test-reload 0.06 MiB`, `test-std` зелёные | `runtime.S` | 0 аллокаций, DRY | Med | Med |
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
| 2.2 | 🟢 Готово — Закрыто бэкендом циклов: переменные цикла лежат в регистрах, до 20 целых (в функции пул 22 регистра, `ir/regalloc.inc`); 14 переменных — 3.2 инструкции на оператор, в кадр цикл не ходит | `jit/emitter.inc:363-451` | Скорость, 0 аллокаций | High | Med |
| 2.3 | 🟢 Готово — Гейт снят (`ir/driver.inc`), регистровые локалы получили все именованные функции, включая `pub` (`jit/specialization.inc`): цикл в `pub fn` 33 → 1.2 ms, async 4.3 → 1.1 ms, `spawn` 4.1 → 0.95 ms, лямбда 41.6 → 10–15 ms. Попутно исправлены захваты (накладывались на локалы, дробные читались как 0) и `return` в телах задач, `par_for`, стадий и в программе (`jit/returns.inc`); `loops 70/70`, `concurrency_mut 24/24` | `ir/driver.inc:80-90` | Скорость | High | Med-High |
| 2.4 | 🟡 Частично — Циклу вне функции при нехватке регистров со второй попытки отдаются `x21..x26` (`ATTEMPT_BORROW` в `ir/driver.inc`): 16–19 переменных — 11.3 → 3.2 инструкции на оператор. Настоящего вытеснения в стек нет: от 22 живых целых цикл остаётся за первым проходом | `ir/regalloc.inc:239-337` | Безопасность, скорость | Med | High |
| 2.5 | 🟢 Готово — Закрыто двумя версиями внутреннего цикла (`ir/versions.inc`): одна проверка перед циклом, внутри проверок нет | `jit/postfix.inc:445-479`, `ir/arm64.inc:1233-1330` | Скорость | High/Med | Med |
| 2.6 | 🟢 Готово — Векторный цикл берёт и `f32` (`FAST_F32`: `fcvtl` при чтении, `fcvtn` при записи, арифметика остаётся двойной точности, ответ бит в бит): `a*2+b` 11.0 → 4.8 инструкции на элемент, `a+b` 10.0 → 4.3, копия 6.9 → 2.8; 500 случайных циклов совпали с обычной версией. Ранее: подняты `FAST_DEPTH` (`6→12`) и лимит обращений (`16→32`) в `src/compiler/ir/versions.inc:16,339`, добавлены регрессии `depth>6` и `step>1` + OOB fallback в `tests/cases/loops.cases:1133-1163` (`deep_sum` `2508→2208 us` −12.0%, ARM64 `66/66`, x86_64 `60/60`) | `ir/versions.inc:16,339` | Скорость | Med | Low-Med |
| 2.7 | 🟢 Закрыто в рамках контракта — Добавлена защита 32 слотов (`cmp x4, #32; b.hs 8f`) в `src/compiler/constants.inc:107-110`; лимит 63 инструкций сохранён по контрактному тесту `bench/rust/src/engine.rs:389`; SSA-фолдинг уже работает в `ir/graph.inc` | `constants.inc:107-110` | DRY, скорость | Med | Low-Med |
| 2.8 | 🟢 Закрыто замером, без правок — 4 → 16 полей: 2340 → 2457 инструкций компиляции на обращение (+5%), 10 → 100 типов с методами: 2486 → 2640 (+6%). Индекс не окупает своей сложности | `symbols.inc:940-1028`, `impl.inc:371-446` | Скорость компиляции | Med | Med |
| 2.9 | 🟢 Закрыто замером, без правок — Первый проход стоит 24 тыс. инструкций на цикл из 57 тыс., запуск программы — 18.7 млн. Он же сообщает все ошибки и закрепляет типы, поэтому убрать его нельзя | `ir/driver.inc:2-5, 66-183` | Скорость компиляции | High | High |
| 2.10 | 🟢 Готово — Битовые маски первого байта в `.Lkw_lookup` (`lexer/keywords.inc:47-140`) + inline CRC32C для 1-байтовых идентификаторов в `.Llex_ident` (`lexer.S:465-496`); interleaved A/B 5×: `compile_use_math` `36.349 → 34.655 us/call` (−4.7%, 5/5 раундов), `asm_jit_compile` `1.353 → 1.326 us/cycle` (−2.0%); скалярный префикс в `_rush_simd_scan_ident` откачен (без выигрыша); `test-lexer`, `test 12/12`, `std_diag 94/94`, `diagnostics 125/125`, `test-std` зелёные | `lexer.S:465-496`, `lexer/keywords.inc:47-140` | Скорость компиляции | Low-Med | Low-Med |

**Критерии завершения итерации 2:** `make bench` compile+exec+free не растёт; `--disasm` подтверждает отсутствие `ldur/stur` на loop back-edge для приоритетных сценариев; `make test` зелёное.

### Итерация 3: Kernels и stdlib (горячие пути вычислений)

Модули: `src/kernels/matvec.S`, `src/kernels/simd.S`, `src/kernels/vectors.S`, `std/math.r`, `std/collections.r`, `std/linq.r`

| № | Задача | Файл:строки | Принцип | Ожидаемый выигрыш | Риск |
|---|--------|---------------|---------|-------------------|------|
| 3.1 | 🟢 Готово — NEON 4-row `f64` matvec fast-path в `_rush_asm_f64_matmul` (`cols == 1`) + маршрутизация `matvec_into` → `f64_matmul(..., 1)` + `COMP_NEEDS_GROUP` в `builtins.inc:1208-1218` (`512×512×200`: `156.5 → 5.3 ms` 29.5×, checksum `25396712`, `336` edge-форм, `test-std`, `test-aot`, `x86_64` зелёные) | `std/math.r:323-326`, `src/kernels/matvec.S`, `builtins.inc` | Скорость, 0 аллокаций | High | Med |
| 3.2 | 🟢 Готово — Зарегистрированы `vec4_dot_many` и `vec4_dot4` как builtin-ы в JIT+AOT на ARM64 (`src/kernels/simd.S`, `builtins.inc`, `data.inc`, `aot.inc`) и на нативном x86_64 (`io.inc`, `io_signatures.inc`, `kernels.inc`) с проверками `es==8`, переполнения (`1<<58`), длин и overlap (алиасы разрешены в `vec4_dot4` через стек-буфер на x86_64 и `a==b` в `vec4_dot_many`); `1000×1000`: `1063 → 554 us` (1.92×), `test-aot 29/29`, `test-std`, `x86_64 871/871`, `test-dag` зелёные | `simd.S`, `builtins.inc`, `aot.inc`, `x86_64/kernels.inc` | DRY, скорость | High | Low |
| 3.3 | 🟢 Готово — Векторный branchless 4-wide `NEON_EXPF_4S` (Cody-Waite + Horner 6-й степени, NaN/underflow/overflow guards) в `_rush_asm_f32_softmax` (`f64` sum) и `_rush_asm_f32_swiglu` (`src/kernels/matvec.S:1472-1760`; `4096×2000`: softmax `18.85 → 5.26 ms` 3.59×, checksum `399621`; swiglu `18.71 → 3.90 ms` 4.80×, checksum `2235586`; `< 1e-5` на `-100..10000`, `test-std`, `test-aot` зелёные) | `src/kernels/matvec.S` | Скорость | High | Med |
| 3.4 | 🟢 Готово — RoPE: инкрементный `inv_step = pow(base, -2/head_dim)`, один `___sincos_stret`, кэш `cos/sin` на стеке (`half <= 128`) и NEON 2-pair rotate (`ld2`/`st2` + NeoX) в `src/kernels/matvec.S:1701-1940` (`32×128×5000`: neox `14.1 → 4.3 ms` 3.30×, checksum `-200236`; il `13.1 → 4.7 ms` 2.76×, checksum `3674`; `test-std`, `test-aot`, edge `hd=2,6,512` зелёные; плюс инкрементный `inv_step` в `llm.r`) | `src/kernels/matvec.S`, `llm.r` | Скорость | Med-High | Med |
| 3.5 | 🟢 Готово — `f64` matmul: 4×4 register-blocked micro-kernel + `_rush_par_try_exec` + `COMP_NEEDS_GROUP` в `builtins.inc:1208-1218` (`128×128×20`: `4.31 → 2.61 ms` 1.65×, checksum `524026`; `512×512` `1T→8T`: `12.16 → 11.44 ms`; `336` edge-форм, `test-std`, `test-aot` зелёные) | `src/kernels/matvec.S`, `builtins.inc` | Скорость, DAG | High | Med |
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
| 5.1 | 🟢 Готово — `LprobeFma` (`CPUID` + `XGETBV`, кэш `LfmaState`) и `vfmadd231pd`-пути `LdotFma`, `Ldot4Fma` (алиасобезопасные `xmm0..xmm15`), `LdotManyFma` (2-wide unroll) в `src/native/x86_64/simd.S` с SSE2+`_fma` fallback для pre-FMA/Rosetta 2; `test-static`/`test-dynamic 872/872`, `test-dag`, `cargo test x86_64 15/15`, `objdump` подтвердил `cpuid`/`xgetbv`/`vfmadd231pd` | `native/x86_64/simd.S` | Скорость, безопасность | High | Med |
| 5.2 | 🟢 Готово — `LtryInduction` в `src/native/x86_64/statements.inc:413-595`: свёртка `while i < k` / `> k` (`+= 1`/`-= 1`/`i = i ± 1`) в `movabsq + cmpq + cmovlq/cmovgq` для `TY_INT mut` локалов (`!RX_DEBUG`, `!REGIONS`, `!MOVED`); тест `while_induction_collapse` в `native_x64.cases`, `aot_test.mk:88` переведён на `loop { i+=1 }`, `while i < 1e9 { i+=1 }` → `0.00s`, `test-code-mode`, `872/872`, `60/60`, `149/149` зелёные | `native/x86_64/statements.inc` | Скорость | High | Low |
| 5.3 | 🟢 Готово — `LtryConstantEval` (`src/native/x86_64/const_eval.inc`, подключён в `runtime.S`): ограниченный compile-time оценщик прямых `i64`-программ (`let`/`mut`, `+`/`-`/`*`/унарные, `+=`/`-=`/`*=`, свёрнутые `while i < k` / `> k`, до 16 локалов, 64 инструкций, 0 аллокаций); `x86_64 test-all` PASS, `cargo test x86_64 16/16`, `arm64 test-rust 30/30` | `native/x86_64/const_eval.inc`, `runtime.S` | Скорость | High | Med |
| 5.4 | 🟢 Готово — `src/native/x86_64/periodic.inc` (подключён в `pipeline.inc`, сдвиг `56(%rsp)` в `pipeline.inc` и `stage_state.inc:127`): O(1)-свёртка `range_iter | [map(p=>p*a+b)] | [filter(q=>q%d==/!=0)] | sum()/count()` (compile-time для констант + inline x86_64 без fixup-ов с fallback); `sum/folded` `66 140 → 1 ns`, `sum_d(1M)` `69 913 → 8 ns`, `test-static`/`test-dynamic 873/873`, `cargo test x86_64 16/16` | `native/x86_64/periodic.inc`, `pipeline.inc` | Скорость | High | Med |
| 5.5 | 🟢 Готово — `src/native/x86_64/recurrence.inc`: форма узнаётся по токенам, перед телом ставится цикл по кольцу из 64 значений, само тело остаётся для `n <= k`; `fib(32)` 45 ms → 39 us. Форма `n < k` добавлена и на ARM64 (`recurrence.inc`) | `native/x86_64/` + `recurrence.inc` порт | Скорость | High | Med-High |
| 5.6 | 🟢 Готово для нативного компилятора — `LfuseProduct` (`operators.inc`) сливает ровно те же выражения, что ARM64; наличие FMA3 проверяет машина, которая исполняет программу, иначе `_fma`. Цикл `s*k+c; s+s*k` под Rosetta: 178 ms раздельно, 150 ms с FMA3, 240 ms через `_fma`. 900 случайных программ шести видов (556 приняты обоими компиляторами): 0 расхождений ARM64 / x86-64. В кросс-компиляторе слияния нет: он пишет текст потоком, и каждое слияние стало бы вызовом `_fma` (8.8 против 2.3 ns) | `operators.inc`, `scalars.inc` | Скорость | Med-High | Low |
| 5.7 | 🟡 Разобрано — Кэш токенов не нужен: `rush -e 1` это 18.7 млн инструкций, из них сам компилятор 0.3 млн, пустая программа на C 9.6 млн. Остальные 8–9 млн уходят на поиск загрузчиком 147 импортов libSystem (около 55 тыс. на символ). `-flat_namespace` даёт −20%, но разрешает подмену системных функций и отклонён. Остаётся брать редкие символы (сокеты, `posix_spawn`, libm) по требованию | `main.S`, `native/x86_64/runtime.S`, `cli.inc` | 0 аллокаций, скорость старта | High | Med |
| 5.9 | 🟢 Готово — Циклы нативного x86-64 в регистрах (`src/native/x86_64/loops*.inc`, `docs/design/rush-x64-loops.md`): второй проход по токенам, раздача 11 целых и 14 дробных регистров по весу, деление на константу умножением, отказ без следов. Восемь ядер под Rosetta: от 2.4× (решето) до 19.6× (`sqrt`), умножение матриц 41.6 → 5.2 ms. 1050 случайных программ семи видов (618 приняты обоими компиляторами) и 1352 сочетания операций внутри и вне цикла: 0 расхождений с ARM64. Поля структур, `int[]`, `float[]`, строки, `return` и функции из одного выражения берутся с 2026-12-22 (от 3.4× до 13× меньше инструкций). Не берутся циклы с методами, вызовами остальных функций и массивами структур | `native/x86_64/loops.inc` | Скорость | High | High |
| 5.8 | 🟢 Готово — `build.mk`: LPT-порядок `CORE` + `-Wl,-dead_strip` для `rush`/`rush-small` (`1 349 472 → 1 349 128` B, `test-all` PASS); ARM64 `Makefile` уже имел LPT + `-dead_strip`; `-march=x86-64-v3` не включался (Rosetta 2 до SSE4.2) | `x86_64/build.mk`, `Makefile` | Скорость сборки | Low-Med | Low |

### Итерация 6: Бенч-покрытие и воспроизводимость

Модули: `bench/`, `bench/rust/`

| № | Задача | Принцип |
|---|--------|---------|
| 6.1 | 🟢 Готово — `bench/rust` адаптирован под `x86_64-apple-darwin`: `build.rs` выбирает `build/x86_64/librush_asm.a`, `engine.rs` разделяет `extern "C"`, реализует `dot_inline` (FMA/scalar fallback) и `workers()`, `main.rs` использует `build/x86_64/rush` и гейтирует `bytes`/`Channel`/`mpmc` только на `aarch64` (4 ARM64-контрактных теста в `engine.rs`/`session.rs` тоже под `cfg(aarch64)`); ARM64 `test-rust 29/29`, x86_64 `cargo test 15/15`, release-сборка под Rosetta 2 OK (в smoke `sum/*`, `par_sum`, `inc/1000`, `fib/34` проходят; `par_fib/34` упирается в лимит задач x86_64 `rush_asm_exec failed`) | Скорость, безопасность измерений |
| 6.2 | 🟢 Готово — Все 11 сценариев (`sum/folded`, `sum/fn`, `par_sum`, `inc/1000 x20000`, `fib/34`, `par_fib/34`, `mpmc/100k`, `dot/1M`, `dot/batch`, `FMA/CLI`, `compile+exec+free`) присутствуют в `bench/rust/src/main.rs` и `bench/rust/benches/rust_vs_rush.rs`; исправлено `let i = 0 → mut i = 0` в `rust_vs_rush.rs:19` и путь `build/rush-asm → build/rush` в `main.rs` | Воспроизводимость |
| 6.3 | 🟢 Готово — В `bench/bench_main.S` добавлены 4 самопроверяемых сценария (#6–#9): `u8_crc32_64k` (`9.68 GiB/s`), `f32_kernels_4k` (`f32_dot` `45.27 ms` / `f32_softmax` `5.30 ms`), `compile_use_math` (`36.86 us/call`), `sha256_64k` (`2 832.1 MiB/s`); `make ARCH=arm64 bench` 9/9 exit 0 | Скорость, полнота покрытия |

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

Открыты только две задачи плана: **`2.4`** (ограниченный spill одного интервала в `src/compiler/ir/regalloc.inc` для циклов с ≥22 живыми целыми) и **`5.7`** (загрузка редких импортов `socket`, `posix_spawn`, `libm` по требованию для ускорения старта `rush -e 1`). Остальные итерации (1, 3, 4, 6 и прочие пункты 2, 5) закрыты и проверены.