# Точки оптимизации Rush

Дата: 2026-12-21. Область: ARM64 JIT и runtime, kernels/stdlib/packages, x86_64 backend, сборка и бенч-покрытие.
Метод: чтение кода по зонам с точными file:line, плюс свежий `make bench` (Apple M4 Max, цифры ниже).

Классы выигрыша: **High** - больше 2x на горячем сценарии или устранение лишней работы на каждый вызов, **Med** - 20-100% на сценарии, **Low** - ниже 20% или только compile-time.

## Свежий замер `make bench` (2026-12-21)

```
par_pipeline_sum: seq 0.004 ms, par_sum 0.002 ms (result 666667333333)
prepared sum (folded): 0.97 ns/exec, (fn n): 5.23 ns, (d=251): 5.22 ns, inc(1000): 0.98 ns
par_fib_forkjoin fib(34): seq 0.0045 ms, par 10.56 ms, speedup 0.0004x
mpmc_channel_100k: 134.96 ms, 0.74 M msgs/s
neon_vec4_dot_1m: 0.97 ns/dot
asm_jit_compile: 1.64 us/cycle (compile+exec+free)
```

Оговорки: seq fib уже свёрнут recurrence-мемоизацией, поэтому «par медленнее seq» - не регрессия параллелизма, а артефакт сравнения. `mpmc` 0.74 M msgs/s против заявленных в README 3.79 M msgs/s - либо фоновая нагрузка, либо регрессия канала; нужен повторный замер в тихой среде (см. раздел runtime, п.7).

## Приоритетный порядок работ

| # | Задача | Зона | Выигрыш | Риск |
|---|--------|------|---------|------|
| 1 | Spawn без аллокации на задачу + helping wait в `par_range` | runtime | High | Med |
| 2 | `vec4_dot`/`dot4`/`dot_many` в регистрах с FMA3 на x86_64 | x86_64 | High | Med |
| 3 | NEON f64 matvec + маршрутизация батч-kernels из Rush | kernels | High | Med |
| 4 | Identity-folding в SSA (`x+0`, `x*1`, `x<<0`) | JIT | Med | Low |
| 5 | Reset арены: zero-on-alloc вместо memset всего префикса, пул overflow slabs | runtime | Med-High | Med |
| 6 | Induction + константный оценщик на x86_64 | x86_64 | High | Low-Med |
| 7 | Периодический фолдинг pipeline на x86_64 | x86_64 | High | Med |
| 8 | Расширение fast-version eligibility (depth/coef/step) | JIT | Med | Low-Med |
| 9 | Канал: сохранять паузу через yield, кэш лимита | runtime | Med | Low |
| 10 | CLI cold-start: кэш токенов stdlib, пул mapping, cross без mkdtemp | x86_64/CLI | High (cold) | Med |
| 11 | Sampling с ограниченным кучей вместо сортировки всего словаря | packages/llm | Med-High | Med |
| 12 | Глобальный exec lock - только за per-session arena | runtime | High | High |

## 1. JIT-компилятор (ARM64)

### 1.1 Каждый SSA-цикл компилируется дважды, неудачная попытка - третий раз
- Где: `src/compiler/ir/driver.inc:2-5, 66-78, 134-160, 173-183`.
- Факт: сначала цикл эмитится one-pass генератором, затем при годности перепарсивается в SSA и проходит около 10 полных проходов (find_liveout, simplify, mark x2, select_insns, place, check_waits, allocate, plan_versions, emit, commit). Bail после инлайна перезапускает всю SSA-попытку без инлайна (`.Lil_again`).
- Предложение: дешёвый предскан годности SSA до первой эмиссии (те же предикаты, что в driver.inc:80-132) и пропуск первого прохода; минимум - кэшировать причину bail, чтобы повтор не переделывал неизменные find_liveout/simplify.
- Выигрыш: High (compile-time на loop-heavy программах). Риск: High (первый проход сейчас делает диагностику и type fixing).

### 1.2 SSA недоступна top-level и async циклам
- Где: `src/compiler/ir/driver.inc:80-90`, `src/compiler/jit/data.inc:149`, `src/compiler/jit/specialization.inc:230-237`.
- Факт: замена отказывается без `COMP_IS_FN` и `COMP_REG_LOCALS`; второй флаг сбрасывается для async и debug. Скриптовые циклы на верхнем уровне и async-функции никогда не получают ни regalloc, ни bounds-check versioning, ни instruction selection.
- Предложение: разрешать SSA для main/async, когда гнездо доказуемо не нуждается в callee-saved регистре вызывающего (логика заимствования x21-x26 уже есть в `regalloc.inc:278-285`).
- Выигрыш: High (runtime). Риск: Med-High.

### 1.3 Регистровых локалов максимум 6, float и слоты 6+ всегда в памяти
- Где: `src/compiler/jit/emitter.inc:363-392, 395-424, 427-451`; эмиссия на каждом back-edge в `src/compiler/jit/loops.inc:423-433, 738-748, 824-834, 1012-1028`.
- Факт: регистровый путь только при `ty != TY_FLOAT` и `slot < 6`; иначе `ldur/stur [x29,#off]`. Back-edge `for` делает три обращения к кадру на итерацию (reload i, store i+1, reload end).
- Предложение: расширить resident-набор (x19-x28 уже сохраняются prologue), резервировать d8-d15 под float-аккумуляторы, либо промоутить loop-carried слоты через SSA home-механизм.
- Выигрыш: High в one-pass циклах. Риск: Med.

### 1.4 Bounds check на каждый доступ, кроме узкой fast version
- Где: `src/compiler/jit/postfix.inc:445-479, 434-438`; `src/compiler/ir/arm64.inc:1233-1246, 1252-1259`.
- Факт: one-pass индексация всегда эмитит `cmp idx,len; b.hs` перед загрузкой. В SSA проверка подавляется только при `NF_INRANGE` и не в original version.
- Предложение: расширить доказательство NF_INRANGE; в one-pass - hoist: если индекс равен счётчику охватывающего `for`, а приёмник - итерируемый буфер, проверка уже есть в условии цикла (`loops.inc:677-690`), per-access `cmp/b.hs` можно убрать.
- Выигрыш: High/Med. Риск: Med (сохранить семантику «0 на OOB»).

### 1.5 Eligibility fast version очень узкая
- Где: `src/compiler/ir/versions.inc:14-19, 55-65, 188, 339-340, 544-551, 600-608`.
- Факт: только innermost, depth <= 6, <= 16 доступов, шаг с битом >= 12 отклоняется, векторная форма только f64/step=1/coef=1. Лимиты - compile-time анализ, а не корректность: guard и так перепроверяет диапазоны в runtime (versions.inc:841-905).
- Предложение: поднять depth/coef лимиты, разрешить step>1 в скалярной версии (guard уже считает span через x17), расширить векторную форму на пары f32.
- Выигрыш: Med. Риск: Low-Med (давление guard-регистров).

### 1.6 SSA regalloc никогда не спиллит: переполнение молча отменяет все улучшения
> Закрыто 2026-12-22: `src/compiler/ir/spill.inc`. Ниже исходное наблюдение.

- Где: `src/compiler/ir/regalloc.inc:1-7, 239-299, 328-337`; капы `src/compiler/ir/data.inc:78-87` (4096 узлов, 1024 блока).
- Факт: «Nothing is ever spilled: a nest that needs more registers than there are keeps its first version». Bail при `cbz x23,.Lir_bail`.
- Предложение: ограниченный spill через существующую инфраструктуру IR_HOME/home-слотов вместо полного отказа; альтернативно - расщепление интервалов на phi-joins.
- Выигрыш: Med. Риск: High.

### 1.7 Константный фолдинг peephole: кап 63 инструкции, только int x0, первая инструкция обязательно movn
- Где: `src/compiler/constants.inc:1-23, 94-119`.
- Факт: любая нераспознанная инструкция (включая вызовы и переходы) отклоняет оптимизацию целиком; float и большие программы исполняются обычным путём.
- Предложение: фолдить в SSA (`ir/optimize.inc`), где константы уже узлы; либо поднять кап и допустить movz-first и f64-константы.
- Выигрыш: Med для маленьких pure-хелперов. Риск: Low-Med.

### 1.8 В SSA нет алгебраического identity-folding
- Где: `src/compiler/ir/optimize.inc:77-172, 359-408`; контраст - one-pass шорткаты в `src/compiler/jit/arithmetic.inc:51-76, 180-183`.
- Факт: `.Lir_simplify` только схлопывает phi с одним значением. `x+0`, `x*1`, `x*0`, `x<<0` доходят до эмиссии реальными инструкциями, хотя во one-pass фронтенде есть `*0/*1/*2/*3`, `/1`, `%1`. Regalloc даже специально обрабатывает ноль (`regalloc.inc:521-526`), потому что такие узлы до него доходят.
- Предложение: в simplify/select при операнде-константе 0/1 (или shift 0) форвардить другой операнд, соблюдая учёт N_USES.
- Выигрыш: Med, дёшево. Риск: Low-Med.

### 1.9 LHS бинарных операций спиллится в стек глубже 4 scratch-регистров; скан промоушена ограничен 160 словами
- Где: `src/compiler/jit/emitter.inc:643-697, 817-852` (`POP_LHS_SCAN_WORDS 160`, пул x12-x15, d16-d19).
- Факт: вложенные выражения вида `((a+b)*(c+d))+((e+f)*(g+h))` платят memory round-trip на каждый уровень глубже 4.
- Предложение: расширить пул (x9-x11 и d20-d23 caller-saved и этим идиомам не мешают) и/или окно скана; клабер-анализ скана уже точен (emitter.inc:701-801).
- Выигрыш: Med. Риск: Med (аудит всех идиом в окне).

### 1.10 Линейный поиск локалов на каждый идентификатор, линейный поиск retired-слота на каждое объявление
- Где: `src/compiler/jit/symbols.inc:5-61, 588-599, 641-658, 714-721`.
- Факт: O(scope) на каждое употребление, итого O(n^2) на функцию; `.Ladd_local` дополнительно сканирует retired-слоты с нуля.
- Предложение: memoized token-to-slot таблица с инвалидацией при scope push/shadow, либо тот же open-address каталог, что уже есть для fn/struct.
- Выигрыш: Med (compile-time, широкие скоупы). Риск: Med (shadowing/flow-биты symbols.inc:153-247).

### 1.11 Liveout-анализ сканирует до 4096 токенов с линейным поиском на идентификатор и побайтовым обратным сканом строк
- Где: `src/compiler/ir/driver.inc:243-334`.
- Факт: выполняется на каждой SSA-попытке, включая повторную (п.1.1). Строки сканируются назад побайтно в поисках `{`.
- Предложение: предвычислять позиции идентификаторов при лексинге; для строк - forward memchr или флаг «есть интерполяция» от лексера.
- Выигрыш: Med (compile-time). Риск: Low-Med (результат обязан оставаться консервативной маской).

### 1.12 Поиск методов и полей линейный, хотя fn/struct хэшированы
- Где: поля `src/compiler/jit/symbols.inc:940-1028`, методы `src/compiler/impl.inc:371-446` (вызовы из `jit/calls.inc:868,889`).
- Факт: fn/struct используют open-address каталоги по CRC (symbols.inc:832-937), а поля и методы - линейные сканы с memcmp на каждое употребление в исходнике.
- Предложение: per-struct хэш-индексы полей и методов на prescan, по образцу `.Llookup_name/.Lindex_name`; линейный путь оставить fallback для generic struct.
- Выигрыш: Med (compile-time на метод-heavy коде). Риск: Med (проверки видимости переплетены со сканами).

### 1.13 Лексер: линейные цепочки ключевых слов, три прохода по идентификатору, вызов на каждый токен
- Где: `src/compiler/lexer.S:216-232, 269-368, 503-604, 1042-1084`.
- Факт: keyword lookup - цепочки width-сравнений на каждое слово; затем NEON scan, перечтение байтов на keywords и отдельный `bl _rush_crc32_hash`. Эмиссия токена - вызов с сохранением 4 регистров, хотя строковый путь ту же последовательность инлайнит (lexer.S:1042-1052).
- Предложение: диспетч по первым двум байтам таблицей; CRC считать из уже загруженных слов в хвосте NEON scan; инлайнить store токена с realloc-выносом наружу, как в строках.
- Выигрыш: Low-Med (compile-time). Риск: Low-Med.

### 1.14 IR simplify - fixed-point по всем узлам, resolve без path compression, mark дважды на попытку
- Где: `src/compiler/ir/optimize.inc:67-75, 78-120, 214-297`; `src/compiler/ir/driver.inc:150-155`.
- Факт: simplify пересканирует все узлы до пустого прохода; resolve идёт по цепочке N_FWD без компрессии; mark сбрасывает счётчики дважды.
- Предложение: path compression в resolve; worklist только по тронутым phi; второй mark инкрементальный (absorb-код уже трогает узлы по одному в optimize.inc:444, 504, 582).
- Выигрыш: Low-Med (compile-time). Риск: Med (N_USES кормит DCE и regalloc).

### 1.15 Расширяемые лимиты быстрых редукторов (не дефекты, точки роста)
- Где: `src/compiler/induction.inc:7-9, 24-28` (ровно 6 слов шаблона, только immediate bound); `src/compiler/recurrence.inc:128-165, 209-240` (лаги <= 64, ровно одна идиома spill, кольцо 64 записи/512 байт); `src/compiler/periodic.inc:89-92, 197-200` (d <= 256, диапазон >= 4*step).
- Предложение: induction - принять register bound (паттерн его уже читает для замены, induction.inc:55-58); recurrence - кольцо 256 и вариант mov-вместо-spill; periodic - поднять кап d через residue bitset (компиляторный цикл O(d) в periodic.inc:110-118 - это цена компиляции, а не повод резать d).
- Выигрыш: Low-Med. Риск: Med (matcher точный по построению; ослабление рискует сматчить чужую форму кода).

## 2. Runtime: память, задачи, канал, reactor, IO

Расхождение с README: основная арена сейчас не 3 MiB mmap на exec, а 32 MiB в Mach-O `.zerofill` (`src/runtime/runtime.S:5,18`); overflow/large slabs - `calloc`/`free` на exec (`runtime.S:2101-2136`). README:80-84 описывает старое поведение, код авторитетнее.

### 2.1 Один глобальный exec lock сериализует всех клиентов `rush_asm_exec`
- Где: `src/runtime/runtime.S:38-39, 45-48, 2014-2024`.
- Факт: единый process-global `os_unfair_lock` и глобальное состояние арены на весь обычный exec (README:336-340 это подтверждает).
- Предложение: маршрутизировать embedded/static клиентов в per-program или per-session арену (epoch-тегированные регионы уже есть в `region.inc:72-84`), глобальный лок оставить только legacy-пути; перед включением параллелизма проаудитировать все глобалы под exec.
- Выигрыш: High. Риск: High. Проверка: `make bench-rust`, `make test-reload`.

### 2.2 Reset арены memset-ит весь использованный префикс и освобождает overflow slabs на каждый exec
- Где: `src/runtime/runtime.S:2263-2314` (memset :2282 под `_g_arena_lock`, цикл free-листа :2300-2310); аналоги `region.inc:79-103`, `scoped_region.inc:243-256`.
- Факт: цена exec - O(used bytes) memset плюс аллокаторные round-trip на каждый overflow slab, независимо от того, сколько реально перевыделено. Scoped regions уже показывают дешёвый паттерн: кэшировать один slab, zero только на выходе, но extras освобождаются по одному.
- Предложение: zero-on-alloc ровно запрошенного диапазона вместо memset префикса (generation/epoch уже есть, `runtime.S:42, 2286-2289`); пул overflow slabs (free-list на 1-2 slab) вместо calloc/free на exec.
- Выигрыш: Med-High на каждый повторный exec. Риск: Med. Проверка: `make test-reload` (RSS за 40 циклов), `make bench`.

### 2.3 Каждый spawn: aligned_alloc + CAS-пуш + submit в пул + fiber switch, без cutoff по размеру работы
- Где: `src/runtime/runtime.S:1032-1060`, `:991-1007`, `:879-899`; `src/runtime/reactor.S:338-369`.
- Факт: `_rush_jit_await` имеет inline-claim путь (`runtime.S:1081-1087`), а spawn безусловно аллоцирует 128B задачу и стартует fiber. Cutoff есть только в `par_range` (`runtime.S:1691-1694`, inline ниже 256 элементов).
- Предложение: задачи из group-owned chunk/slab с освобождением целиком на scope leave; spawn-time inline/claim для тривиальных тел, когда spawner всё равно сейчас будет await-ить.
- Выигрыш: High на мелких задачах. Риск: Med. Проверка: `make bench-rust` par_fib/34, `make bench`.

### 2.4 Wait в `par_range` только yield-ит вместо помощи; внешний поток помогать не может вообще
- Где: `src/runtime/runtime.S:1793-1805`, `:797-815` (`_rush_pool_help_one`, внешний поток принудительно none на :805-807).
- Факт: после inline chunk-0 податель только yield-ит и перечитывает done; основной поток не может выполнить оставшиеся чанки, хотя чанки счётчик-основанны и безопасны с любого потока (`runtime.S:1759-1763`).
- Предложение: в wait-цикле помогать исполнением queued jobs/незабранных par-чанков; снять ограничение для внешнего потока именно для par-range jobs.
- Выигрыш: High при дисбалансе. Риск: Low-Med. Проверка: `make bench` par_pipeline_sum, `make bench-rust` par_fib/34.

### 2.5 Глобальная очередь: mutex + cond_signal на submit-пути
- Где: `src/runtime/runtime.S:149-202` (mutex :158, signal :192-194), `:787-794` (все внешние submit идут в глобальную), wake fast-path `:769-784`.
- Факт: каждый не-воркерный submit и каждый переполнение deque берут мьютекс и сигналят condvar даже на одно пробуждение.
- Предложение: per-worker lock-free MPSC inbox (или SPSC ring) с атомик счётчиком пробуждений; сигнатить только на переходе 0-to-1 спящих (проверка `_g_sleeping` частично есть).
- Выигрыш: Med. Риск: Med. Проверка: par_fib/34.

### 2.6 Work-steal: udiv modulo на каждую жертву и полный перескан deque
- Где: `src/runtime/runtime.S:376-394` (udiv/msub :380-381), `:314-344`, `:346-405`; idle-цикл до 64 повторов pop+global-lock+steal-scan `:439-456`.
- Предложение: wrap через compare-and-subtract (или маску при степени двойки), рандомизация старта кражи (сейчас детерминированная `self+1+off`), кэш nw/base в worker-local состоянии.
- Выигрыш: Low-Med. Риск: Low. Проверка: par_fib/34, `make bench`.

### 2.7 Канал: пауза сбрасывается после каждого sched_yield, проверка лимита на каждой итерации отправки
- Где: `src/runtime/runtime.S:1267-1277, 1282, 1288-1296, 1313-1326, 1375-1388, 1247-1256`.
- Факт: после yield `channel_pause` повторно читает малую начальную паузу из CH_PAUSE_OFF - контендящийся канал каждый раз платит ramp-up. Быстрый цикл отправки делает acquire-load CH_LIMIT_OFF/CH_DEQ_OFF на каждую попытку, хотя limit==cap - обычный случай (выставляется при создании, `runtime.S:1223-1224`). Инициализация seq слотов скалярна на ёмкости до 65536.
- Предложение: сохранять счётчик паузы через yield (в регистре, не рекурсивным re-entry); пропускать load лимита при limit==cap одним кэш-флагом; развернуть/NEON инициализацию seq.
- Выигрыш: Med. Риск: Low. Проверка: `make bench` mpmc_channel_100k, `make bench-rust` mpmc/100k. Свежий замер дал 0.74 M msgs/s против 3.79 M в README - перемерить в тихой среде до и после.

### 2.8 Cancellation-token каналы: обход цепочки токенов и вызов часов на каждый retry
- Где: `src/runtime/runtime.S:1457-1498` (до 32 хопов, `_clock_gettime_nsec_np` :1477), `:1511-1514`.
- Предложение: проверять отмену каждые N раундов паузы (например, при каждом удвоении), кэшировать следующий дедлайн.
- Выигрыш: Med на ct-каналах. Риск: Low.

### 2.9 `task_race` поллит все задачи; `group_drain`/`jit_await` спин-yieldят, хотя механизм wakeup есть
> Закрыто 2026-12-22 иначе: после 2000 уступок ядра ожидание засыпает на 50-500 мкс (`_rush_idle_wait`), то же для каналов. Ниже исходное наблюдение.

- Где: `src/runtime/runtime.S:1145-1167` (полный скан + fiber_yield на раунд), `:857-873`, `:1094-1100`; готовая инфраструктура waiter wake - `:965-983`.
- Предложение: регистрировать racing fiber как waiter на атомик winner index, обновляемый в `jit_task_run_body`; drain-waiter-ов парковать тем же механизмом вместо спина.
- Выигрыш: Med. Риск: Low-Med.

### 2.10 Reactor: malloc ticket + до двух kevent syscall на каждое timed wait, EV_DELETE на каждое завершение с companion-фильтром
- Где: `src/runtime/reactor.S:799-820, 915-934, 621-645, 657-664, 551-574`.
- Факт: каждый fiber wait/sleep аллоцирует и освобождает ticket и подаёт 1-2 kevent; завершение с companion timer/fd фильтром платит отдельный синхронный kevent delete до возобновления fiber.
- Предложение: slab/pool tickets по образцу stack pool (`reactor.S:114-125`); companion delete откладывать в следующий батч.
- Выигрыш: Med. Риск: Med. Проверка: `make test-io`.

### 2.11 Net-циклы read/write/accept зовёт `_rush_io_now_ms` (часы + udiv) на каждый EAGAIN-раунд
- Где: `src/runtime/reactor.S:1014-1146`; `src/runtime/file_io.S:312-322` (деление на 1e6 в :320); poll fallback дважды берёт часы на EINTR и делит в `reactor.S:836-866`.
- Предложение: тащить remaining-time из результата `io_wait`, а не пересчитывать дедлайны на раунд; деление ns-to-ms заменить reciprocal multiply или держать дедлайн в ns с одним конвертом.
- Выигрыш: Low-Med. Риск: Low.

### 2.12 В файловом IO нет буферизации: один syscall на каждый `_rush_io_read/_write`
- Где: `src/runtime/file_io.S:263-310`; переиспользование через `reactor.S:1063-1149`.
- Факт: буферизованного reader/writer нет; много мелких read в госте = syscall на каждый. `_rush_read_file` (`io.S:386-420`) при этом нормален - цикл по размеру.
- Предложение: опциональный per-region буферизованный слой с явным flush, по умолчанию текущая raw-семантика; хуки flush на region reset (`io_regions.inc:70-98`) и seek.
- Выигрыш: Med на мелких передачах. Риск: Med.

### 2.13 Форматирование чисел: write syscall на число, udiv на цифру; `io_shortest` крутит snprintf+parse
- Где: `src/runtime/io.S:174-340` (write в :196, :231, :336); `src/runtime/file_io.S:364-387, 521-588` (бинарный поиск snprintf+strtod :550-580, около 5 раундов на значение).
- Предложение: format-into-buffer API с дописыванием в `u8_buf` вызывающего или per-thread line buffer одним flush; деление на 10 magic-multiply в циклах цифр. Выход оставлять байт-в-байт тем же.
- Выигрыш: Med на print-heavy коде. Риск: Low.

### 2.14 Создание template: calloc 72 KiB scratch на каждый вызов; instance patch скалярный по каждому fixup
- Где: `src/runtime/template.S:19-23, 47-56, 164-168, 227-239`; быстрый instance-путь только для <= 4 KiB single-page (`image_regions.inc:76-99`).
- Предложение: кэш scratch per-thread/region (содержимое полностью перезаписывается); поднять fast-path страницу (например 64 KiB); NEON copy уже есть (`image_regions.inc:107-122`).
- Выигрыш: Med на template-heavy IO. Риск: Low.

### 2.15 Пул стеков fiber за одним глобальным spinlock и ограничен 64 стеками
- Где: `src/runtime/reactor.S:90-106, 114-152, 172-195`.
- Факт: все воркеры контeндятся за одним словом на каждый alloc/free; сверх капа каждый цикл платит mmap/munmap стека 160 KiB.
- Предложение: lock-free Treiber free list (head уже есть - `_g_stack_pool_head`) или per-worker кэш нескольких стеков; кап поднимать адаптивно.
- Выигрыш: Med при многих fiber. Риск: Low-Med.

### 2.16 QUIC poller при конкуренции уходит в 1 мс sleep polling
- Где: `src/net/quic.S:330-349` (claim через swpal :333, проигравший `_rush_io_sleep(1)` :349).
- Предложение: парковать проигравших на kqueue EVFILT_USER wakeup при освобождении poller_busy.
- Выигрыш: Med на контендящемся QUIC. Риск: Low.

### 2.17 Крипто делегировано хост-библиотекам, но с per-call оверхедом
- Где: `src/net/aead.S:87-112` (`sodium_init` на каждый `_rush_io_aead`); `src/net/digest.S:35,77` только one-shot; `src/net/compression.S:55-61, 156-168` полный z_stream init/end на вызов; `src/net/tls.S:731-797` step+wait round-trip на WANT_READ/WRITE.
- Факт: ChaCha20-Poly1305, SHA-256 и zstd уже векторизованы в libsodium/CommonCrypto/libzstd - скалярного дефицита в коде Rush нет. Rush-цена: per-call sodium_init, whole-buffer API, TLS wait round-trips.
- Предложение: init-once флаг sodium; streaming контексты при появлении chunked API; батчить TLS step+wait как в п.2.10. Отдельного crypto-бенча в `bench/` нет - нужен микро-бенч (AEAD 64 KiB, SHA-256 1 MiB).
- Выигрыш: Low-Med. Риск: Low.

### 2.18 Мелочи холодных путей
- Scan argv при spawn побайтный (`process.S:110-131`, `run.S:36-48`, кап 256 KiB) - NEON cmeq помог бы только spawn-heavy циклам, доминирует сам posix_spawn.
- Текущий fiber через `pthread_getspecific` на горячих путях awaiting/yield (`reactor.S:79-85`, вызовы из `runtime.S:1089,1157`) плюс два setspecific на resume: кэшировать fiber в worker-local слоте.
- Lease scan линейный с верха (`lease.inc:20-40`, release :74-86); `io_regions_destroy` сканирует все 2047 регионов (`io_regions.inc:137-160`) - только shutdown.
- DNS `getaddrinfo` на каждый dial (`network.S:97-111`) - кэширование меняет семантику, не рекомендуется.
- `host_lib.S:26-39` spinlock без backoff - резолв один на процесс, пренебрежимо.

## 3. Kernels, stdlib, packages (llm/gfx)

### 3.1 f64 matvec - скалярные циклы на Rush, NEON f64 matvec kernel нет
- Где: `std/math.r:323-332` (`matvec_into`), дублирование в `std/math.r:345-356` (`matvec`); 6 вызовов на слой в `packages/llm/src/kv.r:499-507`.
- Факт: внутренний цикл скалярный `sum+=m.data[start+j]*v[j]`. NEON matvec существует только для f32 (`src/kernels/matvec.S:681-748`), f64 matmul имеет 8-wide inner loop (`matvec.S:316-330`), но f64 matvec не маршрутизируется ни в один.
- Предложение: `_rush_asm_f64_matvec` (row dot, 4 аккумулятора, pairwise reduction как в `src/kernels/vectors.S:54-75`); `matvec` делегировать в `matvec_into` вместо дублирования цикла.
- Выигрыш: High. Риск: Med (порядок редукции меняет биты f64 - держать детерминированный pairwise). Бенч: f64 matvec 1024x1024 x1000, `packages/llm/examples/transformer.r`.

### 3.2 Батч vec4 kernels недостижимы из Rush кода
- Где: `src/kernels/simd.S:162-270` (`vec4_dot4`, `vec4_dot_many`, `vec4_add`/`vec4_fma`, `f64_sum`); вызывающие только asm-тесты/бенч (`tests/asm/test_main.S:350,376,392`, `bench/bench_main.S:559`).
- Факт: в AOT/JIT регистрации нет - таблица хелперов `src/compiler/aot.inc:44-62` перечисляет только asm_f32_dot, asm_f64_matmul, gather/filter/scatter; ни одного `simd_vec4_*` в `src/compiler/`.
- Предложение: зарегистрировать `f64_vec4_dot_many`/`vec4_dot4` builtin-ами (JIT + AOT таблица) и использовать в f64 attention/KV dot-циклах (п.3.3).
- Выигрыш: High где применимо. Риск: Low (аддитивно). Бенч: 1e6 vec4 dots циклом через `_rush_simd_vec4_dot` против `dot_many`.

### 3.3 f64 attention/KV: скалярные QK^T dot, скалярные exp-проходы, аллокации на вызов
- Где: `packages/llm/src/llm.r:239-263` (аллокации :242, :252; скалярный dot :248; weighted sum :254-260), `softmax_into` пересканирует через argmax (:39); тот же паттерн в KV `packages/llm/src/kv.r:177-192`. Инлайн kernel `vec4_dot` существует (`src/kernels/vec4_dot.inc:1-7`), но здесь не используется.
- Факт: f32 путь уже доказывает форму online-softmax (`kv.r:541-595`), но без score buffer и с kernel dot.
- Предложение: батч QK^T kernel на сырых указателях без per-call валидации буферов + online softmax; вариант `attention_into` с caller scratch по образцу `TransformerScratch` (`kv.r:420-451`).
- Выигрыш: High. Риск: Med (numerics/tie behaviour). Бенч: attention seq=2048, dim=64, итерации.

### 3.4 `f32_softmax` и `f32_swiglu` падают в скалярный libm exp на элемент
- Где: `src/kernels/matvec.S:1220-1230` (`bl _exp` на элемент с f64 promote/demote), `:1312-1326` (скалярные exp+fdiv на элемент); окружение уже NEON (`:1196-1215, 1239-1262`).
- Предложение: векторный полиномиальный expf (4-wide, range-reduced) в обоих; в swiglu заменить fdiv на reciprocal-multiply.
- Выигрыш: High. Риск: Med (ULP-дрейф от libm exp - гейтить тестами с толерантностью). Бенч: оба kernel на n=1e6.

### 3.5 RoPE пересчитывает pow+cos+sin на пару, скалярно на элемент
- Где: `src/kernels/matvec.S:1436-1449` (bl _pow, _cos, _sin на пару), скалярный rotate :1458-1467, :1477-1488; Rush-сторона `packages/llm/src/llm.r:412-415` (pow на пару плюс полный finite scan :410).
- Факт: инкрементная формулировка частот уже есть в том же пакете (`llm.r:152-163`, inv_freq *= step), но не используется f32 kernel и NeoX вариантами.
- Предложение: считать step один раз, итерировать частоты; один sincos; NEON pair rotate для interleaved layout.
- Выигрыш: Med-High. Риск: Med (дрейф частот на многих парах). Бенч: rope heads=32, dim=128 x1e5 вызовов.

### 3.6 `f64_matmul` серийный и перегружает C на каждый k-шаг, в отличие от параллельного f32
- Где: `src/kernels/matvec.S:303-352` (порядок i,k,j; load/store C на каждый k :317-326; нет параллельного диспатча) против f32 чанкинга `:487-503` и chunk fn `:517-593`.
- Предложение: переиспользовать структуру f32 chunk/parallel; 4-row register tile, чтобы каждая строка B грузилась один раз на row-block.
- Выигрыш: High на больших матрицах. Риск: Med. Бенч: 512^3 f64 matmul, 1 поток против всех.

### 3.7 Q8_0/Q4_0 matvec перегружает activation vector на каждую строку
- Где: `src/kernels/matvec.S:910-967` (Q8), `:985-1046` (Q4) - по строке, x перезагружается с x11 на каждой; контраст - 4-row unroll в f32 matvec `:694-748`.
- Предложение: 4-row unroll с разделяемыми загрузками activations между строками (деквантизованные веса разные, activations общие).
- Выигрыш: Med. Риск: Low-Med. Бенч: q8/q4 matvec 2048x2048.

### 3.8 `sample_token` сортирует heap-ом весь словарь, затем обрезает; аллоцирует на каждый вызов
- Где: `packages/llm/src/llm.r:542-621` (аллокации :548, :558; полный heap sort :564-605 до применения top_k :606); f32 копия `:643-711`. Bounded-heap kernel уже есть: `src/kernels/topk.S:8-9`.
- Предложение: частичная селекция - heapify/cap на будущей границе keep, или вызов top64 kernel; probs/cand перенести в caller scratch (паттерн есть в `kv.r:420-451`).
- Выигрыш: Med-High при vocab >= 32k. Риск: Med (tie-breaking обязан остаться lower-ID-first). Бенч: sample_token при vocab=128k, top_k=4, top_p=0.9.

### 3.9 f32 KV attention: kernel-вызов на токен и построение slice в горячем цикле
- Где: `packages/llm/src/kv.r:554-583` - slice-выражения на токен (:554, :560, :566-567, :570-571), `f32_dot` на (токен, группу) :561/:572 (каждый перевалидирует буферы, `matvec.S:363-377`), `f32_axpy` на токен :579/:583, скалярные rescale-циклы :576, :591 при живом NEON axpy kernel (`matvec.S:1340-1389`).
- Предложение: один kernel на сырых keys/values/query указателях + dims, внутри QK^T, online softmax и накопление (убирает 2 kernel call и 3 slice build на токен на голову).
- Выигрыш: Med-High. Риск: Med. Бенч: kv_f32_attention_into при used=4096, heads=8, gqa=4.

### 3.10 Map/Set: линейное прощупывание при 70% загрузке по трём массивам; rehash пересчитывает хэши
- Где: `std/collections.r:240-247` (раздельные states/keys/vals), insert probe :390-410, порог resize 70% :378 (Set :755); rehash пересчитывает `hash(k)` :350, :730 при сохранённом 7-битном тэге :387.
- Факт: linear probing плохо кластеризуется к 0.7 load; каждый probe трогает три массива.
- Предложение: треугольное/quadratic probing как drop-in, либо group probing по существующему u8 tag массиву (16 control bytes на кэш-линию, SWAR scan); хранить полный хэш, чтобы не пересчитывать в rehash.
- Выигрыш: Med. Риск: High (инварианты таблицы). Бенч: 1e6 random-key insert/get; distinct/group_by.

### 3.11 LINQ distinct/union/group_by стартуют с capacity 8 и рехэшируют многократно
- Где: `std/linq.r:1027-1028` (distinct), :1052-1053 (distinct_by), :1077-1078 (union_vec), :1878 (group_by map_new); presized паттерн уже применён в :1112 (intersect) и :1143 (except); рост в `std/collections.r:87-115`.
- Предложение: `set_with_cap(n*2)` / `vec_with_cap(n)` в этих четырёх функциях, как в intersect.
- Выигрыш: Med (убирает log2 n reallocations + rehash). Риск: Low. Бенч: distinct/group_by на n=1e6.

### 3.12 Gfx растризаторы: валидация на каждый пиксель и пересчёт барицентрики на каждый пиксель
- Где: `packages/gfx/src/mesh.r:335-352` (u/v пересчитываются из dx на каждый пиксель :340-341, `u8_put_le` на пиксель :347); opaque `fill_circle` идёт попиксельно через put_pixel (`gfx2d.r:266-274`, валидация+alpha :138-143) вместо row-copy fast path (:233-242); `draw_mesh3_into` аллоцирует оба clip polygon на вызов (`mesh.r:410-411`), хотя vertex scratch уже caller-owned (:402-408).
- Предложение: инкрементные `u+=ux, v+=vx` на строчном шаге; прямые записи `pixels[pos*4..]` после одной валидации; opaque span-ы fill_circle маршрутизировать через buf_copy паттерн fill_rect; clip scratch от вызывающего.
- Выигрыш: Med-High на fill-bound сценах. Риск: Low-Med (шаг по краю обязан совпадать в пределах существующей epsilon). Бенч: `packages/gfx/examples/mesh.r` и `wave.r` end-to-end.

### 3.13 Скалярные хвосты в байтовых kernel-ах (grams/records/hash-lookup)
- Где: `src/kernels/grams.inc:120-126` (перезагрузка перекрывающегося width-3 ключа на каждое окно в generic/mask пути; fast path есть только для width-2 :88-114), common-prefix побайтово :178-186; `src/kernels/records.inc:361-368` (подсчёт разделителей пустого needle - байтовый цикл в отличие от NEON dense/sparse путей :43-176, :223-320); `src/kernels/simd.S:1258-1269` (4 раздельные SoA загрузки на probe) + линейный probe :1320-1324 + скалярное равенство 8 байт :1281-1289 (NEON `u8_eq` есть в `simd.S:320-387`).
- Предложение: sliding u32 load для width-3 grams; word-at-a-time prefix compare (<= 15 байт - 2 загрузки); переиспользовать NEON scan в стиле `u8_find_byte` для пустого needle; quadratic probing в ht_lookup.
- Выигрыш: Low-Med. Риск: Low. Бенчи: `u8_gram_add` width-3/mask на большой колонке; count_records с пустым needle на 64 MiB; ht_lookup miss-heavy.
- Проверено в этом проходе (2026-12-22): подсчёт пустого needle в `u8_count_records` идёт NEON-блоками по 64 и 16 байт со скалярным хвостом; на 64 MiB медиана `17.665 → 1.002 ms` (17.6×), а общий счётчик инструкций бенча упал с `23.421` до `3.357 млрд`. Остались sliding-u32 для width-3, word-at-a-time сравнение общих префиксов и quadratic probing в hash-lookup.
- Закрыто 2026-12-22 (I-124..I-134): длинные куски `io_concat8`/`io_gather8`, пустой needle, `io_words8`, `io_ramp64`, ширина 3
  и общий префикс в `u8_gram_add`. Порядок слотов `u8_ht_lookup` остаётся линейным: таблицу заполняет сама программа. Замеры в
  [плане](plans/improve-io-kernels-2026-12-22.md), воспроизвести: `make bench-insn`.

### 3.14 ORT runner пересоздаёт values и переспрашивает shape на каждый inference
- Где: `src/kernels/ort.S:350-363` (CreateTensorWithDataAsOrtValue на вход на прогон), :373-414 (запросы type/shape/dims на прогон), :435-448 (release всех values на прогон).
- Предложение: кэшировать input OrtValue и output shape в session slot при первом прогоне; инвалидировать только при смене dims.
- Выигрыш: Low-Med (доминирует на tiny моделях/высоких call rates). Риск: Med (lifetime vs мутация буферов вызывающего). Бенч: повторный `ort_run` на маленькой fixed-shape модели.

## 4. x86_64 backend (native + cross)

x86_64 фактов замеров на Intel в дереве нет - всё структурное, по коду. Эталон - ARM64 коды тех же оптимизаций.

### 4.1 `vec4_dot`: два вызова libm fma + spills вместо одной FMA-инструкции
- Где: `src/native/x86_64/simd.S:11-27` (mulpd :13, `callq _fma` :17 и :22, обращения к стеку :14, :18, :21); эталон `src/kernels/simd.S:154-159` + `vec4_dot.inc` (один vfmaq + vpaddd). Комментарий самого файла признаёт: «libSystem's fma also runs on pre-FMA Intel CPUs».
- Предложение: runtime-dispatch по CPUID FMA+AVX с кэшем в `.data`: fast path vmulpd + vfmadd231pd x2 + vhaddpd/shufpd+addsd в регистрах; fallback - текущий код. Порядок округления ARM (mul пары 0,1; FMA пары 2; FMA пары 3; сложение) сохранить: на SSE это mulpd (0,1), vfmadd231sd для пары 2 с сохранением product0, аналогично паре 3, затем addsd.
- Выигрыш: High для dot/1M (известная parity-слабость, в C ABI на ARM Rush проигрывает Rust 16/303 пар в THROUGHPUT). Риск: Med (бит-в-бит равенство с ARM обязательно; IEEE-семантика fma и vfmadd совпадает). Проверка: побитовая сверка с ARM-эталоном на векторах из `bench/rust/src/engine.rs:328-357`.

### 4.2 `dot4`/`dot_many`: вызов на элемент, 8 вызовов libm на группу из 4
- Где: `src/native/x86_64/simd.S:30-58` (4x `callq _rush_simd_vec4_dot`), `:60-87` (callq в цикле :73-75). ARM `kernels/simd.S:162-185` грузит все 8 векторов и считает в регистрах.
- Предложение: инлайн тела в dot4 (8 векторов в xmm0-xmm7, AVX-вариант - ymm) и в цикл dot_many (шаг 32 Б, без call), SysV hidden-pointer контракт сохранить.
- Выигрыш: High для dot/batch 1000x1000 и grouped режима. Риск: Low-Med.

### 4.3 `dot32`: вызов `_fmaf` + stack spill на каждый pack из 4
- Где: `src/native/x86_64/io_vectors.inc:38-49` (movss/callq _fmaf/movss, цикл x16); эталон `src/kernels/vectors.S:46-70` (fmla v0-v3.4s, всё в регистрах). SSE2-упаковка (packssdw/packuswb) уже есть, но аккумуляторы живут в стеке и обновляются вызовом libm 16 раз на блок.
- Предложение: 4 xmm-аккумулятора в регистрах + vfmadd231ps (или mulps+addps парно) с сохранением округления «f32 FMA на элемент, затем pairwise f64»; хвост текущий скалярный.
- Выигрыш: High для языкового f32_buf dot при n>16. Риск: Med (порядок упаковки и сложения бит-в-бит с ARM).

### 4.4 `doti8`: чисто скалярный цикл movsbq/imulq/addq на элемент
- Где: `src/native/x86_64/io_vectors.inc:83-97`. ARM - widening NEON products с периодической редукцией (`vectors.S:90-95`). На x64 нет даже SSE2 pmaddwd.
- Предложение: блоки по 8 widened-слотов, pmovsxwq + pmaddwd с редукцией в i64 каждые 2^15 элементов (overflow guard как у ARM).
- Выигрыш: High для i8 dot на больших буферах. Риск: Med (i64 overflow семантика - тот же периодический сброс).

### 4.5 Нет FMA-fusion `c + a*b` ни в native, ни в cross codegen
- Где: native `src/native/x86_64/operators.inc:97-144` (mulsd :131, отдельный addsd :119); cross `src/compiler/x64/scalars.inc:11-14, 69-86`; эталон `src/compiler/jit/arithmetic.inc:352, 492-518` (fmadd/fmsub).
- Статус: в нативном компиляторе сделано (`LfuseProduct`, `src/native/x86_64/operators.inc`); в cross не делается, причина в `OPTIMIZATION_PLAN.md`, 5.6.
- Предложение: флаг `last_was_fmul` через Lbinary/Lfloating native и через .Lx_scalar_pair cross; при совпадении эмиттить vfmadd231sd / vfnmadd с CPUID-гейтом, fallback - текущая пара.
- Выигрыш: Med-High для c+a*b ядер (кейс FMA/CLI `bench/bench_main.S:50-51`). Риск: Low (условия те же, что на ARM). Проверка: `--emit-asm` дифф для `f(2.0,3.0,5.0)`, побитовый тест a*b+c.

### 4.6 Нет induction-collapse `while i<k {i=i+/-1}` в max/min
- Где: native `src/native/x86_64/statements.inc:288-332, 393-434` (generic Lloop/Lfor, addq $1 в память :399); cross `src/compiler/codegen_x64.S:2722-2774` (голый head/body/jump). Эталон: `src/compiler/induction.inc:1-74` (паттерн из 6 инструкций, csel).
- Факт: в native списке инклудов `induction.inc` нет; в cross нет ни одного обращения к TOK_KW_FOR. Счётчик инкрементируется стековым слотом каждый проход.
- Предложение: peephole по образцу ARM (6 инструкций шаблона, заменить тело на cmovl/cmovg) либо паттерн в LloopStart при разборе while.
- Выигрыш: High для inc/1000-класса (1000 итераций - 3 инструкции). Риск: Low (условия ARM уже формализованы в induction.inc:8-15). Проверка: тесты `bench/rust/src/main.rs:471-510` на x86_64.

### 4.7 Pipeline: нет periodic-folding, на итерацию load/store слотов из памяти
- Где: native `src/native/x86_64/pipeline.inc:84-123` (pushq :90, Lload аккумулятора :93, Lbinary :97, Lstore :99, incq курсора :104, Lstore :107); cross `codegen_x64.S` range_iter|map|filter|sum() не фьюзит вообще (только generic pipe :2407-2458 с вызовом именованной функции на элемент). Эталон: `src/compiler/periodic.inc:39-187` + `jit/pipelines.inc:1360-1366`.
- Предложение: (а) регистровый аккумулятор/курсор на время цикла, слоты только вход/выход - выигрыш Med сам по себе; (б) порт `.Lemit_periodic` + `.Lperiod_reduce` на эмиттер native (константный фолд при литеральных границах, как periodic.inc:130-157).
- Выигрыш: High для sum/folded и sum/fn на x86_64. Риск: Med (строгость совпадения a/b/d по токенам - как `.Lperiod_body` periodic.inc:5-36).

### 4.8 Нет recurrence-мемоизации `f(n)=f(n-a)+f(n-b)`
- Где: эталон `src/compiler/recurrence.inc:1-10, 53-240`; в native (`compiler.S:116-132`) и cross аналога нет (grep по обоим пуст). На ARM fib/34 превращается из ~18 мс Rust-наивной рекурсии в ~44 нс.
- Предложение: порт паттерн-проверки на шаблоны native/cross-эмиттеров + тот же ring-buffer хелпер на x86_64.
- Выигрыш: High (экспонента в линейное) для fib/34. Риск: Med-High (паттерн-матч по инструкциям хрупок, нужен полный контроль пути как в recurrence.inc:54-67).

### 4.9 Константный фолдинг: только одиночный литерал 42, не выражения и не присваивания
- Где: `src/native/x86_64/runtime.S:85-92` (детект TOK_INT за которым TOK_EOF), батч-fast-path :254-260 (`rep stosq` только при этом бите), `try_constant` :325-337 отдаёт только этот литерал. Эталон: `src/compiler/ir/graph.inc:104-402` (фолдинг бинарных ops, до 64 инструкций) + тест лимита `bench/rust/src/engine.rs:389-397`.
- Факт: `while i<1000 {i=inc(i)}` не фолдится - батч платит полный вызов на элемент.
- Предложение: оценщик констант в native-компиляторе над токенами (целочисленная арифметика + присваивания локалов + pure-fn вызовы по образцу graph.inc), выставлять FEATURES bit0 + LITERAL при полном сворачивании за <= 64 инструкций.
- Выигрыш: High для inc/1000 (батч и embedded), Med для `let a=7; a+1`. Риск: Med (i64 wrap, лимит, запрет чтения внешних адресов).

### 4.10 CRC32 побитовый (8 итераций/байт); native лексер - линейный interning без хэша
- Где: CRC `src/native/x86_64/io_bytes.inc:78-104` (внутренний цикл x8 :90-99); эталон `src/kernels/simd.S:6-39` (crc32cx на 8 байт). Лексер: `src/native/x86_64/lexer.S:227-268` - линейный проход по keyword/operator таблицам на слово + линейный поиск в NAMES; хэша нет вообще.
- Предложение: CPUID-гейт SSE4.2 crc32 на 8 байт для CRC32C; для IEEE - slicing-by-8 (или PCLMULQDQ для максимума). Лексер: хэш-таблица по образцу ARM вместо двойного линейного скана.
- Выигрыш: Med для u8_crc32 на больших буферах (~8x теоретически), Med для compile-time. Риск: Low (CRC, полиномы те же) / Med (лексер, коллизии).

### 4.11 CLI/cold-start: полный mmap+mprotect+munmap и перелексинг stdlib на каждый вызов; cross-путь - subprocess clang
- Где: native compile `src/native/x86_64/runtime.S:38-49, 112-153` (mmap на MAX_CODE 4 MiB + контекст, mprotect, munmap хвоста и снова munmap в free); eval-цикл :209-237. Native main `main.S:101-118` compile-exec-free последовательно. Stdlib: `lexer.S:7-16` (.incbin std/math.r, 23 215 Б) + :164-189 - при `use math` rep movsb копия и полный перелексинг с нуля в новом STD_WORK; токены умирают с маппингом (`layout.inc:12-13,116`); модулей linq/collections/json/result нет вообще (сравнить `src/compiler/modules.inc:27-33`, эталон - ленивый потокобезопасный `.Lstd_cache`, лексится один раз на процесс :36-49). Cross CLI: `main.S:378-390` -> `x64/cli.inc:52-138` (mkdtemp, запись .s, внешний /usr/bin/clang, запуск, unlink x2 + rmdir); драйвер инклудится .incbin и переписывается на каждый запуск. Cross codegen: `codegen_x64.S:3408-3424` calloc 16 KiB + полный лексинг на вызов.
- Факт: ARM-эталон compile+exec+free = 11.7 мкс (`bench/RESULTS.md:155-157`); свежий ARM замер 1.64 мкс/цикл на чистой компиляции через bench (`asm_jit_compile` выше). На native x64 в цену добавляются mmap-турбо, перелексинг 23 КБ math.r при наличии use и для cross - два fork/exec + файловый IO.
- Предложение: (а) пул mapping-ов (reuse одной страницы MAX_CODE между compile и free в процессе; для CLI - синглтон); (б) кэш токенов math.r по образцу `.Lstd_cache`; (в) cross: кэшированный прекомпилированный entry, ассемблер в stdin clang (`clang -xassembler -`) без mkdtemp и файлов.
- Выигрыш: High для CLI и shell-циклов с --eval, Med для embedded повторных компиляций. Риск: Med (W^X контракт: mapping read-only при исполнении, reuse только между compile и free).

### 4.12 Build x86_64: нет -march, нет -dead_strip, probe-ядро пересобирается целиком
- Где: `src/native/x86_64/build.mk:3` (clang -arch x86_64 без -march - AVX/FMA инструкции недоступны без .byte-шаблонов), :15-20 (линк без -Wl,-dead_strip; ARM Makefile:96,100,106 его ставит), :50-57 (PROBE_CORE - вторая полная сборка 9 файлов ядра ради счётчиков аллокаций), :4 (фиксированный порядок CORE без LPT против `Makefile:24`).
- Предложение: `-march=x86-64-v2` минимум (SSE4.2 для CRC) + отдельный simd.o с `-march=x86-64-v3` под CPUID-dispatch; `-Wl,-dead_strip` в линках; probe собирать отдельной целью по запросу; LPT-порядок CORE.
- Выигрыш: Low-Med (build-time и размер). Риск: Low. Проверка: `time make`, `size build/x86_64/rush`.

## 5. Пробелы в бенч-покрытии

Без замеров пункты выше нельзя приоритизировать честно, особенно x86_64 (ни одной цифры на Intel в дереве нет).

### 5.1 x86_64 не покрыт бенчами вообще
- Где: `bench/bench_main.S:1` («100% ARM64»), `bench/rust/src/engine.rs:103-115` (dot_inline только aarch64), `bench/rust/build.rs:3` (линк ARM-архива), `Makefile:143-158` (bench только в ARM-ветке), `src/native/x86_64/build.mk:54-61` (единственный x64-бенч: 2 микропрограммы, без Rust-паритета).
- Отсутствующие сценарии (привязка к ARM-эталону): sum/folded, sum/fn d=3/d=251, par_sum, inc/1000 и inc/1000x20000 с блоками 1..20000, fib/34, par_fib/34, mpmc/100k, dot/1M, dot/1M groups of 4, dot/batch 1000x1000, FMA/CLI, compile+exec+free in-process 1000x - все есть в `bench/rust/src/main.rs`, ни одного на x64.
- Инфраструктурный долг: нужен x86_64 вариант стенда (SSE/AVX dot_inline, путь к `build/x86_64/librush_asm.a`, target-cpu для Rust стороны), иначе `make bench-rust` на x86_64 не работает как есть.

### 5.2 Сценарии, которых нет даже на ARM
- `u8_crc32(u8_buf)` / `u8_crc32c` на n=64K/1M (только корректность).
- `doti8`, `dot32` (f32) на больших n (есть только vec4).
- Compile-time большого файла с `use math` (цена перелексинга, п.4.11).
- CLI cold start `-e` / файл / stdin, wall-time, 101 пара (есть только FMA/CLI полных программ).
- Crypto микро-бенч: AEAD на 64 KiB, SHA-256 на 1 MiB (п.2.17).
- Top-level `for` по буферу (п.1.2) - нет сценария, где цикл вне fn.
- Wide-expression loop под regalloc bail (п.1.6) - нет сценария, где SSA отказывается.

### 5.3 Известные parity-слабости ARM (из bench/RESULTS.md и THROUGHPUT.md)
- `inc/1000`: в C ABI Rush проигрывает Rust 0/303 пар, со встраиванием паритет (133/303). Причина - цена вызова через C ABI против свёрнутой константы Rust.
- `dot/1M`: 16/303 пар в C ABI, 70/303 со встраиванием. Rust встраивает ту же NEON последовательность; отдельная функция Rush платит вызов.
- Оба закрываются на x64 пунктами 4.1, 4.2, 4.6, 4.9, а на ARM - батч API (уже есть, см. ниже «уже сделано»).

## 6. Уже сделано, не предлагать повторно

- FMA fusion `c + a*b` на ARM JIT (`jit/arithmetic.inc:492-518`) + SSA MADD/MSUB absorb (`ir/optimize.inc:426-445`).
- Induction reduction и periodic range reduction (`induction.inc`, `periodic.inc:99-187`).
- Recurrence мемоизация в линейный ring-buffer (`recurrence.inc:209-240`).
- Bounds-check versioning + 2-wide f64 векторный цикл с runtime overlap guards (`ir/versions.inc:625-1032`).
- Push/pop LHS scratch promotion x12-x15/d16-d19 (`jit/emitter.inc:656-858`).
- NEON identifier scan лексера и CRC32-хэшированные каталоги fn/struct (`lexer.S:503-560, 1073`; `symbols.inc:832-937`).
- Constant-result fast path для <= 63 инструкций int-программ (`constants.inc:1-125`, `jit/execution.inc:94-107`).
- Specialization cache по маске аргументов без перекомпиляции (`jit/specialization.inc:81-108, 200-223`).
- Reuse mapping JIT и RushComp (нет mmap на компиляцию) на ARM (`jit/cache.inc:1-19, 144-184`).
- Strength reduction в one-pass арифметике: `*2/*3/*5/*9`, степени двойки, `/,%` по 2^k без spill и sdiv (`jit/arithmetic.inc:28-188`); SSA эквиваленты для div/rem (`ir/arm64.inc:1113-1177`).
- LSE атомики везде: deque (`runtime.S:107,138`), канал (`:1306,1344`), pool flag (`:564`), reactor (`reactor.S:433`).
- Vyukov канал с разнесёнными счётчиками и настроенной паузой по ёмкости (`runtime.S:1227-1237`), экспоненциальный isb backoff (`:1267-1277`).
- TLAB chunked аллокация арены для сгруппированных exec (`runtime.S:2153-2216`), lock-free CAS bump fast path (`:2045-2063`).
- `par_range` inline cutoff ниже 256 элементов и chunk-0 inline + remote submit (`runtime.S:1691-1694, 1769-1791`).
- NEON unrolled copy в image regions (`image_regions.inc:100-155`); JSON/terminal вывод чанками, не по байту (`io.S:38-165`).
- CRC32 kernel-ы на ARM (`simd.S:588-642`), 4-wide unrolled gather/scatter (`simd.S:817-910`), vec4_dot4/dot_many/fma/f64_sum kernel-ы в asm (`simd.S:162-270`) - пробел только в их регистрации из Rush (п.3.2).
- Батч и embedded режимы в статической библиотеке (`rush_asm_exec_i64_many`, `rush_simd_vec4_dot_many`, `rush_asm_try_constant`) - см. README «Пакетный режим» и «Встраивание».

## 7. Предлагаемый порядок внедрения

1. Дешёвые локальные фиксы: п.1.8 (identity-folding SSA), п.2.7 (пауза канала через yield), п.3.11 (presize в LINQ), п.2.11 (remaining-time из io_wait).
2. Runtime-конкурентность: п.2.3 + п.2.4 (spawn slab и helping wait) - главный выигрыш на par_fib и par_range.
3. Reset арены и пул slabs (п.2.2) - выигрыш на каждом повторном exec, проверяется существующим `make test-reload`.
4. JIT-гейты: п.1.5 (eligibility) - п.1.3 (регистровые локалы) - п.1.2 (SSA для main/async) - п.1.1 (двойная компиляция) - п.1.6 (spill).
5. Kernels/llm: п.3.1 (f64 matvec), п.3.2 (регистрация батч-kernels), п.3.4 (векторный exp), п.3.8 (sampling cap), п.3.3/п.3.9 (attention kernels).
6. x86_64: п.4.1+п.4.2 (dot в регистрах), п.4.6+п.4.9 (induction и константный оценщик), п.4.7 (periodic), п.4.11 (cold-start), п.4.8 (recurrence, самый рисковый), п.4.3-4.5, 4.10.
7. Перед x86_64 работой - п.5.1 (стенд), иначе приоритеты не на чем проверять. Глобальный exec lock (п.2.1) - последним, за per-session ареной.

## Воспроизведение замеров

```sh
make bench                                    # 5 нативных сценариев ARM64
make bench-rust                               # 21 пара на сценарий, медиана и p95
RUSH_THREADS=16 RUSH_SAMPLES=101 RUSH_REQUIRE_WINS=1 make bench-rust
RUSH_EMBEDDED=1 make bench-rust               # встраивание
RUSH_BATCHED=1 make bench-rust                # пакетный режим
RUSH_BLOCK_SIZE=128 make bench-rust           # чувствительность к блоку
make test-reload                              # RSS-цикл арены, 40 повторов
```

## Повторяемая серия замеров MPMC (N-27b)

`make -s -j1 ARCH=arm64 bench-samples >samples.csv` собирает один
исполняемый файл, сообщает его SHA-256 в stderr, снимает переопределение
RUSH_THREADS, прогревает и запускает заново 21 раз. Перед каждым запуском
в CSV попадают доля свободного CPU по второму отсчёту top и минутная
нагрузка. Разборщик требует корректных сумм обоих конвейеров, fib и канала
с четырьмя производителями и четырьмя потребителями.

Для проверки на свободной машине используется `bench-quiet` вместо
`bench-samples`. Порог для этой серии принят равным 90% свободного CPU перед
каждым запуском. Если наблюдений меньше 21 или порог нарушен хотя бы раз,
команда сохраняет вывод всей серии и завершается ошибкой. Для сравнения
двух версий нужны одинаковая машина и настройки, чередование порядка
и сверка суммы 1250050000. Одиночный максимум не характеризует серию.

[Все 21 наблюдение от 22 декабря](audit/rush/arm64-bench-samples.csv)
на M4 Max, 16 ядер. SHA-256 файла bench равен
`22575a0763b6f06412e5623761f33e045bc3dbf456f32aefb57c037914dc9a42`.
Свободно от 37,42 до 69,66% CPU, медиана 63,39%. Строгая проверка
ожидаемо отклонила серию. Медиана задержки на 100 000 сообщений равна
0,890459 мс, p95 по ближайшему рангу равен 1,210625 мс, максимум равен
18,339208 мс. Медиана пропускной способности составила 112,30 млн сообщений
в секунду. Разброс не позволяет приписать разницу старых одиночных замеров
0,74 и 3,79 млн сообщений в секунду изменению кода.
