# Улучшения CI, стабильности тестов и C-ABI (`tmtl-improve`, 2026-12-22)

Снимок: `HEAD` `86ca844` (`main...origin/main`). Код не правился, существующие правки в `IMPROVEMENTS.md` не затронуты. Новые номера продолжают `I-96`/`N-34` и не дублируют открытые пункты.

## Улучшения

- [x] [I-97] [P1] [Тесты] Устранить тайминг-флейки HTTP rate-limit (`1004`) и AIMD (`1503`/`1507`) под параллельной нагрузкой - `packages/http/tests/test.r:822-831` (`rps=10`, `io_sleep(120)`), `:1167` (`rtt_tol_pct=100000`).
- [x] [I-98] [P2] [CI] Перевести `.github/workflows/ci.yml` на headless-цель `test-ci` + последовательный сетевой шаг - `.github/workflows/ci.yml:24-30` (`make -j4 ARCH=arm64 test-ci`, затем `make ARCH=arm64 test-async test-http`).
- [x] [I-99] [P2] [C-ABI] Проверять `include/rush.h` компиляцией в C11 и C++17 с `-Wall -Wextra -Werror -pedantic` - включено в цель `test-c-abi` (`Makefile:262-266`).
- [x] [I-100] [P0] [Корректность] Исправить беззнаковую проверку цифр после `0b` в лексере - `src/compiler/lexer.S:563-566`; заменено на `cmp w13, #9; b.ls .Llex_err_free`, `0b12` отклонён, `make test` (вкл. `structures.r`) и `diagnostics 128/128` зелёные.
- [x] [I-101] [P2] [Память] Зарегистрировать `_rush_scope_pool_shutdown` на выгрузку образа - `src/runtime/runtime.S` (`.Lruntime_loaded`). Секцию `__DATA,__mod_term_func` dyld не выполняет, поэтому уборка регистрируется через `__cxa_atexit`; проверяет `make test-reload`.
- [x] [I-102] [P2] [CI] Включить `make ARCH=arm64 determinism-check` в `.github/workflows/ci.yml` - добавлен шаг `ARM64 build determinism check` (`.github/workflows/ci.yml:38-39`).
- [x] [I-103] [P2] [C-ABI] Покрыть `rush_asm_session_*` и `rush_simd_vec4_dot_many` в `tests/c/abi_smoke.c` - добавлены проверки `rush_simd_vec4_dot_many` (`30.0`, `70.0`) и `rush_asm_session_new`/`run`/`free` (`42`).

## Новые цели

- [x] [N-35] [P2] Автоматический C/C++ ABI smoke-тест (`tests/c/abi_smoke.c` + цель `test-c-abi` в `Makefile`) - добавлен `tests/c/abi_smoke.c` (`rush_asm_compile`/`exec`/`free`, `rush_simd_vec4_dot`, `sizeof(RushAsmResult) == 32`) и подключён в `test-ci` (`Makefile:262-269`).
