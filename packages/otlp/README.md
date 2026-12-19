# `otlp` — OpenTelemetry (Traces, Metrics, Logs) & OTLP/HTTP JSON для Rush

Чистый Rush-пакет для распределённой трассировки, метрик, логов и стандартного протокола OTLP/HTTP JSON (`POST /v1/traces`, `/v1/logs`, `/v1/metrics`).

## Модули
- `context.r` — генерация W3C `trace_id` / `span_id` (`io_random`), форматирование и валидация заголовка `traceparent`.
- `trace.r` — `OtelTracer`, `OtelSpan` (`root`, `child`, `from_traceparent`), атрибуты (`str`/`int`), запись исключений со стектрейсом (`otel_span_record_error_stack`, `otel_span_record_error`, `otel_async_span_error`), кодирование `resourceSpans` в OTLP/HTTP JSON.
- `metrics.r` — `OtelMeter` (`gauge`, `counter`/`sum`), кодирование `resourceMetrics` в OTLP/HTTP JSON.
- `logs.r` — `OtelLogBatch` (корреляция с `trace_id`/`span_id` и атрибут `exception.stacktrace` через `otel_log_record_error`), кодирование `resourceLogs` в OTLP/HTTP JSON (уровни из [`log`](../log/README.md)).
- `http_export.r` — парсер `OTEL_EXPORTER_OTLP_ENDPOINT` (fallback `RUSH_HUB_URL`), HTTP/1.1 экспортер (`otel_http_post_raw`, `otel_http_post_json`, `otel_export_traces`, `otel_export_logs`, `otel_export_metrics`).
- `decode.r` — zero-alloc OTLP/HTTP JSON декодеры на базе `JsonTape` (`otlp_decode_traces`, `otlp_decode_logs`, `otlp_decode_metrics`), включая параллельный массив `extras` для `error_message` / `span_id` / `exception.stacktrace`.
- `sentry.r` — неблокирующий Sentry SDK + асинхронный экспортёр OTLP-ошибок: `sentry_parse_dsn`, `sentry_dsn_from_env`, `SentryScope` (`release`, `environment`, `server_name`, `user`, `tags`, `extra`, кольцо `breadcrumbs` на 32 записи), `SentryClient` (`sentry_init`, `sentry_capture_exception`, `sentry_capture_fingerprint`, `sentry_capture_message`, `sentry_send_session`, `otel_async_log_error`, `otel_async_span_err`, `sentry_flush`, `sentry_close`, `sentry_dropped_count`, `sentry_sent_count`).

## Проверка
```sh
./build/rush pkg --manifest-dir packages/otlp check
make test-packages
```
