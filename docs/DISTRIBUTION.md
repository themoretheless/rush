# Комплект командной строки Rush 0.1.0

Платформа — macOS arm64 на Apple Silicon. Для сборки проектов нужен Clang из инструментов разработчика Apple. Для зависимостей из репозиториев нужен Git. Компилятор и менеджер пакетов уже собраны. Python и Rust для запуска не требуются.

Распакуйте архив и перейдите в каталог с этим файлом. Добавьте в PATH каталог `bin` — в нём лежит только `rush`, поэтому конфликтов с системными утилитами нет. Рядом с `bin` сохраните `libexec/` (внутренние инструменты `pkg`, `mcp`, `doctor` и `hub`, вызываемые как `rush pkg`, `rush mcp`, `rush doctor` и `rush hub`), `include/rush.h` (C/C++ ABI заголовок) и `lib/` (`librush_asm.a` и `aot_main.o` для AOT-сборки приложений).

```sh
export PATH="$PWD/bin:$PATH"
rush --version
rush doctor
rush -e 'use math; vec3(2,3,6) * 2'
rush examples/math.r
out=$(mktemp -d)
cd "$out"
rush pkg new --bin scene
cd scene
rush pkg sync
rush pkg run --offline
```

[Управление проектом и зависимости из Git](PACKAGES.md) · [Математика, 2D, 3D и LLM](STDLIB.md) · [Сигнатуры для редактора и LLM](stdlib.json)

В руководствах команды `make` относятся к работе с полным репозиторием. В распакованном комплекте используйте `rush` и `rush pkg` (вместо `build/rush` и `build/libexec/pkg`) после настройки PATH. В `libexec/pkg` находится пакетный менеджер (исходники в `tools/pkg`), в `libexec/mcp` — MCP-сервер (`rush mcp`), в `libexec/doctor` — проверка окружения (`rush doctor`), в `libexec/hub` — локальный оркестратор и дашборд (`rush hub`), в `include/rush.h` — C/C++ заголовок ABI, в `lib/` — `librush_asm.a` и `aot_main.o`. Другие исходники в архиве — стандартные модули, примеры и файлы проверок для справки.
