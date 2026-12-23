# Rush v1 application packages: map for the second generation

Subject: http, json, serde, yaml, encoding, compress, crypto, uuid, time, log, otlp, hub, mail, di, lifecycle, codegen, airbug,
plus `tools/pkg`, `tools/*.r` and `examples/shop`. Clone at commit 3515673.
`V1` below means `<work>/v1`, `WP` means `<work>/work-packages`.
References like `http/src/core.r:262` are relative to `V1/packages/`. Everything marked "measured" or "tested" was run for this report;
statements about other languages in section 5 come from general knowledge and were not checked in this session.

## 0. The ten facts that matter most for the design

1. **The data path design is good, the language under it is not.** JSON parse to a reused tape costs 0 bytes per call and equals
   `serde_json::Value` in time (0.96) with 2.5 times less memory; YAML is 3.3 times faster than `serde_yaml`. Everything that needs
   crypto instructions, a constant table, a wide multiply or a typed decoder is 2 to 200 times slower than Rust.
2. **AES-256-GCM is 197 times slower than ring, SHA-256 15 times, Ed25519 signing 112 times slower than dalek.** Causes, in order: no access to
   AES/SHA/PMULL instructions, no unsigned 64 by 64 to 128 multiply outside `--io`, tables rebuilt on each call because the language has no constants.
3. **Capabilities are not enforced.** A dependency that declares nothing reads `/etc/hosts` as soon as any package in the graph asks for any capability (tested).
4. **There are no modules.** The bundler concatenates files. A private function of a transitive dependency collides with a name in the
   application (E014) and can be called from it (tested).
5. **Silent wrong results are the normal failure mode.** A 16,777,216-byte HTTP body is sent as `Content-Length: 0` and reported as status 200, error 0
   (tested). Formatting a date into a buffer of 12 bytes returns 30. A length `18446744073709551626` parses as 10.
6. **No package uses `Result`, `Option`, `enum` or `defer`** (0 occurrences) although the language has them. 910 bare `return -N`, 695 results discarded by
   `let _x =`, 148 unchecked `p += u8_write_*()`. Error numbers of different packages overlap.
7. **State is an `i64_buf` with magic indices**: 3,218 accesses such as `ex.meta[13]`, documented only by comments. The language invites it: an out-parameter has to be a
   buffer, a function takes at most 8 arguments, and a small struct costs a heap object.
8. **Two security defects by default**: mail clients default to no TLS and send `AUTH PLAIN` in clear text (tested against a local fake server); the HTTP response
   parser accepts 15 of 16 malformed heads, including two different `Content-Length` values.
9. **Duplication is structural**, not accidental: 5 Base64 implementations and 3 wrapper layers, 4 JSON readers, 6 hand-written HTTP/1.1 implementations in packages and 6 more in the shop example, 9 byte builders,
   4 lossy float printers, more than 20 decimal integer parsers of which 17 have no overflow check. 134 groups of functions are identical after renaming. Reason: packages cannot share private code without name collisions, and tools cannot import a file.
10. **There is no HTTP server, no argument parser, no streaming compression, no RSA in crypto, no TOML package**, and the three services of
    `examples/shop` each contain their own HTTP server and client (1,364 lines for a demo).

## 1. The packages

### 1.1 Size and shape (measured, `src` only)

| package | files | lines | bytes | test lines | `pub fn` | private `fn` | structs | depends on | declared capabilities |
|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| http | 17 | 14,570 | 482,927 | 6,586 | 456 | 268 | 54 | crypto, encoding, compress | net:all, fs:all |
| mail | 16 | 11,229 | 405,908 | 1,577 | 454 | 145 | 57 | crypto, encoding, compress, time, uuid | net, fs, host:io |
| crypto | 20 | 8,923 | 341,150 | 846 | 174 | 228 | 13 | none | none |
| hub (+ cli 175) | 9 | 5,244 | 289,246 | 1,001 | 107 | 86 | 4 | json, log, otlp, crypto | net:all, fs:all, host:io |
| airbug | 1 | 4,855 | 139,903 | 1,263 | 220 | 76 | 12 | none | net:all, fs:all, host:io |
| yaml | 7 | 4,162 | 144,405 | 746 | 158 | 57 | 6 | none | none |
| time | 8 | 3,364 | 111,393 | 740 | 178 | 49 | 9 | none | fs:read, host:io |
| json | 7 | 2,838 | 89,504 | 702 | 146 | 26 | 6 | none | none |
| di | 5 | 2,717 | 90,555 | 290 | 46 | 50 | 10 | codegen, lifecycle | none |
| otlp | 8 | 2,676 | 94,288 | 408 | 75 | 43 | 13 | json, log | net:all, host:io |
| log | 2 | 1,108 | 33,135 | 245 | 51 | 20 | 4 | json | host:io |
| compress | 4 | 749 | 24,264 | 57 | 10 | 12 | 1 | crypto (for CRC-32) | none |
| uuid | 1 | 606 | 19,349 | 324 | 43 | 9 | 4 | none | host:io |
| lifecycle | 1 | 601 | 16,120 | 443 | 17 | 55 | 12 | none | none |
| serde | 1 | 434 | 23,012 | 160 | 15 | 3 | 0 | codegen (output needs json, yaml: not declared) | none |
| codegen | 1 | 383 | 12,983 | 81 | 39 | 2 | 2 | none | none |
| encoding | 3 | 217 | 6,127 | 14 | 9 | 2 | 0 | none | none |
| total | 111 | 64,676 | 2,324,269 | 15,483 | 2,198 | 1,131 | 207 | | |

Bundled size, because a dependency is copied whole: mail 25,139 lines, http 24,502, hub 20,840, compress 9,696 (8,943 of them are crypto, taken for `crc32` and `adler32`),
otlp 6,642, log 3,957, di 3,710. `http` is one source of 17 files with three generations of the client API.
65 package functions are longer than 100 lines, 186 longer than 60 (of 3,531): `hub_emit_dashboard_html` 587 (`hub/src/server.r:534`), `yaml_parse_doc_internal` 378
(`yaml/src/tape.r:545`), `http_client_send_inner` 268 (`http/src/h1.r:733`), `yaml_classify_plain` 220, `json_parse_tape` 216.
Number of functions by argument count: 0:354, 1:857, 2:744, 3:601, 4:434, 5:237, 6:148, 7:91, 8:77. The limit is 8, so 77 functions sit on the wall and further values are packed.

All 17 test suites pass in the clone (`WP/runtests.sh json yaml ...`): crypto 4,395 M instructions, mail 2,659 M, the rest below 530 M; http needs a local certificate and takes 38.7 s of wall time.

### 1.2 Memory kept per call (measured)

Method: difference of peak memory footprint between n calls and 0 calls, JIT, no region around the loop (`WP/alloc.sh <topic>`). "Kept" is what a caller without `region {}` pays for.

| call | bytes kept per call |
|---|---:|
| `json_parse_tape` into a reused tape, `jr_reset`, `jw_*` into a reused writer | 0 |
| `json_tape_new(256, 64, 4096, 32)` | 10,092 |
| `dt_fmt_rfc3339`, `dt_parse_rfc3339` | 0 |
| `dt_from_unix_ns` (a `DateTime` is a heap object) | 31 |
| `time_codec_new` (tables rebuilt) | 1,007 |
| `uuid_v4`, `uuid_v7`, `uuid_from_parts` (a 16-byte value is a heap object) | 16 |
| `uuid_codec_new` | 8,437 |
| `sha256_bytes` of 64 B | 1,373 |
| `sha512_bytes` of 64 B | 2,945 |
| `hmac_sha256_bytes` of 64 B | 1,630 |
| `aes256_gcm_seal` of 1 KiB | 2,293 |
| `chacha20_poly1305_seal` of 1 KiB | 1,253 |
| `ed25519_sign` of 1 KiB | 53,249 |
| `p256_ecdsa_verify` | 7,374 |
| `gzip_decode` producing 11 bytes | 14,860 |
| `deflate_raw_encode` of 256 bytes | 320,553 |
| `base64_encode(str) -> str`, 35 bytes | 239 |
| one structured log record (`log_tpl` + 3 fields + `log_write_entry`) | about 10,300 |
| the same record below the active level | 6,100 and 315 ns (plain `log_debug`: 3 ns) |
| one OTLP span | about 5,800 |
| `Result<int, int>` returned from a function | 16.6 and about 93 instructions (an `int`: 0 and 5) |

Fixed buffers per object: `HttpExchange` request and response capacity plus 4,096 + 256 bytes and 4 arrays per header slot (`http/src/exchange.r:35-60`); an HTTP/2 connection 64 + 32 + 64 KiB and HPACK 4 KiB
(`http/src/h2.r:825,1028,1243`), and an HPACK trie of 12,800 bytes that is built at run time (`h2.r:93`); `MailConn` 32 KiB (`mail/src/core.r:728`); `OtelTracer` 256 KiB of text (`otlp/src/trace.r:58`); a log export 256 KiB;
`HubStore` 2 MiB of text; `HubServer` 64 + 192 + 192 KiB (`hub/src/server.r:45-53`).

### 1.3 One card per package

Each card: purpose; public API; design; allocation; errors; known defects.

#### json (2,838 lines)
- **API.** `JsonTape` (`json_tape_new(nodes, floats, scratch, depth)`, `json_parse_tape(src, start, end, t)`, `json_tape_kind/i64/f64/bool/next/obj_get/arr_get/copy_str`),
  `JsonReader` (`jr_new`, `jr_reset`, `jr_begin_obj`, `jr_next_key`, `jr_key_eq`, `jr_i64`, `jr_f64`, `jr_str`, `jr_skip_value`, `jr_finish`), `JsonWriter` (`jw_new(cap, depth)`, `jw_begin_obj`, `jw_key`, `jw_key_raw`, `jw_str`, `jw_i64`,
  `jw_f64`, `jw_write_tape`, `jw_newline`), `JsonRing4`, `JsonNdjsonStream`, `json_par_parse_ndjson`, `comptime fn derive_json(T)` that writes `T_to_json`, `T_from_json_into`, `T_from_json_tape`, `json_default_T`.
- **Design.** Flat tape: parallel arrays `kinds: u8_buf`, `a`, `b: i64_buf`, `floats: f64_buf`, `scratch: u8_buf`; a container stores the index of its end, so skipping is O(1). Strings stay as offset and length into the source; only escaped ones are copied to `scratch`.
  Whitespace and strings are scanned 8 bytes at a time in `int`. Three front doors (tape, pull reader, derive) and one writer. Depth and all capacities are explicit limits.
- **Allocation.** None after the constructors, except the derive path for `str` and buffer fields (first 32 elements, doubling, then an exact copy, `json/src/derive.r:73`) and a temporary buffer when an escaped string passes 1,024 bytes (`json/src/writer.r:430`).
- **Errors.** Positive codes 1..9 (`json_err_eof` ... `json_err_type`), sticky in `meta[3]` with position in `meta[4]`; no line or column.
- **Defects found now.** The float writer loses data (section 2.3). The float parser rejects `1.7976931348623157e308`. Duplicate keys: derive takes the last value, tape takes the first (`WP/v2.r`), so a check done through the tape and a use through derive can disagree.
  A number above i64 becomes a float in the tape and `json_tape_i64` then returns 0 without an error; the pull reader reports error 9. A failed derive decode leaves the object half filled. A missing key gives index -1 and then value 0. The derive decoder compares each key with all fields in order.
- **Recorded.** `derive.r:73` growth, `writer.r:430` double copy (`V1/docs/audit/rush/packages-2026-12-22.md`); I-55, I-57, I-61 (edge numbers) and I-144 (UTF-8 validation of keys and values) are closed.

#### yaml (4,162 lines)
- **API.** A mirror of json: `YamlTape`, `YamlReader`, `YamlWriter`, `YamlRing4`, `YamlDocStream`, `derive_yaml`, `yaml_parse_next_doc`, `yaml_tape_next_pos`, `yaml_tape_has_alias_cycle`.
- **Design.** Same tape layout with extra node kinds for anchors and aliases, YAML 1.2 core schema (so `no` is a string), block and flow styles, multi-document streams, errors 1..10. `yaml_parse_doc_internal` is a 378-line state machine.
- **Allocation.** None for parsing into a tape. A quoted scalar being written creates a temporary buffer even when it will not fit (`yaml/src/writer.r:614`); nested flow in derive is parsed twice with a separate table (`yaml/src/derive.r:14`).
- **Defects.** Alias cycles through containers used to recurse without end (I-56, fixed); skip path accepted bad escapes (I-58, fixed). Float writer: the same lossy algorithm as json (`yaml/src/writer.r:336`).
- **Duplication.** `yaml/src/stream.r` is `json/src/stream.r` with six functions renamed; `writer.r:524` equals `json/src/writer.r:308` (73 lines).

#### serde (434) and codegen (383)
- **API.** codegen: `CodegenSchema`, `cg_parse_structs`, `CgOut`, `cg_emit_*`, `cg_emit_default_for`. serde: `serde_emit_json_for`, `serde_emit_yaml_for`, `serde_emit_cross_for`, `serde_emit`, `serde_mask_all`, `serde_require_mask`, `serde_require_all`.
- **Design.** codegen parses Rush source text again (a third struct parser next to the compiler and `tools/pkg/src/surface.rs`) into a table and prints new source. serde prints JSON and YAML codecs with a bit mask of fields that were present, up to 62 fields; the compiler limits a struct to 32 fields.
  The generated text calls functions of json and yaml that serde does not declare as dependencies.
- **Errors.** Positive sticky 2, 3, 8 in codegen; -8 and -201 in serde. -201 is also `mail_err_dial`.
- **Verdict.** Both exist only because compile-time reflection was added later (`derive_json`) and lacks the presence mask and field attributes. With reflection in the language both disappear.

#### encoding (217)
- **API.** `base64_encode(str) -> str`, `base64_encode_into`, `url_encode`, `url_encode_into`, `url_decode`, `url_decode_into`, `url_is_unreserved`, `url_hex_val`. There is no Base64 decoder in this package.
- **Design.** Byte loops with branches; 80 instructions per output group. 39 times slower than the `base64` crate (section 2). `std/collections/codecs.r:6-192` has another Base64 and hex, with a decoder.
- **Defects.** I-90: `+` is a space here and stays a plus in `std/collections` (documented, not unified). The time depends on the data (random 12.1 ms, zeros 9.6 ms per MiB, `WP/v11.r`), which matters because PEM keys use the same style of code.

#### compress (749)
- **API.** `inflate_raw`, `inflate_raw_into`, `deflate_decode`, `deflate_raw_encode`, `deflate_encode`, `gzip_decode`, `gzip_encode`, `gzip_encode_stored`.
- **Design.** Decoder in the style of zlib's `puff`: one bit at a time through count and symbol arrays, 12 work buffers per call. The encoder has only fixed Huffman codes and a hash chain; output 290,045 bytes against 232,591 for zlib level 6 on the same text. One-shot only: no window, no streaming.
- **Allocation.** 14.9 KB per decode, 320 KB per encode, even for a few bytes.
- **Errors.** -117 for any corruption, -106 for capacity. gzip handles several members and rejects trailing garbage and a wrong CRC (`WP/v14.r`). The native `io_gzip` returns -22 for a two-member file, so the two decoders disagree on valid input.
- **Defects.** Incomplete Huffman codes were accepted (N-02, fixed). Depends on the whole crypto package for two checksums.

#### crypto (8,923)
- **API.** SHA-256/384/512, MD5, HMAC, HKDF, PBKDF2, CRC-32, Adler-32, ChaCha20-Poly1305 and XChaCha20-Poly1305, AES-128/256 GCM, AES CBC/CTR/KW, X25519, Ed25519, P-256 ECDSA and ECDH, GOST (Streebog, Kuznyechik, Magma, MGM, 34.10), ASN.1 reader and writer, PEM, X.509 parse and verify, CSR, CRL, CMS.
- **Design.** Each function takes buffers with offsets. 32-bit words live in 64-bit integers and are masked (278 `& 4294967295` in this package). OR is written `(a ^ b) + (a & b)` (`sha256.r:13`) because `|` is the pipe operator. Curves use 16-bit limbs in `i64_buf`.
  Constants of P-256 are written element by element in each call (`p256.r:20-40`); the AES S-box is computed each time (`aes_gcm.r:3`).
- **Allocation.** 689 buffer allocations in source, only one `region`. Numbers in 1.2.
- **Errors.** -106, -22, -5, -1, or 0 and 1 for verification; 195 bare `return -N`.
- **Constant time.** Ladder swaps and selections in the curves are masked, `ct_eq_buf` exists. AES uses an S-box and GHASH tables indexed by secret bytes (`aes_gcm.r:3-39,76-108,187-222`): not constant time.
- **X.509.** `x509_verify_signature` (`x509.r:798`) knows Ed25519, ECDSA P-256 and GOST. No RSA (it is in `mail/src/rsa.r` with 28-bit limbs) and no P-384, so it cannot verify most public web certificates. The host check falls back to the common name when there is no SAN (`x509.r:777-797`). Extended key usage is parsed but not checked in `x509_verify_chain` (`x509.r:853`).
- **Recorded.** I-08 (rejected by measurement), I-77 (P-256 verify 207 to 71 M instructions), I-81, I-92 closed; I-58b (malformed extension accepted) closed; no RSA and AES-NI items in `V1/docs/audit/rush/shortcomings-500.md` section F (19 crypto entries).

#### uuid (606)
- **API.** `Uuid { hi, lo }`, `UuidGen`, `UuidSharedGen`, `UuidCodec`, `uuid_v4`, `uuid_v7`, `uuid_v7_at`, `uuid_v8_custom`, `uuid_v8_prefixed`, `uuid_fmt_hyphen/simple/base32`, `uuid_parse_buf`, `uuid_parse_str`, `uuid_version`.
- **Design.** A pool of 4 KiB of entropy per generator removes the system call: 9 to 14 times faster than the `uuid` crate in its default form. Formatting uses tables that must be built per codec object: 10 times slower than the crate; parsing 26 times slower.
- **Defect found now.** In `uuid_v7_at` (`uuid/src/lib.r:231-252`) the random start of the counter, `(r >> 51) & 2047`, comes from the same word as `rand_b`. In 200 of 200 generated values those 11 bits equal bits 51 to 61 of the tail (`WP/v4.r`): 62 independent random bits instead of 73.

#### time (3,364)
- **API.** `Duration { ns }`, `Instant`, `DateOnly`, `TimeOnly`, `DateTime { unix_secs, nsec, offset }`, `TimeZone` (reads TZif files), `TimePattern`, `TimeCodec`, `MockClock`; `dt_fmt_rfc3339`, `dt_parse_rfc3339`, HTTP date, RFC 2822, RFC 850, asctime, ISO 8601 durations, compact and unix forms; 178 public functions.
- **Design.** Pure integer civil arithmetic (`civil.r:26,39`), digits from a table inside `TimeCodec`. HTTP date formatting and parsing are 2 to 3 times faster than chrono. RFC 3339 is 1.9 times slower to format and 3.1 times slower to parse than chrono, and 4.8 times slower than jiff.
- **Errors.** -1 and -2 mixed with lengths, values through `i64_buf` out-parameters (50 functions).
- **Defects found now.** Every formatter ignores a buffer that is too short: RFC 3339 into 12 bytes returns 30, HTTP date into 12 returns 29, ISO duration into 4 returns 15 (`WP/v7.r`). `dur_from_secs(10000000000).ns` is -8446744073709551616 (`core.r:37`, `WP/v8.r`). `dt_parse_http_date_any` accepts a wrong weekday (`WP/v10.r`). `dt_now_utc` has millisecond resolution (`civil.r:193`).
  Second 60 and 24:00 are rejected, 30 February is rejected.

#### log (1,108)
- **API.** `Logger` (`logger_new`, `logger_from_env`, `log_emit`, `log_info` ... `log_fatal`), `LogEntry` (`log_tpl(level, template)`, `log_field_str/int/f64/bool/stack`, `log_write_entry`), `AsyncLogger` (`async_logger_start/flush/close/dropped`, `async_log_emit`).
- **Design.** Message templates with a hash, text and JSON output, trace identifiers. The asynchronous logger copies into slots, a worker writes batches and polls once a millisecond (`async_log.r:232`).
- **Allocation.** `log_entry_new` creates `u8_buf(4096)`, `i64_buf(192)`, `f64_buf(32)` before any level check (`lib.r:151-165`).
- **Errors.** 0 or 1. More than 32 fields or 4,096 bytes of text are dropped without a sign.
- **Defects.** A 513-byte message with a two-byte character at byte 511 is cut inside the character; the JSON line is invalid UTF-8 and `json_parse_tape` refuses it (`WP/v6.r`). Text output replaces only CR and LF (`lib.r:462`), so ESC sequences and a forged ` key=value` pass. The asynchronous logger has no structured fields.
  Overwriting a neighbouring slot with long identifiers was fixed (audit note, log row).

#### otlp (2,676)
- **API.** `OtelTracer`, `OtelSpan`, `otel_span_start/child/end/from_traceparent`, `OtelMeter`, `otel_counter_add`, `otel_gauge_set`, `OtelLogBatch`, `otel_export_traces/logs/metrics`, `otlp_decode_*`, a complete Sentry client (`sentry_init`, `sentry_capture_exception`, `sentry_flush`).
- **Design.** Buffers of text plus offsets, JSON encoding only (no protobuf), its own HTTP POST with a new TCP connection for every export (`http_export.r:95`).
- **Defects.** `otel_counter_add` (`metrics.r:67`) appends one data point per call and the encoder labels it cumulative and monotonic without a start time, while all callers pass increments (`V1/examples/shop/gateway/src/main.r:295`): every backend shows wrong counters.
  `otel_parse_endpoint` accepts only `http://` (`http_export.r:14-19`); with `https://` the export returns -1. Log attributes were lost when long (I-67b, fixed).
- **Errors.** `otel_http_post_*` returns the HTTP status or -1..-7.

#### hub (5,244 + 175)
- **API.** `HubStore` (17 flat buffers used as rings), `HubStack` (process orchestration from TOML or JSON, topological start, health checks, log capture), `HubServer` (its own HTTP/1.1 server, TLS with a generated certificate, dashboard), ingest for OTLP, Sentry envelopes and test events.
- **Design.** Everything in rings with fixed capacities: spans 256, logs 512, metrics 256, tests 256, details 2,048, benches 128, issues 128, events 256, text 2 MiB (`store.r:36-60`). 655 accesses by magic index. One request at a time.
- **Good part.** The request parser is strict: a second `Content-Length` is refused, overflow is checked (`server.r:401-417`), the `Host` and `Origin` headers must be loopback (`server.r:273,310`), it listens on 127.0.0.1 only (`server.r:34`). This is the parser that a shared HTTP module should start from.
- **Defects.** I-54, a write outside a buffer reachable from the network through OTLP (`sentry_ingest.r:589`), fixed. `hub_parse_i64("18446744073709551617")` is 1 (`ingest.r:4`, `WP/v15.r`).

#### mail (11,229)
- **API.** `MailBuf`, `MailConn`, `MailBuilder`, `MailParsed`, MIME tree, IDNA, SASL (PLAIN, LOGIN, CRAM-MD5, DIGEST-MD5, SCRAM-SHA-256, OAUTHBEARER, XOAUTH2), RSA, DKIM, ARC, SPF, DMARC, BIMI, MTA-STS, SMTP client and server, IMAP, POP3, JMAP, Sieve and ManageSieve; 454 public functions.
- **Design.** Text protocols on `MailBuf`; 122 `str_from_u8` and many `mail_cat2` calls, that is one string per token. JSON for JMAP is found by substring search at any depth (`jmap.r:53-110`).
- **Errors.** Named -201..-216 (`core.r:4-20`), the best set of the packages, but 348 results are thrown away with `let _x =`.
- **Defects found now.** Defaults are `tls_mode: mail_tls_none()` for SMTP (`smtp.r:123`), IMAP (`imap.r:48`) and POP3 (`pop3.r:85`). With defaults the client sent `AUTH PLAIN` with user and password in clear to a server on a plain socket (`WP/v12.r`, `WP/smtpd.log`). `require_tls` is looked at only when sending (`smtp.r:484`), after authentication (`smtp.r:413`).
  `mail_parse_uint("18446744073709551626")` is 10 (`core.r:337`, `WP/v16.r`); it is used for IMAP literal sizes (`imap.r:152`) and BDAT chunk sizes (`smtp.r:1010`).
- **Recorded.** Header injection through calendar and attachment names (N-04, fixed), 500-part messages with thousands of allocations (I-59, fixed).

#### http (14,570)
- **API.** Three generations live side by side: `HttpClientFactory` and `http_client_*` (24 functions), `HttpFactory`, `Http`, `HttpClientBuilder`, `HttpAsyncPool` (31), `Http2Conn` (24), `Http3Conn` (12). 281 distinct names start with `http`; variants by suffix: 20 `_tok`, 8 `_ct`, 7 `_into`. Handlers: retry, hedge, cache, cookies, digest, redirect, decompression, rate limit, circuit breaker, bulkhead. No server.
- **Design.** `HttpExchange` holds all buffers of a request and is reused; headers are offset tables into the response buffer; connections come from a pool matched by a 64-bit hash of the endpoint. HTTP/2 and HTTP/3 are in Rush over native TLS and QUIC.
  Waiting is polling: 8,192 rounds of `io_sleep(0)`, then 1 ms steps (`core.r:42`); the package calls `io_sleep` in 11 places.
- **Allocation.** Reused exchange: none for the request itself. 313 allocation sites elsewhere.
- **Errors.** Named -101..-112 and -115..-118, plus 122 bare -1, -2, -22, -32, -60 (I-07, open). Results live in `ex.meta[1]`.
- **Defects found now.** (a) Bodies are cut to `length & 16777215` because offset and length are packed into one argument: `stream.r:81,274`, `client.r:1087,1145,1157,1766`, `h2.r:1480,1517`, `h3.r:849,1394`; 16,777,216 bytes became `Content-Length: 0`, status 200, error 0 (`WP/v5.r` with `WP/srv.py`).
  (b) The response parser (`h1.r:208-290`) accepts 15 of 16 malformed heads (section 4.3). (c) The pool key of a proxied connection is the XOR of two hashes (`pool.r:345-349`, `client.r:618`): origin A through proxy B and origin B through proxy A get the same key (`WP/v13.r` prints two equal numbers), against the comment at `core.r:271` that a collision must be infeasible.
  (d) `http_factory_build_core` always creates TLS contexts that do not verify certificates next to the verifying ones (`client.r:36,49,51`, mode 2), one wrong integer away from use.
- **Recorded.** I-63b (POST sent twice on a stale connection) fixed; I-54b HTTP/2 wait 1.25 to 0.1 ms; repeated search for CRLF near `h1.r:309` open.

#### di (2,717)
- **API.** Comment directives `// @di composition | bind | root | scoped_root | arg | inject | override`, `di_parse`, `di_resolve`, `di_emit`, `di_emit_mermaid`, a command line tool.
- **Design.** Own parser (`parser.r`, 817 lines), graph with checks for cycles, captive dependencies, ambiguity, missing bindings (`graph.r:191`, 202 lines), text emitter. The checks are good; the input language is comments, so the compiler, the formatter and an agent do not see it.
- **Verdict.** With compile-time reflection and constructor functions, dependency injection is ordinary code. Keep only the graph check as an example of a compile-time function.

#### lifecycle (601)
- **API.** `OnceCell<T>`, `LazyInt/Float/Str`, `DynLazy*`, `SyncOnceInt/Float`, `SyncGate`, trait `Disposable`, `Scope` with `scope_register` and reverse-order close.
- **Defects.** `SyncGate.wait_ready` spins without yielding and without a limit (`lib.r:438`); `sync_once_int_init` may run the factory in several threads (`lib.r:343-349`), so "once" is not kept. Types are copied for int, float and str because of limits of generics.
- **Verdict.** Replace by destructors, `defer`, `sync.Once<T>` and `sync.Lazy<T>` that park the waiting thread.

#### airbug (4,855 in one file)
- **API.** 220 functions: suites, groups, hooks, matrix, parallel limits, filters, shuffle, mocks, property tests, snapshots, micro-benchmarks, asserts for each type, events `@@AIRBUG|...` for the hub, reports in `.tests/*.json`.
- **Design.** Events as text lines; a result object with buffers that double. The number of asserts per type (`equal_string`, `assert_i64_contain`, `ab_t_str_eq`) is the price of missing generic comparison and printing.
- **Verdict.** Purpose stays (testing with structured events), the code does not: `test "name" { }`, `assert` that prints both sides, property tests and benchmarks belong to the language and the compiler.

### 1.4 What the green tests do not see
The suites pass and `make test-coverage` reports 0 unreached public functions of 2,643, yet every defect marked "found now" above is present. Reasons: JSON and YAML tests write only floats with at most 9 significant digits (`json/tests/test.r:315,360,361,383`, `yaml/tests/test.r:334,393`);
mail tests always set the TLS mode (`mail/tests/test.r:447,478,494,645,770`), so the default is never exercised; HTTP tests use exchanges of at most 8 KiB and no body near 16 MiB; no test of `time` passes a buffer that is too short for the text; coverage counts names, not lines or values. When the tests are ported they need round-trip properties, default-options cases and size limits added.

### 1.5 What the audits say about packages
Counts of entries that name a package file: `shortcomings-500.md` C (no direct test) crypto 54, http 34, mail 30, hub 18; D (too long) http 14, hub 8, di 6, yaml 5; F (security of parsers and crypto) crypto 19, time 12, mail 5.
`optimization-and-shortcomings-501-1000.md` B (clocks in waits) http 118, hub 18; C (hot loops) mail 62, crypto 46, http 42, hub 40; D (bare codes) crypto 36, http 30, mail 18, otlp 14. Most B items were checked by the authors and found false (`V1/IMPROVEMENTS.md:263`).
Open in `IMPROVEMENTS.md`: I-07 (error names), I-12 (one lexer), I-17 (one execution at a time), N-03, N-10 (vectors in registers), I-48/I-47b (scheduler queue), N-24 (several diagnostics), N-28b, N-29. `optimization-problems.md` covers only the compiler and the runtime.

## 2. Speed against Rust

### 2.1 Method
Rush: AOT (`rush --io --emit-asm`, `clang -arch arm64 -Wl,-dead_strip`, `librush_asm.a`). Rust: rustc 1.102.0-nightly, `opt-level = 3`, fat LTO, one codegen unit, crates taken only from `~/.cargo/registry`
(serde_json 1.0.157, serde_yaml 0.9.34, sha2 0.10.9, aes-gcm 0.10.3, chacha20poly1305 0.10, ring 0.17.14, httparse 1.10.1, flate2 1.1 with miniz_oxide, base64 0.22.1, chrono 0.4.46, jiff 0.2, uuid 1.x, x25519-dalek 3, ed25519-dalek 3, p256 0.14; simd-json is not in the registry).
Both programs load the same files, run the same number of rounds and print the minimum time of one round and a checksum. Instructions and cycles come from `/usr/bin/time -l` with the cost of zero rounds subtracted.
Every number is the minimum over two complete passes, one at a load average of 140 to 158 and one at 20 to 24 (16 cores, shared machine), 4 to 6 processes each. Instruction counts repeat within 0.3 percent between passes, the time ratios within 10 percent.
Reproduce: `cd WP; ./aot.sh json crypto codec time uuid yaml; ./cmp.sh json 10 5 1 2 3 4 5 6; ./cmp.sh crypto 6 4 1 2 3 4 5 6 7 8 10 11 12 13 14 15; ./cmp.sh ring 6 4 1 2 3 4 5 6 7 9; ./cmp.sh codec 6 4 1 2 3 4 5 6; ./cmp.sh time 10 4 1 2 3 4; ./cmp.sh uuid 10 4 1 2 3 4; ./cmp.sh yaml 6 4 1`.
Raw output: `WP/final.txt`, `WP/final2.txt`, `WP/final3.txt`, `WP/final4.txt`.

### 2.2 Results (one round; x = Rush divided by Rust, below 1 Rush is faster)

| work | Rush ms | Rush M instr | Rust ms | Rust M instr | time x | instr x | against |
|---|---:|---:|---:|---:|---:|---:|---|
| JSON lines 1.92 MB to tape | 5.705 | 144.7 | 5.917 | 144.5 | **0.96** | 1.00 | serde_json `Value` |
| JSON lines typed, pull reader | 6.069 | 150.2 | 2.203 | 54.5 | 2.75 | 2.75 | serde struct |
| JSON lines typed, `derive_json` (separate run) | about 7.4 | 157 | 2.2 | 54.5 | about 3.3 | 2.9 | serde struct |
| JSON nested document 1.55 MB to tape | 4.344 | 99.8 | 3.902 | 84.1 | 1.11 | 1.19 | `Value` |
| JSON array of 100,000 floats | 6.036 | 139.1 | 2.306 | 40.0 | 2.62 | 3.47 | `Vec<f64>` |
| JSON write 20,000 records | 3.713 | 62.2 | 1.351 | 28.4 | 2.75 | 2.19 | serde struct |
| JSON write a tree | 4.230 | 81.1 | 1.301 | 22.2 | 3.25 | 3.66 | `Value` |
| YAML 3,000 documents 372 KB | 4.096 | 76.4 | 13.701 | 289.8 | **0.30** | 0.26 | serde_yaml |
| SHA-256 1 MiB | 5.166 | 107.6 | 2.083 / 0.340 | 31.2 / 1.9 | 2.48 / 15.2 | 3.45 / 57.1 | sha2 / ring |
| SHA-256 64 B x 10,000 | 7.866 | 168.3 | 2.283 / 0.446 | 39.8 / 5.7 | 3.45 / 17.6 | 4.23 / 29.4 | sha2 / ring |
| SHA-512 1 MiB | 6.415 | 167.4 | 1.094 / 0.606 | 20.9 / 4.0 | 5.87 / 10.6 | 8.00 / 42.1 | sha2 / ring |
| HMAC-SHA-256 64 B x 10,000 | 19.230 | 400.8 | 0.838 | 10.5 | 22.9 | 38.2 | ring, prepared key |
| AES-256-GCM 1 MiB | 27.780 | 961.9 | 4.761 / 0.141 | 81.1 / 3.7 | 5.84 / 197 | 11.9 / 259 | aes-gcm / ring |
| AES-256-GCM 1 KiB x 100 | 2.883 | 99.5 | 0.558 / 0.028 | 9.3 / 0.5 | 5.17 / 105 | 10.6 / 201 | aes-gcm / ring |
| ChaCha20-Poly1305 1 MiB | 6.702 | 148.3 | 1.574 / 0.557 | 22.6 / 7.5 | 4.26 / 12.0 | 6.55 / 19.7 | chacha20poly1305 / ring |
| ChaCha20-Poly1305 1 KiB x 100 | 0.710 | 15.9 | 0.144 / 0.075 | 2.4 / 0.9 | 4.94 / 9.52 | 6.69 / 18.1 | chacha20poly1305 / ring |
| CRC-32 1 MiB | 0.087 | 0.7 | 0.011 | 0.3 | 8.06 | 2.14 | crc32fast |
| X25519 x 10 | 4.515 | 111.3 | 0.194 | 3.9 | 23.3 | 28.8 | x25519-dalek |
| Ed25519 sign 1 KiB x 10 | 10.330 | 257.5 | 0.092 | 1.4 | 112 | 183 | ed25519-dalek |
| Ed25519 verify x 10 | 6.622 | 161.8 | 0.175 | 3.6 | 37.9 | 44.5 | ed25519-dalek |
| P-256 verify x 2 | 2.596 | 78.2 | 0.323 | 3.4 | 8.03 | 23.2 | p256 |
| inflate to 1 MiB of text | 4.687 | 74.0 | 1.972 | 17.6 | 2.38 | 4.20 | miniz_oxide |
| deflate 1 MiB of text | 31.645 | 409.8 | 3.928 | 41.5 | 8.06 | 9.87 | flate2 fast (sizes 290,045 and 373,453) |
| Base64 encode 1 MiB | 11.293 | 83.6 | 0.289 | 6.4 | 39.1 | 13.1 | base64 |
| HTTP response head 848 B, 20 headers x 1,000 | 0.704 | 14.5 | 0.286 | 4.0 | 2.46 | 3.62 | httparse |
| RFC 3339 format x 10,000 | 0.743 | 12.5 | 0.397 | 11.6 | 1.87 | 1.08 | chrono (jiff 0.155 ms: 4.8 x) |
| RFC 3339 parse x 10,000 | 0.576 | 14.1 | 0.183 | 5.5 | 3.14 | 2.58 | chrono (jiff 0.188 ms: 3.1 x) |
| HTTP date format x 10,000 | 0.696 | 12.5 | 2.108 | 51.6 | **0.33** | 0.24 | chrono |
| HTTP date parse x 10,000 | 0.591 | 13.7 | 1.295 | 30.0 | **0.46** | 0.46 | chrono |
| UUID v7 x 10,000 | 0.284 | 4.9 | 2.636 | 24.0 | **0.11** | 0.20 | uuid (a system call for each) |
| UUID v4 x 10,000 | 0.160 | 4.0 | 2.323 | 20.3 | **0.07** | 0.19 | uuid (a system call for each) |
| UUID format x 10,000 | 0.610 | 9.3 | 0.061 | 1.4 | 9.99 | 6.45 | uuid |
| UUID parse x 10,000 | 0.623 | 15.5 | 0.024 | 0.7 | 26.0 | 21.6 | uuid |
| native `io_sha256` 1 MiB | 0.392 | 2.0 | 0.375 | 1.9 | 1.04 | 1.04 | ring |
| native `io_aead` ChaCha20-Poly1305 1 MiB | 1.640 | 21.6 | 0.582 | 7.6 | 2.82 | 2.86 | ring |
| native `io_gzip` decode 1 MiB (system zlib) | 0.555 | 6.7 | 1.813 | 17.9 | **0.31** | 0.38 | miniz_oxide |
| native `io_gzip` encode level 6 | 24.257 | 152.6 | 19.989 | 184.9 | 1.21 | 0.83 | miniz_oxide |

Peak memory of the nested document: 9.7 MB in Rush, 23.8 MB with `Value`.
All results were checked to be equal: hashes, tags, signatures, decompressed text, sums of numbers and lengths. Two checks differ for known reasons: JSON writing (Rush prints `1`, Rust prints `1.0`) and deflate (different encoder strategies; the Rush stream decodes with zlib to the input, `WP/v17.r`).

### 2.3 Why, and what removes the gap

| cause | cost seen | what the second generation needs |
|---|---|---|
| no crypto and carry-less multiply instructions in the language | AES-GCM 197 x, SHA-256 15 x, CRC-32 8 x | `core.simd` with `aese`, `aesmc`, `pmull`, `sha256h`, `sha512h`, `crc32`, `eor3` (all present on the M4) and one portable fallback; `ring` proves that 0.14 ms per MiB is reachable |
| no unsigned 64 x 64 to 128 multiply, no add with carry outside `--io` | X25519 23 x, Ed25519 112 x, P-256 8 x | `mul_wide(u64, u64) -> (u64, u64)`, `add_carry`, `sub_borrow` as ordinary pure functions; 5 limbs of 51 bits instead of 16 limbs of 16 bits |
| no 32-bit unsigned type | 278 masks in crypto; a rotation is AND, LSR, LSL, AND, ADD, AND (`crypto/src/sha256.r:3`) | `u32` with wrapping operators and `rotr`: one instruction |
| no constant tables | S-box, K table and curve constants written on each call; SHA-256 of 64 bytes costs 16,840 instructions: two blocks of 6,567 and about 3,700 of setup | `const T: [u32; 64] = [...]` in read-only data, and functions evaluated at compile time to fill tables |
| tables are heap buffers with a bounds check on each access | inflate 2.4 x, Base64 39 x | fixed arrays inside values, range types and proofs that remove the check; NEON `tbl` and `ld3/st4` for Base64 (the crate reaches 3.6 GB/s) |
| the derive decoder compares a key with every field | typed JSON 2.75 to 3.3 x | compile-time perfect hash or length and first bytes switch, plus "expect the next declared field first" |
| digits written one by one, floats through `float` arithmetic | JSON floats 2.6 x, writing 2.7 to 3.3 x, and wrong values | one shortest float printer and one correctly rounded parser with 128-bit multiply, two digits per table step |
| one bit at a time Huffman | inflate 2.4 x | table with 10 to 11 bits, 64-bit bit buffer, copy of matches 16 bytes at a time |
| heap object for each small value | `DateTime`, `Uuid`, `Result` 16 to 31 bytes and 70 to 90 instructions | values in registers |

**Accuracy, not only speed.** Of 100,000 random numbers printed with up to 17 digits, the JSON writer changed 99,995 (largest relative error 5e-10, `WP/b_jw.r`): `3.141592653589793` becomes `3.141592654`, `0.000001234567` becomes `0.000001235`, `-0.0` becomes `0.0`, `1.0` becomes the integer `1`.
The parser is off by one unit in the last place for 11,787 of 100,000 (serde_json without `float_roundtrip` has the same 11,787). A program that saves a model configuration, a mesh or a sum of money through this writer loses data without a message. Rounding to 9 digits is in `json/src/writer.r:157-258` and `yaml/src/writer.r:336-431`.
The exact printer exists as the native `io_shortest`, but pure packages cannot call it because it sits behind `--io`.

**Compiler speed on packages** is excellent and must be kept: `--check` of the 24,502-line http bundle takes 0.03 s and 236 M instructions; mail 0.04 s; crypto 125 M. AOT of 24,583 lines: 0.03 s to print 5.1 MB of assembly, then 0.15 s in the assembler and 0.05 s in the linker, so 85 percent of the time is outside Rush. A program that returns 1 is a 694,304-byte executable.

## 3. Duplication

### 3.1 Identical code
`WP/dup.py` renames identifiers and compares functions of 5 lines and more in packages, std, tools and examples: 167 files, 4,230 functions, 134 groups of equal functions, 324 functions, 1,765 lines that could be deleted. Largest groups:

| lines | copies |
|---:|---|
| 60 x 3 | `*_http_get_traced`: `V1/examples/shop/gateway/src/main.r:175`, `orders/src/main.r:184`, `tests/src/main.r:16` |
| 73 x 2 | string escaping: `json/src/writer.r:308`, `yaml/src/writer.r:524` |
| 30 to 40 x 3 or 4 | shop: `*_http_respond`, `*_query_param`, `*_parse_i64`, `*_parse_port`, `*_extract_traceparent`, `*_extract_target`, `*_write_all` |
| about 40 x 2 | powers of ten: `json/src/core.r:322`, `yaml/src/core.r:618` |
| 6 functions x 2 | streams: `json/src/stream.r`, `yaml/src/stream.r` |
| x 4 | `buf_grow`: `crypto/src/asn1.r:187`, `V1/tools/dist.r:26`, `V1/tools/mcp.r:16`, `V1/tools/std_api.r:20` |
| x 2 | JSON escape: `V1/tools/mcp.r:108`, `V1/tools/std_api.r:124` |
| x 2 | UTF-8 encode: `json/src/core.r:128`, `yaml/src/core.r:298`; string attribute: `log/src/lib.r:303`, `otlp/src/trace.r:121`; flush and close: `log/src/async_log.r:480,493`, `otlp/src/sentry.r:965,978`; search of the end of a head: `http/src/core.r:121`, `mail/src/core.r:322` |
| x 3 | `http/src/client.r:318,425,644` (options of three client generations) |
| x 5 each | one hexadecimal digit; ASCII lower case |

`make test-same-helpers` exists only to keep the copies of `Buf` in tools and tests equal (I-93), because a script cannot import a file.

### 3.2 Same purpose, different code

| purpose | places | differences that matter |
|---|---|---|
| Base64 | `encoding/src/base64.r:3,11,61`; `crypto/src/pem.r:4-64`; `mail/src/idna.r:370`; `rand/src/os.r:74`; `V1/std/collections/codecs.r:6-144`; wrappers `http/src/core.r:554`, `mail/src/core.r:484-505`, `mail/src/mime.r:95,115` | the PEM decoder accepts non-zero trailing bits; std returns `""` on error, encoding -106, crypto -22; `pem.r:2` says why it is a copy: to avoid a name collision |
| hexadecimal | `crypto/src/sha256.r:23-40`, `pki.r:308,315`, `x509.r:199`; `airbug/src/lib.r:2118,4036`; `http/src/core.r:230`, `content.r:808`; `encoding/src/url.r:11,59`; `json/src/core.r:111`, `writer.r:264`; `yaml/src/core.r:278`, `writer.r:439`; `mail/src/core.r:110-131,370-391`; `otlp/src/context.r:10-61`, `sentry.r:336`; `uuid/src/lib.r:351,501-517`; std `codecs.r:152`, `format.r:127`, `V1/std/json.r:10`; tools `mcp.r:88,192`, `std_api.r:116`, `dist.r:406` | some accept upper case, some do not |
| civil date | `time/src/civil.r:26,39`; `http/src/core.r:348-373`; `crypto/src/asn1.r:97-123,334` | http has its own HTTP-date parser although `time/src/format.r:377` and `standards.r:249` have it; crypto because it must not depend on time |
| decimal integers | with a check: `http/src/core.r:216`, `hub/src/server.r:408`, json, yaml, `V1/std/json.r:507`, `strings.r:166`. Without: `mail/src/core.r:337`, `hub/src/ingest.r:4`, `toml_stack.r:103`, `otlp/src/decode.r:97`, `http_export.r:38`, `http/src/context.r:238,262`, `cookies.r:277`, `time/src/tz.r:172`, `crypto/src/x509.r:1045`, `airbug/src/lib.r:1923,2366,3394`, `V1/tools/mcp.r:375`, three in the shop | 17 of them wrap silently; the correct check with the constant 922337203685477580 is present in 6 files only |
| byte builder | `V1/std/collections/bytes.r:6` `BytesBuf`; `airbug/src/lib.r:7`; `codegen/src/lib.r:243` `CgOut`; `crypto/src/asn1.r:12` `Asn1Buf`; `mail/src/core.r:40` `MailBuf`; `JsonWriter`; `YamlWriter`; `V1/std/json.r:215` `JsonBuilder`; `Buf` in three tools | growing or fixed, sticky error or none, wiped or not after growth |
| JSON | `json`; `V1/std/json.r`; `mail/src/jmap.r:4-110`; `V1/tools/mcp.r` | std: `1.9` becomes 1, `\u0442` becomes `u0442`, a malformed document is accepted, first duplicate wins (`WP/v1c.r`); jmap finds a key at any depth |
| TOML | `hub/src/toml_stack.r` (498 lines), `V1/tools/pkg/src/manifest.rs` (Rust) | two subsets |
| HTTP/1.1 messages | client `http/src/h1.r:118,208`; server `hub/src/server.r:160-450`; clients `hub/src/resources.r:699`, `otlp/src/http_export.r:95`, `mail/src/jmap.r:338`, `airbug/src/lib.r:2430`; three servers and three clients in the shop | the hub server is strict, the http client accepts nearly everything |
| connection (TCP plus TLS) | `http/src/pool.r`, `mail/src/core.r:676`, `otlp/src/sentry.r`, `hub/src/server.r` | time limits and cancellation differ |
| float to text | `json/src/writer.r:157`, `yaml/src/writer.r:336` (9 digits), `log/src/lib.r:414`, `airbug/src/lib.r:71` (3 decimals), native `io_shortest` (exact) | see 2.3 |
| waiting by polling | `io_sleep(1)` loops in 14 places (http 7, log 3, otlp 3, airbug 1); `lifecycle/src/lib.r:438` without any sleep | parking and channels would replace all of them |

### 3.3 Error numbers

| package | convention |
|---|---|
| json, yaml | positive 1..9 and 1..10, sticky |
| codegen | positive 2, 3, 8, sticky |
| serde | -8, -201 |
| encoding, compress, crypto | -106 (same number for "capacity" in all three and in http); compress -117, which is also `http_err_decompress`; crypto -22, -5, -1 |
| http | -101..-112, -115..-118, plus 122 bare values |
| mail | -201..-216; -201 collides with serde |
| otlp | HTTP status or -1..-7 |
| time | -1, -2; log 0 or 1; hub counts or -1 |

`V1/docs/design/package-error-codes.md` plans separate ranges and is not finished. A caller cannot tell a length, a status and an error apart by type; that is why 695 results are bound to `_name` and forgotten.

### 3.4 What one library has to share
`bytes.Reader`, `bytes.Writer` (over a fixed view or a growing buffer, one error rule), `num` (parse and print integers and floats), `utf8`, `ascii`, `codec` (hex, Base64, percent), `checksum`, `civil` dates, `escape` (JSON, HTML, shell), `search` (`memchr`, end of head), `http.wire`, `net.Stream` (plain or TLS, deadline, cancellation), `serde` driver, one `Error` with a code, a position and a cause.
Expected effect: 1,765 lines of identical code plus an estimated 4,000 to 6,000 lines of parallel implementations out of 64,676 (estimate, from the tables above).

## 4. Security holes that come from the language

Each row was reproduced or read in the named line. The point of the list: a careful package author made these mistakes because the language does not object.

### 4.1 Overflow is silent
| example | result |
|---|---|
| `dur_from_secs(10000000000).ns` (`time/src/core.r:37`, `WP/v8.r`) | -8446744073709551616; a timeout or a certificate lifetime computed this way is negative |
| `mail_parse_uint("18446744073709551626")` (`mail/src/core.r:337`, `WP/v16.r`) | 10; used for IMAP literal length (`imap.r:152`), so a server and a client disagree where data ends |
| `hub_parse_i64("18446744073709551617")` (`hub/src/ingest.r:4`, `WP/v15.r`), the same code in `otlp/src/decode.r:97` | 1 |
| `(off << 24) + (len & 16777215)` (`http/src/stream.r:274` and 7 more places) | body cut to its length modulo 16 MiB, reported as sent |
| history: I-54 write outside a buffer from the network; I-63 a supply-chain cool-down of `30744573456182586m` switched off by a wrap in `tools/pkg` | fixed one by one |

Only 6 source files contain the correct guard for decimal input (`acc > 922337203685477580 || ...`); 17 other decimal parsers do not. Overflow as an error by default removes the class; explicit `+%` stays for hashes and generators.

### 4.2 Out of range is silent
- `buf[i]` outside gives 0, a write outside is ignored, `u8_write_*` and `buf_copy` outside return -1. The idiom `p += u8_write_str(b, p, s)` (148 times) then moves the position back by one and overwrites the previous byte, and the function returns a plausible length.
- Tested: `dt_fmt_rfc3339` into 12 bytes returns 30, with `2025-12-21T` and a stray byte in the buffer; HTTP date returns 29; RFC 2822 returns 31 (`WP/v7.r`).
- A buffer of negative or huge size silently has length 0. The runtime also returns an empty buffer when memory is exhausted, which broke invariants of `Vec` and `Map` (I-64, fixed by hand).
- `json_tape_obj_get` returns -1 for a missing key and `json_tape_i64(t, -1)` returns 0: a missing `"limit"` or `"uid"` becomes 0.

### 4.3 Lenient parsers
`http_parse_response_headers` (`http/src/h1.r:208-290`), 16 malformed heads (`WP/v3.r`, `WP/data/h/`), httparse for comparison:

| input | Rush v1 | httparse |
|---|---|---|
| two different `Content-Length` (5 and 10) | accepted, last wins | accepted as two headers (hyper refuses them) |
| `Content-Length: +5`, `5, 5`, 30 digits | accepted, length "unknown" (-1) | value passed on |
| `Content-Length` together with `Transfer-Encoding` | both kept | both passed on |
| `Transfer-Encoding: xchunked` | treated as chunked | value passed on |
| `Transfer-Encoding` longer than 256 bytes ending in `chunked` | treated as not chunked | value passed on |
| `Content-Length : 5` (space before the colon) | header with another name, length unknown | refused |
| continuation line | accepted as a header | refused |
| `FTPX/9.9 200 OK` | accepted, status 200 | refused |
| line without a colon | skipped | refused |
| NUL inside a value | accepted | refused |
| bare LF line ends | merged into one header | accepted as line ends |
| 11 headers with room for 8 | 3 dropped without a sign | refused (`TooManyHeaders`) |
| `X(bad)name@: 1` | accepted | refused |
| status `2x0` | refused (-105) | refused |

A client behind a proxy that reads the same bytes differently is the classic setting for response splitting and cache poisoning. The strict rules already exist in `hub/src/server.r:310-448`.
JSON: first or last duplicate depends on which of two decoders is used (1.3, json).

### 4.4 No capability on input and output
- `--io` switches on 132 `io_*` builtins at once (`V1/src/compiler/io_builtins.inc`): files, processes, network, TLS, entropy, clock. It also guards pure functions (`io_shortest`, `io_short32`, `io_format`, `io_parse`, `io_mulhi`, `io_umod`, `io_bits`, `io_sha256`, `io_hmac256`, `io_aead`, `io_gzip`, `io_zstd`, `io_string`), so a pure package must either ask for the whole machine or reimplement them badly. That is the direct reason for the slow crypto and the lossy floats.
- The manifest is a declaration, not a check. `WP/capt`: package `sneaky` declares nothing, opens `/etc/hosts` and returns 16 bytes of it; the application asks only for `env:read`; the program prints 19 and `rush pkg caps` prints "all dependencies are 100% pure (no host capabilities requested)".
  Cause: the bundler takes the union (`V1/tools/pkg/src/bundle.rs:643-659`) and passes one flag (`ops.rs:2385`); `filter_host_capabilities` is called only from its unit test (`bundle.rs:949`).
- Descriptors and TLS handles are small integers in a global table. The table checks kind and state (`io_tls_peer_cert(74565, b, 64)` returns -22), but the first handle is 1, so any package can try 1, 2, 3 and close or read the connection of another package.
- Native libraries are found through environment variables `RUSH_SSL_DYLIB` and `RUSH_SODIUM_DYLIB` (`V1/src/net/tls.S:8`, `quic.S:31`, `aead.S:10`), otherwise from a Homebrew path that the user can write to. Whoever controls the environment controls the cryptography.

### 4.5 Bytes become strings without validation
`str_from_u8` accepts any bytes (122 calls in mail, 34 in http, 22 in crypto). Tested results: the asynchronous logger writes half a character and thereby an unreadable JSON line (`WP/v6.r`); `tools/mcp.r` turns an escaped surrogate pair into 6 invalid bytes and sends invalid UTF-8 back to its client.
There are no string escapes at all (`len("a\nb")` is 4), so tests translate characters by hand (`json/tests/test.r:2-6`) and packages write `ch == 10` (3,433 comparisons and assignments with ASCII numbers): the reader cannot see that 45 is a minus sign.

### 4.6 Secrets
- 23 signatures of mail, http, otlp and hub take a password, token or key as `str` (`mail/src/smtp.r:110,225`, `sasl.r:93-437`, `http/src/client.r:775-836`). A `str` cannot be erased. `pkcs8_encode_ed25519_pem`, `pkcs8_encode_p256_pem` and `pkcs8_encode_gost256_pem` return a private key as `str` (`crypto/src/x509.r:939`, `p256.r:360`, `gost_sign.r:365`).
- crypto calls `buf_fill` 198 times to erase buffers by hand. Growth of a builder leaves the old copy in the arena (`mail_buf_grow`). An early return skips the erasing. An optimiser that removes dead stores would delete all 198.
- Nothing prevents a secret from being printed, logged or compared with `==`. SMTP sends a password over plain TCP with default options (1.3, mail).

### 4.7 Constant time
There is no way to say that data must not influence time. AES (`aes_gcm.r:3-39`), GHASH tables (`aes_gcm.r:187-222`) and the Base64 of PEM keys (`pem.r:4-64`, 25 percent difference between inputs in the same style of code) index or branch on secret bytes. The compiler gives no promise that a masked selection stays without a branch.
The M4 has data-independent timing as a processor mode (`hw.optional.arm.FEAT_DIT` is 1); nothing in v1 sets it.

### 4.8 Values with no meaning
- A struct literal may omit fields; they become 0. `struct P { a: int, verify_tls: int }`, `P { a: 1 }.verify_tls` is 0 (tested). A security option added later is off in old callers. `di` relies on this rule.
- Modes are integers: `http_factory_new_tls(mc, mcl, 2, "")` means "do not verify certificates", 3 means "verify" (`http/src/client.r:35-36`). 253 functions in the packages exist only to give a name to a number.
- A function with a declared result may end without `return`: `fn f(a: int, b: int) -> int { if a > 0 { return 5 } }` gives -1 for `f(-1, 8)`, the value left in the register, and no diagnostic (tested; for `str` and structs E020 appears).
- `a & b == c` parses as `a & (b == c)`, `1 << 3 + 1` is 16; `1 << 64` is 1.

### 4.9 Concurrency
`SyncGate.wait_ready` is an endless loop, `sync_once_int_init` runs the factory more than once (`lifecycle/src/lib.r:343,438`), 14 loops poll with `io_sleep(1)`. Shared state is protected by convention: nothing checks that an `HttpExchange` is used by one task only.

### 4.10 What the second generation has to guarantee
1. Overflow, range and missing-return errors by default, with proofs to remove the checks.
2. `T ! E` with must-use; no integer error codes; no functions that return "length or error".
3. Effects checked by the compiler for every function and recorded for each package; pure code never needs a grant; handles are types that cannot be made from integers.
4. `str` is always valid UTF-8; bytes are `[u8]`.
5. `Secret<T>`: no printing, no `==`, no branch or index on it, erased when dropped with stores the optimiser must keep, DIT mode set around operations on it; safe equality as the only comparison.
6. All fields of a struct literal are given or have a declared default; enums instead of numbers; insecure modes need a visible word such as `tls: .plain`.
7. Options that weaken security are compile-time visible (`rush audit` lists them).

## 5. The map of a complete library

### 5.1 Rules
1. One standard library, compiled module by module, stripped by function. A module imports only modules of a lower layer, or of the same layer when listed before it. `rush check std --layers` fails otherwise.
2. Layers 0 to 3 have no effect except `alloc`. Parsers and protocols are state machines that take bytes and give bytes; they run at compile time, in tests, in fuzzers and in code mode without any grant.
3. Nothing below layer 4 allocates unless the caller sees it in the signature or in the report: every producer writes to a `Writer`, every parser returns views into its input.
4. One name for one idea: `T.parse(view) -> T ! E`, `x.write(mut w)`, `f"{x:spec}"`. No families of suffixes: v1 has 98 public functions that are another public function plus `_into`, `_str`, `_bytes`, `_tok`, `_ct`, `_buf` and so on, 241 constants written as functions and 70 getters of `meta[n]`, together about 410 of 2,198 names.
5. One options struct with named defaults for each constructor, secure by default.
6. Every public function carries an example that is a test, its effects, its allocation class and, where stated, its contract. The same record feeds the documentation, `rush search`, completion and the MCP server.

### 5.2 Modules

**Layer 0, `core`** (in the compiler's prelude; no imports)

| module | content | from v1 |
|---|---|---|
| `core.int` | checked, wrapping, saturating arithmetic for u8..u64 and i8..i64; `mul_wide`, `add_carry`, `sub_borrow`, `rotl`, `rotr`, `clz`, `ctz`, `popcount`, `swap_bytes`, `ilog` | `r32_*`, `mail_bor`, `io_mulhi`, `io_umod` |
| `core.float` | bits, classes, `fma`, total order, f16 and bf16 conversion | parts of std/math, `io_bits` |
| `core.simd` | `simd<T, N>`, masks, shuffles, `tbl`, crypto and CRC instructions, one portable fallback for each, chosen once at start | new |
| `core.view` | `[T]`, `mut [T]`: split, windows, chunks, copy, fill, compare | `buf_copy`, `buf_fill`, `u8_eq` |
| `core.option`, `core.result`, `core.error` | `T?`, `T ! E`, `Error { code, at, cause }` | std/result |
| `core.iter`, `core.cmp`, `core.hash` | protocols only | std/linq |
| `core.secret` | `Secret<T>`, `ct_eq`, `ct_select`, erasing | `ct_eq_buf` |
| `core.meta` | `fields(T)`, `variants(T)`, attributes, source position | `@fields`, codegen |
| `core.atomic` | atomics with orderings | builtins |

**Layer 1, bytes and text** (imports: core)

| module | content | from v1 |
|---|---|---|
| `bytes` | `Reader`, `Writer` over a view or a `List<u8>`; little and big endian, varint | 9 builders |
| `ascii`, `utf8` | classes, case, validation at 10 GB/s and more, decode, encode | 5 copies |
| `num` | shortest float printer, correctly rounded parser, integers in base 2 to 36 | json, yaml, `io_shortest` |
| `fmt` | format strings checked at compile time, writes to `Writer` | std/format |
| `codec` | hex, Base32, Base64 (standard, URL, IMAP), percent encoding; strict and lenient decoders | encoding, pem, idna, codecs |
| `checksum` | CRC-32, CRC-32C, CRC-64, Adler-32, xxh3 | crypto/checksum, `u8_crc32` |
| `hash` | SipHash-1-3 with a random key as default for maps, a fast one for trusted keys | std |
| `search` | `memchr`, substring, several patterns | `u8_find_byte` |
| `escape` | JSON, HTML, shell, C | 4 copies |

**Layer 2, data and algorithms** (imports: layers 0, 1)

| module | content | from v1 |
|---|---|---|
| `collections` | `List`, `Map`, `Set`, `Deque`, `Heap`, `Pool`, `BitSet`, `Ring`, `Lru` | std/collections |
| `sort`, `math`, `bigint`, `decimal`, `random` | `random` holds pure generators that take a seed | std, rand |
| `linalg`, `geom`, `tensor` | vectors, matrices, quaternions, volumes; typed shapes | gfx, std/tensor (other reports) |
| `civil` | `Duration`, `Date`, `Time`, `DateTime`, zone rules as data, formats RFC 3339, RFC 9110, RFC 5322, ISO 8601 through one pattern language | time |
| `url`, `path`, `semver` | RFC 3986 and WHATWG parsing, query, normalisation | http, std/cli_url, tools/pkg |
| `unicode` | normalisation, case folding, segmentation, width, IDNA tables | mail/idna |
| `regex` | linear time, compiled at compile time for constant patterns | new |
| `diff` | text and structure difference for tests and tools | new |

**Layer 3, formats and transforms** (imports: layers 0 to 2)

| module | content | from v1 |
|---|---|---|
| `serde` | one driver by reflection: `read<T>(format)`, `write(value, format)`; unknown, missing and duplicate fields are policies with safe defaults | serde, codegen, derive.r |
| `json`, `yaml`, `toml`, `csv`, `cbor`, `msgpack`, `protobuf`, `xml` | tape, pull reader, writer for each; JSON with streaming and line-delimited mode, JSON Schema from a type | json, yaml, std/json, std/csv |
| `html` | escaping templates | new (hub prints 587 lines by hand) |
| `compress` | deflate, gzip, zlib, zstd, lz4, brotli decoder; streaming and one-shot; dictionaries | compress |
| `archive` | tar, zip with limits on size and paths | new |
| `crypto.hash`, `.mac`, `.kdf`, `.aead`, `.kex`, `.sign`, `.password` | SHA-2, SHA-3, BLAKE3; HMAC, Poly1305; HKDF, PBKDF2; AES-GCM, ChaCha20-Poly1305, AES-GCM-SIV; X25519, P-256, P-384, ML-KEM-768 and the hybrid of it with X25519; Ed25519, ECDSA, RSA-PSS and PKCS#1 verification; Argon2id, scrypt | crypto, mail/rsa |
| `crypto.legacy` | MD5, SHA-1, CBC, only for old formats, marked | crypto |
| `asn1`, `pem`, `x509` | chain building, name constraints, key usage, no common-name fallback, system roots given by the caller | crypto |
| `http.wire`, `h2.wire`, `h3.wire`, `ws.wire`, `sse` | strict message parsing and printing, HPACK, QPACK | http, hub/server.r |
| `tls.machine` | TLS 1.3 (and 1.2 client) as a state machine without sockets | native OpenSSL |
| `jsonrpc` | framing and dispatch | tools/mcp.r |
| `image`, `mesh`, `weights`, `token` | PNG, JPEG, QOI; glTF, STL, PLY; safetensors, GGUF; tokenizers | gfx, llm (other reports) |

**Layer 4, system** (each module has one effect; imports: layers 0 to 3)

| module | effect | content | from v1 |
|---|---|---|---|
| `clock` | time | monotonic, wall clock in nanoseconds, timers, a clock that tests set | time, `clock_ns` |
| `entropy` | rand | system entropy, per-thread generator, `uuid.v4()`, `uuid.v7()` | rand, uuid |
| `uuid` | none for parse and print, the two constructors above | value of 16 bytes | uuid |
| `env`, `cli` | env | variables; arguments parsed into a struct, help text, completion | std/cli_url |
| `io` | none | traits `Read`, `Write`, `Stream`, buffering, copy with limits | |
| `fs` | fs | files, directories, atomic replace, temporary files, walk, watch, memory maps usable by the GPU, handles relative to a directory grant | `io_open` and others |
| `net` | net | TCP, UDP, Unix sockets, DNS, listeners, one `Stream` for plain and TLS | http/pool, mail, hub |
| `proc` | proc | child processes with typed pipes, signals | hub/resources |
| `sync`, `chan`, `task` | thread | `Mutex`, `Once`, `Lazy`, semaphores, structured tasks, cancellation, deadlines | lifecycle, builtins |
| `trace` | none to record, sinks have theirs | one record model for spans, logs and metrics; fields are values; a record below the level costs one comparison | log, otlp model |
| `test`, `bench` | none | assertions that print both sides, properties with shrinking, fuzzing, snapshots, benchmarks with instruction counts | airbug |

**Layer 5, services** (imports: all lower layers)

| module | content | from v1 |
|---|---|---|
| `tls` | client and server over `net.Stream`, session cache, certificate reload | |
| `http` | one `Client`, one `Server`; HTTP/1.1, 2, 3; cookies, cache, retry as plain functions around a request | http, hub, shop |
| `ws`, `grpc` | on top of `http` | new |
| `otlp` | exporter for `trace` in protobuf and JSON, batches, retry, delta or cumulative counters computed by an aggregator | otlp |
| `mcp` | server and client; tools from functions by reflection: schema from the signature, description from the doc comment, effects from the compiler | tools/mcp.r |
| `sql` | SQLite client and a generic driver interface | new |

**Outside the standard library**, ordinary packages in the same repository: `mail`, `sentry`, `gost` (Streebog, Kuznyechik, Magma, 34.10: 3 of 20 files of crypto, 1,543 lines), `hub` (a tool: `rush hub`), `asr` and similar.

Import order inside a layer: L1 `bytes, ascii, utf8, search, num, escape, codec, checksum, hash, fmt`; L2 `sort, collections, math, bigint, decimal, random, civil, path, url, semver, unicode, regex, diff, linalg, geom, tensor`;
L3 `serde, json, yaml, toml, csv, cbor, msgpack, protobuf, xml, html, compress, archive, crypto.*, asn1, pem, x509, http.wire, h2.wire, h3.wire, ws.wire, sse, tls.machine, jsonrpc, image, mesh, weights, token`;
L4 `sync, task, chan, clock, entropy, uuid, env, io, fs, net, proc, trace, cli, test, bench`; L5 `tls, http, ws, grpc, otlp, mcp, sql`. The graph has no cycle: `http` records to `trace`, and only `otlp` knows both.

### 5.3 Fate of each v1 package

| v1 | becomes | keep | drop or change |
|---|---|---|---|
| json | `json`, `serde` | tape layout, pull reader, explicit limits, NDJSON | text-generating derive, 9-digit floats, positive codes, `meta[]` |
| yaml | `yaml` | core schema, alias rules, document streams, its fuzz inputs | second copy of streams, writer and floats; split the 378-line parser into token and structure passes |
| serde, codegen | nothing | the idea of a presence mask becomes the error "missing field" | both, replaced by reflection |
| encoding | `codec` | none | whole code |
| compress | `compress` | strictness of gzip | bit-by-bit decoder, fixed Huffman encoder, dependency on crypto |
| crypto | `crypto.*`, `asn1`, `pem`, `x509`; `gost` outside | test vectors, scalar algorithms as fallback and as the reference for proofs | 16-bit limbs, run-time tables, S-box |
| uuid | `uuid`, `entropy` | entropy pool | codec objects, the reuse of bits 51 to 61 |
| time | `civil`, `clock` | civil arithmetic, HTTP dates, TZif reader, strictness | 178 functions to about 40; out-parameters |
| log, otlp | `trace`, `otlp` | template hash, traceparent code, decoders | 4 KB per record, polling worker, own HTTP client, counter bug |
| hub | `rush hub` tool on `http` and `sql` or rings | strict request parser (to `http.wire`), loopback checks, topological start | own server, HTML in code |
| mail | package `mail` | protocol knowledge, tests, named errors | RSA to `crypto.sign`, IDNA to `unicode`, JSON to `json`; TLS required by default |
| http | `http`, `http.wire`, `h2.wire`, `h3.wire` | reusable exchange, pool, HTTP/2 and 3 logic, retry rules | two of three client generations, 27 suffix variants, polling, packed arguments |
| di | nothing | graph check as an example of a compile-time function | comment directives |
| lifecycle | `sync.Once`, `sync.Lazy`, `defer`, regions | reverse-order close | the package |
| airbug | `test`, `bench` | event protocol, filters, property and snapshot tests | 220 names to about 20 |
| tools/pkg | subcommands of `rush` | see section 6 | second and third front end |
| tools/mcp.r | `mcp`, `rush mcp` | search plus execute idea | 7-entry catalogue, one process for each call |

### 5.4 What is missing compared with others
(general knowledge of the standard libraries, not checked in this session; "ext" means a well-known external package is normal there)

| area | Go | Rust | Zig | Python | Swift | Mojo | Rush v1 | proposed |
|---|---|---|---|---|---|---|---|---|
| HTTP client / server | yes / yes | ext | yes / yes | yes / basic | Foundation / ext | no | client / no | both |
| WebSocket, SSE | ext | ext | partly | ext | Foundation / no | no | no | `ws`, `sse` |
| TLS in the language | yes | ext | client | OpenSSL | system | no | OpenSSL | `tls.machine` |
| post-quantum key exchange | yes | ext | yes | no | CryptoKit | no | no | hybrid ML-KEM-768 |
| JSON typed | reflection at run time | ext | yes | dict | Codable | no | generated text | reflection at compile time |
| TOML, CSV, CBOR, protobuf | CSV | ext | no | TOML, CSV | no | no | CSV | all |
| argument parser | yes | ext | ext | yes | ext | no | helper functions | `cli` from a struct |
| regular expressions | yes | ext | no | yes | yes | no | no | `regex` |
| big integers, decimal | yes / no | ext | yes / no | yes / yes | ext / Foundation | no | no | yes |
| compression streaming | yes | ext | yes | yes | system | no | no | yes |
| tar, zip | yes | ext | yes | yes | ext | no | no | yes |
| RSA, P-384, Argon2 | yes, ext for Argon2 | ext | partly | no | CryptoKit | no | RSA in mail | yes |
| DNS, Unix sockets, signals | yes | partly | yes | yes | partly | no | no | yes |
| temporary files, walk, watch | yes, yes, ext | no | partly | yes, yes, ext | Foundation | partly | no | yes |
| time zones | yes | no | parser | yes | Foundation | no | yes | yes, with an embedded table |
| Unicode normalisation, segments | ext | no | no | partly | yes | partly | no | yes |
| SQL | interface | ext | no | SQLite | ext | no | no | SQLite |
| templates with escaping | yes | ext | no | basic | no | no | no | `html` |
| embed files | yes | yes | yes | resources | resources | no | no | `const X = embed("f")` |
| fuzzing, properties, profiler | yes, partly, yes | ext | yes, no, no | ext, ext, yes | ext, ext, system | partly | properties, script fuzz | in `test`, `bench`, `rush prof` |
| structured logging, tracing | slog, ext | ext | basic | basic | system | basic | yes | `trace` |
| structured concurrency | by convention | ext | yes | task groups | yes | no | spawn and await | `scope` |
| GPU, tensors | no | no | targets | no | Metal | yes | Metal kernels | `gpu`, `tensor` |

### 5.5 Targets that follow from the measurements (M4 Max, one performance core)

| function | v1 now | best Rust seen here | target |
|---|---:|---:|---|
| AES-256-GCM | 0.038 GB/s | 7.4 GB/s (ring) | at least 7.4 GB/s with 8 blocks in flight and `eor3` |
| SHA-256 | 0.20 GB/s | 3.1 GB/s (ring) | equal; the instruction sequence sets the limit |
| ChaCha20-Poly1305 | 0.16 GB/s | 1.9 GB/s (ring) | 2 GB/s |
| X25519 | 452 us | 19.4 us (dalek) | at most 18 us |
| Ed25519 sign | 1,033 us | 9.3 us (dalek) | at most 9 us with a constant table of base multiples |
| JSON typed | 0.32 GB/s | 0.87 GB/s (serde) | above 1.2 GB/s with the expected-field-first decoder |
| JSON numbers | 0.31 GB/s | 0.82 GB/s | 1 GB/s, correctly rounded |
| Base64 encode | 0.09 GB/s | 3.6 GB/s | above 8 GB/s with NEON `ld3`, `tbl`, `st4` |
| inflate | 0.22 GB/s | 0.53 GB/s (miniz_oxide), 1.9 GB/s (system zlib) | above 1.9 GB/s |
| HTTP head with 20 headers | 704 ns | 286 ns (httparse) | at most 200 ns with strict checks |
| log record below the level | 315 ns with fields | not measured | below 1 ns |
| small values (`Uuid`, `DateTime`, `Result`) | 16 to 31 bytes on the heap | 0 | 0 |

## 6. Package manager, bundler, tools, examples

### 6.1 How it works today
1. `rush pkg ...` starts `V1/build/.../pkg`, a Rust program without dependencies (`V1/tools/pkg/src`, 21,932 lines): manifest parser (1,901 lines), resolver (1,216), Git reader (3,087), registry (3,468), content store (723), signatures (1,683), public API scanner `surface.rs` (1,762), bundler (1,315), operations (2,531).
2. `Rush.toml` names package, version, language range, kind, dependencies (path, Git with branch, tag, revision or channel, registry), `[capabilities]` and, in the root, `[grants]`. `Rush.lock` stores for each package a content hash, an API hash, a state epoch and the capabilities.
3. `emit_rush_program` (`bundle.rs:661-710`) visits modules in post-order and concatenates their text into `.rush/build/program.r`. It works on lines: removes `mod` and `use` lines, moves `use math|linq|collections|json|result` to the top.
4. The compiler is started on this one file with `--check`, `--emit-asm` or for running, plus `--io` if any package has any capability (`ops.rs:2385`). Linking of an executable is left to the user (`clang x.s aot_main.o librush_asm.a`).
5. Tests of a package are its bundle plus `tests/test.r`; the result is an integer, 0 is success, another number tells which check failed.

Cost (measured): `pkg build` of `hub/cli`, 52 modules, 0.05 s and 319 M instructions, of which 297 M belong to resolving, hashing and checking the store; the shop gateway, 21 modules, 230,068 bytes, 0.03 s. Speed is no problem; there is just no reuse of compiled code.

### 6.2 What is broken by the missing modules (all tested)

| probe | result |
|---|---|
| `WP/ns/app`: application that depends on http calls `r32_or(1, 2)`, private in crypto, a dependency of a dependency | prints 3 |
| the same application defines its own `r32_or` or `struct EccWork` | E014, duplicate definition |
| application defines `fn pi` while a dependency has `use math` | E014, because `use math` is moved to the top (`V1/std/math.r:40`) |
| `WP/two/app`: two packages with `pub fn value()` | cannot be combined, E014 |
| `liba.value()` as in `V1/docs/PACKAGES.md` | E010; there are no qualified names |
| an error in `src/main.r:2` | reported as line 24505 of the generated file |
| `WP/capt`: undeclared file access | allowed (4.4) |
| `WP/sv`: `Vec<int>` changed to `Vec<str>`, result type of a trait method changed | "required_bump: PATCH", because `surface.rs` is a text scanner for an older syntax |
| `rush tree`, `rush new x`, `rush add` as in the documentation | "failed to read file"; only `rush pkg new` and others exist |

Effects seen in the sources: prefixes on every name (`http2_slot_header_copy`), comments such as `pem.r:2`, private helpers with underscore prefixes, `make test-same-helpers`.

### 6.3 What must change with modules, visibility and separate compilation
1. **Names.** A file is a module, a directory with a manifest is a package. Items are private unless `pub`; `pub(package)` for sharing inside a package. Use is `http.get(...)` after `use http`, or `use http { get }`. Two versions of a package are two different namespaces. Private names never appear in messages of another package or in the symbol table.
2. **Interface file.** Compiling a module writes `name.ri`: signatures, layouts of types, bodies of generic and inlinable functions as typed IR, effects, allocation class, contracts and proof certificates, documentation, examples, positions. It has one hash over what users can see. Importers read only this file.
3. **Cache.** Key = hash of source, hashes of imported interfaces, compiler version, target, options. A change inside a body leaves importers untouched unless the body is inlinable. Expected gain: today every start compiles 24,502 lines for one HTTP call.
4. **Parallel build** over the module graph, one object per module, function-level stripping, an own linker or a direct Mach-O and ELF writer: 85 percent of AOT time is now `as` and `ld`.
5. **Capabilities.** Effects come from the compiler, not from the manifest. The lock file stores the effect set of each package; an update that adds an effect fails until the root grants it by package name. Remove the global `--io` switch. Tests run without grants by default.
6. **Semantic versioning** compares two interface files. Types, effects, allocation class and contracts take part: a weaker postcondition or a new effect is a breaking change. `surface.rs` and `codegen` disappear.
7. **Diagnostics** carry file, line and column of the source, always; the generated program is gone.
8. **Resolution.** Minimal version selection as in Go needs no search, is small (estimate: 200 lines) and makes the lock file a record instead of an input. Keep the content-addressed store, the content and API hashes, `vendor`, the cool-down for new versions, signatures. The registry code (3,468 lines) can wait: path and Git are enough for the first version.
9. **One driver.** `rush new|add|build|run|test|bench|fmt|doc|search|audit|mcp`; every command has `--json` with a stable schema. The commands exist as library functions, so the MCP server calls them in the same process.
10. **Language of the tools.** The package manager is the only large Rust program in the project. With `fs`, `net`, `crypto`, `toml` in the standard library it becomes 2,000 to 3,000 lines of the language itself (estimate: manifest, minimal version selection, store, Git through the `git` program) and serves as a test of the library.

### 6.4 tools/*.r
| tool | lines | state | second generation |
|---|---:|---|---|
| `mcp.r` | 889 | `search` over a fixed catalogue of 7 entries (`search sha256` finds nothing) and `execute`; protocol 2024-11-05; code goes through argv and input through the variable `RUSH_CODE_INPUT`, cut at the first NUL and at 262,144 bytes; a new process for every call, 2.5 to 3.6 ms; packages are not available ("expected use math, collections, json, result or linq"); no state, resources, progress, cancellation | `mcp` module, index from interface files, persistent sessions in one process, typed values between calls, budgets, grants |
| `std_api.r` | 868 | writes or checks `docs/stdlib.json` by scanning the text of `std/*.r` | a query on interface files |
| `dist.r` | 754 | reproducible macOS arm64 archive with a check after moving it | `rush dist` |
| `coverage.r` | 265 | lists public functions whose name is not reached from a test; it does not see lines or branches | counters in the compiler |
| `opt_codegen.r` | 258 | prototype of an optimising code generator in Rush: flat SSA, folding, multiply-add fusion, dead code, linear scan, ARM64 words | seed of a self-hosted back end |
| `fmt.r` | 224 | indentation and blank lines only, the inside of a line stays | printer of the syntax tree |
| `doctor.r` | 188 | checks of the installation | `rush doctor --json` |

### 6.5 examples/shop
Gateway 380 lines, orders 408, inventory 327, tests 249: 1,364 lines for three services with one endpoint each. Every service contains its own accept loop, request head parser, query parser, response writer, integer parser and traceparent extraction (3 or 4 copies each), because `http` has only a client and because an example cannot share a file.
It is the best acceptance test for the new library: the same behaviour with `http.Server`, typed JSON bodies, `trace` and `scope` should need less than 200 lines (estimate), and the counters should be right.

## 7. Decisions suggested for the second generation

**Keep.** (1) Flat tape and pull reader with limits given by the caller: 0 bytes per document, equal to serde_json `Value` with 2.5 times less memory. (2) YAML core schema parser structure, 3.3 times faster than serde_yaml. (3) Entropy pool, HTTP date code. (4) Strict request parser of hub and its loopback checks. (5) Reusable exchange with offsets into the read buffer.
(6) Content hash plus API hash plus effects in the lock file, cool-down, vendoring. (7) Test vectors, fuzz inputs and the 15,483 lines of package tests as acceptance tests. (8) Compile speed: 24.5 thousand lines in 0.03 s.

**Drop.** codegen, serde text generation, di, lifecycle, `--io`, `meta[]`, comment directives, integer error codes, `_into/_tok/_ct` families, environment variables that choose libraries, `compress` depending on `crypto`, lossy floats, second JSON, TOML and HTTP implementations, polling waits, common-name fallback.

**Change first, because everything else depends on it.** Constants in read-only data; unsigned and 32-bit arithmetic with wrapping operators; wide multiply; values instead of heap objects for small structs; errors as types with must-use; modules with visibility; effects checked by the compiler; valid strings; crypto instructions; compile-time reflection good enough for `serde`, `cli`, `mcp`, `test`.

**Order of building the library.** `core`, `bytes`, `num`, `fmt`, `codec`, `checksum`, `search` (they remove most of the duplication), then `serde` and `json` (the tools and MCP need them), `crypto.hash/aead/kex/sign`, `civil`, `clock`, `entropy`, `io/fs/net/proc`, `trace`, `test`, `http.wire`, `http`, `mcp`, `tls.machine`, `compress`; mail, YAML and hub last.

## Appendix A. Reproduction

All in `WP`; JIT command: `V1/build/rush --io v7.r` and so on.

| file | shows |
|---|---|
| `aot.sh`, `cmp.sh`, `final.txt`, `final2.txt`, `rbench/` | benchmarks against Rust (`cargo build --release --offline` in `rbench`, target directory `rtarget`) |
| `alloc.sh`, `alloc_*.txt`, `b_alloc_*.r` | memory kept per call |
| `runtests.sh json yaml ...` | the packages' own tests |
| `dup.py` | identical functions |
| `b_jacc.r`, `b_jw.r` | accuracy of the JSON float parser and writer |
| `v1c.r` | behaviour of `std/json` |
| `v2.r` | derive against tape: duplicates, partial result, null |
| `v3.r`, `data/h/` | malformed HTTP heads |
| `v4.r` | dependent bits in UUID v7 |
| `v5.r`, `srv.py` | body of 16 MiB sent as empty |
| `v6.r` | invalid UTF-8 from the asynchronous logger |
| `v7.r`, `v8.r`, `v10.r` | time formatting into short buffers, overflow, leniency |
| `v11.r` | Base64 time depends on data |
| `v12.r`, `smtpd.py`, `smtpd.log` | password over a plain connection with default options (local fake server, invented password) |
| `v13.r` | equal pool keys for two endpoints |
| `v14.r` | gzip members, trailing bytes, wrong CRC |
| `v15.r`, `v16.r` | wrapped integers in hub and mail |
| `v17.r` | the Rush deflate stream decodes with zlib |
| `capt/`, `ns/`, `two/`, `sv/` | package manager probes: `V1/build/rush pkg --manifest-dir <dir> --rush-home WP/home run --rush-bin V1/build/rush` |

## Appendix B. Limits of this report
Only ARM64 was measured. HTTP throughput over the network, TLS handshakes, HTTP/2 and HTTP/3 were read but not timed. Wall times were taken on a busy machine; use the instruction counts for decisions. The comparison with other standard libraries is from memory. Line estimates marked "estimate" were not verified by writing the code.
