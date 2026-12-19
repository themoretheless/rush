# `gfx` — 2D/3D программная графика, кватернионы и меши для Rush

Вынесен из `std/` (`gfx2d.r`, `gfx3d.r`, `transform3.r`, `mesh.r`) в отдельный пакет поверх `use math`.

## Модули
- `gfx2d.r` — RGBA8 `Canvas`, примитивы, альфа-смешивание, кодирование и запись PNG (`save_png` без сжатия, `png_bytes_compressed` / `save_png_compressed` с фильтром Sub + RFC 1951 Fixed-Huffman LZ77 deflate).
- `gfx3d.r` — камера `look_at`, проекция `project3`, `line3`, `ray3`, `ray_triangle3`.
- `transform3.r` — кватернионы и аффинные трансформации `Transform3`.
- `mesh.r` — индексированные сетки `Mesh3`, `box3`, буфер глубины `Frame3` и плоское освещение.

Примеры лежат в `examples/` (`orbits.r`, `wave.r`, `mesh.r`).
