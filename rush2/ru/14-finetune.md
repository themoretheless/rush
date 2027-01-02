# Дообучение готовых моделей в Rush 2

Все команды выполняются из `rush2`. Для сборки на Apple Silicon запустите `make rush NODBG=1`. Примеры читают локальные файлы. Укажите свой GGUF, готовые веса скачивать не требуется.

Флаги `--allow` и `--only-allow` задают права для `rush run`. У исполняемого файла из `rush build` при самостоятельном запуске есть права пользователя. В обоих случаях сигнатура с `uses` ограничивает действия вызванной функции. См. [модель прав](../spec/05-effects-concurrency.md).

| Задача | API | Программа |
|---|---|---|
| Обучение с нуля | `transformer.new` | [train.rush](../examples/llm/train.rush) |
| Обучение с нуля с проверкой и восстановлением | `transformer.resume` и `fit_distributed` | [pretrain.rush](../examples/llm/pretrain.rush) |
| Продолжить обучение генеративной модели | `finetune.open` или `finetune.load` | [finetune.rush](../examples/llm/finetune.rush) |
| Использовать адаптер для генерации | `finetune.attach` | [adapter.rush](../examples/llm/adapter.rush) |
| Обучить модель эмбеддингов на парах текстов | `encoder.load` | [embeddings.rush](../examples/llm/embeddings.rush) |
| Найти тензоры в GGUF и рассчитать объём адаптеров | `gguf.directory` и `finetune.directory_plan` | [tensors.rush](../tools/tensors.rush) |
| Обучить именованные тензоры своего графа | `finetune.custom` | [custom.rush](../examples/llm/custom.rush) |
| Запустить несколько локальных процессов | `distributed.from_env` | [ranks.rush](../tools/ranks.rush) |

## Начать с нескольких строк

```rush
fn main() ! Error {
    let c = finetune.Config(method: LoRA, rank: 4, alpha: 8, lr: 0.0003, context: 128)
    mut job = finetune.open("base.gguf", c)?
    let samples = [job.example("The capital of France is", " Paris.")?,
                   job.example("The capital of Germany is", " Berlin.")?]
    let validation = [job.example("The capital of Italy is", " Rome.")?]
    print(job.evaluate_examples(validation)?.loss)
    job.fit_examples(samples, steps: 3, batch: 2)?
    print(job.evaluate_examples(validation)?.loss)
    job.save_adapter("city.adapter.gguf")?
    job.checkpoint("city.ckpt")?
}
```

Для повторения на своих данных соберите программу один раз. В следующих командах `MODEL` указывает на модель Qwen2.5. Выберите новый префикс вывода для каждого эксперимента. Флаг `--plan` показывает размеры до выделения массивов оптимизатора.

```sh
MODEL=/path/to/qwen2.5-0.5b.gguf
mkdir -p build/ft
cat > build/ft/train.jsonl <<'EOF'
{"prompt":"The capital of France is","completion":" Paris."}
{"prompt":"The capital of Germany is","completion":" Berlin."}
{"prompt":"The capital of Spain is","completion":" Madrid."}
{"prompt":"The capital of Japan is","completion":" Tokyo."}
EOF
cat > build/ft/valid.jsonl <<'EOF'
{"prompt":"The capital of Italy is","completion":" Rome."}
{"prompt":"The capital of Austria is","completion":" Vienna."}
EOF
./build/rush build -o build/ft/tune examples/llm/finetune.rush
./build/ft/tune "$MODEL" build/ft/train.jsonl build/ft/city --plan --method QLoRA --rank 4 --alpha 8
RUSH_MEMORY_MB=1536 ./build/ft/tune "$MODEL" build/ft/train.jsonl build/ft/city \
    --jsonl --valid build/ft/valid.jsonl --method QLoRA --rank 4 --alpha 8 \
    --lr 0.0003 --context 32 --batch 2 --steps 2
```

`--jsonl` читает строгие пары `prompt` и `completion`. Префикс участвует во внимании. Ошибка считается только для токенов ответа. Пробел в начале ответа значим. При `--eos` добавляется предсказание конца ответа. Если токены уже получены из шаблона чата, передайте `finetune.Example(ids: ids, start: первый_индекс_ответа)`. Для одного примера достаточно `job.step(ids, start: prompt.len())?`. Слишком длинные примеры отклоняются целиком.

Потери в батче усредняются по числу предсказываемых токенов. `step_examples` обрабатывает весь переданный батч один раз. `fit_examples` на каждом шаге выбирает циклический отрезок с псевдослучайным началом. Валидация не продвигает генератор случайных чисел. Учебные данные в примере слишком малы для вывода о качестве модели.

### Сплошной текст и полное обновление весов

Без `--jsonl` входной файл считается единым текстом UTF-8. `--window N` выбирает N предсказаний на процесс и требует как минимум N + 1 токен. Для обучения из Rush используйте `job.fit(job.encode(text), steps: 10, window: 64)?`. На практике удобно сохранить токены в отдельной переменной.

```sh
./build/ft/tune "$MODEL" train.txt build/ft/dense --method Full --target attn_q --target attn_v \
    --context 128 --window 32 --steps 2 --lr 0.000002 --valid held.txt
```

`Full` без `--target` обновляет все параметры, участвующие в вычислении. Для LoRA и QLoRA по умолчанию выбраны матрицы запросов и значений. Повторите `--target` для других ролей или точных имён, например `--target blk.0.attn_q.weight`. Несуществующие, повторные и пересекающиеся цели дают ошибку. `--max-parameters N` ограничивает число обучаемых скаляров.

## Память и форматы

| Режим | Что хранится на шаге |
|---|---|
| [LoRA](https://arxiv.org/abs/2106.09685) | Исходные матрицы остаются в GGUF. Для матрицы `W` формы `[out, in]` обучаются `A[rank, in]` и `B[out, rank]`. Рабочая матрица равна `W + (alpha / rank) B A`. Изначально `B = 0`. |
| [QLoRA](https://arxiv.org/abs/2305.14314) | Базовые проекции заморожены в четырёх битах. Уже четырёхбитные GGUF читаются напрямую. Другие проекции упаковываются в NF4. Множители адаптера и градиенты остаются в F32. |
| `Full` | Выбранные тензоры разворачиваются в обучаемые F32. Невыбранные сохраняют исходное представление. |

Кодовая книга [NF4](https://github.com/bitsandbytes-foundation/bitsandbytes/blob/main/csrc/kernels.cu) содержит 16 уровней. На 64 числа берётся одна шкала. Для каждых 256 шкал сохраняются минимум и максимум F32 и 8-битные коды шкал. Это внутреннее представление Rush. При обратном проходе используется транспонирование тех же декодированных значений. У генеративных моделей словарь и выходная матрица остаются в исходном формате. Для `custom` квантуются выбранные матрицы. Начальные ответы QLoRA могут отличаться от исходных из-за повторного квантования.

`job.plan()` сообщает имена целей, число параметров, размер всех тензоров исходного файла, число четырёхбитных матриц и добавочные байты NF4. `optimizer_bytes` учитывает два момента AdamW, по 4 байта на параметр. Добавьте ещё по 4 байта на параметры и градиенты, память значений прямого и обратного проходов, буферы обмена и экспорта. Пиковое потребление больше суммы полей плана. Оптимизатор работает в оперативной памяти. Для полного обучения Qwen2.5 0.5B в проверке выставлен `RUSH_MEMORY_MB=24576`. Значение подбирают по доступной памяти. Каждому процессу нужна своя обучаемая копия.

## Сохранение и продолжение

Для каждой контрольной точки, отдельного адаптера и полной модели сначала создаётся временный файл рядом с целевым. После успешной записи он заменяет целевой файл. Нужны права создавать файлы в этом каталоге. Если создать временный файл нельзя, операция завершится ошибкой, сохранив предыдущую версию. Атомарность обеспечивается для одного файла. При прерывании между экспортами продолжайте обучение из `.ckpt`.

В `pretrain.rush`, `finetune.rush`, `embeddings.rush` и `custom.rush` флаг `--save-every 100` сохраняет контрольную точку после каждых 100 обновлений текущего запуска. Последняя неполная группа шагов тоже сохраняется. По умолчанию запись происходит только в конце. Промежуточные записи заменяют тот же `.ckpt`. Для возобновления укажите тот же префикс, `--resume` и число оставшихся шагов. Адаптер и объединённый GGUF экспортируются после последнего шага.

```sh
RUSH_MEMORY_MB=1536 ./build/ft/tune "$MODEL" build/ft/train.jsonl build/ft/city \
    --jsonl --valid build/ft/valid.jsonl --resume --batch 2 --steps 2 --merge
./build/rush --allow fs.read run examples/llm/adapter.rush \
    "$MODEL" build/ft/city.adapter.gguf 'The capital of France is' --tokens 4
```

* `city.ckpt` хранит конфигурацию, шаг, параметры, оба момента AdamW и состояние генератора. `finetune.resume(base, path)` проверяет контрольную сумму, формы, значения и SHA-256 исходной модели. Для воспроизведения подайте тот же корпус, режим ввода, батч, размер окна, число процессов и устройство. `--steps` задаёт число дополнительных шагов. Метод, ранг, коэффициенты и цели восстанавливаются из файла.
* `city.adapter.gguf` содержит [пары тензоров LoRA в GGUF](https://github.com/ggml-org/llama.cpp/blob/master/src/llama-adapter.cpp), параметры Rush и привязку к базе. `finetune.attach(base, path)?` даёт обычную `llm.Model` для `complete` и `chat`. `finetune.from_adapter` возвращает состояние обучения с чистым оптимизатором. Для QLoRA подключение в Rush восстанавливает и NF4. Для переноса на движок без этой схемы используйте объединённый GGUF.
* `city.gguf` создаётся при `--merge` или `Full`. Обученные и заново упакованные тензоры записываются в F32. Размер файла может существенно вырасти. `job.save(path)` записывает матрицы частями. `job.weights()` создаёт снимок в памяти. Для точного сравнения с обучением Rush использует входы и KV-кэш F32, когда этого требует адаптированная база. У внешнего движка свои правила округления.
* Сторонний GGUF LoRA без контрольной суммы Rush загружается явным вызовом `finetune.import_lora(base, data)?` или с `--external` в `adapter.rush`. Нужны совпадающая архитектура, полный комплект пар A/B, один ранг и типы F32, F16 или BF16. Ответственность за соответствие исходной модели лежит на поставщике файлов. Повреждённые адаптеры Rush этим путём загрузить нельзя.

Для [разделённого GGUF](https://github.com/ggml-org/llama.cpp/blob/master/tools/gguf-split/gguf-split.cpp) передайте один путь в качестве базы и каждый оставшийся через `--part путь`. В Rush вызовите `gguf.open_parts(paths)?` или `gguf.join(files)?`, далее `finetune.load`, `resume_on` или `adapter_on`. Порядок задаётся `split.no`. В контрольную сумму входят все части, поэтому для продолжения нужны те же файлы.

## Эмбеддинги BERT и Nomic BERT

`encoder.load` поддерживает [BERT](https://github.com/ggml-org/llama.cpp/blob/master/src/models/bert.cpp) с позиционными эмбеддингами и [Nomic BERT](https://github.com/ggml-org/llama.cpp/blob/master/src/models/nomic-bert.cpp) с совмещённой проекцией QKV, полным RoPE и SwiGLU. Внимание двунаправленное. Один вход соответствует одному сегменту. Поддержаны среднее по токенам, выбор CLS и последнего токена с последующей нормировкой по L2. `wordpiece.from_gguf` читает [словарь BERT](https://github.com/ggml-org/llama.cpp/blob/master/src/llama-vocab.cpp) с `▁` в начале слова. Для собственного токенизатора передайте полную последовательность с граничными токенами в `embed_ids`.

```rush
fn main() ! Error {
    let weights = gguf.open_parts(["nomic.gguf"])?
    mut model = encoder.load(weights, finetune.Config(rank: 4, alpha: 8, lr: 0.0001))?
    let train = [model.pair("a model", "a neural network", 1)?,
                 model.pair("a model", "weather forecast", 0)?]
    print(model.similarity("a model", "a neural network")?)
    for _ in 0..4 { print(model.step(train)?) }
    let v = model.embed("a model")?
    print(v.len())
    model.save_adapter("search.adapter.gguf")?
}
```

`embeddings.rush` читает по одной записи `{"left":"a model","right":"a neural network","score":1}` в строке. Цель лежит в диапазоне от −1 до 1. Потери равны среднему квадрату отклонения косинусного сходства от заданного значения. `0` обозначает ортогональность. Один шаг использует весь набор. В распределённом режиме примеры делятся между участниками по номеру строки.

```sh
./build/rush build -o build/ft/embed examples/llm/embeddings.rush
./build/ft/embed nomic.gguf pairs.jsonl build/ft/search --valid held.jsonl --method LoRA --steps 4
```

Возобновить обучение можно через `encoder.resume(weights, path)?`. Для использования отдельного адаптера подойдёт `encoder.adapter_on(weights, path)?`. Оба вызова проверяют базу и контрольную сумму.

## Другие архитектуры и произвольные GGUF

Для сети с несколькими ветвями, остаточными связями или общими параметрами используйте [`gguf.Network`](14-layers.md#граф-с-ветвлением-в-gguf). После добавления описания в файл доступны `predict`, `train`, `train_labels` и распределённые варианты. При возобновлении обучения и при обмене градиентами проверяется и само описание сети.

Перед написанием своего графа попробуйте [автоматическое распознавание](14-layers.md#распознать-gguf). Функция `gguf.detect(w)?` проверяет граф, `finetune.auto_plan(w, config)?` оценивает объём обучения, а `finetune.auto(w, config)?` возвращает `DecoderJob`, `EncoderJob` или `DenseJob`. Для одного файла можно сразу вызвать `finetune.open_auto(path, config)?`. Для продолжения из контрольной точки используйте `finetune.resume_auto(w, checkpoint)?`.

Сначала посмотрите, какие слои есть в файле. [Утилита просмотра](../tools/tensors.rush) читает оглавление и метаданные. Ей достаточно разрешения на чтение. Для многотомного GGUF добавьте каждый следующий файл через `--part`.

```sh
./build/rush build -o build/ft/tensors tools/tensors.rush
./build/ft/tensors "$MODEL" --contains attn_q.weight
./build/ft/tensors "$MODEL" --target blk.0.attn_q.weight --method QLoRA --rank 4 --json
```

Без фильтра команда показывает все тензоры в порядке файла. `--contains` отбирает имена по подстроке. Для точных имён повторяйте `--target`. Добавьте `--method LoRA`, `--method QLoRA` или `--method Full`, чтобы проверить выбор, посчитать число параметров и оценить размер буферов **для своего графа**. Укажите `--max-parameters` для жёсткой границы. В поле `plan.targets` перечислены выбранные тензоры. Встроенный граф декодера имеет свои правила выбора и упаковки матриц. Его размеры показывает `finetune.rush --plan`.

В коде используйте `let d = gguf.directory(["model.gguf"])?`. Метод `d.get("blk.0.attn_q.weight")` возвращает описание одного тензора, а `d.tensors()` — список всех. Поле `part` содержит номер части, начиная с нуля, `offset` — смещение в байтах от начала этой части. Утилита читает заголовок порциями по 64 КиБ. Для длинного значения может понадобиться буфер большего размера. Память под сами веса при просмотре не выделяется.

Вызов `finetune.directory_plan(d, config)?` даёт такой же план, как `finetune.custom_plan(w, config)?` для уже загруженных весов. При переходе к обучению откройте файлы через `gguf.open_parts`. Загрузчик заново проверит состав и размеры модели.

[Пример с обычными структурами](../examples/llm/gguf_layers.rush) передаёт экземпляр `Batch` прямо в `job.train(batch)?`. В [разборе примера](14-structures.md#как-связать-структуру-с-gguf) показано, как вернуть обновлённые матрицы в поля модели и проверить совпадение предсказаний.

### Своя функция потерь

`finetune.custom` работает с именами тензоров и обходит требования готовых графов к архитектуре, словарю и системе имён. Например, для классификатора с одной матрицей `head` и двумя признаками можно задать свой прямой проход.

```rush
type Matrix = Tensor<f32, [_, _]>

fn objective(p: List<Matrix>) -> f32 {
    let x = Matrix.from([1.0, 0.0, 0.0, 1.0], [2, 2])
    nn.cross_entropy(x.matmul(p[0].transpose()), [1, 0])
}

fn main() ! Error {
    mut base = weights.Weights()
    base.add("head", Matrix.from([0.9, 0.1, 0.1, 0.9], [2, 2]))
    let w = gguf.decode(gguf.encode(base))?
    mut job = finetune.custom(w, finetune.Config(method: LoRA, targets: ["head"], rank: 1, alpha: 1, lr: 0.05))?
    for _ in 0..20 { print(job.minimize(|p| nn.value_and_grad(objective, p))?) }
    job.save("classifier.gguf")?
}
```

Функцию `objective` задаёт автор модели. Для готового файла замените создание `base` и `w` на `let w = gguf.open_parts(["model.gguf"])?`. Пример [custom.rush](../examples/llm/custom.rush) подгоняет выбранный линейный слой к заданным активациям. Во втором GGUF должны быть матрицы `inputs[batch, in]` и `outputs[batch, out]`.

* `targets` содержит точные имена. Порядок в `job.matrices()?` совпадает с `job.plan().targets`, то есть с порядком тензоров в модели. `job.index(name)?` позволяет получить позицию по имени. В режиме `Full` без целей выбираются все доступные параметры, для адаптеров выбираются матрицы.
* Для скаляра форма в вычислении равна `[1, 1]`, для вектора — `[1, n]`. У тензоров размерности до восьми последняя ось задаёт столбцы, остальные оси объединяются в строки. При сохранении восстанавливается исходная форма. Для LoRA каждая матрица двух последних осей получает свою пару множителей. Вызовы `job.matrices()` и `job.minimize` разворачивают выбранные матрицы в F32. Для большой модели укажите только нужные имена или используйте `job.train`.
* Если производные уже вычислены, вызовите `job.step(loss, gradients)?`. Для адаптеров производные по матрицам автоматически переводятся в производные по множителям. `step_distributed(mut group, loss, gradients, count, objective_id)` принимает среднюю локальную потерю, производные, вес локальной выборки и общее имя задачи.
* `resume_custom`, `custom_adapter` и `import_custom_lora` принимают исходный набор весов. Содержимое исходных файлов остаётся неизменным. Неизвестный тип можно сохранить в нетронутом тензоре. Чтобы обучать такой параметр, задайте его декодер в Rush и замените запись под тем же именем через `w.add(name, tensor)` до создания тренера. Все участники и возобновлённые запуски должны повторять эту подготовку.
* Форматы GGUF 2 и 3 читаются с порядком байтов little-endian. Список реализованных [типов](../std/weights.rush) и [проверки декодирования блоков](../tests/std/llm/ggml_blocks.rush) разделяют численные веса и целочисленные индексы. Назначенные коды [GGML](https://github.com/ggml-org/llama.cpp/blob/master/ggml/include/ggml.h) проверяются по [размерам блоков](https://github.com/ggml-org/llama.cpp/blob/master/ggml/src/ggml-common.h). Для встроенного генеративного графа доступны `llama`, `qwen2`, `qwen3`, `qwen2moe`, `qwen3moe` и `gemma3` в поддержанных конфигурациях. Загрузчик сообщает о неподходящей форме, типе или токенизаторе. Один заголовок GGUF не определяет вычисления новой архитектуры.

### Проекции по имени без разворачивания всей матрицы

Для большого слоя используйте `job.train`. Пример ниже читает `head` из файла предыдущего примера. `g.input` вводит данные в граф, `g.linear` вычисляет `x Wᵀ` и при наличии адаптера прибавляет поправку через два маленьких произведения. Ошибка в имени или форме возвращается через `?`.

```rush
fn objective(g: finetune.Layers) -> finetune.Loss ! Error {
    let x = Tensor<f32, [_, _]>.from([1.0, 0.0, 0.0, 1.0], [2, 2])
    let logits = g.linear("head", g.input(x))?
    Ok(record.cross_entropy(logits, [1, 0]))
}

fn main() ! Error {
    let w = gguf.open_parts(["classifier.gguf"])?
    let c = finetune.Config(method: QLoRA, rank: 1, alpha: 1, targets: ["head"])
    mut job = finetune.custom(w, c)?
    print(job.loss(objective)?)
    for _ in 0..10 { print(job.train(objective)?) }
    job.save_adapter("head.adapter.gguf")?
}
```

Можно вызывать слой повторно, складывать активации, использовать `.silu()`, `record.rms_norm` и `record.attention`. `g.embedding(name, ids)?` собирает строки. `g.vector(name, n)?` повторяет смещение или коэффициенты нормализации для `n` строк. `g.linear(name, x, part: i)?` выбирает матрицу из нескольких экспертов. Замороженные слои проводят градиент ко входу. Потеря, независимая от всех выбранных параметров, отклоняется. `job.forward(|g| ...)?` возвращает обычный тензор F32. `finetune.Activation` и `finetune.Loss` существуют в записи одного вызова.

Для готовой выборки входов и ожидаемых выходов доступна [программа обучения проекции](../examples/llm/custom.rush). Укажите один и тот же индекс `--panel` при продолжении работы с экспертом. `--merge` дополнительно сохраняет GGUF со всеми весами.

Вот как подготовить `pairs.gguf` для проверки слоя с 768 входами и 768 выходами. Для обучения на реальных данных замените две случайные матрицы измеренными активациями. Строки с одинаковым номером должны соответствовать одному примеру.

```rush
fn main() ! Error {
    mut rng = Rng(seed: 123)
    let x = Tensor<f32, [_, _]>.randn([8, 768], mut rng, scale: 0.1)
    let y = Tensor<f32, [_, _]>.randn([8, 768], mut rng, scale: 0.1)
    mut w = weights.Weights()
    w.add("inputs", x)
    w.add("outputs", y)
    fs.write_bytes("pairs.gguf", gguf.encode(w))
}
```

```sh
./build/rush build -o build/ft/layer examples/llm/custom.rush
./build/ft/layer nomic.gguf blk.0.attn_output.weight pairs.gguf build/ft/layer1 \
    --method QLoRA --steps 10
```

## Обучение в нескольких процессах

Положите копию модели и входных файлов на каждый узел. При параллелизме по данным каждый процесс хранит все веса и своё состояние оптимизатора. Для одной машины сначала соберите **программу обучения**. Запускающий скрипт выбирает свободный порт на `127.0.0.1`. Следующий пример использует JSONL из начала главы.

```sh
./build/rush build -o build/ft/worker examples/llm/finetune.rush
RUSH_DDP_KEY=$(openssl rand -hex 32) RUSH_MEMORY_MB=1536 \
  ./build/rush --allow env --allow proc --allow listen:0 tools/ranks.rush 2 \
    ./build/ft/worker "$MODEL" build/ft/train.jsonl build/ft/parallel \
    --jsonl --valid build/ft/valid.jsonl --method LoRA --rank 4 --alpha 8 \
    --lr 0.0003 --context 32 --batch 1 --steps 2 --device Auto --distributed
```

* `--batch 1` задаёт число примеров **на процесс**. Два процесса берут два разных примера на шаг. Потери и градиенты локальных батчей взвешиваются по числу целевых токенов. Для эмбеддингов вес равен числу пар. На одном узле `tools/ranks.rush` передаёт переменные окружения, дожидается всех процессов и возвращает ошибку, если хотя бы один завершился неуспешно.
* `--device Cpu` выбирает CPU по умолчанию. `Auto` задействует доступный GPU, `Gpu` требует GPU. Программный эквивалент — `job.use_device(Gpu)?`. На GPU выполняются плотные обучаемые матричные произведения и обе производные. Декодирование и произведения замороженной базы, внимание, оптимизатор и обмен выполняются на CPU. Повторный запуск с другим устройством разрешён, округление может отличаться.
* Если в системе несколько CUDA-устройств, замените `2` перед программой на `--cuda 2,0`. Запускающий скрипт задаст `CUDA_VISIBLE_DEVICES=2` для первого процесса и `CUDA_VISIBLE_DEVICES=0` для второго. На Apple Silicon два процесса с `Gpu` делят системный GPU.
* Для запуска на разных машинах запустите `worker` с одинаковыми аргументами и `--distributed` на каждой. Задайте `WORLD_SIZE`, `MASTER_ADDR` (адрес узла 0, доступный остальным), `MASTER_PORT`, отдельный `RANK` от нуля до `WORLD_SIZE - 1`. Передайте общий случайный `RUSH_DDP_KEY` через окружение, новый для каждого запуска. Нулевой процесс слушает порт и тоже выполняет шаги. Остальные подключаются к нему. По умолчанию ожидание подключения или обмена ограничено 120 секундами, в CLI есть `--timeout` в секундах. Заголовки и хеши блоков проверяются с помощью HMAC-SHA256. Данные в TCP передаются **открытым текстом**. Используйте изолированную сеть или шифрованный туннель.
* В примерах только процесс 0 сохраняет результат. Для `--resume` положите один и тот же контрольный файл на каждый узел. Процессы сравнивают состояние обучения, раскладку градиентов и план выборки. При несовпадении, таймауте или обрыве соединения остановите всю группу. Начните новый запуск от последней общей контрольной точки. Протокол с подтверждениями не гарантирует атомарное восстановление при потере связи во время окончательного подтверждения.

### Изменить число процессов после сохранения

У `--batch` значение локальное. Чтобы сохранить два примера на шаг, в одном процессе укажите `--batch 2`, а в двух — `--batch 1`. В примере используются файлы JSONL и `worker` из команд выше. Имя `switch` должно быть свободно перед первым запуском.

```sh
RUSH_THREADS=4 RUSH_MEMORY_MB=8192 ./build/ft/worker "$MODEL" build/ft/train.jsonl build/ft/switch \
    --jsonl --valid build/ft/valid.jsonl --method QLoRA --rank 4 --alpha 8 \
    --lr 0.0003 --context 32 --batch 2 --steps 1
RUSH_THREADS=4 RUSH_MEMORY_MB=8192 RUSH_DDP_KEY=$(openssl rand -hex 32) \
  ./build/rush --allow env --allow proc --allow listen:0 tools/ranks.rush 2 \
    ./build/ft/worker "$MODEL" build/ft/train.jsonl build/ft/switch \
    --jsonl --valid build/ft/valid.jsonl --resume --batch 1 --steps 1 --distributed
```

Оба участника читают `switch.ckpt`. Метод, параметры адаптера, шаг, моменты AdamW и состояние выборки восстанавливаются из файла. Во второй команде `--steps 1` означает один **дополнительный** шаг. Чтобы вернуться к одному процессу, запустите `worker` напрямую с `--resume --batch 2` и теми же данными. Флаг `--distributed` в таком запуске опускается.

В [проверке смены числа процессов](../tests/llm_integration/restart_finetune.py) эталоном служит непрерывный запуск на CPU. Проверка сравнивает потери на обоих шагах и каждый байт контрольной точки и экспортированных весов. При другом порядке суммирования, устройстве или общем размере пакета численные результаты могут отличаться.

### Своя модель с нуля

Если модель собрана из [типизированных слоёв](14-layers.md#сохранить-шаг-и-продолжить), у `nn.AdamW` и `nn.SGD` есть метод `step_distributed`. Он объединяет градиенты с учётом размера локальной выборки, сверяет модель и состояние оптимизатора и выполняет один шаг.

Для [обучения с нуля](../examples/llm/pretrain.rush) подготовьте обычный текст UTF-8. В примере каждый из трёх процессов обрабатывает 8 предсказаний за шаг. При словаре из 256 байтов достаточно хотя бы 25 байтов общего текста. Можно увеличить `--vocabulary` для обучения пар токенов. Для однопроцессного запуска используйте тот же исполняемый файл без `--distributed` и без `tools/ranks.rush`.

```sh
mkdir -p build/ft
printf '%s\n' 'The capital of France is Paris. The capital of Germany is Berlin. The capital of Japan is Tokyo. The capital of France is Paris.' > build/ft/train.txt
printf '%s\n' 'The capital of Italy is Rome.' > build/ft/valid.txt
./build/rush build -o build/ft/pretrain examples/llm/pretrain.rush
RUSH_DDP_KEY=$(openssl rand -hex 32) ./build/rush --allow env --allow proc --allow listen:0 \
    tools/ranks.rush 3 ./build/ft/pretrain build/ft/train.txt build/ft/start \
    --vocabulary 256 --dim 32 --heads 4 --layers 2 --seed 7 --context 32 --window 8 \
    --steps 6 --save-every 2 --valid build/ft/valid.txt --distributed --device Auto
```

В `build/ft/start.gguf` будет готовая модель для `llm.load`, в `build/ft/start.ckpt` — состояние `transformer.Trainer`, включая токенизатор. Сохранённое состояние можно восстановить с помощью `transformer.resume`. Если нужна новая фаза обучения с адаптерами, передайте `start.gguf` в `finetune.open`.

### API распределённого шага

Для локального запуска вызовите в родительской программе `distributed.launch("./worker", args, size: 2)?`, где `args` — аргументы уже собранного файла, включая `--distributed`. Запускатель передаёт переменные через окружение дочерних процессов. Родительское окружение остаётся прежним. Для этого нужны права `env`, `proc` для выбранного файла и `listen:0`. Через `cuda: [2, 0]` можно назначить двум процессам разные номера карт. Запускайте родительскую программу напрямую или через `rush run`. В режиме `--sandbox` передача окружения недоступна.

Для Windows x86-64 собирайте исполняемые файлы с `--target windows-x86_64` и расширением `.exe`. Для TCP укажите IPv4, IPv6 либо `localhost`. Рантайм Windows поддерживает прямые TCP-соединения без TLS. Для Linux ARM64 используйте `--target linux-arm64`.

Следующий фрагмент выполняется в каждом дочернем процессе.

```rush
fn main() ! Error {
    mut job = finetune.open("base.gguf", finetune.Config(method: QLoRA, context: 128))?
    let ids = job.encode(fs.read_text("train.txt")?)
    mut group = distributed.from_env()?
    let writer = group.rank() == 0
    let loss = job.fit_distributed(mut group, ids, steps: 4, window: 32)?
    if writer {
        print(loss)
        job.checkpoint("parallel.ckpt")?
        job.save_adapter("parallel.adapter.gguf")?
    }
    group.barrier("saved")?
    group.close()
}
```

* `group.barrier(name)?` дожидается всех процессов с одинаковым непустым именем и номером раунда. В примере они дожидаются записи на процессе 0. Эта операция не изменяет `group.rounds()`. При больших файлах учтите время сохранения в `--timeout`.
* `transformer.Trainer` и `finetune.FineTuner` принимают один корпус во всех процессах. `fit_distributed` выбирает случайное начало и выдаёт каждому процессу `window` непересекающихся позиций предсказания. Для `N` процессов нужно хотя бы `N * window + 1` токенов. `step_distributed(mut group, local_ids)` принимает уже разделённые данные разной длины. `step_batch` на одном процессе позволяет проверить такой шаг.
* `job.fit_examples_distributed(mut group, samples, steps: 2, batch: 1)?` обучает по размеченным ответам. `encoder` делит список пар по остатку от деления индекса на размер группы. Пустые локальные батчи отклоняются.
* В собственном графе вызовите `job.train_distributed(mut group, count, objective_id, objective)?`. Обработайте свою часть выборки и верните **среднее** по `count` наблюдениям. Задайте одинаковый идентификатор задачи. Включите в него всё, что должно совпадать у участников, например имя функции потерь и хеш общего корпуса. Код функции участники не пересылают и не сравнивают.
* Для своего оптимизатора используйте `group.reduce(mut gradients, local_mean_loss, count, state)?`. Передайте положительное число наблюдений и одинаковый 32-байтный отпечаток состояния. После успешного обмена градиенты заменены общим средним, результат содержит `loss` и `tokens`. Процесс 0 накапливает взвешенные суммы в F64 в порядке номеров процессов. За раз передаётся до 262144 чисел F32. При ошибке обмена исходные градиенты остаются неизменными. Встроенные тренеры ограничивают норму общего градиента и обновляют AdamW один раз за раунд.

[Проверки на Qwen2.5 и Nomic BERT и результаты прогона 60 программ](14-finetune-checks.md).
