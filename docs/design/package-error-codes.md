# Миграция кодов ошибок пакетов в именованные хелперы (`N-20` / `I-07`)

> Статус: дизайн-предложение (не реализовано); сверять с `N-20`/`I-07` и кодом пакетов.

Цель: заменить голые отрицательные возвраты `return -N` в `packages/*` на именованные zero-cost хелперы **без изменения ABI, типов и числовых значений**.

## Эталон (уже работает в `packages/http/src/core.r:11-24`)

```rush
pub fn http_ok() -> int { return 0 }
pub fn http_err_dial() -> int { return -101 }
pub fn http_err_write() -> int { return -102 }
pub fn http_err_read() -> int { return -103 }
pub fn http_err_timeout() -> int { return -104 }
pub fn http_err_proto() -> int { return -105 }
pub fn http_err_cap() -> int { return -106 }
pub fn http_err_circuit_open() -> int { return -107 }
pub fn http_err_tls() -> int { return -108 }
pub fn http_err_pool_busy() -> int { return -109 }
pub fn http_err_cancelled() -> int { return -110 }
pub fn http_err_rate_limited() -> int { return -111 }
pub fn http_err_bulkhead() -> int { return -112 }
```

## Контракт миграции

1. **Совместимость значений:** `0` — успех, отрицательные `int` — ошибки. При замене `return -109` на `return http_err_pool_busy()` числовой код не меняется, поэтому существующие тесты и вызывающий код не ломаются.
2. **Именование:** `<pkg>_ok()` и `<pkg>_err_<reason>()` в `packages/<pkg>/src/core.r` (с `pub fn`, чтобы потребители и тесты могли ссылаться на то же имя).
3. **Непересекающиеся диапазоны по пакетам** (резервируются при старте миграции конкретного пакета):
   - `http`: `-101 .. -199` (зафиксировано в `packages/http/src/core.r:12-23`)
   - `mail`: `-201 .. -299`
   - `hub`: `-301 .. -399`
   - `crypto` / `compress`: `-401 .. -499`
   - `json` / `yaml` / `serde`: `-501 .. -599`
   - прочие пакеты: шаг 100, фиксируется в первой таблице пакета до начала замен.
4. **Инкрементальный порядок (без массового рефакторинга):**
   - Выбрать один пакет за PR/волну.
   - Выписать все существующие `return -N` (`grep -n 'return -' packages/<pkg>/src/*.r`).
   - Объявить `pub fn <pkg>_err_<name>() -> int` с **теми же** числами.
   - Заменить возвраты и проверки в `src/` и `tests/` этого пакета.
   - Не менять публичные сигнатуры функций и не смешивать с правкой бизнес-логики.

## Критерий приёмки для одного пакета

- `grep -n 'return -[0-9]' packages/<pkg>/src/*.r` возвращает только определения `pub fn <pkg>_err_*`.
- `make ARCH=arm64 test-packages` и `make ARCH=arm64 test-std` проходят без изменений ожиданий.
