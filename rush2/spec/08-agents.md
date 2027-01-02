# 8. Diagnostics and agents

## 8.1 Diagnostics

A diagnostic is data: `code`, `at` (file:line:col and the name of the definition), `msg`, `want`, `got`, `why` (chain of facts with places), `near` (real signatures), `fix` (edits; `safe` or not), `more` (hidden follow-on errors).
`rush://diag/{code}` explains the codes that are met most, with examples; a table of all codes, made from the sources of the compiler, is `[2]`. Families: `E01` syntax, `E02` names, `E03` types, `E04` places and resources, `E05` effects, `E06` contracts, `E07` parallel and GPU, `E08` packages, `E09` not finished yet or a mistake of the compiler; notes `N1` copies, `N2` allocation, `N3` kept checks, `N4` style, `N5` foreign spelling, `N6` probably meant otherwise.

1. The parser recovers at statements and declarations; one run reports all independent errors, root causes first, at most ten; safe repairs stand apart and do not count.
2. **A diagnostic with exactly one safe repair does not stop anything**: `run`, `test` and `check` apply it in memory, go on, and list it under `fixed`; `edit` and `fmt` write it. A repair is safe when (a) the text as written has no meaning in Rush, so no valid program ever changes;
   (b) for every input for which the program would neither fail nor lose data in the language the form comes from, the new text gives the same value or stops, never another value; (c) the result passes the check, and no other repair does (`let` to `mut` for a variable that is changed, `n` to `n != 0` for an integer as a condition, missing `mut` at a call for a parameter whose type owns memory, `.len` for `.len()`, foreign spelling, a wrong module prefix of a unique name, `f32(x)` around an `f64` where an `f32` is wanted, `.collect()` for a chain used by position,
   `?` after a value that cannot fail; a missing `?` cannot be safe, nor a change of the variable of a `for`, nor a second name for an index that is visible, 6.4). A repair after which the program has an effect more, or uses a package that it did not use, is never safe. The repairs are applied to the text and the check is repeated until none is left.
   When two readings are possible nothing runs, and the answer has one finished repair for each. **Every repair that is shown has been tried** on a copy, in `edit` as well; `then` says what is left (`no error is left`, or the next error). One that leads to an error at its own place is not shown, nor one for whose trial there was no time (the first eight, half a second, for `edit` one and a half). A repair is taken by its number (`fix: ["F1"]` with the `cell` of the answer), the text is not sent again.
   **A repair never changes silently what is meant.** A list, a run of bytes, a structure or an enum is never offered as `f"{x}"` where a text is wanted: that passes the check and means something else. Offered are for bytes `str.from_utf8(x)?`, for the body of a request or an answer `r.text()?`, for an enum the type of the parameter (`method: http.Method`), for a structure its parts with the wanted type.
   A repair never leaves out a value that the author wrote when another place fits it. Of too many arguments the one that fits no parameter goes. For a part that does not exist the free parts with the type of the value are offered, the text without it only when there is none. Arguments that fit no parameter but exactly one function that gives the wanted type are wrapped in its call: `s.add_light(Light.point(Vec3(3, 5, 4), power: 800))`.
3. An unknown name answers with the nearest real signatures by kind, scope, type and spelling, and with the tables of foreign names (`api/aliases.txt`; `unwrap_or`, `np.dot`).
4. Any prefix of a correct program is accepted by `check(open: true)`.
5. Every message has the shape: what is wrong; what was expected and why; the text to write.
   Notes `N6` for texts that run and are seldom meant: bytes in an f-string ("`{r.body}` prints the numbers of the bytes; as text `{r.text()?}`", for other bytes `str.from_utf8(x)?` and `x.to_hex()`); `.status` of an answer when no request of the program has `check: false`, once per program ("this status is always below 400; `check: false` gives the others too");
   `spawn http.serve(…)` ("`main` waits for this task until an interrupt, and the first request may come before the address is open: `let server = http.start(…)?`"); a statement with `last_insert_rowid()` ("another task may insert in between: `insert … returning id`").
6. Control characters and characters that change the direction of text are shown as `\u{…}` in answers, messages and questions.

## 8.2 The server

`rush mcp` speaks MCP over stdio, revisions 2026-07-28 and 2025-11-25. Five tools are always loaded, everything else is a typed function callable from `run`.

**Processes.** The server speaks MCP, holds rights and credentials, opens files, connections, programs and other servers, and asks the user. It contains no compiler and runs no code of a project. Parsing, checking, constants, proofs and cells run in child processes that the operating system has locked
without any right and that inherit only their own pipes. The server believes nothing a child says: the effects a child reports only decide what is asked; each opening is checked against what the user granted; the text of questions and the list `did` are made from the server's own records;
an answer is read, with a limit on size and depth, into the fields of the tool and written again. So `check`, `search` and `prove` can be announced as read-only.

| tool | arguments | answer |
| --- | --- | --- |
| `search` | `query`, `scope?`, `detail?` (`sig doc body refs`), `limit?` | hits with signature, effects and a line of documentation, chapters about words of the language with an example; source as an embedded resource |
| `run` | `code`, or `cell` and `fix`; `session?`, `allow?`, `input?`, `wait_ms?`, `stop?` | `status` (`ok rejected failed trap denied timeout running`; `failed`: it ran, a test that it declares failed), `value`, `type`, `out`, `diags`, `fixed`, `cost`, `session`, `cell`, pictures |
| `check` | `code?`, `target?`, `tries?`, `open?` | diagnostics, typed holes, matching locals and results of candidate checks |
| `edit` | `edits` (`replace NAME`, `insert after NAME`, `delete NAME`, `within NAME` with `old` and `text`, `keep NAME` = a definition of the session moves into the project), `rev?`, `test?` | new revision, changed contracts, what became more expensive (`costs`: kept checks, places that take memory, loops without vectors, for functions without type parameters), diagnostics, affected tests. Changes only `*.rush` files inside the project; packages change through `dev.deps` |
| `test` | `only?`, `cases?`, `seed?` | passed, failed with both sides, counterexamples as code |

`prove` is the sixth, loaded on demand. `rush mcp NAME --json` calls a tool with the same types from the command line.

**Drafts.** A checked expression such as `?total` produces E0350. In `holes` the `id` includes the question mark, `at` is the source location, and `want` is the expected type. `scope` lists up to twelve visible locals with types. `fits` lists up to four initialized locals compatible with the expected type. A matching name comes first. The author still chooses the expression.

For `tries`, each of up to sixteen replacements is checked independently. A single hole in `code` is the implicit target. With several holes, give them distinct names and set `target` to one exact name such as `?total`. Other holes still count as errors. Text in strings and comments is left untouched. With no hole or target, each candidate is a complete draft. Inspect `tries[i].ok` and `tries[i].first`. The overall `ok` means at least one candidate passed and `errors` counts unsuccessful candidates.

`run` compiles a cell as a function over the session: top-level `let`, `fn`, `struct` stay for the next cell; the value of the last expression is the answer. Order: parse with repairs, check, compute effects, compare with the rights (ask once),
compile in memory, run in a locked child process with limits on time, memory and output, answer.

- For the memory rules a cell is a function: the variables of the session that it uses are its `mut` parameters, the new ones are the fields of its result.
- A cell is a transaction for the values of the session: after a trap, a time-out or a kill they are as before. What was done outside is not undone; `did` lists it (files written, hosts, tools called, also for successful cells). When the process of a session is lost, `session: "lost"` with the source of its cells.
- The locked process of a cell does not reach the GPU: `par(gpu)` runs on the cores there, with the same result, and `gpu.is_available()` is false. `rush run` uses the GPU. A process of its own for kernels of cells is `[2]`.
- A type is its definition, not its name. When a cell declares a type of the session in another form, variables with values of the old form, or of types that have it as a part, are gone, and the answer says so; the functions of the session are checked with the new form. The same text again changes nothing. Code and constants of a cell stay as long as the session.
- **Rights.** `allow` in `run` is a request like `uses`; it grants nothing. All missing rights of a cell are asked for in one question before the run. The question belongs to the text of the cell after repairs; another text is another question. It names every place, and what the session has read so far
  ("It can send what it has read to these places"). When a path, host or port is only known at run time, the cell has to name it in its first line, otherwise it is rejected (`E0501`) with the line to write. Not for reading: every cell has `fs.read:./`, and what lies elsewhere is `Err(Denied)`, whose text has the line with this place.
  The line to write is one repair for the whole cell, complete and ready to be taken: what the line says already and every computed place, each as far as the text shows it (constants, also behind a `let`, an f-string up to its first computed part, the defaults of a structure for `cli.parse`), in the forms of 5.1: `f"{root}/a.txt"` with `let root = "sample"` gives `uses fs.write("sample/")`.
  Behind a signature, where `uses` is a bound, it has the places that the text names as well. Where the text shows nothing of a place, a hole stands in the line (`net(?host)`) with the expression beside it. The server never asks for a right without an argument, and no repair contains one.
  A client that cannot ask, or a user who does not answer: `status: "denied"`, `needs: ["net:api.github.com"]` and the line `rush allow net:api.github.com` for a terminal. At most one question before the run and three during it.
- Rights belong to the running cell. What was opened with a right given once ends with the cell: the server shuts its connections down, the runtime closes its files, later use gives `Err(Closed)`. A function value runs with the rights of the cell that calls it.
- **Roles.** The person who starts the server chooses: `rush mcp` (all of the above), `--role read` (no `edit`, no outer right except `fs.read:./`), `--role prove` (`edit` changes only bodies, lemmas and clauses of loops: signatures, contracts and tests stay as they are, so a proof cannot be reached by weakening what is to be proved).
- `[2]` `cost.nan` says that an operation of the cell made a NaN (0/0, inf - inf). It is read from the flag of the processor and costs nothing.
- Every part of an answer has a limit: `out` 4,000 characters (1 MiB is read, the rest is counted and dropped, the cell goes on), `value` 8,000, a quoted value inside of a message 200, ten messages.

Functions of the toolchain (`dev.*`): `search docs refs outline`, `check edit rename fmt undo diff`, `test prove`, `bench race why allocs`, `recap misses`, `jobs job job_stop rights session.undo`, `mcp.servers mcp.tools mcp.drift`.
`[2]`: `def type_of complete explain`, `fill fix`, `cover fuzz refute mutate`, `asm profile sizes`, `gpus kernel show compare describe`, `project new build deps`.

`dev.race(f, g, input)` compares results and speed of two functions. `dev.bench` measures each `bench` of the session and the project, or the work in `code`: time, instructions, cycles, memory, and the change since the last time while the server runs. `dev.why(f)` says where the time goes when a bench uses `f`,
what each loop became and what limits it, with an edit where the text of the loop shows that it fits, which checks stayed and where memory is taken. `dev.recap()` gives a model that lost its memory the last cells of the session, changed files, the message of the last rejected cell and the last question in 400 tokens,
`dev.misses()` lists names that were tried and did not exist since the server started.

Functions of `dev` have effects like all others: `edit rename undo fmt` the right `edit`, the rest none (`[2]`: `fix fill` the right `edit`, `deps` the right `deps`, `build` and `new` the right `fs.write` for their target).

A cell that asks for a file it may not write is told that a picture or a text can come back as its value.

Other MCP servers are modules: `mcp.github.list_issues(owner: "acme")?` with parameter and result types made from their schemas. Only `connect` and `serve` cannot be names of servers; what concerns the servers themselves stands in `dev.mcp`. The file of the user (5.1) configures them; credentials stay outside of the sandbox. The right is the tool: `mcp:github.create_issue`. What a server says about its own tools
(read-only, harmless) can add a question and never remove one. The user's file pins the list of tools by its hash; when a name, a schema or a description changes, the module stops with the difference until the user accepts it. Tools under `ask` show their real arguments at every call.
Modules for servers are built as a tree, never as source text. An imported server cannot ask the user or the model. Text from outside that the program did not return itself (descriptions, documentation of packages, error texts) stands in the field `quote` with `from`, at most 200 characters.
`[2]` `@tool fn name(…)` makes a function a tool; `rush mcp serve file.rush` is then a complete server. `[2]` Servers with an address (`url`) instead of a command.

The server is a part of the program `rush`; what it reads stands inside. `rush mcp install` prints how a host starts it and writes nothing. It runs on macOS on Apple silicon.

## 8.3 What the model reads

Two pages. **`rush://card`** (`spec/card.md`, about 2,500 tokens) is the language: what every program needs, and one line for each large part of the library. Hosts cut the instructions of a server and the description of a tool at 4,096 characters, so the card reaches a model in two halves of at most 4,096 characters each, whether it asks or not: the first in the instructions, the second in the description of `run`;
the table of foreign forms, the tests and the contracts stand at `check` and `test`. `agent/instructions.txt` and `agent/tools.json` say which paragraph goes where, so a paragraph keeps its name. **`rush://card/library`** (`spec/card-library.md`) is for programs with 3D, language models, HTTP, SQL, a command line or tensors: five to ten lines of code for each, to be read when the program needs it. The card names it, and the answer to the first cell that fails in one of these modules carries its part.

`rush://card/from/{language}`: habits that fail; `rush://std/{module}`: signatures with a line of documentation; `rush://diag/{code}`; `rush://grammar`; `rush://project`.
Every example in them is compiled and run by the test suite of the compiler.
