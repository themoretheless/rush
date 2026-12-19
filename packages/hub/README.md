# `hub` — локальный Aspire-оркестратор, телеметрия и TestOps-хаб на чистом Rush

Нативный аналог **.NET Aspire** и локальный дашборд для языка **Rush 0.1.0**:

- **Оркестратор стека (`src/resources.r`, `src/toml_stack.r`)**: парсит TOML-манифест оркестрации `hub.toml` / `Rush.toml` (`[hub]`, `[services.<name>]`, `[services.<name>.env]`) или `stack.json` (`JsonReader`), строит топологический порядок запуска `depends_on`, стартует процессы через `io_spawn` / `io_reap`, ждёт готовности (`WaitFor`) по TCP или реальному HTTP `2xx` healthcheck, перехватывает вывод консоли и автоматически инджестит `@@AIRBUG|*`-строки.
- **Service Discovery и маскировка секретов**: автоматически инжектит `OTEL_SERVICE_NAME`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_EXPORTER_OTLP_PROTOCOL=http/json`, `RUSH_HUB_URL`, `AIRBUG_HUB`, `SENTRY_DSN`, `SENTRY_ENVIRONMENT`, `SERVICES__<NAME>__<SCHEME>` и `CONNECTIONSTRINGS__<NAME>`, маскируя секреты (`PASSWORD`, `SECRET`, `TOKEN`, `KEY`, `DSN`, `AUTH`, `CREDENTIAL`) в `/api/v1/resources`.
- **Sentry-сервер и мост OTLP → Sentry (`src/sentry_ingest.r`, `src/store.r`)**: принимает `POST /api/<project>/envelope/` (`event`, `session`, `transaction`, `client_report`) и `POST /api/<project>/store/`, группирует события в issues по `fingerprint` / `project|type|culprit`, автоматически переоткрывает `resolved`-issues при повторе (`regressed: true`), считает Release Health (crash-free sessions) и бриджит OTLP-спаны/логи с `error_message`/`stacktrace` в Sentry issues с сохранением `trace_id`. API: `GET /api/v1/issues`, `GET /api/v1/issues/detail?id=N`, `POST /api/v1/issues/status?id=N&status=unresolved|resolved|ignored`, `GET /api/v1/events`, `GET /api/v1/sentry/dsn`.
- **Инжестер `@@AIRBUG`, `.tests/*.json`, OTLP/HTTP JSON и ring-арена (`src/ingest.r`, `src/tests_ingest.r`, `src/otlp_ingest.r`, `src/store.r`)**: zero-alloc хранилище спанов (`SPAN` с `parent_span_id`, `error_message`, `stacktrace`), логов (`LOG` с `trace_id`, `stacktrace`), метрик (`METRIC`), бенчмарков (`BENCH`), запусков (`SUITE_END` / launches) и полных Allure/TestOps-данных тестов (`TEST_START`, `STEP`, `ATTACH`, `TESTOPS` `owner`/`layer`/`param`/`link`, `TEST_END`). Автоматически подхватывает отчёты `.tests/*.json` (переопределение: `RUSH_TEST_OUT`) с отслеживанием `(name_hash, size, mtime)`. Принимает `POST /v1/traces`, `POST /v1/logs`, `POST /v1/metrics`, `POST /api/v1/ingest/airbug`, `POST /api/v1/ingest/tests-json` и `POST /api/v1/tests/reload`.
- **HTTP-сервер и веб-дашборд (`src/server.r`)**: loopback HTTP/1.1 сервер на `io_listen`/`io_net_accept` со встроенным HTML-интерфейсом (`GET /`: **Resources & Graph**, **Errors (Sentry)** — DSN, crash-free rate, фильтры, триаж Resolve/Unresolve/Ignore, кадры стектрейса, breadcrumbs, tags, user, extra, коррелированные спаны/логи, **Traces**, **Logs**, **Metrics**, **Tests (Allure / TestOps)**, **Benchmarks**) и JSON API (`/api/v1/*`).
- **SDK**: для приложений используйте [`log`](../log/README.md) и [`otlp`](../otlp/README.md); тонкие `@@AIRBUG|*`-хелперы в `std/airbug.r` оставлены для совместимости с TestOps-протоколом.

## Проверка и запуск

```sh
./build/rush pkg --manifest-dir packages/hub check
./build/rush pkg --manifest-dir packages/hub/cli check
make test-packages
```

Запуск CLI-сервера (автопоиск `hub.toml` → `Rush.toml` → `stack.json` в текущем каталоге):

```sh
./build/rush hub [hub.toml | Rush.toml | stack.json | port] [manifest]
```
