# `log` — структурированное логирование для Rush

Zero-alloc / low-overhead логгер с уровнями OpenTelemetry (`SeverityNumber`), текстовым и JSON-форматами (через [`json`](../json/README.md)), структурированными полями и корреляцией по `trace_id` / `span_id`.

## API
- Уровни: `log_level_trace()` (1), `log_level_debug()` (5), `log_level_info()` (9), `log_level_warn()` (13), `log_level_error()` (17), `log_level_fatal()` (21), `log_level_name(level)`, `log_level_parse(s)`.
- Форматы: `log_fmt_text()` (0), `log_fmt_json()` (1).
- Логгер: `logger_new`, `logger_new_fd` (`fd < 0` пишет в буфер `l.out`), `logger_from_env` (`OTEL_SERVICE_NAME`, `RUSH_LOG_LEVEL`, `RUSH_LOG_FORMAT`), `logger_set_level`, `logger_set_fd`, `logger_set_trace`, `logger_clear_trace`, `logger_buf_len`, `logger_buf_reset`, `logger_emitted_count`.
- Записи с полями: `log_entry_new`, `log_field_str`, `log_field_int`, `log_field_f64`, `log_field_bool`, `log_write_entry`.
- Короткие вызовы: `log_emit`, `log_trace`, `log_debug`, `log_info`, `log_warn`, `log_error`, `log_fatal`.

## Проверка
```sh
./build/rush pkg --manifest-dir packages/log check
make test-packages
```
