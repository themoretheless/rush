# The server for agents: processes, sessions, protocol

Language side: spec/08-agents.md, rights: 05 §5.1. This is what is built. The server is a part of `rush` (`rush mcp [options]`, `mcpmain.r`); its files stand inside (`home.r`, `home_object` in tools/parts.sh), RUSH_HOME names a folder that is read instead. `tools/build_mcp.sh` makes the server alone, `tests/mcp.sh` one that also knows the attacks of tests/mcp/probe.r.

| files | |
| --- | --- |
| `json.r schema.r store.r` | values, schemas, tables and texts of the server |
| `proc.r` | processes, pipes, descriptors, limits, the lock (Seatbelt) through `host_c` |
| `rpc.r mcp.r answer.r serve.r mcpmain.r` | protocol, tools, resources, prompts, answers, main loop, command line |
| `pool.r runs.r` | processes below the server; runs, sessions, time and memory |
| `rights.r door.r help.r config.r` | comparison of rights (std/rights.rush is made from it), everything that is opened for a cell, connections and programs, the file of the user |
| `import.r gen.r` | other servers, their tools as a module |
| `files.r edit.r` | sources of the project, revisions, writing, undo |
| `dev.r` | functions `dev.*` that the server answers |
| `worker.r service.r change.r known.r` | in the worker: messages, search, drafts and edits, index of the library |
| `whole.r vars.r proofs.r warm.r measure.r` | in the worker: the compiler for cells, project and tests; variables of a session; `prove`; machine code of the library ahead; `dev.bench` and `dev.why` |
| `play.r playrun.r` | a small evaluator, only for the tests of the lock (`--play`), which try what no program can |

## 1. Processes

```
host (agent) ── stdio, JSON-RPC ── SERVER (rights of the user, compiles nothing, runs nothing)
                                      │ socket pairs
                                      └─ ZYGOTE: library read, declarations collected, library code compiled when idle
                                             ├─ BASE: locked, has read the project ─ fork: check, test, edit, prove, first cell
                                             └─ head of a session ─ fork: next cell ─ fork: next cell …
```

- **The lock** is `deny default` with more denials (process list, bootstrap ports, existence of files, …), compiled once, applied by each head before it gets anything, then tried: a file that opens or a fork that works means no lock, and then nothing runs. Forks of a locked process need a token of the server;
  the kernel tells the server of every fork, and one that nobody asked for is stopped with the process it came from. Inside of another sandbox (S39) a closed outer one counts (`isolation: "outer"`), one with holes leaves cells only the project (`"weak"`).
- **The server believes nothing.** Answers of workers are read with limits into the fields of the tool, cut, cleaned and written again. Who speaks is asked from the kernel (`LOCAL_PEERPID`). `did`, questions and `session` come from its own records. Messages of the compiler are taken only from before the program began (`starts`);
  notes come as numbers. An edit's files are fixed before a test of the project runs.
- **A cell** is a fork of the head: compile, ask for rights (before code is made), run. Success: the fork is the new head (three older ones are kept for `undo`). Trap, limit, crash: the fork ends, the head never changed.
- **Limits.** Cell with the programs it starts: 2 GB (`--memory`), 600 s (`--time`), 4 GB written, a quarter of it in the private folder (`--disk`), 2,000 files, 1 GB per file, 256 descriptors, 64 connections, 1 MB of output kept. Everything together: 16 GB or a quarter of the machine (`--memory-all`): only as many cells begin as fit
  with their full limit, idle sessions give way, then the largest cell. Looked at every 10 ms; the runtime of a program holds its limit by itself. 60 processes, 40 sessions with values (older ones keep their cells as text).
- **Places.** As many runs work at once as there are cores and as fit into the memory (`places`). The last place is for short work: its run ends after 20 s when others wait. A job that nobody has asked about for 60 s gives way when somebody waits. When everybody who works is at it for 10 s, who waits gets an error with the ids of the jobs.
  The compiler has 20 s of processor time for a call (`prove`: the time of the call). `stop` of `run` and `dev.job_stop` end a job. The library compiled ahead has 120 s; if that is not enough the next zygote goes without it. (`--hurry N`, for tests: these waits N times shorter)
- When the server goes, the zygote ends every process of its session.

## 2. Cells

`whole.r` compiles a cell as a file `cell` beside the project: its text, then declarations of earlier cells that it does not declare anew. Additions (`vars.r`): variables of the session that the text names are taken at its first statement (`mut xs = incell.take<List<int>>(3)`), the last expression goes through `incell.show`,
new and changeable variables are put back at the end (`incell.keep(3, xs)`), each deep copied into a region of its own (std/incell.rush, tools/cell_arm64.S). Types travel as text. Places of messages lead back through the repairs and these additions to the text of the author.
What cannot be kept (moved away, resources, closures) does not stay. `fn main()` without statements is run, a result is the value; tests of a cell run after it.

Each cell that saves values also emits complete method tables for its dynamic receivers, including inherited methods and copy routines. Later cells can use a method for the first time. A differentiable layer can be created before the first gradient request, so the compiler prepares its recording method at construction time too.

`whole.r` runs the file compiler's recording pass on private source texts. It keeps the original module selection for drafts and cells, checks the generated declarations and maps diagnostics and test entries back to the user's sources. The session retains the original declarations. [Session tests](../tests/llm_integration/test_mcp_training.py) run the public server over stdio and exercise forward evaluation, backward passes, layer replacement and rollback.

Certain repairs are applied and everything is checked again, up to 8 rounds; others get numbers `F1…`, and `cell` + `fix` replay the text with them. `then` comes from trying: at most 8 repairs, half a second.
A mistake inside of the library is one message without repairs. A cell that names no module of the project does not suffer from its mistakes.

**Library code ahead** (`warm.r`): the zygote compiles agent/cell/warm.rush when nobody has asked for 150 ms. Functions are found again by a hash of their RIR (numbers relative, data and checks by content, callees by their hashes). Found functions lose their body before the optimiser and are linked to that image. While there is none,
programs of more than 6,000 instructions are compiled at level 0.

A test that fails makes `status` `failed`; the names of the cell stay.

**The library is read once.** Each cell needs a front end without traces of the one before: `tools/front_copy.py` writes a function that copies the one of the zygote, from the declarations of its structures, at every build. A process that only holds values gives the pages of its copy back (`whole_rest`), since a session keeps four of them.

**A picture as the value**: when the type of the last expression is `Image<Rgba8>` or `Image<Color>`, `incell.show` becomes `incell.view` and the text is checked again; the PNG goes to the server as `B`.

**dev.bench**: `bench "n" { A }` is compiled as `test "bench: n" { incell.hold({ A }) }`; `rt_cell_repeat` calls it as often as fills ten milliseconds, and the least of up to 11 samples counts, minus an empty one. The counters are those of the process (`proc_pid_rusage`), for which the lock allows a process to read its own. **dev.why** compiles without running: notes of the vectoriser, checks and calls for memory that are left, each at the line of the author. When a bench names the function (or the work is given as `code`) it runs first for half a second under a timer (`rt_cell_profile`, SIGPROF) with code in which every instruction keeps its place (`Ir.dense`). Advice is printed only when the text of the loop shows that it fits.

**Repairs of an edit** are tried one by one in the files in memory (`thens_edit`); one whose first error stands at its own place is left out, the others are ordered by the number of errors that remain. What was not tried is not shown. **`costs`**: the functions of the touched files are compiled before and after the edit and their checks, calls for memory and loops without vectors compared.

## 3. Messages between server and worker

One byte for the kind, four for the length. To a worker: `H` new head, `K` fork, `F G O` a file, gone, older version, `J` request `{"op", "args", …}`, `A` answer of the door, `R` how did a child end. From a worker: `J` (`hello forked ended needs starts step done warming warm`), `Q` question to the door (docs/system.md section 4), `B` picture.
Requests and answers are the arguments and fields of the tools (agent/tools.json).

## 4. Rights

`~/.config/rush/rights.toml` (`RUSH_CONFIG` for tests), owned by the user, writable by nobody else, written by `rush allow` and `rush mcp add | accept` at a terminal. A cell reads the project; everything else is one question before the run with every place and what was read so far (no, once, for this session), at most three while it runs.
Programs and `deps` are never given for a session. What was opened once ends with the cell: files are closed by the worker (field `once`), connections are shut down by the server. Hosts are looked up after the right was found, only public addresses unless named, and the connection goes to the address that was compared; TLS is made in a process of its own by the system.
Tools of other servers: a right for each; without `allow` in the file of the user every call shows its real arguments. Their list is pinned by a hash; they cannot ask the user or the model; names that are no names in Rush are changed on the way there and back.

## 5. Protocol

Revisions 2026-07-28 and 2025-11-25. Not built: the extensions for tasks, skills and events, servers of other tools with an address (`url`), `rush mcp serve FILE`, kernels of cells on the GPU. The card stands in the instructions and in the descriptions of the tools, each below 4,096 characters.

Tests: `tests/mcp.sh [NAME…]`; what each group does stands at its head.
