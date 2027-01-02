# 5. Effects, permissions, concurrency

## 5.1 Effects and rights

An **effect** is something a function does outside of its values. The compiler infers it: a function has an effect when its text names a function that has it, in a call, as a value, in a closure, or as a method of a type that it turns into `dyn`. Calling a function value adds nothing: whoever made the value has the effect. Only opening has an outer effect; reading, writing and closing a `File`, `Socket` or `Child` that is open has none.

**Inner effects** are `term time entropy gpu shared waits` (`term`: `print`, `eprint` and the terminal; `entropy`: random numbers from the system, `Rng(seed: 1)` has no effect; `shared`: touches a `Mutex`, `Atomic`, `Channel` or `Once`; `waits`: may wait for another task: `lock send recv join select`). Nobody is asked for them. A function that has one cannot be used in a constant or in a contract.

**Outer effects are rights.** Source writes them like a call, the command line, files and questions with a colon:

| in source | as text | allows |
| --- | --- | --- |
| `fs.read("data/")` | `fs.read:data/` | open files for reading, list folders |
| `fs.write("out/")` | `fs.write:out/` | create, change, rename, remove; the folders on the way to it that are missing are made |
| `net("api.github.com")`, `net("db.local", 5432)` | `net:api.github.com`, `net:db.local:5432` | connect to this host; port 443 when none is given |
| `listen(8080)`, `listen("0.0.0.0", 8080)` | `listen:8080`, `listen:0.0.0.0:8080` | accept connections; without an address only from this machine |
| `proc("git")` | `proc:git` | start this program, which then can do everything the user can do |
| `env("HOME")` | `env:HOME` | read this variable |
| `mcp.github.list_issues` | `mcp:github.list_issues` | call this tool of an imported server |
| `edit` | `edit` | change `*.rush` files (and `*.r` in a project with `main.r`) of the project through `dev` |
| `deps` | `deps` | add, update, remove a package |

- A **path** is relative to the project, absolute, or begins with `~/`. With `/` at the end it means the folder and everything below, otherwise one file. No `..`, no patterns.
- A **host** is a complete name in small ASCII letters, `*.name` for all names below it, `localhost`, or an address.
- A **program** is a name, which the server looks up when it asks, or an absolute path. The question shows the absolute path.
- Without an argument (`net`, `fs.read`) a right covers everything of its kind. Only a person can give it, on the command line.

**Behind a signature** `uses fs.read("data/"), net("api.github.com")` is an upper bound for the function and everything it calls. **As the first line** of a file or cell it is a request: it names places that the compiler cannot see, because they are computed. They are added to the places that it sees and to what needs no question. It grants nothing:
the question before the run shows all places, those of the line and those of the text, and the door compares every opening with what the person has granted. A right without an argument in the line is an error with the places that the text shows as repair. In a package the line adds to the effects that `rush.lock` lists and a person has accepted. Whoever wants a bound for a whole program writes it behind `fn main()`.
`uses none` forbids every outer effect in both places. What the compiler can see, it checks while compiling. A path or host that is computed is compared with the bound when it is opened; this holds for everything that is opened before the function returns, tasks included. So `@tool fn read_file(path: str) -> String ! Error uses fs.read("docs/")` is safe for every path a model invents.

**Who has what:**

| | without a question | on request | never |
| --- | --- | --- | --- |
| constants, `check`, `search`, `prove` | nothing, also no inner effect | | everything |
| cell (`run`) | inner effects, `fs.read:./`, the private folder `fs.temp_dir()` (1 GB) | every right, one question before the run | native code, rights without an argument |
| tests, benches, fuzzing, examples in comments | the same as a cell | nothing; a test that needs more is skipped (7.3) | |
| `rush run`, `rush mcp serve` | the same as a cell | in a terminal: the list of what is missing is shown and asked once for the project. Without a terminal: `--allow fs.write:out/ …`; `--only-allow` gives what it names and nothing else, not even `fs.read:./`; the error message contains the line | |
| a package | the effects that `rush.lock` lists for it | a person accepts more, by name and hash: `rush deps accept NAME` | |
| an executable from `rush build` | everything its user can do. It is not a sandbox; `rush rights FILE` prints what the compiler found | | |

A cell starts with an empty environment and without standard input.

**The door.** A right is checked where something is opened, every time, also when the compiler found nothing wrong. For cells and tests the server does it, for a program that a person started its library; both use the same function.

1. A path is opened below the folder of the right in one call that refuses `..` and links that leave the folder (`O_RESOLVE_BENEATH` on macOS, `openat2` with `RESOLVE_BENEATH` on Linux) and does not wait (`O_NONBLOCK`). Missing folders on the way to a file that is written are made one by one in the same way, only where the right for the file allows the whole path, never through a link. Only regular files and folders are accepted. The next two rules look at the path that the system reports for what was opened, or for the folder of a new file, so spelling, links and letter case do not matter.
2. **Dot rule.** A name that begins with a dot is covered only by a right that writes this name: `fs.read:./` does not cover `.env` or `.git/config`, `fs.read:.github/` covers `.github/`.
3. No right covers `~/.config/rush`, the home folder or a folder above it, `~/Library`, sockets, pipes and devices. `fs.write` names a folder below the project or one file, never the project folder itself, and never covers `*.rush`, `rush.toml`, `rush.lock`.
4. A host name is looked up only after its right was found. All its addresses must be public, unless the right names `localhost` or the address itself, and the server connects to the address it has looked at. A redirect is a new opening.
5. `https` and `net.connect(host, port, tls: true)`: for a cell the server makes the connection with the library of the system and passes the plain stream on, for a program the library does. Nothing falls back to an open connection by itself: port 80 has to be written.
6. The child gets descriptors of regular files and connected sockets, never of folders. A window is opened only by the task that runs `main` of a program that a person started; in a cell `window.open` is `Err(Denied)`.

Allocation and traps are not effects but promises (`noalloc`, `notrap`).

**Native code.** What the compiler believes without checking is native code: `@trusted`, `extern fn`, `Ptr`, `mem`, `@lang`, `@reads`, `@writes`, `@keeps`. It is allowed in the library and in packages that the user has accepted as native, by name and hash, in a terminal.
Anywhere else it is error `E0801`, also in cells and tests. `rush audit` lists all of it. The library is the folder that belongs to the program `rush`; a folder `std` in a project is an ordinary folder.

**Files of a project ask, only the file of the user grants.** `rush.toml` names the effects a project needs and the servers and tools it would like to use (`[mcp] github = ["list_issues"]`). Commands, addresses, credentials, allowed tools and all rights are in `~/.config/rush/rights.toml`.
Only a person in a terminal changes that file (`rush allow …`, `rush mcp add …`, `rush deps accept …`); no right covers it.

## 5.2 Parallel loops

`par for x in seq { … }` runs rounds on several cores and has the result of the loop without `par`, to the last bit. The body may

- read everything outside that nobody changes during the loop,
- change its own variables,
- write to elements that belong to its round: `out[i] = …`, `img[y, x] = …` (compared index by index), `out[i * w + j]` for `j in 0..w`, a run from `chunks`; disjointness is proved or hoisted (4.3), otherwise error `E0701` with the two rounds that could meet,
- add up in an outer variable: the accumulators of 6.1 (`+= -=`, `*=` for floats, `&= |= ^=`, `best = best.max(x)`, `if x > best { best = x; at = i }`), which mean the same in every loop. Ten heavy rounds use ten cores,
- count into an outer run of integers, `h[e] += v`, when the loop uses `h` in no other way,
- `push` to an outer list: the pieces are joined in the order of the rounds,
- have effects: read files, print. What rounds print comes in the order of the rounds; when one fails, the text of the rounds before it and its own appears. Other effects have no order among rounds that run at the same time. Not in `par(gpu)`.

`break`, `return` and `?` cannot leave a `par for` (`E0702`; repair: collect results and look at them behind the loop). If rounds fail, the one with the smallest number is reported. What a round reads from an `Atomic` may depend on the order of the rounds; note N3 says so.

`par(grain: 64, threads: 8) for`. Loops with little work run on the calling thread. `par(gpu) for`: section 6.

## 5.3 Tasks

```rush
let a = spawn load(p1)          // Task<T>; runs on the pool
let b = spawn load(p2)
let both = (a.join()?, b.join()?)

mut tasks = List<Task<int>>()
for f in files { tasks.push(spawn count(f)) }
for t in tasks { total += t.join() }        // each round takes one task
```

A task ends before the function that started it returns, or with the resource that holds it (`HttpServer`, 9.3); `scope { … }` is a shorter frame for the same rule. `a.join()` takes the task and moves its value out (a second use is `E0402`), `a.is_finished()`, `a.cancel()`; `task.join(|| f(x), || g(y))` runs both and gives the pair. What a task uses from
outside is a snapshot in meaning (rule S) and shared in fact. Blocking calls tell the pool, which keeps the cores busy with other tasks.
A task that is started in a loop may outlive the round: what it uses and what was declared in the round is moved or copied into the region of the task. A `Task` that nobody keeps is not awaited: its memory is given back when it ends, and a failure in it ends the scope at its next `spawn`, `join` or end.
So `loop { let s = l.accept()?; spawn serve(s, conf) }` runs for months.

`scope(timeout: Duration.from_secs(5)) { … }` cancels what is still running: blocking calls of cancelled tasks return `Err(Cancelled)`.

`Channel<T>(capacity)` supports `send(x)`, `try_send(x) -> bool`, `recv() -> T?`, `close()` and `for x in ch`. Sending waits for room, or for a receiver when capacity is zero. Sending on a closed channel ends the task (kind 8).

`select { x = a.recv() => …, y = b.recv() => …, timeout(d) => … }` visits the receive arms in source order. It takes one result from the first ready channel. A closed empty channel is ready and yields `None`. The arms may receive different types. Their results must agree. The optional timeout uses one deadline for the entire wait. A zero timeout still tries ready channels. Cancellation and completion unregister the pending receives.

`Mutex(value).lock(|mut v| …)`; `m.lock(|v| …)` without `mut` only reads, several tasks may do so at the same time, and a change waits for them. **Locks cannot wait for each other:** the closure of `lock` may not have the effect `waits` (`E0703`; repairs: take the value out first, or `sync.lock_both(a, b, |mut x, mut y| …)`, which takes two in a fixed order).
`Atomic(0)`: `load store swap fetch_add fetch_sub fetch_max fetch_min compare_exchange(old, new) -> bool`; all operations on all atomics have one order that every task sees. `sync.spin_loop()` and `task.yield_now()` are for loops that wait. `Once(|| …)`.
A program in which every task waits (for channels or tasks) ends with a report of who waits for what.

`static` allows only these shared kinds; all other state is passed as values. The value of a `static` is made while compiling, like that of a `const`. Every shared value has a region of its own (3.3); a value sent through a `Channel` is copied or moved into it.
