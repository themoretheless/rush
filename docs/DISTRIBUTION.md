# Комплект командной строки Rush 0.1.0

Платформа — macOS arm64 на Apple Silicon. Для сборки проектов нужен Clang из инструментов разработчика Apple. Для зависимостей из репозиториев нужен Git. Компилятор и менеджер пакетов уже собраны. Python и Rust для запуска не требуются.

Распакуйте архив и перейдите в каталог с этим файлом. Добавьте в PATH весь каталог `bin`. Сохраните рядом с двумя программами `bin/librush_asm.a` и `bin/obj/aot_main.o`. Они нужны для сборки приложений.

```sh
export PATH="$PWD/bin:$PATH"
rush --version
rush -e 'use math; vec3(2,3,6) * 2'
rush examples/kv.r
out=$(mktemp -d)
rush --io examples/mesh.r -- "$out/mesh.png"
open "$out/mesh.png"
cd "$out"
rush new scene
cd scene
rush run
rush test --locked
```

[Управление проектом и зависимости из Git](PACKAGES.md) · [Математика, 2D, 3D и LLM](STDLIB.md) · [Сигнатуры для редактора и LLM](stdlib.json)

В руководствах команды `make` относятся к работе с полным репозиторием. В распакованном комплекте заменяйте `build/rush-asm` на `rush-asm` и `build/rush` на `rush` после настройки PATH. В `bin/rush-pkg` находится пакетный менеджер (исходники в `tools/pkg`). Другие исходники в архиве — стандартные модули, примеры и файлы проверок для справки.
