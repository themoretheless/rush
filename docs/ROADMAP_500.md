# Rush Top-500 Improvement Roadmap

Curated backlog of 500 high-ROI improvements grouped into **10 thematic groups (`G1`–`G10`)** executed in order.

## Group Progress Summary

| Group | Focus | Total | Done | Remaining |
|---|---|---|---|---|
| **G1** | Standard library & core data structures (`#256`–`#305`) | 50 | 18 | 32 |
| **G2** | Diagnostics, error reporting & CLI UX (`#101`–`#125`, `#451`–`#475`) | 50 | 11 | 39 |
| **G3** | Language correctness, types & compiler limits (`#001`–`#035`, `#126`–`#140`) | 50 | 6 | 44 |
| **G4** | Memory safety, concurrency & runtime (`#141`–`#190`) | 50 | 3 | 47 |
| **G5** | Formats, crypto, time & compression packages (`#306`–`#355`) | 50 | 6 | 44 |
| **G6** | Graphics, audio, UI & LLM packages (`#356`–`#385`, `#226`–`#245`) | 50 | 1 | 49 |
| **G7** | Networking, TLS/QUIC, HTTP & observability (`#281`–`#305`, `#386`–`#410`) | 50 | 1 | 49 |
| **G8** | Optimizer, SSA IR, SIMD & codegen (`#036`–`#085`) | 50 | 1 | 49 |
| **G9** | Package manager, tooling, testing & fuzzing (`#426`–`#450`, `#476`–`#500`) | 50 | 5 | 45 |
| **G10** | Lifecycle/DI, docs, examples & cross-platform (`#086`–`#100`, `#191`–`#225`) | 50 | 0 | 50 |
| **Total** | | **500** | **52** | **448** |

## Completed Items (52 / 500)

### G1 — Standard Library & Core Data Structures (`18/50`)
- [x] `#256` Add shared `BytesBuf` / `StringBuilder` with geometric growth, `buf_copy`, `INT64_MIN` formatting, and LE/BE integer writers in `std/collections.r` (`tests/rush/wave0_checks.r`).
- [x] `#257` Replace byte-by-byte copy loops in `buf_grow` / `buf_slice` with `buf_copy` in `tools/mcp.r`, `tools/dist.r`, and `tools/std_api.r`.
- [x] `#258` Add strict RFC 3629 UTF-8 validation, decoding, encoding, char counting, boundary checks, and scalar slicing in `std/collections.r` (`tests/rush/wave0_checks.r`).
- [x] `#259` Upgrade `Map<K, V>` and `Set<T>` in `std/collections.r` to SwissTable 7-bit H2 control bytes (`0` empty, `2` tombstone, `128..255` tag; `tests/rush/group1_batch2_checks.r`).
- [x] `#260` Add generic `Option<T>` / `Result<T, E>` combinators (`opt_ok_or`, `res_ok`, `res_err`, `opt_or`, `res_or`, `opt_and`, `res_and`) in `std/result.r` (`tests/rush/group1_stdlib_checks.r`).
- [x] `#261` Add string utilities (`str_equals`, `str_starts_with`, `str_ends_with`, `str_index_of`, `str_last_index_of`, `str_contains`, `str_trim*`, `str_to_lower_ascii`, `str_to_upper_ascii`, `str_repeat`, `str_parse_int` with `INT64_MIN`/overflow guards) in `std/collections.r`.
- [x] `#262` Add `BitSet` and fixed-capacity FIFO `RingBuf` in `std/collections.r`.
- [x] `#263` Add iterative O(N log N) O(1)-space heapsort, `is_sorted`, `lower_bound`, `upper_bound`, `binary_search`, and `dedup_sorted` for `i64_buf`/`f64_buf` in `std/collections.r`.
- [x] `#264` Add `json_null`, `json_kv_bool`, `json_kv_null`, `json_get_bool`, `json_get_int_or`, `json_get_str_or` in `std/json.r`.
- [x] `#265` Add `min_i64`, `max_i64`, `abs_i64`, `clamp_i64`, `gcd`, `lcm`, `is_pow2`, `next_pow2`, `inverse_lerp`, `smoothstep`, `approx_eq`, `is_nan`, `is_inf` in `std/math.r` (synced to `docs/stdlib.json`).
- [x] `#266` Add RFC 4648 `base64_encode`, `base64url_encode`, `base64_decode`, `base64url_decode` in `std/collections.r`.
- [x] `#267` Add `hex_encode`, `hex_encode_upper`, `hex_decode` in `std/collections.r`.
- [x] `#268` Add deterministic `SplitMix64` + `Xoshiro256**` PRNG (`Rng`, `rng_seed`, `rng_next_u64`, `rng_range`, `rng_next_f64`, `rng_shuffle_i64`) in `std/collections.r`.
- [x] `#269` Add POSIX path utilities (`path_is_abs`, `path_join`, `path_dirname`, `path_basename`, `path_extension`, `path_stem`, `path_normalize`) in `std/collections.r`.
- [x] `#270` Add string formatting/splitting helpers (`str_replace`, `str_split_count`, `str_split_get`, `str_pad_left`, `str_pad_right`, `str_format_hex`) in `std/collections.r`.
- [x] `#272` Add RFC 4180 CSV field escaper and quote-aware parser (`csv_escape_field`, `csv_field_count`, `csv_get_field`) in `std/collections.r`.
- [x] `#273` Add CLI flag parsing helpers (`cli_is_flag`, `cli_flag_name`, `cli_flag_val`) in `std/collections.r`.
- [x] `#274` Add RFC 3986 URL percent-encoding/decoding (`url_encode`, `url_decode`) in `std/collections.r`.

### G2 — Diagnostics, Error Reporting & CLI UX (`11/50`)
- [x] `#101` Emit rich `rustc`-style diagnostics (line, column, source snippet, carets, help hint) on normal CLI runs and `-e` invocations, keeping C-ABI (`flags = 0`) silent (`src/compiler/diagnostics.inc`).
- [x] `#102` Include properly JSON-escaped `"token"` field in `--error-format json` / `--ai` diagnostics (`src/compiler/diagnostics.inc`, `d31_json_token_field`).
- [x] `#103` Add bounded Levenshtein "Did you mean `...`?" suggestions for `E010` across locals, functions, and structs/enums (human help line + JSON `"suggestion"` field; `d39_did_you_mean_fn`, `d40_did_you_mean_local`).
- [x] `#104` Report expected and actual type names on `E020` type mismatches (`= note: expected \`T\`, found \`U\`` + JSON `"expected"`/`"got"`; `d41`–`d43`), plus enforce explicit `-> T` return annotations even without `use`.
- [x] `#106` Support `-V` (short `--version`) and exit 0 on `-h` / `--help` in `src/compiler/main.S`.
- [x] `#107` Add bounded Levenshtein "Did you mean `field`?" suggestions for `E022` (`ERR_FIELD`) and upgrade `.Lpf_err` / missing struct field access to emit `E022` at the exact field token (`d44`, `d45`).
- [x] `#108` Buffer `.Ldiag_repeat_char` into a single `write` syscall (`src/compiler/diagnostics.inc`).
- [x] `#115` Point `E010` on undefined calls/UFCS to the callee name token instead of `(` (`d32`, `d33`).
- [x] `#116` Add built-in `rush --explain <CODE>` for all diagnostic codes `E000`–`E033` (`src/compiler/diagnostics.inc`, `src/compiler/main.S`).
- [x] `#462` Support reading scripts from stdin via `rush -` (`src/runtime/io.S`, `src/compiler/main.S`).
- [x] `#463` Skip Unix shebang lines (`#!...`) in `src/compiler/lexer.S` while preserving 1-based line numbering.

### G3 — Language Correctness, Types & Compiler Limits (`6/50`)
- [x] `#001` Trap integer division and modulo by zero at runtime (skipping trap for compile-time non-zero `TOK_INT` divisors to preserve `EXEC_CONSTANT`; `d34`, `d35`).
- [x] `#002` Print top-level `str` results directly in CLI (JIT & AOT) via `_rush_print_str` (`d28`, `d29`).
- [x] `#003` Typecheck uncalled concrete typed free `fn`/`pub fn` declarations after `<main>` while preserving main's `EXEC_*` mode and `--io` gate (`d37`, `d38`).
- [x] `#004` Reject duplicate top-level `fn`, `struct`, and `enum` declarations with `E014` (`d26`, `d27`).
- [x] `#007` Reject unsupported struct field defaults (`struct P { x: int, y: int = 5 }`) with `E001` (`d36`).
- [x] `#126` Lift `comptime.S` limits (`CT_MAX_MACROS`: 32 → 128, `CT_MAX_STRUCTS`: 32 → 256, `CT_MAX_FIELDS`: 16 → 64; 20-field `BigStruct` test).

### G4 — Memory Safety, Concurrency & Runtime (`3/50`)
- [x] `#146` Add regression coverage for buffer allocation overflow, negative lengths, `buf_copy` bounds/elem-size mismatch, and typed view bounds (`tests/rush/wave0_checks.r`).
- [x] `#147` Add a 16 KiB `PROT_NONE` hardware guard page between fiber metadata and downward stack in M:N fiber allocations (`src/compiler/defs.inc`, `src/runtime/reactor.S`).
- [x] `#176` Raise `RUSH_MAX_WORKERS` from 32 to 128 (`src/compiler/defs.inc`).

### G5 — Formats, Crypto, Time & Compression Packages (`6/50`)
- [x] `#311` Add RFC 8259 adversarial tests (depth limit, lone/reversed surrogates, surrogate pairs, syntax negatives) in `packages/json/tests/test.r`.
- [x] `#312` Add `yaml_tape_has_alias_cycle` (`packages/yaml/src/tape.r`) and adversarial nesting/alias/billion-laughs tests in `packages/yaml/tests/test.r`.
- [x] `#313` Harden `inflate_raw_into` and `gzip_decode` against negative `dst_off`/`max_out`, plus zip-bomb, truncation, and Adler-32 tests in `packages/compress`.
- [x] `#336` Add constant-time byte/string equality (`ct_eq_buf`, `ct_eq_str`) in `packages/crypto/src/hmac.r`.
- [x] `#339` Add `sha256_bytes`, RFC 2104 `HMAC-SHA256`, RFC 5869 `HKDF-SHA256`, and RFC 2898 `PBKDF2-HMAC-SHA256` with intermediate zeroization in `packages/crypto`.
- [x] `#353` Add deterministic `MockClock` in `packages/time/src/clock.r` (and fixed latent `dur_abs` in `packages/time/src/core.r`).

### G6 — Graphics, Audio, UI & LLM Packages (`1/50`)
- [x] `#356` Add compressed PNG export (`png_bytes_compressed` / `save_png_compressed`) using PNG Sub row filter + pure-Rush RFC 1951 Fixed-Huffman LZ77 deflate in `packages/gfx/src/gfx2d.r`.

### G7 — Networking, TLS/QUIC, HTTP & Observability (`1/50`)
- [x] `#082` Flexible dynamic library discovery for OpenSSL (`RUSH_SSL_DYLIB`) and libsodium (`RUSH_SODIUM_DYLIB`) with env override and fallback paths (`src/runtime/host_lib.S`, `src/net/tls.S`, `src/net/quic.S`, `src/net/aead.S`).

### G8 — Optimizer, SSA IR, SIMD & Codegen (`1/50`)
- [x] `#036` Decompose `src/compiler/jit_compiler.S` (19k LOC) into 40 modular `.inc` files under `src/compiler/jit/` (`src/compiler/jit_compiler.S` is now a 77-line translation-unit manifest; commit `6991e7d`).

### G9 — Package Manager, Tooling, Testing & Fuzzing (`5/50`)
- [x] `#271` Fix `INT64_MIN` formatting overflow in `buf_int` in `tools/mcp.r` and `tools/dist.r`.
- [x] `#470` Add pure-Rush AOT `rush doctor` environment checker (`tools/doctor.r` → `build/libexec/doctor`, bundled in `tools/dist.r`).
- [x] `#477` Add JIT-vs-AOT differential cases for signed div/mod edges and `BytesBuf`/UTF-8 in `tests/cases/aot.cases`.
- [x] `#491` Add versioned C/C++ header `include/rush.h` (`RUSH_ABI_VERSION 1`) bundled in `tools/dist.r`.
- [x] `#498` Sync stale `README.md` references (`rush-asm` -> `rush`, package paths, pure-ASM `test-reload`, `include/rush.h`, shebang `#!`, `rush -`).

*(Exact unique ID count: 18 in G1 + 11 in G2 + 6 in G3 + 3 in G4 + 6 in G5 + 1 in G6 + 1 in G7 + 1 in G8 + 5 in G9 = **52 unique IDs** — remaining **448**.)*

---

## Remaining Execution Queue (In Order)

### Next: G1 Remainder — Stdlib & Data Structures
- `#275`–`#305` Slice/iterator helpers, regex subset, decimal/bigint, INI/dotenv parser, structured logging helpers

### G2 Remainder — Diagnostics, Error Reporting & CLI UX
- `#105` `ModuleBundle` source maps
- `#109`–`#114` Multi-error recovery, colored TTY diagnostics, unused binding/import warnings
- `#451`–`#461`, `#464`–`#475` `rush fmt`, `rush lint`, `rush repl`, `rush watch`, `rush lsp`, DAP adapter, `rush profile`, `rush build`

### G3 Remainder — Language Correctness, Types & Compiler Limits
- `#005`–`#006` True `f32` / scalar integer widths
- `#008`–`#013` Compiler-level module scopes, `use ... as`, cycle detection, stack value types, `#[must_use]`, exhaustive `match`
- Direct `return param` support for immutable struct parameters
- `#127`–`#140` Token-level hygienic `comptime`, `comptime if`, `#[derive(...)]`, `--expand`

### G4 Remainder — Memory Safety, Concurrency & Runtime
- `#148`–`#151` Full `region` escape analysis, rewind safety, unwind cleanup
- `#177`–`#179` Reactor wakeup/cancel stress tests, growable fiber stacks, futex/ulock parking

### G5 Remainder — Formats, Crypto, Time & Compression
- `#314`–`#335`, `#337`–`#355` Streaming parsers, schema validators, additional RFC suites

### G6 Remainder — Graphics, Audio, UI & LLM
- `#226`–`#245` Multi-dtype `Tensor`, tiled/quantized matmul (`Q4_0`/`Q4_K`/`Q8_0`), Metal render/compute & ONNX pool
- `#357`–`#385` BPE/Tiktoken tokenizer, end-to-end GGUF generation, native macOS window & Metal render pipeline

### G7 Remainder — Networking, TLS/QUIC, HTTP & Observability
- `#281`–`#298` Dynamic TLS/QUIC handle tables, default hostname/CA verification, clean half-close, HTTP/1.1–3 server, radix router, WebSocket, SSE, gRPC
- `#386`–`#410` Persistent WAL for `hub`, SSE dashboard, OTLP Protobuf & batching, W3C TraceContext

### G8 Remainder — Optimizer, SSA IR, SIMD & Codegen
- `#037`–`#040` Dynamic compiler tables, veneer pools, unified builtin registry
- `#041`–`#085` Tier-1 SSA IR backend, regalloc, SROA, inlining, LICM, BCE, GVN, DCE, NEON auto-vectorization, incremental cache, Linux/x86_64 parity
  - Loops (including plain calls, single-expression function inlining, arrays of `readonly struct` by value, and non-escaping struct literals) already go through an SSA graph with register allocation, LICM, BCE, GVN, DCE and `f64` NEON vectorization (`src/compiler/ir/`, `docs/design/rush-loop-backend.md`). Open: general inlining & indirect/closure calls, full SROA, spilling, whole functions / `par_for` / `async` / lambdas, x86_64 IR output.

### G9 Remainder — Package Manager, Tooling, Testing & Fuzzing
- `#426`–`#450` Native `--module-map`, Workspaces, toolchain pinning, feature flags, PubGrub resolver, signatures, sparse index, `vendor`
- `#476`, `#478`–`#500` Continuous fuzzing, large-program regression suite, `extern "C" fn`, `--emit-dylib` / `#[export_c]`, bindings

### G10 Remainder — Lifecycle/DI, Docs, Examples & Cross-Platform
- `#086`–`#100`, `#191`–`#225` Cross-platform PAL headers, generic `OnceCell<T>`/`Lazy<T, F>`, thread-safe `SyncOnceCell`, scoped/transient DI, `ApplicationHost`, guides
