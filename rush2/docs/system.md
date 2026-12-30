# The system layer

Contract between the library (`std/sys.rush` and the modules above it), the assembly below it, the driver that starts programs, and the server.
Code: `runtime/arm64/sys.S` (descriptors, names, maps, terminal, facts), `sysnet.S` (waiting, queues, sockets, lookup), `sysproc.S` (programs), `door.S` (rights, paths, places, channel), `tls.S` (https), `head.S` (heads of HTTP).
Tests from C: `tests/sys/harness.c`, `head.c`, `tls.c`; programs: `tests/sys/run`, on the reference model and through the compiler (`programs.py`).

## 1. Rules of the calls

- C convention, integers and addresses only. Result: zero or positive, or minus the number of an error: `errno` of the system, from 1000 on our own (`ERR_*` in `sys.inc`).
- A text is an address and a number of bytes. A zero byte inside is `EINVAL`, too long is `ENAMETOOLONG`. Nothing is allocated for the caller; results go to memory he gives, with its size; `ERANGE` when it is too small.
- A call that a signal interrupts is made again. Writing calls write everything or fail. Descriptors are never 0, 1 or 2 and are not inherited by other programs.
- A deadline is a point of the clock `rt_now`, the largest `int` = none, a point in the past = one attempt. Everything that may take long and has a deadline ends with `ECANCELED` when its task is asked to end, within about a millisecond. There is one place where a thread sleeps for a descriptor (`rt__wait_fd`); it tells the pool.
- `rt_io_*`, `rt_net_*` want descriptors that do not wait by themselves: sockets are made so, `rt_fd_adopt(fd)` prepares a pipe or a descriptor from somebody else.

## 2. Calls

| | |
| --- | --- |
| files | `rt_fd_read(fd, to, n)` `rt_fd_write(fd, from, n)` `rt_fd_read_at(…, at)` `rt_fd_write_at` `rt_fd_seek(fd, at, from)` `rt_fd_cut(fd, size)` `rt_fd_sync(fd, how)` (0 order, 1 on the disk) `rt_fd_info(fd, info)` `rt_fd_mode(fd, bits)` `rt_fd_path(fd, out, room)` `rt_fd_close(fd)` `rt_fd_is_term(fd)` `rt_fd_limit(n)` `rt_pipe(out)` |
| one name in an open folder | `rt_name_open(folder, name, n, how, bits)` `rt_name_info(…, info)` `rt_name_make(…, bits)` `rt_name_remove(…, kind)` `rt_name_rename(folder, name, n, folder, name, n, how)` `rt_name_clone(fd, folder, name, n)` `rt_link_read(…, out, room)` `rt_dir_read(fd, out, room)`. A name has no slash and is not `.` or `..`; links are never followed |
| a path below an open folder | `rt_path_open(folder, path, n, how)`: neither `..` nor a link leads out of the folder (`O_RESOLVE_BENEATH`), nothing waits for a partner, only files and folders come back, for writing only files with one name. folder = -1: a path from the root in which no part is a link |
| a path as every program opens it | `rt_any_open(path, n, how, bits)` `rt_any_info(path, n, info, follow)`, `rt_real_path(path, n, out, room)`, `rt_here(out, room)` |
| copies, memory | `rt_file_clone(fd)`: descriptor of a file without a name with the present content; `rt_file_map(fd, at, n, how)` `rt_file_unmap` `rt_file_advise`; `rt_file_map_into(region, fd, n, out)`: the first n bytes for as long as the region lives; `rt_private_dir(out, room, make)`: a folder that disappears with the process, make = 0 only asks for its path |
| streams | `rt_stream_new(fd, room)` `rt_stream_put(stream, from, n)` `rt_stream_flush(stream, told)` `rt_stream_close` `rt_stream_fd`: a descriptor of its own with a buffer for writing. The first error stays in the stream and everything after it is dropped. Closing writes what is left; an error that nobody was told (`told` = 1: the caller tells it) ends the task there, so a file that is dropped with one is noticed. When the task is failing already, the first failure stays the one that is reported |
| waiting | `rt_fd_ready(fd, what, deadline)` `rt_io_read(fd, to, n, deadline)` `rt_io_recv(fd, to, n)` (blocking read with OS timeout) `rt_io_write` `rt_io_write2(fd, a, na, b, nb, deadline)` `rt_io_put(fd, from, n)` (what there is room for now, otherwise `EAGAIN`); queues: `rt_queue_new` `_watch(queue, fd, what, token)` `_forget` `_wake` `_signal(queue, signal, token)` `_wait(queue, out, most, deadline)` |
| network | `rt_net_socket(family, kind)` `_connect(socket, address, deadline)` `_bind` `_listen` `_accept` `_send_to` `_read_from` `_local` `_peer` `_shut` `_option(socket, which, value)` `_blocking(socket, timeout_ms)` `rt_net_unix(path, n, waiting, deadline)` `rt_net_lookup(host, n, out, most, deadline)` `rt_tls_open(host, n, port, addresses, count, deadline)` |
| programs | `rt_program_find(name, n, out, room)` `rt_proc_start(start)` gives a process: its number, bit 32 when it leads a group of its own; bit 33 marks one that the server started. `rt_proc_watch(process)`: a descriptor that can be read as soon as it has ended. `rt_proc_wait(process, deadline)`: its status, or 256 + the signal, as often as one asks. `rt_proc_signal(process, signal)`. `rt_proc_end(process)` kills what still runs of the group and forgets it. `rt_proc_id` `rt_proc_exit(status)` |
| protected connections | `rt_tls_open`: the network framework of the system speaks TLS (1.2 or later) and decides about the certificate, whose name must be `host`; the descriptor is one end of a pair of sockets with the open text. Closing it ends the connection. `ERR_TRUST`: the certificate is not accepted |
| tasks that belong to a value | `rt_bell_new(queue)`; `rt_bell_scope(bell) -> scope`, then the task is started, then `rt_scope_back(scope)`; `rt_bell_end(bell)` wakes the queue of the task and waits until it has ended (`HttpServer`) |
| heads of HTTP | `rt_head_fields(text, n, from, out, room, place)`: where names and values stand, or `HEAD_*` and the place of what is wrong; the rules are at the top of `head.S` |
| databases | `rt_sql_load()` opens the SQLite of the system; `rt_sql(function, a, b, c, d, e, f)` calls a function of the table in `sql.S`; `rt_sql_open` `_prepare` `_bind` `_text` `_copy` for those with memory; `rt_sql_close`, `rt_sql_end` close a database and a command. `rt_scope_number(scope)`, `rt_scope_inside(number)`: does the code belong to this scope, tasks included? So a transaction knows its own commands |
| secrets | `rt_secret_new(from, n)` memory that is not written to the disk; `rt_secret_close` overwrites it and gives it back; `rt_wipe(at, n)` overwrites any memory |
| the rest | `rt_env_text(name, n, out)` `rt_env_at(i, out)` `rt_term_size` `rt_term_raw` `rt_term_restore` `rt_fact(name, n, out, room)` `rt_clock_cpu(which)` `rt_error_text(code, out, room)` `rt_zone_read` `rt_zone_local` |

Records and numbers (`OPEN_*`, `INFO_*`, `ENTRY_*`, `ADDR_*`, `READY_*`, `START_*`, `ENDED_*`) are written at the top of the files; `std/sys.rush` repeats those it uses.

## 3. Rights of a process

Three ways, in this order:

1. **A server opens** (cells, tests): `rt_channel(3)` was called before the program began. Section 4.
2. **The library opens and compares** (`rush run`, `rush mcp serve`): whoever starts the program calls `rt_rights_set(text, n)` once, before any code of the program runs; the pages are read-only from then on.
3. **Everything its user may do** (executables of `rush build`): the text is `all`. `rt_start` sets it.

Without a call nothing is allowed. The text has one fact in each line; paths are real paths (`rt_real_path`), rights are in the normal form of `compiler/rights.r`:

```
home /Users/ann
root /Users/ann/shop
conf /Users/ann/.config/rush
allow fs.read:/Users/ann/shop/
allow net:api.github.com:443
```

`std/rights.rush` is `compiler/rights.r` in the language of the library, made by `tools/rights_rush.py`: the same functions, the same decisions (`tests/sys/decisions.py` asks both). `std/door.rush` opens; nothing else in the library does:

- The absolute form of the path is compared with the rights as text. When none fits, the parts in front of the name are followed through their links, because a link may lead to a place that is covered; otherwise the answer is `Denied`, whether the file exists or not.
- The folder of the name is opened as a path from the root in which no part is a link (`rt_path_open(-1, …)`). The path the system reports for this folder, with the name behind it, is compared again: dot rule, letter case, places no right covers.
- Everything else is one call with a single name on that descriptor: to open, to ask, to make, to remove, to rename. So nothing between comparing and opening can lead somewhere else. A link at the end is not followed by the system; the door reads where it leads and begins again there, at most eight times.
- `write_text` and `write_bytes` write a new file beside the old one and rename it. Missing folders on the way to a file that is written are made one by one with calls on open folders, after the whole path was compared.
- Relative paths of a program begin at its working directory, in a cell at the project. Paths in rights always begin at the project.
- Hosts: the right first, then the lookup, then all addresses are tested (`ip_public`), then a connection to one of the tested addresses.
- A database is opened by SQLite itself, under the real path of a folder that was compared (`place`), with the flag that the name is no link. `attach` and `vacuum into` are switched off, since they open other files. In a cell SQLite works on a copy, which replaces the file after each change outside of a transaction.
- `Denied` names the missing right as it is written after `--allow`. A function of the library that has no way to give an error (`fs.exists`, `env.get`) says no and writes one line `note: …` to standard error, at most ten in a program.

**Bounds.** `uses fs.read("docs/")` at a function also holds for computed paths. A function whose openings the compiler cannot decide calls `rt_uses_begin(record)` at its start and `rt_uses_end(record)` before every return. The record lies in its frame: word 0 for the runtime (the one around it), word 1 number of rights, then address and bytes of each right as text.
The list belongs to the task (`TASK_USES`); a new task begins with the list of the one that started it. Every opening is compared with every record of the list.

## 4. The channel

A connected socket. A message is one byte (kind), four bytes (number of bytes that follow, little endian) and the bytes: fields separated by a zero byte. Descriptors come with the first byte.
`rt_ask(question, n, kind, answer)` sends a question (`Q`) and takes the answer (`A`) under a lock; `rt_answer_wait(fd, deadline, answer)` takes one that comes later over a descriptor of its own; `rt_answer_drop(text)` frees it.

The first field of an answer is `ok`, `later`, or the name of an error (`Denied Link Never Kind Invalid NotFound Exists Closed Limit Failed`), then a sentence for people, then errno.

| question | answer after `ok` |
| --- | --- |
| `open MODE PATH` (`r` read, `w` make or empty, `a` append, `x` new, `u` change) | descriptor, real path |
| `replace PATH`, `commit N`, `drop N` | number and descriptor of a new file beside the target; it takes the name; it goes away |
| `map PATH` | descriptor of a private clone |
| `stat PATH`, `list PATH` | `KIND SIZE MODIFIED CREATED MODE ID LINKS`; one field for each entry: `KIND SIZE MODIFIED NAME`. Kinds `f d l o`, times in nanoseconds since 1970 |
| `mkdir PATH`, `remove PATH`, `rename FROM TO`, `temp` | nothing, path of the private folder |
| `connect HOST PORT`, `tls HOST PORT`, `mcp SERVER TOOL JSON`, `dev NAME JSON` | `later` and one descriptor, over which the answer comes: a socket, JSON |
| `listen ADDRESS PORT`, `env NAME` | descriptor, value |
| `spawn PROGRAM DIR ARG…`, `kill N SIGNAL` | number and four descriptors: input, output, errors of the program, and a pipe on which one message `A` comes at its end: `ok`, `exit` or `signal`, number, user and system time in nanoseconds, bytes of memory |

A question may begin with groups `+N` and N rights: the bounds of section 3 (`rt_bound(record, i, out)` gives them), each of them has to cover the opening as well.

## 5. Resources

`@resource("rt_fd_close") struct Fd { n: int }`: a structure with one field of 64 bits and the name of the routine `fn(value)` that closes it. When a value is made, the compiler registers it in the region of its home (`rt_region_close`); the entry is the value in compiled code, moving it into another region is `rt_entry_move`; `x.close()` is `rt_entry_close`, which runs the routine once and gives its result, and the end of the variable `rt_entry_end`.
Everything that contains such a structure is a resource too. The library has `Fd` (`rt_fd_close`), `Stream` (`rt_stream_close`), `Process` (`rt_proc_end`), `Bell` (`rt_bell_end`), `SecretMemory` (`rt_secret_close`), `RawTerm` (`rt_term_restore`). A mapped file is not one of them: `rt_file_map_into` enters it in a region, and what the program sees is a plain run.

## 6. What the runtime does for this layer

- `rt_cancel` calls `rt__waiters_wake`, `rt_after_fork` calls `rt__waiters_forget`.
- `rt_start` calls `rt_rights_set("all", 3)` before the program begins, and makes sure that descriptors 0, 1 and 2 are open.
- A routine that closes a resource may fail (`rt_panic`): the region leaves its entry out before it calls the routine, closes the others and ends the task with the first failure.

## 7. Linux

The calls, records and numbers are the same, those of the errors too. What a program may notice:

- `rt_path_open` uses `openat2`; before Linux 5.6, or where a filter refuses that call, `rt__walk` goes from part to part, opens each one without following links and reads links itself.
- `rt_name_clone`, `rt_file_clone` give `ENOTSUP` on volumes that cannot share content; most cannot. Copying is up to the library.
- `rt_fd_sync(fd, 0)` waits for the data, there is no weaker order. A file that gets shorter while it is mapped ends the process with SIGBUS; macOS gives zeros where the disk fails.
- The time of creation is that of the last change where the volume does not know it. `rt_fact` knows `hw.memsize` and `hw.logicalcpu`.
- Pipes and sockets: the process ignores SIGPIPE from its first pipe or socket on, unless it had said something else; programs it starts have the default again. A program whose output nobody reads ends with the signal all the same.
- Queues: epoll with a table for the tokens. `count` of a listener is 1. A signal is counted by a handler and an eventfd. A file on a disk cannot be watched (`ENOTSUP`).
- `rt_proc_start` is a `clone` that shares memory until `execve`; `rt_proc_watch` needs `pidfd_open` (Linux 5.3).
- `rt_tls_open` gives `ENOTSUP`: there is no library for it that is always there.
