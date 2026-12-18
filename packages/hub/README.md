# `hub` — локальный Aspire-оркестратор, телеметрия и TestOps-хаб на чистом Rush

Нативный аналог **.NET Aspire** и локальный дашборд для языка **Rush 0.1.0**:

- **Оркестратор стека (`src/resources.r`)**: парсит JSON-манифест стека через [`json`](../json/README.md) (`JsonReader`), строит топологический порядок запуска `depends_on`, стартует процессы через `io_spawn` / `io_reap`, ждёт готовности (`WaitFor`) по TCP или реальному HTTP `2xx` healthcheck, перехватывает вывод консоли и автоматически инджестит `@@AIRBUG|*`-строки.
- **Service Discovery и маскировка секретов**: автоматически инжектит `OTEL_SERVICE_NAME`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_EXPORTER_OTLP_PROTOCOL=http/json`, `RUSH_HUB_URL`, `AIRBUG_HUB`, `SERVICES__<NAME>__<SCHEME>` и `CONNECTIONSTRINGS__<NAME>`, маскируя секреты (`PASSWORD`, `SECRET`, `TOKEN`, `KEY`, `DSN`, `AUTH`, `CREDENTIAL`) в `/api/v1/resources`.
- **Инжестер `@@AIRBUG`, OTLP/HTTP JSON и ring-арена (`src/ingest.r`, `src/otlp_ingest.r`, `src/store.r`)**: zero-alloc хранилище спанов (`SPAN` с `parent_span_id`), логов (`LOG`), метрик (`METRIC`), тестов (`TEST_END`) и бенчмарков (`BENCH`). Принимает стандартные запросы `POST /v1/traces`, `POST /v1/logs`, `POST /v1/metrics` через [`otlp`](../otlp/README.md).
- **HTTP-сервер и веб-дашборд (`src/server.r`)**: loopback HTTP/1.1 сервер на `io_listen`/`io_net_accept` со встроенным HTML-интерфейсом (`GET /`: **Resources & Graph**, **Traces**, **Logs**, **Metrics**, **Tests**, **Benchmarks**) и JSON API (`/api/v1/*`, `/v1/traces`, `/v1/logs`, `/v1/metrics`).
- **SDK**: для приложений используйте [`log`](../log/README.md) и [`otlp`](../otlp/README.md); тонкие `@@AIRBUG|*`-хелперы в `std/airbug.r` оставлены для совместимости с TestOps-протоколом.

## Проверка и запуск

```sh
./build/rush pkg --manifest-dir packages/hub check
./build/rush pkg --manifest-dir packages/hub/cli check
make test-packages
```

Запуск CLI-сервера (`port` и опциональный `stack.json`):

```sh
./build/rush pkg --manifest-dir packages/hub/cli run -- 8790 stack.json
```
