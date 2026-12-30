# Где Rush 2 уступает Rust (полный прогон 46 бенчмарков)

- **Хост:** Apple M4 Max, 128 GiB RAM, 16 cores, Darwin 27.4.0 arm64
- **Дата:** 2026-12-29
- **Команда:** `cd bench && ../build/rush --allow fs.read --allow fs.write --allow proc --allow env run.rush --impl rust,v2 --budget 0.4 --variants main,best`
- **Load avg:** 52–55
- **Порог ничьей (`MARGIN`):** `1.03` (разница в пределах ±3% считается `tie`)
- **Примечание:** значения `v2/rust` и `v2*/rust*` считаются по циклам **за вычетом startup** (`empty`: `rust` = 6.2 M, `v2` = 5.4 M).

## Общая сводка

- **`mean of all`:** `v2/rust = 0.47` (**Rush 2 2.11x**), `v2*/rust* = 0.77` (**Rush 2 1.30x**)
- **ML / векторный набор (7 из 7):** 0 проигрышей (`dot_f64`, `dot_f32`, `saxpy`, `matmul_f32`, `matmul_f64`, `matvec_f32`, `softmax` — все выиграны Rush 2 и против `rust`, и против `rust*`).
- **Проигрыши против обычного `rust` (`v2/rust > 1.03`):** **3 из 46**
- **Проигрыши против лучшего `rust*` (`v2*/rust* > 1.03`):** **13 из 46** (6 крупных `≥ 1.10x`, 7 мелких `1.04–1.07x`)

---

## 1. Проигрыши против обычного `rust` (`v2/rust > 1.03`)

| workload | группа | v2 cycles M | v2 instr M | v2 IPC | rust cycles M | rust instr M | rust IPC | v2/rust | winner | причина (`losses.json`) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `ray_sphere` | structs | 374.0 | 2295.9 | 6.14 | 231.1 | 1222.4 | 5.29 | **1.64** | **Rust (1.64x)** | driver: тест и переход на каждую сферу |
| `aos_sum` | structs | 286.6 | 2024.9 | 7.07 | 205.2 | 1303.9 | 6.35 | **1.41** | **Rust (1.41x)** | lanes: проверяемая арифметика против wrapping в Rust |
| `fib` | scalar | 280.9 | 1150.6 | 4.10 | 236.3 | 1090.2 | 4.61 | **1.20** | **Rust (1.20x)** | driver: 3 проверки переполнения `b.vs` на критическом пути против unchecked в Rust |

---

## 2. Проигрыши против лучшего варианта `rust*` (`v2*/rust* > 1.03`)

### Крупные (`≥ 1.10x`)

| workload | группа | best v2 | v2* cycles M | v2* instr M | best rust | rust* cycles M | rust* instr M | v2*/rust* | winner* | причина / заметка |
| --- | --- | --- | ---: | ---: | --- | ---: | ---: | ---: | --- | --- |
| `spectral_norm` | scalar | `v2` *(v2 best: 349.4 M)* | 241.1 | 2091.2 | `rust best` | 143.6 | 604.5 | **1.72** | **Rust (1.72x)** | lanes: деления считаются по одному и складываются в `l[i & 31]` в памяти (`v2 best` медленнее `v2`!) |
| `linked_list` | memory | `v2 best` | 56.0 | 185.2 | `rust best` | 44.1 | 169.8 | **1.33** | **Rust (1.33x)** | driver: в Loop 1/2 остаются bounds check + `mov w9, w28` |
| `fib` | scalar | `v2` | 280.9 | 1150.6 | `rust` | 236.3 | 1090.2 | **1.20** | **Rust (1.20x)** | driver: 3 проверки переполнения `b.vs` на критическом пути против unchecked в Rust |
| `aos_sum` | structs | `v2 best` | 230.6 | 1753.2 | `rust` | 205.2 | 1303.9 | **1.13** | **Rust (1.13x)** | lanes: `ws_sets=4` + `late_pair_loads`; остаток — проверяемая арифметика против wrapping в Rust |
| `mandelbrot` | scalar | `v2 best` | 93.6 | 367.6 | `rust best` | 84.9 | 330.1 | **1.12** | **Rust (1.12x)** | lanes: `v2 best` делает на 37.5 M инструкций больше (в этом прогоне `runs=1`) |
| `binary_search` | algorithms | `v2 best` | 140.0 | 631.8 | `rust best` | 128.9 | 637.0 | **1.10** | **Rust (1.10x)** | driver: `cset`/`neg`/`and` вместо `csel` и проверка инварианта цикла |

### Мелкие (`1.04–1.07x`)

| workload | группа | best v2 | v2* cycles M | v2* instr M | best rust | rust* cycles M | rust* instr M | v2*/rust* | winner* | причина / заметка |
| --- | --- | --- | ---: | ---: | --- | ---: | ---: | ---: | --- | --- |
| `base64` | text | `v2 best` | 44.3 | 126.4 | `rust best` | 42.4 | 96.1 | **1.07** | **Rust (1.07x)** | driver: группы по 3 и 4 байта (на 30.3 M инструкций больше, чем `rust best`) |
| `histogram` | arrays | `v2 best` | 126.2 | 760.1 | `rust best` | 120.3 | 756.4 | **1.06** | **Rust (1.06x)** | driver: проверка переполнения счётчика на каждый байт |
| `sort_i64` | algorithms | `v2 best` | 114.9 | 508.1 | `rust best` | 110.9 | 429.5 | **1.05** | **Rust (1.05x)** | decl (`std/core`): checked `u32` increment (`+78.6 M` инструкций vs `rust best`) |
| `chan_stream` | parallel | `v2 best` | 90.0 | 322.7 | `rust best` | 86.6 | 243.6 | **1.05** | **Rust (1.05x)** | tasks: сон/пробуждение через ОС и lock на сообщение (`+79.1 M` инструкций vs `rust best`) |
| `ray_sphere` | structs | `v2 best` | 99.9 | 501.6 | `rust best` | 97.4 | 467.7 | **1.04** | **Rust (1.04x)** | lanes: `xtn` в ветке hit (`+33.9 M` инструкций vs `rust best`) |
| `parse_int` | text | `v2 best` | 141.5 | 597.0 | `rust best` | 136.8 | 634.4 | **1.04** | **Rust (1.04x)** | decl (`std/core`): цикл парсинга с двумя проверками на байт |
| `utf8_validate` | text | `v2 best` | 44.5 | 199.9 | `rust best` | 43.8 | 190.9 | **1.04** | **Rust (1.04x)** | lanes: близко к паритету (`+9.0 M` инструкций vs `rust best`) |

---

## 3. Ничьи (`tie`, в пределах `MARGIN = 1.03`)

| workload | группа | v2/rust | v2*/rust* | winner | winner* |
| --- | --- | ---: | ---: | --- | --- |
| `collatz` | scalar | 1.01 | 1.01 | `tie` | `tie` |
| `stencil` | arrays | 1.00 | 1.00 | `tie` | `tie` |
| `histogram` | arrays | 1.01 | 1.06 | `tie` | Rust (1.06x) |
| `filter_count` | arrays | 1.00 | 1.00 | `tie` | `tie` |
| `particles` | structs | 0.94 | 1.00 | Rush 2 (1.07x) | `tie` |
| `vec3_transform` | structs | 1.02 | 1.02 | `tie` | `tie` |
| `word_count` | text | 1.00 | 0.61 | `tie` | Rush 2 (1.63x) |
| `json_scan` | text | 1.00 | 1.00 | `tie` | `tie` |
| `base64` | text | 0.99 | 1.07 | `tie` | Rust (1.07x) |
| `sort_f64` | algorithms | 0.73 | 1.03 | Rush 2 (1.37x) | `tie` |
| `binary_search` | algorithms | 1.01 | 1.10 | `tie` | Rust (1.10x) |

---

## 4. Средние по группам

| группа | v2/rust | v2*/rust* | winner | winner* |
| --- | ---: | ---: | --- | --- |
| `mean of scalar` | 0.91 | 1.03 | **Rush 2 (1.10x)** | **Rust (1.03x)** |
| `mean of arrays` | 0.41 | 0.80 | **Rush 2 (2.44x)** | **Rush 2 (1.24x)** |
| `mean of structs` | 1.22 | 1.05 | **Rust (1.22x)** | **Rust (1.05x)** |
| `mean of memory` | 0.46 | 0.93 | **Rush 2 (2.16x)** | **Rush 2 (1.07x)** |
| `mean of text` | 0.47 | 0.70 | **Rush 2 (2.12x)** | **Rush 2 (1.42x)** |
| `mean of algorithms` | 0.22 | 0.47 | **Rush 2 (4.57x)** | **Rush 2 (2.14x)** |
| `mean of parallel` | 0.49 | 0.92 | **Rush 2 (2.05x)** | **Rush 2 (1.09x)** |
| **`mean of all`** | **0.47** | **0.77** | **Rush 2 (2.11x)** | **Rush 2 (1.30x)** |
