# `otlp` — OpenTelemetry (Traces, Metrics, Logs) & OTLP/HTTP JSON для Rush

Чистый Rush-пакет для распределённой трассировки, метрик, логов и стандартного протокола OTLP/HTTP JSON (`POST /v1/traces`, `/v1/logs`, `/v1/metrics`).

## Модули
- `context.r` — генерация W3C `trace_id` / `span_id` (`io_random`), форматирование и валидация заголовка `traceparent`.
- `trace.r` — `OtelTracer`, `OtelSpan` (`root`, `child`, `from_traceparent`), атрибуты (`str`/`int`), кодирование `resourceSpans` в OTLP/HTTP JSON.
- `metrics.r` — `OtelMeter` (`gauge`, `counter`/`sum`), кодирование `resourceMetrics` в OTLP/HTTP JSON.
- `logs.r` — `OtelLogBatch` (включая корреляцию с `trace_id`/`span_id`), кодирование `resourceLogs` в OTLP/HTTP JSON (уровни из [`log`](../log/README.md)).
- `http_export.r` — парсер `OTEL_EXPORTER_OTLP_ENDPOINT` (fallback `RUSH_HUB_URL`), HTTP/1.1 экспортер (`otel_export_traces`, `otel_export_logs`, `otel_export_metrics`).
- `decode.r` — zero-alloc OTLP/HTTP JSON декодеры на базе `JsonTape` (`otlp_decode_traces`, `otlp_decode_logs`, `otlp_decode_metrics`).

## Проверка
```sh
./build/rush pkg --manifest-dir packages/otlp check
make test-packages
```
