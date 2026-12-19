# `airbug` — фреймворк тестирования, моков, property-тестов и бенчмарков для Rush

Вынесен из `std/airbug.r` в отдельный пакет. Реализует протокол `@@AIRBUG|*` (совместим с `airbug-test`, `airbug-bench` и `packages/hub`).

Включает:
- `AbSuite` / `ab_probe`, метаданные TestOps, шаги и вложения.
- Go-style раннер (`AbRunner`, `AbT`):
  - именованные группы и подтесты: `ab_group(r, "with_db")`, `ab_group_par(r, "with_db")`, `ab_find_group(r, "with_db")`, `ab_run` / `ab_run_par`, `ab_sub` / `ab_sub_par`;
  - автоматические scoped-хуки: `ab_before_all` / `ab_after_all` и `ab_before_each` / `ab_after_each` (на любой группе `AbT` и на раннере через `ab_runner_before_all` / `ab_runner_after_all` / `ab_runner_before_each` / `ab_runner_after_each`); `before` выполняются строго в порядке регистрации (снаружи внутрь), `after` и `ab_cleanup` — в обратном LIFO-порядке (изнутри наружу), всегда после завершения всех дочерних подтестов и даже при провале ассертов;
  - буферизованные потокобезопасные проверки (`ab_t_ok`, `ab_t_eq`, `ab_t_ne`, `ab_t_str_eq`, `ab_t_fail`, `ab_t_skip`, `ab_t_step`, `ab_t_log`, `ab_t_probe` / `ab_t_merge`).
- 3-уровневый контроль параллельности (opt-in по умолчанию, как в Go):
  - глобальный лимит: `RUSH_TEST_JOBS` (fallback `AIRBUG_JOBS`, по умолчанию `num_threads()`) или `ab_runner_jobs(r, n)` (`1` = строго последовательно);
  - атрибут режима на группе/раннере (наследуется вложенными подгруппами): `ab_parallel(g)` / `ab_parallel_limit(g, max_conc)` / `ab_serial(g)` (`ab_is_parallel`, `ab_is_serial`, а также `ab_runner_parallel(r)` / `ab_runner_serial(r)`); `ab_serial` переопределяет унаследованный `ab_parallel` и `ab_sub_par`;
  - лимит на группу: `ab_limit(t, max_conc)`;
  - семафор на тяжёлый ресурс: `ab_sem(limit)` + `ab_acquire(t, sem)` (освобождение регистрируется через `ab_cleanup`).
- Иерархический фильтр по сегментам (`AIRBUG_FILTER` / `RUSH_TEST_FILTER` или `ab_runner_filter`, например `with_db/insert`) и детерминированный shuffle (`RUSH_TEST_SHUFFLE=on|<seed>` или `ab_runner_shuffle`).
- Отчёты в `.tests/`: `ab_runner(name)` по умолчанию атомарно записывает расширенные Allure/TestOps JSON-результаты (`epic`, `feature`, `story`, `severity`, `tags`, `owner`, `layer`, `steps`, `attachments`, `params`, `links`, `started_ms`, `finished_ms`) в `.tests/<suite>.json` и `.tests/latest.json` (переопределение: `RUSH_TEST_OUT` / `AIRBUG_OUT_DIR` или `ab_runner_out_dir(r, dir)`, отключение: `none` / `off` / `""`; путь: `ab_runner_report_path(r)`). Для `ab_runner_silent` запись выключена, пока не задан `ab_runner_out_dir`.
- Allure/TestOps-метаданные на `AbT` (наследуются от родительских групп к подтестам): `ab_t_meta`, `ab_t_tag`, `ab_t_owner`, `ab_t_layer`, `ab_t_attach`, `ab_t_param`, `ab_t_link`, `ab_t_issue`, `ab_t_tms`.
- Утверждения (`ab_ok`, `ab_eq`, `ab_approx`, `ab_str_eq`, `ab_buf_eq`, `AbCheck`, fluent-проверки).
- Property-тестирование (`AbRng`, границы), моки (`ab_mock`, `ab_expect`, `ab_verify_mock`), виртуальные часы (`ab_clock`).
- Снэпшоты (`.airbug/snapshots/`), микробенчмарки и тонкий Hub SDK (`ab_span_*`, `ab_traceparent`, `ab_hub_push_line`).

Пример группы с общим setup, параллельными подтестами и барьерной очисткой:

```rush
mut r = ab_runner("suite")

// Найти или создать именованную группу и навесить хуки по порядку
let db_grp = ab_group(r, "with_db")
ab_before_all(db_grp, () => { start_db(); return 0 })
ab_after_all(db_grp, () => { stop_db(); return 0 })
ab_before_each(db_grp, (st: AbT) => { begin_tx(); return 0 })
ab_after_each(db_grp, (st: AbT) => { rollback_tx(); return 0 })
ab_parallel_limit(db_grp, 2)

// В другом месте кода найти ту же группу и добавить подтесты
let g = ab_group(r, "with_db")
ab_sub(g, "insert", (st: AbT) => { ab_t_ok(st, "ins", 1); return 0 })
ab_sub(g, "update", (st: AbT) => { ab_t_ok(st, "upd", 1); return 0 })
ab_sub(g, "delete", (st: AbT) => { ab_t_ok(st, "del", 1); return 0 })

ab_runner_finish(r)
```

Для прикладного логирования и OTLP/HTTP JSON используйте пакеты [`log`](../log/README.md) и [`otlp`](../otlp/README.md).
