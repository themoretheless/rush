# 9. Library

Every type, function, parameter, default and result stands in `api/*.rush`; these files are the contract between those who write the library and those who use it. `tests/api.sh` compares them with each other, with the layers of 9.2 and with the programs in `tests/programs`.
This chapter says what a declaration cannot say. `[2]` and `[3]` mark later stages, no mark is the first implementation.

## 9.1 Rules

1. **Names are those that people write without looking.** All functions were described without their names to six readers, and the most frequent answer became the name. The other answers are `@alias("paste", "overlay")` at the declaration (`api/aliases.txt`), also at a part of a structure and at a parameter (`Material(base: …)` for `color`, `Light.sun(direction: …)` for `dir`): a lookup that fails tries them, rewrites the text and says so;
   `search` finds them too. Several functions may share one (`fs.write`), then the one is meant that accepts the number, the names and the known types of the arguments; when that are two, the message shows both. A name that means something else in the language it comes from gets a message and is never rewritten.
2. **One pattern for one idea.** `T(a: 1)` makes a structure from its parts; `T.new(…)`, `T.from(x)`, `T.from_NAME(x)`, `T.parse(text)` make it from something else. `x.to_NAME()` computes another form, `x.as_NAME()` reads a value as what it is (`j.as_int() -> int?`). A format is a module with its own name:
   `json.parse(text)` and `json.stringify(x)` for text (`json csv toml yaml`), `png.decode(bytes)` and `png.encode(img)` for bytes, `gzip.compress` and `gzip.decompress`. `x[i]` must exist, `x.get(i)` gives an option.
   A method without `mut self` gives a new value, one with `mut self` changes its receiver: `m.translate(v)`, `xs.push(x)`. A new value that nobody uses is an error (1.3), so the two cannot be mixed up. Where both exist the new value has the participle: `xs.sort()`, `xs.sorted()`.
3. Options are named parameters with safe defaults, never flags in an integer.
4. Only `fs net proc env term window mcp sql http` open something or have an outer effect; everything else works on values and bytes, so it runs at compile time, in tests, in fuzzing and in cells without a grant. Files are the business of `fs`: `fs.write_bytes("a.png", png.encode(img))?`.
5. A function on a hot path takes the place for its result (`mut out`) or a `Writer`, has `noalloc` in its signature and keeps it. Parsers return views of their input.
6. Every public function has a one-line description, one example that is a test, and its complexity where it is not obvious. Search, documentation, completion and the server use this record.
7. Every kernel has a scalar version in Rush that defines the result; faster ones are compared with it bit by bit.
   `range(from, to)` of a `SortedMap` or `SortedSet` leaves out `to`, like `from..to`; `x.lerp(o, t)` is `x + (o - x) * t`; an enum has `Default` only with an `impl`.
8. Untrusted input (files, network, models) never ends a task: it gives `Err`. Every public function of the layers 1 to 3 that reads bytes or text from outside gives `! Error` and is `notrap`: proved, or its failures are caught with `attempt` and become an `Err`. A function without an `Err` (writers, searches) need not promise it; where it does, the promise is proved. `notrap` in the library is checked with the library itself (tests/std.sh), so a program can rely on it. A size from the input is compared with what is left (`n <= left`), never added first, before memory is taken.
   Time and memory are proportional to the input. Limits are parameters with these names and defaults: `depth: 128` for nested input, `max: 256 * MIB` for an unpacked result or a body. `regex` works without backtracking. A file name inside of a file is data and is never opened.
9. The memory safety of the library never depends on laws of functions it is given (`Eq`, `Hash`, `Ord`, comparisons, `Seq.len`). Wrong ones give a wrong order or a lost key, nothing worse.
10. **One error type**: `Error { text, kind, cause }` and the place where it was made. `kind` is `NotFound Denied Exists Timeout Cancelled Closed Format TooBig Unsupported Status(int) Trap Other`: `match fs.read_text(p) { Err(e) if e.kind == NotFound => …, … }`. `fs.read_text(p).context(f"config {p}")?` puts a text in front.
11. The name of a type exists once in the whole library, so a type never needs its module. Functions are written with their module, except these, which are known everywhere: `print eprint panic todo unreachable exit min max swap size_of align_of fields_of variants_of embed embed_text fma softmax radians re tool`; the constants `PI TAU E KIB MIB GIB MM CM` as well.
    A declaration of its own module wins over them; one of another module of the program needs its module's name (7.2).

## 9.2 Layers and modules

A module uses lower layers, and modules that stand before it in its own row; so there are no cycles.

| layer | modules |
| --- | --- |
| 0, language | `core`: numbers, `simd`, text, options, results, `Error`, sequences, `List Map Set SortedMap SortedSet Deque MinHeap MaxHeap Pool`, `Task Channel Mutex Atomic Once`, `Duration`, `Template`, `print` |
| 1, bytes and text | `hex base64 checksum bytes path url` |
| 2, data, no effects | `math rand stats regex civil diff tensor fft interp integrate optim nn geom geo bvh sdf color image scene` |
| 3, formats, no effects | `json png jpeg qoi stl obj ply glb csv toml yaml cbor gzip zlib zstd html crypto weights gguf safetensors tools token jsonrpc http.wire` |
| 4, system | `sync task window time gpu fs term env cli proc entropy log net` |
| 5, domains | `render inspect phys http sql llm eval mcp dev` |

Packages outside of the library: `mail sentry gost hub`. Planned for stage 2 without a declaration yet: `decimal bigint BitSet Lru xml zip tar`, `fs.watch`, UDP and local sockets, metrics; stage 3: an own TLS, exact booleans of meshes, animation.
Every function `f(x)` of `math` is also the method `x.f()`.

## 9.3 Behaviour

**Containers.** `Map` and `Set` keep the order of insertion. The hash has a random key, drawn when a table gets its first entry; an insertion that looks at more than 32 groups (by chance up to 14 when a quarter of a million entries are in) builds the table again with SipHash-1-3 and a new key. Nothing of this can be seen. Keys compare floats by their bits. `m[k]` must exist, `m[k] = v` inserts, `m.entry(k, 0) += 1` counts.
Layout: entries of up to 32 bytes stand in the slots of the table (groups of 16 tags); a second array holds the slot of each insertion, and every slot knows its place in it; a removed entry leaves a hole there, which is closed when half of the array is holes. So a hit is one dependent load, and walking follows the order of insertion.
`Heap<(P, V)>()` constructs a queue of priority and value pairs. It is written `MaxHeap<(P, V)>()` in canonical form and the greatest pair comes first, comparing priority first and value on ties. Other unbound uses of `Heap` and `PriorityQueue` show both `MinHeap` and `MaxHeap`. On a `Deque` `push` is repaired to `push_back`, `pop` shows both ends.

**Templates.** Where a `Template` is wanted, an f-string is not put together: the function gets the pieces of text, the source of each value as its name, and the values. `log.info(f"started on {port}")` writes the text and the field `port`, and a call below the level (`log.debug`) computes no value; `db.query<Note>(f"select … where id = {id}")` binds the value; `html.format(f"<p>{name}</p>")` escapes it.
A constant text is accepted, a `str` that is computed is an error: written in place, so that no text of a user becomes SQL. The text of a template is known while compiling, so its statement is prepared once.

**JSON**, and with the same rules `toml yaml cbor`, rows of `csv` and `sql`, the schema of a tool, the answers of a model:

| type | JSON |
| --- | --- |
| structure | object with the fields in order; a missing `T?` is `None`, a missing field with a default gets it, any other missing field is an `Err`; `None` is not written |
| enum without parts, with parts | `"Low"`; `{"Circle": {"r": 1.5}}`, parts without names as an array; with `@tag("type")` on the enum `{"type": "Circle", "r": 1.5}` |
| tuple, `Map<str, V>`, other maps | array, object, array of pairs |
| `[u8]`, `DateTime`, NaN and infinity | base64 text, RFC 3339 text, `null` |
| `Duration` | seconds with all digits that are needed: `"1.5s"`; other units are read too |
| `Tensor<T, s>` | arrays in arrays, the rows; reading checks that all rows are equally long and that the shape fits |

`@name("$schema")` in front of a field or variant gives another name, `@names(camel)` in front of a type all of them (`camel snake kebab upper`). An unknown name is ignored unless `strict: true`, a name twice is always an `Err`. `stringify` writes no blanks unless `indent` is given, a float with its point (`1.0`), control characters as `\u001f` in small letters. A whole number like `1.0` is accepted where an integer is wanted, `null` never where a float is.
Errors name the path: `items[3].price: expected a number, got "x"`.
`json.parse(text)?` without a type gives a `Json`, which keeps all digits of numbers. `j["a"][0]` of a `Json` never fails: what is missing is `null`; `j.get("a")` tells the difference. Where a `Json` is wanted, a number, text, `bool`, `None`, list, map or structure becomes one, and `{"model": name, "stream": true}` is written as it is (1.2).

**Command line.** `cli.parse<Args>()` reads the arguments into a structure: a field without default is a position; one with a default or `T?` is `--name` (`_` becomes `-`), `bool` a switch, `List<str>` takes the rest, an enum is a subcommand, `///` above a field is its help text. `--name=value`, `--name value`, `--` as usual; `-n` when only one field begins with n.
Wrong arguments print the usage on standard error and end with status 2, `--help` prints it and ends with 0. `cli.parse_from<Args>(["--max", "5"])` gives an `Err` instead, for tests. `fn main() -> int ! Error` gives the status; an `Err` that leaves `main` is printed and gives 1.

**Files.** `write_text` and `write_bytes` replace the file as a whole or not at all (written beside it, renamed); folders of the path that are missing are made, and the right for the file covers them. `read_dir` and `walk` give sorted lists. Where a text is wanted, an `Entry` is repaired to `e.path`. `mmap` maps a private clone of the file, so the run never changes; where the file system cannot clone, the file is read, with a note. `read_text` of bytes that are no UTF-8 is an `Err(kind: Format)`.
A `File` is a `Writer` with a buffer: the first error is kept, `f.close()?` gives it, and a file that is dropped with one ends the task.

**Programs.** `proc.run` takes a list of arguments, never a line for a shell. `check: true` makes a status other than 0 an `Err(kind: Status(n))` with the end of standard error in its text.

**Network.** `net.connect(host, port, tls: true)`: in a cell the server makes the connection (5.1), in a program the library does, both with the library of the system. `http.get` and its relatives follow up to 5 redirects of the same scheme, each a new opening for the rights; a status from 400 on is an `Err(kind: Status(n))` unless `check: false`; its text has method, address, status and the first 200 characters of the answer, and ends with "`check: false` gives this answer as a value". `Method` prints as the word of the protocol: `f"{req.method}"` is `GET`.
When a function expects a `str`, a `http.Method` argument is repaired to `method.as_str()`, the exact word sent over HTTP.
Request and response bodies are bytes. Use `r.text()?` for text or `r.json<T>()?` for JSON.
The repair for `json.parse<T>(r.body)` is `json.parse_bytes<T>(r.body)`, with the same options and result type.
When a private function in the same file takes a body as `str` and uses that parameter only once, as the text of `json.parse<T>`, the repair changes the parameter to `[u8]` and the call to `json.parse_bytes<T>`.
The parser checks UTF-8 before reading JSON and returns either failure through the original result. Other uses of the parameter still require an explicit conversion.

For a local integration test, native in-process `rush run` on ARM64 accepts a sequence of
`--expect-http 'GET http://127.0.0.1:8080/path 404'` arguments. Each actual client response must match
the next method, literal loopback URL including query, and status in order. Include successes and redirects.
Each exact match returns the real response to the caller, including a specified error response. A mismatch,
extra or missing response fails the run even if the caller catches the error or exits early with status 0.
This option grants no network or other rights. Without a transcript the usual `check` rules apply.

`http.serve(addr, |req| handle(db, req))?` calls the function for each request, in a task of its own, inside of `attempt`; the router is `match`:

```rush
match (req.method, req.path_segments()) {
    (Get, ["notes", id]) => http.json(db.query_one<Note>(f"select id, text from notes where id = {id}")?)
    (Post, ["notes"]) => { let note = req.json<Note>()?; … }
    _ => http.text("not found", status: 404)
}
```

`Err(Status(n))` answers n, every other `Err` and a trap answer 500 and are logged; an interrupt stops accepting and lets the running requests end.
`http.serve` comes back only then. `let server = http.start(addr, handle)?` serves beside the program: it comes back when the address is open, `server.url()` has the port (also the one that the system chose for port 0), `server.stop()` or the end of the variable takes no new requests and waits for the running ones. Its tasks belong to the value and not to the function `start`; what the function uses has to live as long as the server,
so a server that uses a `Db` of the function around it cannot leave this function. `let s = http.serve(…)?` with a later use of `s` is repaired to `http.start`.
For an untyped immutable `let s = spawn http.serve(…)` whose binding is never read, in a function returning
`! Error`, the repair is `let s = http.start(…)?`. The listener is ready before the next statement and its lifetime follows the scope of `s`.

**Database.** `sql` uses the SQLite of the system. A `Db` may be used by several tasks. Rows become structures by the names of the columns, a single column may become a plain value. In a cell `sql.open` works on a copy of the file, which is written back when the cell ends well; that is the transaction of 8.2.

An application error enum can designate a unit variant named `Storage` for failures of `sql.Db.query` and `sql.Db.execute` (also spelled `exec`).
For a direct call followed by `?`, an explicit `impl From<Error>` takes precedence. Otherwise, when the target error type is such an enum `E`, the repair writes `.map_err(|_| E.Storage)?`.
This passes the failure to the caller and discards its details. To preserve them, implement `From<Error>` or map the error explicitly.
Other calls, including `sql.open`, and variants with fields still require an explicit conversion.

**Logging.** One line of JSON for each call when standard error is no terminal, otherwise a readable one; fields are the names in the template (`{ms=}` prints them too). The least important kind that is written comes from `RUSH_LOG`, default `info`; a call below it does not compute its values.

**Cryptography.** All algorithms use the instructions of the processor and take the same time for all keys and data of one length. `Secret<T>` is a resource: it moves, is never copied, and is overwritten when it is closed, also after a failure. No operation is derived for it; `constant_time_eq` compares.
What is computed from the content of a `Secret` stays secret, through variables, fields and the functions that are called. A branch, `match`, `&&`, `||`, condition of a loop, index, division, count of a shift, comparison of runs, text, a check that stays
(`+` on a full `u64`: write `+%`) or a call of a function of the core whose time depends on values is an error there (`E0506`). Public are lengths, the answer of `constant_time_eq`, and what `expose()` gives: from there on the author is responsible, and a comparison, branch or index directly on it gets a note (`N616`) with the repair `constant_time_eq(a, b)`; tests get none. Native code is believed. The one exception is written down,
`@variable_time("RFC 9106 …")` at `argon2id`, and `rush check` shows it where a program uses it. The compiler never makes a branch from a `select`. Messages show `<secret>`.

**Random numbers.** `Rng(seed: 1)` gives the same numbers on every machine and has no effect; keys, tokens and seeds come from `entropy`, whose effect has the same name.

**dev, mcp**: section 8.
