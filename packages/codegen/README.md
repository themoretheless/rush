# `codegen` — независимый от формата парсер структур и эмиттер Rush-кода

Независимая библиотека кодогенерации на чистом Rush 0.1.0 без привязки к JSON/YAML/конкретным форматам.

- **Парсер схем (`CodegenSchema`, `cg_parse_structs`):** разбирает объявления `struct Name { field: Type, ... }` из `.r`-исходников без ограничения встроенного `comptime` в 32 структуры / 16 полей. Поддерживает типы `int`, `float`, `f64`, `bool`, `str`, `i64_buf`, `f64_buf` и вложенные структуры (`cg_ty_*`).
- **Буферный эмиттер (`CgOut`, `cg_out_new`, `cg_emit_*`):** zero-allocation запись сгенерированного кода с отслеживанием переполнения (`cg_err_cap()` = `8`).
- **Генератор конструкторов (`cg_emit_default_for`, `cg_emit_defaults`):** генерирует `${T}_default() -> ${T}` для любой разобранной схемы.

Генераторы сериализации/десериализации поверх `codegen` вынесены в отдельный пакет [`serde`](file:///Users/themoretheless/Documents/Sources/rush/packages/serde/README.md).

## Файлы

- [Rush.toml](file:///Users/themoretheless/Documents/Sources/rush/packages/codegen/Rush.toml) — манифест библиотеки (`kind = "lib"`)
- [src/lib.r](file:///Users/themoretheless/Documents/Sources/rush/packages/codegen/src/lib.r) — парсер схем и эмиттер
- [tests/test.r](file:///Users/themoretheless/Documents/Sources/rush/packages/codegen/tests/test.r) — юнит-тесты парсера, `CgOut`, ошибок и `cg_emit_defaults`
