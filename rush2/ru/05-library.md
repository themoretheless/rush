# Библиотека: карта

Состояние: черновик D спецификации, 22 декабря 2026 года. Поведение: [spec/09-library.md](../spec/09-library.md). Точные объявления всех функций: [spec/api](../spec/api), 968 функций и 128 типов в 63 модулях. Отметка `[2]` означает второй этап, `[3]` третий.

Импортов нет: `json.parse`, `fs.read_text`, `math.sin` доступны сразу. Имя типа в библиотеке единственное, поэтому тип пишется без модуля: `Db`, `Image<Rgba8>`, `Vec3`.

## 1. Правила

| Правило | Зачем |
| --- | --- |
| Имя функции это то, что пишут не глядя | 592 функции черновика описали словами, без названий, шести читателям (языковым моделям трёх размеров), каждый написал свой вызов. Черновик угадал самый частый ответ в 367 случаях. Остальные имена, как правило, заменены: `cas` стал `compare_exchange`, `words` стал `split_whitespace`, `with` у `Mutex` стал `lock` |
| Другие ответы стали псевдонимами | их 1061 в `api/aliases.txt`. Незнакомое имя ищется там, текст исправляется, об этом сообщается. Имя, которое в родном языке значит другое, даёт сообщение, а не замену |
| Одна форма на одну мысль | `T(a: 1)` собирает из частей, `T.new`, `T.from(x)`, `T.parse(text)` делают из другого; `x.to_NAME()` вычисляет, `x.as_NAME()` читает как есть |
| Формат это модуль | текст: `parse` и `stringify`; байты: `decode` и `encode`; сжатие: `compress` и `decompress` |
| Метод без `mut self` даёт новое значение | `xs.sort()` меняет, `xs.sorted()` возвращает. Забытый результат это ошибка, поэтому спутать их нельзя |
| Наружу выходят только `fs net proc env term window mcp sql http` | остальное работает со значениями и байтами: в тестах, при компиляции, без прав. Поэтому `fs.write_bytes("a.png", png.encode(img))?`, а не `img.save("a.png")` |
| Чужие данные дают `Err`, а не остановку | размеры из файла сравниваются с остатком до выделения памяти; `depth: 128` ограничивает вложенность, `max: 256 * MIB` распакованный результат |
| Одна ошибка на всю библиотеку | `Error { text, kind, cause }`: `match fs.read_text(p) { Err(e) if e.kind == NotFound => … }` |
| У каждого быстрого ядра есть простая версия на Rush | она определяет результат, быстрые сравниваются с ней по битам |

## 2. Слои

Модуль пользуется только слоями ниже и модулями, которые стоят раньше в его строке, поэтому кругов нет.

**0. Язык**, известен без имени модуля.

| | |
| --- | --- |
| последовательности | `map filter zip sum sorted_by_key group_by chunks windows collect` у `[T]`, `List` и цепочек. Цепочка в объявлениях названа `Chain<T>`, в программе этот тип не пишут |
| контейнеры | `List`, `Map` и `Set` (помнят порядок вставки), `SortedMap`, `Deque`, `MinHeap`, `MaxHeap`, `Pool` (даёт ключи `Handle`) |
| текст | `split trim find replace lines chars`, `String` с `+=` |
| задачи и время | `Task Channel Mutex Atomic Once Duration` |
| ввод и вывод | `print eprint panic todo exit` |

**1. Байты и текст.**

| Модуль | Функции |
| --- | --- |
| `hex`, `base64` | `encode decode` |
| `checksum` | `crc32 crc32c adler32 xxh3` |
| `bytes` | `Reader(data)`: `take read_le read_be`; `List<u8>`: `push_le push_be` |
| `path` | `join file_name extension normalize matches` |
| `url` | `Url.parse percent_encode percent_decode` |

**2. Данные, без эффектов.**

| Модуль | Функции |
| --- | --- |
| `math` | `sin exp ln pow gamma`; то же методами: `x.sin()` |
| `rand` | `Rng(seed: 1)`: `range f32 normal shuffle sample`, одинаковые числа на всех машинах; `rng.at(i)` даёт витку `i` свой генератор |
| `stats` | `mean median quantile stddev linear_fit histogram` |
| `regex` | `re("[a-z]+")` проверяется при компиляции; `is_match find_all replace_all`, время пропорционально тексту |
| `civil` | `Date.parse add_months weekday`, `DateTime.parse format`, `Zone` |
| `diff` | `lines`: унифицированная разница двух текстов |
| `tensor` | `zeros from concat reshape permute matmul quantize` ([04](04-parallel-gpu-tensor.md)) |
| `nn` | `value_and_grad attention rms_norm cross_entropy`, `AdamW` |
| `geom` | `Vec3 Quat Mat4 Affine3 Ray Aabb`, `radians` |
| `geo`, `sdf` | сетки и тела с одинаковыми именами: `box cylinder extrude revolve`; `Sdf.union subtract to_mesh`, `Mesh.is_watertight volume` |
| `bvh` | `build raycast occluded closest_point`, вызываются и в ядрах |
| `color`, `image` | `Color.hex`, `resize blur adjust draw_text` |
| `scene` | `Scene.from_mesh add instance add_light flatten` |

**3. Форматы, без эффектов.**

| Модуль | Функции |
| --- | --- |
| `png jpeg qoi`, `stl obj ply`, `glb` | `decode encode`: картинка, сетка, сцена; `jpeg.encode` `[2]` |
| `json`, `toml`, `yaml` `[2]` | `parse<T> stringify`, `json.schema<T>` |
| `csv` | `parse<T> rows stringify` |
| `cbor` `[2]` | `decode<T> encode` |
| `gzip zlib zstd` | `compress decompress` |
| `html` | `format`: значения экранируются |
| `crypto` | `sha256 blake3 aes_gcm_encrypt ed25519_sign argon2id`, `Secret` |
| `weights`, `gguf`, `safetensors` | `decode encode`, `Weights.get`, `Weight.view` |
| `token` | `Tokenizer.encode decode apply_chat_template` |
| `tools` | `tool(f)`: функция как инструмент модели |
| `jsonrpc`, `http.wire` | разбор сообщений без сети, для `mcp` и `http` |

**4. Система.**

| Модуль | Функции |
| --- | --- |
| `fs` | `read_text write_text mmap walk read_dir`; запись заменяет файл целиком или никак |
| `term`, `env`, `cli` | `term.lines prompt`, `env.get secret args`, `cli.parse<Args>` |
| `proc` | `run spawn`: список аргументов, оболочки нет |
| `net` | `connect listen` |
| `time`, `entropy` | `time.now sleep zone`, `entropy.seed uuid token` |
| `log` | `debug info warn error`: шаблон хранит имена и значения полей |
| `task`, `sync` | `task.join yield_now`, `sync.lock_both` |
| `gpu` | `devices is_available stats` |
| `window` `[2]` | `open`, `next_frame`, `present` |

**5. Области.**

| Модуль | Функции |
| --- | --- |
| `render`, `inspect` | `raster depth object_ids`; `measure sheet check` ([06](06-3d-llm.md)) |
| `phys` `[2]` | `World.add_body step` |
| `http` | `get post serve json text` |
| `sql` | `open`, `Db.execute query<T> query_one<T> transaction` |
| `llm`, `eval` `[2]` | `plan load chat generate remote` |
| `mcp`, `dev` | другие серверы как модули; инструменты компилятора как функции ([07](07-agents-mcp.md)) |

Пакеты вне библиотеки: `mail sentry gost hub`. Для второго этапа названы, но ещё не объявлены `decimal bigint BitSet Lru xml zip tar`, наблюдение за файлами, UDP и метрики. Третий этап: свой TLS, точные булевы операции сеток, анимация. До этого TLS и SQLite берутся у системы.

## 3. Структура вместо разбора

Типизированный `parse` читает структуру напрямую: поле `T?` может отсутствовать, у поля со значением по умолчанию берётся оно, остальные обязательны, ошибка называет путь (`items[3].price: expected a number, got "x"`). По тем же правилам работают `toml`, строки `csv` и `sql`, схема инструмента и ответ модели, а `cli.parse<Args>()` читает так аргументы программы.

Текст с подстановками, переданный туда, где нужен шаблон, не склеивается. Функция получает куски текста и значения отдельно: `sql` привязывает значения, `html` экранирует, `log` хранит поля, а запись ниже включённого уровня значений даже не вычисляет. Поэтому внедрить SQL через `f"… {id}"` нельзя, а строка, собранная заранее, там не принимается.

## 4. Три программы

Файлы с одинаковым содержанием:

```rush
struct Args { dir: str = "." }

fn main() ! Error {
    let a = cli.parse<Args>()
    mut seen = Map<[u8; 32], str>()
    for e in fs.walk(a.dir)? {
        let sum = crypto.sha256(fs.mmap(e.path)?)
        match seen.get(sum) {
            Some(first) => print(f"{e.path} = {first}")
            None => seen[sum] = e.path
        }
    }
}
```

Прямая по точкам из таблицы:

```rush
struct Row { x: f64, y: f64 }

fn fit(table: str) -> (f64, f64) ! Error {
    let rows = csv.parse<Row>(table)?
    stats.linear_fit(rows.map(|r| r.x).collect(), rows.map(|r| r.y).collect())
}

test "a line is found again" {
    let (slope, start) = fit("x,y\n0,1\n1,3\n2,5\n")?
    assert (slope - 2).abs() < 1e-9 && (start - 1).abs() < 1e-9
}
```

Служба заметок:

```rush
struct Note { id: int = 0, text: str }

fn handle(db: Db, req: Request) -> Response ! Error {
    match (req.method, req.path_segments()) {
        (Get, ["notes"]) => http.json(db.query<Note>("select id, text from notes order by id")?)
        (Post, ["notes"]) => {
            let note = req.json<Note>()?
            http.json(db.query_one<Note>(f"insert into notes (text) values ({note.text}) returning id, text")?, status: 201)
        }
        _ => http.text("not found", status: 404)
    }
}

fn main() ! Error {
    let db = sql.open("notes.db")?
    db.execute("create table if not exists notes (id integer primary key, text text not null)")?
    http.serve("127.0.0.1:8080", |req| handle(db, req))?
}
```

Каждый запрос это задача в своём регионе: остановка в одном не задевает другие, память возвращается целиком. Права этой программы видны из неё самой: порт 8080 и файл `notes.db`.

Программы длиннее лежат в `tests/programs`: деталь для печати, игра, чат с моделью, обучение, фотографии, служба с базой, поиск по файлам, сервер инструментов.
