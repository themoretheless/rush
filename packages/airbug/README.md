# `airbug` — фреймворк тестирования, моков, property-тестов и бенчмарков для Rush

Вынесен из `std/airbug.r` в отдельный пакет. Реализует протокол `@@AIRBUG|*` (совместим с `airbug-test`, `airbug-bench` и `packages/hub`).

Включает:
- `AbSuite` / `ab_probe`, метаданные TestOps, шаги и вложения.
- Утверждения (`ab_ok`, `ab_eq`, `ab_approx`, `ab_str_eq`, `ab_buf_eq`, `AbCheck`, fluent-проверки).
- Property-тестирование (`AbRng`, границы), моки (`ab_mock`, `ab_expect`, `ab_verify_mock`), виртуальные часы (`ab_clock`).
- Снэпшоты (`.airbug/snapshots/`), микробенчмарки и тонкий Hub SDK (`ab_span_*`, `ab_traceparent`, `ab_hub_push_line`).

Для прикладного логирования и OTLP/HTTP JSON используйте пакеты [`log`](../log/README.md) и [`otlp`](../otlp/README.md).
