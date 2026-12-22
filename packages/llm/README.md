# `llm` — операции инференса, KV-кэш и GGUF-парсер для Rush

Вынесен из `std/` (`llm.r`, `kv.r`, `gguf.r`) в отдельный пакет. Не требует capabilities (чистые CPU/NEON-вычисления поверх `use math`).

## Модули
- `llm.r` — `softmax`, `silu`, `gelu`, `rms_norm`, `layer_norm`, `rope_*`, `swiglu_into`, `attention`, сэмплинг, `embedding_lookup_into`.
- `kv.r` — `KVCache`, `kv_push`, `kv_push_sliding`, `kv_prefill_into`, `kv_attention_into`, `kv_step_into`, `kv_attention_into_ct`, `kv_step_into_ct` (с отменой через `CancelToken`).
- `gguf.r` — zero-copy парсер GGUF v2/v3 поверх `u8_buf`.

Примеры лежат в `examples/` (`attention.r`, `kv.r`, `transformer.r`).
