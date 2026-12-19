# `di` — Pure.DI для Rush 0.1.0 (Compile-Time Dependency Injection)

Библиотека и CLI-генератор нулевого оверхеда для построения графа зависимостей **на этапе сборки** (по аналогии с Pure.DI / Google Wire). Без рефлексии, без рантайм-контейнера, с полной проверкой графа до компиляции и поддержкой `dyn Trait`, `Disposable`, `Scope` и lock-free `SyncGate` из [`lifecycle`](../lifecycle/README.md).

## Директивы в `.r`-файлах

```rush
// @di composition App
// @di arg cfg: AppConfig
// @di bind PgPool singleton, disposable, threadsafe via make_pg_pool
// @di bind dyn OrderRepo -> PgOrderRepo scoped, disposable
// @di bind dyn Notifier -> EmailNotifier tag "email"
// @di bind dyn Notifier -> SmsNotifier tag "sms"
// @di inject OrderService.notifier tag "sms"
// @di root pool_root: PgPool
// @di scoped_root order_root: OrderService

// Наследование композиции для тестов:
// @di composition TestApp extends App
// @di override dyn OrderRepo -> FakeOrderRepo scoped
```

| Директива | Назначение |
|---|---|
| `composition <Name> [extends <Base>]` | Имя композиции (и опциональное наследование от `<Base>`). Генерирует `struct <Name>`, `impl <Name>`, `impl Disposable for <Name>` и `<Name>Scope` (если нужны скоупы). |
| `arg <name>: <Type> [tag "<t>"]` | Внешний аргумент композиции (передаётся в `<Name>_new(...)`). |
| `bind <Contract> [-> <Impl>] [<opts>] [via <fn>] [tag "<t>"]` | Привязка контракта к реализации или фабрике. Опции: `transient` (по умолчанию), `scoped`, `singleton`, `disposable`, `threadsafe`. |
| `override <Contract> [-> <Impl>] [<opts>] [via <fn>] [tag "<t>"]` | Переопределение существующей привязки `(contract, tag)` в дочерней композиции. |
| `inject <Owner>.<field> tag "<t>"` | Выбор тегированной зависимости для поля структуры или параметра фабрики. |
| `root <name>: <Contract> [tag "<t>"]` | Корневая точка входа (не может зависеть от `scoped` или `disposable transient`). |
| `scoped_root <name>: <Contract> [tag "<t>"]` | Корневая точка входа, принимающая `<Name>Scope`. Дополнительно генерирует `with_<name>(f: fn(<Contract>) -> int) -> int` с авто-закрытием скоупа. |

**Auto-bind:** конкретные структуры (не `dyn Trait`), запрошенные корнем или зависимостью без явного `// @di bind`, автоматически привязываются как `transient`.

## Проверки графа (`di_resolve`)

- Отсутствует `composition` (`di_err_missing_comp`)
- Неизвестная база в `extends` (`di_err_unknown_base`) или цель `override` (`di_err_unknown_override`)
- Дубликаты привязок `(contract, tag)` (`di_err_duplicate_binding`) и корней (`di_err_duplicate_root`)
- Отсутствующие (`di_err_missing_dep`, с указанием контракта и владельца) и неоднозначные (`di_err_ambiguous`) зависимости
- Циклы любой длины (`di_err_cycle`, полная цепочка `A -> B -> C -> A`)
- **Captive dependency**: `singleton` не может прямо или транзитивно зависеть от `scoped` или `disposable transient` (`di_err_captive_dep`, полная цепочка `S -> M -> R`)
- `root` без скоупа не может зависеть от `scoped` или `disposable transient` (`di_err_scoped_in_root`)
- Неизвестная фабрика (`di_err_unknown_factory`) или структура (`di_err_unknown_impl`)

## CLI (многофайловый, `--comp`, `--mermaid`)

```sh
./build/rush pkg --manifest-dir packages/di/cli bundle --emit-program /tmp/di_cli.r

# Несколько файлов + выбор композиции + вывод в файл
./build/rush --io --status /tmp/di_cli.r -- domain.r app.r test_app.r --comp App -o app_di.r
./build/rush --io --status /tmp/di_cli.r -- domain.r app.r test_app.r --comp TestApp -o test_app_di.r

# Визуализация графа в Mermaid
./build/rush --io --status /tmp/di_cli.r -- domain.r app.r --comp App --mermaid -o app_di.mmd
```

## Файлы

- [Rush.toml](Rush.toml) — манифест (`codegen`, `lifecycle`)
- [src/model.r](src/model.r) — `DiSpec`, `di_override`, строковый пул, Builder API, форматирование цепочек ошибок
- [src/parser.r](src/parser.r) — парсер `di_parse_named`/`di_parse`, `extends`/`override`, автовайринг и auto-bind
- [src/graph.r](src/graph.r) — валидация графа, DFS-трассировка циклов и captive-цепочек
- [src/emit.r](src/emit.r) — кодогенерация (`impl`, `with_<root>`, `Disposable`) и `di_emit_mermaid`
- [cli/src/main.r](cli/src/main.r) — многофайловая CLI обёртка (`--comp`, `--mermaid`, `-o`)
- [tests/test.r](tests/test.r) — модульные тесты Builder API, парсера, auto-bind, `extends`/`override`, цепочек ошибок и Mermaid
