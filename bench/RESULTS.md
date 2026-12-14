# Rush и нативный Rust · 12 декабря 2026

Apple M4 Max, macOS 27.3, ARM64, 16 рабочих потоков в обоих пулах.
Версия Rust — 1.102.0-nightly (e25a27c33). Движок и штатные тесты
собираются через Clang. Сравнение с Rust — отдельная цель Makefile.

```sh
make all test bench
make test-rust
RUSH_THREADS=16 RUSH_SAMPLES=21 make bench-rust
RUSH_THREADS=16 RUSH_SAMPLES=101 RUSH_REQUIRE_WINS=1 make bench-rust
RUSH_THREADS=16 RUSH_SAMPLES=101 RUSH_EMBEDDED=1 RUSH_REQUIRE_WINS=1 make bench-rust
```

**Через C ABI Rush быстрее в 9 из 11 сравнений. Со встраиванием
он выиграл 10 из 11 в каждой из трёх серий по 101 паре.** В это число
входят 10 тестов исполнения и один запуск из исходного файла.
На рабочем дереве обе команды с `RUSH_REQUIRE_WINS=1` вернули ошибку.
Для успеха медиана Rush должна быть меньше медианы Rust в каждой строке.
Результаты вычислений проверяются при каждом запуске.

В одной короткой серии со встраиванием Rush получил 11 побед из 11.
На длинных сериях этот результат не повторился. Суммарно в этих
трёх сериях Rush был быстрее в 128 из 303 пар для `inc/1000` и 157 из 303
для `dot/1M`. Измерения этих двух операций близки к паритету.
Сценарий пакетного SIMD показан отдельно от одиночных вызовов.

## Проверка после добавления встраивания

Оба режима исполняют одни и те же исходники. В обычном режиме стенд
вызывает `rush_asm_exec` для каждой подготовленной программы. В режиме
`RUSH_EMBEDDED=1` клиент при подготовке запрашивает постоянное целое
значение. Если компилятор доказал его неизменность, в замер входит
только чтение результата, как и для константы Rust. Для одиночного
скалярного произведения используется [тот же код NEON](../src/vec4_dot.inc),
включённый непосредственно в вызывающий код. Для остальных программ
и для канала путь исполнения не менялся.

| Режим | Пар на строку | Побед по медиане | Где Rush уступил или сравнялся |
| --- | ---: | ---: | --- |
| C ABI | 21 | 9/11 | `inc/1000`, `dot/1M` |
| Встраивание | 21 | 10/11 | `mpmc/100k` |
| Встраивание | 21 | 11/11 | — |
| C ABI | 21 | 9/11 | `inc/1000`, `dot/1M` |
| C ABI | 21 | 9/11 | `inc/1000`, `dot/1M` |
| Встраивание | 21 | 10/11 | `dot/1M` |
| Встраивание | 101 | 10/11 | `inc/1000` |
| C ABI | 101 | 9/11 | `inc/1000`, `dot/1M` |
| Встраивание | 101 | 10/11 | `inc/1000` |
| C ABI (рабочее дерево) | 101 | 9/11 | `inc/1000`, `dot/1M` |
| Встраивание (рабочее дерево) | 101 | 10/11 | `dot/1M` |

В таблице сохранён порядок запусков. Две последние строки получены
из рабочего дерева Rush, остальные — из временной сборки с тем же
кодом движка и измерителя. Число побед относится к медианам каждой
серии. Сравнение идёт до округления выводимых чисел.

### Последняя серия каждого режима, 101 пара

| Нагрузка | Rush C ABI | Rust | Побед Rush | Rush со встраиванием | Rust | Побед Rush |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `sum/folded` | 3.111 нс | 1.004 мс | 101 | 0.355 нс | 549.979 мкс | 101 |
| `sum/fn d=3` | 8.976 нс | 571.896 мкс | 101 | 5.786 нс | 385.052 мкс | 101 |
| `sum/fn d=251` | 9.028 нс | 581.542 мкс | 101 | 6.133 нс | 420.458 мкс | 101 |
| `par_sum` | 4.134 нс | 1.225 мс | 101 | 0.354 нс | 2.569 мс | 101 |
| `inc/1000` | 2.380 нс | 0.423 нс | 0 | 0.349 нс | 0.349 нс | 48 |
| `fib/34` | 47.534 нс | 14.761 мс | 101 | 45.923 нс | 14.795 мс | 101 |
| `par_fib/34` | 1.594 мс | 9.088 мс | 95 | 770.729 мкс | 4.697 мс | 94 |
| `mpmc/100k` | 1.417 мс | 2.792 мс | 92 | 1.939 мс | 3.070 мс | 73 |
| `dot/1M` | 1.171 мс | 1.102 мс | 22 | 960.854 мкс | 955.958 мкс | 42 |
| `dot/batch 1000x1000` | 953.000 мкс | 1.688 мс | 101 | 509.084 мкс | 929.229 мкс | 96 |
| `FMA/CLI` | 4.144 мс | 379.960 мс | 101 | 4.182 мс | 270.952 мс | 101 |

У каждой серии собственный замер Rust. В столбцах побед указано число
пар из 101, в которых Rush оказался быстрее. Фоновая нагрузка
мешает сопоставлять абсолютные времена разных серий.

По дизассемблеру в `inc/1000` после встраивания на обеих сторонах
внутри измерительного цикла остаются запись регистра в память для
`black_box`, уменьшение счётчика и условный переход. Оба компилятора
исключили цикл из тысячи инкрементов. В `dot/1M` последовательность
из двух загрузок пар регистров, умножения, FMA
и попарного сложения одинакова. Малый перевес на этих двух строках
не доказывает устойчивого ускорения. Строгий режим учитывает обе.

## Замеры до и после оптимизации JIT и канала

Первое сравнение проведено через C ABI до добавления возможности
встраивания. На девяти исходных сценариях исполнения число побед Rush
выросло с четырёх до семи. Новый пакетный SIMD дал ещё одну победу.
Сравнение CLI вынесено в отдельную таблицу.

В таблице приведены медианы трёх серий. В каждой серии было 21 парное
измерение после прогрева и подбора числа повторов. Коэффициент —
отношение времени Rust ко времени Rush после оптимизации.
В последнем столбце учитываются все пары, в которых Rush был быстрее.

| Нагрузка | Rush до | Rush после | Rust | Rust/Rush | Пар из 63 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `sum/folded` | 3.639 нс | 1.957 нс | 541.208 мкс | 276 550× | 63 |
| `sum/fn d=3` | 5.747 нс | 5.929 нс | 384.698 мкс | 64 884× | 63 |
| `sum/fn d=251` | 5.750 нс | 5.944 нс | 384.375 мкс | 64 666× | 63 |
| `par_sum` | 5.498 нс | 2.462 нс | 1.153 мс | 468 420× | 63 |
| `inc/1000` | 1.206 мкс | 2.114 нс | 0.355 нс | 0.17× | 0 |
| `fib/34` | 38.060 мс | 44.236 нс | 18.198 мс | 411 389× | 63 |
| `par_fib/34` | 12.174 мс | 1.355 мс | 9.381 мс | 6.92× | 59 |
| `mpmc/100k` | 16.899 мс | 2.504 мс | 3.789 мс | 1.51× | 43 |
| `dot/1M` | 1.450 мс | 1.046 мс | 955.417 мкс | 0.91× | 2 |
| `dot/batch 1000x1000` | — | 505.875 мкс | 997.396 мкс | 1.97× | 61 |

Время компиляции исходника исключено из исполнения подготовленных программ.
В стоимость Rush входит вызов `rush_asm_exec` и заполнение структуры результата.
Rust собирается в профиле release с fat LTO, одним блоком генерации кода
и `target-cpu=native`. Однопоточные замеры используют процессорное время
потока. Параллельные нагрузки и CLI используют монотонное время.

- В `sum/folded` и `par_sum` Rush сворачивает диапазон с постоянными
  границами при компиляции. В `sum/fn` проверка и расчёт выполняются
  внутри функции. Rust использует итераторы с теми же map, filter и sum.
  Крупные коэффициенты отражают разницу алгоритмов. Перебор миллиона
  элементов в Rush здесь не выполняется.
- В `inc/1000` граница постоянна. Rust сворачивает весь цикл в константу.
  У Rush остаётся стоимость вызова через C ABI. Субнаносекундная
  метрика Rust близка к цене самого измерительного цикла.
- Для `fib/34` и `par_fib/34` Rust получает аргумент через `black_box`,
  чтобы вычисление не выносилось из цикла замеров. Rush распознаёт
  убывающую рекурсию и вычисляет общие подзадачи один раз в каждой
  последовательной ветви. В параллельной версии у обеих программ
  порог ветвления равен 20. Rust использует `rayon::join`.
- В `mpmc/100k` обе реализации создают четыре потока для отправки
  и четыре для приёма. Ёмкость канала 1024, по 25 000 сообщений
  на отправителя. Проверяются количество и сумма сообщений. Для Rust
  выбран `crossbeam_channel::bounded`. Отдельный тест сверяет каждое
  доставленное значение при четырёх размерах канала.
- `dot/1M` сохраняет миллион отдельных вызовов над одной парой векторов
  с барьером оптимизации на входах. Rust встраивает ту же последовательность
  NEON, которую Rush выполняет в отдельной функции. В `dot/batch` Rush
  вычисляет сразу два скалярных произведения. В обеих реализациях выполняется
  1000 проходов по 1000 парам с записью всех результатов. Каждый элемент
  сверяется побитово. В исходной статической библиотеке пакетного вызова нет.

## Компиляция и запуск

| Нагрузка | Rush до | Rush после | Rust | Rust/Rush | Пар из 63 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `FMA/CLI` | 4.113 мс | 3.668 мс | 306.854 мс | 83.66× | 63 |

Время от запуска команды до вывода `11` для двух коротких программ
с умножением и сложением. В обоих случаях запускается процесс и
читается файл. Rush выполняет JIT-компиляцию в CLI. Команда
`rustc -O -C target-cpu=native -C codegen-units=1` создаёт исполняемый
файл, поэтому сюда входят также компоновка и запуск этого файла.
По этому отношению нельзя судить о скорости машинной инструкции FMA.

Внутрипроцессный цикл Rush «скомпилировать, исполнить, освободить»
занял 17.715 мкс до и 11.707 мкс после.
В каждом образце 1000 таких циклов.

## Воспроизводимость

Исходная версия — локальное дерево `1236d2a` с уже имевшимися изменениями
в JIT, включая `periodic.inc`, в тестах и в `bench_main.S`.
Для неё использовался тот же стенд без новой пакетной операции.
Порядок серий — исходная, итоговая, итоговая, исходная, исходная,
итоговая. Внутри каждой пары порядок языков чередовался.
Времена менялись под нагрузкой других процессов, особенно у параллельных
задач. Малые различия между сборками на этом хосте ненадёжны.
Эксперимент с выравниванием одиночного `vec4_dot` не дал
воспроизводимого преимущества, поэтому набор инструкций сохранён.
Изменение порядка загрузки режима исполнения и ветвления в
`rush_asm_exec` тоже не показало устойчивого выигрыша.
Для `sum/fn` обе медианы Rush выросли примерно на 3 %. Разброс между
сериями превышал эту разницу. Параллельный канал выигрывал по медиане
в каждой из этих трёх серий, но по числу пар во второй серии уступил
Crossbeam (9 побед из 21).

## Проверки

- `make test` и `make bench` прошли. Дополнительно выполнено 30 повторов
  тестов на 4, 8, 16 и 24 потоках и 10 повторов штатного бенчмарка.
- `make test-rust` прошёл 7 из 7 тестов. Проверены арифметика, рекурсия,
  граница в 64 инструкции для констант, одиночный и пакетный SIMD,
  доставка сообщений и закрытие канала. Форматирование и Clippy
  с `-D warnings` прошли.
- В отдельном локальном эксперименте выполнено 6000 сравнений исходной
  и итоговой библиотек на сгенерированных программах. Выполнено ещё
  150 сверок с независимой таблицей значений для длинных рекурсий
  с переполнением. Расхождений не было.

<details>
<summary>Исходная версия и оптимизации JIT и канала, наносекунды на операцию</summary>

До, серия 1

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          3.396    540104.500         4.529    768208.500 159047.272x  21/ 21 Rush
sum/fn d=3           cpu          5.992    421468.750         7.266    465125.000  70341.212x  21/ 21 Rush
sum/fn d=251         cpu          5.837    413010.500         7.200    477937.500  70755.822x  21/ 21 Rush
par_sum              wall         5.882    663000.000         9.856  21212187.500 112711.720x  21/ 21 Rush
inc/1000             cpu       1206.299         0.353      1918.091         0.372      0.000x   0/ 21 Rust/tie
fib/34               cpu   38059542.000  17786667.000  39463333.000  18675917.000      0.467x   0/ 21 Rust/tie
par_fib/34           wall  28425833.000   9847917.000  73874958.000  52453042.000      0.346x   4/ 21 Rust/tie
mpmc/100k            wall  16899333.000   3312958.000 108652000.000  15766125.000      0.196x   2/ 21 Rust/tie
dot/1M               cpu    1823500.000   1682125.000   1978625.000   1783916.000      0.922x   2/ 21 Rust/tie
Prepared and runtime comparisons: 4/9 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   4927583.000 426938792.000   7236333.000 588741959.000     86.643x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 19705.375 p50, 21655.667 p95
Rush wins 5/10 by median
```

После, серия 1

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          2.343    699187.500         2.631    890416.500 298413.011x  21/ 21 Rush
sum/fn d=3           cpu          6.720    483593.750         9.796    537104.000  71964.364x  21/ 21 Rush
sum/fn d=251         cpu          7.313    471635.250         8.694    539489.500  64496.119x  21/ 21 Rush
par_sum              wall         5.107   1153250.000        10.232   2578542.000 225813.695x  21/ 21 Rush
inc/1000             cpu          2.614         0.434         2.856         0.466      0.166x   0/ 21 Rust/tie
fib/34               cpu         58.933  21326333.000        83.435  31848250.000 361872.629x  21/ 21 Rush
par_fib/34           wall   1354875.000   7144209.000  19329542.000  33367166.000      5.273x  20/ 21 Rush
mpmc/100k            wall   1928750.000   3789042.000   2594500.000  10995667.000      1.965x  20/ 21 Rush
dot/1M               cpu    1467625.000   1304000.000   1580084.000   1507375.000      0.889x   2/ 21 Rust/tie
dot/batch 1000x1000  cpu     919062.500   1246459.000   1153583.500   1282333.000      1.356x  20/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3675917.000 330879542.000   5128583.000 416898708.000     90.013x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 12144.958 p50, 12523.500 p95
Rush wins 9/11 by median
```

До, серия 2

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          3.649    541771.000         3.815    630354.000 148467.977x  21/ 21 Rush
sum/fn d=3           cpu          5.707    413927.250         9.803    534458.250  72534.486x  21/ 21 Rush
sum/fn d=251         cpu          5.626    383187.500         7.080    549500.000  68105.780x  21/ 21 Rush
par_sum              wall         4.717    893000.000         9.134   5614708.000 189301.196x  21/ 21 Rush
inc/1000             cpu       1202.515         0.349      1209.799         0.350      0.000x   0/ 21 Rust/tie
fib/34               cpu   49613625.000  23133916.000  53779042.000  26168917.000      0.466x   0/ 21 Rust/tie
par_fib/34           wall  12174416.000   5717416.000  18787875.000  10063292.000      0.470x   0/ 21 Rust/tie
mpmc/100k            wall  21517291.000   4386750.000  65757833.000   8211458.000      0.204x   0/ 21 Rust/tie
dot/1M               cpu    1450084.000   1371000.000   1682083.000   1631750.000      0.945x   2/ 21 Rust/tie
Prepared and runtime comparisons: 4/9 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   4113250.000 483295500.000   6812000.000 553522167.000    117.497x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 12304.541 p50, 13236.458 p95
Rush wins 5/10 by median
```

После, серия 2

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          1.883    539479.500         2.158    737187.500 286568.012x  21/ 21 Rush
sum/fn d=3           cpu          5.819    375552.000         6.663    434239.500  64542.433x  21/ 21 Rush
sum/fn d=251         cpu          5.944    384375.000         7.139    554156.250  64668.496x  21/ 21 Rush
par_sum              wall         2.462  20759167.000         5.004  63182083.000 8432673.738x  21/ 21 Rush
inc/1000             cpu          1.957         0.350         2.905         0.387      0.179x   0/ 21 Rust/tie
fib/34               cpu         44.236  18198208.000        63.274  19878125.000 411384.624x  21/ 21 Rush
par_fib/34           wall   1876708.000  17442917.000  30762917.000  36037708.000      9.294x  19/ 21 Rush
mpmc/100k            wall   5557500.000  10634250.000  50078917.000  91426125.000      1.913x   9/ 21 Rush
dot/1M               cpu    1046292.000    955417.000   1076166.000    983083.000      0.913x   0/ 21 Rust/tie
dot/batch 1000x1000  cpu     503770.750    925041.500    583322.750    977437.500      1.836x  21/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   2808167.000 306854375.000   4757958.000 363904500.000    109.272x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 11590.167 p50, 12043.166 p95
Rush wins 9/11 by median
```

До, серия 3

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          3.639    540791.500         4.492    542062.500 148623.633x  21/ 21 Rush
sum/fn d=3           cpu          5.747    383333.250         5.758    383937.500  66701.434x  21/ 21 Rush
sum/fn d=251         cpu          5.750    395510.500        10.211    610208.500  68789.911x  21/ 21 Rush
par_sum              wall         5.498   1446667.000         8.985  20578833.000 263144.434x  21/ 21 Rush
inc/1000             cpu       1205.892         0.349      1522.908         0.370      0.000x   0/ 21 Rust/tie
fib/34               cpu   37487375.000  17398541.000  39273709.000  19234083.000      0.464x   0/ 21 Rust/tie
par_fib/34           wall   8788167.000   4276750.000  22730125.000   7819000.000      0.487x   1/ 21 Rust/tie
mpmc/100k            wall  13527959.000   3193375.000  23227458.000  11818375.000      0.236x   1/ 21 Rust/tie
dot/1M               cpu    1046750.000    954125.000   1057395.500    955500.000      0.912x   0/ 21 Rust/tie
Prepared and runtime comparisons: 4/9 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   2812291.000 264360750.000   4289625.000 329200917.000     94.002x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 17715.125 p50, 19448.000 p95
Rush wins 5/10 by median
```

После, серия 3

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          1.957    541208.500         2.757    875125.000 276558.598x  21/ 21 Rush
sum/fn d=3           cpu          5.929    384697.750         9.066    391604.250  64889.380x  21/ 21 Rush
sum/fn d=251         cpu          5.933    383562.500        10.772    461291.500  64651.090x  21/ 21 Rush
par_sum              wall         2.087    637750.000         3.510   2361667.000 305588.335x  21/ 21 Rush
inc/1000             cpu          2.114         0.355         2.982         0.382      0.168x   0/ 21 Rust/tie
fib/34               cpu         43.072  16527375.000        59.986  19226334.000 383717.314x  21/ 21 Rush
par_fib/34           wall   1277416.000   9380958.000  14999166.000  27004917.000      7.344x  20/ 21 Rush
mpmc/100k            wall   2504083.000   3672041.000  32290583.000  26001250.000      1.466x  14/ 21 Rush
dot/1M               cpu    1046208.000    954375.000   1049833.000    956875.000      0.912x   0/ 21 Rust/tie
dot/batch 1000x1000  cpu     505875.000    997396.000    799396.000   1307354.000      1.972x  20/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3668000.000 286183875.000   4872625.000 339478666.000     78.022x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 11706.625 p50, 12704.709 p95
Rush wins 9/11 by median
```

</details>

<details>
<summary>Повторные серии с двумя способами вызова, наносекунды на операцию</summary>

C ABI, 21 пар

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          2.055    591187.500         2.258    652375.000 287725.702x  21/ 21 Rush
sum/fn d=3           cpu          6.500    420500.000         8.465    441073.000  64693.029x  21/ 21 Rush
sum/fn d=251         cpu          7.395    420260.250        10.498    452229.250  56828.269x  21/ 21 Rush
par_sum              wall         2.053    975021.000         3.380   5322468.750 474846.578x  21/ 21 Rush
inc/1000             cpu          2.057         0.384         2.616         0.416      0.187x   0/ 21 Rust/tie
fib/34               cpu         46.997  15055708.000        51.893  16565916.000 320354.182x  21/ 21 Rush
par_fib/34           wall    634875.000   3795667.000   1936834.000  13794375.000      5.979x  20/ 21 Rush
mpmc/100k            wall   2284709.000   3814208.000   5256208.000  22417666.000      1.669x  14/ 21 Rush
dot/1M               cpu    1146959.000   1046270.500   1150042.000   1052854.000      0.912x   0/ 21 Rust/tie
dot/batch 1000x1000  cpu     552416.500   1009417.000    818187.500   1103875.000      1.827x  20/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3928750.000 275590334.000   5016250.000 354583250.000     70.147x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 17254.083 p50, 18634.959 p95
Rush wins 9/11 by median
```

Встраивание, 21 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.382    591354.000         0.409    795541.500 1546735.309x  21/ 21 Rush
sum/fn d=3           cpu          6.272    419968.750         6.509    421052.000  66957.600x  21/ 21 Rush
sum/fn d=251         cpu          6.267    420541.750         7.513    421468.750  67103.399x  21/ 21 Rush
par_sum              wall         0.405   1196834.000         0.782   4277709.000 2957076.430x  21/ 21 Rush
inc/1000             cpu          0.382         0.383         0.397         0.407      1.001x  13/ 21 Rush
fib/34               cpu         47.282  14789667.000        69.926  17132292.000 312797.706x  21/ 21 Rush
par_fib/34           wall   1003958.000   3424208.000  10988541.000   5715625.000      3.411x  18/ 21 Rush
mpmc/100k            wall   6090708.000   4249958.000  24901417.000  10106250.000      0.698x  10/ 21 Rust/tie
dot/1M               cpu    1043042.000   1045958.000   1047291.000   1049500.000      1.003x  18/ 21 Rush
dot/batch 1000x1000  cpu     508395.500    963042.000    619916.500   1044959.000      1.894x  21/ 21 Rush
Prepared and runtime comparisons: 9/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   4153833.000 316738583.000   5451042.000 405291833.000     76.252x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 17091.625 p50, 18107.709 p95
Rush wins 10/11 by median
```

Встраивание, 21 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.556    859750.000         0.561    872542.000 1547108.402x  21/ 21 Rush
sum/fn d=3           cpu          9.447    610437.500         9.494    611729.000  64618.597x  21/ 21 Rush
sum/fn d=251         cpu          9.130    620770.500        11.234    681229.500  67995.931x  21/ 21 Rush
par_sum              wall         0.558   1209729.500         1.595   7277812.500 2167149.564x  21/ 21 Rush
inc/1000             cpu          0.556         0.556         0.563         0.562      1.000x  12/ 21 Rush
fib/34               cpu         68.535  22142166.000        81.093  23181292.000 323078.925x  21/ 21 Rush
par_fib/34           wall  10284250.000  16361750.000  30506584.000  43816375.000      1.591x  16/ 21 Rush
mpmc/100k            wall   2499750.000   3157167.000   7303542.000   5008875.000      1.263x  12/ 21 Rush
dot/1M               cpu    1160208.000   1163708.000   1166750.000   1167500.000      1.003x  18/ 21 Rush
dot/batch 1000x1000  cpu     614041.500   1122500.000    616062.500   1123333.000      1.828x  21/ 21 Rush
Prepared and runtime comparisons: 10/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3100542.000 307907666.000   6316458.000 524720125.000     99.308x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 16942.917 p50, 18090.292 p95
Rush wins 11/11 by median
```

C ABI, 21 пар

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          1.876    539000.000         1.882    540375.000 287295.699x  21/ 21 Rush
sum/fn d=3           cpu          5.603    383364.500         5.761    385760.500  68415.508x  21/ 21 Rush
sum/fn d=251         cpu          6.123    405416.750         9.091    539854.000  66213.129x  21/ 21 Rush
par_sum              wall         2.055    743208.000         2.910   1875000.000 361642.565x  21/ 21 Rush
inc/1000             cpu          1.887         0.349         2.165         0.385      0.185x   0/ 21 Rust/tie
fib/34               cpu         44.151  14656291.000        58.361  17647084.000 331956.000x  21/ 21 Rush
par_fib/34           wall    786771.000   3165750.000   1778146.000  13962792.000      4.024x  21/ 21 Rush
mpmc/100k            wall   1960042.000   3247583.000   7301583.000   9245917.000      1.657x  17/ 21 Rush
dot/1M               cpu    1048459.000    959541.500   1211584.000   1049916.500      0.915x   1/ 21 Rust/tie
dot/batch 1000x1000  cpu     551479.000    976209.000   1343208.000   1336250.000      1.770x  20/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   2976417.000 310158959.000   4700709.000 361084416.000    104.205x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 11992.459 p50, 13079.667 p95
Rush wins 9/11 by median
```

C ABI, 21 пар

```text
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          1.876    539562.500         1.897    555354.000 287583.387x  21/ 21 Rush
sum/fn d=3           cpu          7.332    383541.500        11.291    454823.000  52309.422x  21/ 21 Rush
sum/fn d=251         cpu          7.146    383552.000         8.998    405666.500  53673.349x  21/ 21 Rush
par_sum              wall         2.848   1735500.000         9.365   6820500.000 609292.257x  21/ 21 Rush
inc/1000             cpu          1.877         0.349         2.615         0.363      0.186x   0/ 21 Rust/tie
fib/34               cpu         43.224  13649000.000        92.019  17469958.000 315771.199x  21/ 21 Rush
par_fib/34           wall    645375.000   3087292.000   1796062.500   4800000.000      4.784x  21/ 21 Rush
mpmc/100k            wall   1650166.000   3309000.000   6345041.000   5335458.000      2.005x  15/ 21 Rush
dot/1M               cpu    1046209.000    954146.000   1048750.000    956833.500      0.912x   0/ 21 Rust/tie
dot/batch 1000x1000  cpu     505833.500   1033625.000    837354.500   1390041.500      2.043x  20/ 21 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3113250.000 294116916.000   4456375.000 367465917.000     94.473x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 11477.000 p50, 12582.708 p95
Rush wins 9/11 by median
```

Встраивание, 21 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 21 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.349    539000.000         0.355    548166.500 1545401.935x  21/ 21 Rush
sum/fn d=3           cpu          5.595    384135.500         5.764    454562.500  68656.302x  21/ 21 Rush
sum/fn d=251         cpu          5.734    383864.500         6.628    614062.500  66940.147x  21/ 21 Rush
par_sum              wall         0.349    607750.000         0.494   1319041.000 1742170.589x  21/ 21 Rush
inc/1000             cpu          0.349         0.350         0.391         0.441      1.003x  11/ 21 Rush
fib/34               cpu         42.997  13866291.000        57.905  16261041.000 322496.374x  21/ 21 Rush
par_fib/34           wall    693500.000   3653458.000  10370312.500  21124791.000      5.268x  19/ 21 Rush
mpmc/100k            wall   2339166.000   3778709.000   7455875.000   6340500.000      1.615x  13/ 21 Rush
dot/1M               cpu     962687.500    955521.000   1135208.000   1005333.500      0.993x   8/ 21 Rust/tie
dot/batch 1000x1000  cpu     504208.500    920604.500   1340416.500   1475791.500      1.826x  19/ 21 Rush
Prepared and runtime comparisons: 9/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3908583.000 339433125.000   5655750.000 411125083.000     86.843x  21/ 21 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 16229.167 p50, 16883.875 p95
Rush wins 10/11 by median
```

Встраивание, 101 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 101 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.321    507208.500         0.373    689791.500 1577984.508x 101/101 Rush
sum/fn d=3           cpu          5.513    355302.000         8.030    489843.750  64449.498x 101/101 Rush
sum/fn d=251         cpu          5.724    376875.000         8.154    471229.000  65838.091x 101/101 Rush
par_sum              wall         0.565   1006042.000         2.573   9710500.000 1779284.434x 101/101 Rush
inc/1000             cpu          0.322         0.316         0.360         0.367      0.984x  34/101 Rust/tie
fib/34               cpu         42.283  13594958.000        55.103  14690250.000 321520.319x 101/101 Rush
par_fib/34           wall    634583.500   2880916.000   2297250.000  23217125.000      4.540x  99/101 Rush
mpmc/100k            wall   1063417.000   1883583.000  10782125.000   3174334.000      1.771x  96/101 Rush
dot/1M               cpu     879708.500    893458.500   1014666.500   1042833.500      1.016x  54/101 Rush
dot/batch 1000x1000  cpu     485875.000    890896.000    613333.250   1041604.000      1.834x 101/101 Rush
Prepared and runtime comparisons: 9/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   2981583.000 306049834.000   4295834.000 378224792.000    102.647x 101/101 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 17525.583 p50, 20902.625 p95
Rush wins 10/11 by median
```

C ABI, 101 пар

```text
ns/op, 101 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          2.929    885666.500         3.363   1047812.500 302340.173x 101/101 Rush
sum/fn d=3           cpu         10.306    670458.500        12.015    735229.000  65052.900x 101/101 Rush
sum/fn d=251         cpu          8.860    579021.000        11.119    644854.000  65352.590x 101/101 Rush
par_sum              wall         4.021    915292.000        11.765  35368583.000 227645.452x 101/101 Rush
inc/1000             cpu          3.157         0.577         3.511         0.634      0.183x   0/101 Rust/tie
fib/34               cpu         42.437  13362542.000        67.624  19532208.000 314877.617x 101/101 Rush
par_fib/34           wall   8415000.000  15375208.000  40183791.000  42341292.000      1.827x  83/101 Rush
mpmc/100k            wall   1286000.000   2374042.000  32298375.000  50995000.000      1.846x  85/101 Rush
dot/1M               cpu     985104.000    907187.500   1264708.500   1240104.000      0.921x  26/101 Rust/tie
dot/batch 1000x1000  cpu     467333.500    854083.000    716583.250   1161875.000      1.828x 100/101 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3061625.000 314728125.000   4623250.000 381338542.000    102.798x 101/101 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 12956.250 p50, 18014.000 p95
Rush wins 9/11 by median
```

Встраивание, 101 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 101 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.556    925375.000         0.607   1166271.000 1665199.694x 101/101 Rush
sum/fn d=3           cpu         11.921    650583.500        14.358    729583.500  54573.433x 101/101 Rush
sum/fn d=251         cpu         10.787    612000.000        14.237    678000.000  56736.550x 101/101 Rush
par_sum              wall         0.557   8777167.000         0.843  35454770.500 15764524.850x 101/101 Rush
inc/1000             cpu          0.556         0.556         0.586         0.572      1.000x  46/101 Rust/tie
fib/34               cpu         68.714  21838584.000        77.882  22710167.000 317817.896x 101/101 Rush
par_fib/34           wall   1049167.000   6694000.000   8085708.000  30358291.000      6.380x  98/101 Rush
mpmc/100k            wall   5295084.000   6153417.000  21004459.000  33287875.000      1.162x  61/101 Rush
dot/1M               cpu    1554250.000   1581125.000   1718042.000   1719500.000      1.017x  61/101 Rush
dot/batch 1000x1000  cpu    1052250.000   1500667.000   1722250.000   1943500.000      1.426x  90/101 Rush
Prepared and runtime comparisons: 9/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   3578292.000 318744875.000   5533542.000 541796166.000     89.077x 101/101 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 13975.709 p50, 19643.041 p95
Rush wins 10/11 by median
```

C ABI (рабочее дерево), 101 пар

```text
ns/op, 101 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          3.111   1004125.000         3.452   1224458.000 322777.859x 101/101 Rush
sum/fn d=3           cpu          8.976    571896.000        11.181    664854.000  63714.027x 101/101 Rush
sum/fn d=251         cpu          9.028    581541.500        11.105    650937.500  64412.217x 101/101 Rush
par_sum              wall         4.134   1224937.500        13.591  14181541.500 296335.207x 101/101 Rush
inc/1000             cpu          2.380         0.423         2.664         0.461      0.178x   0/101 Rust/tie
fib/34               cpu         47.534  14760834.000        73.383  16945334.000 310534.340x 101/101 Rush
par_fib/34           wall   1594167.000   9087834.000  20413125.000  33435750.000      5.701x  95/101 Rush
mpmc/100k            wall   1416791.000   2792500.000  20109084.000  92383042.000      1.971x  92/101 Rush
dot/1M               cpu    1170896.000   1101958.500   1877208.000   1767833.500      0.941x  22/101 Rust/tie
dot/batch 1000x1000  cpu     953000.000   1687958.000   1210292.000   1931458.000      1.771x 101/101 Rush
Prepared and runtime comparisons: 8/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   4144292.000 379959542.000   7065000.000 563624833.000     91.683x 101/101 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 12870.167 p50, 14008.125 p95
Rush wins 9/11 by median
```

Встраивание (рабочее дерево), 101 пар

```text
Embedded mode: bind proven constants once and inline the shared NEON routine
ns/op, 101 paired samples, 16 pool threads, larger Rust/Rush is better
case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs
sum/folded           cpu          0.355    549979.000         0.396    776729.000 1548693.602x 101/101 Rush
sum/fn d=3           cpu          5.786    385052.000         6.670    459073.000  66553.219x 101/101 Rush
sum/fn d=251         cpu          6.133    420458.250         7.570    490364.500  68561.143x 101/101 Rush
par_sum              wall         0.354   2568937.500         1.479  14873479.250 7257660.912x 101/101 Rush
inc/1000             cpu          0.349         0.349         0.408         0.403      1.000x  48/101 Rush
fib/34               cpu         45.923  14795250.000        72.713  16897583.000 322177.917x 101/101 Rush
par_fib/34           wall    770729.250   4696834.000   7889812.500  28396833.000      6.094x  94/101 Rush
mpmc/100k            wall   1938916.000   3069792.000   6608958.000   5220042.000      1.583x  73/101 Rush
dot/1M               cpu     960854.000    955958.000   1396625.000   1468833.000      0.995x  42/101 Rust/tie
dot/batch 1000x1000  cpu     509083.500    929229.000   1131645.500   1410020.500      1.825x  96/101 Rush
Prepared and runtime comparisons: 9/10 Rush wins by median
Source to stdout, including process startup and Rust linking
FMA/CLI              wall   4181959.000 270951666.000  29356708.000 416580375.000     64.791x 101/101 Rush
FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): 12183.542 p50, 13419.458 p95
Rush wins 10/11 by median
```

</details>
