# `log` — структурированное логирование для Rush

Zero-alloc / low-overhead логгер с уровнями OpenTelemetry (`SeverityNumber`), текстовым и JSON-форматами (через [`json`](../json/README.md)), структурированными полями и корреляцией по `trace_id` / `span_id`.

## API
- Уровни: `log_level_trace()` (1), `log_level_debug()` (5), `log_level_info()` (9), `log_level_warn()` (13), `log_level_error()` (17), `log_level_fatal()` (21), `log_level_name(level)`, `log_level_parse(s)`.
- Форматы: `log_fmt_text()` (0), `log_fmt_json()` (1).
- Логгер: `logger_new`, `logger_new_fd` (`fd < 0` пишет в буфер `l.out`), `logger_from_env` (`OTEL_SERVICE_NAME`, `RUSH_LOG_LEVEL`, `RUSH_LOG_FORMAT`), `logger_set_level`, `logger_set_fd`, `logger_set_trace`, `logger_clear_trace`, `logger_buf_len`, `logger_buf_reset`, `logger_emitted_count`.
- Записи с полями: `log_entry_new`, `log_tpl`, `log_render_template`, `log_entry_rendered`, `log_template_hash`, `log_field_str`, `log_field_int`, `log_field_f64`, `log_field_bool`, `log_field_stack` (захват и символизация стека в `"exception.stacktrace"`), `log_write_entry`.
- Шаблоны сообщений: `log_tpl(level, "Order {order_id} for {item} x{qty}")` хранит сырой `template`, его стабильный `template_hash` и типизированные `fields` отдельно от отрендеренного `message` (поддерживается экранирование `{{` / `}}` и форматтер `{name:spec}`; неизвестные плейсхолдеры сохраняются как есть).
- Короткие вызовы: `log_emit`, `log_trace`, `log_debug`, `log_info`, `log_warn`, `log_error`, `log_fatal`.
- Неблокирующий `AsyncLogger` (`src/async_log.r`): на вызывающем потоке снимаются только сырые `u64` PC через `capture_pcs` и делается `try_recv` свободного слота (при переполнении — мгновенный drop с инкрементом `dropped`); символизация с 64-слотовым PC-hash кэшем, форматирование и батчевый `io_write` идут на фоновом `spawn`-воркере (`async_logger_start`, `async_log_emit`, `async_log_info`, `async_log_warn`, `async_log_error`, `async_log_error_traced`, `async_logger_flush`, `async_logger_close`, `async_logger_dropped`, `async_logger_emitted`, `async_logger_cache_hits`).

## Проверка
```sh
./build/rush pkg --manifest-dir packages/log check
make test-packages
```
