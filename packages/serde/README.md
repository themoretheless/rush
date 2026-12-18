# `serde` — сериализация/десериализация и кодеки JSON / YAML на чистом Rush

Пакет сериализации и десериализации поверх [`codegen`](file:///Users/themoretheless/Documents/Sources/rush/packages/codegen/README.md), [`json`](file:///Users/themoretheless/Documents/Sources/rush/packages/json/Rush.toml) и [`yaml`](file:///Users/themoretheless/Documents/Sources/rush/packages/yaml/Rush.toml) для схем любой величины (до 256 структур / 2048 полей без лимита `comptime`).

## Возможности

1. **Рантайм-хелперы битовых масок (`serde_*`):**
   - `serde_has_field(mask, field_idx)` — проверка присутствия поля после `*_from_json_mask` / `*_from_yaml_mask`.
   - `serde_mask_all(field_count)` / `serde_require_mask(got_mask, req_mask)` / `serde_require_all(got_mask, field_count)` — O(1)-проверка обязательных полей (`serde_err_missing_field()` = `-201`).
2. **Генерация кодеков поверх `codegen` (`serde_emit`, флаги `serde_flag_{json,yaml,cross,all}`):**
   - **JSON (`serde_flag_json()` = 1):** `${T}_to_json`, `${T}_to_ndjson`, `${T}_from_json_mask`, `${T}_from_json_into`, `${T}_from_json_tape`.
   - **YAML (`serde_flag_yaml()` = 2):** `${T}_to_yaml`, `${T}_to_yaml_doc`, `${T}_from_yaml_mask`, `${T}_from_yaml_into`, `${T}_from_yaml_tape`.
   - **Транскодинг (`serde_flag_cross()` = 4):** `${T}_json_to_yaml`, `${T}_yaml_to_json`.

## Файлы

- [Rush.toml](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/Rush.toml) — манифест библиотеки (`kind = "lib"`, зависимость от `codegen`)
- [src/lib.r](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/src/lib.r) — рантайм-хелперы битовых масок и эмиттеры кодеков
- [cli/Rush.toml](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/cli/Rush.toml) и [cli/src/main.r](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/cli/src/main.r) — CLI (`rush --io <cli> -- <schema.r> [all|json|yaml]`)
- [tests/test.r](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/tests/test.r) — юнит-тесты рантайм-хелперов и генератора
